//! The assistant in an automation's chat: it does a job with the user, who
//! OKs each change, and puts the steps on the canvas. Each open automation
//! has one talk, kept here. The app shows what happens as it comes, and
//! sends the user's answers back by the number each question came with.

use std::collections::HashMap;
use std::path::{Path, PathBuf};
use std::sync::atomic::{AtomicU64, Ordering};
use std::sync::Arc;
use std::time::Duration;

use flutter_rust_bridge::frb;
use futures::channel::{mpsc, oneshot};
use futures::StreamExt as _;
use parking_lot::Mutex;
use somme_ai::llm::{Effort, Message};
use somme_automation::agent::{self, Event, Job, Session, TodoState};
use somme_automation::fence::{self, Fence};
use somme_automation::nodes::{self, Approved, HostRef};
use somme_automation::{layout, Automation};
use somme_core::ai::{self, Clients, Feature, GuardAsk};
use somme_core::automations::assistant::{self, ChatEvent, Link};
use somme_core::automations::builder::Facts;
use somme_core::automations::tools::AppTools;
use somme_core::automations::{memory, skills, vault};
use somme_core::runtime;
use somme_core::services::Services;
use somme_core::settings::Settings;
use somme_core::terminal::disk::Disk;

use super::app::{run, ApiError};
use super::terminal::term_disk;
use crate::frb_generated::StreamSink;
use crate::state;

/// The most of an attached file that is sent.
const FILE_LIMIT: u64 = 64 * 1024;
/// The most tool calls in one turn.
const MAX_STEPS: u32 = 150;
/// The longest one turn works.
const TURN_TIME: Duration = Duration::from_secs(60 * 60);
/// The longest putting things back from the bin takes, each place.
const PUT_BACK_TIME: Duration = Duration::from_secs(120);

/// One thing on the assistant's to-do list.
pub struct ChatTodoDto {
    pub task: String,
    /// `open`, `doing`, `done` or `dropped`.
    pub state: String,
}

/// Where what a change deleted or changed is kept: in folder `name` under
/// `root` (None: `~/.somme/bin` there), on `host` (None: this computer).
pub struct ChatKeptDto {
    pub host: Option<String>,
    pub root: Option<String>,
    pub name: String,
}

/// What the chat shows as the assistant works, and what it waits on.
pub enum ChatEventDto {
    /// Words of the answer, as they are written.
    Words(String),
    /// The name of a tool it is calling, before the call is whole.
    Calling(String),
    /// Its words before the tools it calls, and its answer.
    Said(String),
    /// It calls a tool: the call's id, the tool and a line about it.
    Doing { id: String, name: String, line: String },
    /// What the call gave back.
    Done { id: String, result: String },
    /// Its to-do list, after it changed it.
    Todos(Vec<ChatTodoDto>),
    Kept(ChatKeptDto),
    /// A change waiting for the user's OK. Answered with `auto_chat_approve`.
    Approve { id: u64, title: String, place: String, detail: String, why: String, for_good: bool },
    /// The guard wants the user's OK. Answered with `auto_chat_guard`.
    Guard { id: u64, host: String, script: String, reason: String },
    /// A question waiting for the user's answer. Answered with `auto_chat_reply`.
    Question { id: u64, question: String, details: String, choices: Vec<String> },
    /// The automation on the canvas changed.
    Draft { document: String, change: String, reshaped: bool },
    /// The turn is over. `error` says why it stopped early.
    Ended { error: Option<String> },
}

struct Chat {
    /// The talk so far.
    session: Session,
    /// The talk as it was before each turn, to go back to.
    before: Vec<Session>,
    /// The turn going on.
    task: Option<tokio::task::AbortHandle>,
    /// Counts the turns started, so a turn that was stopped can't end a later one.
    run: u64,
}

/// Something the assistant waits on the user for.
enum Wait {
    Approve(oneshot::Sender<Approved>),
    Guard(oneshot::Sender<bool>),
    Question(oneshot::Sender<String>),
}

