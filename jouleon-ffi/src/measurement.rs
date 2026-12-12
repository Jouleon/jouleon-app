//! Measurement-chain API (release 2.14.0, #308 A4): the "Messkette" page of the app passes a
//! test signal through an optional sensor and a converter.
//!
//! This module is a `rust_input` of `flutter_rust_bridge` (see `app/flutter_rust_bridge.yaml`);
//! the generated Dart code lives in `app/lib/src/rust/measurement.dart`. Pure data mapping: the
//! sensor pole, the noise, the sinc filter, the quantisation, the chain response, the noise
//! after the filter and the alias frequency are `jouleon_core::measurement`. The only thing
//! built here is the input: samples of a test signal (a DC value plus two sine tones) on a
//! uniform grid, like the demo waveform of `api.rs` (test data, not a simulation result).

use std::f64::consts::TAU;

use jouleon_core::measurement::{Converter, MeasurementChain, Sensor, UniformSignal};

use crate::api::DecimatedSeries;

/// Most input samples on the grid (as the `measurement_chain` tool).
pub const MAX_INPUT_SAMPLES: usize = 5_000_000;

/// Most converter samples returned to the app; `samples_total` counts all.
pub const MAX_OUTPUT_SAMPLES: usize = 10_000;

/// Most points of the frequency-response sweep.
pub const MAX_RESPONSE_POINTS: u32 = 2_001;

/// Pixel columns the input signal is decimated to (at most two samples per column).
const INPUT_PLOT_COLUMNS: usize = 2_000;

/// Grid points per period of the highest frequency when the step is chosen automatically:
/// a tone at f then loses N·(2π/100)²/12 ≈ 3.3e-4·N of its amplitude in the sinc filter (see
/// `Converter::filter`).
const POINTS_PER_PERIOD: f64 = 100.0;

/// Sensor of the chain (mirrors `jouleon_core::measurement::Sensor`).
#[derive(Debug, Clone, PartialEq)]
pub struct MeasurementSensorDto {
    /// Sensitivity S in V per input unit (V/A for a current sensor); finite, ≠ 0.
    pub sensitivity: f64,
    /// Output at zero input in V.
    pub offset: f64,
    /// −3 dB bandwidth of the single pole in Hz (> 0).
    pub f_bw: f64,
    /// Output noise in V rms over the full bandwidth (≥ 0).
    pub noise_rms: f64,
    /// Linear input range in input units (> 0), |x| beyond is clamped; `None`: unlimited.
    pub input_range: Option<f64>,
    /// Lower output rail in V; set together with `rail_max` (both or none).
    pub rail_min: Option<f64>,
    /// Upper output rail in V (> `rail_min`); set together with `rail_min`.
    pub rail_max: Option<f64>,
}

/// Converter of the chain (mirrors `jouleon_core::measurement::Converter`).
#[derive(Debug, Clone, PartialEq)]
pub struct MeasurementConverterDto {
    /// Output data rate f_data in Hz (> 0).
    pub f_data: f64,
    /// Order N of the sinc filter, 0 … 5 (0: sample and hold, 3: sinc³).
    pub sinc_order: u32,
    /// Lower end of the input range in V.
    pub v_min: f64,
    /// Upper end of the input range in V (> `v_min`).
    pub v_max: f64,
    /// Resolution in bits, 1 … 32.
    pub bits: u32,
    /// Input-referred noise in V rms per output sample (≥ 0).
    pub noise_rms: f64,
}

/// Test signal x(t) = dc + amplitude·sin(2π·frequency·t) + ripple_amplitude·sin(2π·
/// ripple_frequency·t) for 0 ≤ t ≤ duration, in the input unit (A for a current).
#[derive(Debug, Clone, PartialEq)]
pub struct MeasurementSignalDto {
    /// DC value in input units.
    pub dc: f64,
    /// Amplitude of the fundamental tone in input units (≥ 0).
    pub amplitude: f64,
    /// Frequency of the fundamental tone in Hz (≥ 0).
    pub frequency: f64,
    /// Amplitude of the ripple tone in input units (≥ 0; 0: no ripple).
    pub ripple_amplitude: f64,
    /// Frequency of the ripple tone in Hz (≥ 0), e.g. the switching frequency.
    pub ripple_frequency: f64,
    /// Length of the signal in s (> 0).
    pub duration: f64,
    /// Grid step h in s (> 0); `None`: 1/(100·f_hi) with f_hi the highest of the two tone
    /// frequencies and f_data, and with sensor noise at most the sensor's noise step
    /// 1/(8π·f_bw).
    pub step: Option<f64>,
}

