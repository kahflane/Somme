//! A small language server client. It starts the server, keeps open files in step
//! with it, and asks it for completions, hover text and definitions. The problems it
//! finds go back to the editor showing the file.

use std::cell::{Cell, RefCell};
use std::collections::HashMap;
use std::io::{BufRead as _, BufReader, Write as _};
use std::path::{Path, PathBuf};
use std::process::{Child, Command, Stdio};
use std::rc::Rc;
use std::sync::{Arc, Mutex, mpsc};

use anyhow::{Result, anyhow};
use futures::StreamExt as _;
use futures::channel::{mpsc as async_mpsc, oneshot};
use gpui_kit::component::highlighter::Diagnostic;
use gpui_kit::component::input::{
    CompletionProvider, DefinitionProvider, EditorState, HoverProvider, Rope, RopeExt as _,
};
use gpui_kit::{App, AppContext as _, Global, Task, WeakEntity, Window};
use lsp_types::{
    CompletionContext, CompletionItem, CompletionResponse, GotoDefinitionResponse, Hover, LocationLink,
    PublishDiagnosticsParams,
};
use serde_json::{Value, json};

use crate::editor::complete;
use crate::editor::language::Language;
use crate::editor::servers::{self, Package};
use crate::settings::Settings;

/// Where a server is in its life.
#[derive(Clone, Debug, PartialEq, Eq)]
pub enum Status {
    Starting,
    Ready,
    /// The server quit, with the last thing it printed.
    Stopped(String),
}

/// Running servers, one per program and project folder.
#[derive(Default)]
struct Servers(HashMap<(PathBuf, PathBuf), Rc<Client>>);

impl Global for Servers {}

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
    let Some(first) = language.servers.first() else {
        return Err(Missing {
            reason: String::new(),
            package: None,
        });
    };
    let search = search_path(shell_path);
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
pub fn is_trusted(root: &Path, cx: &App) -> bool {
    Settings::get(cx).trusted_folders.iter().any(|folder| root.starts_with(folder))
}

/// The server for the project at `root`, started if needed. The caller checks
/// [`is_trusted`] first.
pub fn server_for(found: &Found, root: &Path, cx: &mut App) -> Result<Rc<Client>, String> {
    let key = (PathBuf::from(&found.name), root.to_path_buf());
    if let Some(client) = cx.default_global::<Servers>().0.get(&key)
        && !matches!(client.status(), Status::Stopped(_))
    {
        return Ok(client.clone());
    }
    let client = Client::start(found, root, cx).map_err(|err| err.to_string())?;
    cx.default_global::<Servers>().0.insert(key, client.clone());
    Ok(client)
}

/// What the reader thread passes to the app.
enum Event {
    Diagnostics(PublishDiagnosticsParams),
    Stopped,
}

struct Doc {
    version: i32,
    /// The text the server has.
    synced: Rope,
    editor: WeakEntity<EditorState>,
}

/// State the reader thread also touches.
struct Shared {
    status: Status,
    /// Characters after which the server offers completions, like `.` or `::`.
    triggers: Vec<String>,
    /// The last line the server printed on stderr, to explain why it stopped.
    last_error: String,
}

pub struct Client {
    /// The program's file name, shown in the status bar.
    pub name: String,
    outgoing: mpsc::Sender<Vec<u8>>,
    /// Messages held back until the server answers `initialize`.
    queue: RefCell<Option<Vec<Vec<u8>>>>,
    next_id: Cell<i64>,
    pending: Arc<Mutex<HashMap<i64, oneshot::Sender<Result<Value>>>>>,
    shared: Arc<Mutex<Shared>>,
    docs: RefCell<HashMap<String, Doc>>,
    child: RefCell<Child>,
}

impl Drop for Client {
    fn drop(&mut self) {
        let _ = self.child.get_mut().kill();
    }
}

