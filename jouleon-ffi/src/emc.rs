//! EMC analysis: conducted emission of the drawn circuit, limits, measured curves.
//!
//! This module is a `rust_input` of `flutter_rust_bridge` (see `app/flutter_rust_bridge.yaml`);
//! the generated Dart code lives in `app/lib/src/rust/emc.dart`. Pure mapping onto
//! `jouleon_io::emc`; `jouleon-core` calculates the spectrum.

use jouleon_core::emc::{ArtificialNetwork, LimitLine, LimitPoint, Trace};
use jouleon_io::emc::{
    analyse_emission, emission_netlist, has_network, insert_network, limit_from_csv,
    read_measurement, Detector, EmcSettings, EmissionEdges, EmissionNote,
};
use jouleon_library::{builtin_emission_limits, EmissionLimit};

use crate::api::RunControl;
use crate::detail::{
    detailed_device_dto, detailed_device_from_dto, drive_from_dto, drive_to_dto, DetailedDeviceDto,
    GateDriveDto,
};
use crate::schematic::{analysis_to_io, from_io, to_io, SchematicDto, SchematicSimDto};

/// A curve over the frequency.
#[derive(Debug, Clone, PartialEq)]
pub struct EmissionCurveDto {
    /// Name of a measured trace; empty for a limit line.
    pub name: String,
    /// Frequencies in Hz, ascending; two equal ones are a step.
    pub f: Vec<f64>,
    /// Levels in dBµV.
    pub level: Vec<f64>,
}

/// A limit of the conducted emission (`jouleon_library::EmissionLimit`).
#[derive(Debug, Clone, PartialEq)]
pub struct EmissionLimitDto {
    /// Unique id.
    pub id: String,
    /// Name.
    pub name: String,
    /// Quasi-peak limit; straight lines over log f.
    pub quasi_peak: Option<EmissionCurveDto>,
    /// Average limit.
    pub average: Option<EmissionCurveDto>,
    /// Inductance of the artificial network the limit is for in H, if known.
    pub network_l: Option<f64>,
    /// What to check before using it, in English.
    pub note: String,
    /// Where the values come from; empty for an own limit.
    pub source: String,
}

/// Real switching edges of the EMC analysis (`jouleon_io::emc::EmissionEdges`).
#[derive(Debug, Clone, PartialEq)]
pub struct EmcEdgesDto {
    /// Extra delay of every turn-on in s, for a bridge drawn without dead time.
    pub t_dead: f64,
    /// Junction temperature in °C.
    pub t_j: f64,
    /// Stray inductance in the drain lead of every MOSFET in H.
    pub l_stray: f64,
    /// Gate drive of every MOSFET.
    pub drive: GateDriveDto,
    /// Every MOSFET of the circuit that `own_devices` does not name.
    pub device: DetailedDeviceDto,
    /// Names of the MOSFETs with values of their own, which come from the project or a tool. The
    /// values stay in the JSON; a name that is left out loses them.
    pub own_devices: Vec<String>,
}

/// Settings of the EMC analysis (`jouleon_io::emc::EmcSettings`).
#[derive(Debug, Clone, PartialEq)]
pub struct EmcSettingsDto {
    /// Ids of the built-in limits to compare with.
    pub limits: Vec<String>,
    /// Own limits.
    pub own_limits: Vec<EmissionLimitDto>,
    /// `None`: ideal switches.
    pub edges: Option<EmcEdgesDto>,
    /// Periods calculated before the evaluated one, count.
    pub settle_periods: u32,
}

/// Measuring point or mode of a level.
#[derive(Debug, Clone, Copy, PartialEq, Eq)]
pub enum EmissionTrace {
    /// Line 1.
    Line1,
    /// Line 2.
    Line2,
    /// Common mode.
    Common,
    /// Differential mode.
    Differential,
}

/// A line of the spectrum against a limit.
#[derive(Debug, Clone, PartialEq)]
pub struct EmissionMarginDto {
    /// Frequency in Hz.
    pub f: f64,
    /// Line of the supply.
    pub trace: EmissionTrace,
    /// Level in dBµV.
    pub level: f64,
    /// Limit in dBµV.
    pub limit: f64,
    /// Limit − level in dB; negative above the limit.
    pub margin: f64,
}

