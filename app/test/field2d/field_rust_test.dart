// The controlled field solves of the page against the real Rust library: maps with contour
// lines, progress, and a real cancel.
import 'dart:math' as math;

import 'package:flutter_rust_bridge/flutter_rust_bridge_for_generated.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:jouleon/src/features/field2d/field_controller.dart';
import 'package:jouleon/src/features/field2d/field_templates.dart';
import 'package:jouleon/src/messages.dart';
import 'package:jouleon/src/rust/api.dart';
import 'package:jouleon/src/rust/field_probe.dart';
import 'package:jouleon/src/rust/frb_generated.dart';

import '../support/rust_library.dart';

void main() {
  setUpAll(() async {
    await RustLib.init(
      externalLibrary: ExternalLibrary.open(rustLibraryPath()),
    );
  });

  const api = FieldApi();
  Map<String, double> defaults(FieldTemplate t) => templateInfo(t).defaults;

  test('microstrip gives a field map with equipotentials', () async {
    final control = api.newControl();
    final r = await api.electrostatic(
      electrostaticTemplateDto(
        FieldTemplate.microstrip,
        defaults(FieldTemplate.microstrip),
      ),
      quantity: FieldQuantityDto.electricField,
      voltage: 1,
      refinement: 0,
      maxTriangles: fieldMaxTriangles,
      isoLines: fieldIsoLines,
      control: control,
    );
    expect(r.z0Ohm, isNotNull);
    expect(r.maps.map.triangles, isNotEmpty);
    expect(r.maps.isoLines, isNotEmpty);
    expect(r.maps.nodal.unit, 'V');
    expect(control.progress.fraction, 1);
  });

  test(
    'round wire gives flux lines; a cancelled solve fails with "Abgebrochen."',
    () async {
      final template = eddyTemplateDto(
        FieldTemplate.roundWire,
        defaults(FieldTemplate.roundWire),
      );
      final maps = await api.eddyFieldMap(
        template,
        f: 100e3,
        quantity: FieldQuantityDto.currentDensity,
        currentPeak: 1,
        refinement: 0,
        maxTriangles: fieldMaxTriangles,
        isoLines: fieldIsoLines,
        control: api.newControl(),
      );
      expect(maps.isoLines, isNotEmpty);
      expect(maps.nodal.quantity, FieldQuantityDto.vectorPotential);

      final control = api.newControl()..cancel();
      Object? error;
      try {
        await api.racSweep(template, [1e3, 1e5], 0, control: control);
      } catch (e) {
        error = e;
      }
      expect(error, isNotNull);
      expect(germanError(error!), 'Abgebrochen.');
    },
  );

  test('field probe of the round wire gives Ampère\'s law outside the wire', () async {
    // Default round wire: the whole loop current flows inside the wire radius, so between
    // wire and return conductor |B̂| = μ0·Î/(2π·r) (Ampère's law, closed form).
    final values = defaults(FieldTemplate.roundWire);
    final h = await api.probeEddyTemplate(
      eddyTemplateDto(FieldTemplate.roundWire, values),
      f: 100e3,
      currentPeak: 2,
      refinement: 0,
      control: api.newControl(),
    );
    final r = (values['radius']! + values['r_return']!) / 2;
    final p = await h.probe(r, 0);
    const mu0 = 1.25663706212e-6;
    final exact = mu0 * 2 / (2 * math.pi * r);
    expect(p.kind, FieldProbeKind.eddyCurrent);
    expect((p.fieldAbs / exact - 1).abs(), lessThan(0.01));
    Object? error;
    try {
      await h.probe(1, 1);
    } catch (e) {
      error = e;
    }
    expect(error, isNotNull);
    h.dispose();
  });
}
