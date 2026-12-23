//! Tests of the V23-INT-01 additions to [`crate::api`]: the template registry, the generic
//! template studies of format v11 and the stored template schematic. Expected values come
//! from direct calls of `jouleon-io` (the ffi only maps).

use crate::api::*;

const V11_DAB: &str = include_str!("../tests/shared/jouleon-io/data/v11_dab.jouleon");
const V11_BUCK: &str = include_str!("../tests/shared/jouleon-io/data/v11_buck_schematic.jouleon");

#[test]
fn registry_lists_every_template_topology() {
    let r = template_registry();
    assert_eq!(r.len(), jouleon_io::templates().len());
    for (dto, info) in r.iter().zip(jouleon_io::templates()) {
        assert_eq!(dto.key, info.key);
        assert_eq!(dto.parameters.len(), info.parameters.len());
        assert_eq!(dto.roles.len(), info.roles.len());
        assert_eq!(converter_template_info(dto.topology).as_ref(), Some(dto));
        // Every v2.3.0 template has its model (V23-CORE-02 … 06): no task is open.
        assert!(dto.implemented, "{}", dto.key);
        assert_eq!(dto.task, None, "{}", dto.key);
    }
    assert_eq!(converter_template_info(Topology::Circuit), None);
    let dab = converter_template_info(Topology::Dab).unwrap();
    let phi = dab
        .parameters
        .iter()
        .find(|p| p.key == "phase_shift")
        .unwrap();
    assert_eq!(phi.unit, "rad");
    assert_eq!(phi.label_key, "template.dab.phase_shift");
    assert_eq!(
        phi.parameter,
        Some(crate::params::ProjectParameterDto::PhaseShift)
    );
    assert_eq!(dab.group, TemplateGroupDto::Isolated);
    assert_eq!(dab.roles[0].count, 4);
}

/// The registry defaults of buck, half bridge and B6 are the values of the hand-written
/// default projects of the app (`project_new`).
#[test]
fn registry_defaults_match_the_default_projects() {
    for t in [Topology::Buck, Topology::HalfBridge, Topology::B6] {
        let p = crate::convert::to_project(&project_new(t)).unwrap();
        let info = converter_template_info(t).unwrap();
        for prm in &info.parameters {
            assert_eq!(
                jouleon_io::template_value(&p.study, &prm.key),
                prm.default_value,
                "{t:?}.{}",
                prm.key
            );
        }
        for (role, ids) in jouleon_io::template_parts(&p.study) {
            let r = info.roles.iter().find(|r| r.key == role).unwrap();
            assert_eq!(ids.len(), r.count as usize, "{t:?}.{role}");
            for id in ids {
                let part = p.part(&id).unwrap();
                assert_eq!(part.library_id, r.default_library_id, "{t:?}.{role}");
            }
        }
    }
}

#[test]
fn template_projects_round_trip_through_the_dto() {
    for t in template_registry().into_iter().map(|i| i.topology) {
        let dto = project_new(t);
        assert_eq!(dto.study.topology, t);
        let info = converter_template_info(t).unwrap();
        if matches!(t, Topology::Buck | Topology::HalfBridge | Topology::B6) {
            assert!(dto.study.template.is_none(), "{t:?}");
        } else {
            let tpl = dto.study.template.as_ref().unwrap();
            assert!(dto.study.buck.is_none() && dto.study.circuit.is_none());
            assert_eq!(
                tpl.values.len() + tpl.choices.len(),
                info.parameters.len(),
                "{t:?}"
            );
        }
        // DTO → project → DTO is lossless, and the file round trip too.
        let p = crate::convert::to_project(&dto).unwrap();
        assert_eq!(crate::convert::from_project(&p), dto, "{t:?}");
        let json = project_to_json(dto.clone()).unwrap();
        assert_eq!(project_from_json(json).unwrap(), dto, "{t:?}");
        assert!(project_validate(dto.clone()).is_ok(), "{t:?}");
    }
    let file = project_file_from_json(V11_DAB.into()).unwrap();
    // Saving writes the current format; migration v11 → v14 changes nothing but the version.
    assert_eq!(
        project_file_to_json(file).unwrap(),
        V11_DAB.replacen("\"format_version\": 11,", "\"format_version\": 14,", 1)
    );
}

/// The DAB (V23-CORE-03) evaluates through the generic template DTO and has its schematic.
#[test]
fn dab_runs_and_has_a_schematic() {
    let run = project_run(project_file_new(Topology::Dab)).unwrap();
    let doc = crate::sim::to_document(&project_file_new(Topology::Dab)).unwrap();
    let expected = jouleon_io::evaluate_document(&doc).unwrap();
    assert_eq!(run.balance.total_w, expected.total_loss);
    assert_eq!(run.balance.devices.len(), 8);
    assert_eq!(run.balance.devices[4].role, "secondary_a_upper");
    assert!(project_template_schematic(project_new(Topology::Dab)).is_ok());
}

/// The resonant converters (V23-CORE-06) evaluate through the generic template DTO and have
/// their schematics.
#[test]
fn resonant_converters_run_and_have_a_schematic() {
    for t in [Topology::Cllc, Topology::BidirectionalCll] {
        let run = project_run(project_file_new(t)).unwrap();
        let doc = crate::sim::to_document(&project_file_new(t)).unwrap();
        let expected = jouleon_io::evaluate_document(&doc).unwrap();
        assert_eq!(run.balance.total_w, expected.total_loss);
        assert_eq!(run.balance.devices.len(), 8);
        assert_eq!(run.balance.devices[4].role, "secondary_a_upper");
        assert!(project_template_schematic(project_new(t)).is_ok());
    }
}

