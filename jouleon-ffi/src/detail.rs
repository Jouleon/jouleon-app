//! Real switching edges: the closer look at an edge of a run with ideal switches, the double-pulse
//! test, and the datasheet values of the devices for both.
//!
//! This module is a `rust_input` of `flutter_rust_bridge` (see `app/flutter_rust_bridge.yaml`);
//! the generated Dart code lives in `app/lib/src/rust/detail.dart`. Pure mapping onto
//! `jouleon_io::detail`, which chooses the window; `jouleon-core` calculates it.

use jouleon_core::circuit::detailed::{
    CapacitancePoint, DetailedResult, EdgeFigures, GateDrive, Package, RecoveryPoint,
};
use jouleon_io::detail::{
    gate_edges, look_closer, nearest_edge, DetailSettings, DoublePulseSetup, GateEdge,
};
use jouleon_library::{
    builtin_detailed_mosfets, BodyDiode, DatasheetRef, DetailedMosfet, ExtractedBy, Source,
    TransferPoint,
};
use serde::{Deserialize, Serialize};

use crate::api::{DecimatedSeries, PeriodicWaveforms, RunControl, SignalInfo, SignalKind};

/// Version of the file with the devices of the user.
const FILE_VERSION: u32 = 1;

/// An edge of a MOSFET in a run with ideal switches.
#[derive(Debug, Clone, PartialEq)]
pub struct SwitchEdgeDto {
    /// Position in the run, from 0.
    pub index: u32,
    /// Number of edges of the run.
    pub count: u32,
    /// Time in s.
    pub t: f64,
    /// Name of the MOSFET.
    pub element: String,
    /// `true`: turned on.
    pub turned_on: bool,
    /// Commutated current in A.
    pub current: f64,
}

/// One point of the transfer characteristic.
#[derive(Debug, Clone, Copy, PartialEq)]
pub struct TransferPointDto {
    /// Gate voltage in V.
    pub v_gs: f64,
    /// Drain current in A.
    pub i_d: f64,
}

/// One row of the capacitance figure.
#[derive(Debug, Clone, Copy, PartialEq)]
pub struct CapacitanceRowDto {
    /// Drain-source voltage in V.
    pub v_ds: f64,
    /// Input capacitance in F.
    pub c_iss: f64,
    /// Output capacitance in F.
    pub c_oss: f64,
    /// Reverse transfer capacitance in F.
    pub c_rss: f64,
}

/// Recovery test point of the body diode.
#[derive(Debug, Clone, Copy, PartialEq)]
pub struct RecoveryPointDto {
    /// Forward current in A.
    pub i_f: f64,
    /// Slope of the falling current in A/s.
    pub di_dt: f64,
    /// Recovery charge in C.
    pub q_rr: f64,
    /// Peak recovery current in A.
    pub i_rm: f64,
}

/// Body diode.
#[derive(Debug, Clone, Copy, PartialEq)]
pub struct BodyDiodeDto {
    /// Threshold voltage at 25 °C in V.
    pub v_f0: f64,
    /// Its temperature coefficient in V/K.
    pub v_f0_tc: f64,
    /// Slope resistance at 25 °C in Ω.
    pub r_f: f64,
    /// Its relative temperature coefficient in 1/K.
    pub r_f_tc: f64,
    /// `None`: no recovery.
    pub recovery: Option<RecoveryPointDto>,
}

/// Datasheet the values come from.
#[derive(Debug, Clone, PartialEq)]
pub struct DetailSourceDto {
    /// Title of the datasheet.
    pub title: String,
    /// Manufacturer.
    pub manufacturer: String,
    /// Revision or date.
    pub revision: String,
    /// Pages of the values.
    pub page: String,
    /// Who typed the values.
    pub by: String,
}

