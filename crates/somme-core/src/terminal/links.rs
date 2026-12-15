//! File and folder names in command output. Hovering one underlines it; a
//! click goes into the folder, or opens the file.

use std::ops::Range;
use std::path::{Path, PathBuf};

use alacritty_terminal::grid::Dimensions as _;
use alacritty_terminal::index::{Column, Line};
use alacritty_terminal::term::Term;
use alacritty_terminal::term::cell::Flags;

use crate::terminal::blocks::Block;
use crate::terminal::complete;
use crate::terminal::disk::Disk;
use crate::terminal::pick;
use crate::terminal::session::{Listener, State};

/// Words on each side of the hovered one that may join it, for names with spaces.
const JOIN_WORDS: usize = 2;
/// Longer text is not looked up.
const MAX_NAME: usize = 1024;
/// Commands whose output lists the folders named in their arguments.
const LISTERS: &[&str] = &["ls", "ll", "la", "l", "eza", "exa", "lsd", "tree"];

/// A name in a block's output that is a real file or folder.
#[derive(Clone, Debug, PartialEq, Eq)]
pub struct PathLink {
    /// Columns it covers.
    pub columns: Range<usize>,
    pub path: PathBuf,
    pub dir: bool,
}

/// Text that may name a file, and the columns it covers.
#[derive(Clone, Debug, PartialEq, Eq)]
struct Candidate {
    text: String,
    columns: Range<usize>,
}

/// What may be a name at one place in the output, ready to be checked on
/// the disk.
#[derive(Clone, Debug, PartialEq, Eq)]
pub struct Lookup {
    /// The column where the word under the mouse starts. Moving inside the
    /// word needs no new look.
    pub word_start: usize,
    candidates: Vec<Candidate>,
    bases: Vec<PathBuf>,
}

/// A row's characters: column, character, and how many columns it takes.
pub(crate) type Row = Vec<(usize, char, usize)>;

/// What may name a file at `column` of a block's output. `line` counts the
/// rows shown, from the block's first.
pub fn lookup(state: &State, block: u64, line: u32, column: u32) -> Option<Lookup> {
    let blocks = state.blocks.as_ref()?;
    let entry = blocks.list.iter().find(|entry| entry.id == block)?;
    if line as usize >= entry.rows() {
        return None;
    }
    let (word_start, candidates) = candidates(&row(entry, entry.first_line() + line as i32)?, column as usize)?;
    let bases = bases(entry.cwd.as_deref()?, &entry.command, blocks.home.as_deref());
    Some(Lookup { word_start, candidates, bases })
}

/// A web address at `column`: its columns and the address. In a block's
/// output, or with no block, on the screen a program fills. Only http and
/// https: a click opens it in the browser. A link a program made, with
/// OSC 8, comes before the text.
pub fn url_at(state: &State, block: Option<u64>, line: u32, column: u32) -> Option<(Range<usize>, String)> {
    let (term, line) = match block {
        Some(block) => {
            let entry = state.blocks.as_ref()?.list.iter().find(|entry| entry.id == block)?;
            if line as usize >= entry.rows() {
                return None;
            }
            (&entry.term, entry.first_line() + line as i32)
        }
        None => {
            let term = state.term();
            (term, Line(line as i32 - term.grid().history_size() as i32))
        }
    };
    made_link(term, line, column as usize).or_else(|| url_in(&grid_row(term, line)?, column as usize))
}

/// The web address of a link a program made, with OSC 8, at `column`, and
/// the columns that share it.
fn made_link(term: &Term<Listener>, line: Line, column: usize) -> Option<(Range<usize>, String)> {
    let grid = term.grid();
    if line < grid.topmost_line() || line > grid.bottommost_line() || column >= grid.columns() {
        return None;
    }
    let cells = &grid[line];
    let link = cells[Column(column)].hyperlink()?;
    let uri = link.uri();
    if !(uri.starts_with("https://") || uri.starts_with("http://")) {
        return None;
    }
    let same = |at: usize| cells[Column(at)].hyperlink().as_ref() == Some(&link);
    let mut start = column;
    while start > 0 && same(start - 1) {
        start -= 1;
    }
    let mut end = column + 1;
    while end < grid.columns() && same(end) {
        end += 1;
    }
    Some((start..end, uri.to_owned()))
}

