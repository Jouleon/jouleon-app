// The Bode view (jouleon/jouleon#427) against the real Rust library: choose a quantity, calculate, export,
// and keep the settings with the project. The curves are verified in `jouleon-core` and `jouleon-io`;
// here they must reach the page.
//
// Expected values, written out independently: an RC low-pass has 1/√2 (−3.0103 dB) and −45° at
// f = 1/(2πRC), and its input impedance there is R·(1 − j), √2·R.
import 'dart:convert';
import 'dart:io';
import 'dart:math' as math;

import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_rust_bridge/flutter_rust_bridge_for_generated.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:jouleon/l10n/l10n.dart';
import 'package:jouleon/src/features/frequency/frequency_controller.dart';
import 'package:jouleon/src/features/frequency/frequency_page.dart';
import 'package:jouleon/src/features/project/project_controller.dart';
import 'package:jouleon/src/features/schematic/schematic_api.dart';
import 'package:jouleon/src/features/schematic/schematic_controller.dart';
import 'package:jouleon/src/features/schematic/schematic_model.dart';
import 'package:jouleon/src/features/schematic/schematic_project.dart';
import 'package:jouleon/src/features/schematic/schematic_run.dart';
import 'package:jouleon/src/rust/frb_generated.dart';
import 'package:jouleon/src/rust/frequency.dart';
import 'package:jouleon/src/shell/app_view.dart';
import 'package:material_ui/material_ui.dart';

import '../support/l10n.dart';
import '../support/rust_library.dart';

class _Files implements SchematicFileSystem {
  final written = <String, String>{};

  @override
  Future<String?> pickOpen(SchematicFileKind kind) async => null;

  @override
  Future<String?> pickSave(
    SchematicFileKind kind, {
    required String suggestedName,
  }) async => suggestedName;

  @override
  Future<String> read(String path) async => written[path]!;

  @override
  Future<void> write(String path, String contents) async =>
      written[path] = contents;
}

