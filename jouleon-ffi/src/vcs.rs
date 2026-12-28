//! Git workspaces for the app (Git support G4/G5, jouleon/jouleon#355 and #356): maps the
//! DTOs of [`crate::api`] to `jouleon-vcs` and `jouleon_io::workspace` and back. No Git logic
//! and no physics here: commits, merges, diffs and the readable change texts come from those
//! crates; this module only opens the workspace for each call, converts data and builds names
//! (tag prefixes, project file paths, the automatic commit message from the readable changes).
//!
//! The functions in [`native`] need `jouleon-vcs`, which the web demo (`wasm32`) does not link;
//! the name helpers at the top build everywhere.

// Most name helpers serve only the Git functions, which the web demo does not have.
#![cfg_attr(target_arch = "wasm32", allow(dead_code))]

use crate::api::{
    VcsFileChangeDto, VcsSaveMergeDto, VcsSideDto, VcsValueConflictDto, VcsVersionSuggestionDto,
};
use jouleon_io::workspace::{self as ws, WorkspaceFileKind};
use jouleon_library::merge::{JsonPath, PathSegment, Side, ID_KEYS};
use serde_json::Value;
use std::path::{Path, PathBuf};

#[cfg(not(target_arch = "wasm32"))]
pub(crate) use native::*;

/// Tag prefix of the released versions of workspace file `path`: `project/<slug>/` for
/// `projects/<slug>.jouleon`, `library/` for anything else (the library).
pub(crate) fn release_prefix(path: &str) -> String {
    let p = path.replace('\\', "/");
    if let Some(slug) = p
        .strip_prefix(&format!("{}/", ws::PROJECTS_DIR))
        .and_then(|f| f.strip_suffix(".jouleon"))
    {
        format!("project/{slug}/")
    } else {
        "library/".into()
    }
}

/// `X.Y.Z` of a version text (no pre-release or build part), `None` otherwise.
pub(crate) fn parse_version(v: &str) -> Option<(u64, u64, u64)> {
    let mut it = v.split('.');
    let x = it.next()?.parse().ok()?;
    let y = it.next()?.parse().ok()?;
    let z = it.next()?.parse().ok()?;
    if it.next().is_some() {
        return None;
    }
    Some((x, y, z))
}

/// The version of tag `name` under `prefix` (`<prefix>vX.Y.Z`), `None` for other tags.
pub(crate) fn tag_version(name: &str, prefix: &str) -> Option<(u64, u64, u64)> {
    let rest = name.strip_prefix(prefix)?.strip_prefix('v')?;
    // A project tag prefix must not match tags of deeper paths (`project/a/` vs `project/a/b/`).
    if rest.contains('/') {
        return None;
    }
    parse_version(rest)
}

/// SemVer suggestions after the highest version among `tags` under `prefix`.
pub(crate) fn suggest_versions<'a>(
    tags: impl IntoIterator<Item = &'a str>,
    prefix: &str,
) -> VcsVersionSuggestionDto {
    let last = tags
        .into_iter()
        .filter_map(|t| tag_version(t, prefix))
        .max();
    let f = |(x, y, z): (u64, u64, u64)| format!("{x}.{y}.{z}");
    match last {
        None => VcsVersionSuggestionDto {
            last: None,
            patch: "1.0.0".into(),
            minor: "1.0.0".into(),
            major: "1.0.0".into(),
        },
        Some((x, y, z)) => VcsVersionSuggestionDto {
            last: Some(f((x, y, z))),
            patch: f((x, y, z + 1)),
            minor: f((x, y + 1, 0)),
            major: f((x + 1, 0, 0)),
        },
    }
}

/// Every value of a project, library or manifest file as a row with its unit
/// ([`ws::format_value`]); objects are walked by key, arrays of objects by their id key, other
/// arrays are one value. `format_version` is left out.
pub(crate) fn values(json: &str) -> Result<Vec<VcsFileChangeDto>, String> {
    let v: Value = serde_json::from_str(json).map_err(|e| format!("[invalid] {e}"))?;
    let mut out = Vec::new();
    walk(&JsonPath::default(), &v, &mut out);
    Ok(out)
}

fn push_seg(path: &JsonPath, seg: PathSegment) -> JsonPath {
    let mut p = path.0.clone();
    p.push(seg);
    JsonPath(p)
}

fn walk(path: &JsonPath, v: &Value, out: &mut Vec<VcsFileChangeDto>) {
    match v {
        Value::Object(o) => {
            for (k, child) in o {
                if path.0.is_empty() && k == "format_version" {
                    continue;
                }
                walk(&push_seg(path, PathSegment::Key(k.clone())), child, out);
            }
        }
        Value::Array(items) if !items.is_empty() => {
            let key = ID_KEYS.iter().find(|k| {
                items
                    .iter()
                    .all(|i| i.get(**k).and_then(Value::as_str).is_some())
            });
            match key {
                Some(k) => {
                    for item in items {
                        let id = item[*k].as_str().unwrap_or_default().to_string();
                        let p = push_seg(
                            path,
                            PathSegment::Item {
                                key: (*k).to_string(),
                                id,
                            },
                        );
                        walk(&p, item, out);
                    }
                }
                None => leaf(path, v, out),
            }
        }
        _ => leaf(path, v, out),
    }
}

fn leaf(path: &JsonPath, v: &Value, out: &mut Vec<VcsFileChangeDto>) {
    out.push(VcsFileChangeDto {
        path: path.to_string(),
        old: None,
        new: Some(ws::format_value(path, v)),
    });
}

/// Absolute path for the project `name` in the workspace `root` (see
/// [`crate::api::vcs_project_path`]).
pub(crate) fn project_path(root: &str, name: &str, current: Option<&str>) -> String {
    let dir = Path::new(root).join(ws::PROJECTS_DIR);
    if let Some(c) = current {
        let c = Path::new(c);
        if c.parent() == Some(dir.as_path())
            && c.extension().and_then(|e| e.to_str()) == Some("jouleon")
        {
            return c.display().to_string();
        }
    }
    let slug = ws::project_slug(name);
    let mut n = 1;
    loop {
        let file = if n == 1 {
            format!("{slug}.jouleon")
        } else {
            format!("{slug}-{n}.jouleon")
        };
        let p: PathBuf = dir.join(file);
        if !p.exists() {
            return p.display().to_string();
        }
        n += 1;
    }
}

/// `path` relative to `root`, `/` separated; `None` if outside.
pub(crate) fn relative_path(root: &str, path: &str) -> Option<String> {
    let rel = Path::new(path).strip_prefix(Path::new(root)).ok()?;
    let parts: Vec<String> = rel
        .components()
        .map(|c| c.as_os_str().to_string_lossy().into_owned())
        .collect();
    if parts.is_empty() || parts.iter().any(|p| p == "..") {
        return None;
    }
    Some(parts.join("/"))
}

