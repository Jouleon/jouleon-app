//! EMC analysis: conducted emission of the drawn circuit, limits, measured curves.
//!
//! This module is a `rust_input` of `flutter_rust_bridge` (see `app/flutter_rust_bridge.yaml`);
//! the generated Dart code lives in `app/lib/src/rust/emc.dart`. Pure mapping onto
//! `jouleon_io::emc`; `jouleon-core` calculates the spectrum.

use jouleon_core::circuit::Control;
use jouleon_core::emc::{
    ArtificialNetwork, DetectorKind, LimitLine, LimitPoint, Margin, Resonance, Trace,
};
use jouleon_io::emc::{
    analyse_emission, analyse_filter, apply_trade_off_to_circuit, emission_netlist, has_network,
    insert_network, limit_from_csv, propose_filter, read_measurement, trade_off, AssistantSettings,
    Detector, EmcSettings, EmissionAnalysis, EmissionContext, EmissionEdges, EmissionNote,
    FilterAnalysis, FilterSettings, SupplyPower, TradeOffPoint, TradeOffSettings, YLimit,
    STABILITY_RESERVE,
};
use jouleon_library::{
    builtin_detailed_igbts, builtin_emission_limits, find_detailed_igbt, DetailedIgbt,
    EmissionLimit,
};

use crate::api::{FieldControl, RunControl};
use crate::detail::{
    detailed_device_dto, detailed_device_from_dto, drive_from_dto, drive_to_dto, DetailedDeviceDto,
    GateDriveDto,
};
use crate::passive_loss::{loss_dto, PassiveLossDto};
use crate::schematic::{
    analysis_from_io, analysis_to_io, from_io, to_io, SchematicDto, SchematicSimDto,
};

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
    /// Junction temperature in °C; with `r_th` only where the search starts.
    pub t_j: f64,
    /// Thermal resistance from the junction of each device to the ambient in K/W; `None`: `t_j`
    /// holds.
    pub r_th: Option<f64>,
    /// Stray inductance in the drain lead of every MOSFET in H.
    pub l_stray: f64,
    /// Gate drive of every MOSFET and IGBT.
    pub drive: GateDriveDto,
    /// Every MOSFET of the circuit that `own_devices` does not name.
    pub device: Option<DetailedDeviceDto>,
    /// Names of the MOSFETs with values of their own, which come from the project or a tool. The
    /// values stay in the JSON; a name that is left out loses them.
    pub own_devices: Vec<String>,
    /// Every IGBT of the circuit that `own_igbts` does not name.
    pub igbt: Option<EmcIgbtDto>,
    /// Names of the IGBTs with values of their own, as `own_devices`.
    pub own_igbts: Vec<String>,
}

/// An IGBT with datasheet values for real edges (`jouleon_library::DetailedIgbt`). The values stay
/// in the library or in the JSON of the settings.
#[derive(Debug, Clone, PartialEq, Eq)]
pub struct EmcIgbtDto {
    /// Unique id.
    pub id: String,
    /// Description in English.
    pub description: String,
}

/// The filter of the EMC analysis (`jouleon_io::emc::FilterSettings`).
#[derive(Debug, Clone, PartialEq, Eq)]
pub struct EmcFilterDto {
    /// Net of line 1 on the converter side of the filter.
    pub line_1: String,
    /// Net of line 2 on the converter side of the filter.
    pub line_2: String,
    /// Names of the parts of the filter; empty: all between the artificial network and the nets.
    pub parts: Vec<String>,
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
    /// The filter to evaluate; `None`: not marked.
    pub filter: Option<EmcFilterDto>,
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
    /// Value of the note: f_0 in Hz, a change in dB or K, an inductance in H or a flux density in
    /// T.
    pub value: Option<f64>,
    /// Value that `value` is above: the saturation flux density in T.
    pub limit: Option<f64>,
    /// The note in English.
    pub text: String,
}

/// Loss of a device with real edges.
#[derive(Debug, Clone, PartialEq)]
pub struct EmissionDeviceDto {
    /// Name of the device.
    pub element: String,
    /// Mean loss in W: conduction, switching and recovery, with the antiparallel diode.
    pub p_w: f64,
    /// Junction temperature in °C.
    pub t_j: f64,
}

/// What a receiver reads with one detector, in dBµV at the frequencies of its peak readings.
#[derive(Debug, Clone, PartialEq)]
pub struct EmissionReadingDto {
    /// Level of line 1.
    pub line_1: Vec<f64>,
    /// Level of line 2.
    pub line_2: Vec<f64>,
    /// Common mode.
    pub common: Vec<f64>,
    /// Differential mode.
    pub differential: Vec<f64>,
}

