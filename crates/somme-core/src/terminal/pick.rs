//! The lists that open from the chips above the command box. The folder chip
//! lists the folder: pick a folder to go there, or a file to use it. The
//! branch chip lists git branches: pick one to switch to it, fetch, or make a
//! new one. It also stages, commits, pushes and renames the current branch.

use std::path::{Path, PathBuf};

use crate::terminal::blocks::{self, Branch, BranchState};
use crate::terminal::complete::{self, Quoting};
use crate::terminal::disk::Disk;

/// A folder with more than this many entries shows only the first ones.
const MAX_ENTRIES: usize = 5000;

#[derive(Clone, Copy, Debug, PartialEq, Eq)]
pub enum Kind {
    Folders,
    Branches,
}

/// What the box is taking in place of a search.
#[derive(Clone, Copy, Debug, PartialEq, Eq)]
pub enum Ask {
    Commit,
    Rename,
}

#[derive(Clone, Debug, PartialEq, Eq)]
pub enum Entry {
    Folder(String),
    File(String),
    Branch(Branch),
}

impl Entry {
    fn name(&self) -> &str {
        match self {
            Self::Folder(name) | Self::File(name) => name,
            Self::Branch(branch) => &branch.name,
        }
    }
}

/// What was read for a list: the folder's entries, or the branches.
#[derive(Clone, Debug, PartialEq, Eq)]
pub struct Listing {
    pub kind: Kind,
    /// The folder listed, or the folder git runs in.
    pub dir: PathBuf,
    /// Folders first, then files; or branches.
    pub entries: Vec<Entry>,
    /// The checked-out branch and its changes. Branches are in `entries`.
    pub git: BranchState,
}

/// Reads what a list shows. Slow: it reads a folder, maybe on a server, or
/// runs git.
pub fn read(kind: Kind, dir: &Path, disk: &Disk) -> Listing {
    let (entries, git) = match kind {
        Kind::Folders => (read_folder(dir, disk), BranchState::default()),
        Kind::Branches => {
            let mut git = blocks::git_branch_state(dir);
            let branches = std::mem::take(&mut git.branches);
            (branches.into_iter().map(Entry::Branch).collect(), git)
        }
    };
    Listing { kind, dir: dir.to_path_buf(), entries, git }
}

/// Which picture a row gets.
#[derive(Clone, Copy, Debug, PartialEq, Eq)]
pub enum Mark {
    Parent,
    Commit,
    Stage,
    Push,
    Rename,
    Fetch,
    Create,
    Folder,
    File,
    /// The branch checked out now.
    Current,
    /// A branch that is only on a remote.
    Remote,
    Branch,
}

/// What picking a row does.
#[derive(Clone, Debug, PartialEq, Eq)]
pub enum Act {
    /// Runs this in the shell, as if it was typed.
    Run(String),
    /// Opens this file.
    Open(PathBuf),
    /// Turns the box into one for a commit message or a branch name.
    Ask(Ask),
    Nothing,
}

#[derive(Clone, Debug, PartialEq, Eq)]
pub struct Row {
    pub mark: Mark,
    pub title: String,
    pub act: Act,
}

