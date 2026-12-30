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
import '../../rust/passive_loss.dart';
import '../../rust/schematic.dart';
import '../project/inductor_form.dart' show acFactorSummary;
import '../schematic/circuit_controller.dart';
import '../schematic/schematic_texts.dart' show analysisName;
import '../project/passive_losses.dart' show passiveSaturation;
import '../project/project_edit.dart';
import '../project/template_registry.dart';
import '../results/recovery.dart';
import '../results/results_format.dart';
import '../../messages.dart';
import 'report_data.dart';
import '../../../l10n/l10n.dart';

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

/// One table of the report on the screen (`report_view.dart`): the rows are those of the PDF.
typedef ReportSection = ({
  String heading,
  List<String> header,
  List<List<String>> rows,
});

/// Inputs, parts and losses of [data] for the preview.
List<ReportSection> reportSections(ReportData data) {
  final l = currentL10n;
  final b = data.balance;
  return [
    (
      heading: l.reportSectionInputs,
      header: [l.reportColumnQuantity, l.reportColumnValue],
      rows: _inputRows(data),
    ),
    (
      heading: l.reportSectionParts,
      header: [
        l.reportColumnRole,
        l.reportColumnType,
        l.reportColumnLibraryPart,
        l.reportColumnOrigin,
      ],
      rows: _partRows(data),
    ),
    (
      heading: l.reportSectionLossBalance,
      header: [l.reportColumnRole, 'P', 'T_j'],
      rows: [
        for (final d in b.devices)
          [
            resultDeviceLabel(data.project, d.id),
            _w(d.totalW),
            formatCelsius(d.tJ),
          ],
        if (b.inductor case final i?)
          [l.shellReportInductor, _w(i.totalW), formatCelsius(i.tWinding)],
        if (b.capacitor case final c? when c.esrW > 0)
          [l.reportCapacitorTitle, _w(c.esrW), ''],
        [l.resultsTotalLoss, _w(b.totalW), ''],
      ],
    ),
  ];
}

/// Circuit, parts and powers of [data] for the preview.
List<ReportSection> circuitReportSections(CircuitReportData data) {
  final l = currentL10n;
  final c = data.project.study.circuit;
  return [
    if (c != null) ...[
      (
        heading: l.reportSectionCircuit,
        header: [l.reportColumnQuantity, l.reportColumnValue],
        rows: _circuitRows(data, c),
      ),
      if (_circuitPartRows(data, c) case final rows when rows.isNotEmpty)
        (
          heading: l.reportSectionParts,
          header: [
            l.reportColumnSymbol,
            l.reportColumnType,
            l.reportColumnLibraryPart,
            l.reportColumnOrigin,
          ],
          rows: rows,
        ),
    ],
    if (data.passives.isNotEmpty)
      (
        heading: l.passiveLossTitle,
        header: _passiveHeader(),
        rows: _passiveRows(data.passives),
      ),
    (
      heading: l.reportSectionElementPower,
      header: [l.reportColumnElement, 'P'],
      rows: [
        for (final e in data.elementPower) [e.element, _w(e.pW)],
      ],
    ),
  ];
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
    title: currentL10n.reportPdfTitle(p.name),
    creator: 'Jouleon ${data.version}',
  );
  final warnings = localizedBalanceWarnings(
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
          currentL10n.reportLossHeader(
            formatReportDate(data.date),
            data.version,
          ),
          size: 9,
          color: PdfColors.grey700,
        ),
        _heading(currentL10n.reportSectionInputs),
        _table(
          [currentL10n.reportColumnQuantity, currentL10n.reportColumnValue],
          _inputRows(data),
          numericFrom: 1,
        ),
        _heading(currentL10n.reportSectionParts),
        _table(
          [
            currentL10n.reportColumnRole,
            currentL10n.reportColumnType,
            currentL10n.reportColumnLibraryPart,
            currentL10n.reportColumnOrigin,
          ],
          _partRows(data),
          numericFrom: 99,
          columnWidths: _partColumnWidths,
        ),
        _heading(currentL10n.reportSectionLossBalance),
        _totals(data.balance),
        if (warnings.isNotEmpty) _warnings(warnings),
        pw.SizedBox(height: 10),
        _balanceTable(data.balance),
        ..._recoveryNote(data.balance.devices.map((d) => d.recovery)),
        if (data.balance.inductor case final i?) ...[
          pw.SizedBox(height: 8),
          _inductorTable(i, data.balance.totalW),
        ],
        if (data.balance.capacitor case final c?) ...[
          pw.SizedBox(height: 8),
          _capacitorTable(c, data.balance.totalW),
        ],
        pw.SizedBox(height: 12),
        _bars(data.balance),
        if (data.sweep case final s?) ..._sweep(s, data.mode),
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
      currentL10n.reportPageFooter(ctx.pageNumber, ctx.pagesCount),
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
      _text(currentL10n.reportWarningsTitle, size: 9, bold: true),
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

