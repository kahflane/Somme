//! Settings. They travel as JSON, with the same names the settings file
//! uses, so a new setting needs no change here.

use flutter_rust_bridge::frb;
use somme_core::settings::Settings;

use super::app::{run, ApiError};
use crate::state;

/// All settings, as JSON.
#[frb(sync)]
pub fn settings_get() -> Result<String, ApiError> {
    let settings = state::app()?.settings.get();
    serde_json::to_string(&settings).map_err(|err| ApiError::new("failed", err.to_string()))
}

/// The settings a new install starts with, as JSON, for "reset to default".
#[frb(sync)]
pub fn settings_defaults() -> String {
    serde_json::to_string(&Settings::default()).unwrap_or_else(|_| "{}".to_owned())
}

/// Changes the settings named in `patch` (JSON, the same shape as
/// `settings_get` gives, with only what changes), saves, and gives all
/// settings back. A nested object changes only the fields it names.
#[frb(sync)]
pub fn settings_patch(patch: String) -> Result<String, ApiError> {
    let app = state::app()?;
    let patch: serde_json::Value =
        serde_json::from_str(&patch).map_err(|err| ApiError::new("validation", format!("Bad settings: {err}")))?;
    let mut value = serde_json::to_value(app.settings.get()).map_err(|err| ApiError::new("failed", err.to_string()))?;
    merge(&mut value, patch);
    let mut settings: Settings =
        serde_json::from_value(value).map_err(|err| ApiError::new("validation", format!("Bad settings: {err}")))?;
    // A patch can only add to a map: an empty name takes a group's name away.
    settings.group_names.retain(|_, name| !name.trim().is_empty());
    app.settings.replace(settings.clone());
    // The agents' server and the background service follow the settings.
    super::agents::settings_changed();
    // Themes and fonts follow the account. A test's folder syncs with no one.
    if !state::test_mode() {
        let saved = settings.clone();
        somme_core::runtime::handle().spawn(async move {
            if let Ok(app) = state::app() {
                app.look.save(&app.services, &saved).await;
            }
        });
    }
    serde_json::to_string(&settings).map_err(|err| ApiError::new("failed", err.to_string()))
}

fn merge(into: &mut serde_json::Value, patch: serde_json::Value) {
    match (into, patch) {
        (serde_json::Value::Object(into), serde_json::Value::Object(patch)) => {
            for (key, value) in patch {
                merge(into.entry(key).or_insert(serde_json::Value::Null), value);
            }
        }
        (into, patch) => *into = patch,
    }
}

/// Reads the themes and fonts the account has and uses them here. Call at
/// start and when synced data arrives. True when the settings changed, so
/// the app reads them again.
pub async fn look_pull() -> bool {
    let Ok(app) = state::app() else { return false };
    if state::test_mode() {
        return false;
    }
    run(async move { app.look.pull(&app.services, &app.settings).await }).await
}

/// The fixed-width fonts on this computer, by name, for the font list.
pub async fn fonts_list() -> Vec<String> {
    run(async move { tokio::task::spawn_blocking(somme_core::fonts::monospace).await.unwrap_or_default() }).await
}
