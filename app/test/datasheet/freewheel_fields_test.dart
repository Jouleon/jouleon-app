import 'package:flutter_test/flutter_test.dart';
import 'package:jouleon/l10n/app_localizations.dart';
import 'package:jouleon/src/features/datasheet/freewheel_fields.dart';
import 'package:material_ui/material_ui.dart';

void main() {
  testWidgets('an IGBT only states whether its diode has a recovery', (
    tester,
  ) async {
    final input = FreewheelInput();
    addTearDown(input.dispose);
    await tester.pumpWidget(
      MaterialApp(
        locale: const Locale('en'),
        localizationsDelegates: AppLocalizations.localizationsDelegates,
        supportedLocales: AppLocalizations.supportedLocales,
        home: Scaffold(
          body: FreewheelFields(input: input, igbt: true, onChanged: () {}),
        ),
      ),
    );
    expect(find.byKey(const Key('freewheel.diode')), findsNothing);
    expect(find.byKey(const Key('freewheel.other')), findsNothing);
    await tester.tap(
      find.text('Antiparallel diode without recovery (SiC Schottky)'),
    );
    expect(input.read()!.recoveryFree, isTrue);
    expect(input.read()!.eOnDiode, isNull);
  });
}
