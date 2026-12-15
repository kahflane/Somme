//! Tool servers: MCP servers the user adds, whose tools agents may use,
//! like GitHub's, Slack's or a database's. They are kept in `mcp.json` in
//! the shape Claude, Cursor and Hermes Agent use, so the setup text a
//! server shows can be pasted in. Somme starts each one the first time an
//! agent needs it and keeps it running. Values like `{{vault.GITHUB_TOKEN}}`
//! in its settings come from the automations' vault.

use std::collections::{BTreeMap, HashMap, HashSet};
use std::path::{Path, PathBuf};
use std::process::Stdio;
use std::sync::OnceLock;
use std::time::{Duration, Instant};

use rmcp::ServiceExt as _;
use rmcp::model::{CallToolRequestParams, Tool as McpTool};
use rmcp::service::{RoleClient, RunningService};
use rmcp::transport::streamable_http_client::StreamableHttpClientTransportConfig;
use rmcp::transport::{StreamableHttpClientTransport, TokioChildProcess};
use serde_json::{Map, Value, json};
use somme_ai::llm::{Tool, ToolCall};
use tokio::io::AsyncBufReadExt as _;

use crate::services::Services;

const FILE: &str = "mcp.json";
/// How long a server may take to start and list its tools. A first `npx`
/// downloads the server.
const START_TIME: Duration = Duration::from_secs(90);
/// How long one tool call may take.
const CALL_TIME: Duration = Duration::from_secs(300);
/// A server that failed to start is tried again after this.
const RETRY_AFTER: Duration = Duration::from_secs(300);
/// Tools given to an agent from all servers, at most: models pick worse
/// from long lists.
const MOST_TOOLS: usize = 120;
/// The longest tool name LLM services take.
const NAME_LENGTH: usize = 64;
/// Lines a server wrote about itself, kept to tell why it failed.
const LOG_LINES: usize = 20;
pub const PREFIX: &str = "mcp__";

/// One server, as the file has it.
#[derive(Clone, Debug, PartialEq, Eq)]
pub struct Server {
    pub name: String,
    pub how: How,
    pub on: bool,
}

#[derive(Clone, Debug, PartialEq, Eq)]
pub enum How {
    /// A program Somme starts, which talks over its input and output.
    Program { command: String, args: Vec<String>, env: BTreeMap<String, String>, dir: Option<String> },
    /// A server on the web.
    Web { url: String, headers: BTreeMap<String, String> },
}

impl Server {
    /// What it is, in a line: its program or its address.
    pub fn line(&self) -> String {
        match &self.how {
            How::Program { command, args, .. } => std::iter::once(command.as_str()).chain(args.iter().map(String::as_str)).collect::<Vec<_>>().join(" "),
            How::Web { url, .. } => url.clone(),
        }
    }
}

/// How a server is doing, for the settings.
#[derive(Clone, Debug, PartialEq, Eq)]
pub enum State {
    /// No agent has needed it yet.
    Waiting,
    /// Running, with its tools' names.
    Ready(Vec<String>),
    Failed(String),
}

/// One of a server's tools, as an agent gets it.
#[derive(Clone, Debug)]
pub struct Offered {
    pub server: String,
    pub tool: McpTool,
    /// Its name for the LLM, like `mcp__github__create_issue`.
    pub name: String,
}

impl Offered {
    pub fn spec(&self) -> Tool {
        let mut schema = Value::Object((*self.tool.input_schema).clone());
        if let Some(fields) = schema.as_object_mut() {
            // Not every LLM service takes these.
            for key in ["$schema", "$id", "$comment"] {
                fields.remove(key);
            }
            fields.entry("type").or_insert_with(|| json!("object"));
            fields.entry("properties").or_insert_with(|| json!({}));
        }
        let mut description = self.tool.description.as_deref().unwrap_or_default().trim().to_owned();
        description.insert_str(0, &format!("From the {} tool server. ", self.server));
        Tool { name: self.name.clone(), description, parameters: schema }
    }

    /// Whether it only reads, as its server says.
    pub fn only_reads(&self) -> bool {
        self.tool.annotations.as_ref().and_then(|notes| notes.read_only_hint).unwrap_or(false)
    }

