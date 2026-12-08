//! Optimizer API (V20-APP-02): the `optimizer` section of project format version 8 as DTOs,
//! the cancellable optimizer run (`jouleon_io::optimize_observed`), the project's
//! multi-parameter sweep (format 13, `jouleon_io::sweep_project_with`, [`project_sweep_grid_controlled`])
//! and the optimizer's grid sweep of one to three parameters (`jouleon_io::sweep_observed`, a
//! wrapper of the same sweep).
//!
//! This module is a `rust_input` of `flutter_rust_bridge` (see `app/flutter_rust_bridge.yaml`);
//! the generated Dart code lives in `app/lib/src/rust/optimizer.dart`. Pure data mapping: the
//! search, the grid and every evaluation are `jouleon-core` / `jouleon-io`.

use jouleon_core::circuit::Control;
use jouleon_core::optimize::{EvaluationRecord, Spacing};
use jouleon_io::{
    OptimizerConstraints, OptimizerMethod, OptimizerObjective, OptimizerParameter,
    OptimizerSettings, ProjectSweep, ProjectSweepAxis, SweepRange, SweepSpacing, SweepTarget,
};

use crate::api::{FieldControl, ProjectFileDto};
use crate::params::{param_from_io, param_to_io, ProjectParameterDto};

/// What the optimizer minimises (mirrors `jouleon_io::OptimizerObjective`).
#[derive(Debug, Clone, Copy, PartialEq, Eq)]
pub enum OptimizerObjectiveDto {
    /// Total loss in W.
    TotalLoss,
    /// Efficiency, maximised (objective value −η, dimensionless).
    Efficiency,
    /// Highest junction temperature in °C.
    MaxJunctionTemperature,
}

/// One-dimensional search method (mirrors `jouleon_io::OptimizerMethod`).
#[derive(Debug, Clone, Copy, PartialEq, Eq)]
pub enum OptimizerMethodDto {
    /// Brent's method.
    Brent,
    /// Golden-section search.
    GoldenSection,
}

/// One optimisation parameter with its bounds (unit of the parameter).
#[derive(Debug, Clone, Copy, PartialEq)]
pub struct OptimizerParameterDto {
    /// The project parameter.
    pub parameter: ProjectParameterDto,
    /// Lower bound in the parameter's unit.
    pub lower: f64,
    /// Upper bound in the parameter's unit.
    pub upper: f64,
    /// Start value in the parameter's unit; `None`: middle of the box.
    pub initial: Option<f64>,
}

/// The `optimizer` section (mirrors `jouleon_io::OptimizerSettings`).
#[derive(Debug, Clone, PartialEq)]
pub struct OptimizerSettingsDto {
    /// Parameters and bounds (each parameter at most once).
    pub parameters: Vec<OptimizerParameterDto>,
    /// What is minimised.
    pub objective: OptimizerObjectiveDto,
    /// Limit of the highest junction temperature in °C; `None`: no limit.
    pub t_j_max: Option<f64>,
    /// Limit of the inductor's peak flux density in T; `None`: no limit.
    pub b_peak_max: Option<f64>,
    /// Method for one continuous parameter; `None`: Brent.
    pub method: Option<OptimizerMethodDto>,
    /// Relative position tolerance, dimensionless; `None`: 1e-6.
    pub x_tol: Option<f64>,
    /// Evaluation budget (≥ 1); `None`: 1000.
    pub max_evaluations: Option<u32>,
    /// Quadratic penalty weight; `None`: violations are rejected.
    pub penalty_weight: Option<f64>,
}

/// DTO → `jouleon_io::OptimizerSettings`.
pub(crate) fn settings_to_io(d: &OptimizerSettingsDto) -> OptimizerSettings {
    OptimizerSettings {
        parameters: d
            .parameters
            .iter()
            .map(|p| OptimizerParameter {
                parameter: param_to_io(p.parameter),
                lower: p.lower,
                upper: p.upper,
                initial: p.initial,
            })
            .collect(),
        objective: match d.objective {
            OptimizerObjectiveDto::TotalLoss => OptimizerObjective::TotalLoss,
            OptimizerObjectiveDto::Efficiency => OptimizerObjective::Efficiency,
            OptimizerObjectiveDto::MaxJunctionTemperature => {
                OptimizerObjective::MaxJunctionTemperature
            }
        },
        constraints: OptimizerConstraints {
            t_j_max: d.t_j_max,
            b_peak_max: d.b_peak_max,
        },
        method: d.method.map(|m| match m {
            OptimizerMethodDto::Brent => OptimizerMethod::Brent,
            OptimizerMethodDto::GoldenSection => OptimizerMethod::GoldenSection,
        }),
        x_tol: d.x_tol,
        max_evaluations: d.max_evaluations,
        penalty_weight: d.penalty_weight,
    }
}