/// Datasheet values of a MOSFET for real switching edges (`jouleon_library::DetailedMosfet`).
#[derive(Debug, Clone, PartialEq)]
pub struct DetailedDeviceDto {
    /// Unique id.
    pub id: String,
    /// Description.
    pub description: String,
    /// Voltage rating in V.
    pub v_ds_max: f64,
    /// Lower point of the transfer characteristic.
    pub transfer_low: TransferPointDto,
    /// Upper point of the transfer characteristic.
    pub transfer_high: TransferPointDto,
    /// Exponent of the transfer characteristic, dimensionless.
    pub alpha: f64,
    /// Temperature coefficient of the threshold voltage in V/K.
    pub v_th_tc: f64,
    /// Exponent of the fall of the transfer coefficient with temperature, dimensionless.
    pub mobility_exp: f64,
    /// Channel-length modulation in 1/V.
    pub lambda: f64,
    /// Fall of the threshold voltage per volt of V_DS in V/V.
    pub dibl: f64,
    /// Gate voltage of R_DS(on) in V.
    pub v_gs_on: f64,
    /// R_DS(on) at 25 °C in Ω.
    pub r_ds_on_25: f64,
    /// Relative temperature coefficient of R_DS(on) in 1/K.
    pub r_ds_on_tc: f64,
    /// Internal gate resistance in Ω.
    pub r_g_int: f64,
    /// Capacitances over V_DS.
    pub capacitances: Vec<CapacitanceRowDto>,
    /// `None` for a GaN HEMT.
    pub body: Option<BodyDiodeDto>,
    /// Drain inductance of the package in H.
    pub l_d: f64,
    /// Source inductance of the package in H.
    pub l_s: f64,
    /// Inductance of the gate loop in H.
    pub l_g: f64,
    /// The gate driver has a source terminal of its own.
    pub kelvin_source: bool,
    /// Datasheet; `None` for a generic example.
    pub source: Option<DetailSourceDto>,
}

/// Gate drive of the MOSFETs.
#[derive(Debug, Clone, Copy, PartialEq)]
pub struct GateDriveDto {
    /// Driver voltage of the on state in V.
    pub v_on: f64,
    /// Driver voltage of the off state in V.
    pub v_off: f64,
    /// Turn-on gate resistance outside the device in Ω.
    pub r_g_on: f64,
    /// Turn-off gate resistance outside the device in Ω.
    pub r_g_off: f64,
    /// Rise and fall time of the driver voltage in s.
    pub t_edge: f64,
}

/// Settings of [`switching_edge_detail`].
#[derive(Debug, Clone, PartialEq)]
pub struct EdgeDetailSettingsDto {
    /// Time of the edge in s ([`SwitchEdgeDto::t`]).
    pub t_edge: f64,
    /// Window before the edge in s.
    pub t_before: f64,
    /// Window after the edge in s.
    pub t_after: f64,
    /// Extra delay of every turn-on in s, for a bridge drawn without dead time.
    pub t_dead: f64,
    /// Junction temperature in °C.
    pub t_j: f64,
    /// Stray inductance in the drain lead of every MOSFET in H.
    pub l_stray: f64,
    /// Gate drive of every MOSFET.
    pub drive: GateDriveDto,
    /// Every MOSFET of the circuit.
    pub device: DetailedDeviceDto,
}

/// Settings of [`double_pulse_run`].
#[derive(Debug, Clone, PartialEq)]
pub struct DoublePulseSettingsDto {
    /// Bus voltage in V.
    pub v_bus: f64,
    /// Load current in A.
    pub i_load: f64,
    /// Junction temperature in °C.
    pub t_j: f64,
    /// Stray inductance of the commutation loop without the packages in H.
    pub l_loop: f64,
    /// Resistance of the commutation loop in Ω; it damps the ringing.
    pub r_loop: f64,
    /// Gate drive of both devices.
    pub drive: GateDriveDto,
    /// Both devices of the half bridge.
    pub device: DetailedDeviceDto,
}

/// Figures of one device over the window.
#[derive(Debug, Clone, PartialEq)]
pub struct DeviceFiguresDto {
    /// Name of the device.
    pub element: String,
    /// Heat in the chip over the window in J.
    pub heat: f64,
    /// Largest drain-source (diode: reverse) voltage in V.
    pub v_ds_peak: f64,
    /// Largest drain current in A.
    pub i_d_peak: f64,
    /// Largest gate voltage in V; `None` for a diode.
    pub v_gs_peak: Option<f64>,
    /// Voltage rating in V; `None` for a diode.
    pub v_ds_max: Option<f64>,
}

/// Result of [`switching_edge_detail`].
#[flutter_rust_bridge::frb(non_opaque)]
pub struct EdgeDetailDto {
    /// Waveforms of the devices.
    pub waveforms: EdgeWaveforms,
    /// Figures per device.
    pub devices: Vec<DeviceFiguresDto>,
    /// What to know about the result.
    pub notes: Vec<String>,
}

