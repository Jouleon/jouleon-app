// v2.10.0 "Magnetik und Lebensdauer" in the app against the real Rust library: the
// transformer designer, the μ(H) roll-off and c_T(T) of the inductor designer, c_th of the
// inductor, and the rainflow hysteresis and lifetime model of the load profile. Desktop and
// phone layouts. Expected numbers come from direct calls of the same Rust functions.
// Needs `cargo build -p jouleon-ffi` first (see test/support/rust_library.dart).
import 'dart:io';

import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_rust_bridge/flutter_rust_bridge_for_generated.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:jouleon/src/features/magnetics/magnetics_page.dart';
import 'package:jouleon/src/features/mission/mission_page.dart';
import 'package:jouleon/src/features/project/project_controller.dart';
import 'package:jouleon/src/features/project/project_form.dart';
import 'package:jouleon/src/messages.dart';
import 'package:jouleon/src/rust/api.dart';
import 'package:jouleon/src/rust/frb_generated.dart';
import 'package:jouleon/src/rust/magnetics.dart';
import 'package:jouleon/src/rust/mission.dart';
import 'package:jouleon/src/rust/transformer.dart';
import 'package:jouleon/src/units.dart';
import 'package:material_ui/material_ui.dart';

import '../mobile/mobile_layout_test.dart' show scrollThrough;
import '../support/l10n.dart';
import '../support/layout.dart';
import '../support/rust_library.dart';

String example(String name) =>
    File('../examples/projects/$name.jouleon').readAsStringSync();

