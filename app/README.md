# Jouleon App (Flutter)

Desktop first (Windows, Linux, macOS); Android and iOS from the same code.
The app contains no physics. All calculations run in the Rust core through
`flutter_rust_bridge` (crate `crates/jouleon-ffi`).

## One-time setup

Requirements: Flutter SDK (stable), Rust (stable), and for mobile the Android NDK / Xcode.

```bash
cd app

# 1. Generate the platform folders (only once, they are then committed)
flutter create --org dev.jouleon --project-name jouleon \
  --platforms=windows,linux,macos,android,ios .

# 2. Install the bridge code generator (same version as in pubspec.yaml)
cargo install flutter_rust_bridge_codegen --version 2.13.0

# 3. Add the bridge build glue (rust_builder/) and generate the Dart bindings
flutter_rust_bridge_codegen integrate --no-enable-integration-test   # if asked, keep main.dart
flutter_rust_bridge_codegen generate
```

`flutter_rust_bridge_codegen integrate` creates a sample Rust crate; point it to
`crates/jouleon-ffi` instead (`flutter_rust_bridge.yaml` already does this) and delete the
sample. The generated files land in `lib/src/rust/` and are committed.

## Run

```bash
flutter run -d linux     # or windows / macos / an Android or iOS device
```

## After changing `crates/jouleon-ffi/src/api.rs`

```bash
flutter_rust_bridge_codegen generate
```
