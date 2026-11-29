//! Min/max decimation of a sampled curve for display.
//!
//! This is display logic, not physics: it only selects which of the given samples are drawn.
//! A line plot that is `width` pixel columns wide cannot show more than two distinct values per
//! column (the lowest and the highest sample that fall into it). Keeping exactly those two
//! samples per column, in their original order, draws the same picture as drawing every sample,
//! while the number of points that cross the bridge and reach the painter stays bounded by
//! `2 · width` however long the series is.
//!
//! Reference: the classic "min/max per pixel column" (M4 without first/last) scheme, see
//! U. Jugel et al., "M4: A Visualization-Oriented Time Series Data Aggregation", PVLDB 7(10), 2014.
//! The selection itself lives in `jouleon-core` (one implementation for every interface).

use jouleon_core::circuit::waveform::decimate_min_max_window;

/// Result of [`decimate_min_max`]: the samples to draw, in ascending x order.
#[derive(Debug, Clone, Default, PartialEq)]
pub struct Decimated {
    /// x values of the selected samples, unit of the input x (e.g. s). Non-decreasing.
    pub x: Vec<f64>,
    /// y values of the selected samples, unit of the input y (e.g. V, A, W).
    pub y: Vec<f64>,
}

impl Decimated {
    /// Number of selected samples.
    pub fn len(&self) -> usize {
        self.x.len()
    }

    /// `true` if no sample was selected.
    pub fn is_empty(&self) -> bool {
        self.x.is_empty()
    }
}

/// Selects at most `2 · width` samples of the curve `(x, y)` that draw the same line as all
/// samples inside the visible range `[x_min, x_max]` on a plot `width` pixel columns wide.
///
/// Thin wrapper of the single implementation
/// [`jouleon_core::circuit::waveform::decimate_min_max_window`] (see there for the rules: per
/// column the lowest and the highest sample in index order, the nearest neighbour outside
/// each edge, short input unchanged, degenerate input empty). `x` must be non-decreasing and
/// finite, `y` finite.
pub fn decimate_min_max(x: &[f64], y: &[f64], x_min: f64, x_max: f64, width: usize) -> Decimated {
    let keep = decimate_min_max_window(x, y, x_min, x_max, width);
    Decimated {
        x: keep.iter().map(|&k| x[k]).collect(),
        y: keep.iter().map(|&k| y[k]).collect(),
    }
}

#[cfg(test)]
mod tests {
    use super::*;

    /// Ramp x = 0, 1, …, n-1 (s).
    fn ramp(n: usize) -> Vec<f64> {
        (0..n).map(|i| i as f64).collect()
    }

    #[test]
    fn hand_built_case() {
        // 8 samples, range [0, 8), 2 columns of width 4: column 0 holds x = 0..3, column 1
        // holds x = 4..7. No neighbours exist outside the range.
        let x = ramp(8);
        let y = [0.0, 5.0, -1.0, 2.0, 3.0, 3.0, 9.0, -4.0];
        let d = decimate_min_max(&x, &y, 0.0, 7.999, 2);
        // Column 0: min -1 at x=2, max 5 at x=1 -> emitted in index order (1, 2).
        // Column 1: min -4 at x=7, max 9 at x=6 -> (6, 7).
        assert_eq!(d.x, vec![1.0, 2.0, 6.0, 7.0]);
        assert_eq!(d.y, vec![5.0, -1.0, 9.0, -4.0]);
    }

    #[test]
    fn hand_built_case_with_neighbours() {
        // Range [10, 20) with width 1 over x = 0..29: the visible samples are 10..19, the
        // neighbours 9 and 20 join the single column. 12 samples > 2 -> decimated.
        let x = ramp(30);
        let mut y = vec![0.0; 30];
        y[9] = -7.0; // left neighbour is the column minimum
        y[15] = 3.0; // visible maximum
        y[25] = 100.0; // far outside the range: must not appear
        let d = decimate_min_max(&x, &y, 10.0, 19.5, 1);
        assert_eq!(d.x, vec![9.0, 15.0]);
        assert_eq!(d.y, vec![-7.0, 3.0]);
    }

    #[test]
    fn short_input_is_returned_unchanged() {
        let x = [0.0, 1.0, 2.0];
        let y = [3.0, 1.0, 2.0];
        let d = decimate_min_max(&x, &y, 0.0, 2.0, 10);
        assert_eq!(d.x, x.to_vec());
        assert_eq!(d.y, y.to_vec());
    }

