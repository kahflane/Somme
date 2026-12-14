//! A small language server client. It starts the server, keeps open files in step
//! with it, and asks it for completions, hover text and definitions. The problems it
//! finds go to whoever listens.
//!
//! Places in a line are counted in UTF-16 units, as the app's editor counts them
//! and as every server understands.

use std::collections::HashMap;
use std::io::{BufRead as _, BufReader, Write as _};
use std::path::{Path, PathBuf};
use std::process::{Child, Command, Stdio};
use std::sync::atomic::{AtomicI64, Ordering};
use std::time::{Duration, Instant};
use std::sync::{Arc, mpsc};

use anyhow::{Result, anyhow};
use lsp_types::{
    CompletionItem, CompletionResponse, CompletionTextEdit, Documentation, GotoDefinitionResponse, Hover, HoverContents,
    MarkedString, Position, PublishDiagnosticsParams, Range, TextEdit,
};
use parking_lot::Mutex;
use serde_json::{Value, json};
use tokio::sync::oneshot;

use crate::editor::complete;
use crate::editor::language::Language;
use crate::editor::servers::{self, Package};
use crate::runtime;

/// The name servers know the app by.
const APP_NAME: &str = "Somme";

/// Where a server is in its life.
#[derive(Clone, Debug, PartialEq, Eq)]
pub enum Status {
    Starting,
    Ready,
    /// The server quit, with the last thing it printed.
    Stopped(String),
}

/// A stretch of a file: lines from 0, places in a line in UTF-16 units.
#[derive(Clone, Copy, Debug, PartialEq, Eq)]
pub struct Span {
    pub line: u32,
    pub character: u32,
    pub end_line: u32,
    pub end_character: u32,
}

impl From<Range> for Span {
    fn from(range: Range) -> Self {
        Self {
            line: range.start.line,
            character: range.start.character,
            end_line: range.end.line,
            end_character: range.end.character,
        }
    }
}

/// Text to put in place of a stretch of the file.
#[derive(Clone, Debug, PartialEq, Eq)]
pub struct Edit {
    pub span: Span,
    pub text: String,
}

/// One suggestion for the word being typed.
#[derive(Clone, Debug, PartialEq, Eq)]
pub struct Item {
    pub label: String,
    /// A few words more, like a type.
    pub detail: Option<String>,
    /// What kind of thing it names, by the protocol's numbers: 3 is a
    /// function, 6 a variable. 0 when the server didn't say.
    pub kind: u32,
    /// How many UTF-16 units at the label's start match what is typed.
    pub matched: u32,
    /// What picking it does to the text.
    pub edit: Edit,
    /// What else picking it changes, like a new import.
    pub more_edits: Vec<Edit>,
    /// What it is, as Markdown.
    pub about: Option<String>,
}

impl Item {
    /// None for an item with nothing to put in the text.
    fn from(item: CompletionItem) -> Option<Self> {
        let (range, text) = match item.text_edit? {
            CompletionTextEdit::Edit(edit) => (edit.range, edit.new_text),
            CompletionTextEdit::InsertAndReplace(edit) => (edit.insert, edit.new_text),
        };
        let details = item.label_details;
        Some(Self {
            detail: item.detail.or_else(|| details.and_then(|details| details.description.or(details.detail))),
            kind: item.kind.and_then(|kind| serde_json::to_value(kind).ok()?.as_u64()).unwrap_or(0) as u32,
            matched: item.filter_text.map_or(0, |matched| matched.encode_utf16().count() as u32),
            edit: Edit { span: range.into(), text },
            more_edits: item
                .additional_text_edits
                .unwrap_or_default()
                .into_iter()
                .map(|edit| Edit { span: edit.range.into(), text: edit.new_text })
                .collect(),
            about: item.documentation.map(|about| match about {
                Documentation::String(text) => text,
                Documentation::MarkupContent(markup) => markup.value,
            }),
            label: item.label,
        })
    }
}

fn items(found: Vec<CompletionItem>) -> Vec<Item> {
    found.into_iter().filter_map(Item::from).collect()
}

/// Something a server found wrong, or worth a look.
#[derive(Clone, Debug, PartialEq, Eq)]
pub struct Problem {
    pub span: Span,
    /// 1 for an error, 2 a warning, 3 a note, 4 a hint.
    pub severity: u32,
    pub message: String,
    /// Who says so, like `rustc`.
    pub source: Option<String>,
}

fn problems(params: PublishDiagnosticsParams) -> Vec<Problem> {
    let found = params.diagnostics.into_iter().map(|found| Problem {
        span: found.range.into(),
        severity: found.severity.and_then(|severity| serde_json::to_value(severity).ok()?.as_u64()).unwrap_or(1) as u32,
        message: found.message,
        source: found.source,
    });
    found.collect()
}

/// What a server tells the app without being asked.
pub enum Event {
    /// The problems in one file, in place of the ones before.
    Problems { uri: String, problems: Vec<Problem> },
    /// A server started, got ready or stopped.
    Changed,
}

type Listener = Arc<dyn Fn(Event) + Send + Sync>;

static LISTENER: Mutex<Option<Listener>> = Mutex::new(None);

/// Sets who hears what servers say. One listener serves every server.
pub fn listen(listener: impl Fn(Event) + Send + Sync + 'static) {
    *LISTENER.lock() = Some(Arc::new(listener));
}

fn tell(event: Event) {
    let listener = LISTENER.lock().clone();
    if let Some(listener) = listener {
        listener(event);
    }
}

/// Running servers, one per program and project folder.
static SERVERS: Mutex<Option<HashMap<(String, PathBuf), Arc<Client>>>> = Mutex::new(None);

/// A language server installed on this computer, not started yet.
#[derive(Clone, Debug)]
pub struct Found {
    /// The server's name, like `rust-analyzer`.
    name: String,
    program: PathBuf,
    args: Vec<String>,
    search: String,
}

impl Found {
    /// The server's name, like `rust-analyzer`.
    pub fn name(&self) -> String {
        self.name.clone()
    }
}

/// Why a language has no server, and what could get one.
pub struct Missing {
    /// Empty when the language has no server to suggest.
    pub reason: String,
    /// What Somme can install by itself.
    pub package: Option<&'static Package>,
}

/// The first installed server for `language`: one on the search path, else
/// one Somme installed in `managed`. `root` is the project's folder.
pub fn find_server(language: &Language, shell_path: Option<&str>, managed: Option<&Path>, root: &Path) -> Result<Found, Missing> {
    find_server_in(language, search_path(shell_path), managed, root)
}

