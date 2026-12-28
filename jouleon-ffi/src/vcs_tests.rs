//! Tests of the Git bridge (Git support G4/G5, jouleon/jouleon#355 and #356) against local bare
//! repositories: two devices that edit one project offline end with the same file, the same
//! value edited on both is a conflict with base/mine/theirs and units, releases, branches,
//! history, the workspace library and a pinned team library.

use crate::api::*;
use serde_json::{json, Value};
use std::path::{Path, PathBuf};

/// A folder below the system temp folder, removed on drop.
struct Tmp(PathBuf);

impl Tmp {
    fn new(name: &str) -> Self {
        static N: std::sync::atomic::AtomicUsize = std::sync::atomic::AtomicUsize::new(0);
        let n = N.fetch_add(1, std::sync::atomic::Ordering::Relaxed);
        let p =
            std::env::temp_dir().join(format!("jouleon-ffi-vcs-{name}-{}-{n}", std::process::id()));
        let _ = std::fs::remove_dir_all(&p);
        std::fs::create_dir_all(&p).unwrap();
        Tmp(p)
    }

    fn path(&self, sub: &str) -> String {
        self.0.join(sub).display().to_string()
    }
}

impl Drop for Tmp {
    fn drop(&mut self) {
        let _ = std::fs::remove_dir_all(&self.0);
    }
}

const BUCK: &str = r#"{"format_version": 15, "name": "Buck 48 V to 12 V", "units": "si",
 "parts": [{"id": "high_side", "library_id": "example-si-100v", "kind": "mosfet"},
           {"id": "low_side", "library_id": "example-si-100v", "kind": "mosfet"}],
 "thermal": {"type": "per_device", "t_ambient": 40.0,
             "devices": [{"part": "high_side", "r_case_ambient": 2.0}, {"part": "low_side", "r_case_ambient": 2.0}]},
 "study": {"type": "buck", "operating_point": {"v_in": 48.0, "v_out": 12.0, "i_out": 20.0, "i_ripple": 4.0, "f_sw": 200000.0},
           "high_side": "high_side", "low_side": "low_side"},
 "simulation": {"mode": "analytic"}}"#;

/// The buck project, canonical, with operating point values `ops` changed.
fn buck(ops: &[(&str, f64)]) -> String {
    let mut v: Value = serde_json::from_str(BUCK).unwrap();
    for (k, x) in ops {
        v["study"]["operating_point"][*k] = json!(x);
    }
    jouleon_io::ProjectDocument::from_json(&v.to_string())
        .unwrap()
        .to_json()
        .unwrap()
}

fn ada() -> VcsAuthorDto {
    VcsAuthorDto {
        name: "Ada".into(),
        email: "ada@example.com".into(),
    }
}

fn bob() -> VcsAuthorDto {
    VcsAuthorDto {
        name: "Bob".into(),
        email: "bob@example.com".into(),
    }
}

fn bare(dir: &str) -> String {
    jouleon_vcs::Workspace::init_bare_remote(Path::new(dir)).unwrap();
    dir.to_string()
}

/// Saves `text` as the project of the workspace `root` (path from `vcs_project_path`) and
/// commits it with the generated message, as the app does in automatic mode.
fn save_and_commit(root: &str, text: &str, author: &VcsAuthorDto) -> String {
    let path = vcs_project_path(root.into(), "Buck 48 V to 12 V".into(), None);
    let path = existing_project(root).unwrap_or(path);
    std::fs::create_dir_all(Path::new(&path).parent().unwrap()).unwrap();
    std::fs::write(&path, text).unwrap();
    let msg = vcs_commit_message(root.into()).unwrap();
    vcs_commit_all(root.into(), msg.clone(), author.clone())
        .unwrap()
        .unwrap();
    msg
}

fn existing_project(root: &str) -> Option<String> {
    let p = Path::new(root)
        .join("projects")
        .join("buck-48-v-to-12-v.jouleon");
    p.is_file().then(|| p.display().to_string())
}

fn project_text(root: &str) -> String {
    std::fs::read_to_string(existing_project(root).unwrap()).unwrap()
}

