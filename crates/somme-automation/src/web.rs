//! The web for agents: searching it through the search service the user
//! picked, with their own key, and reading a page as Markdown.

use std::net::{IpAddr, SocketAddr};
use std::time::Duration;

use serde_json::{Value, json};

/// Bytes of a page read at most.
const PAGE_BYTES: usize = 5 * 1024 * 1024;
/// Parts of a page that are not its text.
const SKIPPED: &[&str] = &["script", "style", "noscript", "svg", "canvas", "iframe", "template", "nav", "footer", "form", "button", "select", "head"];

/// A search service, by the name the settings keep.
#[derive(Clone, Copy, Debug, PartialEq, Eq)]
pub enum Service {
    Brave,
    Tavily,
    /// A SearXNG server, the user's own or a public one. No key.
    Searxng,
}

impl Service {
    pub const ALL: [Self; 3] = [Self::Brave, Self::Tavily, Self::Searxng];

    pub fn id(self) -> &'static str {
        match self {
            Self::Brave => "brave",
            Self::Tavily => "tavily",
            Self::Searxng => "searxng",
        }
    }

    pub fn from_id(id: &str) -> Option<Self> {
        Self::ALL.into_iter().find(|service| service.id().eq_ignore_ascii_case(id.trim()))
    }

    pub fn name(self) -> &'static str {
        match self {
            Self::Brave => "Brave Search",
            Self::Tavily => "Tavily",
            Self::Searxng => "SearXNG",
        }
    }

    pub fn needs_key(self) -> bool {
        self != Self::Searxng
    }

    /// Where to get a key, or how to set it up.
    pub fn help(self) -> &'static str {
        match self {
            Self::Brave => "Get a key at brave.com/search/api.",
            Self::Tavily => "Get a key at tavily.com.",
            Self::Searxng => "Type your SearXNG server's address. It needs JSON answers turned on (search.formats in its settings).",
        }
    }
}

/// The search service, as the user set it up.
#[derive(Clone, Debug)]
pub struct Searcher {
    pub service: Service,
    pub key: Option<String>,
    /// The server's address, for SearXNG.
    pub address: String,
}

/// One search result.
#[derive(Clone, Debug, PartialEq, Eq)]
pub struct Found {
    pub title: String,
    pub url: String,
    pub text: String,
}

/// A page, read.
#[derive(Clone, Debug, PartialEq, Eq)]
pub struct Page {
    pub title: String,
    /// What kind of file it was, like text/html.
    pub kind: String,
    pub text: String,
}

fn client(timeout: Duration) -> Result<reqwest::Client, String> {
    builder(timeout).build().map_err(|err| format!("Could not start the request: {err}"))
}

fn builder(timeout: Duration) -> reqwest::ClientBuilder {
    reqwest::Client::builder()
        .timeout(timeout)
        .connect_timeout(Duration::from_secs(15).min(timeout))
        .user_agent(concat!("Mozilla/5.0 (compatible; Somme/", env!("CARGO_PKG_VERSION"), ")"))
}

/// A client for pages: it reaches only the internet, and follows a page that
/// moves only on its own site, so each new site is checked as the first was.
fn page_client(timeout: Duration) -> Result<reqwest::Client, String> {
    builder(timeout)
        .dns_resolver(PublicOnly)
        .redirect(reqwest::redirect::Policy::custom(|attempt| {
            let first = attempt.previous().first().and_then(|url| url.host_str()).map(str::to_lowercase);
            if attempt.previous().len() > 10 {
                attempt.error("The page moved too many times.")
            } else if attempt.url().host_str().map(str::to_lowercase) != first {
                attempt.stop()
            } else if let Err(err) = reachable(attempt.url()) {
                attempt.error(err)
            } else {
                attempt.follow()
            }
        }))
        .build()
        .map_err(|err| format!("Could not start the request: {err}"))
}

/// Finds a site's addresses and keeps those on the internet, so a page can't
/// lead to this computer or the network it is on.
struct PublicOnly;

impl reqwest::dns::Resolve for PublicOnly {
    fn resolve(&self, name: reqwest::dns::Name) -> reqwest::dns::Resolving {
        let host = name.as_str().to_owned();
        Box::pin(async move {
            let found: Vec<SocketAddr> = tokio::net::lookup_host((host.as_str(), 0)).await?.filter(|addr| public(addr.ip())).collect();
            if found.is_empty() {
                return Err(format!("{host} is on this computer or a private network. Only pages on the internet are read.").into());
            }
            Ok(Box::new(found.into_iter()) as reqwest::dns::Addrs)
        })
    }
}

