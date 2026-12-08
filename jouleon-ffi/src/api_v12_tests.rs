//! Tests of the V12-APP-01 additions to [`crate::api`]: thermal (F6) and transient (F5)
//! templates, free-geometry models and the Gmsh import, called with the inputs the app uses.
//!
//! Expected values are closed forms (references at each test) or, where the ffi only maps, a
//! direct call of `jouleon-fem2d` with the same inputs.

use std::f64::consts::PI;

use crate::api::*;

const EPS0: f64 = 8.854_187_812_8e-12;
const MU0: f64 = 1.256_637_062_12e-6;
const SIGMA_CU: f64 = 5.8e7;

fn rel(a: f64, b: f64) -> f64 {
    (a / b - 1.0).abs()
}

fn wire(kind: ThermalTemplateKind) -> ThermalTemplateDto {
    ThermalTemplateDto {
        kind,
        r_wire: None,
        r_insulation: None,
        lambda_wire: None,
        width: None,
        thickness: None,
        insulation_thickness: None,
        plate_width: None,
        plate_thickness: None,
        lambda_bar: None,
        lambda_plate: None,
        t_sink_c: None,
        lambda_insulation: 0.2,
        h: 10.0,
        t_amb_c: 25.0,
        fineness: 0.5,
    }
}

/// Round wire 1 mm in insulation up to 1.5 mm, as the app's defaults.
fn round_wire() -> ThermalTemplateDto {
    ThermalTemplateDto {
        r_wire: Some(1e-3),
        r_insulation: Some(1.5e-3),
        lambda_wire: Some(400.0),
        ..wire(ThermalTemplateKind::InsulatedRoundWire)
    }
}

fn uniform(q: f64) -> ThermalSourceDto {
    ThermalSourceDto {
        kind: ThermalSourceKind::Uniform,
        q_w_per_m3: Some(q),
        current_rms: None,
        f_hz: None,
        sigma: None,
        alpha: None,
    }
}

#[test]
fn thermal_round_wire_matches_the_closed_form() {
    let q = 1e7;
    let c = FieldControl::new();
    let r = field2d_thermal_controlled(round_wire(), uniform(q), 2, 3000, 8, &c).unwrap();
    // Incropera §3.3, §3.5: T(0) = T_amb + Q'/(2π r2 h) + Q'/(2π λ2) ln(r2/r1) + q r1²/(4 λ1).
    let (r1, r2) = (1e-3, 1.5e-3);
    let qp = q * PI * r1 * r1;
    let t0 = 25.0
        + qp / (2.0 * PI * r2 * 10.0)
        + qp / (2.0 * PI * 0.2) * (r2 / r1).ln()
        + q * r1 * r1 / (4.0 * 400.0);
    assert!(
        rel(r.t_max_c - 25.0, t0 - 25.0) < 0.01,
        "T_max {}",
        r.t_max_c
    );
    assert!(r.t_min_c > 25.0 && r.t_min_c < r.t_max_c);
    // Energy balance: all heat leaves through the convective surface.
    assert_eq!(r.boundaries.len(), 1);
    let b = &r.boundaries[0];
    assert_eq!(b.kind, ThermalBoundaryKindDto::Convection);
    assert_eq!((b.t_c, b.h), (25.0, Some(10.0)));
    assert!(rel(b.heat_w_per_m, qp) < 0.01, "heat {}", b.heat_w_per_m);
    assert!(rel(r.source_w_per_m, qp) < 0.01);
    assert!(r.energy_balance_error_w_per_m.abs() < 1e-6 * qp);
    assert_eq!(r.maps.map.quantity, FieldQuantityDto::Temperature);
    assert_eq!(r.maps.nodal.quantity, FieldQuantityDto::Temperature);
    assert_eq!(r.maps.map.unit, "°C");
    assert!(r.maps.map.values.len() <= 3000);
    assert_eq!(r.maps.iso_lines.len(), 8);
    assert!(r.r_ohm_per_m.is_none() && r.iterations.is_none());
    assert_eq!(c.progress().fraction, 1.0);
}

