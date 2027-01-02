// The side panel of the sketch import: open questions with their answers, the parts with kind,
// value and direction, and the resulting schematic with the converters it matches.
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:material_ui/material_ui.dart';

import '../../../l10n/l10n.dart';
import '../../rust/schematic.dart';
import '../../rust/sketch.dart';
import '../../units.dart';
import '../project/project_edit.dart' show topologyLabel;
import '../schematic/schematic_api.dart';
import '../schematic/schematic_fields.dart';
import '../schematic/schematic_preview.dart';
import 'sketch_canvas.dart' show netColor;
import 'sketch_controller.dart';
import 'sketch_model.dart';
import '../schematic/schematic_texts.dart' show isThermalKind;
import 'sketch_texts.dart';

/// Part kinds that can be drawn, in palette order: one transformer (the drawing tells the number
/// of windings), no probe, no thermal network.
List<SchematicSymbolKind> sketchKinds(SchematicApi api) => [
  for (final k in api.kinds)
    if (k != SchematicSymbolKind.transformer3 &&
        k != SchematicSymbolKind.transformer4 &&
        k != SchematicSymbolKind.probe &&
        !isThermalKind(k))
      k,
];

/// The open questions, the most important first.
class SketchIssueList extends ConsumerWidget {
  const SketchIssueList({
    super.key,
    required this.onShow,
    required this.onEdit,
  });

  /// Shows the place [at] (photo px) of a question.
  final void Function(Offset at) onShow;

  /// Shows the fields of the selected part.
  final VoidCallback onEdit;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final st = ref.watch(sketchProvider);
    final l = context.l10n;
    final issues = st.review?.issues ?? const <SketchIssueDto>[];
    if (issues.isEmpty) {
      return _Hint(
        !st.hasParts
            ? l.sketchIssuesNoParts
            : st.reviewing
            ? l.sketchReviewing
            : st.review == null
            ? l.sketchReviewFailed
            : l.sketchIssuesNone,
      );
    }
    return ListView.builder(
      key: const Key('sketch.issues'),
      padding: const EdgeInsets.all(8),
      itemCount: issues.length,
      itemBuilder: (context, i) => _IssueCard(
        issue: issues[i],
        state: st,
        onShow: onShow,
        onEdit: onEdit,
      ),
    );
  }
}

class _IssueCard extends ConsumerWidget {
  const _IssueCard({
    required this.issue,
    required this.state,
    required this.onShow,
    required this.onEdit,
  });

  final SketchIssueDto issue;
  final SketchState state;
  final void Function(Offset at) onShow;
  final VoidCallback onEdit;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final l = context.l10n;
    final ctl = ref.read(sketchProvider.notifier);
    final scheme = Theme.of(context).colorScheme;
    final index =
        state.draft?.parts.indexWhere((p) => p.name == issue.part_) ?? -1;
    final part = index < 0 ? null : state.draft!.parts[index];
    void show() {
      if (index >= 0) ctl.selectPart(index);
      if (issue.at case final at?) onShow(at.offset);
    }

