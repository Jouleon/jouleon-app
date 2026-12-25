//! Tests of the V20-APP-02 additions: project format 8 (load profile, optimizer settings,
//! inductor design) through the DTOs, mode 4, the optimizer, the grid sweep, the magnetics
//! designer and the project diff. Expected values come from direct calls of `jouleon-io` /
//! `jouleon-library` (the ffi only maps).

use crate::api::*;
use crate::magnetics::*;
use crate::mission::*;
use crate::optimizer::*;
use crate::params::*;

const DRIVE_CYCLE: &str =
    include_str!("../tests/shared/examples/projects/buck-drive-cycle.jouleon");
const OPTIMIZER: &str = include_str!("../tests/shared/examples/projects/buck-optimizer.jouleon");
const INDUCTOR_DESIGN: &str =
    include_str!("../tests/shared/examples/projects/buck-inductor-design.jouleon");
const GOLDEN_V8: &str = include_str!("../tests/shared/jouleon-io/golden/v8.jouleon");

fn canonical(json: &str) -> String {
    jouleon_io::ProjectDocument::from_json(json)
        .unwrap()
        .to_json()
        .unwrap()
}

#[test]
fn v8_files_round_trip_byte_identical() {
    for text in [DRIVE_CYCLE, OPTIMIZER, INDUCTOR_DESIGN, GOLDEN_V8] {
        let dto = project_file_from_json(text.into()).unwrap();
        let json = project_file_to_json(dto.clone()).unwrap();
        assert_eq!(json, canonical(text));
        assert_eq!(project_file_from_json(json).unwrap(), dto);
    }
    let d = project_file_from_json(DRIVE_CYCLE.into()).unwrap();
    assert!(d.project.load_profile.is_some());
    let o = project_file_from_json(OPTIMIZER.into()).unwrap();
    assert!(o.project.optimizer.is_some());
    let i = project_file_from_json(INDUCTOR_DESIGN.into()).unwrap();
    let design = i.project.study.inductor.unwrap().design.unwrap();
    assert_eq!(design.core, "example-ee-core");
    assert_eq!(design.conductor.kind, ConductorKind::Round);
    assert_eq!(design.gap, 0.00133);
}

#[test]
fn every_conductor_kind_round_trips() {
    let mut f = project_file_from_json(INDUCTOR_DESIGN.into()).unwrap();
    let conductors = [
        ConductorDto {
            kind: ConductorKind::Foil,
            d: None,
            d_outer: None,
            thickness: Some(1e-4),
            width: Some(0.015),
            insulation: Some(5e-5),
            strands: None,
            d_strand: None,
        },
        ConductorDto {
            kind: ConductorKind::Litz,
            d: None,
            d_outer: Some(2e-3),
            thickness: None,
            width: None,
            insulation: None,
            strands: Some(100),
            d_strand: Some(1e-4),
        },
    ];
    for c in conductors {
        let ind = f.project.study.inductor.as_mut().unwrap();
        let d = ind.design.as_mut().unwrap();
        d.conductor = c.clone();
        d.mu_r = Some(2000.0);
        d.b_sat = Some(vec![BsatPointDto {
            t: 25.0,
            b_sat: 0.4,
        }]);
        let json = project_file_to_json(f.clone()).unwrap();
        assert_eq!(project_file_from_json(json).unwrap(), f);
    }
    // A conductor DTO without the fields of its kind is an error, not a silent default.
    f.project
        .study
        .inductor
        .as_mut()
        .unwrap()
        .design
        .as_mut()
        .unwrap()
        .conductor
        .d_outer = None;
    assert!(project_file_to_json(f).is_err());
}

#[test]
fn load_profile_csv_matches_io() {
    let dto = project_file_from_json(DRIVE_CYCLE.into()).unwrap();
    let profile = dto.project.load_profile.unwrap();
    let csv = load_profile_to_csv(profile.clone());
    let doc = jouleon_io::ProjectDocument::from_json(DRIVE_CYCLE).unwrap();
    assert_eq!(
        csv,
        jouleon_io::load_profile_csv(doc.project.load_profile.as_ref().unwrap())
    );
    let back = load_profile_from_csv(csv).unwrap();
    assert_eq!(back.channels, profile.channels);
    assert_eq!(back.time, profile.time);
    assert_eq!(back.values, profile.values);
    let err = load_profile_from_csv("time [s];load_current [mA]\n0;1\n".into()).unwrap_err();
    assert!(err.contains("line"), "{err}");
}

