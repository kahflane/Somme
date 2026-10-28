//! Settings → AI: what agents reach past commands. The web, through the
//! search service the user picks with their own key; tool servers (MCP),
//! like GitHub's or Slack's; and skills, added from a link once read.

use std::time::Duration;

use gpui_kit::component::button::{Button, ButtonVariants as _};
use gpui_kit::component::input::{Input, InputEvent, InputState, Textarea, TextareaState};
use gpui_kit::component::select::{SearchableVec, Select, SelectEvent, SelectState};
use gpui_kit::component::switch::Switch;
use gpui_kit::component::{ActiveTheme as _, Disableable as _, Icon, Sizable as _, h_flex, v_flex};
use gpui_kit::{App, AppContext as _, Context, Entity, IntoElement, ParentElement as _, Render, SharedString, Styled as _, Window, div, prelude::FluentBuilder as _};
use somme_automation::web::{self, Service};

use crate::ai::{self, KeyName};
use crate::automations::mcp_tools::{self, State};
use crate::automations::skill_install::{self, Found};
use crate::automations::skills;
use crate::runtime;
use crate::settings::Settings;
use crate::store::Store;
use crate::ui::common::{APP_NAME, Lucide, ok_color};
use crate::ui::fields::Choice;

type ServiceState = Entity<SelectState<SearchableVec<Choice<Option<Service>>>>>;

/// Lines of a skill shown before it is installed.
const SHOWN_LINES: usize = 30;
/// Tool names shown for a running server.
const SHOWN_TOOLS: usize = 8;

fn field(label: &'static str, input: impl IntoElement) -> impl IntoElement {
    v_flex().gap_1().child(div().text_sm().child(label)).child(input)
}

fn status_line(status: &Option<(bool, String)>, cx: &App) -> Option<gpui_kit::Div> {
    status.clone().map(|(ok, text)| div().text_sm().whitespace_normal().text_color(if ok { ok_color(cx) } else { cx.theme().danger }).child(SharedString::from(text)))
}

/// The web search service and its key.
pub struct SearchSetup {
    service: ServiceState,
    address: Entity<InputState>,
    key: Entity<InputState>,
    key_saved: bool,
    busy: bool,
    status: Option<(bool, String)>,
}

impl SearchSetup {
    pub fn new(window: &mut Window, cx: &mut Context<Self>) -> Self {
        let ai = Settings::get(cx).ai.clone();
        let picked = Service::from_id(&ai.search);
        let choices: Vec<Choice<Option<Service>>> = std::iter::once(Choice { value: None, label: "Off".into() })
            .chain(Service::ALL.into_iter().map(|service| Choice { value: Some(service), label: service.name().into() }))
            .collect();
        let service = cx.new(|cx| {
            let mut state = SelectState::new(SearchableVec::new(choices), None, window, cx);
            state.set_selected_value(&picked, window, cx);
            state
        });
        cx.subscribe_in(&service, window, |this, _, event: &SelectEvent<_>, _, cx| {
            if let SelectEvent::Confirm(Some(picked)) = event {
                let id = picked.map_or("", Service::id).to_owned();
                Settings::update(cx, |s| s.ai.search = id);
                this.status = None;
                cx.notify();
            }
        })
        .detach();
        let address = cx.new(|cx| InputState::new(window, cx).placeholder("https://searx.example.com").default_value(ai.search_address));
        let key = cx.new(|cx| InputState::new(window, cx).placeholder("Paste your API key").masked(true));
        let services = Store::services(cx);
        cx.spawn(async move |this, cx| {
            let saved = runtime::io(async move { ai::has_key(&services, &KeyName::Search).await }).await;
            let _ = this.update(cx, |this, cx| {
                this.key_saved = saved;
                cx.notify();
            });
        })
        .detach();
        Self { service, address, key, key_saved: false, busy: false, status: None }
    }

