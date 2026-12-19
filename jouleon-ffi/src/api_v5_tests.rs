//! Tests of the format-5 inductor mapping, the controlled run and the 2D field functions of
//! [`crate::api`], with the inputs the app uses. Expected values come from direct calls of
//! `jouleon-io` / `jouleon-fem2d` (the ffi only maps) or from hand-built meshes.

use crate::api::*;

const V5_TABLE: &str =
    include_str!("../tests/shared/jouleon-io/data/v5_buck_inductor_table.jouleon");
const V5_SHOOTING: &str =
    include_str!("../tests/shared/jouleon-io/data/v5_buck_inductor_shooting.jouleon");
const V5_HEATSINK: &str =
    include_str!("../tests/shared/jouleon-io/data/v5_buck_inductor_heatsink.jouleon");

#[test]
fn v5_files_round_trip_with_the_inductor() {
    for json in [V5_TABLE, V5_SHOOTING, V5_HEATSINK] {
        let expected = jouleon_io::ProjectFile::from_json(json).unwrap();
        let dto = project_file_from_json(json.into()).unwrap();
        let ind = dto.project.study.buck.as_ref().unwrap().inductor.as_ref();
        assert!(ind.is_some(), "inductor lost on open");
        let out = project_file_to_json(dto.clone()).unwrap();
        assert_eq!(jouleon_io::ProjectFile::from_json(&out).unwrap(), expected);
        assert_eq!(project_file_from_json(out).unwrap(), dto);
    }
}

#[test]
fn every_ac_factor_variant_round_trips() {
    let base = project_file_from_json(V5_TABLE.into()).unwrap();
    let fem2d = AcFactorDto {
        kind: AcFactorKind::Fem2d,
        frequencies: vec![],
        factors: vec![],
        dowell: None,
        fem2d: Some(Fem2dAcFactorDto {
            model: FoilWindingDto {
                layers: 4,
                thickness: 1e-4,
                gap: 2e-5,
                width: 1e-2,
                sigma: 5.8e7,
                mu_r: 1.0,
                fineness: 0.5,
            },
            frequencies: vec![1e5, 1e6],
            refinement: 0,
        }),
    };
    let dowell = AcFactorDto {
        kind: AcFactorKind::Dowell,
        frequencies: vec![],
        factors: vec![],
        dowell: Some(DowellDto {
            layers: 3,
            thickness: 2e-4,
            porosity: 0.8,
            rho_20: 1.72e-8,
        }),
        fem2d: None,
    };
    let none = AcFactorDto {
        kind: AcFactorKind::None,
        frequencies: vec![],
        factors: vec![],
        dowell: None,
        fem2d: None,
    };
    for ac in [fem2d, dowell, none] {
        let mut f = base.clone();
        let ind = f
            .project
            .study
            .buck
            .as_mut()
            .unwrap()
            .inductor
            .as_mut()
            .unwrap();
        ind.winding.ac_factor = ac;
        ind.core = CoreMaterialDto {
            kind: CoreMaterialKind::Steinmetz,
            k: Some(2.0),
            alpha: Some(1.3),
            beta: Some(2.6),
            material: None,
            fit_range: Some(SteinmetzFitRangeDto {
                f_min: Some(1e4),
                f_max: None,
                b_peak_min: None,
                b_peak_max: Some(0.3),
                t_min: None,
                t_max: None,
            }),
            steinmetz_t: None,
        };
        ind.thermal.reference = ThermalReferenceDto::Heatsink;
        let json = project_file_to_json(f.clone()).unwrap();
        assert_eq!(project_file_from_json(json).unwrap(), f);
    }
    // Fields of another variant are rejected.
    let mut bad = base.clone();
    let ind = bad
        .project
        .study
        .buck
        .as_mut()
        .unwrap()
        .inductor
        .as_mut()
        .unwrap();
    ind.winding.ac_factor.kind = AcFactorKind::None;
    assert!(project_file_validate(bad).is_err());
    let mut bad = base;
    let ind = bad
        .project
        .study
        .buck
        .as_mut()
        .unwrap()
        .inductor
        .as_mut()
        .unwrap();
    ind.core.k = Some(1.0);
    assert!(project_file_validate(bad).is_err());
}

