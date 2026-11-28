//! Functions exposed to Dart. Every public function here becomes a Dart function.

/// A component as shown in the app.
#[derive(Debug, Clone, PartialEq)]
pub struct ComponentInfo {
    /// Library id, e.g. `example-si-100v`.
    pub id: String,
    /// Human readable description.
    pub description: String,
    /// Semiconductor technology, e.g. `Si`, `SiC`, `GaN`.
    pub technology: String,
}

/// Input for the buck converter loss calculation.
#[derive(Debug, Clone, PartialEq)]
pub struct BuckInput {
    /// Input voltage in V.
    pub v_in: f64,
    /// Output voltage in V (0 < `v_out` < `v_in`).
    pub v_out: f64,
    /// Output (mean inductor) current in A.
    pub i_out: f64,
    /// Peak-to-peak inductor current ripple in A.
    pub i_ripple: f64,
    /// Switching frequency in Hz.
    pub f_sw: f64,
    /// Library id of the high-side switch.
    pub high_side: String,
    /// Library id of the low-side switch.
    pub low_side: String,
    /// Ambient temperature in °C.
    pub t_ambient: f64,
    /// Thermal resistance case to ambient per switch in K/W.
    pub r_th_case_ambient: f64,
}

/// Result of the buck converter loss calculation.
#[derive(Debug, Clone, PartialEq)]
pub struct BuckResult {
    /// Conduction loss of the high-side switch in W.
    pub high_side_conduction_w: f64,
    /// Switching loss of the high-side switch in W.
    pub high_side_switching_w: f64,
    /// Conduction loss of the low-side switch in W.
    pub low_side_conduction_w: f64,
    /// Junction temperature of the high-side switch in °C.
    pub high_side_t_j: f64,
    /// Junction temperature of the low-side switch in °C.
    pub low_side_t_j: f64,
    /// Total loss of both switches in W.
    pub total_w: f64,
}

/// Called once by `RustLib.init()`: installs the default panic and log handlers of the bridge.
#[flutter_rust_bridge::frb(init)]
pub fn init_app() {
    flutter_rust_bridge::setup_default_user_utils();
}

/// Version of the Rust core.
#[flutter_rust_bridge::frb(sync)]
pub fn core_version() -> String {
    env!("CARGO_PKG_VERSION").to_string()
}

/// Lists the components of the built-in library.
#[flutter_rust_bridge::frb(sync)]
pub fn list_components() -> Vec<ComponentInfo> {
    jouleon_library::builtin()
        .into_iter()
        .map(|s| ComponentInfo {
            id: s.id,
            description: s.description,
            technology: s.technology,
        })
        .collect()
}

/// Calculates losses and junction temperatures of a synchronous buck converter.
///
/// Thin mapping onto `jouleon_core::topology::BuckOperatingPoint::losses_coupled`; the thermal
/// resistance per switch is `R_th,jc` from the library plus `input.r_th_case_ambient`.
/// Async on the Dart side (runs on the bridge's worker pool), so the UI never blocks.
pub fn buck_losses(input: BuckInput) -> Result<BuckResult, String> {
    let find =
        |id: &str| jouleon_library::find(id).ok_or_else(|| format!("unknown component: {id}"));
    let hs = find(&input.high_side)?;
    let ls = find(&input.low_side)?;
    let op = jouleon_core::topology::BuckOperatingPoint {
        v_in: input.v_in,
        v_out: input.v_out,
        i_out: input.i_out,
        i_ripple: input.i_ripple,
        f_sw: input.f_sw,
    };
    let r = op
        .losses_coupled(
            &hs.electrical,
            &ls.electrical,
            (
                hs.z_th_jc.r_th() + input.r_th_case_ambient,
                ls.z_th_jc.r_th() + input.r_th_case_ambient,
            ),
            input.t_ambient,
        )
        .map_err(|e| e.to_string())?;
    Ok(BuckResult {
        high_side_conduction_w: r.losses.high_side.conduction,
        high_side_switching_w: r.losses.high_side.switching,
        low_side_conduction_w: r.losses.low_side.conduction,
        high_side_t_j: r.t_j_high_side,
        low_side_t_j: r.t_j_low_side,
        total_w: r.losses.total(),
    })
}

