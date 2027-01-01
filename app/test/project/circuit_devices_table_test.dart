// Layout of the device-loss table of an own-circuit run (no Rust needed).
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:jouleon/src/features/project/circuit_parts.dart';
import 'package:jouleon/src/rust/api.dart' show RecoveryPlace;
import 'package:jouleon/src/rust/schematic.dart';
import 'package:material_ui/material_ui.dart';

import '../support/l10n.dart';

void main() {
  CircuitDeviceDto device(
    String name, {
    double switching = 0.5678,
    double recovery = 0.0123,
    RecoveryPlace place = RecoveryPlace.ownValue,
  }) => CircuitDeviceDto(
    name: name,
    symbol: 0,
    part_: name.toLowerCase(),
    libraryId: 'example-mosfet-100v-5mohm',
    conductionW: 1.234,
    switchingW: switching,
    reverseRecoveryW: recovery,
    recovery: place,
    tJ: 87.65,
    tJMax: 150,
  );

  for (final locale in [const Locale('de'), const Locale('en')]) {
    testWidgets(
      'all columns fit the results pane of a 1440 px window ($locale)',
      (tester) async {
        tester.view.physicalSize = const Size(1440, 900);
        tester.view.devicePixelRatio = 1;
        addTearDown(tester.view.reset);
        // 1440 px minus rail, the 440 px editor, divider and padding.
        const pane = 860.0;
        await tester.pumpWidget(
          ProviderScope(
            child: l10nApp(
              locale: locale,
              // The test font draws every glyph as a square of the font size, about 1.8 times
              // as wide as a desktop sans font (DejaVu Sans about 0.6 em); scale it to about that.
              home: MediaQuery(
                data: const MediaQueryData(textScaler: TextScaler.linear(0.62)),
                child: Scaffold(
                  body: Align(
                    alignment: Alignment.topLeft,
                    child: SizedBox(
                      width: pane,
                      child: CircuitDevicesTable(
                        devices: [device('HS1', recovery: 0), device('LS1')],
                        tAmbient: 40,
                      ),
                    ),
                  ),
                ),
              ),
            ),
          ),
        );
        await tester.pumpAndSettle();
        final table = find.byKey(const Key('circuit.devices.table'));
        expect(tester.getSize(table).width, lessThanOrEqualTo(pane));
        expect(find.byKey(const Key('circuit.devices.HS1.tj')), findsOneWidget);
        expect(
          tester.getRect(find.byKey(const Key('circuit.devices.LS1.tj'))).right,
          lessThanOrEqualTo(pane),
        );
      },
    );
  }

  testWidgets('a scrollbar is shown when the table is wider than the pane', (
    tester,
  ) async {
    await tester.pumpWidget(
      ProviderScope(
        child: l10nApp(
          home: Scaffold(
            body: Align(
              alignment: Alignment.topLeft,
              child: SizedBox(
                width: 300,
                child: CircuitDevicesTable(devices: [device('HS1')]),
              ),
            ),
          ),
        ),
      ),
    );
    await tester.pumpAndSettle();
    final bar = tester.widget<Scrollbar>(
      find.ancestor(
        of: find.byKey(const Key('circuit.devices.table')),
        matching: find.byType(Scrollbar),
      ),
    );
    expect(bar.thumbVisibility, isTrue);
  });

  testWidgets('recovery column says where the recovery is counted', (
    tester,
  ) async {
    Future<void> pump(List<CircuitDeviceDto> devices) async {
      await tester.pumpWidget(
        ProviderScope(
          child: l10nApp(
            locale: const Locale('en'),
            home: Scaffold(
              body: SingleChildScrollView(
                child: CircuitDevicesTable(devices: devices, tAmbient: 40),
              ),
            ),
          ),
        ),
      );
      await tester.pumpAndSettle();
    }

    String cell(String name) => tester
        .widget<Text>(find.byKey(Key('circuit.devices.$name.recovery')))
        .data!;
    // An IGBT: the recovery is the loss of its diode.
    final igbt = [device('T1', recovery: 0), device('T1.diode', switching: 0)];
    await pump(igbt);
    expect(cell('T1'), '0 mW');
    expect(cell('T1.diode'), '12.3 mW');
    expect(find.byKey(const Key('circuit.recoveryNote')), findsNothing);

    await pump([
      ...igbt,
      device('M1', recovery: 0, place: RecoveryPlace.inSwitching),
      device('M2', recovery: 0, place: RecoveryPlace.absent),
      device('M3', recovery: 0, place: RecoveryPlace.notCounted),
    ]);
    expect(cell('M1'), 'included in switching');
    expect(cell('M2'), 'none');
    expect(cell('M3'), 'missing');
    expect(find.byKey(const Key('circuit.recoveryNote')), findsOneWidget);
  });
}
