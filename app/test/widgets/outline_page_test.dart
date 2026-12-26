// Long page with an outline of its headings at the right edge (outline_page.dart,
// outline_rail.dart).
import 'package:flutter/gestures.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:jouleon/src/widgets/outline_page.dart';
import 'package:material_ui/material_ui.dart';

import '../support/l10n.dart';

const _marks = Key('outline.marks');
const _card = Key('outline.card');

/// A page with the sections One … [count], each [height] px high.
Widget _page({int count = 5, double height = 700, Widget? extra}) => l10nApp(
  home: Scaffold(
    body: OutlinePage(
      padding: const EdgeInsets.all(12),
      children: [
        for (var i = 1; i <= count; i++) ...[
          OutlineHeading('Section $i', level: i == 1 ? 1 : 2),
          SizedBox(height: height),
        ],
        ?extra,
      ],
    ),
  ),
);

Future<void> _pump(WidgetTester tester, Widget page) async {
  tester.view.physicalSize = const Size(400, 800);
  tester.view.devicePixelRatio = 1;
  addTearDown(tester.view.reset);
  await tester.pumpWidget(page);
  await tester.pumpAndSettle();
}

ScrollPosition _scroll(WidgetTester tester) => tester
    .state<ScrollableState>(
      find
          .descendant(
            of: find.byType(OutlinePage),
            matching: find.byType(Scrollable),
          )
          .first,
    )
    .position;

double _shown(WidgetTester tester) => tester
    .widget<AnimatedOpacity>(
      find.descendant(
        of: find.byKey(_marks),
        matching: find.byType(AnimatedOpacity),
      ),
    )
    .opacity;

Finder _entry(String title) =>
    find.descendant(of: find.byKey(_card), matching: find.text(title));

/// Title of the section the open card marks as being read.
String _current(WidgetTester tester) => tester
    .widgetList<Text>(
      find.descendant(of: find.byKey(_card), matching: find.byType(Text)),
    )
    .singleWhere((t) => t.style?.fontWeight == FontWeight.w600)
    .data!;

/// Scrolls a little, which brings the marks up, and taps them.
Future<void> _openByTouch(WidgetTester tester) async {
  await tester.drag(find.byType(OutlinePage), const Offset(0, -60));
  await tester.pump();
  await tester.pump(const Duration(milliseconds: 300));
  await tester.tapAt(tester.getCenter(find.byKey(_marks)));
  await tester.pumpAndSettle();
}

