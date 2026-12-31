//! Schematic editor API (V20-APP-01): the `*.jsch.json` schematic of
//! `jouleon_io::schematic` as plain DTOs for the Flutter editor, the pin table, validation
//! with the symbol index, SPICE import/export and the transient / periodic-steady-state runs
//! of the drawn circuit.
//!
//! This module is a second `rust_input` of `flutter_rust_bridge` (see
//! `app/flutter_rust_bridge.yaml`), so the generated Dart code lives in
//! `app/lib/src/rust/schematic.dart`.
//!
//! Thin layer: net extraction, pin geometry and the solvers are `jouleon-io` and
//! `jouleon-core`; this module maps data, picks UI defaults for new symbols and calls them.
//! Symbol parameters cross the bridge as a flat key → value list ([`SchematicParamDto`]) so
//! that Dart needs no tagged enums; [`schematic_param_defs`] lists the keys of each kind with
//! their SI unit.

use std::collections::HashMap;

use jouleon_core::circuit::{
    Circuit, NodeId, OpAmpModel, Pwm, SineModulation, TransformerCore, Waveform,
};
use jouleon_core::emc::{ArtificialNetwork, PermeabilityPoint};
use jouleon_core::losses::SteinmetzParams;
use jouleon_io::schematic::{
    parasitic_parameter, parasitic_parameter_unit, parasitic_parameters, pin_offsets,
    set_parasitic_parameter, transform, transformer_pin_offsets, AntiparallelDiode, ChokeCore,
    ChokeData, Diagnostic, Firing, GridPoint, HeatEntry, Rotation, Schematic, SchematicError,
    Severity, Symbol, SymbolData, SymbolKind, SymbolWinding, Wire,
};
use jouleon_io::{
    heating_end_time, simulate_schematic_at, CircuitAnalysis, CircuitAnalysisMode,
    CircuitController, ControllerTemplate, JunctionOverTime, JunctionStart,
};

use crate::api::{PeriodicWaveforms, RunControl, SignalInfo, SignalKind};
use crate::nonlinear;
use crate::passive_loss::PassiveLossDto;

// ---------------------------------------------------------------------------------------------
// DTOs
// ---------------------------------------------------------------------------------------------

/// Kind of a schematic symbol (mirrors `jouleon_io::schematic::SymbolKind`).
#[derive(Debug, Clone, Copy, PartialEq, Eq, Hash)]
pub enum SchematicSymbolKind {
    /// Resistor, pins `a`, `b`.
    Resistor,
    /// Capacitor, pins `a`, `b`.
    Capacitor,
    /// Inductor, pins `a`, `b`.
    Inductor,
    /// Independent voltage source, pins `plus`, `minus`.
    VoltageSource,
    /// Independent current source (current flows a → b through the source), pins `a`, `b`.
    CurrentSource,
    /// Controlled switch with a PWM gate, pins `a`, `b`.
    Switch,
    /// Diode, pins `anode`, `cathode`.
    Diode,
    /// MOSFET (switch plus optional body diode), pins `drain`, `source`.
    Mosfet,
    /// IGBT (plus optional antiparallel diode), pins `collector`, `emitter`.
    Igbt,
    /// Thyristor with firing control, pins `anode`, `cathode`.
    Thyristor,
    /// Transformer with two windings (`jouleon_io::schematic::SymbolData::Transformer`), pins
    /// `a1`, `b1`, `a2`, `b2`; the `a` pin of each winding is its dotted end.
    Transformer,
    /// Transformer with three windings (centre-tapped secondary: wire `b2` to `a3`), pins
    /// `a1`, `b1`, `a2`, `b2`, `a3`, `b3`; the `a` pin of each winding is its dotted end.
    Transformer3,
    /// Transformer with four windings (centre-tapped primary and secondary: wire `b1` to `a2`
    /// and `b3` to `a4`), pins `a1`, `b1`, `a2`, `b2`, `a3`, `b3`, `a4`, `b4`; the `a` pin of
    /// each winding is its dotted end.
    Transformer4,
    /// Voltage-controlled voltage source, pins `plus`, `minus`, `ctrl_plus`, `ctrl_minus`.
    Vcvs,
    /// Voltage-controlled current source (current flows a → b through the source), pins `a`,
    /// `b`, `ctrl_plus`, `ctrl_minus`.
    Vccs,
    /// Operational amplifier, pins `out`, `ref`, `in_plus`, `in_minus`: ideal, or with the
    /// flag `single_pole` finite open-loop gain, one pole and an output resistance.
    OpAmp,
    /// Artificial network (LISN) in both supply lines, pins `supply_1`, `supply_2`, `out_1`,
    /// `out_2`, `pe`.
    Lisn,
    /// Common-mode choke in both lines, pins `a1`, `b1`, `a2`, `b2`; the `a` pin of each winding
    /// is its dotted end.
    CmChoke,
    /// Ground (node 0), one pin.
    Ground,
    /// Net label, one pin.
    NetLabel,
    /// Voltage probe, one pin; on a thermal net it shows the temperature.
    Probe,
    /// Thermal resistance between two thermal nets, pins `a`, `b`.
    ThermalResistor,
    /// Heat capacity of a thermal net, one pin.
    ThermalCapacitor,
    /// Constant heat flow into a thermal net, one pin.
    HeatSource,
    /// Given temperature of a thermal net, one pin.
    FixedTemperature,
    /// Ambient temperature of the project, one pin.
    ThermalAmbient,
    /// The thermal net that the losses of a semiconductor heat, one pin.
    DeviceHeat,
}

/// Time function of a source symbol (mirrors the variants of `jouleon_core::circuit::Waveform`).
#[derive(Debug, Clone, Copy, PartialEq, Eq)]
pub enum SourceWaveformKind {
    /// Constant `value`.
    Dc,
    /// `v0` before `t0`, `v1` from `t0` on.
    Step,
    /// Rectangular pulse train `v_low` / `v_high`, `delay`, `width`, `period`.
    Pulse,
    /// `offset + amplitude·sin(2π·f·t + phase)`.
    Sine,
    /// Piecewise linear through [`SchematicSymbolDto::pwl_t`] / [`SchematicSymbolDto::pwl_v`].
    Pwl,
}

/// A point on the schematic grid in grid units (x to the right, y downwards).
#[derive(Debug, Clone, Copy, PartialEq, Eq, Hash)]
pub struct GridPointDto {
    /// x in grid units.
    pub x: i32,
    /// y in grid units (positive is downwards).
    pub y: i32,
}

/// One numeric parameter of a symbol: `key` from [`schematic_param_defs`], value in the SI
/// unit given there. A flag is 1 (set) or 0 (not set).
#[derive(Debug, Clone, PartialEq)]
pub struct SchematicParamDto {
    /// Parameter key, e.g. `r`, `f_sw`, `body_diode`.
    pub key: String,
    /// Value in the SI unit of the key ([`SchematicParamDef::unit`]).
    pub value: f64,
}

/// A point of a permeability curve (mirrors `jouleon_core::emc::PermeabilityPoint`).
#[derive(Debug, Clone, Copy, PartialEq)]
pub struct PermeabilityDto {
    /// Frequency in Hz.
    pub f: f64,
    /// Real part µ' of the relative permeability, dimensionless.
    pub mu_re: f64,
    /// Imaginary part µ'' of the relative permeability, dimensionless.
    pub mu_im: f64,
}

impl PermeabilityDto {
    fn to_core(self) -> PermeabilityPoint {
        PermeabilityPoint {
            f: self.f,
            mu_re: self.mu_re,
            mu_im: self.mu_im,
        }
    }

    fn from_core(p: &PermeabilityPoint) -> Self {
        Self {
            f: p.f,
            mu_re: p.mu_re,
            mu_im: p.mu_im,
        }
    }
}

/// Core material of a common-mode choke (`jouleon_library::ChokeMaterial`).
#[derive(Debug, Clone, PartialEq)]
pub struct ChokeMaterialDto {
    /// Unique id.
    pub id: String,
    /// Description in English.
    pub description: String,
    /// Permeability over the frequency.
    pub permeability: Vec<PermeabilityDto>,
    /// Saturation flux density in T at the highest temperature of its table.
    pub b_sat: f64,
}

/// A placed symbol (mirrors `jouleon_io::schematic::Symbol`).
#[derive(Debug, Clone, PartialEq)]
pub struct SchematicSymbolDto {
    /// Element or probe name; free (may be empty) for ground and net labels.
    pub name: String,
    /// Kind.
    pub kind: SchematicSymbolKind,
    /// Position (origin of the pin offsets), grid units.
    pub x: i32,
    /// Position, grid units (positive is downwards).
    pub y: i32,
    /// Clockwise rotation in degrees: 0, 90, 180 or 270.
    pub rotation: u16,
    /// Mirrored about the vertical axis through the position (before the rotation).
    pub mirror: bool,
    /// Numeric parameters (keys of [`schematic_param_defs`] for `kind` and `waveform`).
    pub params: Vec<SchematicParamDto>,
    /// Net name of a net label; empty for other kinds.
    pub net: String,
    /// Time function of a voltage or current source; `None` for other kinds.
    pub waveform: Option<SourceWaveformKind>,
    /// Times of a piecewise-linear source in s (strictly increasing); empty otherwise.
    pub pwl_t: Vec<f64>,
    /// Values of a piecewise-linear source in V or A, one per `pwl_t`; empty otherwise.
    pub pwl_v: Vec<f64>,
    /// Permeability of the core of a common-mode choke over the frequency; empty for a constant one
    /// and for other kinds.
    pub permeability: Vec<PermeabilityDto>,
    /// Library part of a diode, MOSFET or IGBT symbol in a project: the id of a placement in
    /// the project's parts ([`crate::api::PartDto::id`], project format v10); the empty
    /// string for none (the ideal element as given).
    pub part: String,
    /// Characteristic of an inductor that saturates or of a capacitor that depends on the voltage: the
    /// JSON object `params.saturation` or `params.bias` of the project file ([`crate::nonlinear`]);
    /// `None` for a constant value and for other kinds.
    pub characteristic: Option<String>,
    /// `DeviceHeat`: name of the diode, MOSFET, IGBT or thyristor symbol, or `<name>.diode`. `Thyristor`:
    /// name of the thyristor whose line frequency, firing angle and pulse width it takes, `None` for its
    /// own. `None` for other kinds.
    pub device: Option<String>,
}

/// An orthogonal wire through `points` (grid units).
#[derive(Debug, Clone, PartialEq)]
pub struct SchematicWireDto {
    /// Vertices in grid units; every segment horizontal or vertical.
    pub points: Vec<GridPointDto>,
}

/// A schematic (mirrors `jouleon_io::schematic::Schematic`).
#[derive(Debug, Clone, PartialEq)]
pub struct SchematicDto {
    /// Title (free text).
    pub title: String,
    /// Symbols; element symbols become circuit elements in this order.
    pub symbols: Vec<SchematicSymbolDto>,
    /// Wires.
    pub wires: Vec<SchematicWireDto>,
    /// Junction dots (connect everything on the point, also crossing wires).
    pub junctions: Vec<GridPointDto>,
}

/// A pin of the pin table (`jouleon_io::schematic::pin_offsets`).
#[derive(Debug, Clone, PartialEq)]
pub struct SchematicPinDto {
    /// Pin name, e.g. `drain`.
    pub name: String,
    /// Offset from the symbol position at rotation 0 without mirror, grid units.
    pub x: i32,
    /// Offset in y, grid units (positive is downwards).
    pub y: i32,
}

/// One editable parameter of a symbol kind.
#[derive(Debug, Clone, PartialEq)]
pub struct SchematicParamDef {
    /// Key in [`SchematicSymbolDto::params`].
    pub key: String,
    /// SI unit of the value (`Ω`, `F`, `H`, `V`, `A`, `s`, `Hz`, `rad`, or empty for a
    /// dimensionless value or a flag).
    pub unit: String,
    /// `true` for an on/off flag (value 1 or 0).
    pub flag: bool,
    /// Key of the flag that switches this parameter on (e.g. `body_diode`); `None` if the
    /// parameter is always used.
    pub enabled_by: Option<String>,
}

/// How serious a [`SchematicDiagnosticDto`] is.
#[derive(Debug, Clone, Copy, PartialEq, Eq)]
pub enum SchematicSeverity {
    /// The circuit cannot be built.
    Error,
    /// Suspicious, but the circuit is built.
    Warning,
}

/// One problem of a schematic (mirrors `jouleon_io::schematic::Diagnostic`).
#[derive(Debug, Clone, PartialEq)]
pub struct SchematicDiagnosticDto {
    /// Error or warning.
    pub severity: SchematicSeverity,
    /// Index of the symbol in [`SchematicDto::symbols`], if the problem is at a symbol.
    pub symbol: Option<u32>,
    /// Index of the wire in [`SchematicDto::wires`], if the problem is at a wire.
    pub wire: Option<u32>,
    /// Grid point to mark, if any.
    pub at: Option<GridPointDto>,
    /// English message from `jouleon-io`; starts with the symbol name when there is one.
    pub message: String,
}

/// Net of every wire, pin and junction of a schematic ([`schematic_nets`]); mirrors
/// `jouleon_io::schematic::SchematicNets`. Two items are on one net exactly when their
/// indices are equal (net labels of one name and ground symbols join nets). Indices are
/// 0 … `count` − 1; they are not circuit node numbers.
#[derive(Debug, Clone, PartialEq)]
pub struct SchematicNetsDto {
    /// Number of nets.
    pub count: u32,
    /// Per wire of [`SchematicDto::wires`]: its net.
    pub wires: Vec<u32>,
    /// Per symbol of [`SchematicDto::symbols`]: the net of each pin (pin table order).
    pub symbol_pins: Vec<SchematicPinNetsDto>,
    /// Per junction of [`SchematicDto::junctions`]: its net, −1 for a dot on no wire or pin.
    pub junctions: Vec<i32>,
}

/// Nets of the pins of one symbol (part of [`SchematicNetsDto`]).
#[derive(Debug, Clone, PartialEq)]
pub struct SchematicPinNetsDto {
    /// Net per pin, in the order of [`schematic_symbol_pins`].
    pub pins: Vec<u32>,
}

/// Analysis of [`schematic_simulate`].
#[derive(Debug, Clone, Copy, PartialEq, Eq)]
pub enum SchematicAnalysis {
    /// Adaptive switching transient from t = 0 to `t_stop`
    /// (`Circuit::switching_transient_observed`).
    Transient,
    /// Periodic steady state by Newton shooting (`periodic_steady_state_observed`).
    PeriodicShooting,
    /// Periodic steady state by integrating period after period.
    PeriodicBruteForce,
}

/// Settings of [`schematic_simulate`].
#[derive(Debug, Clone, PartialEq)]
pub struct SchematicSimDto {
    /// Which analysis.
    pub analysis: SchematicAnalysis,
    /// Transient: end time in s (finite, > 0).
    pub t_stop: f64,
    /// Largest time step in s (finite, > 0).
    pub h_max: f64,
    /// Period T in s (finite, > 0): required for the periodic analyses; for the transient the
    /// averaging window of the element powers is the last period (`None`: the whole run).
    pub period: Option<f64>,
    /// Transient: start from the DC operating point at t = 0 (`Circuit::switching_dc_state`)
    /// instead of the elements' initial values v0 / i0.
    pub dc_start: bool,
    /// Transient: digital controller that sets duty cycles, the JSON object
    /// `study.analysis.controller` of the project file (`jouleon_io::CircuitController`);
    /// `None`: open loop.
    pub controller_json: Option<String>,
    /// Settings of the EMC analysis as JSON (`crate::emc::emc_settings_from_json`); `None`: the
    /// defaults. The other analyses do not use them.
    pub emc_json: Option<String>,
    /// Data for the losses of passive parts, the JSON array `study.analysis.passives` of the project
    /// file (`crate::passive_loss`); `None`: none.
    pub passives_json: Option<String>,
    /// Transient of a project with library parts: junction temperatures over time; `None`: the steady
    /// state of the mean losses.
    pub junction_over_time: Option<JunctionOverTimeDto>,
    /// Settings of the frequency response, the JSON object `study.analysis.frequency_response` of the
    /// project file ([`crate::frequency`]); `None`: none. The other analyses do not use them.
    pub frequency_json: Option<String>,
}

