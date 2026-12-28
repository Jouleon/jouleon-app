//! Estimate of the radiated emission on the EMC page: cables and loops, limits, results.
//!
//! This module is a `rust_input` of `flutter_rust_bridge` (see `app/flutter_rust_bridge.yaml`);
//! the generated Dart code lives in `app/lib/src/rust/radiated.dart`. Pure mapping onto
//! `jouleon_io::emc::{analyse_radiated, analyse_radiated_circuit}`; `jouleon-core` calculates. The settings are a part of
//! `SchematicSimDto::emc_json`.

use jouleon_core::emc::radiated::{
    from_dbua, AntennaSetup, Cable, FarEnd, FieldStrength, Loop, Route, Site,
};
use jouleon_io::emc::{
    analyse_radiated, analyse_radiated_circuit, current_from_curve, radiated_limit_from_csv,
    read_current, AllowedResult, CalculatedCurrent, CircuitCurrent, CurrentCurve, CurrentDetector,
    Detector, EmcSettings, EmissionNote, RadiatedLimitResult, RadiatedNote, RadiatedSettings,
    RadiatedSource, SourceShape,
};
use jouleon_library::{builtin_radiated_limits, RadiatedLimit};

use jouleon_io::schematic::SymbolData;

use crate::api::RunControl;
use crate::emc::{
    curve, line, note, settings_from_json, settings_to_json, Case, EmissionCurveDto,
    EmissionNoteDto,
};
use crate::schematic::{to_io, SchematicDto, SchematicSimDto};

/// What radiates.
#[derive(Debug, Clone, Copy, PartialEq, Eq)]
pub enum RadiatedKind {
    /// Cable with common-mode current.
    Cable,
    /// Small loop with differential-mode current.
    Loop,
}

/// How a cable runs on a test site.
#[derive(Debug, Clone, Copy, PartialEq, Eq)]
pub enum RadiatedRoute {
    /// Not known: every case is calculated.
    Unknown,
    /// Horizontal.
    Horizontal,
    /// Down to the floor.
    Down,
}

/// Far end of a cable.
#[derive(Debug, Clone, Copy, PartialEq, Eq)]
pub enum RadiatedFarEnd {
    /// Not known: every case is calculated.
    Unknown,
    /// Earthed or with a low impedance.
    Low,
    /// Open.
    Open,
    /// Matched to the cable.
    Matched,
}

/// Detector of a current.
#[derive(Debug, Clone, Copy, PartialEq, Eq)]
pub enum RadiatedDetector {
    /// Peak.
    Peak,
    /// Quasi-peak.
    QuasiPeak,
    /// Average.
    Average,
}

/// A current over the frequency.
#[derive(Debug, Clone, PartialEq)]
pub struct RadiatedCurrentDto {
    /// Name of the column in the file; empty for a current of the settings.
    pub name: String,
    /// Detector of the readings.
    pub detector: RadiatedDetector,
    /// Frequencies in Hz, ascending.
    pub f: Vec<f64>,
    /// Levels in dBµA (RMS).
    pub level: Vec<f64>,
}

/// A current that is calculated from the schematic (`jouleon_io::emc::CircuitCurrent`).
#[derive(Debug, Clone, PartialEq, Eq)]
pub struct RadiatedCircuitDto {
    /// Name of the part whose current it is; `None`: the common-mode current of the supply cable between
    /// the artificial network and the converter.
    pub element: Option<String>,
}

/// A cable or a loop.
#[derive(Debug, Clone, PartialEq)]
pub struct RadiatedSourceDto {
    /// Unique name.
    pub name: String,
    /// Cable or loop.
    pub kind: RadiatedKind,
    /// Length of the cable in m or area of the loop in m².
    pub size: f64,
    /// Height above the floor or the plane of the bench in m; `None`: the usual one of the setup.
    pub height: Option<f64>,
    /// Route of a cable.
    pub route: RadiatedRoute,
    /// Far end of a cable.
    pub far_end: RadiatedFarEnd,
    /// Its current, if there is one.
    pub current: Option<RadiatedCurrentDto>,
    /// Take the current from the schematic instead of `current`.
    pub circuit: Option<RadiatedCircuitDto>,
}