/// Result of [`emission_analyse`]. With readings of a receiver (`quasi_peak`, `average`) the levels
/// `line_1` to `differential` are those of its peak detector.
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
    /// Readings with the quasi-peak detector for repetition frequencies below 20 kHz (sine PWM, mains);
    /// `None`: every detector reads the same.
    pub quasi_peak: Option<EmissionReadingDto>,
    /// Readings with the average detector, as `quasi_peak`.
    pub average: Option<EmissionReadingDto>,
    /// The limits that were compared.
    pub limits: Vec<EmissionLimitDto>,
    /// Smallest margins per limit line.
    pub margins: Vec<EmissionLimitResultDto>,
    /// Smallest margin of all limits in dB.
    pub smallest_margin: Option<f64>,
    /// What the result lacks.
    pub notes: Vec<EmissionNoteDto>,
    /// Losses of the devices; empty with ideal switches.
    pub devices: Vec<EmissionDeviceDto>,
    /// Losses of the passive parts with data and of every common-mode choke.
    pub passives: Vec<PassiveLossDto>,
    /// Losses of `devices` and `passives` together in W.
    pub loss_w: f64,
    /// Input power in W: the power of the DC supply and the losses of passive parts that the calculated
    /// circuit does not contain. `None` without a DC supply that delivers power.
    pub input_w: Option<f64>,
    /// `loss_w` as a part of `input_w`, dimensionless. It is not 1 − efficiency: drawn resistors and
    /// diodes are not in it.
    pub loss_share: Option<f64>,
    /// Mean voltage of the DC supply in V; `None` for another supply.
    pub supply_v: Option<f64>,
    /// Mean power that the DC supply delivers in W.
    pub supply_p: Option<f64>,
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

/// Local minimum or maximum of a curve.
#[derive(Debug, Clone, Copy, PartialEq)]
pub struct ResonanceDto {
    /// Frequency in Hz.
    pub f: f64,
    /// Value in the unit of the curve.
    pub value: f64,
}

/// Frequency response of a filter (`jouleon_io::emc::FilterAnalysis`).
#[derive(Debug, Clone, PartialEq)]
pub struct FilterResponseDto {
    /// Names of the parts that were taken as the filter.
    pub parts: Vec<String>,
    /// Capacitors at the converter that act on the impedance only.
    pub link: Vec<String>,
    /// Frequencies of the insertion loss in Hz.
    pub f: Vec<f64>,
    /// Insertion loss of the common mode in dB; negative where the filter amplifies.
    pub common: Vec<f64>,
    /// Insertion loss of the differential mode in dB.
    pub differential: Vec<f64>,
    /// Local minima of the common mode in dB.
    pub common_minima: Vec<ResonanceDto>,
    /// Local minima of the differential mode in dB.
    pub differential_minima: Vec<ResonanceDto>,
    /// Frequencies of the output impedance in Hz.
    pub z_f: Vec<f64>,
    /// Magnitude of the output impedance in Ω.
    pub z: Vec<f64>,
    /// Local maxima of the output impedance in Ω.
    pub z_maxima: Vec<ResonanceDto>,
    /// Distance in dB between the input resistance of the converter and the output impedance;
    /// `None` without an operating point.
    pub stability_margin: Option<f64>,
    /// The margin in dB below which the filter can make the control oscillate.
    pub stability_reserve: f64,
    /// What to know about the permeability curves of its chokes.
    pub notes: Vec<EmissionNoteDto>,
}

/// Input of the filter assistant (`jouleon_io::emc::AssistantSettings`).
#[derive(Debug, Clone, PartialEq)]
pub struct FilterDesignDto {
    /// Distance to keep from the limits in dB.
    pub reserve: f64,
    /// LC stages, 1 or 2; `None`: as few as possible.
    pub stages: Option<u32>,
    /// `true`: `leakage_i`, `leakage_v`, `leakage_f` limit the capacitors to the reference; `false`:
    /// `c_y_max`.
    pub by_leakage: bool,
    /// Largest leakage current in A (RMS).
    pub leakage_i: f64,
    /// Mains voltage from line to earth in V (RMS).
    pub leakage_v: f64,
    /// Mains frequency in Hz.
    pub leakage_f: f64,
    /// Largest capacitance from one line to the reference in F, all stages together.
    pub c_y_max: f64,
    /// Capacitance between the lines of each stage in F.
    pub c_x: f64,
    /// Stray inductance of the choke as a part of its inductance, dimensionless.
    pub leakage_ratio: f64,
    /// Id of the core material of the choke.
    pub material: String,
    /// Assumed resistance of each winding of the choke in Ω.
    pub r_choke: f64,
    /// Assumed winding capacitance of the choke and the inductors in F.
    pub c_par: f64,
    /// Assumed quality factor of the inductors at their own resonance, dimensionless.
    pub q_self: f64,
    /// Assumed series resistance of the capacitors between the lines in Ω.
    pub esr_x: f64,
    /// Assumed series inductance of the capacitors between the lines in H.
    pub esl_x: f64,
    /// Assumed series resistance of the capacitors to the reference in Ω.
    pub esr_y: f64,
    /// Assumed series inductance of the capacitors to the reference in H.
    pub esl_y: f64,
    /// Add a damping branch if the filter could make the converter oscillate.
    pub damping: bool,
}

