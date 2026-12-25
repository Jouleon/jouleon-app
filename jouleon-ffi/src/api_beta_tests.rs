//! Tests of the BETA-AI-01 additions to [`crate::api`]: ripple from L, fit range and warnings
//! (format v6), datasheet sources, and the controlled field solves. Expected values come from
//! direct calls of `jouleon-io` / `jouleon-fem2d` / `jouleon-library` (the ffi only maps).

use std::sync::atomic::{AtomicBool, Ordering};
use std::sync::Arc;

use crate::api::*;

const V6_L_FIT: &str =
    include_str!("../tests/shared/jouleon-io/data/v6_buck_inductance_fit_range.jouleon");

#[test]
fn v6_file_round_trips_with_l_fit_range_and_warnings() {
    let dto = project_file_from_json(V6_L_FIT.into()).unwrap();
    let b = dto.project.study.buck.as_ref().unwrap();
    assert_eq!(b.l, Some(15e-6));
    // Display ripple: the core's ripple of that L.
    let core =
        jouleon_core::topology::BuckOperatingPoint::from_inductance(48.0, 12.0, 20.0, 15e-6, 200e3)
            .unwrap();
    assert_eq!(b.i_ripple, core.i_ripple);
    let fit = dto
        .project
        .study
        .inductor
        .as_ref()
        .unwrap()
        .core
        .fit_range
        .as_ref()
        .unwrap();
    assert_eq!((fit.b_peak_min, fit.t_max), (Some(0.05), None));
    let json = project_file_to_json(dto.clone()).unwrap();
    assert_eq!(project_file_from_json(json).unwrap(), dto);

    let expected =
        jouleon_io::evaluate_file(&jouleon_io::ProjectFile::from_json(V6_L_FIT).unwrap()).unwrap();
    let run = project_run(dto).unwrap();
    let want: Vec<String> = expected
        .warnings
        .iter()
        .map(jouleon_io::loss_warning_message)
        .collect();
    // The fit-range warning (B̂ = 0.045 T < b_peak_min = 0.05 T) and the DC-bias warning
    // (V1-CORE-01): B_dc = L·I_out/(N·A_e) = 15e-6·20/(10·5e-5) = 0.6 T is above
    // ΔB/2 = L·ΔI/(2·N·A_e) = 15e-6·3/1e-3 = 0.045 T.
    assert_eq!(want.len(), 2, "{want:?}");
    assert!(
        want[0].contains("fit range") && want[1].contains("DC bias"),
        "{want:?}"
    );
    assert_eq!(run.balance.warnings, want);
    assert_eq!(run.balance.inductor.as_ref().unwrap().warnings, want);
    assert_eq!(run.balance.total_w, expected.total_loss);
}

#[test]
fn library_material_takes_no_fit_range_and_sweep_replaces_l() {
    let mut dto = project_file_from_json(V6_L_FIT.into()).unwrap();
    let core = &mut dto.project.study.inductor.as_mut().unwrap().core;
    core.kind = CoreMaterialKind::Library;
    (core.k, core.alpha, core.beta) = (None, None, None);
    core.material = Some("example-ferrite".into());
    assert!(project_file_validate(dto.clone()).is_err());
    // Sweeping the ripple replaces the inductance.
    let p = project_new(Topology::Buck);
    let mut q = p.clone();
    q.study.buck.as_mut().unwrap().l = Some(15e-6);
    let pts = project_sweep(q, SweepParam::RippleCurrent, 2.0, 3.0, 2, None).unwrap();
    let r = project_sweep(p, SweepParam::RippleCurrent, 2.0, 3.0, 2, None).unwrap();
    assert_eq!(pts, r);
}

#[test]
fn components_carry_the_datasheet_source() {
    let all = list_components();
    let mosfets = jouleon_library::builtin();
    for (c, s) in all.iter().zip(&mosfets) {
        assert_eq!(c.id, s.id);
        assert_eq!(c.is_example, s.source.is_example());
        assert_eq!(
            c.datasheet.as_ref().map(|d| d.revision.clone()),
            s.source.datasheet().map(|d| d.revision.clone())
        );
    }
    // Example parts have no datasheet.
    assert!(all
        .iter()
        .filter(|c| c.id.starts_with("example-"))
        .all(|c| c.is_example && c.datasheet.is_none()));
}