/// Device A with the project pushed to a new bare remote, and its clone B. The remote is a
/// new empty folder: `vcs_set_remote` creates the bare repository there.
fn two_devices(t: &Tmp) -> (String, String) {
    let remote = t.path("share/remote.git");
    std::fs::create_dir_all(&remote).unwrap();
    let a = t.path("a");
    vcs_init(a.clone(), "Team".into(), ada()).unwrap();
    let msg = save_and_commit(&a, &buck(&[]), &ada());
    assert_eq!(msg, "Add Buck 48 V to 12 V");
    vcs_set_remote(a.clone(), remote.clone()).unwrap();
    assert!(vcs_push(a.clone(), None).unwrap().pushed);
    let b = t.path("b");
    let s = vcs_clone(remote, b.clone(), None).unwrap();
    assert_eq!(s.name, "Team");
    assert_eq!(s.branch.as_deref(), Some("main"));
    (a, b)
}

fn pull(root: &str, who: VcsAuthorDto, res: VcsResolutionsDto) -> VcsPullOutcomeDto {
    vcs_pull(root.into(), None, who, res).unwrap()
}

#[test]
fn two_devices_edit_different_values_and_end_with_the_same_file() {
    let t = Tmp::new("sync");
    let (a, b) = two_devices(&t);
    let msg = save_and_commit(&a, &buck(&[("f_sw", 250e3)]), &ada());
    assert_eq!(msg, "Buck 48 V to 12 V: f_sw 200 kHz → 250 kHz");
    save_and_commit(&b, &buck(&[("v_in", 60.0)]), &bob());
    // A pushes first; B's push is refused until it pulled (merge by meaning).
    vcs_push(a.clone(), None).unwrap();
    let err = vcs_push(b.clone(), None).unwrap_err();
    assert!(err.starts_with("[not_fast_forward]"), "{err}");
    let o = pull(&b, bob(), VcsResolutionsDto::default());
    assert_eq!(o.kind, VcsPullKindDto::Merged);
    assert_eq!(vcs_status(b.clone()).unwrap().ahead, 2);
    vcs_push(b.clone(), None).unwrap();
    let o = pull(&a, ada(), VcsResolutionsDto::default());
    assert_eq!(o.kind, VcsPullKindDto::FastForward);
    assert_eq!(project_text(&a), project_text(&b));
    assert_eq!(project_text(&a), buck(&[("f_sw", 250e3), ("v_in", 60.0)]));
    let s = vcs_status(a.clone()).unwrap();
    assert_eq!((s.ahead, s.behind, s.changes.len()), (0, 0, 0));
}

#[test]
fn the_same_value_edited_on_both_devices_is_a_conflict_with_units() {
    let t = Tmp::new("conflict");
    let (a, b) = two_devices(&t);
    save_and_commit(&a, &buck(&[("f_sw", 250e3)]), &ada());
    vcs_push(a.clone(), None).unwrap();
    save_and_commit(&b, &buck(&[("f_sw", 300e3)]), &bob());
    let o = pull(&b, bob(), VcsResolutionsDto::default());
    assert_eq!(o.kind, VcsPullKindDto::Conflicts);
    assert_eq!(o.conflicts.len(), 1);
    let f = &o.conflicts[0];
    assert_eq!(f.path, "projects/buck-48-v-to-12-v.jouleon");
    assert_eq!(f.title, "Buck 48 V to 12 V");
    assert_eq!(
        f.values,
        [VcsValueConflictDto {
            path: "study.operating_point.f_sw".into(),
            base: Some("200 kHz".into()),
            ours: Some("300 kHz".into()),
            theirs: Some("250 kHz".into()),
        }]
    );
    // Nothing changed on disk; resolving with theirs merges.
    assert_eq!(project_text(&b), buck(&[("f_sw", 300e3)]));
    let res = VcsResolutionsDto {
        values: vec![VcsValueResolutionDto {
            file: f.path.clone(),
            path: f.values[0].path.clone(),
            side: VcsSideDto::Theirs,
        }],
        files: vec![],
    };
    assert_eq!(pull(&b, bob(), res).kind, VcsPullKindDto::Merged);
    assert_eq!(project_text(&b), buck(&[("f_sw", 250e3)]));
    // "Both as copies" keeps mine and adds theirs next to it.
    save_and_commit(&a, &buck(&[("i_out", 25.0)]), &ada());
    vcs_push(a.clone(), None).unwrap();
    save_and_commit(&b, &buck(&[("f_sw", 250e3), ("i_out", 30.0)]), &bob());
    let o = pull(&b, bob(), VcsResolutionsDto::default());
    assert_eq!(o.kind, VcsPullKindDto::Conflicts);
    let res = VcsResolutionsDto {
        values: vec![],
        files: vec![VcsFileResolutionDto {
            file: o.conflicts[0].path.clone(),
            choice: VcsFileChoiceDto::Both,
        }],
    };
    assert_eq!(pull(&b, bob(), res).kind, VcsPullKindDto::Merged);
    let copies = std::fs::read_dir(Path::new(&b).join("projects"))
        .unwrap()
        .count();
    assert_eq!(copies, 2);
}

