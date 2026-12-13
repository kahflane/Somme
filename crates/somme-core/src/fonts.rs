//! Somme carries its own fixed-width font, JetBrains Mono, so terminals and
//! code line up on any computer. The app loads the font files; this is only
//! the name settings use for it.

pub const BUNDLED: &str = "JetBrains Mono";

/// The fixed-width fonts on this computer, and the bundled one, by name.
/// Reading them all takes a moment, so call it off the main thread.
pub fn monospace() -> Vec<String> {
    let mut db = fontdb::Database::new();
    db.load_system_fonts();
    let mut names: Vec<String> = db
        .faces()
        .filter(|face| face.monospaced)
        .filter_map(|face| face.families.first().map(|(name, _)| name.clone()))
        .filter(|name| !name.starts_with('.') && !name.contains("Bitmap"))
        .collect();
    names.push(BUNDLED.to_owned());
    names.sort_by_key(|name| name.to_lowercase());
    names.dedup();
    names
}

#[cfg(test)]
mod tests {
    use super::*;

    #[test]
    fn the_bundled_font_is_always_listed_once() {
        let names = monospace();
        assert_eq!(names.iter().filter(|name| *name == BUNDLED).count(), 1);
        let mut sorted = names.clone();
        sorted.sort_by_key(|name| name.to_lowercase());
        assert_eq!(names, sorted);
    }
}
