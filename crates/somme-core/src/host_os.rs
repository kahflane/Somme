//! Which system each server runs, so hosts show its logo. Learned from the
//! server's `/etc/os-release` after the first login of a run, and kept in a
//! file so the logos show before connecting.

use std::collections::{HashMap, HashSet};
use std::path::{Path, PathBuf};

use parking_lot::Mutex;

use crate::terminal::disk::Disk;

const FILE_NAME: &str = "host-os.json";
/// More than any release file needs.
const READ_LIMIT: u64 = 64 * 1024;

/// Logos from Simple Icons (CC0), by id, with their brand colours: a lighter
/// one where the brand's is too dark to see on a dark theme, and None where
/// it is black and the screen should use its own text colour.
pub const LOGOS: &[(&str, Option<u32>)] = &[
    ("almalinux", None),
    ("alpinelinux", Some(0x2A85C4)),
    ("apple", None),
    ("archlinux", Some(0x1793D1)),
    ("centos", Some(0x9CCD2A)),
    ("debian", Some(0xD70A53)),
    ("fedora", Some(0x51A2DA)),
    ("freebsd", Some(0xAB2B28)),
    ("gentoo", Some(0x9A8BCB)),
    ("kalilinux", Some(0x557C94)),
    ("linux", Some(0xFCC624)),
    ("linuxmint", Some(0x86BE43)),
    ("manjaro", Some(0x35BF5C)),
    ("nixos", Some(0x5277C3)),
    ("opensuse", Some(0x73BA25)),
    ("raspberrypi", Some(0xA22846)),
    ("redhat", Some(0xEE0000)),
    ("rockylinux", Some(0x10B981)),
    ("suse", Some(0x30BA78)),
    ("ubuntu", Some(0xE95420)),
];

/// The brand colour of a logo, as `0xRRGGBB`.
pub fn color(id: &str) -> Option<u32> {
    LOGOS.iter().find(|(logo, _)| *logo == id).and_then(|(_, color)| *color)
}

/// Host id to logo id.
pub struct HostSystems {
    file: PathBuf,
    known: Mutex<HashMap<String, String>>,
    /// Hosts already looked at this run.
    checked: Mutex<HashSet<String>>,
}

impl HostSystems {
    pub fn load(data_dir: &Path) -> Self {
        let file = data_dir.join(FILE_NAME);
        let known = std::fs::read_to_string(&file)
            .ok()
            .and_then(|raw| serde_json::from_str(&raw).ok())
            .unwrap_or_default();
        Self {
            file,
            known: Mutex::new(known),
            checked: Mutex::new(HashSet::new()),
        }
    }

    /// The logo id of a host, once it is known.
    pub fn of(&self, host: &str) -> Option<String> {
        self.known.lock().get(host).cloned()
    }

    /// True the first time a host is asked about in a run: look it up then.
    pub fn start_check(&self, host: &str) -> bool {
        self.checked.lock().insert(host.to_owned())
    }

    /// Keeps what a host runs. True when that is news.
    pub fn remember(&self, host: &str, found: &str) -> bool {
        let mut known = self.known.lock();
        if known.get(host).map(String::as_str) == Some(found) {
            return false;
        }
        known.insert(host.to_owned(), found.to_owned());
        match serde_json::to_string_pretty(&*known) {
            Ok(raw) => {
                if let Err(err) = std::fs::write(&self.file, raw) {
                    tracing::warn!(%err, "could not save host systems");
                }
            }
            Err(err) => tracing::warn!(%err, "could not encode host systems"),
        }
        true
    }
}

/// Reads the server's release file. None when the server shows none. Reads
/// `disk`, so it may block.
pub fn detect(disk: &Disk) -> Option<&'static str> {
    for file in ["/etc/os-release", "/usr/lib/os-release"] {
        if let Ok(bytes) = disk.read(Path::new(file), READ_LIMIT) {
            return Some(from_os_release(&String::from_utf8_lossy(&bytes)));
        }
    }
    disk.read(Path::new("/System/Library/CoreServices/SystemVersion.plist"), READ_LIMIT)
        .ok()
        .map(|_| "apple")
}