#[test]
fn offline_push_reports_network_and_commits_wait() {
    let t = Tmp::new("offline");
    let a = t.path("a");
    vcs_init(a.clone(), "W".into(), ada()).unwrap();
    save_and_commit(&a, &buck(&[]), &ada());
    vcs_set_remote(a.clone(), t.path("missing.git")).unwrap();
    let err = vcs_push(a.clone(), None).unwrap_err();
    assert!(err.starts_with("[network]"), "{err}");
    assert_eq!(vcs_status(a.clone()).unwrap().ahead, 2);
    // Errors never carry credentials.
    let secret = VcsCredentialsDto {
        username: "u".into(),
        token: "very-secret-token".into(),
    };
    assert!(!format!("{secret:?}").contains("very-secret"));
    let err = vcs_clone(
        "https://u:very-secret-token@127.0.0.1:1/x.git".into(),
        t.path("c"),
        Some(secret),
    )
    .unwrap_err();
    assert!(!err.contains("very-secret"), "{err}");
}

#[test]
fn releases_versions_and_compare_show_exactly_the_changed_values() {
    let t = Tmp::new("release");
    let remote = bare(&t.path("remote.git"));
    let a = t.path("a");
    vcs_init(a.clone(), "W".into(), ada()).unwrap();
    vcs_set_remote(a.clone(), remote.clone()).unwrap();
    save_and_commit(&a, &buck(&[]), &ada());
    let rel = vcs_relative_path(a.clone(), existing_project(&a).unwrap()).unwrap();
    let prefix = vcs_release_prefix(rel.clone());
    assert_eq!(prefix, "project/buck-48-v-to-12-v/");
    let s = vcs_next_versions(a.clone(), prefix.clone()).unwrap();
    assert_eq!((s.last, s.minor.as_str()), (None, "1.0.0"));
    let r = vcs_release(
        a.clone(),
        prefix.clone(),
        "1.0.0".into(),
        "First".into(),
        ada(),
        None,
    )
    .unwrap();
    assert_eq!(r.tag, "project/buck-48-v-to-12-v/v1.0.0");
    assert!(r.pushed, "{:?}", r.push_error);
    save_and_commit(&a, &buck(&[("f_sw", 250e3), ("i_out", 25.0)]), &ada());
    let s = vcs_next_versions(a.clone(), prefix.clone()).unwrap();
    assert_eq!(
        (s.last.as_deref(), s.minor.as_str()),
        (Some("1.0.0"), "1.1.0")
    );
    vcs_release(
        a.clone(),
        prefix.clone(),
        s.minor,
        String::new(),
        ada(),
        None,
    )
    .unwrap();
    assert!(vcs_release(
        a.clone(),
        prefix.clone(),
        "x.y".into(),
        String::new(),
        ada(),
        None
    )
    .unwrap_err()
    .starts_with("[invalid]"));
    let tags = vcs_tags(a.clone(), prefix.clone()).unwrap();
    let versions: Vec<_> = tags.iter().map(|t| t.version.clone().unwrap()).collect();
    assert_eq!(versions, ["1.1.0", "1.0.0"]);
    assert_eq!(tags[1].message, "First");
    let d = vcs_diff(
        a.clone(),
        tags[1].name.clone(),
        Some(tags[0].name.clone()),
        Some(rel.clone()),
    )
    .unwrap();
    assert_eq!(d.len(), 1);
    let mut changes: Vec<_> = d[0]
        .changes
        .iter()
        .map(|c| (c.path.as_str(), c.old.as_deref(), c.new.as_deref()))
        .collect();
    changes.sort();
    assert_eq!(
        changes,
        [
            (
                "study.operating_point.f_sw",
                Some("200 kHz"),
                Some("250 kHz")
            ),
            ("study.operating_point.i_out", Some("20 A"), Some("25 A")),
        ]
    );
    // The tagged version opens read-only as a value table.
    let old = vcs_file_at(a.clone(), tags[1].name.clone(), rel.clone())
        .unwrap()
        .unwrap();
    let rows = vcs_values(old).unwrap();
    assert!(rows
        .iter()
        .any(|r| r.path == "study.operating_point.f_sw" && r.new.as_deref() == Some("200 kHz")));
    // The tags reached the remote.
    vcs_push(a.clone(), None).unwrap();
    let b = t.path("b");
    vcs_clone(remote, b.clone(), None).unwrap();
    assert_eq!(vcs_tags(b, prefix).unwrap().len(), 2);
}

