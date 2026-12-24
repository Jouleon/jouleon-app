//! App actions (v3.4.0, jouleon/jouleon#380): what the assistant and the typed commands can do
//! in the app, and the saved conversation.
//!
//! This module is a `rust_input` of `flutter_rust_bridge` (see `app/flutter_rust_bridge.yaml`);
//! the generated Dart code lives in `app/lib/src/rust/app_actions.dart`. Pure mapping: the
//! actions and commands are defined in `jouleon_ai::{app_actions, commands}`, the changes are
//! made by `jouleon_io::apply_edits`. The app runs an action (`app/lib/src/shell/app_actions.dart`)
//! and answers with what it did.

use std::sync::Mutex;

use flutter_rust_bridge::DartFnFuture;
use jouleon_ai::app_actions::{
    calculates_at_once, change_document, changes_text, new_document, project_inputs, AppAction,
    AppHost, NewProject, OpenProject,
};
use jouleon_ai::assistant::{Language, PastTurn};
use jouleon_ai::commands::{self, CommandContext};
use jouleon_io::{AppliedEdit, Edit, EditOutcome, EditValue};
use serde_json::Value;

use crate::api::{AssistantSession, ProjectFileDto};

/// Kind of an [`AppActionDto`] (`jouleon_ai::app_actions::AppAction`).
#[derive(Debug, Clone, Copy, PartialEq, Eq)]
pub enum AppActionKindDto {
    /// Shows the view [`AppActionDto::view`].
    OpenView,
    /// Runs the open project.
    Calculate,
    /// Shows [`AppActionDto::signals`] in the plot view.
    Plot,
    /// Replaces the open project with a new one ([`app_new_project_file`]).
    NewProject,
    /// Opens the bundled example [`AppActionDto::example`].
    OpenExample,
    /// Opens the project [`AppActionDto::recent`] of the recent list.
    OpenRecent,
    /// Changes values of the open project ([`app_apply_edits`] with [`AppActionDto::values`]).
    ChangeProject,
    /// Takes back the last change made by an action.
    Undo,
}

/// One value to set (`jouleon_io::Edit`): exactly one of `number` and `text` is given.
#[derive(Debug, Clone, PartialEq)]
pub struct AppEditDto {
    /// Key of the parameter, e.g. `f_sw`, `t_ambient`, `R1.r`.
    pub parameter: String,
    /// New value in the SI unit of the parameter (temperatures in °C).
    pub number: Option<f64>,
    /// New text value: a library id, a mode, a name.
    pub text: Option<String>,
}

/// One action for the app; the fields that its [`kind`](Self::kind) does not use are empty.
#[derive(Debug, Clone, PartialEq)]
pub struct AppActionDto {
    pub kind: AppActionKindDto,
    /// Name of the view (`jouleon_ai::app_actions::APP_VIEWS`).
    pub view: String,
    /// Signals or expressions to plot.
    pub signals: Vec<String>,
    /// Template of a new project (its name in the project file), `None` for a netlist.
    pub template: Option<String>,
    /// SPICE netlist of a new own circuit.
    pub netlist: Option<String>,
    /// Name of a new project; `None`: the default name.
    pub name: Option<String>,
    /// Values of a change, or those of a new project that differ from the template's.
    pub values: Vec<AppEditDto>,
    /// Example id: its file name without extension.
    pub example: String,
    /// Index in the recent list, counted from 0.
    pub recent: u32,
}

/// What the app did with an [`AppActionDto`].
#[derive(Debug, Clone, PartialEq)]
pub struct AppActionReplyDto {
    /// Result for the model as JSON (ignored when `error` is set).
    pub result_json: String,
    /// Why the action could not run.
    pub error: Option<String>,
    /// `.jouleon` text of the project that is open now; `None`: none, or it cannot be saved.
    pub project_json: Option<String>,
}

/// One value that a change replaces (`jouleon_io::AppliedEdit`).
#[derive(Debug, Clone, PartialEq)]
pub struct AppChangeDto {
    /// Key of the parameter.
    pub parameter: String,
    /// Symbol as the forms show it, e.g. `f_sw`.
    pub symbol: String,
    /// SI unit of the numbers; empty for a dimensionless value or a text.
    pub unit: String,
    /// Value before; both `None`: it was not set.
    pub old_number: Option<f64>,
    pub old_text: Option<String>,
    /// Value after; both `None`: it is not set any more.
    pub new_number: Option<f64>,
    pub new_text: Option<String>,
    /// The change as text for the model, e.g. `f_sw: 200 kHz → 400 kHz`.
    pub model_text: String,
}

