// Written-out labels of the buck, half-bridge and B6 forms (E4 of the 2.15 review): the
// description and the symbol like the newer templates ("Eingangsspannung V_in"), roles instead
// of placement ids ("high_side (mosfet)"), and no mode numbers or field-solver codes in
// headings. Real Rust library, see test/support/rust_library.dart.
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_rust_bridge/flutter_rust_bridge_for_generated.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:jouleon/l10n/l10n.dart';
import 'package:jouleon/src/app.dart';
import 'package:jouleon/src/features/project/project_controller.dart';
import 'package:jouleon/src/rust/api.dart';
import 'package:jouleon/src/rust/frb_generated.dart';
import 'package:jouleon/src/shell/app_view.dart';
import 'package:material_ui/material_ui.dart';

import '../support/layout.dart';
import '../support/rust_library.dart';

void main() {
  setUpAll(() async {
    await RustLib.init(
      externalLibrary: ExternalLibrary.open(rustLibraryPath()),
    );
  });

  Future<ProviderContainer> pumpApp(WidgetTester tester) async {
    tester.view.physicalSize = const Size(1600, 1000);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);
    await tester.pumpWidget(ProviderScope(child: const JouleonApp()));
    await tester.pumpAndSettle();
    await openView(tester, AppView.project);
    return appContainer(tester);
  }

  String? labelOf(WidgetTester tester, String key) =>
      tester.widget<TextField>(find.byKey(Key(key))).decoration!.labelText;

  String? dropdownLabel(WidgetTester tester, String key) => tester
      .widget<InputDecorator>(
        find.descendant(
          of: find.byKey(Key(key)),
          matching: find.byType(InputDecorator),
        ),
      )
      .decoration
      .labelText;

  testWidgets('buck: inputs and part pickers are written out', (tester) async {
    final c = await pumpApp(tester);
    c.read(projectProvider.notifier).newProject(Topology.buck);
    await tester.pumpAndSettle();
    final l = currentL10n;
    expect(labelOf(tester, 'project.buck.vIn'), l.templateBuckVIn);
    expect(labelOf(tester, 'project.buck.vIn'), endsWith('V_in'));
    expect(labelOf(tester, 'project.buck.vIn'), isNot('V_in'));
    expect(labelOf(tester, 'project.buck.fSw'), l.templateBuckFSw);
    expect(labelOf(tester, 'project.thermal.tAmbient'), endsWith(' T_amb'));
    expect(
      dropdownLabel(tester, 'part.high_side'),
      '${l.templateBuckRoleHighSide} (MOSFET)',
    );
    expect(
      labelOf(tester, 'project.thermal.rTh.0'),
      '${l.templateBuckRoleHighSide}: R_th,ca',
    );
    expect(find.textContaining('high_side'), findsNothing);
    expect(find.textContaining('(mosfet)'), findsNothing);
    // The simulation mode hints carry no mode numbers.
    expect(find.textContaining('Modus 1'), findsNothing);
  });

  testWidgets('half bridge and B6 name their inputs and devices', (
    tester,
  ) async {
    final c = await pumpApp(tester);
    final l = currentL10n;
    c.read(projectProvider.notifier).newProject(Topology.halfBridge);
    await tester.pumpAndSettle();
    expect(labelOf(tester, 'project.halfBridge.vDc'), l.templateHalfBridgeVDc);
    expect(
      dropdownLabel(tester, 'part.low_side'),
      '${l.templateHalfBridgeRoleLowSide} (MOSFET)',
    );

    c.read(projectProvider.notifier).newProject(Topology.b6);
    await tester.pumpAndSettle();
    expect(labelOf(tester, 'project.b6.m'), l.templateB6M);
    expect(labelOf(tester, 'project.b6.cosPhi'), l.templateB6CosPhi);
    expect(
      dropdownLabel(tester, 'part.igbt_a_upper'),
      'IGBT · ${l.templatePositionAUpper}',
    );
    expect(
      dropdownLabel(tester, 'part.diode_c_lower'),
      'Diode · ${l.templatePositionCLower}',
    );
  });
}