#[test]
fn thermal_from_dc_losses_heats_with_i2_r() {
    let c = FieldControl::new();
    let source = ThermalSourceDto {
        kind: ThermalSourceKind::Losses,
        q_w_per_m3: None,
        current_rms: Some(10.0),
        f_hz: Some(0.0),
        sigma: Some(SIGMA_CU),
        alpha: None,
    };
    let r = field2d_thermal_controlled(round_wire(), source, 2, 3000, 0, &c).unwrap();
    // DC: R' = 1/(σ π a²), loss I² R' (polygonal circle, so within 0.5 %).
    let r_dc = 1.0 / (SIGMA_CU * PI * 1e-6);
    let rp = r.r_ohm_per_m.unwrap();
    assert!(rel(rp, r_dc) < 0.005, "R' {rp}");
    assert!(rel(r.source_w_per_m, 100.0 * r_dc) < 0.005);
    assert!(rel(r.boundaries[0].heat_w_per_m, r.source_w_per_m) < 1e-6);
    assert_eq!(c.progress().fraction, 1.0);
}

#[test]
fn electro_thermal_raises_the_resistance() {
    let source = ThermalSourceDto {
        kind: ThermalSourceKind::ElectroThermal,
        q_w_per_m3: None,
        current_rms: Some(20.0),
        f_hz: Some(0.0),
        sigma: Some(SIGMA_CU),
        alpha: Some(3.93e-3),
    };
    let r =
        field2d_thermal_controlled(round_wire(), source, 1, 3000, 0, &FieldControl::new()).unwrap();
    // σ(T) = σ_20/(1 + α (T − 20 °C)) at the conductor's mean temperature (fixed point).
    let sigma = r.sigma_s_per_m.unwrap();
    let expected = SIGMA_CU / (1.0 + 3.93e-3 * (r.conductor_t_c - 20.0));
    assert!(rel(sigma, expected) < 1e-3, "{sigma} vs {expected}");
    assert!(r.r_ohm_per_m.unwrap() > 1.0 / (SIGMA_CU * PI * 1e-6));
    assert!(r.iterations.unwrap() >= 2);
}

#[test]
fn busbar_reports_sink_and_convection_heat() {
    let t = ThermalTemplateDto {
        width: Some(10e-3),
        thickness: Some(2e-3),
        insulation_thickness: Some(0.2e-3),
        plate_width: Some(30e-3),
        plate_thickness: Some(3e-3),
        lambda_bar: Some(390.0),
        lambda_plate: Some(200.0),
        t_sink_c: Some(40.0),
        ..wire(ThermalTemplateKind::BusbarOnPlate)
    };
    let r = field2d_thermal_controlled(t, uniform(1e6), 0, 3000, 4, &FieldControl::new()).unwrap();
    assert_eq!(r.boundaries.len(), 2);
    assert_eq!(
        r.boundaries[0].kind,
        ThermalBoundaryKindDto::FixedTemperature
    );
    assert_eq!(r.boundaries[0].t_c, 40.0);
    assert_eq!(r.boundaries[1].kind, ThermalBoundaryKindDto::Convection);
    // Q' = q·w·t = 1e6 · 10 mm · 2 mm = 20 W/m leaves through both boundaries.
    let total: f64 = r.boundaries.iter().map(|b| b.heat_w_per_m).sum();
    assert!(rel(total, 20.0) < 1e-6, "{total}");
    assert!(rel(r.source_w_per_m, 20.0) < 1e-9);
}

#[test]
fn thermal_input_errors_and_cancel() {
    let c = FieldControl::new();
    let mut t = round_wire();
    t.width = Some(1e-3);
    let e = field2d_thermal_controlled(t, uniform(1.0), 0, 100, 0, &c).unwrap_err();
    assert!(e.contains("does not use width"), "{e}");
    let mut s = uniform(1.0);
    s.kind = ThermalSourceKind::Losses;
    let e = field2d_thermal_controlled(round_wire(), s, 0, 100, 0, &c).unwrap_err();
    assert!(e.contains("does not use q_w_per_m3"), "{e}");
    c.cancel();
    let e = field2d_thermal_controlled(round_wire(), uniform(1.0), 0, 100, 0, &c).unwrap_err();
    assert_eq!(e, "cancelled by the caller");
}