/// What the list shows for the typed text: action rows, then matching names.
pub fn rows(list: &Listing, typed: &str, asking: Option<Ask>) -> Vec<Row> {
    let typed = typed.trim();
    // PowerShell, in a Windows folder, has its own quoting, and Windows
    // PowerShell has no `&&`.
    let quoting = Quoting::in_dir(&list.dir);
    let escape = |text: &str| quoting.escape(text);
    let quote = |text: &str| quote(text, quoting);
    let git = &list.git;
    let branch = git.current.as_deref().unwrap_or_default();
    if let Some(ask) = asking {
        let row = match ask {
            Ask::Commit if typed.is_empty() || !complete::can_escape(typed) => return Vec::new(),
            // With nothing staged, commits every change, as the row says.
            Ask::Commit if git.staged == 0 => Row {
                mark: Mark::Commit,
                title: format!("Stage and commit {} with this message", files(git.unstaged, "")),
                act: Act::Run(match quoting {
                    Quoting::Posix => format!("git add -A && git commit -m {}", quote(typed)),
                    Quoting::PowerShell => format!("git add -A; if ($?) {{ git commit -m {} }}", quote(typed)),
                }),
            },
            Ask::Commit => Row {
                mark: Mark::Commit,
                title: format!("Commit {} with this message", files(git.staged, "staged ")),
                act: Act::Run(format!("git commit -m {}", quote(typed))),
            },
            Ask::Rename if !valid_branch_name(typed) || git.current.as_deref() == Some(typed) => return Vec::new(),
            Ask::Rename => Row {
                mark: Mark::Rename,
                title: format!("Rename “{branch}” to “{typed}”"),
                act: Act::Run(format!("git branch -m {}", escape(typed))),
            },
        };
        return vec![row];
    }

    let mut rows = Vec::new();
    match list.kind {
        Kind::Folders if typed.is_empty() && list.dir.parent().is_some() => rows.push(Row {
            mark: Mark::Parent,
            title: ".. (Parent Directory)".to_owned(),
            act: Act::Run("cd ..".to_owned()),
        }),
        Kind::Branches if typed.is_empty() => {
            let named = git.current.is_some();
            if git.staged + git.unstaged > 0 {
                let title = match git.staged {
                    0 => format!("Commit all changes ({})…", files(git.unstaged, "")),
                    staged => format!("Commit {}…", files(staged, "staged ")),
                };
                rows.push(Row { mark: Mark::Commit, title, act: Act::Ask(Ask::Commit) });
            }
            if git.unstaged > 0 {
                rows.push(Row {
                    mark: Mark::Stage,
                    title: format!("Stage all changes ({})", files(git.unstaged, "")),
                    act: Act::Run("git add -A".to_owned()),
                });
            }
            match (named, git.same_name_upstream(), git.push_remote()) {
                (true, Some(upstream), _) => rows.push(Row {
                    mark: Mark::Push,
                    title: format!("Push “{branch}” to {upstream}"),
                    act: Act::Run("git push".to_owned()),
                }),
                // Pushes a new branch and makes it follow the remote copy.
                (true, None, Some(remote)) => rows.push(Row {
                    mark: Mark::Push,
                    title: format!("Publish “{branch}” to {remote}"),
                    act: Act::Run(format!("git push -u {} {}", escape(remote), escape(branch))),
                }),
                _ => {}
            }
            if named {
                rows.push(Row { mark: Mark::Rename, title: format!("Rename “{branch}”…"), act: Act::Ask(Ask::Rename) });
            }
            rows.push(Row {
                mark: Mark::Fetch,
                title: "Fetch branches from remotes".to_owned(),
                act: Act::Run("git fetch --all --prune".to_owned()),
            });
        }
        _ => {}
    }

    let query = typed.to_lowercase();
    rows.extend(list.entries.iter().filter(|entry| entry.name().to_lowercase().contains(&query)).map(|entry| match entry {
        Entry::Folder(name) => Row {
            mark: Mark::Folder,
            title: name.clone(),
            act: Act::Run(format!("cd {}", cd_target(name, quoting))),
        },
        Entry::File(name) => Row { mark: Mark::File, title: name.clone(), act: Act::Open(list.dir.join(name)) },
        Entry::Branch(branch) if branch.current => Row { mark: Mark::Current, title: branch.name.clone(), act: Act::Nothing },
        // Makes a local branch that follows the remote one.
        Entry::Branch(branch) if branch.remote => Row {
            mark: Mark::Remote,
            title: branch.name.clone(),
            act: Act::Run(format!("git switch --track {}", escape(&branch.name))),
        },
        Entry::Branch(branch) => Row {
            mark: Mark::Branch,
            title: branch.name.clone(),
            act: Act::Run(format!("git switch {}", escape(&branch.name))),
        },
    }));

    let create = list.kind == Kind::Branches
        && !typed.is_empty()
        && valid_branch_name(typed)
        && !list.entries.iter().any(|entry| entry.name() == typed);
    if create {
        rows.push(Row {
            mark: Mark::Create,
            title: format!("Create branch “{typed}”"),
            act: Act::Run(format!("git switch -c {}", escape(typed))),
        });
    }
    rows
}

