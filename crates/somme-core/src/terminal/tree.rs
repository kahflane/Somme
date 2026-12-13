//! The files beside the terminals, as an editor's file tree shows them: what
//! a folder holds, in the order shown, and where a download may be saved.
//! The tree itself is drawn by the app.

use std::path::{Path, PathBuf};

use super::disk::{Disk, Entry};

/// A folder with more names than this shows only the first ones.
pub const MAX_ENTRIES: usize = 5_000;
/// Names hidden from the tree, as most editors hide them.
pub const HIDDEN: &[&str] = &[".git", ".hg", ".svn", ".DS_Store", "Thumbs.db"];

/// What `dir` holds, as the tree shows it. None when it can't be read.
pub fn read(disk: &Disk, dir: &Path) -> Option<Vec<Entry>> {
    let mut entries = disk.list(dir, MAX_ENTRIES, |name| !HIDDEN.contains(&name))?;
    sort(&mut entries);
    Some(entries)
}

/// Folders first, then files, each by name whatever the case.
pub fn sort(entries: &mut [Entry]) {
    entries.sort_by_cached_key(|entry| (!entry.dir, entry.name.to_lowercase()));
}

/// Why a typed name can't be a file's name, or None when it can.
pub fn bad_name(name: &str) -> Option<&'static str> {
    (name == "." || name == ".." || name.contains(['/', '\\', '\0'])).then_some("A name can't hold / or \\, or be . or ..")
}

/// `dir/name`, or `dir/name (2)` and on when that is taken.
pub fn free_path(dir: &Path, name: &str) -> PathBuf {
    let first = dir.join(name);
    if !first.exists() {
        return first;
    }
    let (stem, ext) = match name.rsplit_once('.') {
        Some((stem, ext)) if !stem.is_empty() => (stem.to_owned(), format!(".{ext}")),
        _ => (name.to_owned(), String::new()),
    };
    (2..).map(|n| dir.join(format!("{stem} ({n}){ext}"))).find(|path| !path.exists()).unwrap_or(first)
}

/// Saves a copy of a server's file in Downloads, under a name that is free.
/// Returns where it is.
pub fn download(disk: &Disk, path: &Path) -> Result<PathBuf, String> {
    let downloads = dirs::download_dir().or_else(dirs::home_dir).ok_or("There is no Downloads folder.")?;
    let name = path.file_name().map_or_else(|| "download".to_owned(), |name| name.to_string_lossy().into_owned());
    let local = free_path(&downloads, &name);
    disk.download(path, &local).map_err(|err| err.to_string())?;
    Ok(local)
}

#[cfg(test)]
mod tests {
    use super::*;

    fn entry(name: &str, dir: bool) -> Entry {
        Entry { name: name.to_owned(), dir, runnable: false }
    }

    #[test]
    fn folders_come_first_then_names_whatever_the_case() {
        let mut entries = vec![entry("b.txt", false), entry("src", true), entry("A.md", false), entry(".github", true)];
        sort(&mut entries);
        let names: Vec<&str> = entries.iter().map(|entry| entry.name.as_str()).collect();
        assert_eq!(names, [".github", "src", "A.md", "b.txt"]);
    }

    #[test]
    fn downloads_never_replace_a_file() {
        let dir = tempfile::tempdir().unwrap();
        assert_eq!(free_path(dir.path(), "notes.txt"), dir.path().join("notes.txt"));
        std::fs::write(dir.path().join("notes.txt"), "").unwrap();
        assert_eq!(free_path(dir.path(), "notes.txt"), dir.path().join("notes (2).txt"));
        std::fs::write(dir.path().join("notes (2).txt"), "").unwrap();
        assert_eq!(free_path(dir.path(), "notes.txt"), dir.path().join("notes (3).txt"));
        std::fs::write(dir.path().join(".env"), "").unwrap();
        assert_eq!(free_path(dir.path(), ".env"), dir.path().join(".env (2)"));
    }

    #[test]
    fn a_folder_is_read_without_the_hidden_names() {
        let dir = tempfile::tempdir().unwrap();
        std::fs::create_dir(dir.path().join(".git")).unwrap();
        std::fs::create_dir(dir.path().join("src")).unwrap();
        std::fs::write(dir.path().join("README.md"), "").unwrap();
        std::fs::write(dir.path().join(".DS_Store"), "").unwrap();
        let names: Vec<String> = read(&Disk::Local, dir.path()).unwrap().into_iter().map(|entry| entry.name).collect();
        assert_eq!(names, ["src", "README.md"]);
        assert!(read(&Disk::Local, &dir.path().join("gone")).is_none());
    }

    #[test]
    fn names_with_a_slash_are_refused() {
        assert!(bad_name("a/b").is_some());
        assert!(bad_name("..").is_some());
        assert!(bad_name("notes.txt").is_none());
    }
}