#[test]
fn mission_run_equals_io_evaluate_mission() {
    let dto = project_file_from_json(DRIVE_CYCLE.into()).unwrap();
    let control = FieldControl::new();
    let out = mission_run_controlled(dto, &control, 400).unwrap();
    let doc = jouleon_io::ProjectDocument::from_json(DRIVE_CYCLE).unwrap();
    let e = jouleon_io::evaluate_mission(&doc).unwrap();
    assert_eq!(out.devices.len(), e.devices.len());
    for (k, d) in out.devices.iter().enumerate() {
        assert_eq!(d.id, e.devices[k]);
        assert_eq!(d.t_j_max, e.result.t_j_max[k]);
        assert_eq!(d.energy, e.result.energy[k]);
        assert_eq!(d.cycle_count as usize, e.result.cycles[k].len());
        assert!(d.t_j.x.len() <= 2 * 400 + 2);
        // Decimation keeps the extreme: the highest drawn T_j is the highest recorded sample
        // (the mission maximum is tracked over every step, recorded or not).
        let recorded = e.result.t_j[k].iter().copied().fold(f64::MIN, f64::max);
        assert_eq!(d.t_j.y_max, recorded);
        assert!(recorded <= e.result.t_j_max[k]);
        assert!(d.cycles.windows(2).all(|w| w[0].range >= w[1].range));
    }
    assert_eq!(out.steps as usize, e.result.steps);
    assert_eq!(out.duration, *e.result.time.last().unwrap());
    let p = control.progress();
    assert_eq!(p.fraction, 1.0);
}

#[test]
fn mission_run_cancels() {
    let dto = project_file_from_json(DRIVE_CYCLE.into()).unwrap();
    let control = FieldControl::new();
    control.cancel();
    let err = mission_run_controlled(dto, &control, 100).unwrap_err();
    assert!(err.contains("cancel"), "{err}");
}

#[test]
fn mission_without_profile_is_an_error() {
    let dto = project_file_new(Topology::Buck);
    assert!(mission_run_controlled(dto, &FieldControl::new(), 100).is_err());
}

#[test]
fn optimizer_run_equals_io_optimize_and_best_diff_lists_f_sw() {
    let dto = project_file_from_json(OPTIMIZER.into()).unwrap();
    let settings = dto.project.optimizer.clone().unwrap();
    let control = FieldControl::new();
    let out = optimizer_run_controlled(dto.clone(), settings, &control).unwrap();
    let doc = jouleon_io::ProjectDocument::from_json(OPTIMIZER).unwrap();
    let r = jouleon_io::optimize(&doc, doc.project.optimizer.as_ref().unwrap()).unwrap();
    assert_eq!(out.x, r.result.x);
    assert_eq!(out.evaluations as usize, r.result.evaluations);
    assert_eq!(out.history.len(), r.result.history.len());
    let diff = project_file_diff(dto, out.best).unwrap();
    assert_eq!(diff.len(), 1, "{diff:?}");
    assert_eq!(diff[0].path, "study.operating_point.f_sw");
    assert_eq!(diff[0].new_number, Some(r.result.x[0]));
}