fn coax_template() -> TransientTemplateDto {
    TransientTemplateDto {
        kind: TransientTemplateKind::StrandedCoaxLoop,
        r_inner: Some(1e-3),
        r_outer_inner: Some(3e-3),
        r_outer_outer: Some(4e-3),
        turns: Some(10.0),
        r_dc: Some(0.01),
        radius: None,
        r_return: None,
        sigma: None,
        mu_r: None,
        f_mesh: None,
        length_z: 0.5,
        fineness: 1.0,
    }
}

/// L' of the stranded coax (uniform J in both conductors), closed form of
/// `jouleon_fem2d::templates::stranded_coax_loop`.
fn coax_l_per_m(a: f64, b: f64, c: f64) -> f64 {
    let c2b2 = c * c - b * b;
    MU0 / (8.0 * PI)
        + MU0 / (2.0 * PI) * (b / a).ln()
        + MU0 / (2.0 * PI)
            * (c.powi(4) * (c / b).ln() / (c2b2 * c2b2) - (3.0 * c * c - b * b) / (4.0 * c2b2))
}

const BIG: TransientLimitsDto = TransientLimitsDto {
    max_steps: 100_000,
    max_triangles: 1_000_000,
};

#[test]
fn voltage_step_on_the_coax_is_the_rl_exponential() {
    let l = 100.0 * 0.5 * coax_l_per_m(1e-3, 3e-3, 4e-3);
    let (r_ext, v) = (0.09, 2.0);
    let r_tot = r_ext + 0.01;
    let tau = l / r_tot;
    let drive = TransientDriveDto {
        kind: TransientDriveKind::VoltageStep,
        amplitude: v,
        f_hz: None,
        r_series_ohm: Some(r_ext),
        t_stop: 5.0 * tau,
        h: tau / 200.0,
    };
    let c = FieldControl::new();
    let run = field2d_transient_controlled(coax_template(), drive, 0, BIG, &c).unwrap();
    assert_eq!(run.summary().steps, 1000);
    assert_eq!(run.sample_count(), 1001);
    assert!(rel(run.t_end(), 5.0 * tau) < 1e-9);
    let names: Vec<String> = run.signals().iter().map(|s| s.name.clone()).collect();
    assert_eq!(names, ["i(t)", "v(t)", "P(t)", "W_mag(t)"]);
    // i(t) = V/R (1 − e^(−t/τ)), within 1 % of the final value (as the F5 verification).
    let i_inf = v / r_tot;
    let i = &run.data[0];
    for (t, ik) in run.times.iter().zip(i) {
        let exact = i_inf * (1.0 - (-t / tau).exp());
        assert!((ik - exact).abs() < 0.01 * i_inf, "t {t}: {ik} vs {exact}");
    }
    // Stored energy at the end ≈ ½ L i².
    let s = run.summary();
    assert!(rel(s.w_mag_end_j, 0.5 * l * s.i_end_a * s.i_end_a) < 0.01);
    // The decimated plot data are samples of the run.
    let d = run.decimate(0, 0.0, run.t_end(), 100).unwrap();
    assert!(d.x.len() <= 200 && !d.x.is_empty());
    assert!(run.decimate(4, 0.0, 1.0, 10).is_err());
    assert_eq!(c.progress().fraction, 1.0);
}

