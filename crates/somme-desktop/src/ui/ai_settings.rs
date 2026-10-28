//! Settings → AI: one switch for all of it, a switch for each feature, and
//! the user's own LLM and Jev keys. Somme works fully with AI off.

use gpui_kit::component::button::{Button, ButtonVariants as _};
use gpui_kit::component::input::{Input, InputEvent, InputState};
use gpui_kit::component::select::{SearchableVec, Select, SelectEvent, SelectGroup, SelectState};
use gpui_kit::component::setting::{NumberFieldOptions, SettingField, SettingGroup, SettingItem, SettingPage};
use gpui_kit::component::{ActiveTheme as _, Disableable as _, Icon, Sizable as _, StyledExt as _, h_flex, v_flex};
use gpui_kit::{
    App, AppContext as _, Context, Entity, IntoElement, ParentElement as _, Render, SharedString, Styled as _, Window, div,
    prelude::FluentBuilder as _, px, relative,
};
use somme_ai::jev::Jev;
use somme_ai::llm::{self, Llm, LlmConfig, PRESETS, Region};

use crate::ai::{self, Feature, KeyName};
use crate::runtime;
use crate::settings::{LlmProvider, Settings};
use crate::store::Store;
use crate::ui::common::{APP_NAME, Lucide, ok_color};
use crate::ui::ai_tools::{SearchSetup, SkillsSetup, ToolServers};
use crate::ui::fields::Choice;
use crate::ui::model_picker::ModelPicker;
use crate::ui::settings_page::switch;

/// A provider from [`PRESETS`], by its place there; None for any other server.
type Provider = Option<usize>;
type ProviderState = Entity<SelectState<SearchableVec<SelectGroup<Choice<Provider>>>>>;
type ModelState = Entity<SelectState<SearchableVec<String>>>;

