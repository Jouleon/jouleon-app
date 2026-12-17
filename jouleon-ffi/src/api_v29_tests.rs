//! Tests of the v2.9.0 field calls: axisymmetric and non-linear free-geometry solves, F5 and
//! F6 on free geometry, the heat-flux map, DXF import and the Gmsh material mapping.
//!
//! Expected values are closed forms or the solver crate called directly with the same
//! inputs (pass-through: the bridge must not change a value).

use crate::api::*;
use jouleon_fem2d::custom::CustomModel;

fn built(json: &str) -> jouleon_fem2d::custom::BuiltModel {
    serde_json::from_str::<CustomModel>(json)
        .unwrap()
        .build()
        .unwrap()
}

fn solve(kind: CustomSolveKind, quantity: FieldQuantityDto) -> CustomSolveDto {
    CustomSolveDto {
        kind,
        coil: None,
        f_hz: None,
        current_peak: 1.0,
        quantity,
        bh_currents: Vec::new(),
    }
}

fn run(json: &str, s: CustomSolveDto) -> Result<CustomSolveResultDto, String> {
    field2d_custom_solve_controlled(json.into(), s, 2000, 4, &FieldControl::new())
}

/// One-turn stranded loop (R = 20 mm, a = 2 mm) in an air box r ≤ 60 mm, |z| ≤ 60 mm.
const AXI_LOOP: &str = r#"{
  "version": 1,
  "model_kind": { "kind": "axisymmetric" },
  "materials": [ { "name": "air" }, { "name": "cu", "sigma": 5.8e7 } ],
  "shapes": [
    { "name": "box", "material": "air", "type": "rectangle", "x0": 0.0, "y0": -0.06, "x1": 0.06, "y1": 0.06 },
    { "name": "wire", "material": "cu", "type": "circle", "center": [0.02, 0.0], "radius": 0.002 }
  ],
  "boundary_conditions": [ { "name": "wall", "on": { "shape": "box" }, "condition": { "type": "dirichlet", "value": 0.0 } } ],
  "conductors": [
    { "name": "loop", "coil": "loop", "shapes": ["wire"], "direction": "positive", "kind": "stranded", "turns": 1 }
  ],
  "mesh": { "max_element_size": 0.004 }
}"#;

/// Stranded coax loop (10 turns, 1 mm / 3 mm / 4 mm, l_z = 0.5 m) with a ptfe gap.
const COAX: &str = r#"{
  "version": 1,
  "model_kind": { "kind": "planar", "length_z": 0.5 },
  "materials": [ { "name": "cu", "sigma": 5.8e7 }, { "name": "gap" } ],
  "shapes": [
    { "name": "inner", "material": "cu", "type": "circle", "center": [0.0, 0.0], "radius": 1e-3 },
    { "name": "dielectric", "material": "gap", "type": "circle", "center": [0.0, 0.0], "radius": 3e-3 },
    { "name": "shield", "material": "cu", "type": "circle", "center": [0.0, 0.0], "radius": 4e-3 }
  ],
  "boundary_conditions": [ { "name": "wall", "on": { "shape": "shield" }, "condition": { "type": "dirichlet", "value": 0.0 } } ],
  "conductors": [
    { "name": "go", "coil": "loop", "shapes": ["inner"], "direction": "positive", "kind": "stranded", "turns": 10 },
    { "name": "back", "coil": "loop", "shapes": ["shield"], "direction": "negative", "kind": "stranded", "turns": 10 }
  ],
  "mesh": { "max_element_size": 4e-4 }
}"#;

fn axi_l() -> f64 {
    let b = built(AXI_LOOP);
    jouleon_fem2d::axisymmetric::axisymmetric_inductance_matrix(&b.axisymmetric_problem().unwrap())
        .unwrap()
        .l_h[0][0]
}

#[test]
fn axisymmetric_magnetostatics_passes_whole_body_l_through() {
    let r = run(
        AXI_LOOP,
        solve(
            CustomSolveKind::Magnetostatic,
            FieldQuantityDto::MagneticFlux,
        ),
    )
    .unwrap();
    assert!(r.axisymmetric);
    assert_eq!(r.l_h_per_m, vec![axi_l()]);
    assert_eq!(r.maps.map.quantity, FieldQuantityDto::MagneticFlux);
    assert_eq!(r.maps.map.unit, "Wb");
    // A_z is a planar quantity.
    let e = run(
        AXI_LOOP,
        solve(
            CustomSolveKind::Magnetostatic,
            FieldQuantityDto::VectorPotential,
        ),
    )
    .unwrap_err();
    assert!(e.contains("axisymmetric"), "{e}");
}