/// `jouleon_io::OptimizerSettings` → DTO (lossless).
pub(crate) fn settings_from_io(s: &OptimizerSettings) -> OptimizerSettingsDto {
    OptimizerSettingsDto {
        parameters: s
            .parameters
            .iter()
            .map(|p| OptimizerParameterDto {
                parameter: param_from_io(p.parameter),
                lower: p.lower,
                upper: p.upper,
                initial: p.initial,
            })
            .collect(),
        objective: match s.objective {
            OptimizerObjective::TotalLoss => OptimizerObjectiveDto::TotalLoss,
            OptimizerObjective::Efficiency => OptimizerObjectiveDto::Efficiency,
            OptimizerObjective::MaxJunctionTemperature => {
                OptimizerObjectiveDto::MaxJunctionTemperature
            }
        },
        t_j_max: s.constraints.t_j_max,
        b_peak_max: s.constraints.b_peak_max,
        method: s.method.map(|m| match m {
            OptimizerMethod::Brent => OptimizerMethodDto::Brent,
            OptimizerMethod::GoldenSection => OptimizerMethodDto::GoldenSection,
        }),
        x_tol: s.x_tol,
        max_evaluations: s.max_evaluations,
        penalty_weight: s.penalty_weight,
    }
}

/// One evaluated point of an optimizer run or a grid sweep.
#[derive(Debug, Clone, PartialEq)]
pub struct OptimizerPointDto {
    /// Parameter values in the parameters' units and order.
    pub x: Vec<f64>,
    /// Objective value (W, −1 for −η, or °C), `None` when the evaluation failed.
    pub objective: Option<f64>,
    /// Constraint values (g ≤ 0 is feasible): T_j − T_j,max in K, then B̂ − B̂_max in T.
    pub constraints: Vec<f64>,
    /// `true` when the evaluation succeeded and every constraint holds.
    pub feasible: bool,
    /// Why the evaluation failed, `None` on success.
    pub error: Option<String>,
}

fn point(r: &EvaluationRecord) -> OptimizerPointDto {
    OptimizerPointDto {
        x: r.x.clone(),
        objective: r
            .evaluation
            .as_ref()
            .and_then(|e| e.objectives.first().copied()),
        constraints: r
            .evaluation
            .as_ref()
            .map(|e| e.constraints.clone())
            .unwrap_or_default(),
        feasible: r.feasible,
        error: r.error.clone(),
    }
}

/// Result of [`optimizer_run_controlled`].
#[derive(Debug, Clone, PartialEq)]
pub struct OptimizationOutput {
    /// Best parameter values in the parameters' units and order.
    pub x: Vec<f64>,
    /// Objective at `x` (unit of the objective).
    pub objective: f64,
    /// Merit at `x` (objective plus penalty).
    pub merit: f64,
    /// `true` when every constraint holds at `x`.
    pub feasible: bool,
    /// `true` when the search met its tolerance within the budget.
    pub converged: bool,
    /// Number of evaluations.
    pub evaluations: u64,
    /// Number of failed evaluations.
    pub failed: u64,
    /// Every evaluation in call order.
    pub history: Vec<OptimizerPointDto>,
    /// The project file with the best values set; apply it only after the user confirmed
    /// the diff (`project_file_diff`).
    pub best: ProjectFileDto,
}

/// Default settings for a new optimizer setup: the switching frequency between 50 % and 200 %
/// of `f_sw` (Hz), total loss, no constraints.
#[flutter_rust_bridge::frb(sync)]
pub fn optimizer_settings_new(f_sw: f64) -> OptimizerSettingsDto {
    OptimizerSettingsDto {
        parameters: vec![OptimizerParameterDto {
            parameter: ProjectParameterDto::SwitchingFrequency,
            lower: 0.5 * f_sw,
            upper: 2.0 * f_sw,
            initial: None,
        }],
        objective: OptimizerObjectiveDto::TotalLoss,
        t_j_max: None,
        b_peak_max: None,
        method: None,
        x_tol: None,
        max_evaluations: None,
        penalty_weight: None,
    }
}

