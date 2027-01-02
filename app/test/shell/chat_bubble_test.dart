// The conversation as a bubble over the tabs (Android): opening, choosing a page, dragging,
// "back", and that the desktop keeps its columns.
// Needs the native library, see test/support/rust_library.dart.
import 'package:flutter/services.dart';
import 'package:flutter_rust_bridge/flutter_rust_bridge_for_generated.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:jouleon/src/features/project/project_controller.dart';
import 'package:jouleon/src/features/schematic/schematic_controller.dart';
import 'package:jouleon/src/rust/frb_generated.dart';
import 'package:jouleon/src/rust/schematic.dart' show schematicFromSpice;
import 'package:jouleon/src/shell/app_view.dart';
import 'package:jouleon/src/shell/chat_bubble.dart';
import 'package:jouleon/src/shell/conversation.dart';
import 'package:jouleon/src/shell/side_tabs.dart';
import 'package:jouleon/src/web/web_services.dart' show webDemoProvider;
import 'package:material_ui/material_ui.dart';

import '../support/layout.dart';
import '../support/rust_library.dart';
import 'shell_support.dart';

const phone = Size(412, 915);
const margin = ChatBubble.margin;

void main() {
  setUpAll(() async {
    await RustLib.init(
      externalLibrary: ExternalLibrary.open(rustLibraryPath()),
    );
  });

  Finder key(String k) => find.byKey(Key(k));
  Finder hit(String k) => key(k).hitTestable();

  /// The app with a calculated example, its tabs in front.
  Future<ShellApp> withTabs(
    WidgetTester tester, {
    Size size = phone,
    SideTabsMemory memory = const SideTabsMemory(),
  }) async {
    final app = ShellApp(tester);
    await app.pump(size: size, assistantOn: true, memory: memory);
    await app.waitForResult(() => app.tapOnly('start.example.buck-inductor'));
    app.tabsCtl.showChat(false);
    await tester.pumpAndSettle();
    expect(hit('chat.bubble'), findsOneWidget);
    return app;
  }

  Future<bool> back(WidgetTester tester) async {
    final left = <String>[];
    tester.binding.defaultBinaryMessenger.setMockMethodCallHandler(
      SystemChannels.platform,
      (call) async {
        left.add(call.method);
        return null;
      },
    );
    addTearDown(
      () => tester.binding.defaultBinaryMessenger.setMockMethodCallHandler(
        SystemChannels.platform,
        null,
      ),
    );
    await tester.binding.handlePopRoute();
    await tester.pumpAndSettle();
    return left.contains('SystemNavigator.pop');
  }

  testWidgets('the bubble is there on every tab and opens the conversation '
      'over it', (tester) async {
    final app = await withTabs(tester);
    expect(key('side.chat'), findsNothing);
    for (final v in [AppView.settings, AppView.schematic, AppView.plot]) {
      app.tabsCtl.open(v);
      await tester.pumpAndSettle();
      expect(hit('chat.bubble'), findsOneWidget, reason: v.name);
    }
    await app.tap('chat.bubble');
    expect(hit('assistant.input'), findsOneWidget);
    expect(key('chat.bubble'), findsNothing);
    // The tab stays where it is, and its bar can still be used.
    expect(key('view.plot'), findsOneWidget);
    await tester.enterText(key('assistant.input'), 'half a question');
    await app.tap('tab.schematic');
    expect(app.tabs.active, AppView.schematic);
    expect(hit('assistant.input'), findsNothing);
    // What was typed is still there.
    await app.tap('chat.bubble');
    expect(find.text('half a question'), findsOneWidget);
    await app.tap('bubble.close');
    expect(hit('view.schematic'), findsOneWidget);
    expect(hit('chat.bubble'), findsOneWidget);
    expectNoFrameworkError(tester);
  }, variant: TargetPlatformVariant.only(TargetPlatform.android));

  testWidgets('help and encyclopedia in the card; it always opens with the '
      'conversation', (tester) async {
    final app = await withTabs(tester);
    app.tabsCtl.open(AppView.schematic);
    await tester.pumpAndSettle();
    await app.tap('chat.bubble');
    await app.tap('bubble.page.help');
    // The help of the shown tab.
    expect(hit('help.schematic'), findsOneWidget);
    expect(hit('assistant.input'), findsNothing);
    await app.tap('bubble.page.encyclopedia');
    await app.waitFor(
      () => key('encyclopedia.article.overview').evaluate().isNotEmpty,
    );
    final article = key('encyclopedia.article.overview');
    await tester.ensureVisible(article);
    await tester.pumpAndSettle();
    await tester.tap(article);
    await tester.pumpAndSettle();
    expect(hit('encyclopedia.back'), findsOneWidget);
    expect(key('encyclopedia.close'), findsNothing);

    await app.tap('bubble.close');
    await app.tap('chat.bubble');
    expect(hit('assistant.input'), findsOneWidget);
    // Chosen again, the article is still open.
    await app.tap('bubble.page.encyclopedia');
    expect(hit('encyclopedia.back'), findsOneWidget);
    // A question of the assistant brings the conversation to the front.
    app.tabsCtl.showChat(true);
    await tester.pumpAndSettle();
    expect(hit('assistant.input'), findsOneWidget);
    expectNoFrameworkError(tester);
  }, variant: TargetPlatformVariant.only(TargetPlatform.android));

  testWidgets('dragged, the bubble goes to the nearer side and is there again '
      'after a restart', (tester) async {
    final app = await withTabs(tester);
    final bar = tester.getRect(key('side.tabs')).bottom;
    final before = tester.getRect(key('chat.bubble'));
    expect(before.right, 412 - margin);
    await tester.drag(key('chat.bubble'), const Offset(-250, -300));
    await tester.pumpAndSettle();
    final after = tester.getRect(key('chat.bubble'));
    expect(after.left, margin);
    expect(after.top, closeTo(before.top - 300, 40));
    expect(hit('assistant.input'), findsNothing, reason: 'a drag is no tap');

    final stored = SideTabsMemory.fromJson(app.tabsStore.memory.toJson());
    expect(stored.bubble, app.tabs.bubble);
    expect(stored.bubble.left, isTrue);

    // It never leaves the screen or covers the tab bar.
    await tester.drag(key('chat.bubble'), const Offset(-900, -2000));
    await tester.pumpAndSettle();
    expect(tester.getRect(key('chat.bubble')).top, greaterThan(bar));
    expect(tester.getRect(key('chat.bubble')).left, margin);
    await tester.drag(key('chat.bubble'), const Offset(900, 2000));
    await tester.pumpAndSettle();
    expect(tester.getRect(key('chat.bubble')).bottom, 915 - margin);

    // Turned to landscape it is on the screen as well.
    setWindowSize(tester, const Size(915, 412));
    await tester.pumpAndSettle();
    expect(tester.getRect(key('chat.bubble')).bottom, 412 - margin);
    await app.tap('chat.bubble');
    expect(hit('assistant.input'), findsOneWidget);
    await app.tap('bubble.close');
    expectNoFrameworkError(tester);
  }, variant: TargetPlatformVariant.only(TargetPlatform.android));

  testWidgets('"back" closes the card; from the tabs it leaves the app, with '
      'unsaved changes only after asking', (tester) async {
    final app = await withTabs(tester);
    await app.tap('chat.bubble');
    await app.tap('bubble.page.help');
    expect(await back(tester), isFalse);
    expect(hit('chat.bubble'), findsOneWidget);

    // An open menu closes first.
    await app.tap('view.menu');
    expect(await back(tester), isFalse);
    expect(key('view.menu.plot'), findsNothing);
    expect(await back(tester), isTrue);

    app.tabsCtl.open(AppView.project);
    await tester.pumpAndSettle();
    await tester.enterText(key('project.name'), 'changed');
    await tester.pumpAndSettle();
    expect(app.container.read(projectProvider).dirty, isTrue);
    expect(await back(tester), isFalse);
    await app.tap('dialog.unsaved.cancel');
    expect(hit('chat.bubble'), findsOneWidget);
    expect(await back(tester), isFalse);
    final calls = <String>[];
    tester.binding.defaultBinaryMessenger.setMockMethodCallHandler(
      SystemChannels.platform,
      (call) async {
        calls.add(call.method);
        return null;
      },
    );
    await app.tap('dialog.unsaved.discard');
    expect(calls, contains('SystemNavigator.pop'));
    expectNoFrameworkError(tester);
  }, variant: TargetPlatformVariant.only(TargetPlatform.android));

  testWidgets('what was typed survives every way out of the card', (
    tester,
  ) async {
    final app = await withTabs(tester, size: const Size(800, 1280));
    await app.tap('chat.bubble');
    await tester.enterText(key('assistant.input'), 'draft');
    await app.tap('bubble.page.help');
    await app.tap('bubble.close');
    // Turned, the tablet has both columns.
    setWindowSize(tester, const Size(1280, 800));
    await tester.pumpAndSettle();
    expect(find.text('draft').hitTestable(), findsOneWidget);
    setWindowSize(tester, const Size(800, 1280));
    await tester.pumpAndSettle();
    await app.tap('chat.bubble');
    expect(find.text('draft').hitTestable(), findsOneWidget);
    // Without a tab the conversation fills the screen.
    await app.tap('bubble.page.help');
    for (final v in [...app.tabs.open]) {
      app.tabsCtl.close(v);
    }
    await tester.pumpAndSettle();
    expect(find.text('draft').hitTestable(), findsOneWidget);
    app.tabsCtl.popUp(AppView.field);
    await tester.pumpAndSettle();
    expect(key('bubble.card'), findsOneWidget);
    expect(find.text('draft').hitTestable(), findsOneWidget);
  }, variant: TargetPlatformVariant.only(TargetPlatform.android));

  testWidgets('the card takes the keyboard from the tab, the tab bar stays '
      'readable', (tester) async {
    final semantics = tester.ensureSemantics();
    final app = await withTabs(tester);
    app.tabsCtl.open(AppView.project);
    await tester.pumpAndSettle();
    await tester.tap(key('project.name'));
    await tester.pumpAndSettle();
    expect(tester.testTextInput.isVisible, isTrue);
    expect(find.semantics.byLabel('Projekt'), findsWidgets);
    app.tabsCtl.showChat(true);
    await tester.pumpAndSettle();
    expect(tester.testTextInput.isVisible, isFalse);
    expect(find.semantics.byLabel('Projekt'), findsWidgets);
    await tester.tapAt(const Offset(200, 80));
    await tester.pumpAndSettle();
    expect(key('bubble.card'), findsNothing, reason: 'a tap beside the card');
    semantics.dispose();
  }, variant: TargetPlatformVariant.only(TargetPlatform.android));

  testWidgets('"back" asks before an own drawing is lost', (tester) async {
    final app = await withTabs(tester);
    app.container
        .read(schematicProvider.notifier)
        .commit(schematicFromSpice(text: 'RC\nR1 a 0 1k\n.end\n'));
    await tester.pumpAndSettle();
    expect(await back(tester), isFalse);
    await app.tap('schematic.unsaved.cancel');
    expect(hit('chat.bubble'), findsOneWidget);
  }, variant: TargetPlatformVariant.only(TargetPlatform.android));

  testWidgets('a waiting question shows on the bubble; at the left side a drag '
      'moves it, not the sidebar', (tester) async {
    final app = await withTabs(
      tester,
      memory: const SideTabsMemory(bubble: (left: true, y: 0.5)),
    );
    bool waiting() =>
        tester.widget<Badge>(key('chat.bubble.waiting')).isLabelVisible;
    expect(waiting(), isFalse);
    final chat = app.container.read(conversationProvider.notifier);
    final id = chat.addChange(
      const [],
      byAssistant: true,
      phase: ChangePhase.pending,
    );
    await tester.pumpAndSettle();
    expect(waiting(), isTrue);
    chat.changePhase(id, ChangePhase.discarded);
    await tester.pumpAndSettle();
    expect(waiting(), isFalse);

    final at = tester.getRect(key('chat.bubble')).centerLeft;
    await tester.dragFrom(at + const Offset(1, 0), const Offset(300, 0));
    await tester.pumpAndSettle();
    expect(key('shell.drawer'), findsNothing);
    expect(app.tabs.bubble.left, isFalse);
  }, variant: TargetPlatformVariant.only(TargetPlatform.android));

  testWidgets('from the start page "back" and the bubble lead to the start '
      'page', (tester) async {
    final app = ShellApp(tester);
    await app.pump(size: phone);
    await app.openByMenu(AppView.settings);
    await app.tap('chat.bubble');
    expect(key('bubble.card'), findsNothing);
    expect(hit('assistant.input'), findsOneWidget);
    await app.tap('conversation.showTabs');
    expect(await back(tester), isFalse);
    expect(hit('assistant.input'), findsOneWidget);
  }, variant: TargetPlatformVariant.only(TargetPlatform.android));

  testWidgets('little height: everything fits, also with the keyboard', (
    tester,
  ) async {
    final app = await withTabs(tester, size: const Size(640, 360));
    await app.tap('chat.bubble');
    for (final p in BubblePage.values) {
      await app.tap('bubble.page.${p.name}');
      expectNoFrameworkError(tester, reason: p.name);
    }
    await app.tap('bubble.page.chat');
    tester.view.viewInsets = const FakeViewPadding(bottom: 200);
    await tester.pumpAndSettle();
    expectNoFrameworkError(tester, reason: 'keyboard');
    expect(hit('assistant.input'), findsOneWidget);
    tester.view.resetViewInsets();
    await tester.pumpAndSettle();
    expect(hit('bubble.close'), findsOneWidget);
  }, variant: TargetPlatformVariant.only(TargetPlatform.android));

  testWidgets(
    'a tablet with room for both columns shows the conversation; only the '
    'expanded tab has the bubble',
    (tester) async {
      final app = ShellApp(tester);
      await app.pump(size: const Size(1280, 800), assistantOn: true);
      await app.waitForResult(() => app.tapOnly('start.example.buck-inductor'));
      expect(hit('assistant.input'), findsOneWidget);
      expect(key('chat.bubble'), findsNothing);
      await app.tap('side.expand');
      expect(hit('chat.bubble'), findsOneWidget);
      await app.tap('chat.bubble');
      expect(hit('assistant.input'), findsOneWidget);
      expect(key('chat.bubble'), findsNothing);
      expect(key('bubble.card'), findsNothing);
    },
    variant: TargetPlatformVariant.only(TargetPlatform.android),
  );

  testWidgets('no bubble on the desktop', (tester) async {
    final app = ShellApp(tester);
    await app.pump(size: const Size(700, 900));
    await app.waitForResult(() => app.tapOnly('start.example.buck-inductor'));
    await app.tap('conversation.showTabs');
    expect(key('chat.bubble'), findsNothing);
    expect(hit('side.chat'), findsOneWidget);
  }, variant: TargetPlatformVariant.desktop());

  testWidgets('no bubble in the web demo on a phone', (tester) async {
    final app = ShellApp(tester);
    await app.pump(
      size: phone,
      overrides: [webDemoProvider.overrideWithValue(true)],
    );
    await app.openByMenu(AppView.plot);
    expect(key('chat.bubble'), findsNothing);
    expect(hit('side.chat'), findsOneWidget);
  }, variant: TargetPlatformVariant.only(TargetPlatform.android));

  test('a broken stored place falls back to the default', () {
    for (final json in [
      {'bubble': 3},
      {
        'bubble': {'left': true, 'y': 'low'},
      },
      <String, Object?>{},
    ]) {
      expect(
        SideTabsMemory.fromJson(json).bubble,
        const SideTabsMemory().bubble,
      );
    }
    expect(
      SideTabsMemory.fromJson({
        'bubble': {'left': true, 'y': 7},
      }).bubble,
      (left: true, y: 1.0),
    );
  });
}