/// A project with changed values and the values that differ.
#[derive(Debug, Clone, PartialEq)]
pub struct AppEditOutcomeDto {
    pub file: ProjectFileDto,
    pub changes: Vec<AppChangeDto>,
}

/// A name that the app shows and the key that it stands for in a command, e.g.
/// `("Ergebnisse", "results")`.
#[derive(Debug, Clone, PartialEq, Eq)]
pub struct AppNameDto {
    pub name: String,
    pub key: String,
}

/// A typed line that is a command: either the `action` or the `error` text is given.
#[derive(Debug, Clone, PartialEq)]
pub struct AppCommandDto {
    pub action: Option<AppActionDto>,
    /// Why the command cannot run, in the language asked for.
    pub error: Option<String>,
}

/// One entry of the completion list (`jouleon_ai::commands::Completion`).
#[derive(Debug, Clone, PartialEq, Eq)]
pub struct AppCompletionDto {
    /// The whole input after the entry is taken.
    pub text: String,
    pub label: String,
    pub detail: String,
}

/// One earlier turn of a saved conversation (`jouleon_ai::assistant::PastTurn`).
#[derive(Debug, Clone, PartialEq, Eq)]
pub struct AssistantPastTurnDto {
    pub user: String,
    /// The answer as shown; empty for a turn without one.
    pub answer: String,
    /// JSON results of the turn's tool calls, the sources of the numbers in later answers.
    pub tool_results: Vec<String>,
}

/// Lets the model of `session` operate the app: `run` performs one action in Dart and answers
/// when it has ended, also while the user decides about a change. The worker thread of the
/// running message waits for it.
pub fn assistant_set_app_host(
    session: &AssistantSession,
    run: impl Fn(AppActionDto) -> DartFnFuture<AppActionReplyDto> + Send + Sync + 'static,
) {
    session.inner.set_app_host(app_host(Box::new(move |a| {
        crate::assistant::block_on(run(a))
    })));
}

/// The app behind `run`, which performs one action and blocks until it has ended.
pub(crate) fn app_host(run: Box<AppRun>) -> Box<dyn AppHost> {
    Box::new(DartHost {
        run,
        project: Mutex::new(None),
    })
}

/// Continues the conversation `turns` (oldest first) in `session`, after a restart or a change
/// of model or language. Waits for a running message.
pub fn assistant_restore(session: &AssistantSession, turns: Vec<AssistantPastTurnDto>) {
    let turns: Vec<PastTurn> = turns
        .into_iter()
        .map(|t| PastTurn {
            user: t.user,
            answer: t.answer,
            tool_results: t.tool_results,
        })
        .collect();
    session.inner.restore(&turns);
}

/// `file` with `values` set (`jouleon_io::apply_edits`): all of them or, with the error text,
/// none. Parts of the user library `user_library_json` are embedded when they are used.
#[flutter_rust_bridge::frb(sync)]
pub fn app_apply_edits(
    file: ProjectFileDto,
    values: Vec<AppEditDto>,
    user_library_json: Option<String>,
) -> Result<AppEditOutcomeDto, String> {
    let doc = crate::sim::to_document(&file)?;
    let edits = values
        .into_iter()
        .map(edit)
        .collect::<Result<Vec<_>, _>>()?;
    let library = library(user_library_json.as_deref())?;
    outcome(change_document(&doc, &edits, &library)?)
}

/// The project of a [`AppActionKindDto::NewProject`] action, with the values that differ from
/// the template's defaults.
#[flutter_rust_bridge::frb(sync)]
pub fn app_new_project_file(
    action: AppActionDto,
    user_library_json: Option<String>,
) -> Result<AppEditOutcomeDto, String> {
    let AppAction::NewProject { source, name } = from_dto(action)? else {
        return Err("not a new project".into());
    };
    let library = library(user_library_json.as_deref())?;
    let mut o = new_document(&source, name.as_deref(), &library)?;
    // The stored schematic of a template, as in a project from the start page. An operating point
    // that cannot be drawn leaves it out; the calculation then says what is wrong.
    let _ = o.document.refresh_template_schematic();
    outcome(o)
}

