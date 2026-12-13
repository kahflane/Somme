use std::future::Future;
use std::sync::OnceLock;

use tokio::runtime::{Handle, Runtime};

static RUNTIME: OnceLock<Runtime> = OnceLock::new();

/// Starts the Tokio runtime that SSH, SFTP and the database run on.
/// GPUI owns the main thread, so all network and disk work happens here.
pub fn init() -> std::io::Result<()> {
    tls();
    // Asked again: the one that runs stays.
    if RUNTIME.get().is_some() {
        return Ok(());
    }
    let runtime = tokio::runtime::Builder::new_multi_thread()
        .enable_all()
        .thread_name("somme-io")
        .build()?;
    let _ = RUNTIME.set(runtime);
    Ok(())
}

/// Names the TLS code secure links use. Two are built in (iroh, which links
/// the user's computers, brings ring), and with two rustls picks neither by
/// itself: the first link would fail. Somme used aws-lc-rs before; it stays.
/// Runs once, before anything opens a link.
pub fn tls() {
    static ONCE: std::sync::Once = std::sync::Once::new();
    ONCE.call_once(|| {
        let _ = rustls::crypto::aws_lc_rs::default_provider().install_default();
    });
}

pub fn handle() -> Handle {
    RUNTIME.get().expect("runtime::init was not called").handle().clone()
}

/// Runs `future` on the IO runtime. The returned future can be awaited from
/// GPUI's executors, which cannot drive Tokio-based code themselves.
pub fn io<F, T>(future: F) -> impl Future<Output = T> + 'static
where
    F: Future<Output = T> + Send + 'static,
    T: Send + 'static,
{
    let task = handle().spawn(future);
    async move {
        match task.await {
            Ok(value) => value,
            Err(err) => match err.try_into_panic() {
                Ok(panic) => std::panic::resume_unwind(panic),
                Err(err) => panic!("io task was cancelled: {err}"),
            },
        }
    }
}

pub fn block_on<F: Future>(future: F) -> F::Output {
    RUNTIME.get().expect("runtime::init was not called").block_on(future)
}

#[cfg(test)]
mod tests {
    #[test]
    fn secure_links_have_one_tls_code_to_use() {
        super::tls();
        assert!(rustls::crypto::CryptoProvider::get_default().is_some());
        // What a client like turso's sync does first. With two built in and
        // none named, this panics.
        let _ = rustls::ClientConfig::builder()
            .with_root_certificates(rustls::RootCertStore::empty())
            .with_no_client_auth();
    }
}