/// As `find_server`, looking in the folders of `search` and nowhere else.
pub fn find_server_in(language: &Language, search: String, managed: Option<&Path>, root: &Path) -> Result<Found, Missing> {
    let Some(first) = language.servers.first() else {
        return Err(Missing {
            reason: String::new(),
            package: None,
        });
    };
    let args = |command: &[&str]| command[1..].iter().map(|arg| (*arg).to_owned()).collect::<Vec<_>>();
    let mut not_in_toolchain = None;
    let on_path = language.servers.iter().find_map(|command| {
        let program = find_program(command[0], &search)?;
        let program = through_rustup(command[0], program, &search, root).map_err(|reason| not_in_toolchain = Some(reason)).ok()?;
        Some(Found {
            name: command[0].to_owned(),
            program,
            args: args(command),
            search: search.clone(),
        })
    });
    let ours = || {
        language.servers.iter().find_map(|command| {
            let installed = servers::installed(managed?, command[0])?;
            let mut all = vec![installed.script.to_string_lossy().into_owned()];
            all.extend(args(command));
            // Node's folder first, for servers that start `node` themselves.
            let paths = std::iter::once(installed.bin).chain(std::env::split_paths(&search));
            Some(Found {
                name: command[0].to_owned(),
                program: installed.node,
                args: all,
                search: std::env::join_paths(paths).map(|p| p.to_string_lossy().into_owned()).unwrap_or_default(),
            })
        })
    };
    if let Some(found) = on_path.or_else(ours) {
        return Ok(found);
    }
    let reason = match (not_in_toolchain, servers::hint(first[0])) {
        (Some(reason), _) => reason,
        (None, Some(hint)) => format!("For code help, run: {hint}"),
        (None, None) => format!("Install {} for code help", first[0]),
    };
    let package = language.servers.iter().find_map(|command| servers::package_for(command[0]));
    Err(Missing { reason, package })
}

/// Servers read the project and can run code from it, like build scripts, so they
/// only start in folders the user trusts.
pub fn is_trusted(root: &Path, trusted: &[String]) -> bool {
    trusted.iter().any(|folder| root.starts_with(folder))
}

/// The server for the project at `root`, started if needed. The caller checks
/// [`is_trusted`] first.
pub fn server_for(found: &Found, root: &Path) -> Result<Arc<Client>, String> {
    let key = (found.name.clone(), root.to_path_buf());
    let mut servers = SERVERS.lock();
    let servers = servers.get_or_insert_with(HashMap::new);
    if let Some(client) = servers.get(&key)
        && !matches!(client.status(), Status::Stopped(_))
    {
        return Ok(client.clone());
    }
    let client = Client::start(found, root).map_err(|err| err.to_string())?;
    servers.insert(key, client.clone());
    Ok(client)
}

/// How long a server with no file open is kept, for the next file of its
/// project. Then it stops, and its memory goes back: language servers often
/// hold hundreds of megabytes.
const IDLE: Duration = Duration::from_secs(180);

/// Stops the servers that have had no file open for [`IDLE`].
fn stop_idle() {
    let mut servers = SERVERS.lock();
    if let Some(servers) = servers.as_mut() {
        // A server dropped here is stopped by its Drop.
        servers.retain(|_, client| !matches!(*client.idle_since.lock(), Some(at) if at.elapsed() >= IDLE));
    }
}

/// Stops every server, when the app quits.
pub fn stop_all() {
    let servers = SERVERS.lock().take();
    for client in servers.into_iter().flat_map(HashMap::into_values) {
        let _ = client.child.lock().kill();
    }
}

struct Doc {
    version: i32,
    /// The text the server has.
    synced: String,
}

/// State the reader thread also touches.
struct Shared {
    status: Status,
    /// Characters after which the server offers completions, like `.` or `::`.
    triggers: Vec<String>,
    /// The last line the server printed on stderr, to explain why it stopped.
    last_error: String,
}

type Pending = Arc<Mutex<HashMap<i64, oneshot::Sender<Result<Value>>>>>;

pub struct Client {
    /// The program's file name, shown in the status bar.
    pub name: String,
    outgoing: mpsc::Sender<Vec<u8>>,
    /// Messages held back until the server answers `initialize`.
    queue: Mutex<Option<Vec<Vec<u8>>>>,
    next_id: AtomicI64,
    pending: Pending,
    shared: Arc<Mutex<Shared>>,
    docs: Mutex<HashMap<String, Doc>>,
    child: Mutex<Child>,
    /// Since when no file has been open with this server.
    idle_since: Mutex<Option<Instant>>,
}

impl Drop for Client {
    fn drop(&mut self) {
        let _ = self.child.get_mut().kill();
    }
}

impl Client {
    fn start(found: &Found, root: &Path) -> Result<Arc<Self>> {
        let program = &found.program;
        let mut command = Command::new(program);
        command
            .args(&found.args)
            .current_dir(root)
            // Servers run tools of their own, like cargo or node.
            .env("PATH", &found.search)
            .stdin(Stdio::piped())
            .stdout(Stdio::piped())
            .stderr(Stdio::piped());
        no_window(&mut command);
        let mut child = command.spawn().map_err(|err| anyhow!("Could not start {}: {err}", program.display()))?;
        let (stdin, stdout, stderr) = (
            child.stdin.take().expect("piped stdin"),
            child.stdout.take().expect("piped stdout"),
            child.stderr.take().expect("piped stderr"),
        );
        let shared = Arc::new(Mutex::new(Shared {
            status: Status::Starting,
            triggers: Vec::new(),
            last_error: String::new(),
        }));
        let pending: Pending = Arc::default();
        let (outgoing, to_write) = mpsc::channel::<Vec<u8>>();

        std::thread::spawn(move || write_loop(stdin, to_write));
        let errors = shared.clone();
        std::thread::spawn(move || {
            for line in BufReader::new(stderr).lines().map_while(Result::ok) {
                if !line.trim().is_empty() {
                    errors.lock().last_error = line.trim().to_owned();
                }
            }
        });
        {
            let (pending, replies, shared) = (pending.clone(), outgoing.clone(), shared.clone());
            std::thread::spawn(move || read_loop(stdout, &pending, &replies, &shared));
        }

        let client = Arc::new(Self {
            name: found.name.clone(),
            outgoing,
            queue: Mutex::new(Some(Vec::new())),
            next_id: AtomicI64::new(0),
            pending,
            shared,
            docs: Mutex::default(),
            child: Mutex::new(child),
            idle_since: Mutex::new(None),
        });

        let root_uri = file_uri(root);
        let folder = root.file_name().map(|n| n.to_string_lossy().into_owned()).unwrap_or_default();
        let init = client.send_request(
            "initialize",
            json!({
                "processId": std::process::id(),
                "rootUri": root_uri,
                "rootPath": root,
                "workspaceFolders": [{ "uri": root_uri, "name": folder }],
                "clientInfo": { "name": APP_NAME },
                "capabilities": {
                    // The editor counts columns in UTF-16 units.
                    "general": { "positionEncodings": ["utf-16"] },
                    "textDocument": {
                        "synchronization": { "didSave": true },
                        "completion": {
                            "contextSupport": true,
                            "completionItem": { "snippetSupport": false, "documentationFormat": ["markdown", "plaintext"] }
                        },
                        "hover": { "contentFormat": ["markdown", "plaintext"] },
                        "definition": { "linkSupport": true },
                        "formatting": {},
                        "publishDiagnostics": {}
                    },
                    "workspace": { "workspaceFolders": true, "configuration": true }
                }
            }),
            true,
        );

        let this = client.clone();
        runtime::handle().spawn(async move {
            let answer = init.await.unwrap_or_else(|_| Err(anyhow!("no answer")));
            this.initialized(answer);
        });
        Ok(client)
    }

