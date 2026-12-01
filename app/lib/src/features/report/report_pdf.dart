// PDF report of a project: inputs, parts, loss balance, bar chart and sweep plots.
//
// Every number comes from Rust (`ReportData`); this file only formats and lays out, and
// computes the display share part/total. Charts are vector graphics (pdf widgets).
import 'dart:math' as math;
import 'dart:typed_data';

import 'package:flutter/services.dart' show rootBundle;
import 'package:pdf/pdf.dart';
import 'package:pdf/widgets.dart' as pw;

import '../../rust/api.dart';
import '../../units.dart';
import '../../rust/schematic.dart';
import '../project/inductor_form.dart' show acFactorSummary;
import '../schematic/schematic_texts.dart' show analysisName;
import '../project/project_edit.dart';
import '../results/results_format.dart';
import '../../messages.dart';
import 'report_data.dart';

/// Colours of the loss components (same as the results screen): conduction, switching,
/// reverse recovery.
const _componentColors = [
  PdfColor.fromInt(0xFF0072B2),
  PdfColor.fromInt(0xFFE69F00),
  PdfColor.fromInt(0xFFCC79A7),
];

/// Series colours of the sweep plots (same as `plotPalette`).
const _palette = [
  PdfColor.fromInt(0xFF0072B2),
  PdfColor.fromInt(0xFFE69F00),
  PdfColor.fromInt(0xFF009E73),
  PdfColor.fromInt(0xFFCC79A7),
  PdfColor.fromInt(0xFFD55E00),
  PdfColor.fromInt(0xFF56B4E9),
  PdfColor.fromInt(0xFF8C6D1F),
  PdfColor.fromInt(0xFF6A3D9A),
];

/// Asset paths of the report fonts: Noto Sans and, for arrows and maths symbols, Noto Sans
/// Math (both SIL Open Font License 1.1, see `assets/fonts/README.md`). Unlike the PDF
/// standard fonts (Latin-1 only) they hold –, Δ, φ, →, Ω and the other symbols of the labels.
const reportFontAssets = (
  regular: 'assets/fonts/NotoSans-Regular.ttf',
  bold: 'assets/fonts/NotoSans-Bold.ttf',
  symbols: 'assets/fonts/NotoSansMath-Regular.ttf',
);

/// Fonts of the report, embedded (subset) into the PDF.
class ReportFonts {
  const ReportFonts({
    required this.regular,
    required this.bold,
    required this.symbols,
  });

  final pw.Font regular;
  final pw.Font bold;

  /// Fallback for glyphs Noto Sans lacks (arrows, maths operators).
  final pw.Font symbols;

  /// Loads [reportFontAssets] from the app bundle.
  static Future<ReportFonts> load() async => ReportFonts(
    regular: pw.Font.ttf(await rootBundle.load(reportFontAssets.regular)),
    bold: pw.Font.ttf(await rootBundle.load(reportFontAssets.bold)),
    symbols: pw.Font.ttf(await rootBundle.load(reportFontAssets.symbols)),
  );
}

/// Date and time as `2026-11-28 14:05`.
String formatReportDate(DateTime d) {
  String two(int v) => v.toString().padLeft(2, '0');
  return '${d.year}-${two(d.month)}-${two(d.day)} ${two(d.hour)}:${two(d.minute)}';
}