/// The logo for an os-release file: its `ID`, else the first of `ID_LIKE`
/// with a logo, else Tux.
fn from_os_release(text: &str) -> &'static str {
    let field = |name: &str| {
        text.lines().find_map(|line| {
            let value = line.trim().strip_prefix(name)?.strip_prefix('=')?;
            Some(value.trim().trim_matches(|c| c == '"' || c == '\'').to_lowercase())
        })
    };
    let id = field("ID").unwrap_or_default();
    let like = field("ID_LIKE").unwrap_or_default();
    std::iter::once(id.as_str())
        .chain(like.split_whitespace())
        .find_map(logo_for)
        .unwrap_or("linux")
}

fn logo_for(id: &str) -> Option<&'static str> {
    Some(match id {
        "ubuntu" => "ubuntu",
        "debian" => "debian",
        "raspbian" => "raspberrypi",
        "centos" => "centos",
        "rhel" => "redhat",
        "fedora" => "fedora",
        "rocky" => "rockylinux",
        "almalinux" => "almalinux",
        "alpine" => "alpinelinux",
        "arch" => "archlinux",
        "manjaro" => "manjaro",
        "linuxmint" => "linuxmint",
        "kali" => "kalilinux",
        "gentoo" => "gentoo",
        "nixos" => "nixos",
        "freebsd" => "freebsd",
        "sles" | "sled" | "suse" => "suse",
        id if id.starts_with("opensuse") => "opensuse",
        _ => return None,
    })
}

#[cfg(test)]
mod tests {
    use super::*;

    #[test]
    fn reads_release_files() {
        let ubuntu = "PRETTY_NAME=\"Ubuntu 24.04 LTS\"\nNAME=\"Ubuntu\"\nID=ubuntu\nID_LIKE=debian\n";
        assert_eq!(from_os_release(ubuntu), "ubuntu");
        assert_eq!(from_os_release("ID=\"rhel\"\nID_LIKE=\"fedora\"\n"), "redhat");
        assert_eq!(from_os_release("ID='opensuse-tumbleweed'\nID_LIKE=\"opensuse suse\"\n"), "opensuse");
        // Pop!_OS has no logo here, so it gets Ubuntu's, which it is built on.
        assert_eq!(from_os_release("ID=pop\nID_LIKE=\"ubuntu debian\"\n"), "ubuntu");
        assert_eq!(from_os_release("ID=amzn\nID_LIKE=\"centos rhel fedora\"\n"), "centos");
        assert_eq!(from_os_release("ID=something\n"), "linux");
        assert_eq!(from_os_release(""), "linux");
        // `ID_LIKE` is not `ID`.
        assert_eq!(from_os_release("ID_LIKE=arch\nID=endeavouros\n"), "archlinux");
    }

    #[test]
    fn every_system_has_a_logo() {
        for id in ["ubuntu", "debian", "raspbian", "rhel", "rocky", "alpine", "arch", "kali", "sles", "opensuse-leap"] {
            let logo = logo_for(id).unwrap();
            assert!(LOGOS.iter().any(|(known, _)| *known == logo), "{id}");
        }
    }

    #[test]
    fn remembers_across_runs_and_checks_once() {
        let dir = tempfile::tempdir().unwrap();
        let first = HostSystems::load(dir.path());
        assert!(first.start_check("a"));
        assert!(!first.start_check("a"));
        assert!(first.remember("a", "ubuntu"));
        assert!(!first.remember("a", "ubuntu"));
        let second = HostSystems::load(dir.path());
        assert_eq!(second.of("a").as_deref(), Some("ubuntu"));
        assert_eq!(second.of("b"), None);
        assert!(second.start_check("a"));
    }
}