#[test]
fn balance_carries_the_io_inductor_result() {
    let dto = project_file_from_json(V5_TABLE.into()).unwrap();
    let file = crate::sim::to_file(&dto).unwrap();
    let expected = jouleon_io::evaluate_file(&file).unwrap();
    let e = expected.inductor.unwrap();
    let run = project_run(dto).unwrap();
    let i = run.balance.inductor.unwrap();
    assert_eq!(
        (i.core_w, i.winding_w, i.t_winding, i.t_ref),
        (e.p_core, e.p_winding, e.t_winding, e.t_ref)
    );
    assert_eq!(i.total_w, e.total());
    assert_eq!(run.balance.total_w, expected.total_loss);
    // A buck without inductor has none.
    let plain = project_run(project_file_new(Topology::Buck)).unwrap();
    assert!(plain.balance.inductor.is_none());
}

#[test]
fn inductor_new_and_materials() {
    let mats = list_magnetic_materials();
    assert!(mats.iter().any(|m| m.id == "example-ferrite"));
    let ind = inductor_new();
    assert_eq!(ind.core.material.as_deref(), Some("example-ferrite"));
    assert_eq!(ind.winding.ac_factor.kind, AcFactorKind::None);
    // The default inductor evaluates in the default buck project.
    let mut f = project_file_new(Topology::Buck);
    f.project.study.buck.as_mut().unwrap().inductor = Some(ind);
    let r = project_run(f).unwrap();
    assert!(r.balance.inductor.is_some());
}

#[test]
fn controlled_run_equals_io_and_returns_the_same_runs_waveforms() {
    let dto = project_file_from_json(V5_SHOOTING.into()).unwrap();
    let file = crate::sim::to_file(&dto).unwrap();
    let expected = jouleon_io::evaluate_file_with_waveforms(&file).unwrap();
    let control = RunControl::new();
    let out = project_run_controlled(dto, &control).unwrap();
    assert!(!control.is_cancelled());
    assert_eq!(out.run.balance.total_w, expected.result.total_loss);
    assert_eq!(
        out.run.balance.inductor.as_ref().unwrap().total_w,
        expected.result.inductor.unwrap().total()
    );
    let w = out.waveforms.unwrap();
    let p = expected.periodic.unwrap();
    assert_eq!(w.period(), p.solution.period);
    assert_eq!(w.sample_count() as usize, p.solution.waveforms.times.len());
    // Analytic: no waveforms.
    let a = project_run_controlled(project_file_new(Topology::Buck), &RunControl::new()).unwrap();
    assert!(a.waveforms.is_none());
}

/// The wall-clock time of a run is measured on the Rust side and reported with the result in
/// every mode (analytic, controlled shooting run). Only bounds are checked: the value depends
/// on the machine. The shooting run integrates many periods, so its time is above zero.
#[test]
fn runs_report_their_compute_time() {
    let analytic = project_run(project_file_new(Topology::Buck)).unwrap();
    let t = analytic.compute_time_s.unwrap();
    assert!(t.is_finite() && t >= 0.0);
    let dto = project_file_from_json(V5_SHOOTING.into()).unwrap();
    let out = project_run_controlled(dto, &RunControl::new()).unwrap();
    let t = out.run.compute_time_s.unwrap();
    assert!(t.is_finite() && t > 0.0);
}

fn wire() -> EddyTemplateDto {
    EddyTemplateDto {
        kind: EddyTemplateKind::RoundWire,
        radius: Some(5e-4),
        r_return: Some(5e-3),
        r_inner: None,
        r_outer: None,
        distance: None,
        layers: None,
        thickness: None,
        gap: None,
        width: None,
        sigma: 5.8e7,
        mu_r: 1.0,
        fineness: 0.5,
    }
}

