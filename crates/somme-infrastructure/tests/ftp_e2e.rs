//! The FTP client against a small FTP server run here, on this computer:
//! plain FTP, FTPS that asks for TLS, and FTPS that is TLS from the start,
//! with a certificate of its own that has to be pinned.

use std::path::{Path, PathBuf};
use std::sync::Arc;

use rustls::pki_types::pem::PemObject;
use rustls::pki_types::{CertificateDer, PrivateKeyDer};
use somme_application::ports::{GatewayError, RemoteFs};
use somme_infrastructure::ftp::{FtpConfig, FtpFs, FtpTls, fingerprint};
use tokio::io::{AsyncBufReadExt, AsyncRead, AsyncReadExt, AsyncWrite, AsyncWriteExt, BufReader};
use tokio::net::{TcpListener, TcpStream};
use tokio_rustls::TlsAcceptor;

trait Io: AsyncRead + AsyncWrite + Unpin + Send {}
impl<T: AsyncRead + AsyncWrite + Unpin + Send> Io for T {}

#[derive(Clone)]
struct Server {
    root: PathBuf,
    tls: Option<TlsAcceptor>,
    implicit: bool,
}

const USER: &str = "sam";
const PASS: &str = "open sesame";

impl Server {
    async fn start(self) -> u16 {
        let listener = TcpListener::bind("127.0.0.1:0").await.unwrap();
        let port = listener.local_addr().unwrap().port();
        tokio::spawn(async move {
            while let Ok((socket, _)) = listener.accept().await {
                let server = self.clone();
                tokio::spawn(async move {
                    let _ = server.session(socket).await;
                });
            }
        });
        port
    }

    fn local(&self, cwd: &str, path: &str) -> PathBuf {
        let abs = if path.starts_with('/') { path.to_owned() } else { format!("{}/{path}", cwd.trim_end_matches('/')) };
        let mut parts: Vec<&str> = Vec::new();
        for part in abs.split('/') {
            match part {
                "" | "." => {}
                ".." => {
                    parts.pop();
                }
                other => parts.push(other),
            }
        }
        self.root.join(parts.join("/"))
    }

    async fn session(self, socket: TcpStream) -> std::io::Result<()> {
        let first: Box<dyn Io> = match (&self.tls, self.implicit) {
            (Some(tls), true) => Box::new(tls.accept(socket).await?),
            _ => Box::new(socket),
        };
        let mut control = BufReader::new(first);
        let mut private_data = false;
        let mut passive: Option<TcpListener> = None;
        let mut renaming: Option<PathBuf> = None;
        let mut logged = false;
        say(&mut control, "220 Test FTP").await?;
        loop {
            let mut line = String::new();
            if control.read_line(&mut line).await? == 0 {
                return Ok(());
            }
            let line = line.trim_end().to_owned();
            let (verb, arg) = line.split_once(' ').map_or((line.as_str(), ""), |(v, a)| (v, a));
            let verb = verb.to_uppercase();
            if !logged && !["USER", "PASS", "AUTH", "PBSZ", "PROT", "FEAT", "OPTS", "QUIT"].contains(&verb.as_str()) {
                say(&mut control, "530 Log in first").await?;
                continue;
            }
            match verb.as_str() {
                "AUTH" => match &self.tls {
                    Some(tls) => {
                        say(&mut control, "234 Go ahead").await?;
                        let plain = control.into_inner();
                        let secure: Box<dyn Io> = Box::new(tls.accept(plain).await?);
                        control = BufReader::new(secure);
                    }
                    None => say(&mut control, "502 No TLS").await?,
                },
                "PBSZ" => say(&mut control, "200 OK").await?,
                "PROT" => {
                    private_data = arg == "P";
                    say(&mut control, "200 OK").await?;
                }
                "USER" => say(&mut control, if arg == USER { "331 Password" } else { "530 Who?" }).await?,
                "PASS" => {
                    logged = arg == PASS;
                    say(&mut control, if logged { "230 In" } else { "530 Wrong password" }).await?;
                }
                "FEAT" => say(&mut control, "211-Features:\r\n MLST type*;size*;modify*;\r\n EPSV\r\n211 End").await?,
                "OPTS" | "TYPE" => say(&mut control, "200 OK").await?,
                "PWD" => say(&mut control, "257 \"/\" is here").await?,
                "EPSV" => {
                    let listener = TcpListener::bind("127.0.0.1:0").await?;
                    let port = listener.local_addr()?.port();
                    passive = Some(listener);
                    say(&mut control, &format!("229 Extended Passive Mode (|||{port}|)")).await?;
                }
                "MLSD" => {
                    let dir = self.local("/", arg);
                    let mut data = self.data(&mut passive, private_data).await?;
                    say(&mut control, "150 Listing").await?;
                    for entry in std::fs::read_dir(&dir)?.flatten() {
                        data.write_all(format!("{}\r\n", facts(&entry.path())).as_bytes()).await?;
                    }
                    data.shutdown().await?;
                    say(&mut control, "226 Done").await?;
                }
                "MLST" => {
                    let path = self.local("/", arg);
                    if path.exists() {
                        say(&mut control, &format!("250-Facts\r\n {}\r\n250 End", facts(&path))).await?;
                    } else {
                        say(&mut control, "550 Not there").await?;
                    }
                }
                "RETR" => {
                    let path = self.local("/", arg);
                    let Ok(bytes) = std::fs::read(&path) else {
                        say(&mut control, "550 Not there").await?;
                        continue;
                    };
                    let mut data = self.data(&mut passive, private_data).await?;
                    say(&mut control, "150 Sending").await?;
                    data.write_all(&bytes).await?;
                    data.shutdown().await?;
                    say(&mut control, "226 Sent").await?;
                }
                "STOR" => {
                    let path = self.local("/", arg);
                    let mut data = self.data(&mut passive, private_data).await?;
                    say(&mut control, "150 Send it").await?;
                    let mut bytes = Vec::new();
                    data.read_to_end(&mut bytes).await?;
                    std::fs::write(&path, bytes)?;
                    say(&mut control, "226 Stored").await?;
                }
                "MKD" => {
                    std::fs::create_dir(self.local("/", arg))?;
                    say(&mut control, &format!("257 \"{arg}\" made")).await?;
                }
                "RMD" => {
                    let ok = std::fs::remove_dir(self.local("/", arg)).is_ok();
                    say(&mut control, if ok { "250 Gone" } else { "550 Not empty" }).await?;
                }
                "DELE" => {
                    let ok = std::fs::remove_file(self.local("/", arg)).is_ok();
                    say(&mut control, if ok { "250 Gone" } else { "550 Not there" }).await?;
                }
                "RNFR" => {
                    renaming = Some(self.local("/", arg));
                    say(&mut control, "350 Ready").await?;
                }
                "RNTO" => {
                    let ok = renaming.take().is_some_and(|from| std::fs::rename(from, self.local("/", arg)).is_ok());
                    say(&mut control, if ok { "250 Renamed" } else { "550 No" }).await?;
                }
                "QUIT" => {
                    say(&mut control, "221 Bye").await?;
                    return Ok(());
                }
                _ => say(&mut control, "502 Not here").await?,
            }
        }
    }