/// Figures of one edge of the double pulse.
#[derive(Debug, Clone, PartialEq)]
pub struct PulseFiguresDto {
    /// Switching energy between the limits of a datasheet measurement in J.
    pub energy: f64,
    /// Loss of the ringing after the edge in J.
    pub loop_loss: f64,
    /// Slope of the voltage in V/s.
    pub dv_dt: f64,
    /// Slope of the current in A/s.
    pub di_dt: f64,
    /// Largest drain-source voltage in V.
    pub v_ds_peak: f64,
    /// Largest drain current in A.
    pub i_d_peak: f64,
}

/// Result of [`double_pulse_run`].
#[flutter_rust_bridge::frb(non_opaque)]
pub struct DoublePulseDto {
    /// Waveforms of the turn-on edge.
    pub turn_on: EdgeWaveforms,
    /// Waveforms of the turn-off edge.
    pub turn_off: EdgeWaveforms,
    /// Figures of the turn-on edge.
    pub figures_on: PulseFiguresDto,
    /// Figures of the turn-off edge.
    pub figures_off: PulseFiguresDto,
    /// Recovery energy of the other device in J.
    pub e_rec: f64,
    /// Largest voltage of the other device at the turn-on in V.
    pub other_v_ds_peak: f64,
    /// Loss of a period with hard switching in J (`DoublePulseResult::loss`).
    pub loss: f64,
    /// Notes in English, e.g. a voltage above the rating (`DoublePulseSetup::notes`).
    pub notes: Vec<String>,
}

/// Waveforms of a window: V_DS, I_D and V_GS of every device, 0 s at the edge. Opaque in Dart.
#[flutter_rust_bridge::frb(opaque)]
#[derive(Debug)]
pub struct EdgeWaveforms {
    pub(crate) times: Vec<f64>,
    pub(crate) signals: Vec<SignalInfo>,
    pub(crate) data: Vec<Vec<f64>>,
}

impl EdgeWaveforms {
    /// Start in s, before the edge at 0.
    #[flutter_rust_bridge::frb(sync, getter)]
    pub fn x_start(&self) -> f64 {
        self.times.first().copied().unwrap_or(0.0)
    }

    /// End in s.
    #[flutter_rust_bridge::frb(sync, getter)]
    pub fn x_end(&self) -> f64 {
        self.times.last().copied().unwrap_or(0.0)
    }

    /// Number of time points per signal (saturates at `u32::MAX`).
    #[flutter_rust_bridge::frb(sync, getter)]
    pub fn sample_count(&self) -> u32 {
        index(self.times.len())
    }

    /// The signals in index order of [`Self::decimate`]: `V_DS(<device>)`, `I_D(<device>)`,
    /// `V_GS(<device>)`.
    #[flutter_rust_bridge::frb(sync, getter)]
    pub fn signals(&self) -> Vec<SignalInfo> {
        self.signals.clone()
    }

    /// Samples of signal `index` for `[x_min, x_max]` in s on a plot `width` pixel columns wide,
    /// like `PeriodicWaveforms::decimate`. Errors for an index out of range.
    #[flutter_rust_bridge::frb(sync)]
    pub fn decimate(
        &self,
        index: u32,
        x_min: f64,
        x_max: f64,
        width: u32,
    ) -> Result<DecimatedSeries, String> {
        let y = self
            .data
            .get(index as usize)
            .ok_or_else(|| format!("signal index {index} out of range"))?;
        Ok(crate::api::series(crate::decimate::decimate_min_max(
            &self.times,
            y,
            x_min,
            x_max,
            width as usize,
        )))
    }
}

fn index(n: usize) -> u32 {
    u32::try_from(n).unwrap_or(u32::MAX)
}

fn message(e: impl std::fmt::Display) -> String {
    let text = e.to_string();
    text.trim_start_matches("invalid parameter: ").to_owned()
}

/// Waveforms of `r` with 0 s at `t0`. A diode has no gate voltage.
fn waveforms(r: DetailedResult, t0: f64, has_gate: impl Fn(&str) -> bool) -> EdgeWaveforms {
    let mut signals = Vec::new();
    let mut data = Vec::new();
    for d in r.devices {
        let gate = has_gate(&d.name).then_some(("V_GS", "V", SignalKind::NodeVoltage, d.v_gs));
        let all = [
            Some(("V_DS", "V", SignalKind::NodeVoltage, d.v_ds)),
            Some(("I_D", "A", SignalKind::ElementCurrent, d.i_d)),
            gate,
        ];
        for (name, unit, kind, y) in all.into_iter().flatten() {
            signals.push(SignalInfo {
                name: format!("{name}({})", d.name),
                unit: unit.into(),
                kind,
            });
            data.push(y);
        }
    }
    EdgeWaveforms {
        times: r.times.iter().map(|t| t - t0).collect(),
        signals,
        data,
    }
}