    Widget button(String key, String label, VoidCallback on) => TextButton(
      key: Key('sketch.issue.${issue.key}.$key'),
      onPressed: state.reading ? null : on,
      child: Text(label),
    );
    final info = issue.level == SketchIssueLevel.info;
    final actions = <Widget>[
      if (issue.code == 'crossing' && issue.at != null) ...[
        button(
          'connected',
          l.sketchAnswerConnected,
          () => ctl.decideCrossing(issue.at!, connected: true),
        ),
        button(
          'apart',
          l.sketchAnswerApart,
          () => ctl.decideCrossing(issue.at!, connected: false),
        ),
      ] else ...[
        if (issue.join case final j?)
          button('join', l.sketchAnswerJoin, () => ctl.join(j.a, j.b)),
        if (issue.ground case final g?)
          button(
            'ground',
            l.sketchAnswerGround(g.text),
            () => ctl.setGround(g),
          ),
        if (issue.code == 'polarity' &&
            part != null &&
            part.kind != SchematicSymbolKind.transformer)
          SketchSideButtons(
            keyPrefix: 'sketch.issue.${issue.key}',
            selected: null,
            onSelected: (s) =>
                ctl.setPart(index, part.copyWith(firstPin: () => s)),
          )
        // What the fields of the part settle.
        else if (part != null && !info && issue.code != 'side_contact')
          button('edit', l.sketchAnswerEdit, () {
            show();
            onEdit();
          }),
        // A name that is taken or an entry that fits nothing cannot be accepted away.
        if (!info &&
            issue.code != 'part_name' &&
            (issue.code != 'polarity' ||
                part?.kind == SchematicSymbolKind.transformer))
          button('accept', l.sketchAnswerAccept, () => ctl.accept(issue)),
      ],
    ];
    return Card(
      child: InkWell(
        key: Key('sketch.issue.${issue.key}'),
        onTap: show,
        child: Padding(
          padding: const EdgeInsets.all(8),
          child: Row(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Icon(
                switch (issue.level) {
                  SketchIssueLevel.question => Icons.help,
                  SketchIssueLevel.check => Icons.visibility_outlined,
                  SketchIssueLevel.info => Icons.info_outline,
                },
                color: switch (issue.level) {
                  SketchIssueLevel.question => scheme.error,
                  SketchIssueLevel.check => Colors.orange.shade800,
                  SketchIssueLevel.info => scheme.onSurfaceVariant,
                },
                semanticLabel: switch (issue.level) {
                  SketchIssueLevel.question => l.sketchLevelQuestion,
                  SketchIssueLevel.check => l.sketchLevelCheck,
                  SketchIssueLevel.info => l.sketchLevelInfo,
                },
              ),
              const SizedBox(width: 8),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(issueText(issue, state)),
                    if (actions.isNotEmpty)
                      Wrap(
                        spacing: 4,
                        crossAxisAlignment: WrapCrossAlignment.center,
                        children: actions,
                      ),
                  ],
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }
}

/// Four arrows for the side of a part box.
class SketchSideButtons extends StatelessWidget {
  const SketchSideButtons({
    super.key,
    required this.keyPrefix,
    required this.selected,
    required this.onSelected,
  });

  final String keyPrefix;
  final SketchSide? selected;
  final void Function(SketchSide side) onSelected;

  @override
  Widget build(BuildContext context) {
    final l = context.l10n;
    return Row(
      mainAxisSize: MainAxisSize.min,
      children: [
        for (final (side, icon, text) in [
          (SketchSide.top, Icons.arrow_upward, l.sketchSideTop),
          (SketchSide.right, Icons.arrow_forward, l.sketchSideRight),
          (SketchSide.bottom, Icons.arrow_downward, l.sketchSideBottom),
          (SketchSide.left, Icons.arrow_back, l.sketchSideLeft),
        ])
          IconButton(
            key: Key('$keyPrefix.${side.name}'),
            isSelected: side == selected,
            tooltip: text,
            icon: Icon(icon),
            style: IconButton.styleFrom(
              backgroundColor: side == selected
                  ? Theme.of(context).colorScheme.secondaryContainer
                  : null,
            ),
            onPressed: () => onSelected(side),
          ),
      ],
    );
  }
}

/// The parts of the draft; the selected one can be edited.
class SketchPartList extends ConsumerWidget {
  const SketchPartList({super.key, required this.onShow});

  final void Function(Offset at) onShow;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final st = ref.watch(sketchProvider);
    final parts = st.draft?.parts ?? const <SketchPartDto>[];
    if (parts.isEmpty) return _Hint(context.l10n.sketchPartsEmpty);
    final ctl = ref.read(sketchProvider.notifier);
    Widget tile(int i, {required bool selected}) {
      final p = parts[i];
      return ListTile(
        key: Key('sketch.part.$i'),
        dense: true,
        leading: p.kind == null
            ? const Icon(Icons.help_outline, size: 32)
            : SchematicSymbolIcon(kind: p.kind!),
        title: Text(p.name),
        subtitle: Text(
          [
            sketchKindName(p.kind),
            ?_valueText(context, p, st.viewAt(i)),
          ].join(' · '),
        ),
        trailing: Icon(selected ? Icons.close : Icons.chevron_right),
        onTap: () {
          ctl.selectPart(selected ? null : i);
          if (!selected) onShow(p.area.rect.center);
        },
      );
    }

    // The selected part alone: it is found at once, whatever was tapped in the photo.
    if (st.selectedPart case final i? when i < parts.length) {
      return ListView(
        key: const Key('sketch.parts.selected'),
        padding: const EdgeInsets.fromLTRB(8, 8, 8, 16),
        children: [
          tile(i, selected: true),
          Padding(
            padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 8),
            child: SketchPartForm(key: ValueKey('sketch.form.$i'), index: i),
          ),
        ],
      );
    }
    return ListView.builder(
      key: const Key('sketch.parts'),
      padding: const EdgeInsets.all(8),
      itemCount: parts.length,
      itemBuilder: (context, i) => tile(i, selected: false),
    );
  }

