// Readable device names of the per-device results (#346): the placement ids of a project
// (`high_side`, `hs`, `igbt_a_upper`, `inductor`) never reach the user. Expected names are
// the ARB texts, written out by hand. Rust is loaded for the template registry only.
import 'package:flutter_rust_bridge/flutter_rust_bridge_for_generated.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:jouleon/l10n/l10n.dart';
import 'package:jouleon/src/features/project/project_edit.dart';
import 'package:jouleon/src/features/project/template_registry.dart';
import 'package:jouleon/src/features/results/results_format.dart';
import 'package:jouleon/src/features/sweep/sweep_model.dart';
import 'package:jouleon/src/rust/api.dart';
import 'package:jouleon/src/rust/frb_generated.dart';

import '../support/rust_library.dart';
import 'fixtures.dart';

void main() {
  setUpAll(() async {
    await RustLib.init(
      externalLibrary: ExternalLibrary.open(rustLibraryPath()),
    );
  });
  setUp(() => setActiveLanguageCode('en'));
  tearDown(() => setActiveLanguageCode('de'));

  test('a buck names its switches by the study, whatever their ids', () {
    // The fixture uses the ids `hs`/`ls`, not the role keys.
    expect(partDisplayLabel(buckProject, 'hs'), 'High-side switch (MOSFET)');
    expect(partDisplayLabel(buckProject, 'ls'), 'Low-side switch (MOSFET)');
    expect(resultDeviceLabel(buckProject, 'hs'), 'High-side switch (MOSFET)');
    expect(resultDeviceLabel(buckProject, 'inductor'), 'Inductor');
    expect(resultDeviceLabel(buckProject, 'capacitor'), 'Output capacitor');
    // A device the project does not have keeps its id.
    expect(resultDeviceLabel(buckProject, 'gone'), 'gone');
    setActiveLanguageCode('de');
    expect(resultDeviceLabel(buckProject, 'hs'), 'Oberer Schalter (MOSFET)');
    expect(resultDeviceLabel(buckProject, 'inductor'), 'Drossel');
    expect(resultDeviceLabel(buckProject, 'capacitor'), 'Ausgangskondensator');
  });

  test('a B6 names device and leg from the study lists', () {
    final ids = ['t1', 't2', 't3', 't4', 't5', 't6'];
    final diodes = ['d1', 'd2', 'd3', 'd4', 'd5', 'd6'];
    final p = buckProject.copyWith(
      parts: [
        for (final id in ids)
          PartDto(id: id, libraryId: 'example-i', kind: DeviceKind.igbt),
        for (final id in diodes)
          PartDto(id: id, libraryId: 'example-d', kind: DeviceKind.diode),
      ],
      study: StudyDto(
        topology: Topology.b6,
        b6: B6StudyDto(
          vDc: 600,
          iPeak: 100,
          m: 0.9,
          cosPhi: 0.9,
          fSw: 10e3,
          igbts: ids,
          diodes: diodes,
        ),
      ),
    );
    expect(resultDeviceLabel(p, 't1'), 'IGBT · Leg A upper');
    expect(resultDeviceLabel(p, 'd6'), 'Diode · Leg C lower');
  });

  test('sweep outputs per device use the readable name', () {
    String name(String id) => resultDeviceLabel(buckProject, id);
    expect(
      sweepOutputLabel('loss:hs', device: name),
      'Loss High-side switch (MOSFET)',
    );
    expect(
      sweepOutputLabel('t_j:ls', device: name),
      'T_j Low-side switch (MOSFET)',
    );
    expect(sweepOutputLabel('loss:inductor', device: name), 'Loss Inductor');
    // Without a mapping the id stays (own circuit: the schematic part name).
    expect(sweepOutputLabel('loss:HS'), 'Loss HS');
  });
}