/// Result of [`emission_filter_design`] (`jouleon_io::emc::FilterProposal`).
#[derive(Debug, Clone, PartialEq)]
pub struct FilterProposalDto {
    /// The schematic with the filter.
    pub schematic: SchematicDto,
    /// The settings with the filter marked.
    pub settings: SchematicSimDto,
    /// The calculation without the filter.
    pub before: EmissionResultDto,
    /// The calculation with the filter and the same edges.
    pub after: EmissionResultDto,
    /// Frequency response of the filter.
    pub response: FilterResponseDto,
    /// True if the calculated levels keep the reserve.
    pub keeps_reserve: bool,
    /// Attenuation in dB that the common mode needs, over the frequency.
    pub needed_common: EmissionCurveDto,
    /// Attenuation in dB that the differential mode needs, over the frequency.
    pub needed_differential: EmissionCurveDto,
    /// Names of the new parts.
    pub parts: Vec<String>,
    /// Number of stages, count.
    pub stages: u32,
    /// Inductance of the choke in H; 0: none.
    pub l_cm: f64,
    /// Further inductance in each line in H; 0: none.
    pub l_line: f64,
    /// Capacitance between the lines of each stage in F; 0: none.
    pub c_x: f64,
    /// Capacitance from each line to the reference of each stage in F; 0: none.
    pub c_y: f64,
    /// Largest allowed capacitance from one line to the reference in F.
    pub c_y_max: f64,
    /// Part of `c_y_max` in F that the circuit without the filter already takes.
    pub c_y_drawn: f64,
    /// Parts with a capacitance to the reference that is not at a line and not counted.
    pub c_y_elsewhere: Vec<String>,
    /// Capacitance between the lines at the converter in F.
    pub c_converter: Option<f64>,
    /// Resistance of the damping branch in Ω; `None`: no branch.
    pub damping_r: Option<f64>,
    /// Capacitance of the damping branch in F.
    pub damping_c: Option<f64>,
}

/// Values of [`emission_trade_off`]: every gate resistance with every frequency.
#[derive(Debug, Clone, PartialEq)]
pub struct TradeOffSettingsDto {
    /// Turn-on gate resistances in Ω; empty: the present one.
    pub r_g_on: Vec<f64>,
    /// Switching frequencies in Hz of the fastest gate; empty: the present one.
    pub f_sw: Vec<f64>,
}

/// A point of [`emission_trade_off`] (`jouleon_io::emc::TradeOffPoint`).
#[derive(Debug, Clone, PartialEq)]
pub struct TradeOffPointDto {
    /// Turn-on gate resistance in Ω.
    pub r_g_on: f64,
    /// Turn-off gate resistance in Ω.
    pub r_g_off: f64,
    /// Switching frequency of the fastest gate in Hz.
    pub f_sw: f64,
    /// The line with the smallest margin; `None` if the calculation failed.
    pub worst: Option<EmissionMarginDto>,
    /// Name of its limit; empty if the calculation failed.
    pub limit: String,
    /// `true`: average limit, `false`: quasi-peak limit.
    pub average: bool,
    /// Loss of all devices in W; 0 if the calculation failed.
    pub p_devices: f64,
    /// Highest junction temperature in °C; 0 if the calculation failed.
    pub t_j_max: f64,
    /// Why the calculation failed.
    pub error: Option<String>,
    /// True if no other point is better in margin and loss.
    pub pareto: bool,
}

/// A schematic and its analysis settings.
#[derive(Debug, Clone, PartialEq)]
pub struct EmissionCircuitDto {
    /// The schematic.
    pub schematic: SchematicDto,
    /// The settings.
    pub settings: SchematicSimDto,
}

pub(crate) fn curve(l: &LimitLine) -> EmissionCurveDto {
    EmissionCurveDto {
        name: String::new(),
        f: l.points.iter().map(|p| p.f).collect(),
        level: l.points.iter().map(|p| p.level).collect(),
    }
}

pub(crate) fn line(c: EmissionCurveDto) -> LimitLine {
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
            r_th: e.r_th,
            l_stray: e.l_stray,
            drive: drive_to_dto(&e.drive),
            device: e.device.as_ref().map(detailed_device_dto),
            own_devices: e.devices.iter().map(|d| d.element.clone()).collect(),
            igbt: e.igbt.as_ref().map(igbt_dto),
            own_igbts: e.igbts.iter().map(|d| d.element.clone()).collect(),
        }),
        settle_periods: u32::try_from(s.settle_periods).unwrap_or(u32::MAX),
        filter: s.filter.as_ref().map(|f| EmcFilterDto {
            line_1: f.converter[0].clone(),
            line_2: f.converter[1].clone(),
            parts: f.parts.clone(),
        }),
    })
}

fn igbt_dto(d: &DetailedIgbt) -> EmcIgbtDto {
    EmcIgbtDto {
        id: d.id.clone(),
        description: d.description.clone(),
    }
}

/// The built-in IGBTs with values for real edges.
#[flutter_rust_bridge::frb(sync)]
pub fn emission_igbts_builtin() -> Vec<EmcIgbtDto> {
    builtin_detailed_igbts().iter().map(igbt_dto).collect()
}

/// The record of `d`: that of `old` if it is the same, else the built-in one.
fn igbt_from_dto(d: &EmcIgbtDto, old: Option<&DetailedIgbt>) -> Result<DetailedIgbt, String> {
    match old {
        Some(o) if igbt_dto(o) == *d => Ok(o.clone()),
        _ => find_detailed_igbt(&d.id).ok_or_else(|| format!("unknown IGBT \"{}\"", d.id)),
    }
}