  static String? _valueText(
    BuildContext context,
    SketchPartDto p,
    SketchPartViewDto? v,
  ) {
    if (v == null) return null;
    if (v.valueSource == SketchValueSource.default_ && v.value != null) {
      return context.l10n.sketchValueDefault;
    }
    final (value, unit) = (v.value, v.unit);
    if (value == null || unit == null) return p.text;
    return formatSiAny(value, unit, digits: 3);
  }
}

/// Fields of part [index].
class SketchPartForm extends ConsumerWidget {
  const SketchPartForm({super.key, required this.index});

  final int index;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final l = context.l10n;
    final st = ref.watch(sketchProvider);
    final part = st.draft?.parts.elementAtOrNull(index);
    if (part == null) return const SizedBox.shrink();
    final view = st.viewAt(index);
    final ctl = ref.read(sketchProvider.notifier);
    final transformer = part.kind == SchematicSymbolKind.transformer;
    final unit = view?.unit;
    void set(SketchPartDto p) => ctl.setPart(index, p);
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      spacing: 8,
      children: [
        DropdownButtonFormField<SchematicSymbolKind?>(
          key: ValueKey('sketch.kind.${part.kind?.name}'),
          initialValue: part.kind,
          isExpanded: true,
          decoration: InputDecoration(isDense: true, labelText: l.sketchKind),
          items: [
            if (part.kind == null)
              DropdownMenuItem(child: Text(l.sketchKindUnknown)),
            for (final k in sketchKinds(ref.read(schematicApiProvider)))
              DropdownMenuItem(value: k, child: Text(sketchKindName(k))),
          ],
          onChanged: st.reading
              ? null
              : (k) {
                  if (k == null || k == part.kind) return;
                  // What was read for another kind no longer holds.
                  set(
                    part.copyWith(
                      kind: () => k,
                      value: () => null,
                      confidence: () => null,
                      firstPin: hasDirection(k) ? null : () => null,
                      dotsReversed: const [],
                    ),
                  );
                },
        ),
        _CommitField(
          key: const Key('sketch.name'),
          label: l.sketchName,
          text: part.name,
          onCommit: (t) => ctl.renamePart(index, t),
        ),
        if (part.kind != SchematicSymbolKind.ground)
          _CommitField(
            key: const Key('sketch.text'),
            label: part.kind == SchematicSymbolKind.netLabel
                ? l.sketchNetName
                : l.sketchWritten,
            text: part.text ?? '',
            onCommit: (t) => set(
              part.copyWith(
                text: () => t.trim().isEmpty ? null : t.trim(),
                value: () => null,
              ),
            ),
          ),
        if (unit != null && view?.valueSource != null && !transformer)
          SiField(
            key: const Key('sketch.value'),
            label: l.sketchValue,
            unit: unit,
            optional: true,
            value: view!.valueSource == SketchValueSource.default_
                ? null
                : view.value,
            onCommit: (v) => set(part.copyWith(value: () => v)),
            onInvalid: (invalid) => ctl.invalidInput = invalid,
          ),
        if (hasDirection(part.kind)) ...[
          Text(l.sketchEndSide(firstPinName(part.kind))),
          SketchSideButtons(
            keyPrefix: 'sketch.side',
            selected: part.firstPin,
            onSelected: (s) => set(part.copyWith(firstPin: () => s)),
          ),
        ],
        if (transformer && view != null) ...[
          Text(l.sketchDots),
          for (var w = 0; w < view.pins.length ~/ 2; w++)
            CheckboxListTile(
              key: Key('sketch.dot.$w'),
              dense: true,
              contentPadding: EdgeInsets.zero,
              title: Text(l.sketchDotReversed(w + 1)),
              value: part.dotsReversed.elementAtOrNull(w) ?? false,
              onChanged: (v) => set(
                part.copyWith(
                  dotsReversed: [
                    for (var k = 0; k < view.pins.length ~/ 2; k++)
                      k == w
                          ? v ?? false
                          : part.dotsReversed.elementAtOrNull(k) ?? false,
                  ],
                ),
              ),
            ),
        ],
        if (view != null) _PinNets(part: part, view: view),
        Align(
          alignment: Alignment.centerLeft,
          child: TextButton.icon(
            key: const Key('sketch.delete'),
            onPressed: st.reading ? null : ctl.deleteSelection,
            icon: const Icon(Icons.delete_outline),
            label: Text(l.sketchDeletePart),
          ),
        ),
      ],
    );
  }
}

