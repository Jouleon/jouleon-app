// Markdown of the assistant's answers (jouleon/jouleon#458): formatting, the marks of numbers
// without a source inside of it, and what a model must not be able to do.
import 'package:flutter/gestures.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:jouleon/src/crash_report.dart' show openExternalProvider;
import 'package:jouleon/src/features/assistant/answer_markdown.dart';
import 'package:jouleon/src/rust/api.dart';
import 'package:material_ui/material_ui.dart';

import '../support/l10n.dart';

/// The number [text] at its place in [answer], as Rust reports it.
UnverifiedNumberDto number(String answer, String text) {
  final start = answer.indexOf(text);
  return UnverifiedNumberDto(
    text: text,
    value: 0,
    start: start,
    end: start + text.length,
  );
}

void main() {
  final opened = <String>[];

  Future<void> pump(
    WidgetTester tester,
    String text, {
    List<UnverifiedNumberDto> unverified = const [],
    double width = 600,
  }) => tester.pumpWidget(
    ProviderScope(
      overrides: [
        openExternalProvider.overrideWithValue((url) async {
          opened.add(url);
          return true;
        }),
      ],
      child: l10nApp(
        home: Scaffold(
          body: SingleChildScrollView(
            child: SizedBox(
              width: width,
              child: SelectionArea(
                child: AnswerMarkdown(
                  text: text,
                  unverified: unverified,
                  index: 0,
                ),
              ),
            ),
          ),
        ),
      ),
    ),
  );

  /// Everything that can be read, line by line of the widgets.
  List<String> shown(WidgetTester tester) => [
    for (final t in tester.widgetList<RichText>(find.byType(RichText)))
      t.text.toPlainText(includePlaceholders: false),
  ];

  /// The style of the span that reads [text].
  TextStyle styleOf(WidgetTester tester, String text) {
    TextStyle? found;
    for (final t in tester.widgetList<RichText>(find.byType(RichText))) {
      t.text.visitChildren((s) {
        if (s is TextSpan && s.text == text) found = s.style;
        return true;
      });
    }
    return found!;
  }

  testWidgets('the answer of the report is formatted', (tester) async {
    await pump(tester, '''
Die EMV-Analyse ist gerechnet, der Filter aber **noch nicht ausgelegt**.

**Ergebnis** (`conducted_emission`, CISPR 11 Gruppe 1)

| Detektor | Pegel | Abstand Klasse A |
|---|---|---|
| Quasi-Peak | 108,5 dBµV | −29,5 dB |
| Mittelwert | 103,3 dBµV | −37,3 dB |

**Grenzen der Rechnung**
- **Gleichtakt:** Er ist praktisch null.
- **Hohe Frequenzen:** Es fehlt die ESL von CDC.

**Für die Filterauslegung brauche ich:**
1. Welche Klasse gilt?
2. Wie hoch darf der Ableitstrom sein?
''');
    expect(tester.takeException(), isNull);
    final all = shown(tester);
    expect(all.join('\n'), isNot(contains('**')));
    expect(all.join('\n'), isNot(contains('|')));
    expect(all.join('\n'), isNot(contains('`')));
    expect(styleOf(tester, 'noch nicht ausgelegt').fontWeight, FontWeight.bold);
    expect(styleOf(tester, 'conducted_emission').fontFamily, 'monospace');
    final table = tester.widget<Table>(find.byType(Table));
    expect(table.children, hasLength(3));
    expect(table.children.first.children, hasLength(3));
    expect(all, containsAll(['108,5 dBµV', '−37,3 dB', '•', '1.', '2.']));
    expect(all, contains('Gleichtakt: Er ist praktisch null.'));
  });

  testWidgets('a table wider than the phone scrolls sideways', (tester) async {
    final cells = List.filled(8, '1234567890').join(' | ');
    await pump(tester, '| $cells |\n|${'---|' * 8}\n| $cells |', width: 320);
    expect(tester.takeException(), isNull);
    expect(tester.getSize(find.byType(Table)).width, greaterThan(320));
    expect(tester.getSize(find.byType(AnswerMarkdown)).width, 320);
  });

  testWidgets('numbers without a source stay marked in every place', (
    tester,
  ) async {
    const text =
        '# Verlust 41 W\n\n'
        'Er ist **42 W** hoch, also 43 W.\n\n'
        '- [44 W](https://example.com/44)\n\n'
        '| P |\n|--:|\n| 45 W |\n\n> 46 W';
    await pump(
      tester,
      text,
      unverified: [for (var p = 41; p <= 46; p++) number(text, '$p W')],
    );
    expect(tester.takeException(), isNull);
    for (final (i, p) in [41, 42, 43, 44, 45, 46].indexed) {
      expect(
        find.descendant(
          of: find.byKey(Key('assistant.unverified.0.$i')),
          matching: find.text('$p W'),
        ),
        findsOneWidget,
      );
    }
    // The marks of the parser never show.
    expect(shown(tester).join(), isNot(matches(RegExp('[\uE000-\uF8FF]'))));
  });

  testWidgets('the number of a list item is no claim', (tester) async {
    const text = '11. Kern\n12. Wicklung mit 99 W';
    final ranges = withoutListNumbers(text, [
      number(text, '11'),
      number(text, '12'),
      number(text, '99 W'),
    ]);
    expect(ranges.map((r) => r.text), ['99 W']);
    await pump(tester, text, unverified: ranges);
    expect(shown(tester), containsAll(['11.', '12.']));
    // A number at the start of a line that is no list stays.
    const plain = '12 W sind viel.';
    expect(withoutListNumbers(plain, [number(plain, '12 W')]), hasLength(1));
  });

  test('a number that goes on with a sentence is no list item', () {
    List<String> left(String text, List<String> numbers) => [
      for (final r in withoutListNumbers(text, [
        for (final n in numbers) number(text, n),
      ]))
        r.text,
    ];
    expect(left('Der Verlust ist\n18. Das ist viel.', ['18']), ['18']);
    expect(left('Offen sind\n1. Kern\n2. Draht', ['1', '2']), isEmpty);
    expect(left('Text\n\n18. Kern', ['18']), isEmpty);
    expect(left('## Offen\n3. Kern', ['3']), isEmpty);
    expect(left('1. Kern\nweiter\n2. Draht', ['1', '2']), isEmpty);
    expect(left('1. Kern\n\nVerlust\n18. Viel.', ['1', '18']), ['18']);
    expect(left('```\n18. x\n```', ['18']), ['18']);
  });

  testWidgets('formulas keep their asterisks', (tester) async {
    const formulas = [
      'P = I*I*R',
      '2*pi*f*L',
      '2*3*4 = 24',
      '(a+b)*c*(d+e)',
      'a**2 + b**2',
      'µ*N²*A/l*η',
    ];
    await pump(
      tester,
      [...formulas, '**fett**, *kursiv*: „**x**“ (**y**)'].join('\n\n'),
    );
    expect(shown(tester), containsAll(formulas));
    expect(shown(tester), contains('fett, kursiv: „x“ (y)'));
    const text = 'P = 3*4*R, **5 W**';
    await pump(
      tester,
      text,
      unverified: [number(text, '3'), number(text, '4'), number(text, '5 W')],
    );
    expect(shown(tester).join(), contains('*'));
    expect(find.text('4'), findsOneWidget);
    expect(
      shown(tester).firstWhere((t) => t.startsWith('P')).split('*'),
      hasLength(3),
    );
  });

  testWidgets('a number in an address does not change where a link leads', (
    tester,
  ) async {
    opened.clear();
    const text =
        '[a](https://example.com/x/42?y=43) <https://example.com/44> '
        '[b](<https://example.com/z 45>)';
    await pump(
      tester,
      text,
      unverified: [
        for (final n in ['42', '43', '44', '45']) number(text, n),
      ],
    );
    expect(
      shown(tester).single,
      'a (example.com) https://example.com/44 b (example.com)',
    );
    tester.widget<RichText>(find.byType(RichText)).text.visitChildren((s) {
      if (s is TextSpan && s.recognizer != null) {
        (s.recognizer! as TapGestureRecognizer).onTap!();
      }
      return true;
    });
    expect(opened, [
      'https://example.com/x/42?y=43',
      'https://example.com/44',
      'https://example.com/z%2045',
    ]);
  });

  testWidgets('links name their host and open only web addresses', (
    tester,
  ) async {
    opened.clear();
    await pump(
      tester,
      'Siehe [github.com](https://example.com/x), '
      '[Datei](file:///etc/passwd) und <https://example.com/y>.',
    );
    expect(
      shown(tester).single,
      'Siehe github.com (example.com), Datei und https://example.com/y.',
    );
    final spans = <TextSpan>[];
    tester.widget<RichText>(find.byType(RichText)).text.visitChildren((s) {
      if (s is TextSpan && s.recognizer != null) spans.add(s);
      return true;
    });
    expect(spans, hasLength(2));
    expect(opened, isEmpty);
    (spans.first.recognizer! as TapGestureRecognizer).onTap!();
    expect(opened, ['https://example.com/x']);
  });

  testWidgets('pictures are not loaded and HTML is text', (tester) async {
    await pump(
      tester,
      '![Verlauf](https://example.com/p.png?q=secret) <b>x</b>\n\n'
      '| a |\n|---|\n| 1<br>2 |',
    );
    expect(find.byType(Image), findsNothing);
    expect(shown(tester), containsAll(['Verlauf <b>x</b>', '1\n2']));
  });

  testWidgets('line breaks, names and code keep their characters', (
    tester,
  ) async {
    await pump(
      tester,
      'r_ds_on und v_in_max\n5 * 3 * 2\n~5 V, 5~10 V, 6~7 V\n\n'
      '```json\n{ "a": "**1**" }\n```',
    );
    expect(
      shown(tester),
      containsAll([
        'r_ds_on und v_in_max\n5 * 3 * 2\n~5 V, 5~10 V, 6~7 V',
        '{ "a": "**1**" }',
      ]),
    );
  });

  testWidgets('a half answer and deep nesting are drawn', (tester) async {
    for (final text in [
      '**noch',
      '| a | b |\n|--',
      '```\nx',
      '- ',
      '> ' * 200,
    ]) {
      await pump(tester, '$text ');
      expect(tester.takeException(), isNull, reason: text);
    }
  });
}
