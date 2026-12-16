//! A server's files over FTP, or FTPS: FTP inside TLS. One control
//! connection is kept, and each listing or file goes over a data connection
//! of its own, in passive mode, as every FTP client behind a router does.
//!
//! FTPS comes two ways: explicit, where a plain connection on port 21 asks
//! to turn into TLS (AUTH TLS), and implicit, where port 990 is TLS from the
//! first byte. With TLS the files go encrypted too (PROT P).

use std::net::IpAddr;
use std::path::Path;
use std::pin::Pin;
use std::sync::Arc;
use std::task::{Context, Poll};
use std::time::Duration;

use async_trait::async_trait;
use rustls::client::danger::{HandshakeSignatureValid, ServerCertVerified, ServerCertVerifier};
use rustls::pki_types::{CertificateDer, ServerName, UnixTime};
use rustls::{ClientConfig, DigitallySignedStruct, SignatureScheme};
use somme_application::ports::{GatewayError, Progress, RemoteEntry, RemoteFs};
use tokio::io::{AsyncBufReadExt, AsyncRead, AsyncReadExt, AsyncWrite, AsyncWriteExt, BufReader, ReadBuf};
use tokio::net::TcpStream;
use tokio::sync::Mutex;
use tokio_rustls::TlsConnector;
use tokio_rustls::client::TlsStream;

/// How long a server may take to answer one command.
const ANSWER: Duration = Duration::from_secs(30);
/// How long a connection may take to open.
const CONNECT: Duration = Duration::from_secs(15);
/// How long a transfer may stand still before it is given up.
const STALL: Duration = Duration::from_secs(60);

/// How FTP is kept private, if it is.
#[derive(Clone, Copy, Debug, PartialEq, Eq)]
pub enum FtpTls {
    /// Plain FTP: the password and files go as they are.
    None,
    /// FTPS that starts plain and asks for TLS (AUTH TLS), usually port 21.
    Explicit,
    /// FTPS that is TLS from the start, usually port 990.
    Implicit,
}

/// Where and how to log in.
#[derive(Clone, Debug)]
pub struct FtpConfig {
    pub host: String,
    pub port: u16,
    pub user: String,
    pub password: String,
    pub tls: FtpTls,
    /// The SHA-256 of a certificate the user said to trust, as hex: a home
    /// NAS's own certificate, which this computer does not know. Only that
    /// certificate is taken; another one is refused again.
    pub pinned: Option<String>,
}

/// A connection, plain or in TLS.
enum Stream {
    Plain(TcpStream),
    Tls(Box<TlsStream<TcpStream>>),
}

impl AsyncRead for Stream {
    fn poll_read(self: Pin<&mut Self>, cx: &mut Context<'_>, buf: &mut ReadBuf<'_>) -> Poll<std::io::Result<()>> {
        match self.get_mut() {
            Stream::Plain(s) => Pin::new(s).poll_read(cx, buf),
            Stream::Tls(s) => Pin::new(s.as_mut()).poll_read(cx, buf),
        }
    }
}

impl AsyncWrite for Stream {
    fn poll_write(self: Pin<&mut Self>, cx: &mut Context<'_>, buf: &[u8]) -> Poll<std::io::Result<usize>> {
        match self.get_mut() {
            Stream::Plain(s) => Pin::new(s).poll_write(cx, buf),
            Stream::Tls(s) => Pin::new(s.as_mut()).poll_write(cx, buf),
        }
    }

    fn poll_flush(self: Pin<&mut Self>, cx: &mut Context<'_>) -> Poll<std::io::Result<()>> {
        match self.get_mut() {
            Stream::Plain(s) => Pin::new(s).poll_flush(cx),
            Stream::Tls(s) => Pin::new(s.as_mut()).poll_flush(cx),
        }
    }

    fn poll_shutdown(self: Pin<&mut Self>, cx: &mut Context<'_>) -> Poll<std::io::Result<()>> {
        match self.get_mut() {
            Stream::Plain(s) => Pin::new(s).poll_shutdown(cx),
            Stream::Tls(s) => Pin::new(s.as_mut()).poll_shutdown(cx),
        }
    }
}

/// One answer from the server: its code and its words.
#[derive(Debug)]
struct Reply {
    code: u16,
    text: String,
}

impl Reply {
    fn ok(&self) -> bool {
        (200..400).contains(&self.code)
    }
}

/// The control connection, logged in.
struct Control {
    stream: BufReader<Stream>,
    /// The server's address, for data connections: the one a passive reply
    /// names is often wrong behind a router.
    peer: IpAddr,
    /// The server can list folders in the machine-readable way (MLSD).
    mlsd: bool,
    /// The server takes EPSV, which needs no address at all.
    epsv: bool,
}