/// Joins library file texts; records with an id an earlier library has are left out.
pub(crate) fn join_libraries(
    own: Option<&str>,
    others: &[String],
) -> Result<Option<String>, String> {
    let mut out = jouleon_library::Library::default();
    let mut ids = std::collections::HashSet::new();
    for text in own.into_iter().chain(others.iter().map(String::as_str)) {
        if text.trim().is_empty() {
            continue;
        }
        let lib = jouleon_library::read_library(text).map_err(|e| format!("[invalid] {e}"))?;
        for p in lib.parts {
            if ids.insert(p.id.clone()) {
                out.parts.push(p);
            }
        }
        for r in lib.igbts {
            if ids.insert(r.id.clone()) {
                out.igbts.push(r);
            }
        }
    }
    if out.is_empty() {
        return Ok(None);
    }
    jouleon_library::write_library(&out)
        .map(Some)
        .map_err(|e| format!("[invalid] {e}"))
}

/// The project file `json` in the current format, without the stored schematic of a template
/// study: it is laid out again from the study, so a difference there is no edit.
fn mergeable_project(json: &str) -> Result<String, String> {
    let text = ws::canonical(WorkspaceFileKind::Project, json)?;
    let mut v: Value = serde_json::from_str(&text).map_err(|e| e.to_string())?;
    if let Some(study) = v.get_mut("study").and_then(Value::as_object_mut) {
        if study.get("type").and_then(Value::as_str) != Some("circuit") {
            study.remove("schematic");
        }
    }
    Ok(v.to_string())
}

/// Merges the editor's project `ours` and the project file `theirs` on disk, which changed
/// since the editor read `base` ([`ws::merge_file`]). `side` decides every value that both
/// changed; without it they are returned.
pub(crate) fn merge_project(
    base: &str,
    ours: &str,
    theirs: &str,
    side: Option<VcsSideDto>,
) -> VcsSaveMergeDto {
    let failed = |reason: String| VcsSaveMergeDto {
        json: None,
        conflicts: Vec::new(),
        reason: Some(reason),
    };
    let texts = (|| {
        Ok::<_, String>([
            mergeable_project(base)?,
            mergeable_project(ours)?,
            mergeable_project(theirs)?,
        ])
    })();
    let [base, ours, theirs] = match texts {
        Ok(t) => t,
        Err(e) => return failed(e),
    };
    let side = side.map(|s| match s {
        VcsSideDto::Ours => Side::Ours,
        VcsSideDto::Theirs => Side::Theirs,
    });
    let mut chosen = std::collections::BTreeMap::new();
    // A choice can uncover conflicts further down, so merge again until nothing new appears.
    loop {
        let merged = ws::merge_file(
            WorkspaceFileKind::Project,
            Some(&base),
            &ours,
            &theirs,
            &chosen,
        );
        match merged {
            Ok(ws::FileMerge::Clean(json)) => {
                return VcsSaveMergeDto {
                    json: Some(json),
                    conflicts: Vec::new(),
                    reason: None,
                }
            }
            Ok(ws::FileMerge::Conflicts(c)) => {
                let before = chosen.len();
                if let Some(side) = side {
                    chosen.extend(c.iter().map(|c| (c.path.clone(), side)));
                }
                if chosen.len() == before {
                    return VcsSaveMergeDto {
                        json: None,
                        conflicts: c
                            .into_iter()
                            .map(|c| VcsValueConflictDto {
                                path: c.path,
                                base: c.base,
                                ours: c.ours,
                                theirs: c.theirs,
                            })
                            .collect(),
                        reason: None,
                    };
                }
            }
            Ok(ws::FileMerge::Invalid(e)) => return failed(e),
            Err(e) => return failed(e.to_string()),
        }
    }
}

/// Checks the address of a pinned team library, which comes from a file that others can change.
/// The host of an `http(s)` address must be plain, so that every URL parser (the app looks up
/// the sign-in by host, the Git client connects) sees the same one, and it must not hold a user
/// name or password: the address is shared with everybody who has the workspace.
pub(crate) fn check_library_url(url: &str) -> Result<(), String> {
    if url.trim().is_empty() || url.trim() != url || url.chars().any(char::is_control) {
        return Err("[invalid] the address of the library is not valid".into());
    }
    let Some((scheme, rest)) = url.split_once("://") else {
        return Ok(());
    };
    let host = rest.split(['/', '?', '#']).next().unwrap_or_default();
    if host.contains('@') {
        return Err(
            "[invalid] the address of the library contains a user name or password; everybody \
             with this workspace could read it. Remove it and sign in instead"
                .into(),
        );
    }
    let web = ["https", "http"]
        .iter()
        .any(|s| scheme.eq_ignore_ascii_case(s));
    let plain =
        |c: char| c.is_ascii_alphanumeric() || matches!(c, '-' | '_' | '.' | ':' | '[' | ']');
    if web && (host.is_empty() || !host.chars().all(plain)) {
        return Err("[invalid] the address of the library is not valid".into());
    }
    Ok(())
}

/// Display name of a workspace file from its content: the project name, the library part id,
/// the workspace name; else the path.
pub(crate) fn file_title(path: &str, content: Option<&str>) -> String {
    let key = match ws::file_kind(path) {
        WorkspaceFileKind::Project | WorkspaceFileKind::Manifest => "name",
        WorkspaceFileKind::LibraryRecord => "id",
        WorkspaceFileKind::Other => return path.to_string(),
    };
    content
        .and_then(|c| serde_json::from_str::<Value>(c).ok())
        .and_then(|v| v.get(key).and_then(Value::as_str).map(str::to_string))
        .filter(|s| !s.trim().is_empty())
        .unwrap_or_else(|| path.to_string())
}

/// Most readable changes named per file in an automatic commit message.
const MESSAGE_CHANGES: usize = 3;

/// One line of an automatic commit message for a modified file: `<title>: f_sw 200 kHz →
/// 250 kHz, v_in 48 V → 60 V (+2 more)`; the quantity is named by its last key.
pub(crate) fn change_line(title: &str, changes: &[VcsFileChangeDto]) -> String {
    if changes.is_empty() {
        return format!("Update {title}");
    }
    let shown: Vec<String> = changes
        .iter()
        .take(MESSAGE_CHANGES)
        .map(|c| {
            let name = c.path.rsplit('.').next().unwrap_or(&c.path);
            match (&c.old, &c.new) {
                (Some(o), Some(n)) => format!("{name} {o} → {n}"),
                (None, Some(n)) => format!("{name} added ({n})"),
                (Some(_), None) => format!("{name} removed"),
                (None, None) => name.to_string(),
            }
        })
        .collect();
    let more = changes.len().saturating_sub(MESSAGE_CHANGES);
    let tail = if more > 0 {
        format!(" (+{more} more)")
    } else {
        String::new()
    };
    format!("{title}: {}{tail}", shown.join(", "))
}

