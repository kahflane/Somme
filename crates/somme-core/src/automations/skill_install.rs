//! Skills from a link: a GitHub repository or one of its folders, a
//! skills.sh page, `owner/repo` or `owner/repo/skill` as skills.sh writes
//! them, or a SKILL.md's address. Somme finds the skills there, the user
//! reads them, and only then are they put in the user's skills folder.
//! Nothing in them runs when they are installed.

use std::path::{Component, Path};
use std::time::Duration;

use serde_json::Value;

use super::skills;

/// Skills taken from one link, at most.
const MOST_SKILLS: usize = 40;
/// Files taken with one skill, at most.
const MOST_FILES: usize = 60;
const FILE_BYTES: u64 = 1024 * 1024;
const SKILL_BYTES: u64 = 10 * 1024 * 1024;

/// A skill found at a link, not installed yet.
#[derive(Clone, Debug)]
pub struct Found {
    pub name: String,
    pub description: String,
    /// Its SKILL.md's text, for the user to read.
    pub text: String,
    /// Its files, SKILL.md too: path in its folder, and bytes.
    pub files: Vec<(String, Vec<u8>)>,
    /// Where it came from, like github.com/anthropics/skills/pdf.
    pub from: String,
}

#[derive(Debug, PartialEq, Eq)]
enum Link {
    GitHub { owner: String, repo: String, reference: Option<String>, path: String, wanted: Option<String> },
    File(String),
}

const UNKNOWN: &str = "Somme reads skills from GitHub links, skills.sh pages, owner/repo, and links to a SKILL.md.";

fn parse_link(link: &str) -> Result<Link, String> {
    let link = link.trim().trim_end_matches('/');
    let link = link.strip_suffix(".git").unwrap_or(link);
    if link.is_empty() {
        return Err("Paste a link first.".into());
    }
    let parent = |path: &str| path.strip_suffix("SKILL.md").map(|dir| dir.trim_end_matches('/').to_owned());
    if !link.contains("://") {
        let parts: Vec<&str> = link.trim_start_matches("github.com/").split('/').filter(|part| !part.is_empty()).collect();
        let fine = |part: &&str| part.chars().all(|c| c.is_ascii_alphanumeric() || matches!(c, '-' | '_' | '.'));
        if (2..=3).contains(&parts.len()) && parts.iter().all(fine) {
            return Ok(Link::GitHub { owner: parts[0].into(), repo: parts[1].into(), reference: None, path: String::new(), wanted: parts.get(2).map(|skill| (*skill).to_owned()) });
        }
        return Err(UNKNOWN.into());
    }
    let url = reqwest::Url::parse(link).map_err(|_| UNKNOWN.to_owned())?;
    let parts: Vec<String> = url.path_segments().into_iter().flatten().filter(|part| !part.is_empty()).map(|part| percent_encoding::percent_decode_str(part).decode_utf8_lossy().into_owned()).collect();
    let host = url.host_str().unwrap_or_default().trim_start_matches("www.");
    match host {
        "github.com" if parts.len() >= 2 => {
            let (reference, path) = match parts.get(2).map(String::as_str) {
                Some("tree" | "blob") if parts.len() >= 4 => (Some(parts[3].clone()), parts[4..].join("/")),
                _ => (None, String::new()),
            };
            let path = parent(&path).unwrap_or(path);
            Ok(Link::GitHub { owner: parts[0].clone(), repo: parts[1].clone(), reference, path, wanted: None })
        }
        "raw.githubusercontent.com" if parts.len() >= 4 => {
            let path = parts[3..].join("/");
            Ok(Link::GitHub { owner: parts[0].clone(), repo: parts[1].clone(), reference: Some(parts[2].clone()), path: parent(&path).unwrap_or(path), wanted: None })
        }
        "skills.sh" if parts.len() >= 2 => Ok(Link::GitHub { owner: parts[0].clone(), repo: parts[1].clone(), reference: None, path: String::new(), wanted: parts.get(2).cloned() }),
        _ if url.path().to_lowercase().ends_with(".md") && matches!(url.scheme(), "https" | "http") => Ok(Link::File(link.to_owned())),
        _ => Err(UNKNOWN.into()),
    }
}

fn client() -> Result<reqwest::Client, String> {
    reqwest::Client::builder()
        .user_agent(concat!("Somme/", env!("CARGO_PKG_VERSION")))
        .timeout(Duration::from_secs(60))
        .build()
        .map_err(|err| err.to_string())
}

async fn get(client: &reqwest::Client, url: &str) -> Result<Vec<u8>, String> {
    let response = client.get(url).header("Accept", "application/vnd.github+json").send().await.map_err(|err| format!("Could not reach {url}: {err}"))?;
    let status = response.status();
    let bytes = response.bytes().await.map_err(|err| format!("Could not read {url}: {err}"))?;
    if !status.is_success() {
        let said = serde_json::from_slice::<Value>(&bytes).ok().and_then(|answer| answer["message"].as_str().map(str::to_owned)).unwrap_or_default();
        return Err(match status.as_u16() {
            404 => "Nothing is there. Check the link, and that the repository is public.".into(),
            403 | 429 if said.to_lowercase().contains("rate limit") => "GitHub limits how often Somme may ask. Try again in an hour.".into(),
            _ => format!("GitHub said {status}. {said}").trim().to_owned(),
        });
    }
    Ok(bytes.to_vec())
}

