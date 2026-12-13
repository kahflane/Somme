//! Finding files and folders for the command palette: by name, or by the
//! text in them. Hits arrive as they turn up.

use std::collections::HashMap;
use std::path::PathBuf;
use std::sync::atomic::{AtomicBool, Ordering};
use std::sync::Arc;

use flutter_rust_bridge::frb;
use parking_lot::Mutex;
use somme_core::search::{self, Find, Hit, Place};
use somme_core::terminal::disk::Disk;

use super::terminal::term_disk;
use crate::frb_generated::StreamSink;

/// The searches running now, by the number the app gave each, with the flag
/// that tells it to stop.
static RUNNING: Mutex<Option<HashMap<u64, Arc<AtomicBool>>>> = Mutex::new(None);

/// Hits sent to the app in one go.
const BATCH: usize = 64;

pub enum FindKind {
    /// Files and folders whose names hold the query.
    Names,
    /// Lines in files that hold the query.
    Text,
}

/// Where to look.
pub enum SearchPlace {
    /// A folder where a terminal's shell runs: this computer or its server.
    Shell { term: u64, dir: String },
    /// A folder on this computer.
    Folder { dir: String },
    /// The home folder on this computer.
    Home,
    /// Everything on this computer.
    Computer,
}

pub struct SearchHit {
    pub path: String,
    pub folder: bool,
    /// For text: the line's number, from 1.
    pub line: Option<u32>,
    /// For text: the line.
    pub text: Option<String>,
}

pub enum SearchEvent {
    Hits(Vec<SearchHit>),
    /// The search is over. `error` says why it could not look, if it could not.
    Done { error: Option<String> },
}

/// The most hits a search gives. More than that, and typing more is the way.
#[frb(sync)]
pub fn search_max_hits() -> u32 {
    search::MAX_HITS as u32
}

/// The home folder on this computer.
#[frb(sync)]
pub fn search_local_home() -> Option<String> {
    Disk::Local.home().map(|home| home.to_string_lossy().into_owned())
}

/// Looks for `query` and sends hits as they turn up, then `Done`. `id` is
/// the app's own number for this search, for [`search_stop`].
pub async fn search_run(id: u64, place: SearchPlace, find: FindKind, query: String, sink: StreamSink<SearchEvent>) {
    let stop = Arc::new(AtomicBool::new(false));
    RUNNING.lock().get_or_insert_with(HashMap::new).insert(id, stop.clone());
    let error = look(place, find, query, stop.clone(), &sink).await.err();
    if let Some(running) = RUNNING.lock().as_mut() {
        running.remove(&id);
    }
    if !stop.load(Ordering::Relaxed) {
        let _ = sink.add(SearchEvent::Done { error });
    }
}

/// Tells a search to stop. Nothing more comes from it.
#[frb(sync)]
pub fn search_stop(id: u64) {
    if let Some(stop) = RUNNING.lock().as_ref().and_then(|running| running.get(&id)) {
        stop.store(true, Ordering::Relaxed);
    }
}

async fn look(place: SearchPlace, find: FindKind, query: String, stop: Arc<AtomicBool>, sink: &StreamSink<SearchEvent>) -> Result<(), String> {
    let find = match find {
        FindKind::Names => Find::Names,
        FindKind::Text => Find::Text,
    };
    let (disk, place) = match place {
        SearchPlace::Shell { term, dir } => {
            let disk = term_disk(term).await.map_err(|_| "Can't reach the files on this server.".to_owned())?;
            (disk, Place::Folder(PathBuf::from(dir)))
        }
        SearchPlace::Folder { dir } => (Disk::Local, Place::Folder(PathBuf::from(dir))),
        SearchPlace::Home => (Disk::Local, Place::Folder(Disk::Local.home().unwrap_or_default())),
        SearchPlace::Computer => (Disk::Local, Place::Computer),
    };
    let (tx, mut rx) = tokio::sync::mpsc::unbounded_channel::<Hit>();
    let flag = stop.clone();
    // The search runs by itself. The channel closes when it is over.
    let work = disk.run(move |disk| {
        let send = move |hit: Hit| {
            let _ = tx.send(hit);
        };
        search::search(disk, &place, find, &query, &flag, &send)
    });
    let mut batch = Vec::with_capacity(BATCH);
    while rx.recv_many(&mut batch, BATCH).await > 0 {
        if stop.load(Ordering::Relaxed) {
            break;
        }
        let hits = batch
            .drain(..)
            .map(|hit| {
                let (line, text) = hit.line.unzip();
                SearchHit { path: hit.path.to_string_lossy().into_owned(), folder: hit.folder, line, text }
            })
            .collect();
        if sink.add(SearchEvent::Hits(hits)).is_err() {
            // Nobody listens any more.
            stop.store(true, Ordering::Relaxed);
            break;
        }
    }
    work.await
}
