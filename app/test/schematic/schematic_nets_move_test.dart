// Schematic editor (#285): net highlighting from Rust `schematic_nets` and rubber-banding of
// wires in `moveSelection`, against the real Rust library. Needs `cargo build -p jouleon-ffi`
// first (see test/support/rust_library.dart).
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_rust_bridge/flutter_rust_bridge_for_generated.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:jouleon/src/features/project/project_controller.dart';
import 'package:jouleon/src/features/schematic/schematic_api.dart';
import 'package:jouleon/src/features/schematic/schematic_canvas.dart';
import 'package:jouleon/src/features/schematic/schematic_controller.dart';
import 'package:jouleon/src/features/schematic/schematic_model.dart';
import 'package:jouleon/src/features/schematic/schematic_page.dart';
import 'package:jouleon/src/features/schematic/schematic_painter.dart';
import 'package:jouleon/src/rust/frb_generated.dart';
import 'package:jouleon/src/rust/schematic.dart';
import 'package:material_ui/material_ui.dart';

import '../support/rust_library.dart';
import '../support/l10n.dart';

class _NoFiles implements SchematicFileSystem {
  @override
  Future<String?> pickOpen(SchematicFileKind kind) async => null;

  @override
  Future<String?> pickSave(
    SchematicFileKind kind, {
    required String suggestedName,
  }) async => null;

  @override
  Future<String> read(String path) async => throw UnimplementedError();

  @override
  Future<void> write(String path, String contents) async {}
}

SchematicWireDto wire(List<(int, int)> pts) =>
    SchematicWireDto(points: [for (final (x, y) in pts) gp(x, y)]);

List<GridPointDto> pts(List<(int, int)> p) => [
  for (final (x, y) in p) gp(x, y),
];