/// The values that differ between two states of one project, e.g. what an undo took back.
/// Empty for two different projects.
#[flutter_rust_bridge::frb(sync)]
pub fn app_changed_parameters(
    before: ProjectFileDto,
    after: ProjectFileDto,
) -> Result<Vec<AppChangeDto>, String> {
    let (a, b) = (
        crate::sim::to_document(&before)?,
        crate::sim::to_document(&after)?,
    );
    Ok(changes(&jouleon_io::changed_parameters(
        &a.project, &b.project,
    )))
}

/// Name and inputs of `file` for the model, as JSON (`{"name", "inputs"}`).
#[flutter_rust_bridge::frb(sync)]
pub fn app_project_inputs(file: ProjectFileDto) -> Result<String, String> {
    Ok(project_inputs(&crate::sim::to_document(&file)?).to_string())
}

/// True if a new project is calculated without asking: a template in the closed-form analytic
/// mode, which takes no noticeable time.
#[flutter_rust_bridge::frb(sync)]
pub fn app_calculates_at_once(file: ProjectFileDto) -> Result<bool, String> {
    Ok(calculates_at_once(&crate::sim::to_document(&file)?))
}

/// The command in the input line `text`; `None` for a text that is not a command, so for a
/// message to the assistant. `names` are the app's own names of views, templates and
/// parameters, `language` is that of the error text (`de`, `en`).
#[flutter_rust_bridge::frb(sync)]
pub fn app_parse_command(
    text: String,
    file: Option<ProjectFileDto>,
    names: Vec<AppNameDto>,
    language: String,
) -> Option<AppCommandDto> {
    with_context(file, names, Vec::new(), |c| {
        commands::parse(&text, c).map(|r| match r {
            Ok(a) => AppCommandDto {
                action: Some(to_dto(a)),
                error: None,
            },
            Err(e) => AppCommandDto {
                action: None,
                error: Some(e.message(language_of(&language))),
            },
        })
    })
}

/// What the input line `text` can go on with; empty if nothing fits. `examples` are the ids of
/// the bundled examples, the rest as in [`app_parse_command`].
#[flutter_rust_bridge::frb(sync)]
pub fn app_complete_command(
    text: String,
    file: Option<ProjectFileDto>,
    names: Vec<AppNameDto>,
    examples: Vec<String>,
    language: String,
) -> Vec<AppCompletionDto> {
    with_context(file, names, examples, |c| {
        commands::complete(&text, c, language_of(&language))
            .into_iter()
            .map(|c| AppCompletionDto {
                text: c.text,
                label: c.label,
                detail: c.detail,
            })
            .collect()
    })
}

type AppRun = dyn Fn(AppActionDto) -> AppActionReplyDto + Send + Sync;

/// The app behind a Dart callback.
struct DartHost {
    run: Box<AppRun>,
    /// The project of the last reply.
    project: Mutex<Option<Value>>,
}

impl AppHost for DartHost {
    fn run(&self, action: AppAction) -> Result<Value, String> {
        let reply = (self.run)(to_dto(action));
        *self.project.lock().unwrap_or_else(|p| p.into_inner()) = reply
            .project_json
            .and_then(|json| serde_json::from_str(&json).ok());
        match reply.error {
            Some(e) => Err(e),
            None => serde_json::from_str(&reply.result_json)
                .map_err(|e| format!("invalid result of the app: {e}")),
        }
    }

    fn project(&self) -> Option<Value> {
        self.project
            .lock()
            .unwrap_or_else(|p| p.into_inner())
            .clone()
    }
}

fn language_of(code: &str) -> Language {
    Language::from_code(code).unwrap_or(Language::English)
}

/// Calls `f` with the parser's view of the app. A project that cannot be read counts as none.
fn with_context<T>(
    file: Option<ProjectFileDto>,
    names: Vec<AppNameDto>,
    examples: Vec<String>,
    f: impl FnOnce(&CommandContext) -> T,
) -> T {
    let doc = file.and_then(|f| crate::sim::to_document(&f).ok());
    let names: Vec<(String, String)> = names.into_iter().map(|n| (n.name, n.key)).collect();
    f(&CommandContext {
        project: doc.as_ref().map(|d| &d.project),
        names: &names,
        examples: &examples,
    })
}