pub struct FtpFs {
    config: FtpConfig,
    tls: Option<Arc<ClientConfig>>,
    /// What the TLS check saw: the certificate's SHA-256, when it was not
    /// trusted.
    checked: Option<Arc<CertCheck>>,
    control: Mutex<Option<Control>>,
    home: String,
}

fn conn(err: impl std::fmt::Display) -> GatewayError {
    GatewayError::Connection(err.to_string())
}

fn io(err: std::io::Error) -> GatewayError {
    GatewayError::Io(err.to_string())
}

/// What a refusal from the server means, in a few words.
fn refused(reply: &Reply, doing: &str) -> GatewayError {
    match reply.code {
        530 => GatewayError::AuthFailed("the FTP server".into()),
        550 if reply.text.to_lowercase().contains("permission") || reply.text.to_lowercase().contains("denied") => GatewayError::PermissionDenied,
        553 => GatewayError::PermissionDenied,
        _ => GatewayError::Transfer(format!("{doing}: the server said {} {}", reply.code, reply.text.trim())),
    }
}

impl FtpFs {
    /// Logs in, and finds the folder it starts in.
    pub async fn connect(config: FtpConfig) -> Result<Self, GatewayError> {
        let (tls, checked) = match config.tls {
            FtpTls::None => (None, None),
            _ => {
                let (tls, check) = tls_config(config.pinned.clone())?;
                (Some(Arc::new(tls)), Some(check))
            }
        };
        let mut fs = Self { config, tls, checked, control: Mutex::new(None), home: "/".into() };
        let mut control = fs.open().await?;
        let pwd = command(&mut control, "PWD").await?;
        fs.home = quoted(&pwd.text).unwrap_or_else(|| "/".into());
        *fs.control.get_mut() = Some(control);
        Ok(fs)
    }

    async fn open(&self) -> Result<Control, GatewayError> {
        let c = &self.config;
        let tcp = tokio::time::timeout(CONNECT, TcpStream::connect((c.host.as_str(), c.port)))
            .await
            .map_err(|_| conn(format!("{}:{} did not answer in time", c.host, c.port)))?
            .map_err(|err| conn(format!("could not reach {}:{}: {err}", c.host, c.port)))?;
        let peer = tcp.peer_addr().map_err(io)?.ip();
        let stream = if c.tls == FtpTls::Implicit { Stream::Tls(Box::new(self.handshake(tcp).await?)) } else { Stream::Plain(tcp) };
        let mut control = Control { stream: BufReader::new(stream), peer, mlsd: false, epsv: true };
        let hello = read_reply(&mut control).await?;
        if !hello.ok() {
            return Err(conn(format!("the server said {} {}", hello.code, hello.text.trim())));
        }
        if c.tls == FtpTls::Explicit {
            let auth = command(&mut control, "AUTH TLS").await?;
            if auth.code != 234 {
                return Err(conn("the server does not take FTPS (AUTH TLS). Pick plain FTP, or FTPS from the start on port 990."));
            }
            let Stream::Plain(tcp) = control.stream.into_inner() else { unreachable!("explicit TLS starts plain") };
            control.stream = BufReader::new(Stream::Tls(Box::new(self.handshake(tcp).await?)));
        }
        if c.tls != FtpTls::None {
            // Files go in TLS too.
            command(&mut control, "PBSZ 0").await?;
            let prot = command(&mut control, "PROT P").await?;
            if !prot.ok() {
                return Err(refused(&prot, "Keeping files private"));
            }
        }
        let user = command(&mut control, &format!("USER {}", c.user)).await?;
        let logged = if user.code == 331 { command(&mut control, &format!("PASS {}", c.password)).await? } else { user };
        if logged.code != 230 && logged.code != 202 {
            return Err(if logged.code == 530 { GatewayError::AuthFailed(c.user.clone()) } else { refused(&logged, "Logging in") });
        }
        // Binary always: text mode changes line ends in files.
        command(&mut control, "TYPE I").await?;
        let _ = command(&mut control, "OPTS UTF8 ON").await;
        let feat = command(&mut control, "FEAT").await?;
        control.mlsd = feat.ok() && feat.text.lines().any(|line| line.trim().to_uppercase().starts_with("MLST"));
        Ok(control)
    }

    async fn handshake(&self, tcp: TcpStream) -> Result<TlsStream<TcpStream>, GatewayError> {
        let config = self.tls.clone().ok_or_else(|| conn("TLS is not set up"))?;
        let name = ServerName::try_from(self.config.host.clone()).map_err(|_| conn(format!("\u{201c}{}\u{201d} is not a host name", self.config.host)))?;
        tokio::time::timeout(CONNECT, TlsConnector::from(config).connect(name, tcp))
            .await
            .map_err(|_| conn("the TLS handshake took too long"))?
            .map_err(|err| {
                // A certificate this computer does not trust: its fingerprint
                // goes back, so the user can say to trust it.
                if let Some(seen) = self.checked.as_ref().and_then(|check| check.untrusted.lock().ok().and_then(|mut seen| seen.take())) {
                    return GatewayError::CertificateUntrusted(seen);
                }
                conn(format!("the TLS handshake failed: {err}"))
            })
    }