void main() {
  setUpAll(() async {
    await RustLib.init(
      externalLibrary: ExternalLibrary.open(rustLibraryPath()),
    );
  });

  Future<ProviderContainer> pump(
    WidgetTester tester,
    Widget page, {
    String? project,
    Size size = const Size(1600, 2400),
  }) async {
    setWindowSize(tester, size);
    final container = ProviderContainer();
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

  Future<void> waitFor(WidgetTester tester, bool Function() done) async {
    for (var i = 0; i < 1500 && !done(); i++) {
      await tester.runAsync(
        () => Future<void>.delayed(const Duration(milliseconds: 20)),
      );
      await tester.pump();
    }
    expect(done(), isTrue, reason: 'async run did not finish');
  }

  /// Builds [key] in the page's lazy list (jumping it down) and scrolls it into view.
  Future<Finder> reveal(WidgetTester tester, String key) async {
    final f = find.byKey(Key(key));
    if (f.evaluate().isEmpty) {
      final list = tester.state<ScrollableState>(
        find
            .descendant(
              of: find.byType(ListView).first,
              matching: find.byType(Scrollable),
            )
            .first,
      );
      final pos = list.position;
      for (var i = 0; i < 60 && f.evaluate().isEmpty; i++) {
        pos.jumpTo((pos.pixels + 200).clamp(0, pos.maxScrollExtent));
        await tester.pump();
      }
    }
    await tester.ensureVisible(f);
    await tester.pumpAndSettle();
    return f;
  }

  /// Taps a button that starts a Rust call (a progress bar animates: no pumpAndSettle).
  Future<void> tapRun(WidgetTester tester, String key) async {
    await tester.tap(await reveal(tester, key));
    await tester.pump();
  }

  Future<void> tapKey(WidgetTester tester, String key) async {
    final f = await reveal(tester, key);
    await tester.pumpAndSettle();
    await tester.tap(f);
    await tester.pumpAndSettle();
  }

  Future<void> enter(WidgetTester tester, String key, String text) async {
    final f = find.descendant(
      of: find.byKey(Key(key)),
      matching: find.byType(TextField),
    );
    await reveal(tester, key);
    await tester.enterText(f, text);
    await tester.pump();
  }

  bool shown(String key) => find.byKey(Key(key)).evaluate().isNotEmpty;

  String text(WidgetTester tester, String key) =>
      tester.widget<Text>(find.byKey(Key(key))).data!;

  group('Transformator', () {
    testWidgets('example, edits, build order, evaluation from Rust', (
      tester,
    ) async {
      final c = await pump(tester, MagneticsPage(onOpenField: () {}));
      await tester.tap(find.text('Transformator'));
      await tester.pumpAndSettle();
      expect(find.byKey(const Key('transformer.view')), findsOneWidget);
      expect(find.byKey(const Key('transformer.exampleHint')), findsOneWidget);
      expect(c.read(projectProvider).project.transformer, isNull);
      final ex = transformerExample();
      expect(find.byKey(const Key('transformer.winding.1')), findsOneWidget);

      // Evaluate the example without storing it: the numbers are Rust's.
      await tapRun(tester, 'transformer.evaluate');
      await waitFor(
        tester,
        () => shown('transformer.result') || shown('transformer.error'),
      );
      await tester.pumpAndSettle();
      final file = c.read(projectProvider).file;
      final expected = (await tester.runAsync(
        () => transformerEvaluate(
          file: ProjectFileDto(
            project: ProjectDto(
              name: file.project.name,
              parts: file.project.parts,
              thermal: file.project.thermal,
              study: file.project.study,
              componentsJson: file.project.componentsJson,
              transformer: ex,
            ),
            simulation: file.simulation,
          ),
        ),
      ))!;
      expect(text(tester, 'transformer.result.lM'), formatSi(expected.lM, 'H'));
      expect(
        text(tester, 'transformer.result.lLeak'),
        formatSi(expected.lLeak, 'H'),
      );
      expect(
        text(tester, 'transformer.result.pTotal'),
        formatSi(expected.pTotal, 'W'),
      );
      expect(
        text(tester, 'transformer.result.p.1'),
        formatSi(expected.windings[1].p, 'W'),
      );
      expect(c.read(projectProvider).project.transformer, isNull);

      // The first edit stores the transformer in the project.
      await enter(tester, 'transformer.winding.1.ratio', '-2.5');
      var t = c.read(projectProvider).project.transformer!;
      expect(t.windings[1].currentRatio, -2.5);
      expect(t.windings[0], ex.windings[0]);
      expect(find.byKey(const Key('transformer.exampleHint')), findsNothing);

      // Foil conductor for winding 2.
      await tester.ensureVisible(
        find.byKey(const Key('transformer.winding.1')),
      );
      await tester.tap(
        find.descendant(
          of: find.byKey(const Key('transformer.winding.1.kind')),
          matching: find.text('Folie'),
        ),
      );
      await tester.pumpAndSettle();
      t = c.read(projectProvider).project.transformer!;
      expect(t.windings[1].conductor.kind, ConductorKind.foil);
      expect(
        find.byKey(const Key('transformer.winding.1.thickness')),
        findsOneWidget,
      );

      // A new section copies the outermost one; the arrows reorder the build.
      await tapKey(tester, 'transformer.addSection');
      t = c.read(projectProvider).project.transformer!;
      expect(t.sections.map((s) => s.winding), [0, 1, 1]);
      await tapKey(tester, 'transformer.section.0.down');
      t = c.read(projectProvider).project.transformer!;
      expect(t.sections.map((s) => s.winding), [1, 0, 1]);
      await tapKey(tester, 'transformer.section.2.up');
      t = c.read(projectProvider).project.transformer!;
      expect(t.sections.map((s) => s.winding), [1, 1, 0]);

      // A third winding brings its own section; removing it drops the section again.
      await tapKey(tester, 'transformer.addWinding');
      t = c.read(projectProvider).project.transformer!;
      expect(t.windings.length, 3);
      expect(t.sections.last.winding, 2);
      await tapKey(tester, 'transformer.winding.2.remove');
      t = c.read(projectProvider).project.transformer!;
      expect(t.windings.length, 2);
      expect(t.sections.every((s) => s.winding < 2), isTrue);

      // Sine excitation: no duty.
      await tester.ensureVisible(
        find.byKey(const Key('transformer.excitation.kind')),
      );
      await tester.tap(find.text('Sinus'));
      await tester.pumpAndSettle();
      t = c.read(projectProvider).project.transformer!;
      expect(t.excitation.kind, TransformerExcitationKind.sine);
      expect(t.excitation.duty, isNull);
      expect(
        find.byKey(const Key('transformer.excitation.duty')),
        findsNothing,
      );
      await enter(tester, 'transformer.excitation.f', '50k');
      expect(c.read(projectProvider).project.transformer!.excitation.f, 50e3);

      // Saved and read back through Rust unchanged (format 12).
      final json = c.read(projectProvider.notifier).toJson();
      expect(json, contains('"transformer"'));
      // (Lists compare by identity in the generated ==: compare the parts and the text.)
      final back = projectFileFromJson(json: json);
      final cur = c.read(projectProvider).project.transformer!;
      final tb = back.project.transformer!;
      expect(tb.excitation, cur.excitation);
      expect(tb.sections, cur.sections);
      expect(tb.windings.map((w) => w.turns), cur.windings.map((w) => w.turns));
      expect(tb.windings[1].conductor, cur.windings[1].conductor);
      expect(tb.windings[1].currentRatio, -2.5);
      expect(projectFileToJson(file: back), json);

      await tapKey(tester, 'transformer.remove');
      expect(c.read(projectProvider).project.transformer, isNull);
    });

    testWidgets('fits a phone', (tester) async {
      await pump(
        tester,
        MagneticsPage(onOpenField: () {}),
        size: const Size(360, 640),
      );
      await tester.tap(find.text('Transformator'));
      await tester.pumpAndSettle();
      expectNoFrameworkError(tester);
      await scrollThrough(tester);
      await tapRun(tester, 'transformer.evaluate');
      await waitFor(
        tester,
        () => shown('transformer.result') || shown('transformer.error'),
      );
      await tester.pumpAndSettle();
      expect(find.byKey(const Key('transformer.result')), findsOneWidget);
      await scrollThrough(tester);
      expectNoFrameworkError(tester);
    });
  });

  group('Drossel v2.10', () {
    testWidgets('μ(H) roll-off and c_T: inputs, results, round trip', (
      tester,
    ) async {
      final c = await pump(
        tester,
        MagneticsPage(onOpenField: () {}),
        project: example('buck-inductor-design'),
      );
      InductorDesignDto design() =>
          c.read(projectProvider).project.study.buck!.inductor!.design!;
      expect(design().muBias, isNull);
      await tapKey(tester, 'magnetics.muBias');
      expect(design().muBias!.kind, PermeabilityBiasKind.rolloff);
      await enter(tester, 'magnetics.muBias.hHalf', '1.5k');
      await enter(tester, 'magnetics.muBias.exponent', '2.2');
      expect(design().muBias!.hHalf, 1500);
      expect(design().muBias!.exponent, 2.2);

      await tapKey(tester, 'magnetics.steinmetzT');
      await enter(tester, 'magnetics.steinmetzT.ct0', '1.4');
      await enter(tester, 'magnetics.steinmetzT.ct1', '0.01');
      await enter(tester, 'magnetics.steinmetzT.ct2', '0.00005');
      expect(
        design().steinmetzT,
        const SteinmetzTemperatureDto(ct0: 1.4, ct1: 0.01, ct2: 0.00005),
      );

      await tapRun(tester, 'magnetics.evaluate');
      await waitFor(
        tester,
        () => shown('magnetics.result') || shown('magnetics.error'),
      );
      await tester.pumpAndSettle();
      final r = (await tester.runAsync(
        () => magneticsEvaluate(file: c.read(projectProvider).file),
      ))!;
      expect(text(tester, 'magnetics.result.lDc'), formatSi(r.lDc, 'H'));
      expect(
        text(tester, 'magnetics.result.lSecant'),
        formatSi(r.lSecant, 'H'),
      );
      expect(text(tester, 'magnetics.result.cT'), formatFixedDecimals(r.cT, 3));
      expect(r.muRatioPeak, lessThan(1));
      expect(
        text(tester, 'magnetics.result.muRatio'),
        '${formatFixedDecimals(100 * r.muRatioPeak, 1)} %',
      );

      // Saved and read back through Rust (Float64List fields compare by identity, so
      // compare the values).
      final json = c.read(projectProvider.notifier).toJson();
      final back = projectFileFromJson(json: json)
          .project
          .study
          .buck!
          .inductor!
          .design!;
      expect(back.muBias!.kind, PermeabilityBiasKind.rolloff);
      expect(back.muBias!.hHalf, 1500);
      expect(back.muBias!.exponent, 2.2);
      expect(back.steinmetzT, design().steinmetzT);

      // Off removes the keys again.
      await tapKey(tester, 'magnetics.muBias');
      await tapKey(tester, 'magnetics.steinmetzT');
      expect(design().muBias, isNull);
      expect(design().steinmetzT, isNull);
    });

    testWidgets('the permeability-drop warning is translated', (tester) async {
      await pump(tester, const SizedBox());
      const w =
          'the permeability at the peak current has dropped to 35 % of its '
          'initial value; the inductance is far below L(0)';
      expect(
        localizedWarning(w),
        startsWith('Die Permeabilität ist beim Spitzenstrom auf 35 %'),
      );
    });

    testWidgets('c_th of the inductor is edited and kept', (tester) async {
      setWindowSize(tester, const Size(900, 4000));
      final c = ProviderContainer();
      addTearDown(c.dispose);
      c.read(projectProvider.notifier).openExample(example('buck-inductor'));
      await tester.pumpWidget(
        UncontrolledProviderScope(
          container: c,
          child: l10nApp(
            home: Scaffold(body: SingleChildScrollView(child: ProjectForm())),
          ),
        ),
      );
      await tester.pumpAndSettle();
      InductorDto ind() =>
          c.read(projectProvider).project.study.buck!.inductor!;
      expect(ind().thermal.cTh, isNull);
      final f = find.byKey(const Key('project.inductor.cTh'));
      await tester.ensureVisible(f);
      await tester.enterText(f, '30');
      await tester.pump();
      expect(ind().thermal.cTh, 30);
      // The reference switch keeps it.
      await tester.tap(find.text('Bezug: Kühlkörper'));
      await tester.pump();
      expect(ind().thermal.cTh, 30);
      final json = c.read(projectProvider.notifier).toJson();
      expect(json, contains('"c_th": 30.0'));
      await tester.enterText(f, '');
      await tester.pump();
      expect(ind().thermal.cTh, isNull);
    });
  });

  group('Lebensdauer', () {
    Future<ProviderContainer> missionWithInductor(
      WidgetTester tester, {
      Size size = const Size(1600, 2400),
    }) async {
      final c = await pump(
        tester,
        const MissionPage(),
        project: example('buck-inductor-design'),
        size: size,
      );
      await tapKey(tester, 'mission.create');
      return c;
    }

    testWidgets('hysteresis, LESIT and Bayerer, per-device lifetime', (
      tester,
    ) async {
      final c = await missionWithInductor(tester);
      LoadProfileDto profile() => c.read(projectProvider).project.loadProfile!;
      await enter(tester, 'mission.hysteresis', '0.5');
      expect(profile().rainflowHysteresis, 0.5);

      await tapKey(tester, 'mission.lifetime');
      await tester.tap(find.text('Bayerer (CIPS 2008)').last);
      await tester.pumpAndSettle();
      expect(profile().lifetime!.kind, LifetimeModelKind.bayerer);
      // The bond diameter is typed in mm and stored in m.
      await enter(tester, 'mission.lifetime.dBond', '0,25');
      expect(profile().lifetime!.dBond, closeTo(250e-6, 1e-18));
      await enter(tester, 'mission.lifetime.tOn', '3');
      expect(profile().lifetime!.tOn, 3);

      await tapKey(tester, 'mission.lifetime');
      await tester.tap(find.text('LESIT').last);
      await tester.pumpAndSettle();
      final m = profile().lifetime!;
      expect(m, lifetimeModelNew(kind: LifetimeModelKind.lesit));

      // Saved and read back unchanged.
      final json = c.read(projectProvider.notifier).toJson();
      final back = projectFileFromJson(json: json).project.loadProfile!;
      expect(back.lifetime, m);
      expect(back.rainflowHysteresis, 0.5);

      await tapRun(tester, 'mission.run');
      await waitFor(tester, () => !c.read(missionRunProvider).running);
      await tester.pumpAndSettle();
      expect(find.byKey(const Key('mission.error')), findsNothing);
      final out = c.read(missionRunProvider).result!;
      expect(out.devices.last.id, missionInductorId);
      expect(out.devices.last.lifetime, isNull);
      expect(find.byKey(const Key('mission.device.inductor')), findsOneWidget);
      // Readable device names instead of the placement ids (#346), in the titles, the plot
      // legends and the rainflow summaries.
      expect(text(tester, 'mission.deviceTitle.inductor'), 'Drossel');
      expect(
        text(tester, 'mission.deviceTitle.${out.devices.first.id}'),
        'Oberer Schalter (MOSFET)',
      );
      expect(find.textContaining('high_side'), findsNothing);
      expect(find.textContaining('low_side'), findsNothing);
      expect(find.textContaining('(inductor)'), findsNothing);
      expect(find.text('Oberer Schalter (MOSFET)'), findsWidgets);
      expect(
        find.byKey(const Key('mission.lifetime.none.inductor')),
        findsOneWidget,
      );
      final semi = out.devices.first;
      final l = semi.lifetime!;
      expect(
        text(tester, 'mission.damage.${semi.id}'),
        'Schädigung je Durchlauf D = ${formatSiAny(l.damage, '')}',
      );
      expect(
        text(tester, 'mission.life.${semi.id}'),
        l.life == null
            ? 'keine schädigenden Zyklen'
            : 'Lebensdauer ≈ ${formatLifetime(l.life!)} '
                  '(${formatSiAny(l.repetitions!, '')} Durchläufe)',
      );

      // "None" removes the model.
      await tapKey(tester, 'mission.lifetime');
      await tester.tap(find.text('keines').last);
      await tester.pumpAndSettle();
      expect(profile().lifetime, isNull);
    });

    testWidgets('fits a phone', (tester) async {
      final c = await missionWithInductor(tester, size: const Size(360, 640));
      await tapKey(tester, 'mission.lifetime');
      await tester.tap(find.text('Bayerer (CIPS 2008)').last);
      await tester.pumpAndSettle();
      expectNoFrameworkError(tester);
      await scrollThrough(tester);
      await tapRun(tester, 'mission.run');
      await waitFor(tester, () => !c.read(missionRunProvider).running);
      await tester.pumpAndSettle();
      expect(find.byKey(const Key('mission.error')), findsNothing);
      await scrollThrough(tester);
      expectNoFrameworkError(tester);
    });
  });

  test('formatLifetime picks a readable unit', () {
    expect(formatLifetime(30), '30 s');
    expect(formatLifetime(600), '10 min');
    expect(formatLifetime(7200), '2 h');
    expect(formatLifetime(3 * 86400), '3 days');
    expect(formatLifetime(12.5 * 365.25 * 86400), '12.5 years');
    expect(formatLifetime(double.infinity), '∞');
  });
}
