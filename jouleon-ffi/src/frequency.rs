//! Frequency response of a drawn circuit for the Bode view (jouleon/jouleon#427): settings, run and
//! curves. Mapping onto `jouleon_io::analyse_frequency`; no physics here.

use jouleon_core::circuit::frequency_response::PwmSampling;
use jouleon_io::{
    analyse_document_frequency, new_frequency_analysis, new_loop_frequencies, CircuitController,
    FrequencyAnalysis, FrequencyNote, FrequencyQuantity, FrequencyRun, OutputKind, SmallSignal,
    Study,
};

use crate::api::{ProjectDto, RunControl, Topology};
use crate::schematic::{analysis_to_io, to_io, SchematicDto, SchematicSimDto};

/// What is calculated over the frequency (mirrors `jouleon_io::FrequencyQuantity`).
#[derive(Debug, Clone, Copy, PartialEq, Eq)]
pub enum FrequencyQuantityDto {
    /// From a small signal to voltages and currents.
    Response,
    /// Impedance that a voltage source sees.
    InputImpedance,
    /// Impedance between two nets.
    OutputImpedance,
    /// Loop gain of the controller, with its margins.
    LoopGain,
}

/// Where the small signal of a response goes in (mirrors `jouleon_io::SmallSignal`).
#[derive(Debug, Clone, Copy, PartialEq, Eq)]
pub enum SmallSignalDto {
    /// Value of a voltage or current source.
    Source,
    /// Duty cycle of switches.
    Duty,
    /// Phase shift of switches or firing angle of thyristors.
    Phase,
    /// Switching frequency.
    Frequency,
}

/// Settings of the Bode view. Only the fields of `quantity` count and are stored; the others hold
/// starting values, so that the user can change the quantity.
#[derive(Debug, Clone, PartialEq)]
pub struct FrequencySettingsDto {
    /// Lowest frequency in Hz (> 0).
    pub f_min: f64,
    /// Highest frequency in Hz (> `f_min`).
    pub f_max: f64,
    /// Number of frequencies (count, 2 to 1000).
    pub points: u32,
    /// The quantity.
    pub quantity: FrequencyQuantityDto,
    /// Response: where the small signal goes in.
    pub input: SmallSignalDto,
    /// Response from a source, and input impedance: name of the source.
    pub source: String,
    /// Response from a duty cycle, phase or frequency: names of the switches.
    pub gates: Vec<String>,
    /// Response from a duty cycle or phase: the modulator reads it at the start of each period, as a
    /// digital controller does, not at the edge itself.
    pub period_start: bool,
    /// Response: the signals `v(net)`, `v(net, net)` or `i(element)`.
    pub outputs: Vec<String>,
    /// Output impedance: the nets as `v(net)` or `v(net, net)`.
    pub at: String,
    /// Loop gain: name of the output of the controller that gets the test signal.
    pub loop_output: String,
    /// Loop gain: peak value of the test signal in the unit of the output (> 0).
    pub amplitude: f64,
    /// Loop gain: time in s until the loop has settled (≥ 0); `None`: the end time of the simulation.
    pub t_settle: Option<f64>,
}

/// One curve (mirrors `jouleon_io::FrequencyCurve`).
#[derive(Debug, Clone, PartialEq)]
pub struct FrequencyCurveDto {
    /// The signal, `Z_in`, `Z_out` or `L`.
    pub name: String,
    /// SI unit of the magnitude; `1`: none.
    pub unit: String,
    /// Magnitude in dB, 20·log₁₀ of the value in `unit`.
    pub db: Vec<f64>,
    /// Phase in °, without jumps of 360°.
    pub phase: Vec<f64>,
}

/// Margins of a loop gain (mirrors `jouleon_core::circuit::frequency_response::LoopMargins`).
#[derive(Debug, Clone, PartialEq)]
pub struct LoopMarginsDto {
    /// Crossover frequency in Hz; `None` without one in the range.
    pub f_crossover: Option<f64>,
    /// Phase margin in °.
    pub phase_margin: Option<f64>,
    /// Gain margin in dB.
    pub gain_margin: Option<f64>,
    /// Frequency in Hz of the gain margin.
    pub f_gain_margin: Option<f64>,
    /// Maximum sensitivity (dimensionless).
    pub m_s: f64,
}

/// A note on the result (mirrors `jouleon_io::FrequencyNote`).
#[derive(Debug, Clone, PartialEq)]
pub struct FrequencyNoteDto {
    /// `controller_ignored`, `above_half_switching_frequency`, `not_settled` or `slow_switch`.
    pub kind: String,
    /// Switching frequency in Hz (of the slow switch), or the relative change of the loop gain (1).
    pub value: Option<f64>,
}