/// Builds the PDF report of [data]. No clock and no bridge call; the only I/O is loading the
/// bundled fonts when [fonts] is not given.
///
/// [compress] `false` writes uncompressed content streams (tests read the text from them).
Future<Uint8List> buildReportPdf(
  ReportData data, {
  ReportFonts? fonts,
  bool compress = true,
}) async {
  final f = fonts ?? await ReportFonts.load();
  final p = data.project;
  final doc = pw.Document(
    compress: compress,
    title: 'Jouleon-Bericht: ${p.name}',
    creator: 'Jouleon ${data.version}',
  );
  final warnings = balanceWarnings(
    data.balance.warnings,
    data.balance.inductor?.warnings,
  );
  doc.addPage(
    _page(
      f,
      (ctx) => [
        _text(p.name, size: 20, bold: true),
        pw.SizedBox(height: 4),
        _text(
          'Verlustbericht · ${formatReportDate(data.date)} · '
          'Jouleon ${data.version}',
          size: 9,
          color: PdfColors.grey700,
        ),
        _heading('Eingaben'),
        _table(['Größe', 'Wert'], _inputRows(p), numericFrom: 1),
        _heading('Bauteile'),
        _table(
          ['Platz', 'Rolle', 'Typ', 'Bibliotheksteil', 'Herkunft'],
          _partRows(data),
          numericFrom: 99,
        ),
        _heading('Verlustbilanz'),
        _totals(data.balance),
        if (warnings.isNotEmpty) _warnings(warnings),
        pw.SizedBox(height: 10),
        _balanceTable(data.balance),
        if (data.balance.inductor case final i?) ...[
          pw.SizedBox(height: 8),
          _inductorTable(i, data.balance.totalW),
        ],
        pw.SizedBox(height: 12),
        _bars(data.balance),
        if (data.sweep case final s?) ..._sweep(s),
      ],
    ),
  );
  return doc.save();
}

/// A4 page with the report fonts, margins and page numbers.
pw.MultiPage _page(ReportFonts f, pw.BuildListCallback build) => pw.MultiPage(
  pageFormat: PdfPageFormat.a4,
  theme: pw.ThemeData.withFont(
    base: f.regular,
    bold: f.bold,
    fontFallback: [f.symbols],
  ),
  margin: const pw.EdgeInsets.all(40),
  footer: (ctx) => pw.Align(
    alignment: pw.Alignment.centerRight,
    child: _text(
      'Seite ${ctx.pageNumber} von ${ctx.pagesCount}',
      size: 8,
      color: PdfColors.grey700,
    ),
  ),
  build: build,
);

pw.Widget _warnings(List<String> warnings) => pw.Container(
  margin: const pw.EdgeInsets.only(top: 10),
  padding: const pw.EdgeInsets.all(6),
  decoration: const pw.BoxDecoration(
    color: PdfColor.fromInt(0xFFFFF4E5),
    border: pw.Border(
      left: pw.BorderSide(color: PdfColor.fromInt(0xFFE69F00), width: 2),
    ),
  ),
  child: pw.Column(
    crossAxisAlignment: pw.CrossAxisAlignment.start,
    children: [
      _text('Hinweise zur Gültigkeit', size: 9, bold: true),
      for (final w in warnings) _text('• $w', size: 8),
    ],
  ),
);

pw.Widget _text(
  String s, {
  double size = 10,
  bool bold = false,
  PdfColor? color,
}) => pw.Text(
  s,
  style: pw.TextStyle(
    fontSize: size,
    fontWeight: bold ? pw.FontWeight.bold : null,
    color: color,
  ),
);

pw.Widget _heading(String s) => pw.Padding(
  padding: const pw.EdgeInsets.only(top: 16, bottom: 6),
  child: _text(s, size: 14, bold: true),
);

pw.Widget _table(
  List<String> header,
  List<List<String>> rows, {
  required int numericFrom,
}) => pw.TableHelper.fromTextArray(
  headers: header,
  data: [for (final r in rows) r],
  headerStyle: pw.TextStyle(fontSize: 9, fontWeight: pw.FontWeight.bold),
  cellStyle: const pw.TextStyle(fontSize: 9),
  headerDecoration: const pw.BoxDecoration(color: PdfColors.grey200),
  cellAlignments: {
    for (var i = 0; i < header.length; i++)
      i: i >= numericFrom ? pw.Alignment.centerRight : pw.Alignment.centerLeft,
  },
  cellPadding: const pw.EdgeInsets.symmetric(horizontal: 4, vertical: 3),
  border: const pw.TableBorder(
    horizontalInside: pw.BorderSide(color: PdfColors.grey300, width: 0.5),
    bottom: pw.BorderSide(color: PdfColors.grey500, width: 0.5),
  ),
);

