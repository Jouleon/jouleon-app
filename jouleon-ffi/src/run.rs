//! Shared state of a cancellable run ([`crate::api::RunControl`]): a cancel flag and the
//! latest progress, as atomics so that the UI isolate can read and set them while the run's
//! observer writes them on the bridge worker thread. No physics here.

use std::sync::atomic::{AtomicBool, AtomicU64, Ordering};

use jouleon_core::circuit::{Control, Progress};

use crate::api::RunProgress;

#[derive(Debug, Default)]
pub(crate) struct RunState {
    cancelled: AtomicBool,
    /// `f64::to_bits` of the simulated time in s.
    t_simulated: AtomicU64,
    period: AtomicU64,
    shooting_iteration: AtomicU64,
    steps: AtomicU64,
}

fn count(n: usize) -> u64 {
    u64::try_from(n).unwrap_or(u64::MAX)
}

impl RunState {
    pub(crate) fn cancel(&self) {
        self.cancelled.store(true, Ordering::Relaxed);
    }

    pub(crate) fn is_cancelled(&self) -> bool {
        self.cancelled.load(Ordering::Relaxed)
    }

    /// The run's observer: stores `p` and answers [`Control::Stop`] once cancelled.
    pub(crate) fn observe(&self, p: Progress) -> Control {
        self.t_simulated
            .store(p.t_simulated.to_bits(), Ordering::Relaxed);
        self.period.store(count(p.period), Ordering::Relaxed);
        self.shooting_iteration
            .store(count(p.shooting_iteration), Ordering::Relaxed);
        self.steps.fetch_add(1, Ordering::Relaxed);
        if self.is_cancelled() {
            Control::Stop
        } else {
            Control::Continue
        }
    }

    pub(crate) fn progress(&self) -> RunProgress {
        RunProgress {
            t_simulated: f64::from_bits(self.t_simulated.load(Ordering::Relaxed)),
            period: self.period.load(Ordering::Relaxed),
            shooting_iteration: self.shooting_iteration.load(Ordering::Relaxed),
            steps: self.steps.load(Ordering::Relaxed),
        }
    }
}

/// Shared state of a cancellable field solve ([`crate::api::FieldControl`]): a cancel flag and
/// the latest `jouleon_fem2d::SolveProgress`, as atomics.
#[derive(Debug, Default)]
pub(crate) struct FieldRunState {
    cancelled: AtomicBool,
    /// `f64::to_bits` of the fraction done (dimensionless, 0 … 1).
    fraction: AtomicU64,
    step: AtomicU64,
    steps: AtomicU64,
    iteration: AtomicU64,
}

impl FieldRunState {
    pub(crate) fn cancel(&self) {
        self.cancelled.store(true, Ordering::Relaxed);
    }

    pub(crate) fn is_cancelled(&self) -> bool {
        self.cancelled.load(Ordering::Relaxed)
    }

    /// The solve's observer: stores `p` and answers [`Control::Stop`] once cancelled.
    pub(crate) fn observe(&self, p: jouleon_fem2d::SolveProgress) -> Control {
        self.fraction.store(p.fraction.to_bits(), Ordering::Relaxed);
        self.step.store(count(p.step), Ordering::Relaxed);
        self.steps.store(count(p.steps), Ordering::Relaxed);
        self.iteration.store(count(p.iteration), Ordering::Relaxed);
        if self.is_cancelled() {
            Control::Stop
        } else {
            Control::Continue
        }
    }

    /// Observer of field solves that run side by side: `step` is the number of finished solves.
    pub(crate) fn observe_sweep(&self, p: jouleon_io::field::SweepProgress) -> Control {
        self.fraction.store(p.fraction.to_bits(), Ordering::Relaxed);
        self.step.store(count(p.done), Ordering::Relaxed);
        self.steps.store(count(p.total), Ordering::Relaxed);
        self.iteration.store(0, Ordering::Relaxed);
        if self.is_cancelled() {
            Control::Stop
        } else {
            Control::Continue
        }
    }