static CHATS: Mutex<Option<HashMap<String, Chat>>> = Mutex::new(None);
/// What waits on the user, by number, with the chat it is in.
static WAITS: Mutex<Option<HashMap<u64, (String, Wait)>>> = Mutex::new(None);
static NEXT: AtomicU64 = AtomicU64::new(1);
/// Files picked with "Attach as Context", kept until a message takes them.
static ATTACHED: Mutex<Vec<(Disk, PathBuf)>> = Mutex::new(Vec::new());

/// Where a turn's events go.
struct Out(Mutex<StreamSink<ChatEventDto>>);

impl Out {
    fn add(&self, event: ChatEventDto) {
        let _ = self.0.lock().add(event);
    }
}

fn wait(chat: &str, wait: Wait) -> u64 {
    let id = NEXT.fetch_add(1, Ordering::Relaxed);
    WAITS.lock().get_or_insert_with(HashMap::new).insert(id, (chat.to_owned(), wait));
    id
}

fn take_wait(id: u64) -> Option<Wait> {
    WAITS.lock().as_mut()?.remove(&id).map(|(_, wait)| wait)
}

/// Drops what `chat` still waits on: the assistant hears that nobody answered.
fn forget_waits(chat: &str) {
    if let Some(waits) = WAITS.lock().as_mut() {
        waits.retain(|_, (owner, _)| owner != chat);
    }
}

/// Whether the chat can be used: AI and building by chatting are on.
#[frb(sync)]
pub fn auto_chat_allowed() -> bool {
    state::app().map(|app| ai::allowed(&app.settings.get(), Feature::Builder)).unwrap_or(false)
}

/// Keeps a file to send with the next message. It is on the disk the shell
/// of terminal `term` runs on: this computer or a server.
pub async fn auto_chat_attach(term: u64, path: String) -> Result<(), ApiError> {
    let disk = term_disk(term).await?;
    let path = PathBuf::from(path);
    let mut attached = ATTACHED.lock();
    if !attached.iter().any(|(known, kept)| *kept == path && known.same(&disk)) {
        attached.push((disk, path));
    }
    Ok(())
}

/// The names of the files that go with the next message.
#[frb(sync)]
pub fn auto_chat_attached() -> Vec<String> {
    ATTACHED.lock().iter().map(|(_, path)| file_name(path)).collect()
}

/// Sends the user's words to the assistant, as turn number `turn` of the
/// chat called `chat`, with the automation as it is now and the files that
/// were attached. What it does comes as events, the last one `Ended`. With
/// `retry` the talk first goes back to how it was before that turn, and no
/// files go with it.
pub fn auto_chat_send(chat: String, turn: u32, text: String, document: String, retry: bool, sink: StreamSink<ChatEventDto>) {
    let out = Out(Mutex::new(sink));
    let refuse = |why: String| out.add(ChatEventDto::Ended { error: Some(why) });
    let app = match state::app() {
        Ok(app) => app,
        Err(err) => return refuse(err.message),
    };
    let draft: Automation = match serde_json::from_str(&document) {
        Ok(draft) => draft,
        Err(err) => return refuse(format!("The automation could not be read: {err}")),
    };
    let settings = app.settings.get();
    if !ai::allowed(&settings, Feature::Builder) {
        return refuse("Building by chatting is turned off in Settings \u{2192} AI.".into());
    }
    let services = app.services.clone();
    // Held until the task is kept, so a turn that ends at once finds it.
    let mut chats = CHATS.lock();
    let entry = chats.get_or_insert_with(HashMap::new).entry(chat.clone()).or_insert_with(|| Chat { session: Session::default(), before: Vec::new(), task: None, run: 0 });
    if entry.task.is_some() {
        return refuse("The assistant is still working.".into());
    }
    let turn = turn as usize;
    if let Some(talk) = entry.before.get(turn).filter(|_| retry) {
        entry.session = talk.clone();
    }
    entry.before.truncate(turn);
    entry.before.push(entry.session.clone());
    entry.run += 1;
    let (run_id, talk) = (entry.run, entry.session.clone());
    let files = if retry { Vec::new() } else { std::mem::take(&mut *ATTACHED.lock()) };
    let task = runtime::handle().spawn(async move {
        let ended = converse(&chat, Ask { services, settings, text, files, draft, talk }, &out).await;
        let mut chats = CHATS.lock();
        let Some(entry) = chats.as_mut().and_then(|chats| chats.get_mut(&chat)).filter(|entry| entry.run == run_id) else { return };
        entry.task = None;
        // Anything still waiting on the user is past.
        forget_waits(&chat);
        match ended {
            Ok((session, error)) => {
                entry.session = session;
                out.add(ChatEventDto::Ended { error });
            }
            // Cut short: the talk stays as it was before this turn.
            Err(error) => out.add(ChatEventDto::Ended { error: Some(error) }),
        }
    });
    entry.task = Some(task.abort_handle());
}

