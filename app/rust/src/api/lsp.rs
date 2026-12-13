//! Code help from language servers: suggestions while typing, what a name
//! is, where it is defined, the problems in a file, and tidying it up.
//!
//! Lines count from 0 and places in a line are in UTF-16 units, as the
//! editor counts them.

use std::collections::HashMap;
use std::path::{Path, PathBuf};
use std::sync::atomic::{AtomicU64, Ordering};
use std::sync::Arc;

use flutter_rust_bridge::frb;
use parking_lot::Mutex;
use somme_core::editor::language;
use somme_core::editor::lsp::{self, DocHelp, Edit, Event, Item, Missing, Problem, Span, Status};
use somme_core::editor::servers::{self, Installer, State};

use super::app::ApiError;
use crate::frb_generated::StreamSink;
use crate::state;

/// Bigger files get no code help: servers get the whole text with each change.
const MAX_BYTES: usize = 2 * 1024 * 1024;

/// One file a server helps with.
struct Open {
    help: Arc<DocHelp>,
    /// How many editors show it.
    users: usize,
}

/// The files servers help with, by their link.
static FILES: Mutex<Option<HashMap<String, Open>>> = Mutex::new(None);
/// The same files, by the number each editor knows its own by.
static DOCS: Mutex<Option<HashMap<u64, Arc<DocHelp>>>> = Mutex::new(None);
static NEXT: AtomicU64 = AtomicU64::new(1);
static SINK: Mutex<Option<StreamSink<LspEvent>>> = Mutex::new(None);
static INSTALLER: Mutex<Option<Arc<Installer>>> = Mutex::new(None);
/// The one folder a test looks for servers in.
static TEST_SEARCH: Mutex<Option<String>> = Mutex::new(None);

fn installer() -> Result<Arc<Installer>, ApiError> {
    let mut installer = INSTALLER.lock();
    if let Some(installer) = installer.as_ref() {
        return Ok(installer.clone());
    }
    let made = Installer::new(&state::app()?.services.data_dir);
    *installer = Some(made.clone());
    Ok(made)
}

fn doc(id: u64) -> Result<Arc<DocHelp>, ApiError> {
    let doc = DOCS.lock().as_ref().and_then(|docs| docs.get(&id).cloned());
    doc.ok_or_else(|| ApiError::new("gone", "The file is not open any more."))
}

fn failed(err: anyhow::Error) -> ApiError {
    ApiError::new("lsp", err.to_string())
}

fn send(event: LspEvent) {
    if let Some(sink) = SINK.lock().as_ref() {
        let _ = sink.add(event);
    }
}

/// A stretch of a file.
pub struct LspSpan {
    pub line: u32,
    pub character: u32,
    pub end_line: u32,
    pub end_character: u32,
}

impl From<Span> for LspSpan {
    fn from(span: Span) -> Self {
        Self {
            line: span.line,
            character: span.character,
            end_line: span.end_line,
            end_character: span.end_character,
        }
    }
}

/// Text to put in place of a stretch of the file.
pub struct LspEdit {
    pub span: LspSpan,
    pub text: String,
}

impl From<Edit> for LspEdit {
    fn from(edit: Edit) -> Self {
        Self { span: edit.span.into(), text: edit.text }
    }
}

/// Something a server found wrong, or worth a look.
pub struct LspProblem {
    pub span: LspSpan,
    /// 1 for an error, 2 a warning, 3 a note, 4 a hint.
    pub severity: u32,
    pub message: String,
    /// Who says so, like `rustc`.
    pub source: Option<String>,
}

impl From<Problem> for LspProblem {
    fn from(problem: Problem) -> Self {
        Self {
            span: problem.span.into(),
            severity: problem.severity,
            message: problem.message,
            source: problem.source,
        }
    }
}

/// What servers and installs tell the app without being asked.
pub enum LspEvent {
    /// The problems in one file, in place of the ones before.
    Problems { doc: u64, problems: Vec<LspProblem> },
    /// A server started, got ready or stopped: ask `lsp_status` again.
    Changed,
    /// An install ended, well or not.
    Installed { package: String },
}