#[test]
fn branches_merge_history_restore_and_discard() {
    let t = Tmp::new("branches");
    let a = t.path("a");
    vcs_init(a.clone(), "W".into(), ada()).unwrap();
    save_and_commit(&a, &buck(&[]), &ada());
    vcs_create_branch(a.clone(), "faster".into()).unwrap();
    vcs_switch_branch(a.clone(), "faster".into()).unwrap();
    save_and_commit(&a, &buck(&[("f_sw", 400e3)]), &ada());
    // A switch with unsaved changes is refused; discarding drops them.
    std::fs::write(existing_project(&a).unwrap(), buck(&[("v_in", 1.0)])).unwrap();
    let err = vcs_switch_branch(a.clone(), "main".into()).unwrap_err();
    assert!(err.starts_with("[uncommitted]"), "{err}");
    let s = vcs_discard_changes(a.clone()).unwrap();
    assert!(s.changes.is_empty());
    let s = vcs_switch_branch(a.clone(), "main".into()).unwrap();
    assert_eq!(s.branch.as_deref(), Some("main"));
    assert_eq!(project_text(&a), buck(&[]));
    save_and_commit(&a, &buck(&[("v_in", 60.0)]), &ada());
    let o = vcs_merge_branch(
        a.clone(),
        "faster".into(),
        ada(),
        VcsResolutionsDto::default(),
    )
    .unwrap();
    assert_eq!(o.kind, VcsPullKindDto::Merged);
    assert_eq!(project_text(&a), buck(&[("f_sw", 400e3), ("v_in", 60.0)]));
    let branches = vcs_branches(a.clone()).unwrap();
    let names: Vec<_> = branches
        .iter()
        .map(|b| (b.name.as_str(), b.current))
        .collect();
    assert_eq!(names, [("faster", false), ("main", true)]);
    vcs_delete_branch(a.clone(), "faster".into()).unwrap();
    // History of the project: both edits with readable changes, newest first.
    let rel = vcs_relative_path(a.clone(), existing_project(&a).unwrap()).unwrap();
    let h = vcs_history(a.clone(), Some(rel.clone()), 50).unwrap();
    let summaries: Vec<_> = h.iter().map(|c| c.commit.summary.as_str()).collect();
    assert!(summaries.contains(&"Buck 48 V to 12 V: f_sw 200 kHz → 400 kHz"));
    assert!(summaries.contains(&"Buck 48 V to 12 V: v_in 48 V → 60 V"));
    let first = h.last().unwrap();
    assert_eq!(first.commit.author, "Ada");
    // Restore the first state as a new commit.
    let id = vcs_restore(a.clone(), first.commit.id.clone(), rel, ada()).unwrap();
    assert!(id.is_some());
    assert_eq!(project_text(&a), buck(&[]));
    assert!(vcs_status(a.clone()).unwrap().changes.is_empty());
    // A GitHub remote gives a compare page; a local one none.
    assert_eq!(
        vcs_pull_request_url(a.clone(), "x".into(), "main".into()).unwrap(),
        None
    );
    vcs_set_remote(a.clone(), "https://github.com/acme/parts.git".into()).unwrap();
    let url = vcs_pull_request_url(a.clone(), "x".into(), "main".into())
        .unwrap()
        .unwrap();
    assert!(
        url.starts_with("https://github.com/acme/parts/compare/"),
        "{url}"
    );
}