/// Whether an address is on the internet: not this computer, a private
/// network or one set aside.
fn public(ip: IpAddr) -> bool {
    match ip {
        IpAddr::V4(ip) => {
            let [a, b, c, _] = ip.octets();
            !(ip.is_private()
                || ip.is_loopback()
                || ip.is_link_local()
                || ip.is_unspecified()
                || ip.is_broadcast()
                || ip.is_multicast()
                || ip.is_documentation()
                || a == 0
                // Shared by carriers, and the setup and test ranges.
                || (a == 100 && (64..128).contains(&b))
                || (a == 192 && b == 0 && c == 0)
                || (a == 198 && (18..20).contains(&b))
                || a >= 240)
        }
        IpAddr::V6(ip) => {
            if ip.is_loopback() || ip.is_unspecified() || ip.is_multicast() {
                return false;
            }
            let [first, second, ..] = ip.segments();
            // An IPv4 address written as IPv6, plainly or for NAT64.
            if let Some(v4) = ip.to_ipv4().or_else(|| (first == 0x64 && second == 0xff9b).then(|| ip.octets()).map(|o| [o[12], o[13], o[14], o[15]].into())) {
                return public(IpAddr::V4(v4));
            }
            // Unique local, link-local, old site-local and documentation.
            !((first & 0xfe00) == 0xfc00 || (first & 0xffc0) == 0xfe80 || (first & 0xffc0) == 0xfec0 || (first == 0x2001 && second == 0x0db8))
        }
    }
}

/// Whether a page's address may be read: http or https, on the internet. A
/// name is checked again when it is looked up.
fn reachable(url: &reqwest::Url) -> Result<(), String> {
    if !matches!(url.scheme(), "http" | "https") {
        return Err("Only http and https pages can be read.".into());
    }
    let host = url.host_str().unwrap_or_default();
    let local = match host.trim_start_matches('[').trim_end_matches(']').parse::<IpAddr>() {
        Ok(ip) => !public(ip),
        Err(_) => {
            let name = host.trim_end_matches('.').to_lowercase();
            name.is_empty() || name == "localhost" || name.ends_with(".localhost") || name.ends_with(".local") || name.ends_with(".internal")
        }
    };
    if local {
        return Err(format!("{host} is on this computer or a private network. Only pages on the internet are read."));
    }
    Ok(())
}

/// Searches the web. Gives at most `count` results.
pub async fn search(searcher: &Searcher, query: &str, count: usize, timeout: Duration) -> Result<Vec<Found>, String> {
    let query = query.trim();
    if query.is_empty() {
        return Err("The search is empty.".into());
    }
    let key = searcher.key.as_deref().map(str::trim).filter(|key| !key.is_empty());
    if searcher.service.needs_key() && key.is_none() {
        return Err(format!("{} needs a key. Add it in Settings \u{2192} AI.", searcher.service.name()));
    }
    let client = client(timeout)?;
    let request = match searcher.service {
        Service::Brave => {
            let mut url = reqwest::Url::parse("https://api.search.brave.com/res/v1/web/search").map_err(|err| err.to_string())?;
            url.query_pairs_mut().append_pair("q", query).append_pair("count", &count.min(20).to_string());
            client.get(url).header("Accept", "application/json").header("X-Subscription-Token", key.unwrap_or_default())
        }
        Service::Tavily => client
            .post("https://api.tavily.com/search")
            .bearer_auth(key.unwrap_or_default())
            .json(&json!({ "query": query, "max_results": count.min(20) })),
        Service::Searxng => {
            let address = searcher.address.trim().trim_end_matches('/');
            if address.is_empty() {
                return Err("Type your SearXNG server's address in Settings \u{2192} AI.".into());
            }
            let mut url = reqwest::Url::parse(&format!("{address}/search")).map_err(|_| format!("\u{201c}{address}\u{201d} is not a web address."))?;
            url.query_pairs_mut().append_pair("q", query).append_pair("format", "json");
            client.get(url)
        }
    };
    let response = request.send().await.map_err(|err| format!("The search failed: {err}"))?;
    let status = response.status();
    let body = response.text().await.map_err(|err| format!("The search's answer could not be read: {err}"))?;
    if !status.is_success() {
        let said: String = body.chars().take(300).collect();
        return Err(format!("{} said {status}: {said}", searcher.service.name()));
    }
    let answer: Value = serde_json::from_str(&body).map_err(|_| format!("{} did not answer in JSON.", searcher.service.name()))?;
    Ok(results(searcher.service, &answer, count))
}

