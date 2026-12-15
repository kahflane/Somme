//! Looks for a new Somme on GitHub now and then, and installs it when the
//! user asks. Nothing is downloaded before that, and nothing is installed
//! that doesn't check out (see `verify`).

pub mod install;
pub mod release;
pub mod verify;
pub mod windows;

use std::path::{Path, PathBuf};
use std::time::Duration;

use anyhow::Context as _;
use parking_lot::Mutex;

use install::{Fetch, Step, Swap, Way};
use release::{Release, Version};

/// The first check waits a little, so starting stays quick.
pub const FIRST_CHECK: Duration = Duration::from_secs(30);
pub const EVERY: Duration = Duration::from_secs(6 * 60 * 60);
/// After a check that failed, say while offline.
pub const RETRY: Duration = Duration::from_secs(30 * 60);
/// While checks are off, how often the setting is looked at again.
pub const IDLE: Duration = Duration::from_secs(60);
const TIMEOUT: Duration = Duration::from_secs(30);
const AGENT: &str = concat!("somme/", env!("CARGO_PKG_VERSION"));

/// A newer release, and how this copy of Somme can get it.
#[derive(Clone, Debug)]
pub struct Found {
    pub release: Release,
    pub way: Way,
}

/// Where installing is.
#[derive(Clone, Debug, PartialEq, Eq)]
pub enum Stage {
    Idle,
    Downloading { done: u64, total: u64 },
    Checking,
    /// Downloaded and checked: it goes in place when Somme quits, or now.
    Ready,
    /// The new app is ready and Somme is quitting.
    Restarting,
    /// What went wrong, in plain words.
    Failed(String),
}

/// When GitHub was last asked, and why it didn't answer when it didn't.
#[derive(Clone, Debug, PartialEq, Eq)]
pub struct Checked {
    pub at: std::time::SystemTime,
    pub error: Option<String>,
}

/// A downloaded and checked update, waiting to be put in place.
#[derive(Clone, Debug)]
struct Ready {
    version: Version,
    /// The running app, replaced, or on Windows its folder.
    bundle: PathBuf,
    /// The new app, or on Windows the installer.
    app: PathBuf,
    /// Its download folder.
    work: PathBuf,
}

impl From<Step> for Stage {
    fn from(step: Step) -> Self {
        match step {
            Step::Downloading { done, total } => Stage::Downloading { done, total },
            Step::Checking => Stage::Checking,
        }
    }
}

struct State {
    found: Option<Found>,
    stage: Stage,
    checked: Option<Checked>,
    ready: Option<Ready>,
}

/// What Somme knows about its updates. The app has one.
pub struct Updates {
    /// The version of this copy of Somme.
    running: Version,
    data_dir: PathBuf,
    /// Where GitHub's API is.
    api: String,
    /// For asking GitHub. None when it couldn't be made.
    client: Option<reqwest::Client>,
    state: Mutex<State>,
    /// Called after what is found, the stage or the last check changed.
    changed: Box<dyn Fn() + Send + Sync>,
    /// Where downloads may come from.
    allowed: fn(&reqwest::Url) -> bool,
}

impl Updates {
    pub fn new(running: Version, data_dir: PathBuf, api: String, changed: impl Fn() + Send + Sync + 'static) -> Self {
        let client = reqwest::Client::builder()
            .user_agent(AGENT)
            .timeout(TIMEOUT)
            .build()
            .inspect_err(|err| tracing::warn!(%err, "can't check for updates"))
            .ok();
        Self {
            running,
            data_dir,
            api,
            client,
            state: Mutex::new(State {
                found: None,
                stage: Stage::Idle,
                checked: None,
                ready: None,
            }),
            changed: Box::new(changed),
            allowed: install::allowed,
        }
    }

    /// Downloads from anywhere `allowed` says. Tests only.
    #[cfg(all(test, target_os = "macos"))]
    fn allowing(mut self, allowed: fn(&reqwest::Url) -> bool) -> Self {
        self.allowed = allowed;
        self
    }

    /// When GitHub was last asked, and what went wrong if it didn't answer.
    pub fn checked(&self) -> Option<Checked> {
        self.state.lock().checked.clone()
    }

    pub fn running(&self) -> Version {
        self.running
    }

    pub fn stage(&self) -> Stage {
        self.state.lock().stage.clone()
    }

    pub fn busy(&self) -> bool {
        Self::busy_at(&self.state.lock().stage)
    }

    fn busy_at(stage: &Stage) -> bool {
        matches!(stage, Stage::Downloading { .. } | Stage::Checking | Stage::Restarting)
    }