/// The net of every pin, with the pins it leads to, and the user's own connections.
class _PinNets extends ConsumerWidget {
  const _PinNets({required this.part, required this.view});

  final SketchPartDto part;
  final SketchPartViewDto view;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final l = context.l10n;
    final st = ref.watch(sketchProvider);
    final nets = st.review?.nets ?? const <SketchNetDto>[];
    final joins = [
      for (final j in st.draft?.joins ?? const <SketchJoinDto>[])
        if (j.a.part_ == part.name || j.b.part_ == part.name) j,
    ];
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        for (final p in view.pins)
          Row(
            children: [
              if (p.net case final net?)
                // The colours are made for the photo; the ring shows the dark ones on a dark panel.
                Container(
                  width: 12,
                  height: 12,
                  decoration: BoxDecoration(
                    color: netColor(net),
                    shape: BoxShape.circle,
                    border: Border.all(
                      color: Theme.of(context).colorScheme.onSurfaceVariant,
                    ),
                  ),
                )
              else
                Icon(
                  Icons.circle_outlined,
                  size: 12,
                  color: Theme.of(context).colorScheme.error,
                ),
              const SizedBox(width: 6),
              Expanded(
                child: Text(
                  '${p.name}: ${_others(l, nets, p)}',
                  style: Theme.of(context).textTheme.bodySmall,
                ),
              ),
            ],
          ),
        for (final j in joins)
          InputChip(
            label: Text(l.sketchJoined(j.a.text, j.b.text)),
            onDeleted: st.reading
                ? null
                : () => ref.read(sketchProvider.notifier).removeJoin(j),
          ),
      ],
    );
  }

  String _others(
    AppLocalizations l,
    List<SketchNetDto> nets,
    SketchPinViewDto p,
  ) {
    final net = p.net == null ? null : nets.elementAtOrNull(p.net!);
    final others = [
      for (final q in net?.pins ?? const <SketchPinDto>[])
        if (q.part_ != part.name || q.pin != p.name) q.text,
    ];
    return others.isEmpty ? l.sketchPinOpen : others.join(', ');
  }
}

/// A text field that commits on Enter and when it loses the focus.
class _CommitField extends StatefulWidget {
  const _CommitField({
    super.key,
    required this.label,
    required this.text,
    required this.onCommit,
  });

  final String label;
  final String text;
  final void Function(String text) onCommit;

  @override
  State<_CommitField> createState() => _CommitFieldState();
}

