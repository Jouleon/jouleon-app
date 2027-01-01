# jouleon-app – agent notes

Owner role: `flutter-app` · Full instructions: [docs/agents/implementation/app.md](https://github.com/jouleon/jouleon/blob/main/docs/agents/implementation/app.md)

- Flutter app in `app/` (rules in [app/AGENTS.md](app/AGENTS.md)) and its Rust bridge in
  `jouleon-ffi/` ([jouleon-ffi/AGENTS.md](jouleon-ffi/AGENTS.md)). No physics in Dart or in the
  bridge; every number comes from the building blocks pinned in `Cargo.toml`.
- `jouleon-ffi/src/api.rs` is a contract for the generated Dart code: after a change run
  `flutter_rust_bridge_codegen generate` in `app/` and commit `app/lib/src/rust/` and
  `jouleon-ffi/src/frb_generated.rs` in the same PR (CI checks that they are up to date).
- Check: `scripts/check.sh` (fmt, German-text check, clippy, Rust tests, flutter analyze and
  test); `--mobile` and `--wasm` add the Android and web build checks.
- Version = product version (`app/pubspec.yaml` = `Cargo.toml` workspace version); a new version
  on `main` is tagged by `.github/workflows/tag.yml`, and the umbrella repo builds the release
  from that tag. Do not change the version outside a release task.
- Book symbols (`app/lib/src/features/encyclopedia/`): explain the calculation that was made. The
  texts live in jouleon/jouleon-encyclopedia; `app/assets/encyclopedia/encyclopedia.json` is a copy
  of its bundle, written by `scripts/encyclopedia.sh` (`--check` compares) and never edited here. A
  new kind of result gets a `BookButton` or `CalculationSteps` with the article that describes it.
- Test data: `app/assets/examples/` and `jouleon-ffi/tests/shared/` are copies of files in the
  umbrella repo (`examples/projects/`) and in `jouleon-io` (`tests/`); `scripts/test-data.sh` and
  `scripts/check-all.sh` in the umbrella repo check them. Never edit a copy alone.

Repository-wide rules: [AGENTS.md](https://github.com/jouleon/jouleon/blob/main/AGENTS.md).
