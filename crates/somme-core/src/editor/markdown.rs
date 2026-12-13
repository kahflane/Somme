//! What the Markdown preview needs that is not drawing: the document's
//! top-level blocks and where each is in the text, where its images are, and
//! Mermaid diagrams turned into pictures.

use std::ops::Range;
use std::path::{Path, PathBuf};
use std::sync::{Arc, LazyLock};

use base64::Engine as _;
use markdown::mdast::Node;
use resvg::{tiny_skia, usvg};

/// The most read of one image.
pub const IMAGE_LIMIT: u64 = 20 * 1024 * 1024;

/// One top-level piece of the document: a paragraph, a list, a table, a
/// code block, and so on.
#[derive(Clone, Debug, PartialEq)]
pub struct Block {
    /// Where it is in the file, in bytes.
    pub range: Range<usize>,
    pub kind: Kind,
}

#[derive(Clone, Debug, PartialEq)]
pub enum Kind {
    /// Shown as Markdown: this text, which may differ from the source, as
    /// for front matter.
    Markdown(String),
    Mermaid(String),
    /// Shown as its source, as it has no look of its own, like a link
    /// definition.
    Source(String),
}

/// The document's blocks, its link definitions, which each block needs to
/// show links that use them, and the images it names.
pub fn parse(text: &str) -> (Vec<Block>, String, Vec<String>) {
    let mut options = markdown::ParseOptions::gfm();
    options.constructs.frontmatter = true;
    let Ok(Node::Root(root)) = markdown::to_mdast(text, &options) else {
        let whole = Block {
            range: 0..text.len(),
            kind: Kind::Source(text.to_owned()),
        };
        return (vec![whole], String::new(), Vec::new());
    };
    let mut definitions = String::new();
    let mut images = Vec::new();
    let blocks = root
        .children
        .iter()
        .filter_map(|node| {
            let position = node.position()?;
            let range = position.start.offset..position.end.offset;
            let source = text.get(range.clone())?;
            collect_images(node, &mut images);
            let kind = match node {
                Node::Code(code) if code.lang.as_deref().is_some_and(|lang| lang.eq_ignore_ascii_case("mermaid")) => Kind::Mermaid(code.value.clone()),
                Node::Yaml(yaml) => Kind::Markdown(format!("```yaml\n{}\n```", yaml.value)),
                Node::Toml(toml) => Kind::Markdown(format!("```toml\n{}\n```", toml.value)),
                Node::Definition(_) => {
                    definitions.push_str(source);
                    definitions.push('\n');
                    Kind::Source(source.to_owned())
                }
                _ => Kind::Markdown(source.to_owned()),
            };
            Some(Block { range, kind })
        })
        .collect();
    (blocks, definitions, images)
}

fn collect_images(node: &Node, images: &mut Vec<String>) {
    if let Node::Image(image) = node {
        images.push(image.url.clone());
    }
    if let Some(children) = node.children() {
        for child in children {
            collect_images(child, images);
        }
    }
}

/// Where each of `bytes`, places in `text` counted in bytes, is when counted
/// the way Dart and JavaScript count text, in UTF-16 units. `bytes` must not
/// go down.
pub fn utf16_offsets(text: &str, bytes: &[usize]) -> Vec<usize> {
    let mut out = Vec::with_capacity(bytes.len());
    let mut chars = text.char_indices().peekable();
    let mut units = 0;
    for &want in bytes {
        while let Some(&(at, ch)) = chars.peek() {
            if at >= want {
                break;
            }
            units += ch.len_utf16();
            chars.next();
        }
        out.push(units);
    }
    out
}

/// Where an image in the document is: on the web or inline, or a file.
#[derive(Debug, PartialEq)]
pub enum Place {
    Web,
    Inline,
    File(PathBuf),
    /// Never loaded: it would reach another computer.
    Blocked,
}