class _CommitFieldState extends State<_CommitField> {
  late final _text = TextEditingController(text: widget.text);
  final _focus = FocusNode();

  @override
  void initState() {
    super.initState();
    _focus.addListener(() {
      if (!_focus.hasFocus) _commit();
    });
  }

  @override
  void didUpdateWidget(_CommitField old) {
    super.didUpdateWidget(old);
    if (old.text != widget.text) _text.text = widget.text;
  }

  @override
  void dispose() {
    _text.dispose();
    _focus.dispose();
    super.dispose();
  }

  void _commit() {
    if (_text.text != widget.text) widget.onCommit(_text.text);
  }

  @override
  Widget build(BuildContext context) => TextField(
    controller: _text,
    focusNode: _focus,
    decoration: InputDecoration(isDense: true, labelText: widget.label),
    onSubmitted: (_) => _commit(),
  );
}

/// The schematic made of the sketch and the converters it matches.
class SketchResult extends ConsumerWidget {
  const SketchResult({super.key, required this.onTemplate});

  /// Opens the project of a recognised converter.
  final void Function(TemplateMatchDto match) onTemplate;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final l = context.l10n;
    final st = ref.watch(sketchProvider);
    final r = st.review;
    if (r == null) return _Hint(l.sketchPartsEmpty);
    return ListView(
      key: const Key('sketch.result'),
      padding: const EdgeInsets.all(8),
      children: [
        TemplateMatchCards(
          matches: r.templates,
          onOpen: st.reading ? null : onTemplate,
        ),
        Padding(
          padding: const EdgeInsets.symmetric(vertical: 8),
          child: _CommitField(
            key: const Key('sketch.title'),
            label: l.sketchCircuitName,
            text: st.title,
            onCommit: ref.read(sketchProvider.notifier).setTitle,
          ),
        ),
        SizedBox(
          height: 320,
          // Room for the names beside the outermost symbols.
          child: SchematicPreview(
            schematic: r.schematic,
            labels: true,
            margin: 5,
          ),
        ),
      ],
    );
  }
}

/// One card for each converter of [matches]: what fits, what differs, and the way to its project.
class TemplateMatchCards extends StatelessWidget {
  const TemplateMatchCards({super.key, required this.matches, this.onOpen});

  final List<TemplateMatchDto> matches;
  final void Function(TemplateMatchDto match)? onOpen;

  @override
  Widget build(BuildContext context) {
    final l = context.l10n;
    final theme = Theme.of(context);
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        for (final m in matches)
          Card(
            key: Key('sketch.template.${m.topology.name}'),
            child: Padding(
              padding: const EdgeInsets.all(12),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                spacing: 4,
                children: [
                  Text(
                    m.differences.isEmpty
                        ? l.sketchTemplateFound(topologyLabel(m.topology))
                        : l.sketchTemplateNear(topologyLabel(m.topology)),
                    style: theme.textTheme.titleSmall,
                  ),
                  for (final h in [...m.differences, ...m.notes])
                    Text(hintText(h)),
                  if (m.differences.isEmpty) ...[
                    if (m.leftOut.isNotEmpty)
                      Text(l.sketchTemplateLeftOut(m.leftOut.join(', '))),
                    if (m.missing.isNotEmpty)
                      Text(
                        l.sketchTemplateMissing(
                          templateInputNames(m.topology, m.missing),
                        ),
                      ),
                    if (m.project != null)
                      FilledButton.tonal(
                        key: Key('sketch.template.${m.topology.name}.open'),
                        onPressed: onOpen == null ? null : () => onOpen!(m),
                        child: Text(l.sketchTemplateOpen),
                      ),
                  ],
                ],
              ),
            ),
          ),
      ],
    );
  }
}

class _Hint extends StatelessWidget {
  const _Hint(this.text);

  final String text;

  @override
  Widget build(BuildContext context) => Center(
    child: Padding(
      padding: const EdgeInsets.all(24),
      child: Text(text, textAlign: TextAlign.center),
    ),
  );
}