    /// Progress of a call without its own observer (direct solves): `done` of `steps` steps.
    /// Errors with the stable "cancelled by the caller" text once cancelled.
    pub(crate) fn report_step(&self, done: usize, steps: usize) -> Result<(), String> {
        let steps = steps.max(1);
        let f = done.min(steps) as f64 / steps as f64;
        self.fraction.store(f.to_bits(), Ordering::Relaxed);
        self.step.store(count(done), Ordering::Relaxed);
        self.steps.store(count(steps), Ordering::Relaxed);
        self.iteration.store(0, Ordering::Relaxed);
        if self.is_cancelled() {
            Err(jouleon_core::Error::Cancelled.to_string())
        } else {
            Ok(())
        }
    }

    /// Observer of a counted run (mission steps, optimizer evaluations): stores `done` of
    /// `total` (fraction 0 when `total` is 0, i.e. unknown) and answers [`Control::Stop`] once
    /// cancelled.
    pub(crate) fn observe_count(&self, done: usize, total: usize) -> Control {
        let f = if total == 0 {
            0.0
        } else {
            done.min(total) as f64 / total as f64
        };
        self.fraction.store(f.to_bits(), Ordering::Relaxed);
        self.step.store(count(done), Ordering::Relaxed);
        self.steps.store(count(total), Ordering::Relaxed);
        self.iteration.store(0, Ordering::Relaxed);
        if self.is_cancelled() {
            Control::Stop
        } else {
            Control::Continue
        }
    }

    pub(crate) fn progress(&self) -> crate::api::FieldProgress {
        crate::api::FieldProgress {
            fraction: f64::from_bits(self.fraction.load(Ordering::Relaxed)),
            step: self.step.load(Ordering::Relaxed),
            steps: self.steps.load(Ordering::Relaxed),
            iteration: self.iteration.load(Ordering::Relaxed),
        }
    }
}

/// Shared state of a cancellable surrogate-assisted optimisation
/// ([`crate::optimizer::SurrogateControl`]): a cancel flag and the latest
/// `jouleon_surrogate::SurrogateProgress`, as atomics.
#[derive(Debug)]
pub(crate) struct SurrogateRunState {
    cancelled: AtomicBool,
    /// 0 sampling, 1 fitting, 2 searching, 3 checking.
    phase: AtomicU64,
    round: AtomicU64,
    max_rounds: AtomicU64,
    kernel_runs: AtomicU64,
    /// Upper bound of the kernel runs of the call (count, 0 before the start).
    kernel_runs_max: AtomicU64,
    failed: AtomicU64,
    /// `f64::to_bits` of the best kernel merit; `u64::MAX` (a NaN pattern) while there is none.
    best_merit: AtomicU64,
    batch_done: AtomicU64,
    batch_size: AtomicU64,
}

/// [`SurrogateRunState::best_merit`] while no kernel point is usable.
const NO_MERIT: u64 = u64::MAX;

impl Default for SurrogateRunState {
    /// Not cancelled, no progress, no best merit.
    fn default() -> Self {
        SurrogateRunState {
            cancelled: AtomicBool::new(false),
            phase: AtomicU64::new(0),
            round: AtomicU64::new(0),
            max_rounds: AtomicU64::new(0),
            kernel_runs: AtomicU64::new(0),
            kernel_runs_max: AtomicU64::new(0),
            failed: AtomicU64::new(0),
            best_merit: AtomicU64::new(NO_MERIT),
            batch_done: AtomicU64::new(0),
            batch_size: AtomicU64::new(0),
        }
    }
}

impl SurrogateRunState {
    pub(crate) fn cancel(&self) {
        self.cancelled.store(true, Ordering::Relaxed);
    }

    pub(crate) fn is_cancelled(&self) -> bool {
        self.cancelled.load(Ordering::Relaxed)
    }

