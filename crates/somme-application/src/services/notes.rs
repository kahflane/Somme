use std::sync::Arc;

use somme_domain::{Id, Note, Repository, new_id, now};

use crate::dto::{NoteInput, NoteView};
use crate::error::{AppError, AppResult};

/// The colours a note can have. Anything else is shown plain.
const COLORS: &[&str] = &["yellow", "orange", "green", "blue", "purple", "pink"];

pub struct NoteService {
    repo: Arc<dyn Repository<Note>>,
}

impl NoteService {
    pub fn new(repo: Arc<dyn Repository<Note>>) -> Self {
        Self { repo }
    }

    /// Every note, the last changed first.
    pub async fn list(&self) -> AppResult<Vec<NoteView>> {
        let mut items = self.repo.list().await?;
        items.sort_by_key(|n| std::cmp::Reverse(n.updated_at));
        Ok(items.into_iter().map(Into::into).collect())
    }

    pub async fn save(&self, input: NoteInput) -> AppResult<NoteView> {
        let stamp = now();
        let existing = match input.id {
            Some(id) => Some(self.repo.get(id).await?.ok_or(AppError::NotFound("note"))?),
            None => None,
        };
        let mut hosts = input.hosts;
        hosts.dedup();
        let folder = input.folder.map(|f| f.trim().trim_end_matches('/').to_owned()).filter(|f| !f.is_empty());
        let note = Note {
            id: existing.as_ref().map_or_else(new_id, |n| n.id),
            title: input.title.trim().to_owned(),
            body: input.body.trim_end().to_owned(),
            color: if COLORS.contains(&input.color.as_str()) { input.color } else { String::new() },
            pinned: input.pinned,
            floating: input.floating,
            folded: input.folded,
            archived: input.archived,
            hosts,
            folder,
            created_at: existing.as_ref().map_or(stamp, |n| n.created_at),
            updated_at: stamp,
        };
        note.validate()?;
        self.repo.save(&note).await?;
        Ok(note.into())
    }

    pub async fn delete(&self, id: Id) -> AppResult<()> {
        Ok(self.repo.delete(id).await?)
    }
}

#[cfg(test)]
mod tests {
    use std::collections::HashMap;

    use async_trait::async_trait;
    use std::sync::Mutex;
    use somme_domain::RepositoryError;

    use super::*;

    #[derive(Default)]
    struct Memory(Mutex<HashMap<Id, Note>>);

    #[async_trait]
    impl Repository<Note> for Memory {
        async fn list(&self) -> Result<Vec<Note>, RepositoryError> {
            Ok(self.0.lock().unwrap().values().cloned().collect())
        }
        async fn get(&self, id: Id) -> Result<Option<Note>, RepositoryError> {
            Ok(self.0.lock().unwrap().get(&id).cloned())
        }
        async fn save(&self, item: &Note) -> Result<(), RepositoryError> {
            self.0.lock().unwrap().insert(item.id, item.clone());
            Ok(())
        }
        async fn delete(&self, id: Id) -> Result<(), RepositoryError> {
            self.0.lock().unwrap().remove(&id);
            Ok(())
        }
    }

    fn input(title: &str, body: &str) -> NoteInput {
        NoteInput {
            id: None,
            title: title.into(),
            body: body.into(),
            color: String::new(),
            pinned: false,
            floating: false,
            folded: false,
            archived: false,
            hosts: vec![],
            folder: None,
        }
    }

    #[tokio::test]
    async fn a_note_is_saved_cleaned_and_listed_newest_first() {
        let notes = NoteService::new(Arc::new(Memory::default()));
        let first = notes.save(input("Ports", "3000 web")).await.unwrap();
        std::thread::sleep(std::time::Duration::from_millis(2));
        let mut second = input("  Deploy  ", "- [ ] tag\n\n");
        second.color = "teal-ish".into();
        second.folder = Some(" ~/work/app/ ".into());
        let second = notes.save(second).await.unwrap();
        assert_eq!(second.title, "Deploy");
        assert_eq!(second.body, "- [ ] tag");
        assert_eq!(second.color, "", "an unknown colour is dropped");
        assert_eq!(second.folder.as_deref(), Some("~/work/app"));
        let ids: Vec<_> = notes.list().await.unwrap().into_iter().map(|n| n.id).collect();
        assert_eq!(ids, vec![second.id, first.id]);
    }

    #[tokio::test]
    async fn an_empty_note_is_refused_and_an_edit_keeps_its_birth() {
        let notes = NoteService::new(Arc::new(Memory::default()));
        assert!(notes.save(input(" ", "\n")).await.is_err());
        let saved = notes.save(input("", "just text")).await.unwrap();
        let mut edit = input("Now titled", "just text");
        edit.id = Some(saved.id);
        edit.pinned = true;
        let edited = notes.save(edit).await.unwrap();
        assert_eq!((edited.id, edited.created_at, edited.pinned), (saved.id, saved.created_at, true));
        notes.delete(saved.id).await.unwrap();
        assert!(notes.list().await.unwrap().is_empty());
    }
}
