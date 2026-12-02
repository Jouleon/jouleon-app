//! Tests of the V23-IO-01 additions to [`crate::api`]: the stored schematic of the buck, half
//! bridge and B6 template projects, its refresh and "edit as my own circuit". Expected values
//! come from direct calls of `jouleon-io` (the ffi only maps).

use crate::api::*;

const TEMPLATES: [Topology; 3] = [Topology::Buck, Topology::HalfBridge, Topology::B6];

#[test]
fn new_template_projects_store_their_schematic() {
    for t in TEMPLATES {
        let dto = project_new(t);
        let s = dto
            .study
            .schematic
            .as_ref()
            .unwrap_or_else(|| panic!("{t:?}"));
        assert!(!s.symbols.is_empty());
        // It is what `project_template_schematic` lays out, and it survives the file.
        assert_eq!(
            &project_template_schematic(dto.clone()).unwrap(),
            s,
            "{t:?}"
        );
        let back = project_from_json(project_to_json(dto.clone()).unwrap()).unwrap();
        assert_eq!(back, dto);
    }
    // No layout yet: none stored.
    assert!(project_new(Topology::PushPull).study.schematic.is_none());
    assert!(project_new(Topology::Circuit).study.schematic.is_none());
}

#[test]
fn refresh_follows_the_operating_point_and_the_simulation() {
    let mut file = project_file_new(Topology::Buck);
    let first = file.project.study.schematic.clone().unwrap();
    // Unchanged inputs: unchanged schematic.
    let again = project_file_refresh_template_schematic(file.clone()).unwrap();
    assert_eq!(again, file);
    file.project.study.buck.as_mut().unwrap().f_sw = 100e3;
    file.simulation.c_out = Some(22e-6);
    // The stored schematic is stale until it is refreshed.
    assert_eq!(file.project.study.schematic.as_ref(), Some(&first));
    let fresh = project_file_refresh_template_schematic(file.clone()).unwrap();
    assert_ne!(fresh.project.study.schematic.as_ref(), Some(&first));
    // Same as the io function on the converted project.
    let mut p = crate::sim::to_document(&file).unwrap();
    p.refresh_template_schematic().unwrap();
    assert_eq!(
        fresh.project.study.schematic,
        crate::sim::from_document(&p)
            .unwrap()
            .project
            .study
            .schematic
    );
    // Only the schematic changed.
    let mut rest = fresh.clone();
    rest.project.study.schematic = file.project.study.schematic.clone();
    assert_eq!(rest, file);
    // A template without a layout, and the own circuit.
    let e =
        project_file_refresh_template_schematic(project_file_new(Topology::PushPull)).unwrap_err();
    assert!(e.contains("not supported"), "{e}");
    let c = project_file_new(Topology::Circuit);
    assert_eq!(
        project_file_refresh_template_schematic(c.clone()).unwrap(),
        c
    );
}

#[test]
fn template_project_becomes_an_own_circuit_project() {
    for t in TEMPLATES {
        let file = project_file_new(t);
        let c = project_file_template_to_circuit(file.clone()).unwrap();
        assert_eq!(c.project.study.topology, Topology::Circuit);
        let study = c.project.study.circuit.as_ref().unwrap();
        assert_eq!(
            Some(&study.schematic),
            file.project.study.schematic.as_ref(),
            "{t:?}"
        );
        assert!(c.project.study.buck.is_none() && c.project.study.schematic.is_none());
        // The parts the schematic uses stay and resolve; the file is valid and round-trips.
        for s in &study.schematic.symbols {
            if !s.part.is_empty() {
                assert!(c.project.parts.iter().any(|p| p.id == s.part), "{t:?}");
            }
        }
        project_file_validate(c.clone()).unwrap();
        let json = project_file_to_json(c.clone()).unwrap();
        assert_eq!(project_file_from_json(json).unwrap(), c);
    }
    let e = project_file_template_to_circuit(project_file_new(Topology::Circuit)).unwrap_err();
    assert!(e.contains("own-circuit"), "{e}");
}

/// The DAB, full-bridge, flyback and resonant layouts have a transformer, which the schematic DTO cannot
/// carry yet: the io project stores it, the DTO leaves it out, and "edit as my own circuit"
/// says so instead of building a circuit the app cannot show.
#[test]
fn transformer_templates_keep_their_schematic_out_of_the_bridge() {
    for t in [
        Topology::Dab,
        Topology::FullBridge,
        Topology::Flyback,
        Topology::Cllc,
        Topology::BidirectionalCll,
    ] {
        let file = project_file_new(t);
        let doc = crate::sim::to_document(&file).unwrap();
        let mut stored = doc.clone();
        stored.refresh_template_schematic().unwrap();
        assert!(stored.project.study.template_schematic().is_some(), "{t:?}");
        assert!(file.project.study.schematic.is_none(), "{t:?}");
        assert_eq!(
            project_file_refresh_template_schematic(file.clone()).unwrap(),
            file
        );
        let e = project_file_template_to_circuit(file).unwrap_err();
        assert!(e.contains("transformer"), "{t:?}: {e}");
    }
}