/// Error text with the code of [`crate::api`]'s Git section.
#[cfg(not(target_arch = "wasm32"))]
pub(crate) fn err_text(e: &jouleon_vcs::VcsError) -> String {
    use jouleon_vcs::VcsError as E;
    let code = match e {
        E::Git(_) => "git",
        E::Io(_) => "io",
        E::NotAWorkspace(_) => "not_a_workspace",
        E::Network(_) => "network",
        E::AuthRequired { .. } => "auth",
        E::Protocol(_) => "protocol",
        E::NoRemote => "no_remote",
        E::NotFastForward { .. } => "not_fast_forward",
        E::Rejected(_) => "rejected",
        E::UncommittedChanges(_) => "uncommitted",
        E::Invalid(_) => "invalid",
        E::Conflicts(_) => "conflicts",
        _ => "git",
    };
    format!("[{code}] {e}")
}

#[cfg(not(target_arch = "wasm32"))]
mod native {
    use super::*;
    use crate::api::*;
    use jouleon_vcs::{
        device_flow, ChangeStatus, Credentials, FileChoice, PullOutcome, PushOutcome, Resolutions,
        Signature, Workspace,
    };
    use std::sync::{Mutex, MutexGuard, PoisonError};

    type R<T> = Result<T, String>;

    fn e(err: jouleon_vcs::VcsError) -> String {
        err_text(&err)
    }

    fn io(err: std::io::Error) -> String {
        format!("[io] {err}")
    }

    /// Held by every call that writes refs or files of an open workspace, so two callers in this process (the app and
    /// the Android background sync, which has a Flutter engine of its own) never do so at the
    /// same time, whatever happens to their engines. Never taken twice by one call.
    static WRITING: Mutex<()> = Mutex::new(());

