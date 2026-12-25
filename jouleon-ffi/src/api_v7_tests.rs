//! Tests of the V1-APP-01 additions to [`crate::api`]: project format 7 with embedded
//! components, the part choices of the editor and the "newer Jouleon" check. Expected values
//! come from direct calls of `jouleon-io` / `jouleon-library` (the ffi only maps).

use crate::api::*;

const USER_COMPONENT: &str =
    include_str!("../tests/shared/examples/projects/user-component.jouleon");

/// Id of the component embedded in `examples/projects/user-component.jouleon`.
const EMBEDDED_ID: &str = "example-user-si-100v";

/// A user library file holding exactly the components of the example project.
fn user_library() -> String {
    let doc = jouleon_io::ProjectDocument::from_json(USER_COMPONENT).unwrap();
    jouleon_library::write_library(&doc.components).unwrap()
}

#[test]
fn v7_file_round_trips_byte_identical_with_its_components() {
    let dto = project_file_from_json(USER_COMPONENT.into()).unwrap();
    assert!(!dto.project.components_json.is_empty());
    let json = project_file_to_json(dto.clone()).unwrap();
    // Canonical writer: reading a Jouleon-written file and writing it again is byte-identical.
    let expected = jouleon_io::ProjectDocument::from_json(USER_COMPONENT)
        .unwrap()
        .to_json()
        .unwrap();
    assert_eq!(json, expected);
    assert_eq!(project_file_from_json(json).unwrap(), dto);
    assert!(project_file_validate(dto.clone()).is_ok());
    // The project-only calls keep the components too.
    let p = project_from_json(USER_COMPONENT.into()).unwrap();
    assert_eq!(p.components_json, dto.project.components_json);
    assert!(project_validate(p).is_ok());
}

#[test]
fn v7_run_equals_io_evaluate_document() {
    let dto = project_file_from_json(USER_COMPONENT.into()).unwrap();
    let doc = jouleon_io::ProjectDocument::from_json(USER_COMPONENT).unwrap();
    let expected = jouleon_io::evaluate_document(&doc).unwrap();
    let run = project_run(dto.clone()).unwrap();
    assert_eq!(run.balance.total_w, expected.total_loss);
    for (d, e) in run.balance.devices.iter().zip(&expected.devices) {
        assert_eq!((d.id.as_str(), d.t_j), (e.part.as_str(), e.t_j));
    }
    assert_eq!(run.balance.devices[0].library_id, EMBEDDED_ID);
    assert_eq!(
        project_evaluate(dto.project.clone(), None, None).unwrap(),
        run.balance
    );
    // The sweep resolves the embedded component at every point.
    let pts = project_sweep(dto.project, SweepParam::LoadCurrent, 20.0, 20.0, 1, None).unwrap();
    assert_eq!(
        pts[0].balance.as_ref().unwrap().total_w,
        expected.total_loss
    );
}

#[test]
fn embedded_component_equals_builtin_with_same_values() {
    // The example embeds a copy of the values of `example-si-100v` (examples/projects/README.md);
    // evaluated with the built-in part instead, the losses are the same.
    let dto = project_file_from_json(USER_COMPONENT.into()).unwrap();
    let mut builtin = dto.clone();
    builtin.project.parts[0].library_id = "example-si-100v".into();
    builtin.project.components_json = String::new();
    let a = project_run(dto).unwrap().balance;
    let b = project_run(builtin).unwrap().balance;
    assert_eq!(a.total_w, b.total_w);
}

#[test]
fn project_components_lists_the_embedded_records() {
    let dto = project_file_from_json(USER_COMPONENT.into()).unwrap();
    let c = project_components(dto.project).unwrap();
    assert_eq!(c.len(), 1);
    assert_eq!(c[0].id, EMBEDDED_ID);
    assert_eq!(c[0].origin, ComponentOriginDto::Project);
    assert_eq!(c[0].kind, DeviceKind::Mosfet);
    let none = project_components(project_new(Topology::Buck)).unwrap();
    assert!(none.is_empty());
    let mut bad = project_new(Topology::Buck);
    bad.components_json = "{".into();
    assert!(project_components(bad.clone()).is_err());
    assert!(project_validate(bad).is_err());
}