    /// Saves the key and address, then tries a search when `test`, or takes
    /// the key away when `remove`.
    fn run(&mut self, test: bool, remove: bool, window: &mut Window, cx: &mut Context<Self>) {
        if self.busy {
            return;
        }
        let typed = self.key.read(cx).value().trim().to_owned();
        let address = self.address.read(cx).value().trim().trim_end_matches('/').to_owned();
        Settings::update(cx, |s| s.ai.search_address = address);
        let (services, settings) = (Store::services(cx), Settings::get(cx).clone());
        let saving = remove || !typed.is_empty();
        self.busy = true;
        self.status = None;
        cx.notify();
        cx.spawn_in(window, async move |this, cx| {
            let result = runtime::io(async move {
                if saving {
                    let value = if remove { "" } else { typed.as_str() };
                    ai::save_key(&services, &KeyName::Search, value).await.map_err(|err| format!("Could not save the key: {err:#}"))?;
                }
                if !test {
                    return Ok(if remove { "The key is removed." } else { "Saved." }.to_owned());
                }
                let service = Service::from_id(&settings.ai.search).ok_or("Pick a search service first.")?;
                let key = ai::key(&services, &KeyName::Search).await;
                let searcher = web::Searcher { service, key, address: settings.ai.search_address.clone() };
                let found = web::search(&searcher, &format!("{APP_NAME} SSH client"), 3, Duration::from_secs(30)).await?;
                Ok(format!("It works. The search found {} results.", found.len()))
            })
            .await;
            let _ = this.update_in(cx, |this, window, cx| {
                this.busy = false;
                if saving && result.is_ok() {
                    this.key_saved = !remove;
                    this.key.update(cx, |input, cx| input.set_value("", window, cx));
                }
                this.status = Some(match result {
                    Ok(text) => (true, text),
                    Err(err) => (false, err),
                });
                cx.notify();
            });
        })
        .detach();
    }
}

impl Render for SearchSetup {
    fn render(&mut self, _: &mut Window, cx: &mut Context<Self>) -> impl IntoElement {
        let theme = cx.theme().clone();
        let off = !Settings::get(cx).ai.on;
        let picked = Service::from_id(&Settings::get(cx).ai.search);
        let busy = self.busy;
        let hint = |text: String| div().text_xs().text_color(theme.muted_foreground).whitespace_normal().child(SharedString::from(text));
        let key_hint = if self.key_saved { "A key is saved, locked with your master password. Paste a new one to replace it." } else { "No key is saved yet." };
        v_flex()
            .w_full()
            .gap_3()
            .child(field("Search service", Select::new(&self.service).placeholder("Off").disabled(off)))
            .when_some(picked, |col, service| {
                col.child(hint(service.help().into()))
                    .when(service == Service::Searxng, |col| col.child(field("Address", Input::new(&self.address).disabled(off))))
                    .when(service.needs_key(), |col| col.child(field("API key", Input::new(&self.key).mask_toggle().disabled(off))).child(hint(key_hint.into())))
                    .child(
                        h_flex()
                            .gap_2()
                            .child(Button::new("search-save").small().primary().label("Save").disabled(off || busy).on_click(cx.listener(|this, _, window, cx| this.run(false, false, window, cx))))
                            .child(Button::new("search-test").small().label("Test").loading(busy).disabled(off || busy).on_click(cx.listener(|this, _, window, cx| this.run(true, false, window, cx))))
                            .when(self.key_saved && service.needs_key(), |row| {
                                row.child(
                                    Button::new("search-remove-key")
                                        .small()
                                        .ghost()
                                        .icon(Icon::new(Lucide::Trash))
                                        .label("Remove key")
                                        .disabled(off || busy)
                                        .on_click(cx.listener(|this, _, window, cx| this.run(false, true, window, cx))),
                                )
                            }),
                    )
            })
            .children(status_line(&self.status, cx))
    }
}

/// The tool servers: each one's state and switch, and a box to paste a
/// new one's setup text.
pub struct ToolServers {
    paste: Entity<TextareaState>,
    busy: bool,
    status: Option<(bool, String)>,
}

impl ToolServers {
    pub fn new(window: &mut Window, cx: &mut Context<Self>) -> Self {
        let paste = cx.new(|cx| {
            TextareaState::new(window, cx)
                .auto_grow(5, 12)
                .placeholder("\"github\": {\n  \"command\": \"npx\",\n  \"args\": [\"-y\", \"@modelcontextprotocol/server-github\"],\n  \"env\": {\"GITHUB_PERSONAL_ACCESS_TOKEN\": \"{{vault.GITHUB_TOKEN}}\"}\n}")
        });
        cx.subscribe(&paste, |_, _, event: &InputEvent, cx| {
            if matches!(event, InputEvent::Change) {
                cx.notify();
            }
        })
        .detach();
        Self { paste, busy: false, status: None }
    }