    pub fn status(&self) -> Status {
        self.shared.lock().status.clone()
    }

    fn initialized(&self, answer: Result<Value>) {
        match answer {
            Ok(result) => {
                let triggers = result
                    .pointer("/capabilities/completionProvider/triggerCharacters")
                    .and_then(|chars| serde_json::from_value::<Vec<String>>(chars.clone()).ok())
                    .unwrap_or_default();
                {
                    let mut shared = self.shared.lock();
                    shared.triggers = triggers;
                    if shared.status == Status::Starting {
                        shared.status = Status::Ready;
                    }
                }
                // The lock is held so nothing gets ahead of what waited.
                let mut queue = self.queue.lock();
                let _ = self.outgoing.send(frame(&json!({ "jsonrpc": "2.0", "method": "initialized", "params": {} })));
                for message in queue.take().unwrap_or_default() {
                    let _ = self.outgoing.send(message);
                }
            }
            Err(err) => stop(&self.shared, &self.pending, &err.to_string()),
        }
        tell(Event::Changed);
    }

    fn send(&self, message: Vec<u8>, now: bool) {
        match self.queue.lock().as_mut() {
            Some(queue) if !now => queue.push(message),
            _ => {
                let _ = self.outgoing.send(message);
            }
        }
    }

    fn notify(&self, method: &str, params: Value) {
        self.send(frame(&json!({ "jsonrpc": "2.0", "method": method, "params": params })), false);
    }

    fn send_request(&self, method: &str, params: Value, now: bool) -> oneshot::Receiver<Result<Value>> {
        let id = self.next_id.fetch_add(1, Ordering::Relaxed);
        let (tx, rx) = oneshot::channel();
        if matches!(self.status(), Status::Stopped(_)) {
            let _ = tx.send(Err(anyhow!("the language server stopped")));
            return rx;
        }
        self.pending.lock().insert(id, tx);
        self.send(frame(&json!({ "jsonrpc": "2.0", "id": id, "method": method, "params": params })), now);
        rx
    }

    fn request(&self, method: &str, params: Value) -> impl Future<Output = Result<Value>> + Send + use<> {
        let answer = self.send_request(method, params, false);
        async move { answer.await.unwrap_or_else(|_| Err(anyhow!("the language server stopped"))) }
    }

    /// Characters after which the server offers completions, like `.` or `::`.
    pub fn triggers(&self) -> Vec<String> {
        self.shared.lock().triggers.clone()
    }

    /// Tells the server about a file the editor opened.
    pub fn open(&self, uri: &str, language_id: &str, text: &str) {
        self.notify(
            "textDocument/didOpen",
            json!({ "textDocument": { "uri": uri, "languageId": language_id, "version": 1, "text": text } }),
        );
        let doc = Doc {
            version: 1,
            synced: text.to_owned(),
        };
        self.docs.lock().insert(uri.to_owned(), doc);
        *self.idle_since.lock() = None;
    }

    /// Sends the file's text when it changed since the server last saw it.
    pub fn sync(&self, uri: &str, text: &str) {
        let version = {
            let mut docs = self.docs.lock();
            let Some(doc) = docs.get_mut(uri) else { return };
            if doc.synced == text {
                return;
            }
            doc.version += 1;
            text.clone_into(&mut doc.synced);
            doc.version
        };
        self.notify(
            "textDocument/didChange",
            json!({
                "textDocument": { "uri": uri, "version": version },
                "contentChanges": [{ "text": text }]
            }),
        );
    }

    pub fn saved(&self, uri: &str, text: &str) {
        self.sync(uri, text);
        self.notify("textDocument/didSave", json!({ "textDocument": { "uri": uri } }));
    }

    /// Asks the server how to tidy the whole file.
    pub fn format(&self, uri: &str, text: &str) -> impl Future<Output = Result<Vec<TextEdit>>> + Send + use<> {
        self.sync(uri, text);
        let answer = self.request(
            "textDocument/formatting",
            json!({
                "textDocument": { "uri": uri },
                "options": { "tabSize": 4, "insertSpaces": true, "trimTrailingWhitespace": true }
            }),
        );
        async move { Ok(serde_json::from_value::<Option<Vec<TextEdit>>>(answer.await?)?.unwrap_or_default()) }
    }

    pub fn close(&self, uri: &str) {
        if self.docs.lock().remove(uri).is_some() {
            self.notify("textDocument/didClose", json!({ "textDocument": { "uri": uri } }));
        }
        // Its last file closed: it stops after a while, unless another opens.
        if self.docs.lock().is_empty() {
            *self.idle_since.lock() = Some(Instant::now());
            std::thread::spawn(|| {
                std::thread::sleep(IDLE + Duration::from_secs(1));
                stop_idle();
            });
        }
    }
}

/// Marks a server stopped, and tells everyone who waits for an answer.
fn stop(shared: &Mutex<Shared>, pending: &Pending, reason: &str) {
    let reason = if reason.is_empty() { "it quit".to_owned() } else { reason.to_owned() };
    shared.lock().status = Status::Stopped(reason);
    for (_, waiting) in pending.lock().drain() {
        let _ = waiting.send(Err(anyhow!("the language server stopped")));
    }
}

