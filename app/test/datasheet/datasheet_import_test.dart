// Widget tests of the datasheet import with a fake bridge (no Rust): PDF → candidate table
// with provenance → confirm / enter values → save into the user library. The fake mimics the
// library's rule that nothing is saved before every required value is confirmed; the real
// rules are tested in Rust (jouleon-ffi/src/datasheet.rs).
import 'dart:convert';

import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:jouleon/l10n/l10n.dart';
import 'package:jouleon/src/features/assistant/assistant_settings.dart';
import 'package:jouleon/src/features/datasheet/datasheet_import.dart';
import 'package:jouleon/src/rust/api.dart';
import 'package:material_ui/material_ui.dart';

import '../assistant/fakes.dart';
import '../support/l10n.dart';

/// FIXTURE: fictional values (example-mosfet-650v test datasheet), not a real part.
class _Field {
  _Field(
    this.key,
    this.symbol,
    this.unit, {
    this.value,
    this.page,
    this.quote = '',
    this.doc = '',
  });

  final String key;
  final String symbol;
  final String unit;
  double? value;
  final int? page;
  String quote;
  String doc;
  String status = 'unconfirmed';
  String origin = 'heuristic';

  DatasheetFieldDto dto() => DatasheetFieldDto(
    key: key,
    symbol: symbol,
    unitSi: unit,
    required_: true,
    stored: true,
    needsUserInput: value == null,
    state: value == null
        ? 'missing'
        : (status == 'unconfirmed' ? 'unconfirmed' : 'confirmed'),
    hint: 'hint of $key',
    valueSi: value,
    unitInDocument: doc,
    statistic: 'typ',
    conditions: const [],
    page: page,
    quote: quote,
    origin: value == null ? '' : origin,
    status: value == null ? '' : status,
  );
}

class FakeDatasheetService implements DatasheetService {
  final fields = [
    _Field(
      'r_ds_on_25',
      'R_DS(on) (25 °C)',
      'Ω',
      value: 45e-3,
      page: 2,
      quote: 'RDS(on) VGS = 10 V, Tj = 25 °C – 45 60 mΩ',
      doc: 'mΩ',
    ),
    _Field('r_ds_on_tc', 'α_R', '1/K'),
  ];
  final saved = <(DatasheetConfirmDto, String?)>[];
  final userValues = <(String, double, String)>[];

  DatasheetViewDto view() => DatasheetViewDto(
    candidateJson: jsonEncode({for (final f in fields) f.key: f.status}),
    deviceKind: 'mosfet',
    partNumber: 'example-mosfet-650v',
    manufacturer: 'Example Semiconductors (fictional)',
    documentTitle: 'example-mosfet-650v datasheet',
    revision: 'Revision 1.2',
    fields: [for (final f in fields) f.dto()],
    notes: const [],
  );

  _Field _f(String key) => fields.firstWhere((f) => f.key == key);

  @override
  Future<DatasheetExtractDto> extract(List<int> pdf) async =>
      DatasheetExtractDto(view: view(), pageCount: 3, excerpt: 'excerpt');

  @override
  DatasheetViewDto confirmField(String candidateJson, String key) {
    _f(key).status = 'confirmed';
    return view();
  }

  @override
  DatasheetViewDto setUserValue(
    String candidateJson,
    String key,
    double valueSi,
    String unit,
    String note,
  ) {
    userValues.add((key, valueSi, note));
    final f = _f(key)
      ..value = valueSi
      ..status = 'edited'
      ..doc = unit;
    if (f.page == null) {
      f
        ..origin = 'user'
        ..quote = note;
    }
    return view();
  }

  @override
  DatasheetViewDto setMetadata(String candidateJson, DatasheetMetaDto meta) =>
      view();

  @override
  DatasheetViewDto mergeProposal(String candidateJson, String proposalJson) =>
      view();

  @override
  Future<String> save(
    String candidateJson,
    DatasheetConfirmDto input,
    String? userLibraryJson,
  ) async {
    final open = fields.where(
      (f) => f.value == null || f.status == 'unconfirmed',
    );
    if (open.isNotEmpty) {
      throw 'the record cannot be built yet; not confirmed by the user: '
          '${open.map((f) => f.key).join(', ')}';
    }
    saved.add((input, userLibraryJson));
    return '{"format_version":2,"parts":["${input.id}"]}';
  }