pub(crate) fn detailed_device_dto(d: &DetailedMosfet) -> DetailedDeviceDto {
    let [low, high] = d.transfer.map(|p| TransferPointDto {
        v_gs: p.v_gs,
        i_d: p.i_d,
    });
    DetailedDeviceDto {
        id: d.id.clone(),
        description: d.description.clone(),
        v_ds_max: d.v_ds_max,
        transfer_low: low,
        transfer_high: high,
        alpha: d.alpha,
        v_th_tc: d.v_th_tc,
        mobility_exp: d.mobility_exp,
        lambda: d.lambda,
        dibl: d.dibl,
        v_gs_on: d.v_gs_on,
        r_ds_on_25: d.r_ds_on_25,
        r_ds_on_tc: d.r_ds_on_tc,
        r_g_int: d.r_g_int,
        capacitances: d
            .capacitances
            .iter()
            .map(|p| CapacitanceRowDto {
                v_ds: p.v_ds,
                c_iss: p.c_iss,
                c_oss: p.c_oss,
                c_rss: p.c_rss,
            })
            .collect(),
        body: d.body.map(|b| BodyDiodeDto {
            v_f0: b.v_f0,
            v_f0_tc: b.v_f0_tc,
            r_f: b.r_f,
            r_f_tc: b.r_f_tc,
            recovery: b.recovery.map(|r| RecoveryPointDto {
                i_f: r.i_f,
                di_dt: r.di_dt,
                q_rr: r.q_rr,
                i_rm: r.i_rm,
            }),
        }),
        l_d: d.package.l_d,
        l_s: d.package.l_s,
        l_g: d.package.l_g,
        kelvin_source: d.package.kelvin_source,
        source: d.source.datasheet().map(|s| DetailSourceDto {
            title: s.title.clone(),
            manufacturer: s.manufacturer.clone(),
            revision: s.revision.clone(),
            page: s.page.clone(),
            by: match &s.extracted_by {
                ExtractedBy::Manual { by } => by.clone(),
                ExtractedBy::AiImport { reviewer, .. } => reviewer.clone(),
            },
        }),
    }
}

pub(crate) fn detailed_device_from_dto(d: DetailedDeviceDto) -> DetailedMosfet {
    let point = |p: TransferPointDto| TransferPoint {
        v_gs: p.v_gs,
        i_d: p.i_d,
    };
    DetailedMosfet {
        id: d.id,
        description: d.description,
        v_ds_max: d.v_ds_max,
        transfer: [point(d.transfer_low), point(d.transfer_high)],
        alpha: d.alpha,
        v_th_tc: d.v_th_tc,
        mobility_exp: d.mobility_exp,
        lambda: d.lambda,
        dibl: d.dibl,
        v_gs_on: d.v_gs_on,
        r_ds_on_25: d.r_ds_on_25,
        r_ds_on_tc: d.r_ds_on_tc,
        capacitances: d
            .capacitances
            .into_iter()
            .map(|p| CapacitancePoint {
                v_ds: p.v_ds,
                c_iss: p.c_iss,
                c_oss: p.c_oss,
                c_rss: p.c_rss,
            })
            .collect(),
        r_g_int: d.r_g_int,
        body: d.body.map(|b| BodyDiode {
            v_f0: b.v_f0,
            v_f0_tc: b.v_f0_tc,
            r_f: b.r_f,
            r_f_tc: b.r_f_tc,
            recovery: b.recovery.map(|r| RecoveryPoint {
                i_f: r.i_f,
                di_dt: r.di_dt,
                q_rr: r.q_rr,
                i_rm: r.i_rm,
            }),
        }),
        package: Package {
            l_d: d.l_d,
            l_s: d.l_s,
            l_g: d.l_g,
            kelvin_source: d.kelvin_source,
        },
        source: match d.source {
            Some(s) => Source::Datasheet(DatasheetRef {
                title: s.title,
                manufacturer: s.manufacturer,
                document_number: None,
                revision: s.revision,
                page: s.page,
                url: None,
                extracted_by: ExtractedBy::Manual { by: s.by },
            }),
            None => Source::Example {
                note: String::new(),
            },
        },
    }
}

