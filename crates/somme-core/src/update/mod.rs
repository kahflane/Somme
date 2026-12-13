//! Looks for a new Somme on GitHub now and then, and installs it when the
//! user asks. Nothing is downloaded before that, and nothing is installed
//! that doesn't check out (see `verify`).

pub mod install;
pub mod release;
pub mod verify;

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
    /// The new app is ready and Somme is quitting.
    Restarting,
    /// What went wrong, in plain words.
    Failed(String),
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
    /// Called after what is found or the stage changed.
    changed: Box<dyn Fn() + Send + Sync>,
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
            }),
            changed: Box::new(changed),
        }
    }

    pub fn running(&self) -> Version {
        self.running
    }

    pub fn stage(&self) -> Stage {
        self.state.lock().stage.clone()
    }

    pub fn busy(&self) -> bool {
        matches!(self.state.lock().stage, Stage::Downloading { .. } | Stage::Checking | Stage::Restarting)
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
        match answer {
            Ok(found) => {
                {
                    let mut state = self.state.lock();
                    // An install in progress keeps the release it started with.
                    if matches!(state.stage, Stage::Downloading { .. } | Stage::Checking | Stage::Restarting) {
                        return true;
                    }
                    let same = state.found.as_ref().map(|found| &found.release) == found.as_ref().map(|found| &found.release);
                    if !same {
                        state.stage = Stage::Idle;
                    }
                    state.found = found;
                }
                (self.changed)();
                true
            }
            Err(err) => {
                tracing::debug!("update check failed: {err:#}");
                false
            }
        }
    }

    /// Downloads and checks the update, then starts the script that swaps
    /// the apps. True when it started: Somme must quit now, so it can.
    pub async fn install(&self, found: &Found) -> bool {
        let Way::Install(plan) = &found.way else { return false };
        {
            let mut state = self.state.lock();
            if matches!(state.stage, Stage::Downloading { .. } | Stage::Checking | Stage::Restarting) {
                return false;
            }
            state.stage = Stage::Downloading { done: 0, total: plan.zip.size };
        }
        (self.changed)();
        let dir = self.data_dir.join(install::FOLDER);
        let started = async {
            let fetch = Fetch::new().context(install::NO_DOWNLOAD)?;
            let work = fresh_folder(&dir).context("Couldn't make a folder for the update.")?;
            let app = match install::prepare(plan, found.release.version, &work, &fetch, |step| self.set_stage(step.into())).await {
                Ok(app) => app,
                Err(err) => {
                    let _ = std::fs::remove_dir_all(&work);
                    return Err(err);
                }
            };
            let swap = Swap::new(&plan.bundle, app, work, dir.join("update.log"));
            install::relaunch(&swap, &dir.join("relaunch.sh"))
        }
        .await;
        match started {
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
        assert!(updates.check().await);
        assert_eq!(told.load(Ordering::Relaxed), 1);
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
        let updates = Updates::new(Version(1, 0, 0), dir.path().to_owned(), "http://127.0.0.1:9".to_owned(), || {});
        assert!(!updates.check().await);
        assert!(updates.shown(None).is_none());
    }
}
