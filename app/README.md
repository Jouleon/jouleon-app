# Jouleon App (Flutter)

Desktop first (Windows, Linux, macOS); Android and iOS from the same code.
The app contains no physics. All calculations run in the Rust core through
`flutter_rust_bridge` (crate `crates/jouleon-ffi`).

The platform folders (`linux/`, `windows/`, `macos/`, `android/`, `ios/`), the Cargokit build
glue (`rust_builder/`) and the generated Dart bindings (`lib/src/rust/`) are committed.

## Requirements

- Flutter SDK (stable) >= 3.47 (tested with 3.50.1); the app uses `package:material_ui`.
- Rust (stable). Cargokit builds `crates/jouleon-ffi` during `flutter build` / `flutter run`.
- Linux desktop: `clang cmake ninja-build pkg-config libgtk-3-dev` (Flutter's Linux setup also
  lists `liblzma-dev libstdc++-12-dev`).
- Mobile: Android NDK / Xcode.
- Bridge code generator, same version as `flutter_rust_bridge` in `pubspec.yaml` and
  `crates/jouleon-ffi/Cargo.toml`:
  `cargo install flutter_rust_bridge_codegen --version 2.13.0 --locked`

## Run

```bash
cd app
flutter pub get
flutter run -d linux     # or windows / macos / an Android or iOS device
```

## Check

```bash
cargo build -p jouleon-ffi   # from the repository root; test/buck_rust_test.dart loads this library
cd app
flutter analyze
flutter test
flutter build linux
```

`test/buck_rust_test.dart` calls the real Rust library (`../target/{debug,release}/libjouleon_ffi.*`,
or the path in `JOULEON_FFI_LIB`). The other tests run without Rust.

## After changing `crates/jouleon-ffi/src/api.rs`

```bash
cd app
flutter_rust_bridge_codegen generate
```

Commit the changed files in `lib/src/rust/` and `crates/jouleon-ffi/src/frb_generated.rs`
together with `api.rs`.