#[test]
fn grid_sweep_equals_io_sweep() {
    let mut dto = project_file_from_json(OPTIMIZER.into()).unwrap();
    let mut settings = dto.project.optimizer.clone().unwrap();
    settings.parameters.push(OptimizerParameterDto {
        parameter: ProjectParameterDto::LoadCurrent,
        lower: 10.0,
        upper: 20.0,
        initial: None,
    });
    dto.project.optimizer = Some(settings.clone());
    let out = optimizer_sweep_controlled(
        dto.clone(),
        settings.clone(),
        4,
        SpacingDto::Linear,
        &FieldControl::new(),
    )
    .unwrap();
    let doc = crate::sim::to_document(&dto).unwrap();
    let io = settings_to_io(&settings);
    let r = jouleon_io::sweep(&doc, &io, 4, jouleon_core::optimize::Spacing::Linear).unwrap();
    assert_eq!(out.axis_values, r.axis_values);
    assert_eq!(out.points.len(), 16);
    for (a, b) in out.points.iter().zip(&r.points) {
        assert_eq!(a.x, b.x);
        assert_eq!(a.objective, b.evaluation.as_ref().map(|e| e.objectives[0]));
    }
    let cancelled = FieldControl::new();
    cancelled.cancel();
    assert!(optimizer_sweep_controlled(dto, settings, 4, SpacingDto::Linear, &cancelled).is_err());
}

#[test]
fn parameters_report_availability() {
    let dto = project_file_from_json(DRIVE_CYCLE.into()).unwrap();
    let ps = project_parameters(dto);
    assert_eq!(ps.len(), jouleon_io::ProjectParameter::ALL.len());
    let get = |p| ps.iter().find(|i| i.parameter == p).unwrap();
    assert!(get(ProjectParameterDto::LoadCurrent).available);
    assert!(get(ProjectParameterDto::SinkResistance).available);
    assert!(!get(ProjectParameterDto::ModulationIndex).available);
    assert!(!get(ProjectParameterDto::AirGap).available);
    assert_eq!(get(ProjectParameterDto::SwitchingFrequency).unit, "Hz");
    assert!(get(ProjectParameterDto::Turns).is_integer);
}

#[test]
fn magnetics_designer_equals_io() {
    let dto = project_file_from_json(INDUCTOR_DESIGN.into()).unwrap();
    let doc = jouleon_io::ProjectDocument::from_json(INDUCTOR_DESIGN).unwrap();
    let r = magnetics_evaluate(dto.clone()).unwrap();
    let e = jouleon_io::evaluate_magnetics_design(&doc).unwrap();
    assert_eq!(r.l, e.reluctance.l);
    assert_eq!(r.b_peak, e.b_peak);
    assert_eq!(r.saturation_margin, e.saturation_margin);
    assert_eq!(r.p_total, e.p_total);
    assert_eq!(r.delta_t, e.delta_t);
    assert_eq!(r.fill_outer, e.layout.fill_outer);
    let texts: Vec<String> = e
        .warnings
        .iter()
        .map(jouleon_io::design_warning_message)
        .collect();
    assert_eq!(r.warnings, texts);
    assert!(!r.warnings.is_empty(), "the example flags its DC bias");

    let target = DesignTargetDto {
        l_target: 1.0e-5,
        k_sat: 0.8,
        fill_limit: 0.5,
        n_max: 30,
        gapped: true,
        t_ambient: 40.0,
        t_max: None,
    };
    // A temperature limit below every candidate's temperature leaves none.
    let cold = magnetics_propose(
        dto.clone(),
        DesignTargetDto {
            t_max: Some(40.0),
            ..target
        },
    )
    .unwrap();
    assert!(cold.candidates.is_empty() && cold.smallest_turns.is_none());
    let p = magnetics_propose(dto.clone(), target).unwrap();
    let q = jouleon_io::propose_magnetics_design(
        &doc,
        &jouleon_core::losses::DesignTarget {
            l_target: 1.0e-5,
            k_sat: 0.8,
            fill_limit: 0.5,
            n_max: 30,
            gapped: true,
            t_ambient: 40.0,
        },
    )
    .unwrap();
    assert_eq!(p.smallest_turns, q.smallest_turns);
    assert_eq!(p.candidates.len(), q.candidates.len());
    assert!(!p.candidates.is_empty());
    let c = &p.candidates[0];
    assert_eq!(c.turns, q.candidates[0].turns);
    assert_eq!(c.gap, q.candidates[0].l_g);

    let applied = magnetics_apply_candidate(dto.clone(), c.turns, c.gap).unwrap();
    let ind = applied.project.study.inductor.clone().unwrap();
    assert_eq!(ind.turns, c.turns);
    assert_eq!(ind.design.unwrap().gap, c.gap);
    let diff = project_file_diff(dto, applied).unwrap();
    assert!(diff
        .iter()
        .all(|d| d.path == "study.inductor.turns" || d.path == "study.inductor.design.gap"));
}

