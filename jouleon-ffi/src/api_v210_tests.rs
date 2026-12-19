//! Tests of the v2.10.0 additions (format version 12): the transformer section, the
//! permeability roll-off, c_T(T) and c_th of the inductor, the rainflow hysteresis and the
//! lifetime model of the load profile through the DTOs, the transformer designer calls and the
//! lifetime per mission device. Expected values come from direct calls of `jouleon-io` (the
//! ffi only maps: a bridge call must return the same numbers).

use crate::api::*;
use crate::magnetics::*;
use crate::mission::*;
use crate::transformer::*;
use jouleon_core::losses::{PermeabilityBias, SteinmetzParams, SteinmetzTemperature};
use jouleon_core::mission::LifetimeModel;
use jouleon_io::{CoreMaterial, ProjectDocument, Study};

const INDUCTOR_DESIGN: &str =
    include_str!("../tests/shared/examples/projects/buck-inductor-design.jouleon");
const DRIVE_CYCLE: &str =
    include_str!("../tests/shared/examples/projects/buck-drive-cycle.jouleon");

/// The inductor-design example with every v12 key set: transformer, hysteresis, lifetime,
/// μ(H) roll-off, c_T in the design, c_th, and a load profile so that the mission has an
/// inductor row.
fn v12_document(inline_core: bool) -> ProjectDocument {
    let mut doc = ProjectDocument::from_json(INDUCTOR_DESIGN).unwrap();
    let p = &mut doc.project;
    p.transformer = Some(jouleon_io::example_transformer());
    let mut lp = jouleon_io::ProjectDocument::from_json(DRIVE_CYCLE)
        .unwrap()
        .project
        .load_profile
        .unwrap();
    lp.rainflow_hysteresis = Some(1.5);
    lp.lifetime = Some(LifetimeModel::bayerer(2.0, 10.0, 1200.0, 300e-6));
    p.load_profile = Some(lp);
    let Study::Buck {
        inductor: Some(l), ..
    } = &mut p.study
    else {
        panic!("buck with inductor expected")
    };
    l.thermal.c_th = Some(25.0);
    let d = l.design.as_mut().unwrap();
    d.mu_bias = Some(PermeabilityBias::Rolloff {
        h_half: 4000.0,
        exponent: 2.0,
    });
    d.steinmetz_t = Some(SteinmetzTemperature {
        ct0: 1.5,
        ct1: 0.01,
        ct2: 5e-5,
    });
    if inline_core {
        d.mu_r = Some(2000.0);
        d.b_sat = Some(vec![jouleon_core::losses::BsatPoint {
            t: 25.0,
            b_sat: 0.4,
        }]);
        d.mu_bias = Some(PermeabilityBias::Table {
            h: vec![0.0, 1000.0, 5000.0],
            ratio: vec![1.0, 0.8, 0.4],
        });
        l.core = CoreMaterial::Steinmetz {
            steinmetz: SteinmetzParams {
                k: 2.0,
                alpha: 1.3,
                beta: 2.6,
            },
            fit_range: None,
            steinmetz_t: Some(SteinmetzTemperature {
                ct0: 1.2,
                ct1: 0.005,
                ct2: 2e-5,
            }),
        };
    }
    doc
}

#[test]
fn v12_keys_survive_load_and_save() {
    for inline in [false, true] {
        let doc = v12_document(inline);
        let json = doc.to_json().unwrap();
        let dto = project_file_from_json(json.clone()).unwrap();
        assert!(dto.project.transformer.is_some());
        let lp = dto.project.load_profile.as_ref().unwrap();
        assert_eq!(lp.rainflow_hysteresis, Some(1.5));
        assert_eq!(lp.lifetime.unwrap().kind, LifetimeModelKind::Bayerer);
        assert_eq!(lp.lifetime.unwrap().d_bond, Some(300e-6));
        let ind = dto
            .project
            .study
            .buck
            .as_ref()
            .unwrap()
            .inductor
            .as_ref()
            .unwrap();
        assert_eq!(ind.thermal.c_th, Some(25.0));
        assert!(ind.design.as_ref().unwrap().mu_bias.is_some());
        assert_eq!(ind.core.steinmetz_t.is_some(), inline);
        let back = project_file_to_json(dto.clone()).unwrap();
        assert_eq!(back, json, "inline core: {inline}");
        assert_eq!(ProjectDocument::from_json(&back).unwrap(), doc);
        assert_eq!(project_file_from_json(back).unwrap(), dto);
    }
}

#[test]
fn lesit_defaults_are_the_published_coefficients() {
    let m = lifetime_model_new(LifetimeModelKind::Lesit);
    let LifetimeModel::Lesit { a, alpha, e_a } = LifetimeModel::lesit() else {
        unreachable!()
    };
    assert_eq!((m.a, m.alpha, m.e_a), (Some(a), Some(alpha), Some(e_a)));
    assert_eq!(m.t_on, None);
    let b = lifetime_model_new(LifetimeModelKind::Bayerer);
    assert!(b.a.is_none() && b.t_on.is_some() && b.d_bond.is_some());
}