fn wire() -> EddyTemplateDto {
    EddyTemplateDto {
        kind: EddyTemplateKind::RoundWire,
        radius: Some(1e-3),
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
fn controlled_eddy_map_has_flux_lines_and_progress() {
    let control = FieldControl::new();
    let r = field2d_eddy_field_map_controlled(
        wire(),
        1e5,
        FieldQuantityDto::CurrentDensity,
        1.0,
        0,
        200,
        4,
        &control,
    )
    .unwrap();
    let model = crate::field::eddy_model(&wire()).unwrap();
    let want = model
        .field_map_observed(
            1e5,
            0,
            jouleon_fem2d::FieldQuantity::CurrentDensity,
            1.0,
            None,
            &mut |_| jouleon_fem2d::Control::Continue,
        )
        .unwrap()
        .decimated(Some(200))
        .unwrap();
    assert_eq!(r.map.values, want.map.values);
    assert_eq!(r.nodal.values, want.nodal.values);
    assert_eq!(r.nodal.values.len(), r.map.xs.len());
    assert_eq!(r.nodal.quantity, FieldQuantityDto::VectorPotential);
    let lines = want.nodal.iso_lines(&want.nodal.iso_levels(4)).unwrap();
    assert_eq!(r.iso_lines.len(), 4);
    assert_eq!(r.iso_lines[2].level, lines[2].level);
    assert_eq!(r.iso_lines[2].segments.len(), 4 * lines[2].segments.len());
    assert_eq!(control.progress().fraction, 1.0);
    // A cap below the decimation minimum is an error naming max_triangles.
    let e = field2d_eddy_field_map_controlled(
        wire(),
        1e5,
        FieldQuantityDto::CurrentDensity,
        1.0,
        0,
        10,
        0,
        &FieldControl::new(),
    )
    .unwrap_err();
    assert!(e.contains("max_triangles"), "{e}");
}

#[test]
fn controlled_sweep_cancels() {
    let control = Arc::new(FieldControl::new());
    control.cancel();
    let e = field2d_rac_sweep_controlled(wire(), vec![1e5, 2e5], 0, &control).unwrap_err();
    assert_eq!(e, "cancelled by the caller");
    assert!(control.is_cancelled());
    // Cancel while running, from another thread.
    let control = Arc::new(FieldControl::new());
    let done = Arc::new(AtomicBool::new(false));
    let (c, d) = (control.clone(), done.clone());
    let canceller = std::thread::spawn(move || {
        while c.progress().fraction <= 0.0 && !d.load(Ordering::Relaxed) {
            std::thread::yield_now();
        }
        c.cancel();
    });
    let freqs: Vec<f64> = (1..=40).map(|k| 1e4 * f64::from(k)).collect();
    let r = field2d_rac_sweep_controlled(wire(), freqs, 1, &control);
    done.store(true, Ordering::Relaxed);
    canceller.join().unwrap();
    if let Err(e) = r {
        assert_eq!(e, "cancelled by the caller");
    }
    // Uncancelled: the same points as the plain sweep.
    let a = field2d_rac_sweep_controlled(wire(), vec![1e5], 0, &FieldControl::new()).unwrap();
    assert_eq!(a, field2d_rac_sweep(wire(), vec![1e5], 0).unwrap());
}

#[test]
fn microstrip_has_a_field_map_and_equipotentials() {
    let t = ElectrostaticTemplateDto {
        kind: ElectrostaticTemplateKind::Microstrip,
        r_inner: None,
        r_outer: None,
        width: Some(1.9e-3),
        height: Some(1e-3),
        eps_r: 4.4,
        fineness: 0.5,
    };
    let r = field2d_electrostatic_controlled(
        t.clone(),
        FieldQuantityDto::Potential,
        5.0,
        0,
        500,
        3,
        &FieldControl::new(),
    )
    .unwrap();
    let m = jouleon_fem2d::templates::microstrip(1.9e-3, 1e-3, 0.0, 4.4, 0.5).unwrap();
    assert_eq!(r.c_f_per_m, m.solve_refined(0).unwrap().c_f_per_m);
    assert_eq!(r.maps.nodal.max, 5.0);
    assert_eq!(r.maps.iso_lines.len(), 3);
    assert!(r.maps.map.triangles.len() / 3 <= 500);
    let plain = field2d_electrostatic(t, FieldQuantityDto::Potential, 5.0, 0, 500).unwrap();
    assert_eq!(plain.field_map.unwrap().values, r.maps.map.values);
}
