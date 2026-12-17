use std::sync::{Arc, Mutex, OnceLock};
use std::time::Duration;

use async_trait::async_trait;
use somme_application::ports::{EventPublisher, GatewayError, SyncGateway, SyncOutcome, SyncState, VaultData};
use somme_domain::now;
use tokio::sync::{Mutex as AsyncMutex, Notify};

use crate::db::config::{DataPaths, SyncConfig};
use crate::db::migrations::holds_vault_items;
use crate::db::repository::SqlRepository;
use crate::db::store::{Backend, Store, StoreError, TokenSource};
/// How often to look for changes from other devices. Short, so a setting
/// changed on one shows on the others within seconds. A look that finds
/// nothing new is one small request.
const PULL_INTERVAL: Duration = Duration::from_secs(3);
/// How long to wait after a change here before sending it, so a few in a
/// row go together.
const PUSH_DEBOUNCE: Duration = Duration::from_millis(300);
/// How often to try again while the synced database won't open.
const RETRY_INTERVAL: Duration = Duration::from_secs(10);

fn gateway_error(err: impl std::fmt::Display) -> GatewayError {
    GatewayError::Connection(err.to_string())
}

pub struct TursoSync {
    store: Arc<Store>,
    paths: DataPaths,
    tokens: Arc<dyn TokenSource>,
    config: Mutex<SyncConfig>,
    state: Mutex<SyncState>,
    running: AsyncMutex<()>,
    events: OnceLock<Arc<dyn EventPublisher>>,
    /// Wakes the background loop to try now.
    retry: Notify,
}

/// What the user reads when the synced database won't open.
fn open_error(err: &impl std::fmt::Display) -> String {
    let err = err.to_string();
    if err.contains("ocking") {
        "Another copy of Somme has your synced data open. Somme keeps trying and syncs as soon as it is free.".into()
    } else {
        format!("could not open synced database: {err}")
    }
}

/// From when the local database's rows were saved while the synced one could
/// not open. Older versions kept no note of it, so then it goes by the sync
/// engine's own file, which changes each time it syncs.
fn local_since(paths: &DataPaths, config: &SyncConfig, url: &str) -> Option<i64> {
    config.opened_at.or_else(|| {
        let info = std::fs::metadata(format!("{}-info", paths.synced_db(url).display())).ok()?;
        let at = info.modified().ok()?.duration_since(std::time::UNIX_EPOCH).ok()?;
        i64::try_from(at.as_millis()).ok()
    })
}

/// Brings what the local database got while the synced one could not open.
async fn bring_local_changes(source: &turso::Connection, since: Option<i64>, synced: &Backend) -> Result<(), StoreError> {
    let Some(since) = since else { return Ok(()) };
    let copied = synced.copy_changes_from(source, since).await?;
    if copied > 0 {
        tracing::info!(copied, "brought over what was saved while sync could not start");
    }
    Ok(())
}

impl TursoSync {
    pub async fn open(paths: DataPaths, tokens: Arc<dyn TokenSource>) -> Result<Arc<Self>, StoreError> {
        let mut config = SyncConfig::load(&paths);
        let mut last_error = None;
        let backend = match config.url.clone() {
            Some(url) => {
                let since = local_since(&paths, &config, &url);
                match Backend::open_synced(&paths.synced_db(&url), &url, Arc::clone(&tokens)).await {
                    Ok(backend) => {
                        let local = paths.local_db();
                        let brought = if since.is_some() && local.exists() {
                            match Backend::open_local(&local).await {
                                Ok(source) => bring_local_changes(source.conn(), since, &backend).await,
                                Err(err) => Err(err),
                            }
                        } else {
                            Ok(())
                        };
                        match brought {
                            Ok(()) => {
                                config.opened_at = Some(now());
                                if let Err(err) = config.save(&paths) {
                                    tracing::warn!(%err, "could not note when sync opened");
                                }
                            }
                            Err(err) => tracing::warn!(%err, "could not bring over local changes"),
                        }
                        backend
                    }
                    Err(err) => {
                        tracing::error!(%err, "could not open synced database, using local one until it can");
                        last_error = Some(open_error(&err));
                        Backend::open_local(&paths.local_db()).await?
                    }
                }
            }
            None => Backend::open_local(&paths.local_db()).await?,
        };
        // Stays on while the synced database won't open, so the app shows the
        // problem and the background loop keeps trying.
        let enabled = config.enabled && config.url.is_some();
        let state = SyncState {
            enabled,
            url: config.url.clone(),
            syncing: false,
            last_sync_at: None,
            last_error,
        };
        Ok(Arc::new(Self {
            store: Arc::new(Store::new(backend)),
            paths,
            tokens,
            config: Mutex::new(config),
            state: Mutex::new(state),
            running: AsyncMutex::new(()),
            events: OnceLock::new(),
            retry: Notify::new(),
        }))
    }