/// Comparison with one limit line.
#[derive(Debug, Clone, PartialEq)]
pub struct EmissionLimitResultDto {
    /// Id of the limit.
    pub limit: String,
    /// Name of the limit.
    pub name: String,
    /// `true`: average limit, `false`: quasi-peak limit.
    pub average: bool,
    /// The lines with the smallest margins, ascending.
    pub worst: Vec<EmissionMarginDto>,
}

/// What a result lacks (`jouleon_io::emc::EmissionNote`).
#[derive(Debug, Clone, PartialEq)]
pub struct EmissionNoteDto {
    /// Kind in snake case, e.g. `ideal_edges`; the app translates it.
    pub kind: String,
    /// Names of the parts, or of the limit, that the note is about.
    pub parts: Vec<String>,
    /// Value of the note: f_0 in Hz, a change in dB or an inductance in H.
    pub value: Option<f64>,
    /// The note in English.
    pub text: String,
}

/// Result of [`emission_analyse`].
#[derive(Debug, Clone, PartialEq)]
pub struct EmissionResultDto {
    /// Frequency of the period in Hz.
    pub f_0: f64,
    /// Frequencies of the lines in Hz, ascending.
    pub f: Vec<f64>,
    /// Level of line 1 in dBµV.
    pub line_1: Vec<f64>,
    /// Level of line 2 in dBµV.
    pub line_2: Vec<f64>,
    /// Common mode in dBµV.
    pub common: Vec<f64>,
    /// Differential mode in dBµV.
    pub differential: Vec<f64>,
    /// The limits that were compared.
    pub limits: Vec<EmissionLimitDto>,
    /// Smallest margins per limit line.
    pub margins: Vec<EmissionLimitResultDto>,
    /// What the result lacks.
    pub notes: Vec<EmissionNoteDto>,
    /// Computation time in s; `None` in the web demo.
    pub compute_time_s: Option<f64>,
}

/// Content of a file with measured curves ([`emission_read_measurement`]).
#[derive(Debug, Clone, PartialEq)]
pub struct EmissionMeasurementDto {
    /// One curve per level column.
    pub curves: Vec<EmissionCurveDto>,
    /// Lines without values, count.
    pub skipped: u32,
}

fn curve(l: &LimitLine) -> EmissionCurveDto {
    EmissionCurveDto {
        name: String::new(),
        f: l.points.iter().map(|p| p.f).collect(),
        level: l.points.iter().map(|p| p.level).collect(),
    }
}

fn line(c: EmissionCurveDto) -> LimitLine {
    LimitLine {
        points: c
            .f
            .into_iter()
            .zip(c.level)
            .map(|(f, level)| LimitPoint { f, level })
            .collect(),
    }
}

fn limit_dto(l: &EmissionLimit) -> EmissionLimitDto {
    EmissionLimitDto {
        id: l.id.clone(),
        name: l.name.clone(),
        quasi_peak: l.quasi_peak.as_ref().map(curve),
        average: l.average.as_ref().map(curve),
        network_l: l.network_l,
        note: l.note.clone(),
        source: l.source.as_ref().map_or_else(String::new, |s| {
            format!("{}, {}, {}", s.document, s.publisher, s.section)
        }),
    }
}

fn own_limit(l: EmissionLimitDto) -> EmissionLimit {
    EmissionLimit {
        id: l.id,
        name: l.name,
        quasi_peak: l.quasi_peak.map(line),
        average: l.average.map(line),
        network_l: l.network_l,
        note: l.note,
        source: None,
    }
}

pub(crate) fn settings_from_json(json: &str) -> Result<EmcSettings, String> {
    let s: EmcSettings = serde_json::from_str(json).map_err(|e| format!("emc: {e}"))?;
    s.validate()?;
    Ok(s)
}

pub(crate) fn settings_to_json(s: &EmcSettings) -> String {
    // A value with text keys only; writing it cannot fail.
    serde_json::to_string(s).unwrap_or_default()
}