/// The note on the recovery column below a loss table, if one of its [places] needs it.
List<pw.Widget> _recoveryNote(Iterable<RecoveryPlace> places) => [
  if (needsRecoveryNote(places))
    pw.Padding(
      padding: const pw.EdgeInsets.only(top: 4),
      child: _text(
        currentL10n.resultsRecoveryNote,
        size: 8,
        color: PdfColors.grey700,
      ),
    ),
];

pw.Widget _heading(String s) => pw.Padding(
  padding: const pw.EdgeInsets.only(top: 16, bottom: 6),
  child: _text(s, size: 14, bold: true),
);

/// Column widths of the parts tables (role or symbol, type, library part, source). The automatic
/// widths follow the longest text: next to a datasheet source the type column got narrower than
/// one word, and "MOSFET" was broken into single letters.
const _partColumnWidths = <int, pw.TableColumnWidth>{
  0: pw.FlexColumnWidth(1.7),
  1: pw.FlexColumnWidth(1.1),
  2: pw.FlexColumnWidth(2.2),
  3: pw.FlexColumnWidth(5.5),
};

pw.Widget _table(
  List<String> header,
  List<List<String>> rows, {
  required int numericFrom,
  Map<int, pw.TableColumnWidth>? columnWidths,
}) => pw.TableHelper.fromTextArray(
  columnWidths: columnWidths,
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

List<List<String>> _inputRows(ReportData data) {
  final ReportData(project: p, :mode) = data;
  final t = p.thermal;
  return [
    [currentL10n.reportRowProjectName, p.name],
    [currentL10n.reportRowTopology, topologyLabel(p.study.topology)],
    [currentL10n.resultsStatsMode, simulationModeLabel(mode)],
    ..._templateInputRows(p),
    for (final f in studyFields[p.study.topology]!)
      if (f.key == 'buck.iRipple' && p.study.buck?.l != null) ...[
        [currentL10n.reportRowInductanceGiven, formatSi(p.study.buck!.l!, 'H')],
        [
          currentL10n.reportRowRippleFromL(f.label),
          f.get(p.study).isNaN ? '–' : _value(f.get(p.study), f.unit),
        ],
      ] else
        [f.label, _value(f.get(p.study), f.unit, prefix: f.prefix)],
    // A file can keep both from an earlier topology; they count only with a capacitor.
    if (data.balance.capacitor != null) ...[
      if (data.cOut case final c?)
        [currentL10n.simulationCOutLabel, formatSi(c, 'F')],
      if (data.esr case final r?)
        [currentL10n.simulationEsrLabel, formatSi(r, 'Ω')],
    ],
    if (p.study.inductor case final i?) ...[
      [
        currentL10n.reportRowInductorL,
        i.l == null ? currentL10n.reportInductorLNotGiven : formatSi(i.l!, 'H'),
      ],
      [
        currentL10n.reportRowInductorCoreSize,
        '${formatSi(i.vE, 'm³')}, ${formatSi(i.aE, 'm²')}, ${i.turns}',
      ],
      [
        currentL10n.reportRowInductorCoreMaterial,
        switch (i.core.kind) {
          CoreMaterialKind.library_ => currentL10n.reportCoreLibrary(
            i.core.material ?? '',
          ),
          CoreMaterialKind.steinmetz => currentL10n.reportCoreSteinmetz(
            formatSi(i.core.k ?? 0, 'W/m³'),
            formatSiInput(i.core.alpha ?? 0, prefix: false),
            formatSiInput(i.core.beta ?? 0, prefix: false),
          ),
        },
      ],
      [currentL10n.reportRowInductorRdc, formatSi(i.winding.rDc20, 'Ω')],
      [currentL10n.reportRowInductorFr, acFactorSummary(i.winding.acFactor)],
      [
        currentL10n.reportRowInductorRth,
        i.thermal.reference == ThermalReferenceDto.ambient
            ? currentL10n.reportInductorRthToAmbient(
                formatSi(i.thermal.rTh, 'K/W'),
              )
            : currentL10n.reportInductorRthToHeatsink(
                formatSi(i.thermal.rTh, 'K/W'),
              ),
      ],
    ],
    ..._thermalRows(p, t),
  ];
}

/// The operating point of a v2.3.0 template study: label and value of every registry input
/// (and the chosen value of every enum input), in registry order.
List<List<String>> _templateInputRows(ProjectDto p) {
  final t = p.study.template;
  if (t == null) return const [];
  final info = templateInfoOf(p.study.topology);
  if (info == null) return const [];
  return [
    for (final prm in info.parameters)
      if (prm.choices.isNotEmpty)
        [
          templateText(prm.labelKey),
          templateText(
            prm.choices
                .firstWhere(
                  (c) => c.key == (t.choiceOf(prm.key) ?? prm.defaultChoice),
                  orElse: () => prm.choices.first,
                )
                .labelKey,
          ),
        ]
      else if (t.valueOf(prm.key) case final v?)
        [
          templateText(prm.labelKey),
          _value(v, templateUnit(prm), prefix: templateUnitTakesPrefix(prm)),
        ],
  ];
}

/// Cooling rows of [t], the devices named like the part pickers name them
/// ([partPlacementLabel]; the placement id for an own circuit).
List<List<String>> _thermalRows(ProjectDto p, ThermalDto t) {
  final shared = t.kind == ThermalKind.sharedHeatsink;
  String name(String id) => partPlacementLabel(p, id) ?? id;
  return [
    [
      currentL10n.reportRowCooling,
      shared
          ? currentL10n.reportCoolingShared
          : currentL10n.reportCoolingPerPart,
    ],
    ['T_amb', formatCelsius(t.tAmbient)],
    if (t.rSinkAmbient case final r?)
      [currentL10n.reportRowSinkResistance, formatSi(r, 'K/W')],
    for (final d in t.devices) ...[
      [
        '${name(d.part_)}: ${shared ? 'R_th,cs' : 'R_th,ca'}',
        formatSi(d.rTh, 'K/W'),
      ],
      [
        '${name(d.part_)}: Z_th,jc',
        switch (d.junctionCase) {
          null => currentL10n.reportZthFromLibrary,
          final jc => switch (jc.network) {
            ThermalNetwork.foster => currentL10n.reportZthFoster(
              jc.foster.length,
            ),
            ThermalNetwork.cauer => currentL10n.reportZthCauer(jc.cauer.length),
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
  DeviceKind.thyristor => 'Thyristor',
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
            : currentL10n.reportOriginNotInLibrary)
      : info.isExample || isExamplePart(part.libraryId)
      ? examplePartMarker
      : switch (info.datasheet) {
          final d? => datasheetCitation(d),
          null => currentL10n.reportOriginNoDatasheet,
        };
  final lib = info == null
      ? part.libraryId
      : '${part.libraryId}\n${info.description} (${info.technology})';
  return (lib, origin);
}

/// One row per part placement: its role as the part pickers name it ([partPlacementLabel],
/// else the role of the loss balance), class, library part and origin. The placement id is
/// internal and stays out of the report (#346).
List<List<String>> _partRows(ReportData data) {
  final roles = {for (final d in data.balance.devices) d.id: roleLabel(d.role)};
  return [
    for (final part in data.project.parts)
      () {
        final (lib, origin) = _partSource(part, data.components);
        return [
          partPlacementLabel(data.project, part.id) ??
              roles[part.id] ??
              part.id,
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
      item(currentL10n.reportTotalLoss, _w(b.totalW)),
      if (b.tSink case final t?)
        item(currentL10n.reportHeatSinkTemperature, formatCelsius(t)),
      item(
        currentL10n.reportEfficiency,
        b.efficiency == null ? '–' : formatPercent(b.efficiency!),
      ),
    ],
  );
}

pw.Widget _balanceTable(LossBalance b) => _table(
  [
    currentL10n.reportTablePart,
    currentL10n.reportTableConduction,
    currentL10n.reportTableSwitching,
    currentL10n.reportTableRecovery,
    currentL10n.reportTableTotal,
    'T_j',
    currentL10n.reportTableShare,
  ],
  [
    for (final d in b.devices)
      [
        '${roleLabel(d.role)} (${d.libraryId})',
        _w(d.conductionW),
        _w(d.switchingW),
        recoveryText(d.recovery, () => _w(d.reverseRecoveryW)),
        _w(d.totalW),
        formatCelsius(d.tJ),
        formatPercent(displayShare(d.totalW, b.totalW)),
      ],
    // The clamp of a flyback or push-pull is a loss of its own: its row makes the rows add up.
    if (b.clampW != null)
      [
        currentL10n.reportTableClamp,
        '',
        '',
        '',
        _w(b.clampW!),
        '',
        formatPercent(displayShare(b.clampW!, b.totalW)),
      ],
    [currentL10n.reportTableSum, '', '', '', _w(b.totalW), '', ''],
  ],
  numericFrom: 1,
);

pw.Widget _inductorTable(InductorLoss i, double total) => pw.Column(
  crossAxisAlignment: pw.CrossAxisAlignment.start,
  children: [
    _table(
      [
        currentL10n.reportInductorTitle,
        currentL10n.reportInductorCore,
        currentL10n.reportInductorWinding,
        currentL10n.reportTableTotal,
        currentL10n.reportInductorWindingTemperature,
        currentL10n.reportTableShare,
      ],
      [
        [
          currentL10n.reportInductorRow,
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
        currentL10n.reportInductorExtrapolated(_w(i.windingExtrapolatedW)),
        size: 8,
        color: PdfColors.red800,
      ),
  ],
);

/// Current, ESR loss and ripple voltage of the output capacitor.
pw.Widget _capacitorTable(CapacitorLoss c, double total) => _table(
  [
    currentL10n.reportCapacitorTitle,
    currentL10n.resultsCapacitorCurrent,
    currentL10n.resultsCapacitorEsrLoss,
    currentL10n.resultsCapacitorRipple,
    currentL10n.reportTableShare,
  ],
  [
    [
      '',
      formatSi(c.iRms, 'A'),
      _w(c.esrW),
      c.vRipple == null ? '–' : formatSi(c.vRipple!, 'V'),
      formatPercent(displayShare(c.esrW, total)),
    ],
  ],
  numericFrom: 1,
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
            currentL10n.reportTableConduction,
            currentL10n.reportTableSwitching,
            currentL10n.reportBarsReverseRecovery,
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

List<pw.Widget> _sweep(ReportSweep s, SimulationModeDto mode) {
  // The sweep is always analytic; said where the balance above is not.
  final heading = mode == SimulationModeDto.analytic
      ? currentL10n.reportSectionSweep
      : currentL10n.resultsSweepTitleAnalytic;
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
    return [_heading(heading), _text(currentL10n.reportSweepNoResult(xLabel))];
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
    _heading(heading),
    _text(
      failed > 0
          ? currentL10n.reportSweepSummaryFailed(
              xLabel,
              s.param.format(x.first),
              s.param.format(x.last),
              points.length,
              failed,
            )
          : currentL10n.reportSweepSummary(
              xLabel,
              s.param.format(x.first),
              s.param.format(x.last),
              points.length,
            ),
      size: 9,
    ),
    pw.SizedBox(height: 8),
    _plot(
      currentL10n.reportPlotLosses,
      xLabel,
      s.param.format,
      (v) => _w(v),
      x,
      [
        (
          label: currentL10n.reportSeriesTotal,
          color: PdfColors.black,
          y: ys((b) => b.totalW),
        ),
        for (final (i, d) in devices.indexed)
          (
            label: roleLabel(d.role),
            color: _palette[i % _palette.length],
            y: ys((b) => byId(b, d.id, (e) => e.totalW)),
          ),
      ],
      includeZero: true,
    ),
    pw.SizedBox(height: 12),
    _plot(
      currentL10n.reportPlotJunctionTemperature,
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
    title: currentL10n.reportPdfTitle(p.name),
    creator: 'Jouleon ${data.version}',
  );
  doc.addPage(
    _page(
      f,
      (ctx) => [
        _text(p.name, size: 20, bold: true),
        pw.SizedBox(height: 4),
        _text(
          currentL10n.reportCircuitHeader(
            formatReportDate(data.date),
            data.version,
          ),
          size: 9,
          color: PdfColors.grey700,
        ),
        if (c != null) ...[
          _heading(currentL10n.reportSectionCircuit),
          _table(
            [currentL10n.reportColumnQuantity, currentL10n.reportColumnValue],
            _circuitRows(data, c),
            numericFrom: 1,
          ),
          if (_circuitPartRows(data, c) case final rows
              when rows.isNotEmpty) ...[
            _heading(currentL10n.reportSectionParts),
            _table(
              [
                currentL10n.reportColumnSymbol,
                currentL10n.reportColumnType,
                currentL10n.reportColumnLibraryPart,
                currentL10n.reportColumnOrigin,
              ],
              rows,
              numericFrom: 99,
              columnWidths: _partColumnWidths,
            ),
            _heading(currentL10n.reportSectionThermal),
            _table(
              [currentL10n.reportColumnQuantity, currentL10n.reportColumnValue],
              c.junctionTemperature == null
                  ? _thermalRows(p, p.thermal)
                  : [
                      [
                        currentL10n.reportJunctionTemperatureFixed,
                        currentL10n.reportJunctionTemperatureFixedValue(
                          formatCelsius(c.junctionTemperature!),
                        ),
                      ],
                    ],
              numericFrom: 1,
            ),
          ],
        ],
        if (data.devices.isNotEmpty) ...[
          _heading(currentL10n.reportSectionDeviceLosses),
          _circuitDeviceSummary(data),
          pw.SizedBox(height: 6),
          _circuitDeviceTable(data.devices),
          ..._recoveryNote(data.devices.map((d) => d.recovery)),
        ],
        if (data.passives.isNotEmpty) ...[
          _heading(currentL10n.passiveLossTitle),
          _table(_passiveHeader(), _passiveRows(data.passives), numericFrom: 1),
          for (final p in data.passives)
            if (p.saturates || p.nearlySaturates)
              _text(passiveSaturation(p), size: 9),
          if (data.pPassivesOutsideW > 0)
            _text(
              currentL10n.passiveOutside(_w(data.pPassivesOutsideW)),
              size: 9,
            ),
        ],
        _heading(currentL10n.reportSectionElementPower),
        _text(
          currentL10n.reportElementPowerNote(
            formatSi(data.windowStart, 's'),
            formatSi(data.windowEnd, 's'),
            _w(data.pSourcesW),
          ),
          size: 9,
        ),
        pw.SizedBox(height: 6),
        _table(
          [currentL10n.reportColumnElement, 'P'],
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
    [currentL10n.reportRowProjectName, data.project.name],
    [currentL10n.reportRowTopology, currentL10n.reportRowCustomCircuit],
    if (c.schematic.title.trim().isNotEmpty)
      [currentL10n.reportRowSchematic, c.schematic.title],
    [currentL10n.reportRowElements, '$elements'],
    [currentL10n.reportRowAnalysis, analysisName(a.analysis)],
    if (transient) [currentL10n.reportRowStopTime, formatSi(a.tStop, 's')],
    [currentL10n.reportRowMaxStep, formatSi(a.hMax, 's')],
    [
      transient
          ? currentL10n.reportRowAveragingPeriod
          : currentL10n.reportRowPeriod,
      a.period == null
          ? currentL10n.reportPeriodAutomatic
          : formatSi(a.period!, 's'),
    ],
    if (transient)
      [
        currentL10n.reportRowDcStart,
        a.dcStart ? currentL10n.reportYes : currentL10n.reportNo,
      ],
    ..._controllerRows(a),
  ];
}

/// The controller of the circuit: without it the curves of a closed loop cannot be explained.
List<List<String>> _controllerRows(SchematicSimDto a) {
  if (a.controllerJson == null) return const [];
  final c = CircuitController.parse(a.controllerJson!);
  String time(double? t) =>
      t == null ? currentL10n.reportPeriodAutomatic : formatSi(t, 's');
  return [
    [
      currentL10n.reportRowController,
      c.enabled ? currentL10n.reportYes : currentL10n.reportNo,
    ],
    if (c.enabled) ...[
      [currentL10n.reportRowControllerSample, time(c.tSample)],
      [currentL10n.reportRowControllerDelay, time(c.tDelay)],
      if (c.parameters.isNotEmpty)
        [
          currentL10n.reportRowControllerParameters,
          c.parameters
              .map((p) => '${p.name} = ${formatSi(p.value, '').trim()}')
              .join(', '),
        ],
    ],
  ];
}

String _symbolKindLabel(SchematicSymbolKind k) => switch (k) {
  SchematicSymbolKind.mosfet => 'MOSFET',
  SchematicSymbolKind.igbt => 'IGBT',
  SchematicSymbolKind.diode => 'Diode',
  SchematicSymbolKind.thyristor => 'Thyristor',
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
      currentL10n.reportDeviceSummarySum(_w(sum)),
      if (data.tAmbient case final t?) 'T_amb ${formatCelsius(t)}',
      if (data.tSink case final t?)
        currentL10n.reportDeviceSummarySink(formatCelsius(t)),
      if (data.thermalIterations > 0)
        currentL10n.reportDeviceSummaryIterations(data.thermalIterations),
      if (data.thermalNodes.isNotEmpty)
        currentL10n.projectThermalNodes(
          [for (final n in data.thermalNodes) '${n.name} ${formatCelsius(n.t)}']
              .join(', '),
        ),
    ].join(' · '),
    size: 9,
  );
}

pw.Widget _circuitDeviceTable(List<CircuitDeviceDto> devices) {
  final sum = devices.fold<double>(0, (a, d) => a + _deviceTotal(d));
  final overTime = devices.any((d) => d.tJPeak != null);
  return _table(
    [
      currentL10n.reportTablePart,
      currentL10n.reportColumnLibrary,
      currentL10n.reportColumnOnState,
      currentL10n.reportTableSwitching,
      currentL10n.reportTableRecovery,
      currentL10n.reportTableSum,
      if (overTime) ...[
        currentL10n.projectDevicesColumnTjMean,
        currentL10n.projectDevicesColumnTjPeak,
      ] else
        'T_j',
    ],
    [
      for (final d in devices)
        [
          d.name,
          d.libraryId,
          _w(d.conductionW),
          _w(d.switchingW),
          recoveryText(d.recovery, () => _w(d.reverseRecoveryW)),
          _w(_deviceTotal(d)),
          formatCelsius(d.tJ),
          if (overTime)
            switch (d.tJPeak) {
              null => '–',
              final t => formatCelsius(t),
            },
        ],
      [
        currentL10n.reportTableSum,
        '',
        '',
        '',
        '',
        _w(sum),
        '',
        if (overTime) '',
      ],
    ],
    numericFrom: 2,
  );
}

List<String> _passiveHeader() => [
  currentL10n.reportTablePart,
  currentL10n.passiveColWinding,
  currentL10n.passiveColCore,
  'ESR',
  currentL10n.reportTableSum,
  currentL10n.passiveColCurrent,
  currentL10n.passiveColTemperature,
];

List<List<String>> _passiveRows(List<PassiveLossDto> passives) => [
  for (final p in passives)
    [
      p.symbol,
      _w(p.windingW),
      _w(p.coreW),
      _w(p.esrW),
      _w(p.totalW),
      formatSi(p.iRms, 'A', digits: 3),
      switch (p.t) {
        null => '–',
        final t => formatCelsius(t),
      },
    ],
  [
    currentL10n.reportTableSum,
    '',
    '',
    '',
    _w(passives.fold(0, (a, p) => a + p.totalW)),
    '',
    '',
  ],
];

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
    _heading(currentL10n.reportSectionSweep),
    _text(
      points.isEmpty
          ? currentL10n.reportSweepNoPoints(xLabel)
          : failed > 0
          ? currentL10n.reportSweepSummaryFailed(
              xLabel,
              fx(x.first),
              fx(x.last),
              points.length,
              failed,
            )
          : currentL10n.reportSweepSummary(
              xLabel,
              fx(x.first),
              fx(x.last),
              points.length,
            ),
      size: 9,
    ),
    if (canPlot) ...[
      pw.SizedBox(height: 8),
      _plot(currentL10n.reportPlotDeviceLosses, xLabel, fx, _w, x, [
        (
          label: currentL10n.reportSeriesSum,
          color: PdfColors.black,
          y: ys(lossSum),
        ),
        for (final (i, n) in names.indexed)
          (
            label: n,
            color: _palette[i % _palette.length],
            y: ys((p) => dev(p, n, _deviceTotal)),
          ),
      ], includeZero: true),
      pw.SizedBox(height: 12),
      _plot(
        currentL10n.reportPlotJunctionTemperature,
        xLabel,
        fx,
        formatCelsius,
        x,
        [
          for (final (i, n) in names.indexed)
            (
              label: n,
              color: _palette[i % _palette.length],
              y: ys((p) => dev(p, n, (d) => d.tJ)),
            ),
        ],
      ),
    ],
    pw.SizedBox(height: 8),
    _table(
      [
        s.label,
        currentL10n.reportSweepColumnSources,
        currentL10n.reportSweepColumnParts,
        for (final n in names) 'T_j $n',
      ],
      [
        for (final p in points)
          [
            fx(p.value),
            if (p.error != null) ...[
              currentL10n.reportSweepPointFailed,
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