    fn add(&mut self, window: &mut Window, cx: &mut Context<Self>) {
        let text = self.paste.read(cx).value().to_string();
        let data_dir = Store::services(cx).data_dir.clone();
        match mcp_tools::add(&data_dir, &text) {
            Ok(names) => {
                self.paste.update(cx, |input, cx| input.set_value("", window, cx));
                self.start(Some(format!("Added {}.", names.join(", "))), window, cx);
            }
            Err(err) => {
                self.status = Some((false, err));
                cx.notify();
            }
        }
    }

    /// Starts every server that is on, to show its tools.
    fn start(&mut self, said: Option<String>, window: &mut Window, cx: &mut Context<Self>) {
        if self.busy {
            return;
        }
        let services = Store::services(cx);
        self.busy = true;
        self.status = said.map(|said| (true, format!("{said} Starting it\u{2026}")));
        cx.notify();
        cx.spawn_in(window, async move |this, cx| {
            let data_dir = services.data_dir.clone();
            runtime::io(async move { mcp_tools::restart(&services).await }).await;
            let states = mcp_tools::states(&data_dir);
            let running = states.iter().filter(|(_, state)| matches!(state, State::Ready(_))).count();
            let failed = states.iter().filter(|(_, state)| matches!(state, State::Failed(_))).count();
            let _ = this.update(cx, |this, cx| {
                this.busy = false;
                this.status = Some(match (running, failed) {
                    (_, 0) => (true, format!("{running} running.")),
                    (0, _) => (false, "None of them started. See why under each.".into()),
                    _ => (false, format!("{running} running, {failed} did not start.")),
                });
                cx.notify();
            });
        })
        .detach();
    }

    fn set_on(&mut self, name: &str, on: bool, cx: &mut Context<Self>) {
        let data_dir = Store::services(cx).data_dir.clone();
        self.status = mcp_tools::set_on(&data_dir, name, on).err().map(|err| (false, err));
        cx.notify();
    }

    fn remove(&mut self, name: &str, cx: &mut Context<Self>) {
        let data_dir = Store::services(cx).data_dir.clone();
        self.status = match mcp_tools::remove(&data_dir, name) {
            Ok(()) => Some((true, format!("Removed {name}."))),
            Err(err) => Some((false, err)),
        };
        cx.notify();
    }
}

