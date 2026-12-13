// Field labels are not cut with an ellipsis at desktop width (B17 of the 2.15.0 GUI audit:
// "Außendurchm…", "T_j,max (optio…", "Wiederholun…", "Schritt h (leer…",
// "Mittelungsperio…", "Automatisch ($…"), in German and English.
//
// The test font draws every glyph as a square of the font size, about 1.6 times as wide as a
// desktop sans font (DejaVu Sans averages about 0.6 em); the pages are pumped with the text
// scaled to that width.
import 'dart:io';

import 'package:flutter/rendering.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_riverpod/misc.dart' show Override;
import 'package:flutter_rust_bridge/flutter_rust_bridge_for_generated.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:jouleon/src/features/field2d/field_controller.dart';
import 'package:jouleon/src/features/field2d/geometry_files.dart';
import 'package:jouleon/src/features/field2d/geometry_tab.dart';
import 'package:jouleon/src/features/magnetics/magnetics_page.dart';
import 'package:jouleon/src/features/measurement/measurement_page.dart';
import 'package:jouleon/src/features/mission/mission_page.dart';
import 'package:jouleon/src/features/optimizer/optimizer_page.dart';
import 'package:jouleon/src/features/project/project_controller.dart';
import 'package:jouleon/src/features/schematic/schematic_run.dart';
import 'package:jouleon/src/rust/frb_generated.dart';
import 'package:material_ui/material_ui.dart';

import '../field2d/fixtures.dart';
import '../support/l10n.dart';
import '../support/rust_library.dart';

String example(String name) =>
    File('../examples/projects/$name.jouleon').readAsStringSync();

/// Texts of the field labels (and selected values) that are cut with an ellipsis.
List<String> truncatedFieldTexts(WidgetTester tester) => [
  for (final e
      in find
          .descendant(
            of: find.byType(InputDecorator),
            matching: find.byType(RichText),
          )
          .evaluate())
    if ((e.renderObject as RenderParagraph?)?.didExceedMaxLines ?? false)
      '${(e.renderObject! as RenderParagraph).text.toPlainText()} '
          '(${e.findAncestorWidgetOfExactType<InputDecorator>()?.decoration.labelText})',
];

void main() {
  setUpAll(() async {
    await RustLib.init(
      externalLibrary: ExternalLibrary.open(rustLibraryPath()),
    );
  });

  Future<void> pump(
    WidgetTester tester,
    Widget page,
    Locale locale, {
    String? project,
    List<Override> overrides = const [],
  }) async {
    // A 1440 px window without the navigation rail.
    tester.view.physicalSize = const Size(1360, 2400);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);
    final container = ProviderContainer(overrides: overrides);
    addTearDown(container.dispose);
    if (project != null) {
      container.read(projectProvider.notifier).openExample(example(project));
    }
    await tester.pumpWidget(
      UncontrolledProviderScope(
        container: container,
        child: l10nApp(
          locale: locale,
          home: Builder(
            builder: (context) => MediaQuery(
              data: MediaQuery.of(context)
                  .copyWith(textScaler: const TextScaler.linear(0.62)),
              child: Scaffold(body: page),
            ),
          ),
        ),
      ),
    );
    await tester.pumpAndSettle();
  }

  for (final locale in const [Locale('de'), Locale('en')]) {
    group('$locale', () {
      testWidgets('magnetics: inductor and transformer', (tester) async {
        await pump(
          tester,
          MagneticsPage(onOpenField: () {}),
          locale,
          project: 'buck-inductor-design',
        );
        expect(truncatedFieldTexts(tester), isEmpty);
        await tester.tap(find.byKey(const Key('magnetics.mode')).last);
        await tester.tap(
          find.text(
            locale.languageCode == 'de' ? 'Transformator' : 'Transformer',
          ),
        );
        await tester.pumpAndSettle();
        expect(truncatedFieldTexts(tester), isEmpty);
      });

      testWidgets('optimizer', (tester) async {
        await pump(
          tester,
          const OptimizerPage(),
          locale,
          project: 'buck-optimizer',
        );
        expect(truncatedFieldTexts(tester), isEmpty);
      });

      testWidgets('load profile', (tester) async {
        await pump(
          tester,
          const MissionPage(),
          locale,
          project: 'buck-drive-cycle',
        );
        expect(truncatedFieldTexts(tester), isEmpty);
      });

      testWidgets('measurement chain', (tester) async {
        await pump(tester, const MeasurementPage(), locale);
        expect(truncatedFieldTexts(tester), isEmpty);
      });

      testWidgets('schematic run panel', (tester) async {
        await pump(
          tester,
          const SingleChildScrollView(child: SchematicRunPanel()),
          locale,
        );
        expect(truncatedFieldTexts(tester), isEmpty);
      });

      testWidgets('geometry tab', (tester) async {
        await pump(
          tester,
          const GeometryTab(),
          locale,
          overrides: [
            fieldApiProvider.overrideWithValue(FakeFieldApi()),
            geometryFileSystemProvider.overrideWithValue(MemoryGeometryFiles()),
          ],
        );
        expect(truncatedFieldTexts(tester), isEmpty);
      });
    });
  }
}