/// The settings of [`SchematicSimDto::emc_json`]; the defaults for `None`. Errors: not the JSON of
/// the settings, values out of range.
#[flutter_rust_bridge::frb(sync)]
pub fn emc_settings_from_json(json: Option<String>) -> Result<EmcSettingsDto, String> {
    let s = match json {
        Some(j) => settings_from_json(&j)?,
        None => EmcSettings::default(),
    };
    Ok(EmcSettingsDto {
        limits: s.limits,
        own_limits: s.own_limits.iter().map(limit_dto).collect(),
        edges: s.edges.as_ref().map(|e| EmcEdgesDto {
            t_dead: e.t_dead,
            t_j: e.t_j,
            l_stray: e.l_stray,
            drive: drive_to_dto(&e.drive),
            device: detailed_device_dto(&e.device),
            own_devices: e.devices.iter().map(|d| d.element.clone()).collect(),
        }),
        settle_periods: u32::try_from(s.settle_periods).unwrap_or(u32::MAX),
    })
}

/// `settings` as [`SchematicSimDto::emc_json`]. What the DTO does not hold (devices of single
/// MOSFETs, the full source of a device or a limit) is taken from `base`, the text before the
/// change. Errors: values out of range.
#[flutter_rust_bridge::frb(sync)]
pub fn emc_settings_to_json(
    settings: EmcSettingsDto,
    base: Option<String>,
) -> Result<String, String> {
    let base = base.map(|j| settings_from_json(&j)).transpose()?;
    let old_edges = base.as_ref().and_then(|b| b.edges.as_ref());
    let own_limits = settings
        .own_limits
        .into_iter()
        .map(|l| {
            let old = base.iter().flat_map(|b| &b.own_limits);
            let same = old.into_iter().find(|o| limit_dto(o) == l).cloned();
            same.unwrap_or_else(|| own_limit(l))
        })
        .collect();
    let s = EmcSettings {
        limits: settings.limits,
        own_limits,
        edges: settings.edges.map(|e| EmissionEdges {
            t_dead: e.t_dead,
            t_j: e.t_j,
            l_stray: e.l_stray,
            drive: drive_from_dto(e.drive),
            device: match old_edges {
                Some(o) if detailed_device_dto(&o.device) == e.device => o.device.clone(),
                _ => detailed_device_from_dto(e.device),
            },
            devices: old_edges
                .into_iter()
                .flat_map(|o| &o.devices)
                .filter(|d| e.own_devices.contains(&d.element))
                .cloned()
                .collect(),
        }),
        settle_periods: settings.settle_periods as usize,
    };
    s.validate()?;
    Ok(settings_to_json(&s))
}

/// The built-in limits.
#[flutter_rust_bridge::frb(sync)]
pub fn emission_limits_builtin() -> Vec<EmissionLimitDto> {
    builtin_emission_limits().iter().map(limit_dto).collect()
}

/// Own limit `name` from a table with the columns frequency, quasi-peak, average
/// (`jouleon_io::emc::limit_from_csv`). `f_unit` is the factor to Hz if the file names no unit.
#[flutter_rust_bridge::frb(sync)]
pub fn emission_limit_from_csv(
    text: String,
    name: String,
    f_unit: Option<f64>,
) -> Result<EmissionLimitDto, String> {
    limit_from_csv(&text, &name, f_unit).map(|l| limit_dto(&l))
}

/// Measured curves of a CSV file (`jouleon_io::emc::read_measurement`). `f_unit` is the factor to
/// Hz if the file names no unit.
#[flutter_rust_bridge::frb(sync)]
pub fn emission_read_measurement(
    text: String,
    f_unit: Option<f64>,
) -> Result<EmissionMeasurementDto, String> {
    let m = read_measurement(&text, f_unit)?;
    Ok(EmissionMeasurementDto {
        curves: m
            .curves
            .into_iter()
            .map(|c| EmissionCurveDto {
                name: c.name,
                f: c.f,
                level: c.level,
            })
            .collect(),
        skipped: u32::try_from(m.skipped).unwrap_or(u32::MAX),
    })
}

/// True if `schematic` has an artificial network.
#[flutter_rust_bridge::frb(sync)]
pub fn emission_has_network(schematic: SchematicDto) -> bool {
    to_io(&schematic).is_ok_and(|s| has_network(&s))
}

