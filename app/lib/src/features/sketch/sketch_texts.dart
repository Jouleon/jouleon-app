// Texts of the sketch import in the language of the app: the open questions and the notes on
// recognised converters. The codes and their meaning are Rust's (`jouleon_io::sketch::IssueCode`,
// `jouleon_io::TemplateHintCode`); a code without a text here is shown as Rust wrote it.
import '../../../l10n/l10n.dart';
import '../../rust/api.dart';
import '../../rust/schematic.dart';
import '../../rust/sketch.dart';
import '../../units.dart';
import '../project/template_registry.dart';
import '../schematic/schematic_texts.dart';
import 'sketch_controller.dart';
import 'sketch_model.dart';

/// Name of a part kind; a transformer without a number of windings (the drawing tells it).
String sketchKindName(SchematicSymbolKind? k) => switch (k) {
  null => currentL10n.sketchKindUnknown,
  SchematicSymbolKind.transformer => currentL10n.sketchKindTransformer,
  _ => kindName(k),
};

/// The end of a part of [kind] that has to be known: its first pin.
String firstPinName(SchematicSymbolKind? kind) => switch (kind) {
  SchematicSymbolKind.diode => currentL10n.sketchEndAnode,
  SchematicSymbolKind.mosfet => currentL10n.sketchEndDrain,
  SchematicSymbolKind.igbt => currentL10n.sketchEndCollector,
  SchematicSymbolKind.currentSource => currentL10n.sketchEndArrowTail,
  SchematicSymbolKind.vcvs ||
  SchematicSymbolKind.vccs ||
  SchematicSymbolKind.opAmp => currentL10n.sketchEndOutput,
  _ => currentL10n.sketchEndPlus,
};

/// Text of [issue] for the draft and review in [s].
String issueText(SketchIssueDto issue, SketchState s) {
  final l = currentL10n;
  final name = issue.part_ ?? '';
  final index = s.draft?.parts.indexWhere((p) => p.name == name) ?? -1;
  final part = index < 0 ? null : s.draft!.parts[index];
  final view = s.viewAt(index);
  final written = part?.text ?? '';
  // What the key names behind the code: `M1.drain`, `C1/R1`.
  final detail = issue.key.substring(issue.key.indexOf(':') + 1);
  final join = issue.join;
  String pair(String separator, String Function(String, String) f) {
    final i = detail.indexOf(separator);
    return i < 0
        ? issue.message
        : f(detail.substring(0, i), detail.substring(i + separator.length));
  }

  return switch (issue.code) {
    'unknown_part' => l.sketchIssueUnknownPart(switch (part?.label) {
      null => name,
      // The label of the search on the device (`jouleon_io::sketch::find_parts`).
      'bipolar transistor' => '$name (${l.sketchBipolarTransistor})',
      final label => '$name ($label)',
    }),
    'part_name' => l.sketchIssuePartName(name),
    'unsure' => l.sketchIssueUnsure(name),
    'polarity' when part?.kind == SchematicSymbolKind.transformer =>
      l.sketchIssueDots(name),
    'polarity' => l.sketchIssuePolarity(name, firstPinName(part?.kind)),
    'windings' => l.sketchIssueWindings(name),
    'open_pin' =>
      join == null
          ? l.sketchIssueOpenPin(detail)
          : l.sketchIssueOpenPinPartner(join.a.text, join.b.text),
    'gap' when join != null => l.sketchIssueGap(join.a.text, join.b.text),
    'crossing' =>
      issue.message.contains('not connected')
          ? l.sketchIssueCrossingOpen
          : l.sketchIssueCrossingConnected,
    'shorted_part' => l.sketchIssueShortedPart(name),
    'side_contact' => l.sketchIssueSideContact(name),
    'nets_differ' =>
      join != null
          ? l.sketchIssueNetsDifferRead(join.a.text, join.b.text)
          : pair('=', l.sketchIssueNetsDifferWire),
    'touching_parts' => pair('/', l.sketchIssueTouchingParts),
    'paper_pattern' =>
      issue.level == SketchIssueLevel.question
          ? l.sketchIssuePaperDark
          : l.sketchIssuePaperSquared,
    'small_photo' => l.sketchIssueSmallPhoto,
    'value_unreadable' => l.sketchIssueValueUnreadable(name, written),
    'value_missing' when part?.kind == SchematicSymbolKind.netLabel =>
      l.sketchIssueTerminalName(name),
    'value_missing' => l.sketchIssueValueMissing(name),
    'value_unlikely' when view?.value != null && view?.unit != null =>
      l.sketchIssueValueUnlikely(
        name,
        written,
        formatSiAny(view!.value!, view.unit!, digits: 3),
      ),
    'starting_parameters' => l.sketchIssueStartingParameters(
      _startingParts(s).join(', '),
    ),
    'draft_entry' => l.sketchIssueDraftEntry,
    'no_ground' => l.sketchIssueNoGround,
    'gate_wire' => l.sketchIssueGateWire(name),
    _ => issue.message,
  };
}

/// Names of the devices that have the starting parameters of the editor.
List<String> _startingParts(SketchState s) => [
  for (final (i, p) in (s.draft?.parts ?? const <SketchPartDto>[]).indexed)
    if (s.viewAt(i) case final v?
        when v.valueSource == SketchValueSource.default_ && v.unit == null)
      p.name,
];

/// Text of a difference or note of a recognised converter.
String hintText(TemplateHintDto h) {
  final l = currentL10n;
  final parts = h.parts.join(', ');
  return switch (h.code) {
    'swapped' => l.sketchHintSwapped(parts),
    'diode_for_switch' => l.sketchHintDiodeForSwitch(parts),
    'reversed' => l.sketchHintReversed(parts),
    'source_reversed' => l.sketchHintSourceReversed(parts),
    'dots' => l.sketchHintDots(parts),
    'extra_parts' => l.sketchHintExtraParts(parts),
    'calculated_as_mosfet' => l.sketchHintCalculatedAsMosfet(parts),
    'calculated_as_igbt' => l.sketchHintCalculatedAsIgbt(parts),
    _ => '${h.code}: $parts',
  };
}

/// Names of the inputs [keys] of template [t], as its project form shows them.
String templateInputNames(Topology t, List<String> keys) {
  final base = templateInfoOf(t)?.labelKey.replaceFirst(RegExp(r'\.name$'), '');
  return [
    for (final k in keys)
      switch (templateText('$base.$k')) {
        final text when text == '$base.$k' => k,
        final text => text,
      },
  ].join(', ');
}