String _value(double v, String unit, {bool prefix = true}) => switch (unit) {
  '°C' => formatCelsius(v),
  '' => formatSiInput(v, prefix: false),
  _ => prefix ? formatSi(v, unit) : '${formatSiInput(v, prefix: false)} $unit',
};

List<List<String>> _inputRows(ProjectDto p) {
  final t = p.thermal;
  return [
    ['Projektname', p.name],
    ['Topologie', topologyLabel(p.study.topology)],
    for (final f in studyFields[p.study.topology]!)
      if (f.key == 'buck.iRipple' && p.study.buck?.l != null) ...[
        ['L (Vorgabe)', formatSi(p.study.buck!.l!, 'H')],
        [
          '${f.label}, aus L',
          f.get(p.study).isNaN ? '–' : _value(f.get(p.study), f.unit),
        ],
      ] else
        [f.label, _value(f.get(p.study), f.unit, prefix: f.prefix)],
    if (p.study.buck?.inductor case final i?) ...[
      ['Drossel: L', i.l == null ? 'nicht angegeben' : formatSi(i.l!, 'H')],
      [
        'Drossel: V_e, A_e, N',
        '${formatSi(i.vE, 'm³')}, ${formatSi(i.aE, 'm²')}, ${i.turns}',
      ],
      [
        'Drossel: Kernmaterial',
        switch (i.core.kind) {
          CoreMaterialKind.library_ => '${i.core.material} (Bibliothek)',
          CoreMaterialKind.steinmetz =>
            'Steinmetz k = ${formatSi(i.core.k ?? 0, 'W/m³')}, α = ${i.core.alpha}, β = ${i.core.beta}',
        },
      ],
      ['Drossel: R_dc,20', formatSi(i.winding.rDc20, 'Ω')],
      ['Drossel: F_R(f)', acFactorSummary(i.winding.acFactor)],
      [
        'Drossel: R_th',
        '${formatSi(i.thermal.rTh, 'K/W')} zur '
            '${i.thermal.reference == ThermalReferenceDto.ambient ? 'Umgebung' : 'Kühlkörper'}',
      ],
    ],
    ..._thermalRows(t),
  ];
}

List<List<String>> _thermalRows(ThermalDto t) {
  final shared = t.kind == ThermalKind.sharedHeatsink;
  return [
    ['Kühlung', shared ? 'Gemeinsamer Kühlkörper' : 'Je Bauteil'],
    ['T_amb', formatCelsius(t.tAmbient)],
    if (t.rSinkAmbient case final r?)
      ['R_th,sa (Kühlkörper → Umgebung)', formatSi(r, 'K/W')],
    for (final d in t.devices) ...[
      ['${d.part_}: ${shared ? 'R_th,cs' : 'R_th,ca'}', formatSi(d.rTh, 'K/W')],
      [
        '${d.part_}: Z_th,jc',
        switch (d.junctionCase) {
          null => 'aus der Bibliothek',
          final jc => switch (jc.network) {
            ThermalNetwork.foster =>
              'eigenes Foster-Modell (${jc.foster.length} Glieder)',
            ThermalNetwork.cauer =>
              'eigenes Cauer-Modell (${jc.cauer.length} Glieder)',
          },
        },
      ],
    ],
  ];
}

String _kindLabel(DeviceKind k) => switch (k) {
  DeviceKind.mosfet => 'MOSFET',
  DeviceKind.igbt => 'IGBT',
  DeviceKind.diode => 'Diode',
};

/// Library text (id, description, technology) and origin (example marker or datasheet
/// citation, AGENTS.md rule 9) of [part].
(String, String) _partSource(PartDto part, List<ComponentInfo> components) {
  ComponentInfo? info;
  for (final c in components) {
    if (c.id == part.libraryId && c.kind == part.kind) info = c;
  }
  final origin = info == null
      ? (isExamplePart(part.libraryId)
            ? examplePartMarker
            : 'nicht in der Bibliothek')
      : info.isExample || isExamplePart(part.libraryId)
      ? examplePartMarker
      : switch (info.datasheet) {
          final d? => datasheetCitation(d),
          null => 'Bibliothek (ohne Datenblattangabe)',
        };
  final lib = info == null
      ? part.libraryId
      : '${part.libraryId}\n${info.description} (${info.technology})';
  return (lib, origin);
}

