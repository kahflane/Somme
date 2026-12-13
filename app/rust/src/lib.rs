//! The bridge between Somme's Rust core and its Flutter app. Everything the
//! app can ask for is in `api`; the rest keeps what the app has open.

pub mod api;
mod frb_generated;
pub mod modes;
mod state;
