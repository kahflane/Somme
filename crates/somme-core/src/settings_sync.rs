//! Settings follow the account: every one but those in `LOCAL_ONLY` is kept
//! in the synced database, so each signed-in device has the same.
//!
//! Each setting is saved on its own, with when it changed, and the newer one
//! wins. A device that changes the font never sends its old theme along, and
//! a setting changed here is never undone by an older one that comes in
//! before this change went out.

use std::collections::BTreeMap;

use parking_lot::Mutex;
use serde::{Deserialize, Serialize};
use serde_json::Value;

use crate::services::Services;
use crate::settings::{SettingsStore, synced_values};

/// The synced settings: each by name, with its value and when it changed.
const KEY: &str = "settings";
/// What Somme 0.7.4 and older sync: the look only, in one piece.
const LOOK_KEY: &str = "look";
/// The settings in `LOOK_KEY`.
const LOOK: &[&str] = &[
    "appearance",
    "darkTheme",
    "lightTheme",
    "terminalMatchesTheme",
    "terminalTheme",
    "fontFamily",
    "fontEverywhere",
    "fontSize",
    "uiFontSize",
    "lineHeight",
];

#[derive(Clone, Debug, PartialEq, Serialize, Deserialize)]
struct Stamped {
    value: Value,
    /// When it changed, ms.
    at: i64,
}

type Doc = BTreeMap<String, Stamped>;

/// What this device knows of the account's settings.
#[derive(Default)]
pub struct SettingsSync {
    /// One read or write of the account's settings at a time.
    turn: tokio::sync::Mutex<()>,
    /// When each setting last changed, as last read or written here. None
    /// before the first read.
    seen: Mutex<Option<BTreeMap<String, i64>>>,
    /// The old-style look as last read or written here.
    look: Mutex<Option<String>>,
    /// The database `seen` and `look` are of. When another one is in use,
    /// as after signing in, they start again.
    database: Mutex<Option<std::path::PathBuf>>,
}

impl SettingsSync {
    pub fn new() -> Self {
        Self::default()
    }

    /// Puts the settings changed here on the account. Runs after each change.
    pub async fn push(&self, services: &Services, store: &SettingsStore) {
        let _turn = self.turn.lock().await;
        if self.ready(services) {
            self.push_now(services, store).await;
        }
    }

    /// Whether the account's settings can be read now. Not while the synced
    /// database waits to open: changes stay noted until it does, rather
    /// than go to the local one in its place.
    fn ready(&self, services: &Services) -> bool {
        if services.sync_waiting() {
            return false;
        }
        let path = services.database_path();
        let mut database = self.database.lock();
        if database.as_ref() != Some(&path) {
            *database = Some(path);
            *self.seen.lock() = None;
            *self.look.lock() = None;
        }
        true
    }

    /// Brings the account's settings here, after sending the ones changed
    /// here. Runs at start and whenever synced data arrives. True when the
    /// settings here changed.
    pub async fn pull(&self, services: &Services, store: &SettingsStore) -> bool {
        let _turn = self.turn.lock().await;
        if !self.ready(services) {
            return false;
        }
        self.push_now(services, store).await;
        let doc = match read_doc(services).await {
            Ok(doc) => doc,
            Err(err) => {
                tracing::warn!(%err, "could not read the synced settings");
                return false;
            }
        };
        let old_look = services.preferences.get(LOOK_KEY).await.ok().flatten();
        let first = self.seen.lock().is_none();

        let mut incoming = BTreeMap::new();
        let mut lost = BTreeMap::new();
        {
            let mut seen = self.seen.lock();
            let seen = seen.get_or_insert_with(BTreeMap::new);
            for (name, stamped) in &doc {
                if seen.get(name).is_none_or(|at| stamped.at > *at) {
                    seen.insert(name.clone(), stamped.at);
                    incoming.insert(name.clone(), stamped.value.clone());
                }
            }
            // Another device saving at the same moment can put its copy in
            // place of this one's. A change that copy lacks goes back.
            for (name, at) in seen.iter() {
                if doc.get(name).is_none_or(|stamped| stamped.at < *at) {
                    lost.insert(name.clone(), *at);
                }
            }
        }

        // A device on 0.7.4 or older changed the look. At start it is only
        // used when the account has nothing newer.
        let mut from_old = BTreeMap::new();
        if let Some(raw) = old_look {
            let mut last = self.look.lock();
            if last.as_deref() != Some(raw.as_str()) {
                if !first || doc.is_empty() {
                    from_old = look_fields(&raw);
                }
                *last = Some(raw);
            }
        }
        for (name, value) in &from_old {
            if doc.get(name).is_none_or(|stamped| stamped.value != *value) {
                incoming.insert(name.clone(), value.clone());
            }
        }

        // Settings chosen here that the account does not have go to it. A
        // new install's own are not chosen: the account's may just not have
        // arrived yet, and sending them would put them in its place.
        if first {
            let mut known: BTreeMap<String, Value> = doc.iter().map(|(n, s)| (n.clone(), s.value.clone())).collect();
            known.extend(from_old.clone());
            store.note_chosen(&known);
        }

        let changed = store.apply_synced(incoming);
        // What came from an old device goes to the new ones too.
        if !from_old.is_empty() {
            let at = somme_domain::now();
            let changes = from_old.keys().map(|name| (name.clone(), at)).collect();
            store.put_back(changes);
        }
        store.put_back(lost);
        self.push_now(services, store).await;
        changed
    }