/// Temperatures at the start of a run with [`JunctionOverTimeDto`].
#[derive(Debug, Clone, Copy, PartialEq, Eq)]
pub enum JunctionStartKind {
    /// Everything at the ambient temperature.
    Ambient,
    /// The steady state of the mean losses.
    SteadyState,
    /// Everything at [`JunctionOverTimeDto::t_start`].
    Temperature,
}

/// Junction temperatures over time (mirrors `jouleon_io::JunctionOverTime`).
#[derive(Debug, Clone, Copy, PartialEq)]
pub struct JunctionOverTimeDto {
    /// Temperatures at the start.
    pub start: JunctionStartKind,
    /// Start temperature in °C for `Temperature`; `None` for the other kinds.
    pub t_start: Option<f64>,
    /// Time in s (> 0) after which the on-state values follow the temperature again; `None`: one
    /// period of the highest switching frequency.
    pub update_interval: Option<f64>,
    /// Heat capacity of the shared heat sink of the project in J/K (≥ 0); `None`: 0.
    pub c_sink: Option<f64>,
}

/// What is wrong with a controller, for display at its script.
#[derive(Debug, Clone, PartialEq, Eq)]
pub struct ControllerIssueDto {
    /// Message (English, `localizedError` in Dart).
    pub message: String,
    /// Line in the script, from 1; `None` when it is not about a place in the script.
    pub line: Option<u32>,
    /// Column in that line, from 1.
    pub column: Option<u32>,
}

/// A probe of the schematic and the signal that shows it.
#[derive(Debug, Clone, PartialEq)]
pub struct SchematicProbeSignal {
    /// Probe name.
    pub name: String,
    /// Index into [`PeriodicWaveforms::signals`]; `None` for a probe on ground (0 V).
    pub signal: Option<u32>,
}

/// Average absorbed power of one circuit element over the averaging window.
#[derive(Debug, Clone, PartialEq)]
pub struct SchematicElementPower {
    /// Element name (the symbol name, or `<name>.body` / `<name>.diode` for the antiparallel
    /// diode of a MOSFET / IGBT).
    pub element: String,
    /// Index of the symbol it belongs to in [`SchematicDto::symbols`].
    pub symbol: Option<u32>,
    /// Kind of that symbol (`None` if not found).
    pub kind: Option<SchematicSymbolKind>,
    /// Average absorbed power in W: (1/T_w)·∫ v·i dt over the window (negative for a source
    /// that delivers power).
    pub p_w: f64,
}

/// Shortest hold-off time of a thyristor (mirrors `jouleon_io::ThyristorHoldOff`).
#[derive(Debug, Clone, PartialEq)]
pub struct ThyristorHoldOffDto {
    /// Name of the symbol.
    pub name: String,
    /// Shortest time in s from the end of the current to the next forward voltage; `None` if none came.
    pub hold_off: Option<f64>,
    /// Turn-off time t_q in s; 0 if it is not known.
    pub t_q: f64,
    /// Number of turn-offs with less than t_q (count): a real thyristor would conduct again there.
    pub violations: u32,
}

/// Result of [`schematic_simulate`].
#[flutter_rust_bridge::frb(non_opaque)]
pub struct SchematicRunDto {
    /// Waveforms: node voltages `V(<net>)`, then element currents `I(<element>)`, then with a
    /// controller its samples `ctrl(<name>)`, held until the next one (a duty cycle from the
    /// sample it was computed at; it acts after the delay); x from 0 to the transient's `t_stop`
    /// or the period T.
    pub waveforms: PeriodicWaveforms,
    /// Probes in symbol order.
    pub probes: Vec<SchematicProbeSignal>,
    /// Samples of the controller, count; 0 without one.
    pub controller_samples: u32,
    /// Average power per element, in element order.
    pub element_power: Vec<SchematicElementPower>,
    /// Start of the averaging window in s.
    pub window_start: f64,
    /// End of the averaging window in s.
    pub window_end: f64,
    /// Warnings of the schematic (the run went ahead).
    pub warnings: Vec<SchematicDiagnosticDto>,
    /// Hold-off times of the thyristors that turned off, in element order.
    pub thyristors: Vec<ThyristorHoldOffDto>,
    /// Accepted time steps of the returned waveforms, count.
    pub steps: u64,
    /// Periodic analyses: scaled steady-state residual, dimensionless; `None` for the
    /// transient.
    pub residual: Option<f64>,
    /// Wall-clock computation time of the run in s, measured on the Rust side around the
    /// solver call (including the electro-thermal iterations of a project run); `None` in the
    /// web demo (no clock on wasm32). Depends on the machine.
    pub compute_time_s: Option<f64>,
}

// ---------------------------------------------------------------------------------------------
// Mapping
// ---------------------------------------------------------------------------------------------

pub(crate) fn kind_to_io(k: SchematicSymbolKind) -> SymbolKind {
    match k {
        SchematicSymbolKind::Resistor => SymbolKind::Resistor,
        SchematicSymbolKind::Capacitor => SymbolKind::Capacitor,
        SchematicSymbolKind::Inductor => SymbolKind::Inductor,
        SchematicSymbolKind::VoltageSource => SymbolKind::VoltageSource,
        SchematicSymbolKind::CurrentSource => SymbolKind::CurrentSource,
        SchematicSymbolKind::Switch => SymbolKind::Switch,
        SchematicSymbolKind::Diode => SymbolKind::Diode,
        SchematicSymbolKind::Mosfet => SymbolKind::Mosfet,
        SchematicSymbolKind::Igbt => SymbolKind::Igbt,
        SchematicSymbolKind::Thyristor => SymbolKind::Thyristor,
        SchematicSymbolKind::Transformer
        | SchematicSymbolKind::Transformer3
        | SchematicSymbolKind::Transformer4 => SymbolKind::Transformer,
        SchematicSymbolKind::Vcvs => SymbolKind::Vcvs,
        SchematicSymbolKind::Vccs => SymbolKind::Vccs,
        SchematicSymbolKind::OpAmp => SymbolKind::OpAmp,
        SchematicSymbolKind::Lisn => SymbolKind::Lisn,
        SchematicSymbolKind::CmChoke => SymbolKind::CmChoke,
        SchematicSymbolKind::Ground => SymbolKind::Ground,
        SchematicSymbolKind::NetLabel => SymbolKind::NetLabel,
        SchematicSymbolKind::Probe => SymbolKind::Probe,
        SchematicSymbolKind::ThermalResistor => SymbolKind::ThermalResistor,
        SchematicSymbolKind::ThermalCapacitor => SymbolKind::ThermalCapacitor,
        SchematicSymbolKind::HeatSource => SymbolKind::HeatSource,
        SchematicSymbolKind::FixedTemperature => SymbolKind::FixedTemperature,
        SchematicSymbolKind::ThermalAmbient => SymbolKind::ThermalAmbient,
        SchematicSymbolKind::DeviceHeat => SymbolKind::DeviceHeat,
    }
}

pub(crate) fn kind_from_io(k: SymbolKind) -> SchematicSymbolKind {
    match k {
        SymbolKind::Resistor => SchematicSymbolKind::Resistor,
        SymbolKind::Capacitor => SchematicSymbolKind::Capacitor,
        SymbolKind::Inductor => SchematicSymbolKind::Inductor,
        SymbolKind::VoltageSource => SchematicSymbolKind::VoltageSource,
        SymbolKind::CurrentSource => SchematicSymbolKind::CurrentSource,
        SymbolKind::Switch => SchematicSymbolKind::Switch,
        SymbolKind::Diode => SchematicSymbolKind::Diode,
        SymbolKind::Mosfet => SchematicSymbolKind::Mosfet,
        SymbolKind::Igbt => SchematicSymbolKind::Igbt,
        SymbolKind::Thyristor => SchematicSymbolKind::Thyristor,
        SymbolKind::Transformer => SchematicSymbolKind::Transformer,
        SymbolKind::Vcvs => SchematicSymbolKind::Vcvs,
        SymbolKind::Vccs => SchematicSymbolKind::Vccs,
        SymbolKind::OpAmp => SchematicSymbolKind::OpAmp,
        SymbolKind::Lisn => SchematicSymbolKind::Lisn,
        SymbolKind::CmChoke => SchematicSymbolKind::CmChoke,
        SymbolKind::Ground => SchematicSymbolKind::Ground,
        SymbolKind::NetLabel => SchematicSymbolKind::NetLabel,
        SymbolKind::Probe => SchematicSymbolKind::Probe,
        SymbolKind::ThermalResistor => SchematicSymbolKind::ThermalResistor,
        SymbolKind::ThermalCapacitor => SchematicSymbolKind::ThermalCapacitor,
        SymbolKind::HeatSource => SchematicSymbolKind::HeatSource,
        SymbolKind::FixedTemperature => SchematicSymbolKind::FixedTemperature,
        SymbolKind::ThermalAmbient => SchematicSymbolKind::ThermalAmbient,
        SymbolKind::DeviceHeat => SchematicSymbolKind::DeviceHeat,
    }
}

/// The DTO kind of a symbol: a transformer with three windings is [`SchematicSymbolKind::
/// Transformer3`], one with four [`SchematicSymbolKind::Transformer4`], every other transformer
/// [`SchematicSymbolKind::Transformer`] (other counts are reported by `Schematic::validate`).
fn kind_of(s: &Symbol) -> SchematicSymbolKind {
    match &s.data {
        SymbolData::Transformer { windings, .. } if windings.len() == 3 => {
            SchematicSymbolKind::Transformer3
        }
        SymbolData::Transformer { windings, .. } if windings.len() == 4 => {
            SchematicSymbolKind::Transformer4
        }
        d => kind_from_io(d.kind()),
    }
}

/// The pin table of a DTO kind (a transformer's table depends on its winding count).
fn pins_of(kind: SchematicSymbolKind) -> &'static [jouleon_io::schematic::PinDef] {
    match kind {
        SchematicSymbolKind::Transformer => transformer_pin_offsets(2),
        SchematicSymbolKind::Transformer3 => transformer_pin_offsets(3),
        SchematicSymbolKind::Transformer4 => transformer_pin_offsets(4),
        k => pin_offsets(kind_to_io(k)),
    }
}

fn point(p: GridPoint) -> GridPointDto {
    GridPointDto { x: p.x, y: p.y }
}

fn grid(p: GridPointDto) -> GridPoint {
    GridPoint::new(p.x, p.y)
}

fn rotation(deg: u16) -> Result<Rotation, String> {
    Rotation::try_from(deg)
}

fn index(i: usize) -> u32 {
    u32::try_from(i).unwrap_or(u32::MAX)
}

/// Parameter definitions as (key, unit, flag, enabled_by).
type Def = (&'static str, &'static str, bool, Option<&'static str>);

const GATE: [Def; 8] = [
    ("f_sw", "Hz", false, None),
    ("duty", "", false, None),
    ("phase", "", false, None),
    ("t_dead", "s", false, None),
    ("complementary", "", true, None),
    ("sine", "", true, None),
    ("sine_amplitude", "", false, Some("sine")),
    ("sine_f_m", "Hz", false, Some("sine")),
];
const GATE_ANGLE: Def = ("sine_angle", "rad", false, Some("sine"));

/// Parameters of transformer winding k (index k − 1): turns N_k, resistance, leakage
/// inductance and initial current (the keys of `jouleon_io::schematic::symbol_parameters`).
const WINDING: [[Def; 4]; 4] = [
    [
        ("w1_turns", "", false, None),
        ("w1_r", "Ω", false, None),
        ("w1_l_leak", "H", false, None),
        ("w1_i0", "A", false, None),
    ],
    [
        ("w2_turns", "", false, None),
        ("w2_r", "Ω", false, None),
        ("w2_l_leak", "H", false, None),
        ("w2_i0", "A", false, None),
    ],
    [
        ("w3_turns", "", false, None),
        ("w3_r", "Ω", false, None),
        ("w3_l_leak", "H", false, None),
        ("w3_i0", "A", false, None),
    ],
    [
        ("w4_turns", "", false, None),
        ("w4_r", "Ω", false, None),
        ("w4_l_leak", "H", false, None),
        ("w4_i0", "A", false, None),
    ],
];

/// Optional core data of a transformer for its core loss (Steinmetz k in W/m³, α, β, A_e in
/// m², V_e in m³), switched on by the flag `core`.
const TRANSFORMER_CORE: [Def; 6] = [
    ("core", "", true, None),
    ("core_k", "W/m³", false, Some("core")),
    ("core_alpha", "", false, Some("core")),
    ("core_beta", "", false, Some("core")),
    ("core_a_e", "m²", false, Some("core")),
    ("core_v_e", "m³", false, Some("core")),
];

/// The parameters of the part, then its parasitics for the EMC analysis (0: not given).
fn defs(kind: SchematicSymbolKind, waveform: Option<SourceWaveformKind>) -> Vec<Def> {
    let mut v = part_defs(kind, waveform);
    v.extend(
        parasitic_parameters(kind_to_io(kind))
            .iter()
            .map(|&key| (key, parasitic_parameter_unit(key), false, None)),
    );
    v
}

fn part_defs(kind: SchematicSymbolKind, waveform: Option<SourceWaveformKind>) -> Vec<Def> {
    let unit = match kind {
        SchematicSymbolKind::CurrentSource => "A",
        _ => "V",
    };
    let gate = || GATE.iter().copied().chain([GATE_ANGLE]);
    match kind {
        SchematicSymbolKind::Resistor => vec![("r", "Ω", false, None)],
        SchematicSymbolKind::Capacitor => vec![("c", "F", false, None), ("v0", "V", false, None)],
        SchematicSymbolKind::Inductor => vec![("l", "H", false, None), ("i0", "A", false, None)],
        SchematicSymbolKind::VoltageSource | SchematicSymbolKind::CurrentSource => {
            match waveform.unwrap_or(SourceWaveformKind::Dc) {
                SourceWaveformKind::Dc => vec![("value", unit, false, None)],
                SourceWaveformKind::Step => vec![
                    ("v0", unit, false, None),
                    ("v1", unit, false, None),
                    ("t0", "s", false, None),
                ],
                SourceWaveformKind::Pulse => vec![
                    ("v_low", unit, false, None),
                    ("v_high", unit, false, None),
                    ("delay", "s", false, None),
                    ("width", "s", false, None),
                    ("period", "s", false, None),
                ],
                SourceWaveformKind::Sine => vec![
                    ("offset", unit, false, None),
                    ("amplitude", unit, false, None),
                    ("f", "Hz", false, None),
                    ("phase", "rad", false, None),
                ],
                SourceWaveformKind::Pwl => Vec::new(),
            }
        }
        SchematicSymbolKind::Switch => [("r_on", "Ω", false, None), ("r_off", "Ω", false, None)]
            .into_iter()
            .chain(gate())
            .collect(),
        SchematicSymbolKind::Diode => vec![
            ("r_on", "Ω", false, None),
            ("r_off", "Ω", false, None),
            ("v_f0", "V", false, None),
        ],
        SchematicSymbolKind::Mosfet => [("r_on", "Ω", false, None), ("r_off", "Ω", false, None)]
            .into_iter()
            .chain(gate())
            .chain([
                ("body_diode", "", true, None),
                ("body_r_on", "Ω", false, Some("body_diode")),
                ("body_v_f0", "V", false, Some("body_diode")),
                ("synchronous_rectifier", "", true, None),
            ])
            .collect(),
        SchematicSymbolKind::Igbt => [
            ("r_on", "Ω", false, None),
            ("r_off", "Ω", false, None),
            ("v_ce0", "V", false, None),
        ]
        .into_iter()
        .chain(gate())
        .chain([
            ("diode", "", true, None),
            ("diode_r_on", "Ω", false, Some("diode")),
            ("diode_v_f0", "V", false, Some("diode")),
        ])
        .collect(),
        SchematicSymbolKind::Thyristor => vec![
            ("r_on", "Ω", false, None),
            ("r_off", "Ω", false, None),
            ("v_t0", "V", false, None),
            ("t_q", "s", false, None),
            ("f_line", "Hz", false, None),
            ("natural", "rad", false, None),
            ("alpha", "rad", false, None),
            ("width", "rad", false, None),
        ],
        SchematicSymbolKind::Transformer
        | SchematicSymbolKind::Transformer3
        | SchematicSymbolKind::Transformer4 => {
            let n = match kind {
                SchematicSymbolKind::Transformer3 => 3,
                SchematicSymbolKind::Transformer4 => 4,
                _ => 2,
            };
            let mut v = vec![("l_m", "H", false, None)];
            for winding in WINDING.iter().take(n) {
                v.extend(winding.iter().copied());
            }
            v.extend(TRANSFORMER_CORE);
            v
        }
        SchematicSymbolKind::Vcvs => vec![("gain", "", false, None)],
        SchematicSymbolKind::Vccs => vec![("gm", "S", false, None)],
        SchematicSymbolKind::OpAmp => vec![
            ("single_pole", "", true, None),
            ("a_ol", "", false, Some("single_pole")),
            ("gbw", "Hz", false, Some("single_pole")),
            ("r_out", "Ω", false, Some("single_pole")),
        ],
        SchematicSymbolKind::CmChoke => vec![
            ("l_m", "H", false, None),
            ("l_leak", "H", false, None),
            ("r", "Ω", false, None),
            ("core", "", true, None),
            ("core_turns", "", false, Some("core")),
            ("core_a_e", "m²", false, Some("core")),
            ("core_b_sat", "T", false, Some("core")),
        ],
        SchematicSymbolKind::Lisn => vec![
            ("l", "H", false, None),
            ("c_supply", "F", false, None),
            ("c_couple", "F", false, None),
            ("r_measure", "Ω", false, None),
            ("r_bleed", "Ω", false, None),
        ],
        SchematicSymbolKind::ThermalResistor => vec![("r_th", "K/W", false, None)],
        SchematicSymbolKind::ThermalCapacitor => vec![("c_th", "J/K", false, None)],
        SchematicSymbolKind::HeatSource => vec![("p", "W", false, None)],
        SchematicSymbolKind::FixedTemperature => vec![("t", "°C", false, None)],
        SchematicSymbolKind::DeviceHeat => vec![("at_junction", "", true, None)],
        SchematicSymbolKind::Ground
        | SchematicSymbolKind::NetLabel
        | SchematicSymbolKind::Probe
        | SchematicSymbolKind::ThermalAmbient => Vec::new(),
    }
}

/// Flat parameter list → values, for one symbol.
struct Params<'a> {
    map: HashMap<&'a str, f64>,
    label: String,
}

