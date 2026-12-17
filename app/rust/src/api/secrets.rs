//! The secret store, and secrets loaded into terminals. Values stay on this
//! side: lists carry names, a value crosses only to be shown or copied, and
//! a terminal gets its values straight from the store.

use flutter_rust_bridge::frb;
use somme_application::dto::{SecretInput, SecretProjectInput, SecretProjectView, SecretView};

use super::app::{parse_id, parse_opt_id, run, ApiError};
use super::data::changed;
use crate::state;

/// A project of secrets.
pub struct SecretProjectDto {
    /// Empty for a new one.
    pub id: String,
    pub name: String,
    /// The folder it is for, like `~/work/app`.
    pub folder: Option<String>,
    /// The environment a terminal in its folder loads by itself.
    pub auto: Option<String>,
}

/// A secret, without its value.
pub struct SecretDto {
    /// Empty for a new one.
    pub id: String,
    pub name: String,
    /// Its project's id; none for Everywhere.
    pub project: Option<String>,
    /// `development`, `staging`, `production`; empty for Everywhere.
    pub envs: Vec<String>,
    pub note: String,
    /// When to change it, ms.
    pub remind_at: Option<i64>,
    /// Agents may ask for it.
    pub agents: bool,
    pub created_at: i64,
    pub updated_at: i64,
}

pub struct SecretsDto {
    pub projects: Vec<SecretProjectDto>,
    pub secrets: Vec<SecretDto>,
}

/// Secrets loaded into a terminal.
pub struct LoadedSecretsDto {
    /// Like `wren · Production`.
    pub label: String,
    pub names: Vec<String>,
}

/// A token known by its shape, in pasted text.
pub struct SpottedDto {
    /// Like `a GitHub token`.
    pub kind: String,
    /// A name to keep it under, like `GITHUB_TOKEN`.
    pub name: String,
    pub value: String,
}

impl From<SecretProjectView> for SecretProjectDto {
    fn from(p: SecretProjectView) -> Self {
        Self { id: p.id.to_string(), name: p.name, folder: p.folder, auto: p.auto }
    }
}

impl From<SecretView> for SecretDto {
    fn from(s: SecretView) -> Self {
        Self {
            id: s.id.to_string(),
            name: s.name,
            project: s.project.map(|p| p.to_string()),
            envs: s.envs,
            note: s.note,
            remind_at: s.remind_at,
            agents: s.agents,
            created_at: s.created_at,
            updated_at: s.updated_at,
        }
    }
}

/// Every project and secret, names in order. Needs the vault open.
pub async fn secrets_list() -> Result<SecretsDto, ApiError> {
    let secrets = state::app()?.services.secrets.clone();
    let view = run(async move { secrets.list().await }).await?;
    Ok(SecretsDto {
        projects: view.projects.into_iter().map(Into::into).collect(),
        secrets: view.secrets.into_iter().map(Into::into).collect(),
    })
}

pub async fn secret_project_save(project: SecretProjectDto) -> Result<SecretProjectDto, ApiError> {
    let secrets = state::app()?.services.secrets.clone();
    let input = SecretProjectInput { id: parse_opt_id(Some(project.id))?, name: project.name, folder: project.folder, auto: project.auto };
    Ok(changed(run(async move { secrets.save_project(input).await }).await?.into()))
}

/// Deletes a project and every secret in it.
pub async fn secret_project_delete(id: String) -> Result<(), ApiError> {
    let secrets = state::app()?.services.secrets.clone();
    let id = parse_id(&id)?;
    Ok(changed(run(async move { secrets.delete_project(id).await }).await?))
}

/// Saves a secret. `value` none keeps the one it has.
pub async fn secret_save(secret: SecretDto, value: Option<String>) -> Result<SecretDto, ApiError> {
    let secrets = state::app()?.services.secrets.clone();
    let input = SecretInput {
        id: parse_opt_id(Some(secret.id))?,
        name: secret.name,
        value,
        project: parse_opt_id(secret.project)?,
        envs: secret.envs,
        note: secret.note,
        remind_at: secret.remind_at,
        agents: secret.agents,
    };
    Ok(changed(run(async move { secrets.save(input).await }).await?.into()))
}

pub async fn secret_delete(id: String) -> Result<(), ApiError> {
    let secrets = state::app()?.services.secrets.clone();
    let id = parse_id(&id)?;
    Ok(changed(run(async move { secrets.delete(id).await }).await?))
}

/// Empties Everywhere, or one environment of a project. Returns how many
/// went.
pub async fn secrets_delete_all(project: Option<String>, env: Option<String>) -> Result<u32, ApiError> {
    let secrets = state::app()?.services.secrets.clone();
    let project = parse_opt_id(project)?;
    let gone = run(async move { secrets.delete_all(project, env.as_deref()).await }).await?;
    Ok(changed(gone as u32))
}

/// One secret's value, to show or copy.
pub async fn secret_value(id: String) -> Result<String, ApiError> {
    let secrets = state::app()?.services.secrets.clone();
    let id = parse_id(&id)?;
    Ok(run(async move { secrets.value(id).await }).await?.to_string())
}