pub(crate) fn drive_from_dto(d: GateDriveDto) -> GateDrive {
    GateDrive {
        v_on: d.v_on,
        v_off: d.v_off,
        r_g_on: d.r_g_on,
        r_g_off: d.r_g_off,
        t_edge: d.t_edge,
    }
}

pub(crate) fn drive_to_dto(d: &GateDrive) -> GateDriveDto {
    GateDriveDto {
        v_on: d.v_on,
        v_off: d.v_off,
        r_g_on: d.r_g_on,
        r_g_off: d.r_g_off,
        t_edge: d.t_edge,
    }
}

/// The built-in generic devices.
#[flutter_rust_bridge::frb(sync)]
pub fn detailed_devices_builtin() -> Vec<DetailedDeviceDto> {
    builtin_detailed_mosfets()
        .iter()
        .map(detailed_device_dto)
        .collect()
}

/// Checks the values of `device`. The error names the field.
#[flutter_rust_bridge::frb(sync)]
pub fn detailed_device_check(device: DetailedDeviceDto) -> Result<(), String> {
    detailed_device_from_dto(device).validate().map_err(message)
}

/// File with the devices of the user.
#[derive(Serialize, Deserialize)]
struct DeviceFile {
    format_version: u32,
    mosfets: Vec<DetailedMosfet>,
}

/// Reads the file of [`detailed_devices_to_json`]. Errors: no such file, a newer version, invalid
/// values.
#[flutter_rust_bridge::frb(sync)]
pub fn detailed_devices_from_json(json: String) -> Result<Vec<DetailedDeviceDto>, String> {
    let f: DeviceFile = serde_json::from_str(&json).map_err(message)?;
    if f.format_version != FILE_VERSION {
        return Err(format!(
            "unsupported version {} of the file with detailed devices",
            f.format_version
        ));
    }
    for d in &f.mosfets {
        d.validate().map_err(message)?;
    }
    Ok(f.mosfets.iter().map(detailed_device_dto).collect())
}

/// The file text with `devices`. Errors: invalid values, an id that is used twice.
#[flutter_rust_bridge::frb(sync)]
pub fn detailed_devices_to_json(devices: Vec<DetailedDeviceDto>) -> Result<String, String> {
    let mosfets: Vec<_> = devices.into_iter().map(detailed_device_from_dto).collect();
    for (k, d) in mosfets.iter().enumerate() {
        d.validate().map_err(message)?;
        if mosfets[..k].iter().any(|o| o.id == d.id) {
            return Err(format!("duplicate part id: {}", d.id));
        }
    }
    let file = DeviceFile {
        format_version: FILE_VERSION,
        mosfets,
    };
    serde_json::to_string_pretty(&file).map_err(message)
}

fn edges(run: &PeriodicWaveforms) -> &[GateEdge] {
    run.edges.get_or_init(|| {
        run.circuit
            .as_ref()
            .map(|c| gate_edges(c, &run.result))
            .unwrap_or_default()
    })
}

fn edge_dto(all: &[GateEdge], k: usize) -> Option<SwitchEdgeDto> {
    all.get(k).map(|e| SwitchEdgeDto {
        index: index(k),
        count: index(all.len()),
        t: e.t,
        element: e.element.clone(),
        turned_on: e.on,
        current: e.current,
    })
}

/// The edge of a MOSFET in `run` closest to `t` (s); `None` if the run has none.
#[flutter_rust_bridge::frb(sync)]
pub fn switching_edge_near(run: &PeriodicWaveforms, t: f64) -> Option<SwitchEdgeDto> {
    let all = edges(run);
    let e = nearest_edge(all, t, None)?;
    let k = all.iter().position(|x| std::ptr::eq(x, e))?;
    edge_dto(all, k)
}

/// Edge `index` of the MOSFETs in `run`; `None` if there is none.
#[flutter_rust_bridge::frb(sync)]
pub fn switching_edge_at(run: &PeriodicWaveforms, index: u32) -> Option<SwitchEdgeDto> {
    edge_dto(edges(run), index as usize)
}