fn library(json: Option<&str>) -> Result<jouleon_library::Library, String> {
    json.map_or_else(
        || Ok(jouleon_library::Library::default()),
        |j| jouleon_library::read_library(j).map_err(|e| e.to_string()),
    )
}

fn outcome(o: EditOutcome) -> Result<AppEditOutcomeDto, String> {
    Ok(AppEditOutcomeDto {
        file: crate::sim::from_document(&o.document)?,
        changes: changes(&o.changes),
    })
}

fn changes(list: &[AppliedEdit]) -> Vec<AppChangeDto> {
    list.iter()
        .zip(changes_text(list))
        .map(|(c, model_text)| {
            let ((old_number, old_text), (new_number, new_text)) = (split(&c.old), split(&c.new));
            AppChangeDto {
                parameter: c.parameter.clone(),
                symbol: c.symbol.clone(),
                // The library writes "1" for a dimensionless number.
                unit: if c.unit == "1" { "" } else { c.unit }.into(),
                old_number,
                old_text,
                new_number,
                new_text,
                model_text,
            }
        })
        .collect()
}

fn split(v: &Option<EditValue>) -> (Option<f64>, Option<String>) {
    match v {
        None => (None, None),
        Some(EditValue::Number(x)) => (Some(*x), None),
        Some(EditValue::Text(s)) => (None, Some(s.clone())),
    }
}

fn edit(e: AppEditDto) -> Result<Edit, String> {
    let value = match (e.number, e.text) {
        (Some(x), None) => EditValue::Number(x),
        (None, Some(s)) => EditValue::Text(s),
        _ => return Err(format!("{}: give one value", e.parameter)),
    };
    Ok(Edit {
        parameter: e.parameter,
        value,
    })
}

fn edit_dto(e: Edit) -> AppEditDto {
    let (number, text) = split(&Some(e.value));
    AppEditDto {
        parameter: e.parameter,
        number,
        text,
    }
}

fn to_dto(action: AppAction) -> AppActionDto {
    let mut d = AppActionDto {
        kind: AppActionKindDto::Calculate,
        view: String::new(),
        signals: Vec::new(),
        template: None,
        netlist: None,
        name: None,
        values: Vec::new(),
        example: String::new(),
        recent: 0,
    };
    match action {
        AppAction::OpenView(view) => {
            d.kind = AppActionKindDto::OpenView;
            d.view = view;
        }
        AppAction::Calculate => {}
        AppAction::Plot(signals) => {
            d.kind = AppActionKindDto::Plot;
            d.signals = signals;
        }
        AppAction::NewProject { source, name } => {
            d.kind = AppActionKindDto::NewProject;
            d.name = name;
            match source {
                NewProject::Template { topology, values } => {
                    d.template = Some(topology.name().into());
                    d.values = values.into_iter().map(edit_dto).collect();
                }
                NewProject::Netlist(n) => d.netlist = Some(n),
            }
        }
        AppAction::OpenProject(OpenProject::Example(id)) => {
            d.kind = AppActionKindDto::OpenExample;
            d.example = id;
        }
        AppAction::OpenProject(OpenProject::Recent(n)) => {
            d.kind = AppActionKindDto::OpenRecent;
            d.recent = u32::try_from(n).unwrap_or(u32::MAX);
        }
        AppAction::ChangeProject(edits) => {
            d.kind = AppActionKindDto::ChangeProject;
            d.values = edits.into_iter().map(edit_dto).collect();
        }
        AppAction::Undo => d.kind = AppActionKindDto::Undo,
    }
    d
}