#[test]
fn eddy_field_map_is_the_fem2d_map() {
    use jouleon_fem2d::FieldQuantity;
    let m = field2d_eddy_field_map(
        wire(),
        1e5,
        FieldQuantityDto::CurrentDensity,
        1.0,
        1,
        10_000,
    )
    .unwrap();
    let model = jouleon_fem2d::templates::round_wire(5e-4, 5e-3, 5.8e7, 1.0, 0.5).unwrap();
    let full = model
        .field_map(1e5, 1, FieldQuantity::CurrentDensity, 1.0, None)
        .unwrap();
    let dec = full.decimate(10_000).unwrap();
    assert_eq!(m.values, dec.values);
    assert_eq!(m.triangles.len(), 3 * dec.triangles.len());
    assert_eq!(m.xs.len(), dec.nodes.len());
    assert_eq!((m.min, m.max), (dec.min, dec.max));
    assert_eq!(m.unit, "A/m^2");
    assert_eq!(m.triangles_solved as usize, full.triangles.len());
    assert!(m.values.len() <= 10_000);
    assert!(!m.outlines.is_empty() && m.outlines.len().is_multiple_of(4));
    // Bad inputs.
    let mut bad = wire();
    bad.radius = None;
    assert!(
        field2d_eddy_field_map(bad, 1e5, FieldQuantityDto::CurrentDensity, 1.0, 0, 100).is_err()
    );
    let mut bad = wire();
    bad.layers = Some(3);
    assert!(field2d_rac_sweep(bad, vec![1e5], 0).is_err());
    assert!(
        field2d_eddy_field_map(wire(), 1e5, FieldQuantityDto::CurrentDensity, 1.0, 0, 0).is_err()
    );
}

#[test]
fn rac_sweep_is_the_fem2d_sweep_with_dc_first() {
    let foil = EddyTemplateDto {
        kind: EddyTemplateKind::FoilWinding,
        radius: None,
        r_return: None,
        layers: Some(3),
        thickness: Some(1e-4),
        gap: Some(2e-5),
        width: Some(1e-2),
        sigma: 5.8e7,
        ..wire()
    };
    let s = field2d_rac_sweep(foil, vec![1e4, 1e5, 1e6], 0).unwrap();
    let model =
        jouleon_fem2d::templates::foil_winding(3, 1e-4, 2e-5, 1e-2, 5.8e7, 1.0, 0.5).unwrap();
    let pts = jouleon_fem2d::templates::rac_sweep(&model, &[0.0, 1e4, 1e5, 1e6], 0).unwrap();
    assert_eq!(s.r_dc_ohm_per_m, pts[0].r_ac_ohm_per_m);
    assert_eq!(s.points.len(), 3);
    for (a, b) in s.points.iter().zip(&pts[1..]) {
        assert_eq!(
            (a.f_hz, a.f_r, a.r_ac_ohm_per_m),
            (b.f_hz, b.f_r, b.r_ac_ohm_per_m)
        );
        assert_eq!(a.delta_skin_m, Some(b.delta_skin_m));
    }
    assert!(field2d_rac_sweep(wire(), vec![], 0).is_err());
    assert!(field2d_rac_sweep(wire(), vec![0.0], 0).is_err());
}

#[test]
fn electrostatic_templates() {
    let coax = ElectrostaticTemplateDto {
        kind: ElectrostaticTemplateKind::Coax,
        r_inner: Some(1e-3),
        r_outer: Some(3.5e-3),
        width: None,
        height: None,
        eps_r: 2.1,
        fineness: 0.5,
    };
    let r = field2d_electrostatic(coax, FieldQuantityDto::ElectricField, 1.0, 0, 20_000).unwrap();
    let m = jouleon_fem2d::templates::coax_capacitance(1e-3, 3.5e-3, 2.1, 0.5).unwrap();
    assert_eq!(r.c_f_per_m, m.solve_refined(0).unwrap().c[0][0]);
    assert_eq!(r.field_map.unwrap().unit, "V/m");
    let ms = ElectrostaticTemplateDto {
        kind: ElectrostaticTemplateKind::Microstrip,
        r_inner: None,
        r_outer: None,
        width: Some(3e-3),
        height: Some(1.6e-3),
        eps_r: 4.4,
        fineness: 0.5,
    };
    let r = field2d_electrostatic(ms, FieldQuantityDto::ElectricField, 1.0, 0, 20_000).unwrap();
    let e = jouleon_fem2d::templates::microstrip(3e-3, 1.6e-3, 0.0, 4.4, 0.5)
        .unwrap()
        .solve_refined(0)
        .unwrap();
    assert_eq!((r.c_f_per_m, r.z0_ohm), (e.c_f_per_m, Some(e.z0_ohm)));
    // Since BETA-AI-01 the microstrip has a field map too (half model).
    assert_eq!(
        r.field_map.unwrap().quantity,
        FieldQuantityDto::ElectricField
    );
}

