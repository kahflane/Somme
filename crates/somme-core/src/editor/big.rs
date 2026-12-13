//! The text of a plain editor for files too big for the code editor, like
//! logs of a gigabyte. The text stays here, in a rope. The app asks only for
//! the lines on screen, so it stays smooth however long the file is.

use std::io::{BufReader, BufWriter, Read as _, Seek as _, SeekFrom, Write as _};
use std::ops::Range;
use std::path::Path;
use std::sync::atomic::{AtomicBool, Ordering};

use regex::bytes::{Regex, RegexBuilder};
use ropey::{LineType, Rope};

use crate::terminal::disk::DiskError;

const LF: LineType = LineType::LF;
/// Columns a tab takes.
pub const TAB: usize = 4;
/// Longer lines are laid out only around the part on screen.
pub const LONG_LINE: usize = 4096;

/// One change that can be undone: `removed` was at `at`, and `inserted` took its place.
struct Edit {
    at: usize,
    removed: String,
    inserted: String,
    /// Cursor and anchor before the change.
    before: (usize, usize),
}

/// Where the cursor can go with a key.
#[derive(Clone, Copy, Debug, PartialEq, Eq)]
pub enum Move {
    Left,
    Right,
    WordLeft,
    WordRight,
    LineStart,
    LineEnd,
    Up,
    Down,
    /// Up by this many rows, a screen less one.
    PageUp(usize),
    PageDown(usize),
    Start,
    End,
}

/// What a key deletes when nothing is selected.
#[derive(Clone, Copy, Debug, PartialEq, Eq)]
pub enum Delete {
    Back,
    Forward,
    WordBack,
    WordForward,
    /// From the cursor back to the start of its line.
    LineBack,
}

/// The text of one big file, with its cursor and what can be undone.
pub struct BigText {
    text: Rope,
    /// Where typing goes, as a byte offset.
    cursor: usize,
    /// The other end of the selection. Equal to `cursor` when nothing is selected.
    anchor: usize,
    /// The column that up and down keep to.
    goal: Option<usize>,
    undo: Vec<Edit>,
    redo: Vec<Edit>,
    /// The last edit was typing, so more typing joins it for undo.
    typing: bool,
    /// Goes up with each change to the text.
    changes: u64,
    /// What `changes` was when the text was last saved.
    saved: u64,
}

impl BigText {
    pub fn new(text: Rope) -> Self {
        Self {
            text,
            cursor: 0,
            anchor: 0,
            goal: None,
            undo: Vec::new(),
            redo: Vec::new(),
            typing: false,
            changes: 0,
            saved: 0,
        }
    }

    pub fn from_text(text: &str) -> Self {
        Self::new(Rope::from(text))
    }

    /// The text. Cloning it is cheap, so slow work can take a copy elsewhere.
    pub fn text(&self) -> &Rope {
        &self.text
    }

    pub fn len(&self) -> usize {
        self.text.len()
    }

    pub fn is_empty(&self) -> bool {
        self.text.len() == 0
    }

    pub fn lines(&self) -> usize {
        self.text.len_lines(LF)
    }

    /// Goes up with each change to the text.
    pub fn changes(&self) -> u64 {
        self.changes
    }

    /// Changed since it was last saved.
    pub fn dirty(&self) -> bool {
        self.changes != self.saved
    }

    /// The text as it was at `changes` is on the disk now.
    pub fn mark_saved(&mut self, changes: u64) {
        self.saved = changes;
    }

    pub fn can_undo(&self) -> bool {
        !self.undo.is_empty()
    }

    pub fn can_redo(&self) -> bool {
        !self.redo.is_empty()
    }

    /// The cursor's line and column, counting from zero.
    pub fn cursor_position(&self) -> (usize, usize) {
        let line = self.line_of(self.cursor);
        let start = self.line_start(line);
        (line, self.text.slice(start..self.cursor).len_chars())
    }

    /// The cursor's column on screen: characters, with a tab as four.
    pub fn cursor_column(&self) -> usize {
        self.column_of(self.cursor)
    }

    /// What is selected, empty at the cursor when nothing is.
    pub fn selection(&self) -> Range<usize> {
        self.cursor.min(self.anchor)..self.cursor.max(self.anchor)
    }

    pub fn selected_text(&self) -> String {
        self.text.slice(self.selection()).to_string()
    }

    // ---- positions ----

    fn line_of(&self, offset: usize) -> usize {
        self.text.byte_to_line_idx(offset, LF)
    }