/// Whether a path can reach another computer, as `\\server\share`,
/// `//server/share` and `\??\UNC\server` do on Windows. Opening one there
/// sends the user's login to that server, so a document from anywhere could
/// collect it.
fn is_network(path: &str) -> bool {
    let mut chars = path.chars();
    matches!((chars.next(), chars.next()), (Some('/' | '\\'), Some('/' | '\\' | '?')))
}

pub fn place(url: &str, folder: Option<&Path>) -> Place {
    let lower = url.get(..8).unwrap_or(url).to_ascii_lowercase();
    if lower.starts_with("https://") {
        return Place::Web;
    }
    // Anyone on the network could see or swap it, so only secure ones load.
    if lower.starts_with("http://") {
        return Place::Blocked;
    }
    if lower.starts_with("data:") {
        return Place::Inline;
    }
    let path = url.strip_prefix("file://").unwrap_or(url);
    // Other kinds of links, like smb://, are not images here.
    if path.contains("://") {
        return Place::Blocked;
    }
    let path = percent_encoding::percent_decode_str(path).decode_utf8_lossy().into_owned();
    if is_network(&path) {
        return Place::Blocked;
    }
    let path = PathBuf::from(path);
    match folder {
        Some(folder) if path.is_relative() => Place::File(folder.join(path)),
        _ => Place::File(path),
    }
}

/// What kind of image some bytes are.
#[derive(Clone, Copy, Debug, PartialEq, Eq)]
pub enum ImageKind {
    /// Dots: PNG, JPEG, GIF, WebP or BMP.
    Bitmap,
    /// Lines and shapes: SVG.
    Drawn,
}

/// What kind of image `bytes` are, by their first bytes, or by the name.
pub fn image_kind(bytes: &[u8], name: &str) -> Option<ImageKind> {
    let starts = |magic: &[u8]| bytes.starts_with(magic);
    let bitmap = starts(b"\x89PNG") || starts(&[0xff, 0xd8]) || starts(b"GIF8") || (starts(b"RIFF") && bytes.get(8..12) == Some(b"WEBP")) || starts(b"BM");
    if bitmap {
        Some(ImageKind::Bitmap)
    } else if name.to_ascii_lowercase().ends_with(".svg") || String::from_utf8_lossy(&bytes[..bytes.len().min(512)]).contains("<svg") {
        Some(ImageKind::Drawn)
    } else {
        None
    }
}

/// A `data:` URL's image.
pub fn inline_image(url: &str) -> Option<(Vec<u8>, ImageKind)> {
    let (head, data) = url.split_once(',')?;
    let bytes = if head.ends_with(";base64") {
        base64::engine::general_purpose::STANDARD.decode(data.trim()).ok()?
    } else {
        percent_encoding::percent_decode_str(data).collect()
    };
    let kind = image_kind(&bytes, if head.contains("svg") { "x.svg" } else { "" })?;
    Some((bytes, kind))
}

/// A Mermaid diagram as a picture.
#[derive(Debug)]
pub struct Diagram {
    pub png: Vec<u8>,
    /// How big it asks to be shown. The picture has more dots than that, so
    /// it stays sharp.
    pub width: f32,
    pub height: f32,
}

/// The computer's fonts, for the words in a diagram. Finding them takes a
/// moment, so it is done once.
pub(crate) static FONTS: LazyLock<Arc<usvg::fontdb::Database>> = LazyLock::new(|| {
    let mut fonts = usvg::fontdb::Database::new();
    fonts.load_system_fonts();
    // Words asked for in a font this computer lacks, as on GitHub cards
    // ("Fira Code, monospace"), get the Mac's own and not Courier.
    if fonts.faces().any(|face| face.families.iter().any(|(name, _)| name == "Menlo")) {
        fonts.set_monospace_family("Menlo");
    }
    Arc::new(fonts)
});

