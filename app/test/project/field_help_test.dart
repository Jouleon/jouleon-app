// Every number input of the project editor has a tooltip with unit and valid range.
import 'package:flutter_test/flutter_test.dart';
import 'package:jouleon/l10n/l10n.dart';
import 'package:jouleon/src/features/help/field_help.dart';
import 'package:jouleon/src/features/project/project_edit.dart';

void main() {
  test('study, thermal and inductor inputs have help with unit and range', () {
    setActiveLanguageCode('de');
    final keys = [
      for (final fields in studyFields.values)
        for (final f in fields) f.key,
      'buck.l',
      'thermal.tAmbient',
      'thermal.rSinkAmbient',
      'thermal.rTh.0',
      'inductor.vE',
      'inductor.turns',
      'sim.cOut',
    ];
    for (final k in keys) {
      final t = fieldTooltip(k);
      expect(t, isNotNull, reason: k);
      expect(t, contains('Einheit: '), reason: k);
      expect(t, contains('Gültiger Bereich: '), reason: k);
    }
    expect(fieldTooltip('buck.fSw'), contains('Einheit: Hz'));
    // Areas and volumes name the unit they are typed in (#348).
    expect(fieldTooltip('inductor.aE'), contains('Einheit: mm²'));
    expect(fieldTooltip('inductor.vE'), contains('Einheit: mm³'));
  });

  test('the tooltips are English in English', () {
    setActiveLanguageCode('en');
    expect(
      fieldTooltip('buck.fSw'),
      'Switching frequency\nUnit: Hz\nValid range: > 0',
    );
    expect(fieldTooltip('b6.m'), contains('Modulation index'));
    expect(fieldTooltip('b6.m'), contains('Unit: dimensionless'));
    expect(fieldTooltip('halfBridge.iLAvg'), contains('any sign'));
    expect(fieldTooltip('thermal.rTh.2'), contains('Thermal resistance'));
    expect(fieldTooltip('does.not.exist'), isNull);
  });
}
