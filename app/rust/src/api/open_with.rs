//! Opening files and folders in Somme from outside it: what a copy of Somme
//! started later was asked to open, and the system's "Open With".

use std::path::PathBuf;

use flutter_rust_bridge::frb;
use futures::channel::mpsc;
use futures::StreamExt as _;
use parking_lot::Mutex;
use somme_core::open_with::{self, Listening};
use somme_core::runtime;

use super::app::ApiError;
use crate::frb_generated::StreamSink;
use crate::state;

/// The link later copies of Somme reach this one by. Dropped when the app quits.
static LISTENING: Mutex<Option<Listening>> = Mutex::new(None);

/// Gives `paths` to the Somme that already runs, which also comes to the
/// front. True when one took them: this copy must quit then, as only one
/// Somme opens the database. Asked before the core starts.
///
/// `dir` is for tests: the data folder of the Somme to reach.
#[frb(sync)]
pub fn open_hand_over(paths: Vec<String>, dir: Option<String>) -> bool {
    if runtime::init().is_err() {
        return false;
    }
    let data_dir = match dir {
        Some(dir) => PathBuf::from(dir),
        None => match somme_core::services::data_dir() {
            Ok(dir) => dir,
            Err(_) => return false,
        },
    };
    let paths: Vec<PathBuf> = paths.into_iter().map(PathBuf::from).collect();
    open_with::hand_over(&data_dir, &paths)
}

/// What copies of Somme started later are asked to open: one list of paths
/// each time, which may be empty when a copy only wants this one in front.
pub fn open_listen(sink: StreamSink<Vec<String>>) -> Result<(), ApiError> {
    let app = state::app()?;
    let (asks, mut asked) = mpsc::unbounded();
    let listening = open_with::listen(&app.services.data_dir, asks)
        .map_err(|err| ApiError::new("failed", format!("Other copies of Somme can't reach this one: {err}")))?;
    *LISTENING.lock() = Some(listening);
    runtime::handle().spawn(async move {
        while let Some(paths) = asked.next().await {
            let paths = paths.iter().map(|path| path.display().to_string()).collect();
            if sink.add(paths).is_err() {
                break;
            }
        }
    });
    Ok(())
}

/// Stops taking paths from other copies, when the app quits.
pub(crate) fn stop() {
    LISTENING.lock().take();
}

/// Whether Somme asks before it goes in the system's "Open With". The Mac
/// app says by itself what it opens, so there is nothing to set up there.
#[frb(sync)]
pub fn open_with_asks() -> bool {
    open_with::ASKS
}

/// Puts Somme in the system's "Open With" for text files and folders, or
/// takes it out. A test only writes down what it would do.
pub async fn open_with_apply(on: bool) -> Result<(), ApiError> {
    let data_dir = state::app()?.services.data_dir.clone();
    runtime::handle()
        .spawn_blocking(move || open_with::apply(&data_dir, on))
        .await
        .map_err(|err| ApiError::new("failed", err.to_string()))?
        .map_err(|err| ApiError::new("failed", format!("{err:#}")))
}