fn from_dto(d: AppActionDto) -> Result<AppAction, String> {
    let values = d
        .values
        .into_iter()
        .map(edit)
        .collect::<Result<Vec<_>, _>>()?;
    Ok(match d.kind {
        AppActionKindDto::OpenView => AppAction::open_view(&d.view)?,
        AppActionKindDto::Calculate => AppAction::Calculate,
        AppActionKindDto::Plot => AppAction::plot(d.signals)?,
        AppActionKindDto::NewProject => AppAction::NewProject {
            source: match (d.template, d.netlist) {
                (Some(t), None) => NewProject::Template {
                    topology: jouleon_ai::app_actions::template_from_name(&t)
                        .ok_or_else(|| format!("there is no template \"{t}\""))?,
                    values,
                },
                (None, Some(n)) => NewProject::Netlist(n),
                _ => return Err("give one of template and netlist".into()),
            },
            name: d.name,
        },
        AppActionKindDto::OpenExample => AppAction::OpenProject(OpenProject::Example(d.example)),
        AppActionKindDto::OpenRecent => {
            AppAction::OpenProject(OpenProject::Recent(d.recent as usize))
        }
        AppActionKindDto::ChangeProject => AppAction::ChangeProject(values),
        AppActionKindDto::Undo => AppAction::Undo,
    })
}

#[cfg(test)]
mod tests {
    use super::*;
    use crate::api::{self, AssistantEventDto, AssistantEventKind, Topology};
    use crate::assistant::Session;
    use jouleon_ai::assistant::{Assistant, AssistantConfig, ScriptedBackend, ScriptedTurn};
    use serde_json::json;
    use std::sync::Arc;

    fn number(parameter: &str, x: f64) -> AppEditDto {
        AppEditDto {
            parameter: parameter.into(),
            number: Some(x),
            text: None,
        }
    }

    fn command(text: &str, file: Option<ProjectFileDto>) -> AppCommandDto {
        app_parse_command(text.into(), file, Vec::new(), "en".into()).unwrap()
    }

    #[test]
    fn every_action_survives_the_bridge() {
        let edits = vec![Edit::new("f_sw", 4e5), Edit::new("mode", "analytic")];
        for a in [
            AppAction::OpenView("results".into()),
            AppAction::Calculate,
            AppAction::Plot(vec!["V(out)".into()]),
            AppAction::NewProject {
                source: NewProject::Template {
                    topology: jouleon_io::TemplateTopology::Boost,
                    values: edits.clone(),
                },
                name: Some("PFC".into()),
            },
            AppAction::NewProject {
                source: NewProject::Netlist("R1 a 0 1".into()),
                name: None,
            },
            AppAction::OpenProject(OpenProject::Example("buck-inductor".into())),
            AppAction::OpenProject(OpenProject::Recent(3)),
            AppAction::ChangeProject(edits),
            AppAction::Undo,
        ] {
            assert_eq!(from_dto(to_dto(a.clone())).unwrap(), a);
        }
    }

    #[test]
    fn a_command_changes_the_file_and_back() {
        let file = api::project_file_new(Topology::Buck);
        let a = command("f_sw 400k, v_out=5", Some(file.clone()))
            .action
            .unwrap();
        assert_eq!(a.kind, AppActionKindDto::ChangeProject);
        assert_eq!(a.values, [number("f_sw", 4e5), number("v_out", 5.0)]);
        let o = app_apply_edits(file.clone(), a.values, None).unwrap();
        assert_eq!(o.file.project.study.buck.as_ref().unwrap().f_sw, 4e5);
        assert_eq!(o.changes.len(), 2);
        let f_sw = o.changes.iter().find(|c| c.parameter == "f_sw").unwrap();
        assert_eq!(f_sw.new_number, Some(4e5));
        assert_eq!(f_sw.unit, "Hz");
        assert!(f_sw.model_text.ends_with("400 kHz"));
        let back = app_changed_parameters(o.file, file).unwrap();
        assert_eq!(back.len(), 2);
        assert!(back
            .iter()
            .any(|c| c.parameter == "f_sw" && c.old_number == Some(4e5)));
    }

    /// A command and the assistant start from the same project as the start page and the menu.
    #[test]
    fn a_new_project_is_the_one_made_by_hand() {
        for (key, topology) in [
            ("buck", Topology::Buck),
            ("half_bridge", Topology::HalfBridge),
            ("b6", Topology::B6),
            ("boost", Topology::Boost),
            ("dab", Topology::Dab),
            ("full_bridge", Topology::FullBridge),
            ("flyback", Topology::Flyback),
            ("push_pull", Topology::PushPull),
            ("cllc", Topology::Cllc),
            ("bidirectional_cll", Topology::BidirectionalCll),
        ] {
            let action = command(&format!("/new {key}"), None).action.unwrap();
            let o = app_new_project_file(action, None).unwrap();
            let by_hand = api::project_file_new(topology);
            let json = |f| api::project_file_to_json(f).unwrap();
            assert_eq!(json(o.file), json(by_hand), "{key}");
        }
    }