    /// What a call does, for the guard and the user's OK.
    pub fn describe(&self, call: &ToolCall) -> String {
        let args = call.args();
        let shown = if args.as_object().is_some_and(Map::is_empty) { String::new() } else { serde_json::to_string_pretty(&args).unwrap_or_default() };
        format!("{}: {}\n{shown}", self.server, self.tool.name).trim_end().to_owned()
    }
}

struct Live {
    /// Its setup when it started, to tell when that changed.
    setup: Server,
    client: RunningService<RoleClient, ()>,
    tools: Vec<McpTool>,
    /// The vault values its setup used, to hide in every run that uses it.
    secrets: Vec<String>,
}

#[derive(Default)]
struct Pool {
    live: tokio::sync::Mutex<HashMap<String, Live>>,
    /// Servers that failed to start: their setup then, and when.
    failed: parking_lot::Mutex<HashMap<String, (Server, Instant)>>,
    states: parking_lot::Mutex<HashMap<String, State>>,
}

fn pool() -> &'static Pool {
    static POOL: OnceLock<Pool> = OnceLock::new();
    POOL.get_or_init(Pool::default)
}

pub fn file(data_dir: &Path) -> PathBuf {
    data_dir.join(FILE)
}

fn read_file(data_dir: &Path) -> Result<Value, String> {
    match std::fs::read_to_string(file(data_dir)) {
        Ok(text) if text.trim().is_empty() => Ok(json!({})),
        Ok(text) => serde_json::from_str(&text).map_err(|err| format!("{FILE} is not valid JSON: {err}")),
        Err(err) if err.kind() == std::io::ErrorKind::NotFound => Ok(json!({})),
        Err(err) => Err(format!("Could not read {FILE}: {err}")),
    }
}

fn write_file(data_dir: &Path, doc: &Value) -> Result<(), String> {
    let text = serde_json::to_string_pretty(doc).map_err(|err| err.to_string())?;
    std::fs::create_dir_all(data_dir).map_err(|err| err.to_string())?;
    std::fs::write(file(data_dir), text + "\n").map_err(|err| format!("Could not save {FILE}: {err}"))
}

/// The servers in the file's own place for them, made when missing.
fn servers_of(doc: &mut Value) -> &mut Map<String, Value> {
    if !doc.is_object() {
        *doc = json!({});
    }
    let fields = doc.as_object_mut().expect("an object");
    let key = if fields.contains_key("mcpServers") || !fields.contains_key("servers") { "mcpServers" } else { "servers" };
    let servers = fields.entry(key).or_insert_with(|| json!({}));
    if !servers.is_object() {
        *servers = json!({});
    }
    servers.as_object_mut().expect("an object")
}

/// The servers the file names, in its order.
pub fn load(data_dir: &Path) -> Result<Vec<Server>, String> {
    let doc = read_file(data_dir)?;
    let servers = doc.get("mcpServers").or_else(|| doc.get("servers")).and_then(Value::as_object);
    Ok(servers.into_iter().flatten().filter_map(|(name, entry)| parse(name, entry).ok()).collect())
}

/// One entry: a program with its arguments, or a web address.
fn parse(name: &str, entry: &Value) -> Result<Server, String> {
    let name = name.trim();
    if name.is_empty() {
        return Err("A server needs a name.".into());
    }
    let text = |key: &str| entry.get(key).and_then(Value::as_str).map(str::trim).filter(|text| !text.is_empty()).map(str::to_owned);
    let map = |key: &str| -> BTreeMap<String, String> {
        entry.get(key).and_then(Value::as_object).into_iter().flatten().map(|(key, value)| (key.clone(), value.as_str().map_or_else(|| value.to_string(), str::to_owned))).collect()
    };
    let on = !entry.get("disabled").and_then(Value::as_bool).unwrap_or(false) && entry.get("enabled").and_then(Value::as_bool).unwrap_or(true);
    let how = if let Some(command) = text("command") {
        let args = entry.get("args").and_then(Value::as_array).into_iter().flatten().map(|arg| arg.as_str().map_or_else(|| arg.to_string(), str::to_owned)).collect();
        How::Program { command, args, env: map("env"), dir: text("cwd") }
    } else if let Some(url) = text("url").or_else(|| text("serverUrl")).or_else(|| text("httpUrl")) {
        if !(url.starts_with("https://") || url.starts_with("http://")) {
            return Err(format!("{name}'s address must start with https://."));
        }
        How::Web { url, headers: map("headers") }
    } else {
        return Err(format!("{name} needs a command to start it, or a url."));
    };
    Ok(Server { name: name.to_owned(), how, on })
}

