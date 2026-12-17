//! What the running app holds: the services, the settings, open terminals
//! and the questions the backend is waiting on.

use std::collections::HashMap;
use std::sync::atomic::{AtomicU64, Ordering};
use std::sync::{Arc, OnceLock};

use futures::channel::oneshot;
use parking_lot::Mutex;
use somme_application::ports::PromptAnswer;
use somme_core::host_os::HostSystems;
use somme_core::services::Services;
use somme_core::settings::SettingsStore;
use somme_core::terminal::session::Session;

use crate::api::app::{ApiError, AppEvent};
use crate::frb_generated::StreamSink;

/// Sends events to the app. Events raised before the app listens are kept
/// and sent once it does.
#[derive(Default)]
pub struct EventHub {
    sink: Mutex<Option<StreamSink<AppEvent>>>,
    waiting: Mutex<Vec<AppEvent>>,
}

impl EventHub {
    pub fn send(&self, event: AppEvent) {
        let sink = self.sink.lock();
        match sink.as_ref() {
            Some(sink) => {
                let _ = sink.add(event);
            }
            None => self.waiting.lock().push(event),
        }
    }

    pub fn attach(&self, sink: StreamSink<AppEvent>) {
        let mut slot = self.sink.lock();
        for event in self.waiting.lock().drain(..) {
            let _ = sink.add(event);
        }
        *slot = Some(sink);
    }
}

pub struct App {
    pub services: Arc<Services>,
    pub settings: Arc<SettingsStore>,
    /// Keeps the settings the same on every device of the account.
    pub settings_sync: somme_core::settings_sync::SettingsSync,
    /// Which system each host runs, for its logo.
    pub systems: HostSystems,
    pub prompts: Mutex<HashMap<u64, oneshot::Sender<PromptAnswer>>>,
    pub terminals: Mutex<HashMap<u64, Session>>,
    next_id: AtomicU64,
}

impl App {
    pub fn new(services: Arc<Services>, settings: Arc<SettingsStore>) -> Self {
        Self {
            systems: HostSystems::load(&services.data_dir),
            settings_sync: somme_core::settings_sync::SettingsSync::new(),
            services,
            settings,
            prompts: Mutex::new(HashMap::new()),
            terminals: Mutex::new(HashMap::new()),
            next_id: AtomicU64::new(1),
        }
    }

    pub fn next_id(&self) -> u64 {
        self.next_id.fetch_add(1, Ordering::Relaxed)
    }

    pub fn terminal(&self, id: u64) -> Option<Session> {
        self.terminals.lock().get(&id).cloned()
    }
}

static APP: OnceLock<App> = OnceLock::new();
static EVENTS: OnceLock<EventHub> = OnceLock::new();

pub fn events() -> &'static EventHub {
    EVENTS.get_or_init(EventHub::default)
}

pub fn set_app(app: App) -> bool {
    APP.set(app).is_ok()
}

pub fn started() -> bool {
    APP.get().is_some()
}

/// Set when the app runs on a throwaway data folder, for tests. Then
/// nothing of the user's own, like their shell history, is read.
pub static TEST_MODE: std::sync::atomic::AtomicBool = std::sync::atomic::AtomicBool::new(false);

pub fn test_mode() -> bool {
    TEST_MODE.load(Ordering::Relaxed)
}

pub fn app() -> Result<&'static App, ApiError> {
    APP.get().ok_or_else(|| ApiError::new("not_started", "Somme has not started yet."))
}