  @override
  List<ComponentInfo> components(String userLibraryJson) => [
    for (final id in (jsonDecode(userLibraryJson)['parts'] as List))
      ComponentInfo(
        id: id as String,
        description: 'imported',
        technology: 'Si MOSFET',
        kind: DeviceKind.mosfet,
        origin: ComponentOriginDto.userLibrary,
        isExample: false,
        datasheet: const DatasheetSourceDto(
          title: 'example-mosfet-650v datasheet',
          manufacturer: 'Example Semiconductors (fictional)',
          revision: 'Revision 1.2',
          page: 'p. 2',
        ),
      ),
  ];
}

class MemoryLibraryStore implements UserLibraryStore {
  String? json;

  @override
  String? get location => null;

  @override
  Future<String?> load() async => json;

  @override
  Future<void> save(String json) async => this.json = json;
}

void main() {
  testWidgets('import: review every value, then save with source', (
    tester,
  ) async {
    // The datasheet texts follow the language of the app (here German).
    setActiveLanguageCode('de');
    tester.view.physicalSize = const Size(1600, 1200);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);
    final svc = FakeDatasheetService();
    final store = MemoryLibraryStore();
    await tester.pumpWidget(
      ProviderScope(
        overrides: [
          datasheetServiceProvider.overrideWithValue(svc),
          userLibraryStoreProvider.overrideWithValue(store),
          assistantSettingsStoreProvider.overrideWithValue(FakeSettingsStore()),
          pdfPickerProvider.overrideWithValue(
            () async => (name: 'ds.pdf', bytes: [1, 2, 3], path: null),
          ),
        ],
        child: l10nApp(home: const Scaffold(body: DatasheetView())),
      ),
    );
    await tester.pumpAndSettle();
    expect(find.byKey(const Key('library.empty')), findsOneWidget);

    await tester.tap(find.byKey(const Key('library.import')));
    await tester.pumpAndSettle();
    expect(find.byType(DatasheetImportForm), findsOneWidget);

    // Value with unit as printed, page, quote, origin and status.
    expect(
      tester
          .widget<Text>(find.byKey(const Key('datasheet.value.r_ds_on_25')))
          .data,
      '45 mΩ',
    );
    expect(find.text('mΩ'), findsOneWidget);
    expect(find.text('2'), findsOneWidget);
    expect(
      find.text('RDS(on) VGS = 10 V, Tj = 25 °C – 45 60 mΩ'),
      findsOneWidget,
    );
    expect(find.text('Extraktor'), findsOneWidget);
    expect(
      tester
          .widget<Text>(find.byKey(const Key('datasheet.status.r_ds_on_25')))
          .data,
      'ungeprüft',
    );
    expect(
      tester
          .widget<Text>(find.byKey(const Key('datasheet.status.r_ds_on_tc')))
          .data,
      'fehlt',
    );
    // No assistant: no refinement button.
    expect(find.byKey(const Key('datasheet.refine')), findsNothing);

    // Saving before the review is refused with the open keys.
    await tester.ensureVisible(find.byKey(const Key('datasheet.save')));
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const Key('datasheet.save')));
    await tester.pumpAndSettle();
    expect(find.byKey(const Key('datasheet.error')), findsOneWidget);
    expect(find.textContaining('r_ds_on_25'), findsWidgets);
    expect(svc.saved, isEmpty);
    expect(store.json, isNull);

    // Confirm the extracted value.
    await tester.ensureVisible(
      find.byKey(const Key('datasheet.confirm.r_ds_on_25')),
    );
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const Key('datasheet.confirm.r_ds_on_25')));
    await tester.pumpAndSettle();
    expect(
      tester
          .widget<Text>(find.byKey(const Key('datasheet.status.r_ds_on_25')))
          .data,
      'geprüft',
    );

    // Enter the missing value (1/K: no SI prefix, plain number).
    await tester.ensureVisible(
      find.byKey(const Key('datasheet.edit.r_ds_on_tc')),
    );
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const Key('datasheet.edit.r_ds_on_tc')));
    await tester.pumpAndSettle();
    await tester.enterText(
      find.byKey(const Key('datasheet.valueDialog.value')),
      'abc',
    );
    await tester.tap(find.byKey(const Key('datasheet.valueDialog.ok')));
    await tester.pumpAndSettle();
    expect(find.text('Keine Zahl'), findsOneWidget);
    await tester.enterText(
      find.byKey(const Key('datasheet.valueDialog.value')),
      '0,0078',
    );
    await tester.enterText(
      find.byKey(const Key('datasheet.valueDialog.note')),
      'from the 150 °C row',
    );
    await tester.tap(find.byKey(const Key('datasheet.valueDialog.ok')));
    await tester.pumpAndSettle();
    expect(svc.userValues.single, (
      'r_ds_on_tc',
      0.0078,
      'from the 150 °C row',
    ));
    expect(
      tester
          .widget<Text>(find.byKey(const Key('datasheet.status.r_ds_on_tc')))
          .data,
      'geändert',
    );

    await tester.enterText(
      find.byKey(const Key('datasheet.id')),
      'my-mosfet-650v',
    );
    await tester.enterText(find.byKey(const Key('datasheet.reviewer')), 'LK');
    // The second energy only makes sense with the diode of the first one.
    expect(find.byKey(const Key('freewheel.other')), findsNothing);
    await tester.ensureVisible(find.byKey(const Key('freewheel.diode')));
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const Key('freewheel.diode')));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Body-Diode oder andere pn-Diode').last);
    await tester.pumpAndSettle();
    final other = find.byKey(const Key('freewheel.other'));
    await tester.enterText(other, '0,28');
    await tester.pump();
    // Without a prefix the entry is in J: the field says so.
    expect(find.text('= 280 mJ'), findsOneWidget);
    await tester.enterText(other, '-70u');
    await tester.ensureVisible(find.byKey(const Key('datasheet.save')));
    await tester.tap(find.byKey(const Key('datasheet.save')));
    await tester.pumpAndSettle();
    expect(svc.saved, isEmpty);
    await tester.ensureVisible(other);
    await tester.enterText(other, 'viel');
    await tester.ensureVisible(find.byKey(const Key('datasheet.save')));
    await tester.tap(find.byKey(const Key('datasheet.save')));
    await tester.pumpAndSettle();
    expect(svc.saved, isEmpty);
    await tester.ensureVisible(other);
    await tester.enterText(other, '70u');
    await tester.ensureVisible(find.byKey(const Key('datasheet.save')));
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const Key('datasheet.save')));
    await tester.pumpAndSettle();

    expect(find.byType(DatasheetImportForm), findsNothing);
    expect(svc.saved.single.$1.id, 'my-mosfet-650v');
    expect(svc.saved.single.$1.reviewer, 'LK');
    expect(svc.saved.single.$1.package, isNull);
    expect(
      svc.saved.single.$1.freewheel,
      isA<FreewheelDto>()
          .having((f) => f.eOnDiode, 'diode', FreewheelKindDto.withRecovery)
          .having((f) => f.eOnOther, 'other', closeTo(70e-6, 1e-15))
          .having((f) => f.recoveryFree, 'recovery free', isFalse),
    );
    expect(store.json, contains('my-mosfet-650v'));
    expect(
      find.byKey(const Key('library.part.my-mosfet-650v')),
      findsOneWidget,
    );
    expect(find.textContaining('Revision 1.2'), findsOneWidget);
  });

  testWidgets(
    'the id is suggested from the part number; cancel saves nothing',
    (tester) async {
      tester.view.physicalSize = const Size(1600, 1200);
      tester.view.devicePixelRatio = 1;
      addTearDown(tester.view.reset);
      // The dialog follows the interface language (V23-APP-03), here English.
      final svc = FakeDatasheetService();
      final store = MemoryLibraryStore();
      await tester.pumpWidget(
        ProviderScope(
          overrides: [
            datasheetServiceProvider.overrideWithValue(svc),
            userLibraryStoreProvider.overrideWithValue(store),
            assistantSettingsStoreProvider.overrideWithValue(
              FakeSettingsStore(
                const AssistantSettings(mode: AssistantMode.local),
              ),
            ),
            pdfPickerProvider.overrideWithValue(
              () async => (name: 'ds.pdf', bytes: [1], path: null),
            ),
          ],
          child: l10nApp(
            locale: const Locale('en'),
            home: const Scaffold(body: DatasheetView()),
          ),
        ),
      );
      await tester.pumpAndSettle();
      await tester.tap(find.byKey(const Key('library.import')));
      await tester.pumpAndSettle();
      expect(
        tester
            .widget<TextField>(find.byKey(const Key('datasheet.id')))
            .controller!
            .text,
        'example-mosfet-650v',
      );
      // English texts, and with the assistant on the refinement is offered.
      expect(find.text('Review datasheet: ds.pdf'), findsOneWidget);
      expect(find.byKey(const Key('datasheet.refine')), findsOneWidget);
      await tester.tap(find.byKey(const Key('datasheet.cancel')));
      await tester.pumpAndSettle();
      expect(find.byType(DatasheetImportForm), findsNothing);
      expect(svc.saved, isEmpty);
      expect(store.json, isNull);
    },
  );
}