/// The skills at a link.
pub async fn find(link: &str) -> Result<Vec<Found>, String> {
    let client = client()?;
    match parse_link(link)? {
        Link::File(url) => {
            let bytes = get(&client, &url).await?;
            let text = String::from_utf8(bytes.clone()).map_err(|_| "That file is not text.".to_owned())?;
            let folder = url.trim_end_matches("/SKILL.md").rsplit('/').next().unwrap_or("skill").to_owned();
            let skill = skills::parse(&text, &folder, true).ok_or("That file is not a skill: it needs a name and a description.")?;
            Ok(vec![Found { name: skill.name, description: skill.description, text, files: vec![("SKILL.md".into(), bytes)], from: url }])
        }
        Link::GitHub { owner, repo, reference, path, wanted } => {
            let api = format!("https://api.github.com/repos/{owner}/{repo}");
            let reference = match reference {
                Some(reference) => reference,
                None => {
                    let about: Value = serde_json::from_slice(&get(&client, &api).await?).map_err(|err| err.to_string())?;
                    about["default_branch"].as_str().unwrap_or("main").to_owned()
                }
            };
            let tree: Value = serde_json::from_slice(&get(&client, &format!("{api}/git/trees/{reference}?recursive=1")).await?).map_err(|err| err.to_string())?;
            let blobs: Vec<(String, u64)> = tree["tree"]
                .as_array()
                .into_iter()
                .flatten()
                .filter(|entry| entry["type"] == "blob")
                .filter_map(|entry| Some((entry["path"].as_str()?.to_owned(), entry["size"].as_u64().unwrap_or(0))))
                .collect();
            let dirs = skill_dirs(&blobs, &path, wanted.as_deref());
            if dirs.is_empty() {
                return Err(match wanted {
                    Some(wanted) => format!("{owner}/{repo} has no skill called {wanted}."),
                    None => format!("There is no SKILL.md in {owner}/{repo}{}.", if path.is_empty() { String::new() } else { format!("/{path}") }),
                });
            }
            let raw = |file: &str| {
                let mut url = reqwest::Url::parse("https://raw.githubusercontent.com/").expect("a fixed address");
                if let Ok(mut parts) = url.path_segments_mut() {
                    parts.pop_if_empty().extend([owner.as_str(), repo.as_str(), reference.as_str()]).extend(file.split('/'));
                }
                url.to_string()
            };
            let mut found = Vec::new();
            for dir in dirs {
                let prefix = if dir.is_empty() { String::new() } else { format!("{dir}/") };
                let mut total = 0;
                let files: Vec<&(String, u64)> = blobs
                    .iter()
                    .filter(|(file, size)| file.starts_with(&prefix) && *size <= FILE_BYTES)
                    .filter(|(file, _)| !file.split('/').any(|part| part.starts_with('.')))
                    .filter(|(_, size)| {
                        total += size;
                        total <= SKILL_BYTES
                    })
                    .take(MOST_FILES)
                    .collect();
                let fetched = futures::future::join_all(files.iter().map(|(file, _)| {
                    let url = raw(file);
                    let client = &client;
                    async move { get(client, &url).await }
                }))
                .await;
                let mut kept = Vec::new();
                for ((file, _), bytes) in files.iter().zip(fetched) {
                    kept.push((file[prefix.len()..].to_owned(), bytes?));
                }
                let Some((_, skill_md)) = kept.iter().find(|(file, _)| file == "SKILL.md") else { continue };
                let text = String::from_utf8_lossy(skill_md).into_owned();
                let folder = dir.rsplit('/').next().filter(|name| !name.is_empty()).unwrap_or(&repo).to_owned();
                let Some(skill) = skills::parse(&text, &folder, true) else { continue };
                let from = format!("github.com/{owner}/{repo}{}", if dir.is_empty() { String::new() } else { format!("/{dir}") });
                found.push(Found { name: skill.name, description: skill.description, text, files: kept, from });
            }
            if found.is_empty() {
                return Err("The skills there could not be read.".into());
            }
            Ok(found)
        }
    }
}

/// The folders under `path` that hold a SKILL.md, or the one called
/// `wanted`.
fn skill_dirs(blobs: &[(String, u64)], path: &str, wanted: Option<&str>) -> Vec<String> {
    let prefix = if path.is_empty() { String::new() } else { format!("{path}/") };
    let mut dirs: Vec<String> = blobs
        .iter()
        .filter_map(|(file, _)| {
            let dir = if file == "SKILL.md" { "" } else { file.strip_suffix("/SKILL.md")? };
            (format!("{dir}/").starts_with(&prefix) || dir == path).then(|| dir.to_owned())
        })
        .collect();
    if let Some(wanted) = wanted {
        dirs.retain(|dir| dir.rsplit('/').next().is_some_and(|name| name.eq_ignore_ascii_case(wanted)));
    }
    dirs.sort();
    dirs.truncate(MOST_SKILLS);
    dirs
}