/// Every web address on a row, by the columns it covers.
pub(crate) fn urls_in(row: &Row) -> Vec<Range<usize>> {
    let mut found = Vec::new();
    let mut i = 0;
    while i < row.len() {
        let starts = |scheme: &str| row[i..].iter().map(|(_, ch, _)| *ch).take(scheme.len()).eq(scheme.chars());
        if (row[i].1 == 'h') && (starts("https://") || starts("http://")) {
            if let Some((columns, _)) = url_in(row, row[i].0) {
                let end = columns.end;
                found.push(columns);
                // On past it.
                while i < row.len() && row[i].0 < end {
                    i += 1;
                }
                continue;
            }
        }
        i += 1;
    }
    found
}

/// The web address around `column` of a row, if one is there.
fn url_in(row: &Row, column: usize) -> Option<(Range<usize>, String)> {
    let at = row.iter().rposition(|(start, _, _)| *start <= column)?;
    let stop = |ch: char| ch.is_whitespace() || matches!(ch, '"' | '\'' | '`' | '<' | '>');
    if stop(row[at].1) {
        return None;
    }
    let mut first = at;
    while first > 0 && !stop(row[first - 1].1) {
        first -= 1;
    }
    let mut last = at;
    while last + 1 < row.len() && !stop(row[last + 1].1) {
        last += 1;
    }
    let text: String = row[first..=last].iter().map(|(_, ch, _)| *ch).collect();
    // An address starts at its scheme, maybe after a bracket or a word.
    let begin = text.find("https://").or_else(|| text.find("http://"))?;
    let mut url = &text[begin..];
    // Punctuation after an address in a sentence is not part of it, and
    // neither is a closing bracket that has no opening one inside it.
    loop {
        let trimmed = url.trim_end_matches(['.', ',', ';', ':', '!', '?']);
        let trimmed = match trimmed.chars().last() {
            Some(close @ (')' | ']' | '}')) => {
                let open = match close {
                    ')' => '(',
                    ']' => '[',
                    _ => '{',
                };
                if trimmed.matches(open).count() < trimmed.matches(close).count() { &trimmed[..trimmed.len() - 1] } else { trimmed }
            }
            _ => trimmed,
        };
        if trimmed.len() == url.len() {
            break;
        }
        url = trimmed;
    }
    if url.len() <= "https://".len() || url.len() > 4096 {
        return None;
    }
    // From characters back to columns.
    let start_char = text[..begin].chars().count();
    let end_char = start_char + url.chars().count();
    let first_cell = first + start_char;
    let last_cell = first + end_char - 1;
    if at < first_cell || at > last_cell {
        return None;
    }
    let columns = row[first_cell].0..row[last_cell].0 + row[last_cell].2;
    Some((columns, url.to_owned()))
}

/// The name that is on the disk, if one is. Slow: the path can sit on a slow
/// network drive or a server.
pub fn check(lookup: &Lookup, disk: &Disk) -> Option<PathLink> {
    find(&lookup.candidates, &lookup.bases, disk).map(|(columns, path, dir)| PathLink { columns, path, dir })
}

/// The command that goes into a linked folder. Short and readable when the
/// folder is under the shell's own.
pub fn cd_command(path: &Path, cwd: Option<&Path>) -> String {
    let relative = cwd.and_then(|cwd| path.strip_prefix(cwd).ok()).filter(|relative| !relative.as_os_str().is_empty());
    let quoting = complete::Quoting::in_dir(cwd.unwrap_or(path));
    format!("cd {}", pick::cd_target(&relative.unwrap_or(path).to_string_lossy(), quoting))
}