#[test]
fn current_sine_equals_the_direct_fem2d_run() {
    let drive = TransientDriveDto {
        kind: TransientDriveKind::CurrentSine,
        amplitude: 3.0,
        f_hz: Some(1e3),
        r_series_ohm: None,
        t_stop: 1e-3,
        h: 2e-5,
    };
    let run =
        field2d_transient_controlled(coax_template(), drive, 0, BIG, &FieldControl::new()).unwrap();
    let model =
        jouleon_fem2d::templates::stranded_coax_loop(1e-3, 3e-3, 4e-3, 10.0, 0.01, 0.5, 1.0)
            .unwrap();
    let mesh = model.mesh(0).unwrap();
    let currents: Vec<Vec<f64>> = (1..=50)
        .map(|k| vec![3.0 * (2.0 * PI * 1e3 * k as f64 * 2e-5).sin()])
        .collect();
    let direct =
        jouleon_fem2d::transient::run_current_driven(&model.problem(&mesh), 2e-5, &currents, 0.0)
            .unwrap();
    // Same run; the sine samples differ from `Waveform::value` only by rounding of the phase.
    for (ours, theirs) in [
        (&run.data[0], &direct.currents_a[0]),
        (&run.data[1], &direct.voltages_v[0]),
        (&run.data[2], &direct.p_ohm_w),
    ] {
        let scale = theirs.iter().fold(0.0_f64, |m, v| m.max(v.abs()));
        assert_eq!(ours.len(), theirs.len());
        for (a, b) in ours.iter().zip(theirs) {
            assert!((a - b).abs() <= 1e-9 * scale, "{a} vs {b}");
        }
    }
}

#[test]
fn transient_limits_and_inputs_are_checked() {
    let drive = TransientDriveDto {
        kind: TransientDriveKind::CurrentStep,
        amplitude: 1.0,
        f_hz: None,
        r_series_ohm: None,
        t_stop: 1e-3,
        h: 1e-6,
    };
    let small = TransientLimitsDto {
        max_steps: 500,
        max_triangles: 1_000_000,
    };
    let c = FieldControl::new();
    let e = field2d_transient_controlled(coax_template(), drive.clone(), 0, small, &c).unwrap_err();
    assert!(e.contains("1000 time steps") && e.contains("500"), "{e}");
    let tiny = TransientLimitsDto {
        max_steps: 100_000,
        max_triangles: 10,
    };
    let e = field2d_transient_controlled(coax_template(), drive.clone(), 0, tiny, &c).unwrap_err();
    assert!(e.contains("mesh triangles"), "{e}");
    let mut sine = drive.clone();
    sine.kind = TransientDriveKind::CurrentSine;
    let e = field2d_transient_controlled(coax_template(), sine, 0, BIG, &c).unwrap_err();
    assert!(e.contains("needs f in Hz"), "{e}");
    let mut wire = coax_template();
    wire.radius = Some(1e-3);
    let e = field2d_transient_controlled(wire, drive.clone(), 0, BIG, &c).unwrap_err();
    assert!(e.contains("does not use radius"), "{e}");
    c.cancel();
    let e = field2d_transient_controlled(coax_template(), drive, 0, BIG, &c).unwrap_err();
    assert_eq!(e, "cancelled by the caller");
}

/// A coax as the geometry editor writes it (same layout as the fem2d custom tests).
const COAX: &str = r#"{
  "version": 1,
  "model_kind": { "kind": "planar", "length_z": 1.0 },
  "materials": [
    { "name": "copper", "sigma": 5.8e7 },
    { "name": "ptfe", "eps_r": 2.1 }
  ],
  "shapes": [
    { "name": "inner", "material": "copper", "type": "circle", "center": [0.0, 0.0], "radius": 1e-3 },
    { "name": "dielectric", "material": "ptfe", "type": "circle", "center": [0.0, 0.0], "radius": 3.3e-3 },
    { "name": "shield", "material": "copper", "type": "circle", "center": [0.0, 0.0], "radius": 3.8e-3 }
  ],
  "boundary_conditions": [
    { "name": "outer", "on": { "shape": "shield" }, "condition": { "type": "dirichlet", "value": 0.0 } }
  ],
  "conductors": [
    { "name": "go", "coil": "coax", "shapes": ["inner"], "direction": "positive", "kind": "solid" },
    { "name": "return", "coil": "coax", "shapes": ["shield"], "direction": "negative", "kind": "solid" }
  ],
  "electrodes": [
    { "name": "core", "shapes": ["inner"], "voltage": 1.0 },
    { "name": "gnd", "shapes": ["shield"], "ground": true }
  ]
}"#;