List<List<String>> _partRows(ReportData data) {
  final roles = {for (final d in data.balance.devices) d.id: roleLabel(d.role)};
  return [
    for (final part in data.project.parts)
      () {
        final (lib, origin) = _partSource(part, data.components);
        return [
          part.id,
          roles[part.id] ?? '–',
          _kindLabel(part.kind),
          lib,
          origin,
        ];
      }(),
  ];
}

String _w(double v) => formatSi(v, 'W');

pw.Widget _totals(LossBalance b) {
  pw.Widget item(String label, String value) => pw.Column(
    crossAxisAlignment: pw.CrossAxisAlignment.start,
    children: [
      _text(label, size: 8, color: PdfColors.grey700),
      _text(value, size: 14, bold: true),
    ],
  );
  return pw.Wrap(
    spacing: 32,
    runSpacing: 8,
    children: [
      item('Gesamtverluste', _w(b.totalW)),
      if (b.tSink case final t?) item('Kühlkörper T_sink', formatCelsius(t)),
      item(
        'Wirkungsgrad',
        b.efficiency == null ? '–' : formatPercent(b.efficiency!),
      ),
    ],
  );
}

pw.Widget _balanceTable(LossBalance b) => _table(
  ['Bauteil', 'Leitend', 'Schalten', 'Recovery', 'Gesamt', 'T_j', 'Anteil'],
  [
    for (final d in b.devices)
      [
        '${roleLabel(d.role)} (${d.id})',
        _w(d.conductionW),
        _w(d.switchingW),
        _w(d.reverseRecoveryW),
        _w(d.totalW),
        formatCelsius(d.tJ),
        formatPercent(displayShare(d.totalW, b.totalW)),
      ],
    ['Summe', '', '', '', _w(b.totalW), '', ''],
  ],
  numericFrom: 1,
);

pw.Widget _inductorTable(InductorLoss i, double total) => pw.Column(
  crossAxisAlignment: pw.CrossAxisAlignment.start,
  children: [
    _table(
      ['Speicherdrossel', 'Kern', 'Wicklung', 'Gesamt', 'T_Wicklung', 'Anteil'],
      [
        [
          'Drossel',
          _w(i.coreW),
          _w(i.windingW),
          _w(i.totalW),
          formatCelsius(i.tWinding),
          formatPercent(displayShare(i.totalW, total)),
        ],
      ],
      numericFrom: 1,
    ),
    if (i.windingExtrapolated)
      _text(
        'Warnung: F_R-Tabelle außerhalb ihres Frequenzbereichs genutzt; '
        '${_w(i.windingExtrapolatedW)} der Wicklungsverluste sind eine Untergrenze.',
        size: 8,
        color: PdfColors.red800,
      ),
  ],
);

pw.Widget _legendItem(String label, PdfColor color) => pw.Row(
  mainAxisSize: pw.MainAxisSize.min,
  children: [
    pw.Container(width: 8, height: 8, color: color),
    pw.SizedBox(width: 3),
    _text(label, size: 8),
  ],
);

