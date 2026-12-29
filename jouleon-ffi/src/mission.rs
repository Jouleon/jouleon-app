//! Simulation mode 4 API (V20-APP-02): the `load_profile` section of project format version 8
//! as DTOs, its CSV import/export and the cancellable mission run
//! (`jouleon_io::evaluate_mission_observed`) with decimated T_j(t) / P(t) series.
//!
//! This module is a `rust_input` of `flutter_rust_bridge` (see `app/flutter_rust_bridge.yaml`);
//! the generated Dart code lives in `app/lib/src/rust/mission.dart`. Pure data mapping: the
//! thermal transient, the losses and the rainflow count are `jouleon-core`.

use jouleon_core::mission::{LifetimeModel, LifetimeResult};
use jouleon_io::{CircuitChannel, ProfileInterpolation, ProjectLoadProfile};

use crate::api::{DecimatedSeries, FieldControl, ProjectFileDto};
use crate::params::{param_from_io, param_to_io, ProjectParameterDto};
use crate::schematic::{SchematicDto, SchematicSymbolDto, SchematicSymbolKind, SourceWaveformKind};

/// Interpolation between the rows of a load profile.
#[derive(Debug, Clone, Copy, PartialEq, Eq)]
pub enum ProfileInterpolationDto {
    /// Piecewise constant: row i holds until the next row.
    Step,
    /// Piecewise linear between rows.
    Linear,
}

/// Parameter of a symbol of an own circuit (mirrors `jouleon_io::CircuitChannel`).
#[derive(Debug, Clone, PartialEq, Eq)]
pub struct CircuitChannelDto {
    /// Name of the symbol.
    pub symbol: String,
    /// Key of its parameter, e.g. `value`.
    pub parameter: String,
}

/// The `load_profile` section (mirrors `jouleon_io::ProjectLoadProfile`).
#[derive(Debug, Clone, PartialEq)]
pub struct LoadProfileDto {
    /// Parameters of the value columns, each at most once.
    pub channels: Vec<ProjectParameterDto>,
    /// Own circuit: parameters of symbols in the columns after `channels`, each at most once.
    pub circuit_channels: Vec<CircuitChannelDto>,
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
    /// Range threshold of the rainflow hysteresis filter in K (≥ 0, format v12); `None`: no
    /// filter.
    pub rainflow_hysteresis: Option<f64>,
    /// Power-cycling lifetime model of the semiconductors (format v12); `None`: no lifetime.
    pub lifetime: Option<LifetimeModelDto>,
}

/// Variant of a [`LifetimeModelDto`] (mirrors `jouleon_core::mission::LifetimeModel`).
#[derive(Debug, Clone, Copy, PartialEq, Eq)]
pub enum LifetimeModelKind {
    /// LESIT (Held et al. 1997): `a`, `alpha`, `e_a`.
    Lesit,
    /// Bayerer / CIPS 2008: `t_on`, `i_bond`, `v_block`, `d_bond`.
    Bayerer,
}

/// Power-cycling lifetime model. Exactly the fields of `kind` are set (SI units).
#[derive(Debug, Clone, Copy, PartialEq)]
pub struct LifetimeModelDto {
    /// Which model.
    pub kind: LifetimeModelKind,
    /// LESIT: scale factor A in cycles · K^−α.
    pub a: Option<f64>,
    /// LESIT: exponent α of ΔT_j, dimensionless (< 0).
    pub alpha: Option<f64>,
    /// LESIT: activation energy E_a in J.
    pub e_a: Option<f64>,
    /// Bayerer: heating time per cycle t_on in s (> 0; fit range 1…15 s).
    pub t_on: Option<f64>,
    /// Bayerer: current per bond foot in A (> 0; fit range 3…23 A).
    pub i_bond: Option<f64>,
    /// Bayerer: blocking voltage class in V (> 0; fit range 600…3300 V).
    pub v_block: Option<f64>,
    /// Bayerer: bond wire diameter in m (> 0; fit range 75…500 µm).
    pub d_bond: Option<f64>,
}

fn lifetime_to_io(d: &LifetimeModelDto) -> Result<LifetimeModel, String> {
    match (
        d.kind, d.a, d.alpha, d.e_a, d.t_on, d.i_bond, d.v_block, d.d_bond,
    ) {
        (LifetimeModelKind::Lesit, Some(a), Some(alpha), Some(e_a), None, None, None, None) => {
            Ok(LifetimeModel::Lesit { a, alpha, e_a })
        }
        (
            LifetimeModelKind::Bayerer,
            None,
            None,
            None,
            Some(t_on),
            Some(i_bond),
            Some(v_block),
            Some(d_bond),
        ) => Ok(LifetimeModel::Bayerer {
            t_on,
            i_bond,
            v_block,
            d_bond,
        }),
        (k, ..) => Err(format!(
            "load_profile.lifetime: model is {k:?}, so exactly the matching fields must be set"
        )),
    }
}

