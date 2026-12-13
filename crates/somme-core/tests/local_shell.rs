//! A real shell on this computer, driven the way the app drives it.

use std::sync::Arc;
use std::sync::atomic::{AtomicUsize, Ordering};
use std::time::{Duration, Instant};

use futures::channel::mpsc;
use somme_core::runtime;
use somme_core::services::Services;
use somme_core::settings::{CursorShapeSetting, SettingsStore};
use somme_core::terminal::frame::{self, BlockPhase};
use somme_core::terminal::session::{GridSize, ScreenRef, Session, SessionEvent, SessionTarget, SessionWatcher};

#[derive(Default)]
struct Counter {
    changes: AtomicUsize,
}

impl SessionWatcher for Counter {
    fn changed(&self) {
        self.changes.fetch_add(1, Ordering::Relaxed);
    }

    fn event(&self, _event: SessionEvent) {}

    fn clipboard(&self, _text: String) {}
}

fn wait_for(what: &str, limit: Duration, mut ready: impl FnMut() -> bool) {
    let start = Instant::now();
    while !ready() {
        assert!(start.elapsed() < limit, "timed out waiting for {what}");
        std::thread::sleep(Duration::from_millis(40));
    }
}

#[test]
fn a_local_shell_runs_a_command_in_a_block() {
    runtime::init().unwrap();
    let dir = tempfile::tempdir().unwrap();
    let (events, _keep) = mpsc::unbounded();
    let services = Arc::new(runtime::block_on(Services::build_at(dir.path().to_owned(), true, events)).unwrap());
    let settings = Arc::new(SettingsStore::load(dir.path()));
    let watcher = Arc::new(Counter::default());
    let session = Session::open(SessionTarget::Local, Some(dir.path().to_owned()), services, settings, watcher.clone());
    session.with(|state| state.resize(GridSize { columns: 80, lines: 24, ..GridSize::default() }));

    let look = |session: &Session| session.look(|state| frame::frame(state, 0, CursorShapeSetting::Block, true));
    wait_for("the shell's first prompt", Duration::from_secs(20), || look(&session).at_prompt);
    assert!(look(&session).shows_blocks);

    session.with(|state| state.run("echo hello-somme"));
    wait_for("the command to finish", Duration::from_secs(20), || {
        let frame = look(&session);
        frame.at_prompt && frame.blocks.iter().any(|block| block.command == "echo hello-somme" && block.phase == BlockPhase::Done)
    });

    let frame = look(&session);
    let block = frame.blocks.iter().find(|block| block.command == "echo hello-somme").unwrap();
    assert_eq!(block.exit, 0);
    assert!(block.rows >= 1, "{block:?}");
    let rows = session.look(|state| frame::rows(state, ScreenRef::Block(block.id), 0, block.rows as usize));
    let text: String = rows.iter().flat_map(|row| row.runs.iter().map(|run| run.text.as_str())).collect();
    assert_eq!(text.trim(), "hello-somme");
    assert_eq!(session.look(|state| frame::block_text(state, block.id)).as_deref(), Some("hello-somme"));
    assert!(watcher.changes.load(Ordering::Relaxed) > 0);
    assert!(frame.cwd.is_some());
}