#[test]
fn inductance_curve_of_a_vacuum_line_is_the_linear_l() {
    // B-H = μ0·H on the gap: L(I) equals the linear L' at every current (independent path).
    let mu0 = 4e-7 * std::f64::consts::PI;
    let json = COAX.replace(
        r#"{ "name": "gap" }"#,
        &format!(
            r#"{{ "name": "gap", "bh_curve": [[0.0, 0.0], [1e6, {}], [2e6, {}]] }}"#,
            mu0 * 1e6,
            mu0 * 2e6
        ),
    );
    let b = built(&json);
    let l = jouleon_fem2d::magnetostatics::inductance_matrix(&b.magnetostatic_problem().unwrap())
        .unwrap()
        .l[0][0];
    let mut s = solve(
        CustomSolveKind::InductanceCurve,
        FieldQuantityDto::FluxDensity,
    );
    s.bh_currents = vec![1.0, 50.0];
    let r = run(&json, s.clone()).unwrap();
    assert!(!r.axisymmetric);
    let c = &r.inductance_curves[0];
    assert_eq!(c.coil, "loop");
    assert_eq!(c.current_a, vec![1.0, 50.0]);
    for (&ld, &la) in c.l_differential_h_per_m.iter().zip(&c.l_apparent_h_per_m) {
        assert!((ld - l).abs() <= 1e-6 * l, "{ld} vs {l}");
        assert!((la - l).abs() <= 1e-6 * l, "{la} vs {l}");
    }
    assert_eq!(r.maps.map.quantity, FieldQuantityDto::FluxDensity);
    // Empty and non-finite current lists are refused; other kinds refuse bh_currents.
    s.bh_currents = vec![];
    assert!(run(&json, s.clone()).unwrap_err().contains("currents"));
    s.bh_currents = vec![f64::NAN];
    assert!(run(&json, s).unwrap_err().contains("finite"));
    let mut m = solve(
        CustomSolveKind::Magnetostatic,
        FieldQuantityDto::FluxDensity,
    );
    m.bh_currents = vec![1.0];
    assert!(run(&json, m).unwrap_err().contains("bh_currents"));
}

/// Steel hollow cylinder r ∈ [10, 30] mm, height 2 mm, inner face 100 °C, outer 20 °C.
fn wall(axisymmetric: bool) -> String {
    let (kind, x0, x1) = if axisymmetric {
        (r#"{ "kind": "axisymmetric" }"#, 0.01, 0.03)
    } else {
        (r#"{ "kind": "planar", "length_z": 1.0 }"#, 0.0, 0.01)
    };
    format!(
        r#"{{
  "version": 1,
  "model_kind": {kind},
  "materials": [ {{ "name": "steel", "lambda": 50.0 }} ],
  "shapes": [ {{ "name": "wall", "material": "steel", "type": "rectangle", "x0": {x0}, "y0": 0.0, "x1": {x1}, "y1": 0.002 }} ],
  "boundary_conditions": [
    {{ "name": "hot", "on": {{ "segment": {{ "from": [{x0}, 0.0], "to": [{x0}, 0.002] }} }}, "condition": {{ "type": "fixed_temperature", "t": 100.0 }} }},
    {{ "name": "cold", "on": {{ "segment": {{ "from": [{x1}, 0.0], "to": [{x1}, 0.002] }} }}, "condition": {{ "type": "fixed_temperature", "t": 20.0 }} }}
  ],
  "mesh": {{ "max_element_size": 0.001 }}
}}"#
    )
}

#[test]
fn axisymmetric_thermal_gives_the_whole_body_heat_flow() {
    // Q = 2π·λ·H·ΔT/ln(r_o/r_i) (Incropera §3.3.1), leaving through the cold face.
    let r = run(
        &wall(true),
        solve(CustomSolveKind::Thermal, FieldQuantityDto::Temperature),
    )
    .unwrap();
    assert!(r.axisymmetric);
    let q = 2.0 * std::f64::consts::PI * 50.0 * 0.002 * 80.0 / 3.0_f64.ln();
    let names: Vec<&str> = r.boundary_heat.iter().map(|b| b.name.as_str()).collect();
    assert_eq!(names, ["hot", "cold"]);
    let out = r.boundary_heat[1].heat_w;
    assert!((out / q - 1.0).abs() < 0.01, "{out} vs {q}");
    assert_eq!(r.t_max_c, Some(100.0));
    assert_eq!(r.t_min_c, Some(20.0));
    assert_eq!(r.source_w, Some(0.0));
}

