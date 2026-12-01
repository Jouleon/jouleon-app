//! Simulation mode 4 API (V20-APP-02): the `load_profile` section of project format version 8
//! as DTOs, its CSV import/export and the cancellable mission run
//! (`jouleon_io::evaluate_mission_observed`) with decimated T_j(t) / P(t) series.
//!
//! This module is a `rust_input` of `flutter_rust_bridge` (see `app/flutter_rust_bridge.yaml`);
//! the generated Dart code lives in `app/lib/src/rust/mission.dart`. Pure data mapping: the
//! thermal transient, the losses and the rainflow count are `jouleon-core`.

use jouleon_io::{ProfileInterpolation, ProjectLoadProfile};

use crate::api::{DecimatedSeries, FieldControl, ProjectFileDto};
use crate::params::{param_from_io, param_to_io, ProjectParameterDto};

/// Interpolation between the rows of a load profile.
#[derive(Debug, Clone, Copy, PartialEq, Eq)]
pub enum ProfileInterpolationDto {
    /// Piecewise constant: row i holds until the next row.
    Step,
    /// Piecewise linear between rows.
    Linear,
}

/// The `load_profile` section (mirrors `jouleon_io::ProjectLoadProfile`).
#[derive(Debug, Clone, PartialEq)]
pub struct LoadProfileDto {
    /// Parameters of the value columns, each at most once.
    pub channels: Vec<ProjectParameterDto>,
    /// Sample times in s (strictly increasing, at least two).
    pub time: Vec<f64>,
    /// One row per time with one value per channel (SI unit of the channel).
    pub values: Vec<Vec<f64>>,
    /// Interpolation between rows.
    pub interpolation: ProfileInterpolationDto,
    /// Number of repetitions (≥ 1).
    pub repeat: u32,
    /// Largest time step in s; `None`: core default (0.1 s).
    pub h_max: Option<f64>,
    /// Heat capacity of the shared heat sink in J/K; `None`: 0.
    pub c_sink: Option<f64>,
    /// Record every n-th step (≥ 1); `None`: every step.
    pub record_every: Option<u32>,
}

/// DTO → `jouleon_io::ProjectLoadProfile`.
pub(crate) fn profile_to_io(d: &LoadProfileDto) -> ProjectLoadProfile {
    ProjectLoadProfile {
        channels: d.channels.iter().map(|&c| param_to_io(c)).collect(),
        time: d.time.clone(),
        values: d.values.clone(),
        interpolation: match d.interpolation {
            ProfileInterpolationDto::Step => ProfileInterpolation::Step,
            ProfileInterpolationDto::Linear => ProfileInterpolation::Linear,
        },
        repeat: d.repeat,
        h_max: d.h_max,
        c_sink: d.c_sink,
        record_every: d.record_every,
    }
}

/// `jouleon_io::ProjectLoadProfile` → DTO (lossless).
pub(crate) fn profile_from_io(p: &ProjectLoadProfile) -> LoadProfileDto {
    LoadProfileDto {
        channels: p.channels.iter().map(|&c| param_from_io(c)).collect(),
        time: p.time.clone(),
        values: p.values.clone(),
        interpolation: match p.interpolation {
            ProfileInterpolation::Step => ProfileInterpolationDto::Step,
            ProfileInterpolation::Linear => ProfileInterpolationDto::Linear,
        },
        repeat: p.repeat,
        h_max: p.h_max,
        c_sink: p.c_sink,
        record_every: p.record_every,
    }
}

/// Reads a load profile from CSV text (`jouleon_io::parse_load_profile_csv`: `;`-separated,
/// header `time [s];load_current [A];…`). Step interpolation, `repeat` 1, no options.
///
/// # Errors
///
/// The parser's message with line and column.
#[flutter_rust_bridge::frb(sync)]
pub fn load_profile_from_csv(text: String) -> Result<LoadProfileDto, String> {
    jouleon_io::parse_load_profile_csv(&text)
        .map(|p| profile_from_io(&p))
        .map_err(|e| e.to_string())
}

/// Writes the time series of `profile` as CSV (`jouleon_io::load_profile_csv`).
#[flutter_rust_bridge::frb(sync)]
pub fn load_profile_to_csv(profile: LoadProfileDto) -> String {
    jouleon_io::load_profile_csv(&profile_to_io(&profile))
}

/// Default profile for a new mode-4 setup: the load current at 50 % and 100 % of the project
/// value for 60 s each (placeholder values the user edits), step interpolation.
#[flutter_rust_bridge::frb(sync)]
pub fn load_profile_new(load_current: f64) -> LoadProfileDto {
    LoadProfileDto {
        channels: vec![ProjectParameterDto::LoadCurrent],
        time: vec![0.0, 60.0, 120.0],
        values: vec![
            vec![0.5 * load_current],
            vec![load_current],
            vec![0.5 * load_current],
        ],
        interpolation: ProfileInterpolationDto::Step,
        repeat: 1,
        h_max: None,
        c_sink: None,
        record_every: None,
    }
}

