// PDF report built from fixed Rust results: the text of the PDF must hold every input value,
// the loss balance with units and the example-part marker. Expected text is written out by
// hand. Rust is loaded only for the template registry (the device role names).
import 'dart:io';

import 'package:jouleon/l10n/l10n.dart';
import 'package:flutter_rust_bridge/flutter_rust_bridge_for_generated.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:jouleon/src/features/project/project_edit.dart';
import 'package:jouleon/src/features/report/report_data.dart';
import 'package:jouleon/src/features/report/report_pdf.dart';
import 'package:jouleon/src/features/results/results_format.dart';
import 'package:jouleon/src/rust/api.dart';
import 'package:jouleon/src/rust/frb_generated.dart';

import '../results/fixtures.dart';
import '../support/rust_library.dart';
import 'pdf_text.dart';

const components = [
  ComponentInfo(
    isExample: true,
    id: 'example-a',
    description: 'Example 60 V MOSFET',
    technology: 'Si',
    kind: DeviceKind.mosfet,
    origin: ComponentOriginDto.builtin,
  ),
  ComponentInfo(
    isExample: true,
    id: 'example-b',
    description: 'Example 60 V MOSFET B',
    technology: 'Si',
    kind: DeviceKind.mosfet,
    origin: ComponentOriginDto.builtin,
  ),
];

/// A real part whose description and datasheet source fill several lines.
const longPart = ComponentInfo(
  isExample: false,
  id: 'long',
  description:
      'Maker 1200 V, 40 mΩ (15 V), TO-247-4; switching energies with '
      'R_G = 4 Ω, V_GS = −5/+15 V at 25 °C',
  technology: 'SiC',
  kind: DeviceKind.mosfet,
  origin: ComponentOriginDto.builtin,
  datasheet: DatasheetSourceDto(
    title: 'LONG40 1200 V 34 mΩ',
    manufacturer: 'Maker Semiconductor (Brand)',
    revision: '23/Aug',
    page:
        '1 ratings; p. 2 electrical characteristics; p. 3 R_th,jc; '
        'p. 7 Fig. 13',
    url: 'https://assets.example.com/LONG40MT12K_datasheet.pdf',
  ),
);

ReportData buckReport({ReportSweep? sweep}) => ReportData(
  project: buckProject,
  balance: buckBalance,
  version: '0.1.0',
  date: DateTime(2026, 11, 28, 14, 5),
  components: components,
  sweep: sweep,
);

Future<String> textOf(ReportData data) async {
  final bytes = await buildReportPdf(data, compress: false);
  expect(String.fromCharCodes(bytes.take(5)), '%PDF-');
  return pdfText(bytes);
}

void expectAll(String text, List<String> parts) {
  for (final p in parts) {
    expect(text, contains(p), reason: 'missing "$p"');
  }
}