    fn line_start(&self, line: usize) -> usize {
        self.text.line_to_byte_idx(line, LF)
    }

    fn line_end(&self, line: usize) -> usize {
        line_end(&self.text, line)
    }

    fn prev_char(&self, offset: usize) -> usize {
        if offset == 0 {
            return 0;
        }
        let mut prev = offset - 1;
        while prev > 0 && !self.text.is_char_boundary(prev) {
            prev -= 1;
        }
        // A Windows line break is one step.
        if prev > 0 && self.text.byte(prev) == b'\n' && self.text.byte(prev - 1) == b'\r' {
            prev -= 1;
        }
        prev
    }

    fn next_char(&self, offset: usize) -> usize {
        let len = self.text.len();
        if offset >= len {
            return len;
        }
        if self.text.byte(offset) == b'\r' && offset + 1 < len && self.text.byte(offset + 1) == b'\n' {
            return offset + 2;
        }
        let mut next = offset + 1;
        while next < len && !self.text.is_char_boundary(next) {
            next += 1;
        }
        next
    }

    /// The start of the word before `offset`, on the same line.
    fn word_left(&self, offset: usize) -> usize {
        let start = self.line_start(self.line_of(offset));
        if offset == start {
            return self.prev_char(offset);
        }
        let before = self.text.slice(start..offset).to_string();
        let chars: Vec<(usize, char)> = before.char_indices().collect();
        let mut ix = chars.len();
        while ix > 0 && chars[ix - 1].1.is_whitespace() {
            ix -= 1;
        }
        if ix > 0 {
            let kind = word_kind(chars[ix - 1].1);
            while ix > 0 && !chars[ix - 1].1.is_whitespace() && word_kind(chars[ix - 1].1) == kind {
                ix -= 1;
            }
        }
        start + chars.get(ix).map_or(before.len(), |(at, _)| *at)
    }

    /// The end of the word after `offset`, on the same line.
    fn word_right(&self, offset: usize) -> usize {
        let end = self.line_end(self.line_of(offset));
        if offset >= end {
            return self.next_char(offset);
        }
        let after = self.text.slice(offset..end).to_string();
        let mut chars = after.char_indices().peekable();
        while chars.next_if(|(_, c)| c.is_whitespace()).is_some() {}
        if let Some(&(_, first)) = chars.peek() {
            let kind = word_kind(first);
            while chars.next_if(|(_, c)| !c.is_whitespace() && word_kind(*c) == kind).is_some() {}
        }
        offset + chars.peek().map_or(after.len(), |(at, _)| *at)
    }

    /// The word or run of spaces around `offset`.
    fn word_at(&self, offset: usize) -> Range<usize> {
        let line = self.line_of(offset);
        let (start, end) = (self.line_start(line), self.line_end(line));
        // A very long line is looked at only near the place.
        let from = floor_boundary(&self.text, offset.saturating_sub(LONG_LINE).max(start));
        let to = ceil_boundary(&self.text, (offset + LONG_LINE).min(end));
        let text = self.text.slice(from..to).to_string();
        let at = offset.saturating_sub(from).min(text.len());
        let class = |c: char| (c.is_whitespace(), word_kind(c));
        // The character under the pointer, or the one before it at the end of the line.
        let Some(kind) = text[at..].chars().next().or_else(|| text[..at].chars().next_back()).map(class) else {
            return offset..offset;
        };
        let first = text[..at]
            .char_indices()
            .rev()
            .take_while(|(_, c)| class(*c) == kind)
            .last()
            .map_or(at, |(ix, _)| ix);
        let last = at + text[at..].chars().take_while(|c| class(*c) == kind).map(char::len_utf8).sum::<usize>();
        from + first..from + last
    }

    /// The column of `offset` in its line: characters, with a tab as four.
    fn column_of(&self, offset: usize) -> usize {
        let start = self.line_start(self.line_of(offset));
        let line = self.text.slice(start..offset);
        if offset - start > LONG_LINE {
            // Far into a long line each character counts as one, as it is laid out.
            return line.len_chars();
        }
        line.chars().map(width).sum()
    }