/// The characters on one output row.
fn row(block: &Block, line: Line) -> Option<Row> {
    grid_row(&block.term, line)
}

fn grid_row(term: &Term<Listener>, line: Line) -> Option<Row> {
    let grid = term.grid();
    if line < grid.topmost_line() || line > grid.bottommost_line() {
        return None;
    }
    let cells = &grid[line];
    let spacer = Flags::WIDE_CHAR_SPACER | Flags::LEADING_WIDE_CHAR_SPACER;
    Some(
        (0..grid.columns())
            .map(|column| (column, &cells[Column(column)]))
            .filter(|(_, cell)| !cell.flags.intersects(spacer))
            .map(|(column, cell)| (column, cell.c, if cell.flags.contains(Flags::WIDE_CHAR) { 2 } else { 1 }))
            .collect(),
    )
}

/// Text around `column` that may name a file, longest first: the word under the
/// mouse, and that word joined to its neighbours for names with spaces. Also
/// gives the column where the hovered word starts.
fn candidates(row: &Row, column: usize) -> Option<(usize, Vec<Candidate>)> {
    let at = row.iter().rposition(|(start, _, _)| *start <= column)?;
    if row[at].1.is_whitespace() {
        return None;
    }
    let mut words: Vec<Range<usize>> = Vec::new();
    for (i, (_, ch, _)) in row.iter().enumerate() {
        match words.last_mut() {
            _ if ch.is_whitespace() => {}
            Some(word) if word.end == i => word.end = i + 1,
            _ => words.push(i..i + 1),
        }
    }
    let hovered = words.iter().position(|word| word.contains(&at))?;
    // Joins only across single spaces: columns of output are padded wider.
    let joins = |from: usize, to: usize| (from..to).all(|i| words[i + 1].start == words[i].end + 1);
    let mut found = Vec::new();
    for left in hovered.saturating_sub(JOIN_WORDS)..=hovered {
        for right in hovered..=(hovered + JOIN_WORDS).min(words.len() - 1) {
            if !joins(left, right) {
                continue;
            }
            let span = words[left].start..words[right].end;
            let chars: Vec<char> = row[span.clone()].iter().map(|(_, ch, _)| *ch).collect();
            let name = trim_name(&chars);
            if name.is_empty() || name.len() > MAX_NAME {
                continue;
            }
            let (first, last) = (row[span.start + name.start], row[span.start + name.end - 1]);
            let text: String = chars[name].iter().collect();
            if complete::can_escape(&text) && !found.iter().any(|c: &Candidate| c.text == text) {
                found.push(Candidate {
                    text,
                    columns: first.0..last.0 + last.2,
                });
            }
        }
    }
    found.sort_by_key(|candidate| std::cmp::Reverse(candidate.text.chars().count()));
    Some((row[words[hovered].start].0, found))
}

/// The part of a word that may be a path: without quotes or brackets around it,
/// sentence marks after it, or a `:line:column` ending.
fn trim_name(chars: &[char]) -> Range<usize> {
    let (mut start, mut end) = (0, chars.len());
    while start < end && "'\"`([{<".contains(chars[start]) {
        start += 1;
    }
    loop {
        let before = end;
        while end > start && "'\"`)]}>,;:".contains(chars[end - 1]) {
            end -= 1;
        }
        let digits = chars[start..end].iter().rev().take_while(|ch| ch.is_ascii_digit()).count();
        if digits > 0 && end - digits > start && chars[end - digits - 1] == ':' {
            end -= digits + 1;
        }
        // A full stop ends a sentence, but `.` and `..` are folders.
        if end > start && chars[end - 1] == '.' && chars[start..end].iter().any(|ch| *ch != '.') {
            end -= 1;
        }
        if end == before {
            return start..end;
        }
    }
}