/// A place in another file, or this one.
#[derive(Clone, Debug, PartialEq, Eq)]
pub struct Place {
    pub path: PathBuf,
    pub line: u32,
    pub character: u32,
}

/// Suggestions for the word at the cursor.
pub struct Suggestions {
    pub items: Vec<Item>,
    /// The server has more for this word: ask [`DocHelp::more`] and show what
    /// it gives if the word is still the same then.
    pub more: bool,
}

/// Answers the editor's questions about one file.
pub struct DocHelp {
    pub client: Arc<Client>,
    pub uri: String,
    /// The server's last suggestions, narrowed down as the word grows.
    asked: Mutex<Option<Asked>>,
}

/// Suggestions the server gave for the word starting at `start`.
struct Asked {
    line: u32,
    start: u32,
    /// The line before the word, to tell it is still the same spot.
    before: String,
    /// The word as last typed. Typing on adds to it.
    word: String,
    items: Arc<[CompletionItem]>,
    /// The server has more, so it is asked again as the word grows.
    incomplete: bool,
}

/// Where a word is being typed.
#[derive(Clone)]
struct Spot {
    line: u32,
    /// Where the word starts and where the cursor is, in the line.
    start: u32,
    character: u32,
    before: String,
    word: String,
}

impl Spot {
    /// `before` is the cursor's line up to the cursor.
    fn at(line: u32, character: u32, before: &str) -> Self {
        let (before, word) = before.split_at(complete::word_start(before));
        let width = word.encode_utf16().count() as u32;
        Self {
            line,
            start: character.saturating_sub(width),
            character,
            before: before.to_owned(),
            word: word.to_owned(),
        }
    }

    fn typed(&self) -> Range {
        Range::new(Position::new(self.line, self.start), Position::new(self.line, self.character))
    }
}

impl DocHelp {
    pub fn new(client: Arc<Client>, uri: String) -> Self {
        Self {
            client,
            uri,
            asked: Mutex::new(None),
        }
    }

    /// A place in the file, for a question to the server. `text` is the
    /// file's text when it changed since the server last got it.
    fn position(&self, text: Option<&str>, line: u32, character: u32) -> Value {
        if let Some(text) = text {
            self.client.sync(&self.uri, text);
        }
        json!({ "textDocument": { "uri": self.uri }, "position": { "line": line, "character": character } })
    }

    /// Asks the server for suggestions at `spot`, and keeps them.
    async fn ask(&self, text: Option<&str>, spot: &Spot, context: Value) -> Result<Vec<CompletionItem>> {
        let mut params = self.position(text, spot.line, spot.character);
        params["context"] = context;
        let answer = self.client.request("textDocument/completion", params).await?;
        let (items, incomplete) = match serde_json::from_value::<Option<CompletionResponse>>(answer)? {
            Some(CompletionResponse::Array(items)) => (items, false),
            Some(CompletionResponse::List(list)) => (list.items, list.is_incomplete),
            None => (Vec::new(), false),
        };
        let items: Arc<[CompletionItem]> = items.into();
        let narrowed = complete::narrow(&items, &spot.word, spot.typed());
        *self.asked.lock() = Some(Asked {
            line: spot.line,
            start: spot.start,
            before: spot.before.clone(),
            word: spot.word.clone(),
            items,
            incomplete,
        });
        Ok(narrowed)
    }

    /// Why the server is asked: a character like `.` was typed, or a word.
    fn context(&self, spot: &Spot) -> Value {
        if spot.word.is_empty() {
            let shared = self.client.shared.lock();
            if let Some(trigger) = shared.triggers.iter().find(|trigger| spot.before.ends_with(trigger.as_str())) {
                return json!({ "triggerKind": 2, "triggerCharacter": trigger });
            }
        }
        json!({ "triggerKind": 1 })
    }

    /// Suggestions for the word that ends at the cursor. `text` is the whole
    /// file when it changed since the server last got it, and `before` the
    /// cursor's line up to the cursor.
    pub async fn completions(&self, text: Option<&str>, line: u32, character: u32, before: &str) -> Result<Suggestions> {
        let spot = Spot::at(line, character, before);
        // The server gets the new text even when it is not asked this time.
        if let Some(text) = text {
            self.client.sync(&self.uri, text);
        }
        // Typing on in the same word narrows what the server already gave,
        // at once, so the menu stays put instead of waiting on the server.
        let kept = self.asked.lock().as_mut().and_then(|asked| {
            let same = asked.line == spot.line && asked.start == spot.start && asked.before == spot.before && spot.word.starts_with(&asked.word);
            same.then(|| {
                asked.word.clone_from(&spot.word);
                (asked.items.clone(), asked.incomplete)
            })
        });
        if let Some((items, more)) = kept {
            return Ok(Suggestions {
                items: self::items(complete::narrow(&items, &spot.word, spot.typed())),
                more,
            });
        }
        let found = self.ask(None, &spot, self.context(&spot)).await?;
        Ok(Suggestions { items: items(found), more: false })
    }

    /// Asks the server again for a word it had more suggestions for.
    pub async fn more(&self, text: Option<&str>, line: u32, character: u32, before: &str) -> Result<Vec<Item>> {
        Ok(items(self.ask(text, &Spot::at(line, character, before), json!({ "triggerKind": 3 })).await?))
    }

    /// Whether text just typed should open the suggestions.
    pub fn is_trigger(&self, typed: &str) -> bool {
        if typed.chars().last().is_some_and(complete::is_word) {
            return true;
        }
        let shared = self.client.shared.lock();
        shared.triggers.iter().any(|trigger| typed.ends_with(trigger.as_str()))
    }

    /// What the server knows about the name at a place, as Markdown.
    pub async fn hover(&self, text: Option<&str>, line: u32, character: u32) -> Result<Option<String>> {
        let answer = self.client.request("textDocument/hover", self.position(text, line, character)).await?;
        let hover = serde_json::from_value::<Option<Hover>>(answer)?;
        Ok(hover.map(|hover| hover_text(&hover)).filter(|text| !text.trim().is_empty()))
    }