    /// The offset in `line` closest to `column`, without passing it.
    fn offset_at_column(&self, line: usize, column: usize) -> usize {
        let (start, end) = (self.line_start(line), self.line_end(line));
        if end - start > LONG_LINE {
            let first = self.text.byte_to_char_idx(start);
            let chars = self.text.byte_to_char_idx(end) - first;
            return self.text.char_to_byte_idx(first + column.min(chars));
        }
        let (mut col, mut offset) = (0, start);
        for c in self.text.slice(start..end).chars() {
            if col + width(c) > column {
                break;
            }
            col += width(c);
            offset += c.len_utf8();
        }
        offset
    }

    // ---- moving ----

    fn move_to(&mut self, offset: usize, select: bool) {
        self.cursor = offset;
        if !select {
            self.anchor = offset;
        }
        self.goal = None;
        self.typing = false;
    }

    fn move_lines(&mut self, rows: isize, select: bool) {
        let goal = self.goal.unwrap_or_else(|| self.column_of(self.cursor));
        let last = self.lines().saturating_sub(1) as isize;
        let line = (self.line_of(self.cursor) as isize).saturating_add(rows).clamp(0, last) as usize;
        self.cursor = self.offset_at_column(line, goal);
        if !select {
            self.anchor = self.cursor;
        }
        self.goal = Some(goal);
        self.typing = false;
    }

    /// Moves the cursor as a key does. With `select` the selection grows.
    pub fn step(&mut self, to: Move, select: bool) {
        let line = self.line_of(self.cursor);
        let selected = self.selection();
        match to {
            Move::Left if !select && !selected.is_empty() => self.move_to(selected.start, false),
            Move::Right if !select && !selected.is_empty() => self.move_to(selected.end, false),
            Move::Left => self.move_to(self.prev_char(self.cursor), select),
            Move::Right => self.move_to(self.next_char(self.cursor), select),
            Move::WordLeft => self.move_to(self.word_left(self.cursor), select),
            Move::WordRight => self.move_to(self.word_right(self.cursor), select),
            Move::LineStart => self.move_to(self.line_start(line), select),
            Move::LineEnd => self.move_to(self.line_end(line), select),
            Move::Up => self.move_lines(-1, select),
            Move::Down => self.move_lines(1, select),
            Move::PageUp(rows) => self.move_lines(-(rows.max(1) as isize), select),
            Move::PageDown(rows) => self.move_lines(rows.max(1) as isize, select),
            Move::Start => self.move_to(0, select),
            Move::End => self.move_to(self.text.len(), select),
        }
    }

    /// Lets go of the selection, leaving the cursor where it is.
    pub fn deselect(&mut self) {
        self.move_to(self.cursor, false);
    }

    pub fn select_all(&mut self) {
        self.anchor = 0;
        self.cursor = self.text.len();
        self.goal = None;
        self.typing = false;
    }

    /// Puts the cursor at the start of `line`, counting from 1.
    pub fn go_to_line(&mut self, line: usize) {
        let line = line.clamp(1, self.lines()) - 1;
        self.move_to(self.line_start(line), false);
    }

    /// Selects `len` bytes from `start`, as a found match is.
    pub fn select(&mut self, start: usize, len: usize) {
        let total = self.text.len();
        let start = floor_boundary(&self.text, start.min(total));
        let end = ceil_boundary(&self.text, (start + len).min(total));
        self.anchor = start;
        self.cursor = end;
        self.goal = None;
        self.typing = false;
    }

    // ---- editing ----

    /// Puts `new` in place of `range`, and the cursor after it.
    fn replace(&mut self, range: Range<usize>, new: &str) {
        if range.is_empty() && new.is_empty() {
            return;
        }
        let removed = self.text.slice(range.clone()).to_string();
        self.text.remove(range.clone());
        self.text.insert(range.start, new);
        let joins = self.typing
            && removed.is_empty()
            && !new.contains('\n')
            && self.undo.last().is_some_and(|last| last.removed.is_empty() && last.at + last.inserted.len() == range.start);
        match self.undo.last_mut() {
            Some(last) if joins => last.inserted.push_str(new),
            _ => self.undo.push(Edit {
                at: range.start,
                removed,
                inserted: new.to_owned(),
                before: (self.cursor, self.anchor),
            }),
        }
        self.redo.clear();
        self.cursor = range.start + new.len();
        self.anchor = self.cursor;
        self.goal = None;
        self.typing = !new.is_empty() && !new.contains('\n');
        self.changes += 1;
    }

    /// Puts `new` where the cursor or the selection is. `typed` text joins
    /// what was typed just before, so one undo takes it all back.
    pub fn insert(&mut self, new: &str, typed: bool) {
        if !typed {
            self.typing = false;
        }
        self.replace(self.selection(), new);
        if !typed {
            self.typing = false;
        }
    }