impl<'a> Params<'a> {
    fn new(s: &'a SchematicSymbolDto) -> Self {
        let label = if s.name.is_empty() {
            format!("symbol at ({}, {})", s.x, s.y)
        } else {
            s.name.clone()
        };
        Self {
            map: s.params.iter().map(|p| (p.key.as_str(), p.value)).collect(),
            label,
        }
    }

    fn get(&self, key: &str) -> Result<f64, String> {
        self.map
            .get(key)
            .copied()
            .ok_or_else(|| format!("{}: parameter {key} is missing", self.label))
    }

    fn flag(&self, key: &str) -> bool {
        self.map.get(key).is_some_and(|v| *v != 0.0)
    }

    fn gate(&self) -> Result<Pwm, String> {
        Ok(Pwm {
            f_sw: self.get("f_sw")?,
            duty: self.get("duty")?,
            phase: self.get("phase")?,
            t_dead: self.get("t_dead")?,
            complementary: self.flag("complementary"),
            sine: if self.flag("sine") {
                Some(SineModulation {
                    amplitude: self.get("sine_amplitude")?,
                    f_m: self.get("sine_f_m")?,
                    angle: self.get("sine_angle")?,
                })
            } else {
                None
            },
        })
    }

    /// Antiparallel diode switched on by the flag `flag`, values `{prefix}_r_on`,
    /// `{prefix}_v_f0`.
    fn anti(&self, flag: &str, prefix: &str) -> Result<Option<AntiparallelDiode>, String> {
        if !self.flag(flag) {
            return Ok(None);
        }
        Ok(Some(AntiparallelDiode {
            r_on: self.get(&format!("{prefix}_r_on"))?,
            v_f0: self.get(&format!("{prefix}_v_f0"))?,
        }))
    }

    /// Transformer winding `k` (1-based): `w{k}_turns`, `w{k}_r`, `w{k}_l_leak`, `w{k}_i0`.
    fn winding(&self, k: usize) -> Result<SymbolWinding, String> {
        Ok(SymbolWinding {
            turns: self.get(&format!("w{k}_turns"))?,
            r: self.get(&format!("w{k}_r"))?,
            l_leak: self.get(&format!("w{k}_l_leak"))?,
            i0: self.get(&format!("w{k}_i0"))?,
        })
    }

    /// Core data of a transformer switched on by the flag `core`.
    fn transformer_core(&self) -> Result<Option<TransformerCore>, String> {
        if !self.flag("core") {
            return Ok(None);
        }
        Ok(Some(TransformerCore {
            steinmetz: SteinmetzParams {
                k: self.get("core_k")?,
                alpha: self.get("core_alpha")?,
                beta: self.get("core_beta")?,
            },
            a_e: self.get("core_a_e")?,
            v_e: self.get("core_v_e")?,
        }))
    }

    /// Core of a common-mode choke switched on by the flag `core`.
    fn choke_core(&self) -> Result<Option<ChokeCore>, String> {
        if !self.flag("core") {
            return Ok(None);
        }
        let turns = self.get("core_turns")?;
        if turns.fract() != 0.0 || !(1.0..=f64::from(u32::MAX)).contains(&turns) {
            return Err(format!(
                "{}: core_turns = {turns} must be a whole number >= 1",
                self.label
            ));
        }
        Ok(Some(ChokeCore {
            turns: turns as u32,
            a_e: self.get("core_a_e")?,
            b_sat: self.get("core_b_sat")?,
        }))
    }

    fn waveform(&self, s: &SchematicSymbolDto) -> Result<Waveform, String> {
        Ok(match s.waveform.unwrap_or(SourceWaveformKind::Dc) {
            SourceWaveformKind::Dc => Waveform::Dc {
                value: self.get("value")?,
            },
            SourceWaveformKind::Step => Waveform::Step {
                v0: self.get("v0")?,
                v1: self.get("v1")?,
                t0: self.get("t0")?,
            },
            SourceWaveformKind::Pulse => Waveform::Pulse {
                v_low: self.get("v_low")?,
                v_high: self.get("v_high")?,
                delay: self.get("delay")?,
                width: self.get("width")?,
                period: self.get("period")?,
            },
            SourceWaveformKind::Sine => Waveform::Sine {
                offset: self.get("offset")?,
                amplitude: self.get("amplitude")?,
                f: self.get("f")?,
                phase: self.get("phase")?,
            },
            SourceWaveformKind::Pwl => {
                if s.pwl_t.len() != s.pwl_v.len() {
                    return Err(format!(
                        "{}: {} PWL times but {} values",
                        self.label,
                        s.pwl_t.len(),
                        s.pwl_v.len()
                    ));
                }
                Waveform::Pwl {
                    points: s
                        .pwl_t
                        .iter()
                        .copied()
                        .zip(s.pwl_v.iter().copied())
                        .collect(),
                }
            }
        })
    }
}

fn symbol_data(s: &SchematicSymbolDto) -> Result<SymbolData, String> {
    let p = Params::new(s);
    Ok(match s.kind {
        SchematicSymbolKind::Resistor => SymbolData::Resistor { r: p.get("r")? },
        SchematicSymbolKind::Capacitor => SymbolData::Capacitor {
            c: p.get("c")?,
            v0: p.get("v0")?,
            bias: nonlinear::from_json(&p.label, s.characteristic.as_ref())?,
        },
        SchematicSymbolKind::Inductor => SymbolData::Inductor {
            l: p.get("l")?,
            i0: p.get("i0")?,
            saturation: nonlinear::from_json(&p.label, s.characteristic.as_ref())?,
        },
        SchematicSymbolKind::VoltageSource => SymbolData::VoltageSource {
            waveform: p.waveform(s)?,
        },
        SchematicSymbolKind::CurrentSource => SymbolData::CurrentSource {
            waveform: p.waveform(s)?,
        },
        SchematicSymbolKind::Switch => SymbolData::Switch {
            r_on: p.get("r_on")?,
            r_off: p.get("r_off")?,
            gate: p.gate()?,
        },
        SchematicSymbolKind::Diode => SymbolData::Diode {
            r_on: p.get("r_on")?,
            r_off: p.get("r_off")?,
            v_f0: p.get("v_f0")?,
        },
        SchematicSymbolKind::Mosfet => SymbolData::Mosfet {
            r_on: p.get("r_on")?,
            r_off: p.get("r_off")?,
            gate: p.gate()?,
            body_diode: p.anti("body_diode", "body")?,
            synchronous_rectifier: p.flag("synchronous_rectifier"),
        },
        SchematicSymbolKind::Igbt => SymbolData::Igbt {
            r_on: p.get("r_on")?,
            r_off: p.get("r_off")?,
            v_ce0: p.get("v_ce0")?,
            gate: p.gate()?,
            diode: p.anti("diode", "diode")?,
        },
        SchematicSymbolKind::Thyristor => SymbolData::Thyristor {
            r_on: p.get("r_on")?,
            r_off: p.get("r_off")?,
            v_t0: p.get("v_t0")?,
            t_q: p.get("t_q")?,
            firing: Firing {
                f_line: p.get("f_line")?,
                natural: p.get("natural")?,
                alpha: p.get("alpha")?,
                width: p.get("width")?,
                follows: s.device.clone().filter(|n| !n.is_empty()),
            },
        },
        SchematicSymbolKind::Transformer
        | SchematicSymbolKind::Transformer3
        | SchematicSymbolKind::Transformer4 => {
            let n = match s.kind {
                SchematicSymbolKind::Transformer3 => 3,
                SchematicSymbolKind::Transformer4 => 4,
                _ => 2,
            };
            SymbolData::Transformer {
                l_m: p.get("l_m")?,
                windings: (1..=n).map(|k| p.winding(k)).collect::<Result<_, _>>()?,
                core: p.transformer_core()?,
            }
        }
        SchematicSymbolKind::Vcvs => SymbolData::Vcvs {
            gain: p.get("gain")?,
        },
        SchematicSymbolKind::Vccs => SymbolData::Vccs { gm: p.get("gm")? },
        SchematicSymbolKind::OpAmp => SymbolData::OpAmp {
            model: if p.flag("single_pole") {
                Some(OpAmpModel {
                    a_ol: p.get("a_ol")?,
                    gbw: p.get("gbw")?,
                    r_out: p.get("r_out")?,
                })
            } else {
                None
            },
        },
        SchematicSymbolKind::CmChoke => SymbolData::CmChoke(ChokeData {
            l_m: p.get("l_m")?,
            l_leak: p.get("l_leak")?,
            r: p.get("r")?,
            permeability: s
                .permeability
                .iter()
                .copied()
                .map(PermeabilityDto::to_core)
                .collect(),
            core: p.choke_core()?,
        }),
        SchematicSymbolKind::Lisn => SymbolData::Lisn(ArtificialNetwork {
            l: p.get("l")?,
            c_supply: p.get("c_supply")?,
            c_couple: p.get("c_couple")?,
            r_measure: p.get("r_measure")?,
            r_bleed: p.get("r_bleed")?,
        }),
        SchematicSymbolKind::Ground => SymbolData::Ground,
        SchematicSymbolKind::NetLabel => SymbolData::NetLabel { net: s.net.clone() },
        SchematicSymbolKind::Probe => SymbolData::Probe,
        SchematicSymbolKind::ThermalResistor => SymbolData::ThermalResistor {
            r_th: p.get("r_th")?,
        },
        SchematicSymbolKind::ThermalCapacitor => SymbolData::ThermalCapacitor {
            c_th: p.get("c_th")?,
        },
        SchematicSymbolKind::HeatSource => SymbolData::HeatSource { p: p.get("p")? },
        SchematicSymbolKind::FixedTemperature => SymbolData::FixedTemperature { t: p.get("t")? },
        SchematicSymbolKind::ThermalAmbient => SymbolData::ThermalAmbient,
        SchematicSymbolKind::DeviceHeat => SymbolData::DeviceHeat {
            device: s.device.clone().unwrap_or_default(),
            at: if p.flag("at_junction") {
                HeatEntry::Junction
            } else {
                HeatEntry::Case
            },
        },
    })
}

pub(crate) fn to_symbol(s: &SchematicSymbolDto) -> Result<Symbol, String> {
    let mut out = Symbol {
        name: s.name.clone(),
        data: symbol_data(s)?,
        position: GridPoint::new(s.x, s.y),
        rotation: rotation(s.rotation)?,
        mirror: s.mirror,
        part: (!s.part.trim().is_empty()).then(|| s.part.clone()),
        parasitics: Default::default(),
    };
    for key in parasitic_parameters(out.kind()) {
        if let Some(p) = s.params.iter().find(|p| p.key == *key) {
            set_parasitic_parameter(&mut out, key, p.value)?;
        }
    }
    Ok(out)
}

fn param(key: &str, value: f64) -> SchematicParamDto {
    SchematicParamDto {
        key: key.to_string(),
        value,
    }
}

fn flag(key: &str, on: bool) -> SchematicParamDto {
    param(key, if on { 1.0 } else { 0.0 })
}

fn gate_params(g: &Pwm) -> Vec<SchematicParamDto> {
    let mut v = vec![
        param("f_sw", g.f_sw),
        param("duty", g.duty),
        param("phase", g.phase),
        param("t_dead", g.t_dead),
        flag("complementary", g.complementary),
        flag("sine", g.sine.is_some()),
    ];
    if let Some(m) = &g.sine {
        v.extend([
            param("sine_amplitude", m.amplitude),
            param("sine_f_m", m.f_m),
            param("sine_angle", m.angle),
        ]);
    }
    v
}

fn anti_params(
    flag_key: &str,
    prefix: &str,
    d: &Option<AntiparallelDiode>,
) -> Vec<SchematicParamDto> {
    let mut v = vec![flag(flag_key, d.is_some())];
    if let Some(d) = d {
        v.extend([
            param(&format!("{prefix}_r_on"), d.r_on),
            param(&format!("{prefix}_v_f0"), d.v_f0),
        ]);
    }
    v
}

/// (kind, params, pwl_t, pwl_v) of a source waveform.
type WaveformParts = (
    SourceWaveformKind,
    Vec<SchematicParamDto>,
    Vec<f64>,
    Vec<f64>,
);