/// "3 staged files", "1 file".
fn files(count: usize, kind: &str) -> String {
    format!("{count} {kind}file{}", if count == 1 { "" } else { "s" })
}

/// Wraps text in single quotes for the shell, so nothing in it runs.
fn quote(text: &str, quoting: Quoting) -> String {
    match quoting {
        Quoting::Posix => format!("'{}'", text.replace('\'', "'\\''")),
        // PowerShell doubles a quote inside, and reads curly ones as quotes too.
        Quoting::PowerShell => {
            let mut out = String::from("'");
            for ch in text.chars() {
                if matches!(ch, '\'' | '\u{2018}' | '\u{2019}' | '\u{201A}' | '\u{201B}') {
                    out.push(ch);
                }
                out.push(ch);
            }
            out.push('\'');
            out
        }
    }
}

/// Rejects names git would refuse, and ones that would read as an option.
fn valid_branch_name(name: &str) -> bool {
    !name.is_empty()
        && !name.starts_with('-')
        && !name.contains(|ch: char| ch.is_whitespace() || ch.is_control() || "~^:?*[\\".contains(ch))
        && !name.contains("..")
        && !name.contains("@{")
        && !name.ends_with(['.', '/'])
        && !name.ends_with(".lock")
}

/// A folder name ready for `cd`: escaped, and kept from reading as an option or a home folder.
pub fn cd_target(name: &str, quoting: Quoting) -> String {
    let escaped = quoting.escape(name);
    if name.starts_with(['-', '~']) { format!("./{escaped}") } else { escaped }
}

/// Folders first, then files. Hidden ones come after the rest in each group.
fn read_folder(dir: &Path, disk: &Disk) -> Vec<Entry> {
    let Some(read) = disk.list(dir, MAX_ENTRIES, complete::can_escape) else { return Vec::new() };
    let mut entries: Vec<(bool, String)> = read.into_iter().map(|entry| (entry.dir, entry.name)).collect();
    entries.sort_by_cached_key(|(dir, name)| (!dir, name.starts_with('.'), name.to_lowercase()));
    entries
        .into_iter()
        .map(|(dir, name)| if dir { Entry::Folder(name) } else { Entry::File(name) })
        .collect()
}

#[cfg(test)]
mod tests {
    use super::*;

    #[test]
    fn cd_target_keeps_odd_names_safe() {
        assert_eq!(cd_target("src", Quoting::Posix), "src");
        assert_eq!(cd_target("my docs", Quoting::Posix), "my\\ docs");
        assert_eq!(cd_target("-old", Quoting::Posix), "./-old");
        assert_eq!(cd_target("~backup", Quoting::Posix), "./~backup");
        assert_eq!(cd_target("My Music", Quoting::PowerShell), "My` Music");
    }

    #[test]
    fn quote_keeps_the_message_as_one_word() {
        assert_eq!(quote("fix it", Quoting::Posix), "'fix it'");
        assert_eq!(quote("don't $(rm)", Quoting::Posix), "'don'\\''t $(rm)'");
        assert_eq!(quote("don't $(rm) `x", Quoting::PowerShell), "'don''t $(rm) `x'");
    }

    #[test]
    fn checks_branch_names() {
        for good in ["fix", "feature/login", "v1.2"] {
            assert!(valid_branch_name(good), "{good}");
        }
        for bad in ["", "-x", "a b", "a..b", "a~1", "x.lock", "x/", "x.", "a@{b"] {
            assert!(!valid_branch_name(bad), "{bad}");
        }
    }