/// `settings` as [`SchematicSimDto::emc_json`]. What the DTO does not hold (devices of single
/// MOSFETs and IGBTs, the values of an IGBT, the full source of a device or a limit, the impedances
/// at the filter, the radiated emission of [`crate::radiated`]) is taken from `base`, the text before the change. Errors: values out of range, an
/// unknown IGBT.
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
    let edges = match settings.edges {
        None => None,
        Some(e) => {
            let old = old_edges;
            Some(EmissionEdges {
                t_dead: e.t_dead,
                t_j: e.t_j,
                l_stray: e.l_stray,
                drive: drive_from_dto(e.drive),
                device: e.device.map(|d| match old.and_then(|o| o.device.as_ref()) {
                    Some(o) if detailed_device_dto(o) == d => o.clone(),
                    _ => detailed_device_from_dto(d),
                }),
                devices: old
                    .into_iter()
                    .flat_map(|o| &o.devices)
                    .filter(|d| e.own_devices.contains(&d.element))
                    .cloned()
                    .collect(),
                igbt: e
                    .igbt
                    .map(|d| igbt_from_dto(&d, old.and_then(|o| o.igbt.as_ref())))
                    .transpose()?,
                igbts: old
                    .into_iter()
                    .flat_map(|o| &o.igbts)
                    .filter(|d| e.own_igbts.contains(&d.element))
                    .cloned()
                    .collect(),
                r_th: e.r_th,
            })
        }
    };
    let filter = settings.filter.map(|f| {
        let mut new = base
            .as_ref()
            .and_then(|b| b.filter.clone())
            .unwrap_or_else(|| FilterSettings::new(Default::default()));
        new.converter = [f.line_1, f.line_2];
        new.parts = f.parts;
        new
    });
    let s = EmcSettings {
        limits: settings.limits,
        own_limits,
        edges,
        settle_periods: settings.settle_periods as usize,
        filter,
        radiated: base.and_then(|b| b.radiated),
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

/// `schematic` with an artificial network of `l` (H, per line) between the DC or sine voltage source
/// `source` and the rest (`jouleon_io::emc::insert_network`); `None`: the only DC source, without one
/// the only sine source.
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

pub(crate) fn note(n: &EmissionNote) -> EmissionNoteDto {
    let mut limit = None;
    let (parts, value) = match n {
        EmissionNote::NoWindingCapacitance { parts }
        | EmissionNote::NoInterwindingCapacitance { parts }
        | EmissionNote::ConstantPermeability { parts }
        | EmissionNote::NoSeriesInductance { parts }
        | EmissionNote::SeriesInductanceIgnored { parts }
        | EmissionNote::LinearizedParts { parts }
        | EmissionNote::PermeabilityRange { parts }
        | EmissionNote::SaturationUnknown { parts }
        | EmissionNote::IdealDiodes { parts } => (parts.clone(), None),
        EmissionNote::PermeabilityFit { part, error } => (vec![part.clone()], Some(*error)),
        EmissionNote::Saturation { part, b_max, b_sat }
        | EmissionNote::NearSaturation { part, b_max, b_sat } => {
            limit = Some(*b_sat);
            (vec![part.clone()], Some(*b_max))
        }
        EmissionNote::OtherNetwork { limit, l } => (vec![limit.clone()], Some(*l)),
        EmissionNote::NotSettled { change } | EmissionNote::TemperatureNotSettled { change } => {
            (vec![], Some(*change))
        }
        EmissionNote::IdealEdges
        | EmissionNote::NoCaseCapacitance
        | EmissionNote::NoLoopInductance
        | EmissionNote::ControllerIgnored => (vec![], None),
        // A new kind: the app shows its English text.
        _ => (vec![], None),
    };
    EmissionNoteDto {
        // The tag of the enum.
        kind: serde_json::to_value(n)
            .ok()
            .and_then(|v| v["kind"].as_str().map(String::from))
            .unwrap_or_default(),
        parts,
        value,
        limit,
        text: n.to_string(),
    }
}

fn margin(w: &Margin) -> EmissionMarginDto {
    EmissionMarginDto {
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
    }
}

fn result_dto(
    r: &EmissionAnalysis,
    controller: bool,
    compute_time_s: Option<f64>,
) -> EmissionResultDto {
    let mut notes: Vec<_> = r.notes.iter().map(note).collect();
    if controller {
        notes.push(note(&EmissionNote::ControllerIgnored));
    }
    let peak = r.receiver.as_ref();
    let peak = peak.map(|r| r.disturbance(DetectorKind::Peak));
    let d = peak.as_ref().unwrap_or(&r.disturbance);
    let reading = |kind| {
        let d = r.receiver.as_ref()?.disturbance(kind);
        let levels = |t| d.levels(t).to_vec();
        Some(EmissionReadingDto {
            line_1: levels(Trace::Line1),
            line_2: levels(Trace::Line2),
            common: levels(Trace::Common),
            differential: levels(Trace::Differential),
        })
    };
    let passives: Vec<_> = r.passives.iter().map(loss_dto).collect();
    EmissionResultDto {
        f_0: d.f_0,
        f: d.f.clone(),
        line_1: d.levels(Trace::Line1).to_vec(),
        line_2: d.levels(Trace::Line2).to_vec(),
        common: d.levels(Trace::Common).to_vec(),
        differential: d.levels(Trace::Differential).to_vec(),
        quasi_peak: reading(DetectorKind::QuasiPeak),
        average: reading(DetectorKind::Average),
        limits: r.limits.iter().map(limit_dto).collect(),
        margins: r
            .margins
            .iter()
            .map(|m| EmissionLimitResultDto {
                limit: m.limit.clone(),
                name: m.name.clone(),
                average: m.detector == Detector::Average,
                worst: m.worst.iter().map(margin).collect(),
            })
            .collect(),
        smallest_margin: r.smallest_margin(),
        notes,
        devices: r
            .devices
            .iter()
            .map(|d| EmissionDeviceDto {
                element: d.element.clone(),
                p_w: d.p,
                t_j: d.t_j,
            })
            .collect(),
        loss_w: r.total_loss(),
        input_w: r.input_power(),
        loss_share: r.loss_share(),
        passives,
        supply_v: r.supply.map(|s| s.v),
        supply_p: r.supply.map(|s| s.p),
        compute_time_s,
    }
}

/// A circuit for the EMC analysis.
pub(crate) struct Case {
    pub(crate) schematic: jouleon_io::schematic::Schematic,
    analysis: jouleon_io::CircuitAnalysis,
    pub(crate) emc: EmcSettings,
    t_ambient: f64,
}

impl Case {
    pub(crate) fn new(
        schematic: &SchematicDto,
        settings: &SchematicSimDto,
        t_ambient: f64,
    ) -> Result<Self, String> {
        let analysis = analysis_to_io(settings)?;
        Ok(Self {
            schematic: to_io(schematic)?,
            emc: analysis.emc.clone().unwrap_or_default(),
            analysis,
            t_ambient,
        })
    }

    fn context(&self) -> EmissionContext<'_> {
        EmissionContext {
            passives: &self.analysis.passives,
            t_ambient: self.t_ambient,
        }
    }

    pub(crate) fn controller(&self) -> bool {
        self.analysis.controller.as_ref().is_some_and(|c| c.enabled)
    }
}

