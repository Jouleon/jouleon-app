// Study pages of V20-APP-02 against the real Rust library: Lastprofil (mode 4), Magnetik
// (designer) and Optimierer, with the example projects of examples/projects/ (format 8).
// Expected numbers come from direct calls of the same Rust functions; the tests check that the
// pages show them and that proposals are applied only after confirmation.
// Needs `cargo build -p jouleon-ffi` first (see test/support/rust_library.dart).
import 'dart:io';

import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_rust_bridge/flutter_rust_bridge_for_generated.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:jouleon/src/app.dart';
import 'package:jouleon/src/features/magnetics/magnetics_page.dart';
import 'package:jouleon/src/features/mission/mission_page.dart';
import 'package:jouleon/src/features/optimizer/optimizer_page.dart';
import 'package:jouleon/src/features/project/project_controller.dart';
import 'package:jouleon/src/features/project/project_edit.dart';
import 'package:jouleon/src/features/settings/settings_page.dart';
import 'package:jouleon/src/features/studies/study_files.dart';
import 'package:jouleon/src/features/studies/study_widgets.dart';
import 'package:jouleon/src/features/sweep/sweep_model.dart';
import 'package:jouleon/src/rust/api.dart';
import 'package:jouleon/src/rust/frb_generated.dart';
import 'package:jouleon/src/rust/magnetics.dart';
import 'package:jouleon/src/rust/mission.dart';
import 'package:jouleon/src/rust/optimizer.dart';
import 'package:jouleon/src/rust/params.dart';
import 'package:jouleon/src/shell/app_view.dart';
import 'package:jouleon/src/units.dart';
import 'package:jouleon/src/widgets/line_plot.dart';
import 'package:material_ui/material_ui.dart';

import '../support/layout.dart';
import '../support/rust_library.dart';
import '../support/l10n.dart';

String example(String name) =>
    File('assets/examples/$name.jouleon').readAsStringSync();

class FakeCsv implements StudyFileSystem {
  final files = <String, String>{};
  String? nextOpen;
  String? nextSave;
  Object? writeError;

  @override
  Future<String?> pickOpenCsv() async => nextOpen;

  @override
  Future<String?> pickSaveCsv({required String suggestedName}) async =>
      nextSave;

  @override
  Future<String> read(String path) async => files[path]!;

  @override
  Future<void> write(String path, String contents) async {
    if (writeError case final e?) throw e;
    files[path] = contents;
  }
}