fn waveform_params(w: &Waveform) -> WaveformParts {
    match w {
        Waveform::Dc { value } => (
            SourceWaveformKind::Dc,
            vec![param("value", *value)],
            vec![],
            vec![],
        ),
        Waveform::Step { v0, v1, t0 } => (
            SourceWaveformKind::Step,
            vec![param("v0", *v0), param("v1", *v1), param("t0", *t0)],
            vec![],
            vec![],
        ),
        Waveform::Pulse {
            v_low,
            v_high,
            delay,
            width,
            period,
        } => (
            SourceWaveformKind::Pulse,
            vec![
                param("v_low", *v_low),
                param("v_high", *v_high),
                param("delay", *delay),
                param("width", *width),
                param("period", *period),
            ],
            vec![],
            vec![],
        ),
        Waveform::Sine {
            offset,
            amplitude,
            f,
            phase,
        } => (
            SourceWaveformKind::Sine,
            vec![
                param("offset", *offset),
                param("amplitude", *amplitude),
                param("f", *f),
                param("phase", *phase),
            ],
            vec![],
            vec![],
        ),
        Waveform::Pwl { points } => (
            SourceWaveformKind::Pwl,
            vec![],
            points.iter().map(|p| p.0).collect(),
            points.iter().map(|p| p.1).collect(),
        ),
    }
}

pub(crate) fn from_symbol(s: &Symbol) -> SchematicSymbolDto {
    let mut out = SchematicSymbolDto {
        name: s.name.clone(),
        kind: kind_of(s),
        x: s.position.x,
        y: s.position.y,
        rotation: s.rotation.degrees(),
        mirror: s.mirror,
        params: Vec::new(),
        net: String::new(),
        waveform: None,
        pwl_t: Vec::new(),
        pwl_v: Vec::new(),
        permeability: Vec::new(),
        part: s.part.clone().unwrap_or_default(),
        characteristic: nonlinear::json_of(&s.data),
        device: None,
    };
    match &s.data {
        SymbolData::Resistor { r } => out.params = vec![param("r", *r)],
        SymbolData::Capacitor { c, v0, .. } => out.params = vec![param("c", *c), param("v0", *v0)],
        SymbolData::Inductor { l, i0, .. } => out.params = vec![param("l", *l), param("i0", *i0)],
        SymbolData::VoltageSource { waveform } | SymbolData::CurrentSource { waveform } => {
            let (k, p, t, v) = waveform_params(waveform);
            out.waveform = Some(k);
            out.params = p;
            out.pwl_t = t;
            out.pwl_v = v;
        }
        SymbolData::Switch { r_on, r_off, gate } => {
            out.params = vec![param("r_on", *r_on), param("r_off", *r_off)];
            out.params.extend(gate_params(gate));
        }
        SymbolData::Diode { r_on, r_off, v_f0 } => {
            out.params = vec![
                param("r_on", *r_on),
                param("r_off", *r_off),
                param("v_f0", *v_f0),
            ];
        }
        SymbolData::Mosfet {
            r_on,
            r_off,
            gate,
            body_diode,
            synchronous_rectifier,
        } => {
            out.params = vec![param("r_on", *r_on), param("r_off", *r_off)];
            out.params.extend(gate_params(gate));
            out.params
                .extend(anti_params("body_diode", "body", body_diode));
            out.params
                .push(flag("synchronous_rectifier", *synchronous_rectifier));
        }
        SymbolData::Igbt {
            r_on,
            r_off,
            v_ce0,
            gate,
            diode,
        } => {
            out.params = vec![
                param("r_on", *r_on),
                param("r_off", *r_off),
                param("v_ce0", *v_ce0),
            ];
            out.params.extend(gate_params(gate));
            out.params.extend(anti_params("diode", "diode", diode));
        }
        SymbolData::Thyristor {
            r_on,
            r_off,
            v_t0,
            t_q,
            firing,
        } => {
            out.params = vec![
                param("r_on", *r_on),
                param("r_off", *r_off),
                param("v_t0", *v_t0),
                param("t_q", *t_q),
                param("f_line", firing.f_line),
                param("natural", firing.natural),
                param("alpha", firing.alpha),
                param("width", firing.width),
            ];
            out.device = firing.follows.clone();
        }
        SymbolData::Transformer {
            l_m,
            windings,
            core,
        } => {
            out.params = vec![param("l_m", *l_m)];
            // Two to four windings are listed; a symbol with another count is shown as a
            // two-winding one (the validation reports it).
            let n = if (3..=4).contains(&windings.len()) {
                windings.len()
            } else {
                2
            };
            for (k, w) in windings.iter().take(n).enumerate() {
                let k = k + 1;
                out.params.extend([
                    param(&format!("w{k}_turns"), w.turns),
                    param(&format!("w{k}_r"), w.r),
                    param(&format!("w{k}_l_leak"), w.l_leak),
                    param(&format!("w{k}_i0"), w.i0),
                ]);
            }
            out.params.push(flag("core", core.is_some()));
            if let Some(c) = core {
                out.params.extend([
                    param("core_k", c.steinmetz.k),
                    param("core_alpha", c.steinmetz.alpha),
                    param("core_beta", c.steinmetz.beta),
                    param("core_a_e", c.a_e),
                    param("core_v_e", c.v_e),
                ]);
            }
        }
        SymbolData::Vcvs { gain } => out.params = vec![param("gain", *gain)],
        SymbolData::Vccs { gm } => out.params = vec![param("gm", *gm)],
        SymbolData::OpAmp { model } => {
            out.params = vec![flag("single_pole", model.is_some())];
            if let Some(m) = model {
                out.params.extend([
                    param("a_ol", m.a_ol),
                    param("gbw", m.gbw),
                    param("r_out", m.r_out),
                ]);
            }
        }
        SymbolData::CmChoke(d) => {
            out.params = vec![
                param("l_m", d.l_m),
                param("l_leak", d.l_leak),
                param("r", d.r),
                flag("core", d.core.is_some()),
            ];
            if let Some(c) = &d.core {
                out.params.extend([
                    param("core_turns", f64::from(c.turns)),
                    param("core_a_e", c.a_e),
                    param("core_b_sat", c.b_sat),
                ]);
            }
            out.permeability = d
                .permeability
                .iter()
                .map(PermeabilityDto::from_core)
                .collect();
        }
        SymbolData::Lisn(an) => {
            out.params = vec![
                param("l", an.l),
                param("c_supply", an.c_supply),
                param("c_couple", an.c_couple),
                param("r_measure", an.r_measure),
                param("r_bleed", an.r_bleed),
            ];
        }
        SymbolData::ThermalResistor { r_th } => out.params = vec![param("r_th", *r_th)],
        SymbolData::ThermalCapacitor { c_th } => out.params = vec![param("c_th", *c_th)],
        SymbolData::HeatSource { p } => out.params = vec![param("p", *p)],
        SymbolData::FixedTemperature { t } => out.params = vec![param("t", *t)],
        SymbolData::DeviceHeat { device, at } => {
            out.device = Some(device.clone());
            out.params = vec![flag("at_junction", *at == HeatEntry::Junction)];
        }
        SymbolData::Ground | SymbolData::Probe | SymbolData::ThermalAmbient => {}
        SymbolData::NetLabel { net } => out.net = net.clone(),
    }
    out.params.extend(
        parasitic_parameters(s.kind())
            .iter()
            .map(|key| param(key, parasitic_parameter(s, key).unwrap_or(0.0))),
    );
    out
}

/// DTO → `jouleon_io` schematic. Errors name the symbol (bad rotation, missing parameter).
pub(crate) fn to_io(d: &SchematicDto) -> Result<Schematic, String> {
    Ok(Schematic {
        title: d.title.clone(),
        symbols: d.symbols.iter().map(to_symbol).collect::<Result<_, _>>()?,
        wires: d
            .wires
            .iter()
            .map(|w| Wire {
                points: w.points.iter().copied().map(grid).collect(),
            })
            .collect(),
        junctions: d.junctions.iter().copied().map(grid).collect(),
    })
}

/// `jouleon_io` schematic → DTO (lossless: `to_io(&from_io(s)) == Ok(s)`).
pub(crate) fn from_io(s: &Schematic) -> SchematicDto {
    SchematicDto {
        title: s.title.clone(),
        symbols: s.symbols.iter().map(from_symbol).collect(),
        wires: s
            .wires
            .iter()
            .map(|w| SchematicWireDto {
                points: w.points.iter().copied().map(point).collect(),
            })
            .collect(),
        junctions: s.junctions.iter().copied().map(point).collect(),
    }
}

fn diagnostic(d: &Diagnostic) -> SchematicDiagnosticDto {
    SchematicDiagnosticDto {
        severity: match d.severity {
            Severity::Error => SchematicSeverity::Error,
            Severity::Warning => SchematicSeverity::Warning,
        },
        symbol: d.symbol.map(index),
        wire: d.wire.map(index),
        at: d.at.map(point),
        message: d.message.clone(),
    }
}

fn schematic_error(e: SchematicError) -> String {
    e.to_string()
}

// ---------------------------------------------------------------------------------------------
// Functions
// ---------------------------------------------------------------------------------------------

/// An empty schematic (no title, no symbols).
#[flutter_rust_bridge::frb(sync)]
pub fn schematic_new() -> SchematicDto {
    from_io(&Schematic::default())
}

/// File name extension of schematic files without the leading dot (`jsch.json`).
#[flutter_rust_bridge::frb(sync)]
pub fn schematic_file_extension() -> String {
    jouleon_io::schematic::SCHEMATIC_EXTENSION.to_string()
}

/// Reads a `*.jsch.json` file (`Schematic::from_json`: format version checked, unknown fields
/// ignored). Does not validate the circuit ([`schematic_validate`]).
#[flutter_rust_bridge::frb(sync)]
pub fn schematic_from_json(json: String) -> Result<SchematicDto, String> {
    Schematic::from_json(&json)
        .map(|s| from_io(&s))
        .map_err(schematic_error)
}

/// Writes `schematic` as `*.jsch.json` text (current format version). Errors for a symbol
/// with a bad rotation or a missing parameter.
#[flutter_rust_bridge::frb(sync)]
pub fn schematic_to_json(schematic: SchematicDto) -> Result<String, String> {
    Ok(to_io(&schematic)?.to_json())
}

/// Imports a SPICE netlist and places it on the grid (`Schematic::from_spice`).
#[flutter_rust_bridge::frb(sync)]
pub fn schematic_from_spice(text: String) -> Result<SchematicDto, String> {
    Schematic::from_spice(&text)
        .map(|s| from_io(&s))
        .map_err(schematic_error)
}

/// The SPICE netlist of `schematic` (`Schematic::to_spice`, no `.tran` card). Errors with the
/// validation errors if the circuit cannot be built.
#[flutter_rust_bridge::frb(sync)]
pub fn schematic_to_spice(schematic: SchematicDto) -> Result<String, String> {
    to_io(&schematic)?.to_spice().map_err(schematic_error)
}

/// Every problem of `schematic` (`Schematic::validate`), errors and warnings, each with its
/// symbol or wire index. A symbol that cannot be converted (bad rotation, missing parameter)
/// is reported as an error at that symbol, and the circuit checks are then skipped.
#[flutter_rust_bridge::frb(sync)]
pub fn schematic_validate(schematic: SchematicDto) -> Vec<SchematicDiagnosticDto> {
    let mut bad = Vec::new();
    for (i, s) in schematic.symbols.iter().enumerate() {
        if let Err(m) = to_symbol(s) {
            bad.push(SchematicDiagnosticDto {
                severity: SchematicSeverity::Error,
                symbol: Some(index(i)),
                wire: None,
                at: Some(GridPointDto { x: s.x, y: s.y }),
                message: m,
            });
        }
    }
    if !bad.is_empty() {
        return bad;
    }
    match to_io(&schematic) {
        Ok(s) => s.validate().iter().map(diagnostic).collect(),
        Err(m) => vec![SchematicDiagnosticDto {
            severity: SchematicSeverity::Error,
            symbol: None,
            wire: None,
            at: None,
            message: m,
        }],
    }
}

/// The net of every wire, pin and junction of `schematic` (`Schematic::nets`, the net
/// extraction of `jouleon-io`), for highlighting a net in the editor. Works on a schematic
/// with errors too. Errors only for a symbol that cannot be converted (bad rotation, missing
/// parameter).
#[flutter_rust_bridge::frb(sync)]
pub fn schematic_nets(schematic: SchematicDto) -> Result<SchematicNetsDto, String> {
    let n = to_io(&schematic)?.nets();
    Ok(SchematicNetsDto {
        count: index(n.count),
        wires: n.wires.into_iter().map(index).collect(),
        symbol_pins: n
            .pins
            .into_iter()
            .map(|p| SchematicPinNetsDto {
                pins: p.into_iter().map(index).collect(),
            })
            .collect(),
        junctions: n
            .junctions
            .into_iter()
            .map(|j| j.map_or(-1, |k| i32::try_from(k).unwrap_or(i32::MAX)))
            .collect(),
    })
}

/// Every symbol kind, in palette order.
#[flutter_rust_bridge::frb(sync)]
pub fn schematic_symbol_kinds() -> Vec<SchematicSymbolKind> {
    SymbolKind::ALL
        .iter()
        .copied()
        .flat_map(|k| match k {
            SymbolKind::Transformer => vec![
                SchematicSymbolKind::Transformer,
                SchematicSymbolKind::Transformer3,
                SchematicSymbolKind::Transformer4,
            ],
            k => vec![kind_from_io(k)],
        })
        .collect()
}

/// The pin table of `kind` (`jouleon_io::schematic::pin_offsets`): pins at rotation 0
/// without mirror, in terminal order.
#[flutter_rust_bridge::frb(sync)]
pub fn schematic_pin_offsets(kind: SchematicSymbolKind) -> Vec<SchematicPinDto> {
    pins_of(kind)
        .iter()
        .map(|p| SchematicPinDto {
            name: p.name.to_string(),
            x: p.x,
            y: p.y,
        })
        .collect()
}

/// Absolute pin positions (grid units) of a symbol of `kind` at (`x`, `y`) with `rotation`
/// (degrees, 0/90/180/270) and `mirror`: the pin table mapped by
/// `jouleon_io::schematic::transform`, in terminal order.
#[flutter_rust_bridge::frb(sync)]
pub fn schematic_symbol_pins(
    kind: SchematicSymbolKind,
    x: i32,
    y: i32,
    rotation: u16,
    mirror: bool,
) -> Result<Vec<GridPointDto>, String> {
    let r = self::rotation(rotation)?;
    Ok(pins_of(kind)
        .iter()
        .map(|p| {
            let o = transform(GridPoint::new(p.x, p.y), r, mirror);
            GridPointDto {
                x: x.saturating_add(o.x),
                y: y.saturating_add(o.y),
            }
        })
        .collect())
}

/// Editable parameters of a symbol of `kind` (for a source with the time function
/// `waveform`; `None` means DC), in display order.
#[flutter_rust_bridge::frb(sync)]
pub fn schematic_param_defs(
    kind: SchematicSymbolKind,
    waveform: Option<SourceWaveformKind>,
) -> Vec<SchematicParamDef> {
    defs(kind, waveform)
        .into_iter()
        .map(|(key, unit, flag, enabled_by)| SchematicParamDef {
            key: key.to_string(),
            unit: unit.to_string(),
            flag,
            enabled_by: enabled_by.map(str::to_string),
        })
        .collect()
}

/// The built-in core materials for common-mode chokes (`jouleon_library::builtin_choke_materials`).
#[flutter_rust_bridge::frb(sync)]
pub fn choke_materials() -> Vec<ChokeMaterialDto> {
    jouleon_library::builtin_choke_materials()
        .iter()
        .map(|m| ChokeMaterialDto {
            id: m.id.clone(),
            description: m.description.clone(),
            permeability: m
                .permeability
                .iter()
                .map(PermeabilityDto::from_core)
                .collect(),
            b_sat: m.b_sat.last().map_or(0.0, |p| p.b_sat),
        })
        .collect()
}

