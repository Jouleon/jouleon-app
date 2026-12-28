//! Spectrum, distortion and power of the signals of the plot page, and the mains current against the
//! limits of IEC 61000-3-2 and IEC 61000-3-12.
//!
//! This module is a `rust_input` of `flutter_rust_bridge` (see `app/flutter_rust_bridge.yaml`). Pure
//! mapping onto `jouleon_core::power` and `jouleon_io::mains`; no physics here.

use jouleon_core::mains::HarmonicMargin;
use jouleon_core::power::{signal_spectrum, SignalSpectrum};
use jouleon_io::mains::{
    analyse_mains, fundamental_frequency, MainsNote, MainsPhase, MainsPhaseResult, MainsSettings,
};
use jouleon_library::{builtin_harmonic_limits, find_harmonic_limit, HarmonicLimit};

use crate::api::Waveform;
use crate::schematic::{to_io, SchematicDto};

/// Harmonics of a signal (`jouleon_core::power::SignalSpectrum`).
#[derive(Debug, Clone, PartialEq)]
pub struct SpectrumDto {
    /// Fundamental frequency in Hz.
    pub f_1: f64,
    /// Evaluated periods, count.
    pub periods: u32,
    /// Start of the evaluated time in s.
    pub start: f64,
    /// End of the evaluated time in s.
    pub end: f64,
    /// Mean value (unit of the signal).
    pub mean: f64,
    /// RMS value of the whole signal, the mean included (unit of the signal).
    pub rms: f64,
    /// Distortion against the fundamental, dimensionless; `None` without a fundamental.
    pub thd_f: Option<f64>,
    /// Distortion against the RMS value, dimensionless.
    pub thd_r: Option<f64>,
    /// Frequencies of the orders 1, 2, … in Hz.
    pub f: Vec<f64>,
    /// RMS value per order (unit of the signal).
    pub values: Vec<f64>,
    /// The values as levels in dB against 1 (unit of the signal, RMS); −∞ for 0.
    pub levels: Vec<f64>,
}

/// Limits of harmonic currents (`jouleon_library::HarmonicLimit`).
#[derive(Debug, Clone, PartialEq)]
pub struct HarmonicLimitDto {
    /// Unique id.
    pub id: String,
    /// Name of the standard with class or table.
    pub name: String,
    /// What to check before using it, in English.
    pub note: String,
    /// Where the values come from.
    pub source: String,
    /// The limits depend on the short-circuit ratio of the point of connection.
    pub needs_r_sce: bool,
}

/// A harmonic current against its limit.
#[derive(Debug, Clone, Copy, PartialEq)]
pub struct HarmonicRowDto {
    /// Order; 0 for a sum (THC, PWHC).
    pub order: u32,
    /// Current in A (RMS).
    pub current: f64,
    /// Limit in A; `None`: no limit for this order.
    pub limit: Option<f64>,
    /// Limit − current in A; negative above the limit.
    pub margin: Option<f64>,
    /// Current/limit, dimensionless.
    pub used: Option<f64>,
}

/// Power and harmonic currents of a phase.
#[derive(Debug, Clone, PartialEq)]
pub struct PowerPhaseDto {
    /// RMS voltage in V.
    pub v_rms: f64,
    /// RMS current in A.
    pub i_rms: f64,
    /// Active power in W.
    pub p: f64,
    /// Apparent power in VA.
    pub s: f64,
    /// Fundamental reactive power in var, > 0 for a lagging current.
    pub q_1: f64,
    /// Displacement factor, dimensionless.
    pub cos_phi_1: Option<f64>,
    /// Power factor P/S, dimensionless.
    pub power_factor: Option<f64>,
    /// Distortion of the voltage against its fundamental, dimensionless.
    pub thd_v: Option<f64>,
    /// Distortion of the current against its fundamental, dimensionless.
    pub thd_i: Option<f64>,
    /// Currents of the orders 1 to 40; the limits only from order 2 on.
    pub orders: Vec<HarmonicRowDto>,
    /// Total harmonic current; `None` without a limit table.
    pub thc: Option<HarmonicRowDto>,
    /// Partial weighted harmonic current.
    pub pwhc: Option<HarmonicRowDto>,
}

