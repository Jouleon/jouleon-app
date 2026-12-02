//! Project parameters and project diffs (V20-APP-02): the `jouleon_io::ProjectParameter` list
//! for the load-profile channels and the optimizer, and a field-by-field diff of two project
//! files so that the app can show what a proposal (optimizer best point, assistant) changes
//! before the user confirms it.
//!
//! This module is a `rust_input` of `flutter_rust_bridge` (see `app/flutter_rust_bridge.yaml`);
//! the generated Dart code lives in `app/lib/src/rust/params.dart`. Pure data mapping: no
//! physics.

use jouleon_io::ProjectParameter;
use serde_json::Value;

use crate::api::ProjectFileDto;

/// One scalar input of a project (mirrors `jouleon_io::ProjectParameter`; units SI).
#[derive(Debug, Clone, Copy, PartialEq, Eq, Hash)]
pub enum ProjectParameterDto {
    /// Load current in A: buck `i_out`, half bridge `i_l_avg`, B6 `i_peak`.
    LoadCurrent,
    /// Switching frequency in Hz.
    SwitchingFrequency,
    /// Input / DC-link voltage in V.
    InputVoltage,
    /// Output voltage in V (buck, half bridge).
    OutputVoltage,
    /// Peak-to-peak ripple current in A (buck, half bridge).
    RippleCurrent,
    /// Modulation index, dimensionless (B6).
    ModulationIndex,
    /// Power factor cos φ, dimensionless (B6).
    PowerFactor,
    /// Ambient temperature in °C.
    AmbientTemperature,
    /// Output inductance in H (buck).
    Inductance,
    /// Heat-sink-to-ambient thermal resistance in K/W (shared heat sink).
    SinkResistance,
    /// Number of turns of the buck inductor (integer ≥ 1).
    Turns,
    /// Air gap of the buck inductor's design in m.
    AirGap,
    /// Phase shift in rad (DAB).
    PhaseShift,
    /// Transformer turns ratio N_p/N_s, dimensionless (isolated templates).
    TurnsRatio,
    /// Series / leakage inductance in H referred to the primary.
    SeriesInductance,
    /// Magnetizing inductance in H referred to the primary.
    MagnetizingInductance,
    /// Resonant capacitance in F on the primary side.
    ResonantCapacitance,
}

/// Description of a [`ProjectParameterDto`] for pickers and table headers.
#[derive(Debug, Clone, PartialEq)]
pub struct ParameterInfo {
    /// The parameter.
    pub parameter: ProjectParameterDto,
    /// File name (snake case, e.g. `switching_frequency`), as in the CSV header.
    pub name: String,
    /// SI unit symbol (`A`, `Hz`, `V`, `1`, `°C`, `H`, `K/W`, `m`).
    pub unit: String,
    /// `true` for an integer parameter (turns).
    pub is_integer: bool,
    /// `true` if the project of the call has this parameter (it can be set on it).
    pub available: bool,
}

pub(crate) fn param_to_io(p: ProjectParameterDto) -> ProjectParameter {
    use ProjectParameterDto as D;
    match p {
        D::LoadCurrent => ProjectParameter::LoadCurrent,
        D::SwitchingFrequency => ProjectParameter::SwitchingFrequency,
        D::InputVoltage => ProjectParameter::InputVoltage,
        D::OutputVoltage => ProjectParameter::OutputVoltage,
        D::RippleCurrent => ProjectParameter::RippleCurrent,
        D::ModulationIndex => ProjectParameter::ModulationIndex,
        D::PowerFactor => ProjectParameter::PowerFactor,
        D::AmbientTemperature => ProjectParameter::AmbientTemperature,
        D::Inductance => ProjectParameter::Inductance,
        D::SinkResistance => ProjectParameter::SinkResistance,
        D::Turns => ProjectParameter::Turns,
        D::AirGap => ProjectParameter::AirGap,
        D::PhaseShift => ProjectParameter::PhaseShift,
        D::TurnsRatio => ProjectParameter::TurnsRatio,
        D::SeriesInductance => ProjectParameter::SeriesInductance,
        D::MagnetizingInductance => ProjectParameter::MagnetizingInductance,
        D::ResonantCapacitance => ProjectParameter::ResonantCapacitance,
    }
}