    /// Where the name at a place is defined.
    pub async fn definitions(&self, text: Option<&str>, line: u32, character: u32) -> Result<Vec<Place>> {
        let answer = self.client.request("textDocument/definition", self.position(text, line, character)).await?;
        let place = |uri: &lsp_types::Uri, range: Range| {
            Some(Place {
                path: uri_path(uri.as_str())?,
                line: range.start.line,
                character: range.start.character,
            })
        };
        Ok(match serde_json::from_value::<Option<GotoDefinitionResponse>>(answer)? {
            None => Vec::new(),
            Some(GotoDefinitionResponse::Scalar(location)) => place(&location.uri, location.range).into_iter().collect(),
            Some(GotoDefinitionResponse::Array(locations)) => {
                locations.iter().filter_map(|location| place(&location.uri, location.range)).collect()
            }
            Some(GotoDefinitionResponse::Link(links)) => {
                links.iter().filter_map(|link| place(&link.target_uri, link.target_selection_range)).collect()
            }
        })
    }

    /// The file's text, tidied by the server. None when it has nothing to change.
    pub async fn format(&self, text: &str) -> Result<Option<String>> {
        let edits = self.client.format(&self.uri, text).await?;
        let tidy = apply_edits(text, &edits);
        Ok((tidy != text).then_some(tidy))
    }
}

/// A hover's text as Markdown.
fn hover_text(hover: &Hover) -> String {
    let marked = |marked: &MarkedString| match marked {
        MarkedString::String(text) => text.clone(),
        MarkedString::LanguageString(code) => format!("```{}\n{}\n```", code.language, code.value),
    };
    match &hover.contents {
        HoverContents::Scalar(one) => marked(one),
        HoverContents::Array(many) => many.iter().map(marked).collect::<Vec<_>>().join("\n\n"),
        HoverContents::Markup(markup) => markup.value.clone(),
    }
}

/// Where a place is in `text`, in bytes. A place past a line's end is the
/// line's end, and one past the last line is the text's end.
fn byte_of(text: &str, starts: &[usize], place: Position) -> usize {
    let Some(&start) = starts.get(place.line as usize) else { return text.len() };
    let end = starts.get(place.line as usize + 1).map_or(text.len(), |next| *next);
    let line = text[start..end].trim_end_matches(['\n', '\r']);
    let mut units = 0u32;
    for (at, ch) in line.char_indices() {
        if units >= place.character {
            return start + at;
        }
        units += ch.len_utf16() as u32;
    }
    start + line.len()
}

/// `text` with a server's edits made. Edits never overlap; they are made
/// from the last one back, so the places of the others stay true.
pub fn apply_edits(text: &str, edits: &[TextEdit]) -> String {
    let starts: Vec<usize> = std::iter::once(0).chain(text.match_indices('\n').map(|(at, _)| at + 1)).collect();
    let mut spans: Vec<(usize, usize, &str)> = edits
        .iter()
        .map(|edit| {
            let (start, end) = (byte_of(text, &starts, edit.range.start), byte_of(text, &starts, edit.range.end));
            (start.min(end), end.max(start), edit.new_text.as_str())
        })
        .collect();
    // Edits at one place keep the order the server gave them.
    spans.sort_by_key(|(start, _, _)| *start);
    let mut out = text.to_owned();
    let mut floor = text.len();
    for (start, end, new) in spans.into_iter().rev() {
        // An edit that reaches into one already made is left out.
        if end > floor {
            continue;
        }
        out.replace_range(start..end, new);
        floor = start;
    }
    out
}

fn frame(message: &Value) -> Vec<u8> {
    let body = message.to_string();
    let mut out = format!("Content-Length: {}\r\n\r\n", body.len()).into_bytes();
    out.extend_from_slice(body.as_bytes());
    out
}

fn write_loop(mut stdin: std::process::ChildStdin, messages: mpsc::Receiver<Vec<u8>>) {
    for message in messages {
        if stdin.write_all(&message).and_then(|()| stdin.flush()).is_err() {
            return;
        }
    }
}

/// Reads the server's messages: answers go to whoever asked, its questions get
/// a plain answer, and diagnostics go to the listener.
fn read_loop(stdout: std::process::ChildStdout, pending: &Pending, replies: &mpsc::Sender<Vec<u8>>, shared: &Mutex<Shared>) {
    let mut reader = BufReader::new(stdout);
    while let Some(message) = read_message(&mut reader) {
        let method = message.get("method").and_then(Value::as_str);
        let id = message.get("id").cloned();
        match (method, id) {
            (None, Some(id)) => {
                let Some(waiting) = id.as_i64().and_then(|id| pending.lock().remove(&id)) else {
                    continue;
                };
                let answer = match message.get("error") {
                    Some(error) => Err(anyhow!(
                        "{}",
                        error.get("message").and_then(Value::as_str).unwrap_or("request failed")
                    )),
                    None => Ok(message.get("result").cloned().unwrap_or(Value::Null)),
                };
                let _ = waiting.send(answer);
            }
            (Some(method), Some(id)) => {
                let reply = server_request_reply(method, message.get("params"));
                let mut answer = json!({ "jsonrpc": "2.0", "id": id });
                match reply {
                    Some(result) => answer["result"] = result,
                    None => answer["error"] = json!({ "code": -32601, "message": "not supported" }),
                }
                let _ = replies.send(frame(&answer));
            }
            (Some("textDocument/publishDiagnostics"), None) => {
                if let Some(params) = message
                    .get("params")
                    .and_then(|params| serde_json::from_value::<PublishDiagnosticsParams>(params.clone()).ok())
                {
                    let uri = params.uri.as_str().to_owned();
                    tell(Event::Problems { uri, problems: problems(params) });
                }
            }
            _ => {}
        }
    }
    // Nobody will answer what still waits, `initialize` included.
    let reason = shared.lock().last_error.clone();
    stop(shared, pending, &reason);
    tell(Event::Changed);
}

/// Plain answers to what servers ask of the editor. None for questions it cannot answer.
fn server_request_reply(method: &str, params: Option<&Value>) -> Option<Value> {
    match method {
        // No settings: one empty answer per item asked about.
        "workspace/configuration" => {
            let items = params.and_then(|p| p.get("items")).and_then(Value::as_array).map_or(0, Vec::len);
            Some(Value::Array(vec![Value::Null; items]))
        }
        "client/registerCapability" | "client/unregisterCapability" | "window/workDoneProgress/create" => {
            Some(Value::Null)
        }
        "window/showMessageRequest" => Some(Value::Null),
        "workspace/applyEdit" => Some(json!({ "applied": false })),
        _ => None,
    }
}