/// What to know about a result (`jouleon_io::mains::MainsNote`).
#[derive(Debug, Clone, PartialEq)]
pub struct MainsNoteDto {
    /// Kind in snake case, e.g. `not_settled`; the app translates it.
    pub kind: String,
    /// Values of the note: current and range in A, short-circuit ratio, a relative change or a
    /// distortion.
    pub values: Vec<f64>,
    /// The note in English.
    pub text: String,
}

/// Result of [`PowerSignals::analyse`].
#[derive(Debug, Clone, PartialEq)]
pub struct PowerResultDto {
    /// Fundamental frequency in Hz.
    pub f_1: f64,
    /// Evaluated periods, count.
    pub periods: u32,
    /// One entry per phase.
    pub phases: Vec<PowerPhaseDto>,
    /// Active power of all phases in W.
    pub p: f64,
    /// Sum of the apparent powers in VA.
    pub s: f64,
    /// Fundamental reactive power of all phases in var.
    pub q_1: f64,
    /// Power factor of all phases, dimensionless.
    pub power_factor: Option<f64>,
    /// What to know about the result.
    pub notes: Vec<MainsNoteDto>,
}

fn count(n: usize) -> u32 {
    u32::try_from(n).unwrap_or(u32::MAX)
}

fn spectrum_dto(s: &SignalSpectrum) -> SpectrumDto {
    let harmonics = &s.harmonics;
    SpectrumDto {
        f_1: s.f_1,
        periods: count(s.periods),
        start: s.start,
        end: s.start + s.periods as f64 / s.f_1,
        mean: s.mean,
        rms: s.rms,
        thd_f: s.thd_f,
        thd_r: s.thd_r,
        f: (1..=harmonics.len()).map(|h| h as f64 * s.f_1).collect(),
        values: harmonics.clone(),
        levels: harmonics.iter().map(|y| 20.0 * y.log10()).collect(),
    }
}

/// Harmonics up to `orders` (count) of `signal` between `x_min` and `x_max` in s: the last whole
/// periods of `f_1` in Hz, or the range as one period for `None`
/// (`jouleon_core::power::signal_spectrum`).
#[flutter_rust_bridge::frb(sync)]
pub fn plot_spectrum(
    signal: &Waveform,
    x_min: f64,
    x_max: f64,
    f_1: Option<f64>,
    orders: u32,
) -> Result<SpectrumDto, String> {
    let (t, y) = signal.samples();
    signal_spectrum(t, y, [x_min, x_max], f_1, orders as usize)
        .map(|s| spectrum_dto(&s))
        .map_err(|e| e.to_string())
}

/// Fundamental frequency in Hz to start with for the signals of `schematic`: the lowest one of its sine
/// sources and sine PWM gates, else the lowest switching frequency. `None` for a circuit without them.
#[flutter_rust_bridge::frb(sync)]
pub fn plot_fundamental(schematic: SchematicDto) -> Option<f64> {
    let c = to_io(&schematic).ok()?.to_circuit().ok()?.circuit;
    let gates = c.elements.iter().filter_map(|e| e.gate());
    fundamental_frequency(&c).or_else(|| gates.map(|g| g.f_sw).reduce(f64::min))
}

fn limit_dto(l: &HarmonicLimit) -> HarmonicLimitDto {
    let s = &l.source;
    HarmonicLimitDto {
        id: l.id.clone(),
        name: l.name.clone(),
        note: l.note.clone(),
        source: format!("{}, {}, {}", s.document, s.publisher, s.section),
        needs_r_sce: l.table.rows.iter().any(|r| r.r_sce.is_some()),
    }
}

/// The built-in limits of harmonic currents.
#[flutter_rust_bridge::frb(sync)]
pub fn harmonic_limits_builtin() -> Vec<HarmonicLimitDto> {
    builtin_harmonic_limits().iter().map(limit_dto).collect()
}

fn row(order: usize, m: &HarmonicMargin) -> HarmonicRowDto {
    HarmonicRowDto {
        order: count(order),
        current: m.current,
        limit: m.limit,
        margin: m.margin,
        used: m.used,
    }
}