    /// The data connection the client opens to the passive port, in TLS
    /// when files go private.
    async fn data(&self, passive: &mut Option<TcpListener>, private: bool) -> std::io::Result<Box<dyn Io>> {
        let listener = passive.take().ok_or_else(|| std::io::Error::other("no EPSV first"))?;
        let (socket, _) = listener.accept().await?;
        Ok(match (&self.tls, private) {
            (Some(tls), true) => Box::new(tls.accept(socket).await?),
            _ => Box::new(socket),
        })
    }
}

async fn say(control: &mut BufReader<Box<dyn Io>>, text: &str) -> std::io::Result<()> {
    let stream = control.get_mut();
    stream.write_all(format!("{text}\r\n").as_bytes()).await?;
    stream.flush().await
}

fn facts(path: &Path) -> String {
    let meta = std::fs::metadata(path).unwrap();
    let name = path.file_name().unwrap().to_string_lossy();
    if meta.is_dir() { format!("type=dir;modify=20240102030405; {name}") } else { format!("type=file;size={};modify=20240102030405; {name}", meta.len()) }
}

/// A certificate of the server's own, made with openssl, and its SHA-256.
fn own_certificate(dir: &Path) -> Option<(TlsAcceptor, String)> {
    let (cert, key) = (dir.join("cert.pem"), dir.join("key.pem"));
    let made = std::process::Command::new("openssl")
        .args(["req", "-x509", "-newkey", "ec", "-pkeyopt", "ec_paramgen_curve:prime256v1", "-nodes", "-days", "2", "-subj", "/CN=localhost"])
        .args(["-keyout", key.to_str()?, "-out", cert.to_str()?])
        .output()
        .ok()?;
    if !made.status.success() {
        return None;
    }
    let certs: Vec<CertificateDer<'static>> = CertificateDer::pem_file_iter(&cert).ok()?.flatten().collect();
    let pin = fingerprint(certs.first()?.as_ref());
    let key = PrivateKeyDer::from_pem_file(&key).ok()?;
    let provider = Arc::new(rustls::crypto::aws_lc_rs::default_provider());
    let config = rustls::ServerConfig::builder_with_provider(provider)
        .with_safe_default_protocol_versions()
        .ok()?
        .with_no_client_auth()
        .with_single_cert(certs, key)
        .ok()?;
    Some((TlsAcceptor::from(Arc::new(config)), pin))
}