/// Result of [`frequency_analyse`].
#[derive(Debug, Clone, PartialEq)]
pub struct FrequencyRunDto {
    /// Frequencies in Hz, ascending.
    pub f: Vec<f64>,
    /// The curves, one value per frequency.
    pub curves: Vec<FrequencyCurveDto>,
    /// Margins of a loop gain; `None` for the other quantities.
    pub margins: Option<LoopMarginsDto>,
    /// Notes.
    pub notes: Vec<FrequencyNoteDto>,
    /// The curves as a table (CSV, comma separated, `.` as decimal point).
    pub csv: String,
    /// Computing time in s; `None` where it cannot be measured (web).
    pub compute_time_s: Option<f64>,
}

/// JSON object `study.analysis.frequency_response` → settings, with the range checks.
pub(crate) fn settings_from_json(json: &str) -> Result<FrequencyAnalysis, String> {
    let a: FrequencyAnalysis =
        serde_json::from_str(json).map_err(|e| format!("frequency_response: {e}"))?;
    a.validate()?;
    Ok(a)
}

pub(crate) fn settings_to_json(a: &FrequencyAnalysis) -> String {
    // A value with text keys only; writing it cannot fail.
    serde_json::to_string(a).unwrap_or_default()
}

/// The settings of [`SchematicSimDto::frequency_json`]; for `None` starting settings that fit
/// `schematic` and the first output of its controller. Errors: not the JSON of the settings, values
/// out of range.
#[flutter_rust_bridge::frb(sync)]
pub fn frequency_settings_from_json(
    schematic: SchematicDto,
    settings: SchematicSimDto,
) -> Result<FrequencySettingsDto, String> {
    // The controller only gives starting values: one that cannot be read has its own message.
    let controller = (settings.controller_json.as_deref())
        .and_then(|j| serde_json::from_str::<CircuitController>(j).ok());
    let s = to_io(&schematic).unwrap_or_default();
    let start = match controller.as_ref().filter(|c| c.enabled) {
        // Frequencies that suit every quantity, the loop gain included.
        Some(c) => new_loop_frequencies(&s, c),
        None => new_frequency_analysis(&s),
    };
    // A switch state takes no small signal.
    let output =
        controller.and_then(|c| (c.outputs.into_iter()).find(|o| o.kind != OutputKind::State));
    // A test signal of 1 % of the range is small and well above rounding.
    let amplitude = match output.as_ref().map(|o| o.kind) {
        Some(OutputKind::Frequency { min, max } | OutputKind::Phase { min, max }) => {
            0.01 * (max - min)
        }
        _ => 0.01,
    };
    let mut d = FrequencySettingsDto {
        f_min: start.f_min,
        f_max: start.f_max,
        points: u32::try_from(start.points).unwrap_or(u32::MAX),
        quantity: FrequencyQuantityDto::Response,
        input: SmallSignalDto::Source,
        source: (schematic.symbols.iter())
            .find(|s| s.kind == crate::schematic::SchematicSymbolKind::VoltageSource)
            .map_or_else(String::new, |s| s.name.clone()),
        gates: Vec::new(),
        period_start: false,
        outputs: Vec::new(),
        at: String::new(),
        amplitude,
        loop_output: output.map(|o| o.name).unwrap_or_default(),
        t_settle: None,
    };
    put(&mut d, &start);
    d.at = d.outputs.first().cloned().unwrap_or_default();
    if let Some(j) = settings.frequency_json.as_deref() {
        put(&mut d, &settings_from_json(j)?);
    }
    Ok(d)
}

