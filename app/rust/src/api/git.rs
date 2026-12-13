//! Git on this computer: the changes in a repo, what a commit changed, and
//! the commits as a graph.

use std::path::{Path, PathBuf};

use flutter_rust_bridge::frb;
use somme_core::git::{diff, log};

use super::app::ApiError;

async fn slow<T: Send + 'static>(work: impl FnOnce() -> Result<T, String> + Send + 'static) -> Result<T, ApiError> {
    match tokio::task::spawn_blocking(work).await {
        Ok(Ok(value)) => Ok(value),
        Ok(Err(why)) => Err(ApiError::new("git", why)),
        Err(_) => Err(ApiError::new("git", "Git stopped.")),
    }
}

fn text(path: &Path) -> String {
    path.to_string_lossy().into_owned()
}

// ---------------------------------------------------------------- changes

pub enum FileStatus {
    Modified,
    Added,
    Deleted,
    Renamed,
    /// New and not added to git yet.
    Untracked,
}

pub enum LineKind {
    Context,
    Added,
    Removed,
    /// Like `\ No newline at end of file`.
    Note,
}

pub struct DiffLine {
    pub kind: LineKind,
    /// Line number before the change.
    pub old: Option<u32>,
    /// Line number after the change.
    pub new: Option<u32>,
    pub text: String,
}

pub struct Hunk {
    /// The `@@ -1,4 +1,5 @@ fn main()` line.
    pub header: String,
    pub lines: Vec<DiffLine>,
}

pub struct FileDiff {
    /// From the repo's top folder.
    pub path: String,
    /// The name before a rename.
    pub old_path: Option<String>,
    pub status: FileStatus,
    pub added: u32,
    pub removed: u32,
    /// Not text, or too big to show.
    pub binary: bool,
    pub hunks: Vec<Hunk>,
}

pub struct Changes {
    /// The repo's top folder.
    pub root: String,
    /// The branch checked out. Empty for a commit's changes.
    pub branch: String,
    pub files: Vec<FileDiff>,
}

/// The changes not committed yet in the repo that holds `dir`, or what
/// commit `commit` changed there.
pub async fn git_changes(dir: String, commit: Option<String>) -> Result<Changes, ApiError> {
    slow(move || {
        let dir = PathBuf::from(dir);
        let found = match commit {
            Some(sha) => diff::load_commit(&dir, &sha),
            None => diff::load(&dir),
        }?;
        Ok(Changes {
            root: text(&found.root),
            branch: found.branch,
            files: found.files.into_iter().map(file_diff).collect(),
        })
    })
    .await
}

#[frb(ignore)]
pub(crate) fn file_diff(file: diff::FileDiff) -> FileDiff {
    FileDiff {
        path: file.path,
        old_path: file.old_path,
        status: match file.status {
            diff::FileStatus::Modified => FileStatus::Modified,
            diff::FileStatus::Added => FileStatus::Added,
            diff::FileStatus::Deleted => FileStatus::Deleted,
            diff::FileStatus::Renamed => FileStatus::Renamed,
            diff::FileStatus::Untracked => FileStatus::Untracked,
        },
        added: file.added as u32,
        removed: file.removed as u32,
        binary: file.binary,
        hunks: file
            .hunks
            .into_iter()
            .map(|hunk| Hunk {
                header: hunk.header,
                lines: hunk
                    .lines
                    .into_iter()
                    .map(|line| DiffLine {
                        kind: match line.kind {
                            diff::LineKind::Context => LineKind::Context,
                            diff::LineKind::Added => LineKind::Added,
                            diff::LineKind::Removed => LineKind::Removed,
                            diff::LineKind::Note => LineKind::Note,
                        },
                        old: line.old,
                        new: line.new,
                        text: line.text,
                    })
                    .collect(),
            })
            .collect(),
    }
}

// ---------------------------------------------------------------- graph

pub enum RefKind {
    /// The branch checked out.
    Head,
    Branch,
    Remote,
    Tag,
}

pub struct GitRef {
    pub name: String,
    pub kind: RefKind,
}

/// One line of the graph, in a column, with the color number of its branch.
pub struct Lane {
    pub column: u32,
    pub color: u32,
}

/// A commit, and how its row of the graph is drawn.
pub struct GraphCommit {
    pub sha: String,
    /// More than one parent: a merge.
    pub merge: bool,
    pub author: String,
    /// Seconds since 1970.
    pub time: i64,
    pub subject: String,
    pub refs: Vec<GitRef>,
    /// The work folder is at this commit.
    pub head: bool,
    pub column: u32,
    pub color: u32,
    /// Lines that pass the commit by.
    pub through: Vec<Lane>,
    /// Lines from the row above into the commit, by the column they come from.
    pub into: Vec<Lane>,
    /// Lines from the commit to the row below, by the column they go to.
    pub out: Vec<Lane>,
}

pub struct Graph {
    /// The repo's top folder.
    pub root: String,
    pub commits: Vec<GraphCommit>,
    /// There are older commits than these.
    pub more: bool,
    /// How many columns the widest row needs.
    pub lanes: u32,
}

/// How many commits are read at a time.
#[frb(sync)]
pub fn git_graph_page() -> u32 {
    log::PAGE as u32
}

/// The newest `count` commits of every branch and tag in the repo that holds
/// `dir`, laid out as a graph.
pub async fn git_graph(dir: String, count: u32) -> Result<Graph, ApiError> {
    slow(move || {
        let found = log::load(Path::new(&dir), count as usize)?;
        let rows = log::layout(&found.commits);
        let lanes = rows.iter().map(log::Row::width).max().unwrap_or(1) as u32;
        let lane = |lines: Vec<(usize, usize)>| lines.into_iter().map(|(column, color)| Lane { column: column as u32, color: color as u32 }).collect();
        let commits = found
            .commits
            .into_iter()
            .zip(rows)
            .map(|(commit, row)| GraphCommit {
                merge: commit.parents.len() > 1,
                sha: commit.sha,
                author: commit.author,
                time: commit.time,
                subject: commit.subject,
                refs: commit
                    .refs
                    .into_iter()
                    .map(|found| GitRef {
                        name: found.name,
                        kind: match found.kind {
                            log::RefKind::Head => RefKind::Head,
                            log::RefKind::Branch => RefKind::Branch,
                            log::RefKind::Remote => RefKind::Remote,
                            log::RefKind::Tag => RefKind::Tag,
                        },
                    })
                    .collect(),
                head: commit.head,
                column: row.column as u32,
                color: row.color as u32,
                through: lane(row.through),
                into: lane(row.into),
                out: lane(row.out),
            })
            .collect();
        Ok(Graph { root: text(&found.root), commits, more: found.more, lanes })
    })
    .await
}

pub struct CommitFile {
    pub path: String,
    /// Lines added and removed. None for a file that is not text.
    pub added: Option<u64>,
    pub removed: Option<u64>,
}

/// What a commit says and changed.
pub struct CommitDetails {
    pub message: String,
    pub email: String,
    pub files: Vec<CommitFile>,
}

/// Reads commit `sha` in the repo at `root`.
pub async fn git_commit_details(root: String, sha: String) -> Result<CommitDetails, ApiError> {
    slow(move || {
        let found = log::details(Path::new(&root), &sha)?;
        Ok(CommitDetails {
            message: found.message,
            email: found.email,
            files: found.files.into_iter().map(|(path, added, removed)| CommitFile { path, added, removed }).collect(),
        })
    })
    .await
}
