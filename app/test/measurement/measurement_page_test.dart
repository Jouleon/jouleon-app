// Measurement-chain page: the form maps to the bridge input, the results (key figures, tone
// table, plots) and errors are shown, and the page fits desktop and phone windows. The first
// tests use a fake bridge call; the last ones run the real Rust library (see
// test/support/rust_library.dart).

import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_rust_bridge/flutter_rust_bridge_for_generated.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:jouleon/src/features/measurement/measurement_page.dart';
import 'package:jouleon/src/rust/api.dart';
import 'package:jouleon/src/rust/frb_generated.dart';
import 'package:jouleon/src/rust/measurement.dart';
import 'package:jouleon/src/widgets/line_plot.dart';
import 'package:material_ui/material_ui.dart';

import '../support/l10n.dart';
import '../support/layout.dart';
import '../support/rust_library.dart';

class FakeMeasurementApi implements MeasurementApi {
  FakeMeasurementApi({this.error});

  final Object? error;
  final calls = <MeasurementChainInputDto>[];

  @override
  Future<MeasurementChainResultDto> run(MeasurementChainInputDto input) async {
    calls.add(input);
    if (error != null) throw error!;
    MeasurementResponsePointDto p(double f) =>
        MeasurementResponsePointDto(f: f, gain: 0.05, phase: -0.5, alias: f);
    return MeasurementChainResultDto(
      lsbV: 5.035e-5,
      lsbInput: 1.007e-3,
      quantizationNoiseRmsV: 1.45e-5,
      noiseRmsV: 0,
      groupDelay: 5.86e-5,
      sensorNoiseBandwidth: 157e3,
      sensorNoiseDensity: 0,
      overrange: 3,
      sensorInputClipped: 0,
      sensorOutputClipped: 0,
      inputSamples: 1000,
      inputStep: 4e-7,
      samplesTotal: 4,
      times: Float64List.fromList([1e-4, 2e-4, 3e-4, 4e-4]),
      codes: Float64List.fromList([1, 2, 3, 4]),
      valuesV: Float64List.fromList([1, 2, 3, 4]),
      estimate: Float64List.fromList([10, 11, 12, 11]),
      input: DecimatedSeries(
        x: Float64List.fromList([0, 2e-4, 4e-4]),
        y: Float64List.fromList([10, 12, 10]),
        yMin: 10,
        yMax: 12,
      ),
      response: [p(0), p(1e3), p(2e3)],
      tones: [p(50), p(20.1e3)],
    );
  }
}

Widget page(MeasurementApi api) => ProviderScope(
  overrides: [measurementApiProvider.overrideWithValue(api)],
  child: l10nApp(home: const MeasurementPage()),
);

Future<void> enter(WidgetTester tester, String key, String text) async {
  final f = find.descendant(
    of: find.byKey(Key('measurement.$key')),
    matching: find.byType(TextField),
  );
  await tester.ensureVisible(f);
  await tester.enterText(f, text);
  await tester.pump();
}

Future<void> run(WidgetTester tester) async {
  await tester.ensureVisible(find.byKey(const Key('measurement.run')));
  await tester.tap(find.byKey(const Key('measurement.run')));
  await tester.pumpAndSettle();
}