/// Stops the turn going on. The talk goes back to before it; what it
/// changed stays.
#[frb(sync)]
pub fn auto_chat_stop(chat: String) {
    if let Some(entry) = CHATS.lock().as_mut().and_then(|chats| chats.get_mut(&chat)) {
        if let Some(task) = entry.task.take() {
            task.abort();
        }
        entry.run += 1;
    }
    forget_waits(&chat);
}

/// Forgets a chat, when its automation is closed.
#[frb(sync)]
pub fn auto_chat_close(chat: String) {
    if let Some(entry) = CHATS.lock().as_mut().and_then(|chats| chats.remove(&chat)) {
        if let Some(task) = entry.task {
            task.abort();
        }
    }
    forget_waits(&chat);
}

/// Answers a change that waits for an OK: `once`, `rest` for this and every
/// change until the task is done, or `no`.
#[frb(sync)]
pub fn auto_chat_approve(id: u64, choice: String) {
    if let Some(Wait::Approve(answer)) = take_wait(id) {
        let _ = answer.send(match choice.as_str() {
            "once" => Approved::Once,
            "rest" => Approved::Rest,
            _ => Approved::No,
        });
    }
}

/// Answers the guard.
#[frb(sync)]
pub fn auto_chat_guard(id: u64, allow: bool) {
    if let Some(Wait::Guard(answer)) = take_wait(id) {
        let _ = answer.send(allow);
    }
}

/// Answers a question the assistant asked.
#[frb(sync)]
pub fn auto_chat_reply(id: u64, text: String) {
    if let Some(Wait::Question(answer)) = take_wait(id) {
        let _ = answer.send(text);
    }
}

/// Puts back what a turn's changes deleted or changed, from the Somme bin.
/// Gives what each place said.
pub async fn auto_chat_put_back(kept: Vec<ChatKeptDto>) -> Result<String, ApiError> {
    let services = state::app()?.services.clone();
    Ok(run(async move {
        let hosts = services.hosts.list().await.unwrap_or_default();
        let mut said = Vec::new();
        // Newest first, so older copies win.
        for item in kept.iter().rev() {
            let script = fence::put_back_script(item.root.as_deref(), &item.name);
            let out = match &item.host {
                None => nodes::run_local(&script, &[], None, PUT_BACK_TIME).await.map(|out| format!("{}{}", out.stdout, out.stderr)),
                Some(name) => match hosts.iter().find(|host| &host.label == name) {
                    Some(host) => services
                        .scripts
                        .run(host.id, &script, PUT_BACK_TIME, 64 * 1024)
                        .await
                        .map(|out| format!("{}{}", String::from_utf8_lossy(&out.stdout), String::from_utf8_lossy(&out.stderr)))
                        .map_err(|err| err.to_string()),
                    None => Err(format!("{name} is no longer a saved server")),
                },
            };
            said.push(match out {
                Ok(text) => text.trim().to_owned(),
                Err(err) => format!("Could not put them back: {err}"),
            });
        }
        said.join("\n")
    })
    .await)
}