/// Stacked bar per device: conduction, switching, reverse recovery; total at the end.
pw.Widget _bars(LossBalance b) {
  const barWidth = 300.0;
  final maxTotal = b.devices.fold<double>(0, (m, d) => math.max(m, d.totalW));
  if (!(maxTotal > 0)) return pw.SizedBox();
  return pw.Column(
    crossAxisAlignment: pw.CrossAxisAlignment.start,
    children: [
      for (final d in b.devices)
        pw.Padding(
          padding: const pw.EdgeInsets.symmetric(vertical: 2),
          child: pw.Row(
            children: [
              pw.SizedBox(width: 90, child: _text(roleLabel(d.role), size: 8)),
              for (final (i, v) in [
                d.conductionW,
                d.switchingW,
                d.reverseRecoveryW,
              ].indexed)
                if (v > 0)
                  pw.Container(
                    width: barWidth * v / maxTotal,
                    height: 12,
                    color: _componentColors[i],
                  ),
              pw.SizedBox(width: 4),
              _text(_w(d.totalW), size: 8),
            ],
          ),
        ),
      pw.SizedBox(height: 4),
      pw.Wrap(
        spacing: 12,
        children: [
          for (final (i, l) in [
            'Leitend',
            'Schalten',
            'Reverse Recovery',
          ].indexed)
            _legendItem(l, _componentColors[i]),
        ],
      ),
    ],
  );
}

/// About five evenly spaced round values (1, 2, 5 × 10^k) that cover [lo, hi].
List<double> niceTicks(double lo, double hi) {
  if (!lo.isFinite || !hi.isFinite) return const [0, 1];
  if (hi <= lo) {
    final d = lo == 0 ? 1.0 : lo.abs() * 0.1;
    lo -= d;
    hi += d;
  }
  final raw = (hi - lo) / 4;
  final mag = math.pow(10, (math.log(raw) / math.ln10).floor()).toDouble();
  final step = [1, 2, 5, 10].map((f) => f * mag).firstWhere((s) => s >= raw);
  final start = (lo / step).floor(), end = (hi / step).ceil();
  return [
    for (var i = start; i <= end; i++)
      double.parse((i * step).toStringAsPrecision(12)),
  ];
}

typedef _Series = ({String label, PdfColor color, List<double> y});

List<pw.Widget> _sweep(ReportSweep s) {
  final points = s.points;
  final ok = [
    for (final p in points)
      if (p.balance != null) p,
  ];
  final failed = points.length - ok.length;
  final xLabel = s.param.unit.isEmpty
      ? s.param.label
      : '${s.param.label} [${s.param.unit}]';
  if (points.length < 2 || ok.isEmpty) {
    return [
      _heading('Parameter-Sweep'),
      _text('Sweep über $xLabel: kein darstellbares Ergebnis.'),
    ];
  }
  List<double> ys(double? Function(LossBalance) f) => [
    for (final p in points)
      (p.balance == null ? null : f(p.balance!)) ?? double.nan,
  ];
  double? byId(LossBalance b, String id, double Function(DeviceLoss) f) {
    for (final d in b.devices) {
      if (d.id == id) return f(d);
    }
    return null;
  }

  final devices = ok.first.balance!.devices;
  final x = [for (final p in points) p.value];
  return [
    _heading('Parameter-Sweep'),
    _text(
      'Sweep über $xLabel von ${s.param.format(x.first)} bis '
      '${s.param.format(x.last)}, ${points.length} Punkte'
      '${failed > 0 ? ', davon $failed nicht berechenbar (Lücken)' : ''}.',
      size: 9,
    ),
    pw.SizedBox(height: 8),
    _plot('Verluste [W]', xLabel, s.param.format, (v) => _w(v), x, [
      (label: 'Gesamt', color: PdfColors.black, y: ys((b) => b.totalW)),
      for (final (i, d) in devices.indexed)
        (
          label: roleLabel(d.role),
          color: _palette[i % _palette.length],
          y: ys((b) => byId(b, d.id, (e) => e.totalW)),
        ),
    ], includeZero: true),
    pw.SizedBox(height: 12),
    _plot(
      'Sperrschichttemperatur T_j [°C]',
      xLabel,
      s.param.format,
      formatCelsius,
      x,
      [
        for (final (i, d) in devices.indexed)
          (
            label: roleLabel(d.role),
            color: _palette[i % _palette.length],
            y: ys((b) => byId(b, d.id, (e) => e.tJ)),
          ),
      ],
    ),
  ];
}