#[test]
fn embed_copies_a_user_record_and_drop_unused_removes_it() {
    let lib = user_library();
    let p = project_new(Topology::Buck);
    assert!(p.components_json.is_empty());
    let e = project_embed_component(p.clone(), lib.clone(), EMBEDDED_ID.into()).unwrap();
    let expected = jouleon_library::read_library(&lib).unwrap();
    let got = jouleon_library::read_library(&e.components_json).unwrap();
    assert_eq!(got, expected);
    // Embedding again keeps the project's copy.
    assert_eq!(
        project_embed_component(e.clone(), lib.clone(), EMBEDDED_ID.into()).unwrap(),
        e
    );
    // Unused: dropped; used by a placement: kept.
    assert_eq!(project_drop_unused_components(e.clone()).unwrap(), p);
    let mut used = e.clone();
    used.parts[0].library_id = EMBEDDED_ID.into();
    assert_eq!(project_drop_unused_components(used.clone()).unwrap(), used);
    assert!(project_evaluate(used, None, None).is_ok());
    // Errors: unknown id, invalid library, an id of a built-in example part.
    assert!(project_embed_component(p.clone(), lib, "nope".into()).is_err());
    assert!(project_embed_component(p.clone(), "{".into(), EMBEDDED_ID.into()).is_err());
    let mut clash = jouleon_library::read_library(&user_library()).unwrap();
    clash.parts[0].id = "example-si-100v".into();
    let clash = jouleon_library::write_library(&clash).unwrap();
    assert!(project_embed_component(p, clash, "example-si-100v".into()).is_err());
}

#[test]
fn part_choices_are_builtin_then_project_then_user_library() {
    let builtin = list_components();
    assert!(builtin
        .iter()
        .all(|c| c.origin == ComponentOriginDto::Builtin));
    let p = project_new(Topology::Buck);
    // Without a user library: the built-in list.
    assert_eq!(project_part_choices(p.clone(), None).unwrap(), builtin);
    // User library record not yet embedded: listed with origin UserLibrary.
    let lib = user_library();
    let c = project_part_choices(p.clone(), Some(lib.clone())).unwrap();
    assert_eq!(c.len(), builtin.len() + 1);
    assert_eq!(c[builtin.len()].id, EMBEDDED_ID);
    assert_eq!(c[builtin.len()].origin, ComponentOriginDto::UserLibrary);
    // Once embedded, the project's copy replaces the library entry.
    let e = project_embed_component(p, lib.clone(), EMBEDDED_ID.into()).unwrap();
    let c = project_part_choices(e, Some(lib)).unwrap();
    assert_eq!(c.len(), builtin.len() + 1);
    assert_eq!(c[builtin.len()].origin, ComponentOriginDto::Project);
    assert!(project_part_choices(project_new(Topology::Buck), Some("{".into())).is_err());
}

/// A part number that is in the built-in library and in an own record is listed once.
#[test]
fn own_record_of_a_builtin_part_replaces_it_in_the_choices() {
    const ID: &str = "G3R40MT12K";
    let mut lib = jouleon_library::read_library(&user_library()).unwrap();
    let mut own = jouleon_library::find(ID).unwrap();
    own.description = "own values".into();
    lib.parts = vec![own];
    let json = jouleon_library::write_library(&lib).unwrap();
    let entries = |p: &ProjectDto| -> Vec<ComponentInfo> {
        project_part_choices(p.clone(), Some(json.clone()))
            .unwrap()
            .into_iter()
            .filter(|c| c.id == ID)
            .collect()
    };
    let p = project_new(Topology::Buck);
    let c = entries(&p);
    assert_eq!(c.len(), 1);
    assert_eq!(c[0].origin, ComponentOriginDto::UserLibrary);
    // A project that uses the built-in part: that one stays listed.
    let mut uses = p.clone();
    uses.parts[0].library_id = ID.into();
    let c = entries(&uses);
    assert_eq!(c.len(), 1);
    assert_eq!(c[0].origin, ComponentOriginDto::Builtin);
    // Embedded: the project's record.
    let e = project_embed_component(p, json.clone(), ID.into()).unwrap();
    let c = entries(&e);
    assert_eq!(c.len(), 1);
    assert_eq!(c[0].origin, ComponentOriginDto::Project);
    assert_eq!(c[0].description, "own values");
    // The id of an example part stays the built-in one.
    lib.parts[0] = jouleon_library::find("example-si-100v").unwrap();
    let json = jouleon_library::write_library(&lib).unwrap();
    let c = project_part_choices(project_new(Topology::Buck), Some(json)).unwrap();
    let c: Vec<_> = c.iter().filter(|c| c.id == "example-si-100v").collect();
    assert_eq!(c.len(), 1);
    assert_eq!(c[0].origin, ComponentOriginDto::Builtin);
}

#[test]
fn newer_version_is_recognised() {
    let newer = USER_COMPONENT.replacen("\"format_version\": 15", "\"format_version\": 99", 1);
    assert!(project_json_is_newer_version(newer.clone()));
    assert!(project_file_from_json(newer).is_err());
    assert!(!project_json_is_newer_version(USER_COMPONENT.into()));
    assert!(!project_json_is_newer_version("nope".into()));
    let old = USER_COMPONENT.replacen("\"format_version\": 15", "\"format_version\": 0", 1);
    assert!(!project_json_is_newer_version(old));
}
