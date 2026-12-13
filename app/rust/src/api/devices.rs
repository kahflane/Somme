//! The user's other computers: their terminals here, and terminals there.

use flutter_rust_bridge::frb;

use super::app::{run, ApiError};
use crate::state;

/// One of the user's other computers.
pub struct DeviceDto {
    pub id: String,
    pub name: String,
    /// `macos`, `linux` or `windows`.
    pub os: String,
    /// When Somme last ran there, in seconds since 1970.
    pub seen: i64,
}

/// A terminal another computer has open here.
pub struct VisitDto {
    pub id: u64,
    pub device: String,
    /// When it opened, in seconds since 1970.
    pub since: i64,
}

/// Everything about this computer and the others, to show at once.
pub struct DevicesDto {
    /// This computer's name, as the others see it.
    pub this_name: String,
    /// Other computers may open terminals here.
    pub allowed: bool,
    /// The other computers of this account, whose seal opened here.
    pub others: Vec<DeviceDto>,
    /// Computers that need not ask again.
    pub approved: Vec<DeviceDto>,
    pub visits: Vec<VisitDto>,
}

fn dto(device: somme_core::devices::Device) -> DeviceDto {
    DeviceDto {
        id: device.id,
        name: device.name,
        os: device.os,
        seen: device.seen,
    }
}

fn read(devices: &somme_core::devices::Devices) -> DevicesDto {
    DevicesDto {
        this_name: devices.name().to_owned(),
        allowed: devices.allowed(),
        others: devices.list().into_iter().map(dto).collect(),
        approved: devices.approved().into_iter().map(dto).collect(),
        visits: devices
            .visits()
            .into_iter()
            .map(|visit| VisitDto {
                id: visit.id,
                device: visit.device,
                since: visit.since,
            })
            .collect(),
    }
}

/// What is known now, without asking the account again.
#[frb(sync)]
pub fn devices_now() -> Result<DevicesDto, ApiError> {
    Ok(read(&state::app()?.services.devices))
}

/// Reads the account's list of computers again (it needs the vault open),
/// and writes this one down there.
pub async fn devices_refresh() -> Result<DevicesDto, ApiError> {
    let app = state::app()?;
    if state::test_mode() {
        return Ok(read(&app.services.devices));
    }
    let devices = app.services.devices.clone();
    run(async move {
        devices.refresh().await.map_err(|err| ApiError::new("failed", err.to_string()))?;
        Ok(read(&devices))
    })
    .await
}

/// Lets the user's other computers open terminals here, or stops that.
pub async fn devices_allow(allow: bool) -> Result<(), ApiError> {
    let app = state::app()?;
    if state::test_mode() {
        return Ok(());
    }
    let devices = app.services.devices.clone();
    run(async move {
        devices.set_allowed(allow).await.map_err(|err| ApiError::new("failed", err.to_string()))?;
        devices.refresh().await.map_err(|err| ApiError::new("failed", err.to_string()))
    })
    .await
}

/// Makes a computer ask again next time it opens a terminal here.
#[frb(sync)]
pub fn devices_forget(id: String) -> Result<(), ApiError> {
    state::app()?
        .services
        .devices
        .forget(&id)
        .map_err(|err| ApiError::new("failed", err.to_string()))
}

/// Ends a terminal another computer has open here.
#[frb(sync)]
pub fn devices_end_visit(id: u64) {
    if let Ok(app) = state::app() {
        app.services.devices.end_visit(id);
    }
}