/// Distance of the antenna with the kind of the site.
#[derive(Debug, Clone, Copy, PartialEq)]
pub struct RadiatedSetupDto {
    /// Distance in m.
    pub distance: f64,
    /// On a bench over a metal table instead of a test site with a reflecting floor.
    pub bench: bool,
}

/// A limit of the field strength (`jouleon_library::RadiatedLimit`).
#[derive(Debug, Clone, PartialEq)]
pub struct RadiatedLimitDto {
    /// Unique id.
    pub id: String,
    /// Name.
    pub name: String,
    /// The distance that it belongs to.
    pub setup: RadiatedSetupDto,
    /// Quasi-peak limit in dBµV/m.
    pub quasi_peak: Option<EmissionCurveDto>,
    /// Average limit in dBµV/m.
    pub average: Option<EmissionCurveDto>,
    /// What to check before using it, in English.
    pub note: String,
    /// Where the values come from; empty for an own limit.
    pub source: String,
}

/// Input of the estimate (`jouleon_io::emc::RadiatedSettings`).
#[derive(Debug, Clone, PartialEq)]
pub struct RadiatedSettingsDto {
    /// Cables and loops.
    pub sources: Vec<RadiatedSourceDto>,
    /// Antenna setups.
    pub setups: Vec<RadiatedSetupDto>,
    /// Ids of the built-in limits to compare with.
    pub limits: Vec<String>,
    /// Own limits.
    pub own_limits: Vec<RadiatedLimitDto>,
}

/// Lowest and highest case over the frequency.
#[derive(Debug, Clone, PartialEq)]
pub struct RadiatedBandDto {
    /// Frequencies in Hz.
    pub f: Vec<f64>,
    /// Levels of the lowest case in dBµA or dBµV/m.
    pub low: Vec<f64>,
    /// Levels of the highest case in dBµA or dBµV/m.
    pub high: Vec<f64>,
}

/// Current that a source may carry up to one limit line.
#[derive(Debug, Clone, PartialEq)]
pub struct RadiatedAllowedDto {
    /// Id of the limit.
    pub limit: String,
    /// Name of the limit.
    pub name: String,
    /// The average line instead of the quasi-peak line.
    pub average: bool,
    /// Current in dBµA: `low` where the highest case reaches the limit (cautious), `high` where even
    /// the lowest one does.
    pub band: RadiatedBandDto,
    /// Frequency of the smallest cautious current in Hz.
    pub f: f64,
    /// Smallest cautious current in dBµA.
    pub level: f64,
    /// The same in A (RMS).
    pub current: f64,
}

/// Distance of the field strength from a limit at one frequency.
#[derive(Debug, Clone, PartialEq)]
pub struct RadiatedMarginDto {
    /// Frequency in Hz.
    pub f: f64,
    /// Field strength of the highest case in dBµV/m.
    pub level: f64,
    /// Limit in dBµV/m.
    pub limit: f64,
    /// `limit` − `level` in dB; negative above the limit.
    pub margin: f64,
}

/// Smallest margins to one limit line.
#[derive(Debug, Clone, PartialEq)]
pub struct RadiatedMarginsDto {
    /// Id of the limit.
    pub limit: String,
    /// Name of the limit.
    pub name: String,
    /// The average line instead of the quasi-peak line.
    pub average: bool,
    /// Smallest margins, ascending.
    pub worst: Vec<RadiatedMarginDto>,
}

/// Current calculated from the schematic, as readings of a receiver with 120 kHz bandwidth in dBµA (RMS).
#[derive(Debug, Clone, PartialEq)]
pub struct RadiatedReadingsDto {
    /// Tuned frequencies in Hz.
    pub f: Vec<f64>,
    /// Peak readings in dBµA.
    pub peak: Vec<f64>,
    /// Quasi-peak readings in dBµA.
    pub quasi_peak: Vec<f64>,
    /// Average readings in dBµA.
    pub average: Vec<f64>,
}

