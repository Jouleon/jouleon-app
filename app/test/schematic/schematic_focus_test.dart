// Keyboard focus of the free schematic editor in the app shell (#347): the part keys (1–7, G,
// L, P), W and Ctrl+Z work right after the editor becomes visible, without a click into the
// drawing first, and the project page keeps its shortcuts. Real Rust library (see
// test/support/rust_library.dart).
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_rust_bridge/flutter_rust_bridge_for_generated.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:jouleon/src/app.dart';
import 'package:jouleon/src/features/project/project_controller.dart';
import 'package:jouleon/src/features/project/project_io.dart';
import 'package:jouleon/src/features/schematic/schematic_canvas.dart';
import 'package:jouleon/src/features/schematic/schematic_page.dart';
import 'package:jouleon/src/features/schematic/schematic_controller.dart';
import 'package:jouleon/src/rust/frb_generated.dart';
import 'package:jouleon/src/rust/schematic.dart';
import 'package:jouleon/src/shell/app_view.dart';
import 'package:material_ui/material_ui.dart';

import '../support/layout.dart';
import '../support/rust_library.dart';

class _NoRecent implements RecentFilesStore {
  @override
  Future<List<String>> load() async => const [];

  @override
  Future<void> save(List<String> paths) async {}
}

void main() {
  setUpAll(() async {
    await RustLib.init(
      externalLibrary: ExternalLibrary.open(rustLibraryPath()),
    );
  });

  Future<ProviderContainer> pumpApp(WidgetTester tester) async {
    tester.view.physicalSize = const Size(1600, 1100);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);
    await tester.pumpWidget(
      ProviderScope(
        overrides: [recentFilesStoreProvider.overrideWithValue(_NoRecent())],
        child: const JouleonApp(),
      ),
    );
    await tester.pumpAndSettle();
    return appContainer(tester);
  }

  Future<void> tapKey(WidgetTester tester, String key) async {
    await tester.tap(find.byKey(Key(key)));
    await tester.pumpAndSettle();
  }

  Future<void> press(
    WidgetTester tester,
    LogicalKeyboardKey k, {
    bool ctrl = false,
  }) async {
    if (ctrl) await tester.sendKeyDownEvent(LogicalKeyboardKey.controlLeft);
    await tester.sendKeyEvent(k);
    if (ctrl) await tester.sendKeyUpEvent(LogicalKeyboardKey.controlLeft);
    await tester.pump();
  }

  /// Clicks the canvas at its centre (a placing click while a part tool is active).
  Future<void> clickCanvas(WidgetTester tester) async {
    await tester.tapAt(tester.getCenter(find.byType(SchematicCanvas)));
    await tester.pump(const Duration(milliseconds: 400));
  }

  SchematicState editor(ProviderContainer c) => c.read(schematicProvider);

  bool canvasFocused(WidgetTester tester) => tester
      .state<SchematicCanvasState>(find.byType(SchematicCanvas))
      .focusNode
      .hasFocus;

  testWidgets('the part keys work right after switching to the editor tab', (
    tester,
  ) async {
    final c = await pumpApp(tester);
    c.read(projectProvider.notifier).newCircuit();
    await tester.pumpAndSettle();
    await openView(tester, AppView.schematic);
    expect(canvasFocused(tester), isTrue);

    // "1" picks the resistor, a click places it, without a click into the canvas first.
    await press(tester, LogicalKeyboardKey.digit1);
    expect(editor(c).tool, SchematicTool.place);
    expect(editor(c).placeKind, SchematicSymbolKind.resistor);
    await clickCanvas(tester);
    expect(editor(c).doc.symbols, hasLength(1));
    await press(tester, LogicalKeyboardKey.escape);
    // W starts a wire, Ctrl+Z takes the resistor back.
    await press(tester, LogicalKeyboardKey.keyW);
    expect(editor(c).tool, SchematicTool.wire);
    await press(tester, LogicalKeyboardKey.escape);
    await press(tester, LogicalKeyboardKey.keyZ, ctrl: true);
    expect(editor(c).doc.symbols, isEmpty);
  });

  testWidgets('the part keys work right after "Open free schematic editor"', (
    tester,
  ) async {
    // The start project is a template project: the tab shows its schematic read-only.
    final c = await pumpApp(tester);
    await openView(tester, AppView.schematic);
    expect(find.byType(SchematicCanvas), findsOneWidget);
    expect(canvasFocused(tester), isFalse, reason: 'the read-only view');
    await tapKey(tester, 'schematic.template.freeEditor');
    expect(canvasFocused(tester), isTrue);
    await press(tester, LogicalKeyboardKey.keyG);
    expect(editor(c).placeKind, SchematicSymbolKind.ground);
    await press(tester, LogicalKeyboardKey.escape);
    await press(tester, LogicalKeyboardKey.keyW);
    expect(editor(c).tool, SchematicTool.wire);
  });

  testWidgets('a click on an empty area gives the focus back to the canvas', (
    tester,
  ) async {
    final c = await pumpApp(tester);
    c.read(projectProvider.notifier).newCircuit();
    await tester.pumpAndSettle();
    await openView(tester, AppView.schematic);
    // The whole window, so the form of the editor is next to the canvas.
    await tapKey(tester, 'side.expand');
    // A text field of the editor takes the focus while it is edited.
    final field = find
        .descendant(
          of: find.byType(SchematicPage),
          matching: find.byType(EditableText),
        )
        .first;
    await tester.tap(field);
    await tester.pump();
    expect(canvasFocused(tester), isFalse);
    // Keys typed into the field stay there.
    await press(tester, LogicalKeyboardKey.digit1);
    expect(editor(c).tool, SchematicTool.select);
    // On desktop a click outside the field drops its focus to the enclosing scope
    // (simulated by unfocus()); the click must give it back to the canvas.
    FocusManager.instance.primaryFocus?.unfocus();
    await tester.pump();
    await tester.tapAt(
      tester.getBottomLeft(find.byType(SchematicPage)) + const Offset(400, -10),
    );
    await tester.pumpAndSettle();
    expect(canvasFocused(tester), isTrue);
    await press(tester, LogicalKeyboardKey.digit2);
    expect(editor(c).placeKind, SchematicSymbolKind.capacitor);
  });

  testWidgets('the project page gets its focus back after the editor', (
    tester,
  ) async {
    final c = await pumpApp(tester);
    await openView(tester, AppView.schematic);
    await tapKey(tester, 'schematic.template.freeEditor');
    expect(canvasFocused(tester), isTrue);
    await openView(tester, AppView.project);
    expect(FocusManager.instance.primaryFocus?.debugLabel, 'AssistantShell');
    expect(c.read(projectProvider).canUndo, isFalse);
  });
}
