//! Theme and font choices follow the account. They are kept in the synced
//! database, so every signed-in device shows the same look.

use std::sync::atomic::{AtomicU64, Ordering};

use parking_lot::Mutex;
use serde::{Deserialize, Serialize};

use crate::services::Services;
use crate::settings::{Appearance, Settings, SettingsStore};

const KEY: &str = "look";

#[derive(Clone, Debug, PartialEq, Serialize, Deserialize)]
#[serde(default, rename_all = "camelCase")]
struct Look {
    appearance: Appearance,
    dark_theme: String,
    light_theme: String,
    terminal_matches_theme: bool,
    terminal_theme: String,
    font_family: String,
    font_everywhere: bool,
    font_size: f32,
    ui_font_size: f32,
    line_height: f32,
}

impl Look {
    fn of(s: &Settings) -> Self {
        Self {
            appearance: s.appearance,
            dark_theme: s.dark_theme.clone(),
            light_theme: s.light_theme.clone(),
            terminal_matches_theme: s.terminal_matches_theme,
            terminal_theme: s.terminal_theme.clone(),
            font_family: s.font_family.clone(),
            font_everywhere: s.font_everywhere,
            font_size: s.font_size,
            ui_font_size: s.ui_font_size,
            line_height: s.line_height,
        }
    }

    fn apply(self, s: &mut Settings) {
        s.appearance = self.appearance;
        s.dark_theme = self.dark_theme;
        s.light_theme = self.light_theme;
        s.terminal_matches_theme = self.terminal_matches_theme;
        s.terminal_theme = self.terminal_theme;
        s.font_family = self.font_family;
        s.font_everywhere = self.font_everywhere;
        s.font_size = self.font_size;
        s.ui_font_size = self.ui_font_size;
        s.line_height = self.line_height;
        // Another device may still have a theme this version dropped.
        s.replace_retired_themes();
    }
}

impl Default for Look {
    fn default() -> Self {
        Self::of(&Settings::default())
    }
}

/// What the app remembers between a read and a write of the look.
#[derive(Default)]
pub struct LookSync {
    /// The look last read from or written to the database, so a change that
    /// came from there is not written back.
    last: Mutex<Option<Look>>,
    /// Goes up on every local change, so an older read never undoes it.
    version: AtomicU64,
}

impl LookSync {
    /// Starts from the look this device has now.
    pub fn new(settings: &Settings) -> Self {
        Self { last: Mutex::new(Some(Look::of(settings))), version: AtomicU64::new(0) }
    }

    /// Writes the look to the database when it changed here. Call after
    /// every change of the settings.
    pub async fn save(&self, services: &Services, settings: &Settings) {
        let look = Look::of(settings);
        {
            let mut last = self.last.lock();
            if last.as_ref() == Some(&look) {
                return;
            }
            *last = Some(look.clone());
            self.version.fetch_add(1, Ordering::SeqCst);
        }
        let raw = match serde_json::to_string(&look) {
            Ok(raw) => raw,
            Err(err) => return tracing::warn!(%err, "could not encode the look"),
        };
        if let Err(err) = services.preferences.set(KEY, &raw).await {
            tracing::warn!(%err, "could not save the look");
        }
    }

    /// Reads the look from the database and uses it here. Runs at start and
    /// whenever synced data arrives. True when the settings changed.
    pub async fn pull(&self, services: &Services, store: &SettingsStore) -> bool {
        let version = self.version.load(Ordering::SeqCst);
        let stored = services.preferences.get(KEY).await;
        if self.version.load(Ordering::SeqCst) != version {
            return false;
        }
        match stored.map(|raw| raw.map(|raw| serde_json::from_str::<Look>(&raw))) {
            Ok(Some(Ok(look))) => {
                *self.last.lock() = Some(look.clone());
                if look == store.read(Look::of) {
                    return false;
                }
                store.update(|settings| look.apply(settings));
                true
            }
            // Nothing saved yet, so this device's look becomes the account's,
            // when it is one the user chose. A new install's own look is not:
            // the account's may just not have arrived yet, and saving this
            // one would put it in its place on every computer.
            Ok(None) => {
                let here = store.get();
                if Look::of(&here) != Look::default() {
                    *self.last.lock() = None;
                    self.save(services, &here).await;
                }
                false
            }
            Ok(Some(Err(err))) => {
                tracing::warn!(%err, "could not read the saved look");
                false
            }
            Err(err) => {
                tracing::warn!(%err, "could not load the saved look");
                false
            }
        }
    }
}

#[cfg(test)]
mod tests {
    use super::*;

    #[test]
    fn the_look_is_only_what_shows() {
        let mut here = Settings::default();
        let look = Look {
            dark_theme: "Nord".to_owned(),
            font_size: 15.,
            ..Look::default()
        };
        let scrollback = here.scrollback_lines;
        look.clone().apply(&mut here);
        assert_eq!(Look::of(&here), look);
        assert_eq!(here.scrollback_lines, scrollback, "other settings stay as they were");
        // Old saved looks lack new fields: they read with the defaults.
        let old: Look = serde_json::from_str(r#"{"darkTheme":"Nord"}"#).unwrap();
        assert_eq!(old.dark_theme, "Nord");
        assert_eq!(old.font_size, Settings::default().font_size);
    }

    #[tokio::test]
    async fn a_new_install_does_not_put_its_look_on_the_account() {
        let dir = tempfile::tempdir().unwrap();
        let (events, _) = futures::channel::mpsc::unbounded();
        let services = Services::build_at(dir.path().to_owned(), true, events).await.unwrap();
        let store = SettingsStore::load(dir.path());
        let sync = LookSync::new(&store.get());

        // Nothing on the account, and the look here is the one a new install has.
        assert!(!sync.pull(&services, &store).await);
        assert_eq!(services.preferences.get(KEY).await.unwrap(), None, "a new install's look stays here");

        // The account's arrives: it is used here.
        let account = Look {
            dark_theme: "Nord".to_owned(),
            ..Look::default()
        };
        services.preferences.set(KEY, &serde_json::to_string(&account).unwrap()).await.unwrap();
        assert!(sync.pull(&services, &store).await);
        assert_eq!(store.get().dark_theme, "Nord");
    }

    #[tokio::test]
    async fn a_chosen_look_goes_to_an_account_that_has_none() {
        let dir = tempfile::tempdir().unwrap();
        let (events, _) = futures::channel::mpsc::unbounded();
        let services = Services::build_at(dir.path().to_owned(), true, events).await.unwrap();
        let store = SettingsStore::load(dir.path());
        store.update(|settings| settings.dark_theme = "Dracula".to_owned());
        let sync = LookSync::new(&store.get());
        assert!(!sync.pull(&services, &store).await);
        let saved: Look = serde_json::from_str(&services.preferences.get(KEY).await.unwrap().unwrap()).unwrap();
        assert_eq!(saved.dark_theme, "Dracula");
    }
}
