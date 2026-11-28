// End-to-end widget test against the real Rust library (crates/jouleon-ffi).
//
// Needs the native library built first, from the repository root:
//   cargo build -p jouleon-ffi
// The path can be overridden with the environment variable JOULEON_FFI_LIB.
import 'dart:io';

import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_rust_bridge/flutter_rust_bridge_for_generated.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:jouleon/src/app.dart';
import 'package:material_ui/material_ui.dart';
import 'package:jouleon/src/rust/api.dart';
import 'package:jouleon/src/rust/frb_generated.dart';

String _libraryPath() {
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

void main() {
  setUpAll(() async {
    await RustLib.init(externalLibrary: ExternalLibrary.open(_libraryPath()));
  });

  test(
    'buck losses via the bridge are positive and heat the junction',
    () async {
      final parts = listComponents();
      expect(parts, isNotEmpty);
      final r = await buckLosses(
        input: BuckInput(
          vIn: 48,
          vOut: 12,
          iOut: 20,
          iRipple: 4,
          fSw: 200e3,
          highSide: parts.first.id,
          lowSide: parts.first.id,
          tAmbient: 40,
          rThCaseAmbient: 2,
        ),
      );
      expect(r.totalW, greaterThan(0));
      // The total is reported by Rust; the UI only displays it. Check the bridge maps all fields.
      expect(
        r.totalW,
        closeTo(
          r.highSideConductionW + r.highSideSwitchingW + r.lowSideConductionW,
          1e-9 * r.totalW,
        ),
      );
      expect(r.highSideTJ, greaterThan(40));
      expect(r.lowSideTJ, greaterThan(40));
    },
  );

  test('invalid operating point returns the Rust error', () async {
    final id = listComponents().first.id;
    await expectLater(
      buckLosses(
        input: BuckInput(
          vIn: 12,
          vOut: 48,
          iOut: 20,
          iRipple: 4,
          fSw: 200e3,
          highSide: id,
          lowSide: id,
          tAmbient: 40,
          rThCaseAmbient: 2,
        ),
      ),
      throwsA(anything),
    );
  });

  testWidgets('buck screen shows losses computed in Rust', (tester) async {
    tester.view.physicalSize = const Size(1280, 800);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);
    await tester.pumpWidget(const ProviderScope(child: JouleonApp()));
    expect(find.textContaining('Rust-Kern ${coreVersion()}'), findsOneWidget);

    await tester.tap(find.byKey(const Key('buck.calculate')));
    // The Rust call completes on a real thread, outside the fake test clock.
    for (
      var i = 0;
      i < 50 && find.byKey(const Key('buck.total')).evaluate().isEmpty;
      i++
    ) {
      await tester.runAsync(
        () => Future<void>.delayed(const Duration(milliseconds: 20)),
      );
      await tester.pump();
    }
    final total = tester
        .widget<Text>(find.byKey(const Key('buck.total')))
        .data!;
    expect(total, endsWith('W'));
    expect(find.byKey(const Key('buck.error')), findsNothing);
  });
}
