// The PLECS import against the real Rust library: file → operating point → preview → user
// library. The file is the example of `jouleon-io` with round numbers; the expected values are
// worked out by hand from its tables.
//
// Needs the native library built first, see test/support/rust_library.dart.
import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_rust_bridge/flutter_rust_bridge_for_generated.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:jouleon/src/features/datasheet/datasheet_import.dart';
import 'package:jouleon/src/features/datasheet/plecs_import.dart';
import 'package:jouleon/src/rust/api.dart';
import 'package:jouleon/src/rust/frb_generated.dart';
import 'package:jouleon/src/rust/plecs.dart';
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

  Future<_Store> open(
    WidgetTester tester, {
    List<int>? file,
    String? library,
    Future<void>? dialog,
  }) async {
    tester.view.physicalSize = const Size(1200, 1400);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);
    final store = _Store()..json = library;
    await tester.pumpWidget(
      ProviderScope(
        overrides: [
          userLibraryStoreProvider.overrideWithValue(store),
          plecsPickerProvider.overrideWithValue(() async {
            await dialog;
            return (name: 'part.xml', bytes: file ?? _example);
          }),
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
    expect(
      tester.widget<Text>(find.byKey(const Key('plecs.valuesError'))).data,
      startsWith('Einschaltenergie: Der Strom (500 A)'),
    );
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
    await enter(tester, 'revision', '2026-12');
    // Another point than the proposal in every entry.
    await enter(tester, 'i', '0,075k');
    await enter(tester, 'v', '600');
    await enter(tester, 'tj', '100');
    // Table 0.3 mJ, 1.5 (10 Ω), 1.075 (100 °C); 3.3 V / 75 A · 1.3.
    expect(value(tester, 'e_on'), '483,8 µJ');
    expect(value(tester, 'r_ds_on'), '57,2 mΩ');
    await enter(tester, 'vMax', '1.000');
    expect(find.text('= 1 V'), findsOneWidget);
    await enter(tester, 'vMax', '1000');
    await tester.ensureVisible(find.byKey(const Key('freewheel.diode')));
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const Key('freewheel.diode')));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Body-Diode oder andere pn-Diode').last);
    await tester.pumpAndSettle();
    expect(find.byKey(const Key('freewheel.other')), findsNothing);
    await tester.tap(save);
    await tester.pumpAndSettle();
    expect(find.byKey(const Key('library.part.my-mosfet')), findsOneWidget);
    final record =
        ((jsonDecode(store.json!) as Map)['parts'] as List).single as Map;
    expect(record['v_ds_max'], 1000);
    final e = record['electrical'] as Map;
    expect(e['i_ref'], 75);
    expect(e['v_ref'], 600);
    // The record holds the energies at 25 °C and their straight line through 175 °C:
    // 0.45 mJ and 1.15·0.45 mJ, 0.105 mJ and 0.1875 mJ.
    expect(e['e_on_ref'], closeTo(0.3e-3 * 1.5, 1e-12));
    expect(e['e_on_tc'], closeTo(0.15 / 150, 1e-9));
    expect(e['e_off_ref'], closeTo(0.105e-3, 1e-12));
    expect(e['e_off_tc'], closeTo((0.1875 / 0.105 - 1) / 150, 1e-9));
    expect(e['r_ds_on_25'], closeTo(0.044, 1e-12));
    expect(e['r_ds_on_tc'], closeTo(0.004, 1e-12));
    expect(e['freewheel'], {'e_on_diode': 'with_recovery'});
    final part = userLibraryComponents(userLibraryJson: store.json!).single;
    expect(part.id, 'my-mosfet');
    expect(part.datasheet!.title, 'PLECS thermal model example-sic-mosfet');
    expect(part.datasheet!.page, contains('Rgon = 10'));
    expect(part.datasheet!.revision, '2026-12');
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

  testWidgets('an import that started during the file dialog is kept', (
    tester,
  ) async {
    final dialog = Completer<void>();
    await open(tester, dialog: dialog.future);
    final container = ProviderScope.containerOf(
      tester.element(find.byType(DatasheetView)),
    );
    final first = (
      model: plecsRead(file: _example),
      file: _example,
      fileName: 'first.xml',
    );
    container.read(plecsDraftProvider.notifier).start(first);
    dialog.complete();
    await tester.pumpAndSettle();
    expect(container.read(plecsDraftProvider)?.fileName, 'first.xml');
  });

  testWidgets('cancel saves nothing', (tester) async {
    final store = await open(tester);
    await tester.tap(find.byKey(const Key('plecs.cancel')));
    await tester.pumpAndSettle();
    expect(find.byKey(const Key('library.empty')), findsOneWidget);
    expect(store.json, isNull);
  });

  testWidgets('a damaged library is not overwritten', (tester) async {
    final store = await open(tester, library: '{"broken": 1}');
    await enter(tester, 'id', 'a');
    await enter(tester, 'reviewer', 'Ada');
    await tester.tap(find.byKey(const Key('plecs.save')));
    await tester.pumpAndSettle();
    expect(find.byKey(const Key('plecs.error')), findsOneWidget);
    expect(store.json, '{"broken": 1}');
  });

  testWidgets('another file is an error on the card', (tester) async {
    await open(tester, file: '<svg/>'.codeUnits);
    expect(find.byType(PlecsImportForm), findsNothing);
    expect(
      tester.widget<Text>(find.byKey(const Key('library.error'))).data,
      'Die Datei ist kein thermisches Modell im PLECS-Format.',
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