    /// Deletes the selection, or as the key says when nothing is selected.
    pub fn delete(&mut self, how: Delete) {
        let line = self.line_of(self.cursor);
        let to = match how {
            Delete::Back => self.prev_char(self.cursor),
            Delete::Forward => self.next_char(self.cursor),
            Delete::WordBack => self.word_left(self.cursor),
            Delete::WordForward => self.word_right(self.cursor),
            Delete::LineBack => self.line_start(line),
        };
        let range = match self.selection() {
            range if !range.is_empty() => range,
            _ => self.cursor.min(to)..self.cursor.max(to),
        };
        self.typing = false;
        self.replace(range, "");
    }

    /// Takes the selection out and gives it, for the clipboard.
    pub fn cut(&mut self) -> Option<String> {
        let range = self.selection();
        if range.is_empty() {
            return None;
        }
        let text = self.text.slice(range.clone()).to_string();
        self.typing = false;
        self.replace(range, "");
        Some(text)
    }

    pub fn undo(&mut self) {
        let Some(edit) = self.undo.pop() else { return };
        self.text.remove(edit.at..edit.at + edit.inserted.len());
        self.text.insert(edit.at, &edit.removed);
        (self.cursor, self.anchor) = edit.before;
        self.redo.push(edit);
        self.after_history();
    }

    pub fn redo(&mut self) {
        let Some(edit) = self.redo.pop() else { return };
        self.text.remove(edit.at..edit.at + edit.removed.len());
        self.text.insert(edit.at, &edit.inserted);
        self.cursor = edit.at + edit.inserted.len();
        self.anchor = self.cursor;
        self.undo.push(edit);
        self.after_history();
    }

    fn after_history(&mut self) {
        self.typing = false;
        self.goal = None;
        self.changes += 1;
    }

    /// Puts `new` in place of `range` as one change to undo, from a tool.
    /// A selection stays selected; a whole file keeps the cursor near where it was.
    pub fn replace_range(&mut self, range: Range<usize>, new: &str) {
        let whole = range == (0..self.text.len());
        let cursor = self.cursor;
        self.typing = false;
        self.replace(range.clone(), new);
        self.typing = false;
        if whole {
            let at = floor_boundary(&self.text, cursor.min(self.text.len()));
            (self.cursor, self.anchor) = (at, at);
        } else {
            (self.anchor, self.cursor) = (range.start, range.start + new.len());
        }
    }

    // ---- the mouse ----

    /// The text offset at a place on screen: `at` UTF-16 units into the
    /// laid out part of `line`, as [`BigText::rows`] gave it for the same
    /// `skip` and `take`.
    fn offset_at(&self, line: usize, at: usize, skip: usize, take: usize) -> usize {
        if line >= self.lines() {
            return self.text.len();
        }
        let row = Row::new(&self.text, line, skip, take);
        (row.start + row.to_text(byte_at(&row.display, at))).min(row.end)
    }

    /// A click: once puts the cursor there, twice picks the word, three
    /// times the line. With `extend` the selection reaches to there.
    pub fn click(&mut self, line: usize, at: usize, skip: usize, take: usize, count: u8, extend: bool) {
        let offset = self.offset_at(line, at, skip, take);
        match count {
            2 => {
                let word = self.word_at(offset);
                (self.anchor, self.cursor) = (word.start, word.end);
            }
            3 => {
                let line = self.line_of(offset);
                self.anchor = self.line_start(line);
                self.cursor = if line + 1 < self.lines() { self.line_start(line + 1) } else { self.text.len() };
            }
            _ => {
                self.cursor = offset;
                if !extend {
                    self.anchor = offset;
                }
            }
        }
        self.goal = None;
        self.typing = false;
    }

    /// The pointer moved with the button down: the selection reaches to there.
    pub fn drag(&mut self, line: usize, at: usize, skip: usize, take: usize) {
        self.cursor = self.offset_at(line, at, skip, take);
        self.goal = None;
        self.typing = false;
    }

    // ---- what is on screen ----