#[test]
fn inconsistent_variant_fields_are_reported() {
    let mut f = project_file_from_json(v12_document(false).to_json().unwrap()).unwrap();
    let lp = f.project.load_profile.as_mut().unwrap();
    lp.lifetime = Some(LifetimeModelDto {
        kind: LifetimeModelKind::Lesit,
        ..lp.lifetime.unwrap()
    });
    let e = project_file_to_json(f.clone()).unwrap_err();
    assert!(e.contains("load_profile.lifetime"), "{e}");

    let mut f = project_file_from_json(v12_document(false).to_json().unwrap()).unwrap();
    f.project.transformer.as_mut().unwrap().excitation.duty = None;
    let e = project_file_to_json(f).unwrap_err();
    assert!(e.contains("transformer.excitation"), "{e}");

    let mut f = project_file_from_json(v12_document(false).to_json().unwrap()).unwrap();
    let ind = f
        .project
        .study
        .buck
        .as_mut()
        .unwrap()
        .inductor
        .as_mut()
        .unwrap();
    ind.design.as_mut().unwrap().mu_bias.as_mut().unwrap().h = vec![0.0];
    let e = project_file_to_json(f).unwrap_err();
    assert!(e.contains("mu_bias"), "{e}");
}

#[test]
fn transformer_example_and_evaluation_pass_through() {
    let ex = transformer_example();
    assert_eq!(to_io(&ex).unwrap(), jouleon_io::example_transformer());
    assert_eq!(ex.windings.len(), 2);
    assert_eq!(ex.excitation.kind, TransformerExcitationKind::Rectangular);

    let doc = v12_document(false);
    let expected = jouleon_io::evaluate_transformer(&doc).unwrap();
    let file = project_file_from_json(doc.to_json().unwrap()).unwrap();
    let r = transformer_evaluate(file.clone()).unwrap();
    assert_eq!(r.l_m, expected.l_m);
    assert_eq!(r.l_leak, expected.l_leak);
    assert_eq!(r.b_peak, expected.b_peak);
    assert_eq!(r.p_core, expected.p_core);
    assert_eq!(r.p_total, expected.p_total);
    assert_eq!(r.t, expected.t);
    assert_eq!(r.windings.len(), expected.windings.len());
    for (a, b) in r.windings.iter().zip(&expected.windings) {
        assert_eq!(
            (a.p, a.f_r_fundamental, a.r_dc),
            (b.p, b.f_r_fundamental, b.r_dc)
        );
    }
    assert_eq!(r.layers.len(), expected.layers.len());
    assert_eq!(r.layers[0].mmf_outer, expected.layers[0].mmf_outer);
    assert_eq!(r.warnings.len(), expected.warnings.len());

    // A sine excitation maps to the core's Sine variant.
    let mut s = file.clone();
    s.project.transformer.as_mut().unwrap().excitation = TransformerExcitationDto {
        kind: TransformerExcitationKind::Sine,
        f: 50e3,
        v: 30.0,
        i: 3.0,
        duty: None,
    };
    let mut sd = doc.clone();
    sd.project.transformer.as_mut().unwrap().excitation =
        jouleon_core::losses::TransformerExcitation::Sine {
            f: 50e3,
            v_rms: 30.0,
            i_rms: 3.0,
        };
    assert_eq!(
        transformer_evaluate(s).unwrap().p_core,
        jouleon_io::evaluate_transformer(&sd).unwrap().p_core
    );

    // Without a transformer: an error, no panic.
    let mut none = file;
    none.project.transformer = None;
    assert!(transformer_evaluate(none).is_err());
}

#[test]
fn magnetics_result_carries_the_bias_fields() {
    let doc = v12_document(false);
    let expected = jouleon_io::evaluate_magnetics_design(&doc).unwrap();
    let r = magnetics_evaluate(project_file_from_json(doc.to_json().unwrap()).unwrap()).unwrap();
    assert_eq!(r.l_dc, expected.l_dc);
    assert_eq!(r.l_secant, expected.l_secant);
    assert_eq!(r.h_dc, expected.h_dc);
    assert_eq!(r.mu_ratio_peak, expected.mu_ratio_peak);
    assert_eq!(r.k_bias, expected.k_bias);
    assert_eq!(r.c_t, expected.c_t);
    assert!(
        r.mu_ratio_peak < 1.0,
        "roll-off active: {}",
        r.mu_ratio_peak
    );
    assert!(r.c_t != 1.0);
}

#[test]
fn mission_reports_lifetime_per_device_and_the_inductor() {
    let mut doc = v12_document(false);
    doc.project.load_profile.as_mut().unwrap().lifetime = Some(LifetimeModel::lesit());
    let expected = jouleon_io::evaluate_mission(&doc).unwrap();
    let out = mission_run_controlled(
        project_file_from_json(doc.to_json().unwrap()).unwrap(),
        &FieldControl::new(),
        400,
    )
    .unwrap();
    let ids: Vec<&str> = out.devices.iter().map(|d| d.id.as_str()).collect();
    assert_eq!(
        ids,
        expected
            .devices
            .iter()
            .map(String::as_str)
            .collect::<Vec<_>>()
    );
    assert_eq!(ids.last(), Some(&jouleon_io::INDUCTOR_DEVICE));
    for (d, l) in out.devices.iter().zip(&expected.lifetime) {
        match l {
            Some(l) => {
                let got = d.lifetime.unwrap();
                assert_eq!(got.damage, l.damage);
                assert_eq!(got.life, l.life);
                assert_eq!(got.repetitions, l.repetitions);
                assert_eq!(got.cycles, l.cycles);
                assert_eq!(got.cycles_outside_range, l.cycles_outside_range);
            }
            None => assert!(d.lifetime.is_none(), "{}", d.id),
        }
    }
    assert!(out.devices.last().unwrap().lifetime.is_none());
    assert!(out.devices[0].lifetime.is_some());

    // Without a lifetime model no device has one.
    doc.project.load_profile.as_mut().unwrap().lifetime = None;
    let out = mission_run_controlled(
        project_file_from_json(doc.to_json().unwrap()).unwrap(),
        &FieldControl::new(),
        400,
    )
    .unwrap();
    assert!(out.devices.iter().all(|d| d.lifetime.is_none()));
}