pw.Widget _plot(
  String title,
  String xLabel,
  String Function(double) fx,
  String Function(double) fy,
  List<double> x,
  List<_Series> series, {
  bool includeZero = false,
}) {
  final finite = [
    for (final s in series)
      for (final v in s.y)
        if (v.isFinite) v,
  ];
  var lo = finite.reduce(math.min), hi = finite.reduce(math.max);
  if (includeZero) {
    lo = math.min(lo, 0);
    hi = math.max(hi, 0);
  }
  final xTicks = niceTicks(x.first, x.last);
  final yTicks = niceTicks(lo, hi);
  final datasets = <pw.Dataset>[];
  for (final s in series) {
    // A failed point (NaN) splits the curve; only the first segment carries the legend.
    var segment = <pw.PointChartValue>[];
    var legend = true;
    void flush() {
      if (segment.isEmpty) return;
      datasets.add(
        pw.LineDataSet(
          data: segment,
          legend: legend ? s.label : null,
          color: s.color,
          lineWidth: 1.2,
          drawPoints: segment.length == 1,
          pointSize: 1.5,
        ),
      );
      legend = false;
      segment = [];
    }

    for (var k = 0; k < x.length; k++) {
      if (s.y[k].isFinite) {
        segment.add(pw.PointChartValue(x[k], s.y[k]));
      } else {
        flush();
      }
    }
    flush();
  }
  const axisStyle = pw.TextStyle(fontSize: 7);
  // A Container keeps title, chart and axis label on one page.
  return pw.Container(
    child: pw.Column(
      crossAxisAlignment: pw.CrossAxisAlignment.start,
      children: [
        _text(title, size: 10, bold: true),
        pw.SizedBox(height: 4),
        pw.SizedBox(
          height: 190,
          child: pw.Chart(
            grid: pw.CartesianGrid(
              xAxis: pw.FixedAxis(
                xTicks,
                format: (v) => fx(v.toDouble()),
                textStyle: axisStyle,
                divisions: true,
                divisionsColor: PdfColors.grey300,
              ),
              yAxis: pw.FixedAxis(
                yTicks,
                format: (v) => fy(v.toDouble()),
                textStyle: axisStyle,
                divisions: true,
                divisionsColor: PdfColors.grey300,
              ),
            ),
            datasets: datasets,
            overlay: pw.ChartLegend(
              position: pw.Alignment.topRight,
              textStyle: axisStyle,
              decoration: const pw.BoxDecoration(color: PdfColors.white),
            ),
          ),
        ),
        pw.SizedBox(height: 2),
        pw.Center(child: _text(xLabel, size: 8)),
      ],
    ),
  );
}

// ---------------------------------------------------------------------------------------------
// Own circuits (topology `circuit`)
// ---------------------------------------------------------------------------------------------