pub fn ai_page(cx: &App) -> SettingPage {
    // Everything under the main switch waits for it.
    let off = !Settings::get(cx).ai.on;
    SettingPage::new("AI")
        .icon(Icon::new(Lucide::Sparkles))
        .group(
            SettingGroup::new()
                .title("AI")
                .description(format!(
                    "{APP_NAME} works fully without AI. When it is on, it uses your own LLM and Jev keys below. Nothing goes to an AI service while it is off."
                ))
                .item(
                    SettingItem::new("Use AI", switch(|s| s.ai.on, |s, v| s.ai.on = v))
                        .description("Turns every AI feature on or off at once."),
                )
                .item(
                    SettingItem::new("Guard checks", switch(|s| s.ai.guard, |s, v| s.ai.guard = v))
                        .description(
                            "Jev or the LLM checks agents' commands against your guard rules. When off, only the quick check on this computer runs.",
                        )
                        .disabled(off),
                ),
        )
        .group(SettingGroup::new().title("Memory").item(SettingItem::render(|_, _, cx| remembered(cx)).disabled(off)))
        .group(
            SettingGroup::new()
                .title("LLM")
                .description("Add each LLM service you use, each with its own key: a provider, or any server that speaks the OpenAI API. The main one is used unless a use below, or the chat, picks another. A server on this computer, like Ollama, keeps everything here.")
                .item(
                    SettingItem::render(|_, window, cx| div().w_full().child(window.use_keyed_state("ai-llm-providers", cx, LlmProviders::new)))
                        .disabled(off),
                ),
        )
        .group(
            SettingGroup::new()
                .title("Jev")
                .description("Jev answers yes or no questions with how sure it is. The guard asks Jev first, then the LLM.")
                .item(
                    SettingItem::render(|_, window, cx| {
                        div().w_full().child(window.use_keyed_state("ai-jev", cx, |window, cx| KeySetup::new(KeyName::Jev, window, cx)))
                    })
                    .disabled(off),
                ),
        )
        .group(
            SettingGroup::new()
                .title("Web")
                .description("Agents read web pages to look up how to do things. To let them search the web too, pick a search service and add its key.")
                .item(
                    SettingItem::render(|_, window, cx| div().w_full().child(window.use_keyed_state("ai-search", cx, SearchSetup::new)))
                        .disabled(off),
                ),
        )
        .group(
            SettingGroup::new()
                .title("Tool servers (MCP)")
                .description(
                    "More tools for agents, like GitHub, Slack, Notion or a database, from MCP servers. Paste the setup text a server's page shows for Claude or Cursor. Put keys in Automations \u{2192} Vault values and write {{vault.NAME}} for them. Agents ask you before a tool changes anything, and automations use only the tools you let them.",
                )
                .item(
                    SettingItem::render(|_, window, cx| div().w_full().child(window.use_keyed_state("ai-mcp", cx, ToolServers::new)))
                        .disabled(off),
                ),
        )
        .group(
            SettingGroup::new()
                .title("Automations")
                .description("AI steps and building by chatting. Each uses the model above unless you pick another here.")
                .item(
                    SettingItem::new("Build by chatting", switch(|s| s.ai.builder, |s, v| s.ai.builder = v))
                        .description("Describe an automation and the LLM puts its steps on the canvas. Nothing runs until you press Run.")
                        .disabled(off),
                )
                .item(
                    SettingItem::new("Let the builder look around", switch(|s| s.ai.builder_looks, |s, v| s.ai.builder_looks = v))
                        .description("While building, it may run commands that only look, like listing folders and their sizes, on this computer and your servers, so its steps fit the real machine. What they show goes to the LLM with secrets taken out.")
                        .disabled(off),
                )
                .item(model_item("Model for building", "ai-model-builder", Feature::Builder).description("The chat's model. You can pick it in the chat too.").disabled(off))
                .item(
                    SettingItem::new("Decide steps", switch(|s| s.ai.decide, |s, v| s.ai.decide = v))
                        .description("Yes or no questions about a step's output. Jev answers first, then the LLM.")
                        .disabled(off),
                )
                .item(model_item("Model for Decide", "ai-model-decide", Feature::Decide).disabled(off))
                .item(
                    SettingItem::new("Write steps", switch(|s| s.ai.write, |s, v| s.ai.write = v))
                        .description("The LLM writes text, like a short summary for a notification.")
                        .disabled(off),
                )
                .item(model_item("Model for Write", "ai-model-write", Feature::Write).disabled(off))
                .item(
                    SettingItem::new("Agent steps", switch(|s| s.ai.agent, |s, v| s.ai.agent = v))
                        .description(
                            "An LLM with a goal runs commands, reads and changes files on the places you pick. The guard checks each thing it does. Use a model that calls tools.",
                        )
                        .disabled(off),
                )
                .item(model_item("Model for Agent", "ai-model-agent", Feature::Agent).disabled(off))
                .item(
                    SettingItem::new("Agents may use the screen", switch(|s| s.ai.computer, |s, v| s.ai.computer = v))
                        .description(
                            "Agent steps you allow see this computer's screen, click and type, in the apps you name only. Screenshots go to your LLM and are not kept. A bar at the top shows when it happens; press Esc to stop. Use a model that reads images; small local models often miss what they click.",
                        )
                        .disabled(off),
                )
                .item(SettingItem::render(|_, _, cx| screen_access(cx)).disabled(off))
                .item(
                    SettingItem::new(
                        "AI calls per run",
                        SettingField::number_input(
                            NumberFieldOptions { min: 1., max: 1000., step: 1. },
                            |cx| Settings::get(cx).ai.run_ai_calls as f64,
                            |calls, cx| Settings::update(cx, |s| s.ai.run_ai_calls = calls.clamp(1., 1000.) as u32),
                        )
                        .default_value(Settings::default().ai.run_ai_calls as f64),
                    )
                    .description("A run stops asking AI after this many calls.")
                    .disabled(off),
                ),
        )
        .group(
            SettingGroup::new()
                .title("Skills")
                .description("Know-how agents read for kinds of jobs. Add more from a link: the same skills Hermes Agent and Claude use. The assistant saves what worked as new ones, with your OK.")
                .item(
                    SettingItem::render(|_, window, cx| div().w_full().child(window.use_keyed_state("ai-skills", cx, SkillsSetup::new)))
                        .disabled(off),
                ),
        )
}