/// Input of [`measurement_chain_run`].
#[derive(Debug, Clone, PartialEq)]
pub struct MeasurementChainInputDto {
    /// Sensor; `None`: the signal is already the converter input voltage (input unit V).
    pub sensor: Option<MeasurementSensorDto>,
    /// Converter.
    pub converter: MeasurementConverterDto,
    /// Test signal.
    pub signal: MeasurementSignalDto,
    /// Seed of the noise generator; `None`: no noise.
    pub seed: Option<u32>,
    /// Highest frequency of the response sweep in Hz (> 0); `None`: 4·f_data.
    pub response_f_max: Option<f64>,
    /// Points of the response sweep from 0 Hz to `response_f_max`, 2 … 2001.
    pub response_points: u32,
}

/// Chain response at one frequency.
#[derive(Debug, Clone, Copy, PartialEq)]
pub struct MeasurementResponsePointDto {
    /// Frequency in Hz.
    pub f: f64,
    /// |H| in V per input unit (V/V without a sensor).
    pub gain: f64,
    /// Phase of H in rad, in (−π, π].
    pub phase: f64,
    /// Frequency in Hz at which a tone at `f` appears after the decimation (0 … f_data/2).
    pub alias: f64,
}

/// Result of [`measurement_chain_run`].
#[derive(Debug, Clone, PartialEq)]
pub struct MeasurementChainResultDto {
    /// Code step in V.
    pub lsb_v: f64,
    /// Code step in input units (LSB/|S|; V without a sensor).
    pub lsb_input: f64,
    /// Quantisation noise in V rms, LSB/√12.
    pub quantization_noise_rms_v: f64,
    /// Noise per sample in V rms without quantisation: sensor noise through the sinc filter
    /// and converter noise in quadrature.
    pub noise_rms_v: f64,
    /// Group delay of the sinc filter in s, N/(2·f_data).
    pub group_delay: f64,
    /// Noise bandwidth of the sensor pole in Hz, π/2·f_bw; `None` without a sensor.
    pub sensor_noise_bandwidth: Option<f64>,
    /// Output noise density of the sensor in V/√Hz; `None` without a sensor.
    pub sensor_noise_density: Option<f64>,
    /// Samples outside the converter input range.
    pub overrange: u32,
    /// Input samples beyond the sensor's linear range.
    pub sensor_input_clipped: u32,
    /// Sensor output samples on a rail.
    pub sensor_output_clipped: u32,
    /// Number of input samples on the grid.
    pub input_samples: u32,
    /// Grid step of the input in s.
    pub input_step: f64,
    /// Number of converter samples (all of them; the lists below hold at most 10 000).
    pub samples_total: u32,
    /// Converter sample times in s.
    pub times: Vec<f64>,
    /// Converter codes, 0 … 2^bits − 1 (as f64; exact up to 2^53).
    pub codes: Vec<f64>,
    /// Voltages of the codes in V.
    pub values_v: Vec<f64>,
    /// Code voltages referred back to the input, in input units.
    pub estimate: Vec<f64>,
    /// The input signal (x in s, y in input units), min/max-decimated for the plot.
    pub input: DecimatedSeries,
    /// Chain response from 0 Hz to `response_f_max`, equally spaced.
    pub response: Vec<MeasurementResponsePointDto>,
    /// Chain response at the fundamental and (if its amplitude is not 0) the ripple frequency.
    pub tones: Vec<MeasurementResponsePointDto>,
}

fn sensor_to_core(s: &MeasurementSensorDto) -> Result<Sensor, String> {
    let output_rails = match (s.rail_min, s.rail_max) {
        (None, None) => None,
        (Some(lo), Some(hi)) => Some((lo, hi)),
        _ => return Err("sensor output rails: give both min and max in V, or neither".into()),
    };
    Ok(Sensor {
        sensitivity: s.sensitivity,
        offset: s.offset,
        f_bw: s.f_bw,
        noise_rms: s.noise_rms,
        input_range: s.input_range,
        output_rails,
    })
}

fn converter_to_core(c: &MeasurementConverterDto) -> Converter {
    Converter {
        f_data: c.f_data,
        sinc_order: c.sinc_order,
        v_min: c.v_min,
        v_max: c.v_max,
        bits: c.bits,
        noise_rms: c.noise_rms,
    }
}