/// One source at one antenna setup.
#[derive(Debug, Clone, PartialEq)]
pub struct RadiatedSourceResultDto {
    /// Name of the source.
    pub source: String,
    /// Allowed current for every limit line of this distance.
    pub allowed: Vec<RadiatedAllowedDto>,
    /// Field strength in dBµV/m of the given current, or of the quasi-peak readings of `calculated`.
    pub field: Option<RadiatedBandDto>,
    /// Field strength in dBµV/m of the average readings of `calculated`.
    pub average_field: Option<RadiatedBandDto>,
    /// Current from the schematic.
    pub calculated: Option<RadiatedReadingsDto>,
    /// Smallest margins of this field strength.
    pub margins: Vec<RadiatedMarginsDto>,
}

/// All sources at one antenna setup.
#[derive(Debug, Clone, PartialEq)]
pub struct RadiatedSetupResultDto {
    /// Distance and site.
    pub setup: RadiatedSetupDto,
    /// The limits of this distance.
    pub limits: Vec<RadiatedLimitDto>,
    /// The sources, each for itself.
    pub sources: Vec<RadiatedSourceResultDto>,
}

/// What to know about an estimate (`jouleon_io::emc::RadiatedNote`).
#[derive(Debug, Clone, PartialEq)]
pub struct RadiatedNoteDto {
    /// Tag of the kind, e.g. `bench_plane`.
    pub kind: String,
    /// Names of the sources or of the limit.
    pub names: Vec<String>,
    /// Frequency in Hz (`loop_not_small`), distance or height in m (`loop_too_large`, `limit_elsewhere`,
    /// `high_cable`) or change in dB (`not_settled`).
    pub value: Option<f64>,
    /// English text.
    pub text: String,
}

/// Result of [`radiated_analyse`].
#[derive(Debug, Clone, PartialEq)]
pub struct RadiatedResultDto {
    /// One result per antenna setup.
    pub setups: Vec<RadiatedSetupResultDto>,
    /// What to know about it.
    pub notes: Vec<RadiatedNoteDto>,
    /// What to know about the circuit whose currents were calculated.
    pub circuit_notes: Vec<EmissionNoteDto>,
    /// Compute time in s of a calculation of the circuit; `None` without one, and in the web demo.
    pub compute_time_s: Option<f64>,
}

fn setup_dto(s: &AntennaSetup) -> RadiatedSetupDto {
    RadiatedSetupDto {
        distance: s.distance,
        bench: s.site == Site::Bench,
    }
}

fn setup(s: RadiatedSetupDto) -> AntennaSetup {
    AntennaSetup {
        distance: s.distance,
        site: if s.bench { Site::Bench } else { Site::TestSite },
    }
}

fn limit_dto(l: &RadiatedLimit) -> RadiatedLimitDto {
    RadiatedLimitDto {
        id: l.id.clone(),
        name: l.name.clone(),
        setup: setup_dto(&l.setup),
        quasi_peak: l.quasi_peak.as_ref().map(curve),
        average: l.average.as_ref().map(curve),
        note: l.note.clone(),
        source: l.source.as_ref().map_or_else(String::new, |s| {
            format!("{}, {}, {}", s.document, s.publisher, s.section)
        }),
    }
}

fn own_limit(l: RadiatedLimitDto) -> RadiatedLimit {
    RadiatedLimit {
        id: l.id,
        name: l.name,
        setup: setup(l.setup),
        quasi_peak: l.quasi_peak.map(line),
        average: l.average.map(line),
        note: l.note,
        source: None,
    }
}

fn current_dto(name: String, c: &CurrentCurve) -> RadiatedCurrentDto {
    RadiatedCurrentDto {
        name,
        detector: match c.detector {
            CurrentDetector::Peak => RadiatedDetector::Peak,
            CurrentDetector::QuasiPeak => RadiatedDetector::QuasiPeak,
            CurrentDetector::Average => RadiatedDetector::Average,
        },
        f: c.f.clone(),
        level: c.level.clone(),
    }
}

fn detector(d: RadiatedDetector) -> CurrentDetector {
    match d {
        RadiatedDetector::Peak => CurrentDetector::Peak,
        RadiatedDetector::QuasiPeak => CurrentDetector::QuasiPeak,
        RadiatedDetector::Average => CurrentDetector::Average,
    }
}