/// What the assistant learned about this user, set apart so it is easy to
/// see, and to forget what is wrong or private.
fn remembered(cx: &App) -> gpui_kit::Div {
    let data_dir = Store::services(cx).data_dir.clone();
    let facts = crate::automations::memory::load(&data_dir);
    let theme = cx.theme();
    let (primary, border, muted, back, radius) = (theme.primary, theme.border, theme.muted_foreground, theme.background, theme.radius);
    let (headline, said) = match facts.len() {
        0 => ("Nothing remembered yet".to_owned(), "The assistant keeps short facts it learns about you and your machines, like where your projects are."),
        1 => ("1 thing remembered".to_owned(), "Each chat starts with it. Forget it if it is wrong or private."),
        count => (format!("{count} things remembered"), "Each chat starts with these. Forget anything wrong or private."),
    };
    v_flex()
        .w_full()
        .gap_3()
        .p_4()
        .rounded(theme.radius_lg)
        .border_1()
        .border_color(primary.opacity(0.35))
        .bg(primary.opacity(0.05))
        .child(
            h_flex()
                .gap_3()
                .items_center()
                .child(
                    div()
                        .flex_none()
                        .size_9()
                        .rounded_full()
                        .flex()
                        .items_center()
                        .justify_center()
                        .bg(primary.opacity(0.15))
                        .child(Icon::new(Lucide::Brain).size(px(18.)).text_color(primary)),
                )
                .child(
                    v_flex()
                        .min_w_0()
                        .gap_0p5()
                        .child(div().text_base().font_semibold().child(headline))
                        .child(div().text_sm().line_height(relative(1.5)).text_color(muted).whitespace_normal().child(said)),
                ),
        )
        .when(!facts.is_empty(), |card| {
            card.child(v_flex().w_full().rounded(radius).border_1().border_color(border).bg(back).children(
                facts.into_iter().rev().enumerate().map(|(ix, fact)| {
                    let (data_dir, text) = (data_dir.clone(), fact.text.clone());
                    h_flex()
                        .w_full()
                        .gap_2()
                        .items_center()
                        .px_3()
                        .py_2()
                        .when(ix > 0, |row| row.border_t_1().border_color(border))
                        .child(div().flex_1().min_w_0().whitespace_normal().text_sm().line_height(relative(1.5)).child(fact.text))
                        .child(Button::new(("forget-fact", ix)).ghost().xsmall().icon(Icon::new(Lucide::X)).tooltip("Forget this").on_click(
                            move |_, window, _| {
                                crate::automations::memory::forget(&data_dir, &text);
                                window.refresh();
                            },
                        ))
                }),
            ))
        })
}

/// Whether agents can use this computer's screen, and on macOS a button to
/// ask the system for access.
fn screen_access(cx: &App) -> gpui_kit::Div {
    let off = !Settings::get(cx).ai.on;
    let ready = crate::computer::platform().and_then(|platform| platform.ready());
    let asks = ready.is_err() && cfg!(target_os = "macos");
    let said = match ready {
        Ok(()) => format!("{APP_NAME} can see the screen, click and type here."),
        Err(err) => err,
    };
    h_flex()
        .w_full()
        .gap_2()
        .items_center()
        .child(div().flex_1().text_sm().text_color(cx.theme().muted_foreground).child(said))
        .when(asks, |row| {
            row.child(Button::new("screen-access").small().label("Ask macOS").disabled(off).on_click(|_, _, _| {
                if let Ok(platform) = crate::computer::platform() {
                    platform.ask_for_access();
                }
            }))
        })
}

/// A model name for one use. Empty: the LLM's model.
/// A row to pick the provider and model for one use.
fn model_item(title: &'static str, id: &'static str, feature: Feature) -> SettingItem {
    SettingItem::new(title, SettingField::render(move |_, window, cx| window.use_keyed_state(id, cx, |window, cx| ModelPicker::new(feature, false, window, cx))))
}

/// The LLM providers: a row for each, and the fields of the one being set up.
pub struct LlmProviders {
    /// The provider whose fields show, and those fields.
    editing: Option<(String, Entity<KeySetup>)>,
    /// The provider waiting for a second click to be removed.
    removing: Option<String>,
}

impl LlmProviders {
    fn new(window: &mut Window, cx: &mut Context<Self>) -> Self {
        let mut this = Self { editing: None, removing: None };
        // With one provider, its fields show at once, as before there could be more.
        if let [only] = Settings::get(cx).ai.providers.as_slice() {
            let id = only.id.clone();
            this.edit(id, window, cx);
        }
        this
    }

    fn edit(&mut self, id: String, window: &mut Window, cx: &mut Context<Self>) {
        let which = KeyName::Llm(id.clone());
        self.editing = Some((id, cx.new(|cx| KeySetup::new(which, window, cx))));
        self.removing = None;
        cx.notify();
    }

    fn add(&mut self, window: &mut Window, cx: &mut Context<Self>) {
        let provider = LlmProvider::new(&Settings::get(cx).ai.providers);
        let id = provider.id.clone();
        Settings::update(cx, |s| {
            if s.ai.providers.is_empty() {
                s.ai.main_provider = provider.id.clone();
            }
            s.ai.providers.push(provider);
        });
        self.edit(id, window, cx);
    }

