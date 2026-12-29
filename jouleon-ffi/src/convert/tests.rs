//! Tests of the project API: DTO round trip, evaluation and sweep against `jouleon_io`.
//!
//! The expected values are `jouleon_io::evaluate` itself (this layer must not change them)
//! and the v3 example files of `jouleon-io`.

use super::*;
use crate::api::*;

const V3_BUCK: &str = include_str!("../../tests/shared/jouleon-io/data/v3_buck.jouleon");
const V3_HB: &str = include_str!("../../tests/shared/jouleon-io/data/v3_half_bridge.jouleon");
const V3_B6: &str =
    include_str!("../../tests/shared/jouleon-io/data/v3_b6_shared_heatsink.jouleon");
const V2_SHARED: &str =
    include_str!("../../tests/shared/jouleon-io/data/v2_buck_shared_heatsink.jouleon");
const V1_BUCK: &str = include_str!("../../tests/shared/jouleon-io/data/v1_buck.jouleon");

fn examples() -> Vec<(Topology, Project)> {
    [
        (Topology::Buck, V3_BUCK),
        (Topology::HalfBridge, V3_HB),
        (Topology::B6, V3_B6),
    ]
    .into_iter()
    .map(|(t, s)| (t, Project::from_json(s).unwrap()))
    .collect()
}

/// A project with every thermal element: shared heat sink, Cauer override and a device
/// without override (the B6 example has Foster overrides).
fn shared_with_overrides() -> Project {
    let mut p = Project::from_json(V3_BUCK).unwrap();
    p.thermal = ThermalSetup::SharedHeatsink {
        t_ambient: 25.0,
        r_sink_ambient: 0.1 + 0.2, // not exactly representable
        devices: vec![
            HeatsinkMount {
                part: "high_side".into(),
                r_case_sink: 0.2,
                junction_case: Some(JunctionCase::Cauer(Cauer {
                    elements: vec![
                        CauerElement { r: 0.1, c: 0.01 },
                        CauerElement { r: 0.3, c: 1.5 },
                    ],
                })),
            },
            HeatsinkMount {
                part: "low_side".into(),
                r_case_sink: 0.25,
                junction_case: None,
            },
        ],
    };
    p
}

#[test]
fn project_new_matches_the_v3_example_files() {
    for (t, mut expected) in examples() {
        let mut new = to_project(&project_new(t)).unwrap();
        // The new project stores the schematic of its template (V23-IO-01).
        assert!(new.study.template_schematic().is_some(), "{t:?}");
        *new.study.template_schematic_mut().unwrap() = None;
        expected.name = new.name.clone();
        if let ThermalSetup::SharedHeatsink { devices, .. } = &mut expected.thermal {
            // The old B6 file repeats the resistances of its example part. A new B6 leaves them to
            // the library (jouleon-io 3.2.2), so that they follow an exchanged part.
            for d in devices {
                assert!(d.junction_case.take().is_some(), "{t:?}");
            }
        }
        assert_eq!(new, expected, "{t:?}");
    }
}

#[test]
fn dto_round_trip_is_lossless() {
    let mut all: Vec<Project> = examples().into_iter().map(|(_, p)| p).collect();
    all.push(shared_with_overrides());
    all.push(Project::from_json(V2_SHARED).unwrap());
    all.push(Project::from_json(V1_BUCK).unwrap());
    for p in all {
        let dto = from_project(&p);
        assert_eq!(to_project(&dto).unwrap(), p);
        // Through JSON on the API level as well.
        let json = project_to_json(dto.clone()).unwrap();
        assert_eq!(Project::from_json(&json).unwrap(), p);
        assert_eq!(project_from_json(json).unwrap(), dto);
        project_validate(dto).unwrap();
    }
}