/// Builds the PDF report of an own-circuit project: schematic and analysis settings, library
/// parts with their source, thermal setup, device losses with junction temperatures, average
/// power per element and the last sweep. Same rules as [buildReportPdf]: every number comes
/// from Rust; Dart only sums the device losses for display.
Future<Uint8List> buildCircuitReportPdf(
  CircuitReportData data, {
  ReportFonts? fonts,
  bool compress = true,
}) async {
  final f = fonts ?? await ReportFonts.load();
  final p = data.project;
  final c = p.study.circuit;
  final doc = pw.Document(
    compress: compress,
    title: 'Jouleon-Bericht: ${p.name}',
    creator: 'Jouleon ${data.version}',
  );
  doc.addPage(
    _page(
      f,
      (ctx) => [
        _text(p.name, size: 20, bold: true),
        pw.SizedBox(height: 4),
        _text(
          'Schaltungsbericht · ${formatReportDate(data.date)} · '
          'Jouleon ${data.version}',
          size: 9,
          color: PdfColors.grey700,
        ),
        if (c != null) ...[
          _heading('Schaltung'),
          _table(['Größe', 'Wert'], _circuitRows(data, c), numericFrom: 1),
          if (_circuitPartRows(data, c) case final rows
              when rows.isNotEmpty) ...[
            _heading('Bauteile'),
            _table(
              ['Symbol', 'Typ', 'Bibliotheksteil', 'Herkunft'],
              rows,
              numericFrom: 99,
            ),
            _heading('Thermik'),
            _table(
              ['Größe', 'Wert'],
              c.junctionTemperature == null
                  ? _thermalRows(p.thermal)
                  : [
                      [
                        'Sperrschichttemperatur',
                        'fest ${formatCelsius(c.junctionTemperature!)} '
                            '(ohne thermische Kopplung)',
                      ],
                    ],
              numericFrom: 1,
            ),
          ],
        ],
        if (data.devices.isNotEmpty) ...[
          _heading('Bauteilverluste'),
          _circuitDeviceSummary(data),
          pw.SizedBox(height: 6),
          _circuitDeviceTable(data.devices),
        ],
        _heading('Mittlere Leistung je Element'),
        _text(
          'Mittelung über ${formatSi(data.windowStart, 's')} bis '
          '${formatSi(data.windowEnd, 's')}; Quellen liefern '
          '${_w(data.pSourcesW)} (negative Werte: abgegebene Leistung).',
          size: 9,
        ),
        pw.SizedBox(height: 6),
        _table(
          ['Element', 'P'],
          [
            for (final e in data.elementPower) [e.element, _w(e.pW)],
          ],
          numericFrom: 1,
        ),
        if (data.sweep case final s?) ..._circuitSweep(s),
      ],
    ),
  );
  return doc.save();
}

List<List<String>> _circuitRows(CircuitReportData data, CircuitStudyDto c) {
  final a = c.analysis;
  final transient = a.analysis == SchematicAnalysis.transient;
  final elements = c.schematic.symbols
      .where(
        (s) => !const {
          SchematicSymbolKind.ground,
          SchematicSymbolKind.netLabel,
          SchematicSymbolKind.probe,
        }.contains(s.kind),
      )
      .length;
  return [
    ['Projektname', data.project.name],
    ['Topologie', 'Eigene Schaltung'],
    if (c.schematic.title.trim().isNotEmpty) ['Schaltplan', c.schematic.title],
    ['Bauelemente', '$elements'],
    ['Analyse', analysisName(a.analysis)],
    if (transient) ['Endzeit', formatSi(a.tStop, 's')],
    ['Max. Schritt', formatSi(a.hMax, 's')],
    [
      transient ? 'Mittelungsperiode' : 'Periode',
      a.period == null ? 'automatisch' : formatSi(a.period!, 's'),
    ],
    if (transient) ['Start im DC-Arbeitspunkt', a.dcStart ? 'ja' : 'nein'],
  ];
}

String _symbolKindLabel(SchematicSymbolKind k) => switch (k) {
  SchematicSymbolKind.mosfet => 'MOSFET',
  SchematicSymbolKind.igbt => 'IGBT',
  SchematicSymbolKind.diode => 'Diode',
  _ => k.name,
};

List<List<String>> _circuitPartRows(CircuitReportData data, CircuitStudyDto c) {
  final parts = {for (final x in data.project.parts) x.id: x};
  return [
    for (final s in c.schematic.symbols)
      if (s.part_.isNotEmpty)
        () {
          final part = parts[s.part_];
          if (part == null) {
            return [s.name, _symbolKindLabel(s.kind), s.part_, '–'];
          }
          final (lib, origin) = _partSource(part, data.components);
          return [s.name, _symbolKindLabel(s.kind), lib, origin];
        }(),
  ];
}

double _deviceTotal(CircuitDeviceDto d) =>
    d.conductionW + d.switchingW + d.reverseRecoveryW;

pw.Widget _circuitDeviceSummary(CircuitReportData data) {
  final sum = data.devices.fold<double>(0, (a, d) => a + _deviceTotal(d));
  return _text(
    [
      'Summe ${_w(sum)}',
      if (data.tAmbient case final t?) 'T_amb ${formatCelsius(t)}',
      if (data.tSink case final t?) 'Kühlkörper ${formatCelsius(t)}',
      if (data.thermalIterations > 0)
        '${data.thermalIterations} thermische Iterationen',
    ].join(' · '),
    size: 9,
  );
}

