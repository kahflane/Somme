//! The secret store on a real database and vault: values sealed, kept per
//! project and environment, Everywhere under a project's, and closed with
//! the vault.

use std::sync::{Arc, Mutex};

use somme_application::dto::{SecretInput, SecretProjectInput};
use somme_application::ports::{CryptoError, KeyStore, MasterKey};
use somme_application::services::{SecretService, VaultService};
use somme_domain::{Repository, Secret};
use somme_infrastructure::crypto::XChaChaVaultCrypto;
use somme_infrastructure::db::{Backend, SqlRepository, Store};

#[derive(Default)]
struct MemoryKeys(Mutex<Option<MasterKey>>);

impl KeyStore for MemoryKeys {
    fn load(&self) -> Option<MasterKey> {
        self.0.lock().unwrap().clone()
    }

    fn store(&self, key: &MasterKey) -> Result<(), CryptoError> {
        *self.0.lock().unwrap() = Some(key.clone());
        Ok(())
    }

    fn clear(&self) -> Result<(), CryptoError> {
        *self.0.lock().unwrap() = None;
        Ok(())
    }
}

fn secret(name: &str, value: &str, project: Option<somme_domain::Id>, envs: &[&str]) -> SecretInput {
    SecretInput {
        id: None,
        name: name.into(),
        value: Some(value.into()),
        project,
        envs: envs.iter().map(|e| (*e).to_owned()).collect(),
        note: String::new(),
        remind_at: None,
        agents: false,
    }
}

fn plain(list: Vec<(String, zeroize::Zeroizing<String>)>) -> Vec<(String, String)> {
    list.into_iter().map(|(n, v)| (n, v.to_string())).collect()
}

#[tokio::test]
async fn secrets_are_sealed_and_loaded_by_project_and_environment() {
    let dir = tempfile::tempdir().unwrap();
    let repo = Arc::new(SqlRepository::new(Arc::new(Store::new(Backend::open_local(&dir.path().join("s.db")).await.unwrap()))));
    let vault = Arc::new(VaultService::new(repo.clone(), Arc::new(XChaChaVaultCrypto), Arc::new(MemoryKeys::default())));
    vault.setup("master password", false).await.unwrap();
    let secrets = SecretService::new(repo.clone(), vault.clone());

    let wren = secrets
        .save_project(SecretProjectInput { id: None, name: "wren".into(), folder: Some("~/freedom/wren/".into()), auto: Some("production".into()) })
        .await
        .unwrap();
    assert_eq!(wren.folder.as_deref(), Some("~/freedom/wren"));
    secrets.save(secret("GITHUB_TOKEN", "ghp_everywhere", None, &[])).await.unwrap();
    secrets.save(secret("DATABASE_URL", "postgres://dev", Some(wren.id), &["development", "staging"])).await.unwrap();
    let prod = secrets.save(secret("DATABASE_URL", "postgres://prod", Some(wren.id), &["production"])).await.unwrap();
    secrets.save(secret("GITHUB_TOKEN", "ghp_wren", Some(wren.id), &["production"])).await.unwrap();

    // The same name twice in one environment is refused.
    let twice = secrets.save(secret("DATABASE_URL", "x", Some(wren.id), &["staging"])).await;
    assert!(twice.unwrap_err().to_string().contains("Staging"));
    assert!(secrets.save(secret("1BAD", "x", None, &[])).await.is_err());

    // Nothing in the database reads as a value.
    for row in Repository::<Secret>::list(repo.as_ref()).await.unwrap() {
        let stored = row.document.as_str();
        assert!(!stored.contains("postgres") && !stored.contains("ghp_") && !stored.contains("DATABASE_URL"), "sealed: {stored}");
    }

    // A project's environment: Everywhere, under the project's own.
    let loaded = plain(secrets.values_for(Some(wren.id), Some("production")).await.unwrap());
    assert_eq!(loaded, vec![("DATABASE_URL".into(), "postgres://prod".into()), ("GITHUB_TOKEN".into(), "ghp_wren".into())]);
    let dev = plain(secrets.values_for(Some(wren.id), Some("development")).await.unwrap());
    assert_eq!(dev, vec![("DATABASE_URL".into(), "postgres://dev".into()), ("GITHUB_TOKEN".into(), "ghp_everywhere".into())]);
    assert!(plain(secrets.for_agents(Some(wren.id), Some("production")).await.unwrap()).is_empty());

    // The list has names, not values; a value is asked for one at a time.
    let listed = secrets.list().await.unwrap();
    assert_eq!(listed.secrets.len(), 4);
    assert_eq!(secrets.value(prod.id).await.unwrap().as_str(), "postgres://prod");

    // A .env goes in, a name already there taking the new value, and comes out.
    let kept = secrets.import_env(Some(wren.id), vec!["production".into()], "DATABASE_URL=postgres://new\nSENTRY_DSN=\"https://x@y/1\"\n").await.unwrap();
    assert_eq!(kept, 2);
    assert_eq!(secrets.value(prod.id).await.unwrap().as_str(), "postgres://new");
    let text = secrets.export_env(Some(wren.id), Some("production")).await.unwrap();
    assert_eq!(text.as_str(), "DATABASE_URL=postgres://new\nGITHUB_TOKEN=ghp_wren\nSENTRY_DSN=https://x@y/1\n");

    // Deleting the project takes its secrets; Everywhere stays.
    secrets.delete_project(wren.id).await.unwrap();
    let left = secrets.list().await.unwrap();
    assert!(left.projects.is_empty());
    assert_eq!(left.secrets.iter().map(|s| s.name.as_str()).collect::<Vec<_>>(), vec!["GITHUB_TOKEN"]);

    // Locked, nothing opens.
    vault.lock().await.unwrap();
    assert!(secrets.list().await.is_err());
    assert!(secrets.values_for(None, None).await.is_err());
}