    /// Runs `work` on the control connection, logging in again once when the
    /// server has dropped an idle connection.
    async fn with<T>(&self, work: impl for<'a> Fn(&'a mut Control, &'a FtpFs) -> Pin<Box<dyn Future<Output = Result<T, GatewayError>> + Send + 'a>>) -> Result<T, GatewayError> {
        let mut slot = self.control.lock().await;
        if slot.is_none() {
            *slot = Some(self.open().await?);
        }
        let first = work(slot.as_mut().expect("just opened"), self).await;
        match first {
            Err(GatewayError::Connection(_) | GatewayError::Io(_)) => {
                *slot = Some(self.open().await?);
                work(slot.as_mut().expect("just opened"), self).await
            }
            other => other,
        }
    }

    /// Opens a data connection, in passive mode.
    async fn data(&self, control: &mut Control) -> Result<Stream, GatewayError> {
        let port = if control.epsv {
            let reply = command(control, "EPSV").await?;
            if reply.code == 229 {
                epsv_port(&reply.text)
            } else {
                control.epsv = false;
                None
            }
        } else {
            None
        };
        let port = match port {
            Some(port) => port,
            None => {
                let reply = command(control, "PASV").await?;
                if reply.code != 227 {
                    return Err(refused(&reply, "Opening a data connection"));
                }
                pasv_port(&reply.text).ok_or_else(|| conn("the server's passive reply could not be read"))?
            }
        };
        let tcp = tokio::time::timeout(CONNECT, TcpStream::connect((control.peer, port)))
            .await
            .map_err(|_| conn("the data connection did not open in time"))?
            .map_err(|err| conn(format!("the data connection failed: {err}")))?;
        Ok(if self.config.tls == FtpTls::None { Stream::Plain(tcp) } else { Stream::Tls(Box::new(self.handshake(tcp).await?)) })
    }

    /// Sends a command that moves data, and reads or writes the data.
    async fn transfer(&self, control: &mut Control, line: &str, mut payload: Payload<'_>) -> Result<(), GatewayError> {
        let mut data = self.data(control).await?;
        let start = command(control, line).await?;
        if start.code != 125 && start.code != 150 {
            return Err(refused(&start, line.split(' ').next().unwrap_or(line)));
        }
        let moved: Result<(), GatewayError> = async {
            match &mut payload {
                Payload::Into(out, limit) => {
                    let mut buf = vec![0u8; 64 * 1024];
                    loop {
                        let n = tokio::time::timeout(STALL, data.read(&mut buf)).await.map_err(|_| conn("the transfer stood still"))?.map_err(io)?;
                        if n == 0 {
                            break;
                        }
                        if out.len() as u64 + n as u64 > *limit {
                            return Err(GatewayError::Transfer("the file is too big to open here".into()));
                        }
                        out.extend_from_slice(&buf[..n]);
                    }
                }
                Payload::ToFile(file, progress) => {
                    let mut buf = vec![0u8; 256 * 1024];
                    let mut done = 0u64;
                    loop {
                        let n = tokio::time::timeout(STALL, data.read(&mut buf)).await.map_err(|_| conn("the transfer stood still"))?.map_err(io)?;
                        if n == 0 {
                            break;
                        }
                        file.write_all(&buf[..n]).await.map_err(io)?;
                        done += n as u64;
                        if !progress(done) {
                            return Err(GatewayError::Cancelled);
                        }
                    }
                    file.flush().await.map_err(io)?;
                }
                Payload::From(bytes) => data.write_all(bytes).await.map_err(io)?,
                Payload::FromFile(file, progress) => {
                    let mut buf = vec![0u8; 256 * 1024];
                    let mut done = 0u64;
                    loop {
                        let n = file.read(&mut buf).await.map_err(io)?;
                        if n == 0 {
                            break;
                        }
                        tokio::time::timeout(STALL, data.write_all(&buf[..n])).await.map_err(|_| conn("the transfer stood still"))?.map_err(io)?;
                        done += n as u64;
                        if !progress(done) {
                            return Err(GatewayError::Cancelled);
                        }
                    }
                }
            }
            Ok(())
        }
        .await;
        // The end of the data is the end of the file: close it, then the
        // server says how it went. It is read even when the transfer was
        // stopped, so the next answer is the next command's.
        let _ = data.shutdown().await;
        drop(data);
        let done = read_reply(control).await;
        moved?;
        let done = done?;
        if !done.ok() {
            return Err(refused(&done, "The transfer"));
        }
        Ok(())
    }