    /// The update to show: newer than this copy and not put off with Later.
    /// `later` is the version the user put off, as settings keep it.
    pub fn shown(&self, later: Option<&str>) -> Option<Found> {
        let found = self.state.lock().found.clone()?;
        let later = later.and_then(Version::parse);
        later.is_none_or(|later| found.release.version > later).then_some(found)
    }

    fn set_stage(&self, stage: Stage) {
        self.state.lock().stage = stage;
        (self.changed)();
    }

    /// Asks GitHub once. Returns whether it answered. A failed check only
    /// logs: the next one may work.
    pub async fn check(&self) -> bool {
        let Some(client) = &self.client else { return false };
        let answer = release::latest(client, &self.api).await.map(|release| {
            release.filter(|release| release.version > self.running).map(|release| {
                let way = install::way(&release);
                Found { release, way }
            })
        });
        let at = std::time::SystemTime::now();
        match answer {
            Ok(found) => {
                {
                    let mut state = self.state.lock();
                    state.checked = Some(Checked { at, error: None });
                    // An install in progress keeps the release it started with.
                    if !Self::busy_at(&state.stage) {
                        let same = state.found.as_ref().map(|found| &found.release) == found.as_ref().map(|found| &found.release);
                        if !same {
                            state.stage = Stage::Idle;
                            state.ready = None;
                        }
                        state.found = found;
                    }
                }
                (self.changed)();
                true
            }
            Err(err) => {
                tracing::warn!("update check failed: {err:#}");
                self.state.lock().checked = Some(Checked { at, error: Some(say_check_error(&err)) });
                (self.changed)();
                false
            }
        }
    }

    /// The update that is downloaded and checked, if any.
    pub fn ready(&self) -> Option<Version> {
        self.state.lock().ready.as_ref().map(|ready| ready.version)
    }

    /// Downloads and checks the update, so it can go in place when Somme
    /// quits. True when it is ready.
    pub async fn download(&self, found: &Found) -> bool {
        self.get(found).await.is_some()
    }

    /// Downloads and checks the update, unless that was done already, then
    /// starts the script that swaps the apps and opens the new one. True
    /// when it started: Somme must quit now, so it can.
    pub async fn install(&self, found: &Found) -> bool {
        let Some(ready) = self.get(found).await else { return false };
        let dir = self.data_dir.join(install::FOLDER);
        let swap = Swap::new(&ready.bundle, ready.app, ready.work, dir.join("update.log"));
        match install::relaunch(&swap, &dir.join("relaunch.sh")) {
            Ok(()) => {
                self.set_stage(Stage::Restarting);
                true
            }
            Err(err) => {
                tracing::warn!("update failed: {err:#}");
                self.set_stage(Stage::Failed(err.to_string()));
                false
            }
        }
    }

    /// Somme is quitting: puts a downloaded update in place once it is
    /// gone, without opening it. True when the script started.
    pub fn install_on_quit(&self) -> bool {
        let ready = {
            let state = self.state.lock();
            if Self::busy_at(&state.stage) {
                return false;
            }
            let Some(ready) = state.ready.clone() else { return false };
            ready
        };
        let dir = self.data_dir.join(install::FOLDER);
        let swap = Swap::new(&ready.bundle, ready.app, ready.work, dir.join("update.log"));
        install::put_in_place(&swap, &dir.join("relaunch.sh"))
            .inspect_err(|err| tracing::warn!("update on quit failed: {err:#}"))
            .is_ok()
    }

    /// The update, downloaded and checked: the one made before, or now.
    async fn get(&self, found: &Found) -> Option<Ready> {
        let Way::Install(plan) = &found.way else { return None };
        let version = found.release.version;
        {
            let mut state = self.state.lock();
            if let Some(ready) = state.ready.clone().filter(|ready| ready.version == version && ready.app.exists()) {
                return Some(ready);
            }
            if Self::busy_at(&state.stage) {
                return None;
            }
            state.stage = Stage::Downloading { done: 0, total: plan.zip.size };
        }
        (self.changed)();
        let dir = self.data_dir.join(install::FOLDER);
        let allowed = self.allowed;
        let made = async {
            let fetch = Fetch::with(allowed).context(install::NO_DOWNLOAD)?;
            let work = fresh_folder(&dir).context("Couldn't make a folder for the update.")?;
            match install::prepare(plan, version, &work, &fetch, |step| self.set_stage(step.into())).await {
                Ok(app) => Ok(Ready { version, bundle: plan.bundle.clone(), app, work }),
                Err(err) => {
                    let _ = std::fs::remove_dir_all(&work);
                    Err(err)
                }
            }
        }
        .await;
        match made {
            Ok(ready) => {
                {
                    let mut state = self.state.lock();
                    state.ready = Some(ready.clone());
                    state.stage = Stage::Ready;
                }
                (self.changed)();
                Some(ready)
            }
            Err(err) => {
                tracing::warn!("update failed: {err:#}");
                self.set_stage(Stage::Failed(err.to_string()));
                None
            }
        }
    }
}