    fn exclusive() -> MutexGuard<'static, ()> {
        // The lock guards no data: after a panic of another call it is as good as before.
        WRITING.lock().unwrap_or_else(PoisonError::into_inner)
    }

    fn open(root: &str) -> R<Workspace> {
        Workspace::open(Path::new(root)).map_err(e)
    }

    fn sig(a: &VcsAuthorDto) -> R<Signature> {
        if a.name.trim().is_empty() || a.email.trim().is_empty() {
            return Err("[invalid] author name and e-mail are needed for commits".into());
        }
        Ok(Signature {
            name: a.name.trim().to_string(),
            email: a.email.trim().to_string(),
        })
    }

    fn creds(c: Option<&VcsCredentialsDto>) -> Option<Credentials> {
        c.filter(|c| !c.token.is_empty()).map(|c| Credentials {
            username: if c.username.trim().is_empty() {
                device_flow::TOKEN_USERNAME.to_string()
            } else {
                c.username.clone()
            },
            token: c.token.clone(),
        })
    }

    fn status_kind(s: ChangeStatus) -> VcsChangeStatusDto {
        match s {
            ChangeStatus::Added => VcsChangeStatusDto::Added,
            ChangeStatus::Modified => VcsChangeStatusDto::Modified,
            ChangeStatus::Deleted => VcsChangeStatusDto::Deleted,
        }
    }

    fn count(n: usize) -> u32 {
        u32::try_from(n).unwrap_or(u32::MAX)
    }

    fn status_of(w: &Workspace) -> R<VcsStatusDto> {
        let s = w.status().map_err(e)?;
        let name = w.manifest().map(|m| m.name).unwrap_or_default();
        Ok(VcsStatusDto {
            root: w.root().display().to_string(),
            name,
            branch: s.branch,
            head: s.head,
            remote_url: s.remote_url,
            has_upstream: s.has_upstream,
            ahead: count(s.ahead),
            behind: count(s.behind),
            changes: s
                .changes
                .into_iter()
                .map(|c| VcsFileStatusDto {
                    path: c.path,
                    status: status_kind(c.status),
                })
                .collect(),
        })
    }

    pub(crate) fn init(root: &str, name: &str, author: &VcsAuthorDto) -> R<VcsStatusDto> {
        let w = Workspace::init(Path::new(root), name, &sig(author)?).map_err(e)?;
        status_of(&w)
    }

    pub(crate) fn clone(url: &str, root: &str, c: Option<&VcsCredentialsDto>) -> R<VcsStatusDto> {
        let w = Workspace::clone_from(url.trim(), Path::new(root), creds(c).as_ref()).map_err(e)?;
        status_of(&w)
    }

    pub(crate) fn status(root: &str) -> R<VcsStatusDto> {
        status_of(&open(root)?)
    }

    pub(crate) fn set_remote(root: &str, url: &str) -> R<VcsStatusDto> {
        let _writing = exclusive();
        let mut w = open(root)?;
        let url = url.trim();
        // An existing empty folder (e.g. on a network drive) becomes a new bare repository, so
        // it can serve as the remote. A missing folder is not created: it may be a drive that
        // is not mounted, and the push then reports it as offline.
        if !url.contains("://") && !url.is_empty() {
            let dir = std::path::Path::new(url);
            let empty = dir.is_dir()
                && std::fs::read_dir(dir)
                    .map(|mut d| d.next().is_none())
                    .unwrap_or(false);
            if empty {
                Workspace::init_bare_remote(dir).map_err(e)?;
            }
        }
        w.set_remote(url).map_err(e)?;
        status_of(&w)
    }

    fn file_diffs(files: Vec<jouleon_vcs::FileDiff>) -> Vec<VcsFileDiffDto> {
        files
            .into_iter()
            .map(|f| VcsFileDiffDto {
                path: f.path,
                status: status_kind(f.status),
                changes: f
                    .changes
                    .into_iter()
                    .map(|c| VcsFileChangeDto {
                        path: c.path,
                        old: c.old,
                        new: c.new,
                    })
                    .collect(),
            })
            .collect()
    }

    pub(crate) fn commit_message(root: &str) -> R<String> {
        let w = open(root)?;
        let s = w.status().map_err(e)?;
        if s.changes.is_empty() {
            return Ok(String::new());
        }
        // Readable changes against the last commit (none before the first commit).
        let diffs = match &s.head {
            Some(h) => file_diffs(w.diff(h, None, None).map_err(e)?),
            None => Vec::new(),
        };
        let mut lines = Vec::new();
        for c in &s.changes {
            let disk = std::fs::read_to_string(w.root().join(&c.path)).ok();
            let old = match &s.head {
                Some(h) => w.file_at(h, &c.path).map_err(e)?,
                None => None,
            };
            let line = match c.status {
                ChangeStatus::Added => format!("Add {}", file_title(&c.path, disk.as_deref())),
                ChangeStatus::Deleted => {
                    format!("Remove {}", file_title(&c.path, old.as_deref()))
                }
                ChangeStatus::Modified => {
                    let changes = diffs
                        .iter()
                        .find(|d| d.path == c.path)
                        .map(|d| d.changes.clone())
                        .unwrap_or_default();
                    change_line(&file_title(&c.path, disk.as_deref()), &changes)
                }
            };
            lines.push(line);
        }
        // One line: the summary; several: a count as summary and one line per file below.
        Ok(if lines.len() == 1 {
            lines.remove(0)
        } else {
            format!(
                "Update {} files: {}\n\n{}",
                lines.len(),
                s.changes
                    .iter()
                    .map(|c| file_title(&c.path, None))
                    .take(MESSAGE_CHANGES)
                    .collect::<Vec<_>>()
                    .join(", "),
                lines.join("\n")
            )
        })
    }

    pub(crate) fn commit_all(
        root: &str,
        message: &str,
        author: &VcsAuthorDto,
    ) -> R<Option<String>> {
        let _writing = exclusive();
        let msg = message.trim();
        if msg.is_empty() {
            return Err("[invalid] the commit message is empty".into());
        }
        open(root)?.commit_all(msg, &sig(author)?).map_err(e)
    }

    fn resolutions(r: &VcsResolutionsDto) -> Resolutions {
        let mut out = Resolutions::default();
        for v in &r.values {
            out.values.entry(v.file.clone()).or_default().insert(
                v.path.clone(),
                match v.side {
                    VcsSideDto::Ours => Side::Ours,
                    VcsSideDto::Theirs => Side::Theirs,
                },
            );
        }
        for f in &r.files {
            out.files.insert(
                f.file.clone(),
                match f.choice {
                    VcsFileChoiceDto::Ours => FileChoice::Ours,
                    VcsFileChoiceDto::Theirs => FileChoice::Theirs,
                    VcsFileChoiceDto::Both => FileChoice::Both,
                },
            );
        }
        out
    }

    fn outcome(w: &Workspace, o: PullOutcome) -> VcsPullOutcomeDto {
        match o {
            PullOutcome::UpToDate => VcsPullOutcomeDto {
                kind: VcsPullKindDto::UpToDate,
                head: None,
                conflicts: Vec::new(),
            },
            PullOutcome::FastForward { head } => VcsPullOutcomeDto {
                kind: VcsPullKindDto::FastForward,
                head: Some(head),
                conflicts: Vec::new(),
            },
            PullOutcome::Merged { head } => VcsPullOutcomeDto {
                kind: VcsPullKindDto::Merged,
                head: Some(head),
                conflicts: Vec::new(),
            },
            PullOutcome::Conflicts(files) => VcsPullOutcomeDto {
                kind: VcsPullKindDto::Conflicts,
                head: None,
                conflicts: files
                    .into_iter()
                    .map(|f| {
                        let local = std::fs::read_to_string(w.root().join(&f.path)).ok();
                        VcsConflictFileDto {
                            title: file_title(&f.path, local.as_deref()),
                            path: f.path,
                            values: f
                                .values
                                .into_iter()
                                .map(|v| VcsValueConflictDto {
                                    path: v.path,
                                    base: v.base,
                                    ours: v.ours,
                                    theirs: v.theirs,
                                })
                                .collect(),
                            reason: f.reason,
                            removed_here: f.removed_here,
                            removed_there: f.removed_there,
                        }
                    })
                    .collect(),
            },
        }
    }

    pub(crate) fn pull(
        root: &str,
        c: Option<&VcsCredentialsDto>,
        author: &VcsAuthorDto,
        r: &VcsResolutionsDto,
    ) -> R<VcsPullOutcomeDto> {
        let _writing = exclusive();
        let mut w = open(root)?;
        let o = w
            .pull(creds(c).as_ref(), &sig(author)?, &resolutions(r))
            .map_err(e)?;
        Ok(outcome(&w, o))
    }

    pub(crate) fn push(root: &str, c: Option<&VcsCredentialsDto>) -> R<VcsPushOutcomeDto> {
        let _writing = exclusive();
        let mut w = open(root)?;
        Ok(match w.push(creds(c).as_ref()).map_err(e)? {
            PushOutcome::UpToDate => VcsPushOutcomeDto {
                pushed: false,
                branch: w.current_branch().map_err(e)?,
            },
            PushOutcome::Pushed { branch, .. } => VcsPushOutcomeDto {
                pushed: true,
                branch: Some(branch),
            },
        })
    }

    pub(crate) fn discard_changes(root: &str) -> R<VcsStatusDto> {
        let _writing = exclusive();
        let w = open(root)?;
        w.discard_changes(None).map_err(e)?;
        status_of(&w)
    }

    pub(crate) fn branches(root: &str) -> R<Vec<VcsBranchDto>> {
        let w = open(root)?;
        let mut out: Vec<VcsBranchDto> = w
            .branches()
            .map_err(e)?
            .into_iter()
            .map(|b| VcsBranchDto {
                name: b.name,
                current: b.current,
                has_upstream: b.has_upstream,
                remote_only: false,
            })
            .collect();
        out.extend(
            w.remote_only_branches()
                .map_err(e)?
                .into_iter()
                .map(|name| VcsBranchDto {
                    name,
                    current: false,
                    has_upstream: true,
                    remote_only: true,
                }),
        );
        out.sort_by(|a, b| a.name.cmp(&b.name));
        Ok(out)
    }

    pub(crate) fn create_branch(root: &str, name: &str) -> R<()> {
        let _writing = exclusive();
        open(root)?.create_branch(name.trim()).map_err(e)
    }

    pub(crate) fn switch_branch(root: &str, name: &str) -> R<VcsStatusDto> {
        let _writing = exclusive();
        let mut w = open(root)?;
        w.switch_branch(name).map_err(e)?;
        status_of(&w)
    }

    pub(crate) fn delete_branch(root: &str, name: &str) -> R<()> {
        let _writing = exclusive();
        open(root)?.delete_branch(name).map_err(e)
    }

    pub(crate) fn merge_branch(
        root: &str,
        name: &str,
        author: &VcsAuthorDto,
        r: &VcsResolutionsDto,
    ) -> R<VcsPullOutcomeDto> {
        let _writing = exclusive();
        let mut w = open(root)?;
        let o = w
            .merge_branch(name, &sig(author)?, &resolutions(r))
            .map_err(e)?;
        Ok(outcome(&w, o))
    }

    pub(crate) fn pull_request_url(root: &str, branch: &str, base: &str) -> R<Option<String>> {
        open(root)?.pull_request_url(branch, base).map_err(e)
    }

    pub(crate) fn tags(root: &str, prefix: &str) -> R<Vec<VcsTagDto>> {
        Ok(open(root)?
            .tags()
            .map_err(e)?
            .into_iter()
            .filter(|t| t.name.starts_with(prefix))
            .map(|t| VcsTagDto {
                version: tag_version(&t.name, prefix)
                    .or_else(|| {
                        t.name
                            .rsplit('/')
                            .next()
                            .and_then(|v| v.strip_prefix('v'))
                            .and_then(parse_version)
                    })
                    .map(|(x, y, z)| format!("{x}.{y}.{z}")),
                name: t.name,
                commit: t.commit,
                message: t.message,
                time: t.time,
            })
            .collect())
    }

    pub(crate) fn next_versions(root: &str, prefix: &str) -> R<VcsVersionSuggestionDto> {
        let tags = open(root)?.tags().map_err(e)?;
        Ok(suggest_versions(
            tags.iter().map(|t| t.name.as_str()),
            prefix,
        ))
    }

    pub(crate) fn release(
        root: &str,
        prefix: &str,
        version: &str,
        notes: &str,
        author: &VcsAuthorDto,
        c: Option<&VcsCredentialsDto>,
    ) -> R<VcsReleaseDto> {
        let _writing = exclusive();
        let version = version.trim().trim_start_matches('v');
        if parse_version(version).is_none() {
            return Err(format!(
                "[invalid] `{version}` is not a version number X.Y.Z"
            ));
        }
        let w = open(root)?;
        let tag = format!("{prefix}v{version}");
        let notes = if notes.trim().is_empty() {
            format!("Release {tag}")
        } else {
            notes.trim().to_string()
        };
        w.create_tag(&tag, &notes, &sig(author)?).map_err(e)?;
        let (pushed, push_error) = match w.remote_url().map_err(e)? {
            None => (false, None),
            Some(_) => match w.push_tag(&tag, creds(c).as_ref()) {
                Ok(()) => (true, None),
                Err(err) => (false, Some(err_text(&err))),
            },
        };
        Ok(VcsReleaseDto {
            tag,
            pushed,
            push_error,
        })
    }

    fn commit_dto(c: jouleon_vcs::CommitInfo) -> VcsCommitDto {
        VcsCommitDto {
            id: c.id,
            summary: c.summary,
            message: c.message,
            author: c.author,
            email: c.email,
            time: c.time,
            parents: c.parents,
        }
    }

    pub(crate) fn history(
        root: &str,
        path: Option<&str>,
        limit: u32,
    ) -> R<Vec<VcsCommitChangesDto>> {
        let w = open(root)?;
        let log = w.log(path, limit as usize).map_err(e)?;
        let mut out = Vec::with_capacity(log.len());
        for c in log {
            let ch = w.changes(&c.id).map_err(e)?;
            let files = file_diffs(
                ch.files
                    .into_iter()
                    .filter(|f| path.is_none_or(|p| f.path == p))
                    .collect(),
            );
            out.push(VcsCommitChangesDto {
                commit: commit_dto(c),
                files,
            });
        }
        Ok(out)
    }

    pub(crate) fn diff(
        root: &str,
        from: &str,
        to: Option<&str>,
        path: Option<&str>,
    ) -> R<Vec<VcsFileDiffDto>> {
        Ok(file_diffs(open(root)?.diff(from, to, path).map_err(e)?))
    }

    pub(crate) fn file_at(root: &str, rev: &str, path: &str) -> R<Option<String>> {
        open(root)?.file_at(rev, path).map_err(e)
    }

    pub(crate) fn restore(
        root: &str,
        rev: &str,
        path: &str,
        author: &VcsAuthorDto,
    ) -> R<Option<String>> {
        let _writing = exclusive();
        open(root)?.restore(rev, path, &sig(author)?).map_err(e)
    }

    fn parts_dir(root: &Path) -> PathBuf {
        ws::LIBRARY_PARTS_DIR
            .split('/')
            .fold(root.to_path_buf(), |p, s| p.join(s))
    }

    /// Record files (name, text) of the folder `dir`, sorted by name.
    fn read_records(dir: &Path) -> R<Vec<(String, String)>> {
        let mut files = Vec::new();
        let Ok(entries) = std::fs::read_dir(dir) else {
            return Ok(files);
        };
        for entry in entries {
            let entry = entry.map_err(io)?;
            let name = entry.file_name().to_string_lossy().into_owned();
            if name.ends_with(".json") && entry.path().is_file() {
                files.push((name, std::fs::read_to_string(entry.path()).map_err(io)?));
            }
        }
        files.sort();
        Ok(files)
    }

    fn library_text(files: &[(String, String)]) -> R<Option<String>> {
        if files.is_empty() {
            return Ok(None);
        }
        let lib = jouleon_library::library_from_record_files(
            files.iter().map(|(n, t)| (n.as_str(), t.as_str())),
        )
        .map_err(|err| format!("[invalid] {err}"))?;
        jouleon_library::write_library(&lib)
            .map(Some)
            .map_err(|err| format!("[invalid] {err}"))
    }

    pub(crate) fn library_load(root: &str) -> R<Option<String>> {
        library_text(&read_records(&parts_dir(Path::new(root)))?)
    }

    pub(crate) fn library_save(root: &str, library_json: &str) -> R<()> {
        let _writing = exclusive();
        let lib = jouleon_library::read_library(library_json)
            .map_err(|err| format!("[invalid] {err}"))?;
        let files = jouleon_library::library_record_files(&lib)
            .map_err(|err| format!("[invalid] {err}"))?;
        let dir = parts_dir(Path::new(root));
        std::fs::create_dir_all(&dir).map_err(io)?;
        let keep: std::collections::HashSet<&str> = files.iter().map(|(n, _)| n.as_str()).collect();
        for (name, _) in read_records(&dir)? {
            if !keep.contains(name.as_str()) {
                std::fs::remove_file(dir.join(&name)).map_err(io)?;
            }
        }
        for (name, text) in &files {
            let p = dir.join(name);
            if std::fs::read_to_string(&p).ok().as_deref() != Some(text.as_str()) {
                std::fs::write(&p, text).map_err(io)?;
            }
        }
        Ok(())
    }

    fn manifest_dto(m: &ws::WorkspaceManifest) -> VcsManifestDto {
        VcsManifestDto {
            name: m.name.clone(),
            libraries: m
                .libraries
                .iter()
                .map(|l| VcsPinnedLibraryDto {
                    name: l.name.clone(),
                    url: l.url.clone(),
                    tag: l.tag.clone(),
                })
                .collect(),
        }
    }

    pub(crate) fn manifest(root: &str) -> R<VcsManifestDto> {
        Ok(manifest_dto(&open(root)?.manifest().map_err(e)?))
    }

    fn write_manifest(w: &Workspace, m: &ws::WorkspaceManifest) -> R<VcsManifestDto> {
        let text = m.to_json().map_err(|err| format!("[invalid] {err}"))?;
        std::fs::write(w.root().join(ws::MANIFEST_FILE), text).map_err(io)?;
        Ok(manifest_dto(m))
    }

    pub(crate) fn pin_library(root: &str, l: &VcsPinnedLibraryDto) -> R<VcsManifestDto> {
        let _writing = exclusive();
        let w = open(root)?;
        let mut m = w.manifest().map_err(e)?;
        let pin = ws::PinnedLibrary {
            name: l.name.trim().to_string(),
            url: l.url.trim().to_string(),
            tag: l.tag.trim().to_string(),
        };
        check_library_url(&pin.url)?;
        match m.libraries.iter_mut().find(|x| x.name == pin.name) {
            Some(x) => *x = pin,
            None => m.libraries.push(pin),
        }
        write_manifest(&w, &m)
    }

    pub(crate) fn unpin_library(root: &str, name: &str) -> R<VcsManifestDto> {
        let _writing = exclusive();
        let w = open(root)?;
        let mut m = w.manifest().map_err(e)?;
        m.libraries.retain(|l| l.name != name);
        write_manifest(&w, &m)
    }

    /// Held while a cached team library is cloned or fetched, so two calls for one library
    /// never write the same folder.
    static LIBRARY_CACHE: Mutex<()> = Mutex::new(());

    /// `url` is the address the caller chose `c` for and the user allowed. The manifest may have
    /// changed since (a sync): then nothing is contacted.
    pub(crate) fn team_library(
        root: &str,
        name: &str,
        url: &str,
        c: Option<&VcsCredentialsDto>,
    ) -> R<VcsTeamLibraryDto> {
        let w = open(root)?;
        let m = w.manifest().map_err(e)?;
        let pin = m
            .libraries
            .iter()
            .find(|l| l.name == name)
            .ok_or_else(|| format!("[invalid] no pinned library `{name}`"))?
            .clone();
        if pin.url != url {
            return Err(format!(
                "[invalid] the address of the library `{name}` has changed"
            ));
        }
        check_library_url(&pin.url)?;
        let creds = creds(c);
        let _cache = LIBRARY_CACHE.lock().unwrap_or_else(PoisonError::into_inner);
        let cache = w
            .root()
            .join(ws::CACHE_DIR)
            .join("libraries")
            .join(&pin.name);
        // Clone on first use, else fetch; offline the cached clone is used as it is. A clone of
        // another address (the pin was changed) holds other parts and is never used.
        let mut offline = false;
        let cached = if cache.join(".git").is_dir() {
            Workspace::open(&cache)
                .ok()
                .filter(|l| l.remote_url().ok().flatten().as_deref() == Some(pin.url.as_str()))
        } else {
            None
        };
        let lib = if let Some(lib) = cached {
            match lib.fetch(creds.as_ref()) {
                Ok(()) => {}
                Err(jouleon_vcs::VcsError::Network(_)) => offline = true,
                Err(err) => return Err(err_text(&err)),
            }
            lib
        } else {
            if cache.exists() {
                std::fs::remove_dir_all(&cache).map_err(io)?;
            }
            Workspace::clone_from(&pin.url, &cache, creds.as_ref()).map_err(e)?
        };
        let mut files = Vec::new();
        for p in lib
            .files_at(&pin.tag, &format!("{}/", ws::LIBRARY_PARTS_DIR))
            .map_err(e)?
        {
            if let Some(text) = lib.file_at(&pin.tag, &p).map_err(e)? {
                files.push((p, text));
            }
        }
        let library_json = library_text(&files)?;
        let newer_tag = if offline {
            None
        } else {
            match Workspace::remote_tags(&pin.url, creds.as_ref()) {
                Ok(tags) => newer_library_tag(&pin.tag, tags.iter().map(|(n, _)| n.as_str())),
                Err(jouleon_vcs::VcsError::Network(_)) => {
                    offline = true;
                    None
                }
                Err(err) => return Err(err_text(&err)),
            }
        };
        Ok(VcsTeamLibraryDto {
            pin: VcsPinnedLibraryDto {
                name: pin.name,
                url: pin.url,
                tag: pin.tag,
            },
            library_json,
            newer_tag,
            offline,
        })
    }

    pub(crate) fn device_start(client_id: &str) -> R<VcsDeviceCodeDto> {
        let d = device_flow::start(device_flow::GITHUB, client_id, "repo").map_err(e)?;
        Ok(VcsDeviceCodeDto {
            device_code: d.device_code,
            user_code: d.user_code,
            verification_uri: d.verification_uri,
            expires_in: u32::try_from(d.expires_in).unwrap_or(u32::MAX),
            interval: u32::try_from(d.interval).unwrap_or(u32::MAX),
        })
    }

    pub(crate) fn device_poll(client_id: &str, device_code: &str) -> R<VcsDevicePollDto> {
        let p = device_flow::poll(device_flow::GITHUB, client_id, device_code).map_err(e)?;
        let (state, interval, credentials) = match p {
            device_flow::DevicePoll::Pending => (VcsDeviceStateDto::Pending, None, None),
            device_flow::DevicePoll::SlowDown { interval } => (
                VcsDeviceStateDto::SlowDown,
                Some(u32::try_from(interval).unwrap_or(u32::MAX)),
                None,
            ),
            device_flow::DevicePoll::Token(c) => (
                VcsDeviceStateDto::Token,
                None,
                Some(VcsCredentialsDto {
                    username: c.username,
                    token: c.token,
                }),
            ),
            device_flow::DevicePoll::Denied => (VcsDeviceStateDto::Denied, None, None),
            device_flow::DevicePoll::Expired => (VcsDeviceStateDto::Expired, None, None),
        };
        Ok(VcsDevicePollDto {
            state,
            interval,
            credentials,
        })
    }

    #[cfg(test)]
    mod tests {
        use super::*;
        use std::sync::mpsc;
        use std::time::Duration;

        /// A writing call waits while another one (e.g. of the background sync) runs.
        #[test]
        fn a_writing_call_waits_for_the_running_one() {
            let running = exclusive();
            let (tx, rx) = mpsc::channel();
            let second = std::thread::spawn(move || {
                let author = VcsAuthorDto {
                    name: "Ada".into(),
                    email: "ada@example.com".into(),
                };
                // Refused for its empty message, but only once it is its turn.
                tx.send(commit_all("", "", &author)).unwrap();
            });
            let early = rx.recv_timeout(Duration::from_millis(300));
            assert!(matches!(early, Err(mpsc::RecvTimeoutError::Timeout)));
            drop(running);
            let late = rx.recv_timeout(Duration::from_secs(30)).unwrap();
            assert!(late.unwrap_err().starts_with("[invalid]"));
            second.join().unwrap();
        }

        /// An empty folder of this test below the temporary folder, removed when dropped.
        struct Temp(PathBuf);

        impl Temp {
            fn new(name: &str) -> Self {
                let dir =
                    std::env::temp_dir().join(format!("jouleon-ffi-{name}-{}", std::process::id()));
                let _ = std::fs::remove_dir_all(&dir);
                std::fs::create_dir_all(&dir).unwrap();
                Temp(dir)
            }

            fn sub(&self, name: &str) -> String {
                self.0.join(name).display().to_string()
            }
        }

        impl Drop for Temp {
            fn drop(&mut self) {
                let _ = std::fs::remove_dir_all(&self.0);
            }
        }

        fn ada() -> VcsAuthorDto {
            VcsAuthorDto {
                name: "Ada".into(),
                email: "ada@example.com".into(),
            }
        }

        /// A library workspace in `root` with one built-in example part, described as
        /// `description`, released as `library/v1.0.0`.
        fn library(root: &str, description: &str) {
            init(root, "Parts", &ada()).unwrap();
            let mut part = jouleon_library::builtin().into_iter().next().unwrap();
            part.description = description.into();
            let lib = jouleon_library::Library {
                parts: vec![part],
                ..Default::default()
            };
            library_save(root, &jouleon_library::write_library(&lib).unwrap()).unwrap();
            commit_all(root, "part", &ada()).unwrap();
            release(root, "library/", "1.0.0", "", &ada(), None).unwrap();
        }

        fn pin(url: &str) -> VcsPinnedLibraryDto {
            VcsPinnedLibraryDto {
                name: "team".into(),
                url: url.into(),
                tag: "library/v1.0.0".into(),
            }
        }

        /// The library `team` at the address of the manifest, as the app asks for it.
        fn load(w: &str) -> R<VcsTeamLibraryDto> {
            let url = manifest(w).unwrap().libraries[0].url.clone();
            team_library(w, "team", &url, None)
        }

        /// A sync can change the manifest between the choice of the sign-in and this call.
        #[test]
        fn a_library_whose_address_changed_meanwhile_is_not_contacted() {
            let t = Temp::new("changed-pin");
            let (lib, w) = (t.sub("lib"), t.sub("w"));
            library(&lib, "example");
            init(&w, "W", &ada()).unwrap();
            pin_library(&w, &pin(&lib)).unwrap();
            let c = VcsCredentialsDto {
                username: "ada".into(),
                token: "secret".into(),
            };
            let err = team_library(&w, "team", "https://example.com/l.git", Some(&c)).unwrap_err();
            assert!(
                err.starts_with("[invalid]") && !err.contains("secret"),
                "{err}"
            );
            assert!(!Path::new(&w).join(ws::CACHE_DIR).join("libraries").exists());
        }

        /// jouleon/jouleon-app#47: a pin that moved to another address used the cached clone of the
        /// old one, so losses were calculated with the wrong parts.
        #[test]
        fn a_library_pinned_to_another_address_is_cloned_again() {
            let t = Temp::new("repin");
            let (old, new, w) = (t.sub("old"), t.sub("new"), t.sub("w"));
            library(&old, "example OLD");
            library(&new, "example NEW");
            init(&w, "W", &ada()).unwrap();

            pin_library(&w, &pin(&old)).unwrap();
            let l = load(&w).unwrap();
            assert!(l.library_json.unwrap().contains("example OLD"));

            pin_library(&w, &pin(&new)).unwrap();
            let l = load(&w).unwrap();
            assert!(l.library_json.unwrap().contains("example NEW"));

            // The same address uses the cached clone, which the marker file shows.
            let marker = Path::new(&w)
                .join(ws::CACHE_DIR)
                .join("libraries")
                .join("team")
                .join(".git")
                .join("marker");
            std::fs::write(&marker, "x").unwrap();
            load(&w).unwrap();
            assert!(marker.exists());

            // An address that cannot be read gives an error, never the parts of the old one.
            pin_library(&w, &pin(&t.sub("missing"))).unwrap();
            assert!(load(&w).is_err());
        }

        /// The address goes into a file that is pushed: no user name or password in it.
        #[test]
        fn a_pin_with_a_password_is_refused() {
            let t = Temp::new("pin-password");
            let w = t.sub("w");
            init(&w, "W", &ada()).unwrap();
            let err = pin_library(&w, &pin("https://ada:secret@example.com/l.git")).unwrap_err();
            assert!(
                err.starts_with("[invalid]") && !err.contains("secret"),
                "{err}"
            );
            assert!(manifest(&w).unwrap().libraries.is_empty());
        }
    }
}