/// The results in a service's answer.
fn results(service: Service, answer: &Value, count: usize) -> Vec<Found> {
    let (list, text) = match service {
        Service::Brave => (&answer["web"]["results"], "description"),
        Service::Tavily | Service::Searxng => (&answer["results"], "content"),
    };
    let plain = |value: &Value| value.as_str().map(strip_tags).unwrap_or_default();
    list.as_array()
        .into_iter()
        .flatten()
        .filter_map(|item| {
            let url = item["url"].as_str()?.trim().to_owned();
            Some(Found { title: plain(&item["title"]), url, text: plain(&item[text]) })
        })
        .take(count)
        .collect()
}

/// Text with HTML tags like <strong> taken out, as services mark the words searched.
fn strip_tags(text: &str) -> String {
    let mut plain = String::with_capacity(text.len());
    let mut inside = false;
    for c in text.chars() {
        match c {
            '<' => inside = true,
            '>' if inside => inside = false,
            c if !inside => plain.push(c),
            _ => {}
        }
    }
    plain.replace("&quot;", "\"").replace("&#39;", "'").replace("&amp;", "&").replace("&lt;", "<").replace("&gt;", ">").trim().to_owned()
}

/// The site a web address is on, like `docs.rs`.
pub fn site(url: &str) -> Result<String, String> {
    let parsed = reqwest::Url::parse(url.trim()).map_err(|_| format!("\u{201c}{}\u{201d} is not a web address.", url.trim()))?;
    if !matches!(parsed.scheme(), "http" | "https") {
        return Err("Only http and https pages can be read.".into());
    }
    parsed.host_str().map(str::to_lowercase).ok_or_else(|| format!("\u{201c}{}\u{201d} names no site.", url.trim()))
}

/// Reads a page: HTML as Markdown, text as it is.
pub async fn page(url: &str, timeout: Duration) -> Result<Page, String> {
    site(url)?;
    let parsed = reqwest::Url::parse(url.trim()).map_err(|err| err.to_string())?;
    reachable(&parsed)?;
    let client = page_client(timeout)?;
    let mut response = client
        .get(parsed.clone())
        .header("Accept", "text/html,application/xhtml+xml,text/plain;q=0.9,application/json;q=0.8,*/*;q=0.5")
        .send()
        .await
        .map_err(|err| format!("The page could not be opened: {}", crate::net::plain_error(&err)))?;
    let status = response.status();
    if status.is_redirection() {
        let to = response.headers().get(reqwest::header::LOCATION).and_then(|value| value.to_str().ok()).and_then(|to| parsed.join(to).ok());
        return Err(match to {
            Some(to) => format!("The page moved to {to}, on another site. Read that address to go on."),
            None => format!("The site said {status} with no new address."),
        });
    }
    let kind = response
        .headers()
        .get(reqwest::header::CONTENT_TYPE)
        .and_then(|value| value.to_str().ok())
        .map(|value| value.split(';').next().unwrap_or_default().trim().to_lowercase())
        .unwrap_or_default();
    let mut bytes = Vec::new();
    while let Some(chunk) = response.chunk().await.map_err(|err| format!("The page could not be read: {err}"))? {
        bytes.extend_from_slice(&chunk);
        if bytes.len() >= PAGE_BYTES {
            bytes.truncate(PAGE_BYTES);
            break;
        }
    }
    let body = String::from_utf8_lossy(&bytes).into_owned();
    let html = kind.contains("html") || (kind.is_empty() && body.trim_start().starts_with('<'));
    let readable = html || kind.starts_with("text/") || kind.contains("json") || kind.contains("xml") || kind.is_empty();
    if !readable {
        return Err(format!("It is a {kind} file, not a page Somme can read."));
    }
    let (title, text) = if html { (title(&body), markdown(&body)) } else { (String::new(), body) };
    if !status.is_success() {
        let said: String = text.chars().take(500).collect();
        return Err(format!("The site said {status}: {said}"));
    }
    Ok(Page { title, kind, text })
}