/// Name prefix of new symbols of `kind` (SPICE letters; `P` for probes, none for ground and
/// net labels).
fn prefix(kind: SchematicSymbolKind) -> &'static str {
    match kind {
        SchematicSymbolKind::Resistor => "R",
        SchematicSymbolKind::Capacitor => "C",
        SchematicSymbolKind::Inductor => "L",
        SchematicSymbolKind::VoltageSource => "V",
        SchematicSymbolKind::CurrentSource => "I",
        SchematicSymbolKind::Switch => "S",
        SchematicSymbolKind::Diode => "D",
        SchematicSymbolKind::Mosfet => "M",
        SchematicSymbolKind::Igbt => "Q",
        SchematicSymbolKind::Thyristor => "T",
        SchematicSymbolKind::Transformer
        | SchematicSymbolKind::Transformer3
        | SchematicSymbolKind::Transformer4 => "T",
        SchematicSymbolKind::Vcvs => "E",
        SchematicSymbolKind::Vccs => "G",
        SchematicSymbolKind::OpAmp => "U",
        SchematicSymbolKind::Lisn => "LISN",
        SchematicSymbolKind::CmChoke => "L",
        SchematicSymbolKind::Probe => "P",
        SchematicSymbolKind::ThermalResistor => "Rth",
        SchematicSymbolKind::ThermalCapacitor => "Cth",
        SchematicSymbolKind::HeatSource => "Pth",
        SchematicSymbolKind::FixedTemperature => "T",
        SchematicSymbolKind::ThermalAmbient => "TA",
        SchematicSymbolKind::DeviceHeat => "H",
        SchematicSymbolKind::Ground | SchematicSymbolKind::NetLabel => "",
    }
}

/// Default parameters of a new symbol: editor starting values (not a part model).
fn default_data(kind: SchematicSymbolKind) -> SymbolData {
    let gate = Pwm::new(100e3, 0.5);
    match kind {
        SchematicSymbolKind::Resistor => SymbolData::Resistor { r: 1e3 },
        SchematicSymbolKind::Capacitor => SymbolData::capacitor(1e-6, 0.0),
        SchematicSymbolKind::Inductor => SymbolData::inductor(10e-6, 0.0),
        SchematicSymbolKind::VoltageSource => SymbolData::VoltageSource {
            waveform: Waveform::Dc { value: 10.0 },
        },
        SchematicSymbolKind::CurrentSource => SymbolData::CurrentSource {
            waveform: Waveform::Dc { value: 1.0 },
        },
        SchematicSymbolKind::Switch => SymbolData::Switch {
            r_on: 0.01,
            r_off: 1e6,
            gate,
        },
        SchematicSymbolKind::Diode => SymbolData::Diode {
            r_on: 0.01,
            r_off: 1e6,
            v_f0: 0.7,
        },
        SchematicSymbolKind::Mosfet => SymbolData::Mosfet {
            r_on: 0.01,
            r_off: 1e6,
            gate,
            body_diode: None,
            synchronous_rectifier: false,
        },
        SchematicSymbolKind::Igbt => SymbolData::Igbt {
            r_on: 0.01,
            r_off: 1e6,
            v_ce0: 1.0,
            gate,
            diode: None,
        },
        // A pulse of 120° also starts a three-phase bridge. With 1 MΩ some AC controllers with a line
        // inductance find no solution at an instant at which both thyristors block.
        SchematicSymbolKind::Thyristor => SymbolData::Thyristor {
            r_on: 0.01,
            r_off: 1e7,
            v_t0: 0.9,
            t_q: 0.0,
            firing: Firing {
                f_line: 50.0,
                natural: 0.0,
                alpha: 0.0,
                width: 2.0 * std::f64::consts::FRAC_PI_3,
                follows: None,
            },
        },
        // 1:1 windings with a small leakage inductance (L_σ > 0 is required), no core data.
        SchematicSymbolKind::Transformer
        | SchematicSymbolKind::Transformer3
        | SchematicSymbolKind::Transformer4 => {
            let winding = SymbolWinding {
                turns: 10.0,
                r: 0.01,
                l_leak: 1e-6,
                i0: 0.0,
            };
            SymbolData::Transformer {
                l_m: 1e-3,
                windings: vec![
                    winding;
                    match kind {
                        SchematicSymbolKind::Transformer3 => 3,
                        SchematicSymbolKind::Transformer4 => 4,
                        _ => 2,
                    }
                ],
                core: None,
            }
        }
        SchematicSymbolKind::Vcvs => SymbolData::Vcvs { gain: 10.0 },
        SchematicSymbolKind::Vccs => SymbolData::Vccs { gm: 1e-3 },
        SchematicSymbolKind::OpAmp => SymbolData::OpAmp { model: None },
        SchematicSymbolKind::Lisn => SymbolData::Lisn(ArtificialNetwork::LINE_50_UH),
        SchematicSymbolKind::CmChoke => SymbolData::CmChoke(ChokeData {
            l_m: 1e-3,
            l_leak: 5e-6,
            r: 0.01,
            permeability: Vec::new(),
            core: None,
        }),
        SchematicSymbolKind::Ground => SymbolData::Ground,
        SchematicSymbolKind::NetLabel => SymbolData::NetLabel { net: "net".into() },
        SchematicSymbolKind::Probe => SymbolData::Probe,
        SchematicSymbolKind::ThermalResistor => SymbolData::ThermalResistor { r_th: 1.0 },
        SchematicSymbolKind::ThermalCapacitor => SymbolData::ThermalCapacitor { c_th: 100.0 },
        SchematicSymbolKind::HeatSource => SymbolData::HeatSource { p: 10.0 },
        SchematicSymbolKind::FixedTemperature => SymbolData::FixedTemperature { t: 40.0 },
        SchematicSymbolKind::ThermalAmbient => SymbolData::ThermalAmbient,
        SchematicSymbolKind::DeviceHeat => SymbolData::DeviceHeat {
            device: String::new(),
            at: HeatEntry::Case,
        },
    }
}

/// A new symbol of `kind` at (`x`, `y`) with default parameters (editor starting values,
/// e.g. 1 kΩ, 10 V DC) and the first free name `<prefix><n>` not in `taken_names` (R1, C2,
/// …; empty for ground and net labels). Default values for the antiparallel diode of a
/// MOSFET or IGBT are listed too, switched off.
#[flutter_rust_bridge::frb(sync)]
pub fn schematic_new_symbol(
    kind: SchematicSymbolKind,
    x: i32,
    y: i32,
    taken_names: Vec<String>,
) -> SchematicSymbolDto {
    let p = prefix(kind);
    let name = if p.is_empty() {
        String::new()
    } else {
        (1u32..)
            .map(|n| format!("{p}{n}"))
            .find(|n| !taken_names.contains(n))
            .unwrap_or_default()
    };
    let mut s = from_symbol(&Symbol {
        name,
        data: default_data(kind),
        position: GridPoint::new(x, y),
        rotation: Rotation::R0,
        mirror: false,
        part: None,
        parasitics: Default::default(),
    });
    // Starting values of the optional groups, so that switching them on gives a valid part.
    let extra: &[(&str, f64)] = match kind {
        SchematicSymbolKind::Mosfet => &[("body_r_on", 0.01), ("body_v_f0", 0.7)],
        SchematicSymbolKind::Igbt => &[("diode_r_on", 0.01), ("diode_v_f0", 0.7)],
        // Starting values of the single-pole model: a general-purpose amplifier (100 dB,
        // 1 MHz, ideal output).
        SchematicSymbolKind::OpAmp => &[("a_ol", 1e5), ("gbw", 1e6), ("r_out", 0.0)],
        // Starting values of the core group (a ferrite-like iGSE set; A_e 100 mm², V_e 1 cm³).
        SchematicSymbolKind::Transformer
        | SchematicSymbolKind::Transformer3
        | SchematicSymbolKind::Transformer4 => &[
            ("core_k", 1.0),
            ("core_alpha", 1.5),
            ("core_beta", 2.5),
            ("core_a_e", 1e-4),
            ("core_v_e", 1e-6),
        ],
        // Starting values of the core group (a ring core of A_e 100 mm²).
        SchematicSymbolKind::CmChoke => &[
            ("core_turns", 10.0),
            ("core_a_e", 1e-4),
            ("core_b_sat", 0.35),
        ],
        _ => &[],
    };
    s.params.extend(extra.iter().map(|(k, v)| param(k, *v)));
    if matches!(
        kind,
        SchematicSymbolKind::Switch | SchematicSymbolKind::Mosfet | SchematicSymbolKind::Igbt
    ) {
        s.params.extend([
            param("sine_amplitude", 0.4),
            param("sine_f_m", 50.0),
            param("sine_angle", 0.0),
        ]);
    }
    s
}

/// `symbol` (a voltage or current source) with the time function `waveform`: the parameters
/// of the new function start from the source's present level (its DC value, step end value,
/// pulse high value, sine amplitude or last PWL value), the others at editor defaults.
/// Other kinds are returned unchanged.
#[flutter_rust_bridge::frb(sync)]
pub fn schematic_symbol_with_waveform(
    symbol: SchematicSymbolDto,
    waveform: SourceWaveformKind,
) -> SchematicSymbolDto {
    if !matches!(
        symbol.kind,
        SchematicSymbolKind::VoltageSource | SchematicSymbolKind::CurrentSource
    ) {
        return symbol;
    }
    let p = Params::new(&symbol);
    let level = match symbol.waveform.unwrap_or(SourceWaveformKind::Dc) {
        SourceWaveformKind::Dc => p.get("value"),
        SourceWaveformKind::Step => p.get("v1"),
        SourceWaveformKind::Pulse => p.get("v_high"),
        SourceWaveformKind::Sine => p.get("amplitude"),
        SourceWaveformKind::Pwl => symbol
            .pwl_v
            .last()
            .copied()
            .ok_or_else(|| "no PWL point".to_string()),
    }
    .unwrap_or(1.0);
    let w = match waveform {
        SourceWaveformKind::Dc => Waveform::Dc { value: level },
        SourceWaveformKind::Step => Waveform::Step {
            v0: 0.0,
            v1: level,
            t0: 0.0,
        },
        SourceWaveformKind::Pulse => Waveform::Pulse {
            v_low: 0.0,
            v_high: level,
            delay: 0.0,
            width: 5e-6,
            period: 10e-6,
        },
        SourceWaveformKind::Sine => Waveform::Sine {
            offset: 0.0,
            amplitude: level,
            f: 50.0,
            phase: 0.0,
        },
        SourceWaveformKind::Pwl => Waveform::Pwl {
            points: vec![(0.0, 0.0), (1e-3, level)],
        },
    };
    let (k, params, t, v) = waveform_params(&w);
    SchematicSymbolDto {
        waveform: Some(k),
        params,
        pwl_t: t,
        pwl_v: v,
        ..symbol
    }
}

/// Period of the first gated symbol (switch, MOSFET, IGBT, thyristor) in s (`Pwm::period`), as the
/// default period of the periodic analyses; `None` without a gated symbol or if a symbol
/// cannot be converted.
#[flutter_rust_bridge::frb(sync)]
pub fn schematic_default_period(schematic: SchematicDto) -> Option<f64> {
    let s = to_io(&schematic).ok()?;
    s.symbols.iter().find_map(|y| match &y.data {
        SymbolData::Switch { gate, .. }
        | SymbolData::Mosfet { gate, .. }
        | SymbolData::Igbt { gate, .. } => Some(gate.period()),
        SymbolData::Thyristor { firing, .. } => Some(firing.gate().period()),
        _ => None,
    })
}

/// Signals of a run of `c`: node voltages `V(<node>)` in node order, then element currents
/// `I(<element>)` in element order (the order of [`PeriodicWaveforms::decimate`]).
fn signals(c: &Circuit) -> Vec<SignalInfo> {
    c.nodes
        .iter()
        .map(|n| SignalInfo {
            name: format!("V({n})"),
            unit: "V".into(),
            kind: SignalKind::NodeVoltage,
        })
        .chain(c.elements.iter().map(|e| SignalInfo {
            name: format!("I({})", e.name),
            unit: "A".into(),
            kind: SignalKind::ElementCurrent,
        }))
        .collect()
}

/// Runs the drawn circuit: `Schematic::to_circuit`, then the adaptive switching transient
/// (`Circuit::switching_transient_observed`) or the periodic steady state
/// (`periodic_steady_state_observed`, shooting or brute force, default tolerances of
/// `PeriodicOptions::new`), with cancel and progress through `control`. Returns the waveforms,
/// the probe signals and the average power per element over the window (transient: the last
/// `period` if it is set and shorter than `t_stop`, else the whole run; periodic: one period).
/// A thermal network that no semiconductor heats gives its temperatures over time at the ambient
/// temperature `t_ambient` in °C (finite, above −273.15); it may be all there is in the schematic.
/// Async on the Dart side. Errors: the validation errors of the schematic, invalid settings
/// and the solver errors; "cancelled by the caller" after `control.cancel()`.
pub fn schematic_simulate(
    schematic: SchematicDto,
    settings: SchematicSimDto,
    t_ambient: f64,
    control: &RunControl,
) -> Result<SchematicRunDto, String> {
    let s = to_io(&schematic)?;
    let mut observer = |p| control.state.observe(p);
    let clock = crate::run::RunClock::start();
    let settings = analysis_to_io(&settings)?;
    let run = simulate_schematic_at(&s, &settings, t_ambient, &mut observer)
        .map_err(|e| e.to_string())?;
    Ok(run_dto(&s, run, clock.elapsed_s()))
}

/// Proposal for the end time in s of a transient of a drawn thermal network that no semiconductor heats,
/// long enough for the steady state (`jouleon_io::heating_end_time`). `None` for another schematic, for one
/// with errors and without a heat capacity.
#[flutter_rust_bridge::frb(sync)]
pub fn schematic_heating_end_time(schematic: SchematicDto) -> Option<f64> {
    heating_end_time(&to_io(&schematic).ok()?)
}

/// What the thermal symbols of a schematic need for temperatures over time.
#[derive(Debug, Clone, Copy, PartialEq, Eq)]
pub enum ThermalNetworkUse {
    /// No thermal symbols.
    None,
    /// Heated by heat sources alone: a run of the editor gives the temperatures, and a run of the project
    /// if its circuit has no library parts (with them as for [`Self::Devices`]).
    Alone,
    /// Heated by semiconductors: a run of the project gives the temperatures, over time with
    /// `junction_over_time`.
    Devices,
}

/// [`ThermalNetworkUse`] of `schematic`, from its symbols.
#[flutter_rust_bridge::frb(sync)]
pub fn schematic_thermal_use(schematic: SchematicDto) -> ThermalNetworkUse {
    let kinds = || schematic.symbols.iter().map(|s| s.kind);
    if kinds().any(|k| k == SchematicSymbolKind::DeviceHeat) {
        ThermalNetworkUse::Devices
    } else if kinds().any(|k| kind_to_io(k).is_thermal()) {
        ThermalNetworkUse::Alone
    } else {
        ThermalNetworkUse::None
    }
}

