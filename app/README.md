# Jouleon App (Flutter)

Desktop first (Windows, Linux); Android, macOS and iOS later from the same code. The Apple
platform folders stay in the tree but are not built or tested until the Apple milestone (v4.0.0).
The app contains no physics. All calculations run in the Rust core through
`flutter_rust_bridge` (crate `jouleon-ffi`).

The platform folders (`linux/`, `windows/`, `macos/`, `android/`, `ios/`), the Cargokit build
glue (`rust_builder/`) and the generated Dart bindings (`lib/src/rust/`) are committed.

## Requirements

- Flutter SDK (stable) >= 3.47 (tested with 3.50.1); the app uses `package:material_ui`.
- Rust (stable). Cargokit builds `jouleon-ffi` during `flutter build` / `flutter run`.
- Linux desktop: `clang cmake ninja-build pkg-config libgtk-3-dev libsecret-1-dev` (libsecret:
  token store of Git workspaces, `flutter_secure_storage`; Flutter's Linux setup also lists
  `liblzma-dev libstdc++-12-dev`).
- Mobile: Android NDK / Xcode.
- Bridge code generator, same version as `flutter_rust_bridge` in `pubspec.yaml` and
  `jouleon-ffi/Cargo.toml`:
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

`test/buck_rust_test.dart` and `test/plot_rust_test.dart` call the real Rust library (`../target/{debug,release}/libjouleon_ffi.*`,
or the path in `JOULEON_FFI_LIB`). The other tests run without Rust.

## Plots

`lib/src/widgets/line_plot.dart` (`LinePlot`) draws long series with pan and zoom (drag, mouse
wheel, `+`/`-`, arrow keys, double click or `0` for the whole range). It never holds the full
series: on every view change it asks a callback for the samples of the visible range at one
column per physical pixel. The plot screen backs that callback with an opaque Rust `Waveform`
(`jouleon-ffi/src/api.rs`), whose `decimate` keeps the min and max sample per column
(`jouleon-ffi/src/decimate.rs`), so at most `2 · width` samples cross the bridge.

Frame timing in a real app run (profile mode; on a headless Linux box wrap it in
`xvfb-run -a`, which renders in software, so its raster times are not representative):

```bash
flutter drive --profile -d linux \
  --driver=test_driver/perf_driver.dart --target=integration_test/plot_perf_test.dart
# summary: build/plot_frame_timing.timeline_summary.json
```

## Field page ("Field 2D")

`lib/src/features/field2d/` solves a `jouleon-fem2d` template in Rust (`field2d_eddy_field_map`,
`field2d_rac_sweep`, `field2d_electrostatic` in `jouleon-ffi/src/api.rs`) and shows the
field map with `lib/src/widgets/field_map_view.dart`: one `drawVertices` call for all triangles
(colour per triangle from `lib/src/widgets/colormap.dart`, viridis, linear or log), hairline
region outlines from Rust, legend with the unit, mouse-wheel zoom, drag to pan, double click
or `0` for the whole map. Rust decimates the map to at most 10 000 triangles. "Apply to
project" writes the F_R(f) table (or, for the foil winding, the field-solver
specification) into the buck inductor of the open project.

Pages with several sections (this one, project, results, magnetics, settings, ...) use
`lib/src/widgets/outline_page.dart`: each `OutlineHeading` is an entry of the outline at the right
edge, which jumps to it. Long lists of the free geometry (more than eight shapes or conductors)
are closed rows (`long_list.dart`); build only what is open, a wound core has over 70 of each.

Frame timing of a 10 000-triangle field image:

```bash
flutter drive --profile -d linux \
  --driver=test_driver/perf_driver.dart --target=integration_test/field_perf_test.dart
# summary: build/field_frame_timing.timeline_summary.json
```

## Assistant and datasheet import

`lib/src/features/assistant/` is the built-in assistant (P6-APP-01): a side panel (rail button or
Ctrl+Shift+A) with streamed answers, a collapsible tool-call trace per answer and the numbers the
guard of `jouleon-ai` could not trace to a tool result highlighted. Every number comes from the
shared tools in Rust (`assistant_create` / `assistant_send` in `jouleon-ffi/src/api.rs`).

Settings → Assistant: **off** (default, nothing is loaded), **local model** (a `.gguf` file run by
llama.cpp, or a recommended model downloaded into `<data dir>/models` with a SHA-256 check of
every file; models without a verified hash are only linked) or **cloud** (Anthropic API, only
after the opt-in dialog is ticked). Settings are stored in `assistant.json` in Jouleon's config
folder (mode 600 on Linux/macOS), the cloud API key in the key store of the operating system; only
where there is none (Linux without a Secret Service) it is in that file as well.
The data dir is `$XDG_DATA_HOME/jouleon` (`~/.local/share/jouleon`), `~/Library/Application
Support/jouleon` or `%LOCALAPPDATA%\jouleon`.

The local backend makes the desktop build compile llama.cpp (cmake and a C++ compiler, already in
the Linux requirements above; the first build takes several minutes). Mobile builds link the
cloud backend only.

Settings → own part library: "Import datasheet …" reads a PDF in Rust
(`datasheet_extract`), shows every proposed value with unit as printed, page, quote and origin,
and saves the record into `<data dir>/user_library.json` only after every stored value is
confirmed or entered (`datasheet_save_to_library`). With the assistant on, "Complete with
assistant" adds the values it proposes through the `propose_component` tool, unconfirmed.

## After changing `jouleon-ffi/src/api.rs`

```bash
cd app
flutter_rust_bridge_codegen generate
```

Commit the changed files in `lib/src/rust/` and `jouleon-ffi/src/frb_generated.rs`
together with `api.rs`.
