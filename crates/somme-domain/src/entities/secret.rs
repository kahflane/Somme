use crate::values::{Id, Sealed, Timestamp};

/// A secret, or a project of them, kept sealed with the vault: its JSON
/// holds names and values for terminals, so only someone who can unlock may
/// read it.
#[derive(Debug, Clone, PartialEq)]
pub struct Secret {
    pub id: Id,
    pub document: Sealed,
    pub created_at: Timestamp,
    pub updated_at: Timestamp,
}