fn solve(kind: CustomSolveKind, quantity: FieldQuantityDto) -> CustomSolveDto {
    CustomSolveDto {
        kind,
        coil: None,
        f_hz: Some(0.0),
        current_peak: 1.0,
        quantity,
        bh_currents: Vec::new(),
    }
}

#[test]
fn custom_check_lists_shapes_coils_and_electrodes() {
    let r = field2d_custom_check(COAX.into()).unwrap();
    assert!(r.planar && r.triangles > 100);
    let names: Vec<&str> = r.shapes.iter().map(|s| s.shape.as_str()).collect();
    assert_eq!(names, ["inner", "dielectric", "shield"]);
    assert!(r.shapes.iter().all(|s| s.region.is_some()));
    assert_eq!(r.coils, ["coax"]);
    assert_eq!(r.electrodes, ["core"]);
    // Errors of `CustomModel::build` name the item; bad JSON says so.
    let bad = COAX.replace("\"ptfe\", \"type\"", "\"pvc\", \"type\"");
    let e = field2d_custom_check(bad).unwrap_err();
    assert!(e.contains("pvc"), "{e}");
    let e = field2d_custom_check("{".into()).unwrap_err();
    assert!(e.starts_with("model JSON:"), "{e}");
}

#[test]
fn custom_coax_matches_the_closed_forms() {
    let c = FieldControl::new();
    let (a, b, cc): (f64, f64, f64) = (1e-3, 3.3e-3, 3.8e-3);
    // C' = 2π ε0 ε_r / ln(b/a).
    let r = field2d_custom_solve_controlled(
        COAX.into(),
        solve(
            CustomSolveKind::Electrostatic,
            FieldQuantityDto::ElectricField,
        ),
        3000,
        8,
        &c,
    )
    .unwrap();
    assert_eq!(r.electrode_names, ["core"]);
    let exact = 2.0 * PI * EPS0 * 2.1 / (b / a).ln();
    assert!(rel(r.c_f_per_m[0], exact) < 0.005, "C' {}", r.c_f_per_m[0]);
    assert_eq!(r.maps.nodal.quantity, FieldQuantityDto::Potential);
    assert_eq!(c.progress().fraction, 1.0);
    // F2: L' of the coax with uniform current in core and shield.
    let r = field2d_custom_solve_controlled(
        COAX.into(),
        solve(
            CustomSolveKind::Magnetostatic,
            FieldQuantityDto::FluxDensity,
        ),
        3000,
        8,
        &c,
    )
    .unwrap();
    assert_eq!(r.coil_names, ["coax"]);
    assert!(rel(r.l_h_per_m[0], coax_l_per_m(a, b, cc)) < 0.005);
    assert_eq!(r.maps.map.quantity, FieldQuantityDto::FluxDensity);
    // F3 at 0 Hz: R' = 1/(σ π a²) + 1/(σ π (c² − b²)).
    let r = field2d_custom_solve_controlled(
        COAX.into(),
        solve(
            CustomSolveKind::EddyCurrent,
            FieldQuantityDto::CurrentDensity,
        ),
        3000,
        8,
        &c,
    )
    .unwrap();
    let r_exact = 1.0 / (SIGMA_CU * PI * a * a) + 1.0 / (SIGMA_CU * PI * (cc * cc - b * b));
    assert!(rel(r.r_ohm_per_m.unwrap(), r_exact) < 0.005);
    assert!(rel(r.l_ac_h_per_m.unwrap(), coax_l_per_m(a, b, cc)) < 0.005);
    // A quantity of another formulation is an error.
    let e = field2d_custom_solve_controlled(
        COAX.into(),
        solve(
            CustomSolveKind::Electrostatic,
            FieldQuantityDto::FluxDensity,
        ),
        3000,
        8,
        &c,
    )
    .unwrap_err();
    assert!(e.contains("electrostatics has no field map"), "{e}");
}