/// Where what servers say arrives. Call once, after `start`.
pub fn lsp_events(sink: StreamSink<LspEvent>) {
    *SINK.lock() = Some(sink);
    lsp::listen(|event| match event {
        Event::Problems { uri, problems } => {
            let ids: Vec<u64> = DOCS
                .lock()
                .iter()
                .flatten()
                .filter(|(_, help)| help.uri == uri)
                .map(|(id, _)| *id)
                .collect();
            for id in ids {
                send(LspEvent::Problems {
                    doc: id,
                    problems: problems.iter().cloned().map(Into::into).collect(),
                });
            }
        }
        Event::Changed => send(LspEvent::Changed),
    });
}

/// Makes `dir` the one folder servers are looked for in. Tests only: a
/// test never starts a server that is on this computer, and it puts a
/// stand-in there.
#[frb(sync)]
pub fn lsp_use_fake(dir: String) -> Result<(), ApiError> {
    if !state::test_mode() {
        return Err(ApiError::new("lsp", "Only a test can do this."));
    }
    *TEST_SEARCH.lock() = Some(dir);
    Ok(())
}

/// What helps with a file's code.
pub enum LspHelp {
    /// Nothing does. `reason` says what would, when something would.
    Nothing { reason: String },
    /// Somme can get a server for it.
    Installable {
        /// The name to install it by.
        package: String,
        /// What it helps with, like "JSON, HTML and CSS".
        label: String,
        reason: String,
        /// The size of what is downloaded first, when that is still to get.
        download: Option<u64>,
    },
    /// A server is here, but its folder is not trusted yet: servers can
    /// run code from the project.
    Untrusted { root: String, server: String },
    /// A server helps. `doc` is the number to ask it by.
    Server { doc: u64, server: String },
}

/// Finds what helps with the file at `path` on this computer, and starts
/// it when its folder is trusted. `term` is the terminal beside the editor:
/// servers are looked for where its shell looks for programs.
pub async fn lsp_open(path: String, text: String, term: Option<u64>) -> Result<LspHelp, ApiError> {
    let app = state::app()?;
    let path = PathBuf::from(path);
    let Some(language) = language::detect(&path) else {
        return Ok(LspHelp::Nothing { reason: String::new() });
    };
    if language.servers.is_empty() {
        return Ok(LspHelp::Nothing { reason: String::new() });
    }
    if text.len() > MAX_BYTES {
        return Ok(LspHelp::Nothing { reason: "File too big for code help".into() });
    }
    let shell_path = term
        .and_then(|id| app.terminal(id))
        // A shell on a server looks for programs on the server.
        .and_then(|session| session.look(|state| state.is_local().then(|| state.blocks.as_ref()?.path.clone()).flatten()));
    let installer = installer()?;
    let trusted = app.settings.read(|settings| settings.trusted_folders.clone());
    // A test looks in its own folder only.
    let test_search = state::test_mode().then(|| TEST_SEARCH.lock().clone().unwrap_or_default());
    // Looking for a server reads folders, and may ask rustup.
    let found = tokio::task::spawn_blocking(move || {
        let root = language::project_root(&path, language.roots);
        let found = match test_search {
            Some(search) => lsp::find_server_in(&language, search, Some(installer.dir()), &root),
            None => lsp::find_server(&language, shell_path.as_deref(), Some(installer.dir()), &root),
        };
        let found = match found {
            Ok(found) => found,
            Err(Missing { reason, package: Some(package) }) => {
                return Ok(LspHelp::Installable {
                    package: package.id.to_owned(),
                    label: package.label.to_owned(),
                    reason,
                    download: installer.download_size(),
                });
            }
            Err(Missing { reason, .. }) => return Ok(LspHelp::Nothing { reason }),
        };
        if !lsp::is_trusted(&root, &trusted) {
            return Ok(LspHelp::Untrusted {
                root: root.to_string_lossy().into_owned(),
                server: found.name(),
            });
        }
        Ok(attach(&path, &language, &found, &root, &text))
    });
    found.await.map_err(|err| ApiError::new("failed", err.to_string()))?
}

