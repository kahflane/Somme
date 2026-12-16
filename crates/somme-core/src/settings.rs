use std::path::{Path, PathBuf};

use parking_lot::RwLock;
use serde::{Deserialize, Serialize};
use somme_ai::guard::{Rule, Strictness};

const FILE_NAME: &str = "desktop-settings.json";

/// Themes Somme no longer has, and the ones that took their place.
const RETIRED_THEMES: &[(&str, &str)] = &[("Termius", "Somme Dark")];

#[derive(Clone, Copy, Debug, PartialEq, Eq, Serialize, Deserialize, Default)]
#[serde(rename_all = "camelCase")]
pub enum CursorShapeSetting {
    #[default]
    Block,
    Bar,
    Underline,
}

#[derive(Clone, Copy, Debug, PartialEq, Eq, Serialize, Deserialize, Default)]
#[serde(rename_all = "camelCase")]
pub enum Appearance {
    #[default]
    Dark,
    Light,
    System,
}

#[derive(Clone, Copy, Debug, PartialEq, Eq, Serialize, Deserialize, Default)]
#[serde(rename_all = "camelCase")]
pub enum BellSetting {
    #[default]
    Visual,
    Sound,
    Off,
}

/// How much the app moves when screens and panels change.
#[derive(Clone, Copy, Debug, PartialEq, Eq, Serialize, Deserialize, Default)]
#[serde(rename_all = "camelCase")]
pub enum MotionSetting {
    /// Springs, slides and fades, as on a Mac.
    #[default]
    Full,
    /// The same moves in half the time.
    Quick,
    /// Quick fades only: nothing slides or grows.
    Fades,
    /// Changes land at once.
    Off,
}

/// The id of the provider made from settings saved before there could be
/// more than one. Its key keeps its old place.
pub const FIRST_PROVIDER: &str = "llm";

/// One LLM service the user set up. Its key is sealed apart, by its id.
#[derive(Clone, Debug, Default, PartialEq, Serialize, Deserialize)]
#[serde(default, rename_all = "camelCase")]
pub struct LlmProvider {
    /// Stays when it is renamed, and names its key.
    pub id: String,
    /// What the user calls it, like "OpenAI" or "Ollama at work".
    pub name: String,
    /// An OpenAI-compatible server, up to the version, like `https://api.openai.com/v1`.
    pub base_url: String,
    /// The model it uses unless another is picked.
    pub model: String,
    /// The models it listed the last time it was asked, to pick from.
    pub models: Vec<String>,
}

impl LlmProvider {
    /// A new provider with an id no other has.
    pub fn new(taken: &[LlmProvider]) -> Self {
        let at = std::time::SystemTime::now().duration_since(std::time::UNIX_EPOCH).map_or(0, |since| since.as_millis());
        let mut id = format!("p{at}");
        while taken.iter().any(|provider| provider.id == id) {
            id.push('x');
        }
        Self { id, ..Self::default() }
    }

    /// Its name, or where it is when it has none.
    pub fn label(&self) -> String {
        if !self.name.trim().is_empty() {
            return self.name.trim().to_owned();
        }
        if let Some(preset) = somme_ai::llm::preset_for(&self.base_url) {
            return preset.name.to_owned();
        }
        let host = self.base_url.split_once("://").map_or(self.base_url.as_str(), |(_, rest)| rest).split('/').next().unwrap_or_default();
        if host.is_empty() { "New provider".to_owned() } else { host.to_owned() }
    }

    /// Its own model first, then the others it listed.
    pub fn all_models(&self) -> Vec<String> {
        let mut models: Vec<String> = Vec::new();
        for model in std::iter::once(&self.model).chain(&self.models).map(|model| model.trim()) {
            if !model.is_empty() && !models.iter().any(|known| known == model) {
                models.push(model.to_owned());
            }
        }
        models
    }
}