/// Half disc of radius `r` (m) in the r–z plane, `n` chords, both ends on the axis.
fn half_disc(r: f64, n: usize) -> String {
    let pts: Vec<String> = (0..=n)
        .map(|k| {
            let a = -std::f64::consts::FRAC_PI_2 + std::f64::consts::PI * k as f64 / n as f64;
            let x = if k == 0 || k == n { 0.0 } else { r * a.cos() };
            format!("[{x}, {}]", r * a.sin())
        })
        .collect();
    format!("[{}]", pts.join(", "))
}

/// Concentric spheres: ball a = 10 mm at 100 V, oil ε_r = 2.2 to b = 20 mm, grounded shell
/// to 22 mm (the model of the reference case field2d/custom-axisym-spheres-c).
fn spheres() -> String {
    format!(
        r#"{{
  "version": 1,
  "model_kind": {{ "kind": "axisymmetric" }},
  "materials": [ {{ "name": "copper", "sigma": 5.8e7 }}, {{ "name": "oil", "eps_r": 2.2 }} ],
  "shapes": [
    {{ "name": "ball", "material": "copper", "type": "polygon", "vertices": {} }},
    {{ "name": "dielectric", "material": "oil", "type": "polygon", "vertices": {} }},
    {{ "name": "shell", "material": "copper", "type": "polygon", "vertices": {} }}
  ],
  "electrodes": [
    {{ "name": "ball", "shapes": ["ball"], "voltage": 100.0 }},
    {{ "name": "gnd", "shapes": ["shell"], "ground": true }}
  ],
  "mesh": {{ "max_element_size": 0.0008 }}
}}"#,
        half_disc(0.01, 128),
        half_disc(0.02, 128),
        half_disc(0.022, 128)
    )
}

#[test]
fn axisymmetric_electrostatics_gives_the_whole_body_capacitance() {
    // C = 4π·ε0·ε_r·a·b/(b − a) (Gauss's law); the 128-chord polygons and the mesh stay
    // inside 0.5 % (the reference case allows 0.3 % with the same mesh).
    let json = spheres();
    let r = run(
        &json,
        solve(
            CustomSolveKind::Electrostatic,
            FieldQuantityDto::ElectricField,
        ),
    )
    .unwrap();
    assert!(r.axisymmetric);
    assert_eq!(r.electrode_names, ["ball"]);
    let eps0 = 8.854_187_812_8e-12;
    let (a, b) = (0.01, 0.02);
    let want = 4.0 * std::f64::consts::PI * eps0 * 2.2 * a * b / (b - a);
    let c = r.c_f_per_m[0];
    assert!((c / want - 1.0).abs() < 0.005, "{c} vs {want}");
    // Pass-through: the bridge returns the solver's value unchanged.
    let built = built(&json);
    let direct = jouleon_fem2d::electrostatics::axisymmetric_capacitance_matrix(
        &built.axisymmetric_electrostatic_problem().unwrap(),
    )
    .unwrap();
    assert_eq!(c, direct.c[0][0]);
    assert_eq!(r.maps.map.quantity, FieldQuantityDto::ElectricField);
    assert_eq!(r.maps.nodal.quantity, FieldQuantityDto::Potential);
    // |E| at the ball is V·b/((b − a)·a) = 20 kV/m and falls to 5 kV/m at the shell; the
    // triangle means of the map stay inside that range up to the mesh error.
    let m = &r.maps.map;
    assert!(m.max > 0.9 * 20e3 && m.max < 1.05 * 20e3, "max {}", m.max);
}

