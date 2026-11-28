# app – agent notes

Owner role: `flutter-app` · Full instructions: [docs/agents/implementation/app.md](../docs/agents/implementation/app.md)

- No physics in Dart; every number comes from Rust via `jouleon-ffi`. Display unit formatting in one place.
- Desktop first (mouse, keyboard, large plots). Mobile layouts in phase 7.
- `lib/src/rust/` is generated; do not edit by hand.
- State management: **Riverpod** (`flutter_riverpod`). Do not mix in other state libraries.
- Material widgets come from `package:material_ui` (`package:flutter/material.dart` is deprecated since Flutter 3.47).
- Display units and SI-prefix parsing only in `lib/src/units.dart`.
- Done: `flutter analyze` clean, `flutter test` passes. If Flutter is not available, say so in the PR.

Repository-wide rules: [AGENTS.md](../AGENTS.md).