/// Calculates a window around an edge of `run` with real devices (`jouleon_io::detail::look_closer`),
/// with cancel through `control`. Async on the Dart side. Errors: values out of range, a circuit
/// with IGBTs or transformers, the solver's errors.
pub fn switching_edge_detail(
    run: &PeriodicWaveforms,
    settings: EdgeDetailSettingsDto,
    control: &RunControl,
) -> Result<EdgeDetailDto, String> {
    let circuit = run
        .circuit
        .as_ref()
        .ok_or("this run has no circuit to look at")?;
    let s = DetailSettings {
        t_edge: settings.t_edge,
        t_before: settings.t_before,
        t_after: settings.t_after,
        t_dead: settings.t_dead,
        t_j: settings.t_j,
        l_stray: settings.l_stray,
        drive: drive_from_dto(settings.drive),
        device: detailed_device_from_dto(settings.device),
        devices: Vec::new(),
    };
    let v = look_closer(circuit, &run.result, &s, &mut |p| control.state.observe(p))
        .map_err(message)?;
    let gated = |name: &str| {
        v.devices
            .iter()
            .any(|d| d.element == name && d.v_gs_peak.is_some())
    };
    Ok(EdgeDetailDto {
        waveforms: waveforms(v.result, s.t_edge, gated),
        devices: v
            .devices
            .iter()
            .map(|d| DeviceFiguresDto {
                element: d.element.clone(),
                heat: d.heat,
                v_ds_peak: d.v_ds_peak,
                i_d_peak: d.i_d_peak,
                v_gs_peak: d.v_gs_peak,
                v_ds_max: d.v_ds_max,
            })
            .collect(),
        notes: v.notes,
    })
}

fn figures(f: &EdgeFigures) -> PulseFiguresDto {
    PulseFiguresDto {
        energy: f.energy,
        loop_loss: f.loop_loss,
        dv_dt: f.dv_dt,
        di_dt: f.di_dt,
        v_ds_peak: f.v_ds_peak,
        i_d_peak: f.i_d_peak,
    }
}

/// Double-pulse test of a half bridge with two equal devices
/// (`jouleon_io::detail::DoublePulseSetup`). Async on the Dart side. Errors: values out of range,
/// an edge that does not finish.
pub fn double_pulse_run(settings: DoublePulseSettingsDto) -> Result<DoublePulseDto, String> {
    let setup = DoublePulseSetup {
        v_bus: settings.v_bus,
        i_load: settings.i_load,
        t_j: settings.t_j,
        device: detailed_device_from_dto(settings.device),
        freewheel: None,
        drive: drive_from_dto(settings.drive),
        l_loop: settings.l_loop,
        r_loop: settings.r_loop,
        c_load: 0.0,
    };
    let r = setup.run().map_err(message)?;
    Ok(DoublePulseDto {
        figures_on: figures(&r.on),
        figures_off: figures(&r.off),
        e_rec: r.e_rec,
        other_v_ds_peak: r.freewheel_v_peak,
        loss: r.loss(),
        notes: setup.notes(&r).map_err(message)?,
        turn_on: waveforms(r.turn_on, 0.0, |_| true),
        turn_off: waveforms(r.turn_off, 0.0, |_| true),
    })
}

#[cfg(test)]
mod tests {
    use super::*;
    use crate::schematic::{SchematicAnalysis, SchematicSimDto};

    const BUCK: &str = include_str!("../tests/shared/jouleon-io/data/schematic_buck.jsch.json");

    fn example() -> DetailedDeviceDto {
        detailed_devices_builtin().remove(0)
    }

    fn drive() -> GateDriveDto {
        GateDriveDto {
            v_on: 15.0,
            v_off: -4.0,
            r_g_on: 10.0,
            r_g_off: 5.0,
            t_edge: 5e-9,
        }
    }

    #[test]
    fn devices_survive_the_file() {
        let real = DetailedDeviceDto {
            id: "part-1".into(),
            source: Some(DetailSourceDto {
                title: "Part 1".into(),
                manufacturer: "Maker".into(),
                revision: "1".into(),
                page: "p. 4".into(),
                by: "Ada".into(),
            }),
            ..example()
        };
        let hemt = DetailedDeviceDto {
            id: "example-hemt".into(),
            body: None,
            ..example()
        };
        let all = vec![real.clone(), hemt];
        let text = detailed_devices_to_json(all.clone()).unwrap();
        assert_eq!(detailed_devices_from_json(text.clone()).unwrap(), all);
        let e = detailed_devices_to_json(vec![real.clone(), real.clone()]).unwrap_err();
        assert!(e.contains("duplicate part id"), "{e}");
        let newer = text.replace("\"format_version\": 1", "\"format_version\": 2");
        assert!(detailed_devices_from_json(newer)
            .unwrap_err()
            .contains("version 2"));
        let bad = DetailedDeviceDto {
            r_g_int: -1.0,
            ..real
        };
        assert!(detailed_device_check(bad.clone())
            .unwrap_err()
            .contains("r_g_int"));
        assert!(detailed_devices_to_json(vec![bad]).is_err());
    }