/// The highest `library/vX.Y.Z` among `tags` above `current`, `None` if `current` is the
/// newest (or not a version tag).
pub(crate) fn newer_library_tag<'a>(
    current: &str,
    tags: impl IntoIterator<Item = &'a str>,
) -> Option<String> {
    let now = tag_version(current, "library/")?;
    tags.into_iter()
        .filter_map(|t| tag_version(t, "library/").map(|v| (v, t)))
        .filter(|(v, _)| *v > now)
        .max()
        .map(|(_, t)| t.to_string())
}

#[cfg(test)]
mod tests {
    use super::*;

    #[test]
    fn release_prefixes_and_versions() {
        assert_eq!(release_prefix("projects/buck.jouleon"), "project/buck/");
        assert_eq!(release_prefix("library/parts/x.json"), "library/");
        assert_eq!(release_prefix(""), "library/");
        let s = suggest_versions(
            [
                "project/buck/v1.2.3",
                "project/buck/v1.10.0",
                "project/buck/x/v9.0.0",
                "library/v5.0.0",
            ],
            "project/buck/",
        );
        assert_eq!(s.last.as_deref(), Some("1.10.0"));
        assert_eq!(
            (s.patch.as_str(), s.minor.as_str(), s.major.as_str()),
            ("1.10.1", "1.11.0", "2.0.0")
        );
        let first = suggest_versions([], "library/");
        assert_eq!((first.last, first.minor.as_str()), (None, "1.0.0"));
        assert_eq!(
            newer_library_tag(
                "library/v1.2.0",
                [
                    "library/v1.1.0",
                    "library/v1.3.0",
                    "library/v1.10.0",
                    "project/a/v9.0.0"
                ]
            ),
            Some("library/v1.10.0".into())
        );
        assert_eq!(
            newer_library_tag("library/v2.0.0", ["library/v1.3.0"]),
            None
        );
    }

