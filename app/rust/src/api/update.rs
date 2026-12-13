//! Updates: what GitHub says is new, and installing it when the user asks.
//! Nothing is downloaded before that.

use std::sync::Arc;

use flutter_rust_bridge::frb;
use parking_lot::Mutex;
use somme_core::runtime;
use somme_core::update::install::Way;
use somme_core::update::release::{self, Version};
use somme_core::update::{self, Stage, Updates};

use super::app::{run, ApiError, AppEvent};
use crate::state::{self, App};

/// The app's one updater. None until the app started.
static UPDATES: Mutex<Option<Arc<Updates>>> = Mutex::new(None);

/// Where installing is.
pub enum UpdateStage {
    Idle,
    Downloading { done: u64, total: u64 },
    /// The download is being checked.
    Checking,
    /// The new app is ready: Somme must quit now.
    Restarting,
    /// What went wrong, in plain words.
    Failed(String),
}

/// A newer Somme that is out.
pub struct UpdateDto {
    /// Like `1.2.3`.
    pub version: String,
    /// The version of this copy.
    pub running: String,
    /// What's new, as short plain text. May be empty.
    pub notes: String,
    /// The release on github.com.
    pub page: String,
    /// Somme can install it itself. Else it only offers the page.
    pub installs: bool,
    /// Why it can't install it itself.
    pub why: Option<String>,
    pub stage: UpdateStage,
}

/// The version of this copy of Somme.
fn running() -> Version {
    Version::parse(env!("CARGO_PKG_VERSION")).unwrap_or(Version(0, 0, 0))
}

fn make(app: &App, api: String) -> Arc<Updates> {
    Arc::new(Updates::new(running(), app.services.data_dir.clone(), api, || {
        state::events().send(AppEvent::UpdateChanged);
    }))
}

fn updates() -> Option<Arc<Updates>> {
    UPDATES.lock().clone()
}

/// Starts checking: once soon after the start, then every few hours. A
/// test never asks GitHub by itself.
pub(crate) fn start(app: &'static App) {
    if state::test_mode() {
        return;
    }
    let updates = make(app, release::API.to_owned());
    *UPDATES.lock() = Some(updates.clone());
    runtime::handle().spawn(async move {
        tokio::time::sleep(update::FIRST_CHECK).await;
        loop {
            let wait = if app.settings.get().check_updates {
                if updates.check().await {
                    update::EVERY
                } else {
                    update::RETRY
                }
            } else {
                update::IDLE
            };
            tokio::time::sleep(wait).await;
        }
    });
}

/// Points the updater at a stand-in for GitHub on this computer. Tests only.
#[frb(sync)]
pub fn update_use_fake(base: String) -> Result<(), ApiError> {
    if !state::test_mode() {
        return Err(ApiError::new("update", "Only a test can do this."));
    }
    if !base.starts_with("http://127.0.0.1:") {
        return Err(ApiError::new("update", "The stand-in must be on this computer."));
    }
    *UPDATES.lock() = Some(make(state::app()?, base));
    Ok(())
}

/// Asks GitHub now. False when it could not be asked.
pub async fn update_check() -> bool {
    let Some(updates) = updates() else { return false };
    run(async move { updates.check().await }).await
}

/// The update to show: newer than this copy, not put off with Later, and
/// checks are on.
#[frb(sync)]
pub fn update_shown() -> Option<UpdateDto> {
    let settings = state::app().ok()?.settings.get();
    if !settings.check_updates {
        return None;
    }
    let updates = updates()?;
    let found = updates.shown(settings.update_later.as_deref())?;
    let (installs, why) = match &found.way {
        Way::Install(_) => (true, None),
        Way::Page(why) => (false, Some((*why).to_owned())),
    };
    Some(UpdateDto {
        version: found.release.version.to_string(),
        running: updates.running().to_string(),
        notes: found.release.notes.clone(),
        page: found.release.page(),
        installs,
        why,
        stage: match updates.stage() {
            Stage::Idle => UpdateStage::Idle,
            Stage::Downloading { done, total } => UpdateStage::Downloading { done, total },
            Stage::Checking => UpdateStage::Checking,
            Stage::Restarting => UpdateStage::Restarting,
            Stage::Failed(why) => UpdateStage::Failed(why),
        },
    })
}

/// Downloads and checks the update, and starts the script that swaps the
/// apps. True when it started: the app must quit now, so it can. What went
/// wrong is in the stage.
pub async fn update_install() -> Result<bool, ApiError> {
    // A test downloads nothing and never replaces an app.
    if state::test_mode() {
        return Err(ApiError::new("update", "A test installs no update."));
    }
    let app = state::app()?;
    let Some(updates) = updates() else { return Ok(false) };
    let Some(found) = updates.shown(app.settings.get().update_later.as_deref()) else { return Ok(false) };
    Ok(run(async move { updates.install(&found).await }).await)
}