void main() {
  setUpAll(() async {
    await RustLib.init(
      externalLibrary: ExternalLibrary.open(rustLibraryPath()),
    );
  });

  late FakeCsv fs;

  Future<ProviderContainer> pump(
    WidgetTester tester,
    Widget page, {
    String? project,
  }) async {
    tester.view.physicalSize = const Size(1600, 2400);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);
    fs = FakeCsv();
    final container = ProviderContainer(
      overrides: [studyFilesProvider.overrideWithValue(fs)],
    );
    addTearDown(container.dispose);
    if (project != null) {
      container.read(projectProvider.notifier).openExample(project);
    }
    await tester.pumpWidget(
      UncontrolledProviderScope(
        container: container,
        child: l10nApp(home: Scaffold(body: page)),
      ),
    );
    await tester.pumpAndSettle();
    return container;
  }

  /// Lets async Rust calls finish until [done] holds.
  Future<void> waitFor(WidgetTester tester, bool Function() done) async {
    for (var i = 0; i < 1500 && !done(); i++) {
      await tester.runAsync(
        () => Future<void>.delayed(const Duration(milliseconds: 20)),
      );
      await tester.pump();
    }
    expect(done(), isTrue, reason: 'async run did not finish');
  }

  group('Lastprofil', () {
    testWidgets('drive cycle: table, run, max T_j and rainflow from Rust', (
      tester,
    ) async {
      final c = await pump(
        tester,
        const MissionPage(),
        project: example('buck-drive-cycle'),
      );
      final profile = c.read(projectProvider).project.loadProfile!;
      expect(find.byKey(const Key('mission.table')), findsOneWidget);
      expect(find.byKey(const Key('mission.profilePlot')), findsOneWidget);
      expect(profile.channels, [
        ProjectParameterDto.loadCurrent,
        ProjectParameterDto.ambientTemperature,
      ]);

      await tester.tap(find.byKey(const Key('mission.run')));
      await tester.pump();
      await waitFor(tester, () => !c.read(missionRunProvider).running);
      await tester.pumpAndSettle();
      expect(find.byKey(const Key('mission.error')), findsNothing);

      final expected = await tester.runAsync(
        () => missionRunControlled(
          file: c.read(projectProvider).file,
          control: FieldControl(),
          width: missionPlotWidth,
        ),
      );
      for (final d in expected!.devices) {
        expect(
          tester.widget<Text>(find.byKey(Key('mission.tjMax.${d.id}'))).data,
          'T_j,max ${formatCelsius(d.tJMax)}',
        );
        expect(find.byKey(Key('mission.rainflow.${d.id}')), findsOneWidget);
      }
      expect(find.byKey(const Key('mission.tjPlot')), findsOneWidget);
      expect(find.byKey(const Key('mission.lossPlot')), findsOneWidget);
    });

    testWidgets('one axis per unit; the results scroll into view after a run', (
      tester,
    ) async {
      final c = await pump(
        tester,
        const MissionPage(),
        project: example('buck-drive-cycle'),
      );
      // Load current (A) and ambient temperature (°C) each get their own pane and y axis.
      expect(find.byKey(const Key('mission.profilePlot.A')), findsOneWidget);
      expect(find.byKey(const Key('mission.profilePlot.°C')), findsOneWidget);
      final current = tester.widget<LinePlot>(
        find.byKey(const Key('mission.profilePlot.A')),
      );
      expect(current.series.single.label, contains('[A]'));
      expect(current.yFormat!(20), '20 A');
      final ambient = tester.widget<LinePlot>(
        find.byKey(const Key('mission.profilePlot.°C')),
      );
      expect(ambient.series.single.label, contains('[°C]'));
      expect(ambient.yFormat!(25), '25,0 °C');

      // A desktop window: the results start below the visible area.
      tester.view.physicalSize = const Size(1440, 900);
      await tester.pumpAndSettle();
      final scrollable = find
          .descendant(
            of: find.byKey(const Key('mission.page')),
            matching: find.byType(Scrollable),
          )
          .first;
      final scroll = tester.state<ScrollableState>(scrollable);
      await tester.scrollUntilVisible(
        find.byKey(const Key('mission.run')),
        200,
        scrollable: scrollable,
      );
      await tester.pumpAndSettle();
      final before = scroll.position.pixels;
      await tester.tap(find.byKey(const Key('mission.run')));
      await tester.pump();
      await waitFor(tester, () => !c.read(missionRunProvider).running);
      await tester.pumpAndSettle();
      expect(scroll.position.pixels, greaterThan(before));
      final id = c.read(missionRunProvider).result!.devices.first.id;
      final top = tester.getTopLeft(find.byKey(Key('mission.tjMax.$id'))).dy;
      expect(top, inInclusiveRange(0, 900));
    });

    testWidgets('new profile, row edits and CSV import/export', (tester) async {
      final c = await pump(tester, const MissionPage());
      expect(c.read(projectProvider).project.loadProfile, isNull);
      await tester.tap(find.byKey(const Key('mission.create')));
      await tester.pumpAndSettle();
      var p = c.read(projectProvider).project.loadProfile!;
      expect(p.time, [0, 60, 120]);
      // Default buck: I_out 20 A (Rust default project), so 10 A / 20 A / 10 A.
      expect(p.values.map((r) => r.first), [10, 20, 10]);
      expect(c.read(projectProvider).validationError, isNull);

      await tester.tap(find.byKey(const Key('mission.addRow')));
      await tester.pumpAndSettle();
      p = c.read(projectProvider).project.loadProfile!;
      expect(p.time, [0, 60, 120, 180]);

      await tester.enterText(
        find.descendant(
          of: find.byKey(const Key('mission.v.1.0')),
          matching: find.byType(TextField),
        ),
        '25',
      );
      await tester.pump();
      expect(c.read(projectProvider).project.loadProfile!.values[1][0], 25);

      // Export writes Rust's CSV text.
      fs.nextSave = '/out.csv';
      await tester.tap(find.byKey(const Key('mission.export')));
      await tester.pumpAndSettle();
      expect(
        fs.files['/out.csv'],
        loadProfileToCsv(profile: c.read(projectProvider).project.loadProfile!),
      );
      expect(find.text('Lastprofil gespeichert: /out.csv'), findsOneWidget);

      // A file that cannot be written is reported.
      fs.writeError = 'disk full';
      await tester.tap(find.byKey(const Key('mission.export')));
      await tester.pumpAndSettle();
      expect(find.textContaining('CSV-Export fehlgeschlagen'), findsOneWidget);
      fs.writeError = null;

      // Import replaces the series and keeps the options.
      fs.files['/in.csv'] = 'time [s];load_current [A];ambient_temperature [°C]\n0;5;25\n10;15;30\n';
      fs.nextOpen = '/in.csv';
      await tester.tap(find.byKey(const Key('mission.import')));
      await tester.pumpAndSettle();
      p = c.read(projectProvider).project.loadProfile!;
      expect(p.time, [0, 10]);
      expect(p.channels.length, 2);

      // A broken CSV is reported with Rust's line information and changes nothing.
      fs.files['/bad.csv'] = 'time [s];load_current [mA]\n0;1\n';
      fs.nextOpen = '/bad.csv';
      await tester.tap(find.byKey(const Key('mission.import')));
      await tester.pumpAndSettle();
      expect(find.textContaining('CSV-Import fehlgeschlagen'), findsOneWidget);
      expect(c.read(projectProvider).project.loadProfile!.time, [0, 10]);

      // The profile is saved with the project (format 8 round trip through Rust).
      final json = c.read(projectProvider.notifier).toJson();
      expect(json, contains('"load_profile"'));
      final back = projectFileFromJson(json: json).project.loadProfile!;
      final cur = c.read(projectProvider).project.loadProfile!;
      expect(back.channels, cur.channels);
      expect(back.time, cur.time);
      expect(back.values, cur.values);
      expect(back.interpolation, cur.interpolation);
    });
  });

  test('the change dialog rounds numbers, but never hides a difference', () {
    ProjectChangeDto change(double? a, double? b) =>
        ProjectChangeDto(path: 'x', oldNumber: a, newNumber: b);
    expect(changeTexts(change(2, 0.00043604407874396823)), [
      '2',
      formatSiInput(0.0004360441, prefix: false),
    ]);
    expect(changeTexts(change(1234567, null)), [
      formatSiInput(1234567, prefix: false),
      '—',
    ]);
    final close = changeTexts(change(0.1, 0.1000000001));
    expect(close.first, isNot(close.last));
  });

  group('Magnetik', () {
    testWidgets(
      'evaluate shows Rust results; candidate applied after confirm',
      (tester) async {
        final c = await pump(
          tester,
          MagneticsPage(onOpenField: () {}),
          project: example('buck-inductor-design'),
        );
        expect(find.byKey(const Key('magnetics.coreInfo')), findsOneWidget);
        await tester.tap(find.byKey(const Key('magnetics.evaluate')));
        await tester.pump();
        await waitFor(
          tester,
          () =>
              find.byKey(const Key('magnetics.result')).evaluate().isNotEmpty ||
              find.byKey(const Key('magnetics.error')).evaluate().isNotEmpty,
        );
        final r = (await tester.runAsync(
          () => magneticsEvaluate(file: c.read(projectProvider).file),
        ))!;
        expect(
          tester.widget<Text>(find.byKey(const Key('magnetics.result.l'))).data,
          formatSi(r.l, 'H'),
        );
        expect(
          tester
              .widget<Text>(find.byKey(const Key('magnetics.result.pTotal')))
              .data,
          formatSi(r.pTotal, 'W'),
        );

        // Proposal: candidates from Rust; apply shows the diff, cancel keeps the project.
        await tester.ensureVisible(find.byKey(const Key('magnetics.propose')));
        await tester.tap(find.byKey(const Key('magnetics.propose')));
        await tester.pump();
        await waitFor(
          tester,
          () => find
              .byKey(const Key('magnetics.proposalSummary'))
              .evaluate()
              .isNotEmpty,
        );
        await tester.pumpAndSettle();
        expect(find.byKey(const Key('magnetics.candidates')), findsOneWidget);
        final before = c.read(projectProvider).project;
        await tester.ensureVisible(find.byKey(const Key('magnetics.apply.0')));
        await tester.tap(find.byKey(const Key('magnetics.apply.0')));
        await tester.pumpAndSettle();
        expect(find.byKey(const Key('proposal.dialog')), findsOneWidget);
        await tester.tap(find.byKey(const Key('proposal.cancel')));
        await tester.pumpAndSettle();
        expect(c.read(projectProvider).project, before);

        await tester.tap(find.byKey(const Key('magnetics.apply.0')));
        await tester.pumpAndSettle();
        await tester.tap(find.byKey(const Key('proposal.apply')));
        await tester.pumpAndSettle();
        final after = c.read(projectProvider).project.study.inductor!;
        expect(after.turns, isNot(equals(0)));
        expect(c.read(projectProvider).dirty, isTrue);
      },
    );

    testWidgets('the design goes into the loss balance after confirm', (
      tester,
    ) async {
      final c = await pump(
        tester,
        MagneticsPage(onOpenField: () {}),
        project: example('buck-inductor-design'),
      );
      // Another core than the one of the loss balance: only the design knows it.
      final ctl = c.read(projectProvider.notifier);
      final old = c.read(projectProvider).project.study.inductor!;
      ctl.setInductor(old.copyWith(vE: 1e-6, aE: 1e-5));
      final before = c.read(projectProvider).project;
      expect(find.byKey(const Key('magnetics.applyToLosses')), findsNothing);
      await tester.tap(find.byKey(const Key('magnetics.evaluate')));
      await tester.pump();
      final button = find.byKey(const Key('magnetics.applyToLosses'));
      await waitFor(tester, () => button.evaluate().isNotEmpty);

      Future<void> open() async {
        await tester.ensureVisible(button);
        await tester.tap(button);
        await tester.pump();
        await waitFor(
          tester,
          () => find.byType(AlertDialog).evaluate().isNotEmpty,
        );
        await tester.pumpAndSettle();
      }

      await open();
      expect(find.byKey(const Key('proposal.dialog')), findsOneWidget);
      await tester.tap(find.byKey(const Key('proposal.cancel')));
      await tester.pumpAndSettle();
      expect(c.read(projectProvider).project, before);

      await open();
      await tester.tap(find.byKey(const Key('proposal.apply')));
      await tester.pumpAndSettle();
      final after = c.read(projectProvider).project.study.inductor!;
      // V_e and A_e of example-ee-core.
      expect(after.vE, closeTo(6142e-9, 1e-12));
      expect(after.aE, closeTo(83e-6, 1e-12));
      expect(after.design, before.study.inductor!.design);

      // A second transfer has nothing to change.
      await open();
      expect(find.byKey(const Key('proposal.dialog')), findsNothing);
      await tester.tap(find.byType(TextButton).last);
      await tester.pumpAndSettle();

      // The example's design has the inductance of its ripple; a small gap does not.
      final note = find.byKey(const Key('magnetics.applyToLosses.ripple'));
      expect(note, findsNothing);
      await tester.ensureVisible(find.byKey(const Key('magnetics.gap')));
      await tester.enterText(find.byKey(const Key('magnetics.gap')), '0.5');
      await tester.testTextInput.receiveAction(TextInputAction.done);
      await tester.pumpAndSettle();
      await tester.ensureVisible(find.byKey(const Key('magnetics.evaluate')));
      await tester.tap(find.byKey(const Key('magnetics.evaluate')));
      await tester.pump();
      await waitFor(tester, () => note.evaluate().isNotEmpty);

      // A change while the dialog is open is not overwritten.
      await open();
      final changed = c.read(projectProvider).project.study.inductor!;
      ctl.setInductor(changed.copyWith(turns: 12));
      await tester.pump();
      await tester.tap(find.byKey(const Key('proposal.apply')));
      await tester.pumpAndSettle();
      expect(find.byType(SnackBar), findsOneWidget);
      final kept = c.read(projectProvider).project.study.inductor!;
      expect((kept.turns, kept.l), (12, changed.l));
    });

    testWidgets('a boost gets its inductor design without a buck project', (
      tester,
    ) async {
      final c = await pump(
        tester,
        MagneticsPage(onOpenField: () {}),
        project: example('boost-converter'),
      );
      expect(find.byKey(const Key('magnetics.noBuck')), findsNothing);
      // 1 A instead of 5 A and an air gap: the small example core carries it.
      final p = c.read(projectProvider).project;
      final t = p.study.template!.withValue('i_out', 1);
      c
          .read(projectProvider.notifier)
          .update(p.copyWith(study: p.study.copyWith(template: t)));
      await tester.pumpAndSettle();
      await tester.tap(find.byKey(const Key('magnetics.create')));
      await tester.pumpAndSettle();
      // l_g ≈ μ0·N²·A_e/L = 4π·10⁻⁷·10²·69 mm²/11.25 µH = 0.77 mm.
      for (final (key, text) in [('turns', '10'), ('gap', '0.77')]) {
        final field = find.byKey(Key('magnetics.$key'));
        await tester.ensureVisible(field);
        await tester.enterText(field, text);
        await tester.pump();
      }
      await tester.ensureVisible(find.byKey(const Key('magnetics.evaluate')));
      await tester.tap(find.byKey(const Key('magnetics.evaluate')));
      await tester.pump();
      await waitFor(
        tester,
        () => find.byKey(const Key('magnetics.result')).evaluate().isNotEmpty,
      );
      final s = c.read(projectProvider);
      expect(s.project.study.topology, Topology.boost);
      expect(s.project.study.inductor!.design, isNotNull);
      // The stored schematic of the template is still there.
      expect(s.project.study.schematic, isNotNull);
      // I_L = 1 A·48 V/12 V = 4 A, ΔI = 4 A: a peak of 6 A.
      final r = (await tester.runAsync(() => magneticsEvaluate(file: s.file)))!;
      expect(r.iPeak, closeTo(6, 1e-9));
      expect(r.l, closeTo(11.25e-6, 0.05 * 11.25e-6));
    });

    testWidgets('a topology without a filter inductor offers none', (
      tester,
    ) async {
      await pump(
        tester,
        MagneticsPage(onOpenField: () {}),
        project: example('flyback-converter'),
      );
      expect(find.byKey(const Key('magnetics.noBuck')), findsOneWidget);
    });

    testWidgets('create a design and switch the conductor kind', (
      tester,
    ) async {
      final c = await pump(tester, MagneticsPage(onOpenField: () {}));
      expect(find.byKey(const Key('magnetics.create')), findsOneWidget);
      await tester.tap(find.byKey(const Key('magnetics.create')));
      await tester.pumpAndSettle();
      var d = c.read(projectProvider).project.study.inductor!.design!;
      expect(d.core, listMagneticCores().first.id);
      await tester.tap(find.text('Litze'));
      await tester.pumpAndSettle();
      d = c.read(projectProvider).project.study.inductor!.design!;
      expect(d.conductor.kind, ConductorKind.litz);
      expect(find.byKey(const Key('magnetics.strands')), findsOneWidget);
      // Saved and read back through Rust unchanged (format 8 design section).
      final json = c.read(projectProvider.notifier).toJson();
      expect(projectFileFromJson(json: json).project.study.inductor!.design, d);
    });
  });

  group('Optimierer', () {
    testWidgets('optimize, apply best point only after confirmation', (
      tester,
    ) async {
      final c = await pump(
        tester,
        const OptimizerPage(),
        project: example('buck-optimizer'),
      );
      expect(find.byKey(const Key('optimizer.param.0')), findsOneWidget);
      await tester.tap(find.byKey(const Key('optimizer.run')));
      await tester.pump();
      await waitFor(tester, () => !c.read(optimizationRunProvider).running);
      await tester.pumpAndSettle();
      final r = c.read(optimizationRunProvider).result!;
      final expected = (await tester.runAsync(
        () => optimizerRunControlled(
          file: c.read(projectProvider).file,
          settings: c.read(projectProvider).project.optimizer!,
          control: FieldControl(),
        ),
      ))!;
      expect(r.x, expected.x);
      expect(find.byKey(const Key('optimizer.result')), findsOneWidget);

      final fSw = c.read(projectProvider).project.study.buck!.fSw;
      await tester.tap(find.byKey(const Key('optimizer.apply')));
      await tester.pumpAndSettle();
      expect(
        find.byKey(const Key('proposal.change.study.operating_point.f_sw')),
        findsOneWidget,
      );
      await tester.tap(find.byKey(const Key('proposal.cancel')));
      await tester.pumpAndSettle();
      expect(c.read(projectProvider).project.study.buck!.fSw, fSw);

      await tester.tap(find.byKey(const Key('optimizer.apply')));
      await tester.pumpAndSettle();
      await tester.tap(find.byKey(const Key('proposal.apply')));
      await tester.pumpAndSettle();
      expect(c.read(projectProvider).project.study.buck!.fSw, expected.x[0]);
    });

    testWidgets('two-parameter grid shows a heatmap', (tester) async {
      final c = await pump(
        tester,
        const OptimizerPage(),
        project: example('buck-optimizer'),
      );
      await tester.tap(find.byKey(const Key('optimizer.addParam')));
      await tester.pumpAndSettle();
      final s = c.read(projectProvider).project.optimizer!;
      expect(s.parameters, hasLength(2));
      // Second parameter: the load current from 10 A to 20 A.
      await tester.enterText(
        find.descendant(
          of: find.byKey(const Key('optimizer.lower.1')),
          matching: find.byType(TextField),
        ),
        '10',
      );
      await tester.enterText(
        find.descendant(
          of: find.byKey(const Key('optimizer.upper.1')),
          matching: find.byType(TextField),
        ),
        '20',
      );
      // The sweep starts with the optimizer's parameters as its axes; 4 values each.
      await tester.ensureVisible(find.byKey(const Key('sweep.add')));
      await tester.tap(find.byKey(const Key('sweep.add')));
      await tester.pumpAndSettle();
      for (final k in [0, 1]) {
        await tester.enterText(
          find.descendant(
            of: find.byKey(Key('sweep.points.$k')),
            matching: find.byType(TextField),
          ),
          '4',
        );
        await tester.pump();
      }
      expect(c.read(projectProvider).project.sweep!.axes, hasLength(2));
      await tester.ensureVisible(find.byKey(const Key('sweep.run')));
      await tester.tap(find.byKey(const Key('sweep.run')));
      await tester.pump();
      await waitFor(tester, () => !c.read(projectSweepRunProvider).running);
      await tester.pumpAndSettle();
      expect(find.byKey(const Key('sweep.error')), findsNothing);
      final r = c.read(projectSweepRunProvider).result!;
      expect(r.out.points, hasLength(16));
      // The optimizer page adds its objective and constraints to the outputs.
      expect(r.out.outputs.map((o) => o.key), contains('objective'));
      expect(find.byKey(const Key('sweep.heatmap')), findsOneWidget);
      expect(find.byKey(const Key('sweep.family')), findsOneWidget);
    });

    testWidgets('a running grid can be cancelled', (tester) async {
      final c = await pump(
        tester,
        const OptimizerPage(),
        project: example('buck-optimizer'),
      );
      await tester.ensureVisible(find.byKey(const Key('sweep.add')));
      await tester.tap(find.byKey(const Key('sweep.add')));
      await tester.pumpAndSettle();
      await tester.enterText(
        find.descendant(
          of: find.byKey(const Key('sweep.points.0')),
          matching: find.byType(TextField),
        ),
        '101',
      );
      await tester.pump();
      await tester.ensureVisible(find.byKey(const Key('sweep.run')));
      await tester.tap(find.byKey(const Key('sweep.run')));
      await tester.pump();
      expect(find.byKey(const Key('run.cancel')), findsOneWidget);
      await tester.tap(find.byKey(const Key('run.cancel')));
      await waitFor(tester, () => !c.read(projectSweepRunProvider).running);
      await tester.pumpAndSettle();
      // Either cancelled or (on a very fast machine) already finished.
      final st = c.read(projectSweepRunProvider);
      expect(st.error == 'Abgebrochen.' || st.result != null, isTrue);
    });
  });

  testWidgets('the menu opens the study pages; R_ac button opens Feld 2D', (
    tester,
  ) async {
    tester.view.physicalSize = const Size(1920, 1080);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);
    await tester.pumpWidget(ProviderScope(child: const JouleonApp()));
    await tester.pumpAndSettle();
    for (final (view, page) in [
      (AppView.magnetics, 'magnetics.page'),
      (AppView.mission, 'mission.page'),
      (AppView.optimizer, 'optimizer.page'),
    ]) {
      await openView(tester, view);
      expect(find.byKey(Key(page)), findsOneWidget);
    }
    // The default project is a buck without design: create one, then jump to Feld 2D.
    await openView(tester, AppView.magnetics);
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const Key('magnetics.create')));
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const Key('magnetics.openField')));
    await tester.pumpAndSettle();
    expect(find.byType(MagneticsPage), findsNothing);
    await openView(tester, AppView.settings);
    await tester.pumpAndSettle();
    expect(find.byType(SettingsPage), findsOneWidget);
  });
}