/// What a turn needs, gathered before it starts.
struct Ask {
    services: Arc<Services>,
    settings: Settings,
    text: String,
    files: Vec<(Disk, PathBuf)>,
    draft: Automation,
    talk: Session,
}

/// One turn: the assistant works, and what it does goes to `out` as it
/// comes. Gives the talk after it, and why it stopped early.
async fn converse(chat: &str, ask: Ask, out: &Out) -> Result<(Session, Option<String>), String> {
    let Ask { services, settings, text, files, draft, mut talk } = ask;
    let (events, mut arrived) = mpsc::unbounded::<ChatEvent>();
    let (guard_asks, mut guard_arrived) = mpsc::unbounded::<GuardAsk>();
    let work = async move {
        let saved = services.hosts.list().await.map_err(|err| format!("Could not read the saved servers: {err}"))?;
        let snippets = services.snippets.list().await.map_err(|err| format!("Could not read the saved scripts: {err}"))?;
        let facts = Facts {
            hosts: saved.iter().filter(|host| host.protocol == "ssh").map(|host| (host.label.clone(), host.tags.clone())).collect(),
            snippets: snippets.into_iter().map(|snippet| (snippet.label, snippet.script)).collect(),
            decide: ai::allowed(&settings, Feature::Decide),
            write: ai::allowed(&settings, Feature::Write),
            agent: ai::allowed(&settings, Feature::Agent),
            screen: ai::allowed(&settings, Feature::Computer),
            vault: vault::load(&services).await.map(|values| values.into_keys().collect()).unwrap_or_default(),
            computer: this_computer(),
        };
        let hosts: Vec<HostRef> = saved.into_iter().map(|host| HostRef { id: host.id.to_string(), name: host.label, address: host.address, tags: host.tags }).collect();
        let clients = Clients::load(&services, &settings, Feature::Builder).await;
        let llm = Arc::new(clients.llm.ok_or("No LLM is set up. Add one in Settings \u{2192} AI.")?);
        let cleaner = Arc::new(clients.cleaner);
        let mut said = cleaner.clean(&text);
        for (disk, path) in files {
            let name = file_name(&path);
            match disk.run(move |disk| disk.read(&path, FILE_LIMIT)).await {
                Ok(bytes) => said.push_str(&format!("\n\nAttached file {name}:\n```\n{}\n```", cleaner.clean(&String::from_utf8_lossy(&bytes)))),
                Err(err) => said.push_str(&format!("\n\n(The attached file {name} could not be read: {err})")),
            }
        }
        let data_dir = services.data_dir.clone();
        let skills = skills::all(&data_dir);
        if talk.messages.is_empty() {
            let remembered = memory::newest(&data_dir);
            let guard: Vec<String> = settings.guard_rules.iter().map(|rule| rule.text.clone()).collect();
            talk.messages.push(Message::system(cleaner.clean(&assistant::rules(&facts, &skills, &remembered, &guard, &draft))));
        }
        talk.messages.push(Message::user(said));
        let link = Arc::new(Link { events: events.clone(), llm, cleaner, data_dir, skills: Mutex::new(skills), facts, draft: Mutex::new(draft) });
        let tools = AppTools {
            services: services.clone(),
            who: "The assistant".into(),
            asks: Some(guard_asks),
            notes: None,
            banner: None,
            screen: Default::default(),
            ai_calls: Default::default(),
            secrets: Default::default(),
            chat: Some(link),
            cleared: Default::default(),
            automation: None,
            mcp: Default::default(),
        };
        let job = Job {
            hosts,
            local: true,
            local_first: true,
            ask_first: true,
            max_steps: MAX_STEPS,
            max_tokens: 4_000_000,
            timeout: TURN_TIME,
            // This computer's bin is in Somme's own folder.
            // Whole, as commands run in the home folder.
            fence: Some(Fence { bin_root: Some(std::path::absolute(services.data_dir.join("bin")).map_err(|err| err.to_string())?.display().to_string()), ..Fence::keep("chat", true) }),
            effort: Some(Effort::Low),
            ..Job::default()
        };
        let note = |event: Event| {
            let _ = events.unbounded_send(ChatEvent::Agent(event));
        };
        let finished = agent::resume(&job, &mut talk, &tools, &note).await;
        let answer = finished.result["answer"].as_str().unwrap_or_default().trim().to_owned();
        Ok::<_, String>((talk, answer, finished.error))
    };
    tokio::pin!(work);
    // What it said last, to not say its answer twice.
    let mut last_said = None;
    let (talk, answer, error) = loop {
        tokio::select! {
            Some(event) = arrived.next() => show(chat, event, out, &mut last_said),
            Some(ask) = guard_arrived.next() => {
                let id = wait(chat, Wait::Guard(ask.answer));
                out.add(ChatEventDto::Guard { id, host: ask.host, script: ask.script, reason: ask.reason });
            }
            done = &mut work => break done?,
        }
    };
    // What came just before the end.
    while let Ok(event) = arrived.try_recv() {
        show(chat, event, out, &mut last_said);
    }
    if !answer.is_empty() && last_said.as_deref() != Some(answer.as_str()) {
        out.add(ChatEventDto::Said(answer));
    }
    let error = error.map(|error| {
        if no_tool_support(&error) { "This model can't use tools, which the assistant needs. Pick another in Settings \u{2192} AI.".to_owned() } else { error }
    });
    Ok((talk, error))
}