    fn make_main(&mut self, id: &str, cx: &mut Context<Self>) {
        let id = id.to_owned();
        Settings::update(cx, |s| s.ai.main_provider = id);
    }

    /// Removes a provider and its key. Uses that picked it go back to the main one.
    fn remove(&mut self, id: &str, cx: &mut Context<Self>) {
        let id = id.to_owned();
        Settings::update(cx, |s| {
            s.ai.providers.retain(|provider| provider.id != id);
            if s.ai.main_provider == id {
                s.ai.main_provider = s.ai.providers.first().map(|provider| provider.id.clone()).unwrap_or_default();
            }
        });
        if self.editing.as_ref().is_some_and(|(editing, _)| *editing == id) {
            self.editing = None;
        }
        self.removing = None;
        let services = Store::services(cx);
        cx.spawn(async move |_, cx| {
            let removed = runtime::io({
                let services = services.clone();
                async move { ai::save_key(&services, &KeyName::Llm(id), "").await }
            })
            .await;
            if let Err(err) = removed {
                tracing::warn!(%err, "could not remove a provider's key");
            }
            cx.update(|cx| ai::check_saved_keys(services, cx));
        })
        .detach();
        cx.notify();
    }
}

impl Render for LlmProviders {
    fn render(&mut self, _: &mut Window, cx: &mut Context<Self>) -> impl IntoElement {
        let theme = cx.theme().clone();
        let ai = Settings::get(cx).ai.clone();
        let off = !ai.on;
        let saved = cx.try_global::<ai::SavedKeys>().cloned().unwrap_or_default();
        let main = ai.main().map(|main| main.id.clone());
        let editing = self.editing.as_ref().map(|(id, _)| id.clone());
        let rows: Vec<_> = ai
            .providers
            .iter()
            .enumerate()
            .map(|(ix, provider)| {
                let id = provider.id.clone();
                let is_main = main.as_deref() == Some(id.as_str());
                let open = editing.as_deref() == Some(id.as_str());
                let removing = self.removing.as_deref() == Some(id.as_str());
                let ready = ai::is_ready(provider, &saved);
                let model = provider.model.trim();
                let detail = match (model.is_empty(), ready) {
                    (true, _) => "No model picked yet".to_owned(),
                    (false, true) => model.to_owned(),
                    (false, false) => format!("{model} \u{b7} needs a key"),
                };
                let row = h_flex()
                    .w_full()
                    .gap_3()
                    .items_center()
                    .px_3()
                    .py_2()
                    .when(ix > 0, |row| row.border_t_1().border_color(theme.border))
                    .child(
                        Icon::new(if ready { Lucide::CircleCheck } else { Lucide::CircleDashed })
                            .size(px(16.))
                            .text_color(if ready { ok_color(cx) } else { theme.muted_foreground }),
                    )
                    .child(
                        v_flex()
                            .flex_1()
                            .min_w_0()
                            .child(h_flex().gap_2().items_center().child(div().text_sm().font_medium().child(provider.label())).when(is_main, |name| {
                                name.child(div().px_1p5().rounded(theme.radius).bg(theme.primary.opacity(0.15)).text_xs().text_color(theme.primary).child("Main"))
                            }))
                            .child(div().text_sm().text_color(theme.muted_foreground).truncate().child(detail)),
                    );
                let row = if removing {
                    let yes = id.clone();
                    row.child(div().text_sm().child("Remove it and its key?"))
                        .child(Button::new(("llm-remove-yes", ix)).small().danger().label("Remove").on_click(cx.listener(move |this, _, _, cx| this.remove(&yes, cx))))
                        .child(Button::new(("llm-remove-no", ix)).small().ghost().label("Cancel").on_click(cx.listener(|this, _, _, cx| {
                            this.removing = None;
                            cx.notify();
                        })))
                } else {
                    let (main_id, edit_id, remove_id) = (id.clone(), id.clone(), id.clone());
                    row.when(!is_main, |row| {
                        row.child(Button::new(("llm-main", ix)).small().ghost().label("Make main").disabled(off).on_click(cx.listener(move |this, _, _, cx| this.make_main(&main_id, cx))))
                    })
                    .child(Button::new(("llm-edit", ix)).small().label(if open { "Close" } else { "Edit" }).disabled(off).on_click(cx.listener(move |this, _, window, cx| {
                        if open {
                            this.editing = None;
                            cx.notify();
                        } else {
                            this.edit(edit_id.clone(), window, cx);
                        }
                    })))
                    .child(Button::new(("llm-remove", ix)).small().ghost().icon(Icon::new(Lucide::Trash)).tooltip("Remove").disabled(off).on_click(cx.listener(move |this, _, _, cx| {
                        this.removing = Some(remove_id.clone());
                        cx.notify();
                    })))
                };
                let form = self.editing.as_ref().filter(|(editing, _)| *editing == id).map(|(_, form)| div().w_full().pr_3().pb_3().pl(px(40.)).child(form.clone()));
                v_flex().w_full().child(row).children(form)
            })
            .collect();
        v_flex()
            .w_full()
            .gap_3()
            .when(rows.is_empty(), |col| col.child(div().text_sm().text_color(theme.muted_foreground).child("No LLM yet. Add one to use AI.")))
            .when(!rows.is_empty(), |col| col.child(v_flex().w_full().rounded(theme.radius).border_1().border_color(theme.border).children(rows)))
            .child(
                h_flex().child(
                    Button::new("llm-add")
                        .small()
                        .when(ai.providers.is_empty(), |button| button.primary())
                        .icon(Icon::new(Lucide::Plus))
                        .label("Add provider")
                        .disabled(off)
                        .on_click(cx.listener(|this, _, window, cx| this.add(window, cx))),
                ),
            )
    }
}