/// Runs the optimizer `settings` on `file` (`jouleon_io::optimize_observed`) with cancel and
/// progress (`step` = evaluations, `steps` = the budget) through `control`. Async on the
/// Dart side.
///
/// # Errors
///
/// Invalid settings or project, no usable point, or "cancelled by the caller".
pub fn optimizer_run_controlled(
    file: ProjectFileDto,
    settings: OptimizerSettingsDto,
    control: &FieldControl,
) -> Result<OptimizationOutput, String> {
    let doc = crate::sim::to_document(&file)?;
    let s = settings_to_io(&settings);
    let budget = s.core_options().max_evaluations;
    let r = jouleon_io::optimize_observed(&doc, &s, &mut |p| {
        control
            .state
            .observe_count(p.evaluations, p.total.unwrap_or(budget))
    })
    .map_err(|e| e.to_string())?;
    let mut best_doc = doc.clone();
    best_doc.project = r.project;
    let res = r.result;
    Ok(OptimizationOutput {
        objective: res
            .evaluation
            .objectives
            .first()
            .copied()
            .unwrap_or(f64::NAN),
        x: res.x,
        merit: res.merit,
        feasible: res.feasible,
        converged: res.converged,
        evaluations: res.evaluations as u64,
        failed: res.failed_evaluations as u64,
        history: res.history.iter().map(point).collect(),
        best: crate::sim::from_document(&best_doc)?,
    })
}

/// Axis spacing of a grid sweep.
#[derive(Debug, Clone, Copy, PartialEq, Eq)]
pub enum SpacingDto {
    /// Equal steps.
    Linear,
    /// Equal ratios (bounds > 0).
    Log,
}

/// Result of [`optimizer_sweep_controlled`].
#[derive(Debug, Clone, PartialEq)]
pub struct GridSweepOutput {
    /// Values of each axis in its unit, in parameter order.
    pub axis_values: Vec<Vec<f64>>,
    /// All grid points, row-major (last axis fastest).
    pub points: Vec<OptimizerPointDto>,
    /// Number of failed evaluations.
    pub failed: u64,
}

/// Grid sweep of the 1 to 3 parameters of `settings` over their bounds with `points` values per
/// axis, every point evaluated like the optimizer's objective (`jouleon_io::sweep_observed`,
/// a wrapper of the project sweep; integer parameters rounded), with cancel and progress
/// through `control`. Kept as a wrapper of [`project_sweep_grid_controlled`]'s path for one
/// release. Async on the Dart side.
///
/// # Errors
///
/// Invalid settings or project, more than 3 parameters, too many points, log spacing with a
/// bound ≤ 0, or "cancelled by the caller".
pub fn optimizer_sweep_controlled(
    file: ProjectFileDto,
    settings: OptimizerSettingsDto,
    points: u32,
    spacing: SpacingDto,
    control: &FieldControl,
) -> Result<GridSweepOutput, String> {
    let doc = crate::sim::to_document(&file)?;
    let s = settings_to_io(&settings);
    let r = jouleon_io::sweep_observed(
        &doc,
        &s,
        points as usize,
        spacing_to_core(spacing),
        &mut |p| {
            control
                .state
                .observe_count(p.evaluations, p.total.unwrap_or(0))
        },
    )
    .map_err(io_message)?;
    Ok(GridSweepOutput {
        failed: r.failed() as u64,
        axis_values: r.axis_values.clone(),
        points: r.points.iter().map(point).collect(),
    })
}

fn spacing_to_core(s: SpacingDto) -> Spacing {
    match s {
        SpacingDto::Linear => Spacing::Linear,
        SpacingDto::Log => Spacing::Log,
    }
}

/// The message of an io error; a core error without the io prefix (as the former direct
/// core calls reported it).
fn io_message(e: jouleon_io::IoError) -> String {
    match e {
        jouleon_io::IoError::Calculation(e) => e.to_string(),
        other => other.to_string(),
    }
}

// ---------------------------------------------------------------------------------------------
// Project sweep (format 13 `sweep` section, #286)
// ---------------------------------------------------------------------------------------------