/// Conducted emission of `schematic` with the EMC settings of `settings`
/// (`jouleon_io::emc::analyse_emission`) at the ambient temperature `t_ambient` in °C, with cancel
/// and progress through `control`. Async on the Dart side. Errors: no artificial network, a circuit
/// without a period, values out of range, the solver's errors.
pub fn emission_analyse(
    schematic: SchematicDto,
    settings: SchematicSimDto,
    t_ambient: f64,
    control: &RunControl,
) -> Result<EmissionResultDto, String> {
    let case = Case::new(&schematic, &settings, t_ambient)?;
    let clock = crate::run::RunClock::start();
    let r = analyse_emission(&case.schematic, &case.emc, &case.context(), &mut |p| {
        control.state.observe(p)
    })
    .map_err(|e| e.to_string())?;
    Ok(result_dto(&r, case.controller(), clock.elapsed_s()))
}

fn response_dto(r: &FilterAnalysis) -> FilterResponseDto {
    let list = |x: &[Resonance]| -> Vec<ResonanceDto> {
        x.iter()
            .map(|p| ResonanceDto {
                f: p.f,
                value: p.value,
            })
            .collect()
    };
    FilterResponseDto {
        parts: r.parts.clone(),
        link: r.link.clone(),
        f: r.loss.f.clone(),
        common: r.loss.cm.clone(),
        differential: r.loss.dm.clone(),
        common_minima: list(&r.loss.cm_minima),
        differential_minima: list(&r.loss.dm_minima),
        z_f: r.impedance.f.clone(),
        z: r.impedance.z.iter().map(|z| z.abs()).collect(),
        z_maxima: list(&r.impedance.maxima),
        stability_margin: r.stability_margin,
        notes: r.notes.iter().map(note).collect(),
        stability_reserve: STABILITY_RESERVE,
    }
}

/// Names of the nets of `schematic` that a part is connected to, for the choice of
/// [`EmcFilterDto`]; `0` is the ground. Nodes inside a part, such as the measuring point of the
/// artificial network, are not among them. Empty for a schematic with errors.
#[flutter_rust_bridge::frb(sync)]
pub fn emission_nets(schematic: SchematicDto) -> Vec<String> {
    let Some(n) = to_io(&schematic).ok().and_then(|s| s.to_circuit().ok()) else {
        return Vec::new();
    };
    let at_pins: std::collections::BTreeSet<usize> =
        (n.symbol_nodes.iter().flatten().flatten().map(|n| n.0)).collect();
    let nodes = &n.circuit.nodes;
    let name = |k: usize| k.checked_sub(1).map_or("0", |k| nodes[k].as_str());
    at_pins.into_iter().map(|k| name(k).to_owned()).collect()
}

/// Frequency response of the filter that the EMC settings of `settings` mark
/// (`jouleon_io::emc::analyse_filter`). `supply_v` in V and `supply_p` in W: operating point of the
/// converter for the stability margin ([`EmissionResultDto`]); `None`: no margin. Async on the Dart
/// side. Errors: no artificial network, no filter, unknown names.
pub fn emission_filter_response(
    schematic: SchematicDto,
    settings: SchematicSimDto,
    supply_v: Option<f64>,
    supply_p: Option<f64>,
) -> Result<FilterResponseDto, String> {
    let case = Case::new(&schematic, &settings, 25.0)?;
    let f = case.emc.filter.as_ref();
    let f = f.ok_or("emc.filter.converter: needs the names of two nets")?;
    let at = supply_v.zip(supply_p).map(|(v, p)| SupplyPower { v, p });
    analyse_filter(&case.schematic, f, at)
        .map(|r| response_dto(&r))
        .map_err(|e| e.to_string())
}