fn config(port: u16, tls: FtpTls, pinned: Option<String>) -> FtpConfig {
    FtpConfig { host: "localhost".into(), port, user: USER.into(), password: PASS.into(), tls, pinned }
}

/// Everything the Files page does, on one server.
async fn round_trip(fs: &FtpFs, dir: &Path) {
    assert_eq!(fs.home().await.unwrap(), "/");
    fs.mkdir("/docs").await.unwrap();
    fs.write("/docs/notes.txt", b"hello over ftp\n").await.unwrap();
    let listed = fs.list("/docs").await.unwrap();
    assert_eq!(listed.len(), 1);
    assert_eq!(listed[0].name, "notes.txt");
    assert_eq!(listed[0].path, "/docs/notes.txt");
    assert_eq!(listed[0].size, 15);
    assert_eq!(fs.read("/docs/notes.txt", 1024).await.unwrap(), b"hello over ftp\n");
    assert!(matches!(fs.read("/docs/notes.txt", 4).await, Err(GatewayError::Transfer(_))));
    fs.rename("/docs/notes.txt", "/docs/plan.txt").await.unwrap();
    let stat = fs.stat("/docs/plan.txt").await.unwrap();
    assert!(!stat.is_dir);
    assert!(fs.stat("/docs").await.unwrap().is_dir);
    let down = dir.join("down.txt");
    fs.download("/docs/plan.txt", &down).await.unwrap();
    assert_eq!(std::fs::read(&down).unwrap(), b"hello over ftp\n");
    let up = dir.join("up.bin");
    std::fs::write(&up, vec![7u8; 300_000]).unwrap();
    fs.upload(&up, "/docs/up.bin").await.unwrap();
    assert_eq!(fs.read("/docs/up.bin", 1 << 20).await.unwrap().len(), 300_000);
    // A folder goes with all that is in it.
    fs.remove("/docs", true).await.unwrap();
    assert!(fs.list("/").await.unwrap().is_empty());
    fs.close().await;
}

#[tokio::test]
async fn plain_ftp_does_what_the_files_page_needs() {
    let served = tempfile::tempdir().unwrap();
    let here = tempfile::tempdir().unwrap();
    let port = Server { root: served.path().to_owned(), tls: None, implicit: false }.start().await;
    let fs = FtpFs::connect(config(port, FtpTls::None, None)).await.unwrap();
    round_trip(&fs, here.path()).await;
    // A wrong password is a failed login.
    let wrong = FtpFs::connect(FtpConfig { password: "nope".into(), ..config(port, FtpTls::None, None) }).await;
    assert!(matches!(wrong, Err(GatewayError::AuthFailed(_))));
}

#[tokio::test]
async fn ftps_takes_only_the_pinned_certificate() {
    let served = tempfile::tempdir().unwrap();
    let here = tempfile::tempdir().unwrap();
    let Some((tls, pin)) = own_certificate(here.path()) else {
        eprintln!("openssl is not here: skipped");
        return;
    };
    let port = Server { root: served.path().to_owned(), tls: Some(tls), implicit: false }.start().await;
    // This computer does not trust it: refused, with its fingerprint to ask about.
    let refused = FtpFs::connect(config(port, FtpTls::Explicit, None)).await;
    match refused {
        Err(GatewayError::CertificateUntrusted(seen)) => assert_eq!(seen, pin),
        Err(other) => panic!("refused for another reason: {other}"),
        Ok(_) => panic!("took a certificate no one trusts"),
    }
    // Another certificate's pin does not let it in either.
    assert!(matches!(FtpFs::connect(config(port, FtpTls::Explicit, Some("00".repeat(32)))).await, Err(GatewayError::CertificateUntrusted(_))));
    // Pinned, it works, files in TLS too.
    let fs = FtpFs::connect(config(port, FtpTls::Explicit, Some(pin.to_uppercase()))).await.unwrap();
    round_trip(&fs, here.path()).await;
}

#[tokio::test]
async fn ftps_from_the_start_works_too() {
    let served = tempfile::tempdir().unwrap();
    let here = tempfile::tempdir().unwrap();
    let Some((tls, pin)) = own_certificate(here.path()) else {
        eprintln!("openssl is not here: skipped");
        return;
    };
    let port = Server { root: served.path().to_owned(), tls: Some(tls), implicit: true }.start().await;
    let fs = FtpFs::connect(config(port, FtpTls::Implicit, Some(pin))).await.unwrap();
    round_trip(&fs, here.path()).await;
}