/// Three unit squares side by side (MSH 2.2): "left" x ∈ [0, 1], "gap" [1, 2], "right" [2, 3]
/// (m), two triangles each.
const PLATES: &str = "$MeshFormat
2.2 0 8
$EndMeshFormat
$PhysicalNames
3
2 1 \"left\"
2 2 \"gap\"
2 3 \"right\"
$EndPhysicalNames
$Nodes
8
1 0 0 0
2 1 0 0
3 2 0 0
4 3 0 0
5 0 1 0
6 1 1 0
7 2 1 0
8 3 1 0
$EndNodes
$Elements
6
1 2 2 1 1 1 2 6
2 2 2 1 1 1 6 5
3 2 2 2 2 2 3 7
4 2 2 2 2 2 7 6
5 2 2 3 3 3 4 8
6 2 2 3 3 3 8 7
$EndElements
";

#[test]
fn gmsh_preview_lists_regions() {
    let p = field2d_gmsh_preview(PLATES.into(), 1e-3, 1000).unwrap();
    assert_eq!(p.version, "2.2");
    assert_eq!((p.vertices, p.triangles), (8, 6));
    let regions: Vec<(u32, Option<&str>, u32)> = p
        .regions
        .iter()
        .map(|r| (r.id, r.name.as_deref(), r.triangles))
        .collect();
    assert_eq!(
        regions,
        [
            (1, Some("left"), 2),
            (2, Some("gap"), 2),
            (3, Some("right"), 2)
        ]
    );
    // Scaled to m: x up to 3 mm.
    assert_eq!(p.xs.iter().copied().fold(0.0, f64::max), 3e-3);
    assert_eq!(p.mesh_triangles.len(), 18);
    assert!(!p.outlines.is_empty());
    assert!(field2d_gmsh_preview("nonsense".into(), 1.0, 1000)
        .unwrap_err()
        .contains("msh"));
}

#[test]
fn gmsh_parallel_plates_give_eps_a_over_d() {
    let setup = vec![
        GmshRegionSetupDto {
            id: 1,
            role: GmshRegionRole::Electrode,
            eps_r: 1.0,
            voltage: 5.0,
        },
        GmshRegionSetupDto {
            id: 2,
            role: GmshRegionRole::Dielectric,
            eps_r: 4.0,
            voltage: 0.0,
        },
        GmshRegionSetupDto {
            id: 3,
            role: GmshRegionRole::Ground,
            eps_r: 1.0,
            voltage: 0.0,
        },
    ];
    let c = FieldControl::new();
    let r = field2d_gmsh_electrostatic_controlled(
        PLATES.into(),
        1.0,
        setup.clone(),
        FieldQuantityDto::ElectricField,
        1000,
        4,
        &c,
    )
    .unwrap();
    // Parallel plates with natural top/bottom edges: uniform field, C' = ε0 ε_r h/d (h = d =
    // 1 m), which P1 represents exactly.
    assert_eq!(r.electrode_names, ["left"]);
    assert!(rel(r.c_f_per_m[0], EPS0 * 4.0) < 1e-9, "{}", r.c_f_per_m[0]);
    // |E| = V/d = 5 V/m in the gap.
    let m = &r.maps.map;
    for (v, reg) in m.values.iter().zip(&m.regions) {
        if *reg == 2 {
            assert!((v - 5.0).abs() < 1e-9, "{v}");
        }
    }
    let e = field2d_gmsh_electrostatic_controlled(
        PLATES.into(),
        1.0,
        setup[..2].to_vec(),
        FieldQuantityDto::ElectricField,
        1000,
        4,
        &c,
    )
    .unwrap_err();
    assert!(e.contains("'right' has no role"), "{e}");
}