/// The fields for one service: the LLM or Jev. For the LLM: pick a
/// provider, paste the key, then pick one of the models it lists.
pub struct KeySetup {
    which: KeyName,
    /// Only an LLM provider has these.
    name: Option<Entity<InputState>>,
    provider: Option<ProviderState>,
    base_url: Option<Entity<InputState>>,
    model: Entity<InputState>,
    /// The models the server listed, to pick from.
    model_list: Option<ModelState>,
    /// The user types the model instead of picking it.
    typing_model: bool,
    key: Entity<InputState>,
    key_saved: bool,
    busy: bool,
    /// The last result: whether it went well, and what happened.
    status: Option<(bool, String)>,
}

/// The providers, grouped by where their servers are.
fn provider_groups() -> Vec<SelectGroup<Choice<Provider>>> {
    let group = |title: &'static str, region: Region| {
        SelectGroup::new(title).items(
            PRESETS
                .iter()
                .enumerate()
                .filter(|(_, preset)| preset.region == region)
                .map(|(ix, preset)| Choice { value: Some(ix), label: preset.name.into() }),
        )
    };
    vec![
        group("Popular", Region::Global),
        group("China", Region::China),
        group("On this computer", Region::Local),
        SelectGroup::new("Other").item(Choice { value: None, label: "Another OpenAI-compatible server".into() }),
    ]
}

fn provider_of(base_url: &str) -> Provider {
    let preset = llm::preset_for(base_url)?;
    PRESETS.iter().position(|known| known == preset)
}

impl KeySetup {
    fn new(which: KeyName, window: &mut Window, cx: &mut Context<Self>) -> Self {
        let ai = Settings::get(cx).ai.clone();
        let saved = match &which {
            KeyName::Llm(id) => ai.provider(id).cloned().unwrap_or_default(),
            KeyName::Jev | KeyName::Search => LlmProvider::default(),
        };
        let (name, provider, base_url) = if let KeyName::Llm(_) = &which {
            let name = cx.new(|cx| InputState::new(window, cx).placeholder(saved.label()).default_value(saved.name.clone()));
            let base_url =
                cx.new(|cx| InputState::new(window, cx).placeholder("https://api.openai.com/v1").default_value(saved.base_url.clone()));
            let picked = provider_of(&saved.base_url);
            let provider = cx.new(|cx| {
                let mut state = SelectState::new(SearchableVec::new(provider_groups()), None, window, cx).searchable(true);
                if !saved.base_url.trim().is_empty() {
                    state.set_selected_value(&picked, window, cx);
                }
                state
            });
            cx.subscribe_in(&provider, window, |this, _, event: &SelectEvent<_>, window, cx| {
                if let SelectEvent::Confirm(Some(picked)) = event {
                    this.pick_provider(*picked, window, cx);
                }
            })
            .detach();
            // The provider follows the address, and the note under it says where text goes.
            cx.subscribe_in(&base_url, window, |this, input, event: &InputEvent, window, cx| {
                if matches!(event, InputEvent::Change) {
                    let picked = provider_of(&input.read(cx).value());
                    if let Some(provider) = &this.provider {
                        provider.update(cx, |state, cx| state.set_selected_value(&picked, window, cx));
                    }
                    cx.notify();
                }
            })
            .detach();
            (Some(name), Some(provider), Some(base_url))
        } else {
            (None, None, None)
        };
        let (model_hint, model) = match &which {
            KeyName::Llm(_) => ("Type the model's name, like gpt-4o-mini", saved.model.clone()),
            KeyName::Jev | KeyName::Search => ("Model", ai.jev_model),
        };
        let model = cx.new(|cx| InputState::new(window, cx).placeholder(model_hint).default_value(model));
        let key = cx.new(|cx| InputState::new(window, cx).placeholder("Paste your API key").masked(true));
        let services = Store::services(cx);
        let name_of_key = which.clone();
        cx.spawn(async move |this, cx| {
            let saved = runtime::io(async move { ai::has_key(&services, &name_of_key).await }).await;
            let _ = this.update(cx, |this, cx| {
                this.key_saved = saved;
                cx.notify();
            });
        })
        .detach();
        Self {
            which,
            name,
            provider,
            base_url,
            model,
            model_list: None,
            typing_model: false,
            key,
            key_saved: false,
            busy: false,
            status: None,
        }
    }