/// Draws a Mermaid diagram to SVG. Slow for big ones: run it off the UI thread.
pub fn draw_svg(code: &str, dark: bool) -> Result<(String, f32, f32), String> {
    let options = mermaid_rs_renderer::RenderOptions {
        theme: if dark { mermaid_rs_renderer::Theme::dark() } else { mermaid_rs_renderer::Theme::modern() },
        ..Default::default()
    };
    let backdrop = options.theme.background.clone();
    // A diagram it does not understand must not take the app down.
    let svg = std::panic::catch_unwind(|| mermaid_rs_renderer::render_with_options(code, options))
        .map_err(|_| "The diagram could not be drawn.".to_owned())?
        .map_err(|err| err.to_string())?;
    let (width, height) = svg_size(&svg).ok_or("The diagram has no size.")?;
    Ok((without_backdrop(svg, &backdrop), width, height))
}

/// The diagram without the plain box behind it, so it sits on the page as
/// the text around it does. That box is the first thing drawn.
fn without_backdrop(mut svg: String, backdrop: &str) -> String {
    let Some(start) = svg.find("<rect ") else { return svg };
    let Some(len) = svg[start..].find("/>") else { return svg };
    let end = start + len + 2;
    let tag = &svg[start..end];
    let plain = !tag.contains("stroke") && !tag.contains("rx=") && !tag.contains("class=");
    if plain && tag.ends_with(&format!(" fill=\"{backdrop}\"/>")) {
        svg.replace_range(start..end, "");
    }
    svg
}

/// Draws a Mermaid diagram as a picture, with twice the dots it is shown
/// at. Slow for big ones: run it off the UI thread.
pub fn draw(code: &str, dark: bool) -> Result<Diagram, String> {
    /// Past this many dots on a side the picture is made less sharp.
    const MOST: f32 = 6000.;
    let (svg, width, height) = draw_svg(code, dark)?;
    // The options are made inside, as they can't cross into what may panic.
    let png = std::panic::catch_unwind(|| {
        let options = usvg::Options {
            fontdb: FONTS.clone(),
            ..Default::default()
        };
        let tree = usvg::Tree::from_str(&svg, &options).map_err(|err| err.to_string())?;
        let scale = (MOST / width.max(height)).clamp(0.1, 2.);
        let dots = |side: f32| (side * scale).ceil().clamp(1., MOST + 1.);
        // Both fit a u32: they are whole and at most a few thousand.
        #[allow(clippy::cast_possible_truncation, clippy::cast_sign_loss)]
        let mut pixmap = tiny_skia::Pixmap::new(dots(width) as u32, dots(height) as u32).ok_or("The diagram has no size.")?;
        resvg::render(&tree, tiny_skia::Transform::from_scale(scale, scale), &mut pixmap.as_mut());
        pixmap.encode_png().map_err(|err| err.to_string())
    })
    .map_err(|_| "The diagram could not be drawn.".to_owned())??;
    Ok(Diagram { png, width, height })
}

/// The size an SVG asks for, from its width and height, or its view box.
fn svg_size(svg: &str) -> Option<(f32, f32)> {
    let tag = &svg[svg.find("<svg")?..];
    let tag = &tag[..tag.find('>')?];
    let attribute = |name: &str| {
        let at = tag.find(&format!(" {name}=\""))? + name.len() + 3;
        let value = &tag[at..];
        Some(&value[..value.find('"')?])
    };
    let number = |text: &str| text.trim().trim_end_matches("px").parse::<f32>().ok();
    if let (Some(width), Some(height)) = (attribute("width").and_then(number), attribute("height").and_then(number)) {
        return Some((width, height));
    }
    let view: Vec<f32> = attribute("viewBox")?.split([' ', ',']).filter_map(number).collect();
    (view.len() == 4).then(|| (view[2], view[3]))
}

#[cfg(test)]
mod tests {
    use super::*;