    /// Whether sync is set up here but its database did not open, so the
    /// local one stands in for now.
    pub fn waiting(&self) -> bool {
        self.config().url.is_some() && self.store.backend().synced().is_none()
    }

    /// Tries to open the synced database now, if it is still waiting, as when
    /// another Somme just let go of it.
    pub fn retry_soon(&self) {
        self.retry.notify_one();
    }

    pub fn store(&self) -> Arc<Store> {
        Arc::clone(&self.store)
    }

    /// Syncs in the background from now on. Only the first call starts it.
    pub fn start(self: &Arc<Self>, events: Arc<dyn EventPublisher>) {
        if self.events.set(events).is_err() {
            return;
        }
        let this = Arc::clone(self);
        tokio::spawn(async move {
            loop {
                let wait = if this.waiting() { RETRY_INTERVAL } else { PULL_INTERVAL };
                tokio::select! {
                    () = tokio::time::sleep(wait) => {}
                    () = this.store.changed() => tokio::time::sleep(PUSH_DEBOUNCE).await,
                    () = this.retry.notified() => {}
                }
                if this.state().enabled
                    && let Err(err) = this.run().await {
                        tracing::warn!(%err, "background sync failed");
                    }
            }
        });
    }

    async fn run(&self) -> Result<(), GatewayError> {
        let _guard = self.running.lock().await;
        let reopened = self.waiting();
        if reopened && let Err(err) = self.open_again().await {
            self.update(|s| {
                s.syncing = false;
                s.last_error = Some(err.clone());
            });
            return Err(GatewayError::Connection(err));
        }
        let backend = self.store.backend();
        let Some(db) = backend.synced() else {
            return Err(GatewayError::Connection("sync is not configured".into()));
        };
        self.update(|s| s.syncing = true);
        let result = async {
            db.push().await?;
            db.pull().await
        }
        .await;
        match result {
            Ok(changed) => {
                self.update(|s| {
                    s.syncing = false;
                    s.last_sync_at = Some(now());
                    s.last_error = None;
                });
                if (changed || reopened)
                    && let Some(events) = self.events.get() {
                        events.data_changed();
                    }
                Ok(())
            }
            Err(err) => {
                self.update(|s| {
                    s.syncing = false;
                    s.last_error = Some(err.to_string());
                });
                Err(gateway_error(err))
            }
        }
    }

    /// Opens the synced database that did not open before, and brings over
    /// what the local one got in the meantime. Call holding `running`.
    async fn open_again(&self) -> Result<(), String> {
        let config = self.config();
        let Some(url) = config.url.clone() else {
            return Err("sync is not configured".into());
        };
        let since = local_since(&self.paths, &config, &url);
        let next = Backend::open_synced(&self.paths.synced_db(&url), &url, Arc::clone(&self.tokens))
            .await
            .map_err(|err| open_error(&err))?;
        bring_local_changes(&*self.store.conn().await, since, &next)
            .await
            .map_err(|err| format!("could not bring over what was saved meanwhile: {err}"))?;
        self.store.replace(next);
        self.save_config(SyncConfig {
            opened_at: Some(now()),
            ..config
        })
        .map_err(|err| err.to_string())?;
        tracing::info!("the synced database opened");
        Ok(())
    }

    fn update(&self, change: impl FnOnce(&mut SyncState)) {
        let snapshot = {
            let mut state = self.state.lock().unwrap_or_else(std::sync::PoisonError::into_inner);
            change(&mut state);
            state.clone()
        };
        if let Some(events) = self.events.get() {
            events.sync_status(snapshot);
        }
    }