fn source_dto(s: &RadiatedSource) -> RadiatedSourceDto {
    let (kind, size, height, route, far_end) = match &s.shape {
        SourceShape::Cable(c) => (RadiatedKind::Cable, c.length, c.height, c.route, c.far_end),
        SourceShape::Loop(l) => (RadiatedKind::Loop, l.area, l.height, None, None),
    };
    RadiatedSourceDto {
        name: s.name.clone(),
        kind,
        size,
        height,
        route: match route {
            None => RadiatedRoute::Unknown,
            Some(Route::Horizontal) => RadiatedRoute::Horizontal,
            Some(Route::Down) => RadiatedRoute::Down,
        },
        far_end: match far_end {
            None => RadiatedFarEnd::Unknown,
            Some(FarEnd::Low) => RadiatedFarEnd::Low,
            Some(FarEnd::Open) => RadiatedFarEnd::Open,
            Some(FarEnd::Matched) => RadiatedFarEnd::Matched,
        },
        current: s.current.as_ref().map(|c| current_dto(String::new(), c)),
        circuit: s.circuit.as_ref().map(|c| RadiatedCircuitDto {
            element: match c {
                CircuitCurrent::SupplyCable => None,
                CircuitCurrent::Element { element } => Some(element.clone()),
            },
        }),
    }
}

fn source(s: RadiatedSourceDto) -> RadiatedSource {
    RadiatedSource {
        name: s.name,
        shape: match s.kind {
            RadiatedKind::Cable => SourceShape::Cable(Cable {
                length: s.size,
                height: s.height,
                route: match s.route {
                    RadiatedRoute::Unknown => None,
                    RadiatedRoute::Horizontal => Some(Route::Horizontal),
                    RadiatedRoute::Down => Some(Route::Down),
                },
                far_end: match s.far_end {
                    RadiatedFarEnd::Unknown => None,
                    RadiatedFarEnd::Low => Some(FarEnd::Low),
                    RadiatedFarEnd::Open => Some(FarEnd::Open),
                    RadiatedFarEnd::Matched => Some(FarEnd::Matched),
                },
            }),
            RadiatedKind::Loop => SourceShape::Loop(Loop {
                area: s.size,
                height: s.height,
            }),
        },
        current: s.current.map(|c| CurrentCurve {
            detector: detector(c.detector),
            f: c.f,
            level: c.level,
        }),
        circuit: s.circuit.map(|c| match c.element {
            None => CircuitCurrent::SupplyCable,
            Some(element) => CircuitCurrent::Element { element },
        }),
    }
}

/// The settings of the estimate in [`crate::schematic::SchematicSimDto::emc_json`]; without any, no
/// source and the three usual distances. Errors: not the JSON of the EMC settings, values out of
/// range.
#[flutter_rust_bridge::frb(sync)]
pub fn radiated_settings_from_json(
    emc_json: Option<String>,
) -> Result<RadiatedSettingsDto, String> {
    let emc = emc_json.map(|j| settings_from_json(&j)).transpose()?;
    let s = emc.and_then(|e| e.radiated).unwrap_or_default();
    Ok(RadiatedSettingsDto {
        sources: s.sources.iter().map(source_dto).collect(),
        setups: s.setups.iter().map(setup_dto).collect(),
        limits: s.limits,
        own_limits: s.own_limits.iter().map(limit_dto).collect(),
    })
}

/// `emc_json` with `settings` as its estimate of the radiated emission. Errors: values out of range.
#[flutter_rust_bridge::frb(sync)]
pub fn radiated_settings_to_json(
    settings: RadiatedSettingsDto,
    emc_json: Option<String>,
) -> Result<String, String> {
    let mut emc = emc_json
        .map(|j| settings_from_json(&j))
        .transpose()?
        .unwrap_or_default();
    let old = emc.radiated.take().unwrap_or_default().own_limits;
    let new = RadiatedSettings {
        sources: settings.sources.into_iter().map(source).collect(),
        setups: settings.setups.into_iter().map(setup).collect(),
        limits: settings.limits,
        // The full source of a limit is not in the DTO.
        own_limits: settings
            .own_limits
            .into_iter()
            .map(|l| {
                let same = old.iter().find(|o| limit_dto(o) == l).cloned();
                same.unwrap_or_else(|| own_limit(l))
            })
            .collect(),
    };
    new.validate()?;
    emc.radiated = (new != RadiatedSettings::default()).then_some(new);
    Ok(settings_to_json(&emc))
}