/// The master switch, one switch per feature, and the providers. API keys
/// are not here: they are sealed with the vault (see `ai`).
#[derive(Clone, Debug, PartialEq, Serialize, Deserialize)]
#[serde(default, rename_all = "camelCase")]
pub struct AiSettings {
    /// Off: no AI feature runs and nothing is sent to any AI service.
    pub on: bool,
    /// Jev or the LLM checks agents' and automations' actions against the
    /// guard rules. The quick local check runs either way.
    pub guard: bool,
    /// Decide steps in automations.
    pub decide: bool,
    /// Write steps in automations.
    pub write: bool,
    /// Building automations by chatting.
    pub builder: bool,
    /// The builder may run commands that only look, on this computer and
    /// saved servers, to see what is really there. What they show goes to
    /// the LLM, with secrets taken out.
    pub builder_looks: bool,
    /// Agent steps that run commands on their own.
    pub agent: bool,
    /// Agent steps may control this computer. Off until turned on by itself.
    pub computer: bool,
    /// The LLM services set up, each with its own key.
    pub providers: Vec<LlmProvider>,
    /// The provider everything uses unless a use picks another, by id.
    /// Empty or gone: the first.
    pub main_provider: String,
    /// The one LLM saved before there could be more: read once, into `providers`.
    #[serde(skip_serializing)]
    llm_base_url: String,
    #[serde(skip_serializing)]
    llm_model: String,
    pub jev_model: String,
    /// A provider and model for one use each: the chat, Decide, Write and
    /// Agent steps. An empty provider is the main one; an empty model is
    /// the provider's own.
    pub builder_provider: String,
    pub builder_model: String,
    pub decide_provider: String,
    pub decide_model: String,
    pub write_provider: String,
    pub write_model: String,
    pub agent_provider: String,
    pub agent_model: String,
    /// AI calls one automation run may make.
    pub run_ai_calls: u32,
    /// The web search service agents use, by its id, like `brave`. Empty: none.
    pub search: String,
    /// The SearXNG server's address, when that is the service.
    pub search_address: String,
}

/// AI calls a run may make, unless the user picks another number. Agents
/// that do whole jobs need many.
const RUN_AI_CALLS: u32 = 200;
/// What it was before, kept by settings saved then.
const OLD_RUN_AI_CALLS: u32 = 80;

impl AiSettings {
    pub fn provider(&self, id: &str) -> Option<&LlmProvider> {
        self.providers.iter().find(|provider| provider.id == id)
    }

    pub fn provider_mut(&mut self, id: &str) -> Option<&mut LlmProvider> {
        self.providers.iter_mut().find(|provider| provider.id == id)
    }

    /// The main provider: the one picked, else the first.
    pub fn main(&self) -> Option<&LlmProvider> {
        self.provider(&self.main_provider).or(self.providers.first())
    }

    /// Turns the one LLM saved before into the first provider.
    fn move_old_llm(&mut self) {
        let base_url = std::mem::take(&mut self.llm_base_url);
        let model = std::mem::take(&mut self.llm_model);
        if !self.providers.is_empty() || base_url.trim().is_empty() {
            return;
        }
        self.providers.push(LlmProvider { id: FIRST_PROVIDER.to_owned(), base_url, model, ..LlmProvider::default() });
        self.main_provider = FIRST_PROVIDER.to_owned();
    }
}

impl Default for AiSettings {
    fn default() -> Self {
        Self {
            on: false,
            guard: true,
            decide: true,
            write: true,
            builder: true,
            builder_looks: true,
            agent: true,
            computer: false,
            providers: Vec::new(),
            main_provider: String::new(),
            llm_base_url: String::new(),
            llm_model: String::new(),
            jev_model: somme_ai::jev::DEFAULT_MODEL.to_owned(),
            builder_provider: String::new(),
            builder_model: String::new(),
            decide_provider: String::new(),
            decide_model: String::new(),
            write_provider: String::new(),
            write_model: String::new(),
            agent_provider: String::new(),
            agent_model: String::new(),
            run_ai_calls: RUN_AI_CALLS,
            search: String::new(),
            search_address: String::new(),
        }
    }
}