/// Expected values by hand from the example's design (example-ee-core: A_e = 83 mm²,
/// V_e = 6142 mm³, MLT = 56 mm, h_w = 20 mm; 10 turns of 2.1 mm wire, 2.2 mm insulated):
/// R_dc,20 = ρ20·N·MLT/(π·d²/4) = 2.788 mΩ; 2 layers of 5 turns; Dowell 1966 (sec. 5):
/// h = (√π/2)·d, η = 5·h/h_w.
#[test]
fn design_goes_into_the_loss_balance() {
    let mut dto = project_file_from_json(INDUCTOR_DESIGN.into()).unwrap();
    let original = dto.project.study.inductor.clone().unwrap();
    {
        // An inductor whose loss balance knows nothing of the design.
        let ind = dto.project.study.inductor.as_mut().unwrap();
        ind.v_e = 1e-6;
        ind.a_e = 1e-5;
        ind.winding.r_dc_20 = 0.1;
        ind.winding.ac_factor.kind = AcFactorKind::None;
        ind.winding.ac_factor.dowell = None;
        ind.thermal.r_th = 1.0;
    }
    let next = magnetics_apply_to_loss_balance(dto.clone()).unwrap();
    let ind = next.project.study.inductor.clone().unwrap();
    let close = |a: f64, b: f64| assert!((a / b - 1.0).abs() < 1e-12, "{a} vs {b}");
    let d: f64 = 2.1e-3;
    let pi = std::f64::consts::PI;
    close(ind.a_e, 83e-6);
    close(ind.v_e, 6142e-9);
    close(
        ind.winding.r_dc_20,
        1.0 / 58e6 * 10.0 * 0.056 / (pi / 4.0 * d * d),
    );
    let dowell = ind.winding.ac_factor.dowell.clone().unwrap();
    assert_eq!(ind.winding.ac_factor.kind, AcFactorKind::Dowell);
    assert_eq!(dowell.layers, 2);
    close(dowell.thickness, pi.sqrt() / 2.0 * d);
    close(dowell.porosity, 5.0 * pi.sqrt() / 2.0 * d / 0.02);
    // The example stores the resistance of its design point by hand, 16.67 K/W.
    assert!((ind.thermal.r_th / 16.67 - 1.0).abs() < 1e-3);
    // The rest stays: turns, material, α_T, the design inputs, the operating point.
    assert_eq!(ind.turns, original.turns);
    assert_eq!(ind.core, original.core);
    assert_eq!(ind.winding.alpha_t, original.winding.alpha_t);
    assert_eq!(ind.design, original.design);
    assert_eq!(next.project.study.buck, dto.project.study.buck);

    // The loss balance now agrees with the designer (within the harmonic counts and the
    // inductance that sets the flux swing), and a second transfer changes nothing.
    let r = magnetics_evaluate(next.clone()).unwrap();
    assert_eq!(ind.l, Some(r.l_secant));
    let loss = project_evaluate(next.project.clone(), None, None)
        .unwrap()
        .inductor
        .unwrap();
    assert!((loss.total_w / r.p_total - 1.0).abs() < 0.01);
    assert!((loss.t_winding - r.t).abs() < 0.5);
    let again = magnetics_apply_to_loss_balance(next.clone()).unwrap();
    assert!(project_file_diff(next, again).unwrap().is_empty());
}