/// One rainflow cycle of T_j(t).
#[derive(Debug, Clone, Copy, PartialEq)]
pub struct RainflowCycleDto {
    /// Range ΔT_j in K.
    pub range: f64,
    /// Mean junction temperature in °C.
    pub mean: f64,
    /// 1 for a full cycle, 0.5 for a half cycle.
    pub count: f64,
}

/// Mission result of one heat source.
#[derive(Debug, Clone, PartialEq)]
pub struct MissionDeviceDto {
    /// Placement id of the device.
    pub id: String,
    /// Highest junction temperature in °C.
    pub t_j_max: f64,
    /// Lowest junction temperature in °C.
    pub t_j_min: f64,
    /// Loss energy in J.
    pub energy: f64,
    /// T_j(t) in °C over s, decimated for display.
    pub t_j: DecimatedSeries,
    /// P(t) in W over s, decimated for display.
    pub losses: DecimatedSeries,
    /// Number of rainflow cycles in total (full + half cycles listed).
    pub cycle_count: u64,
    /// The largest rainflow cycles by range (at most [`MAX_CYCLES`]), range descending.
    pub cycles: Vec<RainflowCycleDto>,
}

/// Largest number of rainflow cycles per device that cross the bridge.
pub(crate) const MAX_CYCLES: usize = 500;

/// Result of [`mission_run_controlled`].
#[derive(Debug, Clone, PartialEq)]
pub struct MissionOutput {
    /// One entry per heat source, in study order.
    pub devices: Vec<MissionDeviceDto>,
    /// Ambient temperature in °C over s, decimated.
    pub t_ambient: DecimatedSeries,
    /// Mission duration in s (last sample time).
    pub duration: f64,
    /// Number of time steps.
    pub steps: u64,
}

fn series(x: &[f64], y: &[f64], width: usize) -> DecimatedSeries {
    let (lo, hi) = match (x.first(), x.last()) {
        (Some(&a), Some(&b)) => (a, b),
        _ => (0.0, 0.0),
    };
    let d = crate::decimate::decimate_min_max(x, y, lo, hi, width);
    let (y_min, y_max) = if d.y.is_empty() {
        (0.0, 0.0)
    } else {
        d.y.iter()
            .fold((f64::INFINITY, f64::NEG_INFINITY), |(a, b), &v| {
                (a.min(v), b.max(v))
            })
    };
    DecimatedSeries {
        x: d.x,
        y: d.y,
        y_min,
        y_max,
    }
}

/// Runs simulation mode 4 of `file` (`jouleon_io::evaluate_mission_observed`) with cancel and
/// progress (`fraction` = simulated time / duration, `step` / `steps` = time steps) through
/// `control`. Series are decimated to `width` pixel columns. Async on the Dart side.
///
/// # Errors
///
/// No load profile, an invalid profile or project, thermal runaway, or "cancelled by the
/// caller" after [`FieldControl::cancel`].
pub fn mission_run_controlled(
    file: ProjectFileDto,
    control: &FieldControl,
    width: u32,
) -> Result<MissionOutput, String> {
    let doc = crate::sim::to_document(&file)?;
    let e = jouleon_io::evaluate_mission_observed(&doc, &mut |p| {
        control.state.observe_count(p.steps, p.steps_total)
    })
    .map_err(|e| e.to_string())?;
    let r = &e.result;
    let w = width.max(2) as usize;
    let devices = e
        .devices
        .iter()
        .enumerate()
        .map(|(k, id)| {
            let all = r.cycles.get(k).cloned().unwrap_or_default();
            let mut cycles: Vec<RainflowCycleDto> = all
                .iter()
                .map(|c| RainflowCycleDto {
                    range: c.range,
                    mean: c.mean,
                    count: c.count,
                })
                .collect();
            cycles.sort_by(|a, b| b.range.total_cmp(&a.range));
            cycles.truncate(MAX_CYCLES);
            MissionDeviceDto {
                id: id.clone(),
                t_j_max: r.t_j_max.get(k).copied().unwrap_or(f64::NAN),
                t_j_min: r.t_j_min.get(k).copied().unwrap_or(f64::NAN),
                energy: r.energy.get(k).copied().unwrap_or(f64::NAN),
                t_j: series(&r.time, r.t_j.get(k).map_or(&[][..], |v| v), w),
                losses: series(&r.time, r.losses.get(k).map_or(&[][..], |v| v), w),
                cycle_count: all.len() as u64,
                cycles,
            }
        })
        .collect();
    Ok(MissionOutput {
        devices,
        t_ambient: series(&r.time, &r.t_ambient, w),
        duration: r.time.last().copied().unwrap_or(0.0),
        steps: r.steps as u64,
    })
}