    async fn list_in(&self, control: &mut Control, path: &str) -> Result<Vec<RemoteEntry>, GatewayError> {
        let mut raw = Vec::new();
        if control.mlsd {
            self.transfer(control, &format!("MLSD {path}"), Payload::Into(&mut raw, u64::MAX)).await?;
            let text = String::from_utf8_lossy(&raw);
            return Ok(text.lines().filter_map(|line| parse_mlsd(line, path)).collect());
        }
        // LIST -a shows hidden files on most servers; a server that takes it
        // for a name says so, and plain LIST is tried.
        if self.transfer(control, &format!("LIST -a {path}"), Payload::Into(&mut raw, u64::MAX)).await.is_err() {
            raw.clear();
            self.transfer(control, &format!("LIST {path}"), Payload::Into(&mut raw, u64::MAX)).await?;
        }
        let text = String::from_utf8_lossy(&raw);
        Ok(text.lines().filter_map(|line| parse_list(line, path)).collect())
    }
}

/// What a transfer moves.
enum Payload<'a> {
    Into(&'a mut Vec<u8>, u64),
    ToFile(&'a mut tokio::fs::File, Progress),
    From(&'a [u8]),
    FromFile(&'a mut tokio::fs::File, Progress),
}

use std::future::Future;

#[async_trait]
impl RemoteFs for FtpFs {
    async fn home(&self) -> Result<String, GatewayError> {
        Ok(self.home.clone())
    }

    async fn list(&self, path: &str) -> Result<Vec<RemoteEntry>, GatewayError> {
        let path = path.to_owned();
        self.with(move |c, fs| {
            let path = path.clone();
            Box::pin(async move { fs.list_in(c, &path).await })
        })
        .await
    }

    async fn mkdir(&self, path: &str) -> Result<(), GatewayError> {
        simple(self, format!("MKD {path}"), "Making the folder").await
    }

    async fn rename(&self, from: &str, to: &str) -> Result<(), GatewayError> {
        let (from, to) = (from.to_owned(), to.to_owned());
        self.with(move |c, _| {
            let (from, to) = (from.clone(), to.clone());
            Box::pin(async move {
                let first = command(c, &format!("RNFR {from}")).await?;
                if first.code != 350 {
                    return Err(refused(&first, "Renaming"));
                }
                let second = command(c, &format!("RNTO {to}")).await?;
                if !second.ok() {
                    return Err(refused(&second, "Renaming"));
                }
                Ok(())
            })
        })
        .await
    }

    async fn remove(&self, path: &str, is_dir: bool) -> Result<(), GatewayError> {
        let path = path.to_owned();
        self.with(move |c, fs| {
            let path = path.clone();
            Box::pin(async move { remove_in(fs, c, &path, is_dir, 0).await })
        })
        .await
    }

    async fn download(&self, remote: &str, local: &Path) -> Result<(), GatewayError> {
        self.download_with(remote, local, Arc::new(|_| true)).await
    }

    async fn upload(&self, local: &Path, remote: &str) -> Result<(), GatewayError> {
        self.upload_with(local, remote, Arc::new(|_| true)).await
    }

    async fn download_with(&self, remote: &str, local: &Path, progress: Progress) -> Result<(), GatewayError> {
        let (remote, local) = (remote.to_owned(), local.to_owned());
        self.with(move |c, fs| {
            let (remote, local, progress) = (remote.clone(), local.clone(), progress.clone());
            Box::pin(async move {
                let mut file = tokio::fs::File::create(&local).await.map_err(io)?;
                fs.transfer(c, &format!("RETR {remote}"), Payload::ToFile(&mut file, progress)).await
            })
        })
        .await
    }

    async fn upload_with(&self, local: &Path, remote: &str, progress: Progress) -> Result<(), GatewayError> {
        let (remote, local) = (remote.to_owned(), local.to_owned());
        self.with(move |c, fs| {
            let (remote, local, progress) = (remote.clone(), local.clone(), progress.clone());
            Box::pin(async move {
                let mut file = tokio::fs::File::open(&local).await.map_err(io)?;
                fs.transfer(c, &format!("STOR {remote}"), Payload::FromFile(&mut file, progress)).await
            })
        })
        .await
    }

    async fn chmod(&self, path: &str, mode: u32) -> Result<(), GatewayError> {
        // Most Unix servers take it; others say they don't know it.
        simple(self, format!("SITE CHMOD {:o} {path}", mode & 0o7777), "Changing permissions").await
    }

    async fn stat(&self, path: &str) -> Result<RemoteEntry, GatewayError> {
        let path = path.to_owned();
        self.with(move |c, fs| {
            let path = path.clone();
            Box::pin(async move { stat_in(fs, c, &path).await })
        })
        .await
    }

    async fn read(&self, path: &str, limit: u64) -> Result<Vec<u8>, GatewayError> {
        let path = path.to_owned();
        self.with(move |c, fs| {
            let path = path.clone();
            Box::pin(async move {
                let mut out = Vec::new();
                fs.transfer(c, &format!("RETR {path}"), Payload::Into(&mut out, limit)).await?;
                Ok(out)
            })
        })
        .await
    }

    async fn write(&self, path: &str, data: &[u8]) -> Result<(), GatewayError> {
        let (path, data) = (path.to_owned(), data.to_vec());
        self.with(move |c, fs| {
            let (path, data) = (path.clone(), data.clone());
            Box::pin(async move { fs.transfer(c, &format!("STOR {path}"), Payload::From(&data)).await })
        })
        .await
    }

    async fn close(&self) {
        if let Some(mut control) = self.control.lock().await.take() {
            let _ = tokio::time::timeout(Duration::from_secs(2), command(&mut control, "QUIT")).await;
        }
    }
}

async fn simple(fs: &FtpFs, line: String, doing: &'static str) -> Result<(), GatewayError> {
    fs.with(move |c, _| {
        let line = line.clone();
        Box::pin(async move {
            let reply = command(c, &line).await?;
            if !reply.ok() {
                return Err(refused(&reply, doing));
            }
            Ok(())
        })
    })
    .await
}

/// Takes a file away, or a folder with all that is in it.
fn remove_in<'a>(fs: &'a FtpFs, c: &'a mut Control, path: &'a str, is_dir: bool, depth: usize) -> Pin<Box<dyn Future<Output = Result<(), GatewayError>> + Send + 'a>> {
    Box::pin(async move {
        if !is_dir {
            let reply = command(c, &format!("DELE {path}")).await?;
            return if reply.ok() { Ok(()) } else { Err(refused(&reply, "Deleting")) };
        }
        if depth > 32 {
            return Err(GatewayError::Transfer("the folder goes too deep to delete".into()));
        }
        for entry in fs.list_in(c, path).await? {
            if entry.name == "." || entry.name == ".." {
                continue;
            }
            remove_in(fs, c, &entry.path, entry.is_dir && !entry.is_symlink, depth + 1).await?;
        }
        let reply = command(c, &format!("RMD {path}")).await?;
        if reply.ok() { Ok(()) } else { Err(refused(&reply, "Deleting the folder")) }
    })
}

/// What is at `path`: asked with MLST where the server has it, or found in
/// its folder's list.
async fn stat_in(fs: &FtpFs, c: &mut Control, path: &str) -> Result<RemoteEntry, GatewayError> {
    let parent = parent_of(path);
    if c.mlsd {
        let reply = command(c, &format!("MLST {path}")).await?;
        if reply.code == 250 {
            // The facts are on the line that starts with a space.
            if let Some(entry) = reply.text.lines().map(str::trim_start).find_map(|line| parse_mlsd(line, &parent)) {
                return Ok(RemoteEntry { path: path.to_owned(), ..entry });
            }
        }
        if reply.code == 550 {
            return Err(GatewayError::Transfer(format!("{path} is not there")));
        }
    }
    if path == "/" || path.is_empty() {
        return Ok(RemoteEntry { name: "/".into(), path: "/".into(), is_dir: true, is_symlink: false, size: 0, modified_at: None, permissions: None, owner: None });
    }
    let name = path.trim_end_matches('/').rsplit('/').next().unwrap_or(path).to_owned();
    fs.list_in(c, &parent)
        .await?
        .into_iter()
        .find(|entry| entry.name == name)
        .ok_or_else(|| GatewayError::Transfer(format!("{path} is not there")))
}

fn parent_of(path: &str) -> String {
    let trimmed = path.trim_end_matches('/');
    match trimmed.rfind('/') {
        Some(0) | None => "/".into(),
        Some(at) => trimmed[..at].to_owned(),
    }
}

fn join(dir: &str, name: &str) -> String {
    if dir.ends_with('/') { format!("{dir}{name}") } else { format!("{dir}/{name}") }
}

async fn command(c: &mut Control, line: &str) -> Result<Reply, GatewayError> {
    let stream = c.stream.get_mut();
    stream.write_all(format!("{line}\r\n").as_bytes()).await.map_err(|err| conn(format!("the server closed the connection: {err}")))?;
    stream.flush().await.map_err(io)?;
    read_reply(c).await
}

/// Reads one answer, all of its lines: "123-…" lines go on until "123 …".
async fn read_reply(c: &mut Control) -> Result<Reply, GatewayError> {
    let mut text = String::new();
    let mut code: Option<String> = None;
    loop {
        let mut line = String::new();
        let n = tokio::time::timeout(ANSWER, c.stream.read_line(&mut line))
            .await
            .map_err(|_| conn("the server did not answer in time"))?
            .map_err(|err| conn(format!("the connection broke: {err}")))?;
        if n == 0 {
            return Err(conn("the server closed the connection"));
        }
        let trimmed = line.trim_end_matches(['\r', '\n']);
        let head = trimmed.get(..3).unwrap_or("");
        let digits = head.len() == 3 && head.chars().all(|ch| ch.is_ascii_digit());
        match &code {
            None if digits => {
                text.push_str(trimmed.get(4..).unwrap_or(""));
                if trimmed.as_bytes().get(3) == Some(&b'-') {
                    code = Some(head.to_owned());
                    text.push('\n');
                } else {
                    return Ok(Reply { code: head.parse().unwrap_or(0), text });
                }
            }
            Some(open) if digits && head == open && trimmed.as_bytes().get(3) == Some(&b' ') => {
                text.push_str(trimmed.get(4..).unwrap_or(""));
                return Ok(Reply { code: head.parse().unwrap_or(0), text });
            }
            Some(_) => {
                text.push_str(trimmed);
                text.push('\n');
            }
            None => return Err(conn(format!("the server's answer could not be read: {trimmed}"))),
        }
    }
}

/// The folder in a PWD answer: `257 "/home/sam" is the current directory`.
fn quoted(text: &str) -> Option<String> {
    let start = text.find('"')? + 1;
    let mut out = String::new();
    let mut chars = text[start..].chars().peekable();
    while let Some(ch) = chars.next() {
        if ch == '"' {
            // A doubled quote is a quote in the name.
            if chars.peek() == Some(&'"') {
                chars.next();
                out.push('"');
                continue;
            }
            return Some(out);
        }
        out.push(ch);
    }
    None
}

/// The port in `229 Entering Extended Passive Mode (|||6446|)`.
fn epsv_port(text: &str) -> Option<u16> {
    let inside = text.split('(').nth(1)?.split(')').next()?;
    let delim = inside.chars().next()?;
    inside.split(delim).nth(3)?.parse().ok()
}

/// The port in `227 Entering Passive Mode (192,168,1,2,19,137)`.
fn pasv_port(text: &str) -> Option<u16> {
    let start = text.find(|ch: char| ch.is_ascii_digit())?;
    let nums: Vec<u16> = text[start..]
        .split(|ch: char| !ch.is_ascii_digit())
        .filter(|part| !part.is_empty())
        .take(6)
        .filter_map(|part| part.parse().ok())
        .collect();
    (nums.len() == 6).then(|| nums[4] * 256 + nums[5])
}

/// One line of an MLSD listing: `type=dir;size=0;modify=20240102030405; name`.
fn parse_mlsd(line: &str, dir: &str) -> Option<RemoteEntry> {
    let (facts, name) = line.split_once(' ')?;
    if name.is_empty() {
        return None;
    }
    let mut kind = "";
    let mut size = 0;
    let mut modified_at = None;
    let mut permissions = None;
    let (mut user, mut group) = (None, None);
    for fact in facts.split(';') {
        let Some((key, value)) = fact.split_once('=') else { continue };
        match key.to_lowercase().as_str() {
            "type" => kind = value,
            "size" => size = value.parse().unwrap_or(0),
            "modify" => modified_at = mlsd_time(value),
            "unix.mode" => permissions = Some(value.to_owned()),
            "unix.owner" | "unix.uid" if user.is_none() || key.eq_ignore_ascii_case("unix.owner") => user = Some(value.to_owned()),
            "unix.group" | "unix.gid" if group.is_none() || key.eq_ignore_ascii_case("unix.group") => group = Some(value.to_owned()),
            _ => {}
        }
    }
    let kind = kind.to_lowercase();
    if kind == "cdir" || kind == "pdir" || name == "." || name == ".." {
        return None;
    }
    let is_symlink = kind.starts_with("os.unix=slink") || kind.starts_with("os.unix=symlink");
    let owner = match (user, group) {
        (Some(user), Some(group)) => Some(format!("{user} {group}")),
        (one, other) => one.or(other),
    };
    Some(RemoteEntry { name: name.to_owned(), path: join(dir, name), is_dir: kind == "dir" || kind.contains("slink:dir"), is_symlink, size, modified_at, permissions, owner })
}

/// `20240102030405` as milliseconds since 1970, in UTC, as SFTP gives times.
fn mlsd_time(value: &str) -> Option<i64> {
    let digits = value.get(..14)?;
    let n = |range: std::ops::Range<usize>| digits.get(range).and_then(|part| part.parse::<i64>().ok());
    days_secs(n(0..4)?, n(4..6)?, n(6..8)?, n(8..10)?, n(10..12)?, n(12..14)?).map(|secs| secs * 1000)
}

/// Seconds since 1970 for a date and time in UTC.
fn days_secs(year: i64, month: i64, day: i64, hour: i64, min: i64, sec: i64) -> Option<i64> {
    if !(1..=12).contains(&month) || !(1..=31).contains(&day) {
        return None;
    }
    // Days from civil, after Howard Hinnant.
    let y = if month <= 2 { year - 1 } else { year };
    let era = if y >= 0 { y } else { y - 399 } / 400;
    let yoe = y - era * 400;
    let mp = (month + 9) % 12;
    let doy = (153 * mp + 2) / 5 + day - 1;
    let doe = yoe * 365 + yoe / 4 - yoe / 100 + doy;
    let days = era * 146_097 + doe - 719_468;
    Some(days * 86_400 + hour * 3600 + min * 60 + sec)
}

/// One line of a LIST listing, as `ls -l` writes it, or as Windows servers do.
fn parse_list(line: &str, dir: &str) -> Option<RemoteEntry> {
    let line = line.trim_end();
    if line.is_empty() || line.starts_with("total ") {
        return None;
    }
    // Windows: `01-02-24  03:04PM       <DIR>          name`
    if line.as_bytes().first().is_some_and(u8::is_ascii_digit) {
        let mut rest = line;
        let mut fields = Vec::with_capacity(3);
        for _ in 0..3 {
            rest = rest.trim_start();
            let end = rest.find(char::is_whitespace)?;
            fields.push(&rest[..end]);
            rest = &rest[end..];
        }
        let name = rest.trim().to_owned();
        if name.is_empty() {
            return None;
        }
        let is_dir = fields[2].eq_ignore_ascii_case("<DIR>");
        return Some(RemoteEntry { path: join(dir, &name), name, is_dir, is_symlink: false, size: fields[2].parse().unwrap_or(0), modified_at: None, permissions: None, owner: None });
    }
    // Unix: `drwxr-xr-x  2 sam staff  4096 Jan  2 03:04 name -> target`
    let mut fields = line.split_whitespace();
    let mode = fields.next()?;
    let kind = mode.chars().next()?;
    if !"-dlbcps".contains(kind) {
        return None;
    }
    // links, owner, group, size, month, day, year or time, then the name.
    let rest: Vec<&str> = fields.collect();
    if rest.len() < 7 {
        return None;
    }
    let size = rest[3].parse().unwrap_or(0);
    // The name is what follows the eighth field, spaces and all.
    let mut seen = 0;
    let mut start = None;
    let mut in_field = false;
    for (at, ch) in line.char_indices() {
        if ch.is_whitespace() {
            in_field = false;
        } else if !in_field {
            in_field = true;
            seen += 1;
            if seen == 9 {
                start = Some(at);
                break;
            }
        }
    }
    let mut name = line[start?..].to_owned();
    let is_symlink = kind == 'l';
    if is_symlink && let Some((before, _)) = name.split_once(" -> ") {
        name = before.to_owned();
    }
    if name == "." || name == ".." {
        return None;
    }
    Some(RemoteEntry {
        path: join(dir, &name),
        name,
        is_dir: kind == 'd',
        is_symlink,
        size,
        modified_at: None,
        permissions: Some(mode.get(1..).unwrap_or("").to_owned()),
        owner: Some(format!("{} {}", rest[1], rest[2])),
    })
}

/// TLS that checks the server's certificate against this computer's trust,
/// or against the one certificate the user said to trust.
fn tls_config(pinned: Option<String>) -> Result<(ClientConfig, Arc<CertCheck>), GatewayError> {
    let provider = Arc::new(rustls::crypto::aws_lc_rs::default_provider());
    let set_up = |err: rustls::Error| conn(format!("could not set up TLS: {err}"));
    let inner = Arc::new(rustls_platform_verifier::Verifier::new(provider.clone()).map_err(set_up)?);
    let check = Arc::new(CertCheck { inner, pinned: pinned.map(|pin| pin.to_lowercase().replace(':', "")), untrusted: std::sync::Mutex::new(None) });
    let mut config = ClientConfig::builder_with_provider(provider)
        .with_safe_default_protocol_versions()
        .map_err(set_up)?
        .dangerous()
        .with_custom_certificate_verifier(check.clone())
        .with_no_client_auth();
    // Data connections take up the control connection's TLS session, as
    // many servers ask.
    config.resumption = rustls::client::Resumption::default();
    Ok((config, check))
}

/// The SHA-256 of a certificate, as hex.
pub fn fingerprint(der: &[u8]) -> String {
    use sha2::Digest as _;
    sha2::Sha256::digest(der).iter().map(|b| format!("{b:02x}")).collect()
}

/// Checks the server's certificate the way this computer does. When that
/// fails, the one certificate the user pinned is still taken, and any
/// other is refused with its fingerprint, to ask about.
#[derive(Debug)]
struct CertCheck {
    inner: Arc<rustls_platform_verifier::Verifier>,
    pinned: Option<String>,
    untrusted: std::sync::Mutex<Option<String>>,
}

impl ServerCertVerifier for CertCheck {
    fn verify_server_cert(
        &self,
        end_entity: &CertificateDer<'_>,
        intermediates: &[CertificateDer<'_>],
        server_name: &ServerName<'_>,
        ocsp: &[u8],
        now: UnixTime,
    ) -> Result<ServerCertVerified, rustls::Error> {
        match self.inner.verify_server_cert(end_entity, intermediates, server_name, ocsp, now) {
            Ok(ok) => Ok(ok),
            Err(err) => {
                let seen = fingerprint(end_entity.as_ref());
                if self.pinned.as_deref() == Some(seen.as_str()) {
                    return Ok(ServerCertVerified::assertion());
                }
                if let Ok(mut untrusted) = self.untrusted.lock() {
                    *untrusted = Some(seen);
                }
                Err(err)
            }
        }
    }

    fn verify_tls12_signature(&self, message: &[u8], cert: &CertificateDer<'_>, dss: &DigitallySignedStruct) -> Result<HandshakeSignatureValid, rustls::Error> {
        self.inner.verify_tls12_signature(message, cert, dss)
    }

    fn verify_tls13_signature(&self, message: &[u8], cert: &CertificateDer<'_>, dss: &DigitallySignedStruct) -> Result<HandshakeSignatureValid, rustls::Error> {
        self.inner.verify_tls13_signature(message, cert, dss)
    }

    fn supported_verify_schemes(&self) -> Vec<SignatureScheme> {
        self.inner.supported_verify_schemes()
    }
}

/// Opens FTP servers' files for the app.
pub struct FtpConnector;

#[async_trait]
impl somme_application::ports::FtpGateway for FtpConnector {
    async fn open(&self, target: somme_application::ports::FtpTarget) -> Result<Arc<dyn RemoteFs>, GatewayError> {
        use somme_application::ports::FtpSecurity;
        let config = FtpConfig {
            host: target.host,
            port: target.port,
            user: target.username,
            password: target.password.to_string(),
            tls: match target.security {
                FtpSecurity::None => FtpTls::None,
                FtpSecurity::Explicit => FtpTls::Explicit,
                FtpSecurity::Implicit => FtpTls::Implicit,
            },
            pinned: target.pinned,
        };
        Ok(Arc::new(FtpFs::connect(config).await?))
    }
}

#[cfg(test)]
mod tests {
    use super::*;

    #[test]
    fn answers_are_read_line_by_line() {
        assert_eq!(epsv_port("Entering Extended Passive Mode (|||6446|)"), Some(6446));
        assert_eq!(pasv_port("Entering Passive Mode (192,168,1,2,19,137)."), Some(19 * 256 + 137));
        assert_eq!(quoted(r#""/home/sam" is the current directory"#).as_deref(), Some("/home/sam"));
        assert_eq!(quoted(r#""/odd""name" here"#).as_deref(), Some("/odd\"name"));
        assert_eq!(parent_of("/a/b/c.txt"), "/a/b");
        assert_eq!(parent_of("/a"), "/");
    }

    #[test]
    fn machine_readable_lists_are_read() {
        let file = parse_mlsd("type=file;size=1234;modify=20240102030405;unix.mode=0644; notes final.txt", "/home/sam").unwrap();
        assert_eq!(file.name, "notes final.txt");
        assert_eq!(file.path, "/home/sam/notes final.txt");
        assert!(!file.is_dir);
        assert_eq!(file.size, 1234);
        assert_eq!(file.modified_at, Some(1_704_164_645_000));
        let dir = parse_mlsd("type=dir;modify=20240102030405; src", "/").unwrap();
        assert!(dir.is_dir);
        assert_eq!(dir.path, "/src");
        assert!(parse_mlsd("type=cdir; .", "/").is_none());
        assert!(parse_mlsd("type=pdir; ..", "/").is_none());
    }

    #[test]
    fn unix_and_windows_lists_are_read() {
        let file = parse_list("-rw-r--r--   1 sam  staff   4096 Jan  2 03:04 my notes.txt", "/srv").unwrap();
        assert_eq!(file.name, "my notes.txt");
        assert_eq!(file.size, 4096);
        assert!(!file.is_dir);
        let dir = parse_list("drwxr-xr-x   2 sam  staff     64 Mar 10  2023 src", "/srv").unwrap();
        assert!(dir.is_dir);
        let link = parse_list("lrwxr-xr-x   1 sam  staff     11 Jan  2 03:04 latest -> releases/v2", "/srv").unwrap();
        assert!(link.is_symlink);
        assert_eq!(link.name, "latest");
        assert!(parse_list("total 12", "/srv").is_none());
        assert!(parse_list("drwxr-xr-x   2 sam  staff     64 Mar 10  2023 .", "/srv").is_none());
        let win_dir = parse_list("01-02-24  03:04PM       <DIR>          Program Files", "C:").unwrap();
        assert!(win_dir.is_dir);
        assert_eq!(win_dir.name, "Program Files");
        let win_file = parse_list("01-02-24  03:04PM                 1234 notes.txt", "/").unwrap();
        assert_eq!(win_file.size, 1234);
        assert_eq!(win_file.name, "notes.txt");
    }
}