/// Writes the fields that `a` has into `d`.
fn put(d: &mut FrequencySettingsDto, a: &FrequencyAnalysis) {
    d.f_min = a.f_min;
    d.f_max = a.f_max;
    d.points = u32::try_from(a.points).unwrap_or(u32::MAX);
    match &a.quantity {
        FrequencyQuantity::Response { input, outputs } => {
            d.quantity = FrequencyQuantityDto::Response;
            d.outputs = outputs.clone();
            match input {
                SmallSignal::Source { symbol } => {
                    d.input = SmallSignalDto::Source;
                    d.source = symbol.clone();
                }
                SmallSignal::Duty { gates, sampling } => {
                    d.input = SmallSignalDto::Duty;
                    d.gates = gates.clone();
                    d.period_start = *sampling == PwmSampling::PeriodStart;
                }
                SmallSignal::Phase { gates, sampling } => {
                    d.input = SmallSignalDto::Phase;
                    d.gates = gates.clone();
                    d.period_start = *sampling == PwmSampling::PeriodStart;
                }
                SmallSignal::Frequency { gates } => {
                    d.input = SmallSignalDto::Frequency;
                    d.gates = gates.clone();
                }
            }
        }
        FrequencyQuantity::InputImpedance { source } => {
            d.quantity = FrequencyQuantityDto::InputImpedance;
            d.source = source.clone();
        }
        FrequencyQuantity::OutputImpedance { at } => {
            d.quantity = FrequencyQuantityDto::OutputImpedance;
            d.at = at.clone();
        }
        FrequencyQuantity::LoopGain {
            output,
            amplitude,
            t_settle,
        } => {
            d.quantity = FrequencyQuantityDto::LoopGain;
            d.loop_output = output.clone();
            d.amplitude = *amplitude;
            d.t_settle = *t_settle;
        }
    }
}

/// `settings` as [`SchematicSimDto::frequency_json`]. Errors: values out of range.
#[flutter_rust_bridge::frb(sync)]
pub fn frequency_settings_to_json(settings: FrequencySettingsDto) -> Result<String, String> {
    let d = settings;
    let sampling = match d.period_start {
        true => PwmSampling::PeriodStart,
        false => PwmSampling::Natural,
    };
    let gates = d.gates;
    let a = FrequencyAnalysis {
        f_min: d.f_min,
        f_max: d.f_max,
        points: d.points as usize,
        quantity: match d.quantity {
            FrequencyQuantityDto::Response => FrequencyQuantity::Response {
                input: match d.input {
                    SmallSignalDto::Source => SmallSignal::Source { symbol: d.source },
                    SmallSignalDto::Duty => SmallSignal::Duty { gates, sampling },
                    SmallSignalDto::Phase => SmallSignal::Phase { gates, sampling },
                    SmallSignalDto::Frequency => SmallSignal::Frequency { gates },
                },
                outputs: d.outputs,
            },
            FrequencyQuantityDto::InputImpedance => {
                FrequencyQuantity::InputImpedance { source: d.source }
            }
            FrequencyQuantityDto::OutputImpedance => {
                FrequencyQuantity::OutputImpedance { at: d.at }
            }
            FrequencyQuantityDto::LoopGain => FrequencyQuantity::LoopGain {
                output: d.loop_output,
                amplitude: d.amplitude,
                t_settle: d.t_settle,
            },
        },
    };
    a.validate()?;
    Ok(settings_to_json(&a))
}

/// Frequency response of `schematic` with the settings in `settings`
/// ([`SchematicSimDto::frequency_json`]), with cancel and progress through `control`. `project`: the
/// own-circuit project of the schematic, for its library parts and thermal setup; `None`: the values
/// drawn in the symbols. Async on the Dart side. Errors: no settings, unknown names, no steady state,
/// the solver's errors.
pub fn frequency_analyse(
    schematic: SchematicDto,
    settings: SchematicSimDto,
    project: Option<ProjectDto>,
    control: &RunControl,
) -> Result<FrequencyRunDto, String> {
    let mut drawn = to_io(&schematic)?;
    let mut doc = match &project {
        Some(p) => crate::convert::to_document(p)?,
        None => {
            for s in &mut drawn.symbols {
                s.part = None;
            }
            jouleon_io::ProjectDocument {
                project: crate::convert::default_project(Topology::Circuit),
                components: Default::default(),
            }
        }
    };
    let Study::Circuit {
        schematic: s,
        analysis: a,
        ..
    } = &mut doc.project.study
    else {
        return Err("the project has no own-circuit study".into());
    };
    *s = drawn;
    *a = analysis_to_io(&settings)?;
    let clock = crate::run::RunClock::start();
    let r = analyse_document_frequency(&doc, None, &mut |p| control.state.observe(p))
        .map_err(|e| e.to_string())?;
    Ok(run_dto(&r, clock.elapsed_s()))
}

fn run_dto(r: &FrequencyRun, compute_time_s: Option<f64>) -> FrequencyRunDto {
    FrequencyRunDto {
        f: r.f.clone(),
        curves: (r.curves.iter())
            .map(|c| FrequencyCurveDto {
                name: c.name.clone(),
                unit: c.unit.clone(),
                db: c.db(),
                phase: c.phase_deg(),
            })
            .collect(),
        margins: r.margins.as_ref().map(|m| LoopMarginsDto {
            f_crossover: m.f_crossover,
            phase_margin: m.phase_margin_deg,
            gain_margin: m.gain_margin.map(|g| 20.0 * g.log10()),
            f_gain_margin: m.f_gain_margin,
            m_s: m.m_s,
        }),
        notes: r.notes.iter().map(note).collect(),
        csv: r.to_csv(),
        compute_time_s,
    }
}

