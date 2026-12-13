// One input field style app-wide (B18): the theme sets the underlined field of the project page
// for text fields and for the menus with a text field.
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:jouleon/src/app.dart';
import 'package:jouleon/src/features/studies/study_widgets.dart';
import 'package:material_ui/material_ui.dart';

void main() {
  testWidgets('text fields and dropdown menus are underlined', (tester) async {
    await tester.pumpWidget(
      ProviderScope(
        child: JouleonApp(
          home: Scaffold(
            body: Column(
              children: [
                SiField(
                  label: 'R',
                  unit: 'Ω',
                  value: 1,
                  onChanged: (_) {},
                ),
                DropdownMenu<int>(
                  dropdownMenuEntries: const [
                    DropdownMenuEntry(value: 1, label: 'one'),
                  ],
                ),
              ],
            ),
          ),
        ),
      ),
    );
    await tester.pumpAndSettle();
    final decorators = tester.widgetList<InputDecorator>(
      find.byType(InputDecorator),
    );
    expect(decorators, hasLength(2));
    for (final d in decorators) {
      final border =
          d.decoration.border ??
          Theme.of(
            tester.element(find.byWidget(d)),
          ).inputDecorationTheme.border;
      expect(border, isA<UnderlineInputBorder>());
    }
  });
}