/// `schematic` with an artificial network of `l` (H, per line) between the DC voltage source
/// `source` and the rest (`jouleon_io::emc::insert_network`); `None`: the only DC source.
#[flutter_rust_bridge::frb(sync)]
pub fn emission_insert_network(
    schematic: SchematicDto,
    source: Option<String>,
    l: f64,
) -> Result<SchematicDto, String> {
    let mut s = to_io(&schematic)?;
    let an = ArtificialNetwork {
        l,
        ..ArtificialNetwork::LINE_50_UH
    };
    insert_network(&mut s, source.as_deref(), an)?;
    Ok(from_io(&s))
}

/// SPICE netlist of the circuit of the EMC analysis with parasitics
/// (`jouleon_io::emc::emission_netlist`).
#[flutter_rust_bridge::frb(sync)]
pub fn emission_spice(schematic: SchematicDto) -> Result<String, String> {
    emission_netlist(&to_io(&schematic)?).map_err(|e| e.to_string())
}

fn note(n: &EmissionNote) -> EmissionNoteDto {
    let (parts, value) = match n {
        EmissionNote::NoWindingCapacitance { parts }
        | EmissionNote::NoSeriesInductance { parts }
        | EmissionNote::SeriesInductanceIgnored { parts }
        | EmissionNote::IdealDiodes { parts } => (parts.clone(), None),
        EmissionNote::NeighbourLines { f_0 } => (vec![], Some(*f_0)),
        EmissionNote::OtherNetwork { limit, l } => (vec![limit.clone()], Some(*l)),
        EmissionNote::NotSettled { change } => (vec![], Some(*change)),
        EmissionNote::IdealEdges
        | EmissionNote::NoCaseCapacitance
        | EmissionNote::NoLoopInductance
        | EmissionNote::ControllerIgnored => (vec![], None),
    };
    EmissionNoteDto {
        // The tag of the enum.
        kind: serde_json::to_value(n)
            .ok()
            .and_then(|v| v["kind"].as_str().map(String::from))
            .unwrap_or_default(),
        parts,
        value,
        text: n.to_string(),
    }
}

/// Conducted emission of `schematic` with the EMC settings of `settings`
/// (`jouleon_io::emc::analyse_emission`), with cancel and progress through `control`. Async on the
/// Dart side. Errors: no artificial network, a circuit without a period, values out of range, the
/// solver's errors.
pub fn emission_analyse(
    schematic: SchematicDto,
    settings: SchematicSimDto,
    control: &RunControl,
) -> Result<EmissionResultDto, String> {
    let s = to_io(&schematic)?;
    let a = analysis_to_io(&settings)?;
    let clock = crate::run::RunClock::start();
    let r = analyse_emission(&s, &a.emc.unwrap_or_default(), &mut |p| {
        control.state.observe(p)
    })
    .map_err(|e| e.to_string())?;
    let compute_time_s = clock.elapsed_s();
    let mut notes: Vec<_> = r.notes.iter().map(note).collect();
    if a.controller.is_some_and(|c| c.enabled) {
        notes.push(note(&EmissionNote::ControllerIgnored));
    }
    let d = &r.disturbance;
    Ok(EmissionResultDto {
        f_0: d.f_0,
        f: d.f.clone(),
        line_1: d.levels(Trace::Line1).to_vec(),
        line_2: d.levels(Trace::Line2).to_vec(),
        common: d.levels(Trace::Common).to_vec(),
        differential: d.levels(Trace::Differential).to_vec(),
        limits: r.limits.iter().map(limit_dto).collect(),
        margins: r
            .margins
            .iter()
            .map(|m| EmissionLimitResultDto {
                limit: m.limit.clone(),
                name: m.name.clone(),
                average: m.detector == Detector::Average,
                worst: m
                    .worst
                    .iter()
                    .map(|w| EmissionMarginDto {
                        f: w.f,
                        trace: match w.trace {
                            Trace::Line1 => EmissionTrace::Line1,
                            Trace::Line2 => EmissionTrace::Line2,
                            Trace::Common => EmissionTrace::Common,
                            Trace::Differential => EmissionTrace::Differential,
                        },
                        level: w.level,
                        limit: w.limit,
                        margin: w.margin,
                    })
                    .collect(),
            })
            .collect(),
        notes,
        compute_time_s,
    })
}