    #[test]
    fn global_extremes_survive_and_length_is_bounded() {
        // 100 000 samples of a deterministic pseudo-random walk with planted extremes at known
        // indices; the expected extremes are the planted values, not a run of the code.
        let n = 100_000;
        let x: Vec<f64> = (0..n).map(|i| i as f64 * 1e-6).collect(); // s
        let mut state: u64 = 0x1234_5678_9abc_def0;
        let mut y: Vec<f64> = (0..n)
            .map(|_| {
                // xorshift64; values in [-1, 1)
                state ^= state << 13;
                state ^= state >> 7;
                state ^= state << 17;
                (state >> 11) as f64 / (1u64 << 52) as f64 - 1.0
            })
            .collect();
        y[31_337] = 42.0;
        y[77_777] = -42.0;
        for width in [1, 2, 3, 640, 1000, 1920, 3840, 49_999] {
            let d = decimate_min_max(&x, &y, x[0], x[n - 1], width);
            assert!(d.len() <= 2 * width, "width {width}: {} points", d.len());
            assert!(d.y.contains(&42.0), "max lost at width {width}");
            assert!(d.y.contains(&-42.0), "min lost at width {width}");
            assert!(d.x.contains(&x[31_337]) && d.x.contains(&x[77_777]));
        }
    }

    #[test]
    fn output_x_is_monotonic_and_from_input() {
        let n = 10_007;
        let x: Vec<f64> = (0..n).map(|i| (i as f64).powf(1.3)).collect(); // uneven spacing
        let y: Vec<f64> = (0..n).map(|i| ((i * 7919) % 1000) as f64).collect();
        for (x_min, x_max, width) in [
            (0.0, x[n - 1], 500),
            (1000.0, 50_000.0, 333),
            (-1e9, 1e9, 1),
        ] {
            let d = decimate_min_max(&x, &y, x_min, x_max, width);
            assert!(!d.is_empty());
            assert!(d.len() <= 2 * width);
            assert!(d.x.windows(2).all(|w| w[0] < w[1]), "x not increasing");
            // Every output pair is an input sample.
            for (xo, yo) in d.x.iter().zip(&d.y) {
                let i = x.partition_point(|v| v < xo);
                assert_eq!((x[i], y[i]), (*xo, *yo));
            }
        }
    }

    #[test]
    fn every_column_keeps_its_extremes() {
        // 4 columns of 25 samples each; in column k the max is 10+k at offset 3 and the min is
        // -10-k at offset 20. Expected output written down by hand from that construction.
        let x = ramp(100);
        let mut y = vec![0.0; 100];
        for k in 0..4 {
            y[25 * k + 3] = 10.0 + k as f64;
            y[25 * k + 20] = -10.0 - k as f64;
        }
        let d = decimate_min_max(&x, &y, 0.0, 99.999, 4);
        assert_eq!(d.x, vec![3.0, 20.0, 28.0, 45.0, 53.0, 70.0, 78.0, 95.0]);
        assert_eq!(
            d.y,
            vec![10.0, -10.0, 11.0, -11.0, 12.0, -12.0, 13.0, -13.0]
        );
    }

    #[test]
    fn empty_and_degenerate_inputs() {
        let x = ramp(10);
        let y = vec![1.0; 10];
        assert!(decimate_min_max(&[], &[], 0.0, 1.0, 100).is_empty());
        assert!(decimate_min_max(&x, &y, 0.0, 9.0, 0).is_empty());
        assert!(decimate_min_max(&x, &y, 5.0, 5.0, 100).is_empty());
        assert!(decimate_min_max(&x, &y, 9.0, 0.0, 100).is_empty());
        assert!(decimate_min_max(&x, &y, f64::NAN, 9.0, 100).is_empty());
        assert!(decimate_min_max(&x, &y, 0.0, f64::INFINITY, 100).is_empty());
        // Mismatched lengths use the common prefix.
        let d = decimate_min_max(&x, &y[..3], 0.0, 9.0, 100);
        assert_eq!(d.x, vec![0.0, 1.0, 2.0]);
    }

    #[test]
    fn range_outside_the_data_keeps_only_the_nearest_neighbour() {
        let x = ramp(10);
        let y: Vec<f64> = (0..10).map(|i| i as f64 * 2.0).collect();
        // Right of the data: only the last sample (left neighbour) remains.
        let d = decimate_min_max(&x, &y, 20.0, 30.0, 100);
        assert_eq!((d.x, d.y), (vec![9.0], vec![18.0]));
        // Left of the data: only the first sample (right neighbour) remains.
        let d = decimate_min_max(&x, &y, -30.0, -20.0, 100);
        assert_eq!((d.x, d.y), (vec![0.0], vec![0.0]));
        // Range between two samples: both neighbours.
        let d = decimate_min_max(&x, &y, 3.2, 3.8, 100);
        assert_eq!((d.x, d.y), (vec![3.0, 4.0], vec![6.0, 8.0]));
    }

    #[test]
    fn constant_signal_gives_one_point_per_column() {
        let x = ramp(1000);
        let y = vec![2.5; 1000];
        let d = decimate_min_max(&x, &y, 0.0, 1000.0, 10);
        assert_eq!(d.len(), 10);
        assert!(d.y.iter().all(|&v| v == 2.5));
    }
}
