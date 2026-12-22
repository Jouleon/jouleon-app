// Window layout setting (v3.3.0, jouleon/jouleon#379): the classic navigation rail or the
// assistant with side tabs, kept in `layout_settings.json` in Jouleon's config folder like the
// language. The classic layout is the default until the assistant layout can do everything by
// itself (v3.4.0).
import 'dart:convert';
import 'dart:io';

import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../project/project_io.dart' show jouleonConfigFile;

/// How the app window is laid out.
enum AppLayout {
  /// Navigation rail, one page at a time.
  classic,

  /// Conversation on the left, pages as tabs of a side panel.
  assistant;

  /// Reads the stored name; anything unknown is [classic].
  static AppLayout fromName(Object? name) =>
      AppLayout.values.where((l) => l.name == name).firstOrNull ??
      AppLayout.classic;
}

/// Persistent [AppLayout]; replaced by a fake in widget tests.
abstract interface class LayoutStore {
  /// The stored choice, `null` if none (first start) or unreadable.
  Future<AppLayout?> load();

  Future<void> save(AppLayout layout);
}

/// Stores the choice as JSON in [jouleonConfigFile] `layout_settings.json`. Does nothing under
/// `flutter test`, so tests never read or change the developer's own settings.
class JsonLayoutStore implements LayoutStore {
  const JsonLayoutStore();

  File? _file() => Platform.environment.containsKey('FLUTTER_TEST')
      ? null
      : jouleonConfigFile('layout_settings.json');

  @override
  Future<AppLayout?> load() async {
    try {
      final f = _file();
      if (f == null || !await f.exists()) return null;
      final data = jsonDecode(await f.readAsString());
      return data is Map ? AppLayout.fromName(data['layout']) : null;
    } catch (_) {
      return null; // A broken file only loses the convenience.
    }
  }

  @override
  Future<void> save(AppLayout layout) async {
    try {
      final f = _file();
      if (f == null) return;
      await f.parent.create(recursive: true);
      await f.writeAsString(jsonEncode({'layout': layout.name}), flush: true);
    } catch (_) {
      // Never fail the switch because the settings could not be written.
    }
  }
}

final layoutStoreProvider = Provider<LayoutStore>(
  (ref) => const JsonLayoutStore(),
);

/// The choice read at app start (`main()` loads it before the first frame); tests override it.
final initialLayoutProvider = Provider<AppLayout>((ref) => AppLayout.classic);

final layoutProvider = NotifierProvider<LayoutController, AppLayout>(
  LayoutController.new,
);

/// Holds the layout choice and stores every change.
class LayoutController extends Notifier<AppLayout> {
  @override
  AppLayout build() => ref.read(initialLayoutProvider);

  /// Switches the layout; takes effect in the next frame.
  void set(AppLayout layout) {
    if (layout == state) return;
    state = layout;
    ref.read(layoutStoreProvider).save(layout);
  }
}