/// `response` as a table (CSV, comma separated, `.` as decimal point): frequency, insertion loss of
/// both modes, output impedance.
#[flutter_rust_bridge::frb(sync)]
pub fn emission_filter_csv(response: FilterResponseDto) -> String {
    let r = &response;
    let mut out = String::from("quantity,f_Hz,common_mode_dB,differential_mode_dB,z_ohm\n");
    for ((f, cm), dm) in r.f.iter().zip(&r.common).zip(&r.differential) {
        out.push_str(&format!("insertion_loss,{f},{cm},{dm},\n"));
    }
    for (f, z) in r.z_f.iter().zip(&r.z) {
        out.push_str(&format!("output_impedance,{f},,,{z}\n"));
    }
    out
}

/// Starting values of the filter assistant: the defaults of `jouleon_io::emc::AssistantSettings` and
/// 3.5 mA at 230 V and 50 Hz. The allowed leakage current is a safety requirement: the app asks the
/// user to check it.
#[flutter_rust_bridge::frb(sync)]
pub fn emission_filter_design_new() -> FilterDesignDto {
    let (i, v, f) = (3.5e-3, 230.0, 50.0);
    let s = AssistantSettings::new(YLimit::Leakage { i, v, f });
    FilterDesignDto {
        reserve: s.reserve,
        stages: s.stages,
        by_leakage: true,
        leakage_i: i,
        leakage_v: v,
        leakage_f: f,
        c_y_max: 100e-9,
        c_x: s.c_x,
        leakage_ratio: s.leakage_ratio,
        material: s.material,
        r_choke: s.r_choke,
        c_par: s.c_par,
        q_self: s.q_self,
        esr_x: s.esr_x,
        esl_x: s.esl_x,
        esr_y: s.esr_y,
        esl_y: s.esl_y,
        damping: s.damping,
    }
}

/// Designs a filter for `schematic`, draws it and calculates the levels again
/// (`jouleon_io::emc::propose_filter`), with cancel and progress through `control`, which starts
/// again for every calculation. Nothing is changed: the result holds the new schematic and settings.
/// Async on the Dart side. Errors: those of [`emission_analyse`], no limit, no filter needed.
pub fn emission_filter_design(
    schematic: SchematicDto,
    settings: SchematicSimDto,
    design: FilterDesignDto,
    t_ambient: f64,
    control: &RunControl,
) -> Result<FilterProposalDto, String> {
    let case = Case::new(&schematic, &settings, t_ambient)?;
    let d = design;
    let x = AssistantSettings {
        reserve: d.reserve,
        stages: d.stages,
        y_limit: if d.by_leakage {
            YLimit::Leakage {
                i: d.leakage_i,
                v: d.leakage_v,
                f: d.leakage_f,
            }
        } else {
            YLimit::Capacitance(d.c_y_max)
        },
        c_x: d.c_x,
        leakage_ratio: d.leakage_ratio,
        material: d.material,
        r_choke: d.r_choke,
        c_par: d.c_par,
        q_self: d.q_self,
        esr_x: d.esr_x,
        esl_x: d.esl_x,
        esr_y: d.esr_y,
        esl_y: d.esl_y,
        damping: d.damping,
    };
    let p = propose_filter(
        &case.schematic,
        &case.emc,
        &case.context(),
        &x,
        &mut |progress| control.state.observe(progress),
    )
    .map_err(|e| e.to_string())?;
    let mut analysis = case.analysis.clone();
    analysis.emc = Some(EmcSettings {
        filter: Some(p.filter.clone()),
        ..case.emc.clone()
    });
    let needed = |x: &[jouleon_core::emc::AttenuationPoint]| EmissionCurveDto {
        name: String::new(),
        f: x.iter().map(|p| p.f).collect(),
        level: x.iter().map(|p| p.a).collect(),
    };
    Ok(FilterProposalDto {
        schematic: from_io(&p.schematic),
        settings: analysis_from_io(&analysis),
        before: result_dto(&p.before, case.controller(), None),
        after: result_dto(&p.after, case.controller(), None),
        response: response_dto(&p.response),
        keeps_reserve: p.keeps(x.reserve),
        needed_common: needed(&p.needed.common_mode),
        needed_differential: needed(&p.needed.differential_mode),
        parts: p.parts.clone(),
        stages: p.values.stages,
        l_cm: p.values.l_cm,
        l_line: p.values.l_dm_line,
        c_x: p.values.c_x,
        c_y: p.values.c_y,
        c_y_max: p.c_y_max,
        c_y_drawn: p.c_y_drawn,
        c_y_elsewhere: p.c_y_elsewhere.clone(),
        c_converter: p.c_converter,
        damping_r: p.damping.as_ref().map(|d| d.r_d),
        damping_c: p.damping.as_ref().map(|d| d.c_d),
    })
}