    /// The lines from `first` on, `count` of them at most, as they are laid
    /// out: `skip` columns are off screen to the left and `take` fit across.
    /// `query` is what the find bar looks for.
    pub fn rows(&self, first: usize, count: usize, skip: usize, take: usize, query: Option<&str>) -> Vec<RowView> {
        let lines = self.lines();
        let selection = self.selection();
        let finder = query.filter(|query| !query.is_empty()).and_then(finder);
        (first..lines.min(first.saturating_add(count)))
            .map(|line| {
                let row = Row::new(&self.text, line, skip, take);
                let units = |byte: usize| utf16_at(&row.display, row.to_display(byte - row.start));
                let (from, to) = (selection.start.max(row.start), selection.end.min(row.end));
                let line_end = line_end(&self.text, line);
                let hits = finder.iter().flat_map(|finder| finder.find_iter(row.display.as_bytes()));
                RowView {
                    line,
                    skip: row.skip,
                    selected: (from < to).then(|| (units(from), units(to))),
                    // A selected line break shows as a little block after the line.
                    break_selected: row.end == line_end && selection.start <= line_end && selection.end > line_end,
                    caret: (row.start..=row.end).contains(&self.cursor).then(|| units(self.cursor)),
                    hits: hits.map(|hit| (utf16_at(&row.display, hit.start()), utf16_at(&row.display, hit.end()))).collect(),
                    text: row.display,
                }
            })
            .collect()
    }

    // ---- files ----

    /// Reads up to `limit` bytes of a file on this computer straight into a
    /// rope, without a second copy.
    pub fn read(path: &Path, limit: u64) -> Result<Self, DiskError> {
        let mut file = std::fs::File::open(path)?;
        let mut head = vec![0; 8192];
        let read = file.read(&mut head)?;
        if head[..read].contains(&0) {
            return Err(DiskError::Other("It is not a text file.".into()));
        }
        file.seek(SeekFrom::Start(0))?;
        Rope::from_reader(BufReader::with_capacity(1 << 20, file.take(limit)))
            .map(Self::new)
            .map_err(|err| match err.kind() {
                std::io::ErrorKind::InvalidData => DiskError::Other("It is not UTF-8 text.".into()),
                _ => err.into(),
            })
    }
}

/// Writes `text` to a file on this computer a piece at a time, so a big
/// file needs no second copy.
pub fn write(path: &Path, text: &Rope) -> Result<(), DiskError> {
    let mut out = BufWriter::new(std::fs::File::create(path)?);
    text.write_to(&mut out)?;
    out.flush()?;
    Ok(())
}

/// One line as the screen shows it.
#[derive(Debug, PartialEq, Eq)]
pub struct RowView {
    /// The line, counting from zero.
    pub line: usize,
    /// The laid out part, with tabs as spaces.
    pub text: String,
    /// Columns before the laid out part. Not zero only far into a long line.
    pub skip: usize,
    /// The selected part of `text`, in UTF-16 units.
    pub selected: Option<(usize, usize)>,
    /// The line break after it is selected.
    pub break_selected: bool,
    /// Where the cursor is in `text`, in UTF-16 units.
    pub caret: Option<usize>,
    /// What the find bar found in `text`, in UTF-16 units.
    pub hits: Vec<(usize, usize)>,
}

fn word_kind(c: char) -> bool {
    c.is_alphanumeric() || c == '_'
}

fn width(c: char) -> usize {
    if c == '\t' { TAB } else { 1 }
}

/// The closest character boundary at or before `offset`.
fn floor_boundary(text: &Rope, mut offset: usize) -> usize {
    while offset > 0 && !text.is_char_boundary(offset) {
        offset -= 1;
    }
    offset
}

/// The closest character boundary at or after `offset`.
fn ceil_boundary(text: &Rope, mut offset: usize) -> usize {
    while offset < text.len() && !text.is_char_boundary(offset) {
        offset += 1;
    }
    offset
}

/// Where a line's text ends, before its line break.
fn line_end(text: &Rope, line: usize) -> usize {
    let start = text.line_to_byte_idx(line, LF);
    let mut end = text.line_to_byte_idx(line + 1, LF);
    if end > start && text.byte(end - 1) == b'\n' {
        end -= 1;
    }
    if end > start && text.byte(end - 1) == b'\r' {
        end -= 1;
    }
    end
}

/// How many UTF-16 units come before byte `at` of `text`.
fn utf16_at(text: &str, at: usize) -> usize {
    let at = at.min(text.len());
    if text.is_ascii() {
        return at;
    }
    text.char_indices().take_while(|(ix, _)| *ix < at).map(|(_, c)| c.len_utf16()).sum()
}

