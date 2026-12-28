// Schematic editor (V20-APP-01) against the real Rust library: place, wire, rotate, delete,
// undo/redo, copy/paste, property edit, save/load round trip, and a simulation of the buck
// fixture. Needs `cargo build -p jouleon-ffi` first (see test/support/rust_library.dart).
import 'dart:io';

import 'package:flutter/gestures.dart';
import 'package:flutter/rendering.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_rust_bridge/flutter_rust_bridge_for_generated.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:jouleon/l10n/l10n.dart';
import 'package:jouleon/src/features/project/project_controller.dart';
import 'package:jouleon/src/features/schematic/schematic_api.dart';
import 'package:jouleon/src/features/schematic/schematic_canvas.dart';
import 'package:jouleon/src/features/schematic/schematic_controller.dart';
import 'package:jouleon/src/features/schematic/schematic_model.dart';
import 'package:jouleon/src/features/schematic/schematic_page.dart';
import 'package:jouleon/src/features/schematic/schematic_painter.dart';
import 'package:jouleon/src/features/schematic/schematic_preview.dart';
import 'package:jouleon/src/features/schematic/schematic_run.dart';
import 'package:jouleon/src/features/schematic/schematic_texts.dart';
import 'package:jouleon/src/messages.dart';
import 'package:jouleon/src/rust/api.dart' show Topology;
import 'package:jouleon/src/rust/frb_generated.dart';
import 'package:jouleon/src/rust/schematic.dart';
import 'package:jouleon/src/units.dart';
import 'package:material_ui/material_ui.dart';

import '../support/rust_library.dart';
import '../support/l10n.dart';

/// In-memory files; [nextOpen] / [nextSave] are the paths the dialogs return.
class FakeFiles implements SchematicFileSystem {
  final files = <String, String>{};
  String? nextOpen;
  String? nextSave;

  @override
  Future<String?> pickOpen(SchematicFileKind kind) async => nextOpen;

  @override
  Future<String?> pickSave(
    SchematicFileKind kind, {
    required String suggestedName,
  }) async => nextSave;

  @override
  Future<String> read(String path) async => files[path]!;

  @override
  Future<void> write(String path, String contents) async =>
      files[path] = contents;
}

