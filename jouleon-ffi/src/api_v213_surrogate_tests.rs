//! Tests of the surrogate-assisted optimisation through the ffi (v2.13.0):
//! `project_surrogate_optimize_controlled` passes `jouleon_io::surrogate_optimize` through
//! (expected values come from the direct `jouleon-io` call with the same options; the ffi only
//! maps), reports progress and cancels through its `SurrogateControl`.

use jouleon_core::circuit::Control;
use jouleon_surrogate::{CheckRole, ModelKind, SurrogateOptions};

use crate::api::*;
use crate::optimizer::*;
use crate::params::*;

const OPTIMIZER: &str = include_str!("../tests/shared/examples/projects/buck-optimizer.jouleon");

/// The direct `jouleon-io` run with the options the ffi builds from `model` and `max_rounds`.
fn io_run(
    file: &ProjectFileDto,
    settings: &OptimizerSettingsDto,
    model: ModelKind,
    max_rounds: usize,
) -> jouleon_io::ProjectSurrogateRun {
    let doc = crate::sim::to_document(file).unwrap();
    let options = SurrogateOptions {
        model,
        max_rounds,
        ..SurrogateOptions::default()
    };
    jouleon_io::surrogate_optimize(&doc, &settings_to_io(settings), &options, &mut |_| {
        Control::Continue
    })
    .unwrap()
}

/// Every field of the output against the direct run: same points, same kernel values, same
/// estimates, same best point; the proposed file differs only in the optimised value.
fn assert_passes_through(out: &SurrogateOutputDto, io: &jouleon_io::ProjectSurrogateRun) {
    let r = &io.result;
    assert_eq!(out.x, r.x);
    assert_eq!(out.objective, r.evaluation.objectives[0]);
    assert_eq!(out.constraints, r.evaluation.constraints);
    assert_eq!(out.merit, r.merit);
    assert_eq!(out.feasible, r.feasible);
    assert_eq!(out.converged, r.converged);
    assert_eq!(out.kernel_runs as usize, r.kernel_runs);
    assert_eq!(out.failed_runs as usize, r.failed_runs);
    assert_eq!(out.rounds as usize, r.rounds);
    assert_eq!(out.best_index as usize, r.best);
    assert_eq!(out.points.len(), r.history.len());
    for (p, h) in out.points.iter().zip(&r.history) {
        assert_eq!(p.round as usize, h.round);
        let role = match h.role {
            CheckRole::Initial => SurrogateRoleDto::Initial,
            CheckRole::Best => SurrogateRoleDto::Best,
            CheckRole::Uncertain => SurrogateRoleDto::Uncertain,
            CheckRole::Pareto => SurrogateRoleDto::Pareto,
        };
        assert_eq!(p.role, role);
        assert_eq!(p.kernel.x, h.record.x);
        assert_eq!(
            p.kernel.objective,
            h.record.evaluation.as_ref().map(|e| e.objectives[0])
        );
        assert_eq!(p.kernel.feasible, h.record.feasible);
        assert_eq!(p.kernel.error, h.record.error);
        match (&p.estimate, &h.estimate) {
            (None, None) => {}
            (Some(a), Some(b)) => {
                assert_eq!(a.objective, b.objectives[0]);
                assert_eq!(a.objective_std, b.objectives_std[0]);
                assert_eq!(a.constraints, b.constraints);
                assert_eq!(a.constraints_std, b.constraints_std);
            }
            (a, b) => panic!("estimate {a:?} against {b:?}"),
        }
    }
    // The best point is a kernel point of the list.
    assert_eq!(out.points[out.best_index as usize].kernel.x, out.x);
    assert_eq!(
        out.points[out.best_index as usize].kernel.objective,
        Some(out.objective)
    );
}

#[test]
fn surrogate_defaults_and_limits() {
    assert_eq!(
        surrogate_options_default(),
        SurrogateOptionsDto {
            model: SurrogateModelDto::Rbf,
            max_rounds: 5,
        }
    );
    assert_eq!(surrogate_max_parameters(), 6);
    assert_eq!(surrogate_max_rounds(), 20);
}