#[tokio::test]
async fn delete_all_empties_one_place_and_leaves_the_rest() {
    let dir = tempfile::tempdir().unwrap();
    let repo = Arc::new(SqlRepository::new(Arc::new(Store::new(Backend::open_local(&dir.path().join("s.db")).await.unwrap()))));
    let vault = Arc::new(VaultService::new(repo.clone(), Arc::new(XChaChaVaultCrypto), Arc::new(MemoryKeys::default())));
    vault.setup("master password", false).await.unwrap();
    let secrets = SecretService::new(repo.clone(), vault.clone());
    let app = secrets.save_project(SecretProjectInput { id: None, name: "app".into(), folder: None, auto: None }).await.unwrap();
    secrets.save(secret("A", "1", None, &[])).await.unwrap();
    secrets.save(secret("B", "2", None, &[])).await.unwrap();
    secrets.save(secret("SHARED", "3", Some(app.id), &["staging", "production"])).await.unwrap();
    secrets.save(secret("PROD_ONLY", "4", Some(app.id), &["production"])).await.unwrap();
    secrets.save(secret("DEV_ONLY", "5", Some(app.id), &["development"])).await.unwrap();

    // A project needs an environment.
    assert!(secrets.delete_all(Some(app.id), None).await.is_err());

    // Production: the one only there goes, the shared one stays in staging.
    assert_eq!(secrets.delete_all(Some(app.id), Some("production")).await.unwrap(), 2);
    let names = |list: Vec<(String, zeroize::Zeroizing<String>)>| {
        let mut names = list.into_iter().map(|(n, _)| n).collect::<Vec<_>>();
        names.sort();
        names
    };
    let prod = names(secrets.values_for(Some(app.id), Some("production")).await.unwrap());
    assert_eq!(prod, vec!["A", "B"], "only Everywhere is left in production");
    let staging = names(secrets.values_for(Some(app.id), Some("staging")).await.unwrap());
    assert!(staging.contains(&"SHARED".to_owned()));
    let dev = names(secrets.values_for(Some(app.id), Some("development")).await.unwrap());
    assert!(dev.contains(&"DEV_ONLY".to_owned()));

    // Everywhere: its own go, the project's stay.
    assert_eq!(secrets.delete_all(None, None).await.unwrap(), 2);
    let view = secrets.list().await.unwrap();
    assert!(view.secrets.iter().all(|s| s.project == Some(app.id)));
    assert_eq!(view.secrets.len(), 2);
    assert_eq!(view.projects.len(), 1);
}