    fn text(input: &Entity<InputState>, cx: &Context<Self>) -> String {
        input.read(cx).value().trim().to_owned()
    }

    /// Fills in the provider's address. A server on this computer needs no
    /// key, so its models are listed at once.
    fn pick_provider(&mut self, picked: Provider, window: &mut Window, cx: &mut Context<Self>) {
        let Some(base_url) = self.base_url.clone() else { return };
        let preset = picked.and_then(|ix| PRESETS.get(ix));
        base_url.update(cx, |input, cx| input.set_value(preset.map_or("", |preset| preset.base_url), window, cx));
        self.model_list = None;
        self.typing_model = false;
        self.status = None;
        match preset {
            Some(preset) if !preset.needs_key => self.run(Then::Models, window, cx),
            Some(preset) => self.status = Some((true, format!("Paste your {} key, then press Save to see its models.", preset.name))),
            None => self.status = Some((true, "Type the server's address, up to the version, like https://example.com/v1.".into())),
        }
        cx.notify();
    }

    /// Uses a model picked from the list.
    fn pick_model(&mut self, name: String, window: &mut Window, cx: &mut Context<Self>) {
        self.model.update(cx, |input, cx| input.set_value(name.clone(), window, cx));
        self.save_fields(cx);
        self.status = Some((true, format!("Using {name}.")));
        cx.notify();
    }

    /// Saves the name, address and model to the settings.
    fn save_fields(&self, cx: &mut Context<Self>) {
        let model = Self::text(&self.model, cx);
        let name = self.name.as_ref().map(|input| Self::text(input, cx)).unwrap_or_default();
        let base_url = self.base_url.as_ref().map(|input| Self::text(input, cx).trim_end_matches('/').to_owned());
        let which = self.which.clone();
        Settings::update(cx, |s| match &which {
            KeyName::Llm(id) => {
                if let Some(provider) = s.ai.provider_mut(id) {
                    provider.name = name;
                    provider.base_url = base_url.unwrap_or_default();
                    provider.model = model;
                }
            }
            KeyName::Jev => {
                s.ai.jev_model = if model.is_empty() { somme_ai::jev::DEFAULT_MODEL.to_owned() } else { model };
            }
            // Its own fields save it.
            KeyName::Search => {}
        });
    }

