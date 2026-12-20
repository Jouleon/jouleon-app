# app – agent notes

Owner role: `flutter-app` · Full instructions: [docs/agents/implementation/app.md](https://github.com/jouleon/jouleon/blob/main/docs/agents/implementation/app.md)

- No physics in Dart; every number comes from Rust via `jouleon-ffi`. Display unit formatting in one place.
- Desktop first (mouse, keyboard, large plots). Mobile layouts in phase 7.
- `lib/src/rust/` is generated; do not edit by hand.
- State management: **Riverpod** (`flutter_riverpod`). Do not mix in other state libraries.
- Material widgets come from `package:material_ui` (`package:flutter/material.dart` is deprecated since Flutter 3.47).
- Display units and SI-prefix parsing only in `lib/src/units.dart`.
- Texts: every user-facing string goes into the ARB files (`lib/l10n/`, German template + English), read with `context.l10n.<key>`; key convention, glossary and workflow in [lib/l10n/README.md](lib/l10n/README.md). Numbers are formatted only through `units.dart` (decimal comma in German), Rust error texts through `localizedError` & co. (`messages.dart`).
- Done: `flutter analyze` clean, `flutter test` passes. If Flutter is not available, say so in the PR.

Repository-wide rules: [AGENTS.md](../AGENTS.md) (this repo) and [AGENTS.md of the umbrella repo](https://github.com/jouleon/jouleon/blob/main/AGENTS.md).