impl Render for ToolServers {
    fn render(&mut self, _: &mut Window, cx: &mut Context<Self>) -> impl IntoElement {
        let theme = cx.theme().clone();
        let off = !Settings::get(cx).ai.on;
        let busy = self.busy;
        let data_dir = Store::services(cx).data_dir.clone();
        let states = mcp_tools::states(&data_dir);
        let mono = theme.mono_font_family.clone();
        let rows = states.into_iter().enumerate().map(|(ix, (server, state))| {
            let (said, bad) = match (&state, server.on) {
                (_, false) => ("Off: agents don't get its tools.".to_owned(), false),
                (State::Waiting, true) => ("Starts when an agent first needs it.".to_owned(), false),
                (State::Ready(tools), true) => {
                    let mut names: Vec<&str> = tools.iter().map(String::as_str).take(SHOWN_TOOLS).collect();
                    if tools.len() > SHOWN_TOOLS {
                        names.push("\u{2026}");
                    }
                    (format!("Running, {} tools: {}", tools.len(), names.join(", ")), false)
                }
                (State::Failed(err), true) => (err.lines().take(6).collect::<Vec<_>>().join("\n"), true),
            };
            let (on_name, remove_name) = (server.name.clone(), server.name.clone());
            h_flex()
                .w_full()
                .gap_2()
                .items_start()
                .child(div().mt_0p5().child(Switch::new(("mcp-on", ix)).checked(server.on).small().disabled(off).on_click(cx.listener(move |this, on: &bool, _, cx| this.set_on(&on_name, *on, cx)))))
                .child(
                    v_flex()
                        .flex_1()
                        .min_w_0()
                        .gap_0p5()
                        .child(div().text_sm().child(server.name.clone()))
                        .child(div().text_xs().font_family(mono.clone()).text_color(theme.muted_foreground).truncate().child(server.line()))
                        .child(div().text_xs().whitespace_normal().text_color(if bad { theme.danger } else { theme.muted_foreground }).child(said)),
                )
                .child(Button::new(("mcp-remove", ix)).ghost().xsmall().icon(Icon::new(Lucide::X)).tooltip("Remove this server").disabled(off).on_click(cx.listener(move |this, _, _, cx| this.remove(&remove_name, cx))))
        });
        let pasted = !self.paste.read(cx).value().trim().is_empty();
        let file = mcp_tools::file(&data_dir);
        v_flex()
            .w_full()
            .gap_3()
            .children(rows)
            .child(field("Add a server: paste its setup text", div().font_family(mono.clone()).child(Textarea::new(&self.paste).disabled(off))))
            .child(
                h_flex()
                    .gap_2()
                    .child(Button::new("mcp-add").small().primary().label("Add").disabled(off || busy || !pasted).on_click(cx.listener(|this, _, window, cx| this.add(window, cx))))
                    .child(Button::new("mcp-start").small().label("Start now").loading(busy).disabled(off || busy).on_click(cx.listener(|this, _, window, cx| this.start(None, window, cx))))
                    .child(Button::new("mcp-open").small().ghost().label("Open file").on_click(move |_, _, cx| {
                        if !file.exists() {
                            let _ = std::fs::write(&file, "{\n  \"mcpServers\": {}\n}\n");
                        }
                        cx.open_with_system(&file);
                    })),
            )
            .children(status_line(&self.status, cx))
    }
}

/// The skills: the user's own, a way to add more from a link after reading
/// them, and the folder they live in.
pub struct SkillsSetup {
    link: Entity<InputState>,
    busy: bool,
    /// Found at the link, waiting for the user to read and install them.
    found: Vec<Found>,
    status: Option<(bool, String)>,
}

impl SkillsSetup {
    pub fn new(window: &mut Window, cx: &mut Context<Self>) -> Self {
        let link = cx.new(|cx| InputState::new(window, cx).placeholder("A GitHub or skills.sh link, or owner/repo"));
        cx.subscribe_in(&link, window, |this, _, event: &InputEvent, window, cx| {
            if let InputEvent::PressEnter { .. } = event {
                this.find(window, cx);
            }
        })
        .detach();
        Self { link, busy: false, found: Vec::new(), status: None }
    }

    fn find(&mut self, window: &mut Window, cx: &mut Context<Self>) {
        let link = self.link.read(cx).value().trim().to_owned();
        if self.busy || link.is_empty() {
            return;
        }
        self.busy = true;
        self.found.clear();
        self.status = None;
        cx.notify();
        cx.spawn_in(window, async move |this, cx| {
            let found = runtime::io(async move { skill_install::find(&link).await }).await;
            let _ = this.update(cx, |this, cx| {
                this.busy = false;
                match found {
                    Ok(found) => this.found = found,
                    Err(err) => this.status = Some((false, err)),
                }
                cx.notify();
            });
        })
        .detach();
    }

    fn install(&mut self, window: &mut Window, cx: &mut Context<Self>) {
        let data_dir = Store::services(cx).data_dir.clone();
        self.status = Some(match skill_install::install(&data_dir, &self.found) {
            Ok(names) => {
                self.found.clear();
                self.link.update(cx, |input, cx| input.set_value("", window, cx));
                (true, format!("Installed {}. Agents read them from their next job.", names.join(", ")))
            }
            Err(err) => (false, err),
        });
        cx.notify();
    }

    fn remove(&mut self, name: &str, cx: &mut Context<Self>) {
        let data_dir = Store::services(cx).data_dir.clone();
        self.status = match skills::remove(&data_dir, name) {
            Ok(()) => Some((true, format!("Moved {name} to the trash."))),
            Err(err) => Some((false, err)),
        };
        cx.notify();
    }
}