/// Starts the server if it isn't running, and tells it about the file.
fn attach(path: &Path, language: &language::Language, found: &lsp::Found, root: &Path, text: &str) -> LspHelp {
    let client = match lsp::server_for(found, root) {
        Ok(client) => client,
        Err(reason) => return LspHelp::Nothing { reason },
    };
    let uri = lsp::file_uri(path);
    let help = {
        let mut files = FILES.lock();
        let files = files.get_or_insert_with(HashMap::new);
        match files.get_mut(&uri) {
            // The same file in a second editor: the server has it already.
            Some(open) if Arc::ptr_eq(&open.help.client, &client) => {
                open.users += 1;
                open.help.client.sync(&uri, text);
                open.help.clone()
            }
            _ => {
                client.open(&uri, language.lsp_id, text);
                let help = Arc::new(DocHelp::new(client, uri.clone()));
                files.insert(uri, Open { help: help.clone(), users: 1 });
                help
            }
        }
    };
    let id = NEXT.fetch_add(1, Ordering::Relaxed);
    let server = help.client.name.clone();
    DOCS.lock().get_or_insert_with(HashMap::new).insert(id, help);
    LspHelp::Server { doc: id, server }
}

/// Lets servers run in `root` and the folders in it, from now on.
#[frb(sync)]
pub fn lsp_trust(root: String) -> Result<(), ApiError> {
    state::app()?.settings.update(|settings| {
        if !settings.trusted_folders.contains(&root) {
            settings.trusted_folders.push(root);
        }
    });
    Ok(())
}

/// Where a file's server is in its life.
pub enum LspStatus {
    Starting,
    Ready,
    /// It quit, with the last thing it printed.
    Stopped { reason: String },
}

#[frb(sync)]
pub fn lsp_status(doc: u64) -> Option<LspStatus> {
    let help = self::doc(doc).ok()?;
    Some(match help.client.status() {
        Status::Starting => LspStatus::Starting,
        Status::Ready => LspStatus::Ready,
        Status::Stopped(reason) => LspStatus::Stopped { reason },
    })
}

/// One suggestion for the word being typed.
pub struct LspItem {
    pub label: String,
    /// A few words more, like a type.
    pub detail: Option<String>,
    /// What kind of thing it names, by the protocol's numbers. 0 when
    /// the server didn't say.
    pub kind: u32,
    /// How many UTF-16 units at the label's start match what is typed.
    pub matched: u32,
    /// What picking it does to the text.
    pub edit: LspEdit,
    /// What else picking it changes, like a new import.
    pub more_edits: Vec<LspEdit>,
    /// What it is, as Markdown.
    pub about: Option<String>,
}

impl From<Item> for LspItem {
    fn from(item: Item) -> Self {
        Self {
            label: item.label,
            detail: item.detail,
            kind: item.kind,
            matched: item.matched,
            edit: item.edit.into(),
            more_edits: item.more_edits.into_iter().map(Into::into).collect(),
            about: item.about,
        }
    }
}

/// Suggestions for the word at the cursor.
pub struct LspItems {
    pub items: Vec<LspItem>,
    /// The server has more for this word: ask `lsp_complete_more`, and
    /// show what it gives if the word is still the same then.
    pub more: bool,
}

/// Suggestions for the word that ends at the cursor. `text` is the whole
/// file when it changed since the server was last given it, and `before`
/// is the cursor's line up to the cursor.
pub async fn lsp_complete(doc: u64, text: Option<String>, line: u32, character: u32, before: String) -> Result<LspItems, ApiError> {
    let help = self::doc(doc)?;
    let found = help.completions(text.as_deref(), line, character, &before).await.map_err(failed)?;
    Ok(LspItems {
        items: found.items.into_iter().map(Into::into).collect(),
        more: found.more,
    })
}

/// Asks the server again for a word it had more suggestions for.
pub async fn lsp_complete_more(doc: u64, text: Option<String>, line: u32, character: u32, before: String) -> Result<Vec<LspItem>, ApiError> {
    let help = self::doc(doc)?;
    let found = help.more(text.as_deref(), line, character, &before).await.map_err(failed)?;
    Ok(found.into_iter().map(Into::into).collect())
}

