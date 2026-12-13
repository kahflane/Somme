//! Automations as the app runs them: what the engine in `somme-automation`
//! needs from Somme, the assistant that builds them, and what the app keeps
//! for them. `runner` starts runs, in the app and in the background worker.

pub mod assistant;
pub mod builder;
pub mod eval;
pub mod mcp_tools;
pub mod memory;
pub mod runner;
pub mod scheduler;
pub mod skill_install;
pub mod skills;
pub mod tools;
pub mod vault;
