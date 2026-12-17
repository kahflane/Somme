use crate::error::DomainError;
use crate::values::{Id, Timestamp};

/// A sticky note. Its body is plain text: `- [ ]` lines are a checklist,
/// a line in backticks is a command the note can run.
#[derive(Debug, Clone, PartialEq)]
pub struct Note {
    pub id: Id,
    pub title: String,
    pub body: String,
    /// Empty for none, else a colour's name, like `yellow`.
    pub color: String,
    pub pinned: bool,
    /// Shows over every terminal.
    pub floating: bool,
    /// Shows its title only.
    pub folded: bool,
    pub archived: bool,
    /// Shows in terminals on these saved hosts.
    pub hosts: Vec<Id>,
    /// Shows in local terminals in this folder or below, like `~/work/app`.
    pub folder: Option<String>,
    pub created_at: Timestamp,
    pub updated_at: Timestamp,
}

impl Note {
    pub fn validate(&self) -> Result<(), DomainError> {
        if self.title.trim().is_empty() && self.body.trim().is_empty() {
            return Err(DomainError::Invalid("A note needs a title or some text".into()));
        }
        Ok(())
    }
}
