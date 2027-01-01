// The articles of the encyclopedia in the app: the bundle holds every article that the code names,
// the book symbol explains under the mouse and opens the article, and links lead to other articles.
import 'dart:io';
import 'dart:ui' show PointerDeviceKind;

import 'package:flutter/gestures.dart' show TapGestureRecognizer;
import 'package:flutter/rendering.dart' show RenderParagraph;
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:jouleon/src/features/encyclopedia/book_button.dart';
import 'package:jouleon/src/features/encyclopedia/calculation_articles.dart';
import 'package:jouleon/src/features/encyclopedia/encyclopedia.dart';
import 'package:jouleon/src/features/encyclopedia/encyclopedia_dialog.dart';
import 'package:jouleon/src/rust/api.dart';
import 'package:material_ui/material_ui.dart';

import '../support/l10n.dart';

Encyclopedia readBundle() =>
    Encyclopedia.parse(File(encyclopediaAsset).readAsStringSync());

Future<void> pumpBook(
  WidgetTester tester, {
  Locale locale = const Locale('de'),
  Size size = const Size(1200, 900),
}) async {
  tester.view.physicalSize = size;
  tester.view.devicePixelRatio = 1;
  addTearDown(tester.view.reset);
  await tester.pumpWidget(
    ProviderScope(
      child: l10nApp(
        locale: locale,
        home: const Scaffold(
          body: WithBook(Article.buck, child: Text('Verlustbilanz')),
        ),
      ),
    ),
  );
  await tester.pumpAndSettle();
}

/// Taps the first link with the text [label] in the open article.
Future<void> tapLink(WidgetTester tester, String label) async {
  TapGestureRecognizer? link;
  for (final p in tester.renderObjectList<RenderParagraph>(
    find.descendant(
      of: find.byType(EncyclopediaDialog),
      matching: find.byType(RichText),
    ),
  )) {
    p.text.visitChildren((span) {
      if (span is TextSpan && span.text == label && span.recognizer != null) {
        link = span.recognizer! as TapGestureRecognizer;
      }
      return link == null;
    });
  }
  expect(link, isNotNull, reason: 'no link "$label"');
  link!.onTap!();
  await tester.pumpAndSettle();
}

String title(WidgetTester tester) =>
    tester.widget<Text>(find.byKey(const Key('encyclopedia.title'))).data!;

void main() {
  test('the bundle has every article of the code in both languages', () {
    final book = readBundle();
    final listed = {for (final c in book.categories) ...c.ids};
    for (final a in Article.values) {
      for (final lang in ['de', 'en']) {
        final text = book.articles[a.id]?[lang];
        expect(text, isNotNull, reason: '${a.id} in $lang');
        expect(text!.title, isNotEmpty);
        expect(text.summary, isNotEmpty);
        expect(text.body, startsWith('## '));
      }
      expect(listed, contains(a.id));
    }
    // Each article of the desktop has a name in the code, so that none is forgotten.
    expect(listed, {for (final a in Article.values) a.id});
  });

  test('links lead to articles of the bundle', () {
    final book = readBundle();
    final link = RegExp(r'\]\(([^)]+)\)');
    for (final MapEntry(key: id, value: texts) in book.articles.entries) {
      for (final t in texts.values) {
        for (final m in link.allMatches(t.body)) {
          expect(m[1], endsWith('.md'), reason: id);
          expect(book.articles, contains(m[1]!.replaceAll('.md', '')));
        }
      }
    }
  });

  test('an unknown version of the bundle is an error', () {
    expect(
      () => Encyclopedia.parse('{"version": 2}'),
      throwsA(isA<FormatException>()),
    );
  });

  test('the steps name the mode and the device classes of the balance', () {
    DeviceLoss device(DeviceKind kind) => DeviceLoss(
      id: 'x',
      role: 'x',
      kind: kind,
      libraryId: 'x',
      conductionW: 1,
      switchingW: 1,
      reverseRecoveryW: 0,
      recovery: RecoveryPlace.absent,
      totalW: 2,
      tJ: 25,
    );
    LossBalance balance(List<DeviceKind> kinds) => LossBalance(
      devices: [for (final k in kinds) device(k)],
      totalW: 2,
      warnings: const [],
    );
    expect(
      balanceArticles(
        Topology.b6,
        SimulationModeDto.analytic,
        balance([DeviceKind.igbt, DeviceKind.diode]),
      ).take(2),
      [Article.b6Inverter, Article.igbtDiodeLosses],
    );
    expect(
      balanceArticles(
        Topology.buck,
        SimulationModeDto.shooting,
        balance([DeviceKind.mosfet]),
      ).take(3),
      [Article.steadyState, Article.lossesFromWaveforms, Article.mosfetLosses],
    );
  });

  testWidgets('the book symbol explains under the mouse', (tester) async {
    await pumpBook(tester);
    final summary = readBundle().text('buck', 'de')!.summary;
    expect(find.textContaining(summary), findsNothing);
    final mouse = await tester.createGesture(kind: PointerDeviceKind.mouse);
    await mouse.addPointer(location: Offset.zero);
    addTearDown(mouse.removePointer);
    await mouse.moveTo(tester.getCenter(find.byKey(const Key('book.buck'))));
    await tester.pump(const Duration(seconds: 1));
    await tester.pumpAndSettle();
    expect(find.textContaining(summary, findRichText: true), findsOneWidget);
  });

  testWidgets('a click opens the article; links, back and contents work', (
    tester,
  ) async {
    final book = readBundle();
    await pumpBook(tester);
    await tester.tap(find.byKey(const Key('book.buck')));
    await tester.pumpAndSettle();
    final buck = book.text('buck', 'de')!;
    expect(title(tester), buck.title);
    expect(find.text('Wie gerechnet wird'), findsOneWidget);

    final link = RegExp(r'\[([^\]]+)\]\(([^)]+)\.md\)').firstMatch(buck.body)!;
    await tapLink(tester, link[1]!);
    expect(title(tester), book.text(link[2]!, 'de')!.title);

    await tester.tap(find.byKey(const Key('encyclopedia.back')));
    await tester.pumpAndSettle();
    expect(title(tester), buck.title);

    await tester.tap(find.byKey(const Key('encyclopedia.contents')));
    await tester.pumpAndSettle();
    expect(title(tester), 'So rechnet Jouleon');
    await tester.tap(find.byKey(const Key('encyclopedia.article.efficiency')));
    await tester.pumpAndSettle();
    expect(title(tester), book.text('efficiency', 'de')!.title);

    await tester.tap(find.byKey(const Key('encyclopedia.close')));
    await tester.pumpAndSettle();
    expect(find.byType(EncyclopediaDialog), findsNothing);
  });

  testWidgets('English texts in the English app', (tester) async {
    await pumpBook(tester, locale: const Locale('en'));
    await tester.tap(find.byKey(const Key('book.buck')));
    await tester.pumpAndSettle();
    expect(title(tester), readBundle().text('buck', 'en')!.title);
    expect(find.text('How it is calculated'), findsOneWidget);
  });

  testWidgets('every article fits a phone', (tester) async {
    await pumpBook(tester, size: const Size(360, 640));
    for (final a in Article.values) {
      showEncyclopedia(
        tester.element(find.text('Verlustbilanz')),
        article: a.id,
      ).ignore();
      await tester.pumpAndSettle();
      expect(tester.takeException(), isNull, reason: a.id);
      await tester.tap(find.byKey(const Key('encyclopedia.close')));
      await tester.pumpAndSettle();
    }
  });
}