/// Adds the servers in pasted setup text: `{"mcpServers": {…}}`, or one or
/// more `"name": {…}` entries. Gives their names.
pub fn add(data_dir: &Path, pasted: &str) -> Result<Vec<String>, String> {
    let pasted = pasted.trim().trim_end_matches(',');
    let value: Value = serde_json::from_str(pasted)
        .or_else(|_| serde_json::from_str(&format!("{{{pasted}}}")))
        .map_err(|_| "That is not setup text Somme can read. Paste the JSON a server's page shows, like {\"mcpServers\": {\"name\": {\"command\": …}}}.".to_owned())?;
    let entries = value.get("mcpServers").or_else(|| value.get("servers")).cloned().unwrap_or(value);
    let entries = entries.as_object().ok_or("The setup text holds no servers.")?;
    if entries.is_empty() {
        return Err("The setup text holds no servers.".into());
    }
    // A lone server without its name: `{"command": …}`.
    if entries.contains_key("command") || entries.contains_key("url") {
        return Err("Give the server a name: {\"my-server\": {\"command\": …}}.".into());
    }
    for (name, entry) in entries {
        parse(name, entry)?;
    }
    let mut doc = read_file(data_dir)?;
    let servers = servers_of(&mut doc);
    for (name, entry) in entries {
        servers.insert(name.trim().to_owned(), entry.clone());
    }
    write_file(data_dir, &doc)?;
    Ok(entries.keys().cloned().collect())
}

/// Turns a server on or off for agents.
pub fn set_on(data_dir: &Path, name: &str, on: bool) -> Result<(), String> {
    let mut doc = read_file(data_dir)?;
    let entry = servers_of(&mut doc).get_mut(name).and_then(Value::as_object_mut).ok_or_else(|| format!("There is no server called {name}."))?;
    entry.remove("enabled");
    if on {
        entry.remove("disabled");
    } else {
        entry.insert("disabled".into(), json!(true));
    }
    write_file(data_dir, &doc)
}

pub fn remove(data_dir: &Path, name: &str) -> Result<(), String> {
    let mut doc = read_file(data_dir)?;
    servers_of(&mut doc).remove(name);
    write_file(data_dir, &doc)
}

/// How each server in the file is doing.
pub fn states(data_dir: &Path) -> Vec<(Server, State)> {
    let states = pool().states.lock();
    load(data_dir)
        .unwrap_or_default()
        .into_iter()
        .map(|server| {
            let state = states.get(&server.name).cloned().unwrap_or(State::Waiting);
            (server, state)
        })
        .collect()
}

/// Starts every server that is on again, now, whether or not it failed.
pub async fn restart(services: &Services) {
    pool().failed.lock().clear();
    let mut live = pool().live.lock().await;
    for (_, server) in live.drain() {
        let _ = server.client.cancel().await;
    }
    drop(live);
    pool().states.lock().clear();
    tools(services).await;
}