/// Folders a relative name is looked up in: where the command ran, and for
/// `ls` and the like, the folders it listed.
fn bases(cwd: &Path, command: &str, home: Option<&Path>) -> Vec<PathBuf> {
    let mut bases = vec![cwd.to_path_buf()];
    let mut words = command.split_whitespace();
    let program = words.next().unwrap_or_default();
    if LISTERS.contains(&program.rsplit('/').next().unwrap_or_default()) {
        for word in words.filter(|word| !word.starts_with('-')) {
            let word = word.trim_matches(['\'', '"']);
            if let Some(path) = resolve(word, cwd, home) {
                bases.push(path);
            }
        }
    }
    bases
}

fn resolve(text: &str, base: &Path, home: Option<&Path>) -> Option<PathBuf> {
    if text == "~" {
        return home.map(Path::to_path_buf);
    }
    if let Some(rest) = text.strip_prefix("~/") {
        return home.map(|home| home.join(rest));
    }
    Some(base.join(text))
}

/// The first candidate that is on disk, with its columns and whether it is a folder.
fn find(candidates: &[Candidate], bases: &[PathBuf], disk: &Disk) -> Option<(Range<usize>, PathBuf, bool)> {
    let home = disk.home();
    let mut seen = Vec::new();
    for candidate in candidates {
        for base in bases {
            let Some(path) = resolve(&candidate.text, base, home.as_deref()) else { continue };
            if seen.contains(&path) {
                continue;
            }
            if let Some(dir) = disk.is_dir(&path) {
                return Some((candidate.columns.clone(), path, dir));
            }
            seen.push(path);
        }
    }
    None
}

#[cfg(test)]
mod tests {
    use alacritty_terminal::term::Config;
    use alacritty_terminal::vte::ansi::Processor;

    use super::*;
    use crate::terminal::session::GridSize;

    fn term_with(text: &str) -> Term<Listener> {
        let size = GridSize { columns: 40, lines: 4, ..GridSize::default() };
        let mut term = Term::new(Config::default(), &size, Listener::default());
        let mut parser: Processor = Processor::new();
        parser.advance(&mut term, text.as_bytes());
        term
    }

    #[test]
    fn a_link_a_program_made_opens_its_address() {
        // "see the run" links to the address, as Claude Code writes links.
        let term = term_with("go: \x1b]8;;https://example.com/run/7\x1b\\see the run\x1b]8;;\x1b\\ ok");
        assert_eq!(made_link(&term, Line(0), 6), Some((4..15, "https://example.com/run/7".into())));
        assert_eq!(made_link(&term, Line(0), 16), None);
        assert_eq!(made_link(&term, Line(0), 1), None);
        // Only web addresses.
        let term = term_with("\x1b]8;;file:///etc/hosts\x1b\\hosts\x1b]8;;\x1b\\");
        assert_eq!(made_link(&term, Line(0), 1), None);
    }

    fn row(text: &str) -> Row {
        text.chars().enumerate().map(|(i, ch)| (i, ch, 1)).collect()
    }

    fn texts(text: &str, column: usize) -> Vec<String> {
        candidates(&row(text), column)
            .map(|(_, found)| found.into_iter().map(|c| c.text).collect())
            .unwrap_or_default()
    }

    #[test]
    fn trims_quotes_marks_and_line_numbers() {
        let trimmed = |text: &str| {
            let chars: Vec<char> = text.chars().collect();
            chars[trim_name(&chars)].iter().collect::<String>()
        };
        assert_eq!(trimmed("'My Files'"), "My Files");
        assert_eq!(trimmed("src/main.rs:12:5"), "src/main.rs");
        assert_eq!(trimmed("(README.md)."), "README.md");
        assert_eq!(trimmed(".."), "..");
        assert_eq!(trimmed("lib.rs:"), "lib.rs");
    }

