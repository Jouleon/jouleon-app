// The PLECS import against the real Rust library: file → operating point → preview → user
// library. The file is the example of `jouleon-io` with round numbers; the expected values are
// worked out by hand from its tables.
//
// Needs the native library built first, see test/support/rust_library.dart.
import 'dart:io';

import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_rust_bridge/flutter_rust_bridge_for_generated.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:jouleon/src/features/datasheet/datasheet_import.dart';
import 'package:jouleon/src/features/datasheet/plecs_import.dart';
import 'package:jouleon/src/rust/api.dart';
import 'package:jouleon/src/rust/frb_generated.dart';
import 'package:material_ui/material_ui.dart';

import '../support/l10n.dart';
import '../support/rust_library.dart';

class _Store implements UserLibraryStore {
  String? json;

  @override
  String? get location => null;

  @override
  Future<String?> load() async => json;

  @override
  Future<void> save(String json) async => this.json = json;
}

final _example = File(
  '../jouleon-ffi/tests/shared/jouleon-io/data/plecs_example.xml',
).readAsBytesSync();

void main() {
  setUpAll(() async {
    await RustLib.init(
      externalLibrary: ExternalLibrary.open(rustLibraryPath()),
    );
  });

  Future<_Store> open(WidgetTester tester, {List<int>? file}) async {
    tester.view.physicalSize = const Size(1200, 1400);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);
    final store = _Store();
    await tester.pumpWidget(
      ProviderScope(
        overrides: [
          userLibraryStoreProvider.overrideWithValue(store),
          plecsPickerProvider.overrideWithValue(
            () async => (name: 'part.xml', bytes: file ?? _example),
          ),
        ],
        child: l10nApp(home: const Scaffold(body: DatasheetView())),
      ),
    );
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const Key('library.importPlecs')));
    await tester.pumpAndSettle();
    return store;
  }

  String value(WidgetTester tester, String key) =>
      tester.widget<Text>(find.byKey(Key('plecs.value.$key'))).data!;

  Future<void> enter(WidgetTester tester, String key, String text) async {
    final f = find.byKey(Key('plecs.$key'));
    await tester.ensureVisible(f);
    await tester.enterText(f, text);
    await tester.pumpAndSettle();
  }

  testWidgets('values follow the operating point and are saved', (
    tester,
  ) async {
    final store = await open(tester);
    // Proposal: 50 A, 800 V, 25 °C, 4 Ω.
    expect(value(tester, 'e_on'), '200 µJ');
    expect(value(tester, 'e_off'), '80 µJ');
    expect(value(tester, 'r_ds_on'), '44 mΩ');
    expect(value(tester, 'r_th_jc'), '500 mK/W');

    // 200 µJ · 1.8/1.2 (10 Ω) · 1.1 (125 °C); 44 mΩ · 1.4.
    await enter(tester, 'tj', '125');
    await enter(tester, 'variable.Rgon', '10');
    expect(value(tester, 'e_on'), '330 µJ');
    expect(value(tester, 'r_ds_on'), '61,6 mΩ');

    // Outside the tables: no value and no saving.
    await enter(tester, 'i', '500');
    expect(value(tester, 'e_on'), '–');
    expect(find.byKey(const Key('plecs.valuesError')), findsOneWidget);
    final save = find.byKey(const Key('plecs.save'));
    expect(tester.widget<FilledButton>(save).onPressed, isNull);
    await enter(tester, 'i', '50');

    // The reviewer is required.
    await enter(tester, 'id', 'my-mosfet');
    await tester.tap(save);
    await tester.pumpAndSettle();
    expect(find.byKey(const Key('plecs.error')), findsOneWidget);
    expect(store.json, isNull);

    await enter(tester, 'reviewer', 'Ada');
    await tester.tap(save);
    await tester.pumpAndSettle();
    expect(find.byKey(const Key('library.part.my-mosfet')), findsOneWidget);
    final part = userLibraryComponents(userLibraryJson: store.json!).single;
    expect(part.id, 'my-mosfet');
    expect(part.datasheet!.title, 'PLECS thermal model example-sic-mosfet');
    expect(part.datasheet!.page, contains('Rgon = 10'));
  });

  testWidgets('a second part keeps the first one', (tester) async {
    final store = await open(tester);
    for (final id in ['part-1', 'part-2']) {
      await enter(tester, 'id', id);
      await enter(tester, 'reviewer', 'Ada');
      await tester.tap(find.byKey(const Key('plecs.save')));
      await tester.pumpAndSettle();
      if (id == 'part-1') {
        // The message "saved" lies over the buttons for a moment.
        await tester.pump(const Duration(seconds: 5));
        await tester.pumpAndSettle();
        await tester.tap(find.byKey(const Key('library.importPlecs')));
        await tester.pumpAndSettle();
      }
    }
    final parts = userLibraryComponents(userLibraryJson: store.json!);
    expect(parts.map((p) => p.id), ['part-1', 'part-2']);
  });

  testWidgets('another file is an error on the card', (tester) async {
    await open(tester, file: '<svg/>'.codeUnits);
    expect(find.byType(PlecsImportForm), findsNothing);
    expect(
      tester.widget<Text>(find.byKey(const Key('library.error'))).data,
      contains('PLECS file'),
    );
  });

  testWidgets('a diode can be looked at, not saved', (tester) async {
    final diode = String.fromCharCodes(_example)
        .replaceAll('type="MOSFET with Diode"', 'type="Diode"');
    await open(tester, file: diode.codeUnits);
    expect(find.byKey(const Key('plecs.notMosfet')), findsOneWidget);
    final save = find.byKey(const Key('plecs.save'));
    expect(tester.widget<FilledButton>(save).onPressed, isNull);
  });
}