/// One axis of a project sweep (mirrors `jouleon_io::ProjectSweepAxis`). The target is the
/// project parameter `parameter` (template studies) or, when it is `None`, the own-circuit key
/// `symbol`.`key` (empty `symbol`: `t_ambient` or `t_j` in °C). The values are the explicit
/// list `values` or, when it is `None`, the grid `lower` … `upper` with `points` values.
#[derive(Debug, Clone, PartialEq)]
pub struct SweepAxisDto {
    /// Project parameter; `None` for an own-circuit target.
    pub parameter: Option<ProjectParameterDto>,
    /// Own circuit: symbol name (empty for a project-level key).
    pub symbol: String,
    /// Own circuit: parameter key (`schematic_sweep_parameters`, `t_ambient`, `t_j`).
    pub key: String,
    /// Explicit values in the target's SI unit, run in this order; `None`: the grid.
    pub values: Option<Vec<f64>>,
    /// Grid: first value in the target's unit.
    pub lower: f64,
    /// Grid: last value in the target's unit (≥ `lower`).
    pub upper: f64,
    /// Grid: number of values (≥ 1).
    pub points: u32,
    /// Grid: spacing (log needs `lower` > 0).
    pub spacing: SpacingDto,
}

/// A project sweep (mirrors `jouleon_io::ProjectSweep`, the file's `sweep` section).
#[derive(Debug, Clone, PartialEq)]
pub struct ProjectSweepDto {
    /// 1 to 3 axes.
    pub axes: Vec<SweepAxisDto>,
    /// Output keys selected for display (see [`SweepOutputDto::key`]); empty: default.
    pub outputs: Vec<String>,
}

/// DTO → `jouleon_io::ProjectSweep`.
pub(crate) fn sweep_to_io(d: &ProjectSweepDto) -> ProjectSweep {
    ProjectSweep {
        axes: d
            .axes
            .iter()
            .map(|a| ProjectSweepAxis {
                target: match a.parameter {
                    Some(p) => SweepTarget::Project(param_to_io(p)),
                    None => SweepTarget::Circuit {
                        symbol: a.symbol.clone(),
                        parameter: a.key.clone(),
                    },
                },
                range: match &a.values {
                    Some(v) => SweepRange::Values(v.clone()),
                    None => SweepRange::Grid {
                        lower: a.lower,
                        upper: a.upper,
                        points: a.points,
                        spacing: match a.spacing {
                            SpacingDto::Linear => SweepSpacing::Linear,
                            SpacingDto::Log => SweepSpacing::Log,
                        },
                    },
                },
            })
            .collect(),
        outputs: d.outputs.clone(),
    }
}

/// `jouleon_io::ProjectSweep` → DTO (lossless).
pub(crate) fn sweep_from_io(s: &ProjectSweep) -> ProjectSweepDto {
    ProjectSweepDto {
        axes: s
            .axes
            .iter()
            .map(|a| {
                let (parameter, symbol, key) = match &a.target {
                    SweepTarget::Project(p) => {
                        (Some(param_from_io(*p)), String::new(), String::new())
                    }
                    SweepTarget::Circuit { symbol, parameter } => {
                        (None, symbol.clone(), parameter.clone())
                    }
                };
                let (values, lower, upper, points, spacing) = match &a.range {
                    SweepRange::Values(v) => (Some(v.clone()), 0.0, 0.0, 0, SpacingDto::Linear),
                    SweepRange::Grid {
                        lower,
                        upper,
                        points,
                        spacing,
                    } => (
                        None,
                        *lower,
                        *upper,
                        *points,
                        match spacing {
                            SweepSpacing::Linear => SpacingDto::Linear,
                            SweepSpacing::Log => SpacingDto::Log,
                        },
                    ),
                };
                SweepAxisDto {
                    parameter,
                    symbol,
                    key,
                    values,
                    lower,
                    upper,
                    points,
                    spacing,
                }
            })
            .collect(),
        outputs: s.outputs.clone(),
    }
}

