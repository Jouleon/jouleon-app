// Locates the native jouleon-ffi library for tests that call the real Rust code.
//
// Build it first, from the repository root: `cargo build -p jouleon-ffi` (or `--release`).
// The path can be overridden with the environment variable JOULEON_FFI_LIB.
import 'dart:io';

/// Path of the built `jouleon_ffi` library; throws a [StateError] with build hints if missing.
String rustLibraryPath() {
  final override = Platform.environment['JOULEON_FFI_LIB'];
  if (override != null && override.isNotEmpty) return override;
  final name = Platform.isWindows
      ? 'jouleon_ffi.dll'
      : Platform.isMacOS
      ? 'libjouleon_ffi.dylib'
      : 'libjouleon_ffi.so';
  // `flutter test` runs with app/ as working directory; the Cargo target dir is at the root.
  for (final profile in ['debug', 'release']) {
    final path = '../target/$profile/$name';
    if (File(path).existsSync()) return path;
  }
  throw StateError(
    'Rust library $name not found in ../target/{debug,release}. '
    'Run `cargo build -p jouleon-ffi` from the repository root '
    'or set JOULEON_FFI_LIB.',
  );
}