#[derive(Clone, Debug, PartialEq, Serialize, Deserialize)]
#[serde(default, rename_all = "camelCase")]
pub struct Settings {
    pub appearance: Appearance,
    /// App theme used in dark mode, by name.
    pub dark_theme: String,
    /// App theme used in light mode, by name.
    pub light_theme: String,
    /// Shows the snippets and themes panel next to terminals.
    pub side_panel: bool,
    /// Shows the small map of the whole board in a board's corner.
    pub board_map: bool,
    /// Terminals use the app theme's own colors. When off, `terminal_theme` is used.
    pub terminal_matches_theme: bool,
    pub font_family: String,
    /// The terminal font is used for the whole app, not only terminals.
    pub font_everywhere: bool,
    /// Terminal text size.
    pub font_size: f32,
    /// Base text size for the rest of the app. Menus, lists and forms scale with it.
    pub ui_font_size: f32,
    /// How much the app moves.
    pub motion: MotionSetting,
    /// Names the user gave groups in the tab list, by the group's key
    /// (`dir <path>`, `host <id>`, ...). A group not here shows its folder,
    /// server or computer.
    pub group_names: std::collections::BTreeMap<String, String>,
    pub line_height: f32,
    pub terminal_theme: String,
    pub cursor_shape: CursorShapeSetting,
    pub cursor_blink: bool,
    pub scrollback_lines: usize,
    /// Local terminals show each command as a block, with a text editor for typing commands.
    pub command_blocks: bool,
    pub copy_on_select: bool,
    pub paste_on_right_click: bool,
    /// Lets a server set the clipboard (OSC 52), as tmux and vim do over SSH.
    pub remote_clipboard_write: bool,
    pub option_as_meta: bool,
    pub bell: BellSetting,
    pub log_sessions: bool,
    pub confirm_close_tab: bool,
    pub keep_history: bool,
    pub auto_lock_minutes: u32,
    /// Folders where the file editor may start language servers. Servers can run
    /// code from the project, like build scripts, so each folder is trusted by hand.
    pub trusted_folders: Vec<String>,
    /// Opens the editor files left open last time, scratch files too.
    pub reopen_files: bool,
    /// A double click on a file in Files opens it in the editor. Off, it is
    /// copied to the other side, as FileZilla does.
    pub edit_on_double_click: bool,
    /// The columns Files shows for this computer, by name, like `size`.
    /// Unset, it shows the ones FileZilla shows.
    pub files_columns_local: Option<Vec<String>>,
    /// The columns Files shows for a host.
    pub files_columns_remote: Option<Vec<String>>,
    /// Files shows the folder tree above each list.
    pub files_tree: bool,
    /// Lists Somme in the system's "Open With" for text files and folders.
    /// Unset until the user is asked, which is only on Windows and Linux.
    pub open_with: Option<bool>,
    /// Shows who last changed the line the cursor is on, and when.
    pub line_blame: bool,
    /// Lets agents connect over MCP and run scripts on saved hosts.
    pub agent_access: bool,
    /// Keeps a background service taking agents while the app is closed.
    pub agent_service: bool,
    /// Keeps the background service running scheduled automations while the
    /// app is closed.
    pub automation_service: bool,
    /// The user was asked once whether to turn `automation_service` on.
    pub automation_service_asked: bool,
    /// Asks GitHub for a new version of Somme every few hours.
    pub check_updates: bool,
    /// The version put off with Later. Only a newer one shows again.
    pub update_later: Option<String>,
    /// Downloads a new version as soon as it is found, and puts it in place
    /// when Somme quits.
    pub auto_update: bool,
    /// The Whisper model voice typing uses.
    pub voice_model: crate::voice::VoiceModel,
    /// The language spoken, by Whisper's code, or "auto".
    pub voice_language: String,
    /// AI features. Nothing runs and nothing is sent until the user turns AI on.
    pub ai: AiSettings,
    /// What the guard stops or asks about before an agent's or automation's
    /// action runs, in the user's own words.
    pub guard_rules: Vec<Rule>,
    pub guard_strictness: Strictness,
}

impl Settings {
    /// Whether the background service should start at login.
    pub fn wants_service(&self) -> bool {
        self.agent_service || self.automation_service
    }

    /// Whether the background worker has something to do now.
    pub fn wants_worker(&self) -> bool {
        (self.agent_service && self.agent_access) || self.automation_service
    }
}

impl Default for Settings {
    fn default() -> Self {
        Self {
            appearance: Appearance::Dark,
            dark_theme: "Somme Dark".to_owned(),
            light_theme: "Somme Light".to_owned(),
            side_panel: false,
            board_map: true,
            terminal_matches_theme: true,
            font_family: crate::fonts::BUNDLED.to_owned(),
            font_everywhere: false,
            font_size: 12.,
            ui_font_size: 14.,
            motion: MotionSetting::Full,
            group_names: std::collections::BTreeMap::new(),
            line_height: 1.25,
            terminal_theme: "Somme Dark".to_owned(),
            cursor_shape: CursorShapeSetting::Block,
            cursor_blink: true,
            scrollback_lines: 10_000,
            command_blocks: true,
            copy_on_select: false,
            paste_on_right_click: false,
            remote_clipboard_write: false,
            option_as_meta: true,
            bell: BellSetting::Visual,
            log_sessions: false,
            confirm_close_tab: true,
            keep_history: true,
            auto_lock_minutes: 0,
            trusted_folders: Vec::new(),
            reopen_files: true,
            edit_on_double_click: false,
            files_columns_local: None,
            files_columns_remote: None,
            files_tree: true,
            open_with: None,
            line_blame: true,
            agent_access: false,
            agent_service: false,
            automation_service: false,
            automation_service_asked: false,
            check_updates: true,
            update_later: None,
            auto_update: true,
            voice_model: crate::voice::VoiceModel::default(),
            voice_language: "auto".to_owned(),
            ai: AiSettings::default(),
            guard_rules: somme_ai::guard::default_rules(),
            guard_strictness: Strictness::default(),
        }
    }
}