impl Client {
    fn start(found: &Found, root: &Path, cx: &mut App) -> Result<Rc<Self>> {
        let program = &found.program;
        let mut child = Command::new(program)
            .args(&found.args)
            .current_dir(root)
            // Servers run tools of their own, like cargo or node.
            .env("PATH", &found.search)
            .stdin(Stdio::piped())
            .stdout(Stdio::piped())
            .stderr(Stdio::piped())
            .spawn()
            .map_err(|err| anyhow!("Could not start {}: {err}", program.display()))?;
        let (stdin, stdout, stderr) = (
            child.stdin.take().expect("piped stdin"),
            child.stdout.take().expect("piped stdout"),
            child.stderr.take().expect("piped stderr"),
        );
        let name = found.name.clone();
        let shared = Arc::new(Mutex::new(Shared {
            status: Status::Starting,
            triggers: Vec::new(),
            last_error: String::new(),
        }));
        let pending: Arc<Mutex<HashMap<i64, oneshot::Sender<Result<Value>>>>> = Arc::default();
        let (outgoing, to_write) = mpsc::channel::<Vec<u8>>();
        let (events, mut incoming) = async_mpsc::unbounded::<Event>();

        std::thread::spawn(move || write_loop(stdin, to_write));
        let errors = shared.clone();
        std::thread::spawn(move || {
            for line in BufReader::new(stderr).lines().map_while(Result::ok) {
                if !line.trim().is_empty() {
                    errors.lock().expect("lsp state").last_error = line.trim().to_owned();
                }
            }
        });
        {
            let (pending, replies) = (pending.clone(), outgoing.clone());
            std::thread::spawn(move || read_loop(stdout, pending, replies, events));
        }

        let client = Rc::new(Self {
            name,
            outgoing,
            queue: RefCell::new(Some(Vec::new())),
            next_id: Cell::new(0),
            pending,
            shared,
            docs: RefCell::default(),
            child: RefCell::new(child),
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
                "clientInfo": { "name": crate::ui::common::APP_NAME },
                "capabilities": {
                    // The editor counts columns in characters.
                    "general": { "positionEncodings": ["utf-32", "utf-16"] },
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
        cx.spawn(async move |cx| {
            let answer = init.await.unwrap_or_else(|_| Err(anyhow!("no answer")));
            cx.update(|cx| this.initialized(answer, cx));
            while let Some(event) = incoming.next().await {
                cx.update(|cx| this.handle(event, cx));
            }
        })
        .detach();
        Ok(client)
    }

    pub fn status(&self) -> Status {
        self.shared.lock().expect("lsp state").status.clone()
    }

    fn initialized(&self, answer: Result<Value>, cx: &mut App) {
        match answer {
            Ok(result) => {
                let triggers = result
                    .pointer("/capabilities/completionProvider/triggerCharacters")
                    .and_then(|chars| serde_json::from_value::<Vec<String>>(chars.clone()).ok())
                    .unwrap_or_default();
                {
                    let mut shared = self.shared.lock().expect("lsp state");
                    shared.triggers = triggers;
                    if shared.status == Status::Starting {
                        shared.status = Status::Ready;
                    }
                }
                let _ = self.outgoing.send(frame(&json!({ "jsonrpc": "2.0", "method": "initialized", "params": {} })));
                for message in self.queue.borrow_mut().take().unwrap_or_default() {
                    let _ = self.outgoing.send(message);
                }
            }
            Err(err) => self.stop(&err.to_string()),
        }
        cx.refresh_windows();
    }

    fn handle(&self, event: Event, cx: &mut App) {
        match event {
            Event::Diagnostics(params) => {
                let docs = self.docs.borrow();
                let Some(doc) = docs.get(params.uri.as_str()) else { return };
                let _ = doc.editor.update(cx, |editor, cx| {
                    let text = editor.text().clone();
                    if let Some(set) = editor.diagnostics_mut() {
                        set.reset(&text);
                        set.extend(params.diagnostics.into_iter().map(Diagnostic::from));
                    }
                    cx.notify();
                });
            }
            Event::Stopped => {
                let reason = self.shared.lock().expect("lsp state").last_error.clone();
                self.stop(&reason);
                cx.refresh_windows();
            }
        }
    }

    fn stop(&self, reason: &str) {
        let reason = if reason.is_empty() { "it quit".to_owned() } else { reason.to_owned() };
        self.shared.lock().expect("lsp state").status = Status::Stopped(reason);
        for (_, waiting) in self.pending.lock().expect("lsp state").drain() {
            let _ = waiting.send(Err(anyhow!("the language server stopped")));
        }
    }

    fn send(&self, message: Vec<u8>, now: bool) {
        match self.queue.borrow_mut().as_mut() {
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
        let id = self.next_id.get();
        self.next_id.set(id + 1);
        let (tx, rx) = oneshot::channel();
        if matches!(self.status(), Status::Stopped(_)) {
            let _ = tx.send(Err(anyhow!("the language server stopped")));
            return rx;
        }
        self.pending.lock().expect("lsp state").insert(id, tx);
        self.send(frame(&json!({ "jsonrpc": "2.0", "id": id, "method": method, "params": params })), now);
        rx
    }

    fn request(&self, method: &str, params: Value) -> impl Future<Output = Result<Value>> + use<> {
        let answer = self.send_request(method, params, false);
        async move { answer.await.unwrap_or_else(|_| Err(anyhow!("the language server stopped"))) }
    }

    /// Tells the server about a file the editor opened.
    pub fn open(&self, uri: &str, language_id: &str, text: &Rope, editor: WeakEntity<EditorState>) {
        self.notify(
            "textDocument/didOpen",
            json!({ "textDocument": { "uri": uri, "languageId": language_id, "version": 1, "text": text.to_string() } }),
        );
        let doc = Doc {
            version: 1,
            synced: text.clone(),
            editor,
        };
        self.docs.borrow_mut().insert(uri.to_owned(), doc);
    }

    /// Sends the file's text when it changed since the server last saw it.
    pub fn sync(&self, uri: &str, text: &Rope) {
        let mut docs = self.docs.borrow_mut();
        let Some(doc) = docs.get_mut(uri) else { return };
        if doc.synced == text.slice(..) {
            return;
        }
        doc.version += 1;
        doc.synced = text.clone();
        let version = doc.version;
        drop(docs);
        self.notify(
            "textDocument/didChange",
            json!({
                "textDocument": { "uri": uri, "version": version },
                "contentChanges": [{ "text": text.to_string() }]
            }),
        );
    }

    pub fn saved(&self, uri: &str, text: &Rope) {
        self.sync(uri, text);
        self.notify("textDocument/didSave", json!({ "textDocument": { "uri": uri } }));
    }

    /// Asks the server how to tidy the whole file.
    pub fn format(&self, uri: &str, text: &Rope) -> impl Future<Output = Result<Vec<lsp_types::TextEdit>>> + use<> {
        self.sync(uri, text);
        let answer = self.request(
            "textDocument/formatting",
            json!({
                "textDocument": { "uri": uri },
                "options": { "tabSize": 4, "insertSpaces": true, "trimTrailingWhitespace": true }
            }),
        );
        async move { Ok(serde_json::from_value::<Option<Vec<lsp_types::TextEdit>>>(answer.await?)?.unwrap_or_default()) }
    }

    pub fn close(&self, uri: &str) {
        if self.docs.borrow_mut().remove(uri).is_some() {
            self.notify("textDocument/didClose", json!({ "textDocument": { "uri": uri } }));
        }
    }
}

/// Answers the editor's questions about one file.
pub struct DocProvider {
    pub client: Rc<Client>,
    pub uri: String,
    editor: WeakEntity<EditorState>,
    /// The server's last suggestions, narrowed down as the word grows.
    asked: Rc<RefCell<Option<Asked>>>,
}

/// Suggestions the server gave for the word starting at `start`.
struct Asked {
    start: usize,
    /// The line before the word, to tell it is still the same spot.
    before: String,
    /// The word as last typed. Typing on adds to it.
    word: String,
    items: Rc<[CompletionItem]>,
    /// The server has more, so it is asked again as the word grows.
    incomplete: bool,
}

/// Where a word is being typed.
#[derive(Clone)]
struct Spot {
    start: usize,
    offset: usize,
    before: String,
    word: String,
    typed: lsp_types::Range,
}

impl DocProvider {
    pub fn new(client: Rc<Client>, uri: String, editor: WeakEntity<EditorState>) -> Self {
        Self {
            client,
            uri,
            editor,
            asked: Rc::default(),
        }
    }

    fn position(&self, text: &Rope, offset: usize) -> Value {
        self.client.sync(&self.uri, text);
        json!({ "textDocument": { "uri": self.uri }, "position": text.offset_to_position(offset) })
    }

    /// Asks the server for suggestions at `spot`, and keeps them.
    fn ask(
        &self,
        text: &Rope,
        spot: &Spot,
        context: Value,
        cx: &mut App,
    ) -> Task<Result<(Rc<[CompletionItem]>, Spot)>> {
        let mut params = self.position(text, spot.offset);
        params["context"] = context;
        let answer = self.client.request("textDocument/completion", params);
        let parsed = cx.background_spawn(async move {
            anyhow::Ok(match serde_json::from_value::<Option<CompletionResponse>>(answer.await?)? {
                Some(CompletionResponse::Array(items)) => (items, false),
                Some(CompletionResponse::List(list)) => (list.items, list.is_incomplete),
                None => (Vec::new(), false),
            })
        });
        let (asked, spot) = (self.asked.clone(), spot.clone());
        cx.spawn(async move |_| {
            let (items, incomplete) = parsed.await?;
            let items: Rc<[CompletionItem]> = items.into();
            *asked.borrow_mut() = Some(Asked {
                start: spot.start,
                before: spot.before.clone(),
                word: spot.word.clone(),
                items: items.clone(),
                incomplete,
            });
            Ok((items, spot))
        })
    }

    /// Asks the server again for a word it had more suggestions for. The menu
    /// shows the new ones if the word is still the same when they come.
    fn ask_again(&self, text: &Rope, spot: Spot, cx: &mut App) {
        let asked = self.ask(text, &spot, json!({ "triggerKind": 3 }), cx);
        let editor = self.editor.clone();
        cx.spawn(async move |cx| {
            let Ok((items, spot)) = asked.await else { return };
            let _ = editor.update(cx, |editor, cx| {
                let menu = editor.completion_menu_state();
                let text = editor.text();
                let still = menu.open
                    && editor.cursor() == spot.offset
                    && spot.offset <= text.len()
                    && text.is_char_boundary(spot.start)
                    && text.is_char_boundary(spot.offset)
                    && text.slice(spot.start..spot.offset) == spot.word.as_str();
                if still {
                    let (latch, query) = (menu.trigger_start_offset.unwrap_or(spot.start), menu.query.clone());
                    editor.present_completion_items(latch, query, complete::narrow(&items, &spot.word, spot.typed), cx);
                }
            });
        })
        .detach();
    }

    /// Why the server is asked: a character like `.` was typed, or a word.
    fn context(&self, text: &Rope, spot: &Spot) -> Value {
        if spot.word.is_empty() {
            let mut end: Vec<char> = text.chars_at(spot.offset).reversed().take(3).collect();
            end.reverse();
            let end: String = end.into_iter().collect();
            let shared = self.client.shared.lock().expect("lsp state");
            if let Some(trigger) = shared.triggers.iter().find(|trigger| end.ends_with(trigger.as_str())) {
                return json!({ "triggerKind": 2, "triggerCharacter": trigger });
            }
        }
        json!({ "triggerKind": 1 })
    }
}

impl CompletionProvider for DocProvider {
    fn completions(
        &self,
        text: &Rope,
        offset: usize,
        _: CompletionContext,
        _: &mut Window,
        cx: &mut App,
    ) -> Task<Result<CompletionResponse>> {
        let start = complete::word_start(text, offset);
        let spot = Spot {
            start,
            offset,
            before: complete::line_before(text, start),
            word: text.slice(start..offset).to_string(),
            typed: lsp_types::Range::new(text.offset_to_position(start), text.offset_to_position(offset)),
        };
        // Typing on in the same word narrows what the server already gave,
        // at once, so the menu stays put instead of waiting on the server.
        let kept = self.asked.borrow_mut().as_mut().and_then(|asked| {
            let same = asked.start == start && asked.before == spot.before && spot.word.starts_with(&asked.word);
            same.then(|| {
                asked.word.clone_from(&spot.word);
                (asked.items.clone(), asked.incomplete)
            })
        });
        if let Some((items, incomplete)) = kept {
            if incomplete {
                self.ask_again(text, spot.clone(), cx);
            }
            return Task::ready(Ok(CompletionResponse::Array(complete::narrow(&items, &spot.word, spot.typed))));
        }
        let asked = self.ask(text, &spot, self.context(text, &spot), cx);
        cx.spawn(async move |_| {
            let (items, spot) = asked.await?;
            Ok(CompletionResponse::Array(complete::narrow(&items, &spot.word, spot.typed)))
        })
    }

    fn is_completion_trigger(&self, _: usize, new_text: &str, _: &mut App) -> bool {
        if new_text.chars().last().is_some_and(complete::is_word) {
            return true;
        }
        let shared = self.client.shared.lock().expect("lsp state");
        shared.triggers.iter().any(|trigger| new_text.ends_with(trigger.as_str()))
    }
}

impl HoverProvider for DocProvider {
    fn hover(&self, text: &Rope, offset: usize, _: &mut Window, cx: &mut App) -> Task<Result<Option<Hover>>> {
        let answer = self.client.request("textDocument/hover", self.position(text, offset));
        cx.background_spawn(async move { Ok(serde_json::from_value::<Option<Hover>>(answer.await?)?) })
    }
}

impl DefinitionProvider for DocProvider {
    fn definitions(&self, text: &Rope, offset: usize, _: &mut Window, cx: &mut App) -> Task<Result<Vec<LocationLink>>> {
        let answer = self.client.request("textDocument/definition", self.position(text, offset));
        cx.background_spawn(async move {
            let link = |location: lsp_types::Location| LocationLink {
                origin_selection_range: None,
                target_uri: location.uri,
                target_range: location.range,
                target_selection_range: location.range,
            };
            Ok(match serde_json::from_value::<Option<GotoDefinitionResponse>>(answer.await?)? {
                None => Vec::new(),
                Some(GotoDefinitionResponse::Scalar(location)) => vec![link(location)],
                Some(GotoDefinitionResponse::Array(locations)) => locations.into_iter().map(link).collect(),
                Some(GotoDefinitionResponse::Link(links)) => links,
            })
        })
    }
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
/// a plain answer, and diagnostics go to the app.
fn read_loop(
    stdout: std::process::ChildStdout,
    pending: Arc<Mutex<HashMap<i64, oneshot::Sender<Result<Value>>>>>,
    replies: mpsc::Sender<Vec<u8>>,
    events: async_mpsc::UnboundedSender<Event>,
) {
    let mut reader = BufReader::new(stdout);
    while let Some(message) = read_message(&mut reader) {
        let method = message.get("method").and_then(Value::as_str);
        let id = message.get("id").cloned();
        match (method, id) {
            (None, Some(id)) => {
                let Some(waiting) = id.as_i64().and_then(|id| pending.lock().expect("lsp state").remove(&id)) else {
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
                    let _ = events.unbounded_send(Event::Diagnostics(params));
                }
            }
            _ => {}
        }
    }
    // Nobody will answer these now, `initialize` included.
    for (_, waiting) in pending.lock().expect("lsp state").drain() {
        let _ = waiting.send(Err(anyhow!("the language server stopped")));
    }
    let _ = events.unbounded_send(Event::Stopped);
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

/// Folders to look for servers in: the shell's PATH, then the app's, then common
/// install places a GUI app does not get on its PATH.
pub(crate) fn search_path(shell_path: Option<&str>) -> String {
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
    if let Some(real) = TOOLCHAIN_PROGRAMS.lock().ok().and_then(|known| known.as_ref()?.get(&key).cloned()) {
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
    if root.is_dir() {
        which.current_dir(root);
    }
    let out = which.output();
    let real = out.ok().filter(|out| out.status.success()).map(|out| PathBuf::from(String::from_utf8_lossy(&out.stdout).trim()));
    match real.filter(|real| real.is_file() && !is_rustup_stand_in(real, &rustup)) {
        Some(real) => {
            if let Ok(mut known) = TOOLCHAIN_PROGRAMS.lock() {
                known.get_or_insert_with(HashMap::new).insert(key, real.clone());
            }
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
        let missing = find_server(&json, Some(&shell_path), None, dir.path()).expect_err("nothing installed");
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
}