#[test]
fn heat_flux_map_of_a_plane_wall_is_lambda_times_the_gradient() {
    // |q| = λ·ΔT/d = 50·80/0.01 W/m² (Fourier); P1 is exact for a linear temperature.
    let r = run(
        &wall(false),
        solve(CustomSolveKind::Thermal, FieldQuantityDto::HeatFluxDensity),
    )
    .unwrap();
    let m = &r.maps.map;
    assert_eq!(m.quantity, FieldQuantityDto::HeatFluxDensity);
    assert_eq!(m.unit, "W/m^2");
    let want = 50.0 * 80.0 / 0.01;
    assert!((m.min / want - 1.0).abs() < 1e-9 && (m.max / want - 1.0).abs() < 1e-9);
    // The nodal block stays the temperature (isotherms).
    assert_eq!(r.maps.nodal.quantity, FieldQuantityDto::Temperature);
}

fn limits() -> TransientLimitsDto {
    TransientLimitsDto {
        max_steps: 100,
        max_triangles: 100_000,
    }
}

fn step(amplitude: f64) -> TransientDriveDto {
    TransientDriveDto {
        kind: TransientDriveKind::CurrentStep,
        amplitude,
        f_hz: None,
        r_series_ohm: None,
        t_stop: 2e-6,
        h: 1e-6,
    }
}

#[test]
fn custom_transient_energy_of_stranded_windings_is_l_i2_over_2() {
    // Stranded windings without conducting regions follow the current at once:
    // W = L·I²/2 with L from the static F2 of the same model.
    let r = field2d_custom_transient_controlled(
        AXI_LOOP.into(),
        None,
        0.0,
        step(3.0),
        limits(),
        &FieldControl::new(),
    )
    .unwrap();
    let w = r.summary().w_mag_end_j;
    let want = 0.5 * axi_l() * 9.0;
    assert!((w - want).abs() <= 1e-9 * want, "{w} vs {want}");
    let b = built(COAX);
    let l = jouleon_fem2d::magnetostatics::inductance_matrix(&b.magnetostatic_problem().unwrap())
        .unwrap()
        .l[0][0];
    let c = FieldControl::new();
    let r = field2d_custom_transient_controlled(
        COAX.into(),
        Some("loop".into()),
        0.1,
        step(2.0),
        limits(),
        &c,
    )
    .unwrap();
    let want = 0.5 * l * 0.5 * 4.0;
    let w = r.summary().w_mag_end_j;
    assert!((w - want).abs() <= 1e-6 * want, "{w} vs {want}");
    // v = R·i at the end of a step response of a winding without eddy currents.
    assert!((r.summary().v_end_v - 0.2).abs() < 1e-9);
    assert_eq!(c.progress().fraction, 1.0);
    let e = field2d_custom_transient_controlled(
        COAX.into(),
        Some("nope".into()),
        0.0,
        step(1.0),
        limits(),
        &FieldControl::new(),
    )
    .unwrap_err();
    assert!(e.contains("nope"), "{e}");
    let mut long = step(1.0);
    long.t_stop = 1e-3;
    let e = field2d_custom_transient_controlled(
        COAX.into(),
        None,
        0.0,
        long,
        limits(),
        &FieldControl::new(),
    )
    .unwrap_err();
    assert!(e.contains("time steps"), "{e}");
}

#[test]
fn dxf_import_returns_shape_json_for_the_editor() {
    // A closed LWPOLYLINE rectangle 10 mm × 4 mm in a drawing in mm ($INSUNITS = 4).
    let text = "0\nSECTION\n2\nHEADER\n9\n$INSUNITS\n70\n4\n0\nENDSEC\n\
                0\nSECTION\n2\nENTITIES\n0\nLWPOLYLINE\n8\ncore\n90\n4\n70\n1\n\
                10\n0\n20\n0\n10\n10\n20\n0\n10\n10\n20\n4\n10\n0\n20\n4\n\
                0\nPOINT\n8\n0\n10\n1\n20\n1\n0\nENDSEC\n0\nEOF\n";
    let r = field2d_dxf_import(text.into(), 1e-3).unwrap();
    assert_eq!(r.shapes.len(), 1);
    assert_eq!(r.shapes[0].layer, "core");
    assert_eq!(r.insunits, Some(4));
    assert_eq!(r.suggested_scale, Some(1e-3));
    assert_eq!(r.skipped, vec!["POINT: 1".to_string()]);
    let g: serde_json::Value = serde_json::from_str(&r.shapes[0].geometry_json).unwrap();
    assert_eq!(g["type"], "polygon");
    let v = g["vertices"].as_array().unwrap();
    assert_eq!(v.len(), 4);
    let xs: Vec<f64> = v.iter().map(|p| p[0].as_f64().unwrap()).collect();
    assert!(xs.iter().any(|&x| (x - 0.01).abs() < 1e-15));
    assert!(field2d_dxf_import("nonsense".into(), 1.0).is_err());
}

