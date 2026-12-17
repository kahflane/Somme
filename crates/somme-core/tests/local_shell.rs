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

#[test]
fn secrets_load_unseen_and_print_as_their_names() {
    runtime::init().unwrap();
    let dir = tempfile::tempdir().unwrap();
    let (events, _keep) = mpsc::unbounded();
    let services = Arc::new(runtime::block_on(Services::build_at(dir.path().to_owned(), true, events)).unwrap());
    let settings = Arc::new(SettingsStore::load(dir.path()));
    let watcher = Arc::new(Counter::default());
    let session = Session::open(SessionTarget::Local, Some(dir.path().to_owned()), services, settings, watcher);
    session.with(|state| state.resize(GridSize { columns: 100, lines: 24, ..GridSize::default() }));
    let look = |session: &Session| session.look(|state| frame::frame(state, 0, CursorShapeSetting::Block, true));
    wait_for("the shell's first prompt", Duration::from_secs(20), || look(&session).at_prompt);
    let blocks_before = look(&session).blocks.len();

    let value = "p@ss w'rd\"$x`\\ end-42";
    let pairs = vec![("SOMME_TEST_KEY".to_owned(), zeroize::Zeroizing::new(value.to_owned()))];
    session.with(|state| state.load_secrets("test · Production", &pairs)).unwrap();
    std::thread::sleep(Duration::from_millis(500));
    assert_eq!(look(&session).blocks.len(), blocks_before, "loading makes no block");

    let text_of = |session: &Session, command: &str| {
        let frame = look(session);
        let block = frame.blocks.iter().rev().find(|b| b.command == command).unwrap().clone();
        session.look(|state| frame::block_text(state, block.id)).unwrap_or_default()
    };
    let run = |session: &Session, command: &'static str| {
        session.with(|state| state.run(command));
        wait_for(command, Duration::from_secs(20), || {
            let frame = look(session);
            frame.at_prompt && frame.blocks.iter().any(|b| b.command == command && b.phase == BlockPhase::Done)
        });
    };

    // Set, exactly: its length and a byte compare, without printing it.
    run(&session, "printf %s \"$SOMME_TEST_KEY\" | wc -c | tr -d ' '");
    assert_eq!(text_of(&session, "printf %s \"$SOMME_TEST_KEY\" | wc -c | tr -d ' '").trim(), value.len().to_string());
    // Printed, it shows as its name.
    run(&session, "echo \"key=$SOMME_TEST_KEY.\"");
    assert_eq!(text_of(&session, "echo \"key=$SOMME_TEST_KEY.\"").trim(), "key=‹SOMME_TEST_KEY›.");
    // Not in the shell's history.
    run(&session, "fc -ln -5 2>/dev/null | grep -c 6973 || true");
    assert_eq!(text_of(&session, "fc -ln -5 2>/dev/null | grep -c 6973 || true").trim(), "0");

    session.with(|state| state.unload_secrets()).unwrap();
    std::thread::sleep(Duration::from_millis(300));
    run(&session, "echo \"[${SOMME_TEST_KEY-gone}]\"");
    assert_eq!(text_of(&session, "echo \"[${SOMME_TEST_KEY-gone}]\"").trim(), "[gone]");
}
