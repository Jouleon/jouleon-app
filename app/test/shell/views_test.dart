// Every view of the side panel at 480, 720 and 1200 px pane width in German and English, in a
// window that is wide enough for the desktop layout: a view must follow its pane, not the
// window (jouleon/jouleon#377). Needs the native library, see test/support/rust_library.dart.
import 'dart:io';

import 'package:flutter_rust_bridge/flutter_rust_bridge_for_generated.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:jouleon/src/features/datasheet/datasheet_import.dart';
import 'package:jouleon/src/features/project/project_controller.dart';
import 'package:jouleon/src/features/project/project_page.dart';
import 'package:jouleon/src/layout.dart';
import 'package:jouleon/src/rust/frb_generated.dart';
import 'package:jouleon/src/shell/app_view.dart';
import 'package:jouleon/src/shell/app_view_builder.dart';
import 'package:jouleon/src/shell/assistant_shell.dart'
    show buildProjectResults;
import 'package:material_ui/material_ui.dart';

import '../support/layout.dart';
import '../support/rust_library.dart';
import 'shell_support.dart';

/// Some cards of the settings are desktop features; `flutter test` defaults to Android.
final desktop = TargetPlatformVariant.only(TargetPlatform.linux);

void main() {
  setUpAll(() async {
    await RustLib.init(
      externalLibrary: ExternalLibrary.open(rustLibraryPath()),
    );
  });

  for (final width in [480.0, 720.0, 1200.0]) {
    for (final lang in ['de', 'en']) {
      testWidgets('every view fits a $width px pane: $lang', (tester) async {
        final app = ShellApp(tester);
        final view = ValueNotifier(AppView.project);
        addTearDown(view.dispose);
        await app.pump(
          size: const Size(1600, 900),
          language: lang,
          home: _PaneHost(width: width, view: view),
        );
        final project = app.container.read(projectProvider.notifier)
          ..openExample(
            File('assets/examples/buck-drive-cycle.jouleon').readAsStringSync(),
          )
          ..calculate();
        await tester.pumpAndSettle();
        for (final v in AppView.values) {
          view.value = v;
          await tester.pump();
          // The analytic balance comes from Rust in real time.
          await tester.runAsync(
            () => Future<void>.delayed(const Duration(milliseconds: 50)),
          );
          await tester.pumpAndSettle();
          expectNoFrameworkError(tester, reason: '${v.name} at $width, $lang');
          expect(find.byKey(Key('under.test.${v.name}')), findsOneWidget);
        }

        // An own circuit has other forms and results.
        project.openExample(
          File(
            '../jouleon-ffi/tests/shared/jouleon-io/data/'
            'v12_circuit_sweep.jouleon',
          ).readAsStringSync(),
        );
        for (final v in [AppView.project, AppView.schematic]) {
          view.value = v;
          await tester.pumpAndSettle();
          expectNoFrameworkError(tester, reason: 'circuit ${v.name} at $width');
        }
      }, variant: desktop);
    }
  }

  testWidgets('a page lays itself out by its pane, a dialog by the window', (
    tester,
  ) async {
    setWindowSize(tester, const Size(1600, 900));
    late BuildContext inside;
    late BuildContext outside;
    await tester.pumpWidget(
      MaterialApp(
        home: Builder(
          builder: (context) {
            outside = context;
            return Center(
              child: SizedBox(
                width: 500,
                child: Pane(
                  child: Builder(
                    builder: (context) {
                      inside = context;
                      return const SizedBox.expand();
                    },
                  ),
                ),
              ),
            );
          },
        ),
      ),
    );
    expect(windowSizeOf(outside), WindowSize.expanded);
    expect(isInPane(outside), isFalse);
    expect(windowSizeOf(inside), WindowSize.compact);
    expect(isInPane(inside), isTrue);
  });

  testWidgets('a datasheet being checked shows as a view without a dialog', (
    tester,
  ) async {
    final app = ShellApp(tester);
    final view = ValueNotifier(AppView.datasheet);
    addTearDown(view.dispose);
    await app.pump(home: _PaneHost(width: 720, view: view));
    expect(find.byType(UserLibraryCard), findsOneWidget);
    expect(find.byType(DatasheetImportForm), findsNothing);
  });

  test('every view has its own name, and its width fits a panel', () {
    final names = {for (final v in AppView.values) v.name};
    expect(names, hasLength(AppView.values.length));
    for (final v in AppView.values) {
      expect(AppView.fromName(v.name), v);
      expect(v.minWidth, inInclusiveRange(360, 800));
    }
    expect(AppView.fromName('gone'), isNull);
  });
}

/// One view in a pane of [width] inside the window, with the project workspace above it.
class _PaneHost extends StatelessWidget {
  const _PaneHost({required this.width, required this.view});

  final double width;
  final ValueNotifier<AppView> view;

  @override
  Widget build(BuildContext context) => ProjectWorkspace(
    resultsBuilder: buildProjectResults,
    child: ViewHost(
      open: (_) {},
      openHelp: (_) {},
      child: Scaffold(
        body: Align(
          alignment: Alignment.topLeft,
          child: SizedBox(
            width: width,
            child: Pane(
              child: ValueListenableBuilder(
                valueListenable: view,
                builder: (_, v, _) => KeyedSubtree(
                  key: Key('under.test.${v.name}'),
                  child: buildAppView(v),
                ),
              ),
            ),
          ),
        ),
      ),
    ),
  );
}