/// Three 1 mm × 1 mm squares side by side (regions 1, 2, 3) with the left edge ("hot", tag 10)
/// and the right edge ("cold", tag 11) as 1D groups.
const STRIP: &str = "$MeshFormat
2.2 0 8
$EndMeshFormat
$PhysicalNames
5
1 10 \"hot\"
1 11 \"cold\"
2 1 \"a\"
2 2 \"b\"
2 3 \"c\"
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
8
1 2 2 1 1 1 2 6
2 2 2 1 1 1 6 5
3 2 2 2 2 2 3 7
4 2 2 2 2 2 7 6
5 2 2 3 3 3 4 8
6 2 2 3 3 3 8 7
7 1 2 10 10 1 5
8 1 2 11 11 4 8
$EndElements
";

fn material(id: u32, lambda: f64) -> GmshMaterialDto {
    GmshMaterialDto {
        id,
        mu_r: 1.0,
        coil: None,
        turns: 1.0,
        positive: true,
        lambda,
        q_w_per_m3: 0.0,
    }
}

fn gmsh(
    axisymmetric: bool,
    kind: GmshSolveKind,
    regions: Vec<GmshMaterialDto>,
    boundaries: Vec<GmshBoundarySetupDto>,
    quantity: FieldQuantityDto,
) -> Result<CustomSolveResultDto, String> {
    field2d_gmsh_solve_controlled(
        STRIP.into(),
        1e-3,
        axisymmetric,
        kind,
        regions,
        boundaries,
        1.0,
        quantity,
        1000,
        3,
        &FieldControl::new(),
    )
}

fn fixed(tag: u32, t_c: f64) -> GmshBoundarySetupDto {
    GmshBoundarySetupDto {
        tag,
        role: GmshBoundaryRole::FixedTemperature,
        t_c,
        h: 0.0,
    }
}

#[test]
fn gmsh_thermal_maps_lambda_per_region_and_conditions_per_group() {
    // Three layers in series, d = 1 mm each, λ = 1, 2, 4 W/(m·K), height H = 1 mm:
    // Q' = ΔT·H/Σ(d/λ) = 80·1e-3/1.75e-3 = 45.714… W/m (exact for P1 with nodes on the
    // interfaces).
    let regions = vec![material(1, 1.0), material(2, 2.0), material(3, 4.0)];
    let r = gmsh(
        false,
        GmshSolveKind::Thermal,
        regions.clone(),
        vec![fixed(10, 100.0), fixed(11, 20.0)],
        FieldQuantityDto::Temperature,
    )
    .unwrap();
    let want = 80.0 * 1e-3 / 1.75e-3;
    assert_eq!(r.boundary_heat[0].name, "hot");
    // Positive heat leaves the domain: in through the hot face, out through the cold one.
    assert!((r.boundary_heat[0].heat_w + want).abs() < 1e-9 * want);
    assert!((r.boundary_heat[1].heat_w - want).abs() < 1e-9 * want);
    // An adiabatic group adds no condition; a missing region material is an error.
    let mut adiabatic = fixed(11, 0.0);
    adiabatic.role = GmshBoundaryRole::Adiabatic;
    let r = gmsh(
        false,
        GmshSolveKind::Thermal,
        regions.clone(),
        vec![fixed(10, 100.0), adiabatic],
        FieldQuantityDto::HeatFluxDensity,
    )
    .unwrap();
    assert_eq!(r.boundary_heat.len(), 1);
    assert!(
        r.maps.map.max < 1e-9,
        "no flux without a sink: {}",
        r.maps.map.max
    );
    let e = gmsh(
        false,
        GmshSolveKind::Thermal,
        regions[..2].to_vec(),
        vec![fixed(10, 100.0)],
        FieldQuantityDto::Temperature,
    )
    .unwrap_err();
    assert!(e.contains("'c'"), "{e}");
    let e = gmsh(
        false,
        GmshSolveKind::Thermal,
        regions,
        vec![fixed(99, 100.0)],
        FieldQuantityDto::Temperature,
    )
    .unwrap_err();
    assert!(e.contains("99"), "{e}");
}