void main() {
  setUp(() => setActiveLanguageCode('de'));
  setUpAll(() async {
    await RustLib.init(
      externalLibrary: ExternalLibrary.open(rustLibraryPath()),
    );
  });

  final files = _Files();

  ProviderContainer container() {
    final c = ProviderContainer(
      overrides: [schematicFileSystemProvider.overrideWithValue(files)],
    );
    addTearDown(c.dispose);
    return c;
  }

  /// The editor with the own circuit of the example [id].
  ProviderContainer example(String id) {
    final c = container();
    c
        .read(projectProvider.notifier)
        .openExample(File('assets/examples/$id.jouleon').readAsStringSync());
    c.read(schematicProjectLinkProvider).editProjectCircuit();
    expect(c.read(schematicLinkedProvider), isTrue);
    return c;
  }

  Finder k(String key) => find.byKey(Key(key));

  Future<void> pump(
    WidgetTester tester,
    ProviderContainer c, {
    Size size = const Size(1000, 2200),
  }) async {
    tester.view.physicalSize = size;
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);
    await tester.pumpWidget(
      UncontrolledProviderScope(
        container: c,
        child: l10nApp(home: const FrequencyPage()),
      ),
    );
    await tester.pumpAndSettle();
  }

  /// Presses the button and waits for the result.
  Future<FrequencyRunDto> calculate(
    WidgetTester tester,
    ProviderContainer c,
  ) async {
    await tester.runAsync(() async {
      await tester.tap(k('frequency.start'));
      await Future<void>.delayed(const Duration(milliseconds: 20));
      for (var i = 0; i < 1500 && c.read(frequencyProvider).running; i++) {
        await Future<void>.delayed(const Duration(milliseconds: 20));
      }
    });
    await tester.pumpAndSettle();
    final s = c.read(frequencyProvider);
    expect(s.error, isNull);
    return s.result!;
  }

  Future<void> choose(WidgetTester tester, Finder field, String item) async {
    await tester.tap(field);
    await tester.pumpAndSettle();
    await tester.tap(k(item).last);
    await tester.pumpAndSettle();
  }

  Future<void> enter(WidgetTester tester, String key, String text) async {
    final field = find.descendant(of: k(key), matching: find.byType(TextField));
    await tester.enterText(field, text);
    await tester.testTextInput.receiveAction(TextInputAction.done);
    await tester.pumpAndSettle();
  }

  Finder quantity(ProviderContainer c) => find.byKey(
    ValueKey((
      'frequency.quantity',
      c.read(frequencySettingsProvider).quantity,
    )),
  );

  testWidgets('RC low-pass: response, input impedance and table', (
    tester,
  ) async {
    final c = container();
    final api = SchematicApi();
    c
        .read(schematicProvider.notifier)
        .load(
          api.fromSpice('RC\nV1 in 0 1\nR1 in out 1k\nC1 out 0 1u\n.end\n'),
        );
    await pump(tester, c);
    final fc = 1 / (2 * math.pi * 1e3 * 1e-6);
    // Without a switch the page starts with the source.
    expect(c.read(frequencySettingsProvider).input, SmallSignalDto.source);
    await enter(tester, 'frequency.fMin', '${fc / 10}'.replaceAll('.', ','));
    await enter(tester, 'frequency.fMax', '${fc * 10}'.replaceAll('.', ','));
    await enter(tester, 'frequency.points', '3');
    final r = await calculate(tester, c);
    expect(r.curves.single.name, 'v(out)');
    expect(r.f[1], closeTo(fc, 1e-6 * fc));
    expect(r.curves.single.db[1], closeTo(-3.0103, 1e-3));
    expect(r.curves.single.phase[1], closeTo(-45, 1e-3));
    expect(r.notes, isEmpty);
    expect(k('frequency.magnitude'), findsOneWidget);
    expect(k('frequency.phase'), findsOneWidget);
    expect(k('frequency.margins'), findsNothing);

    await tester.runAsync(() => tester.tap(k('frequency.csv')));
    await tester.pumpAndSettle();
    final csv = files.written.values.last.trim().split('\n');
    expect(csv, hasLength(4));
    expect(csv.first, contains('v(out)'));

    // Another quantity: the old curves are marked.
    await choose(tester, quantity(c), 'frequency.quantity.inputImpedance');
    expect(k('frequency.outdated'), findsOneWidget);
    final z = await calculate(tester, c);
    expect(k('frequency.outdated'), findsNothing);
    expect(z.curves.single.unit, 'Ω');
    expect(
      math.pow(10, z.curves.single.db[1] / 20),
      closeTo(1e3 * math.sqrt2, 0.1),
    );

    // A range upside down is named and not stored.
    await enter(tester, 'frequency.fMax', '1');
    expect(k('frequency.error'), findsOneWidget);
    expect(c.read(frequencySettingsProvider).fMax, closeTo(10 * fc, 1e-6 * fc));
  });

  testWidgets('loop gain of the controlled buck, stored with the project', (
    tester,
  ) async {
    final c = example('controlled-buck');
    await pump(tester, c);
    await choose(tester, quantity(c), 'frequency.quantity.loopGain');
    expect(c.read(frequencySettingsProvider).loopOutput, 'duty');
    await enter(tester, 'frequency.points', '8');
    // The switch of the load step disturbs the measurement: no margins, and a note says why.
    final disturbed = await calculate(tester, c);
    expect(disturbed.margins, isNull);
    expect(k('frequency.margins'), findsNothing);
    expect(k('frequency.note.slow_switch'), findsOneWidget);
    final symbols = c.read(schematicProvider).doc.symbols;
    final step = {
      for (final name in ['S_step', 'R_step'])
        symbols.indexWhere((s) => s.name == name),
    };
    c.read(schematicProvider.notifier)
      ..select(Selection(symbols: step))
      ..deleteSelection();
    await tester.pumpAndSettle();
    final r = await calculate(tester, c);
    expect(r.margins!.phaseMargin, greaterThan(30));
    expect(k('frequency.margins'), findsOneWidget);
    expect(k('frequency.note.slow_switch'), findsNothing);
    // In the project file, and back in the page after it is opened again.
    final json = c.read(projectProvider.notifier).toJson();
    final stored = (jsonDecode(json) as Map)['study']['analysis'];
    expect(stored['frequency_response']['quantity']['type'], 'loop_gain');
    expect(stored['frequency_response']['points'], 8);
    final again = container();
    again.read(projectProvider.notifier).open(json, '/p/x.jouleon');
    again.read(schematicProjectLinkProvider).editProjectCircuit();
    expect(again.read(frequencySettingsProvider).points, 8);
    // Another drawing has other names.
    again
        .read(schematicProvider.notifier)
        .load(SchematicApi().fromSpice('x\nV1 a 0 1\nR1 a 0 1\n.end\n'));
    expect(again.read(schematicRunProvider).frequencyJson, isNull);
  });

  testWidgets('a circuit without a controller says so; a narrow page fits', (
    tester,
  ) async {
    final c = example('thyristor-bridge');
    await pump(tester, c, size: const Size(360, 1600));
    await choose(tester, quantity(c), 'frequency.quantity.loopGain');
    expect(k('frequency.noController'), findsOneWidget);
    expect(tester.takeException(), isNull);
  });

  testWidgets('an empty editor leads to the schematic', (tester) async {
    AppView? opened;
    await tester.pumpWidget(
      ProviderScope(
        child: l10nApp(
          home: ViewHost(
            open: (v) => opened = v,
            openHelp: (_) {},
            child: const FrequencyPage(),
          ),
        ),
      ),
    );
    await tester.pumpAndSettle();
    expect(k('frequency.start'), findsNothing);
    await tester.tap(find.byIcon(Icons.schema_outlined));
    expect(opened, AppView.schematic);
  });

  testWidgets('a refused value is never calculated, and a range can move up', (
    tester,
  ) async {
    final c = example('controlled-buck');
    await pump(tester, c);
    Finder field(String key) =>
        find.descendant(of: k(key), matching: find.byType(TextField));
    String shown(String key) =>
        tester.widget<TextField>(field(key)).controller!.text;
    final before = c.read(frequencySettingsProvider);

    // Start takes the focus away, which hands over the refused number: no calculation, the reason stays.
    await tester.enterText(field('frequency.points'), '5000');
    await tester.tap(k('frequency.start'));
    await tester.pumpAndSettle();
    expect(c.read(frequencyProvider).running, isFalse);
    expect(c.read(frequencyProvider).result, isNull);
    expect(k('frequency.error'), findsOneWidget);
    expect(shown('frequency.points'), '5000');
    expect(c.read(frequencySettingsProvider), before);
    await tester.enterText(field('frequency.points'), '8');
    await tester.testTextInput.receiveAction(TextInputAction.done);
    await tester.pumpAndSettle();
    expect(k('frequency.error'), findsNothing);
    expect(c.read(frequencySettingsProvider).points, 8);

    // First above the old end, then the new end: both count.
    await tester.enterText(field('frequency.fMin'), '100k');
    await tester.testTextInput.receiveAction(TextInputAction.done);
    await tester.pumpAndSettle();
    expect(k('frequency.error'), findsOneWidget);
    await tester.enterText(field('frequency.fMax'), '1M');
    await tester.testTextInput.receiveAction(TextInputAction.done);
    await tester.pumpAndSettle();
    expect(k('frequency.error'), findsNothing);
    final s = c.read(frequencySettingsProvider);
    expect((s.fMin, s.fMax, s.points), (1e5, 1e6, 8));
  });
}
