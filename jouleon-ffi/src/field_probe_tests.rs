//! Tests of [`crate::field_probe`] (field probe of the 2D field results, v2.14.0), called with
//! the inputs the app uses. Expected values are closed forms, independent of the solver:
//! Ampère's law B = μ0·I/(2π·r) outside a round conductor, the coaxial capacitor
//! φ = V·ln(b/r)/ln(b/a), E = V/(r·ln(b/a)), and the uniform field V/d between parallel plates.

use std::f64::consts::PI;

use crate::api::*;
use crate::field_probe::*;

const MU0: f64 = 1.256_637_062_12e-6;

fn rel(a: f64, b: f64) -> f64 {
    (a / b - 1.0).abs()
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
        fineness: 1.0,
    }
}

#[test]
fn eddy_template_probe_gives_amperes_law_outside_the_wire() {
    // The whole loop current flows inside r = 1 mm, so by Ampère's law the peak field between
    // the wire and the return conductor is |B̂| = μ0·Î/(2π·r) at any frequency.
    let i = 2.0;
    let c = FieldControl::new();
    let s = field2d_probe_eddy_template(wire(), 10e3, i, 0, &c).unwrap();
    assert_eq!(s.kind(), FieldProbeKind::EddyCurrent);
    for (r, angle) in [(2e-3, 0.3), (3e-3, 1.9), (4e-3, 4.0)] {
        let p = s.probe(r * f64::cos(angle), r * f64::sin(angle)).unwrap();
        let exact = MU0 * i / (2.0 * PI * r);
        // Probe accuracy of the recovered gradient at the default mesh: well below 1 % away
        // from the conductor surface (jouleon_fem2d::probe module documentation).
        assert!(
            rel(p.field_abs, exact) < 0.01,
            "r {r}: {} vs {exact}",
            p.field_abs
        );
        assert_eq!(p.kind, FieldProbeKind::EddyCurrent);
        assert!(p.potential_im.is_some() && p.field_x_im.is_some() && p.field_y_im.is_some());
        assert_eq!(p.region_name, None);
        // B is azimuthal: B·r̂ = 0 (relative to |B|).
        let radial = (p.field_x * angle.cos() + p.field_y * angle.sin()).abs();
        assert!(radial < 0.01 * p.field_abs, "radial {radial}");
    }
    // A point outside the model is an error, not a value.
    assert!(s.probe(1.0, 1.0).is_err());
    assert!(s.probe(f64::NAN, 0.0).is_err());
}

#[test]
fn coax_template_probe_matches_the_coaxial_capacitor() {
    let (a, b, v) = (1e-3_f64, 3e-3_f64, 10.0);
    let t = ElectrostaticTemplateDto {
        kind: ElectrostaticTemplateKind::Coax,
        r_inner: Some(a),
        r_outer: Some(b),
        width: None,
        height: None,
        eps_r: 2.0,
        fineness: 1.0,
    };
    let c = FieldControl::new();
    let s = field2d_probe_electrostatic_template(t, v, 1, &c).unwrap();
    assert_eq!(s.kind(), FieldProbeKind::Electrostatic);
    for r in [1.5e-3, 2e-3, 2.5e-3] {
        let p = s.probe(0.0, r).unwrap();
        let ln = (b / a).ln();
        let e = v / (r * ln);
        let phi = v * (b / r).ln() / ln;
        // E within 2 % next to the inner conductor at the default mesh, the potential within
        // 0.35 % of V (jouleon_fem2d::probe module documentation); one refinement here.
        assert!(
            rel(p.field_abs, e) < 0.02,
            "r {r}: |E| {} vs {e}",
            p.field_abs
        );
        assert!(
            (p.potential - phi).abs() < 0.005 * v,
            "r {r}: φ {}",
            p.potential
        );
        // E points outward (+y here).
        assert!(p.field_y > 0.0 && p.field_x.abs() < 0.02 * e);
    }
}

#[test]
fn microstrip_template_probe_gives_the_strip_potential_on_the_strip() {
    let t = ElectrostaticTemplateDto {
        kind: ElectrostaticTemplateKind::Microstrip,
        r_inner: None,
        r_outer: None,
        width: Some(2e-3),
        height: Some(1e-3),
        eps_r: 4.0,
        fineness: 1.0,
    };
    let s = field2d_probe_electrostatic_template(t, 3.0, 0, &FieldControl::new()).unwrap();
    // On the strip (y = h, |x| < w/2) φ is the strip voltage; at the ground plane 0 V
    // (Dirichlet values, interpolated exactly by P1).
    let on = s.probe(0.2e-3, 1e-3).unwrap();
    assert!((on.potential - 3.0).abs() < 1e-9, "{}", on.potential);
    let gnd = s.probe(0.5e-3, 0.0).unwrap();
    assert!(gnd.potential.abs() < 1e-9, "{}", gnd.potential);
}