#[cfg(test)]
mod tests {
    use super::*;
    use crate::schematic::{analysis_from_io, SchematicSymbolKind};
    use jouleon_io::{ProjectDocument, Study};

    const HALF_BRIDGE: &str =
        include_str!("../tests/shared/jouleon-io/data/v16_emc_half_bridge.jouleon");

    fn example() -> (SchematicDto, SchematicSimDto) {
        match ProjectDocument::from_json(HALF_BRIDGE)
            .unwrap()
            .project
            .study
        {
            Study::Circuit {
                schematic,
                analysis,
                ..
            } => {
                // Lossless with network and parasitics.
                let dto = from_io(&schematic);
                assert_eq!(to_io(&dto).unwrap(), schematic);
                let sim = analysis_from_io(&analysis);
                assert_eq!(analysis_to_io(&sim).unwrap(), analysis);
                (dto, sim)
            }
            _ => unreachable!(),
        }
    }

    /// ngspice has 107.76 dBµV in line 2 at the 11th harmonic (`tests/emc_conducted.rs` of
    /// `jouleon-core`).
    #[test]
    fn the_app_gets_the_levels_of_ngspice() {
        let (s, sim) = example();
        let control = RunControl::new();
        let r = emission_analyse(s.clone(), sim.clone(), &control).unwrap();
        let k = r.f.iter().position(|f| (f - 1.1e6).abs() < 1.0).unwrap();
        assert!((r.line_2[k] - 107.76).abs() < 0.2, "{}", r.line_2[k]);
        assert!((r.common[k] - 106.69).abs() < 0.2, "{}", r.common[k]);
        assert_eq!(r.margins.len(), 2);
        assert!(!r.margins[0].average && r.margins[1].average);
        assert!(r.margins[0].worst[0].margin < 0.0);
        let kinds: Vec<_> = r.notes.iter().map(|n| n.kind.as_str()).collect();
        assert!(kinds.contains(&"no_series_inductance") && kinds.contains(&"other_network"));
        control.cancel();
        assert!(emission_analyse(s, sim, &control).is_err());
    }

    #[test]
    fn settings_keep_what_the_dto_does_not_hold() {
        let (_, sim) = example();
        let mut s = emc_settings_from_json(sim.emc_json.clone()).unwrap();
        let same = emc_settings_to_json(s.clone(), sim.emc_json.clone()).unwrap();
        assert_eq!(Some(same), sim.emc_json);
        s.settle_periods = 3;
        s.limits.clear();
        s.own_limits = vec![emission_limit_from_csv(
            "f (MHz);QP (dBµV)\n0,15;60\n30;50".into(),
            "house".into(),
            None,
        )
        .unwrap()];
        let json = emc_settings_to_json(s.clone(), sim.emc_json).unwrap();
        assert_eq!(emc_settings_from_json(Some(json)).unwrap(), s);
        s.settle_periods = 0;
        assert!(emc_settings_to_json(s, None).is_err());
        assert_eq!(emc_settings_from_json(None).unwrap().settle_periods, 2);
        assert!(emc_settings_from_json(Some("{\"limits\": 1}".into())).is_err());
    }

    #[test]
    fn network_limits_and_measurement() {
        let buck = include_str!("../tests/shared/jouleon-io/data/schematic_buck.jsch.json");
        let s = crate::schematic::schematic_from_json(buck.into()).unwrap();
        assert!(!emission_has_network(s.clone()));
        let with = emission_insert_network(s, None, 5e-6).unwrap();
        assert!(emission_has_network(with.clone()));
        let an = with
            .symbols
            .iter()
            .find(|y| y.kind == SchematicSymbolKind::Lisn)
            .unwrap();
        assert!(an.params.iter().any(|p| p.key == "l" && p.value == 5e-6));
        assert!(emission_insert_network(with, None, 5e-6).is_err());
        assert_eq!(emission_limits_builtin().len(), 4);
        let m = emission_read_measurement("0.15,60\n30,40".into(), Some(1e6)).unwrap();
        assert_eq!(m.curves[0].f, [0.15e6, 30e6]);
        assert!(emission_read_measurement("0.15,60\n30,40".into(), None).is_err());
    }
}