impl Settings {
    pub fn load(dir: &Path) -> Self {
        let mut settings: Self = std::fs::read_to_string(dir.join(FILE_NAME))
            .ok()
            .and_then(|raw| serde_json::from_str(&raw).ok())
            .unwrap_or_default();
        settings.replace_retired_themes();
        if settings.ai.run_ai_calls == OLD_RUN_AI_CALLS {
            settings.ai.run_ai_calls = RUN_AI_CALLS;
        }
        settings.ai.move_old_llm();
        settings
    }

    /// Swaps a chosen theme Somme no longer has for the one that took its place.
    pub fn replace_retired_themes(&mut self) {
        for name in [&mut self.dark_theme, &mut self.light_theme, &mut self.terminal_theme] {
            if let Some((_, now)) = RETIRED_THEMES.iter().find(|(old, _)| *old == name.as_str()) {
                *name = (*now).to_owned();
            }
        }
    }

    /// Writes the settings to the folder `dir`.
    pub fn save(&self, dir: &Path) {
        match serde_json::to_string_pretty(self) {
            Ok(raw) => {
                if let Err(err) = std::fs::write(dir.join(FILE_NAME), raw) {
                    tracing::warn!(%err, "could not save settings");
                }
            }
            Err(err) => tracing::warn!(%err, "could not encode settings"),
        }
    }
}

/// The settings in use, shared by every part of the app. A change is saved
/// to the settings file right away.
pub struct SettingsStore {
    dir: PathBuf,
    value: RwLock<Settings>,
}

impl SettingsStore {
    pub fn load(dir: &Path) -> Self {
        Self { dir: dir.to_owned(), value: RwLock::new(Settings::load(dir)) }
    }

    /// A copy of the settings as they are now.
    pub fn get(&self) -> Settings {
        self.value.read().clone()
    }

    /// Reads one thing without copying the rest.
    pub fn read<T>(&self, read: impl FnOnce(&Settings) -> T) -> T {
        read(&self.value.read())
    }

    /// Changes settings and saves them.
    pub fn update(&self, change: impl FnOnce(&mut Settings)) -> Settings {
        let mut value = self.value.write();
        change(&mut value);
        value.save(&self.dir);
        value.clone()
    }

    /// Puts whole new settings in place and saves them.
    pub fn replace(&self, settings: Settings) {
        let mut value = self.value.write();
        *value = settings;
        value.save(&self.dir);
    }
}

#[cfg(test)]
mod tests {
    use super::*;

    #[test]
    fn a_retired_theme_becomes_the_one_in_its_place() {
        let mut settings = Settings {
            dark_theme: "Termius".to_owned(),
            terminal_theme: "Termius".to_owned(),
            ..Settings::default()
        };
        settings.replace_retired_themes();
        assert_eq!((settings.dark_theme.as_str(), settings.terminal_theme.as_str()), ("Somme Dark", "Somme Dark"));
        assert_eq!(settings.light_theme, Settings::default().light_theme);
    }

    #[test]
    fn the_one_llm_saved_before_becomes_the_first_provider() {
        let dir = tempfile::tempdir().unwrap();
        std::fs::write(dir.path().join(FILE_NAME), r#"{"ai": {"llmBaseUrl": "https://api.openai.com/v1", "llmModel": "gpt-4o", "writeModel": "gpt-4o-mini"}}"#).unwrap();
        let settings = Settings::load(dir.path());
        let main = settings.ai.main().unwrap();
        assert_eq!((main.id.as_str(), main.base_url.as_str(), main.model.as_str()), (FIRST_PROVIDER, "https://api.openai.com/v1", "gpt-4o"));
        assert_eq!(main.label(), "OpenAI");
        assert_eq!(settings.ai.write_model, "gpt-4o-mini");
        // Saved again, it is a provider only, and stays one.
        settings.save(dir.path());
        let raw = std::fs::read_to_string(dir.path().join(FILE_NAME)).unwrap();
        assert!(!raw.contains("llmBaseUrl"), "{raw}");
        assert_eq!(Settings::load(dir.path()).ai.providers, settings.ai.providers);
    }

    #[test]
    fn a_provider_lists_its_own_model_first_once() {
        let provider = LlmProvider { model: "b".into(), models: vec!["a".into(), "b".into(), " ".into()], ..LlmProvider::default() };
        assert_eq!(provider.all_models(), ["b", "a"]);
        let taken = [LlmProvider { id: "p1".into(), ..LlmProvider::default() }];
        assert_ne!(LlmProvider::new(&taken).id, "p1");
    }
}