fn read_message(reader: &mut impl std::io::BufRead) -> Option<Value> {
    loop {
        let mut length = None;
        loop {
            let mut line = String::new();
            if reader.read_line(&mut line).ok()? == 0 {
                return None;
            }
            let line = line.trim_end();
            if line.is_empty() {
                break;
            }
            if let Some((name, value)) = line.split_once(':')
                && name.eq_ignore_ascii_case("content-length")
            {
                length = value.trim().parse::<usize>().ok();
            }
        }
        let Some(length) = length else { continue };
        let mut body = vec![0; length];
        reader.read_exact(&mut body).ok()?;
        if let Ok(message) = serde_json::from_slice(&body) {
            return Some(message);
        }
    }
}

/// Keeps Windows from opening a console window for a program with none.
fn no_window(command: &mut Command) {
    #[cfg(windows)]
    {
        use std::os::windows::process::CommandExt as _;
        const CREATE_NO_WINDOW: u32 = 0x0800_0000;
        command.creation_flags(CREATE_NO_WINDOW);
    }
    #[cfg(not(windows))]
    let _ = command;
}

/// Folders to look for servers in: the shell's PATH, then the app's, then common
/// install places a GUI app does not get on its PATH.
pub fn search_path(shell_path: Option<&str>) -> String {
    let mut dirs: Vec<PathBuf> = Vec::new();
    if let Some(path) = shell_path {
        dirs.extend(std::env::split_paths(path));
    }
    if let Some(path) = std::env::var_os("PATH") {
        dirs.extend(std::env::split_paths(&path));
    }
    if let Some(home) = dirs::home_dir() {
        dirs.extend([".cargo/bin", "go/bin", ".local/bin", ".bun/bin"].map(|dir| home.join(dir)));
    }
    dirs.extend(["/opt/homebrew/bin", "/usr/local/bin"].map(PathBuf::from));
    let mut seen = std::collections::HashSet::new();
    dirs.retain(|dir| seen.insert(dir.clone()));
    std::env::join_paths(dirs).map(|p| p.to_string_lossy().into_owned()).unwrap_or_default()
}

/// rustup's stand-ins for its tools, like `~/.cargo/bin/rust-analyzer`, start
/// the tool from the project's toolchain. When the toolchain doesn't have it,
/// the stand-in finds itself on the PATH and stops with "infinite recursion
/// detected", so this asks rustup for the real program first.
fn through_rustup(name: &str, program: PathBuf, search: &str, root: &Path) -> Result<PathBuf, String> {
    let Some(rustup) = find_program("rustup", search) else { return Ok(program) };
    if !is_rustup_stand_in(&program, &rustup) {
        return Ok(program);
    }
    let key = (program.clone(), root.to_path_buf());
    if let Some(real) = TOOLCHAIN_PROGRAMS.lock().as_ref().and_then(|known| known.get(&key).cloned()) {
        return Ok(real);
    }
    let mut which = Command::new(&rustup);
    which
        .args(["which", name])
        .env("PATH", search)
        // Only looks; never installs a toolchain a project asks for.
        .env("RUSTUP_AUTO_INSTALL", "0")
        .stdin(Stdio::null())
        .stderr(Stdio::null());
    no_window(&mut which);
    if root.is_dir() {
        which.current_dir(root);
    }
    let out = which.output();
    let real = out.ok().filter(|out| out.status.success()).map(|out| PathBuf::from(String::from_utf8_lossy(&out.stdout).trim()));
    match real.filter(|real| real.is_file() && !is_rustup_stand_in(real, &rustup)) {
        Some(real) => {
            TOOLCHAIN_PROGRAMS.lock().get_or_insert_with(HashMap::new).insert(key, real.clone());
            Ok(real)
        }
        None => Err(format!("{name} isn't in your Rust toolchain. For code help, run: rustup component add {name}")),
    }
}

/// Programs rustup found in a toolchain, by stand-in and project folder.
static TOOLCHAIN_PROGRAMS: Mutex<Option<HashMap<(PathBuf, PathBuf), PathBuf>>> = Mutex::new(None);

/// True for rustup's stand-ins: rustup itself under another name, or the
/// small scripts Homebrew puts next to it.
fn is_rustup_stand_in(program: &Path, rustup: &Path) -> bool {
    let (Ok(program), Ok(rustup)) = (program.canonicalize(), rustup.canonicalize()) else { return false };
    if program.parent() != rustup.parent() {
        return false;
    }
    let size = |path: &Path| std::fs::metadata(path).map_or(0, |meta| meta.len());
    size(&program) == size(&rustup) || size(&program) < 4096
}

fn find_program(name: &str, search: &str) -> Option<PathBuf> {
    let names: &[&str] = if cfg!(windows) { &["", ".exe", ".cmd", ".bat"] } else { &[""] };
    std::env::split_paths(search).find_map(|dir| {
        names
            .iter()
            .map(|ext| dir.join(format!("{name}{ext}")))
            .find(|path| path.is_file())
    })
}

/// A `file://` link for a path.
pub fn file_uri(path: &Path) -> String {
    let text = path.to_string_lossy().replace('\\', "/");
    let mut out = String::from("file://");
    if !text.starts_with('/') {
        out.push('/');
    }
    for byte in text.bytes() {
        match byte {
            b'A'..=b'Z' | b'a'..=b'z' | b'0'..=b'9' | b'-' | b'.' | b'_' | b'~' | b'/' => out.push(byte as char),
            // A Windows drive letter's colon stays as it is.
            b':' if cfg!(windows) => out.push(':'),
            _ => out.push_str(&format!("%{byte:02X}")),
        }
    }
    out
}

/// The path in a `file://` link.
pub fn uri_path(uri: &str) -> Option<PathBuf> {
    let rest = uri.strip_prefix("file://")?;
    let bytes = rest.as_bytes();
    let mut out = Vec::with_capacity(bytes.len());
    let mut i = 0;
    while i < bytes.len() {
        if bytes[i] == b'%'
            && let Some(byte) = rest.get(i + 1..i + 3).and_then(|hex| u8::from_str_radix(hex, 16).ok())
        {
            out.push(byte);
            i += 3;
        } else {
            out.push(bytes[i]);
            i += 1;
        }
    }
    let text = String::from_utf8_lossy(&out).into_owned();
    // `/C:/x` on Windows is `C:/x`.
    let text = match text.as_bytes() {
        [b'/', drive, b':', ..] if cfg!(windows) && drive.is_ascii_alphabetic() => text[1..].to_owned(),
        _ => text,
    };
    Some(PathBuf::from(text))
}

#[cfg(test)]
mod tests {
    use super::*;