/// The DTO of a run of `s`.
fn run_dto(
    s: &Schematic,
    run: jouleon_io::CircuitRun,
    compute_time_s: Option<f64>,
) -> SchematicRunDto {
    let c = &run.netlist.circuit;
    let probes = run
        .netlist
        .probes
        .iter()
        .map(|p| SchematicProbeSignal {
            name: p.name.clone(),
            signal: (p.node != NodeId::GROUND).then(|| index(p.node.0 - 1)),
        })
        .collect();
    let element_power = element_power_dto(s, &run.element_power);
    let steps = u64::try_from(run.waveforms.steps_accepted).unwrap_or(u64::MAX);
    let mut signals = signals(c);
    let mut more = Vec::new();
    let mut controller_samples = 0;
    if let Some(trace) = &run.controller {
        controller_samples = index(trace.times.len());
        for s in trace
            .inputs
            .iter()
            .chain(&trace.outputs)
            .chain(&trace.signals)
        {
            signals.push(SignalInfo {
                name: controller_signal_name(&signals, &s.name),
                unit: if s.unit == "1" { "" } else { &s.unit }.into(),
                kind: SignalKind::Controller,
            });
            more.push(held(&run.waveforms.times, &trace.times, &s.values));
        }
    }
    if let Some(t) = &run.thermal {
        let devices: Vec<String> = t
            .devices
            .iter()
            .map(|d| format!("P({})", d.device))
            .collect();
        for (name, unit, y) in run.thermal_signals() {
            signals.push(SignalInfo {
                kind: if devices.contains(&name) {
                    SignalKind::Power
                } else {
                    SignalKind::Temperature
                },
                name,
                unit: unit.into(),
            });
            more.push(y.to_vec());
        }
    }
    SchematicRunDto {
        probes,
        controller_samples,
        element_power,
        window_start: run.window_start,
        window_end: run.window_end,
        warnings: run.netlist.warnings.iter().map(diagnostic).collect(),
        steps,
        thyristors: (run.thyristors.iter())
            .map(|t| ThyristorHoldOffDto {
                name: t.name.clone(),
                hold_off: t.hold_off,
                t_q: t.t_q,
                violations: index(t.violations),
            })
            .collect(),
        residual: run.residual,
        compute_time_s,
        waveforms: PeriodicWaveforms {
            period: run.t_end,
            signals,
            result: run.waveforms,
            more,
            circuit: Some(run.netlist.circuit),
            edges: Default::default(),
        },
    }
}

/// `ctrl(<name>)`, with a number if an input and an output of the script have the same name.
fn controller_signal_name(taken: &[SignalInfo], name: &str) -> String {
    let free = |n: &String| !taken.iter().any(|s| s.name == *n);
    std::iter::once(format!("ctrl({name})"))
        .chain((2..).map(|k| format!("ctrl({name}_{k})")))
        .find(free)
        .unwrap_or_default()
}

/// The samples (`at`, `y`) at the times `t`, each held until the next one; before the first
/// sample the first value.
fn held(t: &[f64], at: &[f64], y: &[f64]) -> Vec<f64> {
    let mut k = 0;
    t.iter()
        .map(|&t| {
            while at.get(k + 1).is_some_and(|&next| next <= t) {
                k += 1;
            }
            y.get(k).copied().unwrap_or(0.0)
        })
        .collect()
}

fn element_power_dto(
    s: &Schematic,
    p: &[jouleon_io::CircuitElementPower],
) -> Vec<SchematicElementPower> {
    p.iter()
        .map(|e| SchematicElementPower {
            element: e.element.clone(),
            symbol: e.symbol.map(index),
            kind: e.symbol.map(|i| kind_of(&s.symbols[i])),
            p_w: e.p,
        })
        .collect()
}

// ---------------------------------------------------------------------------------------------
// Own-circuit projects with library parts, thermal setup and sweep (format v10)
// ---------------------------------------------------------------------------------------------

/// Losses and junction temperature of one device (mirrors `jouleon_io::CircuitDeviceResult`).
#[derive(Debug, Clone, PartialEq)]
pub struct CircuitDeviceDto {
    /// Device name: the symbol name, or `<name>.diode` for the diode of an IGBT symbol.
    pub name: String,
    /// Index of the symbol in [`SchematicDto::symbols`].
    pub symbol: u32,
    /// Part placement id.
    pub part: String,
    /// Library id of the part.
    pub library_id: String,
    /// Conduction loss in W.
    pub conduction_w: f64,
    /// Switching loss (E_on + E_off) in W.
    pub switching_w: f64,
    /// Reverse-recovery loss in W.
    pub reverse_recovery_w: f64,
    /// Where the reverse recovery of this position is counted.
    pub recovery: crate::api::RecoveryPlace,
    /// Junction temperature in °C.
    pub t_j: f64,
    /// Maximum junction temperature T_j,max of the part in °C; `None` when unknown.
    pub t_j_max: Option<f64>,
    /// Highest junction temperature of the averaging window in °C; `None` without temperatures over
    /// time.
    pub t_j_peak: Option<f64>,
}

/// Temperature of a net of the drawn thermal network (mirrors `jouleon_io::CircuitNodeTemperature`).
#[derive(Debug, Clone, PartialEq)]
pub struct ThermalNodeDto {
    /// Name of the net or of its probe.
    pub name: String,
    /// Temperature in °C, over time the mean of the averaging window.
    pub t: f64,
}

/// Result of [`project_circuit_simulate`].
#[flutter_rust_bridge::frb(non_opaque)]
pub struct CircuitProjectRunDto {
    /// Waveforms, probes and element powers (at the final junction temperatures).
    pub run: SchematicRunDto,
    /// One entry per device of a symbol with a library part, in symbol order.
    pub devices: Vec<CircuitDeviceDto>,
    /// Losses of the passive parts with data and of every common-mode choke.
    pub passives: Vec<PassiveLossDto>,
    /// Part of the losses of `passives` in W that the simulated circuit does not contain: the supply
    /// delivers it on top of `p_sources_w`.
    pub p_passives_outside_w: f64,
    /// Power delivered by the independent sources over the window in W.
    pub p_sources_w: f64,
    /// Ambient temperature in °C of the thermal coupling; `None` without coupling.
    pub t_ambient: Option<f64>,
    /// Heat-sink temperature in °C of a shared heat sink; `None` otherwise.
    pub t_sink: Option<f64>,
    /// Temperatures of the thermal network drawn in the schematic; empty without one.
    pub thermal_nodes: Vec<ThermalNodeDto>,
    /// Fixed-point iterations of the electro-thermal coupling, count.
    pub thermal_iterations: u32,
    /// Model validity warnings, display text (`jouleon_io::loss_warning_message`), e.g. a
    /// junction temperature above T_j,max. The values are computed anyway.
    pub warnings: Vec<String>,
}

/// One point of [`project_circuit_sweep`].
#[derive(Debug, Clone, PartialEq)]
pub struct CircuitSweepPointDto {
    /// Parameter value (SI unit of the parameter, °C for temperatures).
    pub value: f64,
    /// Error message of this point's run; `None` when it ran.
    pub error: Option<String>,
    /// Devices (empty on error).
    pub devices: Vec<CircuitDeviceDto>,
    /// Average power per element (empty on error).
    pub element_power: Vec<SchematicElementPower>,
    /// Power delivered by the sources in W (0 on error).
    pub p_sources_w: f64,
}

/// Result of [`project_circuit_sweep`].
#[derive(Debug, Clone, PartialEq)]
pub struct CircuitSweepRunDto {
    /// Symbol name (empty for a project-level parameter).
    pub symbol: String,
    /// Parameter key.
    pub parameter: String,
    /// One point per value, in order.
    pub points: Vec<CircuitSweepPointDto>,
}

fn device_dto(d: &jouleon_io::CircuitDeviceResult) -> CircuitDeviceDto {
    CircuitDeviceDto {
        name: d.name.clone(),
        symbol: index(d.symbol),
        part: d.part.clone(),
        library_id: d.library_id.clone(),
        conduction_w: d.conduction,
        switching_w: d.switching,
        reverse_recovery_w: d.reverse_recovery,
        recovery: crate::convert::recovery_place(d.reverse_recovery, d.turn_on, d.recovery_free),
        t_j: d.t_j,
        t_j_max: d.t_j_max,
        t_j_peak: d.t_j_peak,
    }
}

fn circuit_document(
    file: &crate::api::ProjectFileDto,
) -> Result<jouleon_io::ProjectDocument, String> {
    let doc = crate::convert::to_document(&file.project)?;
    if !matches!(doc.project.study, jouleon_io::Study::Circuit { .. }) {
        return Err("the project has no own-circuit study".into());
    }
    Ok(doc)
}

fn study_schematic(doc: &jouleon_io::ProjectDocument) -> &Schematic {
    match &doc.project.study {
        jouleon_io::Study::Circuit { schematic, .. } => schematic,
        _ => unreachable!("checked by circuit_document"),
    }
}

/// Runs the own-circuit study of `file` with its library parts (symbol `part`) and thermal
/// setup (`jouleon_io::simulate_circuit_document`): waveforms, element powers, device losses
/// and junction temperatures. Cancel and progress through `control` (progress restarts with
/// every electro-thermal iteration). Async on the Dart side. Errors: the project's or
/// schematic's errors, solver errors, thermal runaway; "cancelled by the caller".
pub fn project_circuit_simulate(
    file: crate::api::ProjectFileDto,
    control: &RunControl,
) -> Result<CircuitProjectRunDto, String> {
    let doc = circuit_document(&file)?;
    let mut observer = |p| control.state.observe(p);
    let clock = crate::run::RunClock::start();
    let r =
        jouleon_io::simulate_circuit_document(&doc, &mut observer).map_err(|e| e.to_string())?;
    let compute_time_s = clock.elapsed_s();
    let s = study_schematic(&doc);
    Ok(CircuitProjectRunDto {
        devices: r.devices.iter().map(device_dto).collect(),
        passives: r
            .passives
            .iter()
            .map(crate::passive_loss::loss_dto)
            .collect(),
        p_passives_outside_w: r.passive_loss_outside(),
        p_sources_w: r.p_sources,
        t_ambient: r.t_ambient,
        t_sink: r.t_sink,
        thermal_nodes: r
            .thermal_nodes
            .iter()
            .map(|n| ThermalNodeDto {
                name: n.name.clone(),
                t: n.t,
            })
            .collect(),
        thermal_iterations: u32::try_from(r.thermal_iterations).unwrap_or(u32::MAX),
        warnings: r
            .warnings
            .iter()
            .map(jouleon_io::loss_warning_message)
            .collect(),
        run: run_dto(s, r.run, compute_time_s),
    })
}

/// Runs the project's one-axis own-circuit sweep (`jouleon_io::sweep_circuit_document`, a
/// wrapper of the project sweep): one project run per value; a failing point records its
/// error. Cancel through `control`. Kept for one release (the report uses its per-device
/// results); new code runs any sweep with `project_sweep_grid_controlled`. Async on the Dart
/// side. Errors: no, an invalid or a multi-axis sweep, the project's errors, "cancelled by the
/// caller".
pub fn project_circuit_sweep(
    file: crate::api::ProjectFileDto,
    control: &RunControl,
) -> Result<CircuitSweepRunDto, String> {
    let doc = circuit_document(&file)?;
    let mut observer = |p| control.state.observe(p);
    let r = jouleon_io::sweep_circuit_document(&doc, &mut observer, &mut |_, _| {})
        .map_err(|e| e.to_string())?;
    let s = study_schematic(&doc);
    Ok(CircuitSweepRunDto {
        symbol: r.sweep.symbol.clone(),
        parameter: r.sweep.parameter.clone(),
        points: r
            .points
            .iter()
            .map(|p| match &p.result {
                Ok(v) => CircuitSweepPointDto {
                    value: p.value,
                    error: None,
                    devices: v.devices.iter().map(device_dto).collect(),
                    element_power: element_power_dto(s, &v.element_power),
                    p_sources_w: v.p_sources,
                },
                Err(e) => CircuitSweepPointDto {
                    value: p.value,
                    error: Some(e.clone()),
                    devices: Vec::new(),
                    element_power: Vec::new(),
                    p_sources_w: 0.0,
                },
            })
            .collect(),
    })
}

/// Keys of the parameters of `symbol` that a sweep can change
/// (`jouleon_io::schematic::symbol_parameters`; no on-state keys for a symbol with a library
/// part). Errors: the symbol's conversion errors.
#[flutter_rust_bridge::frb(sync)]
pub fn schematic_sweep_parameters(symbol: SchematicSymbolDto) -> Result<Vec<String>, String> {
    let s = to_symbol(&symbol)?;
    Ok(jouleon_io::schematic::symbol_parameters(&s)
        .into_iter()
        .map(String::from)
        .collect())
}

/// SI units of the keys of [`schematic_sweep_parameters`], in their order; empty for a dimensionless one.
/// Errors: the symbol's conversion errors.
#[flutter_rust_bridge::frb(sync)]
pub fn schematic_sweep_units(symbol: SchematicSymbolDto) -> Result<Vec<String>, String> {
    let s = to_symbol(&symbol)?;
    Ok(jouleon_io::schematic::symbol_parameters(&s)
        .into_iter()
        .map(|key| sweep_unit(&s, key))
        .collect())
}

/// SI unit of the parameter `key` of `symbol`, empty for a dimensionless one.
fn sweep_unit(symbol: &Symbol, key: &str) -> String {
    match jouleon_io::schematic::symbol_parameter_unit(symbol, key) {
        "1" => String::new(),
        unit => unit.to_string(),
    }
}

/// Checks the project's one-axis own-circuit sweep (`jouleon_io::circuit_sweep_of`) against
/// the project (symbol and parameter exist, 1 to 200 finite values); `None` when it is fine or
/// there is no sweep, else the message. Kept for one release; new code checks any sweep with
/// `project_sweep_check`.
#[flutter_rust_bridge::frb(sync)]
pub fn project_circuit_sweep_check(file: crate::api::ProjectFileDto) -> Option<String> {
    let doc = match circuit_document(&file) {
        Ok(d) => d,
        Err(e) => return Some(e),
    };
    match jouleon_io::circuit_sweep_of(&doc.project) {
        Ok(Some(w)) => jouleon_io::check_circuit_sweep(&doc.project, &w).err(),
        Ok(None) => None,
        Err(e) => Some(e),
    }
}

/// SI unit of the own-circuit sweep key `symbol`.`key` of `project` (°C for the project-level
/// `t_ambient` / `t_j`); empty when the symbol or key is unknown or dimensionless.
pub(crate) fn circuit_key_unit(project: &jouleon_io::Project, symbol: &str, key: &str) -> String {
    if symbol.trim().is_empty() {
        return "°C".into();
    }
    let jouleon_io::Study::Circuit { schematic, .. } = &project.study else {
        return String::new();
    };
    schematic
        .symbols
        .iter()
        .find(|s| s.name == symbol)
        .map(|s| sweep_unit(s, key))
        .unwrap_or_default()
}

fn controller_from_json(json: &str) -> Result<CircuitController, String> {
    serde_json::from_str(json).map_err(|e| format!("controller: {e}"))
}

fn controller_to_json(c: &CircuitController) -> String {
    // A value with text keys only; writing it cannot fail.
    serde_json::to_string(c).unwrap_or_default()
}

/// Keys of the ready-made controllers of [`schematic_new_controller`].
#[flutter_rust_bridge::frb(sync)]
pub fn schematic_controller_templates() -> Vec<String> {
    ControllerTemplate::ALL
        .iter()
        .map(|t| t.key().to_string())
        .collect()
}

/// A controller for `schematic` from the ready-made one `template`
/// ([`schematic_controller_templates`]), as [`SchematicSimDto::controller_json`]: connected to
/// the output voltage, the first inductor and the gates of the first PWM
/// (`jouleon_io::new_controller`).
#[flutter_rust_bridge::frb(sync)]
pub fn schematic_new_controller(
    schematic: SchematicDto,
    template: String,
) -> Result<String, String> {
    let t = ControllerTemplate::from_key(&template)
        .ok_or_else(|| format!("unknown controller template {template:?}"))?;
    let c = jouleon_io::new_controller(&to_io(&schematic)?, t);
    Ok(controller_to_json(&c))
}

/// The first fault of a controller: its settings, its script (compiled, not run) and its
/// connections to `schematic`; `None` when it can run.
#[flutter_rust_bridge::frb(sync)]
pub fn schematic_controller_check(
    schematic: SchematicDto,
    controller_json: String,
) -> Option<ControllerIssueDto> {
    let plain = |message: String| ControllerIssueDto {
        message,
        line: None,
        column: None,
    };
    let c = match controller_from_json(&controller_json) {
        Ok(c) => c,
        Err(e) => return Some(plain(e)),
    };
    let s = match to_io(&schematic) {
        Ok(s) => s,
        Err(e) => return Some(plain(e)),
    };
    c.check(&s).err().map(|e| ControllerIssueDto {
        message: e.message,
        line: e.line.map(index),
        column: e.column.map(index),
    })
}

