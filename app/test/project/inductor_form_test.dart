// Inductor section of the project editor with the real Rust library (needs
// `cargo build -p jouleon-ffi`): on/off, SI inputs, core material, and that a format-5 file
// keeps its inductor through open → edit → save.
import 'dart:io';
import 'dart:math' as math;

import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_rust_bridge/flutter_rust_bridge_for_generated.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:jouleon/src/features/project/project_controller.dart';
import 'package:jouleon/src/features/project/project_edit.dart';
import 'package:jouleon/src/features/project/project_form.dart';
import 'package:jouleon/src/features/results/results_view.dart';
import 'package:jouleon/src/rust/api.dart';
import 'package:jouleon/src/rust/frb_generated.dart';
import 'package:jouleon/src/units.dart';
import 'package:material_ui/material_ui.dart';

import '../support/rust_library.dart';
import '../support/l10n.dart';

late ProviderContainer container;

Future<void> pumpForm(WidgetTester tester) async {
  tester.view.physicalSize = const Size(900, 4000);
  tester.view.devicePixelRatio = 1;
  addTearDown(tester.view.reset);
  container = ProviderContainer();
  addTearDown(container.dispose);
  await tester.pumpWidget(
    UncontrolledProviderScope(
      container: container,
      child: l10nApp(
        home: Scaffold(body: SingleChildScrollView(child: ProjectForm())),
      ),
    ),
  );
}

InductorDto? inductor() =>
    container.read(projectProvider).project.study.inductor;