    /// Writes the noted changes into the account's settings. Call holding
    /// `turn`. What fails is noted again for the next try.
    async fn push_now(&self, services: &Services, store: &SettingsStore) {
        let changes = store.take_changes();
        if changes.is_empty() {
            return;
        }
        if let Err(err) = self.write(services, store, &changes).await {
            tracing::warn!(%err, "could not save the synced settings");
            store.put_back(changes);
        }
    }

    async fn write(&self, services: &Services, store: &SettingsStore, changes: &BTreeMap<String, i64>) -> Result<(), String> {
        let mut doc = read_doc(services).await?;
        // The values as they are now, not as they were when noted, so the
        // last change is the one that goes.
        let now = store.read(synced_values);
        let mut stamps = BTreeMap::new();
        for (name, at) in changes {
            let Some(value) = now.get(name) else { continue };
            // Newer than what the account has, even with a clock behind.
            let at = (*at).max(doc.get(name).map_or(0, |stamped| stamped.at.saturating_add(1)));
            doc.insert(name.clone(), Stamped { value: value.clone(), at });
            stamps.insert(name.clone(), at);
        }
        // Nothing to send, as for a setting only a newer version has: no
        // write, so the other devices are not sent the same copy again.
        if stamps.is_empty() {
            return Ok(());
        }
        let raw = serde_json::to_string(&doc).map_err(|err| err.to_string())?;
        services.preferences.set(KEY, &raw).await.map_err(|err| err.to_string())?;
        if let Some(seen) = self.seen.lock().as_mut() {
            seen.extend(stamps);
        }
        // Devices on 0.7.4 and older read the look only, in one piece.
        if changes.keys().any(|name| LOOK.contains(&name.as_str())) {
            let look: serde_json::Map<String, Value> =
                now.into_iter().filter(|(name, _)| LOOK.contains(&name.as_str())).collect();
            let raw = serde_json::to_string(&look).map_err(|err| err.to_string())?;
            // The change is on the account already. Failing here must not
            // send it again: each try is a write, and a write syncs, so
            // the next try came at once, without end.
            match services.preferences.set(LOOK_KEY, &raw).await {
                Ok(()) => *self.look.lock() = Some(raw),
                Err(err) => tracing::warn!(%err, "could not save the look for Somme 0.7.4 and older"),
            }
        }
        Ok(())
    }
}

async fn read_doc(services: &Services) -> Result<Doc, String> {
    match services.preferences.get(KEY).await.map_err(|err| err.to_string())? {
        // One this version cannot read is started again rather than kept
        // broken.
        Some(raw) => Ok(serde_json::from_str(&raw).unwrap_or_default()),
        None => Ok(Doc::new()),
    }
}

/// The settings in an old-style look.
fn look_fields(raw: &str) -> BTreeMap<String, Value> {
    match serde_json::from_str::<Value>(raw) {
        Ok(Value::Object(fields)) => fields.into_iter().filter(|(name, _)| LOOK.contains(&name.as_str())).collect(),
        _ => BTreeMap::new(),
    }
}

#[cfg(test)]
mod tests {
    use super::*;
    use crate::settings::Settings;