/// Whether text just typed should open the suggestions: the end of a word,
/// or a mark the server asked for, like `.`.
#[frb(sync)]
pub fn lsp_is_trigger(doc: u64, typed: String) -> bool {
    self::doc(doc).is_ok_and(|help| help.is_trigger(&typed))
}

/// What the server knows about the name at a place, as Markdown.
pub async fn lsp_hover(doc: u64, text: Option<String>, line: u32, character: u32) -> Result<Option<String>, ApiError> {
    self::doc(doc)?.hover(text.as_deref(), line, character).await.map_err(failed)
}

/// A place in a file on this computer.
pub struct LspPlace {
    pub path: String,
    pub line: u32,
    pub character: u32,
}

/// Where the name at a place is defined.
pub async fn lsp_definition(doc: u64, text: Option<String>, line: u32, character: u32) -> Result<Vec<LspPlace>, ApiError> {
    let found = self::doc(doc)?.definitions(text.as_deref(), line, character).await.map_err(failed)?;
    let place = |place: lsp::Place| LspPlace {
        path: place.path.to_string_lossy().into_owned(),
        line: place.line,
        character: place.character,
    };
    Ok(found.into_iter().map(place).collect())
}

/// The file's text, tidied by its server. None when there is nothing to change.
pub async fn lsp_format(doc: u64, text: String) -> Result<Option<String>, ApiError> {
    self::doc(doc)?.format(&text).await.map_err(failed)
}

/// Gives the server the file's text after a change, so its problems follow.
pub async fn lsp_sync(doc: u64, text: String) {
    if let Ok(help) = self::doc(doc) {
        help.client.sync(&help.uri, &text);
    }
}

/// Tells the server the file was saved. Some only check the code then.
pub async fn lsp_saved(doc: u64, text: String) {
    if let Ok(help) = self::doc(doc) {
        help.client.saved(&help.uri, &text);
    }
}

/// The editor closed the file.
#[frb(sync)]
pub fn lsp_close(doc: u64) {
    let Some(help) = DOCS.lock().as_mut().and_then(|docs| docs.remove(&doc)) else { return };
    let mut files = FILES.lock();
    let Some(files) = files.as_mut() else { return };
    let Some(open) = files.get_mut(&help.uri).filter(|open| Arc::ptr_eq(&open.help, &help)) else { return };
    open.users -= 1;
    if open.users == 0 {
        files.remove(&help.uri);
        help.client.close(&help.uri);
    }
}

/// How far an install has got.
pub enum LspInstall {
    Idle,
    /// Getting Node.js, `done` of `total` bytes.
    Node { done: u64, total: u64 },
    /// npm is getting the servers.
    Npm,
    Failed { reason: String },
}

fn package(id: &str) -> Result<&'static servers::Package, ApiError> {
    servers::package(id).ok_or_else(|| ApiError::new("validation", "Somme can't install that."))
}

/// Installs the servers of `package`, and Node.js first when it is not
/// here yet. `LspEvent::Installed` tells when it ended.
#[frb(sync)]
pub fn lsp_install(package: String) -> Result<(), ApiError> {
    // A test never downloads anything.
    if state::test_mode() {
        return Err(ApiError::new("lsp", "A test can't install servers."));
    }
    let found = self::package(&package)?;
    installer()?.start(found, move || send(LspEvent::Installed { package }));
    Ok(())
}

#[frb(sync)]
pub fn lsp_install_state(package: String) -> Result<LspInstall, ApiError> {
    Ok(match installer()?.state(self::package(&package)?) {
        State::Idle => LspInstall::Idle,
        State::Node { done, total } => LspInstall::Node { done, total },
        State::Npm => LspInstall::Npm,
        State::Failed(reason) => LspInstall::Failed { reason },
    })
}

#[frb(sync)]
pub fn lsp_install_cancel(package: String) -> Result<(), ApiError> {
    installer()?.cancel(self::package(&package)?);
    Ok(())
}

/// Stops every server. Call before the app quits.
#[frb(sync)]
pub fn lsp_stop_all() {
    lsp::stop_all();
}