/// Buck example (f_sw, total loss, T_j ≤ 125 °C), default options: the output is the direct
/// `jouleon_io::surrogate_optimize` run, the last progress counts every kernel run against
/// the bound 20 + 5 · 15 = 95 (start sample max(10, 20 · 1), 10 best + 5 uncertain points
/// per round), and the proposed file changes f_sw only, to the best kernel point.
#[test]
fn surrogate_output_equals_io_surrogate_optimize() {
    let file = project_file_from_json(OPTIMIZER.into()).unwrap();
    let settings = file.project.optimizer.clone().unwrap();
    let control = SurrogateControl::new();
    let p = control.progress();
    assert_eq!(
        (p.kernel_runs, p.kernel_runs_max, p.best_merit),
        (0, 0, None)
    );
    assert_eq!(p.fraction, 0.0);
    let out = project_surrogate_optimize_controlled(
        file.clone(),
        settings.clone(),
        surrogate_options_default(),
        &control,
    )
    .unwrap();
    let io = io_run(&file, &settings, ModelKind::Rbf, 5);
    assert_passes_through(&out, &io);
    assert_eq!(out.model, SurrogateModelDto::Rbf);
    assert_eq!(out.max_rounds, 5);
    assert!(out
        .points
        .iter()
        .any(|p| p.role == SurrogateRoleDto::Initial));
    assert!(out.points.iter().any(|p| p.estimate.is_some()));

    let p = control.progress();
    assert!(!control.is_cancelled());
    assert_eq!(p.kernel_runs, out.kernel_runs);
    assert_eq!(p.kernel_runs_max, 95);
    assert_eq!(p.max_rounds, 5);
    assert!(p.fraction > 0.0 && p.fraction <= 1.0, "{p:?}");
    assert_eq!(p.best_merit, Some(out.merit));

    let diff = project_file_diff(file, out.best).unwrap();
    assert_eq!(diff.len(), 1, "{diff:?}");
    assert_eq!(diff[0].path, "study.operating_point.f_sw");
    assert_eq!(diff[0].new_number, Some(out.x[0]));
}

/// Two parameters with the MLP ensemble and one round: model and rounds reach the loop, and
/// the output is again the direct run.
#[test]
fn surrogate_takes_the_model_and_the_rounds() {
    let mut file = project_file_from_json(OPTIMIZER.into()).unwrap();
    let mut settings = file.project.optimizer.clone().unwrap();
    settings.parameters.push(OptimizerParameterDto {
        parameter: ProjectParameterDto::Inductance,
        lower: 3e-6,
        upper: 30e-6,
        initial: None,
    });
    file.project.optimizer = Some(settings.clone());
    let control = SurrogateControl::new();
    let out = project_surrogate_optimize_controlled(
        file.clone(),
        settings.clone(),
        SurrogateOptionsDto {
            model: SurrogateModelDto::Mlp,
            max_rounds: 1,
        },
        &control,
    )
    .unwrap();
    let io = io_run(&file, &settings, ModelKind::Mlp, 1);
    assert_passes_through(&out, &io);
    assert_eq!(out.model, SurrogateModelDto::Mlp);
    assert_eq!(out.max_rounds, 1);
    assert!(out.rounds <= 1);
    assert_eq!(out.x.len(), 2);
    // Start sample max(10, 20 · 2) = 40 plus one round of 15 points.
    assert_eq!(control.progress().kernel_runs_max, 55);
}

/// A control cancelled before the call, and one cancelled from another thread while the
/// start sample runs: both calls end with "cancelled by the caller".
#[test]
fn surrogate_cancel_works() {
    let file = project_file_from_json(OPTIMIZER.into()).unwrap();
    let settings = file.project.optimizer.clone().unwrap();
    let cancelled = SurrogateControl::new();
    cancelled.cancel();
    let e = project_surrogate_optimize_controlled(
        file.clone(),
        settings.clone(),
        surrogate_options_default(),
        &cancelled,
    )
    .unwrap_err();
    assert_eq!(e, "cancelled by the caller");
    assert!(cancelled.is_cancelled());

    let control = SurrogateControl::new();
    let e = std::thread::scope(|scope| {
        let run = scope.spawn(|| {
            project_surrogate_optimize_controlled(
                file.clone(),
                settings.clone(),
                SurrogateOptionsDto {
                    model: SurrogateModelDto::Rbf,
                    max_rounds: 20,
                },
                &control,
            )
        });
        while control.progress().kernel_runs < 3 && !run.is_finished() {
            std::thread::yield_now();
        }
        control.cancel();
        run.join().unwrap()
    });
    // On a very fast machine the run may finish before the cancel; then it is complete.
    match e {
        Err(e) => assert_eq!(e, "cancelled by the caller"),
        Ok(out) => assert_eq!(out.kernel_runs, control.progress().kernel_runs),
    }
}

#[test]
fn surrogate_rejects_bad_options() {
    let file = project_file_from_json(OPTIMIZER.into()).unwrap();
    let settings = file.project.optimizer.clone().unwrap();
    for max_rounds in [0, 21] {
        let e = project_surrogate_optimize_controlled(
            file.clone(),
            settings.clone(),
            SurrogateOptionsDto {
                model: SurrogateModelDto::Rbf,
                max_rounds,
            },
            &SurrogateControl::new(),
        )
        .unwrap_err();
        assert!(e.contains("max_rounds"), "{e}");
    }
    let mut empty = settings.clone();
    empty.parameters.clear();
    assert!(project_surrogate_optimize_controlled(
        file,
        empty,
        surrogate_options_default(),
        &SurrogateControl::new(),
    )
    .is_err());
}
