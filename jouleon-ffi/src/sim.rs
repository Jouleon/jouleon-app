//! Mapping between the simulation DTOs of [`crate::api`] and `jouleon_io::Simulation`,
//! `jouleon_io::PeriodicStats` and the core's one-period waveforms.
//!
//! Pure data mapping: no formula, no physics.

use jouleon_core::circuit::templates::PeriodicResult;
use jouleon_io::{PeriodicStats, ProjectDocument, Simulation, SimulationMode};

use crate::api::{
    PeriodicStatsDto, PeriodicWaveforms, ProjectFileDto, SignalInfo, SignalKind, SimulationDto,
    SimulationModeDto,
};

pub(crate) fn mode_to_io(m: SimulationModeDto) -> SimulationMode {
    match m {
        SimulationModeDto::Analytic => SimulationMode::Analytic,
        SimulationModeDto::Switching => SimulationMode::Switching,
        SimulationModeDto::Shooting => SimulationMode::Shooting,
    }
}

pub(crate) fn mode_from_io(m: SimulationMode) -> SimulationModeDto {
    match m {
        SimulationMode::Analytic => SimulationModeDto::Analytic,
        SimulationMode::Switching => SimulationModeDto::Switching,
        SimulationMode::Shooting => SimulationModeDto::Shooting,
    }
}

pub(crate) fn to_simulation(d: &SimulationDto) -> Simulation {
    Simulation {
        mode: mode_to_io(d.mode),
        t_stop: d.t_stop,
        rel_tol: d.rel_tol,
        max_periods: d.max_periods,
        ss_tol: d.ss_tol,
        h_max: d.h_max,
        c_out: d.c_out,
        esr: d.esr,
        f_out: d.f_out,
    }
}

pub(crate) fn from_simulation(s: &Simulation) -> SimulationDto {
    SimulationDto {
        mode: mode_from_io(s.mode),
        t_stop: s.t_stop,
        rel_tol: s.rel_tol,
        max_periods: s.max_periods,
        ss_tol: s.ss_tol,
        h_max: s.h_max,
        c_out: s.c_out,
        esr: s.esr,
        f_out: s.f_out,
    }
}

/// DTO → document, with the file's simulation section in `project.simulation`.
pub(crate) fn to_document(d: &ProjectFileDto) -> Result<ProjectDocument, String> {
    let mut doc = crate::convert::to_document(&d.project)?;
    doc.project.simulation = to_simulation(&d.simulation);
    Ok(doc)
}

/// Document → DTO (lossless: `to_document(&from_document(d)?) == Ok(d)`).
pub(crate) fn from_document(doc: &ProjectDocument) -> Result<ProjectFileDto, String> {
    Ok(ProjectFileDto {
        project: crate::convert::from_document(doc)?,
        simulation: from_simulation(&doc.project.simulation),
    })
}

/// DTO → the format-4 split view (without embedded components), so that tests can compare
/// the document path with `jouleon_io::evaluate_file`.
#[cfg(test)]
pub(crate) fn to_file(d: &ProjectFileDto) -> Result<jouleon_io::ProjectFile, String> {
    Ok(jouleon_io::ProjectFile {
        project: crate::convert::to_project(&d.project)?,
        simulation: to_simulation(&d.simulation),
    })
}

/// Saturating `usize` → `u32` for counters.
fn count(n: usize) -> u32 {
    u32::try_from(n).unwrap_or(u32::MAX)
}

pub(crate) fn stats(s: &PeriodicStats) -> PeriodicStatsDto {
    PeriodicStatsDto {
        period: s.period,
        newton_iterations: count(s.newton_iterations),
        period_integrations: count(s.period_integrations),
        thermal_iterations: count(s.thermal_iterations),
        residual: s.residual,
        energy_residual: s.energy_residual,
    }
}

/// Keeps the circuit and waveforms of `r`; signals are node voltages (in node order), then
/// element currents (in element order).
pub(crate) fn waveforms(r: PeriodicResult) -> PeriodicWaveforms {
    let circuit = r.template.circuit;
    let signals = circuit
        .nodes
        .iter()
        .map(|n| SignalInfo {
            name: format!("V({n})"),
            unit: "V".into(),
            kind: SignalKind::NodeVoltage,
        })
        .chain(circuit.elements.iter().map(|e| SignalInfo {
            name: format!("I({})", e.name),
            unit: "A".into(),
            kind: SignalKind::ElementCurrent,
        }))
        .collect();
    PeriodicWaveforms {
        period: r.solution.period,
        signals,
        result: r.solution.waveforms,
        more: Vec::new(),
        circuit: Some(circuit),
        edges: Default::default(),
    }
}