void main() {
  // The role names of the part placements come from the template registry of Rust.
  setUpAll(() async {
    await RustLib.init(
      externalLibrary: ExternalLibrary.open(rustLibraryPath()),
    );
  });
  // The report follows the interface language; the tests read German text.
  setUp(() => setActiveLanguageCode('de'));
  TestWidgetsFlutterBinding.ensureInitialized();
  test('report holds header, every input value and the loss balance', () async {
    final text = await textOf(buckReport());
    expectAll(text, [
      'Test-Buck',
      '2026-11-28 14:05',
      'Jouleon 0.1.0',
      // Inputs: V_in, V_out, I_out, ΔI_L, f_sw, T_amb, R_th,ca per device.
      'V_in 48 V',
      'V_out 12 V',
      'I_out 20 A',
      'ΔI_L (Spitze-Spitze) 4 A',
      'f_sw 200 kHz',
      'T_amb 40,0 °C',
      'Oberer Schalter: R_th,ca 10 K/W',
      'Unterer Schalter: R_th,ca 10 K/W',
      'Je Bauteil',
      // Loss balance.
      'Gesamtverluste 4,72 W',
      'Wirkungsgrad –',
      'High-Side (example-a) 850 mW 1,5 W in Schalten enthalten 2,35 W 61,0 °C 49,8 %',
      'Low-Side (example-b) 2,25 W 0 W 120 mW 2,37 W 71,0 °C 50,2 %',
      'Summe 4,72 W',
      // Bar chart legend.
      'Reverse Recovery',
    ]);
    expect(text, isNot(contains('Parameter-Sweep')));
    expect(text, isNot(contains('T_sink')));
  });

  test('the report follows the English interface language', () async {
    setActiveLanguageCode('en');
    final text = await textOf(buckReport());
    expectAll(text, [
      'Test-Buck',
      'Loss report',
      'Page 1 of 1',
      'Topology Buck (synchronous)',
      'ΔI_L (peak to peak) 4 A',
      'Cooling Per part',
      'T_amb 40.0 °C',
      'Total losses 4.72 W',
      'High side (example-a) 850 mW 1.5 W included in switching 2.35 W 61.0 °C 49.8 %',
      'Sum 4.72 W',
      'Reverse recovery',
      'Example part – not a real datasheet',
      // Parts and cooling name the placements by their role, not by their ids (#346).
      'High-side switch MOSFET example-a',
      'Low-side switch: R_th,ca 10 K/W',
    ]);
    expect(text, isNot(contains('Verlustbericht')));
    expect(text, isNot(contains('(hs)')));
    expect(text, isNot(contains('hs:')));
  });

  test('example parts are marked as not a real datasheet', () async {
    final text = await textOf(buckReport());
    expect(RegExp(RegExp.escape(examplePartMarker)).allMatches(text).length, 2);
    expectAll(text, ['example-a', 'Example 60 V MOSFET (Si)', 'High-Side']);
  });

  test('a real part cites its datasheet and is not marked', () async {
    final project = buckProject.copyWith(
      parts: const [
        PartDto(id: 'hs', libraryId: 'real-x', kind: DeviceKind.mosfet),
        PartDto(id: 'ls', libraryId: 'example-b', kind: DeviceKind.mosfet),
      ],
    );
    final text = await textOf(
      ReportData(
        project: project,
        balance: buckBalance,
        version: '0.1.0',
        date: DateTime(2026),
        components: const [
          ComponentInfo(
            isExample: false,
            id: 'real-x',
            description: 'Real part',
            technology: 'SiC',
            kind: DeviceKind.mosfet,
            origin: ComponentOriginDto.builtin,
            datasheet: DatasheetSourceDto(
              title: 'XYZ120 1200 V SiC MOSFET',
              manufacturer: 'Maker',
              documentNumber: 'DS-42',
              revision: '3',
              page: '4–6',
              url: 'https://example.com/xyz120.pdf',
            ),
          ),
        ],
      ),
    );
    expect(RegExp(RegExp.escape(examplePartMarker)).allMatches(text).length, 1);
    expectAll(text, [
      'Real part (SiC)',
      'Datenblatt: Maker, XYZ120 1200 V SiC MOSFET, DS-42, Rev. 3, S. 4–6, '
          'https://example.com/xyz120.pdf',
    ]);
  });

  // The library writes "Rev 23/Aug" and "p. 1"; until 3.9.0 the report put its own prefix in
  // front of that ("Rev. Rev 23/Aug, p. p. 1").
  test('revision and page have their prefix once, in both languages', () {
    String cite(String revision, String page) => datasheetCitation(
      DatasheetSourceDto(
        title: 'T',
        manufacturer: 'M',
        revision: revision,
        page: page,
      ),
    );
    for (final (lang, p, name) in [
      ('en', 'p.', 'Datasheet'),
      ('de', 'S.', 'Datenblatt'),
    ]) {
      setActiveLanguageCode(lang);
      // The text brings its own prefix: printed as it is.
      for (final (revision, page) in [
        (
          'Rev 23/Aug',
          'p. 1 ratings; p. 2 electrical characteristics; p. 3 R_th,jc; p. 7 Fig. 13',
        ),
        ('Rev. 2.2', 'pp. 5–7'),
        ('Revision 3', 'S. 4'),
        ('rev:B', 'Seite 4–6'),
        ('Rev', 'Fig. 4'),
        ('Rev 1', 'Abbildung 3'),
        ('Rev 1', 'Table 2'),
      ]) {
        expect(cite(revision, page), '$name: M, T, $revision, $page');
      }
      for (final (revision, page) in [
        ('3', '4–6'),
        ('Review copy', 'Package drawing'),
      ]) {
        expect(cite(revision, page), '$name: M, T, Rev. $revision, $p $page');
      }
    }
  });

  test('output capacitor: C_out and ESR among the inputs, its table with the share of '
      'the total loss', () async {
    final text = await textOf(
      ReportData(
        project: buckProject,
        balance: const LossBalance(
          warnings: [],
          devices: [],
          totalW: 4,
          capacitor: CapacitorLoss(iRms: 8, esrW: 1, vRipple: 2.5),
        ),
        version: '0.1.0',
        date: DateTime(2026, 11, 28),
        components: components,
        esr: 15.625e-3,
        cOut: 180e-6,
      ),
    );
    expectAll(text, [
      'C_out (Ausgangskondensator)',
      '180 µF',
      'ESR des Ausgangskondensators',
      '15,63 mΩ',
      'Ausgangskondensator',
      '8 A',
      '1 W',
      '2,5 V',
      '25,0 %',
    ]);
  });

  // In 3.9.0 the long datasheet source left the type column narrower than one word, and
  // "MOSFET" was broken into single letters.
  test('long part and source texts leave the type column readable', () async {
    setActiveLanguageCode('en');
    final text = await textOf(
      ReportData(
        project: buckProject.copyWith(
          parts: const [
            PartDto(id: 'hs', libraryId: 'long', kind: DeviceKind.mosfet),
            PartDto(id: 'ls', libraryId: 'long', kind: DeviceKind.mosfet),
          ],
        ),
        balance: buckBalance,
        version: '0.1.0',
        date: DateTime(2026),
        components: const [longPart],
      ),
    );
    expectAll(text, [
      'Role Type Library part Source',
      'High-side switch MOSFET long',
      'Low-side switch MOSFET long',
      'https://assets.example.com/LONG40MT12K_datasheet.pdf',
    ]);
  });

  test('the type column stays readable in the circuit report too', () async {
    setActiveLanguageCode('en');
    final project = projectFileFromJson(
      json: File('assets/examples/controlled-buck.jouleon').readAsStringSync(),
    ).project;
    final bytes = await buildCircuitReportPdf(
      CircuitReportData(
        project: project.copyWith(
          parts: const [
            PartDto(
              id: 'high_side',
              libraryId: 'long',
              kind: DeviceKind.mosfet,
            ),
            PartDto(id: 'low_side', libraryId: 'long', kind: DeviceKind.mosfet),
          ],
        ),
        devices: const [],
        elementPower: const [],
        pSourcesW: 0,
        windowStart: 0,
        windowEnd: 1e-3,
        version: '0.1.0',
        date: DateTime(2026),
        components: const [longPart],
      ),
      compress: false,
    );
    expectAll(pdfText(bytes), ['HS MOSFET long', 'LS MOSFET long']);
  });

  test('shared heat sink: T_sink, efficiency and R_th,sa appear', () async {
    final project = buckProject.copyWith(
      thermal: const ThermalDto(
        kind: ThermalKind.sharedHeatsink,
        tAmbient: 25,
        rSinkAmbient: 1.5,
        devices: [
          ThermalDeviceDto(part_: 'hs', rTh: 0.5),
          ThermalDeviceDto(part_: 'ls', rTh: 0.5),
        ],
      ),
    );
    const balance = LossBalance(
      warnings: [],
      devices: [],
      totalW: 4.72,
      tSink: 32.08,
      efficiency: 0.9807,
    );
    final text = await textOf(
      ReportData(
        project: project,
        balance: balance,
        version: '0.1.0',
        date: DateTime(2026),
        components: components,
      ),
    );
    expectAll(text, [
      'Gemeinsamer Kühlkörper',
      'T_amb 25,0 °C',
      'R_th,sa (Kühlkörper → Umgebung) 1,5 K/W',
      'Oberer Schalter: R_th,cs 500 mK/W',
      'Kühlkörper T_sink 32,1 °C',
      'Wirkungsgrad 98,1 %',
    ]);
  });

  test('sweep section with plots and failed-point note', () async {
    final points = await FakeResultsApi().sweep(
      buckProject,
      SweepParam.loadCurrent,
      10,
      50,
      5,
    );
    final param = sweepParamsFor(Topology.buck).first;
    final text = await textOf(
      buckReport(
        sweep: ReportSweep(param: param, points: points),
      ),
    );
    expectAll(text, [
      'Parameter-Sweep',
      'Sweep über Laststrom [A] von 10 A bis 50 A, 5 Punkte, davon 1 nicht '
          'berechenbar (Lücken).',
      'Verluste [W]',
      'Sperrschichttemperatur T_j [°C]',
      'Gesamt',
    ]);
  });

  test(
    'symbols outside Latin-1 are embedded with the Noto Sans font',
    () async {
      final text = await textOf(buckReport());
      expectAll(text, ['ΔI_L', 'Beispielteil – kein echtes Datenblatt']);
      expect(text, isNot(contains('Delta')));
      expect(text, isNot(contains('?')));
    },
  );

  test('model warnings are listed in German', () async {
    final text = await textOf(
      ReportData(
        project: buckProject,
        balance: LossBalance(
          warnings: const [
            'buck beyond the CCM boundary: half ripple 3 A > i_out 1 A; the '
                'analytic model assumes forced CCM (synchronous buck), use a '
                'switching or shooting simulation for DCM',
          ],
          devices: buckBalance.devices,
          totalW: buckBalance.totalW,
        ),
        version: '0.1.0',
        date: DateTime(2026),
        components: components,
      ),
    );
    expectAll(text, [
      'Hinweise zur Gültigkeit',
      'Buck jenseits der Lückgrenze: ΔI_L/2 = 3 A > I_out = 1 A.',
    ]);
  });

  test('niceTicks covers the range with round steps', () {
    expect(niceTicks(10, 50), [10, 20, 30, 40, 50]);
    expect(niceTicks(0, 4.72), [0, 2, 4, 6]);
    expect(niceTicks(5, 5), [4.5, 5, 5.5]);
  });
}