/// Names of the switches that a controller can set.
#[flutter_rust_bridge::frb(sync)]
pub fn schematic_controller_gates(schematic: SchematicDto) -> Result<Vec<String>, String> {
    Ok(jouleon_io::controller_gates(&to_io(&schematic)?))
}

/// The signals a controller can measure: `v(<net>)` of labelled and probed nets in V, then
/// `i(<element>)` in A and `t(<device>)` in °C of a semiconductor with a library part.
#[flutter_rust_bridge::frb(sync)]
pub fn schematic_controller_signals(schematic: SchematicDto) -> Result<Vec<String>, String> {
    Ok(jouleon_io::controller_signals(&to_io(&schematic)?))
}

/// [`SchematicSimDto`] → the project's `jouleon_io::CircuitAnalysis` (same fields).
pub(crate) fn analysis_to_io(d: &SchematicSimDto) -> Result<CircuitAnalysis, String> {
    Ok(CircuitAnalysis {
        mode: match d.analysis {
            SchematicAnalysis::Transient => CircuitAnalysisMode::Transient,
            SchematicAnalysis::PeriodicShooting => CircuitAnalysisMode::PeriodicShooting,
            SchematicAnalysis::PeriodicBruteForce => CircuitAnalysisMode::PeriodicBruteForce,
        },
        t_stop: d.t_stop,
        h_max: d.h_max,
        period: d.period,
        dc_start: d.dc_start,
        controller: d
            .controller_json
            .as_deref()
            .map(controller_from_json)
            .transpose()?,
        emc: d
            .emc_json
            .as_deref()
            .map(crate::emc::settings_from_json)
            .transpose()?,
        passives: crate::passive_loss::from_json(d.passives_json.as_deref())?,
        junction_over_time: d
            .junction_over_time
            .as_ref()
            .map(over_time_to_io)
            .transpose()?,
        frequency_response: d
            .frequency_json
            .as_deref()
            .map(crate::frequency::settings_from_json)
            .transpose()?,
    })
}

/// `jouleon_io::CircuitAnalysis` → [`SchematicSimDto`].
pub(crate) fn analysis_from_io(a: &CircuitAnalysis) -> SchematicSimDto {
    SchematicSimDto {
        analysis: match a.mode {
            CircuitAnalysisMode::Transient => SchematicAnalysis::Transient,
            CircuitAnalysisMode::PeriodicShooting => SchematicAnalysis::PeriodicShooting,
            CircuitAnalysisMode::PeriodicBruteForce => SchematicAnalysis::PeriodicBruteForce,
        },
        t_stop: a.t_stop,
        h_max: a.h_max,
        period: a.period,
        dc_start: a.dc_start,
        controller_json: a.controller.as_ref().map(controller_to_json),
        emc_json: a.emc.as_ref().map(crate::emc::settings_to_json),
        passives_json: crate::passive_loss::to_json(&a.passives),
        junction_over_time: a.junction_over_time.as_ref().map(over_time_from_io),
        frequency_json: (a.frequency_response.as_ref()).map(crate::frequency::settings_to_json),
    }
}

fn over_time_to_io(d: &JunctionOverTimeDto) -> Result<JunctionOverTime, String> {
    Ok(JunctionOverTime {
        start: match d.start {
            JunctionStartKind::Ambient => JunctionStart::Ambient,
            JunctionStartKind::SteadyState => JunctionStart::SteadyState,
            JunctionStartKind::Temperature => JunctionStart::Temperature {
                t: d.t_start.ok_or("the start temperature is missing")?,
            },
        },
        update_interval: d.update_interval,
        c_sink: d.c_sink,
    })
}

fn over_time_from_io(j: &JunctionOverTime) -> JunctionOverTimeDto {
    let (start, t_start) = match j.start {
        JunctionStart::Ambient => (JunctionStartKind::Ambient, None),
        JunctionStart::SteadyState => (JunctionStartKind::SteadyState, None),
        JunctionStart::Temperature { t } => (JunctionStartKind::Temperature, Some(t)),
    };
    JunctionOverTimeDto {
        start,
        t_start,
        update_interval: j.update_interval,
        c_sink: j.c_sink,
    }
}

#[cfg(test)]
mod tests {
    use super::*;
    use jouleon_core::circuit::templates::{
        simulate_periodic, BuckLoad, BuckTemplate, JunctionTemperature, PeriodicTemplate,
        TemplateDevice,
    };
    use jouleon_core::circuit::{PeriodicMode, PeriodicOptions, SwitchingOptions};
    use jouleon_core::losses::MosfetParams;

    const BUCK: &str = include_str!("../tests/shared/jouleon-io/data/schematic_buck.jsch.json");

    /// A controller goes through the bridge unchanged, runs, and its samples are signals of the
    /// waveforms, held between the samples.
    #[test]
    fn a_controller_runs_and_gives_signals() {
        let d = schematic_from_json(BUCK.to_string()).unwrap();
        assert_eq!(
            schematic_controller_templates(),
            ["pi", "pid", "hysteresis", "frequency", "phase"]
        );
        assert_eq!(schematic_controller_gates(d.clone()).unwrap(), ["HS", "LS"]);
        let signals = schematic_controller_signals(d.clone()).unwrap();
        assert!(signals.contains(&"v(out)".to_string()) && signals.contains(&"i(L)".to_string()));
        let json = schematic_new_controller(d.clone(), "pi".into()).unwrap();
        assert!(schematic_new_controller(d.clone(), "x".into()).is_err());
        assert_eq!(schematic_controller_check(d.clone(), json.clone()), None);
        let settings = SchematicSimDto {
            analysis: SchematicAnalysis::Transient,
            t_stop: 95e-6,
            h_max: 0.5e-6,
            period: None,
            dc_start: false,
            controller_json: Some(json.clone()),
            emc_json: None,
            passives_json: None,
            frequency_json: None,
            junction_over_time: None,
        };
        let io = analysis_to_io(&settings).unwrap();
        assert_eq!(analysis_from_io(&io), settings);

        let run =
            schematic_simulate(d.clone(), settings.clone(), 25.0, &RunControl::new()).unwrap();
        assert_eq!(run.controller_samples, 10);
        let w = &run.waveforms;
        let find = |n: &str| w.signals().iter().position(|s| s.name == n).unwrap() as u32;
        let (v, duty) = (find("ctrl(v_out)"), find("ctrl(duty)"));
        assert_eq!(w.signals()[v as usize].unit, "V");
        assert_eq!(w.signals()[duty as usize].unit, "");
        let direct = jouleon_io::simulate_schematic(&to_io(&d).unwrap(), &io, &mut |_| {
            jouleon_core::circuit::Control::Continue
        })
        .unwrap();
        let trace = direct.controller.unwrap();
        for (index, values) in [
            (v, &trace.inputs[0].values),
            (duty, &trace.outputs[0].values),
        ] {
            let s = w.samples_in(index, 0.0, 95e-6).unwrap();
            for (t, y) in s.x.iter().zip(&s.y) {
                // The last sample not after t (sampling period 10 µs).
                let k = trace.times.iter().rposition(|at| at <= t).unwrap();
                assert_eq!(*y, values[k], "t = {t}");
            }
        }
        assert!(w.compute_signal("ctrl(error) + ctrl(v_out)".into()).is_ok());

        // A mistake has its place.
        let bad = json.replacen("fn control(m, p) {", "fn control(m, p) { let x = ;", 1);
        let issue = schematic_controller_check(d.clone(), bad.clone()).unwrap();
        let line = trace_line(&json, "fn control");
        assert_eq!(issue.line, Some(line));
        let e = schematic_simulate(
            d,
            SchematicSimDto {
                controller_json: Some(bad),
                emc_json: None,
                passives_json: None,
                frequency_json: None,
                ..settings
            },
            25.0,
            &RunControl::new(),
        )
        .err()
        .unwrap();
        assert!(e.contains(&format!("line {line}")), "{e}");
    }

    /// 10 W into 100 J/K with 2 K/W to ambient at 30 °C and no circuit, open second pins: τ = 200 s.
    #[test]
    fn simulates_a_thermal_network_alone() {
        let new = |kind, x, y| schematic_new_symbol(kind, x, y, Vec::new());
        let mut source = new(SchematicSymbolKind::HeatSource, 0, 2);
        source.params = vec![param("p", 10.0)];
        let mut mass = new(SchematicSymbolKind::ThermalCapacitor, 0, 2);
        mass.params = vec![param("c_th", 100.0)];
        let mut path = new(SchematicSymbolKind::ThermalResistor, 0, 2);
        path.params = vec![param("r_th", 2.0)];
        // Side by side on a wire at y = 0, the resistor ends at the ambient symbol.
        let pins = schematic_pin_offsets(SchematicSymbolKind::HeatSource);
        assert_eq!((pins[1].x, pins[1].y), (0, 2));
        (mass.x, path.x) = (6, 12);
        mass.name = "Cth1".into();
        path.name = "Rth1".into();
        let d = SchematicDto {
            title: String::new(),
            symbols: vec![
                source,
                mass,
                path,
                new(SchematicSymbolKind::ThermalAmbient, 12, 4),
            ],
            wires: vec![SchematicWireDto {
                points: [0, 6, 12].map(|x| GridPointDto { x, y: 0 }).to_vec(),
            }],
            junctions: vec![GridPointDto { x: 6, y: 0 }],
        };
        assert_eq!(schematic_thermal_use(d.clone()), ThermalNetworkUse::Alone);
        assert_eq!(schematic_heating_end_time(d.clone()), Some(1000.0));
        let settings = SchematicSimDto {
            t_stop: 1000.0,
            ..analysis_from_io(&CircuitAnalysis::default())
        };
        let run = schematic_simulate(d, settings, 30.0, &RunControl::new()).unwrap();
        assert_eq!(run.warnings.len(), 2, "{:?}", run.warnings);
        let [signal] = &run.waveforms.signals[..] else {
            panic!("{:?}", run.waveforms.signals);
        };
        assert_eq!(signal.kind, SignalKind::Temperature);
        let (t, y) = (&run.waveforms.result.times, &run.waveforms.more[0]);
        for (t, y) in t.iter().zip(y) {
            assert!((y - (50.0 - 20.0 * (-t / 200.0).exp())).abs() < 1e-9);
        }
        assert_eq!(schematic_thermal_use(buck()), ThermalNetworkUse::None);
        assert_eq!(schematic_heating_end_time(buck()), None);
    }

    /// Line (from 1) of the script that starts with `text`.
    fn trace_line(json: &str, text: &str) -> u32 {
        let c = controller_from_json(json).unwrap();
        index(c.script.lines().position(|l| l.starts_with(text)).unwrap()) + 1
    }

    #[test]
    fn nets_map_the_io_extraction() {
        let d = schematic_from_json(BUCK.to_string()).unwrap();
        let io = to_io(&d).unwrap().nets();
        let n = schematic_nets(d.clone()).unwrap();
        assert_eq!(n.count as usize, io.count);
        assert_eq!(n.wires.len(), d.wires.len());
        assert_eq!(n.symbol_pins.len(), d.symbols.len());
        for (dto, io) in n.symbol_pins.iter().zip(&io.pins) {
            let io: Vec<u32> = io.iter().map(|&k| k as u32).collect();
            assert_eq!(dto.pins, io);
        }
        // A dot on nothing has no net.
        let mut d = d;
        d.junctions.push(GridPointDto { x: 999, y: 999 });
        let n = schematic_nets(d).unwrap();
        assert_eq!(n.junctions.last(), Some(&-1));
    }

    /// A transformer symbol with `n` windings and optional core data, in the io model.
    fn transformer(n: usize, core: bool) -> Symbol {
        Symbol {
            name: "T1".into(),
            data: SymbolData::Transformer {
                l_m: 250e-6,
                windings: (1..=n)
                    .map(|k| SymbolWinding {
                        turns: 4.0 * k as f64,
                        r: 0.01 * k as f64,
                        l_leak: 1e-6 * k as f64,
                        i0: 0.5 * k as f64,
                    })
                    .collect(),
                core: core.then_some(TransformerCore {
                    steinmetz: SteinmetzParams {
                        k: 12.0,
                        alpha: 1.4,
                        beta: 2.6,
                    },
                    a_e: 1.2e-4,
                    v_e: 3.4e-6,
                }),
            },
            position: GridPoint::new(5, 6),
            rotation: Rotation::R90,
            mirror: true,
            part: None,
            parasitics: Default::default(),
        }
    }

    /// The transformer symbol crosses the bridge without loss (two, three and four windings, with
    /// and without core data), its pins are the io pin tables and its parameters are defined.
    #[test]
    fn transformer_is_lossless_through_the_dto() {
        for (n, core) in [
            (2, false),
            (2, true),
            (3, false),
            (3, true),
            (4, false),
            (4, true),
        ] {
            let io = transformer(n, core);
            let dto = from_symbol(&io);
            let kind = match n {
                3 => SchematicSymbolKind::Transformer3,
                4 => SchematicSymbolKind::Transformer4,
                _ => SchematicSymbolKind::Transformer,
            };
            assert_eq!(dto.kind, kind);
            assert_eq!(to_symbol(&dto).unwrap(), io, "{n} windings, core {core}");
            // Pins: the io table of the winding count, mapped by the io transform.
            let pins = schematic_symbol_pins(kind, 5, 6, 90, true).unwrap();
            let table = transformer_pin_offsets(n);
            assert_eq!(pins.len(), table.len());
            assert_eq!(schematic_pin_offsets(kind).len(), 2 * n);
            for (p, d) in pins.iter().zip(table) {
                let o = transform(GridPoint::new(d.x, d.y), Rotation::R90, true);
                assert_eq!((p.x, p.y), (5 + o.x, 6 + o.y));
            }
            // Every parameter has a definition, every defined parameter is present (the
            // flagged core group only with its flag).
            let defs = schematic_param_defs(kind, None);
            for p in &dto.params {
                assert!(defs.iter().any(|d| d.key == p.key), "{}", p.key);
            }
            for d in &defs {
                let present = dto.params.iter().any(|p| p.key == d.key);
                let core_off = d.enabled_by.as_deref() == Some("core") && !core;
                assert_eq!(present, !core_off, "{}", d.key);
            }
            // The keys of the symbol parameters are those of `jouleon-io` (sweeps).
            for key in jouleon_io::schematic::symbol_parameters(&io) {
                assert!(defs.iter().any(|d| d.key == key), "{key}");
            }
        }
    }

    /// A new transformer is valid as it stands and survives the bridge as a schematic.
    #[test]
    fn new_transformer_symbols_are_valid() {
        for kind in [
            SchematicSymbolKind::Transformer,
            SchematicSymbolKind::Transformer3,
            SchematicSymbolKind::Transformer4,
        ] {
            let s = schematic_new_symbol(kind, 0, 0, vec![]);
            assert_eq!(s.name, "T1");
            let io = to_symbol(&s).unwrap();
            let mut schematic = Schematic::default();
            schematic.symbols.push(io);
            assert_eq!(to_io(&from_io(&schematic)).unwrap(), schematic, "{kind:?}");
            // Switching the core group on gives a valid core.
            let mut with_core = s.clone();
            for p in &mut with_core.params {
                if p.key == "core" {
                    p.value = 1.0;
                }
            }
            assert!(matches!(
                to_symbol(&with_core).unwrap().data,
                SymbolData::Transformer { core: Some(_), .. }
            ));
        }
        assert!(schematic_symbol_kinds().contains(&SchematicSymbolKind::Transformer));
        assert!(schematic_symbol_kinds().contains(&SchematicSymbolKind::Transformer3));
        assert!(schematic_symbol_kinds().contains(&SchematicSymbolKind::Transformer4));
    }

