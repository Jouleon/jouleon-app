//! Shared helpers of the plot API in [`crate::api`] (computed signals, cursor read-outs, raw
//! samples for export). Thin wrappers of `jouleon_core::circuit::signal_expr` and
//! `jouleon_core::circuit::waveform`; no physics here.

use jouleon_core::circuit::signal_expr::{self, SignalRef};
use jouleon_core::circuit::waveform::interpolate_linear;

use crate::api::{
    ComputedSignal, CursorSpan, DecimatedSeries, SignalInfo, SignalReadout, Waveform,
    WindowStatsDto,
};

/// Evaluates `expr` over the signals `infos` (samples from `data`) on the time base `t`.
pub(crate) fn compute<'a>(
    t: &'a [f64],
    infos: &'a [SignalInfo],
    data: impl Fn(usize) -> &'a [f64],
    expr: &str,
) -> Result<ComputedSignal, String> {
    let refs: Vec<SignalRef> = infos
        .iter()
        .enumerate()
        .map(|(k, s)| SignalRef {
            name: &s.name,
            unit: &s.unit,
            y: data(k),
        })
        .collect();
    let e = signal_expr::evaluate(expr, t, &refs).map_err(|e| e.to_string())?;
    Ok(ComputedSignal {
        unit: e.unit.symbol(),
        waveform: Waveform::from_samples(t.to_vec(), e.y),
    })
}

/// Read-out of `(t, y)` at the cursors `x_a` / `x_b` (s) and statistics over `[x_a, x_b]` if
/// both are set, else over `[x_min, x_max]`.
pub(crate) fn readout(
    t: &[f64],
    y: &[f64],
    x_a: Option<f64>,
    x_b: Option<f64>,
    x_min: f64,
    x_max: f64,
) -> SignalReadout {
    let at = |x: Option<f64>| {
        x.and_then(|x| interpolate_linear(t, y, x))
            .filter(|v| v.is_finite())
    };
    let (y_a, y_b) = (at(x_a), at(x_b));
    let dy = y_a.zip(y_b).map(|(a, b)| b - a);
    let slope = match (dy, x_a, x_b) {
        (Some(d), Some(a), Some(b)) if b != a => Some(d / (b - a)),
        _ => None,
    };
    let (w0, w1) = match (x_a, x_b) {
        (Some(a), Some(b)) if a != b => (a, b),
        _ => (x_min, x_max),
    };
    let stats = signal_expr::window_stats(t, y, w0, w1).map(|s| WindowStatsDto {
        mean: s.mean,
        rms: s.rms,
        min: s.min,
        max: s.max,
        peak_to_peak: s.max - s.min,
        duration: s.duration,
    });
    SignalReadout {
        y_a,
        y_b,
        dy,
        slope,
        stats,
    }
}

/// Every sample of `(t, y)` with `x_min ≤ t ≤ x_max` (for export), NaN kept.
pub(crate) fn samples_in(t: &[f64], y: &[f64], x_min: f64, x_max: f64) -> DecimatedSeries {
    let (lo, hi) = if x_min <= x_max {
        (x_min, x_max)
    } else {
        (x_max, x_min)
    };
    let n = t.len().min(y.len());
    let a = t[..n].partition_point(|&v| v < lo);
    let b = t[..n].partition_point(|&v| v <= hi);
    let (x, y) = if a < b {
        (t[a..b].to_vec(), y[a..b].to_vec())
    } else {
        (Vec::new(), Vec::new())
    };
    let (y_min, y_max) = y
        .iter()
        .filter(|v| v.is_finite())
        .fold((f64::INFINITY, f64::NEG_INFINITY), |(lo, hi), &v| {
            (lo.min(v), hi.max(v))
        });
    let finite = y_min <= y_max;
    DecimatedSeries {
        x,
        y,
        y_min: if finite { y_min } else { 0.0 },
        y_max: if finite { y_max } else { 0.0 },
    }
}

/// Distance and its reciprocal between two cursors.
pub(crate) fn cursor_span(x_a: f64, x_b: f64) -> CursorSpan {
    let dx = x_b - x_a;
    CursorSpan {
        dx,
        inv_dx: (dx != 0.0 && dx.is_finite()).then_some(1.0 / dx),
    }
}

#[cfg(test)]
mod tests {
    use super::*;
    use crate::api::SignalKind;

    fn info(name: &str, unit: &str) -> SignalInfo {
        SignalInfo {
            name: name.into(),
            unit: unit.into(),
            kind: SignalKind::NodeVoltage,
        }
    }

    #[test]
    fn computed_signal_and_readout_of_hand_values() {
        let t = [0.0, 1.0, 2.0, 3.0];
        let infos = [info("V(out)", "V"), info("I(V_1)", "A")];
        let data = [vec![2.0, 4.0, 6.0, 8.0], vec![1.0, 1.0, 2.0, 0.0]];
        let c = compute(&t, &infos, |k| &data[k], "V(out) / I(V_1)").unwrap();
        assert_eq!(c.unit, "Ω");
        // 8 / 0 is undefined: a NaN gap.
        let r = readout(&t, &c.waveform.y_values(), Some(0.5), Some(1.5), 0.0, 3.0);
        // y = [2, 4, 3, NaN]: at 0.5 → 3, at 1.5 → 3.5.
        assert_eq!(
            (r.y_a, r.y_b, r.dy, r.slope),
            (Some(3.0), Some(3.5), Some(0.5), Some(0.5))
        );
        let s = r.stats.unwrap();
        // Window [0.5, 1.5]: segments 3→4 and 4→3.5, mean (3.5·0.5 + 3.75·0.5) = 3.625.
        assert!((s.mean - 3.625).abs() < 1e-12);
        assert_eq!((s.min, s.max, s.peak_to_peak), (3.0, 4.0, 1.0));
        let r2 = readout(&t, &c.waveform.y_values(), Some(2.5), None, 0.0, 3.0);
        assert_eq!(r2.y_a, None, "inside the gap");
        assert!(compute(&t, &infos, |k| &data[k], "V(x)").is_err());
    }

    #[test]
    fn samples_in_range_and_cursor_span() {
        let t = [0.0, 1.0, 2.0, 3.0];
        let y = [5.0, f64::NAN, 7.0, 8.0];
        let s = samples_in(&t, &y, 2.5, 0.5);
        assert_eq!(s.x, vec![1.0, 2.0]);
        assert_eq!((s.y_min, s.y_max), (7.0, 7.0));
        assert!(samples_in(&t, &y, 4.0, 5.0).x.is_empty());
        let c = cursor_span(1e-6, 3e-6);
        assert!((c.dx - 2e-6).abs() < 1e-18);
        assert!((c.inv_dx.unwrap() - 5e5).abs() < 1e-6);
        assert_eq!(cursor_span(1.0, 1.0).inv_dx, None);
    }
}