#[test]
fn evaluate_equals_jouleon_io_exactly() {
    for (t, p) in examples() {
        let expected = jouleon_io::evaluate(&p).unwrap();
        let b = project_evaluate(from_project(&p), None, None).unwrap();
        assert_eq!(b.total_w, expected.total_loss, "{t:?}");
        assert_eq!(b.t_sink, expected.t_sink);
        assert_eq!(b.efficiency, expected.efficiency);
        assert_eq!(b.devices.len(), expected.devices.len());
        for (d, e) in b.devices.iter().zip(&expected.devices) {
            assert_eq!(d.id, e.part);
            assert_eq!(d.conduction_w, e.conduction);
            assert_eq!(d.switching_w, e.switching);
            assert_eq!(d.reverse_recovery_w, e.reverse_recovery);
            assert_eq!(d.t_j, e.t_j);
            assert_eq!(d.library_id, p.part(&d.id).unwrap().library_id);
        }
    }
    let b6 = project_evaluate(project_new(Topology::B6), None, None).unwrap();
    assert_eq!(b6.devices.len(), 12);
    assert_eq!(b6.devices[0].role, "igbt_a_upper");
    assert_eq!(b6.devices[0].kind, DeviceKind::Igbt);
    assert_eq!(b6.devices[11].role, "diode_c_lower");
    assert_eq!(b6.devices[11].kind, DeviceKind::Diode);
    assert!(b6.t_sink.is_some());
    let buck = project_evaluate(project_new(Topology::Buck), None, None).unwrap();
    assert_eq!(buck.devices[1].role, "low_side");
    assert_eq!(buck.t_sink, None);
}

#[test]
fn sweep_endpoints_equal_single_evaluates() {
    let cases = [
        (Topology::Buck, SweepParam::LoadCurrent, 5.0, 25.0),
        (Topology::Buck, SweepParam::AmbientTemperature, 0.0, 60.0),
        (
            Topology::HalfBridge,
            SweepParam::SwitchingFrequency,
            20e3,
            100e3,
        ),
        (Topology::HalfBridge, SweepParam::InputVoltage, 600.0, 900.0),
        (Topology::B6, SweepParam::LoadCurrent, 10.0, 100.0),
        (Topology::B6, SweepParam::PowerFactor, -0.5, 1.0),
        // The v2.3.0 templates: parameters the registry links to a project parameter.
        (Topology::Dab, SweepParam::PhaseShift, 0.1, 0.5),
        (Topology::Dab, SweepParam::TurnsRatio, 1.5, 2.5),
        (Topology::Dab, SweepParam::SeriesInductance, 40e-6, 80e-6),
        (Topology::Boost, SweepParam::LoadCurrent, 1.0, 5.0),
        (
            Topology::FullBridge,
            SweepParam::SeriesInductance,
            2e-6,
            8e-6,
        ),
        (
            Topology::Flyback,
            SweepParam::MagnetizingInductance,
            80e-6,
            150e-6,
        ),
    ];
    for (t, param, from, to) in cases {
        let dto = project_new(t);
        let pts = project_sweep(dto.clone(), param, from, to, 7, None).unwrap();
        assert_eq!(pts.len(), 7);
        assert_eq!((pts[0].value, pts[6].value), (from, to));
        assert!(pts.windows(2).all(|w| w[1].value > w[0].value));
        let base = to_project(&dto).unwrap();
        for (pt, x) in [(&pts[0], from), (&pts[6], to)] {
            let p = with_param(&base, param, x).unwrap();
            let single = project_evaluate(from_project(&p), None, None).unwrap();
            assert_eq!(pt.balance.as_ref(), Some(&single), "{t:?} {param:?} {x}");
            assert_eq!(pt.error, None);
        }
    }
    let one = project_sweep(
        project_new(Topology::Buck),
        SweepParam::LoadCurrent,
        3.0,
        9.0,
        1,
        None,
    )
    .unwrap();
    assert_eq!(one.len(), 1);
    assert_eq!(one[0].value, 3.0);
}

#[test]
fn sweep_parameter_mapping() {
    let p = with_param(
        &default_project(Topology::Buck),
        SweepParam::InputVoltage,
        60.0,
    );
    match p.unwrap().study {
        Study::Buck {
            operating_point, ..
        } => assert_eq!(operating_point.v_in, 60.0),
        _ => unreachable!(),
    }
    let p = with_param(
        &default_project(Topology::B6),
        SweepParam::ModulationIndex,
        0.5,
    );
    match p.unwrap().study {
        Study::B6 {
            operating_point, ..
        } => assert_eq!(operating_point.m, 0.5),
        _ => unreachable!(),
    }
}

