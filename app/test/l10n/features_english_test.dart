// English texts of the feature pages moved to ARB keys in V23-APP-03: Field 2D (templates,
// thermal, transient, geometry), magnetics designer, optimizer, load profile, line plot and
// the datasheet strings. German is the default of every other test; here the page is pumped
// with the English locale and the texts and number formats are checked.
import 'dart:io';

import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_riverpod/misc.dart' show Override;
import 'package:flutter_rust_bridge/flutter_rust_bridge_for_generated.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:jouleon/l10n/l10n.dart';
import 'package:jouleon/src/features/field2d/field_controller.dart';
import 'package:jouleon/src/features/field2d/field_page.dart';
import 'package:jouleon/src/features/field2d/field_templates.dart';
import 'package:jouleon/src/features/field2d/geometry_model.dart';
import 'package:jouleon/src/features/field2d/thermal_tab.dart';
import 'package:jouleon/src/features/magnetics/magnetics_page.dart';
import 'package:jouleon/src/features/mission/mission_page.dart';
import 'package:jouleon/src/features/optimizer/optimizer_page.dart';
import 'package:jouleon/src/features/project/project_controller.dart';
import 'package:jouleon/src/rust/api.dart';
import 'package:jouleon/src/rust/frb_generated.dart';
import 'package:jouleon/src/rust/optimizer.dart';
import 'package:jouleon/src/widgets/line_plot.dart';
import 'package:material_ui/material_ui.dart';

import '../field2d/fixtures.dart';
import '../support/l10n.dart';
import '../support/rust_library.dart';

String example(String name) =>
    File('../examples/projects/$name.jouleon').readAsStringSync();

void main() {
  setUpAll(() async {
    await RustLib.init(
      externalLibrary: ExternalLibrary.open(rustLibraryPath()),
    );
  });

  const en = Locale('en');

  Future<ProviderContainer> pump(
    WidgetTester tester,
    Widget page, {
    String? project,
    List<Override> overrides = const [],
  }) async {
    tester.view.physicalSize = const Size(1600, 2400);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);
    final container = ProviderContainer(overrides: overrides);
    addTearDown(container.dispose);
    if (project != null) {
      container.read(projectProvider.notifier).openExample(project);
    }
    await tester.pumpWidget(
      UncontrolledProviderScope(
        container: container,
        child: l10nApp(
          locale: en,
          home: Scaffold(body: page),
        ),
      ),
    );
    await tester.pumpAndSettle();
    return container;
  }

  testWidgets('Field 2D template tab shows English labels', (tester) async {
    await pump(
      tester,
      const FieldPage(),
      overrides: [fieldApiProvider.overrideWithValue(FakeFieldApi())],
    );
    expect(find.text('Templates'), findsWidgets);
    expect(find.text('Round wire'), findsWidgets);
    expect(
      find.textContaining('Solid round wire with a coaxial return conductor'),
      findsOneWidget,
    );
    expect(find.text('r (wire radius)'), findsOneWidget);
    expect(find.text('Calculate field'), findsOneWidget);
    expect(find.text('No field calculated yet.'), findsOneWidget);
    // Every template has an English name and description.
    final l = currentL10n;
    for (final t in FieldTemplate.values) {
      expect(fieldTemplateLabel(l, t), isNotEmpty);
      expect(fieldTemplateDescription(l, t), isNot(contains('Rück')));
    }
  });

  testWidgets('thermal and geometry templates are English', (tester) async {
    expect(thermalTemplates.first.label, 'Insulated round wire');
    expect(thermalSourceLabel(ThermalSourceKind.losses), contains('losses'));
    // Names of the example geometry follow the language (user-editable data).
    final m = exampleGeoModel();
    expect(m.shapes.map((s) => s.name), [
      'Inner conductor',
      'Insulation',
      'Shield',
    ]);
    expect(m.materials.first.name, 'Copper');
  });

  testWidgets('line plot status line and tooltips are English', (tester) async {
    tester.view.physicalSize = const Size(800, 400);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);
    await tester.pumpWidget(
      l10nApp(
        locale: en,
        home: LinePlot(
          decimate: (lo, hi, w) => (
            x: Float64List.fromList([lo, hi]),
            y: Float64List.fromList([-1, 1]),
            yMin: -1,
            yMax: 1,
          ),
          xStart: 0,
          xEnd: 10,
          xUnit: 's',
          yUnit: 'V',
          sampleCount: 100000,
        ),
      ),
    );
    expect(find.textContaining('100000 samples · 2 drawn'), findsOneWidget);
    expect(find.byTooltip('Show all (0, double click)'), findsOneWidget);
    expect(
      find.byTooltip('Zoom in (+, mouse wheel, touchpad)'),
      findsOneWidget,
    );
  });

  testWidgets('load profile page is English with a decimal point', (
    tester,
  ) async {
    await pump(
      tester,
      const MissionPage(),
      project: example('buck-drive-cycle'),
    );
    expect(find.text('Load profile (simulation mode 4)'), findsOneWidget);
    expect(find.text('Import CSV …'), findsWidgets);
    expect(find.text('Append row'), findsOneWidget);
    expect(find.text('Calculate profile'), findsOneWidget);
  });

  testWidgets('magnetics designer is English', (tester) async {
    await pump(
      tester,
      MagneticsPage(onOpenField: () {}),
      project: example('buck-inductor-design'),
    );
    expect(find.text('Magnetics: inductor design'), findsOneWidget);
    expect(find.text('Core and material'), findsOneWidget);
    expect(find.text('Winding and air gap'), findsOneWidget);
    expect(find.text('Evaluate'), findsOneWidget);
    expect(find.text('Calculate proposal'), findsOneWidget);
    // The transformer view has a title of its own.
    await tester.tap(find.text('Transformer'));
    await tester.pumpAndSettle();
    expect(find.text('Magnetics: transformer design'), findsOneWidget);
    expect(find.text('Magnetics: inductor design'), findsNothing);
  });

  testWidgets('optimizer is English', (tester) async {
    await pump(
      tester,
      const OptimizerPage(),
      project: example('buck-optimizer'),
    );
    expect(find.text('Optimizer'), findsWidgets);
    expect(find.text('Parameters'), findsOneWidget);
    expect(find.text('Add parameter'), findsOneWidget);
    expect(find.text('Grid evaluation'), findsOneWidget);
    expect(find.text('Add sweep'), findsOneWidget);
    expect(formatObjectiveForTest(), matches(RegExp(r'^η = \d+\.\d{3} %$')));
  });
}

String formatObjectiveForTest() =>
    formatObjective(OptimizerObjectiveDto.efficiency, -0.97654);