#[test]
fn outlines_are_region_borders_and_boundary_edges() {
    use jouleon_fem2d::{FieldMap, FieldQuantity, Point2, RegionId};
    // Unit square split along its diagonal into two triangles of different regions: the
    // four sides (boundary) and the diagonal (region border) are outlines.
    let two = |r1| FieldMap {
        nodes: vec![
            Point2::new(0.0, 0.0),
            Point2::new(1.0, 0.0),
            Point2::new(1.0, 1.0),
            Point2::new(0.0, 1.0),
        ],
        triangles: vec![[0, 1, 2], [0, 2, 3]],
        values: vec![1.0, 2.0],
        quantity: FieldQuantity::Potential,
        unit: "V".into(),
        min: 1.0,
        max: 2.0,
        region_of_triangle: vec![RegionId(0), RegionId(r1)],
        refinement_levels: 0,
    };
    let o = crate::field::outlines(&two(1));
    assert_eq!(o.len(), 5 * 4);
    // Same region: the shared diagonal is not an outline.
    let o = crate::field::outlines(&two(0));
    assert_eq!(o.len(), 4 * 4);
    assert!(!o.chunks(4).any(|s| s == [0.0, 0.0, 1.0, 1.0]));
}

#[test]
fn cancel_stops_a_running_switching_simulation() {
    // Brute force from start-up: many periods, so the run is still going when cancelled.
    let mut dto = project_file_from_json(V5_SHOOTING.into()).unwrap();
    dto.simulation.mode = SimulationModeDto::Switching;
    use std::sync::atomic::{AtomicBool, Ordering};
    use std::sync::Arc;
    let control = Arc::new(RunControl::new());
    let done = Arc::new(AtomicBool::new(false));
    let (c2, d2) = (control.clone(), done.clone());
    let canceller = std::thread::spawn(move || {
        // Cancel once the run has made progress (or give up if it already ended).
        while c2.progress().steps < 100 && !d2.load(Ordering::Relaxed) {
            std::thread::yield_now();
        }
        c2.cancel();
    });
    let r = project_run_controlled(dto, &control);
    done.store(true, Ordering::Relaxed);
    canceller.join().unwrap();
    let e = r.err().expect("cancelled run must fail");
    assert!(e.contains("cancelled"), "{e}");
    assert!(control.is_cancelled());
    let p = control.progress();
    assert!(p.steps >= 100 && p.t_simulated > 0.0);
}

#[test]
fn run_state_answers_stop_only_after_cancel() {
    use jouleon_core::circuit::Control;
    let c = RunControl::new();
    assert_eq!(c.progress().steps, 0);
    // A Progress value from a real (tiny) run, so that its fields are the core's.
    let dto = project_file_from_json(V5_SHOOTING.into()).unwrap();
    let file = crate::sim::to_file(&dto).unwrap();
    let mut seen = None;
    jouleon_io::evaluate_file_with_waveforms_observed(&file, &mut |p| {
        seen = Some(p);
        Control::Stop
    })
    .unwrap_err();
    let p = seen.unwrap();
    assert_eq!(c.state.observe(p), Control::Continue);
    c.cancel();
    assert_eq!(c.state.observe(p), Control::Stop);
    assert_eq!(c.progress().steps, 2);
    assert_eq!(c.progress().t_simulated, p.t_simulated);
}
