// The app in the assistant layout for widget tests: fakes for everything that would touch the
// developer's settings, an own project store, and access to the providers.
import 'dart:convert';
import 'dart:io';

import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_riverpod/misc.dart' show Override;
import 'package:flutter_test/flutter_test.dart';
import 'package:jouleon/src/app.dart';
import 'package:jouleon/src/features/assistant/assistant_service.dart';
import 'package:jouleon/src/features/assistant/assistant_settings.dart';
import 'package:jouleon/src/features/mcp/mcp_controller.dart';
import 'package:jouleon/src/features/project/project_io.dart';
import 'package:jouleon/src/features/settings/language_settings.dart';
import 'package:jouleon/src/features/settings/layout_settings.dart';
import 'package:jouleon/src/features/start/start_panel.dart';
import 'package:jouleon/src/shell/app_view.dart';
import 'package:jouleon/src/shell/conversation.dart';
import 'package:jouleon/src/shell/conversation_store.dart';
import 'package:jouleon/src/shell/side_tabs.dart';
import 'package:material_ui/material_ui.dart';

import '../assistant/fakes.dart';
import '../l10n/language_switch_test.dart' show FakeLanguageStore;
import '../project/project_workspace_test.dart'
    show MemoryFileSystem, MemoryRecentStore;
import '../settings/mcp_settings_test.dart'
    show FakeMcpBackend, FakeMcpSettingsStore;
import '../support/layout.dart';

class FakeSideTabsStore implements SideTabsStore {
  SideTabsMemory memory = const SideTabsMemory();
  int saves = 0;

  @override
  Future<SideTabsMemory> load() async => memory;

  @override
  Future<void> save(SideTabsMemory m) async {
    memory = m;
    saves++;
  }
}

class FakeLayoutStore implements LayoutStore {
  AppLayout? stored;

  @override
  Future<AppLayout?> load() async => stored;

  @override
  Future<void> save(AppLayout layout) async => stored = layout;
}

class FakeConversationStore implements ConversationStore {
  /// By id, as JSON text like on the disk.
  final files = <String, String>{};

  @override
  Future<List<SavedConversation>> load() async => [
    for (final f in files.values) SavedConversation.fromJson(jsonDecode(f))!,
  ];

  @override
  Future<void> save(SavedConversation c) async =>
      files[c.id] = jsonEncode(c.toJson());

  @override
  Future<void> delete(String id) async => files.remove(id);
}

/// The running app of a test.
class ShellApp {
  ShellApp(this.tester);

  final WidgetTester tester;
  final files = MemoryFileSystem();
  final tabsStore = FakeSideTabsStore();
  final layoutStore = FakeLayoutStore();
  final assistant = FakeAssistantService();
  final recent = MemoryRecentStore();

  /// The saved conversations; shared by two apps of a test it survives a "restart".
  FakeConversationStore chats = FakeConversationStore();
  late final ProviderContainer container;

