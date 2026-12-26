// Import of a hand-drawn circuit (jouleon/jouleon#407) with the real Rust library: a buck drawn
// with straight lines goes from the photo to the schematic, by hand and with a faked reading.
import 'dart:async';
import 'dart:convert';
import 'dart:ui' as ui;

import 'package:flutter/foundation.dart';
import 'package:flutter/gestures.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_rust_bridge/flutter_rust_bridge_for_generated_io.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:jouleon/src/features/assistant/assistant_controller.dart';
import 'package:jouleon/src/features/assistant/assistant_settings.dart';
import 'package:jouleon/src/features/assistant/claude_code.dart';
import 'package:jouleon/src/features/project/project_controller.dart';
import 'package:jouleon/src/features/sketch/sketch_canvas.dart';
import 'package:jouleon/src/features/sketch/sketch_controller.dart';
import 'package:jouleon/src/features/sketch/sketch_model.dart';
import 'package:jouleon/src/features/sketch/sketch_page.dart';
import 'package:jouleon/src/features/sketch/sketch_photo.dart';
import 'package:jouleon/src/features/sketch/sketch_texts.dart';
import 'package:jouleon/src/rust/api.dart';
import 'package:jouleon/src/rust/frb_generated.dart';
import 'package:jouleon/src/rust/schematic.dart';
import 'package:jouleon/src/rust/sketch.dart';
import 'package:material_ui/material_ui.dart';

import '../support/l10n.dart';
import '../support/layout.dart';
import '../support/rust_library.dart';

/// A buck converter drawn with lines of 4 px, 1200 × 800 px; where the parts are it is empty.
/// [gap]: the wire to L1 stops 14 px before it.
Future<Uint8List> drawing({bool gap = false}) async {
  final recorder = ui.PictureRecorder();
  final canvas = Canvas(recorder)..drawColor(Colors.white, BlendMode.src);
  final pen = Paint()
    ..color = const Color(0xff202020)
    ..strokeWidth = 4;
  for (final (x0, y0, x1, y1) in <(double, double, double, double)>[
    (100, 200, 100, 350), // V1 plus, up
    (100, 200, 300, 200), // to M1
    (380, 200, gap ? 586 : 600, 200), // M1 to L1
    (500, 200, 500, 350), // switching node to D1
    (700, 200, 1100, 200), // L1 to R1
    (850, 200, 850, 350), // output to C1
    (1100, 200, 1100, 350),
    (100, 450, 100, 600),
    (500, 450, 500, 600),
    (850, 450, 850, 600),
    (1100, 450, 1100, 600),
    (100, 600, 1100, 600), // return
    (300, 600, 300, 660), // to ground
  ]) {
    canvas.drawLine(Offset(x0, y0), Offset(x1, y1), pen);
  }
  final image = await recorder.endRecording().toImage(1200, 800);
  final png = await image.toByteData(format: ui.ImageByteFormat.png);
  return png!.buffer.asUint8List();
}

SketchPartDto part(
  String name,
  SchematicSymbolKind? kind,
  List<double> box, {
  SketchSide? first,
  String? text,
}) => SketchPartDto(
  name: name,
  kind: kind,
  area: Rect.fromLTRB(box[0], box[1], box[2], box[3]).dto,
  firstPin: first,
  dotsReversed: const [],
  text: text,
);

List<SketchPartDto> buckParts({SketchSide? diode = SketchSide.bottom}) => [
  part(
    'V1',
    SchematicSymbolKind.voltageSource,
    [70, 350, 130, 450],
    first: SketchSide.top,
    text: '48V',
  ),
  part('M1', SchematicSymbolKind.mosfet, [
    300,
    170,
    380,
    230,
  ], first: SketchSide.left),
  part('D1', SchematicSymbolKind.diode, [470, 350, 530, 450], first: diode),
  part('L1', SchematicSymbolKind.inductor, [600, 170, 700, 230], text: '47uH'),
  part('C1', SchematicSymbolKind.capacitor, [
    820,
    350,
    880,
    450,
  ], text: '100uF'),
  part('R1', SchematicSymbolKind.resistor, [1070, 350, 1130, 450], text: '2R4'),
  part('GND1', SchematicSymbolKind.ground, [270, 660, 330, 700]),
];