fn note(n: &FrequencyNote) -> FrequencyNoteDto {
    let (kind, value) = match n {
        FrequencyNote::ControllerIgnored => ("controller_ignored", None),
        FrequencyNote::AboveHalfSwitchingFrequency { f_sw } => {
            ("above_half_switching_frequency", Some(*f_sw))
        }
        FrequencyNote::NotSettled { change } => ("not_settled", Some(*change)),
        FrequencyNote::SlowSwitch { f_sw, .. } => ("slow_switch", Some(*f_sw)),
        _ => ("other", None),
    };
    FrequencyNoteDto {
        kind: kind.into(),
        value,
    }
}

#[cfg(test)]
mod tests {
    use super::*;

    fn example(name: &str) -> (SchematicDto, SchematicSimDto, ProjectDto) {
        let path = format!(
            "{}/../app/assets/examples/{name}.jouleon",
            env!("CARGO_MANIFEST_DIR")
        );
        let doc = jouleon_io::ProjectDocument::from_json(&std::fs::read_to_string(path).unwrap());
        let p = crate::convert::from_document(&doc.unwrap()).unwrap();
        let c = p.study.circuit.clone().unwrap();
        (c.schematic, c.analysis, p)
    }

    #[test]
    fn settings_survive_the_way_through_the_dto_for_every_quantity() {
        let (s, sim, _) = example("controlled-buck");
        let d = frequency_settings_from_json(s.clone(), sim.clone()).unwrap();
        for quantity in [
            FrequencyQuantityDto::Response,
            FrequencyQuantityDto::InputImpedance,
            FrequencyQuantityDto::OutputImpedance,
            FrequencyQuantityDto::LoopGain,
        ] {
            let d = FrequencySettingsDto {
                quantity,
                points: 17,
                ..d.clone()
            };
            let json = frequency_settings_to_json(d.clone()).unwrap();
            let sim = SchematicSimDto {
                frequency_json: Some(json),
                ..sim.clone()
            };
            assert_eq!(frequency_settings_from_json(s.clone(), sim).unwrap(), d);
        }
        for input in [
            SmallSignalDto::Source,
            SmallSignalDto::Phase,
            SmallSignalDto::Frequency,
        ] {
            let d = FrequencySettingsDto { input, ..d.clone() };
            let sim = SchematicSimDto {
                frequency_json: Some(frequency_settings_to_json(d.clone()).unwrap()),
                ..sim.clone()
            };
            assert_eq!(
                frequency_settings_from_json(s.clone(), sim).unwrap().input,
                input
            );
        }
        let bad = FrequencySettingsDto { f_max: 0.0, ..d };
        assert!(frequency_settings_to_json(bad).is_err());
    }

    /// The bridge returns what `jouleon-io` calculates, with and without the project.
    #[test]
    fn a_run_carries_the_curves_of_the_library() {
        let (s, sim, p) = example("controlled-buck");
        let mut d = frequency_settings_from_json(s.clone(), sim.clone()).unwrap();
        d.points = 5;
        let sim = SchematicSimDto {
            frequency_json: Some(frequency_settings_to_json(d).unwrap()),
            ..sim
        };
        let control = crate::api::RunControl::new();
        let r = frequency_analyse(s.clone(), sim.clone(), Some(p.clone()), &control).unwrap();
        let mut doc = crate::convert::to_document(&p).unwrap();
        let Study::Circuit { analysis, .. } = &mut doc.project.study else {
            unreachable!()
        };
        *analysis = analysis_to_io(&sim).unwrap();
        let direct = analyse_document_frequency(&doc, None, &mut |_| {
            jouleon_core::circuit::Control::Continue
        })
        .unwrap();
        assert_eq!(r.curves[0].db, direct.curves[0].db());
        assert_eq!(r.curves[0].phase, direct.curves[0].phase_deg());
        assert_eq!(r.csv.lines().count(), 6);
        // The load step of the example, then the controller.
        let kinds: Vec<_> = r.notes.iter().map(|n| n.kind.as_str()).collect();
        assert_eq!(kinds, ["slow_switch", "controller_ignored"]);
        assert!(frequency_analyse(s, sim, None, &control).is_ok());
    }
}
