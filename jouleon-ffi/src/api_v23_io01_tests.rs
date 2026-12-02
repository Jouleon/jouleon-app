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
    // Every template is laid out (push-pull, CLLC and bidirectional CLL included); the own
    // circuit stores none.
    for t in [
        Topology::PushPull,
        Topology::Cllc,
        Topology::BidirectionalCll,
    ] {
        assert!(project_new(t).study.schematic.is_some(), "{t:?}");
    }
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
    // Every template has a layout (`every_template_is_laid_out` in jouleon-io); the own
    // circuit is returned unchanged.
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

/// The DAB, full-bridge, flyback, push-pull, CLLC and bidirectional-CLL layouts have a
/// transformer, which the schematic DTO carries (kind `Transformer` / `Transformer3` /
/// `Transformer4`, flat winding parameters): the template
/// project shows its stored schematic, it is lossless through the DTO, and "edit as my own
/// circuit" works for it.
#[test]
fn transformer_templates_show_their_schematic_and_become_circuits() {
    use crate::schematic::{schematic_param_defs, schematic_pin_offsets, SchematicSymbolKind as K};
    let mut with_transformer = 0;
    for t in [
        Topology::Dab,
        Topology::FullBridge,
        Topology::Flyback,
        Topology::PushPull,
        Topology::Cllc,
        Topology::BidirectionalCll,
    ] {
        let file = project_file_new(t);
        let doc = crate::sim::to_document(&file).unwrap();
        let stored = doc.project.study.template_schematic().unwrap();
        let shown = file.project.study.schematic.as_ref().unwrap();
        assert_eq!(&crate::schematic::from_io(stored), shown, "{t:?}");
        assert_eq!(&crate::schematic::to_io(shown).unwrap(), stored, "{t:?}");
        let transformers: Vec<_> = shown
            .symbols
            .iter()
            .filter(|s| matches!(s.kind, K::Transformer | K::Transformer3 | K::Transformer4))
            .collect();
        assert!(!transformers.is_empty(), "{t:?}");
        with_transformer += 1;
        for s in transformers {
            // The pins come from Rust, two per winding; the parameters are defined.
            let windings = match s.kind {
                K::Transformer3 => 3,
                K::Transformer4 => 4,
                _ => 2,
            };
            assert_eq!(schematic_pin_offsets(s.kind).len(), 2 * windings);
            let defs: Vec<String> = schematic_param_defs(s.kind, None)
                .into_iter()
                .map(|d| d.key)
                .collect();
            for p in &s.params {
                assert!(defs.contains(&p.key), "{t:?}: {}", p.key);
            }
            assert!(s
                .params
                .iter()
                .any(|p| p.key == format!("w{windings}_l_leak")));
        }
        if t == Topology::PushPull {
            // Centre-tapped primary and secondary: one transformer with four windings.
            assert!(shown.symbols.iter().any(|s| s.kind == K::Transformer4));
        }
        assert_eq!(
            project_file_refresh_template_schematic(file.clone()).unwrap(),
            file
        );
        let c = project_file_template_to_circuit(file).unwrap();
        project_file_validate(c.clone()).unwrap();
        assert_eq!(
            project_file_from_json(project_file_to_json(c.clone()).unwrap()).unwrap(),
            c
        );
    }
    assert_eq!(with_transformer, 6);
}