/// Reads a `.env` file into a project's environments, or Everywhere.
/// Returns how many it kept.
pub async fn secrets_import_env(project: Option<String>, envs: Vec<String>, path: String) -> Result<u32, ApiError> {
    let secrets = state::app()?.services.secrets.clone();
    let project = parse_opt_id(project)?;
    let text = zeroize::Zeroizing::new(std::fs::read_to_string(&path).map_err(|e| ApiError::new("failed", format!("Could not read {path}: {e}")))?);
    let kept = run(async move { secrets.import_env(project, envs, &text).await }).await?;
    Ok(changed(kept as u32))
}

/// Reads pasted `.env` text into a project's environments, or Everywhere.
pub async fn secrets_import_env_text(project: Option<String>, envs: Vec<String>, text: String) -> Result<u32, ApiError> {
    let secrets = state::app()?.services.secrets.clone();
    let project = parse_opt_id(project)?;
    let text = zeroize::Zeroizing::new(text);
    let kept = run(async move { secrets.import_env(project, envs, &text).await }).await?;
    Ok(changed(kept as u32))
}

/// Writes a project's environment to a `.env` file only its owner can read.
pub async fn secrets_export_env(project: Option<String>, env: Option<String>, path: String) -> Result<(), ApiError> {
    let secrets = state::app()?.services.secrets.clone();
    let project = parse_opt_id(project)?;
    let text = run(async move { secrets.export_env(project, env.as_deref()).await }).await?;
    write_private(&path, text.as_bytes()).map_err(|e| ApiError::new("failed", format!("Could not write {path}: {e}")))
}

/// Writes a new file only its owner can read, then puts it in place: an
/// existing file's wider permissions are not kept, and a link at `path` is
/// replaced rather than followed.
fn write_private(path: &str, bytes: &[u8]) -> std::io::Result<()> {
    use std::io::Write as _;
    let target = std::path::Path::new(path);
    let dir = target.parent().filter(|d| !d.as_os_str().is_empty()).unwrap_or(std::path::Path::new("."));
    let name = target.file_name().ok_or_else(|| std::io::Error::other("no file name"))?.to_string_lossy();
    let temp = dir.join(format!(".{name}.{}.tmp", uuid::Uuid::new_v4().simple()));
    let mut options = std::fs::OpenOptions::new();
    options.write(true).create_new(true);
    #[cfg(unix)]
    {
        use std::os::unix::fs::OpenOptionsExt as _;
        options.mode(0o600);
    }
    let written = options.open(&temp).and_then(|mut file| {
        file.write_all(bytes)?;
        file.sync_all()
    });
    match written.and_then(|()| std::fs::rename(&temp, target)) {
        Ok(()) => Ok(()),
        Err(e) => {
            let _ = std::fs::remove_file(&temp);
            Err(e)
        }
    }
}

/// Loads a project's environment into a terminal, unseen, with the secrets
/// kept Everywhere, all but the names in `skip`. Returns the names loaded.
pub async fn term_load_secrets(
    id: u64,
    project: Option<String>,
    env: Option<String>,
    label: String,
    skip: Vec<String>,
) -> Result<Vec<String>, ApiError> {
    let app = state::app()?;
    let session = app.terminal(id).ok_or_else(|| ApiError::new("failed", "This terminal has ended."))?;
    let secrets = app.services.secrets.clone();
    let project = parse_opt_id(project)?;
    let mut pairs = run(async move { secrets.values_for(project, env.as_deref()).await }).await?;
    pairs.retain(|(name, _)| !skip.contains(name));
    if pairs.is_empty() {
        return Err(ApiError::new("validation", "There are no secrets there yet."));
    }
    session.with(|state| state.load_secrets(&label, &pairs)).map_err(|e| ApiError::new("failed", e.to_string()))?;
    Ok(pairs.into_iter().map(|(name, _)| name).collect())
}

/// Takes the loaded secrets out of a terminal's shell.
#[frb(sync)]
pub fn term_unload_secrets(id: u64) -> Result<(), ApiError> {
    let session = state::app()?.terminal(id).ok_or_else(|| ApiError::new("failed", "This terminal has ended."))?;
    session.with(|state| state.unload_secrets()).map_err(|e| ApiError::new("failed", e.to_string()))
}

/// The secrets loaded into a terminal, if any.
#[frb(sync)]
pub fn term_loaded_secrets(id: u64) -> Option<LoadedSecretsDto> {
    let session = state::app().ok()?.terminal(id)?;
    session.look(|state| state.secrets.clone()).map(|s| LoadedSecretsDto { label: s.label, names: s.names })
}

/// A token in pasted text that looks worth keeping as a secret: none when
/// the vault is shut, or the token is kept already.
pub async fn secret_spot(text: String) -> Option<SpottedDto> {
    let found = somme_ai::clean::spot(&text)?;
    let app = state::app().ok()?;
    if !app.services.vault.is_unlocked() {
        return None;
    }
    let secrets = app.services.secrets.clone();
    let kept = run(async move { secrets.every_value().await }).await.ok()?;
    if kept.iter().any(|value| value.as_str() == found.value) {
        return None;
    }
    Some(SpottedDto { kind: found.kind.to_owned(), name: found.name.to_owned(), value: found.value })
}

/// The names of the secrets loaded into each terminal, by terminal id.
#[frb(sync)]
pub fn terms_loaded_secrets(ids: Vec<u64>) -> Vec<LoadedSecretsDto> {
    ids.into_iter().map(|id| term_loaded_secrets(id).unwrap_or(LoadedSecretsDto { label: String::new(), names: Vec::new() })).collect()
}