/// `emc_json` with the estimate of the radiated emission of `from` instead of its own (`None`: without
/// any): for a result that brings settings from before a change, and to compare the other settings.
/// Settings that are all defaults give `None`.
#[flutter_rust_bridge::frb(sync)]
pub fn radiated_settings_keep(
    emc_json: Option<String>,
    from: Option<String>,
) -> Result<Option<String>, String> {
    let from = from.map(|j| settings_from_json(&j)).transpose()?;
    let emc = emc_json.map(|j| settings_from_json(&j)).transpose()?;
    let emc = EmcSettings {
        radiated: from.and_then(|e| e.radiated),
        ..emc.unwrap_or_default()
    };
    Ok((emc != EmcSettings::default()).then(|| settings_to_json(&emc)))
}

/// The built-in limits.
#[flutter_rust_bridge::frb(sync)]
pub fn radiated_limits_builtin() -> Vec<RadiatedLimitDto> {
    builtin_radiated_limits().iter().map(limit_dto).collect()
}

/// Own limit `name` in dBµV/m for `at` from a table with the columns frequency, quasi-peak, average
/// (`jouleon_io::emc::radiated_limit_from_csv`). `f_unit` is the factor to Hz if the file names no
/// unit.
#[flutter_rust_bridge::frb(sync)]
pub fn radiated_limit_from_table(
    text: String,
    name: String,
    at: RadiatedSetupDto,
    f_unit: Option<f64>,
) -> Result<RadiatedLimitDto, String> {
    radiated_limit_from_csv(&text, &name, setup(at), f_unit).map(|l| limit_dto(&l))
}

/// The currents of a CSV file in the range of the estimate, one per column
/// (`jouleon_io::emc::read_current`), with the detector of its title, else peak. `f_unit` is the factor to Hz if the file
/// names no unit, `probe` the transfer impedance of the current probe in dBΩ if the file has its
/// voltage.
#[flutter_rust_bridge::frb(sync)]
pub fn radiated_currents_from_csv(
    text: String,
    f_unit: Option<f64>,
    probe: Option<f64>,
) -> Result<Vec<RadiatedCurrentDto>, String> {
    let curves = read_current(&text, f_unit, probe)?.curves;
    let read = curves.into_iter().map(|c| {
        let current = current_from_curve(&c)?;
        Ok(current_dto(c.name, &current))
    });
    read.collect()
}

fn band(f: &FieldStrength) -> RadiatedBandDto {
    RadiatedBandDto {
        f: f.f.clone(),
        low: f.low.clone(),
        high: f.high.clone(),
    }
}

fn allowed_dto(a: &AllowedResult) -> Option<RadiatedAllowedDto> {
    let least = a.smallest()?;
    Some(RadiatedAllowedDto {
        limit: a.limit.clone(),
        name: a.name.clone(),
        average: a.detector == Detector::Average,
        band: RadiatedBandDto {
            f: a.points.iter().map(|p| p.f).collect(),
            low: a.points.iter().map(|p| p.low).collect(),
            high: a.points.iter().map(|p| p.high).collect(),
        },
        f: least.f,
        level: least.low,
        current: from_dbua(least.low),
    })
}

fn margins_dto(m: &RadiatedLimitResult) -> RadiatedMarginsDto {
    RadiatedMarginsDto {
        limit: m.limit.clone(),
        name: m.name.clone(),
        average: m.detector == Detector::Average,
        worst: m
            .worst
            .iter()
            .map(|w| RadiatedMarginDto {
                f: w.f,
                level: w.level,
                limit: w.limit,
                margin: w.margin,
            })
            .collect(),
    }
}

