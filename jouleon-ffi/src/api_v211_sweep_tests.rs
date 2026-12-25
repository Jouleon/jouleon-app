//! Tests of the unified sweep (v2.11.0, #286): `project_sweep_grid_controlled`, the `sweep`
//! section through the DTOs and the old sweep functions as wrappers that reproduce their
//! former results bit for bit. Expected values come from direct `jouleon-io` calls (the ffi
//! only maps).

use crate::api::*;
use crate::optimizer::*;
use crate::params::*;
use crate::schematic::*;

const OPTIMIZER: &str = include_str!("../tests/shared/examples/projects/buck-optimizer.jouleon");
const V12_CIRCUIT: &str = include_str!("../tests/shared/jouleon-io/data/v12_circuit_sweep.jouleon");

fn grid_axis(p: ProjectParameterDto, lower: f64, upper: f64, points: u32) -> SweepAxisDto {
    SweepAxisDto {
        parameter: Some(p),
        symbol: String::new(),
        key: String::new(),
        values: None,
        lower,
        upper,
        points,
        spacing: SpacingDto::Linear,
    }
}

fn values_axis(p: ProjectParameterDto, values: Vec<f64>) -> SweepAxisDto {
    SweepAxisDto {
        values: Some(values),
        ..grid_axis(p, 0.0, 0.0, 0)
    }
}

/// 3×2 grid through the ffi: row-major order and the values of a direct evaluation.
#[test]
fn project_sweep_grid_3x2_order_and_values() {
    let file = project_file_from_json(OPTIMIZER.into()).unwrap();
    let sweep = ProjectSweepDto {
        axes: vec![
            values_axis(ProjectParameterDto::LoadCurrent, vec![10.0, 15.0, 20.0]),
            grid_axis(ProjectParameterDto::SwitchingFrequency, 1e5, 2e5, 2),
        ],
        outputs: vec!["total_loss".into()],
    };
    assert_eq!(project_sweep_check(file.clone(), sweep.clone()), None);
    let out =
        project_sweep_grid_controlled(file.clone(), sweep.clone(), None, &FieldControl::new())
            .unwrap();
    assert_eq!(
        out.axis_names,
        vec!["load_current".to_string(), "switching_frequency".into()]
    );
    assert_eq!(out.axis_units, vec!["A".to_string(), "Hz".into()]);
    let xs: Vec<Vec<f64>> = out.points.iter().map(|p| p.x.clone()).collect();
    assert_eq!(
        xs,
        vec![
            vec![10.0, 1e5],
            vec![10.0, 2e5],
            vec![15.0, 1e5],
            vec![15.0, 2e5],
            vec![20.0, 1e5],
            vec![20.0, 2e5],
        ]
    );
    let doc = crate::sim::to_document(&file).unwrap();
    let k = out
        .outputs
        .iter()
        .position(|o| o.key == "total_loss")
        .unwrap();
    for p in &out.points {
        let q = jouleon_io::with_parameter(
            &doc.project,
            jouleon_io::ProjectParameter::LoadCurrent,
            p.x[0],
        )
        .unwrap();
        let q = jouleon_io::with_parameter(
            &q,
            jouleon_io::ProjectParameter::SwitchingFrequency,
            p.x[1],
        )
        .unwrap();
        let r = jouleon_io::evaluate_document(&jouleon_io::ProjectDocument {
            project: q,
            components: doc.components.clone(),
        })
        .unwrap();
        assert_eq!(p.values[k], Some(r.total_loss));
    }
    // With the optimizer settings: objective and constraint outputs.
    let o = project_sweep_grid_controlled(
        file.clone(),
        sweep.clone(),
        file.project.optimizer.clone(),
        &FieldControl::new(),
    )
    .unwrap();
    assert!(o.outputs.iter().any(|x| x.key == "objective"));
    assert!(o.outputs.iter().any(|x| x.key == "constraint:t_j_max"));
    // Cancelled.
    let c = FieldControl::new();
    c.cancel();
    assert!(project_sweep_grid_controlled(file.clone(), sweep, None, &c).is_err());
    // A parameter the buck does not have.
    let bad = ProjectSweepDto {
        axes: vec![values_axis(ProjectParameterDto::PhaseShift, vec![0.1])],
        outputs: Vec::new(),
    };
    assert!(project_sweep_check(file, bad).is_some());
}

/// The old 1-D `project_sweep` through the new path equals the former per-value
/// `evaluate_document` loop (reproduced here) bit for bit.
#[test]
fn project_sweep_is_bit_identical_to_the_former_loop() {
    let file = project_file_from_json(OPTIMIZER.into()).unwrap();
    let (from, to, n) = (12.0, 31.0, 7_u32);
    let new = project_sweep(
        file.project.clone(),
        SweepParam::LoadCurrent,
        from,
        to,
        n,
        None,
    )
    .unwrap();
    let doc = crate::convert::to_document(&file.project).unwrap();
    for (k, pt) in new.iter().enumerate() {
        let k = k as u32;
        let value = if k + 1 == n {
            to
        } else {
            from + (to - from) * f64::from(k) / f64::from(n - 1)
        };
        assert_eq!(pt.value, value);
        let p = crate::convert::with_param(&doc.project, SweepParam::LoadCurrent, value).unwrap();
        let point = jouleon_io::ProjectDocument {
            project: p,
            components: doc.components.clone(),
        };
        let r = jouleon_io::evaluate_document(&point).unwrap();
        assert_eq!(pt.balance, Some(crate::convert::balance(&point.project, r)));
        assert_eq!(pt.error, None);
    }
}

/// A format-12 own-circuit sweep reads as one values axis of the `sweep` section; the old
/// `project_circuit_sweep` still runs it, and the DTO round-trips.
#[test]
fn v12_circuit_sweep_through_the_dtos() {
    let file = project_file_from_json(V12_CIRCUIT.into()).unwrap();
    let sweep = file.project.sweep.clone().unwrap();
    assert_eq!(sweep.axes.len(), 1);
    let a = &sweep.axes[0];
    assert_eq!(
        (a.parameter, a.symbol.as_str(), a.key.as_str()),
        (None, "R1", "r")
    );
    assert_eq!(a.values, Some(vec![500.0, 1000.0, 2000.0]));
    let json = project_file_to_json(file.clone()).unwrap();
    assert!(json.contains("\"format_version\": 15"));
    assert_eq!(project_file_from_json(json).unwrap(), file);
    assert_eq!(project_circuit_sweep_check(file.clone()), None);
    let old = project_circuit_sweep(file.clone(), &RunControl::new()).unwrap();
    assert_eq!(old.points.len(), 3);
    let new = project_sweep_grid_controlled(file, sweep, None, &FieldControl::new()).unwrap();
    assert_eq!(new.axis_units, vec!["Ω".to_string()]);
    let k = new
        .outputs
        .iter()
        .position(|o| o.key == "p_sources")
        .unwrap();
    for (o, n) in old.points.iter().zip(&new.points) {
        assert_eq!(o.value, n.x[0]);
        assert_eq!(Some(o.p_sources_w), n.values[k]);
    }
}