pub(crate) fn param_from_io(p: ProjectParameter) -> ProjectParameterDto {
    use ProjectParameterDto as D;
    match p {
        ProjectParameter::LoadCurrent => D::LoadCurrent,
        ProjectParameter::SwitchingFrequency => D::SwitchingFrequency,
        ProjectParameter::InputVoltage => D::InputVoltage,
        ProjectParameter::OutputVoltage => D::OutputVoltage,
        ProjectParameter::RippleCurrent => D::RippleCurrent,
        ProjectParameter::ModulationIndex => D::ModulationIndex,
        ProjectParameter::PowerFactor => D::PowerFactor,
        ProjectParameter::AmbientTemperature => D::AmbientTemperature,
        ProjectParameter::Inductance => D::Inductance,
        ProjectParameter::SinkResistance => D::SinkResistance,
        ProjectParameter::Turns => D::Turns,
        ProjectParameter::AirGap => D::AirGap,
        ProjectParameter::PhaseShift => D::PhaseShift,
        ProjectParameter::TurnsRatio => D::TurnsRatio,
        ProjectParameter::SeriesInductance => D::SeriesInductance,
        ProjectParameter::MagnetizingInductance => D::MagnetizingInductance,
        ProjectParameter::ResonantCapacitance => D::ResonantCapacitance,
    }
}

/// Every project parameter in declaration order, with `available` for the project of `file`
/// (`jouleon_io::with_parameter` accepts it with a placeholder value of 1).
#[flutter_rust_bridge::frb(sync)]
pub fn project_parameters(file: ProjectFileDto) -> Vec<ParameterInfo> {
    let project = crate::sim::to_document(&file).ok().map(|d| d.project);
    ProjectParameter::ALL
        .iter()
        .map(|&p| ParameterInfo {
            parameter: param_from_io(p),
            name: p.name().into(),
            unit: p.unit().into(),
            is_integer: p.is_integer(),
            available: project
                .as_ref()
                .is_some_and(|pr| jouleon_io::with_parameter(pr, p, 1.0).is_ok()),
        })
        .collect()
}

/// One changed value between two project files.
#[derive(Debug, Clone, PartialEq)]
pub struct ProjectChangeDto {
    /// JSON path of the value in the `.jouleon` file, e.g. `study.operating_point.f_sw`.
    pub path: String,
    /// Old value as JSON text; `None` if the key is new.
    pub old_value: Option<String>,
    /// New value as JSON text; `None` if the key was removed.
    pub new_value: Option<String>,
    /// Old number when both values are numbers (SI unit of the field), for formatting.
    pub old_number: Option<f64>,
    /// New number when both values are numbers (SI unit of the field), for formatting.
    pub new_number: Option<f64>,
}

fn diff_values(path: &str, a: Option<&Value>, b: Option<&Value>, out: &mut Vec<ProjectChangeDto>) {
    match (a, b) {
        (Some(Value::Object(x)), Some(Value::Object(y))) => {
            let mut keys: Vec<&String> = x.keys().chain(y.keys()).collect();
            keys.sort();
            keys.dedup();
            for k in keys {
                let p = if path.is_empty() {
                    k.clone()
                } else {
                    format!("{path}.{k}")
                };
                diff_values(&p, x.get(k), y.get(k), out);
            }
        }
        (Some(Value::Array(x)), Some(Value::Array(y))) if x.len() == y.len() => {
            for (i, (u, v)) in x.iter().zip(y).enumerate() {
                diff_values(&format!("{path}[{i}]"), Some(u), Some(v), out);
            }
        }
        (x, y) if x == y => {}
        (x, y) => out.push(ProjectChangeDto {
            path: path.into(),
            old_value: x.map(Value::to_string),
            new_value: y.map(Value::to_string),
            old_number: x.and_then(Value::as_f64),
            new_number: y.and_then(Value::as_f64),
        }),
    }
}

/// Every value that differs between the `.jouleon` JSON of `old` and `new` (keys sorted,
/// arrays of equal length compared element by element). `format_version` is ignored.
///
/// # Errors
///
/// The errors of [`crate::api::project_file_to_json`] for either file.
#[flutter_rust_bridge::frb(sync)]
pub fn project_file_diff(
    old: ProjectFileDto,
    new: ProjectFileDto,
) -> Result<Vec<ProjectChangeDto>, String> {
    let a = json_value(&old)?;
    let b = json_value(&new)?;
    let mut out = Vec::new();
    diff_values("", Some(&a), Some(&b), &mut out);
    out.retain(|c| c.path != "format_version");
    Ok(out)
}

/// Like [`project_file_diff`] with the new project given as `.jouleon` JSON text (e.g. the
/// project of an assistant proposal).
///
/// # Errors
///
/// The text is not a readable project, or the errors of [`project_file_diff`].
#[flutter_rust_bridge::frb(sync)]
pub fn project_file_diff_json(
    old: ProjectFileDto,
    new_json: String,
) -> Result<Vec<ProjectChangeDto>, String> {
    let new = crate::api::project_file_from_json(new_json)?;
    project_file_diff(old, new)
}

fn json_value(f: &ProjectFileDto) -> Result<Value, String> {
    let text = crate::sim::to_document(f)?
        .to_json()
        .map_err(|e| e.to_string())?;
    serde_json::from_str(&text).map_err(|e| e.to_string())
}