/// Why a check got no answer, in plain words.
fn say_check_error(err: &anyhow::Error) -> String {
    match err.downcast_ref::<reqwest::Error>() {
        Some(err) if err.status().is_some_and(|status| status.as_u16() == 403 || status.as_u16() == 429) => {
            "GitHub asked Somme to wait. It tries again later.".to_owned()
        }
        Some(err) if err.status().is_some() => format!("GitHub answered {}.", err.status().map(|status| status.as_u16()).unwrap_or_default()),
        Some(err) if err.is_timeout() || err.is_connect() => "Couldn't reach GitHub. Check your internet connection.".to_owned(),
        _ => "Couldn't read GitHub's answer.".to_owned(),
    }
}

/// A new, empty folder for one install, with what earlier ones left removed.
fn fresh_folder(dir: &Path) -> std::io::Result<PathBuf> {
    if let Ok(entries) = std::fs::read_dir(dir) {
        for entry in entries.flatten() {
            if entry.file_type().is_ok_and(|kind| kind.is_dir()) {
                let _ = std::fs::remove_dir_all(entry.path());
            }
        }
    }
    let work = dir.join(uuid::Uuid::new_v4().simple().to_string());
    std::fs::create_dir_all(&work)?;
    Ok(work)
}

#[cfg(test)]
mod tests {
    use std::sync::Arc;
    use std::sync::atomic::{AtomicUsize, Ordering};

    use tokio::io::{AsyncReadExt as _, AsyncWriteExt as _};

    use super::*;

    #[test]
    fn fresh_folder_clears_old_installs() {
        let dir = tempfile::tempdir().unwrap();
        let first = fresh_folder(dir.path()).unwrap();
        std::fs::write(first.join("download.zip"), "x").unwrap();
        std::fs::write(dir.path().join("update.log"), "kept").unwrap();
        let second = fresh_folder(dir.path()).unwrap();
        assert!(!first.exists());
        assert!(second.is_dir());
        assert!(dir.path().join("update.log").exists());
    }

    /// The first `version` of a file, as `0.4.0` from `version: 0.4.0+1`
    /// or `version = "0.4.0"`.
    fn version_in(file: &str) -> String {
        let text = std::fs::read_to_string(Path::new(concat!(env!("CARGO_MANIFEST_DIR"), "/../..")).join(file)).unwrap();
        let line = text.lines().find(|line| line.starts_with("version")).unwrap();
        let value = line.trim_start_matches("version").trim_start_matches([' ', ':', '=']).trim().trim_matches('"');
        value.split('+').next().unwrap().to_owned()
    }

    /// The app says its version in two places. The updater compares the one
    /// built into the Rust side with the release, and checks a download by
    /// the one in the app bundle, so they must be the same.
    #[test]
    fn the_apps_two_versions_agree() {
        let bundle = version_in("app/pubspec.yaml");
        assert!(Version::parse(&bundle).is_some(), "{bundle} is not a plain version");
        assert_eq!(bundle, version_in("app/rust/Cargo.toml"));
    }

    #[test]
    fn steps_become_stages() {
        assert_eq!(Stage::from(Step::Downloading { done: 1, total: 2 }), Stage::Downloading { done: 1, total: 2 });
        assert_eq!(Stage::from(Step::Checking), Stage::Checking);
    }

    /// A stand-in for GitHub on this computer that gives `body` to every ask.
    async fn fake_github(body: &'static str) -> String {
        let listener = tokio::net::TcpListener::bind("127.0.0.1:0").await.unwrap();
        let address = listener.local_addr().unwrap();
        tokio::spawn(async move {
            while let Ok((mut socket, _)) = listener.accept().await {
                let mut asked = [0u8; 4096];
                let _ = socket.read(&mut asked).await;
                let answer = format!("HTTP/1.1 200 OK\r\ncontent-type: application/json\r\ncontent-length: {}\r\nconnection: close\r\n\r\n{body}", body.len());
                let _ = socket.write_all(answer.as_bytes()).await;
            }
        });
        format!("http://{address}")
    }

