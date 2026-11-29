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