void main() {
  setUpAll(() async {
    await RustLib.init(
      externalLibrary: ExternalLibrary.open(rustLibraryPath()),
    );
  });

  testWidgets('the project form is English in English', (tester) async {
    tester.view.physicalSize = const Size(900, 4000);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);
    container = ProviderContainer();
    addTearDown(container.dispose);
    await tester.pumpWidget(
      UncontrolledProviderScope(
        container: container,
        child: l10nApp(
          locale: const Locale('en'),
          home: Scaffold(body: SingleChildScrollView(child: ProjectForm())),
        ),
      ),
    );
    expect(find.text('Project name'), findsOneWidget);
    expect(find.text('Topology: Buck (synchronous)'), findsOneWidget);
    expect(find.text('Operating point'), findsOneWidget);
    expect(find.text('Storage inductor'), findsOneWidget);
    await tester.tap(find.byKey(const Key('inductor.enabled')));
    await tester.pump();
    expect(find.text('Inductor in the loss balance'), findsOneWidget);
    expect(find.text('Core material from library'), findsOneWidget);
  });

  testWidgets('switching the inductor on adds the default, inputs are SI', (
    tester,
  ) async {
    await pumpForm(tester);
    expect(inductor(), isNull);
    expect(find.byKey(const Key('project.inductor.vE')), findsNothing);
    await tester.tap(find.byKey(const Key('inductor.enabled')));
    await tester.pump();
    final def = inductorNew();
    expect(inductor()!.vE, def.vE);
    expect(inductor()!.core.material, def.core.material);
    expect(inductor()!.winding.acFactor.kind, AcFactorKind.none);
    expect(
      tester.widget<Text>(find.byKey(const Key('inductor.acFactor'))).data,
      'F_R(f): keiner (F_R = 1)',
    );
    // A_e and V_e are typed in mm² and mm³ without a prefix (#348); stored in m² and m³.
    String fieldText(String key) => tester
        .widget<TextField>(find.byKey(Key('project.inductor.$key')))
        .controller!
        .text;
    String suffix(String key) => tester
        .widget<TextField>(find.byKey(Key('project.inductor.$key')))
        .decoration!
        .suffixText!;
    expect((suffix('aE'), suffix('vE')), ('mm²', 'mm³'));
    expect(fieldText('aE'), formatInput(def.aE, 'm²'));
    expect(fieldText('aE'), isNot(contains('µ')));
    await tester.enterText(
      find.byKey(const Key('project.inductor.aE')),
      '68,98',
    );
    await tester.pump();
    expect(inductor()!.aE, 68.98e-6);
    await tester.enterText(
      find.byKey(const Key('project.inductor.vE')),
      '4000',
    );
    await tester.enterText(
      find.byKey(const Key('project.inductor.turns')),
      '12',
    );
    await tester.enterText(
      find.byKey(const Key('project.inductor.rDc20')),
      '5m',
    );
    await tester.pump();
    expect(inductor()!.vE, 4e-6);
    expect(inductor()!.turns, 12);
    expect(inductor()!.winding.rDc20, closeTo(5e-3, 1e-18));
    expect(container.read(projectProvider).validationError, isNull);

    // Own Steinmetz parameters start from the library material's values.
    await tester.tap(find.text('Eigene Steinmetz-Parameter'));
    await tester.pump();
    final mat = listMagneticMaterials().first;
    expect(inductor()!.core.kind, CoreMaterialKind.steinmetz);
    expect(inductor()!.core.k, mat.k);
    await tester.enterText(
      find.byKey(const Key('project.inductor.core.beta')),
      '2.7',
    );
    await tester.pump();
    expect(inductor()!.core.beta, 2.7);
    expect(inductor()!.core.alpha, mat.alpha);

    // A turns count that is not a whole number blocks the calculation.
    await tester.enterText(
      find.byKey(const Key('project.inductor.turns')),
      '2.5',
    );
    await tester.pump();
    expect(container.read(projectProvider).canCalculate, isFalse);

    // Off removes it again.
    await tester.tap(find.byKey(const Key('inductor.enabled')));
    await tester.pump();
    expect(inductor(), isNull);
    expect(container.read(projectProvider).canCalculate, isTrue);
  });

  testWidgets('a format-5 file keeps its inductor through open, edit, save', (
    tester,
  ) async {
    await pumpForm(tester);
    const path =
        '../jouleon-ffi/tests/shared/jouleon-io/data/v5_buck_inductor_table.jouleon';
    final json = File(path).readAsStringSync();
    container.read(projectProvider.notifier).open(json, path);
    await tester.pump();
    expect(
      tester.widget<Text>(find.byKey(const Key('inductor.acFactor'))).data,
      'F_R(f): Tabelle, 3 Punkte, 100 kHz … 10 MHz',
    );
    // Editing the operating point keeps the inductor.
    await tester.enterText(find.byKey(const Key('project.buck.iOut')), '15');
    await tester.pump();
    expect(inductor()!.winding.acFactor.factors, [1.2, 2.5, 6.0]);
    final saved = container.read(projectProvider.notifier).toJson();
    final reread = projectFileFromJson(json: saved);
    final original = projectFileFromJson(json: json);
    // Same inductor as the original file (only the current was edited).
    final a = reread.project.study.inductor!;
    final b = original.project.study.inductor!;
    expect(a.winding.acFactor.frequencies, b.winding.acFactor.frequencies);
    expect(a.winding.acFactor.factors, b.winding.acFactor.factors);
    expect((a.vE, a.aE, a.turns, a.l), (b.vE, b.aE, b.turns, b.l));
    expect((a.core.kind, a.core.material), (b.core.kind, b.core.material));
    expect(
      (a.thermal.rTh, a.thermal.reference),
      (b.thermal.rTh, b.thermal.reference),
    );
    expect(reread.project.study.buck!.iOut, 15);
  });

  testWidgets('the results show the inductor losses Rust returns', (
    tester,
  ) async {
    const path =
        '../jouleon-ffi/tests/shared/jouleon-io/data/v5_buck_inductor_table.jouleon';
    final file = projectFileFromJson(json: File(path).readAsStringSync());
    final expected = (await tester.runAsync(
      () => projectEvaluate(project: file.project),
    ))!.inductor!;
    tester.view.physicalSize = const Size(1400, 2400);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);
    await tester.pumpWidget(
      ProviderScope(
        child: l10nApp(
          home: Scaffold(body: ResultsView(project: file.project)),
        ),
      ),
    );
    // The Rust call completes on a real thread, outside the fake test clock.
    final key = find.byKey(const Key('results.inductor.total'));
    for (var i = 0; i < 100 && key.evaluate().isEmpty; i++) {
      await tester.runAsync(
        () => Future<void>.delayed(const Duration(milliseconds: 20)),
      );
      await tester.pump();
    }
    String t(String k) => tester.widget<Text>(find.byKey(Key(k))).data!;
    expect(find.text('Speicherdrossel'), findsOne);
    expect(t('results.inductor.core'), formatSi(expected.coreW, 'W'));
    expect(t('results.inductor.winding'), formatSi(expected.windingW, 'W'));
    expect(t('results.inductor.total'), formatSi(expected.totalW, 'W'));
    expect(t('results.inductor.tWinding'), formatCelsius(expected.tWinding));
  });

  testWidgets('a boost takes inductor and ESR, and both are in its balance', (
    tester,
  ) async {
    await pumpForm(tester);
    const path = 'assets/examples/boost-converter.jouleon';
    final ctl = container.read(projectProvider.notifier);
    ctl.open(File(path).readAsStringSync(), path);
    await tester.pump();
    final before = (await tester.runAsync(
      () => projectRun(file: container.read(projectProvider).file),
    ))!.balance;
    expect(before.inductor, isNull);
    expect(before.capacitor!.esrW, 0);

    await tester.ensureVisible(find.byKey(const Key('inductor.enabled')));
    await tester.tap(find.byKey(const Key('inductor.enabled')));
    await tester.pump();
    final esr = find.byKey(const Key('project.sim.esr'));
    await tester.ensureVisible(esr);
    await tester.enterText(esr, '5m');
    await tester.enterText(find.byKey(const Key('project.sim.cOut')), '180u');
    await tester.pump();
    final file = container.read(projectProvider).file;
    expect(file.project.study.inductor, isNotNull);
    expect(file.simulation.esr, 5e-3);
    // An edit of the operating point keeps the inductor.
    final t = file.project.study.template!;
    ctl.update(
      file.project.copyWith(
        study: file.project.study.copyWith(template: t.withValue('i_out', 4)),
      ),
    );
    expect(inductor(), isNotNull);

    final b = (await tester.runAsync(() => projectRun(file: file)))!.balance;
    // I_C² = D·I_out² + (1 − D)·((I_L − I_out)² + ΔI²/12), D = 0.75, I_L = 20 A.
    final i2 = 0.75 * 25 + 0.25 * (15 * 15 + 16 / 12);
    expect(b.capacitor!.iRms, closeTo(math.sqrt(i2), 1e-9));
    expect(b.capacitor!.esrW, closeTo(5e-3 * i2, 1e-9));
    expect(
      b.totalW,
      closeTo(before.totalW + b.inductor!.totalW + b.capacitor!.esrW, 1e-9),
    );
    expect(b.efficiency!, lessThan(before.efficiency!));
  });

  testWidgets('a v6 Steinmetz fit range is shown and kept when k is edited', (
    tester,
  ) async {
    await pumpForm(tester);
    const path =
        '../jouleon-ffi/tests/shared/jouleon-io/data/v6_buck_inductance_fit_range.jouleon';
    container
        .read(projectProvider.notifier)
        .open(File(path).readAsStringSync(), path);
    await tester.pump();
    expect(
      tester.widget<Text>(find.byKey(const Key('inductor.core.fitRange'))).data,
      'Fitbereich: f 20 kHz … 500 kHz, B̂ 50 mT … 300 mT',
    );
    final k = find.byKey(const Key('project.inductor.core.k'));
    await tester.ensureVisible(k);
    await tester.enterText(k, '2');
    await tester.pump();
    final core = inductor()!.core;
    expect(core.k, 2);
    expect(core.fitRange?.fMax, 500e3);
    expect(core.fitRange?.bPeakMin, 0.05);
    // The file's L is kept in the operating point as well.
    expect(
      container.read(projectProvider).project.study.buck!.l,
      closeTo(15e-6, 1e-15),
    );
  });
}