void main() {
  group('with a fake bridge', () {
    testWidgets('the form maps to the bridge input in SI units', (
      tester,
    ) async {
      setWindowSize(tester, const Size(1400, 1000));
      final api = FakeMeasurementApi();
      await tester.pumpWidget(page(api));
      expect(find.byKey(const Key('measurement.empty')), findsOneWidget);
      await enter(tester, 'fData', '12,8k');
      await enter(tester, 'seed', '7');
      await run(tester);
      expect(api.calls, hasLength(1));
      final i = api.calls.single;
      expect(i.converter.fData, 12.8e3);
      expect(i.converter.sincOrder, 3);
      expect(i.converter.bits, 16);
      expect(i.sensor!.sensitivity, 0.05);
      expect(i.sensor!.railMax, 3.3);
      expect(i.signal.rippleFrequency, 20.1e3);
      expect(i.signal.step, isNull);
      expect(i.seed, 7);
      expect(i.responseFMax, isNull);
      expect(i.responsePoints, measurementResponsePoints);

      expect(find.byKey(const Key('measurement.figures')), findsOneWidget);
      expect(find.byKey(const Key('measurement.tones')), findsOneWidget);
      // Values come from the bridge unchanged, formatted with the German decimal comma.
      expect(find.text('20,1 kHz'), findsNWidgets(2));
      expect(find.text('50 mV/A'), findsNWidgets(2));
      // Overrange samples raise the clipping warning.
      expect(find.byKey(const Key('measurement.clipped')), findsOneWidget);
      expect(find.byType(LinePlot), findsNWidgets(3));
      expectNoFrameworkError(tester);
    });

    testWidgets('without a sensor no sensor is sent and the unit is V', (
      tester,
    ) async {
      setWindowSize(tester, const Size(1400, 1000));
      final api = FakeMeasurementApi();
      await tester.pumpWidget(page(api));
      await tester.tap(find.byKey(const Key('measurement.sensorOn')));
      await tester.pump();
      expect(find.byKey(const Key('measurement.sensitivity')), findsNothing);
      await run(tester);
      expect(api.calls.single.sensor, isNull);
      expect(find.text('50 mV/V'), findsNWidgets(2));
    });

    testWidgets('an invalid field disables the run', (tester) async {
      setWindowSize(tester, const Size(1400, 1000));
      final api = FakeMeasurementApi();
      await tester.pumpWidget(page(api));
      await enter(tester, 'bits', '12,5');
      expect(find.byKey(const Key('measurement.invalid')), findsOneWidget);
      await run(tester);
      expect(api.calls, isEmpty);
      await enter(tester, 'bits', '12');
      expect(find.byKey(const Key('measurement.invalid')), findsNothing);
      await enter(tester, 'duration', 'abc');
      expect(find.byKey(const Key('measurement.invalid')), findsOneWidget);
    });

    testWidgets('a Rust error is shown', (tester) async {
      setWindowSize(tester, const Size(1400, 1000));
      await tester.pumpWidget(
        page(FakeMeasurementApi(error: 'signal duration must be > 0 s')),
      );
      await run(tester);
      expect(find.byKey(const Key('measurement.error')), findsOneWidget);
    });

    for (final size in const [Size(412, 915), Size(800, 600)]) {
      testWidgets('fits a ${size.width.toInt()} px window', (tester) async {
        setWindowSize(tester, size);
        await tester.pumpWidget(page(FakeMeasurementApi()));
        expectNoFrameworkError(tester);
        await run(tester);
        expectNoFrameworkError(tester);
        await tester.scrollUntilVisible(
          find.byKey(const Key('measurement.phasePlot')),
          300,
          scrollable: find
              .descendant(
                of: find.byKey(const Key('measurement.inputs')),
                matching: find.byType(Scrollable),
              )
              .first,
        );
        expectNoFrameworkError(tester);
      });
    }

    testWidgets('English texts', (tester) async {
      setWindowSize(tester, const Size(1400, 1000));
      await tester.pumpWidget(
        ProviderScope(
          overrides: [
            measurementApiProvider.overrideWithValue(FakeMeasurementApi()),
          ],
          child: l10nApp(
            home: const MeasurementPage(),
            locale: const Locale('en'),
          ),
        ),
      );
      expect(find.text('Measurement chain'), findsOneWidget);
      expect(find.text('Calculate'), findsOneWidget);
    });
  });

  group('with the Rust library', () {
    setUpAll(() async {
      await RustLib.init(
        externalLibrary: ExternalLibrary.open(rustLibraryPath()),
      );
    });

    testWidgets('the example chain runs in Rust and shows its figures', (
      tester,
    ) async {
      setWindowSize(tester, const Size(1400, 1000));
      await tester.pumpWidget(page(const MeasurementApi()));
      await tester.ensureVisible(find.byKey(const Key('measurement.run')));
      await tester.tap(find.byKey(const Key('measurement.run')));
      // The call runs on the bridge's worker pool: give it real time.
      await tester.runAsync(
        () => Future<void>.delayed(const Duration(seconds: 2)),
      );
      await tester.pumpAndSettle();
      expect(find.byKey(const Key('measurement.error')), findsNothing);
      expect(find.byKey(const Key('measurement.figures')), findsOneWidget);
      // The 20.1 kHz ripple at 25.6 kHz appears at 25.6 − 20.1 = 5.5 kHz.
      expect(find.text('5,5 kHz'), findsOneWidget);
      // LSB = 3.3 V / 2^16 = 50.35 µV.
      expect(find.text('50,35 µV'), findsOneWidget);
      // Group delay of sinc³ at 25.6 kHz: 3/(2·25.6 kHz) = 58.59 µs.
      expect(find.text('58,59 µs'), findsOneWidget);
      expectNoFrameworkError(tester);
    });

    test('the bridge returns the sinc³ zero at f_data', () async {
      final r = await measurementChainRun(
        input: MeasurementChainInputDto(
          converter: const MeasurementConverterDto(
            fData: 1e3,
            sincOrder: 3,
            vMin: -1,
            vMax: 1,
            bits: 12,
            noiseRms: 0,
          ),
          signal: const MeasurementSignalDto(
            dc: 0.5,
            amplitude: 0,
            frequency: 0,
            rippleAmplitude: 0,
            rippleFrequency: 0,
            duration: 10e-3,
          ),
          responseFMax: 2e3,
          responsePoints: 5,
        ),
      );
      // Points at 0, 500, 1000, 1500, 2000 Hz: |H| = 1, (2/π)³, 0, (2/(3π))³, 0.
      expect(r.response[0].gain, closeTo(1, 1e-12));
      expect(r.response[1].gain, closeTo(0.2580122754, 1e-9));
      expect(r.response[2].gain, lessThan(1e-12));
      expect(r.response[4].gain, lessThan(1e-12));
      expect(r.estimate.first, closeTo(0.5, 2 / 4096));
    });
  });
}