fn point(chain: &MeasurementChain, f: f64) -> MeasurementResponsePointDto {
    let (re, im) = chain.response(f);
    MeasurementResponsePointDto {
        f,
        gain: re.hypot(im),
        phase: im.atan2(re),
        alias: chain.converter.alias(f),
    }
}

fn count(n: usize) -> u32 {
    u32::try_from(n).unwrap_or(u32::MAX)
}

/// Samples of the test signal on the grid t_k = k·h. With `noise_step` (s) the automatic step
/// is at most that.
fn signal_samples(
    s: &MeasurementSignalDto,
    f_data: f64,
    noise_step: Option<f64>,
) -> Result<UniformSignal, String> {
    for (name, v) in [
        ("dc", s.dc),
        ("amplitude", s.amplitude),
        ("frequency", s.frequency),
        ("ripple amplitude", s.ripple_amplitude),
        ("ripple frequency", s.ripple_frequency),
    ] {
        if !v.is_finite() {
            return Err(format!("signal {name} must be finite, got {v}"));
        }
    }
    if s.frequency < 0.0 || s.ripple_frequency < 0.0 {
        return Err("signal frequencies must be >= 0 Hz".into());
    }
    if !(s.duration > 0.0 && s.duration.is_finite()) {
        return Err(format!("signal duration must be > 0 s, got {}", s.duration));
    }
    let h = match s.step {
        Some(h) => h,
        None => {
            let ripple = if s.ripple_amplitude != 0.0 {
                s.ripple_frequency
            } else {
                0.0
            };
            let f_hi = s.frequency.max(ripple).max(f_data);
            let h = 1.0 / (POINTS_PER_PERIOD * f_hi);
            noise_step.map_or(h, |m| h.min(m))
        }
    };
    if !(h > 0.0 && h.is_finite()) {
        return Err(format!("signal step h must be > 0 s, got {h}"));
    }
    let n = (s.duration / h * (1.0 + 1e-12)).floor() + 1.0;
    if n > MAX_INPUT_SAMPLES as f64 {
        return Err(format!(
            "signal: {n} samples on the grid h = {h} s (limit {MAX_INPUT_SAMPLES}); use a \
             shorter duration or a larger step"
        ));
    }
    let n = (n as usize).max(2);
    let x = (0..n)
        .map(|k| {
            let t = k as f64 * h;
            s.dc + s.amplitude * (TAU * s.frequency * t).sin()
                + s.ripple_amplitude * (TAU * s.ripple_frequency * t).sin()
        })
        .collect();
    Ok(UniformSignal { t0: 0.0, h, x })
}