    /// Saves everything, then does `then` with the service: test it, or
    /// list its models. Saving the LLM's key lists its models too.
    fn run(&mut self, then: Then, window: &mut Window, cx: &mut Context<Self>) {
        if self.busy {
            return;
        }
        self.save_fields(cx);
        let typed = Self::text(&self.key, cx);
        let (services, settings, which) = (Store::services(cx), Settings::get(cx).clone(), self.which.clone());
        let provider = match &which {
            KeyName::Llm(id) => settings.ai.provider(id).cloned(),
            KeyName::Jev | KeyName::Search => None,
        };
        self.busy = true;
        self.status = None;
        cx.notify();
        let saving_key = !typed.is_empty() || then == Then::RemoveKey;
        let then = if then == Then::Save && provider.as_ref().is_some_and(|provider| !provider.base_url.is_empty()) { Then::Models } else { then };
        let listed_for = provider.as_ref().map(|provider| provider.id.clone());
        cx.spawn_in(window, async move |this, cx| {
            let result = runtime::io(async move {
                if saving_key {
                    ai::save_key(&services, &which, &typed).await.map_err(|err| format!("Could not save the key: {err:#}"))?;
                }
                let keys = ai::keys(&services, &settings).await;
                match (then, provider) {
                    (Then::Save, _) => Ok(Done::Said("Saved.".into())),
                    (Then::RemoveKey, _) => Ok(Done::Said("The key is removed.".into())),
                    (Then::Test, Some(provider)) => {
                        let config = ai::config_of(&provider, &provider.model, &keys).ok_or("Pick a model first.")?;
                        let answer = Llm::new(&config).test().await.map_err(|err| err.to_string())?;
                        Ok(Done::Said(format!("It works. The model said \u{201c}{answer}\u{201d}.")))
                    }
                    (Then::Test, None) => {
                        let key = keys.jev.ok_or("Paste your Jev key first.")?;
                        Jev::new(key, settings.ai.jev_model.clone()).test().await.map_err(|err| err.to_string())?;
                        Ok(Done::Said("It works.".into()))
                    }
                    (Then::Models, provider) => {
                        let provider = provider.ok_or("Only an LLM lists models.")?;
                        if provider.base_url.trim().is_empty() {
                            return Err("Pick a provider or type the address first.".into());
                        }
                        let config = LlmConfig { base_url: provider.base_url.clone(), api_key: keys.llm.get(&provider.id).cloned(), model: provider.model.clone() };
                        // A failed list still leaves the model to type.
                        Ok(Llm::new(&config).models().await.map_or_else(|err| Done::NoModels(err.to_string()), Done::Models))
                    }
                }
            })
            .await;
            let _ = this.update_in(cx, |this, window, cx| {
                this.busy = false;
                // The models it listed are kept, for the chat and each use to pick from.
                if let (Ok(Done::Models(models)), Some(id)) = (&result, &listed_for) {
                    let models = models.clone();
                    Settings::update(cx, |s| {
                        if let Some(provider) = s.ai.provider_mut(id) {
                            provider.models = models;
                        }
                    });
                }
                if saving_key && result.is_ok() {
                    this.key_saved = then != Then::RemoveKey;
                    this.key.update(cx, |input, cx| input.set_value("", window, cx));
                    ai::check_saved_keys(Store::services(cx), cx);
                }
                this.status = Some(match result {
                    Ok(Done::Said(text)) => (true, text),
                    Ok(Done::Models(models)) if !models.is_empty() => this.show_models(models, window, cx),
                    Ok(Done::Models(_)) => this.no_models("The server listed no models.".into()),
                    Ok(Done::NoModels(err)) => this.no_models(format!("Could not list models: {err}.")),
                    Err(err) => (false, err),
                });
                cx.notify();
            });
        })
        .detach();
    }

    /// Puts the listed models in the model dropdown.
    fn show_models(&mut self, models: Vec<String>, window: &mut Window, cx: &mut Context<Self>) -> (bool, String) {
        let count = models.len();
        let current = Self::text(&self.model, cx);
        let known = models.contains(&current);
        let list = cx.new(|cx| {
            let mut state = SelectState::new(SearchableVec::new(models), None, window, cx).searchable(true);
            if known {
                state.set_selected_value(&current, window, cx);
            }
            state
        });
        cx.subscribe_in(&list, window, |this, _, event: &SelectEvent<_>, window, cx| {
            if let SelectEvent::Confirm(Some(name)) = event {
                this.pick_model(name.clone(), window, cx);
            }
        })
        .detach();
        self.model_list = Some(list);
        self.typing_model = !current.is_empty() && !known;
        let said = if count == 1 { "Found 1 model.".to_owned() } else { format!("Found {count} models.") };
        (true, if known { format!("{said} Using {current}.") } else { format!("{said} Pick one.") })
    }

    fn no_models(&mut self, why: String) -> (bool, String) {
        self.model_list = None;
        self.typing_model = true;
        (false, format!("{why} Type the model's name instead."))
    }

    fn where_text_goes(&self, cx: &Context<Self>) -> Option<String> {
        let address = Self::text(self.base_url.as_ref()?, cx);
        if address.is_empty() {
            return None;
        }
        if llm::is_local(&address) {
            return Some("This server is on this computer, so nothing leaves it.".into());
        }
        let host = address.split_once("://").map_or(address.as_str(), |(_, rest)| rest).split('/').next().unwrap_or_default();
        Some(format!("Commands and text go to {host}. {APP_NAME} hides the passwords and keys it knows first."))
    }
}