pw.Widget _circuitDeviceTable(List<CircuitDeviceDto> devices) {
  final sum = devices.fold<double>(0, (a, d) => a + _deviceTotal(d));
  return _table(
    [
      'Bauteil',
      'Bibliothek',
      'Durchlass',
      'Schalten',
      'Recovery',
      'Summe',
      'T_j',
    ],
    [
      for (final d in devices)
        [
          d.name,
          d.libraryId,
          _w(d.conductionW),
          _w(d.switchingW),
          _w(d.reverseRecoveryW),
          _w(_deviceTotal(d)),
          formatCelsius(d.tJ),
        ],
      ['Summe', '', '', '', '', _w(sum), ''],
    ],
    numericFrom: 2,
  );
}

List<pw.Widget> _circuitSweep(CircuitReportSweep s) {
  final points = [...s.result.points]
    ..sort((a, b) => a.value.compareTo(b.value));
  final failed = points.where((p) => p.error != null).length;
  final xLabel = s.unit.isEmpty ? s.label : '${s.label} [${s.unit}]';
  String fx(double v) => _value(v, s.unit);
  final names = <String>{
    for (final p in points)
      for (final d in p.devices) d.name,
  }.toList();
  double? dev(
    CircuitSweepPointDto p,
    String n,
    double Function(CircuitDeviceDto) f,
  ) {
    for (final d in p.devices) {
      if (d.name == n) return f(d);
    }
    return null;
  }

  double? lossSum(CircuitSweepPointDto p) => p.error != null
      ? null
      : p.devices.fold<double>(0, (a, d) => a + _deviceTotal(d));
  List<double> ys(double? Function(CircuitSweepPointDto) f) => [
    for (final p in points) f(p) ?? double.nan,
  ];
  final x = [for (final p in points) p.value];
  final canPlot =
      points.length >= 2 &&
      x.first < x.last &&
      failed < points.length &&
      names.isNotEmpty;
  return [
    _heading('Parameter-Sweep'),
    _text(
      points.isEmpty
          ? 'Sweep über $xLabel: keine Punkte.'
          : 'Sweep über $xLabel von ${fx(x.first)} bis ${fx(x.last)}, '
                '${points.length} Punkte'
                '${failed > 0 ? ', davon $failed nicht berechenbar (Lücken)' : ''}.',
      size: 9,
    ),
    if (canPlot) ...[
      pw.SizedBox(height: 8),
      _plot('Bauteilverluste [W]', xLabel, fx, _w, x, [
        (label: 'Summe', color: PdfColors.black, y: ys(lossSum)),
        for (final (i, n) in names.indexed)
          (
            label: n,
            color: _palette[i % _palette.length],
            y: ys((p) => dev(p, n, _deviceTotal)),
          ),
      ], includeZero: true),
      pw.SizedBox(height: 12),
      _plot('Sperrschichttemperatur T_j [°C]', xLabel, fx, formatCelsius, x, [
        for (final (i, n) in names.indexed)
          (
            label: n,
            color: _palette[i % _palette.length],
            y: ys((p) => dev(p, n, (d) => d.tJ)),
          ),
      ]),
    ],
    pw.SizedBox(height: 8),
    _table(
      [s.label, 'P_Quellen', 'P_Bauteile', for (final n in names) 'T_j $n'],
      [
        for (final p in points)
          [
            fx(p.value),
            if (p.error != null) ...[
              'nicht berechenbar',
              '',
              for (final _ in names) '',
            ] else ...[
              _w(p.pSourcesW),
              _w(lossSum(p)!),
              for (final n in names)
                switch (dev(p, n, (d) => d.tJ)) {
                  final t? => formatCelsius(t),
                  null => '–',
                },
            ],
          ],
      ],
      numericFrom: 0,
    ),
  ];
}