/// Puts the skills in the user's skills folder, each over theirs of the
/// same name. Gives their names.
pub fn install(data_dir: &Path, found: &[Found]) -> Result<Vec<String>, String> {
    let mut names = Vec::new();
    for skill in found {
        let name = skills::folder_name(&skill.name);
        if name.is_empty() {
            continue;
        }
        let dir = skills::folder(data_dir).join(&name);
        if dir.exists() {
            skills::to_trash(&dir).map_err(|err| format!("Could not move the old {name} to the trash: {err}"))?;
        }
        for (file, bytes) in &skill.files {
            let relative = Path::new(file);
            // Only inside its own folder.
            if relative.components().any(|part| !matches!(part, Component::Normal(_))) {
                continue;
            }
            let path = dir.join(relative);
            if let Some(parent) = path.parent() {
                std::fs::create_dir_all(parent).map_err(|err| format!("Could not make {}: {err}", parent.display()))?;
            }
            std::fs::write(&path, bytes).map_err(|err| format!("Could not save {}: {err}", path.display()))?;
        }
        names.push(name);
    }
    Ok(names)
}

#[cfg(test)]
mod tests {
    use super::*;

    fn github(owner: &str, repo: &str, reference: Option<&str>, path: &str, wanted: Option<&str>) -> Link {
        Link::GitHub { owner: owner.into(), repo: repo.into(), reference: reference.map(Into::into), path: path.into(), wanted: wanted.map(Into::into) }
    }

    #[test]
    fn links_of_every_kind_are_read() {
        assert_eq!(parse_link("anthropics/skills").unwrap(), github("anthropics", "skills", None, "", None));
        assert_eq!(parse_link("vercel-labs/agent-skills/web-design").unwrap(), github("vercel-labs", "agent-skills", None, "", Some("web-design")));
        assert_eq!(parse_link("https://github.com/anthropics/skills/").unwrap(), github("anthropics", "skills", None, "", None));
        assert_eq!(parse_link("https://github.com/anthropics/skills/tree/main/skills/pdf").unwrap(), github("anthropics", "skills", Some("main"), "skills/pdf", None));
        assert_eq!(parse_link("https://github.com/a/b/blob/v1/x/SKILL.md").unwrap(), github("a", "b", Some("v1"), "x", None));
        assert_eq!(parse_link("https://raw.githubusercontent.com/a/b/main/SKILL.md").unwrap(), github("a", "b", Some("main"), "", None));
        assert_eq!(parse_link("https://skills.sh/a/b/c").unwrap(), github("a", "b", None, "", Some("c")));
        assert_eq!(parse_link("https://example.com/my/SKILL.md").unwrap(), Link::File("https://example.com/my/SKILL.md".into()));
        assert!(parse_link("https://example.com/page").is_err());
        assert!(parse_link("rm -rf /").is_err());
    }

    #[test]
    fn skill_folders_are_found_under_the_path_or_by_name() {
        let blobs: Vec<(String, u64)> = ["README.md", "skills/pdf/SKILL.md", "skills/pdf/scripts/fill.py", "skills/docx/SKILL.md", "other/SKILL.md"].iter().map(|path| ((*path).to_owned(), 10)).collect();
        assert_eq!(skill_dirs(&blobs, "", None), ["other", "skills/docx", "skills/pdf"]);
        assert_eq!(skill_dirs(&blobs, "skills", None), ["skills/docx", "skills/pdf"]);
        assert_eq!(skill_dirs(&blobs, "skills/pdf", None), ["skills/pdf"]);
        assert_eq!(skill_dirs(&blobs, "", Some("PDF")), ["skills/pdf"]);
        let root = vec![("SKILL.md".to_owned(), 10)];
        assert_eq!(skill_dirs(&root, "", None), [""]);
    }

    #[test]
    fn installing_keeps_files_inside_the_skill_s_folder() {
        let dir = tempfile::tempdir().unwrap();
        let found = Found {
            name: "PDF Tools".into(),
            description: "PDFs.".into(),
            text: String::new(),
            files: vec![
                ("SKILL.md".into(), b"---\nname: pdf-tools\ndescription: PDFs.\n---\nUse scripts/fill.py.".to_vec()),
                ("scripts/fill.py".into(), b"print(1)".to_vec()),
                ("../escape.sh".into(), b"x".to_vec()),
            ],
            from: "github.com/a/b".into(),
        };
        assert_eq!(install(dir.path(), &[found]).unwrap(), ["pdf-tools"]);
        let skill_dir = skills::folder(dir.path()).join("pdf-tools");
        assert!(skill_dir.join("scripts/fill.py").is_file());
        assert!(!skills::folder(dir.path()).join("escape.sh").exists());
        let mine = skills::own(dir.path());
        assert_eq!(mine[0].name, "pdf-tools");
        assert!(skills::read(&mine, &serde_json::json!({ "name": "pdf-tools" })).1.contains(&skill_dir.display().to_string()));
    }
}