    fn save_config(&self, config: SyncConfig) -> Result<(), GatewayError> {
        config.save(&self.paths).map_err(|e| GatewayError::Io(e.to_string()))?;
        *self.config.lock().unwrap_or_else(std::sync::PoisonError::into_inner) = config;
        Ok(())
    }

    fn config(&self) -> SyncConfig {
        self.config
            .lock()
            .unwrap_or_else(std::sync::PoisonError::into_inner)
            .clone()
    }

    fn current_url(&self) -> Option<String> {
        self.config().url
    }
}

#[async_trait]
impl SyncGateway for TursoSync {
    fn state(&self) -> SyncState {
        self.state
            .lock()
            .unwrap_or_else(std::sync::PoisonError::into_inner)
            .clone()
    }

    async fn connect(&self, url: &str) -> Result<SyncOutcome, GatewayError> {
        let guard = self.running.lock().await;
        let current = self.store.backend();
        let same_target = current.synced().is_some() && self.current_url().as_deref() == Some(url);
        let mut previous = self.config().previous;
        let outcome = if same_target {
            SyncOutcome::RemoteKept
        } else {
            let next = Backend::open_synced(&self.paths.synced_db(url), url, Arc::clone(&self.tokens))
                .await
                .map_err(gateway_error)?;
            let outcome = if next.has_vault().await.map_err(gateway_error)? {
                if holds_vault_items(&*self.store.conn().await).await.map_err(gateway_error)? {
                    previous = Some(current.path().to_owned());
                }
                SyncOutcome::RemoteKept
            } else {
                next.copy_from(&*self.store.conn().await).await.map_err(gateway_error)?;
                SyncOutcome::Merged
            };
            if let Some(db) = next.synced() {
                db.push().await.map_err(gateway_error)?;
            }
            self.store.replace(next);
            outcome
        };
        self.save_config(SyncConfig {
            url: Some(url.to_owned()),
            enabled: true,
            previous,
            opened_at: Some(now()),
        })?;
        self.update(|s| {
            s.enabled = true;
            s.url = Some(url.to_owned());
            s.last_error = None;
        });
        drop(guard);
        self.run().await?;
        Ok(outcome)
    }

    async fn disconnect(&self) -> Result<(), GatewayError> {
        let _guard = self.running.lock().await;
        self.save_config(SyncConfig {
            enabled: false,
            ..self.config()
        })?;
        self.update(|s| {
            s.enabled = false;
            s.syncing = false;
        });
        Ok(())
    }

    async fn sync_now(&self) -> Result<(), GatewayError> {
        if !self.state().enabled {
            return Err(GatewayError::Connection("sync is not enabled".into()));
        }
        self.run().await
    }

    async fn previous_data(&self) -> Result<Option<Arc<dyn VaultData>>, GatewayError> {
        let Some(path) = self.config().previous.filter(|path| path.exists()) else {
            return Ok(None);
        };
        let backend = Backend::open_local(&path).await.map_err(gateway_error)?;
        Ok(Some(Arc::new(SqlRepository::new(Arc::new(Store::new(backend))))))
    }

    async fn forget_previous_data(&self) -> Result<(), GatewayError> {
        self.save_config(SyncConfig {
            previous: None,
            ..self.config()
        })
    }
}

#[cfg(test)]
mod tests {
    use super::*;
    use crate::db::store::StaticToken;

    #[tokio::test]
    async fn sync_stays_on_and_says_why_while_its_database_will_not_open() {
        let dir = tempfile::tempdir().unwrap();
        let paths = DataPaths::new(dir.path()).unwrap();
        SyncConfig {
            // Nothing listens here, so the synced database can't be made.
            url: Some("http://127.0.0.1:9".into()),
            enabled: true,
            ..SyncConfig::default()
        }
        .save(&paths)
        .unwrap();
        let sync = TursoSync::open(paths, Arc::new(StaticToken(String::new()))).await.unwrap();
        assert!(sync.waiting());
        let state = sync.state();
        assert!(state.enabled, "the app must still show sync, with its problem");
        assert!(state.last_error.is_some());

        // Trying again fails the same way, and the local database stays.
        assert!(sync.sync_now().await.is_err());
        assert!(sync.waiting());
        assert!(sync.state().last_error.is_some());
        assert!(!sync.state().syncing);
    }
}