fn note_dto(n: &RadiatedNote) -> RadiatedNoteDto {
    let (names, value) = match n {
        RadiatedNote::FarEndUnknown { sources }
        | RadiatedNote::RouteUnknown { sources }
        | RadiatedNote::LargestCurrent { sources }
        | RadiatedNote::FromCircuit { sources } => (sources.clone(), None),
        RadiatedNote::PermeabilityRange { parts } => (parts.clone(), None),
        RadiatedNote::HighCable { source, height } => (vec![source.clone()], Some(*height)),
        RadiatedNote::NotSettled { change } => (vec![], Some(*change)),
        RadiatedNote::CurrentRange { source } | RadiatedNote::DetectorAbove { source } => {
            (vec![source.clone()], None)
        }
        RadiatedNote::LoopNotSmall { source, f } => (vec![source.clone()], Some(*f)),
        RadiatedNote::LoopTooLarge { source, distance } => (vec![source.clone()], Some(*distance)),
        RadiatedNote::LimitElsewhere {
            limit, distance, ..
        } => (vec![limit.clone()], Some(*distance)),
        // A new kind: the app shows its English text.
        _ => (vec![], None),
    };
    RadiatedNoteDto {
        kind: serde_json::to_value(n)
            .ok()
            .and_then(|v| v["kind"].as_str().map(String::from))
            .unwrap_or_default(),
        names,
        value,
        text: n.to_string(),
    }
}

/// Names of the parts of `schematic` whose current a loop can have; a switch and a diode have none with real
/// edges. Empty for a schematic with errors.
#[flutter_rust_bridge::frb(sync)]
pub fn radiated_parts(schematic: SchematicDto) -> Vec<String> {
    let Ok(s) = to_io(&schematic) else {
        return Vec::new();
    };
    let parts = s.symbols.iter().filter(|s| {
        matches!(
            s.data,
            SymbolData::Capacitor { .. }
                | SymbolData::Inductor { .. }
                | SymbolData::Resistor { .. }
        )
    });
    parts.map(|s| s.name.clone()).collect()
}

fn readings(c: &CalculatedCurrent) -> RadiatedReadingsDto {
    RadiatedReadingsDto {
        f: c.f.clone(),
        peak: c.readings.peak.clone(),
        quasi_peak: c.readings.quasi_peak.clone(),
        average: c.readings.average.clone(),
    }
}

/// Ambient temperature in °C of [`Case`], which nothing reads here: the junction temperatures are given.
const NO_AMBIENT: f64 = 25.0;

/// Estimates the radiated emission with the settings in `settings.emc_json`. `schematic` is only read for a
/// source with [`RadiatedSourceDto::circuit`], with cancel and progress through `control`; it then needs an
/// artificial network and real edges. Async on the Dart side. Errors (text for the user): no source, values
/// out of range, an unknown limit, those of the circuit.
pub fn radiated_analyse(
    schematic: SchematicDto,
    settings: SchematicSimDto,
    control: &RunControl,
) -> Result<RadiatedResultDto, String> {
    let emc = match &settings.emc_json {
        Some(j) => settings_from_json(j)?,
        None => EmcSettings::default(),
    };
    let radiated = emc.radiated.unwrap_or_default();
    let mut compute_time_s = None;
    let r = if radiated.sources.iter().any(|s| s.circuit.is_some()) {
        let case = Case::new(&schematic, &settings, NO_AMBIENT)?;
        let clock = crate::run::RunClock::start();
        let mut r = analyse_radiated_circuit(&case.schematic, &case.emc, &mut |p| {
            control.state.observe(p)
        })
        .map_err(|e| e.to_string())?;
        if case.controller() {
            r.circuit_notes.push(EmissionNote::ControllerIgnored);
        }
        compute_time_s = clock.elapsed_s();
        r
    } else {
        analyse_radiated(&radiated)?
    };
    Ok(RadiatedResultDto {
        setups: r
            .setups
            .iter()
            .map(|s| RadiatedSetupResultDto {
                setup: setup_dto(&s.setup),
                limits: s.limits.iter().map(limit_dto).collect(),
                sources: s
                    .sources
                    .iter()
                    .map(|x| RadiatedSourceResultDto {
                        source: x.source.clone(),
                        allowed: x.allowed.iter().filter_map(allowed_dto).collect(),
                        field: x.field.as_ref().map(band),
                        average_field: x.average_field.as_ref().map(band),
                        calculated: x.calculated.as_ref().map(readings),
                        margins: x.margins.iter().map(margins_dto).collect(),
                    })
                    .collect(),
            })
            .collect(),
        notes: r.notes.iter().map(note_dto).collect(),
        circuit_notes: r.circuit_notes.iter().map(note).collect(),
        compute_time_s,
    })
}

#[cfg(test)]
mod tests {
    use super::*;
    use crate::emc::{emc_settings_from_json, emc_settings_to_json};