/// Levels and losses of `schematic` for all values of `values` (`jouleon_io::emc::trade_off`), with
/// cancel and the number of finished points through `control`. Async on the Dart side. Errors: no
/// real edges, no limit, too many or invalid values; a point that fails keeps its error.
pub fn emission_trade_off(
    schematic: SchematicDto,
    settings: SchematicSimDto,
    values: TradeOffSettingsDto,
    t_ambient: f64,
    control: &FieldControl,
) -> Result<Vec<TradeOffPointDto>, String> {
    let case = Case::new(&schematic, &settings, t_ambient)?;
    let x = TradeOffSettings {
        r_g_on: values.r_g_on,
        f_sw: values.f_sw,
    };
    let go = |stop: bool| {
        if stop {
            Control::Stop
        } else {
            Control::Continue
        }
    };
    let points = trade_off(
        &case.schematic,
        &case.emc,
        &case.context(),
        &x,
        &mut |_| go(control.state.is_cancelled()),
        &mut |done, total| control.state.observe_count(done, total),
    )
    .map_err(|e| e.to_string())?;
    Ok(points.iter().map(point_dto).collect())
}

fn point_dto(p: &TradeOffPoint) -> TradeOffPointDto {
    let r = p.result.as_ref();
    TradeOffPointDto {
        r_g_on: p.r_g_on,
        r_g_off: p.r_g_off,
        f_sw: p.f_sw,
        worst: r.map(|r| margin(&r.worst)),
        limit: r.map_or_else(String::new, |r| r.limit.clone()),
        average: r.is_some_and(|r| r.detector == Detector::Average),
        p_devices: r.map_or(0.0, |r| r.p_devices),
        t_j_max: r.map_or(0.0, |r| r.t_j_max),
        error: p.error.clone(),
        pareto: p.pareto,
    }
}

/// `schematic` and `settings` with the gate resistances and the switching frequency of `point`
/// (`jouleon_io::emc::apply_trade_off_to_circuit`). Errors: no real edges, no gate.
#[flutter_rust_bridge::frb(sync)]
pub fn emission_apply_trade_off(
    schematic: SchematicDto,
    settings: SchematicSimDto,
    point: TradeOffPointDto,
) -> Result<EmissionCircuitDto, String> {
    let mut case = Case::new(&schematic, &settings, 25.0)?;
    let point = TradeOffPoint {
        r_g_on: point.r_g_on,
        r_g_off: point.r_g_off,
        f_sw: point.f_sw,
        result: None,
        error: None,
        pareto: point.pareto,
    };
    apply_trade_off_to_circuit(&mut case.schematic, &mut case.analysis, &case.emc, &point)
        .map_err(|e| e.to_string())?;
    Ok(EmissionCircuitDto {
        schematic: from_io(&case.schematic),
        settings: analysis_from_io(&case.analysis),
    })
}

#[cfg(test)]
mod tests {
    use super::*;
    use crate::schematic::SchematicSymbolKind;
    use jouleon_io::{ProjectDocument, Study};

    const HALF_BRIDGE: &str =
        include_str!("../tests/shared/jouleon-io/data/v16_emc_half_bridge.jouleon");

    fn example() -> (SchematicDto, SchematicSimDto) {
        project(HALF_BRIDGE)
    }