#[test]
fn bad_input_gives_err() {
    assert!(project_from_json("not json".into()).is_err());
    assert!(project_from_json("{\"format_version\": 99}".into()).is_err());

    let mut d = project_new(Topology::Buck);
    d.study.topology = Topology::B6;
    assert!(project_validate(d.clone()).is_err());
    assert!(project_to_json(d.clone()).is_err());
    assert!(project_evaluate(d, None, None).is_err());

    let mut d = project_new(Topology::Buck);
    d.thermal.r_sink_ambient = Some(0.5);
    assert!(project_validate(d).is_err());
    let mut d = project_new(Topology::B6);
    d.thermal.r_sink_ambient = None;
    assert!(project_validate(d).is_err());

    let mut d = project_new(Topology::B6);
    d.study.b6.as_mut().unwrap().igbts.pop();
    assert!(project_validate(d).is_err());

    let mut d = from_project(&Project::from_json(V3_B6).unwrap());
    assert!(project_validate(d.clone()).is_ok());
    d.thermal.devices[0].junction_case.as_mut().unwrap().cauer =
        vec![CauerElementDto { r: 1.0, c: 1.0 }];
    assert!(project_validate(d).is_err());

    let mut d = project_new(Topology::Buck);
    d.parts[0].id = "renamed".into();
    assert!(project_validate(d.clone()).is_err());
    assert!(project_sweep(d, SweepParam::LoadCurrent, 0.0, 1.0, 3, None).is_err());

    let mut d = project_new(Topology::Buck);
    d.study.buck.as_mut().unwrap().f_sw = f64::NAN;
    assert!(project_to_json(d).is_err());

    let mut d = project_new(Topology::Buck);
    d.parts[0].library_id = "no-such-part".into();
    assert!(project_validate(d.clone()).is_ok());
    assert!(project_evaluate(d, None, None).is_err());

    let mut d = project_new(Topology::HalfBridge);
    d.study.half_bridge.as_mut().unwrap().v_out = 900.0;
    assert!(project_evaluate(d, None, None).is_err());

    let buck = project_new(Topology::Buck);
    let sweep = |param, from, to, n| project_sweep(buck.clone(), param, from, to, n, None);
    assert!(sweep(SweepParam::LoadCurrent, 0.0, 1.0, 0).is_err());
    assert!(sweep(SweepParam::LoadCurrent, 0.0, 1.0, 10_001).is_err());
    assert!(sweep(SweepParam::LoadCurrent, f64::NAN, 1.0, 3).is_err());
    assert!(sweep(SweepParam::LoadCurrent, 0.0, f64::INFINITY, 3).is_err());
    assert!(sweep(SweepParam::ModulationIndex, 0.1, 1.0, 3).is_err());
    let b6 = project_new(Topology::B6);
    assert!(project_sweep(b6, SweepParam::RippleCurrent, 0.0, 1.0, 3, None).is_err());

    // A point outside the core's valid range (v_out > v_in) fails alone; the others evaluate.
    let pts = sweep(SweepParam::OutputVoltage, 12.0, 60.0, 2).unwrap();
    assert!(pts[0].balance.is_some() && pts[0].error.is_none());
    assert!(pts[1].balance.is_none() && pts[1].error.is_some());
}

#[test]
fn list_components_has_every_kind() {
    let c = list_components();
    for kind in [
        DeviceKind::Mosfet,
        DeviceKind::Igbt,
        DeviceKind::Diode,
        DeviceKind::Thyristor,
    ] {
        assert!(c.iter().any(|x| x.kind == kind), "{kind:?}");
    }
    let has = |id: &str, kind| c.iter().any(|x| x.id == id && x.kind == kind);
    assert!(has("example-si-100v", DeviceKind::Mosfet));
    assert!(has("example-igbt-1200v", DeviceKind::Igbt));
    assert!(has("example-igbt-1200v", DeviceKind::Diode));
}