/// Boost with one layer of litz, 7 strands of 0.5 mm: R_dc,20 = ρ20·N·MLT/(7·π·d²/4); the
/// layer count of the stored Dowell model is √7 = 2.65 rounded to 3 (Bartoli et al. 1996).
#[test]
fn litz_design_of_a_boost_goes_into_the_loss_balance() {
    let mut dto = project_file_new(Topology::Boost);
    let mut ind = project_file_from_json(INDUCTOR_DESIGN.into())
        .unwrap()
        .project
        .study
        .inductor
        .unwrap();
    let design = ind.design.as_mut().unwrap();
    design.layers = Some(1);
    design.conductor = ConductorDto {
        kind: ConductorKind::Litz,
        d: None,
        d_outer: Some(1.8e-3),
        thickness: None,
        width: None,
        insulation: None,
        strands: Some(7),
        d_strand: Some(0.5e-3),
    };
    ind.winding.r_dc_20 = 0.0;
    dto.project.study.inductor = Some(ind);
    let next = magnetics_apply_to_loss_balance(dto).unwrap();
    let w = next.project.study.inductor.unwrap().winding;
    let a_cu = 7.0 * std::f64::consts::PI / 4.0 * 0.5e-3f64.powi(2);
    assert!((w.r_dc_20 / (1.0 / 58e6 * 10.0 * 0.056 / a_cu) - 1.0).abs() < 1e-12);
    assert_eq!(w.ac_factor.dowell.unwrap().layers, 3);
}

#[test]
fn transfer_keeps_measured_factors_and_the_heat_sink() {
    let mut dto = project_file_from_json(INDUCTOR_DESIGN.into()).unwrap();
    {
        let ind = dto.project.study.inductor.as_mut().unwrap();
        ind.winding.ac_factor = AcFactorDto {
            kind: AcFactorKind::Table,
            frequencies: vec![1e5, 1e6],
            factors: vec![2.0, 5.0],
            dowell: None,
            fem2d: None,
        };
        ind.thermal.reference = ThermalReferenceDto::Heatsink;
        ind.thermal.r_th = 3.0;
    }
    let old = dto.project.study.inductor.clone().unwrap();
    let next = magnetics_apply_to_loss_balance(dto).unwrap();
    let ind = next.project.study.inductor.unwrap();
    assert_eq!(ind.winding.ac_factor, old.winding.ac_factor);
    assert_eq!(ind.thermal, old.thermal);
}

#[test]
fn magnetics_without_design_is_an_error() {
    assert!(magnetics_evaluate(project_file_new(Topology::Buck)).is_err());
    assert!(magnetics_apply_to_loss_balance(project_file_new(Topology::Buck)).is_err());
}

#[test]
fn core_list_matches_library() {
    let cores = list_magnetic_cores();
    let lib = jouleon_library::builtin_magnetic_cores();
    assert_eq!(cores.len(), lib.len());
    for (a, b) in cores.iter().zip(&lib) {
        assert_eq!(a.id, b.id);
        assert_eq!(a.a_e, b.geometry.a_e);
        assert_eq!(a.is_example, b.is_example());
    }
    assert_eq!(inductor_design_new().core, lib[0].id);
}

#[test]
fn diff_of_assistant_json_and_identity() {
    let dto = project_file_from_json(OPTIMIZER.into()).unwrap();
    assert!(project_file_diff(dto.clone(), dto.clone())
        .unwrap()
        .is_empty());
    let json = OPTIMIZER.replace("\"t_ambient\": 40.0", "\"t_ambient\": 55.0");
    let diff = project_file_diff_json(dto.clone(), json).unwrap();
    assert!(diff.iter().any(|d| d.path == "thermal.t_ambient"
        && d.old_number == Some(40.0)
        && d.new_number == Some(55.0)));
    assert!(project_file_diff_json(dto, "{".into()).is_err());
}

/// Heated rod of radius R = 5 mm, λ = 2 W/(m·K), q = 1e6 W/m³ with its surface at 40 °C.
const HEATED_ROD: &str = r#"{
  "version": 1,
  "model_kind": { "kind": "planar", "length_z": 1.0 },
  "materials": [ { "name": "m", "lambda": 2.0, "q": 1e6 } ],
  "shapes": [
    { "name": "rod", "material": "m", "type": "circle", "center": [0.0, 0.0], "radius": 5e-3 }
  ],
  "boundary_conditions": [
    { "name": "skin", "on": { "shape": "rod" }, "condition": { "type": "fixed_temperature", "t": 40.0 } }
  ]
}"#;

