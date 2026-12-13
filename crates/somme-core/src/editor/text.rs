//! A file's text for the editor: read whole, on this computer or on a
//! server, and saved back. Files that are not text are refused.

use std::path::Path;

use ropey::Rope;

use crate::editor::big::{self, BigText};
use crate::terminal::disk::{Disk, DiskError};

/// Files bigger than this, or with more lines than [`BIG_LINES`], open in the
/// plain editor made for big files. The code editor slows down on them.
pub const BIG_BYTES: u64 = 8 * 1024 * 1024;
pub const BIG_LINES: usize = 100_000;
/// Room for a file to grow while it is read. It is also all that is read of
/// a file that reports no size, like a device on a server, which may never end.
const GROWTH: u64 = 16 * 1024 * 1024;
/// The most read with sudo when even the file's size is hidden from the user.
const HIDDEN_SIZE_LIMIT: u64 = 512 * 1024 * 1024;

/// A file's text, as [`read`] reads it.
pub enum FileText {
    /// For the code editor.
    Small(String),
    /// For the plain editor made for big files.
    Big(BigText),
}

impl FileText {
    fn sort(text: String) -> Self {
        let lines = memchr::memchr_iter(b'\n', text.as_bytes()).count();
        if text.len() as u64 > BIG_BYTES || lines > BIG_LINES { Self::Big(BigText::from_text(&text)) } else { Self::Small(text) }
    }
}

/// Reads a file as text, of any size. Err says why it can't be edited. Slow
/// for big files and server files: run it in [`Disk::run`].
pub fn read(disk: &Disk, path: &Path) -> Result<FileText, DiskError> {
    let size = disk.size(path)?;
    if disk.is_local() && size > BIG_BYTES {
        return BigText::read(path, size + GROWTH).map(FileText::Big);
    }
    text(disk.read(path, size + GROWTH)?).map(FileText::sort)
}

/// [`read`] as root, with sudo.
pub fn read_as_root(disk: &Disk, path: &Path, password: Option<&str>) -> Result<FileText, DiskError> {
    // Files the user can't read still show their size, unless their folder is closed too.
    let limit = disk.size(path).map_or(HIDDEN_SIZE_LIMIT, |size| size + GROWTH);
    text(disk.read_as_root(path, limit, password)?).map(FileText::sort)
}

/// Writes `text` to `path`.
pub fn write(disk: &Disk, path: &Path, text: &str) -> Result<(), DiskError> {
    disk.write(path, text.as_bytes())
}

/// [`write`] as root, with sudo.
pub fn write_as_root(disk: &Disk, path: &Path, text: &str, password: Option<&str>) -> Result<(), DiskError> {
    disk.write_as_root(path, text.as_bytes(), password)
}

/// Writes a big file's text to `path`. On this computer it goes a piece at
/// a time, so it needs no second copy.
pub fn write_big(disk: &Disk, path: &Path, text: &Rope) -> Result<(), DiskError> {
    if disk.is_local() { big::write(path, text) } else { disk.write(path, text.to_string().as_bytes()) }
}

/// [`write_big`] as root, with sudo.
pub fn write_big_as_root(disk: &Disk, path: &Path, text: &Rope, password: Option<&str>) -> Result<(), DiskError> {
    disk.write_as_root(path, text.to_string().as_bytes(), password)
}

fn text(bytes: Vec<u8>) -> Result<String, DiskError> {
    if bytes.iter().take(8192).any(|byte| *byte == 0) {
        return Err(DiskError::Other("It is not a text file.".into()));
    }
    String::from_utf8(bytes).map_err(|_| DiskError::Other("It is not UTF-8 text.".into()))
}

#[cfg(test)]
mod tests {
    use super::*;

    #[test]
    fn refuses_binary_and_non_utf8_files() {
        let dir = tempfile::tempdir().unwrap();
        std::fs::write(dir.path().join("a.txt"), "hello").unwrap();
        std::fs::write(dir.path().join("b.bin"), [1, 0, 2]).unwrap();
        std::fs::write(dir.path().join("c.txt"), [0xff, 0xfe, 0x41]).unwrap();
        let read = |name: &str| read(&Disk::Local, &dir.path().join(name));
        assert!(matches!(read("a.txt"), Ok(FileText::Small(text)) if text == "hello"));
        assert!(read("b.bin").is_err());
        assert!(read("c.txt").is_err());
    }

    #[test]
    #[cfg(unix)]
    fn devices_and_folders_do_not_open() {
        // Reading these would never end, or makes no sense.
        for path in ["/dev/zero", "/dev/urandom", "/tmp"] {
            assert!(read(&Disk::Local, Path::new(path)).is_err(), "{path}");
        }
    }

    #[test]
    fn files_on_a_server_open_and_save_at_any_size() {
        use crate::terminal::disk::fake;

        let root = tempfile::tempdir().unwrap();
        std::fs::create_dir_all(root.path().join("srv")).unwrap();
        let line = "2026-10-18 10:00:00 INFO order query done\n";
        let big = line.repeat(BIG_BYTES as usize / line.len() + 10);
        std::fs::write(root.path().join("srv/app.log"), &big).unwrap();
        std::fs::write(root.path().join("srv/a.txt"), "hi").unwrap();
        let disk = fake::disk(root.path());
        let Ok(FileText::Big(read_big)) = read(&disk, Path::new("/srv/app.log")) else {
            panic!("a big file on a server opens in the plain editor");
        };
        assert_eq!(read_big.len(), big.len());
        write_big(&disk, Path::new("/srv/copy.log"), read_big.text()).unwrap();
        assert_eq!(std::fs::read(root.path().join("srv/copy.log")).unwrap(), big.as_bytes());
        assert!(matches!(read(&disk, Path::new("/srv/a.txt")), Ok(FileText::Small(text)) if text == "hi"));
    }

    #[test]
    fn big_and_long_files_go_to_the_plain_editor() {
        let dir = tempfile::tempdir().unwrap();
        let line = "2026-10-18 10:00:00 INFO order query done\n";
        let big = line.repeat(BIG_BYTES as usize / line.len() + 10);
        std::fs::write(dir.path().join("big.log"), &big).unwrap();
        let Ok(FileText::Big(read)) = read(&Disk::Local, &dir.path().join("big.log")) else {
            panic!("a big file opens in the plain editor");
        };
        assert_eq!(read.len(), big.len());
        write_big(&Disk::Local, &dir.path().join("copy.log"), read.text()).unwrap();
        assert_eq!(std::fs::read(dir.path().join("copy.log")).unwrap(), big.as_bytes());
        assert!(matches!(FileText::sort("a\n".repeat(BIG_LINES + 1)), FileText::Big(_)));
        assert!(matches!(FileText::sort("a\n".repeat(10)), FileText::Small(_)));
    }
}
