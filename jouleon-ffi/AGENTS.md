# jouleon-ffi – agent notes

Owner role: `flutter-app` · Full instructions: [docs/agents/implementation/app.md](https://github.com/jouleon/jouleon/blob/main/docs/agents/implementation/app.md)

- Thin layer for `flutter_rust_bridge`: data structs and calls, no logic.
- `src/api.rs` is a contract for the generated Dart code: after a change run `flutter_rust_bridge_codegen generate` and commit `app/lib/src/rust/` in the same PR.

Repository-wide rules: [AGENTS.md](../AGENTS.md) (this repo) and [AGENTS.md of the umbrella repo](https://github.com/jouleon/jouleon/blob/main/AGENTS.md).
