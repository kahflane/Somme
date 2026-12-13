//! Settings › Credits: the open source work the app is built from.

use flutter_rust_bridge::frb;
use somme_core::credits;

pub enum CreditKind {
    /// Fonts, icons, logos and code taken in.
    Other,
    /// A Rust crate.
    Rust,
    /// A Dart package.
    Dart,
}

pub struct CreditDto {
    pub name: String,
    /// The versions that ship, with commas between them. Empty for what
    /// is not a library.
    pub versions: String,
    /// None when it names no license: its page says.
    pub license: Option<String>,
    pub link: String,
    pub kind: CreditKind,
}

/// Everything to thank: first what is not a library, then every library
/// by name.
#[frb(sync)]
pub fn credits() -> Vec<CreditDto> {
    let mut all: Vec<CreditDto> = credits::ARTWORK
        .iter()
        .map(|(name, license, link)| CreditDto {
            name: (*name).to_owned(),
            versions: String::new(),
            license: Some((*license).to_owned()),
            link: (*link).to_owned(),
            kind: CreditKind::Other,
        })
        .collect();
    let mut libraries: Vec<CreditDto> = credits::libraries()
        .iter()
        .map(|library| (library, CreditKind::Rust))
        .chain(credits::packages().iter().map(|library| (library, CreditKind::Dart)))
        .map(|(library, kind)| CreditDto {
            name: library.name.clone(),
            versions: library.versions.join(", "),
            license: library.license.clone(),
            link: library.link.clone(),
            kind,
        })
        .collect();
    libraries.sort_by_key(|library| library.name.to_lowercase());
    all.extend(libraries);
    all
}