fn lifetime_from_io(m: &LifetimeModel) -> LifetimeModelDto {
    let empty = |kind| LifetimeModelDto {
        kind,
        a: None,
        alpha: None,
        e_a: None,
        t_on: None,
        i_bond: None,
        v_block: None,
        d_bond: None,
    };
    match *m {
        LifetimeModel::Lesit { a, alpha, e_a } => LifetimeModelDto {
            a: Some(a),
            alpha: Some(alpha),
            e_a: Some(e_a),
            ..empty(LifetimeModelKind::Lesit)
        },
        LifetimeModel::Bayerer {
            t_on,
            i_bond,
            v_block,
            d_bond,
        } => LifetimeModelDto {
            t_on: Some(t_on),
            i_bond: Some(i_bond),
            v_block: Some(v_block),
            d_bond: Some(d_bond),
            ..empty(LifetimeModelKind::Bayerer)
        },
    }
}

/// Default lifetime model of `kind` for the editor: LESIT with the published coefficients
/// (`LifetimeModel::lesit`), Bayerer with placeholder test conditions inside the fit range
/// (t_on 2 s, 10 A per bond foot, 1200 V class, 300 µm bond wire) that the user edits.
#[flutter_rust_bridge::frb(sync)]
pub fn lifetime_model_new(kind: LifetimeModelKind) -> LifetimeModelDto {
    lifetime_from_io(&match kind {
        LifetimeModelKind::Lesit => LifetimeModel::lesit(),
        LifetimeModelKind::Bayerer => LifetimeModel::bayerer(2.0, 10.0, 1200.0, 300e-6),
    })
}

/// DTO → `jouleon_io::ProjectLoadProfile`.
///
/// # Errors
///
/// A lifetime model with the fields of another variant set.
pub(crate) fn profile_to_io(d: &LoadProfileDto) -> Result<ProjectLoadProfile, String> {
    Ok(ProjectLoadProfile {
        channels: d.channels.iter().map(|&c| param_to_io(c)).collect(),
        circuit_channels: d
            .circuit_channels
            .iter()
            .map(|c| CircuitChannel {
                symbol: c.symbol.clone(),
                parameter: c.parameter.clone(),
            })
            .collect(),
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
        rainflow_hysteresis: d.rainflow_hysteresis,
        lifetime: d.lifetime.as_ref().map(lifetime_to_io).transpose()?,
    })
}