/// One output of a project sweep (mirrors `jouleon_io::SweepOutput`).
#[derive(Debug, Clone, PartialEq)]
pub struct SweepOutputDto {
    /// Key: `total_loss` (W), `efficiency` (1), `p_out` (W), `p_sources` (W, own circuit),
    /// `t_j_max` (°C), `t_sink` (°C), `loss:<device>` (W), `t_j:<device>` (°C), `objective`,
    /// `constraint:t_j_max` (K), `constraint:b_peak_max` (T).
    pub key: String,
    /// SI unit symbol (`1` for dimensionless).
    pub unit: String,
}

/// One point of a project sweep.
#[derive(Debug, Clone, PartialEq)]
pub struct ProjectSweepPointDto {
    /// Axis values in the axes' units and order.
    pub x: Vec<f64>,
    /// One value per output of [`ProjectSweepOutput::outputs`]; `None` where undefined.
    pub values: Vec<Option<f64>>,
    /// Why the point failed; `None` on success.
    pub error: Option<String>,
}

/// Result of [`project_sweep_grid_controlled`].
#[derive(Debug, Clone, PartialEq)]
pub struct ProjectSweepOutput {
    /// Display name of each axis (parameter file name, `symbol.key` or the project-level key).
    pub axis_names: Vec<String>,
    /// SI unit of each axis (empty when unknown for a circuit key).
    pub axis_units: Vec<String>,
    /// Values of each axis in its unit, in axis order.
    pub axis_values: Vec<Vec<f64>>,
    /// The outputs.
    pub outputs: Vec<SweepOutputDto>,
    /// Every grid point, row-major (last axis fastest).
    pub points: Vec<ProjectSweepPointDto>,
    /// Number of failed points.
    pub failed: u64,
}

/// Runs the sweep `sweep` of the project `file` (`jouleon_io::sweep_project_with`): 1 to 3
/// axes over project parameters (template studies) or symbol parameters (own circuit), every
/// grid point evaluated in the project's simulation mode with several outputs; with
/// `optimizer` also its objective and constraints. Cancel and progress (`step` = points done)
/// through `control`. Async on the Dart side.
///
/// # Errors
///
/// Invalid project or sweep, a target the project does not have, or "cancelled by the
/// caller". A point that fails is reported in its [`ProjectSweepPointDto::error`].
pub fn project_sweep_grid_controlled(
    file: ProjectFileDto,
    sweep: ProjectSweepDto,
    optimizer: Option<OptimizerSettingsDto>,
    control: &FieldControl,
) -> Result<ProjectSweepOutput, String> {
    let doc = crate::sim::to_document(&file)?;
    let sw = sweep_to_io(&sweep);
    let opt = optimizer.as_ref().map(settings_to_io);
    let r = jouleon_io::sweep_project_with(
        &doc,
        &sw,
        opt.as_ref(),
        &mut |_| {
            if control.state.is_cancelled() {
                Control::Stop
            } else {
                Control::Continue
            }
        },
        &mut |p| {
            control
                .state
                .observe_count(p.evaluations, p.total.unwrap_or(0))
        },
    )
    .map_err(io_message)?;
    let units = sw
        .axes
        .iter()
        .map(|a| match &a.target {
            SweepTarget::Project(p) => p.unit().to_string(),
            SweepTarget::Circuit { symbol, parameter } => {
                crate::schematic::circuit_key_unit(&doc.project, symbol, parameter)
            }
        })
        .collect();
    Ok(ProjectSweepOutput {
        axis_names: sw.axes.iter().map(|a| a.target.name()).collect(),
        axis_units: units,
        failed: r.failed() as u64,
        axis_values: r.axis_values,
        outputs: r
            .outputs
            .into_iter()
            .map(|o| SweepOutputDto {
                key: o.key,
                unit: o.unit,
            })
            .collect(),
        points: r
            .points
            .into_iter()
            .map(|p| ProjectSweepPointDto {
                x: p.x,
                values: p.values,
                error: p.error,
            })
            .collect(),
    })
}

/// Checks `sweep` against the project `file` (axes, values, targets exist); `None` when it is
/// fine, else the message.
#[flutter_rust_bridge::frb(sync)]
pub fn project_sweep_check(file: ProjectFileDto, sweep: ProjectSweepDto) -> Option<String> {
    let doc = match crate::sim::to_document(&file) {
        Ok(d) => d,
        Err(e) => return Some(e),
    };
    jouleon_io::check_project_sweep(&doc.project, &sweep_to_io(&sweep))
        .err()
        .map(|e| e.to_string())
}