    #[tokio::test]
    async fn a_newer_release_is_found_and_can_be_put_off() {
        let api = fake_github(r###"{"tag_name":"v9.1.0","body":"## What's new\n- Faster","assets":[]}"###).await;
        let told = Arc::new(AtomicUsize::new(0));
        let count = told.clone();
        let dir = tempfile::tempdir().unwrap();
        let updates = Updates::new(Version(9, 0, 0), dir.path().to_owned(), api.clone(), move || {
            count.fetch_add(1, Ordering::Relaxed);
        });
        assert!(updates.shown(None).is_none());
        assert_eq!(updates.checked(), None);
        assert!(updates.check().await);
        assert_eq!(told.load(Ordering::Relaxed), 1);
        assert_eq!(updates.checked().unwrap().error, None);
        let found = updates.shown(None).unwrap();
        assert_eq!(found.release.version, Version(9, 1, 0));
        assert_eq!(found.release.notes, "• Faster");
        // No signed download in it, so only its page is offered.
        assert!(matches!(found.way, Way::Page(_)));
        assert!(!updates.install(&found).await);
        assert_eq!(updates.stage(), Stage::Idle);
        // Later hides this one, but not the next.
        assert!(updates.shown(Some("9.1.0")).is_none());
        assert!(updates.shown(Some("9.0.5")).is_some());

        // A copy that is as new sees nothing.
        let same = Updates::new(Version(9, 1, 0), dir.path().to_owned(), api, || {});
        assert!(same.check().await);
        assert!(same.shown(None).is_none());
    }

    #[tokio::test]
    async fn a_check_that_fails_changes_nothing() {
        let dir = tempfile::tempdir().unwrap();
        // Nothing listens there.
        let told = Arc::new(AtomicUsize::new(0));
        let count = told.clone();
        let updates = Updates::new(Version(1, 0, 0), dir.path().to_owned(), "http://127.0.0.1:9".to_owned(), move || {
            count.fetch_add(1, Ordering::Relaxed);
        });
        assert!(!updates.check().await);
        assert!(updates.shown(None).is_none());
        // It is written down, and the app is told, so it can say why.
        assert_eq!(told.load(Ordering::Relaxed), 1);
        let checked = updates.checked().unwrap();
        assert_eq!(checked.error.as_deref(), Some("Couldn't reach GitHub. Check your internet connection."));
        assert!(checked.at.elapsed().unwrap() < Duration::from_secs(60));
    }

    /// Only a Mac puts a new app in place.
    #[cfg(target_os = "macos")]
    #[tokio::test]
    async fn an_update_downloads_ahead_and_goes_in_place_on_quit() {
        use sha2::{Digest as _, Sha256};

        use crate::update::install::tests::{fake_app, fake_zip, local, plan_for, serve};
        use crate::update::verify::{SIGNATURE, SUMS};
        use crate::update::verify::tests::{sign, test_key};

        let dir = tempfile::tempdir().unwrap();
        let app = fake_app(&dir.path().join("Applications"), "0.1.0", "old");
        let name = "Somme-0.2.0-macos-universal.zip";
        let zip = fake_zip(dir.path(), "0.2.0");
        let sums = format!("{}  {name}\n", verify::hex(&Sha256::digest(&zip)));
        let signature = sign(&test_key(), sums.as_bytes());
        let size = zip.len() as u64;
        let base = serve(vec![(name, zip), (SUMS, sums.into_bytes()), (SIGNATURE, signature.into_bytes())]).await;
        let found = Found {
            release: Release {
                version: Version(0, 2, 0),
                tag: "v0.2.0".to_owned(),
                notes: String::new(),
                assets: Vec::new(),
            },
            way: Way::Install(Box::new(plan_for(&base, app.clone(), name, size))),
        };
        let data = dir.path().join("data");
        let updates = Updates::new(Version(0, 1, 0), data.clone(), "http://127.0.0.1:9".to_owned(), || {}).allowing(local);

        // Nothing to put in place yet.
        assert!(!updates.install_on_quit());
        assert!(updates.download(&found).await);
        assert_eq!(updates.stage(), Stage::Ready);
        assert_eq!(updates.ready(), Some(Version(0, 2, 0)));
        // Asked again, it is not downloaded again.
        assert!(updates.download(&found).await);
        assert_eq!(std::fs::read_dir(data.join(install::FOLDER)).unwrap().count(), 1);

        // Quitting starts the script that puts it in place, and opens nothing.
        assert!(updates.install_on_quit());
        let script = std::fs::read_to_string(data.join(install::FOLDER).join("relaunch.sh")).unwrap();
        assert!(script.contains("reopen=0\n"), "{script}");
        assert!(script.contains(&format!("pid={}\n", std::process::id())));
        assert!(script.contains(&format!("app='{}'", app.display())));
    }
}
