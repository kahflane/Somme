//! The asking side: a terminal here whose shell runs on another computer.

use std::str::FromStr;
use std::sync::Arc;
use std::time::Duration;

use async_trait::async_trait;
use iroh::EndpointId;
use iroh::endpoint::{Connection, SendStream};
use somme_application::ports::{DeviceGateway, GatewayError, OutputSink, RemoteFs, TermSize, Terminal};
use tokio::sync::mpsc;
use tokio::time::timeout;

use super::files::DeviceFiles;
use super::wire::{self, Answer, Hello, Kind, Size};
use super::{DIAL_TIME, Devices};

/// How long the other computer may take to answer, the person there
/// clicking Allow included.
const ANSWER_TIME: Duration = Duration::from_secs(330);

enum Up {
    Keys(Vec<u8>),
    Size(Size),
}

struct DeviceTerminal {
    up: mpsc::UnboundedSender<Up>,
    link: Connection,
    hooks: bool,
    /// None when the other computer is on a Somme that doesn't share them.
    files: Option<Arc<DeviceFiles>>,
}

#[async_trait]
impl Terminal for DeviceTerminal {
    async fn write(&self, data: &[u8]) -> Result<(), GatewayError> {
        self.up
            .send(Up::Keys(data.to_vec()))
            .map_err(|_| GatewayError::Session("the terminal is closed".into()))
    }

    async fn resize(&self, size: TermSize) -> Result<(), GatewayError> {
        let size = Size {
            cols: size.cols,
            rows: size.rows,
        };
        self.up
            .send(Up::Size(size))
            .map_err(|_| GatewayError::Session("the terminal is closed".into()))
    }

    async fn close(&self) {
        self.link.close(0u32.into(), b"closed");
    }

    fn has_hooks(&self) -> bool {
        self.hooks
    }

    async fn files(&self) -> Option<Arc<dyn RemoteFs>> {
        self.files.clone().map(|files| files as Arc<dyn RemoteFs>)
    }
}

#[async_trait]
impl DeviceGateway for Devices {
    async fn shell(
        &self,
        device: &str,
        size: TermSize,
        marks: Option<&str>,
        sink: Arc<dyn OutputSink>,
    ) -> Result<Arc<dyn Terminal>, GatewayError> {
        let fail = |why: String| GatewayError::Connection(why);
        // Only to a computer whose seal opened here, so a name written into
        // the account by someone else leads nowhere.
        let known = self
            .known(device)
            .ok_or_else(|| fail("this computer isn't one of yours, or its list hasn't synced here yet".into()))?;
        let id = EndpointId::from_str(device).map_err(|_| fail("this computer's id is broken".into()))?;
        let me = self
            .me()
            .ok_or_else(|| fail("Somme has closed".into()))?;
        let endpoint = me.endpoint().await.map_err(|err| fail(err.to_string()))?;
        let address = self.addresses.lock().get(&id).cloned();
        let dialed = match address {
            Some(address) => timeout(DIAL_TIME, endpoint.connect(address, wire::ALPN)).await,
            None => timeout(DIAL_TIME, endpoint.connect(id, wire::ALPN)).await,
        };
        let not_there = || {
            fail(format!(
                "{} didn't answer. Somme has to be open there, signed in to the same account.",
                known.name
            ))
        };
        let link = dialed.map_err(|_| not_there())?.map_err(|_| not_there())?;
        let (mut send, mut recv) = link.open_bi().await.map_err(|_| not_there())?;
        let hello = Hello {
            cols: size.cols,
            rows: size.rows,
            marks: marks.map(ToOwned::to_owned),
        };
        let lost = |_| fail(format!("the link to {} was lost", known.name));
        wire::write_json(&mut send, Kind::Hello, &hello).await.map_err(lost)?;
        let answer = match timeout(ANSWER_TIME, wire::read(&mut recv)).await {
            Ok(Ok(Some((Kind::Answer, body)))) => wire::json::<Answer>(&body).map_err(lost)?,
            Err(_) => return Err(fail(format!("{} didn't answer in time.", known.name))),
            _ => return Err(fail(format!("the link to {} was lost", known.name))),
        };
        let (hooks, files) = match answer {
            Answer::Yes { hooks, files } => (hooks, files.then(|| DeviceFiles::new(link.clone()))),
            Answer::No { why } => {
                link.close(0u32.into(), b"no");
                return Err(fail(why));
            }
        };

        let (up, keys) = mpsc::unbounded_channel();
        tokio::spawn(send_up(send, keys));
        let name = known.name.clone();
        tokio::spawn(async move {
            let why = loop {
                match wire::read(&mut recv).await {
                    Ok(Some((Kind::Output, bytes))) => sink.data(&bytes),
                    Ok(Some((Kind::Exit, why))) => {
                        let why = String::from_utf8_lossy(&why).trim().to_owned();
                        break (!why.is_empty()).then_some(why);
                    }
                    Ok(Some(_)) => {}
                    Ok(None) => break None,
                    Err(_) => break Some(format!("The link to {name} was lost.")),
                }
            };
            sink.closed(why);
        });
        Ok(Arc::new(DeviceTerminal { up, link, hooks, files }))
    }
}

async fn send_up(mut send: SendStream, mut keys: mpsc::UnboundedReceiver<Up>) {
    while let Some(up) = keys.recv().await {
        let sent = match up {
            Up::Keys(keys) => wire::write(&mut send, Kind::Input, &keys).await,
            Up::Size(size) => wire::write_json(&mut send, Kind::Resize, &size).await,
        };
        if sent.is_err() {
            return;
        }
    }
    let _ = send.finish();
}