    fn project(json: &str) -> (SchematicDto, SchematicSimDto) {
        match ProjectDocument::from_json(json).unwrap().project.study {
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
        let r = emission_analyse(s.clone(), sim.clone(), 25.0, &control).unwrap();
        let k = r.f.iter().position(|f| (f - 1.1e6).abs() < 1.0).unwrap();
        assert!((r.line_2[k] - 107.76).abs() < 0.2, "{}", r.line_2[k]);
        assert!((r.common[k] - 106.69).abs() < 0.2, "{}", r.common[k]);
        assert_eq!(r.margins.len(), 2);
        assert!(!r.margins[0].average && r.margins[1].average);
        assert!(r.margins[0].worst[0].margin < 0.0);
        let kinds: Vec<_> = r.notes.iter().map(|n| n.kind.as_str()).collect();
        assert!(kinds.contains(&"no_series_inductance") && kinds.contains(&"other_network"));
        control.cancel();
        assert!(emission_analyse(s, sim, 25.0, &control).is_err());
    }

    /// Below 20 kHz the detectors of the receiver read different levels (`tests/receiver.rs` of
    /// `jouleon-io`); each limit is compared with the reading of its own detector.
    #[test]
    fn a_low_frequency_has_a_reading_per_detector() {
        let (s, sim) = example();
        let r = emission_analyse(s, sim, 25.0, &RunControl::new()).unwrap();
        assert!(r.quasi_peak.is_none() && r.average.is_none());

        let slow = HALF_BRIDGE.replace("\"f_sw\": 100000.0", "\"f_sw\": 19000.0");
        let (s, sim) = project(&slow);
        let mut emc = emc_settings_from_json(sim.emc_json.clone()).unwrap();
        emc.edges = None;
        let sim = SchematicSimDto {
            emc_json: Some(emc_settings_to_json(emc, sim.emc_json).unwrap()),
            ..sim
        };
        let r = emission_analyse(s, sim, 25.0, &RunControl::new()).unwrap();
        let (quasi, average) = (r.quasi_peak.unwrap(), r.average.unwrap());
        assert_eq!(quasi.line_1.len(), r.f.len());
        for k in 0..r.f.len() {
            assert!(quasi.line_1[k] <= r.line_1[k] + 1e-9);
            assert!(average.line_1[k] <= quasi.line_1[k] + 1e-9);
        }
        for m in &r.margins {
            let read = if m.average { &average } else { &quasi };
            let w = &m.worst[0];
            let k = r.f.iter().position(|f| *f == w.f).unwrap();
            let level = read.line_1[k].max(read.line_2[k]);
            assert!((level - w.level).abs() < 1e-9, "{level} {w:?}");
        }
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

    const FILTER: &str =
        include_str!("../tests/shared/examples/projects/emc-half-bridge-filter.jouleon");

    fn with_filter() -> (SchematicDto, SchematicSimDto) {
        match ProjectDocument::from_json(FILTER).unwrap().project.study {
            Study::Circuit {
                schematic,
                analysis,
                ..
            } => {
                // Lossless with chokes, permeability curves, filter and passive parts.
                let dto = from_io(&schematic);
                assert_eq!(to_io(&dto).unwrap(), schematic);
                let sim = analysis_from_io(&analysis);
                assert_eq!(analysis_to_io(&sim).unwrap(), analysis);
                (dto, sim)
            }
            _ => unreachable!(),
        }
    }

    #[test]
    fn the_filter_response_is_that_of_jouleon_io() {
        let (s, sim) = with_filter();
        let r = emission_filter_response(s.clone(), sim.clone(), Some(400.0), Some(4e3)).unwrap();
        let io = jouleon_io::emc::analyse_filter(
            &to_io(&s).unwrap(),
            &analysis_to_io(&sim).unwrap().emc.unwrap().filter.unwrap(),
            Some(jouleon_io::emc::SupplyPower { v: 400.0, p: 4e3 }),
        )
        .unwrap();
        assert_eq!(r.parts, io.parts);
        assert_eq!(r.f.len(), r.common.len());
        assert!(r.stability_margin.is_some());
        // Two stages: far above the resonances the filter attenuates by many decades.
        let k = r.f.iter().position(|f| *f >= 1e6).unwrap();
        assert!(r.common[k] > 40.0 && r.differential[k] > 40.0);
        let csv = emission_filter_csv(r.clone());
        assert!(csv.lines().count() > r.f.len());
        // Without an operating point there is no margin, without a filter no response.
        let r = emission_filter_response(s.clone(), sim.clone(), None, None).unwrap();
        assert!(r.stability_margin.is_none());
        let nets = emission_nets(s.clone());
        let mut e = emc_settings_from_json(sim.emc_json.clone()).unwrap();
        let f = e.filter.take().unwrap();
        assert!(nets.contains(&f.line_1) && nets.contains(&f.line_2));
        assert!(nets.contains(&"0".to_string()));
        assert!(!nets.iter().any(|n| n.starts_with("LISN1.")), "{nets:?}");
        let mut none = sim.clone();
        none.emc_json = Some(emc_settings_to_json(e, sim.emc_json).unwrap());
        assert!(emission_filter_response(s, none, None, None).is_err());
    }

    /// Editing the edges keeps what their DTO does not show: the record of an IGBT.
    #[test]
    fn an_igbt_keeps_its_record() {
        let igbt = emission_igbts_builtin().remove(0);
        let (_, sim) = example();
        let mut s = emc_settings_from_json(sim.emc_json.clone()).unwrap();
        let e = s.edges.as_mut().unwrap();
        e.igbt = Some(igbt);
        e.r_th = Some(1.5);
        let json = emc_settings_to_json(s.clone(), sim.emc_json).unwrap();
        assert_eq!(emc_settings_from_json(Some(json.clone())).unwrap(), s);
        // A record that this computer does not know stays as it is.
        let mut v: serde_json::Value = serde_json::from_str(&json).unwrap();
        v["edges"]["igbt"]["id"] = "example-from-elsewhere".into();
        let mut s = emc_settings_from_json(Some(v.to_string())).unwrap();
        s.settle_periods += 1;
        let after = emc_settings_to_json(s, Some(v.to_string())).unwrap();
        let after: serde_json::Value = serde_json::from_str(&after).unwrap();
        assert_eq!(after["edges"]["igbt"], v["edges"]["igbt"]);
    }

    #[test]
    fn a_trade_off_point_goes_into_the_circuit() {
        let (s, sim) = example();
        let base = |f_sw| TradeOffPointDto {
            r_g_on: 22.0,
            r_g_off: 11.0,
            f_sw,
            worst: None,
            limit: String::new(),
            average: false,
            p_devices: 0.0,
            t_j_max: 0.0,
            error: None,
            pareto: false,
        };
        let same = emission_apply_trade_off(s.clone(), sim.clone(), base(100e3)).unwrap();
        assert_eq!(same.schematic, s);
        assert_eq!(same.settings.t_stop, sim.t_stop);
        let d = emc_settings_from_json(same.settings.emc_json)
            .unwrap()
            .edges
            .unwrap()
            .drive;
        assert_eq!((d.r_g_on, d.r_g_off), (22.0, 11.0));
        // Twice the frequency: the time axis of the simulation follows.
        let fast = emission_apply_trade_off(s.clone(), sim.clone(), base(200e3)).unwrap();
        assert!((fast.settings.t_stop / sim.t_stop - 0.5).abs() < 1e-12);
        assert_ne!(fast.schematic, s);
    }
}