    fn cable(current: bool) -> RadiatedSourceDto {
        RadiatedSourceDto {
            name: "DC input".into(),
            kind: RadiatedKind::Cable,
            size: 1.5,
            height: None,
            route: RadiatedRoute::Down,
            far_end: RadiatedFarEnd::Low,
            current: current.then(|| RadiatedCurrentDto {
                name: String::new(),
                detector: RadiatedDetector::QuasiPeak,
                f: vec![30e6, 300e6],
                level: vec![30.0, 20.0],
            }),
            circuit: None,
        }
    }

    /// The estimate without a schematic.
    fn analyse(json: String) -> Result<RadiatedResultDto, String> {
        let (schematic, mut settings) = half_bridge();
        settings.emc_json = Some(json);
        radiated_analyse(schematic, settings, &RunControl::new())
    }

    fn half_bridge() -> (SchematicDto, SchematicSimDto) {
        let text = include_str!("../tests/shared/jouleon-io/data/v18_radiated.jouleon");
        let p = jouleon_io::Project::from_json(text).unwrap();
        match p.study {
            jouleon_io::Study::Circuit {
                schematic,
                analysis,
                ..
            } => (
                crate::schematic::from_io(&schematic),
                crate::schematic::analysis_from_io(&analysis),
            ),
            _ => unreachable!(),
        }
    }

    /// Both currents from the schematic arrive as `jouleon_io::emc` gives them.
    #[test]
    fn currents_from_the_schematic() {
        let (schematic, mut settings) = half_bridge();
        let parts = radiated_parts(schematic.clone());
        assert!(parts.contains(&"C2".to_string()));
        assert!(!parts.contains(&"Q1".to_string()));
        let mut s = radiated_settings_from_json(settings.emc_json.clone()).unwrap();
        s.sources[0].current = None;
        s.sources[0].circuit = Some(RadiatedCircuitDto { element: None });
        s.sources[1].circuit = Some(RadiatedCircuitDto {
            element: Some("C2".into()),
        });
        let json = radiated_settings_to_json(s.clone(), settings.emc_json.clone()).unwrap();
        assert_eq!(radiated_settings_from_json(Some(json.clone())).unwrap(), s);
        settings.emc_json = Some(json.clone());
        let r = radiated_analyse(schematic.clone(), settings, &RunControl::new()).unwrap();
        let io = analyse_radiated_circuit(
            &to_io(&schematic).unwrap(),
            &settings_from_json(&json).unwrap(),
            &mut |_| jouleon_core::circuit::Control::Continue,
        )
        .unwrap();
        for (x, io) in r.setups[0].sources.iter().zip(&io.setups[0].sources) {
            let (got, want) = (x.calculated.as_ref(), io.calculated.as_ref().unwrap());
            assert_eq!(got, Some(&readings(want)));
            assert_eq!(x.field, io.field.as_ref().map(band));
            assert_eq!(x.average_field, io.average_field.as_ref().map(band));
            assert!(x.average_field.is_some());
        }
        let kinds: Vec<_> = r.notes.iter().map(|n| n.kind.as_str()).collect();
        assert!(kinds.contains(&"from_circuit"), "{kinds:?}");
        assert_eq!(r.circuit_notes.len(), io.circuit_notes.len());
        assert!(r.compute_time_s.is_some());
    }

    fn settings() -> RadiatedSettingsDto {
        let at = RadiatedSetupDto {
            distance: 1.0,
            bench: true,
        };
        let table = "f (MHz),QP (dBµV/m)\n30,40\n300,50\n";
        RadiatedSettingsDto {
            sources: vec![
                cable(true),
                RadiatedSourceDto {
                    name: "Bus bar".into(),
                    kind: RadiatedKind::Loop,
                    size: 1e-3,
                    height: Some(0.1),
                    route: RadiatedRoute::Unknown,
                    far_end: RadiatedFarEnd::Unknown,
                    current: None,
                    circuit: None,
                },
            ],
            limits: vec!["cispr11-group1-class-a-3m".into()],
            own_limits: vec![
                radiated_limit_from_table(table.into(), "Mine".into(), at, None).unwrap(),
            ],
            ..radiated_settings_from_json(None).unwrap()
        }
    }

