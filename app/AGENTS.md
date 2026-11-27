# app – agent notes

Owner role: `flutter-app` · Full instructions: [docs/agents/implementation/app.md](../docs/agents/implementation/app.md)

- No physics in Dart; every number comes from Rust via `jouleon-ffi`. Display unit formatting in one place.
- Desktop first (mouse, keyboard, large plots). Mobile layouts in phase 7.
- `lib/src/rust/` is generated; do not edit by hand.
- Done: `flutter analyze` clean, `flutter test` passes. If Flutter is not available, say so in the PR.

Repository-wide rules: [AGENTS.md](../AGENTS.md).