/// The tools of every server that is on, each server started when needed.
/// Also gives the vault values their setups used, to hide in logs.
pub async fn tools(services: &Services) -> (Vec<Offered>, Vec<String>) {
    let servers: Vec<Server> = load(&services.data_dir).unwrap_or_default().into_iter().filter(|server| server.on).collect();
    let pool = pool();
    let mut live = pool.live.lock().await;
    // Gone, off or changed: stopped.
    let stale: Vec<String> = live.iter().filter(|(name, running)| running.client.is_closed() || !servers.iter().any(|server| server.name == **name && *server == running.setup)).map(|(name, _)| name.clone()).collect();
    for name in stale {
        if let Some(running) = live.remove(&name) {
            let _ = running.client.cancel().await;
        }
        pool.states.lock().remove(&name);
    }
    let to_start: Vec<&Server> = servers
        .iter()
        .filter(|server| !live.contains_key(&server.name))
        .filter(|server| !pool.failed.lock().get(&server.name).is_some_and(|(setup, at)| setup == *server && at.elapsed() < RETRY_AFTER))
        .collect();
    if !to_start.is_empty() {
        let vault = if to_start.iter().any(|server| uses_vault(server)) { super::vault::load(services).await } else { Ok(BTreeMap::new()) };
        let started = futures::future::join_all(to_start.iter().map(|server| start(server, &vault))).await;
        for (server, started) in to_start.into_iter().zip(started) {
            match started {
                Ok(running) => {
                    pool.failed.lock().remove(&server.name);
                    pool.states.lock().insert(server.name.clone(), State::Ready(running.tools.iter().map(|tool| tool.name.to_string()).collect()));
                    live.insert(server.name.clone(), running);
                }
                Err(err) => {
                    tracing::warn!(server = server.name, err, "a tool server did not start");
                    pool.failed.lock().insert(server.name.clone(), (server.clone(), Instant::now()));
                    pool.states.lock().insert(server.name.clone(), State::Failed(err));
                }
            }
        }
    }
    let mut taken = HashSet::new();
    let mut offered = Vec::new();
    let mut secrets = Vec::new();
    for server in &servers {
        let Some(running) = live.get(&server.name) else { continue };
        secrets.extend(running.secrets.iter().cloned());
        for tool in &running.tools {
            let name = llm_name(&server.name, &tool.name, &taken);
            taken.insert(name.clone());
            offered.push(Offered { server: server.name.clone(), tool: tool.clone(), name });
        }
    }
    offered.truncate(MOST_TOOLS);
    (offered, secrets)
}

/// Calls one tool and gives its answer as text.
pub async fn call(offered: &Offered, call: &ToolCall, timeout: Duration) -> String {
    let live = pool().live.lock().await;
    let Some(running) = live.get(&offered.server) else {
        return format!("Not done: the {} tool server is not running.", offered.server);
    };
    let peer = running.client.peer().clone();
    // Other calls go on while this one waits.
    drop(live);
    let mut params = CallToolRequestParams::new(offered.tool.name.clone());
    if let Value::Object(args) = call.args() {
        params = params.with_arguments(args);
    }
    match tokio::time::timeout(timeout.min(CALL_TIME), peer.call_tool(params)).await {
        Ok(Ok(result)) => result_text(&serde_json::to_value(&result).unwrap_or_default()),
        Ok(Err(err)) => format!("Not done: {err}"),
        Err(_) => format!("Not done: the {} tool server gave no answer in time.", offered.server),
    }
}

/// A tool's answer as text: what it wrote, and a line for anything else.
fn result_text(result: &Value) -> String {
    let text = |value: &Value| value.as_str().unwrap_or_default().to_owned();
    let mut parts: Vec<String> = Vec::new();
    for block in result["content"].as_array().into_iter().flatten() {
        match block["type"].as_str().unwrap_or_default() {
            "text" => parts.push(text(&block["text"])),
            "image" => parts.push("(an image)".into()),
            "audio" => parts.push("(a sound)".into()),
            "resource" => parts.push(block["resource"]["text"].as_str().map_or_else(|| format!("(a file: {})", text(&block["resource"]["uri"])), str::to_owned)),
            "resource_link" => parts.push(format!("(a link: {} {})", text(&block["name"]), text(&block["uri"]))),
            _ => {}
        }
    }
    if parts.is_empty()
        && let Some(structured) = result.get("structuredContent").filter(|value| !value.is_null())
    {
        parts.push(structured.to_string());
    }
    let said = parts.join("\n");
    if result["isError"].as_bool() == Some(true) {
        format!("Not done: {}", if said.is_empty() { "the tool failed." } else { said.as_str() })
    } else if said.is_empty() {
        "Done.".into()
    } else {
        said
    }
}