class FakePhotos implements SketchPhotoSource {
  FakePhotos(this.bytes);

  Uint8List? bytes;

  @override
  bool get hasCamera => false;

  @override
  Future<Uint8List?> pick() async => bytes;

  @override
  Future<Uint8List?> takePhoto() async => null;
}

/// The real tracing; the reading answers with [parts] or [error].
class FakeReading extends SketchApi {
  FakeReading({this.parts = const [], this.error, this.wait});

  final List<SketchPartDto> parts;
  final String? error;
  final Completer<void>? wait;
  int calls = 0;
  bool cancelled = false;

  @override
  Future<SketchDraftDto> read(
    SketchImage image,
    AssistantSettings s,
    RunControl control, {
    required ClaudeCodeClient Function() claudeCode,
    required void Function(void Function() cancel) onCancel,
  }) async {
    calls++;
    onCancel(() => cancelled = true);
    await wait?.future;
    if (error != null) throw error!;
    return SketchDraftDto(
      width: 1200,
      height: 800,
      parts: parts,
      texts: const [],
      crossings: const [],
      joins: const [],
      accepted: const [],
      readNets: const [],
    );
  }
}

class _Assistant extends AssistantController {
  _Assistant(this.settings);

  final AssistantSettings settings;

  @override
  AssistantState build() => AssistantState(settings: settings);
}