    #[test]
    fn biome_helps_with_json_when_the_vscode_server_is_missing() {
        let json = crate::editor::language::detect(Path::new("/a/package.json")).unwrap();
        if find_program("vscode-json-language-server", &search_path(None)).is_some() {
            return; // This computer has the first choice installed.
        }
        let dir = tempfile::tempdir().unwrap();
        let shell_path = dir.path().to_string_lossy().into_owned();
        let missing = find_server(&json, Some(&shell_path), None, dir.path()).err().expect("nothing installed");
        assert_eq!(missing.reason, "For code help, run: npm i -g vscode-langservers-extracted");
        std::fs::write(dir.path().join(format!("biome{}", std::env::consts::EXE_SUFFIX)), "").unwrap();
        let found = find_server(&json, Some(&shell_path), None, dir.path()).ok().expect("biome");
        assert_eq!(found.name(), "biome");
        assert_eq!(found.args, ["lsp-proxy"]);
    }

    #[cfg(unix)]
    #[test]
    fn rustup_stand_ins_lead_to_the_toolchain() {
        use std::os::unix::fs::PermissionsExt as _;
        let dir = tempfile::tempdir().unwrap();
        let bin = dir.path().join("bin");
        let toolchain = dir.path().join("toolchain");
        std::fs::create_dir_all(&bin).unwrap();
        std::fs::create_dir_all(&toolchain).unwrap();
        let real = toolchain.join("rust-analyzer");
        std::fs::write(&real, "a real server").unwrap();
        let script = |path: &Path, body: &str| {
            std::fs::write(path, format!("#!/bin/sh\n{body}\n")).unwrap();
            std::fs::set_permissions(path, std::fs::Permissions::from_mode(0o755)).unwrap();
        };
        let stand_in = bin.join("rust-analyzer");
        script(&stand_in, "exec rustup \"$@\"");
        let search = bin.to_string_lossy().into_owned();

        script(&bin.join("rustup"), &format!("echo {}", real.display()));
        assert_eq!(through_rustup("rust-analyzer", stand_in.clone(), &search, dir.path()).unwrap(), real);

        let other = tempfile::tempdir().unwrap();
        script(&bin.join("rustup"), "echo \"error: unknown binary\" >&2; exit 1");
        let missing = through_rustup("rust-analyzer", stand_in, &search, other.path()).unwrap_err();
        assert!(missing.ends_with("run: rustup component add rust-analyzer"), "{missing}");
        // A server that isn't rustup's is used as it is.
        assert_eq!(through_rustup("rust-analyzer", real.clone(), &search, other.path()).unwrap(), real);
    }

    #[test]
    fn file_links_round_trip() {
        let path = Path::new("/Users/me/My Project/naïve#1.rs");
        let uri = file_uri(path);
        assert_eq!(uri, "file:///Users/me/My%20Project/na%C3%AFve%231.rs");
        assert_eq!(uri_path(&uri).as_deref(), Some(path));
        assert_eq!(uri_path("https://x"), None);
        if cfg!(windows) {
            let path = Path::new(r"C:\Users\me\a b.rs");
            let uri = file_uri(path);
            assert_eq!(uri, "file:///C:/Users/me/a%20b.rs");
            assert_eq!(uri_path(&uri).as_deref(), Some(path));
        }
    }

    #[test]
    fn reads_framed_messages() {
        let body = r#"{"jsonrpc":"2.0","id":3,"result":null}"#;
        let input = format!("Content-Length: {}\r\nContent-Type: x\r\n\r\n{body}", body.len());
        let mut reader = std::io::Cursor::new(input.into_bytes());
        let message = read_message(&mut reader).unwrap();
        assert_eq!(message["id"], 3);
        assert!(read_message(&mut reader).is_none());
    }

    #[test]
    fn answers_settings_questions_with_one_null_per_item() {
        let params = json!({ "items": [{}, {}] });
        assert_eq!(server_request_reply("workspace/configuration", Some(&params)), Some(json!([null, null])));
        assert_eq!(server_request_reply("something/else", None), None);
    }

    #[test]
    fn folders_under_a_trusted_one_are_trusted() {
        let trusted = ["/work/code".to_owned()];
        assert!(is_trusted(Path::new("/work/code/app"), &trusted));
        assert!(is_trusted(Path::new("/work/code"), &trusted));
        assert!(!is_trusted(Path::new("/work/codex"), &trusted));
        assert!(!is_trusted(Path::new("/work"), &trusted));
    }

    #[test]
    fn a_word_is_found_from_the_line_before_the_cursor() {
        let spot = Spot::at(4, 9, "  [].forE");
        assert_eq!((spot.start, spot.before.as_str(), spot.word.as_str()), (5, "  [].", "forE"));
        assert_eq!(spot.typed(), Range::new(Position::new(4, 5), Position::new(4, 9)));
        // Letters outside the first plane take two units each.
        let spot = Spot::at(0, 8, "x = 𝒶𝒷");
        assert_eq!((spot.start, spot.word.as_str()), (4, "𝒶𝒷"));
    }

    #[test]
    fn edits_are_made_at_places_counted_in_utf16() {
        let edit = |a: (u32, u32), b: (u32, u32), new: &str| TextEdit {
            range: Range::new(Position::new(a.0, a.1), Position::new(b.0, b.1)),
            new_text: new.to_owned(),
        };
        let text = "fn  main(){\n  let 𝒶=1;\r\n}\n";
        let edits = [
            edit((1, 9), (1, 9), " "),
            edit((0, 2), (0, 4), " "),
            edit((1, 8), (1, 8), " "),
            edit((0, 10), (0, 10), " "),
            // Past the end of a line, and of the file.
            edit((2, 9), (2, 9), " // end"),
            edit((9, 0), (9, 0), "// more\n"),
        ];
        assert_eq!(apply_edits(text, &edits), "fn main() {\n  let 𝒶 = 1;\r\n} // end\n// more\n");
        assert_eq!(apply_edits(text, &[]), text);
        // A whole new text, as some servers send it.
        assert_eq!(apply_edits("a\nb", &[edit((0, 0), (5, 0), "c\n")]), "c\n");
    }