    fn json_only() -> String {
        radiated_settings_to_json(settings(), None).unwrap()
    }

    #[test]
    fn settings_round_trip_and_survive_the_other_emc_settings() {
        let s = settings();
        assert_eq!(s.setups.len(), 3);
        let json = radiated_settings_to_json(s.clone(), None).unwrap();
        assert_eq!(radiated_settings_from_json(Some(json.clone())).unwrap(), s);
        // A change of the conducted settings keeps the estimate.
        let mut emc = emc_settings_from_json(Some(json.clone())).unwrap();
        emc.settle_periods = 7;
        let after = emc_settings_to_json(emc, Some(json.clone())).unwrap();
        assert_eq!(radiated_settings_from_json(Some(after.clone())).unwrap(), s);
        // Old settings with the present estimate.
        let kept = radiated_settings_keep(None, Some(after.clone())).unwrap();
        assert_eq!(radiated_settings_from_json(kept).unwrap(), s);
        assert_eq!(
            radiated_settings_keep(Some(after.clone()), Some(json)).unwrap(),
            Some(after)
        );
        // Without the estimate the other settings are those before it.
        assert_eq!(
            radiated_settings_keep(Some(json_only()), None).unwrap(),
            None
        );
        // An empty estimate leaves nothing in the project.
        let none = radiated_settings_from_json(None).unwrap();
        let json = radiated_settings_to_json(none, None).unwrap();
        assert!(!json.contains("radiated"));
        let mut bad = s;
        bad.sources[0].size = -1.0;
        assert!(radiated_settings_to_json(bad, None)
            .unwrap_err()
            .contains("DC input"));
    }

    #[test]
    fn the_result_is_that_of_jouleon_io() {
        let json = radiated_settings_to_json(settings(), None).unwrap();
        let r = analyse(json.clone()).unwrap();
        let io = analyse_radiated(&settings_from_json(&json).unwrap().radiated.unwrap()).unwrap();
        for (s, io) in r.setups.iter().zip(&io.setups) {
            assert_eq!(s.setup.distance, io.setup.distance);
            for (x, io) in s.sources.iter().zip(&io.sources) {
                assert_eq!(x.allowed.len(), io.allowed.len());
                for (a, io) in x.allowed.iter().zip(&io.allowed) {
                    let least = io.smallest().unwrap();
                    assert_eq!((a.f, a.level), (least.f, least.low));
                    // 0 dBµA is 1 µA.
                    assert!((20.0 * (a.current / 1e-6).log10() - a.level).abs() < 1e-9);
                }
                assert_eq!(
                    x.field.as_ref().map(|f| &f.high),
                    io.field.as_ref().map(|f| &f.high)
                );
                assert_eq!(x.margins.len(), io.margins.len());
            }
        }
        assert_eq!(r.setups[0].limits[0].id, "own-mine");
        assert_eq!(r.setups[1].limits[0].id, "cispr11-group1-class-a-3m");
        assert_eq!(r.setups[1].sources[0].margins.len(), 1);
        assert!(r.setups[2].sources[0].allowed.is_empty());
        assert_eq!(r.notes.len(), io.notes.len());
        assert!(r.notes.iter().all(|n| !n.kind.is_empty()));
        assert!(analyse("{}".into()).is_err());
    }

    #[test]
    fn currents_of_a_file() {
        let read = |text: &str, probe| radiated_currents_from_csv(text.into(), None, probe);
        let two = read(
            "f (MHz),Peak (dBµA),AVG (dBµA)\n1,9,9\n30,40,20\n60,30,10\n",
            None,
        )
        .unwrap();
        assert_eq!(two.len(), 2);
        assert_eq!(
            (two[1].name.as_str(), &two[1].level),
            ("AVG", &vec![9.0, 20.0, 10.0])
        );
        assert_eq!(
            (two[0].detector, two[1].detector),
            (RadiatedDetector::Peak, RadiatedDetector::Average)
        );
        let volts = "f (MHz),U (dBµV)\n30,40\n60,30\n";
        assert!(read(volts, None)
            .unwrap_err()
            .contains("transfer impedance"));
        assert_eq!(read(volts, Some(10.0)).unwrap()[0].level, [30.0, 20.0]);
        assert_eq!(radiated_limits_builtin().len(), 7);
    }
}
