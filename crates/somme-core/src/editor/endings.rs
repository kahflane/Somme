//! Line endings. Most files use one kind on every line. A few mix them, and
//! saving such a file must not rewrite the lines nobody touched, or git
//! shows the whole file as changed.

use std::time::{Duration, Instant};

use similar::{Algorithm, DiffOp};

/// A line and what ends it: `\r\n`, `\n`, `\r`, or nothing for a last line
/// with no ending.
fn lines(text: &str) -> Vec<(&str, &str)> {
    let bytes = text.as_bytes();
    let mut out = Vec::new();
    let (mut start, mut at) = (0, 0);
    while at < bytes.len() {
        let len = match bytes[at] {
            b'\r' if bytes.get(at + 1) == Some(&b'\n') => 2,
            b'\r' | b'\n' => 1,
            _ => {
                at += 1;
                continue;
            }
        };
        out.push((&text[start..at], &text[at..at + len]));
        at += len;
        start = at;
    }
    if start < bytes.len() {
        out.push((&text[start..], ""));
    }
    out
}

/// Whether the lines of `text` end in more than one way.
pub fn mixed(text: &str) -> bool {
    let mut seen: Option<&str> = None;
    for (_, end) in lines(text) {
        if end.is_empty() {
            continue;
        }
        match seen {
            None => seen = Some(end),
            Some(first) if first != end => return true,
            Some(_) => {}
        }
    }
    false
}

/// `edited` with the endings `original` had: a line that was not touched
/// keeps its own, and a new or changed line ends like the line before it.
/// `edited` comes from the editor, which gives every line the same ending.
/// When `original` uses one kind of ending, `edited` comes back as it is.
pub fn keep(original: &str, edited: &str) -> String {
    if !mixed(original) {
        return edited.to_owned();
    }
    let old = lines(original);
    let new = lines(edited);
    let old_text: Vec<&str> = old.iter().map(|(line, _)| *line).collect();
    let new_text: Vec<&str> = new.iter().map(|(line, _)| *line).collect();
    // A huge file must not hold the save up: past the deadline the match is
    // rougher, never wrong.
    let deadline = Instant::now() + Duration::from_millis(1500);
    let ops = similar::capture_diff_slices_deadline(Algorithm::Myers, &old_text, &new_text, Some(deadline));

    let mut ends: Vec<Option<&str>> = vec![None; new.len()];
    for op in ops {
        if let DiffOp::Equal { old_index, new_index, len } = op {
            for step in 0..len {
                let end = old[old_index + step].1;
                if !end.is_empty() {
                    ends[new_index + step] = Some(end);
                }
            }
        }
    }
    // The most used ending is for new lines with nothing before them.
    let most = ["\r", "\r\n", "\n"]
        .into_iter()
        .max_by_key(|kind| old.iter().filter(|(_, end)| end == kind).count())
        .unwrap_or("\n");

    let mut out = String::with_capacity(edited.len() + new.len());
    let mut before = most;
    for (at, (line, end)) in new.iter().enumerate() {
        out.push_str(line);
        // A last line with no ending stays that way.
        if end.is_empty() {
            continue;
        }
        let end = ends[at].unwrap_or(before);
        out.push_str(end);
        before = end;
    }
    out
}

#[cfg(test)]
mod tests {
    use super::*;

    #[test]
    fn one_kind_of_ending_is_not_mixed() {
        assert!(!mixed(""));
        assert!(!mixed("a\nb\n"));
        assert!(!mixed("a\r\nb\r\nc"));
        assert!(mixed("a\r\nb\nc"));
        assert!(mixed("a\rb\n"));
    }

    #[test]
    fn untouched_lines_keep_their_own_ending() {
        let original = "one\r\ntwo\nthree\r\nfour\n";
        // The editor hands every line back with the same ending.
        assert_eq!(keep(original, "one\ntwo\nthree\nfour\n"), original);
        assert_eq!(keep(original, "one\ntwo\nTHREE\nfour\n"), "one\r\ntwo\nTHREE\nfour\n");
        assert_eq!(keep(original, "one\nnew\ntwo\nthree\nfour\n"), "one\r\nnew\r\ntwo\nthree\r\nfour\n");
        assert_eq!(keep(original, "two\nthree\nfour"), "two\nthree\r\nfour");
        assert_eq!(keep(original, "zero\none\ntwo\nthree\nfour\n"), "zero\none\r\ntwo\nthree\r\nfour\n");
    }

    #[test]
    fn a_file_with_one_kind_comes_back_as_the_editor_gave_it() {
        assert_eq!(keep("a\r\nb\r\n", "a\r\nB\r\nc\r\n"), "a\r\nB\r\nc\r\n");
        assert_eq!(keep("a\nb", "a\nb\n"), "a\nb\n");
    }

    #[test]
    fn old_mac_endings_are_kept_too() {
        assert_eq!(keep("a\rb\nc\r", "a\nb\nx\nc\n"), "a\rb\nx\nc\r");
    }
}