/// `jouleon_io::ProjectLoadProfile` → DTO (lossless).
pub(crate) fn profile_from_io(p: &ProjectLoadProfile) -> LoadProfileDto {
    LoadProfileDto {
        channels: p.channels.iter().map(|&c| param_from_io(c)).collect(),
        circuit_channels: p
            .circuit_channels
            .iter()
            .map(|c| CircuitChannelDto {
                symbol: c.symbol.clone(),
                parameter: c.parameter.clone(),
            })
            .collect(),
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
        rainflow_hysteresis: p.rainflow_hysteresis,
        lifetime: p.lifetime.as_ref().map(lifetime_from_io),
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

/// Writes the time series of `profile` as CSV (`jouleon_io::load_profile_csv`). The CSV holds
/// the time series only; the options (lifetime model included) are not written.
#[flutter_rust_bridge::frb(sync)]
pub fn load_profile_to_csv(profile: LoadProfileDto) -> String {
    let series = LoadProfileDto {
        lifetime: None,
        ..profile
    };
    match profile_to_io(&series) {
        Ok(p) => jouleon_io::load_profile_csv(&p),
        // Unreachable: without a lifetime model the mapping cannot fail.
        Err(_) => String::new(),
    }
}

/// [`load_profile_from_csv`] for the project `file`: with an own circuit a column can also be a
/// parameter of a symbol, `<symbol>.<parameter> [<unit>]`, e.g. `Iload.value [A]`.
///
/// # Errors
///
/// The parser's message with line and column, and an invalid project file.
#[flutter_rust_bridge::frb(sync)]
pub fn project_load_profile_from_csv(
    text: String,
    file: ProjectFileDto,
) -> Result<LoadProfileDto, String> {
    let doc = crate::sim::to_document(&file)?;
    jouleon_io::parse_load_profile_csv_for(&text, &doc.project)
        .map(|p| profile_from_io(&p))
        .map_err(|e| e.to_string())
}

/// The time series of the load profile of `file` as CSV, the parameters of its own circuit with their
/// units ([`project_load_profile_from_csv`] reads it).
///
/// # Errors
///
/// No load profile, and an invalid project file.
#[flutter_rust_bridge::frb(sync)]
pub fn project_load_profile_to_csv(file: ProjectFileDto) -> Result<String, String> {
    let project = crate::sim::to_document(&file)?.project;
    let profile = project.load_profile.as_ref().ok_or("no load profile")?;
    Ok(jouleon_io::load_profile_csv_for(profile, &project))
}

/// Default profile for a new mode-4 setup: the load current at 50 % and 100 % of the project
/// value for 60 s each (placeholder values the user edits), step interpolation.
#[flutter_rust_bridge::frb(sync)]
pub fn load_profile_new(load_current: f64) -> LoadProfileDto {
    LoadProfileDto {
        channels: vec![ProjectParameterDto::LoadCurrent],
        circuit_channels: Vec::new(),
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
        rainflow_hysteresis: None,
        lifetime: None,
    }
}

/// [`load_profile_new`] for the own circuit `schematic`: its first current source with a constant value,
/// else its first resistor, runs at 50 % and 100 % of its value; without both the ambient temperature
/// stays at `t_ambient` in °C.
#[flutter_rust_bridge::frb(sync)]
pub fn circuit_load_profile_new(schematic: SchematicDto, t_ambient: f64) -> LoadProfileDto {
    let load = |key: &str, wanted: &dyn Fn(&SchematicSymbolDto) -> bool| {
        let s = schematic.symbols.iter().find(|s| wanted(s))?;
        let value = s.params.iter().find(|p| p.key == key)?.value;
        Some((s.name.clone(), key.to_string(), value))
    };
    let source = load("value", &|s| {
        s.kind == SchematicSymbolKind::CurrentSource && s.waveform == Some(SourceWaveformKind::Dc)
    });
    let channel = source.or_else(|| load("r", &|s| s.kind == SchematicSymbolKind::Resistor));
    match channel {
        Some((symbol, parameter, value)) => LoadProfileDto {
            channels: Vec::new(),
            circuit_channels: vec![CircuitChannelDto { symbol, parameter }],
            ..load_profile_new(value)
        },
        None => LoadProfileDto {
            channels: vec![ProjectParameterDto::AmbientTemperature],
            values: vec![vec![t_ambient]; 3],
            ..load_profile_new(0.0)
        },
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
    /// Lifetime of the device from all its rainflow cycles (Miner damage,
    /// `jouleon_core::mission::mission_lifetime`); `None` without a lifetime model in the
    /// profile and for the inductor.
    pub lifetime: Option<LifetimeResultDto>,
}

/// Miner damage and life of one device over one pass of the mission (mirrors
/// `jouleon_core::mission::LifetimeResult`).
#[derive(Debug, Clone, Copy, PartialEq)]
pub struct LifetimeResultDto {
    /// Damage sum D of one pass, dimensionless (≥ 0; 1 = end of life).
    pub damage: f64,
    /// Passes of the mission to failure 1/D; `None` when D = 0.
    pub repetitions: Option<f64>,
    /// Time to failure (mission duration / D) in s; `None` when D = 0.
    pub life: Option<f64>,
    /// Counted cycles with a non-zero range (half cycles count 0.5).
    pub cycles: f64,
    /// Cycles outside the test range of the model fit (extrapolated; half cycles 0.5).
    pub cycles_outside_range: f64,
}

fn lifetime_result_dto(r: &LifetimeResult) -> LifetimeResultDto {
    LifetimeResultDto {
        damage: r.damage,
        repetitions: r.repetitions,
        life: r.life,
        cycles: r.cycles,
        cycles_outside_range: r.cycles_outside_range,
    }
}

/// Largest number of rainflow cycles per device that cross the bridge.
pub(crate) const MAX_CYCLES: usize = 500;

/// Result of [`mission_run_controlled`].
#[derive(Debug, Clone, PartialEq)]
pub struct MissionOutput {
    /// One entry per heat source, in study order (the filter inductor last, id `inductor`).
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
                lifetime: e
                    .lifetime
                    .get(k)
                    .copied()
                    .flatten()
                    .as_ref()
                    .map(lifetime_result_dto),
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