    /// Before the call: no progress yet, at most `kernel_runs_max` kernel runs (count).
    pub(crate) fn start(&self, kernel_runs_max: usize, max_rounds: usize) {
        self.kernel_runs_max
            .store(count(kernel_runs_max), Ordering::Relaxed);
        self.max_rounds.store(count(max_rounds), Ordering::Relaxed);
    }

    /// The loop's observer: stores `p` and answers [`Control::Stop`] once cancelled.
    pub(crate) fn observe(&self, p: jouleon_surrogate::SurrogateProgress) -> Control {
        use jouleon_surrogate::SurrogatePhase;
        let phase = match p.phase {
            SurrogatePhase::Sampling => 0,
            SurrogatePhase::Fitting => 1,
            SurrogatePhase::Searching => 2,
            SurrogatePhase::Checking => 3,
        };
        self.phase.store(phase, Ordering::Relaxed);
        self.round.store(count(p.round), Ordering::Relaxed);
        self.max_rounds
            .store(count(p.max_rounds), Ordering::Relaxed);
        self.kernel_runs
            .store(count(p.kernel_runs), Ordering::Relaxed);
        self.failed.store(count(p.failed), Ordering::Relaxed);
        self.best_merit.store(
            p.best_merit.map_or(NO_MERIT, f64::to_bits),
            Ordering::Relaxed,
        );
        self.batch_done
            .store(count(p.batch_done), Ordering::Relaxed);
        self.batch_size
            .store(count(p.batch_size), Ordering::Relaxed);
        if self.is_cancelled() {
            Control::Stop
        } else {
            Control::Continue
        }
    }

    pub(crate) fn progress(&self) -> crate::optimizer::SurrogateProgressDto {
        use crate::optimizer::SurrogatePhaseDto;
        let load = |a: &AtomicU64| u32::try_from(a.load(Ordering::Relaxed)).unwrap_or(u32::MAX);
        let kernel_runs = load(&self.kernel_runs);
        let kernel_runs_max = load(&self.kernel_runs_max);
        let merit = self.best_merit.load(Ordering::Relaxed);
        crate::optimizer::SurrogateProgressDto {
            phase: match self.phase.load(Ordering::Relaxed) {
                1 => SurrogatePhaseDto::Fitting,
                2 => SurrogatePhaseDto::Searching,
                3 => SurrogatePhaseDto::Checking,
                _ => SurrogatePhaseDto::Sampling,
            },
            round: load(&self.round),
            max_rounds: load(&self.max_rounds),
            kernel_runs,
            kernel_runs_max,
            fraction: if kernel_runs_max == 0 {
                0.0
            } else {
                kernel_runs.min(kernel_runs_max) as f64 / kernel_runs_max as f64
            },
            failed: load(&self.failed),
            best_merit: (merit != NO_MERIT).then(|| f64::from_bits(merit)),
            batch_done: load(&self.batch_done),
            batch_size: load(&self.batch_size),
        }
    }
}

/// Wall-clock timer of one run on the bridge worker thread, so the app shows how long the
/// Rust side computed (without the bridge's queueing and copying). `std::time::Instant` is
/// not available on `wasm32-unknown-unknown` (it panics there), so the web demo reports no
/// time. Measurement only, no physics.
pub(crate) struct RunClock {
    #[cfg(not(target_arch = "wasm32"))]
    start: std::time::Instant,
}

impl RunClock {
    /// Starts the timer.
    pub(crate) fn start() -> Self {
        RunClock {
            #[cfg(not(target_arch = "wasm32"))]
            start: std::time::Instant::now(),
        }
    }

    /// Time since [`RunClock::start`] in s (≥ 0); `None` on wasm32.
    pub(crate) fn elapsed_s(&self) -> Option<f64> {
        #[cfg(not(target_arch = "wasm32"))]
        {
            Some(self.start.elapsed().as_secs_f64())
        }
        #[cfg(target_arch = "wasm32")]
        {
            None
        }
    }
}
