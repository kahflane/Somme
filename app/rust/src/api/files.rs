//! Files on this computer and on hosts, behind the file screen.

use std::path::Path;

use flutter_rust_bridge::frb;
use somme_application::dto::SftpEntryView;
use somme_core::files::{self, Endpoint};

use super::app::{parse_id, run, ApiError};
use crate::state;

/// Where files live: this computer, or a host with an open file session.
#[derive(Debug, Clone)]
pub enum Place {
    Local,
    Remote { session: String },
}

impl Place {
    fn endpoint(&self) -> Result<Endpoint, ApiError> {
        Ok(match self {
            Place::Local => Endpoint::Local,
            Place::Remote { session } => Endpoint::Remote(parse_id(session)?),
        })
    }
}

#[derive(Debug, Clone)]
pub struct FileEntry {
    pub name: String,
    pub path: String,
    pub is_dir: bool,
    pub is_symlink: bool,
    pub size: u64,
    /// Milliseconds since 1970.
    pub modified_at: Option<i64>,
    /// Like `drwxr-xr-x`.
    pub permissions: Option<String>,
}

impl From<SftpEntryView> for FileEntry {
    fn from(e: SftpEntryView) -> Self {
        Self {
            name: e.name,
            path: e.path,
            is_dir: e.is_dir,
            is_symlink: e.is_symlink,
            size: e.size,
            modified_at: e.modified_at,
            permissions: e.permissions,
        }
    }
}

impl From<FileEntry> for SftpEntryView {
    fn from(e: FileEntry) -> Self {
        Self {
            name: e.name,
            path: e.path,
            is_dir: e.is_dir,
            is_symlink: e.is_symlink,
            size: e.size,
            modified_at: e.modified_at,
            permissions: e.permissions,
        }
    }
}

fn failed(message: String) -> ApiError {
    ApiError::new("failed", message)
}

/// An open file session on a host.
pub struct FileSession {
    pub id: String,
    /// The folder the host starts in.
    pub home: String,
}

/// Connects to a host for files. May ask for a password or to trust its key.
pub async fn files_open(host_id: String) -> Result<FileSession, ApiError> {
    let sftp = state::app()?.services.sftp.clone();
    let host_id = parse_id(&host_id)?;
    let opened = run(async move { sftp.open(host_id).await }).await?;
    Ok(FileSession { id: opened.sftp_id.to_string(), home: opened.home })
}

pub async fn files_close(session: String) -> Result<(), ApiError> {
    let sftp = state::app()?.services.sftp.clone();
    let id = parse_id(&session)?;
    run(async move { sftp.close(id).await }).await;
    Ok(())
}

/// The user's home folder on this computer.
#[frb(sync)]
pub fn files_home() -> String {
    files::local_home()
}

/// `name` inside `dir`, written the way that place writes paths.
#[frb(sync)]
pub fn files_join(place: Place, dir: String, name: String) -> String {
    place.endpoint().map_or_else(|_| format!("{dir}/{name}"), |endpoint| endpoint.join(&dir, &name))
}

/// The folder above `path`. None at the top.
#[frb(sync)]
pub fn files_parent(place: Place, path: String) -> Option<String> {
    place.endpoint().ok()?.parent(&path)
}

/// Describes a file on this computer, such as one dropped onto the window.
#[frb(sync)]
pub fn files_local_entry(path: String) -> Option<FileEntry> {
    files::local_entry(Path::new(&path)).map(Into::into)
}

pub async fn files_list(place: Place, path: String) -> Result<Vec<FileEntry>, ApiError> {
    let services = state::app()?.services.clone();
    let endpoint = place.endpoint()?;
    let entries = run(async move { endpoint.list(&services, &path).await }).await.map_err(failed)?;
    Ok(entries.into_iter().map(Into::into).collect())
}

pub async fn files_mkdir(place: Place, path: String) -> Result<(), ApiError> {
    let services = state::app()?.services.clone();
    let endpoint = place.endpoint()?;
    run(async move { endpoint.mkdir(&services, &path).await }).await.map_err(failed)
}

pub async fn files_rename(place: Place, from: String, to: String) -> Result<(), ApiError> {
    let services = state::app()?.services.clone();
    let endpoint = place.endpoint()?;
    run(async move { endpoint.rename(&services, &from, &to).await }).await.map_err(failed)
}

/// Deletes a file, or a folder with everything in it.
pub async fn files_remove(place: Place, entry: FileEntry) -> Result<(), ApiError> {
    let services = state::app()?.services.clone();
    let endpoint = place.endpoint()?;
    let entry: SftpEntryView = entry.into();
    run(async move { endpoint.remove(&services, &entry).await }).await.map_err(failed)
}

/// Copies a file or folder into `dest_dir` of `to`. Files with the same name
/// are replaced. Returns how many files were copied.
pub async fn files_copy(from: Place, entry: FileEntry, to: Place, dest_dir: String) -> Result<u64, ApiError> {
    let services = state::app()?.services.clone();
    let from = from.endpoint()?;
    let to = to.endpoint()?;
    let entry: SftpEntryView = entry.into();
    run(async move { files::copy(&services, from, &entry, to, &dest_dir).await }).await.map_err(failed)
}
