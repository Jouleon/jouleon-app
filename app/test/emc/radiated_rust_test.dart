// The section "Radiated (estimate)" of the EMC view against the real Rust library: cables and loops,
// limits, a measured current and the result. The levels are verified in `jouleon-core` (closed forms,
// an independent calculation); here they must reach the page.
//
// Needs the native library built first, see test/support/rust_library.dart.
import 'dart:io';
import 'dart:ui' as ui;

import 'package:flutter/rendering.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_rust_bridge/flutter_rust_bridge_for_generated.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:jouleon/src/features/emc/emc_controller.dart';
import 'package:jouleon/src/features/emc/emc_page.dart';
import 'package:jouleon/src/features/emc/radiated_controller.dart';
import 'package:jouleon/src/features/project/project_controller.dart';
import 'package:jouleon/src/features/schematic/schematic_project.dart';
import 'package:jouleon/src/features/schematic/schematic_controller.dart';
import 'package:jouleon/src/features/schematic/schematic_run.dart';
import 'package:jouleon/src/rust/emc.dart';
import 'package:jouleon/src/rust/frb_generated.dart';
import 'package:jouleon/src/rust/radiated.dart';
import 'package:material_ui/material_ui.dart';

import '../support/l10n.dart';
import '../support/rust_library.dart';