impl Render for SkillsSetup {
    fn render(&mut self, _: &mut Window, cx: &mut Context<Self>) -> impl IntoElement {
        let theme = cx.theme().clone();
        let off = !Settings::get(cx).ai.on;
        let busy = self.busy;
        let data_dir = Store::services(cx).data_dir.clone();
        let own = skills::own(&data_dir);
        let built_in = skills::built_in().len();
        let mono = theme.mono_font_family.clone();
        let said = format!(
            "{built_in} come with {APP_NAME}. {}",
            match own.len() {
                0 => "None are yours yet.".to_owned(),
                1 => "1 is yours.".to_owned(),
                n => format!("{n} are yours."),
            }
        );
        let rows = own.into_iter().enumerate().map(|(ix, skill)| {
            let name = skill.name.clone();
            h_flex()
                .w_full()
                .gap_2()
                .items_start()
                .child(Icon::new(Lucide::BookOpen).size(gpui_kit::px(14.)).mt_0p5().text_color(theme.muted_foreground))
                .child(v_flex().flex_1().min_w_0().child(div().text_sm().child(skill.name)).child(div().text_xs().text_color(theme.muted_foreground).truncate().child(skill.description)))
                .child(Button::new(("skill-remove", ix)).ghost().xsmall().icon(Icon::new(Lucide::X)).tooltip("Move to the trash").disabled(off).on_click(cx.listener(move |this, _, _, cx| this.remove(&name, cx))))
        });
        let found = (!self.found.is_empty()).then(|| {
            let count = self.found.len();
            v_flex()
                .gap_3()
                .p_3()
                .rounded_md()
                .border_1()
                .border_color(theme.border)
                .bg(theme.muted)
                .child(
                    div()
                        .text_sm()
                        .whitespace_normal()
                        .child("Read them before you install. A skill steers every agent that reads it: it should never tell an agent to send your data somewhere, or run things you don't expect."),
                )
                .children(self.found.iter().enumerate().map(|(ix, skill)| {
                    let lines: Vec<&str> = skill.text.lines().collect();
                    let mut shown = lines.iter().take(SHOWN_LINES).copied().collect::<Vec<_>>().join("\n");
                    if lines.len() > SHOWN_LINES {
                        shown.push_str(&format!("\n({} more lines)", lines.len() - SHOWN_LINES));
                    }
                    v_flex()
                        .gap_1()
                        .child(h_flex().gap_2().items_center().child(div().text_sm().child(skill.name.clone())).child(div().text_xs().text_color(theme.muted_foreground).child(format!("{} files, from {}", skill.files.len(), skill.from))))
                        .child(div().text_xs().text_color(theme.muted_foreground).whitespace_normal().child(skill.description.clone()))
                        .when(ix < 5, |col| col.child(div().px_2().py_1p5().rounded_md().bg(theme.background).text_xs().font_family(mono.clone()).whitespace_normal().child(shown)))
                }))
                .child(
                    h_flex()
                        .gap_2()
                        .child(Button::new("skills-install").small().primary().label(if count == 1 { "Install".to_owned() } else { format!("Install all {count}") }).disabled(off).on_click(cx.listener(|this, _, window, cx| this.install(window, cx))))
                        .child(Button::new("skills-cancel").small().ghost().label("Cancel").on_click(cx.listener(|this, _, _, cx| {
                            this.found.clear();
                            cx.notify();
                        }))),
                )
        });
        let folder = skills::folder(&data_dir);
        v_flex()
            .w_full()
            .gap_3()
            .child(div().text_sm().text_color(theme.muted_foreground).whitespace_normal().child(said))
            .children(rows)
            .child(
                h_flex()
                    .gap_2()
                    .child(div().flex_1().child(Input::new(&self.link).disabled(off || busy)))
                    .child(Button::new("skills-find").small().label("Find").loading(busy).disabled(off || busy).on_click(cx.listener(|this, _, window, cx| this.find(window, cx))))
                    .child(Button::new("open-skills").small().ghost().label("Open folder").on_click(move |_, _, cx| match std::fs::create_dir_all(&folder) {
                        Ok(()) => cx.open_with_system(&folder),
                        Err(err) => tracing::warn!(%err, "could not make the skills folder"),
                    })),
            )
            .children(found)
            .children(status_line(&self.status, cx))
    }
}