    /// The controlled symbols are in the palette, start with a name and valid defaults, map to
    /// the io pin table and cross the bridge without loss.
    #[test]
    fn controlled_symbols_are_in_the_palette_and_lossless() {
        for (kind, name, keys) in [
            (SchematicSymbolKind::Vcvs, "E1", vec!["gain"]),
            (SchematicSymbolKind::Vccs, "G1", vec!["gm"]),
            (
                SchematicSymbolKind::OpAmp,
                "U1",
                vec!["single_pole", "a_ol", "gbw", "r_out"],
            ),
        ] {
            assert!(schematic_symbol_kinds().contains(&kind), "{kind:?}");
            let s = schematic_new_symbol(kind, 3, 4, vec![]);
            assert_eq!(s.name, name);
            let defs: Vec<String> = schematic_param_defs(kind, None)
                .into_iter()
                .map(|d| d.key)
                .collect();
            assert_eq!(defs, keys);
            let io = to_symbol(&s).unwrap();
            // The new symbol lists the starting values of the switched-off model too.
            let back = from_symbol(&io);
            assert!(back.params.iter().all(|p| s.params.contains(p)));
            assert_eq!(to_symbol(&back).unwrap(), io);
            if kind == SchematicSymbolKind::OpAmp {
                let mut on = s.clone();
                for p in &mut on.params {
                    if p.key == "single_pole" {
                        p.value = 1.0;
                    }
                }
                let SymbolData::OpAmp { model: Some(m) } = to_symbol(&on).unwrap().data else {
                    panic!("single-pole flag ignored")
                };
                assert_eq!((m.a_ol, m.gbw, m.r_out), (1e5, 1e6, 0.0));
                assert_eq!(from_symbol(&to_symbol(&on).unwrap()).params, on.params);
            }
            assert_eq!(schematic_pin_offsets(kind).len(), 4);
            assert_eq!(
                schematic_pin_offsets(kind)
                    .iter()
                    .map(|p| (p.x, p.y))
                    .collect::<Vec<_>>(),
                pin_offsets(io.kind())
                    .iter()
                    .map(|p| (p.x, p.y))
                    .collect::<Vec<_>>()
            );
        }
    }

    /// The buck of the fixture as a core template (same as `jouleon-io/tests/schematic.rs`):
    /// 48 V, D = 0.25, 100 kHz, 22 µH, 100 µF, 10 A sink, 10 mΩ MOSFETs without body diodes.
    fn buck_template() -> PeriodicTemplate {
        let m = MosfetParams {
            r_ds_on_25: 0.01,
            r_ds_on_tc: 0.005,
            e_on_ref: 1e-6,
            e_off_ref: 1e-6,
            i_ref: 10.0,
            v_ref: 48.0,
            e_on_tc: 0.0,
            e_off_tc: 0.0,
            freewheel: Default::default(),
        };
        let fet = TemplateDevice::Mosfet {
            params: m,
            body_diode: None,
        };
        PeriodicTemplate::Buck(BuckTemplate {
            v_in: 48.0,
            duty: 0.25,
            f_sw: 100e3,
            t_dead: 0.0,
            l: 22e-6,
            r_l: 0.0,
            c_out: 100e-6,
            esr: 0.0,
            load: BuckLoad::CurrentSink { i: 10.0 },
            high_side: fet.clone(),
            low_side: fet,
        })
    }

    fn buck() -> SchematicDto {
        schematic_from_json(BUCK.to_string()).unwrap()
    }

    #[test]
    fn json_round_trip_is_lossless() {
        let s = Schematic::from_json(BUCK).unwrap();
        let d = buck();
        assert_eq!(to_io(&d).unwrap(), s);
        let back = schematic_from_json(schematic_to_json(d.clone()).unwrap()).unwrap();
        assert_eq!(back, d);
        assert!(schematic_validate(d).is_empty());
    }

    #[test]
    fn every_kind_round_trips_with_its_param_defs() {
        for kind in schematic_symbol_kinds() {
            let s = schematic_new_symbol(kind, 3, 4, vec!["R1".into()]);
            let io = to_symbol(&s).unwrap();
            assert_eq!(io.kind(), kind_to_io(kind));
            // Every parameter of the DTO has a definition (with its flag group switched on).
            let defs: Vec<String> = schematic_param_defs(kind, s.waveform)
                .into_iter()
                .map(|d| d.key)
                .collect();
            for p in &s.params {
                assert!(defs.contains(&p.key), "{kind:?}: {}", p.key);
            }
            // Map back: the DTO from `jouleon-io` carries no values of switched-off groups.
            let again = from_symbol(&io);
            assert_eq!(to_symbol(&again).unwrap(), io);
        }
        assert_eq!(
            schematic_new_symbol(SchematicSymbolKind::Resistor, 0, 0, vec!["R1".into()]).name,
            "R2"
        );
        assert_eq!(
            schematic_new_symbol(SchematicSymbolKind::Ground, 0, 0, vec![]).name,
            ""
        );
        // Switching the body diode on uses the listed starting values.
        let mut m = schematic_new_symbol(SchematicSymbolKind::Mosfet, 0, 0, vec![]);
        m.params
            .iter_mut()
            .find(|p| p.key == "body_diode")
            .unwrap()
            .value = 1.0;
        match symbol_data(&m).unwrap() {
            SymbolData::Mosfet { body_diode, .. } => assert_eq!(
                body_diode,
                Some(AntiparallelDiode {
                    r_on: 0.01,
                    v_f0: 0.7
                })
            ),
            d => panic!("{d:?}"),
        }
        // The synchronous-rectifier flag is off for a new MOSFET and round-trips when on.
        let mut m = schematic_new_symbol(SchematicSymbolKind::Mosfet, 0, 0, vec![]);
        let sr = |m: &SchematicSymbolDto| match symbol_data(m).unwrap() {
            SymbolData::Mosfet {
                synchronous_rectifier,
                ..
            } => synchronous_rectifier,
            d => panic!("{d:?}"),
        };
        assert!(!sr(&m));
        m.params
            .iter_mut()
            .find(|p| p.key == "synchronous_rectifier")
            .unwrap()
            .value = 1.0;
        assert!(sr(&m));
        let io = to_symbol(&m).unwrap();
        assert!(sr(&from_symbol(&io)));
    }

    #[test]
    fn waveform_change_keeps_the_level() {
        let v = schematic_new_symbol(SchematicSymbolKind::VoltageSource, 0, 0, vec![]);
        for k in [
            SourceWaveformKind::Step,
            SourceWaveformKind::Pulse,
            SourceWaveformKind::Sine,
            SourceWaveformKind::Pwl,
            SourceWaveformKind::Dc,
        ] {
            let w = schematic_symbol_with_waveform(v.clone(), k);
            assert_eq!(w.waveform, Some(k));
            let back = schematic_symbol_with_waveform(w, SourceWaveformKind::Dc);
            assert_eq!(back.params, vec![param("value", 10.0)], "{k:?}");
        }
    }

    #[test]
    fn pins_come_from_the_io_table() {
        // MOSFET at (10, 20), 90° clockwise: drain (0, −2) → (2, 0), source (0, 2) → (−2, 0)
        // (worked out by hand on screen axes, as in jouleon-io/tests/schematic.rs).
        let p = schematic_symbol_pins(SchematicSymbolKind::Mosfet, 10, 20, 90, false).unwrap();
        assert_eq!(
            p,
            vec![GridPointDto { x: 12, y: 20 }, GridPointDto { x: 8, y: 20 }]
        );
        assert!(schematic_symbol_pins(SchematicSymbolKind::Mosfet, 0, 0, 45, false).is_err());
        let offs = schematic_pin_offsets(SchematicSymbolKind::Diode);
        assert_eq!(offs[0].name, "anode");
        assert_eq!((offs[0].x, offs[0].y), (0, -2));
    }

    #[test]
    fn diagnostics_carry_the_symbol_index() {
        let mut d = buck();
        // A resistor with a negative value and a missing parameter at the end.
        let mut r = schematic_new_symbol(SchematicSymbolKind::Resistor, 40, 0, vec![]);
        r.params[0].value = -1.0;
        d.symbols.push(r);
        let diags = schematic_validate(d.clone());
        let i = index(d.symbols.len() - 1);
        assert!(diags
            .iter()
            .any(|x| x.symbol == Some(i) && x.severity == SchematicSeverity::Error));
        d.symbols.last_mut().unwrap().params.clear();
        let diags = schematic_validate(d);
        assert_eq!(diags.len(), 1);
        assert_eq!(diags[0].symbol, Some(i));
        assert!(diags[0].message.contains("parameter r is missing"));
    }

    #[test]
    fn spice_export_and_import() {
        let text = schematic_to_spice(buck()).unwrap();
        let back = schematic_from_spice(text).unwrap();
        // The export gives each gated switch its own control source, so the import has more
        // elements; it must build without errors (the control sources are warnings only).
        let c1 = to_io(&back).unwrap().to_circuit().unwrap().circuit;
        for name in ["HS", "LS", "L", "C"] {
            assert!(c1.elements.iter().any(|e| e.name.ends_with(name)), "{name}");
        }
        assert!(schematic_validate(back)
            .iter()
            .all(|d| d.severity == SchematicSeverity::Warning));
    }

    /// Acceptance 2 of V20-APP-01: the buck drawn in the editor (fixture, through the DTO)
    /// simulates like the core template.
    #[test]
    fn drawn_buck_simulates_like_the_template() {
        let template = buck_template();
        let tc = template.build(&[25.0, 25.0]).unwrap();
        let d = buck();
        assert_eq!(schematic_default_period(d.clone()), Some(10e-6));

        // Transient over three periods: identical to the template circuit's.
        let control = RunControl::new();
        let run = schematic_simulate(
            d.clone(),
            SchematicSimDto {
                analysis: SchematicAnalysis::Transient,
                t_stop: 30e-6,
                h_max: 0.1e-6,
                period: Some(10e-6),
                dc_start: false,
                controller_json: None,
                emc_json: None,
                passives_json: None,
                frequency_json: None,
                junction_over_time: None,
            },
            25.0,
            &control,
        )
        .unwrap();
        let reference = tc
            .circuit
            .switching_transient(&SwitchingOptions::new(30e-6, 0.1e-6), None)
            .unwrap();
        assert_eq!(run.waveforms.result, reference);
        // Window: the last period, [t_stop − T, t_stop] (rounding of the subtraction allowed).
        assert!((run.window_start - 20e-6).abs() < 1e-18);
        assert_eq!(run.window_end, 30e-6);
        assert!(control.progress().steps > 0);
        // The Rust side reports its wall-clock time of the run (finite, ≥ 0).
        let t = run.compute_time_s.unwrap();
        assert!(t.is_finite() && t >= 0.0);
        let out = run
            .probes
            .iter()
            .find(|p| p.name == "v_out")
            .and_then(|p| p.signal)
            .unwrap();
        assert_eq!(run.waveforms.signals[out as usize].name, "V(out)");

        // Periodic steady state (shooting): element powers as the template path's
        // `simulate_periodic` at T_j = 25 °C, and against the closed form.
        let run = schematic_simulate(
            d,
            SchematicSimDto {
                analysis: SchematicAnalysis::PeriodicShooting,
                t_stop: 0.0,
                h_max: 0.1e-6,
                period: Some(10e-6),
                dc_start: false,
                controller_json: None,
                emc_json: None,
                passives_json: None,
                frequency_json: None,
                junction_over_time: None,
            },
            25.0,
            &RunControl::new(),
        )
        .unwrap();
        assert!(run.residual.unwrap() < 1e-6);
        let opts = PeriodicOptions::new(PeriodicMode::Shooting, 0.1e-6);
        let tp = simulate_periodic(&template, &JunctionTemperature::Fixed(25.0), &opts).unwrap();
        for e in &run.element_power {
            let p_t = tp.power(&e.element).unwrap();
            assert!(
                (e.p_w - p_t).abs() <= 1e-6 * p_t.abs().max(1.0),
                "{}: {} vs {}",
                e.element,
                e.p_w,
                p_t
            );
        }
        // Independent check: ideal CCM buck, conduction loss R_on·D·(I² + ΔI²/12) of the high
        // side and R_on·(1 − D)·(I² + ΔI²/12) of the low side with ΔI = (V_in − V_out)·D/(L·f)
        // (Erickson & Maksimović, 3rd ed., ch. 2 and 4). 1 % covers the capacitor ripple and
        // the drops of the 10 mΩ switches, which the closed form neglects.
        let di = (48.0 - 12.0) * 0.25 / (22e-6 * 100e3);
        let i2 = 100.0 + di * di / 12.0;
        let p = |name: &str| {
            run.element_power
                .iter()
                .find(|e| e.element == name)
                .unwrap()
                .p_w
        };
        assert!(
            (p("HS") / (0.01 * 0.25 * i2) - 1.0).abs() < 0.01,
            "{}",
            p("HS")
        );
        assert!(
            (p("LS") / (0.01 * 0.75 * i2) - 1.0).abs() < 0.01,
            "{}",
            p("LS")
        );
        let hs = run
            .element_power
            .iter()
            .find(|e| e.element == "HS")
            .unwrap();
        assert_eq!(hs.kind, Some(SchematicSymbolKind::Mosfet));
        assert_eq!(hs.symbol, Some(1));
    }

    #[test]
    fn invalid_schematics_and_settings_are_errors() {
        let control = RunControl::new();
        let sim = SchematicSimDto {
            analysis: SchematicAnalysis::PeriodicShooting,
            t_stop: 1e-3,
            h_max: 1e-6,
            period: None,
            dc_start: false,
            controller_json: None,
            emc_json: None,
            passives_json: None,
            frequency_json: None,
            junction_over_time: None,
        };
        let e = schematic_simulate(buck(), sim.clone(), 25.0, &control)
            .err()
            .unwrap();
        assert!(e.contains("needs a period"), "{e}");
        let mut lone = schematic_new();
        lone.symbols.push(schematic_new_symbol(
            SchematicSymbolKind::Resistor,
            0,
            0,
            vec![],
        ));
        let e = schematic_simulate(lone, sim, 25.0, &control).err().unwrap();
        assert!(e.contains("invalid schematic"), "{e}");
    }

    /// Own-circuit project (format v9): the DTO round trip through the project file keeps the
    /// schematic and the analysis, and a mismatching topology / study field is an error.
    #[test]
    fn circuit_project_round_trips_through_the_file() {
        use crate::api::{
            project_file_from_json, project_file_new, project_file_to_json, project_validate,
            CircuitStudyDto, Topology,
        };
        let mut f = project_file_new(Topology::Circuit);
        assert!(f.project.study.circuit.is_some());
        let schematic = schematic_from_spice(
            "RC\nV1 in 0 DC 10\nR1 in out 1k\nC1 out 0 1uF IC=0\n.end\n".into(),
        )
        .unwrap();
        let analysis = SchematicSimDto {
            analysis: SchematicAnalysis::PeriodicShooting,
            t_stop: 2e-3,
            h_max: 1e-7,
            period: Some(1e-5),
            dc_start: true,
            controller_json: None,
            emc_json: None,
            passives_json: None,
            frequency_json: None,
            junction_over_time: None,
        };
        f.project.study.circuit = Some(CircuitStudyDto {
            schematic: schematic.clone(),
            analysis: analysis.clone(),
            junction_temperature: None,
        });
        let json = project_file_to_json(f.clone()).unwrap();
        assert!(json.contains("\"type\": \"circuit\""));
        let back = project_file_from_json(json.clone()).unwrap();
        let c = back.project.study.circuit.as_ref().unwrap();
        assert_eq!(c.schematic, schematic);
        assert_eq!(c.analysis, analysis);
        assert_eq!(project_file_to_json(back).unwrap(), json);

        let mut wrong = f.project.clone();
        wrong.study.topology = Topology::Buck;
        assert!(project_validate(wrong).is_err());
        let mut missing = f.project;
        missing.study.circuit = None;
        assert!(project_validate(missing).is_err());
    }
}