/// A coax as the geometry editor writes it (as `api_v12_tests`).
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

fn solve(kind: CustomSolveKind) -> CustomSolveDto {
    CustomSolveDto {
        kind,
        coil: None,
        f_hz: Some(1e3),
        current_peak: 3.0,
        quantity: FieldQuantityDto::FluxDensity,
        bh_currents: Vec::new(),
    }
}

#[test]
fn custom_coax_probe_matches_amperes_law_and_the_capacitor() {
    let c = FieldControl::new();
    let r = 2e-3;
    // F2 with 3 A in the inner conductor: B = μ0·I/(2π·r) in the dielectric.
    let s = field2d_probe_custom(COAX.into(), solve(CustomSolveKind::Magnetostatic), &c).unwrap();
    assert_eq!(s.kind(), FieldProbeKind::Magnetostatic);
    let p = s.probe(r, 0.0).unwrap();
    let exact = MU0 * 3.0 / (2.0 * PI * r);
    assert!(
        rel(p.field_abs, exact) < 0.01,
        "|B| {} vs {exact}",
        p.field_abs
    );
    assert_eq!(p.region_name.as_deref(), Some("dielectric"));
    assert_eq!(p.material.as_deref(), Some("ptfe"));
    assert!(p.potential_im.is_none());
    // F3: the same Ampère field (peak), whatever the current distribution in the copper.
    let s = field2d_probe_custom(COAX.into(), solve(CustomSolveKind::EddyCurrent), &c).unwrap();
    let p = s.probe(0.0, r).unwrap();
    assert!(
        rel(p.field_abs, exact) < 0.01,
        "|B̂| {} vs {exact}",
        p.field_abs
    );
    // F4 with the core at 1 V: E = V/(r·ln(b/a)).
    let s = field2d_probe_custom(COAX.into(), solve(CustomSolveKind::Electrostatic), &c).unwrap();
    assert_eq!(s.kind(), FieldProbeKind::Electrostatic);
    let p = s.probe(-r, 0.0).unwrap();
    let e = 1.0 / (r * (3.3_f64 / 1.0).ln());
    assert!(rel(p.field_abs, e) < 0.02, "|E| {} vs {e}", p.field_abs);
    assert!(p.field_x < 0.0);
    // Inside the core: its potential.
    let p = s.probe(0.0, 0.0).unwrap();
    assert!((p.potential - 1.0).abs() < 1e-9);
    assert_eq!(p.region_name.as_deref(), Some("inner"));
    // No probe in the core for heat conduction.
    let e = field2d_probe_custom(COAX.into(), solve(CustomSolveKind::Thermal), &c)
        .err()
        .unwrap();
    assert!(e.contains("does not support heat conduction"), "{e}");
}

#[test]
fn cancelled_control_stops_the_session_solve() {
    let c = FieldControl::new();
    c.cancel();
    let e = field2d_probe_custom(COAX.into(), solve(CustomSolveKind::Magnetostatic), &c)
        .err()
        .unwrap();
    assert_eq!(e, "cancelled by the caller");
}

/// Three unit squares side by side (MSH 2.2, as `api_v12_tests`): "left" x ∈ [0, 1], "gap"
/// [1, 2], "right" [2, 3] (m).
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
fn gmsh_plates_probe_gives_the_uniform_field() {
    let setup = |id, role, voltage| GmshRegionSetupDto {
        id,
        role,
        eps_r: 4.0,
        voltage,
    };
    let regions = vec![
        setup(1, GmshRegionRole::Electrode, 5.0),
        setup(2, GmshRegionRole::Dielectric, 0.0),
        setup(3, GmshRegionRole::Ground, 0.0),
    ];
    let s = field2d_probe_gmsh_electrostatic(PLATES.into(), 1.0, regions, &FieldControl::new())
        .unwrap();
    // Plates at x = 1 m (5 V) and x = 2 m (0 V): φ = 5 V·(2 − x)/1 m, E = (5 V/m, 0).
    let p = s.probe(1.5, 0.5).unwrap();
    assert!((p.potential - 2.5).abs() < 1e-9, "{}", p.potential);
    assert!((p.field_x - 5.0).abs() < 1e-9 && p.field_y.abs() < 1e-9);
    assert!((p.field_abs - 5.0).abs() < 1e-9);
    assert_eq!(p.region, 2);
    assert_eq!(p.region_name.as_deref(), Some("gap"));
    assert!(s.probe(4.0, 0.5).is_err());
    // F6 and axisymmetric F2 have no probe.
    let e = field2d_probe_gmsh(
        PLATES.into(),
        1.0,
        false,
        GmshSolveKind::Thermal,
        Vec::new(),
        1.0,
        &FieldControl::new(),
    )
    .err()
    .unwrap();
    assert!(e.contains("heat conduction"), "{e}");
}