fn phase_dto(r: &MainsPhaseResult) -> PowerPhaseDto {
    let p = &r.power;
    let comparison = r.comparison.as_ref();
    let current = r.current.harmonics.iter().enumerate();
    PowerPhaseDto {
        v_rms: p.v_rms,
        i_rms: p.i_rms,
        p: p.p,
        s: p.s,
        q_1: p.q_1,
        cos_phi_1: p.cos_phi_1,
        power_factor: p.power_factor,
        thd_v: p.thd_v,
        thd_i: p.thd_i,
        orders: current
            .map(|(k, &current)| {
                // The comparison starts with order 2.
                let compared = comparison.and_then(|c| c.orders.get(k.checked_sub(1)?));
                compared.map_or(
                    HarmonicRowDto {
                        order: count(k + 1),
                        current,
                        limit: None,
                        margin: None,
                        used: None,
                    },
                    |m| row(k + 1, m),
                )
            })
            .collect(),
        thc: comparison.map(|c| row(0, &c.thc)),
        pwhc: comparison.map(|c| row(0, &c.pwhc)),
    }
}

fn note_dto(n: &MainsNote) -> MainsNoteDto {
    MainsNoteDto {
        // The tag of the enum.
        kind: serde_json::to_value(n)
            .ok()
            .and_then(|v| v["kind"].as_str().map(String::from))
            .unwrap_or_default(),
        values: match n {
            MainsNote::OtherCurrentRange { i, range } => vec![*i, range[0], range[1]],
            MainsNote::LowestRatio { r_sce } => vec![*r_sce],
            MainsNote::NotSettled { change } => vec![*change],
            MainsNote::DistortedSupply { thd } => vec![*thd],
            // A new kind: the app shows its English text.
            _ => vec![],
        },
        text: n.to_string(),
    }
}

/// Voltages and currents of the phases of a device, all of one run.
#[flutter_rust_bridge::frb(opaque)]
#[derive(Default)]
pub struct PowerSignals {
    t: Vec<f64>,
    phases: Vec<(Vec<f64>, Vec<f64>)>,
}

impl PowerSignals {
    /// Without a phase.
    #[flutter_rust_bridge::frb(sync)]
    #[allow(clippy::new_without_default)]
    pub fn new() -> PowerSignals {
        PowerSignals::default()
    }

    /// Adds a phase with the voltage `v` in V and the current `i` in A; `reverse` counts the current in
    /// the other direction (that of a source is counted into its positive terminal). Errors: signals of
    /// different runs.
    #[flutter_rust_bridge::frb(sync)]
    pub fn add(&mut self, v: &Waveform, i: &Waveform, reverse: bool) -> Result<(), String> {
        let ((t, v), (t_i, i)) = (v.samples(), i.samples());
        if t != t_i || (!self.phases.is_empty() && self.t != t) {
            return Err("voltage and current are not from the same run".into());
        }
        self.t = t.to_vec();
        let sign = if reverse { -1.0 } else { 1.0 };
        let i = i.iter().map(|i| sign * i).collect();
        self.phases.push((v.to_vec(), i));
        Ok(())
    }

    /// Power, distortion and harmonic currents between `x_min` and `x_max` in s, for the last whole
    /// periods of `f_1` in Hz or the range as one period (`jouleon_io::mains::analyse_mains`). `limit`:
    /// id of a built-in limit to compare with, `r_sce` its short-circuit ratio.
    #[flutter_rust_bridge::frb(sync)]
    pub fn analyse(
        &self,
        x_min: f64,
        x_max: f64,
        f_1: Option<f64>,
        limit: Option<String>,
        r_sce: Option<f64>,
    ) -> Result<PowerResultDto, String> {
        let find = |id: String| {
            find_harmonic_limit(&id).ok_or_else(|| format!("no built-in limit \"{id}\""))
        };
        let settings = MainsSettings {
            range: [x_min, x_max],
            f_1,
            limit: limit.map(find).transpose()?,
            r_sce,
        };
        let phases = self.phases.iter();
        let phases: Vec<_> = phases.map(|(v, i)| MainsPhase { v, i }).collect();
        let r = analyse_mains(&self.t, &phases, &settings).map_err(|e| e.to_string())?;
        let first = r.phases.first().map(|p| &p.power);
        Ok(PowerResultDto {
            f_1: first.map_or(0.0, |p| p.f_1),
            periods: first.map_or(0, |p| count(p.periods)),
            phases: r.phases.iter().map(phase_dto).collect(),
            p: r.total.p,
            s: r.total.s,
            q_1: r.total.q_1,
            power_factor: r.total.power_factor,
            notes: r.notes.iter().map(note_dto).collect(),
        })
    }
}

#[cfg(test)]
mod tests {
    use super::*;
    use std::f64::consts::{PI, SQRT_2};