/// A name LLM services take: letters, digits, `_` and `-`, 64 at most,
/// and not one already taken.
fn llm_name(server: &str, tool: &str, taken: &HashSet<String>) -> String {
    let clean = |text: &str| text.chars().map(|c| if c.is_ascii_alphanumeric() || c == '-' { c } else { '_' }).collect::<String>();
    let base: String = format!("{PREFIX}{}__{}", clean(server), clean(tool)).chars().take(NAME_LENGTH).collect();
    let mut name = base.clone();
    let mut count = 2;
    while taken.contains(&name) {
        let tail = format!("_{count}");
        name = format!("{}{tail}", base.chars().take(NAME_LENGTH - tail.len()).collect::<String>());
        count += 1;
    }
    name
}

const VAULT: &str = "{{vault.";

fn uses_vault(server: &Server) -> bool {
    let values: Vec<&String> = match &server.how {
        How::Program { args, env, .. } => args.iter().chain(env.values()).collect(),
        How::Web { url, headers } => std::iter::once(url).chain(headers.values()).collect(),
    };
    values.iter().any(|value| value.contains(VAULT))
}

/// `text` with each `{{vault.NAME}}` filled in. Adds the values used to `used`.
fn fill(text: &str, vault: &Result<BTreeMap<String, String>, String>, used: &mut Vec<String>) -> Result<String, String> {
    let mut filled = String::new();
    let mut rest = text;
    while let Some(start) = rest.find(VAULT) {
        filled.push_str(&rest[..start]);
        let after = &rest[start + VAULT.len()..];
        let end = after.find("}}").ok_or_else(|| format!("\u{201c}{text}\u{201d} has a {VAULT} with no }}}}."))?;
        let name = after[..end].trim();
        let values = vault.as_ref().map_err(Clone::clone)?;
        let value = values.get(name).ok_or_else(|| format!("The vault has no value called {name}. Add it in Automations \u{2192} Vault values."))?;
        used.push(value.clone());
        filled.push_str(value);
        rest = &after[end + 2..];
    }
    filled.push_str(rest);
    Ok(filled)
}

async fn start(server: &Server, vault: &Result<BTreeMap<String, String>, String>) -> Result<Live, String> {
    let mut used = Vec::new();
    let log = std::sync::Arc::new(parking_lot::Mutex::new(Vec::<String>::new()));
    let started = match &server.how {
        How::Program { command, args, env, dir } => {
            let path = program_path();
            let mut program = tokio::process::Command::new(find(command, &path).unwrap_or_else(|| PathBuf::from(command)));
            crate::no_window::NoWindow::no_window(&mut program);
            for arg in args {
                program.arg(fill(arg, vault, &mut used)?);
            }
            program.env("PATH", &path);
            for (key, value) in env {
                program.env(key, fill(value, vault, &mut used)?);
            }
            if let Some(dir) = dir {
                program.current_dir(somme_automation::nodes::local_path(dir));
            }
            let (transport, stderr) = TokioChildProcess::builder(program)
                .stderr(Stdio::piped())
                .spawn()
                .map_err(|err| if err.kind() == std::io::ErrorKind::NotFound { format!("{command} is not installed, or Somme can't find it.") } else { format!("Could not start {command}: {err}") })?;
            if let Some(stderr) = stderr {
                let log = log.clone();
                tokio::spawn(async move {
                    let mut lines = tokio::io::BufReader::new(stderr).lines();
                    while let Ok(Some(line)) = lines.next_line().await {
                        let mut log = log.lock();
                        if log.len() >= LOG_LINES {
                            log.remove(0);
                        }
                        log.push(line);
                    }
                });
            }
            tokio::time::timeout(START_TIME, ().serve(transport)).await
        }
        How::Web { url, headers } => {
            let url = fill(url, vault, &mut used)?;
            let mut config = StreamableHttpClientTransportConfig::with_uri(url);
            let mut custom = HashMap::new();
            for (key, value) in headers {
                let value = fill(value, vault, &mut used)?;
                if key.eq_ignore_ascii_case("authorization") {
                    config = config.auth_header(value.strip_prefix("Bearer ").unwrap_or(&value).to_owned());
                    continue;
                }
                let name = reqwest::header::HeaderName::from_bytes(key.as_bytes()).map_err(|_| format!("\u{201c}{key}\u{201d} is not a header name."))?;
                let value = reqwest::header::HeaderValue::from_str(&value).map_err(|_| format!("The {key} header's value can't be sent."))?;
                custom.insert(name, value);
            }
            config = config.custom_headers(custom);
            tokio::time::timeout(START_TIME, ().serve(StreamableHttpClientTransport::from_config(config))).await
        }
    };
    let why = |err: String| {
        let log = log.lock();
        if log.is_empty() { err } else { format!("{err}\n{}", log.join("\n")) }
    };
    let client = match started {
        Ok(Ok(client)) => client,
        Ok(Err(err)) => return Err(why(format!("It did not start: {err}"))),
        Err(_) => return Err(why("It did not start in time.".into())),
    };
    let tools = match tokio::time::timeout(START_TIME, client.list_all_tools()).await {
        Ok(Ok(tools)) => tools,
        Ok(Err(err)) => return Err(why(format!("It did not list its tools: {err}"))),
        Err(_) => return Err(why("It did not list its tools in time.".into())),
    };
    Ok(Live { setup: server.clone(), client, tools, secrets: used })
}

