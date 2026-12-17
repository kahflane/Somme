//! Sticky notes. They are not secret: like snippets, they can be read with
//! the vault locked, so a note floats over terminals at any time.

use somme_application::dto::{NoteInput, NoteView};

use super::app::{parse_id, parse_opt_id, run, ApiError};
use super::data::changed;
use crate::state;

pub struct NoteDto {
    pub id: String,
    pub title: String,
    pub body: String,
    /// Empty for none, else `yellow`, `orange`, `green`, `blue`, `purple` or `pink`.
    pub color: String,
    pub pinned: bool,
    pub floating: bool,
    pub folded: bool,
    pub archived: bool,
    /// Saved hosts it shows on, by id.
    pub hosts: Vec<String>,
    /// The folder it shows in, like `~/work/app`.
    pub folder: Option<String>,
    /// When it was made and last changed, ms.
    pub created_at: i64,
    pub updated_at: i64,
}

impl From<NoteView> for NoteDto {
    fn from(n: NoteView) -> Self {
        Self {
            id: n.id.to_string(),
            title: n.title,
            body: n.body,
            color: n.color,
            pinned: n.pinned,
            floating: n.floating,
            folded: n.folded,
            archived: n.archived,
            hosts: n.hosts.iter().map(ToString::to_string).collect(),
            folder: n.folder,
            created_at: n.created_at,
            updated_at: n.updated_at,
        }
    }
}

/// Every note, the last changed first.
pub async fn notes_list() -> Result<Vec<NoteDto>, ApiError> {
    let notes = state::app()?.services.notes.clone();
    Ok(run(async move { notes.list().await }).await?.into_iter().map(Into::into).collect())
}

/// Saves a note: a new one when `note.id` is empty. Returns it as saved.
pub async fn note_save(note: NoteDto) -> Result<NoteDto, ApiError> {
    let notes = state::app()?.services.notes.clone();
    let input = NoteInput {
        id: parse_opt_id(Some(note.id))?,
        title: note.title,
        body: note.body,
        color: note.color,
        pinned: note.pinned,
        floating: note.floating,
        folded: note.folded,
        archived: note.archived,
        // A host deleted since is left out rather than refused.
        hosts: note.hosts.iter().filter_map(|id| parse_id(id).ok()).collect(),
        folder: note.folder,
    };
    Ok(changed(run(async move { notes.save(input).await }).await?.into()))
}

pub async fn note_delete(id: String) -> Result<(), ApiError> {
    let notes = state::app()?.services.notes.clone();
    let id = parse_id(&id)?;
    Ok(changed(run(async move { notes.delete(id).await }).await?))
}