void main() {
  setUpAll(() async {
    await RustLib.init(
      externalLibrary: ExternalLibrary.open(rustLibraryPath()),
    );
  });

  Future<ProviderContainer> pumpEditor(WidgetTester tester) async {
    tester.view.physicalSize = const Size(1600, 1100);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);
    final container = ProviderContainer(
      overrides: [schematicFileSystemProvider.overrideWithValue(_NoFiles())],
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
    tester.state<SchematicCanvasState>(find.byType(SchematicCanvas)).view =
        const SchematicView(origin: Offset(300, 300));
    return ProviderScope.containerOf(
      tester.element(find.byType(SchematicPage)),
    );
  }

  /// Resistors R1 at (0, 0) and R2 at (6, 0) (pins at y = −2 and y = 2), loaded as the
  /// document with [wires].
  SchematicController loadTwoResistors(
    ProviderContainer c,
    List<SchematicWireDto> wires, {
    List<GridPointDto> junctions = const [],
  }) {
    final ctl = c.read(schematicProvider.notifier);
    final api = c.read(schematicApiProvider);
    final r1 = api.newSymbol(SchematicSymbolKind.resistor, 0, 0, []);
    final r2 = api.newSymbol(SchematicSymbolKind.resistor, 6, 0, [r1.name]);
    expect(api.pins(r1), pts([(0, -2), (0, 2)]));
    ctl.load(
      SchematicDto(
        title: '',
        symbols: [r1, r2],
        wires: wires,
        junctions: junctions,
      ),
    );
    return ctl;
  }

  testWidgets('a wire with one end on a moved pin stretches orthogonally', (
    tester,
  ) async {
    final c = await pumpEditor(tester);
    SchematicState st() => c.read(schematicProvider);
    final ctl = loadTwoResistors(c, [
      // From R1.a up and right to (6, −6): one end on a pin of R1 only.
      wire([(0, -2), (0, -6), (6, -6)]),
    ]);
    final before = st().doc;
    ctl.select(const Selection(symbols: {0}));
    ctl.moveSelection(gp(2, 0));
    expect(st().doc.symbols[0].position, gp(2, 0));
    // The pin end moved by (2, 0); a corner keeps the wire orthogonal, the far end stays.
    expect(st().doc.wires.single.points, pts([(2, -2), (2, -6), (6, -6)]));
    // Vertical move of the end: the corner goes beside the old second point.
    ctl.moveSelection(gp(0, 1));
    expect(st().doc.wires.single.points, pts([(2, -1), (2, -6), (6, -6)]));
    // A sideways move of a vertical first segment inserts a corner.
    ctl.load(before);
    ctl.select(const Selection(symbols: {0}));
    ctl.moveSelection(gp(-1, 0));
    final w = st().doc.wires.single.points;
    expect(w.first, gp(-1, -2));
    expect(w.last, gp(6, -6));
    for (var i = 1; i < w.length; i++) {
      expect(
        w[i - 1].x == w[i].x || w[i - 1].y == w[i].y,
        isTrue,
        reason: '$w',
      );
    }
  });

  testWidgets('a wire with both ends moved moves rigidly, in one undo step', (
    tester,
  ) async {
    final c = await pumpEditor(tester);
    SchematicState st() => c.read(schematicProvider);
    final ctl = loadTwoResistors(c, [
      wire([(0, -2), (0, -4), (6, -4), (6, -2)]),
      // A wire on R2.b only, the other end open: stretches.
      wire([(6, 2), (10, 2)]),
    ]);
    final before = st().doc;
    ctl.select(const Selection(symbols: {0, 1}));
    ctl.moveSelection(gp(0, 3));
    expect(st().doc.wires[0].points, pts([(0, 1), (0, -1), (6, -1), (6, 1)]));
    expect(st().doc.wires[1].points, pts([(6, 5), (6, 2), (10, 2)]));
    // One undo step restores everything.
    ctl.undo();
    expect(sameDoc(st().doc, before), isTrue);
    expect(st().canUndo, isFalse);
  });

  testWidgets('wires inside the selection move rigidly; wires on them follow', (
    tester,
  ) async {
    final c = await pumpEditor(tester);
    SchematicState st() => c.read(schematicProvider);
    final ctl = loadTwoResistors(
      c,
      [
        // Inside the selection: between the two top pins.
        wire([(0, -2), (0, -4), (6, -4), (6, -2)]),
        // T-joint on the selected wire's segment at (3, −4), far end open at (3, −10).
        wire([(3, -4), (3, -10)]),
        // From the junction dot (selected) at (10, −8) to (14, −8).
        wire([(10, -8), (14, -8)]),
        // Untouched.
        wire([(20, 0), (24, 0)]),
      ],
      junctions: [gp(10, -8)],
    );
    final before = st().doc;
    ctl.select(const Selection(symbols: {0, 1}, wires: {0}, junctions: {0}));
    ctl.moveSelection(gp(1, 0));
    final w = st().doc.wires;
    expect(w[0].points, pts([(1, -2), (1, -4), (7, -4), (7, -2)]));
    expect(w[1].points, pts([(4, -4), (4, -10), (3, -10)]));
    expect(st().doc.junctions.single, gp(11, -8));
    expect(w[2].points, pts([(11, -8), (14, -8)]));
    expect(w[3].points, before.wires[3].points);
    ctl.undo();
    expect(sameDoc(st().doc, before), isTrue);
  });

  testWidgets('a click on a wire highlights its net; Esc clears it', (
    tester,
  ) async {
    final c = await pumpEditor(tester);
    SchematicState st() => c.read(schematicProvider);
    loadTwoResistors(c, [
      // Top net: R1.a – R2.a over two wires joined at the T-joint (3, −4).
      wire([(0, -2), (0, -4), (3, -4)]),
      wire([(3, -4), (6, -4), (6, -2)]),
      // Bottom net: R1.b – R2.b.
      wire([(0, 2), (6, 2)]),
    ]);
    await tester.pump();
    final canvas = find.byType(SchematicCanvas);
    final view = tester.state<SchematicCanvasState>(canvas);
    await tester.tapAt(tester.getTopLeft(canvas) + view.gridToLocal(gp(5, -4)));
    await tester.pump(const Duration(milliseconds: 400));
    expect(st().selection.wires, {1});
    expect(st().highlightNet, isNotNull);
    expect(st().wireHighlighted(0), isTrue);
    expect(st().wireHighlighted(1), isTrue);
    expect(st().wireHighlighted(2), isFalse);
    expect(st().pinHighlighted(0, 0), isTrue);
    expect(st().pinHighlighted(1, 0), isTrue);
    expect(st().pinHighlighted(0, 1), isFalse);
    expect(
      find.text('Net highlighted: 2 wires, 2 pins (Esc clears)'),
      findsOneWidget,
    );
    await tester.sendKeyEvent(LogicalKeyboardKey.escape);
    await tester.pump();
    expect(st().highlightNet, isNull);
    expect(st().nets, isNull);
    expect(st().selection.isEmpty, isTrue);
  });
}