/// The byte of `text` that `units` UTF-16 units come before.
fn byte_at(text: &str, units: usize) -> usize {
    if text.is_ascii() {
        return units.min(text.len());
    }
    let mut seen = 0;
    for (ix, c) in text.char_indices() {
        if seen >= units {
            return ix;
        }
        seen += c.len_utf16();
    }
    text.len()
}

/// The part of a line that gets laid out, with tabs as spaces.
struct Row {
    /// Where the laid out part starts and ends in the text.
    start: usize,
    end: usize,
    display: String,
    /// Where tabs were, in bytes from `start`.
    tabs: Vec<usize>,
    /// Columns before the laid out part.
    skip: usize,
}

impl Row {
    /// `skip` columns are off screen to the left, and `take` fit across.
    fn new(text: &Rope, line: usize, skip: usize, take: usize) -> Self {
        let mut start = text.line_to_byte_idx(line, LF);
        let mut end = line_end(text, line);
        let mut skipped = 0;
        if end - start > LONG_LINE {
            // Only the part on screen, counting each character as one column.
            let first = text.byte_to_char_idx(start);
            let chars = text.byte_to_char_idx(end) - first;
            skipped = skip.min(chars);
            start = text.char_to_byte_idx(first + skipped);
            end = text.char_to_byte_idx(first + (skipped + take + 2).min(chars));
        }
        let raw = text.slice(start..end).to_string();
        let mut tabs = Vec::new();
        let mut display = String::with_capacity(raw.len());
        for (ix, c) in raw.char_indices() {
            if c == '\t' {
                tabs.push(ix);
                display.push_str(&" ".repeat(TAB));
            } else {
                display.push(c);
            }
        }
        Self {
            start,
            end,
            display,
            tabs,
            skip: skipped,
        }
    }

    /// Where a byte of the text (counted from `start`) is in `display`.
    fn to_display(&self, index: usize) -> usize {
        index + (TAB - 1) * self.tabs.partition_point(|&tab| tab < index)
    }

    /// The byte of the text (counted from `start`) at a place in `display`.
    fn to_text(&self, display: usize) -> usize {
        let mut extra = 0;
        for &tab in &self.tabs {
            let at = tab + extra;
            if display <= at {
                break;
            }
            if display < at + TAB {
                return if display - at > TAB / 2 { tab + 1 } else { tab };
            }
            extra += TAB - 1;
        }
        display - extra
    }
}

// ---- finding ----

/// Finds `query` as it is typed: capitals in it make it tell them apart.
fn finder(query: &str) -> Option<Regex> {
    let ignore_case = !query.chars().any(char::is_uppercase);
    RegexBuilder::new(&regex::escape(query)).case_insensitive(ignore_case).unicode(false).build().ok()
}

/// Calls `found` with the start of each match in `range`, in order, until it
/// returns false. Returns false when `cancel` stopped it.
fn scan(text: &Rope, query: &str, range: Range<usize>, cancel: &AtomicBool, mut found: impl FnMut(usize) -> bool) -> bool {
    let Some(finder) = finder(query).filter(|_| !query.is_empty() && !range.is_empty()) else {
        return true;
    };
    let (chunks, mut chunk_start) = text.chunks_at(range.start);
    // The end of the last chunk is kept, for matches that cross into the next.
    let mut window: Vec<u8> = Vec::new();
    let mut window_start = range.start;
    for chunk in chunks {
        if cancel.load(Ordering::Relaxed) {
            return false;
        }
        let chunk_end = chunk_start + chunk.len();
        let from = range.start.max(chunk_start) - chunk_start;
        let to = range.end.min(chunk_end).saturating_sub(chunk_start);
        if from < to {
            let drop = window.len().saturating_sub(query.len() - 1);
            window.drain(..drop);
            window_start += drop;
            window.extend_from_slice(&chunk.as_bytes()[from..to]);
            for hit in finder.find_iter(&window) {
                if !found(window_start + hit.start()) {
                    return true;
                }
            }
        }
        chunk_start = chunk_end;
        if chunk_end >= range.end {
            break;
        }
    }
    true
}

/// How many matches the text has. None when cancelled.
pub fn count_matches(text: &Rope, query: &str, cancel: &AtomicBool) -> Option<usize> {
    let mut count = 0;
    scan(text, query, 0..text.len(), cancel, |_| {
        count += 1;
        true
    })
    .then_some(count)
}