/// A library file text with one example MOSFET `id`.
fn library_with(id: &str) -> String {
    let base = jouleon_library::builtin().into_iter().next().unwrap();
    let mut part = base;
    part.id = id.into();
    part.description = format!("{id} example part");
    jouleon_library::to_json(&[part]).unwrap()
}

#[test]
fn workspace_library_and_pinned_team_library() {
    let t = Tmp::new("library");
    // Own library: library file text ↔ record files.
    let a = t.path("a");
    vcs_init(a.clone(), "W".into(), ada()).unwrap();
    assert_eq!(vcs_library_load(a.clone()).unwrap(), None);
    vcs_library_save(a.clone(), library_with("example-own")).unwrap();
    let record = Path::new(&a).join(vcs_library_record_path("example-own".into()));
    assert!(record.is_file(), "{}", record.display());
    let back = vcs_library_load(a.clone()).unwrap().unwrap();
    let ids: Vec<_> = user_library_components(back.clone())
        .unwrap()
        .into_iter()
        .map(|c| c.id)
        .collect();
    assert_eq!(ids, ["example-own"]);
    assert_eq!(vcs_commit_message(a.clone()).unwrap(), "Add example-own");
    vcs_commit_all(a.clone(), "lib".into(), ada()).unwrap();
    // Team library: its own workspace with two released versions.
    let team_remote = bare(&t.path("team.git"));
    let team = t.path("team");
    vcs_init(team.clone(), "Team parts".into(), bob()).unwrap();
    vcs_set_remote(team.clone(), team_remote.clone()).unwrap();
    vcs_library_save(team.clone(), library_with("example-team-a")).unwrap();
    vcs_commit_all(team.clone(), "a".into(), bob()).unwrap();
    vcs_release(
        team.clone(),
        "library/".into(),
        "1.0.0".into(),
        String::new(),
        bob(),
        None,
    )
    .unwrap();
    vcs_library_save(team.clone(), library_with("example-team-b")).unwrap();
    vcs_commit_all(team.clone(), "b".into(), bob()).unwrap();
    vcs_release(
        team.clone(),
        "library/".into(),
        "1.1.0".into(),
        String::new(),
        bob(),
        None,
    )
    .unwrap();
    vcs_push(team.clone(), None).unwrap();
    let url = team_remote.clone();
    let pin = VcsPinnedLibraryDto {
        name: "team".into(),
        url: team_remote,
        tag: "library/v1.0.0".into(),
    };
    let m = vcs_pin_library(a.clone(), pin.clone()).unwrap();
    assert_eq!(m.libraries, std::slice::from_ref(&pin));
    let lib = vcs_team_library(a.clone(), "team".into(), url.clone(), None).unwrap();
    assert_eq!(lib.newer_tag.as_deref(), Some("library/v1.1.0"));
    assert!(!lib.offline);
    let ids: Vec<_> = user_library_components(lib.library_json.clone().unwrap())
        .unwrap()
        .into_iter()
        .map(|c| c.id)
        .collect();
    assert_eq!(ids, ["example-team-a"]);
    // The cache clone is not part of the workspace's changes.
    let s = vcs_status(a.clone()).unwrap();
    let paths: Vec<_> = s.changes.iter().map(|c| c.path.as_str()).collect();
    assert_eq!(paths, ["jouleon-workspace.json"]);
    // Update the pin; then the parts of 1.1.0 and no newer tag.
    vcs_pin_library(
        a.clone(),
        VcsPinnedLibraryDto {
            tag: "library/v1.1.0".into(),
            ..pin
        },
    )
    .unwrap();
    let lib = vcs_team_library(a.clone(), "team".into(), url.clone(), None).unwrap();
    assert_eq!(lib.newer_tag, None);
    let joined = vcs_join_libraries(Some(back), vec![lib.library_json.unwrap()])
        .unwrap()
        .unwrap();
    let mut ids: Vec<_> = user_library_components(joined)
        .unwrap()
        .into_iter()
        .map(|c| c.id)
        .collect();
    ids.sort();
    assert_eq!(ids, ["example-own", "example-team-b"]);
    assert_eq!(vcs_unpin_library(a, "team".into()).unwrap().libraries, []);
}