/// A sampled curve held on the Rust side, so that the app can pan and zoom through long series
/// without copying every sample across the bridge on each frame.
///
/// Opaque in Dart: only [`Waveform::decimate`] results (at most two samples per pixel column)
/// cross the bridge.
#[flutter_rust_bridge::frb(opaque)]
pub struct Waveform {
    x: Vec<f64>,
    y: Vec<f64>,
}

/// Samples of a [`Waveform`] selected for one view, see [`Waveform::decimate`].
#[derive(Debug, Clone, PartialEq)]
pub struct DecimatedSeries {
    /// x values to draw, unit of the waveform's x (e.g. s), non-decreasing.
    pub x: Vec<f64>,
    /// y values to draw, unit of the waveform's y (e.g. V, A, W).
    pub y: Vec<f64>,
    /// Lowest y in `y` (unit of y); `0` if `y` is empty.
    pub y_min: f64,
    /// Highest y in `y` (unit of y); `0` if `y` is empty.
    pub y_max: f64,
}

impl Waveform {
    /// Creates a waveform from samples `(x[i], y[i])`.
    ///
    /// Errors if the lengths differ, if a value is not finite, or if `x` is not non-decreasing.
    #[flutter_rust_bridge::frb(sync)]
    pub fn new(x: Vec<f64>, y: Vec<f64>) -> Result<Waveform, String> {
        if x.len() != y.len() {
            return Err(format!(
                "x and y differ in length ({} vs {})",
                x.len(),
                y.len()
            ));
        }
        if let Some(i) = x.iter().chain(&y).position(|v| !v.is_finite()) {
            return Err(format!("non-finite sample value at position {i}"));
        }
        if let Some(i) = x.windows(2).position(|w| w[1] < w[0]) {
            return Err(format!("x decreases at index {}", i + 1));
        }
        Ok(Waveform { x, y })
    }

    /// Synthetic demo signal with `n` samples over 0 … 20 ms (x in s, y in V), for the plot
    /// prototype: a 50 Hz sine (amplitude 1 V) with a 20 kHz ripple (0.1 V) and two isolated
    /// one-sample spikes (+1.8 V at 7 ms, −1.6 V at 13 ms) that only survive if the decimation
    /// keeps extremes. Test data, not a simulation result.
    #[flutter_rust_bridge::frb(sync)]
    pub fn demo(n: u32) -> Waveform {
        let n = n as usize;
        use std::f64::consts::TAU;
        let t_end = 20e-3; // s
        let dt = if n > 1 { t_end / (n - 1) as f64 } else { 0.0 };
        let x: Vec<f64> = (0..n).map(|i| i as f64 * dt).collect();
        let mut y: Vec<f64> = x
            .iter()
            .map(|&t| (TAU * 50.0 * t).sin() + 0.1 * (TAU * 20e3 * t).sin())
            .collect();
        for (t_spike, v) in [(7e-3, 1.8), (13e-3, -1.6)] {
            let i = x.partition_point(|&t| t < t_spike);
            if i < n {
                y[i] = v;
            }
        }
        Waveform { x, y }
    }

    /// Number of samples (saturates at `u32::MAX`).
    #[flutter_rust_bridge::frb(sync, getter)]
    pub fn len(&self) -> u32 {
        u32::try_from(self.x.len()).unwrap_or(u32::MAX)
    }

    /// `true` if the waveform has no samples.
    #[flutter_rust_bridge::frb(sync, getter)]
    pub fn is_empty(&self) -> bool {
        self.x.is_empty()
    }