    #[test]
    fn change_lines_name_the_quantity_and_values() {
        let c = |p: &str, o: Option<&str>, n: Option<&str>| VcsFileChangeDto {
            path: p.into(),
            old: o.map(Into::into),
            new: n.map(Into::into),
        };
        assert_eq!(
            change_line(
                "Buck 48→12 V",
                &[c(
                    "study.operating_point.f_sw",
                    Some("200 kHz"),
                    Some("250 kHz")
                )]
            ),
            "Buck 48→12 V: f_sw 200 kHz → 250 kHz"
        );
        let many = [
            c("a.x", Some("1 V"), Some("2 V")),
            c("a.y", None, Some("3 A")),
            c("a.z", Some("1 s"), None),
            c("a.w", Some("1"), Some("2")),
        ];
        assert_eq!(
            change_line("P", &many),
            "P: x 1 V → 2 V, y added (3 A), z removed (+1 more)"
        );
        assert_eq!(change_line("P", &[]), "Update P");
    }

    #[test]
    fn values_walk_objects_and_id_arrays() {
        let rows = values(
            r#"{"format_version": 15, "name": "B", "parts": [{"id": "hs", "kind": "mosfet"}],
                "study": {"operating_point": {"f_sw": 200000.0}}, "list": [1, 2]}"#,
        )
        .unwrap();
        let texts: Vec<(String, String)> =
            rows.into_iter().map(|r| (r.path, r.new.unwrap())).collect();
        assert!(texts.contains(&("name".into(), "\"B\"".into())));
        assert!(texts.contains(&("parts[hs].kind".into(), "\"mosfet\"".into())));
        assert!(texts.contains(&("study.operating_point.f_sw".into(), "200 kHz".into())));
        assert!(texts.contains(&("list".into(), "[1,2]".into())));
        assert!(!texts.iter().any(|(p, _)| p == "format_version"));
    }

    #[test]
    fn paths_inside_and_outside_the_workspace() {
        let root = std::env::temp_dir().join("jouleon-ffi-vcs-paths");
        let r = root.display().to_string();
        let inside = root
            .join("projects")
            .join("a.jouleon")
            .display()
            .to_string();
        assert_eq!(
            relative_path(&r, &inside).as_deref(),
            Some("projects/a.jouleon")
        );
        assert_eq!(relative_path(&r, "/elsewhere/a.jouleon"), None);
        assert_eq!(project_path(&r, "Other", Some(&inside)), inside);
        assert!(project_path(&r, "Buck 48 V", None).ends_with("buck-48-v.jouleon"));
        assert_eq!(
            file_title("projects/a.jouleon", Some(r#"{"name": "Buck"}"#)),
            "Buck"
        );
        assert_eq!(
            file_title("library/parts/x.json", Some(r#"{"id": "my-fet"}"#)),
            "my-fet"
        );
        assert_eq!(file_title("notes.txt", None), "notes.txt");
    }

    #[test]
    fn library_addresses_have_one_plain_host() {
        for ok in [
            "https://github.com/acme/parts.git",
            "https://git_server.example/parts",
            "file:///srv/a@b/parts",
            "https://git.example.com:8443/parts",
            "http://[::1]:3000/parts.git",
            "/srv/git/parts",
            r"\\server\share\parts",
            "https://example.com/a@b/parts.git",
        ] {
            assert_eq!(check_library_url(ok), Ok(()), "{ok}");
        }
        for bad in [
            "",
            " https://github.com/a.git",
            "https://",
            "https://user:token@github.com/a.git",
            "Https://user:token@github.com/a.git",
            "ssh://git:token@github.com/a.git",
            "HTTPS://github.com%2f.evil.example/a.git",
            "https://github.com\\@evil.example/a.git",
            "https://github.com%2f.evil.example/a.git",
            "https://github.com\t.evil.example/a.git",
        ] {
            assert!(check_library_url(bad).is_err(), "{bad}");
        }
    }

    /// The first example project with ambient temperature `t` in °C, named `name`.
    fn project(t: f64, name: &str) -> String {
        let text = include_str!("../../app/assets/examples/buck-inductor.jouleon");
        let mut v: Value = serde_json::from_str(text).unwrap();
        v["name"] = name.into();
        v["thermal"]["t_ambient"] = t.into();
        ws::canonical(WorkspaceFileKind::Project, &v.to_string()).unwrap()
    }

    /// jouleon/jouleon-app#46: a save must keep what a sync brought into the file.
    #[test]
    fn a_save_merges_the_changes_on_disk() {
        let base = project(40.0, "Buck");
        let mine = project(40.0, "My buck");
        let disk = project(77.0, "Buck");
        let m = merge_project(&base, &mine, &disk, None);
        let v: Value = serde_json::from_str(&m.json.unwrap()).unwrap();
        assert_eq!(v["name"], "My buck");
        assert_eq!(v["thermal"]["t_ambient"], 77.0);
    }

    #[test]
    fn a_value_changed_on_both_sides_needs_a_decision() {
        let base = project(40.0, "Buck");
        let mine = project(50.0, "My buck");
        let disk = project(77.0, "Buck");
        let m = merge_project(&base, &mine, &disk, None);
        assert_eq!(m.json, None);
        assert_eq!(m.conflicts.len(), 1, "{m:?}");
        assert!(m.conflicts[0].path.ends_with("t_ambient"));
        for (side, t) in [(VcsSideDto::Ours, 50.0), (VcsSideDto::Theirs, 77.0)] {
            let m = merge_project(&base, &mine, &disk, Some(side));
            let v: Value = serde_json::from_str(&m.json.unwrap()).unwrap();
            // The name was changed only here, so it stays in both cases.
            assert_eq!(v["name"], "My buck");
            assert_eq!(v["thermal"]["t_ambient"], t);
        }
    }

    /// The stored schematic of a template follows from its study: it never conflicts.
    #[test]
    fn a_template_schematic_never_conflicts() {
        let with = |title: &str, t: f64| {
            let mut v: Value = serde_json::from_str(&project(t, "Buck")).unwrap();
            assert!(v["study"]["schematic"].is_object());
            v["study"]["schematic"]["title"] = title.into();
            v.to_string()
        };
        let m = merge_project(&with("a", 40.0), &with("b", 40.0), &with("c", 77.0), None);
        let v: Value = serde_json::from_str(&m.json.unwrap()).unwrap();
        assert_eq!(v["thermal"]["t_ambient"], 77.0);
        assert!(v["study"].get("schematic").is_none());
    }

    #[test]
    fn a_broken_file_on_disk_is_reported() {
        let p = project(40.0, "Buck");
        let m = merge_project(&p, &p, "<<<<<<< HEAD", None);
        assert!(m.json.is_none() && m.conflicts.is_empty() && m.reason.is_some());
    }
}