#[test]
fn template_dto_edits_and_mismatches() {
    let mut dto = project_new(Topology::Dab);
    let tpl = dto.study.template.as_mut().unwrap();
    tpl.values = vec![TemplateValueDto {
        key: "phase_shift".into(),
        value: Some(-0.2),
    }];
    tpl.parts.clear();
    let p = crate::convert::to_project(&dto).unwrap();
    assert_eq!(
        jouleon_io::template_value(&p.study, "phase_shift"),
        Some(-0.2)
    );
    // Unknown key, a buck field set on a DAB, a template field on a buck.
    let mut bad = dto.clone();
    bad.study.template.as_mut().unwrap().values[0].key = "duty".into();
    assert!(crate::convert::to_project(&bad).is_err());
    let mut bad = dto.clone();
    bad.study.buck = project_new(Topology::Buck).study.buck;
    assert!(crate::convert::to_project(&bad).is_err());
    let mut bad = project_new(Topology::Buck);
    bad.study.template = dto.study.template.clone();
    assert!(crate::convert::to_project(&bad).is_err());
}

#[test]
fn stored_schematic_survives_the_dto() {
    let dto = project_from_json(V11_BUCK.into()).unwrap();
    assert_eq!(dto.study.topology, Topology::Buck);
    assert!(dto.study.schematic.is_some());
    let json = project_to_json(dto.clone()).unwrap();
    assert_eq!(
        json,
        jouleon_io::ProjectDocument::from_json(V11_BUCK)
            .unwrap()
            .to_json()
            .unwrap()
    );
    // An own-circuit study keeps its schematic in `circuit`, not in `schematic`.
    let mut c = project_new(Topology::Circuit);
    c.study.schematic = dto.study.schematic.clone();
    assert!(crate::convert::to_project(&c).is_err());
}

/// The power `direction` of the resonant templates is an enum parameter: the registry lists
/// its choices, the study DTO carries the chosen one, and an unknown value is an error.
#[test]
fn enum_parameter_direction_round_trips() {
    for t in [Topology::Cllc, Topology::BidirectionalCll] {
        let info = converter_template_info(t).unwrap();
        let p = info
            .parameters
            .iter()
            .find(|p| p.key == "direction")
            .unwrap();
        assert_eq!(p.unit, "");
        assert_eq!(p.default_value, None);
        assert_eq!(p.default_choice.as_deref(), Some("forward"));
        let keys: Vec<&str> = p.choices.iter().map(|c| c.key.as_str()).collect();
        assert_eq!(keys, ["forward", "reverse"]);
        assert_eq!(
            p.choices[1].label_key,
            format!("template.{}.direction.reverse", info.key)
        );

        let mut dto = project_new(t);
        let tpl = dto.study.template.as_mut().unwrap();
        // Numeric values do not list the enum parameter.
        assert!(tpl.values.iter().all(|v| v.key != "direction"));
        assert_eq!(tpl.choices.len(), 1);
        assert_eq!(tpl.choices[0].choice, "forward");
        tpl.choices[0].choice = "reverse".into();
        let io = crate::convert::to_project(&dto).unwrap();
        assert_eq!(
            jouleon_io::template_choice(&io.study, "direction"),
            Some("reverse")
        );
        assert_eq!(crate::convert::from_project(&io), dto);
        assert_eq!(
            project_from_json(project_to_json(dto.clone()).unwrap()).unwrap(),
            dto
        );
        // The file stores it only when it is not the default.
        assert!(project_to_json(dto.clone())
            .unwrap()
            .contains("\"direction\": \"reverse\""));
        assert!(!project_to_json(project_new(t))
            .unwrap()
            .contains("\"direction\":"));

        dto.study.template.as_mut().unwrap().choices[0].choice = "sideways".into();
        assert!(crate::convert::to_project(&dto).is_err());
    }
}

/// The RCD clamp of a flyback is a row of its own: devices, inductor and clamp add up to the
/// total (and to the io result, which the ffi only maps); no other study has a clamp.
#[test]
fn flyback_clamp_loss_completes_the_balance() {
    let file = project_file_new(Topology::Flyback);
    let run = project_run(file.clone()).unwrap();
    let doc = crate::sim::to_document(&file).unwrap();
    let expected = jouleon_io::evaluate_document(&doc).unwrap();
    let clamp = run.balance.clamp_w.expect("flyback clamp loss");
    assert_eq!(Some(clamp), expected.clamp_loss);
    assert!(clamp > 0.0);
    let rows: f64 = run.balance.devices.iter().map(|d| d.total_w).sum::<f64>()
        + run.balance.inductor.as_ref().map_or(0.0, |i| i.total_w)
        + clamp;
    assert!((rows - run.balance.total_w).abs() <= 1e-9 * run.balance.total_w);
    for t in [Topology::Buck, Topology::Dab, Topology::Boost] {
        assert_eq!(
            project_run(project_file_new(t)).unwrap().balance.clamp_w,
            None
        );
    }
}