void main() {
  setUpAll(() async {
    await RustLib.init(
      externalLibrary: ExternalLibrary.open(rustLibraryPath()),
    );
  });

  late FakeFiles fs;

  Future<ProviderContainer> pumpEditor(
    WidgetTester tester, {
    double height = 1100,
  }) async {
    tester.view.physicalSize = Size(1600, height);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);
    fs = FakeFiles();
    // The free editor: the open project is an own circuit (a template project would show its
    // stored schematic read-only, see template_schematic_test.dart).
    final container = ProviderContainer(
      overrides: [schematicFileSystemProvider.overrideWithValue(fs)],
    );
    addTearDown(container.dispose);
    container.read(projectProvider.notifier).newCircuit();
    await tester.pumpWidget(
      UncontrolledProviderScope(
        container: container,
        child: l10nApp(home: SchematicPage()),
      ),
    );
    await tester.pumpAndSettle();
    // Grid (0, 0) well inside the canvas, so that points above it are on the canvas too.
    tester.state<SchematicCanvasState>(find.byType(SchematicCanvas)).view =
        const SchematicView(origin: Offset(300, 300));
    return ProviderScope.containerOf(
      tester.element(find.byType(SchematicPage)),
    );
  }

  testWidgets('the editor is English in English', (tester) async {
    tester.view.physicalSize = const Size(1600, 1200);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);
    // Own circuit open: the free editor (a template project shows its schematic read-only).
    final container = ProviderContainer(
      overrides: [schematicFileSystemProvider.overrideWithValue(FakeFiles())],
    );
    addTearDown(container.dispose);
    container.read(projectProvider.notifier).newCircuit();
    await tester.pumpWidget(
      UncontrolledProviderScope(
        container: container,
        child: l10nApp(locale: const Locale('en'), home: SchematicPage()),
      ),
    );
    await tester.pumpAndSettle();
    expect(find.text('Resistor'), findsOneWidget);
    expect(find.text('Net name'), findsOneWidget);
    expect(find.text('Select a symbol to edit its values.'), findsOneWidget);
    expect(find.text('No errors.'), findsOneWidget);
    expect(find.byTooltip('Undo (Ctrl+Z)'), findsOneWidget);
    expect(find.text('Simulate'), findsOneWidget);
  });

  testWidgets('palette names are not broken inside a word', (tester) async {
    tester.view.physicalSize = const Size(1440, 900);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);
    final container = ProviderContainer(
      overrides: [schematicFileSystemProvider.overrideWithValue(FakeFiles())],
    );
    addTearDown(container.dispose);
    container.read(projectProvider.notifier).newCircuit();
    await tester.pumpWidget(
      UncontrolledProviderScope(
        container: container,
        child: l10nApp(
          // The test font draws each glyph as a square of the font size, about 1.8 times
          // as wide as a desktop sans font (DejaVu Sans averages about 0.6 em); scale it to about that.
          home: MediaQuery(
            data: const MediaQueryData(
              size: Size(1440, 900),
              textScaler: TextScaler.linear(0.62),
            ),
            child: SchematicPage(),
          ),
        ),
      ),
    );
    await tester.pumpAndSettle();
    for (final name in ['Spannungsquelle', 'Induktivität', 'Kondensator']) {
      final p = tester.renderObject<RenderParagraph>(
        find.descendant(
          of: find.byKey(const Key('schematic.palette')),
          matching: find.text(name),
        ),
      );
      // One line: a word that does not fit would be broken onto a second line.
      final fontSize = p.text.style?.fontSize ?? 14;
      expect(p.size.height, lessThan(1.8 * fontSize * 0.62 + 4), reason: name);
    }
    // The controlled sources have written-out names of two or more words: they may wrap
    // between words, never inside one (the longest word fits the line), and keep their
    // short symbol below.
    for (final (name, symbol) in [
      ('Spannungsgesteuerte Spannungsquelle', 'VCVS'),
      ('Spannungsgesteuerte Stromquelle', 'VCCS'),
    ]) {
      final p = tester.renderObject<RenderParagraph>(
        find.descendant(
          of: find.byKey(const Key('schematic.palette')),
          matching: find.text(name),
        ),
      );
      expect(
        p.computeMinIntrinsicWidth(double.infinity),
        lessThanOrEqualTo(p.size.width),
        reason: name,
      );
      expect(
        find.descendant(
          of: find.byKey(const Key('schematic.palette')),
          matching: find.text(symbol),
        ),
        findsOneWidget,
      );
    }
  });

  testWidgets('palette entries show the symbol picture and their key', (
    tester,
  ) async {
    await pumpEditor(tester, height: 1200);
    for (final (kind, key) in [
      ('resistor', '1'),
      ('diode', '7'),
      ('ground', 'G'),
      ('netLabel', 'L'),
      ('probe', 'P'),
    ]) {
      final shortcut = find.byKey(Key('schematic.palette.$kind.shortcut'));
      expect(shortcut, findsOneWidget, reason: kind);
      expect(
        find.descendant(of: shortcut, matching: find.text(key)),
        findsOneWidget,
        reason: kind,
      );
    }
    // A kind without a key has no key label, but every entry has its picture.
    expect(
      find.byKey(const Key('schematic.palette.igbt.shortcut')),
      findsNothing,
    );
    expect(
      find.descendant(
        of: find.byKey(const Key('schematic.palette.igbt')),
        matching: find.byType(SchematicSymbolIcon),
      ),
      findsOneWidget,
    );
  });

  test('the drawing shows the main value of a symbol next to its name', () {
    setActiveLanguageCode('de');
    final api = SchematicApi();
    SchematicSymbolDto sym(SchematicSymbolKind k) => api.newSymbol(k, 0, 0, []);
    expect(symbolValueText(sym(SchematicSymbolKind.resistor), api), '1 kΩ');
    expect(symbolValueText(sym(SchematicSymbolKind.inductor), api), '10 µH');
    expect(
      symbolValueText(sym(SchematicSymbolKind.voltageSource), api),
      '10 V',
    );
    expect(symbolValueText(sym(SchematicSymbolKind.mosfet), api), '10 mΩ');
    // A semiconductor with a library part: its value is the part's, not drawn.
    expect(
      symbolValueText(
        sym(SchematicSymbolKind.mosfet).copyWith(part: 'M1'),
        api,
      ),
      isNull,
    );
    expect(symbolValueText(sym(SchematicSymbolKind.ground), api), isNull);
    final r = sym(SchematicSymbolKind.resistor).withParam('r', 4700);
    expect(symbolValueText(r, api), '4,7 kΩ');
  });

  testWidgets(
    'two unconnected parts are quiet while drawing, errors on simulate',
    (tester) async {
      final c = await pumpEditor(tester);
      SchematicState st() => c.read(schematicProvider);
      final ctl = c.read(schematicProvider.notifier);
      for (final (k, x) in [
        (SchematicSymbolKind.resistor, 0),
        (SchematicSymbolKind.capacitor, 6),
      ]) {
        ctl.startPlace(k);
        ctl.click(gp(x, 0), x.toDouble(), 0);
      }
      ctl.escape();
      await tester.pump();
      // Rust reports errors (open pins, no ground) ...
      expect(st().hasErrors, isTrue);
      // ... but the editor shows them as open connections only.
      expect(st().shownDiagnostics, isEmpty);
      expect(st().quietCount, greaterThan(0));
      expect(find.byKey(const Key('schematic.diagnostic.0')), findsNothing);
      expect(
        tester
            .widget<Text>(find.byKey(const Key('schematic.status.counts')))
            .data,
        contains('0 Fehler'),
      );
      // Simulate shows every check; the run stays blocked.
      await tester.ensureVisible(find.byKey(const Key('schematic.run.start')));
      await tester.tap(find.byKey(const Key('schematic.run.start')));
      await tester.pump();
      expect(st().checksShown, isTrue);
      expect(find.byKey(const Key('schematic.diagnostic.0')), findsOneWidget);
      expect(find.byKey(const Key('schematic.run.blocked')), findsOneWidget);
      expect(c.read(schematicRunProvider).phase, SchematicRunPhase.idle);
    },
  );

  testWidgets('file actions are in the File menu, tools are named, paste waits '
      'for a copy', (tester) async {
    final c = await pumpEditor(tester);
    final toolbar = find.byKey(const Key('schematic.toolbar'));
    for (final name in ['Auswählen', 'Leitung', 'Verbindungspunkt']) {
      expect(
        find.descendant(of: toolbar, matching: find.text(name)),
        findsOneWidget,
      );
    }
    // The file actions are not loose icons but items of the File menu.
    expect(find.byKey(const Key('schematic.save')), findsNothing);
    await tester.tap(find.byKey(const Key('schematic.file')));
    await tester.pumpAndSettle();
    for (final k in [
      'new',
      'open',
      'save',
      'saveAs',
      'importSpice',
      'importSketch',
      'exportSpice',
      'recognise',
      'toProject',
    ]) {
      expect(find.byKey(Key('schematic.$k')), findsOneWidget, reason: k);
    }
    expect(find.text('SPICE-Netzliste importieren…'), findsOneWidget);
    await tester.sendKeyEvent(LogicalKeyboardKey.escape);
    await tester.pumpAndSettle();

    bool enabled(String k) =>
        tester.widget<IconButton>(find.byKey(Key('schematic.$k'))).onPressed !=
        null;
    expect(enabled('paste'), isFalse);
    final ctl = c.read(schematicProvider.notifier);
    ctl.startPlace(SchematicSymbolKind.resistor);
    ctl.click(gp(0, 0), 0, 0);
    ctl.escape();
    ctl.select(const Selection(symbols: {0}));
    await tester.pump();
    expect(enabled('copy'), isTrue);
    expect(enabled('paste'), isFalse);
    ctl.copy();
    await tester.pump();
    expect(enabled('paste'), isTrue);
  });

  testWidgets(
    'right click opens the context menu of the part under the pointer',
    (tester) async {
      final c = await pumpEditor(tester);
      SchematicState st() => c.read(schematicProvider);
      final ctl = c.read(schematicProvider.notifier);
      ctl.startPlace(SchematicSymbolKind.resistor);
      ctl.click(gp(0, 0), 0, 0);
      ctl.escape();
      ctl.select(const Selection());
      await tester.pump();
      final canvas = find.byType(SchematicCanvas);
      final view = tester.state<SchematicCanvasState>(canvas);
      await tester.tapAt(
        tester.getTopLeft(canvas) + view.gridToLocal(gp(0, 0)),
        buttons: kSecondaryButton,
      );
      await tester.pumpAndSettle();
      // The part under the pointer is selected and the menu offers its actions.
      expect(st().selection.symbols, {0});
      expect(find.byKey(const Key('schematic.context.rotate')), findsOneWidget);
      expect(find.byKey(const Key('schematic.context.delete')), findsOneWidget);
      expect(
        tester
            .widget<PopupMenuItem<VoidCallback>>(
              find.byKey(const Key('schematic.context.paste')),
            )
            .enabled,
        isFalse,
      );
      await tester.tap(find.byKey(const Key('schematic.context.rotate')));
      await tester.pumpAndSettle();
      expect(st().doc.symbols.single.rotation, 90);
    },
  );

  testWidgets('a finished run enlarges the results until the user sets the '
      'split', (tester) async {
    final c = await pumpEditor(tester);
    final run = c.read(schematicRunProvider.notifier);
    void finish() {
      run.set(
        c.read(schematicRunProvider).withRun(phase: SchematicRunPhase.running),
      );
      run.set(
        c.read(schematicRunProvider).withRun(phase: SchematicRunPhase.done),
      );
    }

    expect(c.read(schematicResultsLargeProvider), isFalse);
    finish();
    await tester.pump();
    expect(c.read(schematicResultsLargeProvider), isTrue);
    // The user makes the results small again: the next run keeps that.
    await tester.tap(find.byKey(const Key('schematic.run.large')));
    await tester.pump();
    expect(c.read(schematicResultsLargeProvider), isFalse);
    finish();
    await tester.pump();
    expect(c.read(schematicResultsLargeProvider), isFalse);
  });

  test('the selection is drawn in the theme primary colour', () {
    final scheme = ColorScheme.fromSeed(seedColor: Colors.teal);
    final colors = SchematicColors.of(scheme);
    expect(colors.selected, scheme.primary);
    expect(colors.wire, isNot(scheme.primary));
  });

  testWidgets('invalid PWL points are marked and not applied', (tester) async {
    final c = await pumpEditor(tester);
    final ctl = c.read(schematicProvider.notifier);
    ctl.startPlace(SchematicSymbolKind.voltageSource);
    ctl.click(gp(0, 0), 0, 0);
    ctl.escape();
    ctl.select(const Selection(symbols: {0}));
    ctl.setWaveform(0, SourceWaveformKind.pwl);
    await tester.pumpAndSettle();
    final field = find.byKey(const Key('schematic.prop.pwl'));
    final before = c.read(schematicProvider).doc.symbols.single.pwlT.toList();
    await tester.enterText(field, '0, 0; 1m');
    await tester.pump();
    expect(
      find.descendant(
        of: field,
        matching: find.textContaining('nicht übernommen'),
      ),
      findsOneWidget,
    );
    await tester.testTextInput.receiveAction(TextInputAction.done);
    await tester.pump();
    expect(c.read(schematicProvider).doc.symbols.single.pwlT.toList(), before);
    // Valid text clears the mark and is applied (decimal comma in German).
    await tester.enterText(field, '0, 0; 1,5m, 5');
    await tester.pump();
    expect(
      find.descendant(
        of: field,
        matching: find.textContaining('nicht übernommen'),
      ),
      findsNothing,
    );
    await tester.testTextInput.receiveAction(TextInputAction.done);
    await tester.pump();
    final s = c.read(schematicProvider).doc.symbols.single;
    expect(s.pwlT.toList(), [0, 1.5e-3]);
    expect(s.pwlV.toList(), [0, 5]);
  });

  Future<void> tapGrid(WidgetTester tester, int x, int y) async {
    final canvas = find.byType(SchematicCanvas);
    final st = tester.state<SchematicCanvasState>(canvas);
    await tester.tapAt(tester.getTopLeft(canvas) + st.gridToLocal(gp(x, y)));
    await tester.pump();
    // Keep the next click from counting as a double click.
    await tester.pump(const Duration(milliseconds: 400));
  }

  Future<void> key(
    WidgetTester tester,
    LogicalKeyboardKey k, {
    bool ctrl = false,
  }) async {
    if (ctrl) await tester.sendKeyDownEvent(LogicalKeyboardKey.controlLeft);
    await tester.sendKeyEvent(k);
    if (ctrl) await tester.sendKeyUpEvent(LogicalKeyboardKey.controlLeft);
    await tester.pump();
  }

  Future<void> place(WidgetTester tester, String kind, int x, int y) async {
    await tester.tap(find.byKey(Key('schematic.palette.$kind')));
    await tester.pump();
    await tapGrid(tester, x, y);
    await key(tester, LogicalKeyboardKey.escape);
  }

  /// R1 (0, 0) and V1 (6, 0) in parallel, ground on V1's minus pin, two wires.
  Future<void> drawDivider(WidgetTester tester) async {
    await place(tester, 'resistor', 0, 0);
    await place(tester, 'voltageSource', 6, 0);
    await place(tester, 'ground', 6, 2);
    await key(tester, LogicalKeyboardKey.keyW);
    await tapGrid(tester, 0, -2);
    await tapGrid(tester, 3, -4); // corner: route goes right, then up
    await tapGrid(tester, 6, -2); // ends on V1's plus pin
    await tapGrid(tester, 0, 2);
    await tapGrid(tester, 6, 2);
    await key(tester, LogicalKeyboardKey.escape);
  }

  testWidgets('the empty canvas says how to start until a part is placed', (
    tester,
  ) async {
    final c = await pumpEditor(tester);
    expect(c.read(schematicProvider).doc.symbols, isEmpty);
    expect(find.byKey(const Key('schematic.emptyHint')), findsOneWidget);
    expect(
      find.text(
        'Links ein Bauteil wählen (oder Taste 1–7, G, L, P) und in die Fläche '
        'klicken, um es zu platzieren. Mit W eine Leitung zeichnen, Esc beendet.',
      ),
      findsOneWidget,
    );
    await place(tester, 'resistor', 0, 0);
    expect(c.read(schematicProvider).doc.symbols, hasLength(1));
    expect(find.byKey(const Key('schematic.emptyHint')), findsNothing);
    // Undo empties the drawing again: the hint comes back.
    await key(tester, LogicalKeyboardKey.keyZ, ctrl: true);
    expect(c.read(schematicProvider).doc.symbols, isEmpty);
    expect(find.byKey(const Key('schematic.emptyHint')), findsOneWidget);
  });

  testWidgets('place, rotate, wire, delete, undo/redo, copy/paste', (
    tester,
  ) async {
    final c = await pumpEditor(tester);
    SchematicState st() => c.read(schematicProvider);

    await tester.tap(find.byKey(const Key('schematic.palette.resistor')));
    await tester.pump();
    await tapGrid(tester, 0, 0);
    expect(st().doc.symbols, hasLength(1));
    final r = st().doc.symbols.single;
    expect(r.name, 'R1');
    expect(r.param('r'), 1000);
    // Pins from the Rust pin table: a at (0, −2), b at (0, 2).
    expect(c.read(schematicApiProvider).pins(r), [gp(0, -2), gp(0, 2)]);

    // Leave the place tool; the new symbol stays selected and R rotates it clockwise.
    await key(tester, LogicalKeyboardKey.escape);
    expect(st().tool, SchematicTool.select);
    await key(tester, LogicalKeyboardKey.keyR);
    final rotated = st().doc.symbols.single;
    expect(rotated.rotation, 90);
    expect(c.read(schematicApiProvider).pins(rotated), [gp(2, 0), gp(-2, 0)]);
    await key(tester, LogicalKeyboardKey.keyZ, ctrl: true);
    expect(st().doc.symbols.single.rotation, 0);

    await key(tester, LogicalKeyboardKey.escape);
    await place(tester, 'voltageSource', 6, 0);
    await place(tester, 'ground', 6, 2);
    await key(tester, LogicalKeyboardKey.keyW);
    await tapGrid(tester, 0, -2);
    await tapGrid(tester, 3, -4);
    await tapGrid(tester, 6, -2);
    expect(st().doc.wires, hasLength(1));
    expect(st().doc.wires.single.points, [
      gp(0, -2),
      gp(3, -2),
      gp(3, -4),
      gp(6, -4),
      gp(6, -2),
    ]);
    await tapGrid(tester, 0, 2);
    await tapGrid(tester, 6, 2);
    await key(tester, LogicalKeyboardKey.escape);
    expect(st().doc.wires, hasLength(2));
    // A complete circuit: Rust finds nothing to complain about.
    expect(st().diagnostics, isEmpty);
    expect(find.byKey(const Key('schematic.diagnostics.ok')), findsOneWidget);

    // Select the lower wire and delete it: R1 and V1 float, the check names R1.
    await key(tester, LogicalKeyboardKey.escape);
    await tapGrid(tester, 3, 2);
    expect(st().selection.wires, {1});
    await key(tester, LogicalKeyboardKey.delete);
    expect(st().doc.wires, hasLength(1));
    expect(
      st().diagnostics.where(
        (d) => d.severity == SchematicSeverity.error && d.symbol == 0,
      ),
      isNotEmpty,
    );
    // While drawing, the open pins are only counted (neutral), not listed as errors.
    expect(find.textContaining('R1: Pin b'), findsNothing);
    expect(find.byKey(const Key('schematic.diagnostics.open')), findsOneWidget);
    expect(find.byKey(const Key('schematic.status.open')), findsOneWidget);
    expect(st().shownDiagnostics, isEmpty);
    // "Simulate" lists them in full (in German) and does not run.
    await tester.ensureVisible(find.byKey(const Key('schematic.run.start')));
    await tester.tap(find.byKey(const Key('schematic.run.start')));
    await tester.pump();
    expect(find.textContaining('R1: Pin b'), findsWidgets);
    expect(find.byKey(const Key('schematic.run.blocked')), findsOneWidget);
    expect(find.byKey(const Key('schematic.status.open')), findsNothing);
    expect(
      c.read(schematicRunProvider).phase,
      isNot(SchematicRunPhase.running),
    );

    await key(tester, LogicalKeyboardKey.keyZ, ctrl: true);
    expect(st().doc.wires, hasLength(2));
    expect(st().diagnostics, isEmpty);
    await key(tester, LogicalKeyboardKey.keyY, ctrl: true);
    expect(st().doc.wires, hasLength(1));
    await tester.tap(find.byKey(const Key('schematic.undo')));
    await tester.pump();
    expect(st().doc.wires, hasLength(2));

    // Copy everything and paste: new names from Rust, shifted by two grid units.
    await tapGrid(tester, 20, 20);
    await key(tester, LogicalKeyboardKey.keyA, ctrl: true);
    await key(tester, LogicalKeyboardKey.keyC, ctrl: true);
    await key(tester, LogicalKeyboardKey.keyV, ctrl: true);
    final names = st().doc.symbols.map((s) => s.name).toList();
    expect(names, ['R1', 'V1', '', 'R2', 'V2', '']);
    expect(st().doc.symbols[3].position, gp(2, 2));
    expect(st().doc.wires, hasLength(4));

    // Drag the pasted copy away: the selection moves by whole grid units.
    final canvas = find.byType(SchematicCanvas);
    final view = tester.state<SchematicCanvasState>(canvas);
    final from = tester.getTopLeft(canvas) + view.gridToLocal(gp(2, 2));
    final to = tester.getTopLeft(canvas) + view.gridToLocal(gp(22, 2));
    final g = await tester.startGesture(from);
    await g.moveTo(from + const Offset(10, 0));
    await g.moveTo(to);
    await g.up();
    await tester.pump();
    expect(st().doc.symbols[3].position, gp(22, 2));
    expect(st().doc.symbols[0].position, gp(0, 0));
  });

  testWidgets('property panel edits values with SI prefixes', (tester) async {
    final c = await pumpEditor(tester);
    await place(tester, 'resistor', 0, 0);
    await tapGrid(tester, 0, 0);
    expect(c.read(schematicProvider).selection.single, 0);
    await tester.enterText(find.byKey(const Key('schematic.prop.r')), '4.7k');
    await tester.testTextInput.receiveAction(TextInputAction.done);
    await tester.pump();
    expect(c.read(schematicProvider).doc.symbols.single.param('r'), 4700);
    // A negative value is checked in Rust and shown at the symbol.
    await tester.enterText(find.byKey(const Key('schematic.prop.r')), '-1');
    await tester.testTextInput.receiveAction(TextInputAction.done);
    await tester.pump();
    expect(
      c
          .read(schematicProvider)
          .diagnostics
          .any((d) => d.symbol == 0 && d.severity == SchematicSeverity.error),
      isTrue,
    );
    // Switching a source to a pulse lists the pulse parameters from Rust.
    await place(tester, 'voltageSource', 6, 0);
    await tapGrid(tester, 6, 0);
    c.read(schematicProvider.notifier).setWaveform(1, SourceWaveformKind.pulse);
    await tester.pump();
    expect(find.byKey(const Key('schematic.prop.v_high')), findsOneWidget);
    expect(c.read(schematicProvider).doc.symbols[1].param('v_high'), 10);
  });

  testWidgets('a transformer can be placed, edited and survives undo', (
    tester,
  ) async {
    final c = await pumpEditor(tester);
    SchematicState st() => c.read(schematicProvider);
    await place(tester, 'transformer', 0, 0);
    await place(tester, 'transformer3', 12, 0);
    await place(tester, 'transformer4', 24, 0);
    expect(st().doc.symbols, hasLength(3));
    final t2 = st().doc.symbols[0];
    final t3 = st().doc.symbols[1];
    expect(t2.kind, SchematicSymbolKind.transformer);
    expect(t3.kind, SchematicSymbolKind.transformer3);
    final t4 = st().doc.symbols[2];
    expect(t4.kind, SchematicSymbolKind.transformer4);
    expect(t2.name, startsWith('T'));
    // The pins are Rust's: two windings have four, three windings six.
    expect(c.read(schematicApiProvider).pins(t2), hasLength(4));
    expect(c.read(schematicApiProvider).pins(t3), hasLength(6));
    expect(c.read(schematicApiProvider).pins(t4), hasLength(8));
    // Winding data and the magnetizing inductance are editable like any value.
    expect(t2.param('l_m'), greaterThan(0));
    expect(t2.param('w1_turns'), greaterThan(0));
    await tapGrid(tester, 0, 0);
    expect(st().selection.single, 0);
    await tester.enterText(
      find.byKey(const Key('schematic.prop.w2_turns')),
      '5',
    );
    await tester.testTextInput.receiveAction(TextInputAction.done);
    await tester.pump();
    expect(st().doc.symbols.first.param('w2_turns'), 5);
    c.read(schematicProvider.notifier).undo();
    await tester.pump();
    expect(st().doc.symbols.first.param('w2_turns'), isNot(5));
  });

  testWidgets('save and load round trip, SPICE export', (tester) async {
    final c = await pumpEditor(tester);
    await drawDivider(tester);
    final drawn = c.read(schematicProvider).doc;
    fs.nextSave = '/x/divider.jsch.json';
    await tester.tap(find.byKey(const Key('schematic.file')));
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const Key('schematic.save')));
    await tester.pumpAndSettle();
    expect(fs.files['/x/divider.jsch.json'], contains('"format_version": 1'));
    expect(c.read(schematicProvider).dirty, isFalse);

    await tester.tap(find.byKey(const Key('schematic.file')));
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const Key('schematic.new')));
    await tester.pumpAndSettle();
    expect(c.read(schematicProvider).doc.symbols, isEmpty);

    fs.nextOpen = '/x/divider.jsch.json';
    await tester.tap(find.byKey(const Key('schematic.file')));
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const Key('schematic.open')));
    await tester.pumpAndSettle();
    expect(sameDoc(c.read(schematicProvider).doc, drawn), isTrue);
    expect(c.read(schematicProvider).path, '/x/divider.jsch.json');

    fs.nextSave = '/x/divider.cir';
    await tester.tap(find.byKey(const Key('schematic.file')));
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const Key('schematic.exportSpice')));
    await tester.pumpAndSettle();
    expect(fs.files['/x/divider.cir'], contains('R1'));

    // Unsaved changes are not dropped without asking.
    await place(tester, 'resistor', 10, 0);
    await tester.tap(find.byKey(const Key('schematic.file')));
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const Key('schematic.new')));
    await tester.pumpAndSettle();
    expect(find.byKey(const Key('schematic.unsaved')), findsOneWidget);
    await tester.tap(find.byKey(const Key('schematic.unsaved.cancel')));
    await tester.pumpAndSettle();
    expect(c.read(schematicProvider).doc.symbols, hasLength(4));
  });

  testWidgets('File › Recognise converter offers a project of the template', (
    tester,
  ) async {
    final c = await pumpEditor(tester);
    Future<void> recognise() async {
      await tester.tap(find.byKey(const Key('schematic.file')));
      await tester.pumpAndSettle();
      await tester.tap(find.byKey(const Key('schematic.recognise')));
      await tester.pumpAndSettle();
    }

    // An empty drawing matches nothing.
    await recognise();
    expect(find.text(currentL10n.sketchTemplateNone), findsOneWidget);
    await tester.tap(find.text(currentL10n.sketchClose));
    await tester.pumpAndSettle();

    fs.files['/b.jsch.json'] = File(
      '../jouleon-ffi/tests/shared/jouleon-io/data/schematic_buck.jsch.json',
    ).readAsStringSync();
    fs.nextOpen = '/b.jsch.json';
    await tester.tap(find.byKey(const Key('schematic.file')));
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const Key('schematic.open')));
    await tester.pumpAndSettle();
    await recognise();
    await tester.tap(find.byKey(const Key('sketch.template.buck.open')));
    await tester.pumpAndSettle();
    expect(find.byKey(const Key('schematic.recognised')), findsNothing);
    expect(c.read(projectProvider).project.study.topology, Topology.buck);
  });

  testWidgets('File › Import hand-drawn circuit opens the import', (
    tester,
  ) async {
    await pumpEditor(tester);
    await tester.tap(find.byKey(const Key('schematic.file')));
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const Key('schematic.importSketch')));
    await tester.pumpAndSettle();
    expect(find.byKey(const Key('sketch.pick')), findsOneWidget);
  });

  testWidgets('the buck fixture simulates and shows probe and losses', (
    tester,
  ) async {
    final c = await pumpEditor(tester);
    final json = File(
      '../jouleon-ffi/tests/shared/jouleon-io/data/schematic_buck.jsch.json',
    ).readAsStringSync();
    fs.files['/b.jsch.json'] = json;
    fs.nextOpen = '/b.jsch.json';
    await tester.tap(find.byKey(const Key('schematic.file')));
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const Key('schematic.open')));
    await tester.pumpAndSettle();
    expect(c.read(schematicProvider).diagnostics, isEmpty);
    final run = c.read(schematicRunProvider.notifier);
    run.set(
      c
          .read(schematicRunProvider)
          .copyWith(analysis: SchematicAnalysis.periodicShooting, hMax: 0.1e-6),
    );
    // The period comes from the first gate (100 kHz), via Rust.
    expect(run.effectivePeriod(), closeTo(10e-6, 1e-18));
    await tester.pump();
    await tester.tap(find.byKey(const Key('schematic.run.start')));
    final results = find.byKey(const Key('schematic.results'));
    for (var i = 0; i < 300 && results.evaluate().isEmpty; i++) {
      await tester.runAsync(
        () => Future<void>.delayed(const Duration(milliseconds: 20)),
      );
      await tester.pump();
    }
    expect(find.byKey(const Key('schematic.run.error')), findsNothing);
    expect(results, findsOneWidget);
    final r = c.read(schematicRunProvider).result!;
    // The Rust core reports how long it computed.
    expect(r.computeTimeS, isNotNull);
    expect(r.computeTimeS!, greaterThanOrEqualTo(0));
    // The probe v_out is preselected in the plot.
    expect(find.byKey(const Key('waveform.signal.V(out)')), findsOneWidget);
    final chip = tester.widget<FilterChip>(
      find.byKey(const Key('waveform.signal.V(out)')),
    );
    expect(chip.selected, isTrue);
    // Losses per element are Rust's numbers, formatted.
    final hs = r.elementPower.firstWhere((e) => e.element == 'HS');
    expect(
      tester.widget<Text>(find.byKey(const Key('schematic.power.HS'))).data,
      formatSi(hs.pW, 'W'),
    );
    expect(hs.pW, greaterThan(0));
  });

  testWidgets('results are marked out of date after an edit and dropped when '
      'another document is loaded', (tester) async {
    final c = await pumpEditor(tester);
    fs.files['/b.jsch.json'] = File(
      '../jouleon-ffi/tests/shared/jouleon-io/data/schematic_buck.jsch.json',
    ).readAsStringSync();
    fs.nextOpen = '/b.jsch.json';
    await tester.tap(find.byKey(const Key('schematic.file')));
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const Key('schematic.open')));
    await tester.pumpAndSettle();
    final run = c.read(schematicRunProvider.notifier);
    run.set(
      c
          .read(schematicRunProvider)
          .copyWith(analysis: SchematicAnalysis.periodicShooting, hMax: 0.1e-6),
    );
    await tester.pump();
    await tester.tap(find.byKey(const Key('schematic.run.start')));
    final results = find.byKey(const Key('schematic.results'));
    for (var i = 0; i < 300 && results.evaluate().isEmpty; i++) {
      await tester.runAsync(
        () => Future<void>.delayed(const Duration(milliseconds: 20)),
      );
      await tester.pump();
    }
    expect(results, findsOneWidget);
    final outdated = find.byKey(const Key('schematic.run.outdated'));
    expect(outdated, findsNothing);

    // An edit after the run: the results stay, with a note.
    c.read(schematicProvider.notifier).setTitle('edited after the run');
    await tester.pump();
    expect(results, findsOneWidget);
    expect(outdated, findsOneWidget);
    // Undo restores the simulated state: the note goes away.
    c.read(schematicProvider.notifier).undo();
    await tester.pump();
    expect(outdated, findsNothing);

    // Another document: the old run's results are gone, the settings stay.
    await tester.tap(find.byKey(const Key('schematic.file')));
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const Key('schematic.new')));
    await tester.pumpAndSettle();
    if (find.byKey(const Key('schematic.unsaved')).evaluate().isNotEmpty) {
      await tester.tap(find.byKey(const Key('schematic.unsaved.discard')));
      await tester.pumpAndSettle();
    }
    expect(c.read(schematicProvider).doc.symbols, isEmpty);
    expect(results, findsNothing);
    expect(outdated, findsNothing);
    final st = c.read(schematicRunProvider);
    expect(st.phase, SchematicRunPhase.idle);
    expect(st.result, isNull);
    expect(st.analysis, SchematicAnalysis.periodicShooting);
    expect(st.hMax, 0.1e-6);
  });

  testWidgets('narrow window (Android): edit with touch, pinch to zoom', (
    tester,
  ) async {
    tester.view.physicalSize = const Size(420, 860);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);
    // Own circuit open: the free editor (a template project shows its schematic read-only).
    final container = ProviderContainer();
    addTearDown(container.dispose);
    container.read(projectProvider.notifier).newCircuit();
    await tester.pumpWidget(
      UncontrolledProviderScope(
        container: container,
        child: l10nApp(home: SchematicPage()),
      ),
    );
    await tester.pumpAndSettle();
    final c = ProviderScope.containerOf(
      tester.element(find.byType(SchematicPage)),
    );
    SchematicState st() => c.read(schematicProvider);
    final canvas = find.byType(SchematicCanvas);
    final cs = tester.state<SchematicCanvasState>(canvas);
    cs.view = const SchematicView(origin: Offset(150, 150), scale: 20);
    Offset at(int x, int y) =>
        tester.getTopLeft(canvas) + cs.gridToLocal(gp(x, y));

    // Tool row scrolls sideways; the symbols are a strip of chips.
    expect(find.byKey(const Key('schematic.toolbar')), findsOneWidget);
    expect(find.byKey(const Key('schematic.readOnlyHint')), findsNothing);

    // Tap a chip, tap the canvas: a resistor at the tapped grid point.
    await tester.tap(find.byKey(const Key('schematic.palette.resistor')));
    await tester.pump();
    await tester.tapAt(at(2, 2));
    await tester.pump(const Duration(milliseconds: 400));
    expect(st().doc.symbols.single.position, gp(2, 2));
    // The tools carry their names now, so the tool row may need a scroll to Esc.
    await tester.ensureVisible(find.byKey(const Key('schematic.escape')));
    await tester.pump();
    await tester.tap(find.byKey(const Key('schematic.escape')));
    await tester.pump();
    expect(st().tool, SchematicTool.select);

    // One finger on empty space pans (nothing placed, nothing moved).
    final origin = cs.view.origin;
    var g = await tester.startGesture(at(8, 8), kind: PointerDeviceKind.touch);
    await g.moveBy(const Offset(15, 0));
    await g.moveBy(const Offset(25, 10));
    await g.up();
    await tester.pump();
    expect(cs.view.origin, origin + const Offset(40, 10));
    expect(st().doc.symbols.single.position, gp(2, 2));

    // One finger on the part drags it by whole grid units.
    g = await tester.startGesture(at(2, 2), kind: PointerDeviceKind.touch);
    await g.moveBy(const Offset(15, 0));
    await g.moveTo(at(5, 2));
    await g.up();
    await tester.pump(const Duration(milliseconds: 400));
    expect(st().doc.symbols.single.position, gp(5, 2));

    // Two fingers spread apart: zoom in around their centre, no click.
    final scale = cs.view.scale;
    final centre = at(5, 6);
    final a = await tester.startGesture(
      centre - const Offset(30, 0),
      kind: PointerDeviceKind.touch,
      pointer: 11,
    );
    final b = await tester.startGesture(
      centre + const Offset(30, 0),
      kind: PointerDeviceKind.touch,
      pointer: 12,
    );
    await a.moveBy(const Offset(-30, 0));
    await b.moveBy(const Offset(30, 0));
    await a.up();
    await b.up();
    await tester.pump();
    expect(cs.view.scale, closeTo(scale * 2, 1e-9));
    // The grid point under the centre stays under it.
    expect(
      (tester.getTopLeft(canvas) + cs.gridToLocal(gp(5, 6)) - centre).distance,
      lessThan(1e-6),
    );
    expect(st().doc.symbols, hasLength(1));

    // Properties and simulation are views of their own.
    await tester.tapAt(at(5, 2));
    await tester.pump(const Duration(milliseconds: 400));
    expect(st().selection.single, 0);
    await tester.tap(find.text('Eigenschaften'));
    await tester.pumpAndSettle();
    expect(find.byKey(const Key('schematic.prop.r')), findsOneWidget);
    await tester.tap(find.text('Simulation'));
    await tester.pumpAndSettle();
    expect(find.byKey(const Key('schematic.touch.run')), findsOneWidget);
    expect(canvas, findsNothing);
  });

  test('German texts of the schematic checks', () {
    expect(
      germanDiagnostic(
        'the schematic has no ground symbol (or net label "0" / "gnd")',
      ),
      startsWith('Der Schaltplan hat kein Massesymbol'),
    );
    expect(
      germanDiagnostic('R1: pin b is not connected to any other part'),
      'R1: Pin b ist mit keinem anderen Bauteil verbunden',
    );
    expect(germanDiagnostic('something new'), 'something new');
  });
}