    #[test]
    fn joins_words_only_across_single_spaces() {
        // Hovering "My": up to two words each side.
        let found = texts("Oct 17 12:20 My Files", 13);
        assert_eq!(found[0], "17 12:20 My Files");
        assert!(found.contains(&"My Files".to_owned()));
        assert!(found.contains(&"My".to_owned()));
        assert!(!found.iter().any(|text| text.contains("Oct")));
        let found = texts("staff    846 fly.toml", 14);
        assert!(found.contains(&"fly.toml".to_owned()));
        assert!(!found.iter().any(|text| text.contains("staff")));
        assert!(texts("a  b", 1).is_empty());
    }

    #[test]
    fn columns_follow_wide_characters() {
        let row: Row = vec![(0, '日', 2), (2, '.', 1), (3, 't', 1), (4, ' ', 1), (5, 'x', 1)];
        let (start, found) = candidates(&row, 1).unwrap();
        assert_eq!(start, 0);
        let name = found.iter().find(|c| c.text == "日.t").unwrap();
        assert_eq!(name.columns, 0..4);
    }

    #[test]
    fn cd_is_short_under_the_current_folder() {
        assert_eq!(cd_command(Path::new("/a/b/my docs"), Some(Path::new("/a/b"))), "cd my\\ docs");
        assert_eq!(cd_command(Path::new("/a/b"), Some(Path::new("/a/b"))), "cd /a/b");
        assert_eq!(cd_command(Path::new("/etc"), Some(Path::new("/a/b"))), "cd /etc");
        assert_eq!(cd_command(Path::new("/a/b/-x"), Some(Path::new("/a/b"))), "cd ./-x");
    }

    #[test]
    fn finds_names_in_the_listed_folder() {
        let dir = std::env::temp_dir().join(format!("somme-links-{}", std::process::id()));
        std::fs::create_dir_all(dir.join("sub/inner")).unwrap();
        std::fs::write(dir.join("sub/notes.txt"), "").unwrap();
        let bases = bases(&dir, "ls -l sub", None);
        let (_, found) = candidates(&row("-rw-r--r-- 1 me staff 0 notes.txt"), 26).unwrap();
        let hit = find(&found, &bases, &Disk::Local);
        let missing = find(&candidates(&row("nothing-here"), 2).unwrap().1, &bases, &Disk::Local);
        let folder = find(&candidates(&row("inner"), 2).unwrap().1, &bases, &Disk::Local);
        std::fs::remove_dir_all(&dir).unwrap();
        assert_eq!(hit, Some((24..33, dir.join("sub/notes.txt"), false)));
        assert_eq!(missing, None);
        assert!(folder.is_some_and(|(_, _, dir)| dir));
    }

    #[test]
    fn web_addresses_are_found_without_what_is_around_them() {
        let row = |text: &str| -> Row { text.chars().enumerate().map(|(i, ch)| (i, ch, 1)).collect() };
        let line = "See https://example.com/a?b=1, or (http://x.test/y) now.";
        let (columns, url) = url_in(&row(line), 8).unwrap();
        assert_eq!(url, "https://example.com/a?b=1");
        assert_eq!(&line[columns], "https://example.com/a?b=1");
        assert_eq!(url_in(&row(line), 35).unwrap().1, "http://x.test/y");
        assert_eq!(url_in(&row("Open https://en.wikipedia.org/wiki/Rust_(language)."), 10).unwrap().1, "https://en.wikipedia.org/wiki/Rust_(language)");
        assert_eq!(url_in(&row(line), 1), None);
        assert_eq!(url_in(&row("ftp://example.com"), 3), None);
        assert_eq!(url_in(&row("\"https://a.test\""), 4).unwrap().1, "https://a.test");
        assert_eq!(urls_in(&row("a https://one.test and http://two.test.")), [2..18, 23..38]);
        assert!(urls_in(&row("no links here, only http words")).is_empty());
    }
}
