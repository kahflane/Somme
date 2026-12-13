//! Voice typing: talk, and the words go into the command box. The speech
//! model runs on this computer, so nothing said is sent anywhere.

use std::sync::Arc;

use flutter_rust_bridge::frb;
use parking_lot::Mutex;
use somme_core::runtime;
use somme_core::voice::{Phase, Voice, VoiceModel, LANGUAGES};

use super::app::{ApiError, AppEvent};
use crate::state::{self, App};

/// The app's one voice. None until the app started.
static VOICE: Mutex<Option<Arc<Voice>>> = Mutex::new(None);

pub enum VoicePhase {
    Idle,
    /// Recording.
    Listening,
    /// Turning the recording into text.
    Writing,
}

pub struct VoiceDownloadDto {
    pub done: u64,
    pub total: u64,
}

pub struct VoiceDto {
    pub phase: VoicePhase,
    /// The terminal it listens or writes for.
    pub owner: Option<u64>,
    /// The model picked in settings is downloaded whole.
    pub ready: bool,
    /// Download sizes, like "575 MB".
    pub best_size: String,
    pub small_size: String,
    pub download: Option<VoiceDownloadDto>,
    /// What went wrong with the last download.
    pub download_error: Option<String>,
}

pub struct VoiceLanguage {
    /// Whisper's code, like "en". "auto" lets it guess from the speech.
    pub code: String,
    pub name: String,
}

pub(crate) fn start(app: &'static App) {
    let voice = Voice::new(&app.services.data_dir, || state::events().send(AppEvent::VoiceChanged));
    *VOICE.lock() = Some(voice);
}

/// Lets go of the microphone and the model, before the app ends.
pub(crate) fn stop() {
    if let Some(voice) = VOICE.lock().as_ref() {
        voice.shutdown();
    }
}

fn voice() -> Result<Arc<Voice>, ApiError> {
    VOICE.lock().clone().ok_or_else(|| ApiError::new("not_started", "Somme has not started yet."))
}

fn told(message: String) -> ApiError {
    ApiError::new("voice", message)
}

fn chosen() -> VoiceModel {
    state::app().map(|app| app.settings.get().voice_model).unwrap_or_default()
}

fn model(name: &str) -> VoiceModel {
    match name {
        "small" => VoiceModel::Small,
        _ => VoiceModel::Best,
    }
}

#[frb(sync)]
pub fn voice_state() -> Option<VoiceDto> {
    let voice = voice().ok()?;
    let (phase, owner) = match voice.phase() {
        Phase::Idle => (VoicePhase::Idle, None),
        Phase::Listening { owner } => (VoicePhase::Listening, Some(owner)),
        Phase::Writing { owner } => (VoicePhase::Writing, Some(owner)),
    };
    Some(VoiceDto {
        phase,
        owner,
        ready: voice.ready(chosen()),
        best_size: VoiceModel::Best.size(),
        small_size: VoiceModel::Small.size(),
        download: voice.download().map(|(done, total)| VoiceDownloadDto { done, total }),
        download_error: voice.download_error(),
    })
}

/// How loud the microphone is right now, from 0 to 1. For the wave.
#[frb(sync)]
pub fn voice_level() -> f32 {
    voice().map_or(0., |voice| voice.level())
}

/// The languages offered, with "Detect from speech" first.
#[frb(sync)]
pub fn voice_languages() -> Vec<VoiceLanguage> {
    LANGUAGES.iter().map(|(code, name)| VoiceLanguage { code: (*code).to_owned(), name: (*name).to_owned() }).collect()
}

/// Downloads a speech model, `best` or `small`, and the small file that
/// finds speech. The state says how far it is.
#[frb(sync)]
pub fn voice_download(name: String) -> Result<(), ApiError> {
    // A test downloads nothing.
    if state::test_mode() {
        return Err(told("A test downloads no speech model.".to_owned()));
    }
    voice()?.start_download(model(&name));
    Ok(())
}

#[frb(sync)]
pub fn voice_cancel_download() {
    if let Ok(voice) = voice() {
        voice.cancel_download();
    }
}

/// Deletes a speech model, `best` or `small`, from disk.
#[frb(sync)]
pub fn voice_delete(name: String) {
    if let Ok(voice) = voice() {
        voice.delete(model(&name));
    }
}

/// Starts recording for the terminal `owner`.
pub async fn voice_listen(owner: u64) -> Result<(), ApiError> {
    let voice = voice()?;
    let model = chosen();
    runtime::handle()
        .spawn_blocking(move || voice.listen(owner, model))
        .await
        .map_err(|err| told(err.to_string()))?
        .map_err(told)
}

/// Stops recording and gives the words spoken.
pub async fn voice_finish() -> Result<String, ApiError> {
    let voice = voice()?;
    let settings = state::app()?.settings.get();
    runtime::handle()
        .spawn_blocking(move || voice.finish(settings.voice_model, &settings.voice_language))
        .await
        .map_err(|err| told(err.to_string()))?
        .map_err(told)
}

/// Stops recording without writing anything.
#[frb(sync)]
pub fn voice_cancel() {
    if let Ok(voice) = voice() {
        voice.cancel();
    }
}

/// Stops recording for `owner`, a terminal that has closed.
#[frb(sync)]
pub fn voice_release(owner: u64) {
    if let Ok(voice) = voice() {
        voice.release(owner);
    }
}

/// With words given, nothing real is used: the model counts as downloaded,
/// no microphone opens, and every recording turns into these words. Tests only.
#[frb(sync)]
pub fn voice_pretend(words: Option<String>) -> Result<(), ApiError> {
    if !state::test_mode() {
        return Err(told("Only a test can do this.".to_owned()));
    }
    voice()?.pretend(words);
    Ok(())
}
