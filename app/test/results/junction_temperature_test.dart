import 'package:flutter_test/flutter_test.dart';
import 'package:jouleon/src/features/results/junction_temperature.dart';
import 'package:material_ui/material_ui.dart';

Widget _wrap(Widget w) => MaterialApp(home: Scaffold(body: w));

void main() {
  testWidgets('T_j above T_j,max is marked, at or below it is not', (t) async {
    const hot = JunctionTemperatureText(tJ: 177.9, tJMax: 175);
    expect(hot.aboveMax, isTrue);
    await t.pumpWidget(_wrap(hot));
    expect(find.byIcon(Icons.warning_amber), findsOneWidget);
    expect(find.byType(Tooltip), findsOneWidget);

    const limit = JunctionTemperatureText(tJ: 175, tJMax: 175);
    expect(limit.aboveMax, isFalse);
    await t.pumpWidget(_wrap(limit));
    expect(find.byIcon(Icons.warning_amber), findsNothing);
    expect(find.byType(Tooltip), findsOneWidget);

    const unknown = JunctionTemperatureText(tJ: 500, tJMax: null);
    expect(unknown.aboveMax, isFalse);
    await t.pumpWidget(_wrap(unknown));
    expect(find.byIcon(Icons.warning_amber), findsNothing);
    expect(find.byType(Tooltip), findsNothing);
  });
}