/// Passes one thing the assistant did on to the app.
fn show(chat: &str, event: ChatEvent, out: &Out, last_said: &mut Option<String>) {
    out.add(match event {
        ChatEvent::Words(words) => ChatEventDto::Words(words),
        ChatEvent::Calling(name) => ChatEventDto::Calling(name),
        ChatEvent::Agent(event) => match event {
            Event::Said(text) => {
                *last_said = Some(text.trim().to_owned());
                ChatEventDto::Said(text)
            }
            Event::Doing { id, name, line } => ChatEventDto::Doing { id, name, line },
            Event::Done { id, result } => ChatEventDto::Done { id, result },
            Event::Todos(todos) => ChatEventDto::Todos(
                todos
                    .into_iter()
                    .map(|todo| ChatTodoDto {
                        task: todo.task,
                        state: match todo.state {
                            TodoState::Open => "open",
                            TodoState::Doing => "doing",
                            TodoState::Done => "done",
                            TodoState::Dropped => "dropped",
                        }
                        .into(),
                    })
                    .collect(),
            ),
            Event::Kept { host, root, name } => ChatEventDto::Kept(ChatKeptDto { host, root, name }),
        },
        ChatEvent::Approve { approval, answer } => {
            let id = wait(chat, Wait::Approve(answer));
            ChatEventDto::Approve { id, title: approval.title, place: approval.place, detail: approval.detail, why: approval.why, for_good: approval.for_good }
        }
        ChatEvent::Question { question, details, choices, answer } => {
            let id = wait(chat, Wait::Question(answer));
            ChatEventDto::Question { id, question, details, choices }
        }
        ChatEvent::Draft { automation, change, reshaped } => {
            let mut automation = *automation;
            if reshaped {
                layout::tidy(&mut automation);
            }
            match serde_json::to_string(&automation) {
                Ok(document) => ChatEventDto::Draft { document, change, reshaped },
                Err(_) => return,
            }
        }
    });
}

fn file_name(path: &Path) -> String {
    path.file_name().map_or_else(|| path.display().to_string(), |name| name.to_string_lossy().into_owned())
}

/// Whether an LLM's refusal says it can't call tools.
fn no_tool_support(err: &str) -> bool {
    let err = err.to_lowercase();
    (err.contains("tool") || err.contains("function")) && ["400", "404", "422", "500", "501", "not support"].iter().any(|sign| err.contains(sign))
}

/// This computer, for the assistant: its system, shell and home folder.
fn this_computer() -> String {
    let home = std::env::var("HOME").unwrap_or_default();
    format!("{} ({}), commands run in /bin/sh, home {home}", std::env::consts::OS, std::env::consts::ARCH)
}
