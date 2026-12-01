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

    /// As [`FieldRunState::observe`] for part `part` of `parts` equal parts of one call (e.g.
    /// the F3 and the F6 solve of a one-way coupling): the fraction is mapped to
    /// (part + fraction)/parts, so the reported fraction stays monotone over the call.
    pub(crate) fn observe_part(
        &self,
        p: jouleon_fem2d::SolveProgress,
        part: usize,
        parts: usize,
    ) -> Control {
        let parts = parts.max(1);
        let f = (part as f64 + p.fraction.clamp(0.0, 1.0)) / parts as f64;
        self.fraction.store(f.to_bits(), Ordering::Relaxed);
        self.step.store(count(part), Ordering::Relaxed);
        self.steps.store(count(parts), Ordering::Relaxed);
        self.iteration.store(count(p.iteration), Ordering::Relaxed);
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

    pub(crate) fn progress(&self) -> crate::api::FieldProgress {
        crate::api::FieldProgress {
            fraction: f64::from_bits(self.fraction.load(Ordering::Relaxed)),
            step: self.step.load(Ordering::Relaxed),
            steps: self.steps.load(Ordering::Relaxed),
            iteration: self.iteration.load(Ordering::Relaxed),
        }
    }
}