  /// Shows the app in a [size] window. [assistantOn]: with a (fake) local model; [home]
  /// instead of the app shell.
  Future<void> pump({
    Size size = const Size(1600, 1000),
    AppLayout layout = AppLayout.assistant,
    bool assistantOn = false,
    String language = 'de',
    SideTabsMemory memory = const SideTabsMemory(),
    List<Override> overrides = const [],
    Widget? home,
  }) async {
    setWindowSize(tester, size);
    tester.platformDispatcher.localesTestValue = [Locale(language)];
    addTearDown(tester.platformDispatcher.clearLocalesTestValue);
    tabsStore.memory = memory;
    container = ProviderContainer(
      overrides: [
        initialLayoutProvider.overrideWithValue(layout),
        layoutStoreProvider.overrideWithValue(layoutStore),
        initialSideTabsProvider.overrideWithValue(memory),
        sideTabsStoreProvider.overrideWithValue(tabsStore),
        languageStoreProvider.overrideWithValue(FakeLanguageStore()),
        projectFileSystemProvider.overrideWithValue(files),
        recentFilesStoreProvider.overrideWithValue(recent),
        conversationStoreProvider.overrideWithValue(chats),
        mcpBackendProvider.overrideWithValue(FakeMcpBackend()),
        mcpSettingsStoreProvider.overrideWithValue(FakeMcpSettingsStore()),
        // Read directly: the asset bundle caches futures across tests, and those of an earlier
        // test never complete.
        exampleLoaderProvider.overrideWithValue(
          (e) async => File(e.asset).readAsStringSync(),
        ),
        assistantServiceProvider.overrideWithValue(assistant),
        assistantSettingsStoreProvider.overrideWithValue(
          FakeSettingsStore(
            assistantOn
                ? const AssistantSettings(
                    mode: AssistantMode.local,
                    modelPath: '/models/m.gguf',
                  )
                : null,
          ),
        ),
        ...overrides,
      ],
    );
    addTearDown(container.dispose);
    await tester.pumpWidget(
      UncontrolledProviderScope(
        container: container,
        child: JouleonApp(home: home),
      ),
    );
    await tester.pumpAndSettle();
  }

  SideTabsState get tabs => container.read(sideTabsProvider);
  SideTabs get tabsCtl => container.read(sideTabsProvider.notifier);

  Future<void> tap(String key) async {
    await tester.tap(find.byKey(Key(key)));
    await tester.pumpAndSettle();
  }

  /// Taps without waiting for the frames to settle.
  Future<void> tapOnly(String key) async {
    await tester.ensureVisible(find.byKey(Key(key)));
    await tester.tap(find.byKey(Key(key)));
  }

  /// Taps something that calculates: the progress ring turns until Rust answers in real time,
  /// so the frames cannot settle before.
  Future<void> tapAndCalculate(String key) => waitForResult(() => tapOnly(key));

  /// Runs [action], which starts a calculation, and waits until its result is there.
  Future<void> waitForResult(Future<void> Function() action) async {
    final before = results.length;
    await action();
    await waitFor(
      () =>
          results.length > before && results.last.phase != ResultPhase.running,
    );
  }

  List<ConversationEntry> get entries => container.read(conversationProvider);
  List<ResultEntry> get results => entries.whereType<ResultEntry>().toList();

  /// The saved conversations as the app lists them.
  List<SavedConversation> get saved =>
      container.read(savedConversationsProvider);

  /// Types [text] into the input line of the conversation and sends it.
  Future<void> type(String text) async {
    await tester.enterText(find.byKey(const Key('assistant.input')), text);
    await tester.pump();
    await tapOnly('assistant.send');
    await tester.pump();
  }

  /// Opens [view] with the "+" menu.
  Future<void> openByMenu(AppView view) async {
    await tap('view.menu');
    await tap('view.menu.${view.name}');
  }

  Future<void> shortcut(LogicalKeyboardKey key, {bool shift = false}) async {
    await keys(key, shift: shift);
    await tester.pumpAndSettle();
  }

  /// Presses Ctrl (and Shift) with [key].
  Future<void> keys(LogicalKeyboardKey key, {bool shift = false}) async {
    await tester.sendKeyDownEvent(LogicalKeyboardKey.controlLeft);
    if (shift) await tester.sendKeyDownEvent(LogicalKeyboardKey.shiftLeft);
    await tester.sendKeyEvent(key);
    if (shift) await tester.sendKeyUpEvent(LogicalKeyboardKey.shiftLeft);
    await tester.sendKeyUpEvent(LogicalKeyboardKey.controlLeft);
  }

  /// Lets a calculation in Rust finish (real time, unlike the fake clock of the test).
  Future<void> waitFor(bool Function() done) async {
    for (var i = 0; i < 200 && !done(); i++) {
      await tester.runAsync(
        () => Future<void>.delayed(const Duration(milliseconds: 25)),
      );
      await tester.pump();
    }
    expect(done(), isTrue);
    await tester.pumpAndSettle();
  }
}
