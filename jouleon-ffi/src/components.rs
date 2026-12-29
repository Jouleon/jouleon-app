//! Component lists for the part pickers and the embedded components of a project (format v7
//! of `jouleon-io`, `jouleon_io::ProjectDocument::components`).
//!
//! In the DTOs the embedded components are one opaque text, [`crate::api::ProjectDto::components_json`]:
//! a library file (`user_library.json` shape, library format 2) or the empty string for none.
//! This module converts it to and from `jouleon_library::Library` and copies records between
//! the user library and the project. Pure data mapping: no formula, no physics.

use jouleon_library::{read_library, write_library, Library};

use crate::api::{ComponentInfo, ComponentOriginDto, DeviceKind, ProjectDto};

/// `components_json` → library (empty text: no components).
pub(crate) fn to_io(json: &str) -> Result<Library, String> {
    if json.trim().is_empty() {
        return Ok(Library::default());
    }
    read_library(json).map_err(|e| format!("components: {e}"))
}

/// Library → `components_json` (no components: the empty text, so that a project without
/// embedded components compares equal however it was made).
pub(crate) fn from_io(lib: &Library) -> Result<String, String> {
    if lib.is_empty() {
        return Ok(String::new());
    }
    write_library(lib).map_err(|e| format!("components: {e}"))
}

/// Display entries of `lib` in the layout of [`crate::api::list_components`]: every MOSFET,
/// then every IGBT record (kind `Igbt`), then, if `with_diodes`, the antiparallel diode of
/// every IGBT record (kind `Diode`, same id).
pub(crate) fn infos(
    lib: &Library,
    origin: ComponentOriginDto,
    with_diodes: bool,
) -> Vec<ComponentInfo> {
    let mosfets = lib.parts.iter().map(|s| ComponentInfo {
        id: s.id.clone(),
        description: s.description.clone(),
        technology: s.technology.clone(),
        kind: DeviceKind::Mosfet,
        is_example: s.source.is_example(),
        datasheet: crate::api::datasheet(&s.source),
        origin,
    });
    let igbts = lib.igbts.iter().map(|r| ComponentInfo {
        id: r.id.clone(),
        description: r.description.clone(),
        technology: r.technology.clone(),
        kind: DeviceKind::Igbt,
        is_example: r.source.is_example(),
        datasheet: crate::api::datasheet(&r.source),
        origin,
    });
    let diodes = lib
        .igbts
        .iter()
        .filter(|_| with_diodes)
        .map(|r| ComponentInfo {
            id: r.id.clone(),
            description: format!("Antiparallel diode of: {}", r.description),
            technology: r.technology.clone(),
            kind: DeviceKind::Diode,
            is_example: r.source.is_example(),
            datasheet: crate::api::datasheet(&r.source),
            origin,
        });
    mosfets.chain(igbts).chain(diodes).collect()
}

/// Display entries of the built-in thyristors. Unlike the other classes they are in no library file.
pub(crate) fn builtin_thyristors() -> impl Iterator<Item = ComponentInfo> {
    jouleon_library::builtin_thyristors()
        .into_iter()
        .map(|r| ComponentInfo {
            is_example: r.source.is_example(),
            datasheet: crate::api::datasheet(&r.source),
            id: r.id,
            description: r.description,
            technology: r.technology,
            kind: DeviceKind::Thyristor,
            origin: ComponentOriginDto::Builtin,
        })
}

/// Copy of `project` with the record `id` of `user_library` embedded. A component that the
/// project already embeds under this id is kept as it is (the project's copy wins, so that a
/// stored project keeps its values).
pub(crate) fn embed(
    project: &ProjectDto,
    user_library: &Library,
    id: &str,
) -> Result<ProjectDto, String> {
    let mut lib = to_io(&project.components_json)?;
    if lib.record(id).is_none() {
        match user_library.record(id) {
            Some(jouleon_library::datasheet::LibraryRecord::Mosfet(s)) => lib.parts.push(s),
            Some(jouleon_library::datasheet::LibraryRecord::Igbt(r)) => lib.igbts.push(r),
            None => return Err(format!("the user library has no component \"{id}\"")),
        }
        jouleon_io::validate_components(&lib).map_err(|e| e.to_string())?;
    }
    Ok(ProjectDto {
        components_json: from_io(&lib)?,
        ..project.clone()
    })
}

/// Copy of `project` without the embedded components that no placement uses.
pub(crate) fn drop_unused(project: &ProjectDto) -> Result<ProjectDto, String> {
    let mut lib = to_io(&project.components_json)?;
    let used = |id: &str| project.parts.iter().any(|p| p.library_id == id);
    lib.parts.retain(|s| used(&s.id));
    lib.igbts.retain(|r| used(&r.id));
    Ok(ProjectDto {
        components_json: from_io(&lib)?,
        ..project.clone()
    })
}