#[test]
fn custom_thermal_matches_the_heated_cylinder() {
    // Independent value: T(0) = T_s + q·R²/(4λ) = 40 + 1e6·25e-6/8 = 43.125 °C
    // (Incropera §3.5, cylinder with uniform generation).
    let c = FieldControl::new();
    let r = field2d_custom_solve_controlled(
        HEATED_ROD.into(),
        CustomSolveDto {
            kind: CustomSolveKind::Thermal,
            coil: None,
            f_hz: None,
            current_peak: 0.0,
            quantity: FieldQuantityDto::Temperature,
            bh_currents: Vec::new(),
        },
        3000,
        6,
        &c,
    )
    .unwrap();
    assert_eq!(r.maps.nodal.quantity, FieldQuantityDto::Temperature);
    let t_max = r.maps.nodal.values.iter().copied().fold(f64::MIN, f64::max);
    assert!((t_max - 43.125).abs() < 0.03, "T_max {t_max}");
    assert_eq!(c.progress().fraction, 1.0);
    // Other map quantities are refused for F6.
    assert!(field2d_custom_solve_controlled(
        HEATED_ROD.into(),
        CustomSolveDto {
            kind: CustomSolveKind::Thermal,
            coil: None,
            f_hz: None,
            current_peak: 0.0,
            quantity: FieldQuantityDto::FluxDensity,
            bh_currents: Vec::new(),
        },
        3000,
        6,
        &FieldControl::new(),
    )
    .is_err());
}

/// jouleon/jouleon#398, #399: the inductor of a boost and the ESR of its output capacitor go
/// through the DTOs and into the balance.
#[test]
fn boost_inductor_and_output_capacitor() {
    let text = include_str!("../tests/shared/jouleon-io/data/v14_boost.jouleon");
    let mut f = project_file_from_json(text.into()).unwrap();
    assert!(study_has_inductor(Topology::Boost) && !study_has_inductor(Topology::Dab));
    assert!(study_has_output_capacitor(Topology::Flyback));
    assert!(!study_has_output_capacitor(Topology::B6));
    // L = V_in·D/(ΔI·f) = 400·(9/17)/(5·1e5) = 423.529 µH.
    let l = study_inductance(f.project.clone()).unwrap();
    assert!((l - 400.0 * (9.0 / 17.0) / 5e5).abs() < 1e-9, "{l}");
    let plain = project_run(f.clone()).unwrap().balance;
    let c = plain.capacitor.unwrap();
    // I_out = 11.76 A, I_L = 24.99 A: √((8/17)·(24.99² + 5²/12) − 11.76²) = 12.5126 A; no ESR,
    // no loss.
    assert!((c.i_rms - 12.5126).abs() < 1e-3 && c.esr_w == 0.0, "{c:?}");

    f.project.study.inductor = Some(inductor_new());
    f.simulation.esr = Some(5e-3);
    let json = project_file_to_json(f.clone()).unwrap();
    assert_eq!(project_file_from_json(json.clone()).unwrap(), f);
    let run = project_run(f.clone()).unwrap().balance;
    // The analytic results view and the sweep have the ESR loss, too.
    let (esr, c_out) = (f.simulation.esr, f.simulation.c_out);
    assert_eq!(
        project_evaluate(f.project.clone(), esr, c_out).unwrap(),
        run
    );
    let pts = project_sweep(f.project, SweepParam::LoadCurrent, 11.76, 11.76, 1, esr).unwrap();
    assert_eq!(pts[0].balance.as_ref().unwrap().total_w, run.total_w);
    let want =
        jouleon_io::evaluate_document(&jouleon_io::ProjectDocument::from_json(&json).unwrap())
            .unwrap();
    assert_eq!(run.total_w, want.total_loss);
    assert_eq!(run.capacitor.unwrap().esr_w, want.capacitor.unwrap().p_esr);
    let ind = run.inductor.unwrap().total_w;
    assert_eq!(ind, want.inductor.unwrap().total());
    assert!((run.total_w - plain.total_w - ind - run.capacitor.unwrap().esr_w).abs() < 1e-9);
}
