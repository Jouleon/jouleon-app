// The test font (Ahem) draws every glyph as a square of the font size, so the
// widths are chosen for it: "Umgebungstemperatur" is 19 × 14 = 266 px wide.

import 'package:flutter_test/flutter_test.dart';
import 'package:jouleon/src/widgets/segment_label.dart';
import 'package:material_ui/material_ui.dart';

Future<Text> pumpLabel(WidgetTester tester, String text, double width) async {
  await tester.pumpWidget(
    MaterialApp(
      home: Scaffold(
        body: Center(
          child: SizedBox(
            width: width,
            child: WordSafeLabel(text, style: const TextStyle(fontSize: 14)),
          ),
        ),
      ),
    ),
  );
  return tester.widget<Text>(find.text(text));
}

double wordWidth(String word, TextStyle style) {
  final p = TextPainter(
    text: TextSpan(text: word, style: style),
    textDirection: TextDirection.ltr,
  )..layout();
  final w = p.width;
  p.dispose();
  return w;
}

void main() {
  testWidgets('a long word in a narrow box shrinks so that it fits whole', (
    tester,
  ) async {
    final text = await pumpLabel(tester, 'Umgebungstemperatur [°C]', 220);
    final style = text.style!;
    expect(style.fontSize, lessThan(14));
    expect(wordWidth('Umgebungstemperatur', style), lessThanOrEqualTo(220));
  });

  testWidgets('labels whose words fit keep their size', (tester) async {
    final text = await pumpLabel(tester, 'Laststrom [A]', 220);
    expect(text.style!.fontSize, 14);
  });
}