/// Runs the test signal through the chain (`jouleon_core::measurement::MeasurementChain`)
/// and returns the key figures, the converter samples, the decimated input and the chain
/// response.
///
/// Errors (English text): parameters out of range (sensor, converter, signal, sweep), more
/// than 5 000 000 input samples, sensor noise with a step above 1/(8π·f_bw), a signal shorter
/// than the filter window N/f_data.
pub fn measurement_chain_run(
    input: MeasurementChainInputDto,
) -> Result<MeasurementChainResultDto, String> {
    let chain = MeasurementChain {
        sensor: input.sensor.as_ref().map(sensor_to_core).transpose()?,
        converter: converter_to_core(&input.converter),
    };
    if !(2..=MAX_RESPONSE_POINTS).contains(&input.response_points) {
        return Err(format!(
            "response points must be 2 … {MAX_RESPONSE_POINTS}, got {}",
            input.response_points
        ));
    }
    let f_max = input.response_f_max.unwrap_or(4.0 * input.converter.f_data);
    if !(f_max > 0.0 && f_max.is_finite()) {
        return Err(format!("response f_max must be > 0 Hz, got {f_max}"));
    }
    let noise_step = chain
        .sensor
        .as_ref()
        .filter(|s| input.seed.is_some() && s.noise_rms > 0.0 && s.f_bw > 0.0)
        .map(Sensor::max_noise_step);
    let signal = signal_samples(&input.signal, input.converter.f_data, noise_step)?;
    let r = chain
        .simulate(&signal, input.seed.map(u64::from))
        .map_err(|e| e.to_string())?;
    let c = &r.conversion;
    if c.times.is_empty() {
        return Err(format!(
            "signal: {} s long, shorter than the filter window N/f_data = {} s; no sample",
            signal.t_end() - signal.t0,
            chain.converter.sinc_order as f64 / chain.converter.f_data
        ));
    }
    let n = c.times.len().min(MAX_OUTPUT_SAMPLES);
    let t: Vec<f64> = (0..signal.x.len())
        .map(|k| signal.t0 + k as f64 * signal.h)
        .collect();
    let d = crate::decimate::decimate_min_max(
        &t,
        &signal.x,
        signal.t0,
        signal.t_end(),
        INPUT_PLOT_COLUMNS,
    );
    let (y_min, y_max) =
        d.y.iter()
            .fold((f64::INFINITY, f64::NEG_INFINITY), |(lo, hi), &v| {
                (lo.min(v), hi.max(v))
            });
    let last = (input.response_points - 1) as f64;
    let response = (0..input.response_points)
        .map(|i| point(&chain, f_max * i as f64 / last))
        .collect();
    let mut tones = vec![point(&chain, input.signal.frequency)];
    if input.signal.ripple_amplitude != 0.0 {
        tones.push(point(&chain, input.signal.ripple_frequency));
    }
    Ok(MeasurementChainResultDto {
        lsb_v: chain.converter.lsb(),
        lsb_input: chain.lsb_input(),
        quantization_noise_rms_v: chain.converter.quantization_noise_rms(),
        noise_rms_v: chain.noise_rms(),
        group_delay: chain.converter.group_delay(),
        sensor_noise_bandwidth: chain.sensor.as_ref().map(Sensor::noise_bandwidth),
        sensor_noise_density: chain.sensor.as_ref().map(Sensor::noise_density),
        overrange: count(c.overrange),
        sensor_input_clipped: count(r.sensor_input_clipped),
        sensor_output_clipped: count(r.sensor_output_clipped),
        input_samples: count(signal.x.len()),
        input_step: signal.h,
        samples_total: count(c.times.len()),
        times: c.times[..n].to_vec(),
        codes: c.codes[..n].iter().map(|&k| k as f64).collect(),
        values_v: c.values[..n].to_vec(),
        estimate: r.estimate[..n].to_vec(),
        input: DecimatedSeries {
            x: d.x,
            y: d.y,
            y_min,
            y_max,
        },
        response,
        tones,
    })
}

#[cfg(test)]
mod tests {
    use super::*;
    use std::f64::consts::{FRAC_1_SQRT_2, PI};

    fn sensor() -> MeasurementSensorDto {
        MeasurementSensorDto {
            sensitivity: 0.1,
            offset: 1.65,
            f_bw: 20e3,
            noise_rms: 0.0,
            input_range: None,
            rail_min: None,
            rail_max: None,
        }
    }

    fn converter(order: u32) -> MeasurementConverterDto {
        MeasurementConverterDto {
            f_data: 10e3,
            sinc_order: order,
            v_min: 0.0,
            v_max: 3.3,
            bits: 16,
            noise_rms: 0.0,
        }
    }

    fn input(order: u32) -> MeasurementChainInputDto {
        MeasurementChainInputDto {
            sensor: Some(sensor()),
            converter: converter(order),
            signal: MeasurementSignalDto {
                dc: 2.0,
                amplitude: 0.0,
                frequency: 50.0,
                ripple_amplitude: 0.0,
                ripple_frequency: 0.0,
                duration: 5e-3,
                step: None,
            },
            seed: None,
            response_f_max: Some(40e3),
            response_points: 401,
        }
    }

    /// The response sweep follows the closed form
    /// |H(f)| = S/√(1 + (f/f_bw)²) · |sin(πf/f_data)/(πf/f_data)|^N (Schreier/Temes §9 for
    /// the sinc, a first-order low pass for the sensor): gain S at DC, zeros at k·f_data, the
    /// value (2/π)³ at f_data/2 and the group delay N/(2·f_data).
    #[test]
    fn sinc3_response_matches_the_closed_form() {
        let r = measurement_chain_run(input(3)).unwrap();
        assert_eq!(r.response.len(), 401);
        // Grid step 100 Hz: f_data = 10 kHz is point 100.
        assert!((r.response[0].gain - 0.1).abs() < 1e-15);
        for k in 1..=4 {
            let p = r.response[100 * k];
            assert!((p.f - k as f64 * 10e3).abs() < 1e-9, "{}", p.f);
            assert!(p.gain < 1e-12, "zero at {} Hz: {}", p.f, p.gain);
        }
        let half = r.response[50];
        let u: f64 = 5e3 / 20e3;
        let want = 0.1 / (1.0 + u * u).sqrt() * (2.0 / PI).powi(3);
        assert!((half.gain - want).abs() < 1e-12 * want, "{}", half.gain);
        assert!((r.group_delay - 1.5e-4).abs() < 1e-18);
        // 2 A DC through 0.1 V/A with a 1.65 V offset: 1.85 V, read back within one LSB.
        let lsb = 3.3 / 65536.0;
        assert!((r.lsb_v - lsb).abs() < 1e-18);
        assert!((r.lsb_input - lsb / 0.1).abs() < 1e-15);
        assert!((r.quantization_noise_rms_v - lsb / 12f64.sqrt()).abs() < 1e-18);
        for e in &r.estimate {
            assert!((e - 2.0).abs() <= lsb / 0.1, "{e}");
        }
        // Samples start after the window 3/f_data and follow every 1/f_data up to 5 ms.
        assert!((r.times[0] - 3e-4).abs() < 1e-12);
        assert_eq!(r.samples_total, 48);
        assert_eq!(r.overrange, 0);
    }