    #[test]
    fn splits_into_blocks_that_cover_their_source() {
        let text = "---\ntitle: x\n---\n# Title\n\nSome [text][a].\n\n```mermaid\ngraph TD; A-->B\n```\n\n- one\n- two\n\n[a]: https://example.test\n";
        let (blocks, definitions, _) = parse(text);
        assert_eq!(blocks.len(), 6, "{blocks:?}");
        assert!(matches!(&blocks[0].kind, Kind::Markdown(shown) if shown.starts_with("```yaml")));
        assert_eq!(&text[blocks[1].range.clone()], "# Title");
        assert!(matches!(&blocks[3].kind, Kind::Mermaid(code) if code == "graph TD; A-->B"));
        assert_eq!(&text[blocks[4].range.clone()], "- one\n- two\n");
        assert_eq!(definitions, "[a]: https://example.test\n");
    }

    #[test]
    fn counts_places_the_way_dart_does() {
        // é is 2 bytes and 1 unit, 😀 is 4 bytes and 2 units.
        let text = "aé😀b";
        assert_eq!(utf16_offsets(text, &[0, 1, 3, 7, 8]), [0, 1, 2, 4, 5]);
        assert_eq!(utf16_offsets("", &[0]), [0]);
    }

    #[test]
    fn finds_images_and_where_they_are() {
        let (_, _, images) = parse("![logo](img/logo.png) and ![web](https://example.test/a.png)\n");
        assert_eq!(images, ["img/logo.png", "https://example.test/a.png"]);
        assert!(matches!(place("img/a%20b.png", Some(Path::new("/docs"))), Place::File(path) if path == Path::new("/docs/img/a b.png")));
        assert!(matches!(place("HTTPS://example.test/a.png", None), Place::Web));
        assert!(matches!(place("data:image/png;base64,AAAA", None), Place::Inline));
        for network in [
            r"\\server\share\a.png",
            "//server/share/a.png",
            "file:////server/a.png",
            "%5C%5Cserver%5Ca.png",
            r"\\?\UNC\server\a.png",
            r"\??\UNC\server\a.png",
            "smb://server/a.png",
            "http://example.test/a.png",
        ] {
            assert!(matches!(place(network, Some(Path::new("/docs"))), Place::Blocked), "{network}");
        }
    }

    #[test]
    fn draws_mermaid() {
        let (svg, width, height) = draw_svg("flowchart LR; A-->B-->C", false).unwrap();
        assert!(svg.contains("<svg"));
        assert!(width > 0. && height > 0.);
        assert!(draw_svg("this is not a diagram at all {{{", true).is_err());
        let diagram = draw("flowchart LR; A-->B-->C", true).unwrap();
        assert!(diagram.png.starts_with(b"\x89PNG"));
        assert!(diagram.width > 0. && diagram.height > 0.);
        // The plain box behind is gone, so a corner of the picture is clear.
        for dark in [false, true] {
            let backdrop = if dark { mermaid_rs_renderer::Theme::dark() } else { mermaid_rs_renderer::Theme::modern() }.background;
            let (svg, ..) = draw_svg("flowchart LR; A-->B-->C", dark).unwrap();
            let first = &svg[svg.find("<rect ").unwrap()..];
            assert!(!first[..first.find("/>").unwrap()].ends_with(&format!("fill=\"{backdrop}\"")), "{dark}");
        }
        assert_eq!(without_backdrop("<svg><rect x=\"0\" fill=\"#fff\"/><rect rx=\"2\" fill=\"#fff\"/></svg>".into(), "#fff"), "<svg><rect rx=\"2\" fill=\"#fff\"/></svg>");
        assert_eq!(without_backdrop("<svg><rect rx=\"2\" fill=\"#fff\"/></svg>".into(), "#fff"), "<svg><rect rx=\"2\" fill=\"#fff\"/></svg>");
    }

    #[test]
    fn knows_image_kinds() {
        assert_eq!(image_kind(b"\x89PNG\r\n", ""), Some(ImageKind::Bitmap));
        assert_eq!(image_kind(b"<?xml?><svg ", ""), Some(ImageKind::Drawn));
        assert!(image_kind(b"hello", "a.txt").is_none());
        assert!(inline_image("data:image/svg+xml,%3Csvg%3E%3C/svg%3E").is_some());
    }
}