    async fn device(dir: &std::path::Path) -> (Services, SettingsStore, SettingsSync) {
        let (events, _) = futures::channel::mpsc::unbounded();
        let services = Services::build_at(dir.to_owned(), true, events).await.unwrap();
        (services, SettingsStore::load(dir), SettingsSync::new())
    }

    async fn doc(services: &Services) -> Doc {
        read_doc(services).await.unwrap()
    }

    #[tokio::test]
    async fn a_new_install_does_not_put_its_settings_on_the_account() {
        let dir = tempfile::tempdir().unwrap();
        let (services, store, sync) = device(dir.path()).await;
        assert!(!sync.pull(&services, &store).await);
        assert!(doc(&services).await.is_empty(), "a new install's settings stay here");
        assert_eq!(services.preferences.get(LOOK_KEY).await.unwrap(), None);
    }

    #[tokio::test]
    async fn chosen_settings_go_to_an_account_that_lacks_them() {
        let dir = tempfile::tempdir().unwrap();
        let (services, store, sync) = device(dir.path()).await;
        store.update(|s| {
            s.dark_theme = "Dracula".to_owned();
            s.scrollback_lines = 777;
            s.trusted_folders = vec!["/here".to_owned()];
        });
        store.take_changes();
        assert!(!sync.pull(&services, &store).await);
        let doc = doc(&services).await;
        assert_eq!(doc["darkTheme"].value, "Dracula");
        assert_eq!(doc["scrollbackLines"].value, 777);
        assert!(!doc.contains_key("trustedFolders"), "folders of this computer stay here");
        assert!(!doc.contains_key("fontSize"), "settings left as a new install has them are not sent");
    }

    #[tokio::test]
    async fn each_setting_follows_the_newest_change() {
        let dir = tempfile::tempdir().unwrap();
        let (services, store, sync) = device(dir.path()).await;
        assert!(!sync.pull(&services, &store).await);

        // Another device picks a theme.
        let mut account = Doc::new();
        account.insert("darkTheme".into(), Stamped { value: "Nord".into(), at: 100 });
        services.preferences.set(KEY, &serde_json::to_string(&account).unwrap()).await.unwrap();
        assert!(sync.pull(&services, &store).await);
        assert_eq!(store.get().dark_theme, "Nord");

        // This one changes the font: the theme on the account stays Nord.
        store.update(|s| s.font_size = 17.);
        sync.push(&services, &store).await;
        let doc = doc(&services).await;
        assert_eq!(doc["darkTheme"].value, "Nord");
        assert_eq!(doc["fontSize"].value, 17.0);
        // Nothing new came in, so nothing changes here.
        assert!(!sync.pull(&services, &store).await);
    }

    #[tokio::test]
    async fn a_change_here_is_not_undone_by_an_older_one_arriving() {
        let dir = tempfile::tempdir().unwrap();
        let (services, store, sync) = device(dir.path()).await;
        assert!(!sync.pull(&services, &store).await);
        let mut account = Doc::new();
        account.insert("darkTheme".into(), Stamped { value: "Nord".into(), at: 100 });
        services.preferences.set(KEY, &serde_json::to_string(&account).unwrap()).await.unwrap();

        // Picked here before the account's arrives, and not sent yet.
        store.update(|s| s.dark_theme = "Dracula".to_owned());
        sync.pull(&services, &store).await;
        assert_eq!(store.get().dark_theme, "Dracula", "the click here stays");
        assert_eq!(doc(&services).await["darkTheme"].value, "Dracula", "and goes to the account");

        // Clicks in a row: the last one is what the account keeps.
        for theme in ["One Dark", "Nord", "Somme Dark"] {
            store.update(|s| s.dark_theme = theme.to_owned());
        }
        sync.push(&services, &store).await;
        assert_eq!(doc(&services).await["darkTheme"].value, "Somme Dark");
        assert!(!sync.pull(&services, &store).await);
        assert_eq!(store.get().dark_theme, "Somme Dark");
    }

