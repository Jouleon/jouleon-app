//! Optimizer API (V20-APP-02): the `optimizer` section of project format version 8 as DTOs,
//! the cancellable optimizer run (`jouleon_io::optimize_observed`) and a grid sweep of one to
//! three parameters over the same objective (`jouleon_io::evaluate_point` on
//! `jouleon_core::optimize::grid_sweep`).
//!
//! This module is a `rust_input` of `flutter_rust_bridge` (see `app/flutter_rust_bridge.yaml`);
//! the generated Dart code lives in `app/lib/src/rust/optimizer.dart`. Pure data mapping: the
//! search, the grid and every evaluation are `jouleon-core` / `jouleon-io`.

use jouleon_core::optimize::{grid_sweep, EvaluationRecord, Spacing, SweepAxis};
use jouleon_io::{
    OptimizerConstraints, OptimizerMethod, OptimizerObjective, OptimizerParameter,
    OptimizerSettings,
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
/// axis, every point evaluated like the optimizer's objective (`jouleon_io::evaluate_point`
/// on `jouleon_core::optimize::grid_sweep`, integer parameters rounded), with cancel and
/// progress through `control`. Async on the Dart side.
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
    doc.validate().map_err(|e| e.to_string())?;
    let s = settings_to_io(&settings);
    s.validate().map_err(|e| e.to_string())?;
    let spacing = match spacing {
        SpacingDto::Linear => Spacing::Linear,
        SpacingDto::Log => Spacing::Log,
    };
    let axes: Vec<SweepAxis> = s
        .parameters
        .iter()
        .map(|p| SweepAxis {
            name: p.parameter.name().into(),
            lower: p.lower,
            upper: p.upper,
            points: points as usize,
            spacing,
            integer: p.parameter.is_integer(),
        })
        .collect();
    let mut objective = |x: &[f64]| {
        jouleon_io::evaluate_point(&doc, &s, x).map_err(|e| match e {
            jouleon_io::IoError::Calculation(e) => e,
            other => jouleon_core::Error::InvalidParameter(other.to_string()),
        })
    };
    let r = grid_sweep(&axes, &mut objective, &mut |p| {
        control
            .state
            .observe_count(p.evaluations, p.total.unwrap_or(0))
    })
    .map_err(|e| e.to_string())?;
    Ok(GridSweepOutput {
        failed: r.failed() as u64,
        axis_values: r.axis_values.clone(),
        points: r.points.iter().map(point).collect(),
    })
}