    /// First x (unit of x); `0` if empty.
    #[flutter_rust_bridge::frb(sync, getter)]
    pub fn x_start(&self) -> f64 {
        self.x.first().copied().unwrap_or(0.0)
    }

    /// Last x (unit of x); `0` if empty.
    #[flutter_rust_bridge::frb(sync, getter)]
    pub fn x_end(&self) -> f64 {
        self.x.last().copied().unwrap_or(0.0)
    }

    /// Samples to draw for the visible range `[x_min, x_max]` (unit of x) on a plot `width`
    /// pixel columns wide: at most `2 · width` samples, min and max per column, in x order.
    /// See [`crate::decimate::decimate_min_max`].
    #[flutter_rust_bridge::frb(sync)]
    pub fn decimate(&self, x_min: f64, x_max: f64, width: u32) -> DecimatedSeries {
        let d = crate::decimate::decimate_min_max(&self.x, &self.y, x_min, x_max, width as usize);
        let (y_min, y_max) = if d.y.is_empty() {
            (0.0, 0.0)
        } else {
            d.y.iter()
                .fold((f64::INFINITY, f64::NEG_INFINITY), |(lo, hi), &v| {
                    (lo.min(v), hi.max(v))
                })
        };
        DecimatedSeries {
            x: d.x,
            y: d.y,
            y_min,
            y_max,
        }
    }
}

#[cfg(test)]
mod tests {
    use super::*;

    #[test]
    fn buck_via_ffi() {
        let r = buck_losses(BuckInput {
            v_in: 48.0,
            v_out: 12.0,
            i_out: 20.0,
            i_ripple: 4.0,
            f_sw: 200e3,
            high_side: "example-si-100v".into(),
            low_side: "example-si-100v".into(),
            t_ambient: 40.0,
            r_th_case_ambient: 2.0,
        })
        .unwrap();
        assert!(r.total_w > 0.0 && r.high_side_t_j > 40.0);
        assert!(!list_components().is_empty());
    }

    #[test]
    fn waveform_rejects_bad_samples() {
        assert!(Waveform::new(vec![0.0, 1.0], vec![0.0]).is_err());
        assert!(Waveform::new(vec![0.0, f64::NAN], vec![0.0, 1.0]).is_err());
        assert!(Waveform::new(vec![0.0, 1.0], vec![f64::INFINITY, 1.0]).is_err());
        assert!(Waveform::new(vec![1.0, 0.0], vec![0.0, 1.0]).is_err());
        let w = Waveform::new(vec![], vec![]).unwrap();
        assert!(w.is_empty());
        assert!(w.decimate(0.0, 1.0, 100).x.is_empty());
    }

    #[test]
    fn waveform_decimate_reports_y_range() {
        let w = Waveform::new(vec![0.0, 1.0, 2.0, 3.0], vec![1.0, -2.0, 5.0, 0.5]).unwrap();
        let d = w.decimate(0.0, 3.0, 100);
        assert_eq!(d.x, vec![0.0, 1.0, 2.0, 3.0]);
        assert_eq!((d.y_min, d.y_max), (-2.0, 5.0));
        assert_eq!((w.x_start(), w.x_end(), w.len()), (0.0, 3.0, 4));
    }

    #[test]
    fn demo_waveform_as_used_by_the_app() {
        // Same call as the plot page: 100 000 samples over 20 ms, 1920 px wide.
        let w = Waveform::demo(100_000);
        assert_eq!(w.len(), 100_000);
        assert_eq!(w.x_start(), 0.0);
        assert!((w.x_end() - 20e-3).abs() < 1e-15);
        let d = w.decimate(w.x_start(), w.x_end(), 1920);
        assert!(d.x.len() <= 2 * 1920);
        // The planted spikes are the global extremes (|sine + ripple| <= 1.1 V) and must survive.
        assert_eq!((d.y_min, d.y_max), (-1.6, 1.8));
    }
}