/// The first match at or after `from`, or the last one before it, wrapping around.
pub fn find(text: &Rope, query: &str, from: usize, forward: bool, cancel: &AtomicBool) -> Option<usize> {
    let len = text.len();
    let from = from.min(len);
    let first = |range: Range<usize>| {
        let mut hit = None;
        scan(text, query, range, cancel, |at| {
            hit = Some(at);
            false
        });
        hit
    };
    let last = |range: Range<usize>| {
        let mut hit = None;
        scan(text, query, range, cancel, |at| {
            hit = Some(at);
            true
        });
        hit
    };
    if forward {
        first(from..len).or_else(|| first(0..(from + query.len()).min(len)))
    } else {
        last(0..from).or_else(|| last(from..len))
    }
}

#[cfg(test)]
mod tests {
    use super::*;

    #[test]
    fn rows_turn_tabs_into_spaces_and_back() {
        let text = Rope::from("a\tb\tc\nnext");
        let row = Row::new(&text, 0, 0, 100);
        assert_eq!(row.display, "a    b    c");
        assert_eq!(row.to_display(2), 5);
        assert_eq!(row.to_text(5), 2);
        assert_eq!(row.to_text(2), 1);
        assert_eq!(row.end, 5);
        assert_eq!(line_end(&Rope::from("one\r\ntwo"), 0), 3);
    }

    #[test]
    fn long_lines_lay_out_only_what_is_on_screen() {
        let text = Rope::from("x".repeat(LONG_LINE * 3));
        let row = Row::new(&text, 0, 100, 10);
        assert_eq!(row.start, 100);
        assert_eq!(row.display.len(), 12);
        assert_eq!(row.skip, 100);
        // A click there lands on the right character.
        let mut big = BigText::new(text);
        big.click(0, 5, 100, 10, 1, false);
        assert_eq!(big.selection(), 105..105);
        assert_eq!(big.cursor_column(), 105);
        big.step(Move::End, false);
        assert_eq!(big.cursor_column(), LONG_LINE * 3);
    }

    #[test]
    fn search_finds_matches_across_chunks_and_wraps_around() {
        let body = "lorem ipsum ".repeat(5000) + "Needle" + &" dolor".repeat(5000);
        let text = Rope::from(body.as_str());
        let stop = AtomicBool::new(false);
        let at = body.find("Needle").unwrap();
        assert_eq!(find(&text, "needle", 0, true, &stop), Some(at));
        assert_eq!(find(&text, "needle", at + 1, true, &stop), Some(at));
        assert_eq!(find(&text, "Needle", text.len(), false, &stop), Some(at));
        assert_eq!(find(&text, "NEEDLE", 0, true, &stop), None);
        assert_eq!(count_matches(&text, "ipsum", &stop), Some(5000));
        assert_eq!(count_matches(&text, "dolor ", &stop), Some(4999));
        assert_eq!(count_matches(&text, "ipsum", &AtomicBool::new(true)), None);
    }

    #[test]
    fn keys_move_and_edit() {
        let mut big = BigText::from_text("one two\r\nthree\n\tfour");
        assert_eq!((big.lines(), big.dirty()), (3, false));
        big.step(Move::WordRight, false);
        assert_eq!(big.cursor_position(), (0, 3));
        big.step(Move::LineEnd, true);
        assert_eq!(big.selected_text(), " two");
        // A Windows line break is one step.
        big.step(Move::Right, false);
        big.step(Move::Right, false);
        assert_eq!(big.cursor_position(), (1, 0));
        big.step(Move::Left, false);
        assert_eq!(big.cursor_position(), (0, 7));
        // Down keeps to the column, and a tab is four of them.
        big.step(Move::Down, false);
        assert_eq!(big.cursor_position(), (1, 5));
        big.step(Move::Down, false);
        assert_eq!((big.cursor_position(), big.cursor_column()), ((2, 4), 7));
        big.step(Move::Up, false);
        big.step(Move::Up, false);
        assert_eq!(big.cursor_position(), (0, 7));
        big.step(Move::PageDown(40), true);
        assert_eq!(big.cursor_position().0, 2);
        big.step(Move::Start, false);

        // Typing joins up for undo. A paste stands alone.
        for c in ["a", "b", "c"] {
            big.insert(c, true);
        }
        big.insert("XY", false);
        assert_eq!(big.text().to_string(), "abcXYone two\r\nthree\n\tfour");
        assert!(big.dirty());
        big.undo();
        big.undo();
        assert_eq!(big.text().to_string(), "one two\r\nthree\n\tfour");
        assert!(!big.can_undo() && big.can_redo());
        big.redo();
        assert_eq!(big.text().to_string(), "abcone two\r\nthree\n\tfour");
        big.delete(Delete::Back);
        big.delete(Delete::WordForward);
        assert_eq!(big.text().to_string(), "ab two\r\nthree\n\tfour");
        big.step(Move::LineEnd, false);
        big.delete(Delete::Forward);
        assert_eq!(big.text().to_string(), "ab twothree\n\tfour");
        big.delete(Delete::LineBack);
        assert_eq!(big.text().to_string(), "three\n\tfour");
        big.select_all();
        assert_eq!(big.cut().as_deref(), Some("three\n\tfour"));
        assert!(big.is_empty() && big.cut().is_none());
        big.undo();
        let changes = big.changes();
        big.mark_saved(changes);
        assert!(!big.dirty());

        // A tool's change keeps the selection, or the cursor for a whole file.
        big.go_to_line(2);
        big.replace_range(0..5, "3");
        assert_eq!((big.selected_text().as_str(), big.text().to_string().as_str()), ("3", "3\n\tfour"));
        big.go_to_line(9);
        let len = big.len();
        big.replace_range(0..len, "all new");
        assert_eq!(big.selection(), 2..2);
    }