void main() {
  setUpAll(
    () async =>
        RustLib.init(externalLibrary: ExternalLibrary.open(rustLibraryPath())),
  );
  tearDownAll(RustLib.dispose);

  late ProviderContainer container;
  SketchState state() => container.read(sketchProvider);
  SketchController ctl() => container.read(sketchProvider.notifier);

  /// Lets the image codec and Rust work until [done].
  Future<void> until(WidgetTester tester, bool Function() done) async {
    for (var i = 0; i < 200 && !done(); i++) {
      await tester.runAsync(
        () => Future<void>.delayed(const Duration(milliseconds: 20)),
      );
      await tester.pump();
    }
    expect(done(), isTrue, reason: 'timeout, error: ${state().error}');
    await tester.pump(const Duration(milliseconds: 300));
  }

  bool idle() =>
      !state().reviewing && !state().loading && state().review != null;

  /// Opens the import from a page below it.
  Future<void> open(
    WidgetTester tester, {
    Uint8List? photo,
    SketchApi api = const SketchApi(),
    AssistantSettings settings = const AssistantSettings(),
    Future<bool> Function(SchematicDto)? onSchematic,
    Size size = const Size(1300, 900),
    Locale locale = const Locale('de'),
  }) async {
    setWindowSize(tester, size);
    final bytes = photo ?? (await tester.runAsync(drawing))!;
    container = ProviderContainer(
      overrides: [
        sketchPhotoSourceProvider.overrideWithValue(FakePhotos(bytes)),
        sketchApiProvider.overrideWithValue(api),
        assistantProvider.overrideWith(() => _Assistant(settings)),
      ],
    );
    addTearDown(container.dispose);
    await tester.pumpWidget(
      UncontrolledProviderScope(
        container: container,
        child: l10nApp(
          locale: locale,
          home: Builder(
            builder: (context) => TextButton(
              onPressed: () =>
                  openSketchImport(context, onSchematic: onSchematic),
              child: const Text('open'),
            ),
          ),
        ),
      ),
    );
    await tester.tap(find.text('open'));
    await tester.pumpAndSettle();
  }

  Future<void> pick(WidgetTester tester) async {
    await tester.tap(find.byKey(const Key('sketch.pick')).first);
    await tester.pump();
    await until(tester, () => state().photo != null && !state().loading);
  }

  /// Screen place of photo pixel ([x], [y]).
  Offset at(WidgetTester tester, double x, double y) {
    final c = tester.state<SketchCanvasState>(find.byType(SketchCanvas));
    return tester.getTopLeft(find.byType(SketchCanvas)) +
        c.toScreen(Offset(x, y));
  }

  void setParts(List<SketchPartDto> parts) {
    for (final p in parts) {
      ctl().setTool(SketchTool.part, kind: p.kind);
      ctl().addPart(p.area.rect);
      ctl().setPart(state().draft!.parts.length - 1, p);
    }
    ctl().setTool(SketchTool.select);
  }

  testWidgets('a drawn buck goes to the schematic editor', (tester) async {
    SchematicDto? taken;
    await open(
      tester,
      onSchematic: (d) async {
        taken = d;
        return true;
      },
    );
    await pick(tester);
    setParts(buckParts());
    await until(tester, idle);
    expect(state().questions, 0);
    expect(state().review!.nets.map((n) => n.pins.length).toList()..sort(), [
      2,
      3,
      3,
      5,
    ]);
    await tester.tap(find.byKey(const Key('sketch.tab.result')));
    await tester.pumpAndSettle();
    expect(find.byKey(const Key('sketch.template.buck.open')), findsOneWidget);
    await tester.tap(find.byKey(const Key('sketch.take')));
    await tester.pumpAndSettle();
    expect(find.byType(SketchImportPage), findsNothing);
    expect(taken!.symbols, hasLength(7));
    expect(taken!.title, 'Handskizze');
  });

  testWidgets('a recognised converter becomes a template project', (
    tester,
  ) async {
    await open(tester);
    await pick(tester);
    setParts(buckParts());
    await until(tester, idle);
    await tester.tap(find.byKey(const Key('sketch.tab.result')));
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const Key('sketch.template.buck.open')));
    await tester.pumpAndSettle();
    expect(find.byType(SketchImportPage), findsNothing);
    final study = container.read(projectProvider).project.study;
    expect(study.topology, Topology.buck);
    expect(study.buck!.vIn, 48);
  });

  testWidgets('parts are placed by tapping and dragging in the photo', (
    tester,
  ) async {
    await open(tester);
    await pick(tester);
    ctl().setTool(SketchTool.part, kind: SchematicSymbolKind.resistor);
    await tester.pump();
    // A drag gives the box, a tap one of the usual size.
    await tester.dragFrom(
      at(tester, 1070, 350),
      at(tester, 1130, 450) - at(tester, 1070, 350),
      kind: PointerDeviceKind.mouse,
    );
    await until(tester, idle);
    final r = state().draft!.parts.single;
    expect(r.name, 'R1');
    expect(
      (r.area.rect.center - const Offset(1100, 400)).distance,
      lessThan(6),
    );
    await tester.tapAt(at(tester, 850, 400));
    await until(tester, () => state().draft!.parts.length == 2 && idle());
    expect(state().draft!.parts[1].name, 'R2');
    expect(state().draft!.parts[1].area.rect.height, closeTo(100, 6));

    // The selected box is moved and resized; undo brings the old box back.
    ctl().setTool(SketchTool.select);
    final before = state().draft!.parts[1].area.rect;
    final step = at(tester, 40, 0) - at(tester, 0, 0);
    await tester.dragFrom(
      at(tester, 850, 400),
      step,
      kind: PointerDeviceKind.mouse,
    );
    await until(tester, idle);
    expect(
      state().draft!.parts[1].area.rect.left,
      closeTo(before.left + 40, 1),
    );
    ctl().undo();
    await until(tester, idle);
    expect(state().draft!.parts[1].area.rect, before);

    // Delete and escape work on the canvas.
    ctl().selectPart(1);
    await tester.sendKeyEvent(LogicalKeyboardKey.delete);
    await until(tester, idle);
    expect(state().draft!.parts, hasLength(1));
  });

  testWidgets('a finger moves the photo, two fingers zoom', (tester) async {
    await open(tester);
    await pick(tester);
    setParts([buckParts().last]);
    await until(tester, idle);
    ctl().selectPart(null);
    final canvas = tester.state<SketchCanvasState>(find.byType(SketchCanvas));
    final before = canvas.toScreen(Offset.zero);
    // On a box that is not selected a finger moves the photo, too.
    await tester.dragFrom(at(tester, 300, 680), const Offset(60, 0));
    expect(canvas.toScreen(Offset.zero).dx, closeTo(before.dx + 60, 1));
    expect(state().draft!.parts.single.area, buckParts().last.area);

    final width =
        canvas.toScreen(const Offset(100, 0)) - canvas.toScreen(Offset.zero);
    final centre = tester.getCenter(find.byType(SketchCanvas));
    final a = await tester.startGesture(centre - const Offset(50, 0));
    final b = await tester.startGesture(centre + const Offset(50, 0));
    await a.moveBy(const Offset(-50, 0));
    await b.moveBy(const Offset(50, 0));
    await a.up();
    await b.up();
    await tester.pump();
    final zoomed =
        canvas.toScreen(const Offset(100, 0)) - canvas.toScreen(Offset.zero);
    expect(zoomed.dx / width.dx, closeTo(2, 0.05));
    expect(state().draft!.parts, hasLength(1));
  });

  testWidgets('questions are answered next to the photo', (tester) async {
    final photo = await tester.runAsync(() => drawing(gap: true));
    await open(tester, photo: photo);
    await pick(tester);
    setParts(buckParts(diode: null));
    await until(tester, idle);
    final codes = state().review!.issues.map((i) => i.code).toSet();
    expect(codes, containsAll(['gap', 'polarity']));
    expect(state().questions, greaterThanOrEqualTo(2));

    // With open questions the circuit is taken only after asking.
    await tester.tap(find.byKey(const Key('sketch.take')));
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const Key('sketch.open.cancel')));
    await tester.pumpAndSettle();
    expect(find.byType(SketchImportPage), findsOneWidget);

    final gap = state().review!.issues.firstWhere((i) => i.code == 'gap');
    await tester.tap(find.byKey(Key('sketch.issue.${gap.key}.join')));
    await until(tester, idle);
    await tester.tap(find.byKey(const Key('sketch.issue.polarity:D1.bottom')));
    await until(tester, idle);
    expect(state().questions, 0);
    expect(state().draft!.joins, hasLength(1));
    expect(state().draft!.parts[2].firstPin, SketchSide.bottom);
    expect(state().review!.templates.first.topology, Topology.buck);
  });

  testWidgets('value, name and kind are edited in the list of parts', (
    tester,
  ) async {
    await open(tester);
    await pick(tester);
    setParts(buckParts());
    ctl().join(
      const SketchPinDto(part_: 'R1', pin: 'a'),
      const SketchPinDto(part_: 'C1', pin: 'a'),
    );
    await until(tester, idle);
    // A question leads to the fields of its part.
    ctl().setPart(5, state().draft!.parts[5].copyWith(text: () => null));
    await until(tester, idle);
    await tester.tap(
      find.byKey(const Key('sketch.issue.value_missing:R1.edit')),
    );
    await tester.pumpAndSettle();
    expect(state().selectedPart, 5);
    expect(find.byKey(const Key('sketch.value')), findsOneWidget);
    await tester.tap(find.byKey(const Key('sketch.part.5')));
    await tester.pumpAndSettle();
    await tester.scrollUntilVisible(
      find.byKey(const Key('sketch.part.5')),
      100,
      scrollable: find
          .descendant(
            of: find.byKey(const Key('sketch.parts')),
            matching: find.byType(Scrollable),
          )
          .first,
    );
    await tester.tap(find.byKey(const Key('sketch.part.5')));
    await tester.pumpAndSettle();
    Future<void> enter(String key, String text) async {
      final f = find.byKey(Key(key));
      await tester.ensureVisible(f);
      await tester.enterText(f, text);
      await tester.testTextInput.receiveAction(TextInputAction.done);
      await until(tester, idle);
    }

    await enter('sketch.value', '4,7');
    expect(state().draft!.parts[5].value, 4.7);
    expect(state().review!.parts[5].valueSource, SketchValueSource.entered);
    await enter('sketch.name', 'Rlast');
    expect(state().draft!.parts[5].name, 'Rlast');
    // Its connection follows the name.
    expect(state().draft!.joins.single.a.part_, 'Rlast');
    // Deleting it takes the connection along.
    ctl().deleteSelection();
    await until(tester, idle);
    expect(state().draft!.joins, isEmpty);
    ctl().undo();
    await until(tester, idle);
    expect(state().draft!.parts, hasLength(7));
  });

  group('reading with Claude', () {
    const allowed = AssistantSettings(
      mode: AssistantMode.cloud,
      cloudConsent: true,
      apiKey: 'test',
    );

    testWidgets('is not started without the cloud assistant', (tester) async {
      final api = FakeReading();
      await open(tester, api: api);
      await pick(tester);
      await tester.tap(find.byKey(const Key('sketch.read')));
      await tester.pumpAndSettle();
      expect(find.byKey(const Key('sketch.setup')), findsOneWidget);
      expect(find.byKey(const Key('sketch.setup.ok')), findsNothing);
      expect(api.calls, 0);
    });

    testWidgets('needs the consent for each photo', (tester) async {
      final api = FakeReading(parts: buckParts());
      await open(tester, api: api, settings: allowed);
      await pick(tester);
      await tester.tap(find.byKey(const Key('sketch.read')));
      await tester.pumpAndSettle();
      await tester.tap(find.byKey(const Key('sketch.consent.cancel')));
      await tester.pumpAndSettle();
      expect(api.calls, 0);
      await tester.tap(find.byKey(const Key('sketch.read')));
      await tester.pumpAndSettle();
      await tester.tap(find.byKey(const Key('sketch.consent.ok')));
      await until(tester, idle);
      expect(api.calls, 1);
      expect(state().draft!.parts, hasLength(7));
      expect(state().review!.templates.first.topology, Topology.buck);
      // Undo gives the photo without parts back.
      ctl().undo();
      await tester.pump();
      expect(state().hasParts, isFalse);
      expect(state().review, isNull);
    });

    testWidgets('can be cancelled and shows its error', (tester) async {
      final wait = Completer<void>();
      final api = FakeReading(parts: buckParts(), wait: wait);
      await open(tester, api: api, settings: allowed);
      await pick(tester);
      final reading = ctl().read();
      await tester.pump();
      expect(state().reading, isTrue);
      await tester.tap(find.byKey(const Key('sketch.read.cancel')));
      await tester.pump();
      expect(api.cancelled, isTrue);
      wait.complete();
      await reading;
      await tester.pump();
      expect(state().hasParts, isFalse);
      expect(state().error, isNull);
    });

    testWidgets('names the reason when nothing was read', (tester) async {
      final api = FakeReading(
        error: 'backend error: no circuit was read: a cat',
      );
      await open(tester, api: api, settings: allowed);
      await pick(tester);
      await ctl().read();
      await tester.pump();
      expect(state().error, contains('no circuit was read: a cat'));
      expect(state().error, isNot(contains('backend error')));
      expect(find.byKey(const Key('sketch.error')), findsOneWidget);
    });
  });

  testWidgets('a picture that cannot be read is an error, not a crash', (
    tester,
  ) async {
    await open(tester, photo: Uint8List.fromList(utf8.encode('no picture')));
    await tester.tap(find.byKey(const Key('sketch.pick')));
    await until(tester, () => state().error != null && !state().loading);
    expect(state().error, contains('JPEG'));
    expect(state().photo, isNull);
  });

  testWidgets('leaving with parts asks first', (tester) async {
    await open(tester);
    await pick(tester);
    setParts([buckParts().last]);
    await until(tester, idle);
    await tester.tap(find.byType(CloseButton));
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const Key('sketch.leave.cancel')));
    await tester.pumpAndSettle();
    expect(find.byType(SketchImportPage), findsOneWidget);
    await tester.tap(find.byType(CloseButton));
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const Key('sketch.leave.ok')));
    await tester.pumpAndSettle();
    expect(find.byType(SketchImportPage), findsNothing);
  });

  testWidgets('photos are turned and cut before there are parts', (
    tester,
  ) async {
    await open(tester);
    await pick(tester);
    await tester.runAsync(ctl().rotatePhoto);
    await tester.pump();
    expect((state().photo!.width, state().photo!.height), (800, 1200));
    expect((state().draft!.width, state().draft!.height), (800, 1200));
    // The upper left corner is now the upper right one: V1 plus at (100, 200) is at (600, 100).
    final px = (await tester.runAsync(() => photoPixels(state().photo!)))!;
    expect(px[(110 * 800 + 598) * 4], lessThan(100));
    await tester.runAsync(
      () => ctl().cropPhoto(const Rect.fromLTRB(100, 200, 500.7, 900)),
    );
    expect((state().photo!.width, state().photo!.height), (400, 700));
    ctl().undo();
    ctl().undo();
    expect(state().photo!.width, 1200);
    expect(state().canUndo, isFalse);
  });

  for (final (size, name) in [
    (const Size(360, 720), 'a phone'),
    (const Size(720, 360), 'a phone in landscape'),
    (const Size(800, 1200), 'a tablet'),
  ]) {
    for (final locale in const [Locale('de'), Locale('en')]) {
      testWidgets('fits $name in ${locale.languageCode}', (tester) async {
        await open(tester, size: size, locale: locale);
        expectNoFrameworkError(tester, reason: 'start');
        await pick(tester);
        setParts(buckParts(diode: null));
        await until(tester, idle);
        for (final tab in ['issues', 'parts', 'result']) {
          await tester.tap(find.byKey(Key('sketch.tab.$tab')));
          await tester.pumpAndSettle();
          expectNoFrameworkError(tester, reason: tab);
        }
      });
    }
  }

  test('every code of Rust has a text of its own', () {
    // The codes of `jouleon_io::sketch::IssueCode`, except `unchecked` (never with a photo).
    const s = SketchState();
    for (final code in [
      'unknown_part', 'part_name', 'unsure', 'polarity', 'windings', //
      'open_pin', 'gap', 'crossing', 'shorted_part', 'side_contact', //
      'nets_differ', 'touching_parts', 'paper_pattern', 'small_photo', //
      'value_unreadable', 'value_missing', 'starting_parameters', //
      'draft_entry', 'no_ground', 'gate_wire', //
    ]) {
      final text = issueText(
        SketchIssueDto(
          key: '$code:${code == 'nets_differ' ? 'A.a=B.b' : 'A.a/B.b'}',
          code: code,
          level: SketchIssueLevel.check,
          message: 'from Rust',
          part_: 'A',
          join: code == 'gap'
              ? const SketchJoinDto(
                  a: SketchPinDto(part_: 'A', pin: 'a'),
                  b: SketchPinDto(part_: 'B', pin: 'b'),
                )
              : null,
        ),
        s,
      );
      expect(text, isNot('from Rust'), reason: code);
    }
    for (final code in [
      'swapped', 'diode_for_switch', 'reversed', 'source_reversed', //
      'dots', 'extra_parts', 'calculated_as_mosfet', 'calculated_as_igbt', //
    ]) {
      expect(
        hintText(TemplateHintDto(code: code, parts: const ['M1'])),
        isNot(startsWith(code)),
        reason: code,
      );
    }
    expect(templateInputNames(Topology.buck, ['v_out']), isNot('v_out'));
  });
}