    /// Voltage 100 V·√2·sin(ωt) and a square wave of ±10 A in phase with it, two periods of 50 Hz.
    fn signals() -> (Waveform, Waveform) {
        let (mut t, mut v, mut i) = (vec![], vec![], vec![]);
        for k in 0..4 {
            for n in 0..=500 {
                let x = 0.01 * (k as f64 + n as f64 / 500.0);
                t.push(x);
                v.push(100.0 * SQRT_2 * (2.0 * PI * 50.0 * x).sin());
                i.push(if k % 2 == 0 { 10.0 } else { -10.0 });
            }
        }
        (
            Waveform::from_samples(t.clone(), v),
            Waveform::from_samples(t, i),
        )
    }

    /// Square wave: Y_h = 4·A/(π·h·√2) for odd h.
    #[test]
    fn spectrum_of_a_square_wave() {
        let s = plot_spectrum(&signals().1, 0.0, 0.04, Some(50.0), 9).unwrap();
        assert_eq!((s.periods, s.f.len(), s.f[2]), (2, 9, 150.0));
        assert!((s.end - 0.04).abs() < 1e-9);
        let want = 40.0 / (3.0 * PI * SQRT_2);
        assert!((s.values[2] / want - 1.0).abs() < 1e-6);
        assert!((s.levels[2] - 20.0 * want.log10()).abs() < 1e-5);
        assert!((s.rms - 10.0).abs() < 1e-9);
        // Without a frequency the range is one period.
        let s = plot_spectrum(&signals().1, 0.0, 0.02, None, 1).unwrap();
        assert!((s.f_1 - 50.0).abs() < 1e-6);
        assert!(plot_spectrum(&signals().1, 0.0, 0.01, Some(50.0), 9).is_err());
    }

    /// λ = cos φ_1·I_1/I = 2·√2/π, P = V·I_1 = 100 V · 9.003 A.
    #[test]
    fn power_of_a_square_wave_current() {
        let (v, i) = signals();
        let mut s = PowerSignals::new();
        s.add(&v, &i, false).unwrap();
        let id = Some("iec61000-3-2-class-a".into());
        let r = s.analyse(0.0, 0.04, Some(50.0), id, None).unwrap();
        let i_1 = 10.0 * 2.0 * SQRT_2 / PI;
        assert!((r.p / (100.0 * i_1) - 1.0).abs() < 1e-3);
        assert!((r.power_factor.unwrap() - 2.0 * SQRT_2 / PI).abs() < 1e-3);
        let rows = &r.phases[0].orders;
        assert_eq!(rows.len(), 40);
        assert_eq!((rows[0].order, rows[0].limit), (1, None));
        assert_eq!((rows[2].order, rows[2].limit), (3, Some(2.30)));
        assert!((rows[2].margin.unwrap() - (2.30 - i_1 / 3.0)).abs() < 1e-3);
        assert!(r.notes.is_empty(), "{:?}", r.notes);

        // In the other direction, with a limit that depends on the point of connection.
        let mut s = PowerSignals::new();
        s.add(&v, &i, true).unwrap();
        let id = Some("iec61000-3-12-three-phase".into());
        let r = s.analyse(0.0, 0.04, Some(50.0), id, None).unwrap();
        assert!(r.p < 0.0);
        let kinds: Vec<_> = r.notes.iter().map(|n| n.kind.as_str()).collect();
        assert_eq!(kinds, ["other_current_range", "lowest_ratio"]);
        assert_eq!(r.notes[0].values[1..], [16.0, 75.0]);
    }

    #[test]
    fn signals_of_two_runs_are_refused() {
        let (v, i) = signals();
        let other = Waveform::from_samples(vec![0.0, 1.0], vec![0.0, 1.0]);
        let mut s = PowerSignals::new();
        assert!(s.add(&v, &other, false).is_err());
        s.add(&v, &i, false).unwrap();
        assert!(s.add(&other, &other, false).is_err());
        assert!(PowerSignals::new()
            .analyse(0.0, 1.0, None, None, None)
            .is_err());
    }

    #[test]
    fn limits_name_their_source() {
        let l = harmonic_limits_builtin();
        assert_eq!(l.len(), 6);
        assert!(l.iter().all(|l| !l.source.is_empty()));
        let with_ratio = l.iter().filter(|l| l.needs_r_sce).count();
        assert_eq!(with_ratio, 2);
    }
}