void main() {
  group('on a phone', () {
    testWidgets('the marks show while the page scrolls and fade again', (
      tester,
    ) async {
      await _pump(tester, _page());
      expect(_shown(tester), 0);
      await tester.drag(find.byType(OutlinePage), const Offset(0, -300));
      await tester.pump();
      await tester.pump();
      expect(_shown(tester), 1);
      await tester.pump(const Duration(seconds: 2));
      expect(_shown(tester), 0);
    });

    testWidgets('a tap opens the titles, a tap on one jumps there', (
      tester,
    ) async {
      await _pump(tester, _page());
      await _openByTouch(tester);
      expect(_current(tester), 'Section 1');
      await tester.tap(_entry('Section 4'));
      await tester.pumpAndSettle();
      expect(find.byKey(_card), findsNothing);
      expect(tester.getTopLeft(find.text('Section 4')).dy, closeTo(8, 1));
    });

    testWidgets('the section being read follows the scrolling', (tester) async {
      await _pump(tester, _page());
      _scroll(tester).jumpTo(1440);
      await tester.pump();
      await tester.drag(find.byType(OutlinePage), const Offset(0, -60));
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 300));
      await tester.tapAt(tester.getCenter(find.byKey(_marks)));
      await tester.pumpAndSettle();
      expect(_current(tester), 'Section 3');
    });

    testWidgets('a section too short to reach the top is still the current '
        'one after a jump', (tester) async {
      await _pump(tester, _page(count: 8, height: 200));
      await _openByTouch(tester);
      await tester.tap(_entry('Section 6'));
      await tester.pumpAndSettle();
      final p = _scroll(tester);
      expect(p.pixels, p.maxScrollExtent);
      await tester.tapAt(tester.getCenter(find.byKey(_marks)));
      await tester.pumpAndSettle();
      expect(_current(tester), 'Section 6');
    });

    testWidgets('a drag that starts on the marks scrolls the page', (
      tester,
    ) async {
      await _pump(tester, _page());
      await tester.drag(find.byType(OutlinePage), const Offset(0, -60));
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 300));
      final before = _scroll(tester).pixels;
      await tester.dragFrom(
        tester.getCenter(find.byKey(_marks)),
        const Offset(0, -200),
      );
      await tester.pumpAndSettle();
      expect(_scroll(tester).pixels, greaterThan(before + 100));
      expect(find.byKey(_card), findsNothing);
    });

    testWidgets('a page that moves by itself does not show the marks', (
      tester,
    ) async {
      await _pump(tester, _page());
      _scroll(tester).animateTo(
        900,
        duration: const Duration(milliseconds: 200),
        curve: Curves.linear,
      );
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 100));
      await tester.pump(const Duration(milliseconds: 200));
      expect(_scroll(tester).pixels, 900);
      expect(_shown(tester), 0);
    });

    testWidgets('a tap on the marks that stops a fling does not open them', (
      tester,
    ) async {
      await _pump(tester, _page());
      await tester.fling(find.byType(OutlinePage), const Offset(0, -200), 2000);
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 100));
      expect(_shown(tester), 1);
      final marks = tester.getCenter(find.byKey(_marks));
      await tester.tapAt(marks);
      await tester.pump();
      final stopped = _scroll(tester).pixels;
      await tester.pump(const Duration(milliseconds: 300));
      expect(_scroll(tester).pixels, stopped);
      expect(find.byKey(_card), findsNothing);
      await tester.tapAt(marks);
      await tester.pumpAndSettle();
      expect(find.byKey(_card), findsOneWidget);
    });

    testWidgets('the marks leave the buttons of a card alone', (tester) async {
      var taps = 0;
      await _pump(
        tester,
        l10nApp(
          home: Scaffold(
            body: OutlinePage(
              padding: const EdgeInsets.all(12),
              children: [
                const OutlineHeading('One'),
                const SizedBox(height: 60),
                for (var i = 0; i < 30; i++)
                  // Space around the button as on the cards of the geometry editor.
                  Card(
                    margin: const EdgeInsets.symmetric(vertical: 4),
                    child: Padding(
                      padding: const EdgeInsets.all(8),
                      child: Align(
                        alignment: Alignment.centerRight,
                        child: IconButton(
                          key: Key('b$i'),
                          onPressed: () => taps++,
                          icon: const Icon(Icons.delete),
                        ),
                      ),
                    ),
                  ),
                for (var i = 0; i < 8; i++) OutlineHeading('End $i'),
              ],
            ),
          ),
        ),
      );
      await tester.drag(find.byType(OutlinePage), const Offset(0, -60));
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 300));
      final marks = tester.getRect(find.byKey(_marks));
      // The part of a button that is beside the marks (6 px of their box are margin).
      final beside = [
        for (var i = 0; i < 30; i++)
          tester
              .getRect(find.byKey(Key('b$i')))
              .intersect(
                Rect.fromLTRB(0, marks.top + 6, 400, marks.bottom - 6),
              ),
      ].firstWhere((r) => r.height > 20);
      expect(_shown(tester), 1);
      await tester.tapAt(Offset(beside.right - 2, beside.center.dy));
      await tester.pumpAndSettle();
      expect(taps, 1);
      expect(find.byKey(_card), findsNothing);
    });

    testWidgets('a tap outside closes the titles', (tester) async {
      await _pump(tester, _page());
      await _openByTouch(tester);
      await tester.tapAt(const Offset(20, 400));
      await tester.pumpAndSettle();
      expect(find.byKey(_card), findsNothing);
    });
  });

  testWidgets('one heading has no outline; a second one that appears later '
      'brings it', (tester) async {
    await _pump(tester, _page(count: 1));
    expect(find.byKey(_marks), findsNothing);
    await tester.pumpWidget(
      _page(count: 1, extra: const OutlineHeading('Result')),
    );
    await tester.pumpAndSettle();
    expect(find.byKey(_marks), findsOneWidget);
  });

  testWidgets('a heading without a page is just text', (tester) async {
    await _pump(
      tester,
      l10nApp(home: const Scaffold(body: OutlineHeading('Alone'))),
    );
    expect(find.text('Alone'), findsOneWidget);
    expect(find.byKey(_marks), findsNothing);
  });

  testWidgets('scrolling does not paint the page again', (tester) async {
    var paints = 0;
    await _pump(
      tester,
      _page(
        extra: CustomPaint(
          size: const Size(10, 10),
          painter: _Counter(() => paints++),
        ),
      ),
    );
    final before = paints;
    for (var i = 1; i <= 10; i++) {
      _scroll(tester).jumpTo(20.0 * i);
      await tester.pump();
    }
    expect(paints, before);
  });

  testWidgets('desktop: the marks stay, the mouse opens the titles, the '
      'keyboard walks them', (tester) async {
    await _pump(tester, _page());
    expect(_shown(tester), 1);
    final mouse = await tester.createGesture(kind: PointerDeviceKind.mouse);
    await mouse.addPointer(location: Offset.zero);
    addTearDown(mouse.removePointer);
    await mouse.moveTo(tester.getCenter(find.byKey(_marks)));
    await tester.pumpAndSettle();
    expect(_entry('Section 2'), findsOneWidget);
    await tester.tap(_entry('Section 2'));
    await tester.pumpAndSettle();
    expect(_current(tester), 'Section 2');
    await mouse.moveTo(const Offset(20, 400));
    await tester.pump(const Duration(milliseconds: 300));
    await tester.pumpAndSettle();
    expect(find.byKey(_card), findsNothing);

    Focus.of(tester.element(find.byKey(_marks))).requestFocus();
    await tester.pump();
    await tester.sendKeyEvent(LogicalKeyboardKey.enter);
    await tester.pumpAndSettle();
    await tester.sendKeyEvent(LogicalKeyboardKey.arrowDown);
    await tester.pumpAndSettle();
    await tester.sendKeyEvent(LogicalKeyboardKey.enter);
    await tester.pumpAndSettle();
    expect(_current(tester), 'Section 3');
    await tester.sendKeyEvent(LogicalKeyboardKey.escape);
    await tester.pumpAndSettle();
    expect(find.byKey(_card), findsNothing);
  }, variant: TargetPlatformVariant.only(TargetPlatform.linux));

  testWidgets('desktop: Tab walks through the page, then to the outline', (
    tester,
  ) async {
    final nodes = [for (var i = 0; i < 5; i++) FocusNode()];
    addTearDown(() {
      for (final n in nodes) {
        n.dispose();
      }
    });
    await _pump(
      tester,
      l10nApp(
        home: Scaffold(
          body: OutlinePage(
            padding: const EdgeInsets.all(12),
            children: [
              const OutlineHeading('One'),
              for (final n in nodes) ...[
                TextField(focusNode: n),
                const SizedBox(height: 90),
              ],
              const OutlineHeading('Two'),
            ],
          ),
        ),
      ),
    );
    nodes.first.requestFocus();
    await tester.pump();
    for (final n in nodes.skip(1)) {
      await tester.sendKeyEvent(LogicalKeyboardKey.tab);
      await tester.pump();
      expect(n.hasFocus, isTrue);
    }
    await tester.sendKeyEvent(LogicalKeyboardKey.tab);
    await tester.pump();
    expect(Focus.of(tester.element(find.byKey(_marks))).hasFocus, isTrue);
  }, variant: TargetPlatformVariant.only(TargetPlatform.linux));
}

class _Counter extends CustomPainter {
  _Counter(this.onPaint);

  final VoidCallback onPaint;

  @override
  void paint(Canvas canvas, Size size) => onPaint();

  @override
  bool shouldRepaint(_Counter old) => false;
}