    #[test]
    fn looks_closer_at_an_edge_of_a_schematic_run() {
        let s = crate::schematic::schematic_from_json(BUCK.into()).unwrap();
        let run = crate::schematic::schematic_simulate(
            s,
            SchematicSimDto {
                analysis: SchematicAnalysis::Transient,
                t_stop: 20e-6,
                h_max: 0.1e-6,
                period: None,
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
        let w = &run.waveforms;
        let first = switching_edge_at(w, 0).unwrap();
        assert_eq!(first.index, 0);
        assert!(switching_edge_at(w, first.count).is_none());
        let edge = (0..first.count)
            .filter_map(|k| switching_edge_at(w, k))
            .find(|e| e.turned_on && e.t > 1e-6)
            .unwrap();
        let near = switching_edge_near(w, edge.t).unwrap();
        assert!((near.t - edge.t).abs() < 1e-12);

        let settings = EdgeDetailSettingsDto {
            t_edge: edge.t,
            t_before: 150e-9,
            t_after: 400e-9,
            t_dead: 60e-9,
            t_j: 25.0,
            l_stray: 5e-9,
            drive: drive(),
            device: example(),
        };
        let control = RunControl::new();
        let r = switching_edge_detail(w, settings.clone(), &control).unwrap();
        assert!((r.waveforms.x_start() + 150e-9).abs() < 1e-15);
        // The delay of the turn-on comes on top of the window after the edge.
        assert!((r.waveforms.x_end() - 460e-9).abs() < 1e-15);
        let k = r
            .waveforms
            .signals()
            .iter()
            .position(|s| s.name == format!("V_DS({})", edge.element))
            .unwrap();
        let y = r.waveforms.decimate(index(k), -150e-9, 400e-9, 50).unwrap();
        assert!(y.y[0] > 40.0 && y.y[y.y.len() - 1] < 5.0, "{:?}", y.y);
        assert!(r.waveforms.decimate(99, 0.0, 1.0, 10).is_err());
        assert!(r.devices.iter().any(|d| d.element == edge.element));

        control.cancel();
        let e = switching_edge_detail(w, settings, &control);
        assert!(e.is_err_and(|e| e.contains("cancelled")));
    }

    #[test]
    fn double_pulse_has_both_edges() {
        let settings = DoublePulseSettingsDto {
            v_bus: 800.0,
            i_load: 30.0,
            t_j: 25.0,
            l_loop: 20e-9,
            r_loop: 0.0,
            drive: drive(),
            device: example(),
        };
        let r = double_pulse_run(settings.clone()).unwrap();
        assert!(r.figures_on.energy > r.figures_off.energy && r.figures_off.energy > 0.0);
        assert!(r.figures_off.v_ds_peak > 800.0 && r.other_v_ds_peak > 800.0);
        assert!(r.figures_off.v_ds_peak.max(r.other_v_ds_peak) < 1200.0 && r.notes.is_empty());
        assert!(r.loss > r.figures_on.energy + r.e_rec);
        // A faster turn-on: only the other device goes above its rating of 1200 V.
        let fast = double_pulse_run(DoublePulseSettingsDto {
            drive: GateDriveDto {
                r_g_on: 5.0,
                ..drive()
            },
            ..settings.clone()
        })
        .unwrap();
        assert!(fast.figures_off.v_ds_peak < 1200.0);
        assert!(fast.other_v_ds_peak > 1200.0);
        assert!(fast.notes[0].starts_with("other MOSFET: the peak voltage"));
        // V_DS, I_D and V_GS of both devices.
        assert_eq!(r.turn_on.signals().len(), 6);
        assert!(r.turn_off.sample_count() > 100);
        let e = double_pulse_run(DoublePulseSettingsDto {
            l_loop: 0.0,
            ..settings
        });
        assert!(e.is_err_and(|e| e.contains("l_loop")));
    }
}