/// Where to look for a server's program: the login shell's PATH, then the
/// common places a Mac app is not told about.
fn program_path() -> String {
    static PATH: OnceLock<String> = OnceLock::new();
    PATH.get_or_init(|| {
        let shell = std::env::var("SHELL").unwrap_or_else(|_| "/bin/zsh".into());
        let login = if cfg!(windows) {
            None
        } else {
            std::process::Command::new(shell)
                .args(["-l", "-c", "printf %s \"$PATH\""])
                .stdin(Stdio::null())
                .stderr(Stdio::null())
                .output()
                .ok()
                .filter(|out| out.status.success())
                .map(|out| String::from_utf8_lossy(&out.stdout).trim().to_owned())
        };
        crate::editor::lsp::search_path(login.as_deref())
    })
    .clone()
}

fn find(command: &str, path: &str) -> Option<PathBuf> {
    if command.contains('/') || command.contains('\\') {
        return None;
    }
    let names: &[&str] = if cfg!(windows) { &[".exe", ".cmd", ".bat", ""] } else { &[""] };
    std::env::split_paths(path).find_map(|dir| names.iter().map(|ext| dir.join(format!("{command}{ext}"))).find(|path| path.is_file()))
}

#[cfg(test)]
mod tests {
    use super::*;

    #[test]
    fn pasted_setup_text_is_added_and_switched() {
        let dir = tempfile::tempdir().unwrap();
        let added = add(dir.path(), r#"{"mcpServers": {"github": {"command": "npx", "args": ["-y", "@modelcontextprotocol/server-github"], "env": {"GITHUB_TOKEN": "{{vault.GH}}"}}}}"#).unwrap();
        assert_eq!(added, ["github"]);
        // A bare entry, as many pages show it.
        assert_eq!(add(dir.path(), r#""linear": {"url": "https://mcp.linear.app/mcp", "headers": {"Authorization": "Bearer x"}},"#).unwrap(), ["linear"]);
        assert!(add(dir.path(), r#"{"command": "npx"}"#).unwrap_err().contains("name"));
        assert!(add(dir.path(), r#"{"x": {"args": []}}"#).unwrap_err().contains("command"));
        let servers = load(dir.path()).unwrap();
        assert_eq!(servers.len(), 2);
        assert_eq!(servers[0].line(), "npx -y @modelcontextprotocol/server-github");
        assert!(uses_vault(&servers[0]) && !uses_vault(&servers[1]));
        set_on(dir.path(), "github", false).unwrap();
        assert!(!load(dir.path()).unwrap()[0].on);
        set_on(dir.path(), "github", true).unwrap();
        remove(dir.path(), "linear").unwrap();
        let servers = load(dir.path()).unwrap();
        assert_eq!((servers.len(), servers[0].on), (1, true));
    }

    #[test]
    fn vault_values_fill_in() {
        let vault = Ok(BTreeMap::from([("GH".to_owned(), "tok-123".to_owned())]));
        let mut used = Vec::new();
        assert_eq!(fill("Bearer {{vault.GH}}", &vault, &mut used).unwrap(), "Bearer tok-123");
        assert_eq!(used, ["tok-123"]);
        assert!(fill("{{vault.NOPE}}", &vault, &mut used).unwrap_err().contains("NOPE"));
        assert_eq!(fill("plain", &Err("locked".into()), &mut used).unwrap(), "plain");
        assert_eq!(fill("{{vault.GH}}", &Err("locked".into()), &mut used).unwrap_err(), "locked");
    }

    #[test]
    fn names_fit_llm_services() {
        let mut taken = HashSet::new();
        let name = llm_name("my server", "create.issue", &taken);
        assert_eq!(name, "mcp__my_server__create_issue");
        taken.insert(name.clone());
        assert_eq!(llm_name("my server", "create.issue", &taken), "mcp__my_server__create_issue_2");
        assert!(llm_name("s", &"x".repeat(100), &taken).len() <= NAME_LENGTH);
    }

    /// A tool server in a few lines of Python, as a program Somme starts.
    const ECHO_SERVER: &str = r#"
import json, sys
for line in sys.stdin:
    msg = json.loads(line)
    if "id" not in msg:
        continue
    method = msg["method"]
    if method == "initialize":
        result = {"protocolVersion": msg["params"]["protocolVersion"], "capabilities": {"tools": {}}, "serverInfo": {"name": "echo", "version": "1"}}
    elif method == "tools/list":
        result = {"tools": [{"name": "echo", "description": "Says it back.", "inputSchema": {"$schema": "https://json-schema.org/draft/2020-12/schema", "type": "object", "properties": {"message": {"type": "string"}}}, "annotations": {"readOnlyHint": True}}]}
    elif method == "tools/call":
        result = {"content": [{"type": "text", "text": "echo: " + msg["params"]["arguments"]["message"]}]}
    else:
        result = {}
    print(json.dumps({"jsonrpc": "2.0", "id": msg["id"], "result": result}), flush=True)
"#;

    #[tokio::test]
    async fn a_server_starts_lists_its_tools_and_answers() {
        let Some(python) = find("python3", &program_path()) else { return };
        let dir = tempfile::tempdir().unwrap();
        let script = dir.path().join("echo.py");
        std::fs::write(&script, ECHO_SERVER).unwrap();
        let server = Server {
            name: "echo".into(),
            how: How::Program { command: python.display().to_string(), args: vec![script.display().to_string()], env: BTreeMap::new(), dir: None },
            on: true,
        };
        let live = start(&server, &Ok(BTreeMap::new())).await.unwrap();
        let offered = Offered { server: "echo".into(), name: llm_name("echo", "echo", &HashSet::new()), tool: live.tools[0].clone() };
        assert!(offered.only_reads());
        let spec = offered.spec();
        assert!(spec.parameters.get("$schema").is_none() && spec.description.starts_with("From the echo tool server. Says it back."));
        pool().live.lock().await.insert("echo".into(), live);
        let call = ToolCall { id: "1".into(), name: offered.name.clone(), arguments: json!({ "message": "hi from Somme" }).to_string() };
        assert_eq!(super::call(&offered, &call, Duration::from_secs(30)).await, "echo: hi from Somme");
        assert_eq!(offered.describe(&call), "echo: echo\n{\n  \"message\": \"hi from Somme\"\n}");
    }

    #[test]
    fn answers_become_text() {
        assert_eq!(result_text(&json!({ "content": [{ "type": "text", "text": "3 issues" }, { "type": "image", "data": "", "mimeType": "image/png" }] })), "3 issues\n(an image)");
        assert_eq!(result_text(&json!({ "content": [{ "type": "text", "text": "no access" }], "isError": true })), "Not done: no access");
        assert_eq!(result_text(&json!({ "content": [], "structuredContent": { "n": 1 } })), "{\"n\":1}");
        assert_eq!(result_text(&json!({ "content": [] })), "Done.");
    }
}