    #[test]
    fn folders_come_first_and_hidden_last() {
        let dir = tempfile::tempdir().unwrap();
        for name in ["b.txt", ".env", "a.txt"] {
            std::fs::write(dir.path().join(name), "").unwrap();
        }
        for name in ["src", ".git", "Docs"] {
            std::fs::create_dir(dir.path().join(name)).unwrap();
        }
        let list = read(Kind::Folders, dir.path(), &Disk::Local);
        let names: Vec<_> = list.entries.iter().map(Entry::name).collect();
        assert_eq!(names, ["Docs", "src", ".git", "a.txt", "b.txt", ".env"]);

        let all = rows(&list, "", None);
        assert_eq!(all[0].act, Act::Run("cd ..".to_owned()));
        assert_eq!(all[1].act, Act::Run("cd Docs".to_owned()));
        assert_eq!(all.len(), 7);
        // Typing narrows the list, in any letter case, and drops the parent row.
        let some = rows(&list, "TXT", None);
        assert_eq!(some.iter().map(|row| row.title.as_str()).collect::<Vec<_>>(), ["a.txt", "b.txt"]);
        assert_eq!(some[0].act, Act::Open(dir.path().join("a.txt")));
    }

    fn branches(staged: usize, unstaged: usize, upstream: Option<&str>) -> Listing {
        Listing {
            kind: Kind::Branches,
            dir: PathBuf::from("/repo"),
            entries: vec![
                Entry::Branch(Branch { name: "main".into(), current: true, remote: false }),
                Entry::Branch(Branch { name: "fix".into(), current: false, remote: false }),
                Entry::Branch(Branch { name: "origin/new".into(), current: false, remote: true }),
            ],
            git: BranchState {
                branches: Vec::new(),
                current: Some("main".into()),
                upstream: upstream.map(str::to_owned),
                remotes: vec!["origin".into()],
                staged,
                unstaged,
            },
        }
    }

    #[test]
    fn branch_rows_follow_what_can_be_done() {
        let titles = |list: &Listing, typed: &str| rows(list, typed, None).into_iter().map(|row| row.title).collect::<Vec<_>>();
        // Clean, and it follows origin/main: push, rename, fetch, then branches.
        assert_eq!(
            titles(&branches(0, 0, Some("origin/main")), ""),
            ["Push “main” to origin/main", "Rename “main”…", "Fetch branches from remotes", "main", "fix", "origin/new"]
        );
        // Changes, and never pushed: commit, stage and publish come first.
        let dirty = branches(1, 2, None);
        assert_eq!(
            titles(&dirty, "")[..3],
            ["Commit 1 staged file…", "Stage all changes (2 files)", "Publish “main” to origin"]
        );
        // A new name offers to make the branch. A taken one does not.
        assert_eq!(titles(&dirty, "topic"), ["Create branch “topic”"]);
        assert_eq!(titles(&dirty, "fix"), ["fix"]);

        let all = rows(&dirty, "", None);
        assert_eq!(all[0].act, Act::Ask(Ask::Commit));
        assert_eq!(all[2].act, Act::Run("git push -u origin main".into()));
        let pick = |typed: &str| rows(&dirty, typed, None).into_iter().map(|row| row.act).collect::<Vec<_>>();
        assert_eq!(pick("origin/new"), [Act::Run("git switch --track origin/new".into())]);
        assert_eq!(pick("main"), [Act::Nothing]);
    }

    #[test]
    fn asking_takes_a_message_or_a_name() {
        let staged = branches(1, 0, None);
        assert!(rows(&staged, "  ", Some(Ask::Commit)).is_empty());
        assert_eq!(rows(&staged, "it's done", Some(Ask::Commit))[0].act, Act::Run("git commit -m 'it'\\''s done'".into()));
        // Nothing staged: everything is staged first.
        let loose = branches(0, 3, None);
        let row = &rows(&loose, "wip", Some(Ask::Commit))[0];
        assert_eq!(row.title, "Stage and commit 3 files with this message");
        assert_eq!(row.act, Act::Run("git add -A && git commit -m 'wip'".into()));

        assert!(rows(&staged, "main", Some(Ask::Rename)).is_empty());
        assert!(rows(&staged, "bad name", Some(Ask::Rename)).is_empty());
        assert_eq!(rows(&staged, "trunk", Some(Ask::Rename))[0].act, Act::Run("git branch -m trunk".into()));
    }
}