void main() {
  setUpAll(() async {
    await RustLib.init(
      externalLibrary: ExternalLibrary.open(rustLibraryPath()),
    );
    // Readable pictures, see [shot].
    final dir = Platform.environment['JOULEON_FONTS'];
    if (dir == null) return;
    for (final (family, file) in const [
      ('Roboto', 'Roboto-Regular.ttf'),
      ('MaterialIcons', 'MaterialIcons-Regular.otf'),
    ]) {
      final bytes = File('$dir/$file').readAsBytesSync();
      final loader = FontLoader(family)
        ..addFont(Future.value(ByteData.sublistView(bytes)));
      await loader.load();
    }
  });

  EmcFile? picked;

  Future<ProviderContainer> pump(
    WidgetTester tester, {
    Size size = const Size(1100, 5200),
    Locale locale = const Locale('de'),
  }) async {
    tester.view.physicalSize = size;
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);
    picked = null;
    final c = ProviderContainer(
      overrides: [emcFilePickerProvider.overrideWithValue(() async => picked)],
    );
    addTearDown(c.dispose);
    await tester.pumpWidget(
      UncontrolledProviderScope(
        container: c,
        child: l10nApp(
          home: const RepaintBoundary(key: Key('test.shot'), child: EmcPage()),
          locale: locale,
        ),
      ),
    );
    await tester.pumpAndSettle();
    return c;
  }

  Future<void> openExample(WidgetTester tester, ProviderContainer c) async {
    c
        .read(projectProvider.notifier)
        .open(
          File('assets/examples/emc-half-bridge.jouleon').readAsStringSync(),
          'emc-half-bridge.jouleon',
        );
    expect(c.read(schematicProjectLinkProvider).followProject(), isTrue);
    await tester.pumpAndSettle();
  }

  Finder key(String name) => find.byKey(Key('emc.radiated.$name'));

  Future<void> tap(WidgetTester tester, String name) async {
    await tester.ensureVisible(key(name));
    await tester.pumpAndSettle();
    await tester.tap(key(name));
    await tester.pumpAndSettle();
  }

  Future<void> enter(WidgetTester tester, String name, String text) async {
    final f = find.descendant(
      of: key(name),
      matching: find.byType(EditableText),
    );
    await tester.ensureVisible(f);
    await tester.enterText(f, text);
    await tester.testTextInput.receiveAction(TextInputAction.done);
    await tester.pumpAndSettle();
  }

  Future<void> estimate(WidgetTester tester, ProviderContainer c) async {
    await tester.ensureVisible(key('start'));
    await tester.pumpAndSettle();
    await tester.tap(key('start'));
    await tester.pump();
    for (var i = 0; i < 6000; i++) {
      await tester.runAsync(
        () => Future<void>.delayed(const Duration(milliseconds: 20)),
      );
      await tester.pump();
      if (!c.read(radiatedProvider).running) break;
    }
    await tester.pumpAndSettle();
  }

  /// `JOULEON_SHOTS=<folder>` writes pictures of the page for a look by eye.
  Future<void> shot(WidgetTester tester, String name) async {
    final dir = Platform.environment['JOULEON_SHOTS'];
    if (dir == null) return;
    final b = tester.renderObject<RenderRepaintBoundary>(
      find.byKey(const Key('test.shot')),
    );
    await tester.runAsync(() async {
      final image = await b.toImage(pixelRatio: 1.5);
      final png = await image.toByteData(format: ui.ImageByteFormat.png);
      File('$dir/$name.png').writeAsBytesSync(png!.buffer.asUint8List());
    });
  }

  RadiatedSettingsDto stored(ProviderContainer c) => radiatedSettingsFromJson(
    emcJson: c.read(projectProvider).project.study.circuit!.analysis.emcJson,
  );

  // The lists of a DTO are equal only if they are the same.
  String? storedText(ProviderContainer c) => radiatedPart(
    c.read(projectProvider).project.study.circuit!.analysis.emcJson,
  );

  testWidgets('example: allowed current of the cable at every distance', (
    tester,
  ) async {
    final c = await pump(tester);
    await openExample(tester, c);
    expect(stored(c).sources.single.size, 1.5);
    await estimate(tester, c);
    final r = c.read(radiatedProvider).result!;
    expect(r.setups.map((s) => s.setup.distance), [1, 3, 10]);
    // Two lines at 1 m, one at 3 m and 10 m; no field without a current.
    expect(key('allowed.un-r10-component-1m.quasiPeak'), findsOneWidget);
    expect(key('allowed.un-r10-component-1m.average'), findsOneWidget);
    expect(key('view'), findsNothing);
    expect(key('chart'), findsOneWidget);
    expect(key('estimateOnly'), findsOneWidget);
    for (final n in ['estimate', 'bench_plane', 'far_end_unknown.DC input']) {
      expect(key('note.$n'), findsOneWidget);
    }
    await shot(tester, 'radiated-1m');
    await tester.tap(find.text('10 m'));
    await tester.pumpAndSettle();
    final a = r.setups[2].sources.single.allowed.single;
    final line = tester.widget<Text>(
      key('allowed.cispr11-group1-class-a-10m.quasiPeak'),
    );
    expect(line.data, contains('CISPR 11 (EN 55011), Gruppe 1, Klasse A'));
    expect(
      line.data,
      contains('${a.level.toStringAsFixed(1).replaceAll('.', ',')} dBµA'),
    );
    // Without its limit: a text instead of the diagram.
    c.read(radiatedProvider.notifier).setLimit(a.limit, false);
    await tester.pumpAndSettle();
    expect(key('outdated'), findsOneWidget);
    await estimate(tester, c);
    expect(key('outdated'), findsNothing);
    expect(key('noLimit'), findsOneWidget);
    expect(key('chart'), findsNothing);
  });

  testWidgets('a measured current gives field strength and margins', (
    tester,
  ) async {
    final c = await pump(tester);
    await openExample(tester, c);
    // Two columns, the voltage of a probe with 10 dBΩ, the frequency without a unit.
    picked = (
      name: 'cable.csv',
      text:
          'Frequency,Peak (dBµV),AVG (dBµV)\n30,60,50\n100,50,40\n300,40,30\n',
    );
    await tap(tester, '0.current.load');
    await tester.tap(find.byKey(const Key('emc.unit.MHz')));
    await tester.pumpAndSettle();
    await tester.enterText(key('number'), '10');
    await tester.tap(key('number.ok'));
    await tester.pumpAndSettle(const Duration(seconds: 1));
    await tester.tap(key('choice.1'));
    await tester.pumpAndSettle();
    final current = stored(c).sources.single.current!;
    expect(current.level, [40, 30, 20]);
    expect(key('0.current'), findsOneWidget);
    // The title of the column says what it is, and the user can change it. An average is not compared with
    // a quasi-peak limit.
    expect(current.detector, RadiatedDetector.average);
    for (final (from, to) in [('average', 'peak'), ('peak', 'average')]) {
      await tap(tester, '0.detector.$from');
      await tester.tap(key('0.detector.$to').last);
      await tester.pumpAndSettle();
      expect(stored(c).sources.single.current!.detector.name, to);
    }
    await estimate(tester, c);
    expect(key('margin.un-r10-component-1m.average'), findsOneWidget);
    expect(key('margin.un-r10-component-1m.quasiPeak'), findsNothing);
    await tester.tap(find.text('Feldstärke'));
    await tester.pumpAndSettle();
    expect(c.read(radiatedProvider).view, RadiatedView.field);
    expect(find.text('Feldstärke, ungünstigster Fall'), findsOneWidget);
    await shot(tester, 'radiated-field');
    final text = storedText(c);
    // A file of the wrong kind changes nothing.
    picked = (name: 'x.csv', text: 'f (MHz),E (dBµV/m)\n30,40\n60,40\n');
    await tap(tester, '0.current.load');
    expect(find.textContaining('ist kein Strom in dBµA'), findsOneWidget);
    expect(storedText(c), text);
  });

  testWidgets('currents from the schematic', (tester) async {
    final c = await pump(tester);
    await openExample(tester, c);
    // A shorter cable is calculated faster.
    await enter(tester, '0.size', '0,3');
    // Only the bench: every height of the cable is a calculation of its own.
    final ctl = c.read(radiatedProvider.notifier);
    final s = c.read(radiatedSettingsProvider);
    ctl.setSettings(
      RadiatedSettingsDto(
        sources: s.sources,
        setups: [s.setups.first],
        limits: s.limits,
        ownLimits: s.ownLimits,
      ),
    );
    await tester.pumpAndSettle();
    expect(key('circuitHint'), findsNothing);
    await tap(tester, '0.circuit.take');
    expect(stored(c).sources.single.circuit!.element, isNull);
    expect(key('0.circuit'), findsOneWidget);
    // The far end is the artificial network.
    expect(find.text('Fernes Ende'), findsNothing);
    expect(key('circuitHint'), findsOneWidget);
    // A second cable cannot have the same current; a loop takes that of a part.
    await tap(tester, 'addCable');
    expect(tester.widget<TextButton>(key('1.circuit.take')).onPressed, isNull);
    await tap(tester, '1.remove');
    await tap(tester, 'addLoop');
    await tap(tester, '1.circuit.take');
    await tester.tap(find.widgetWithText(SimpleDialogOption, 'C2'));
    await tester.pumpAndSettle();
    expect(stored(c).sources[1].circuit!.element, 'C2');
    expect(find.text('Strom von C2, aus dem Schaltplan'), findsOneWidget);

    // Stopped, nothing is shown.
    await tester.ensureVisible(key('start'));
    await tester.tap(key('start'));
    await tester.pump();
    await tester.pump();
    expect(c.read(radiatedProvider).running, isTrue);
    // The run can be stopped also after a change of its settings.
    final before = c.read(radiatedSettingsProvider);
    ctl.setSettings(
      RadiatedSettingsDto(
        sources: [s.sources.single],
        setups: before.setups,
        limits: before.limits,
        ownLimits: before.ownLimits,
      ),
    );
    await tester.pump();
    await tester.tap(key('cancel'));
    await tester.pumpAndSettle();
    expect(key('result'), findsNothing);
    ctl.setSettings(before);
    await tester.pumpAndSettle();

    // Without real edges the error says what to do.
    final edges = c.read(emcSettingsProvider).edges;
    void setEdges(EmcEdgesDto? e) {
      final emc = c.read(emcSettingsProvider);
      c.read(emcProvider.notifier).setSettings(emc.with_(edges: () => e));
    }

    setEdges(null);
    await estimate(tester, c);
    expect(find.textContaining('braucht reale Schaltflanken'), findsOneWidget);
    setEdges(edges);
    await estimate(tester, c);
    expect(c.read(radiatedProvider).error, isNull);
    final r = c.read(radiatedProvider).result!.setups.single.sources;
    expect(r.every((x) => x.calculated != null), isTrue);
    expect(key('note.from_circuit.DC input.Schleife 1'), findsOneWidget);
    expect(key('margin.un-r10-component-1m.quasiPeak'), findsOneWidget);
    expect(key('margin.un-r10-component-1m.average'), findsOneWidget);
    await tester.tap(find.text('Strom'));
    await tester.pumpAndSettle();
    expect(c.read(radiatedProvider).view, RadiatedView.current);
    expect(find.text('Quasi-Spitzenwert'), findsWidgets);
    await shot(tester, 'radiated-circuit-current');
    await tester.tap(find.text('Feldstärke'));
    await tester.pumpAndSettle();
    expect(
      find.text('Feldstärke, ungünstigster Fall, Mittelwert'),
      findsOneWidget,
    );
    await shot(tester, 'radiated-circuit-field');
    // The result depends on the circuit now.
    expect(key('outdated'), findsNothing);
    c
        .read(emcProvider.notifier)
        .setSettings(c.read(emcSettingsProvider).with_(settlePeriods: 5));
    await tester.pumpAndSettle();
    expect(key('outdated'), findsOneWidget);
  });

  testWidgets('cables, loops and own limits are kept with the project', (
    tester,
  ) async {
    final c = await pump(tester);
    await openExample(tester, c);
    final before = c.read(schematicRunProvider).settings;
    final inputs = emcInputs(
      c.read(projectProvider).project.study.circuit!.schematic,
      before,
      25,
    );
    await tap(tester, 'addLoop');
    await enter(tester, '1.name', 'Kommutierungskreis');
    await enter(tester, '1.size', '2500');
    await enter(tester, '0.size', '2,5');
    await enter(tester, '0.height', '100');
    var s = stored(c);
    expect(s.sources[1].name, 'Kommutierungskreis');
    expect(s.sources[1].size, closeTo(2.5e-3, 1e-12));
    expect((s.sources[0].size, s.sources[0].height), (2.5, 0.1));
    // The conducted emission does not depend on it, and its settings keep the estimate.
    expect(
      emcInputs(
        c.read(projectProvider).project.study.circuit!.schematic,
        c.read(schematicRunProvider).settings,
        25,
      ),
      inputs,
    );
    final text = storedText(c);
    final emc = c.read(emcSettingsProvider);
    c.read(emcProvider.notifier).setSettings(emc.with_(settlePeriods: 5));
    await tester.pumpAndSettle();
    expect(storedText(c), text);

    // A length out of range and a name twice are refused.
    await enter(tester, '0.size', '50');
    expect(find.textContaining('zwischen 10 mm und 10 m'), findsOneWidget);
    await enter(tester, '1.name', 'DC input');
    expect(find.textContaining('gibt es schon'), findsOneWidget);
    expect(storedText(c), text);
    // "1.5 m" would be 1.5 mm with SI prefixes.
    await enter(tester, '0.size', '1.5 m');
    expect(find.text('keine Zahl'), findsWidgets);
    expect(storedText(c), text);

    picked = (
      name: 'Klasse 3.csv',
      text: 'f (MHz),AV (dBµV/m)\n30,30\n300,30\n',
    );
    await tap(tester, 'limit.own');
    await tester.tap(key('choice.0'));
    await tester.pumpAndSettle();
    s = stored(c);
    expect(s.ownLimits.single.setup.distance, 1);
    expect(find.text('Klasse 3, 1 m'), findsOneWidget);
    await estimate(tester, c);
    await tap(tester, 'show.Kommutierungskreis');
    expect(key('allowed.own-klasse-3.average'), findsOneWidget);
    await tap(tester, '1.remove');
    expect(stored(c).sources, hasLength(1));

    // Another drawing: the cables belong to the last one, the limits stay.
    c.read(schematicProvider.notifier).newDocument();
    await tester.pumpAndSettle();
    final next = c.read(radiatedSettingsProvider);
    expect(next.sources, isEmpty);
    expect(next.ownLimits, hasLength(1));
  });

  testWidgets('works without a circuit and on a phone', (tester) async {
    final c = await pump(
      tester,
      size: const Size(360, 5200),
      locale: const Locale('en'),
    );
    expect(find.byKey(const Key('emc.noCircuit')), findsOneWidget);
    expect(key('start'), findsOneWidget);
    await tap(tester, 'addCable');
    await tap(tester, 'limit.fcc15-class-b-3m');
    await estimate(tester, c);
    await tester.tap(find.text('3 m'));
    await tester.pumpAndSettle();
    expect(key('allowed.fcc15-class-b-3m.quasiPeak'), findsOneWidget);
    await shot(tester, 'radiated-phone');
    expect(tester.takeException(), isNull);
  });
}