#[derive(Clone, Copy, PartialEq, Eq)]
enum Then {
    Save,
    Test,
    Models,
    RemoveKey,
}

enum Done {
    Said(String),
    Models(Vec<String>),
    /// Listing failed, with why.
    NoModels(String),
}

fn field(label: &'static str, input: impl IntoElement) -> impl IntoElement {
    v_flex().gap_1().child(div().text_sm().child(label)).child(input)
}

impl Render for KeySetup {
    fn render(&mut self, _: &mut Window, cx: &mut Context<Self>) -> impl IntoElement {
        let theme = cx.theme().clone();
        let off = !Settings::get(cx).ai.on;
        let (id, is_llm) = match self.which {
            KeyName::Llm(_) => ("llm", true),
            KeyName::Jev | KeyName::Search => ("jev", false),
        };
        let hint = |text: String| div().text_xs().text_color(theme.muted_foreground).child(SharedString::from(text));
        let local = self.base_url.as_ref().is_some_and(|input| llm::is_local(&Self::text(input, cx)));
        let key_hint = if self.key_saved {
            "A key is saved, locked with your master password. Paste a new one to replace it."
        } else if local {
            "A server on this computer needs no key."
        } else {
            "No key is saved yet."
        };
        let busy = self.busy;
        let model = match &self.model_list {
            Some(list) if !self.typing_model => v_flex()
                .gap_1()
                .child(Select::new(list).placeholder("Pick a model").search_placeholder("Find a model").disabled(off || busy))
                .child(
                    h_flex().child(
                        Button::new("llm-type-model")
                            .xsmall()
                            .ghost()
                            .label("Type a name instead")
                            .disabled(off)
                            .on_click(cx.listener(|this, _, _, cx| {
                                this.typing_model = true;
                                cx.notify();
                            })),
                    ),
                ),
            list => v_flex().gap_1().child(Input::new(&self.model).disabled(off)).when(list.is_some(), |col| {
                col.child(
                    h_flex().child(
                        Button::new("llm-pick-model")
                            .xsmall()
                            .ghost()
                            .label("Pick from the list")
                            .disabled(off)
                            .on_click(cx.listener(|this, _, _, cx| {
                                this.typing_model = false;
                                cx.notify();
                            })),
                    ),
                )
            }),
        };
        let buttons = h_flex()
            .gap_2()
            .child(
                Button::new(format!("{id}-save"))
                    .small()
                    .primary()
                    .label("Save")
                    .disabled(off || busy)
                    .on_click(cx.listener(|this, _, window, cx| this.run(Then::Save, window, cx))),
            )
            .when(is_llm, |row| {
                row.child(
                    Button::new("llm-models")
                        .small()
                        .label("Find models")
                        .disabled(off || busy)
                        .on_click(cx.listener(|this, _, window, cx| this.run(Then::Models, window, cx))),
                )
            })
            .child(
                Button::new(format!("{id}-test"))
                    .small()
                    .label("Test")
                    .loading(busy)
                    .disabled(off || busy)
                    .on_click(cx.listener(|this, _, window, cx| this.run(Then::Test, window, cx))),
            )
            .when(self.key_saved, |row| {
                row.child(
                    Button::new(format!("{id}-remove-key"))
                        .small()
                        .ghost()
                        .icon(Icon::new(Lucide::Trash))
                        .label("Remove key")
                        .disabled(off || busy)
                        .on_click(cx.listener(|this, _, window, cx| this.run(Then::RemoveKey, window, cx))),
                )
            });
        let status = self.status.clone().map(|(ok, text)| {
            div().text_sm().text_color(if ok { ok_color(cx) } else { theme.danger }).child(SharedString::from(text))
        });
        v_flex()
            .w_full()
            .gap_3()
            .when_some(self.name.clone(), |col, name| col.child(field("Name", Input::new(&name).disabled(off))))
            .when_some(self.provider.clone(), |col, provider| {
                col.child(field("Provider", Select::new(&provider).placeholder("Pick a provider").search_placeholder("Find a provider").disabled(off)))
            })
            .when_some(self.base_url.clone(), |col, base_url| {
                col.child(field("Address", Input::new(&base_url).disabled(off))).children(self.where_text_goes(cx).map(&hint))
            })
            .child(field("API key", Input::new(&self.key).mask_toggle().disabled(off)))
            .child(hint(key_hint.into()))
            .child(field("Model", model))
            .child(buttons)
            .children(status)
    }
}