#[test]
fn gmsh_magnetostatics_passes_the_inductance_through() {
    use jouleon_fem2d::magnetostatics::{Coil, CoilPart};
    use jouleon_fem2d::{MaterialId, RegionId};
    let mut regions = vec![material(1, 1.0), material(2, 1.0), material(3, 1.0)];
    regions[1].coil = Some("c".into());
    regions[1].turns = 5.0;
    let imp = jouleon_fem2d::gmsh::parse_msh(STRIP, 1e-3).unwrap();
    let mu_r: Vec<(MaterialId, f64)> = (1..=3).map(|k| (MaterialId(k), 1.0)).collect();
    let coils = vec![Coil {
        parts: vec![CoilPart {
            regions: vec![RegionId(2)],
            turns: 5.0,
            positive: true,
        }],
    }];
    let dirichlet: Vec<RegionId> = (1..=3).map(RegionId).collect();
    for axisymmetric in [false, true] {
        let r = gmsh(
            axisymmetric,
            GmshSolveKind::Magnetostatic,
            regions.clone(),
            vec![],
            FieldQuantityDto::FluxDensity,
        )
        .unwrap();
        let want = if axisymmetric {
            jouleon_fem2d::axisymmetric::axisymmetric_inductance_matrix(
                &jouleon_fem2d::axisymmetric::AxisymmetricProblem {
                    mesh: &imp.mesh,
                    mu_r: &mu_r,
                    coils: &coils,
                    dirichlet: &dirichlet,
                },
            )
            .unwrap()
            .l_h[0][0]
        } else {
            jouleon_fem2d::magnetostatics::inductance_matrix(
                &jouleon_fem2d::magnetostatics::MagnetostaticProblem {
                    mesh: &imp.mesh,
                    mu_r: &mu_r,
                    coils: &coils,
                    dirichlet: &dirichlet,
                },
            )
            .unwrap()
            .l[0][0]
        };
        assert_eq!(r.l_h_per_m, vec![want]);
        assert_eq!(r.coil_names, vec!["c".to_string()]);
        assert_eq!(r.axisymmetric, axisymmetric);
    }
    let e = gmsh(
        false,
        GmshSolveKind::Magnetostatic,
        vec![material(1, 1.0), material(2, 1.0), material(3, 1.0)],
        vec![],
        FieldQuantityDto::FluxDensity,
    )
    .unwrap_err();
    assert!(e.contains("coil"), "{e}");
}

#[test]
fn custom_transient_of_an_axisymmetric_ring_adds_its_current_as_a_signal() {
    // AXI_LOOP with a copper ring that is in no coil: a closed ring (issue #293).
    let model = AXI_LOOP.replace(
        r#""radius": 0.002 }
  ],"#,
        r#""radius": 0.002 },
    { "name": "ring", "material": "cu", "type": "circle", "center": [0.03, 0.0], "radius": 0.002 }
  ],"#,
    );
    assert!(model.contains("\"ring\""));
    let r = field2d_custom_transient_controlled(
        model.clone(),
        None,
        0.0,
        step(3.0),
        limits(),
        &FieldControl::new(),
    )
    .unwrap();
    let signals = r.signals();
    assert_eq!(signals.len(), 5);
    assert_eq!(signals[4].name, "I(ring)");
    assert_eq!(signals[4].unit, "A");
    assert_eq!(signals[4].kind, SignalKind::ElementCurrent);
    // Same run on the core: the last ring current passes through unchanged.
    let b = built(&model);
    let tr = b
        .transient_axisymmetric(&[("loop".to_string(), 0.0)])
        .unwrap();
    let mut dev = jouleon_fem2d::transient::FieldCircuitDevice::new_axisymmetric(
        &tr.problem(b.mesh()),
        &tr.bh,
        0.0,
    )
    .unwrap();
    let rec = jouleon_fem2d::transient::drive(&mut dev, 1e-6, &[vec![3.0], vec![3.0]]).unwrap();
    let want = *rec.ring_currents_a[0].last().unwrap();
    let got = *r
        .decimate(4, 0.0, r.t_end(), 1000)
        .unwrap()
        .y
        .last()
        .unwrap();
    assert!(want < 0.0, "Lenz: the ring opposes the step, {want}");
    assert!((got - want).abs() <= 1e-9 * want.abs(), "{got} vs {want}");
}
