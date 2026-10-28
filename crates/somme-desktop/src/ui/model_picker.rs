//! Picks the LLM for one use: one model of one provider, from every provider
//! set up. The chat has one, and so has each use in Settings › AI.

use gpui_kit::component::select::{SearchableVec, Select, SelectEvent, SelectGroup, SelectItem, SelectState};
use gpui_kit::component::{ActiveTheme as _, Sizable as _};
use gpui_kit::{
    App, AppContext as _, Context, Entity, IntoElement, ParentElement as _, Render, SharedString, Styled as _, Window, div,
    prelude::FluentBuilder as _, px,
};

use crate::ai::{self, Feature};
use crate::settings::{AiSettings, LlmProvider, Settings};

/// A provider, by id, and one of its models. Empty parts: the main
/// provider, and the provider's own model.
#[derive(Clone, Debug, Default, PartialEq, Eq)]
pub struct Pick {
    pub provider: String,
    pub model: String,
}

/// One row: a model, under its provider.
#[derive(Clone)]
struct ModelRow {
    pick: Pick,
    model: SharedString,
    /// Shown with the model once picked, as the list's heading no longer is.
    provider: SharedString,
}

impl SelectItem for ModelRow {
    type Value = Pick;

    fn title(&self) -> SharedString {
        if self.provider.is_empty() { self.model.clone() } else { format!("{} \u{b7} {}", self.model, self.provider).into() }
    }

    fn render(&self, _: &mut Window, _: &mut App) -> impl IntoElement {
        self.model.clone()
    }

    fn value(&self) -> &Pick {
        &self.pick
    }
}

type Rows = SearchableVec<SelectGroup<ModelRow>>;

/// Where a use keeps its provider and model.
fn slots(ai: &mut AiSettings, feature: Feature) -> Option<(&mut String, &mut String)> {
    match feature {
        Feature::Builder => Some((&mut ai.builder_provider, &mut ai.builder_model)),
        Feature::Decide => Some((&mut ai.decide_provider, &mut ai.decide_model)),
        Feature::Write => Some((&mut ai.write_provider, &mut ai.write_model)),
        Feature::Agent | Feature::Computer => Some((&mut ai.agent_provider, &mut ai.agent_model)),
        Feature::Guard => None,
    }
}

/// What a use has picked, as the list holds it. A model saved without a
/// provider was the main provider's; a provider since removed is no pick.
fn picked(ai: &AiSettings, feature: Feature) -> Pick {
    let (provider, model) = match feature {
        Feature::Builder => (&ai.builder_provider, &ai.builder_model),
        Feature::Decide => (&ai.decide_provider, &ai.decide_model),
        Feature::Write => (&ai.write_provider, &ai.write_model),
        Feature::Agent | Feature::Computer => (&ai.agent_provider, &ai.agent_model),
        Feature::Guard => return Pick::default(),
    };
    let (provider, model) = (provider.trim(), model.trim());
    let owner = match (provider.is_empty(), model.is_empty()) {
        (true, true) => None,
        (true, false) => ai.main(),
        (false, _) => ai.provider(provider),
    };
    owner.map_or_else(Pick::default, |owner| Pick {
        provider: owner.id.clone(),
        model: if model.is_empty() { owner.model.trim().to_owned() } else { model.to_owned() },
    })
}

/// The list: the main model first, then each provider's models.
fn rows(ai: &AiSettings, current: &Pick) -> Vec<SelectGroup<ModelRow>> {
    let mut groups = Vec::new();
    if let Some(main) = ai.main() {
        let model = main.model.trim();
        let label = if model.is_empty() { "Main model".to_owned() } else { format!("Main model ({model})") };
        // Named, as the list keeps a heading's room even when it is empty.
        groups.push(SelectGroup::new("Default").item(ModelRow { pick: Pick::default(), model: label.into(), provider: SharedString::default() }));
    }
    for provider in &ai.providers {
        let mut models = provider.all_models();
        // What is picked shows, even when the provider no longer lists it.
        if current.provider == provider.id && !current.model.is_empty() && !models.contains(&current.model) {
            models.insert(0, current.model.clone());
        }
        let name: SharedString = provider.label().into();
        groups.push(SelectGroup::new(name.clone()).items(models.into_iter().map(|model| ModelRow {
            pick: Pick { provider: provider.id.clone(), model: model.clone() },
            model: model.into(),
            provider: name.clone(),
        })));
    }
    groups
}

pub struct ModelPicker {
    feature: Feature,
    state: Entity<SelectState<Rows>>,
    /// What the list was made from, to make it again when that changes.
    made_from: (Vec<LlmProvider>, String, Pick),
    /// Small and without a border, for the chat.
    compact: bool,
}

impl ModelPicker {
    pub fn new(feature: Feature, compact: bool, window: &mut Window, cx: &mut Context<Self>) -> Self {
        let ai = Settings::get(cx).ai.clone();
        let current = picked(&ai, feature);
        let state = cx.new(|cx| {
            let mut state = SelectState::new(SearchableVec::new(rows(&ai, &current)), None, window, cx).searchable(true);
            state.set_selected_value(&current, window, cx);
            state
        });
        cx.subscribe_in(&state, window, move |_, _, event: &SelectEvent<Rows>, _, cx| {
            if let SelectEvent::Confirm(Some(pick)) = event {
                let pick = pick.clone();
                Settings::update(cx, |settings| {
                    if let Some((provider, model)) = slots(&mut settings.ai, feature) {
                        *provider = pick.provider;
                        *model = pick.model;
                    }
                });
            }
        })
        .detach();
        Self { feature, state, made_from: (ai.providers.clone(), ai.main_provider.clone(), current), compact }
    }

    /// Makes the list again when the providers, the main one or the pick changed elsewhere.
    fn refresh(&mut self, window: &mut Window, cx: &mut Context<Self>) {
        let ai = Settings::get(cx).ai.clone();
        let current = picked(&ai, self.feature);
        let now = (ai.providers.clone(), ai.main_provider.clone(), current.clone());
        if now == self.made_from {
            return;
        }
        self.made_from = now;
        self.state.update(cx, |state, cx| {
            state.set_items(SearchableVec::new(rows(&ai, &current)), window, cx);
            state.set_selected_value(&current, window, cx);
        });
    }
}

impl Render for ModelPicker {
    fn render(&mut self, window: &mut Window, cx: &mut Context<Self>) -> impl IntoElement {
        self.refresh(window, cx);
        let settings = Settings::get(cx);
        let off = !ai::allowed(settings, self.feature);
        if settings.ai.providers.is_empty() {
            return div().text_sm().text_color(cx.theme().muted_foreground).child("Add an LLM in Settings \u{2192} AI.").into_any_element();
        }
        let select = Select::new(&self.state).placeholder("Pick a model").search_placeholder("Find a model or provider").disabled(off);
        if self.compact {
            div().max_w(px(320.)).child(select.xsmall().appearance(false).menu_width(px(320.))).into_any_element()
        } else {
            div().w(px(300.)).child(select).when(off, |el| el.opacity(0.5)).into_any_element()
        }
    }
}