    /// Starts the stand-in server the app's tests use, and asks it everything.
    #[cfg(unix)]
    #[test]
    fn talks_to_a_server() {
        use std::os::unix::fs::PermissionsExt as _;
        use std::time::Duration;
        if find_program("python3", &search_path(None)).is_none() {
            return; // Nothing to run the stand-in with.
        }
        let _ = runtime::init();
        let source = include_str!("../../../../app/integration_test/fake_lsp.dart");
        let script = source.split_once("const fakeLsp = r'''\n").and_then(|(_, rest)| rest.split_once("\n''';")).expect("the script").0;
        let dir = tempfile::tempdir().unwrap();
        let program = dir.path().join("zls");
        std::fs::write(&program, script).unwrap();
        std::fs::set_permissions(&program, std::fs::Permissions::from_mode(0o755)).unwrap();
        let file = dir.path().join("main.zig");
        let text = "fn main() {\n    oops;  \n    x.\n}\n";

        let zig = crate::editor::language::detect(&file).unwrap();
        let found = find_server(&zig, dir.path().to_str(), None, dir.path()).ok().expect("the stand-in");
        assert_eq!(found.name(), "zls");
        let (tell, told) = mpsc::channel();
        listen(move |event| {
            if let Event::Problems { uri, problems } = event {
                let _ = tell.send((uri, problems));
            }
        });
        let client = server_for(&found, dir.path()).unwrap();
        let uri = file_uri(&file);
        client.open(&uri, zig.lsp_id, text);
        let (about, found) = told.recv_timeout(Duration::from_secs(30)).expect("problems");
        assert_eq!(about, uri);
        let [problem] = found.try_into().expect("one problem");
        assert_eq!(problem.span, Span { line: 1, character: 4, end_line: 1, end_character: 8 });
        assert_eq!((problem.severity, problem.source.as_deref(), problem.message.as_str()), (1, Some("fake"), "`oops` is not a thing"));
        assert_eq!(client.status(), Status::Ready);
        assert_eq!(client.triggers(), ["."]);
        // The same server serves the folder's next file.
        assert!(Arc::ptr_eq(&client, &server_for(&found_again(&zig, dir.path()), dir.path()).unwrap()));

        let help = DocHelp::new(client.clone(), uri.clone());
        let labels = |items: &[Item]| items.iter().map(|item| item.label.clone()).collect::<Vec<_>>();
        let typed = text.replace("x.", "x.p");
        runtime::block_on(async {
            // After a dot the server gives what the thing before it has.
            let found = help.completions(None, 2, 6, "    x.").await.unwrap();
            assert_eq!(labels(&found.items), ["len", "pop", "push"]);
            assert!(!found.more);
            // Typing on narrows them, and picking one replaces what was typed.
            let found = help.completions(Some(&typed), 2, 7, "    x.p").await.unwrap();
            assert_eq!(labels(&found.items), ["pop", "push"]);
            let pop = &found.items[0];
            assert_eq!(pop.edit, Edit { span: Span { line: 2, character: 6, end_line: 2, end_character: 7 }, text: "pop".into() });
            assert_eq!((pop.kind, pop.matched, pop.detail.as_deref(), pop.about.as_deref()), (3, 1, Some("fn pop()"), Some("The `pop` function.")));
            // A word somewhere else is asked for anew.
            let found = help.completions(None, 0, 5, "fn ma").await.unwrap();
            assert_eq!(labels(&found.items), ["main"]);
            assert!(help.is_trigger("a") && help.is_trigger(".") && !help.is_trigger(" "));

            let hover = help.hover(None, 0, 4).await.unwrap();
            assert_eq!(hover.as_deref(), Some("```zig\nfn main()\n```\n\nA function named `main`."));
            assert_eq!(help.hover(None, 3, 1).await.unwrap(), None);
            let places = help.definitions(None, 0, 4).await.unwrap();
            assert_eq!(places, [Place { path: file.clone(), line: 0, character: 3 }]);
            assert_eq!(help.format(&typed).await.unwrap(), Some(typed.replace("oops;  ", "oops;")));
            assert_eq!(help.format("fn main() {}\n").await.unwrap(), None);
        });
        client.close(&uri);
        stop_all();
    }

    fn found_again(language: &Language, dir: &Path) -> Found {
        find_server(language, dir.to_str(), None, dir).ok().expect("the stand-in")
    }

    #[test]
    fn a_suggestion_says_what_picking_it_does() {
        let item: CompletionItem = serde_json::from_value(json!({
            "label": "forEach",
            "kind": 2,
            "detail": "(method) Array<T>.forEach(): void",
            "documentation": { "kind": "markdown", "value": "Calls a function for each element." },
            "additionalTextEdits": [{ "range": { "start": { "line": 0, "character": 0 }, "end": { "line": 0, "character": 0 } }, "newText": "import x;\n" }],
        }))
        .unwrap();
        let typed = Range::new(Position::new(3, 5), Position::new(3, 7));
        let [item] = items(complete::narrow(&[item], "fo", typed)).try_into().expect("one");
        assert_eq!((item.label.as_str(), item.kind, item.matched), ("forEach", 2, 2));
        assert_eq!(item.edit, Edit { span: typed.into(), text: "forEach".into() });
        assert_eq!(item.more_edits.len(), 1);
        assert_eq!(item.about.as_deref(), Some("Calls a function for each element."));
    }

    #[test]
    fn problems_keep_their_place_and_weight() {
        let params: PublishDiagnosticsParams = serde_json::from_value(json!({
            "uri": "file:///a/main.rs",
            "diagnostics": [
                { "range": { "start": { "line": 1, "character": 4 }, "end": { "line": 1, "character": 9 } }, "severity": 2, "source": "rustc", "message": "unused variable" },
                { "range": { "start": { "line": 2, "character": 0 }, "end": { "line": 3, "character": 1 } }, "message": "expected `;`" },
            ],
        }))
        .unwrap();
        let found = problems(params);
        assert_eq!(found[0].span, Span { line: 1, character: 4, end_line: 1, end_character: 9 });
        assert_eq!((found[0].severity, found[0].source.as_deref()), (2, Some("rustc")));
        // A problem with no weight given is an error.
        assert_eq!((found[1].severity, found[1].message.as_str()), (1, "expected `;`"));
    }

    #[test]
    fn hover_text_is_markdown() {
        let hover: Hover = serde_json::from_value(json!({ "contents": [{ "language": "rust", "value": "fn main()" }, "Starts it."] })).unwrap();
        assert_eq!(hover_text(&hover), "```rust\nfn main()\n```\n\nStarts it.");
        let hover: Hover = serde_json::from_value(json!({ "contents": { "kind": "markdown", "value": "**bold**" } })).unwrap();
        assert_eq!(hover_text(&hover), "**bold**");
    }
}