/// The text in a page's <title>.
fn title(html: &str) -> String {
    let lower = html.to_lowercase();
    let Some(start) = lower.find("<title") else { return String::new() };
    let Some(open) = lower[start..].find('>').map(|at| start + at + 1) else { return String::new() };
    let Some(close) = lower[open..].find("</title").map(|at| open + at) else { return String::new() };
    strip_tags(html.get(open..close).unwrap_or_default()).split_whitespace().collect::<Vec<_>>().join(" ")
}

/// A page's HTML as Markdown, without what isn't text.
fn markdown(html: &str) -> String {
    let converted = htmd::HtmlToMarkdown::builder().skip_tags(SKIPPED.to_vec()).build().convert(html).unwrap_or_default();
    // Blank lines run together.
    let mut text = String::with_capacity(converted.len());
    let mut blank = 0;
    for line in converted.lines().map(str::trim_end) {
        if line.trim().is_empty() {
            blank += 1;
            if blank > 1 {
                continue;
            }
        } else {
            blank = 0;
        }
        text.push_str(line);
        text.push('\n');
    }
    text.trim().to_owned()
}

#[cfg(test)]
mod tests {
    use super::*;

    #[test]
    fn each_service_s_results_are_read() {
        let brave = json!({ "web": { "results": [{ "title": "Rust <strong>book</strong>", "url": "https://doc.rust-lang.org/book/", "description": "The &quot;book&quot;" }] } });
        assert_eq!(
            results(Service::Brave, &brave, 5),
            [Found { title: "Rust book".into(), url: "https://doc.rust-lang.org/book/".into(), text: "The \"book\"".into() }]
        );
        let tavily = json!({ "results": [{ "title": "A", "url": "https://a.example", "content": "a" }, { "title": "B", "url": "https://b.example", "content": "b" }, { "title": "no url" }] });
        let found = results(Service::Tavily, &tavily, 5);
        assert_eq!(found.iter().map(|hit| hit.url.as_str()).collect::<Vec<_>>(), ["https://a.example", "https://b.example"]);
        assert_eq!(results(Service::Searxng, &tavily, 1).len(), 1);
    }

    #[test]
    fn pages_become_markdown_without_scripts_or_menus() {
        let html = "<html><head><title>Disk  space</title><style>p{}</style></head><body><nav><a href='/'>Home</a></nav><h1>Free space</h1><script>alert(1)</script><p>Run <code>df -h</code>.</p><footer>(c)</footer></body></html>";
        assert_eq!(title(html), "Disk space");
        let text = markdown(html);
        assert!(text.contains("Free space") && text.contains("`df -h`"), "{text}");
        assert!(!text.contains("alert") && !text.contains("Home") && !text.contains("(c)") && !text.contains("p{}"), "{text}");
    }

    /// Reads a real page; run with --ignored.
    #[tokio::test]
    #[ignore]
    async fn a_real_page_is_read() {
        let page = page("https://example.com", Duration::from_secs(30)).await.unwrap();
        assert_eq!(page.title, "Example Domain");
        assert!(page.text.contains("documentation") || page.text.contains("illustrative"), "{}", page.text);
    }

    #[test]
    fn pages_on_this_computer_or_its_network_are_not_read() {
        for local in ["http://localhost:8080/", "http://127.0.0.1/", "http://10.0.0.5/", "http://192.168.1.1/", "http://169.254.169.254/latest/meta-data/", "http://[::1]/", "http://[fd00::1]/", "http://[::ffff:127.0.0.1]/", "http://printer.local/", "http://100.100.1.1/"] {
            assert!(reachable(&reqwest::Url::parse(local).unwrap()).is_err(), "{local}");
        }
        for internet in ["https://docs.rs/serde", "http://93.184.215.14/", "http://[2606:2800:21f:cb07:6820:80da:af6b:8b2c]/"] {
            assert!(reachable(&reqwest::Url::parse(internet).unwrap()).is_ok(), "{internet}");
        }
        assert!(!public("64:ff9b::a00:1".parse().unwrap()));
    }

    #[tokio::test]
    async fn a_name_that_leads_to_this_computer_is_not_read() {
        use reqwest::dns::Resolve;
        let err = PublicOnly.resolve("localhost".parse().unwrap()).await.err().unwrap();
        assert!(err.to_string().contains("private network"), "{err}");
    }

    #[test]
    fn only_web_addresses_are_read() {
        assert_eq!(site("https://Docs.rs/serde").unwrap(), "docs.rs");
        assert!(site("file:///etc/passwd").is_err());
        assert!(site("not a url").is_err());
        assert_eq!(Service::from_id("Brave"), Some(Service::Brave));
    }
}