    #[test]
    fn errors_leave_the_file_alone_and_are_texts() {
        let file = api::project_file_new(Topology::Buck);
        let e = app_apply_edits(file.clone(), vec![number("no_such", 1.0)], None).unwrap_err();
        assert!(e.contains("no_such"), "{e}");
        assert!(app_apply_edits(
            file.clone(),
            vec![AppEditDto {
                parameter: "f_sw".into(),
                number: None,
                text: None
            }],
            None
        )
        .is_err());
        assert!(command("/nonsense", Some(file.clone())).error.is_some());
        assert_eq!(
            app_parse_command("Why is it hot?".into(), Some(file), vec![], "en".into()),
            None
        );
    }

    #[test]
    fn a_new_project_comes_with_its_values() {
        let a = command("/new boost", None).action.unwrap();
        let o = app_new_project_file(
            AppActionDto {
                values: vec![number("f_sw", 1e5)],
                name: Some("PFC".into()),
                ..a
            },
            None,
        )
        .unwrap();
        assert_eq!(o.file.project.name, "PFC");
        assert_eq!(o.file.project.study.topology, Topology::Boost);
        assert!(app_calculates_at_once(o.file.clone()).unwrap());
        let inputs: Value =
            serde_json::from_str(&app_project_inputs(o.file.clone()).unwrap()).unwrap();
        assert_eq!(inputs["inputs"]["f_sw"], json!(1e5));
        assert!(app_new_project_file(to_dto(AppAction::Undo), None).is_err());
        assert!(!app_calculates_at_once(api::project_file_new(Topology::Circuit)).unwrap());
    }

    #[test]
    fn completions_use_the_names_of_the_app() {
        let names = vec![AppNameDto {
            name: "Ergebnisse".into(),
            key: "results".into(),
        }];
        let c = app_complete_command("/zeige Erg".into(), None, names, vec![], "de".into());
        assert!(c.iter().any(|c| c.text.starts_with("/zeige ")), "{c:?}");
    }

    /// The model changes the project through the app: the callback runs the action, its result
    /// goes back to the model, and the next tool call sees the project of the reply.
    #[test]
    fn the_model_operates_the_app() {
        let file = api::project_file_new(Topology::Buck);
        let turns = vec![
            ScriptedTurn::call(
                "app_change_project",
                json!({ "changes": [{ "parameter": "f_sw", "value": 4e5 }] }),
            ),
            ScriptedTurn::call("evaluate_project", json!({})),
            ScriptedTurn::text("Done."),
        ];
        let s = AssistantSession {
            inner: Session::from_assistant(Assistant::new(
                Box::new(ScriptedBackend::new(turns)),
                AssistantConfig::local(Language::English),
            )),
        };
        let seen = Arc::new(Mutex::new(Vec::new()));
        let log = seen.clone();
        s.inner.set_app_host(Box::new(DartHost {
            project: Mutex::new(None),
            run: Box::new(move |a: AppActionDto| {
                log.lock().unwrap().push(a.clone());
                let o = app_apply_edits(file.clone(), a.values, None).unwrap();
                AppActionReplyDto {
                    result_json: json!({ "status": "applied" }).to_string(),
                    error: None,
                    project_json: Some(api::project_file_to_json(o.file).unwrap()),
                }
            }),
        }));
        let mut events: Vec<AssistantEventDto> = Vec::new();
        s.inner.send("Set f_sw to 400 kHz", &mut |e| {
            events.push(e);
            true
        });
        assert_eq!(seen.lock().unwrap().len(), 1);
        let finished: Vec<_> = events
            .iter()
            .filter(|e| e.kind == AssistantEventKind::ToolCallFinished)
            .collect();
        assert_eq!(finished.len(), 2);
        assert!(finished.iter().all(|e| !e.tool_error), "{finished:?}");
        assert!(finished[0].json.contains("applied"));
        let project = s.inner.project().unwrap().to_string();
        let open = api::project_file_from_json(project).unwrap();
        assert_eq!(open.project.study.buck.unwrap().f_sw, 4e5);
    }
}