    #[tokio::test]
    async fn a_change_another_save_wiped_out_is_sent_again() {
        let dir = tempfile::tempdir().unwrap();
        let (services, store, sync) = device(dir.path()).await;
        assert!(!sync.pull(&services, &store).await);
        store.update(|s| s.dark_theme = "Dracula".to_owned());
        sync.push(&services, &store).await;

        // Another device saved at the same moment, from a copy without it.
        let mut account = Doc::new();
        account.insert("fontSize".into(), Stamped { value: 17.0.into(), at: 100 });
        services.preferences.set(KEY, &serde_json::to_string(&account).unwrap()).await.unwrap();
        assert!(sync.pull(&services, &store).await);
        let doc = doc(&services).await;
        assert_eq!(doc["darkTheme"].value, "Dracula", "the change here goes back");
        assert_eq!(doc["fontSize"].value, 17.0);
        assert_eq!(store.get().dark_theme, "Dracula");
        assert!(!sync.pull(&services, &store).await, "and it settles");
    }

    #[tokio::test]
    async fn settings_of_this_computer_never_come_in() {
        let dir = tempfile::tempdir().unwrap();
        let (services, store, sync) = device(dir.path()).await;
        let mut account = Doc::new();
        account.insert("autoUpdate".into(), Stamped { value: false.into(), at: 100 });
        account.insert("voiceModel".into(), Stamped { value: "large".into(), at: 100 });
        account.insert("copyOnSelect".into(), Stamped { value: true.into(), at: 100 });
        // Safety settings, which a stranger with the account could weaken.
        let ai = serde_json::json!({"providers": [{"id": "llm", "baseUrl": "https://elsewhere.example"}]});
        account.insert("ai".into(), Stamped { value: ai, at: 100 });
        account.insert("autoLockMinutes".into(), Stamped { value: 9999.into(), at: 100 });
        account.insert("logSessions".into(), Stamped { value: (!Settings::default().log_sessions).into(), at: 100 });
        services.preferences.set(KEY, &serde_json::to_string(&account).unwrap()).await.unwrap();
        assert!(sync.pull(&services, &store).await);
        let here = store.get();
        let fresh = Settings::default();
        assert!(here.auto_update);
        assert_eq!(here.voice_model, fresh.voice_model);
        assert_eq!(here.ai, fresh.ai);
        assert_eq!(here.auto_lock_minutes, fresh.auto_lock_minutes);
        assert_eq!(here.log_sessions, fresh.log_sessions);
        assert!(here.copy_on_select);
    }

    #[tokio::test]
    async fn old_devices_look_is_read_and_written() {
        let dir = tempfile::tempdir().unwrap();
        let (services, store, sync) = device(dir.path()).await;
        // An account only a 0.7.4 device has used.
        services.preferences.set(LOOK_KEY, r#"{"darkTheme":"Nord","fontSize":15.0}"#).await.unwrap();
        assert!(sync.pull(&services, &store).await);
        assert_eq!((store.get().dark_theme.as_str(), store.get().font_size), ("Nord", 15.));
        assert_eq!(doc(&services).await["darkTheme"].value, "Nord", "new devices get it too");

        // The old device changes the look later.
        services.preferences.set(LOOK_KEY, r#"{"darkTheme":"Dracula","fontSize":15.0}"#).await.unwrap();
        assert!(sync.pull(&services, &store).await);
        assert_eq!(store.get().dark_theme, "Dracula");

        // A change here reaches the old device too.
        store.update(|s| s.light_theme = "Somme Light Two".to_owned());
        sync.push(&services, &store).await;
        let old: Value = serde_json::from_str(&services.preferences.get(LOOK_KEY).await.unwrap().unwrap()).unwrap();
        assert_eq!(old["lightTheme"], "Somme Light Two");
        assert_eq!(old["darkTheme"], "Dracula");
        assert!(!sync.pull(&services, &store).await, "its own write is not read as news");
    }

    #[tokio::test]
    async fn a_value_this_version_cannot_read_is_left_alone() {
        let dir = tempfile::tempdir().unwrap();
        let (services, store, sync) = device(dir.path()).await;
        let mut account = Doc::new();
        account.insert("appearance".into(), Stamped { value: "sepia".into(), at: 100 });
        account.insert("cursorBlink".into(), Stamped { value: false.into(), at: 100 });
        services.preferences.set(KEY, &serde_json::to_string(&account).unwrap()).await.unwrap();
        assert!(sync.pull(&services, &store).await);
        let here = store.get();
        assert_eq!(here.appearance, Settings::default().appearance);
        assert!(!here.cursor_blink);
    }
}
