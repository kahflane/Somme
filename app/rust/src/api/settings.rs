//! Settings. They travel as JSON, with the same names the settings file
//! uses, so a new setting needs no change here.

use flutter_rust_bridge::frb;
use somme_core::settings::Settings;

use super::app::ApiError;
use crate::state;

/// All settings, as JSON.
#[frb(sync)]
pub fn settings_get() -> Result<String, ApiError> {
    let settings = state::app()?.settings.get();
    serde_json::to_string(&settings).map_err(|err| ApiError::new("failed", err.to_string()))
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
    let settings: Settings =
        serde_json::from_value(value).map_err(|err| ApiError::new("validation", format!("Bad settings: {err}")))?;
    app.settings.replace(settings.clone());
    // The agents' server and the background service follow the settings.
    super::agents::settings_changed();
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