    /// Without a sinc filter the response is the sensor pole alone: S/√2 and −π/4 at f_bw,
    /// and the sensor noise bandwidth is π/2·f_bw.
    #[test]
    fn sensor_pole_has_its_minus_3_db_point_at_f_bw() {
        let mut i = input(0);
        i.response_f_max = Some(40e3);
        i.response_points = 3;
        let r = measurement_chain_run(i).unwrap();
        let p = r.response[1];
        assert_eq!(p.f, 20e3);
        assert!((p.gain - 0.1 * FRAC_1_SQRT_2).abs() < 1e-15);
        assert!((p.phase + PI / 4.0).abs() < 1e-12);
        assert_eq!(r.group_delay, 0.0);
        assert!((r.sensor_noise_bandwidth.unwrap() - PI / 2.0 * 20e3).abs() < 1e-9);
    }

    /// A tone at 12 kHz sampled at 10 kHz appears at |12 − 10| = 2 kHz; the automatic step is
    /// 1/(100·12 kHz), and the input is decimated for the plot.
    #[test]
    fn tones_report_the_alias_and_the_step_follows_the_highest_frequency() {
        let mut i = input(3);
        i.signal.amplitude = 1.0;
        i.signal.frequency = 1e3;
        i.signal.ripple_amplitude = 0.5;
        i.signal.ripple_frequency = 12e3;
        i.signal.duration = 20e-3;
        let r = measurement_chain_run(i).unwrap();
        assert_eq!(r.tones.len(), 2);
        assert_eq!(r.tones[1].alias, 2e3);
        assert_eq!(r.tones[0].alias, 1e3);
        assert!((r.input_step - 1.0 / 1.2e6).abs() < 1e-18);
        assert_eq!(r.input_samples, 24_001);
        assert!(r.input.x.len() <= 2 * INPUT_PLOT_COLUMNS + 2);
        assert!(r.input.y_max <= 3.5 + 1e-12 && r.input.y_max > 3.4);
    }

    /// Without a sensor the estimate is the code voltage.
    #[test]
    fn without_sensor_the_estimate_is_the_voltage() {
        let mut i = input(1);
        i.sensor = None;
        i.signal.dc = 1.0;
        let r = measurement_chain_run(i).unwrap();
        assert_eq!(r.estimate, r.values_v);
        assert!(r.sensor_noise_bandwidth.is_none());
        assert!((r.response[0].gain - 1.0).abs() < 1e-15);
    }

    #[test]
    fn bad_input_is_an_error() {
        let mut cases = Vec::new();
        let mut i = input(3);
        i.sensor.as_mut().unwrap().rail_min = Some(0.0);
        cases.push(i);
        let mut i = input(3);
        i.converter.sinc_order = 6;
        cases.push(i);
        let mut i = input(3);
        i.signal.duration = 0.0;
        cases.push(i);
        let mut i = input(3);
        i.response_points = 1;
        cases.push(i);
        // 1 s at 1/(100·10 kHz): 1 000 001 samples is fine, 10 s is over the limit.
        let mut i = input(3);
        i.signal.duration = 10.0;
        cases.push(i);
        // Shorter than the sinc³ window 0.3 ms.
        let mut i = input(3);
        i.signal.duration = 2e-4;
        cases.push(i);
        for c in cases {
            assert!(measurement_chain_run(c.clone()).is_err(), "{c:?}");
        }
    }
}