    #[test]
    fn the_mouse_picks_words_and_lines() {
        let mut big = BigText::from_text("héllo wörld\n\tsecond line\nlast");
        big.click(0, 7, 0, 80, 1, false);
        assert_eq!(big.cursor_position(), (0, 7));
        big.click(0, 7, 0, 80, 2, false);
        assert_eq!(big.selected_text(), "wörld");
        big.click(1, 0, 0, 80, 3, false);
        assert_eq!(big.selected_text(), "\tsecond line\n");
        big.click(2, 1, 0, 80, 3, false);
        assert_eq!(big.selected_text(), "last");
        // In a tab, the nearer side wins.
        big.click(1, 1, 0, 80, 1, false);
        assert_eq!(big.cursor_position(), (1, 0));
        big.click(1, 3, 0, 80, 1, false);
        assert_eq!(big.cursor_position(), (1, 1));
        big.drag(1, 10, 0, 80);
        assert_eq!(big.selected_text(), "second");
        big.click(9, 0, 0, 80, 1, true);
        assert_eq!(big.selected_text(), "second line\nlast");
    }

    #[test]
    fn rows_say_what_is_selected_and_found() {
        let mut big = BigText::from_text("ünï one\n\tone two\nthree");
        big.click(0, 4, 0, 80, 1, false);
        big.click(1, 7, 0, 80, 1, true);
        let rows = big.rows(0, 10, 0, 80, Some("ONE"));
        assert_eq!(rows.len(), 3);
        assert_eq!(rows[0].text, "ünï one");
        assert_eq!((rows[0].selected, rows[0].break_selected, rows[0].caret), (Some((4, 7)), true, None));
        assert_eq!(rows[0].hits, vec![]);
        assert_eq!(rows[1].text, "    one two");
        assert_eq!((rows[1].selected, rows[1].break_selected, rows[1].caret), (Some((0, 7)), false, Some(7)));
        assert_eq!(rows[2].selected, None);
        let rows = big.rows(1, 1, 0, 80, Some("one"));
        assert_eq!((rows.len(), rows[0].line), (1, 1));
        assert_eq!(rows[0].hits, vec![(4, 7)]);
        assert!(big.rows(5, 3, 0, 80, None).is_empty());
    }

    #[test]
    fn big_files_are_read_and_written_in_pieces() {
        let dir = tempfile::tempdir().unwrap();
        let path = dir.path().join("app.log");
        let body = "a line of the log\n".repeat(50_000);
        std::fs::write(&path, &body).unwrap();
        let mut big = BigText::read(&path, u64::MAX).unwrap();
        assert_eq!((big.len(), big.lines()), (body.len(), 50_001));
        big.step(Move::End, false);
        big.insert("the end", true);
        write(&dir.path().join("copy.log"), big.text()).unwrap();
        assert_eq!(std::fs::read_to_string(dir.path().join("copy.log")).unwrap(), body + "the end");
        std::fs::write(&path, [b'a', 0, b'b']).unwrap();
        assert!(BigText::read(&path, u64::MAX).is_err());
        std::fs::write(&path, [b'a', 0xff, b'b']).unwrap();
        assert!(BigText::read(&path, u64::MAX).is_err());
    }
}
