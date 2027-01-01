// "Geometry" tab of the field page: the free-geometry editor (materials with B-H curves,
// shapes, multi-shape conductors, planar or axisymmetric model, boundary conditions on shapes
// or segments, live preview, inline validation by Rust, JSON save/load, DXF import), the
// F2/L(I)/F3/F4/F6 solve of the model with its field map, the F5 transient run, and the Gmsh
// `.msh` import (mesh preview, regions and 1D groups, F4, F2 or F6 with a setup per region).
//
// The preview only draws the entered outlines; meshing, validation and every result come from
// jouleon-fem2d through jouleon-ffi.
import 'dart:math' as math;
import 'dart:typed_data';
import 'dart:ui' as ui;

import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:material_ui/material_ui.dart';

import '../encyclopedia/encyclopedia.dart';
import '../encyclopedia/book_button.dart';
import '../encyclopedia/calculation_articles.dart';
import '../../device_limits.dart';
import '../../messages.dart';
import '../../rust/api.dart';
import '../../rust/stray.dart';
import '../../units.dart';
import '../../widgets/colormap.dart';
import '../../widgets/field_3d_view.dart';
import '../../widgets/field_width.dart';
import '../../widgets/line_plot.dart';
import '../../widgets/outline_page.dart';
import 'field_page.dart';
import 'field_probe.dart';
import 'geometry_controller.dart';
import 'geometry_model.dart';
import 'long_list.dart';
import 'stray_field.dart';
import 'transient_tab.dart';
import '../../../l10n/l10n.dart';

/// The "Geometry" tab.
class GeometryTab extends ConsumerWidget {
  const GeometryTab({super.key});

  @override
  Widget build(BuildContext context, WidgetRef ref) => fieldTabLayout(
    context,
    inputs: const [_FilesSection(), ..._modelInputs],
    results: const [_PreviewAndCheck(), SizedBox(height: 24), ..._solve],
    // One column: the preview comes first, so that a model shows without scrolling.
    stacked: const [
      _FilesSection(),
      SizedBox(height: 20),
      _PreviewAndCheck(headingLevel: 2),
      ..._modelInputs,
      Divider(height: 48),
      ..._solve,
    ],
  );

  static const _modelInputs = [
    _MaterialsSection(),
    _ShapesSection(),
    _ConductorsSection(),
    _ModelSection(),
  ];

  static const _solve = [
    _SolveSection(),
    _CustomStray(),
    Divider(height: 48),
    _TransientSection(),
    Divider(height: 48),
    _GmshSection(),
  ];
}

// ---------------------------------------------------------------------------------------------
// Inputs
// ---------------------------------------------------------------------------------------------

/// The invalid text of input [key] is gone with its widget, so its error must not block the
/// calculation any more. After the frame, because providers must not change while widgets are built.
void _withdrawError(
  String key,
  void Function(String key, bool hasError) report,
) => WidgetsBinding.instance.addPostFrameCallback((_) => report(key, false));

/// Text field for an optional number with SI prefixes (empty: `null`, i.e. solver default).
class _OptionalNumber extends StatefulWidget {
  const _OptionalNumber({
    required this.fieldKey,
    required this.label,
    required this.unit,
    required this.value,
    required this.onChanged,
    required this.onError,
    this.prefix = true,
  });

  final String fieldKey, label, unit;
  final double? value;
  final ValueChanged<double?> onChanged;
  final void Function(String key, bool hasError) onError;
  final bool prefix;

  @override
  State<_OptionalNumber> createState() => _OptionalNumberState();
}

class _OptionalNumberState extends State<_OptionalNumber> {
  late final _c = TextEditingController(
    text: widget.value == null
        ? ''
        : formatInput(widget.value!, widget.unit, prefix: widget.prefix),
  );
  String? _error;

  @override
  void dispose() {
    if (_error != null) _withdrawError(widget.fieldKey, widget.onError);
    _c.dispose();
    super.dispose();
  }

  void _changed(String text) {
    final t = text.trim();
    final v = t.isEmpty ? null : parseInput(t, widget.unit);
    final err = t.isNotEmpty && (v == null || !v.isFinite)
        ? context.l10n.field2dInputNotANumber
        : null;
    setState(() => _error = err);
    widget.onError(widget.fieldKey, err != null);
    if (err == null) widget.onChanged(v);
  }

  @override
  Widget build(BuildContext context) => TextField(
    key: Key('field.${widget.fieldKey}'),
    controller: _c,
    onChanged: _changed,
    decoration: InputDecoration(
      labelText: widget.label,
      suffixText: widget.unit.isEmpty ? null : inputUnit(widget.unit),
      hintText: context.l10n.field2dGeoDefaultHint,
      errorText: _error,
      isDense: true,
    ),
  );
}

/// Plain text input (names) that reports every change.
class _TextInput extends StatefulWidget {
  const _TextInput({
    super.key,
    required this.label,
    required this.value,
    required this.onChanged,
  });

  final String label, value;
  final ValueChanged<String> onChanged;

  @override
  State<_TextInput> createState() => _TextInputState();
}

class _TextInputState extends State<_TextInput> {
  late final _c = TextEditingController(text: widget.value);

  @override
  void dispose() {
    _c.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) => TextField(
    controller: _c,
    onChanged: widget.onChanged,
    decoration: InputDecoration(labelText: widget.label, isDense: true),
  );
}

/// Polygon vertices as text `x, y; x, y; …` in mm ([formatSiPairs] of lengths).
String formatVertices(List<List<double>> v) =>
    formatSiPairs([for (final p in v) (p[0], p[1])], unit: 'm');

/// Parses [formatVertices] text (mm) to vertices in m; `null` if malformed.
List<List<double>>? parseVertices(String text) {
  final pairs = parseSiPairs(text, unit: 'm');
  return pairs == null
      ? null
      : [
          for (final (x, y) in pairs) [x, y],
        ];
}

class _VerticesInput extends StatefulWidget {
  const _VerticesInput({
    required this.fieldKey,
    required this.value,
    required this.onChanged,
    required this.onError,
  });

  final String fieldKey;
  final List<List<double>> value;
  final ValueChanged<List<List<double>>> onChanged;
  final void Function(String key, bool hasError) onError;

  @override
  State<_VerticesInput> createState() => _VerticesInputState();
}

class _VerticesInputState extends State<_VerticesInput> {
  late final _c = TextEditingController(text: formatVertices(widget.value));
  String? _error;

  @override
  void dispose() {
    if (_error != null) _withdrawError(widget.fieldKey, widget.onError);
    _c.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) => TextField(
    key: Key('field.${widget.fieldKey}'),
    controller: _c,
    maxLines: null,
    onChanged: (t) {
      final v = parseVertices(t);
      final err = v == null
          ? context.l10n.field2dGeoVerticesFormat
          : v.length < 3
          ? context.l10n.field2dGeoVerticesMin3
          : null;
      setState(() => _error = err);
      widget.onError(widget.fieldKey, err != null);
      if (err == null) widget.onChanged(v!);
    },
    decoration: InputDecoration(
      labelText: context.l10n.field2dGeoVerticesLabel,
      suffixText: inputUnit('m'),
      errorText: _error,
      isDense: true,
    ),
  );
}

/// New, open, save and the DXF import, with the messages of the last file.
class _FilesSection extends ConsumerWidget {
  const _FilesSection();

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final s = ref.watch(geometryProvider);
    final ctl = ref.read(geometryProvider.notifier);
    final theme = Theme.of(context);
    return Column(
      key: ValueKey(s.generation),
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        WithBook(
          Article.fieldMethod,
          child: OutlineHeading(context.l10n.field2dGeoTitle),
        ),
        const SizedBox(height: 8),
        Wrap(
          spacing: 8,
          runSpacing: 8,
          children: [
            OutlinedButton.icon(
              key: const Key('geo.new'),
              onPressed: ctl.newModel,
              icon: const Icon(Icons.note_add_outlined),
              label: Text(context.l10n.field2dGeoNewButton),
            ),
            OutlinedButton.icon(
              key: const Key('geo.open'),
              onPressed: ctl.open,
              icon: const Icon(Icons.folder_open),
              label: Text(context.l10n.field2dGeoOpenButton),
            ),
            OutlinedButton.icon(
              key: const Key('geo.save'),
              onPressed: () async {
                final p = await ctl.saveAs();
                if (p != null && context.mounted) {
                  ScaffoldMessenger.maybeOf(context)?.showSnackBar(
                    SnackBar(
                      content: Text(context.l10n.field2dGeoSavedSnackbar),
                    ),
                  );
                }
              },
              icon: const Icon(Icons.save_outlined),
              label: Text(context.l10n.field2dGeoSaveAsButton),
            ),
          ],
        ),
        const SizedBox(height: 8),
        Wrap(
          spacing: 8,
          runSpacing: 8,
          crossAxisAlignment: WrapCrossAlignment.center,
          children: [
            OutlinedButton.icon(
              key: const Key('geo.dxf'),
              onPressed: ctl.importDxf,
              icon: const Icon(Icons.architecture),
              label: Text(context.l10n.field2dGeoDxfButton),
            ),
            SizedBox(
              width: fieldWidthForLabel(
                context,
                context.l10n.field2dGeoDxfUnitLabel,
                min: 170,
              ),
              child: Tooltip(
                message: context.l10n.field2dGeoDxfUnitTooltip,
                waitDuration: const Duration(milliseconds: 600),
                child: DropdownButtonFormField<double?>(
                  key: const Key('geo.dxfScale'),
                  initialValue: s.dxfScale,
                  isExpanded: true,
                  decoration: InputDecoration(
                    labelText: context.l10n.field2dGeoDxfUnitLabel,
                    isDense: true,
                  ),
                  items: [
                    for (final (label, f) in dxfScales)
                      DropdownMenuItem(
                        value: f,
                        child: Text(label, overflow: TextOverflow.ellipsis),
                      ),
                  ],
                  onChanged: ctl.setDxfScale,
                ),
              ),
            ),
          ],
        ),
        if (s.dxf case final d?)
          Padding(
            padding: const EdgeInsets.only(top: 4),
            child: Text(
              [
                context.l10n.field2dGeoDxfInfo(
                  d.name,
                  d.added.length,
                  formatSi(d.scale, 'm'),
                ),
                if (d.result.openChains > 0)
                  context.l10n.field2dGeoDxfOpenChains(d.result.openChains),
                if (d.result.skipped.isNotEmpty)
                  context.l10n.field2dGeoDxfSkipped(
                    d.result.skipped.join(', '),
                  ),
              ].join(' · '),
              key: const Key('geo.dxfInfo'),
              style: theme.textTheme.bodySmall,
            ),
          ),
        if (s.fileError != null)
          Text(
            s.fileError!,
            key: const Key('geo.fileError'),
            style: TextStyle(color: theme.colorScheme.error),
          ),
        for (final n in s.notes)
          Text(
            context.l10n.field2dGeoNote(n),
            style: theme.textTheme.bodySmall,
          ),
      ],
    );
  }
}

class _MaterialsSection extends ConsumerWidget {
  const _MaterialsSection();

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final s = ref.watch(geometryProvider);
    final ctl = ref.read(geometryProvider.notifier);
    final m = s.model;
    return Column(
      key: ValueKey(s.generation),
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        fieldHeading(context.l10n.field2dGeoMaterialsHeading),
        for (final (i, mat) in m.materials.indexed)
          _MaterialCard(index: i, material: mat),
        Align(
          alignment: Alignment.centerLeft,
          child: TextButton.icon(
            key: const Key('geo.material.add'),
            onPressed: ctl.addMaterial,
            icon: const Icon(Icons.add),
            label: Text(context.l10n.field2dGeoAddMaterialButton),
          ),
        ),
      ],
    );
  }
}

class _ShapesSection extends ConsumerWidget {
  const _ShapesSection();

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final s = ref.watch(geometryProvider);
    final ctl = ref.read(geometryProvider.notifier);
    final shapes = s.model.shapes;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        fieldHeading(
          longListTitle(context.l10n.field2dGeoShapesHeading, shapes.length),
        ),
        LongList(
          // Another file starts with its entries closed again.
          key: ValueKey(('geo.shapes', s.loads)),
          keyPrefix: 'geo.shape',
          ids: [for (final x in shapes) x.id],
          added: s.added,
          mustOpen: (id) =>
              s.hasErrorIn('geo.shape.$id.') ||
              _namesShape(
                s.checkError,
                shapes.firstWhere((x) => x.id == id).name,
              ),
          row: (i) => LongListRow(
            color: switch (shapes[i].material) {
              final m? => materialColor(m),
              null => null,
            },
            title: shapes[i].name,
            detail: [
              _shapeKindLabel(shapes[i].kind),
              shapes[i].material ?? context.l10n.field2dGeoVoid,
            ].join(' · '),
          ),
          onOpen: ctl.select,
          card: (i, onClose) => _ShapeCard(
            key: ValueKey((s.generation, shapes[i].id)),
            shape: shapes[i],
            onClose: onClose,
          ),
        ),
        Wrap(
          spacing: 4,
          children: [
            for (final (k, label, icon) in [
              (
                GeoShapeKind.rectangle,
                context.l10n.field2dGeoShapeRectangle,
                Icons.crop_square,
              ),
              (
                GeoShapeKind.circle,
                context.l10n.field2dGeoShapeCircle,
                Icons.circle_outlined,
              ),
              (
                GeoShapeKind.polygon,
                context.l10n.field2dGeoShapePolygon,
                Icons.pentagon_outlined,
              ),
            ])
              TextButton.icon(
                key: Key('geo.shape.add.${k.name}'),
                onPressed: () => ctl.addShape(k),
                icon: Icon(icon),
                label: Text(context.l10n.field2dGeoAddShapeButton(label)),
              ),
          ],
        ),
      ],
    );
  }
}

class _ConductorsSection extends ConsumerWidget {
  const _ConductorsSection();

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final s = ref.watch(geometryProvider);
    final ctl = ref.read(geometryProvider.notifier);
    final theme = Theme.of(context);
    final m = s.model;
    String detail(GeoConductor c) => [
      c.coilName,
      switch ((m.axisymmetric, c.positive)) {
        (true, true) => '+φ',
        (true, false) => '−φ',
        (false, true) => '+z',
        (false, false) => '−z',
      },
      if (c.turns case final n?) 'N = ${formatSiInput(n, prefix: false)}',
    ].join(' · ');
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        fieldHeading(
          longListTitle(
            context.l10n.field2dGeoConductorsHeading,
            m.conductors.length,
          ),
        ),
        Text(
          context.l10n.field2dGeoConductorsHint,
          style: theme.textTheme.bodySmall,
        ),
        LongList(
          key: ValueKey(('geo.conductors', s.loads)),
          keyPrefix: 'geo.conductor',
          ids: [for (var i = 0; i < m.conductors.length; i++) i],
          names: [for (final c in m.conductors) c.name],
          added: s.added,
          mustOpen: (i) => s.hasErrorIn('geo.conductor.$i.'),
          row: (i) => LongListRow(
            title: m.conductors[i].name,
            detail: detail(m.conductors[i]),
          ),
          card: (i, onClose) => _ConductorCard(
            key: ValueKey((s.generation, i)),
            index: i,
            conductor: m.conductors[i],
            onClose: onClose,
          ),
        ),
        Align(
          alignment: Alignment.centerLeft,
          child: TextButton.icon(
            key: const Key('geo.conductor.add'),
            onPressed: m.shapes.isEmpty ? null : ctl.addConductor,
            icon: const Icon(Icons.add),
            label: Text(context.l10n.field2dGeoAddConductorButton),
          ),
        ),
      ],
    );
  }
}

/// Model kind, mesh, air box and boundary conditions.
class _ModelSection extends ConsumerWidget {
  const _ModelSection();

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final s = ref.watch(geometryProvider);
    final ctl = ref.read(geometryProvider.notifier);
    final theme = Theme.of(context);
    final m = s.model;
    final shapeNames = [for (final x in m.shapes) x.name];
    return Column(
      key: ValueKey(s.generation),
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        fieldHeading(context.l10n.field2dGeoModelHeading),
        SegmentedButton<bool>(
          key: const Key('geo.modelKind'),
          segments: [
            ButtonSegment(
              value: false,
              label: Text(
                context.l10n.field2dGeoPlanar,
                key: const Key('geo.modelKind.planar'),
              ),
            ),
            ButtonSegment(
              value: true,
              label: Text(
                context.l10n.field2dGeoAxisymmetric,
                key: const Key('geo.modelKind.axisymmetric'),
              ),
            ),
          ],
          selected: {m.axisymmetric},
          onSelectionChanged: (v) =>
              ctl.setModel((x) => x.copyWith(axisymmetric: v.single)),
        ),
        const SizedBox(height: 4),
        if (m.axisymmetric)
          Text(
            context.l10n.field2dGeoAxisymmetricHint,
            key: const Key('geo.axisymmetricHint'),
            style: theme.textTheme.bodySmall,
          )
        else
          FieldNumberField(
            fieldKey: 'geo.lengthZ',
            label: context.l10n.field2dGeoDepthLabel,
            unit: 'm',
            value: m.lengthZ,
            onChanged: (v) => ctl.setModel((x) => x.copyWith(lengthZ: v)),
            onError: ctl.setFieldError,
          ),
        FieldNumberField(
          fieldKey: 'geo.fineness',
          label: context.l10n.field2dGeoFinenessLabel,
          unit: '',
          prefix: false,
          value: m.fineness,
          onChanged: (v) => ctl.setModel((x) => x.copyWith(fineness: v)),
          onError: ctl.setFieldError,
        ),
        _OptionalNumber(
          fieldKey: 'geo.maxElementSize',
          label: context.l10n.field2dGeoMaxElementLabel,
          unit: 'm',
          value: m.maxElementSize,
          onChanged: (v) =>
              ctl.setModel((x) => x.copyWith(maxElementSize: () => v)),
          onError: ctl.setFieldError,
        ),
        SwitchListTile(
          key: const Key('geo.airBox'),
          contentPadding: EdgeInsets.zero,
          title: Text(context.l10n.field2dGeoAirBoxTitle),
          value: m.airBox,
          onChanged: (v) => ctl.setModel(
            (x) => x.copyWith(
              airBox: v,
              airMaterial: () =>
                  x.airMaterial ??
                  (x.materials.isEmpty ? null : x.materials.last.name),
            ),
          ),
        ),
        if (m.airBox) ...[
          DropdownButtonFormField<String>(
            key: const Key('geo.airMaterial'),
            initialValue: m.materials.any((x) => x.name == m.airMaterial)
                ? m.airMaterial
                : null,
            isExpanded: true,
            decoration: InputDecoration(
              labelText: context.l10n.field2dGeoAirMaterialLabel,
            ),
            items: [
              for (final x in m.materials)
                DropdownMenuItem(value: x.name, child: Text(x.name)),
            ],
            onChanged: (v) =>
                ctl.setModel((x) => x.copyWith(airMaterial: () => v)),
          ),
          FieldNumberField(
            fieldKey: 'geo.airFactor',
            label: context.l10n.field2dGeoAirFactorLabel,
            unit: '',
            prefix: false,
            value: m.airFactor,
            onChanged: (v) => ctl.setModel((x) => x.copyWith(airFactor: v)),
            onError: ctl.setFieldError,
          ),
        ] else
          DropdownButtonFormField<String?>(
            key: const Key('geo.dirichlet'),
            initialValue: shapeNames.contains(m.dirichletShape)
                ? m.dirichletShape
                : null,
            isExpanded: true,
            decoration: InputDecoration(
              labelText: context.l10n.field2dGeoDirichletLabel,
            ),
            items: [
              DropdownMenuItem(
                value: null,
                child: Text(context.l10n.field2dGeoDirichletNone),
              ),
              for (final n in shapeNames)
                DropdownMenuItem(value: n, child: Text(n)),
            ],
            onChanged: (v) =>
                ctl.setModel((x) => x.copyWith(dirichletShape: () => v)),
          ),
        if (m.airBox)
          Text(
            context.l10n.field2dGeoAirBoxNote,
            style: theme.textTheme.bodySmall,
          ),
        _Boundaries(model: m, shapeNames: shapeNames),
      ],
    );
  }
}

/// A conductor: name, coil, direction, solid or stranded, and its shapes.
class _ConductorCard extends ConsumerWidget {
  const _ConductorCard({
    super.key,
    required this.index,
    required this.conductor,
    this.onClose,
  });

  final int index;
  final GeoConductor conductor;

  /// Shows the conductor as a row of the long list again; `null`: it is always open.
  final VoidCallback? onClose;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final m = ref.watch(geometryProvider.select((s) => s.model));
    final ctl = ref.read(geometryProvider.notifier);
    final c = conductor;
    final k = 'geo.conductor.$index';
    void set(GeoConductor Function(GeoConductor) f) =>
        ctl.updateConductor(index, f);
    final axi = m.axisymmetric;
    return Card(
      key: Key(k),
      margin: const EdgeInsets.symmetric(vertical: 4),
      child: Padding(
        padding: const EdgeInsets.all(8),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          // Room between the rows, so a label does not touch the field above.
          spacing: 12,
          children: [
            Row(
              children: [
                Expanded(
                  child: _TextInput(
                    key: Key('$k.name'),
                    label: context.l10n.field2dGeoNameLabel,
                    value: c.name,
                    onChanged: (v) => set((x) => x.copyWith(name: v)),
                  ),
                ),
                const SizedBox(width: 8),
                Expanded(
                  child: _TextInput(
                    key: Key('$k.coil'),
                    label: context.l10n.field2dGeoCoilLabel,
                    value: c.coil ?? '',
                    onChanged: (v) => set(
                      (x) => x.copyWith(
                        coil: () => v.trim().isEmpty ? null : v.trim(),
                      ),
                    ),
                  ),
                ),
                IconButton(
                  key: Key('$k.delete'),
                  tooltip: context.l10n.field2dGeoDeleteConductorTooltip,
                  onPressed: () => ctl.deleteConductor(index),
                  icon: const Icon(Icons.delete_outline),
                ),
                if (onClose != null) LongListCloseButton(k, onClose!),
              ],
            ),
            const SizedBox(height: 8),
            Wrap(
              spacing: 8,
              runSpacing: 8,
              crossAxisAlignment: WrapCrossAlignment.center,
              children: [
                SegmentedButton<bool>(
                  key: Key('$k.direction'),
                  segments: [
                    ButtonSegment(value: true, label: Text(axi ? '+φ' : '+z')),
                    ButtonSegment(value: false, label: Text(axi ? '−φ' : '−z')),
                  ],
                  selected: {c.positive},
                  onSelectionChanged: (v) =>
                      set((x) => x.copyWith(positive: v.single)),
                ),
                FilterChip(
                  key: Key('$k.stranded'),
                  label: Text(context.l10n.field2dGeoStrandedChip),
                  selected: c.turns != null,
                  onSelected: (v) =>
                      set((x) => x.copyWith(turns: () => v ? 1 : null)),
                ),
                if (c.turns case final n?)
                  SizedBox(
                    width: 110,
                    child: FieldNumberField(
                      fieldKey: '$k.turns',
                      label: 'N',
                      unit: '',
                      prefix: false,
                      value: n,
                      onChanged: (v) => set((x) => x.copyWith(turns: () => v)),
                      onError: ctl.setFieldError,
                    ),
                  ),
              ],
            ),
            const SizedBox(height: 4),
            Text(
              context.l10n.field2dGeoConductorShapesLabel,
              style: Theme.of(context).textTheme.bodySmall,
            ),
            _ConductorShapes(
              keyPrefix: k,
              names: [for (final sh in m.shapes) sh.name],
              chosen: c.shapes,
              onChanged: (v) => set((x) => x.copyWith(shapes: v)),
            ),
          ],
        ),
      ),
    );
  }
}

/// The shapes of a conductor as chips. With many shapes in the model only the chosen ones, and a
/// button that shows the others.
class _ConductorShapes extends StatefulWidget {
  const _ConductorShapes({
    required this.keyPrefix,
    required this.names,
    required this.chosen,
    required this.onChanged,
  });

  final String keyPrefix;
  final List<String> names, chosen;
  final ValueChanged<List<String>> onChanged;

  @override
  State<_ConductorShapes> createState() => _ConductorShapesState();
}

class _ConductorShapesState extends State<_ConductorShapes> {
  bool _all = false;

  @override
  Widget build(BuildContext context) {
    final w = widget;
    final chosen = w.chosen.toSet();
    final many = w.names.length > longListMin;
    return Wrap(
      spacing: 6,
      runSpacing: 4,
      crossAxisAlignment: WrapCrossAlignment.center,
      children: [
        for (final n in w.names)
          if (!many || _all || chosen.contains(n))
            FilterChip(
              key: Key('${w.keyPrefix}.shape.$n'),
              label: Text(n),
              selected: chosen.contains(n),
              onSelected: (v) => w.onChanged(
                v
                    ? [...w.chosen, n]
                    : [
                        for (final x in w.chosen)
                          if (x != n) x,
                      ],
              ),
            ),
        if (many)
          TextButton(
            key: Key('${w.keyPrefix}.shapes.all'),
            onPressed: () => setState(() => _all = !_all),
            child: Text(
              _all
                  ? context.l10n.field2dGeoShowFewer
                  : context.l10n.field2dGeoShowAll(w.names.length),
            ),
          ),
      ],
    );
  }
}

class _MaterialCard extends ConsumerWidget {
  const _MaterialCard({required this.index, required this.material});

  final int index;
  final GeoMaterial material;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final ctl = ref.read(geometryProvider.notifier);
    final k = 'geo.material.$index';
    Widget prop(
      String key,
      String label,
      String unit,
      double? value,
      GeoMaterial Function(GeoMaterial, double?) set, {
      bool prefix = true,
    }) => SizedBox(
      // The empty field shows the hint "Standard" next to the unit; both must fit.
      width: fieldWidthForLabel(
        context,
        '${context.l10n.field2dGeoDefaultHint} $unit',
        min: math.max(140, fieldWidthForLabel(context, label)),
      ),
      child: _OptionalNumber(
        fieldKey: '$k.$key',
        label: label,
        unit: unit,
        value: value,
        prefix: prefix,
        onChanged: (v) => ctl.updateMaterial(index, (x) => set(x, v)),
        onError: ctl.setFieldError,
      ),
    );
    return Card(
      key: Key(k),
      margin: const EdgeInsets.symmetric(vertical: 4),
      child: Padding(
        padding: const EdgeInsets.all(8),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          // Room between the rows, so a label does not touch the field above.
          spacing: 12,
          children: [
            Row(
              children: [
                Expanded(
                  child: _TextInput(
                    key: Key('$k.name'),
                    label: context.l10n.field2dGeoNameLabel,
                    value: material.name,
                    onChanged: (v) =>
                        ctl.updateMaterial(index, (x) => x.copyWith(name: v)),
                  ),
                ),
                IconButton(
                  key: Key('$k.delete'),
                  tooltip: context.l10n.field2dGeoDeleteMaterialTooltip,
                  onPressed: () => ctl.deleteMaterial(index),
                  icon: const Icon(Icons.delete_outline),
                ),
              ],
            ),
            Wrap(
              spacing: 8,
              runSpacing: 16,
              children: [
                prop(
                  'sigma',
                  'σ',
                  'S/m',
                  material.sigma,
                  (x, v) => x.copyWith(sigma: () => v),
                ),
                prop(
                  'muR',
                  'μ_r',
                  '',
                  material.muR,
                  (x, v) => x.copyWith(muR: () => v),
                  prefix: false,
                ),
                prop(
                  'epsR',
                  'ε_r',
                  '',
                  material.epsR,
                  (x, v) => x.copyWith(epsR: () => v),
                  prefix: false,
                ),
                prop(
                  'lambda',
                  'λ',
                  'W/(m·K)',
                  material.lambda,
                  (x, v) => x.copyWith(lambda: () => v),
                  prefix: false,
                ),
                prop(
                  'q',
                  context.l10n.field2dGeoHeatSourceLabel,
                  'W/m³',
                  material.q,
                  (x, v) => x.copyWith(q: () => v),
                ),
              ],
            ),
            _BhCurveEditor(index: index, material: material),
          ],
        ),
      ),
    );
  }
}

/// The B-H curve of a material: a collapsible table of (H, B) rows with add/remove, CSV import
/// and clear. Without a curve the material is linear with μ_r.
class _BhCurveEditor extends ConsumerStatefulWidget {
  const _BhCurveEditor({required this.index, required this.material});

  final int index;
  final GeoMaterial material;

  @override
  ConsumerState<_BhCurveEditor> createState() => _BhCurveEditorState();
}

class _BhCurveEditorState extends ConsumerState<_BhCurveEditor> {
  bool _open = false;

  @override
  Widget build(BuildContext context) {
    final s = ref.watch(geometryProvider);
    final ctl = ref.read(geometryProvider.notifier);
    final theme = Theme.of(context);
    final i = widget.index;
    final k = 'geo.material.$i.bh';
    final curve = widget.material.bhCurve ?? const <BhPoint>[];
    final error = s.bhError?.$1 == i ? s.bhError!.$2 : null;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        Align(
          alignment: Alignment.centerLeft,
          child: TextButton.icon(
            key: Key('$k.toggle'),
            onPressed: () => setState(() => _open = !_open),
            icon: Icon(_open ? Icons.expand_less : Icons.expand_more),
            label: Text(
              curve.isEmpty
                  ? context.l10n.field2dGeoBhLinear
                  : context.l10n.field2dGeoBhPoints(curve.length),
            ),
          ),
        ),
        if (_open) ...[
          KeyedSubtree(
            key: ValueKey(('bh', i, s.bhRevision)),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                for (final (j, p) in curve.indexed)
                  Row(
                    key: Key('$k.$j'),
                    children: [
                      Expanded(
                        child: FieldNumberField(
                          fieldKey: '$k.$j.h',
                          label: 'H',
                          unit: 'A/m',
                          positive: false,
                          value: p.h,
                          onChanged: (v) =>
                              ctl.setBhPoint(i, j, (h: v, b: p.b)),
                          onError: ctl.setFieldError,
                        ),
                      ),
                      const SizedBox(width: 8),
                      Expanded(
                        child: FieldNumberField(
                          fieldKey: '$k.$j.b',
                          label: 'B',
                          unit: 'T',
                          positive: false,
                          value: p.b,
                          onChanged: (v) =>
                              ctl.setBhPoint(i, j, (h: p.h, b: v)),
                          onError: ctl.setFieldError,
                        ),
                      ),
                      IconButton(
                        key: Key('$k.$j.delete'),
                        tooltip: context.l10n.field2dGeoBhDeleteRowTooltip,
                        onPressed: () => ctl.removeBhPoint(i, j),
                        icon: const Icon(Icons.remove_circle_outline),
                      ),
                    ],
                  ),
              ],
            ),
          ),
          Wrap(
            spacing: 4,
            children: [
              TextButton.icon(
                key: Key('$k.add'),
                onPressed: () => ctl.addBhPoint(i),
                icon: const Icon(Icons.add),
                label: Text(context.l10n.field2dGeoBhAddRowButton),
              ),
              TextButton.icon(
                key: Key('$k.csv'),
                onPressed: () => ctl.importBhCsv(i),
                icon: const Icon(Icons.upload_file),
                label: Text(context.l10n.field2dGeoBhCsvButton),
              ),
              TextButton.icon(
                key: Key('$k.clear'),
                onPressed: curve.isEmpty ? null : () => ctl.setBhCurve(i, null),
                icon: const Icon(Icons.clear),
                label: Text(context.l10n.field2dGeoBhClearButton),
              ),
            ],
          ),
          Text(context.l10n.field2dGeoBhHint, style: theme.textTheme.bodySmall),
        ],
        if (error != null)
          Text(
            error,
            key: Key('$k.error'),
            style: TextStyle(color: theme.colorScheme.error),
          ),
      ],
    );
  }
}

String _shapeKindLabel(GeoShapeKind k) => switch (k) {
  GeoShapeKind.rectangle => currentL10n.field2dGeoShapeRectangle,
  GeoShapeKind.circle => currentL10n.field2dGeoShapeCircle,
  GeoShapeKind.polygon => currentL10n.field2dGeoShapePolygon,
};

String _electrodeLabel(GeoElectrode e) => switch (e) {
  GeoElectrode.none => currentL10n.field2dGeoElectrodeNone,
  GeoElectrode.electrode => currentL10n.field2dGeoElectrodeElectrode,
  GeoElectrode.ground => currentL10n.field2dGeoElectrodeGround,
};

/// Whether the message [error] of the model check names shape [name].
bool _namesShape(String? error, String name) =>
    error != null && error.contains("'$name'");

class _ShapeCard extends ConsumerWidget {
  const _ShapeCard({super.key, required this.shape, this.onClose});

  final GeoShape shape;

  /// Shows the shape as a row of the long list again; `null`: it is always open.
  final VoidCallback? onClose;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final s = ref.watch(geometryProvider);
    final ctl = ref.read(geometryProvider.notifier);
    final theme = Theme.of(context);
    final id = shape.id;
    final k = 'geo.shape.$id';
    void set(GeoShape Function(GeoShape) f) => ctl.updateShape(id, f);
    Widget coord(
      String key,
      String label,
      double value,
      GeoShape Function(GeoShape, double) f, {
      bool signed = true,
    }) => SizedBox(
      width: 140,
      child: FieldNumberField(
        fieldKey: '$k.$key',
        label: label,
        unit: 'm',
        value: value,
        signed: signed,
        onChanged: (v) => set((x) => f(x, v)),
        onError: ctl.setFieldError,
      ),
    );
    // Inline: the Rust message of the model check when it names this shape.
    final err = s.checkError;
    final mine = _namesShape(err, shape.name);
    final selected = s.selected == id;
    final conductors = s.model.conductorsOf(shape.name).toList();
    return Card(
      key: Key(k),
      margin: const EdgeInsets.symmetric(vertical: 4),
      shape: selected
          ? RoundedRectangleBorder(
              side: BorderSide(color: theme.colorScheme.primary, width: 2),
              borderRadius: BorderRadius.circular(12),
            )
          : null,
      child: InkWell(
        onTap: () => ctl.select(id),
        child: Padding(
          padding: const EdgeInsets.all(8),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            // Room between the rows, so a label does not touch the field above.
            spacing: 12,
            children: [
              Row(
                children: [
                  Expanded(
                    child: _TextInput(
                      key: Key('$k.name'),
                      label: context.l10n.field2dGeoShapeNameLabel(
                        _shapeKindLabel(shape.kind),
                      ),
                      value: shape.name,
                      onChanged: (v) => set((x) => x.copyWith(name: v)),
                    ),
                  ),
                  IconButton(
                    key: Key('$k.delete'),
                    tooltip: context.l10n.field2dGeoDeleteShapeTooltip,
                    onPressed: () => ctl.deleteShape(id),
                    icon: const Icon(Icons.delete_outline),
                  ),
                  if (onClose != null) LongListCloseButton(k, onClose!),
                ],
              ),
              switch (shape.kind) {
                GeoShapeKind.rectangle => Wrap(
                  spacing: 8,
                  runSpacing: 16,
                  children: [
                    for (final (i, n) in const ['x0', 'y0', 'x1', 'y1'].indexed)
                      coord(
                        n,
                        n,
                        shape.rect[i],
                        (x, v) => x.copyWith(rect: [...x.rect]..[i] = v),
                      ),
                  ],
                ),
                GeoShapeKind.circle => Wrap(
                  spacing: 8,
                  runSpacing: 16,
                  children: [
                    coord(
                      'cx',
                      'x_M',
                      shape.center[0],
                      (x, v) => x.copyWith(center: [v, x.center[1]]),
                    ),
                    coord(
                      'cy',
                      'y_M',
                      shape.center[1],
                      (x, v) => x.copyWith(center: [x.center[0], v]),
                    ),
                    coord(
                      'r',
                      'r',
                      shape.radius,
                      (x, v) => x.copyWith(radius: v),
                      signed: false,
                    ),
                  ],
                ),
                GeoShapeKind.polygon => _VerticesInput(
                  fieldKey: '$k.vertices',
                  value: shape.vertices,
                  onChanged: (v) => set((x) => x.copyWith(vertices: v)),
                  onError: ctl.setFieldError,
                ),
              },
              DropdownButtonFormField<String?>(
                key: Key('$k.material'),
                initialValue:
                    s.model.materials.any((x) => x.name == shape.material)
                    ? shape.material
                    : null,
                isExpanded: true,
                decoration: InputDecoration(
                  labelText: context.l10n.field2dGeoMaterialLabel,
                ),
                items: [
                  DropdownMenuItem(
                    value: null,
                    child: Text(context.l10n.field2dGeoVoid),
                  ),
                  for (final x in s.model.materials)
                    DropdownMenuItem(value: x.name, child: Text(x.name)),
                ],
                onChanged: (v) => set((x) => x.copyWith(material: () => v)),
              ),
              Wrap(
                crossAxisAlignment: WrapCrossAlignment.center,
                spacing: 8,
                children: [
                  FilterChip(
                    key: Key('$k.conductor'),
                    label: Text(context.l10n.field2dGeoConductorChip),
                    selected: conductors.isNotEmpty,
                    onSelected: (v) => ctl.setShapeConductor(shape.name, v),
                  ),
                  if (conductors.isNotEmpty)
                    Text(
                      conductors
                          .map(
                            (c) =>
                                '${c.name} → ${c.coilName} '
                                '(${c.positive ? '+' : '−'})',
                          )
                          .join(', '),
                      key: Key('$k.conductorInfo'),
                      style: theme.textTheme.bodySmall,
                    ),
                ],
              ),
              Row(
                children: [
                  Expanded(
                    child: DropdownButtonFormField<GeoElectrode>(
                      key: Key('$k.electrode'),
                      initialValue: shape.electrode,
                      isExpanded: true,
                      decoration: InputDecoration(
                        labelText: context.l10n.field2dGeoElectrodeLabel,
                      ),
                      items: [
                        for (final e in GeoElectrode.values)
                          DropdownMenuItem(
                            value: e,
                            child: Text(_electrodeLabel(e)),
                          ),
                      ],
                      onChanged: (e) {
                        if (e != null) set((x) => x.copyWith(electrode: e));
                      },
                    ),
                  ),
                  if (shape.electrode == GeoElectrode.electrode) ...[
                    const SizedBox(width: 8),
                    SizedBox(
                      width: 110,
                      child: FieldNumberField(
                        fieldKey: '$k.voltage',
                        label: 'U',
                        unit: 'V',
                        value: shape.voltage,
                        signed: true,
                        onChanged: (v) => set((x) => x.copyWith(voltage: v)),
                        onError: ctl.setFieldError,
                      ),
                    ),
                  ],
                ],
              ),
              if (mine)
                Padding(
                  padding: const EdgeInsets.only(top: 4),
                  child: Text(
                    err!,
                    key: Key('$k.error'),
                    style: TextStyle(color: theme.colorScheme.error),
                  ),
                ),
            ],
          ),
        ),
      ),
    );
  }
}

// ---------------------------------------------------------------------------------------------
// Preview and check
// ---------------------------------------------------------------------------------------------

/// Colour of material [name] in the previews (stable per name).
Color materialColor(String name) {
  const palette = [
    Color(0xFFE69F00),
    Color(0xFF56B4E9),
    Color(0xFF009E73),
    Color(0xFFF0E442),
    Color(0xFF0072B2),
    Color(0xFFD55E00),
    Color(0xFFCC79A7),
  ];
  var h = 0;
  for (final c in name.codeUnits) {
    h = (h * 31 + c) & 0x7fffffff;
  }
  return palette[h % palette.length];
}

/// Bounds of the shapes with the outlines [shapes] (not empty) and the air box of [model] in m.
(Rect, Rect?) _extent(GeoModel model, List<List<Offset>> shapes) {
  var r = Rect.fromPoints(shapes.first.first, shapes.first.first);
  for (final pts in shapes) {
    for (final p in pts) {
      r = r.expandToInclude(Rect.fromPoints(p, p));
    }
  }
  if (!model.airBox) return (r, null);
  final side = math.max(r.width, r.height) * model.airFactor;
  final air = model.axisymmetric
      // Axisymmetric: the box spans r = 0 … centre + side/2 (CustomModel docs).
      ? Rect.fromLTRB(
          0,
          r.center.dy - side / 2,
          math.max(r.center.dx + side / 2, 0),
          r.center.dy + side / 2,
        )
      : Rect.fromCenter(center: r.center, width: side, height: side);
  return (r, air);
}

/// Outline points (m) of [s] for drawing: rectangle corners, circle (64 points), polygon.
List<Offset> shapeOutline(GeoShape s) => switch (s.kind) {
  GeoShapeKind.rectangle => [
    Offset(s.rect[0], s.rect[1]),
    Offset(s.rect[2], s.rect[1]),
    Offset(s.rect[2], s.rect[3]),
    Offset(s.rect[0], s.rect[3]),
  ],
  GeoShapeKind.circle => [
    for (var i = 0; i < 64; i++)
      Offset(
        s.center[0] + s.radius * math.cos(2 * math.pi * i / 64),
        s.center[1] + s.radius * math.sin(2 * math.pi * i / 64),
      ),
  ],
  GeoShapeKind.polygon => [for (final v in s.vertices) Offset(v[0], v[1])],
};

/// Draws the shapes of a model (largest bounding box first, so inner shapes stay visible),
/// coloured by material, voids in the background colour; the selected shape is highlighted.
class GeometryPreviewPainter extends CustomPainter {
  GeometryPreviewPainter(
    this.model,
    this.selected,
    this.outline,
    this.text,
    this.background,
  );

  final GeoModel model;
  final int? selected;
  final Color outline, text, background;

  @override
  void paint(Canvas canvas, Size size) {
    final shapes = [for (final s in model.shapes) (s, shapeOutline(s))]
        .where((e) => e.$2.length >= 2)
        .toList();
    if (shapes.isEmpty) return;
    var (r, air) = _extent(model, [for (final (_, pts) in shapes) pts]);
    if (air != null) r = r.expandToInclude(air);
    final w = math.max(r.width, 1e-12), h = math.max(r.height, 1e-12);
    final k = 0.92 * math.min(size.width / w, size.height / h);
    final o = Offset(
      (size.width - k * w) / 2 - k * r.left,
      (size.height + k * h) / 2 + k * r.top,
    );
    Offset map(Offset p) => Offset(o.dx + k * p.dx, o.dy - k * p.dy);
    if (model.axisymmetric) {
      // The symmetry axis r = 0, dashed.
      final x = map(Offset.zero).dx;
      final axis = Paint()
        ..color = outline
        ..strokeWidth = 1;
      for (var y = 0.0; y < size.height; y += 12) {
        canvas.drawLine(Offset(x, y), Offset(x, y + 6), axis);
      }
    }
    Path path(List<Offset> pts) =>
        Path()..addPolygon(pts.map(map).toList(), true);
    final stroke = Paint()
      ..style = PaintingStyle.stroke
      ..strokeWidth = 1
      ..color = outline;
    if (air != null) {
      final p = path([
        air.topLeft,
        air.topRight,
        air.bottomRight,
        air.bottomLeft,
      ]);
      if (model.airMaterial != null) {
        canvas.drawPath(
          p,
          Paint()
            ..color = materialColor(model.airMaterial!).withValues(alpha: 0.25),
        );
      }
      canvas.drawPath(p, stroke);
    }
    Rect bounds(List<Offset> pts) =>
        pts.skip(1).fold(Rect.fromPoints(pts.first, pts.first), (a, p) {
          return a.expandToInclude(Rect.fromPoints(p, p));
        });
    shapes.sort((a, b) {
      final ra = bounds(a.$2), rb = bounds(b.$2);
      return (rb.width * rb.height).compareTo(ra.width * ra.height);
    });
    for (final (s, pts) in shapes) {
      final p = path(pts);
      // A void (no material) shows the background.
      canvas.drawPath(
        p,
        Paint()
          ..color = s.material == null
              ? background
              : Color.alphaBlend(
                  materialColor(s.material!).withValues(alpha: 0.75),
                  background,
                ),
      );
      canvas.drawPath(
        p,
        s.id == selected
            ? (Paint()
                ..style = PaintingStyle.stroke
                ..strokeWidth = 3
                ..color = text)
            : stroke,
      );
    }
  }

  @override
  bool shouldRepaint(GeometryPreviewPainter old) =>
      !identical(old.model, model) ||
      old.selected != selected ||
      old.outline != outline ||
      old.text != text ||
      old.background != background;
}

class _PreviewAndCheck extends ConsumerWidget {
  const _PreviewAndCheck({this.headingLevel = 1});

  /// 2 where the preview is a part of the model inputs (one column).
  final int headingLevel;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final s = ref.watch(geometryProvider);
    final theme = Theme.of(context);
    final c = s.check;
    final String status;
    if (s.checkError != null) {
      status = context.l10n.field2dGeoStatusInvalid(s.checkError!);
    } else if (c != null) {
      status = context.l10n.field2dGeoStatusValid(
        c.triangles,
        c.vertices,
        c.coils.isEmpty ? '—' : c.coils.join(', '),
        c.electrodes.isEmpty ? '—' : c.electrodes.join(', '),
      );
    } else {
      status = context.l10n.field2dGeoStatusChecking;
    }
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        OutlineHeading(
          context.l10n.field2dGeoPreviewHeading,
          level: headingLevel,
        ),
        const SizedBox(height: 8),
        SizedBox(
          height: 320,
          child: DecoratedBox(
            decoration: BoxDecoration(
              border: Border.all(color: theme.colorScheme.outlineVariant),
            ),
            child: ClipRect(
              child: RepaintBoundary(
                child: CustomPaint(
                  key: const Key('geo.preview'),
                  painter: GeometryPreviewPainter(
                    s.model,
                    s.selected,
                    theme.colorScheme.outline,
                    theme.colorScheme.onSurface,
                    theme.colorScheme.surface,
                  ),
                  child: const SizedBox.expand(),
                ),
              ),
            ),
          ),
        ),
        const SizedBox(height: 4),
        Wrap(
          spacing: 12,
          children: [
            for (final mat in s.model.materials)
              Row(
                mainAxisSize: MainAxisSize.min,
                children: [
                  Container(
                    width: 12,
                    height: 12,
                    color: materialColor(mat.name),
                  ),
                  const SizedBox(width: 4),
                  Text(mat.name, style: theme.textTheme.bodySmall),
                ],
              ),
          ],
        ),
        const SizedBox(height: 8),
        Text(
          status,
          key: Key(s.checkError != null ? 'geo.error' : 'geo.valid'),
          style: s.checkError != null
              ? TextStyle(color: theme.colorScheme.error)
              : theme.textTheme.bodyMedium,
        ),
      ],
    );
  }
}

// ---------------------------------------------------------------------------------------------
// Solve
// ---------------------------------------------------------------------------------------------

/// n×n matrix [v] (row-major) with [names] as rows, values formatted in [unit].
Widget matrixText(String key, List<String> names, List<double> v, String unit) {
  final n = names.length;
  if (n == 0 || v.length != n * n) return const SizedBox.shrink();
  return Column(
    key: Key(key),
    crossAxisAlignment: CrossAxisAlignment.start,
    children: [
      for (var i = 0; i < n; i++)
        Text(
          '${names[i]}: ${[for (var j = 0; j < n; j++) formatSi(v[i * n + j], unit)].join('   ')}',
        ),
    ],
  );
}

class _SolveSection extends ConsumerWidget {
  const _SolveSection();

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final s = ref.watch(geometryProvider);
    final ctl = ref.read(geometryProvider.notifier);
    final theme = Theme.of(context);
    final r = s.result;
    final coils = s.check?.coils ?? const <String>[];
    final axi = s.model.axisymmetric;
    final quantities = customQuantities(s.solveKind, axisymmetric: axi);
    final curve = s.solveKind == CustomSolveKind.inductanceCurve;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        WithBook(
          fieldArticle(s.solveKind),
          child: OutlineHeading(context.l10n.field2dGeoSolveHeading),
        ),
        const SizedBox(height: 8),
        Wrap(
          spacing: 12,
          runSpacing: 8,
          crossAxisAlignment: WrapCrossAlignment.end,
          children: [
            SizedBox(
              width: 260,
              child: DropdownButtonFormField<CustomSolveKind>(
                key: const Key('geo.solveKind'),
                initialValue: s.solveKind,
                isExpanded: true,
                decoration: InputDecoration(
                  labelText: context.l10n.field2dGeoSolveKindLabel,
                ),
                items: [
                  for (final k in const [
                    CustomSolveKind.magnetostatic,
                    CustomSolveKind.inductanceCurve,
                    CustomSolveKind.eddyCurrent,
                    CustomSolveKind.electrostatic,
                    CustomSolveKind.thermal,
                  ])
                    DropdownMenuItem(
                      value: k,
                      enabled: customSolveAllowed(k, axisymmetric: axi),
                      child: Text(
                        customSolveLabel(k),
                        key: Key('geo.solveKind.${k.name}'),
                        overflow: TextOverflow.ellipsis,
                      ),
                    ),
                ],
                onChanged: (k) {
                  if (k != null) ctl.setSolveKind(k);
                },
              ),
            ),
            SizedBox(
              key: ValueKey(('geo.quantity', s.solveKind, axi)),
              width: 200,
              child: DropdownButtonFormField<FieldQuantityDto>(
                key: const Key('geo.quantity'),
                initialValue: quantities.contains(s.quantity)
                    ? s.quantity
                    : quantities.first,
                isExpanded: true,
                decoration: InputDecoration(
                  labelText: context.l10n.field2dQuantityLabel,
                ),
                items: [
                  for (final q in quantities)
                    DropdownMenuItem(
                      value: q,
                      child: Text(
                        fieldQuantityLabel(q),
                        overflow: TextOverflow.ellipsis,
                      ),
                    ),
                ],
                onChanged: (q) {
                  if (q != null) ctl.setQuantity(q);
                },
              ),
            ),
            if (s.solveKind == CustomSolveKind.magnetostatic ||
                s.solveKind == CustomSolveKind.eddyCurrent)
              SizedBox(
                width: 140,
                child: FieldNumberField(
                  fieldKey: 'geo.current',
                  label: context.l10n.field2dGeoCurrentLabel,
                  unit: 'A',
                  value: s.current,
                  signed: true,
                  onChanged: ctl.setCurrent,
                  onError: ctl.setFieldError,
                ),
              ),
            if (curve) ...[
              SizedBox(
                width: 140,
                child: FieldNumberField(
                  fieldKey: 'geo.curveMax',
                  label: context.l10n.field2dGeoCurveMaxLabel,
                  unit: 'A',
                  value: s.curveMax,
                  onChanged: ctl.setCurveMax,
                  onError: ctl.setFieldError,
                ),
              ),
              SizedBox(
                width: 120,
                child: FieldNumberField(
                  fieldKey: 'geo.curvePoints',
                  label: context.l10n.field2dGeoCurvePointsLabel,
                  unit: '',
                  prefix: false,
                  integer: true,
                  value: s.curvePoints.toDouble(),
                  max: maxInductanceCurvePoints,
                  onChanged: (v) => ctl.setCurvePoints(v.round()),
                  onError: ctl.setFieldError,
                ),
              ),
            ],
            if (s.solveKind == CustomSolveKind.eddyCurrent) ...[
              SizedBox(
                width: 140,
                child: FieldNumberField(
                  fieldKey: 'geo.frequency',
                  label: 'f',
                  unit: 'Hz',
                  positive: false,
                  value: s.frequency,
                  onChanged: ctl.setFrequency,
                  onError: ctl.setFieldError,
                ),
              ),
              if (coils.length > 1)
                SizedBox(
                  width: 160,
                  child: DropdownButtonFormField<String>(
                    key: const Key('geo.coil'),
                    initialValue: coils.contains(s.coil) ? s.coil : coils.first,
                    decoration: InputDecoration(
                      labelText: context.l10n.field2dGeoCoilLabel,
                    ),
                    items: [
                      for (final c in coils)
                        DropdownMenuItem(value: c, child: Text(c)),
                    ],
                    onChanged: ctl.setCoil,
                  ),
                ),
            ],
            FilledButton.icon(
              key: const Key('geo.solve'),
              onPressed:
                  s.valid && !s.busy && s.checkError == null && s.solveAllowed
                  ? ctl.solve
                  : null,
              icon: const Icon(Icons.grid_on),
              label: Text(context.l10n.field2dGeoSolveButton),
            ),
          ],
        ),
        if (axi)
          Padding(
            padding: const EdgeInsets.only(top: 4),
            child: Text(
              context.l10n.field2dGeoPlanarOnlyHint,
              key: const Key('geo.planarOnly'),
              style: theme.textTheme.bodySmall?.copyWith(
                color: s.solveAllowed ? null : theme.colorScheme.error,
              ),
            ),
          ),
        if (curve)
          Text(
            context.l10n.field2dGeoCurveHint(s.curvePoints),
            style: theme.textTheme.bodySmall,
          ),
        if (s.busy) ...[
          const SizedBox(height: 12),
          FieldProgressBar(progress: () => ctl.progress),
          Row(
            children: [
              Expanded(child: Text(context.l10n.field2dBusyInRust)),
              TextButton(
                key: const Key('geo.cancel'),
                onPressed: ctl.cancel,
                child: Text(context.l10n.field2dCancelButton),
              ),
            ],
          ),
        ],
        if (s.solveError != null)
          Text(
            context.l10n.field2dGeoSolveFailed(
              withoutCalculationFailed(s.solveError!),
            ),
            key: const Key('geo.solveError'),
            style: TextStyle(color: theme.colorScheme.error),
          ),
        if (r != null) ...[
          const SizedBox(height: 8),
          _SolveResult(
            prefix: 'geo',
            result: r,
            showIsoLines: s.showIsoLines,
            onIsoLines: ctl.setShowIsoLines,
            lengthZ: s.model.lengthZ,
            probeSource: s.probeSource,
          ),
        ],
      ],
    );
  }
}

/// The stray field of the model.
class _CustomStray extends ConsumerWidget {
  const _CustomStray();

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final s = ref.watch(geometryProvider);
    final coils = s.check?.coils ?? const <String>[];
    final shapes = [
      for (final x in s.model.shapes)
        if (shapeOutline(x) case final pts when pts.length >= 2) pts,
    ];
    if (coils.isEmpty || shapes.isEmpty) return const SizedBox.shrink();
    // To begin with: from the parts to the edge of the air, else the outer half of the model.
    final (r, air) = _extent(s.model, shapes);
    final edge = air ?? r;
    final from = air == null
        ? r.centerRight - Offset(r.width / 4, 0)
        : r.centerRight + Offset((air.right - r.right) / 20, 0);
    return Padding(
      padding: const EdgeInsets.only(top: 24),
      child: StrayFieldCard(
        key: ValueKey((s.loads, s.model.axisymmetric)),
        source: s.valid && s.checkError == null
            ? StraySourceDto(
                modelJson: s.model.toJsonText(),
                coil: coils.first,
                frequency: s.frequency,
                currentPeak: s.current == 0 ? 1 : s.current.abs(),
                refinement: 0,
              )
            : null,
        coils: coils,
        axisymmetric: s.model.axisymmetric,
        line: (from, edge.centerRight - Offset(edge.width / 50, 0)),
      ),
    );
  }
}

/// Matrices, R'/L', the L(I) tables or the F6 values of a solve, and its field map.
class _SolveResult extends StatelessWidget {
  const _SolveResult({
    required this.prefix,
    required this.result,
    required this.showIsoLines,
    required this.onIsoLines,
    this.lengthZ,
    this.probeSource,
  });

  final String prefix;
  final CustomSolveResultDto result;
  final bool showIsoLines;
  final ValueChanged<bool> onIsoLines;

  /// Length of a planar model in m for the 3D view (`null`: per-length result).
  final double? lengthZ;

  /// Field probe of the result (`null`: the formulation has none).
  final FieldProbeSource? probeSource;

  @override
  Widget build(BuildContext context) {
    final r = result;
    final theme = Theme.of(context);
    final axi = r.axisymmetric;
    // Axisymmetric values are whole-body (H, W); planar ones per unit length.
    final lUnit = axi ? 'H' : 'H/m';
    final psiUnit = axi ? 'Wb' : 'Wb/m';
    final heatUnit = axi ? 'W' : 'W/m';
    final cUnit = axi ? 'F' : 'F/m';
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        if (r.lHPerM.isNotEmpty && r.inductanceCurves.isEmpty) ...[
          Text(
            axi
                ? context.l10n.field2dGeoInductanceWhole
                : context.l10n.field2dGeoInductancePerLength,
            style: theme.textTheme.titleSmall,
          ),
          matrixText('$prefix.l', r.coilNames, r.lHPerM, lUnit),
        ],
        for (final (i, c) in r.inductanceCurves.indexed)
          _InductanceCurveView(
            key: Key('$prefix.curve.$i'),
            curve: c,
            lUnit: lUnit,
            psiUnit: psiUnit,
          ),
        if (r.cFPerM.isNotEmpty) ...[
          Text(
            axi
                ? context.l10n.field2dGeoCapacitanceWhole
                : context.l10n.field2dCapacitancePerLength,
            style: theme.textTheme.titleSmall,
          ),
          matrixText('$prefix.c', r.electrodeNames, r.cFPerM, cUnit),
        ],
        if (r.rOhmPerM != null || r.lAcHPerM != null)
          Wrap(
            spacing: 32,
            children: [
              if (r.rOhmPerM case final x?)
                fieldValue('$prefix.r', "R'", formatSi(x, 'Ω/m')),
              if (r.lAcHPerM case final x?)
                fieldValue('$prefix.lAc', "L'", formatSi(x, 'H/m')),
            ],
          ),
        if (r.tMaxC != null) ...[
          Wrap(
            spacing: 32,
            runSpacing: 8,
            children: [
              fieldValue('$prefix.tMax', 'T_max', formatCelsius(r.tMaxC!)),
              if (r.tMinC case final t?)
                fieldValue('$prefix.tMin', 'T_min', formatCelsius(t)),
              if (r.sourceW case final q?)
                fieldValue(
                  '$prefix.source',
                  context.l10n.field2dGeoHeatSourceTotal,
                  formatSi(q, heatUnit),
                ),
            ],
          ),
          if (r.boundaryHeat.isNotEmpty) ...[
            const SizedBox(height: 8),
            Text(
              context.l10n.field2dGeoHeatFlows,
              style: theme.textTheme.titleSmall,
            ),
            for (final (i, b) in r.boundaryHeat.indexed)
              Text(
                '${b.name}: ${formatSi(b.heatW, heatUnit)}',
                key: Key('$prefix.heat.$i'),
              ),
          ],
        ],
        fieldHeading(context.l10n.field2dFieldImageTitle),
        Row(
          children: [
            Expanded(
              child: Text(
                context.l10n.field2dGeoResultInfo(
                  fieldQuantityLabel(r.maps.map.quantity),
                  r.maps.map.values.length,
                  r.maps.map.trianglesSolved,
                ),
                style: theme.textTheme.bodySmall,
              ),
            ),
            if (r.maps.isoLines.isNotEmpty)
              FilterChip(
                key: Key('$prefix.isoLines'),
                label: Text(context.l10n.field2dGeoLinesChip),
                selected: showIsoLines,
                onSelected: onIsoLines,
              ),
          ],
        ),
        const SizedBox(height: 8),
        FieldProbeView(
          source: probeSource,
          height: 460,
          keyPrefix: prefix,
          unsupportedNote: true,
          image: (markers, onPoint) => FieldMapPanel(
            keyPrefix: prefix,
            map: r.maps.map,
            kind: axi ? Field3dKind.axisymmetric : Field3dKind.planar,
            depth: axi ? null : lengthZ,
            scale: ColorScale.linear,
            isoLines: showIsoLines ? r.maps.isoLines : const [],
            markers: markers,
            onPoint: onPoint,
          ),
        ),
      ],
    );
  }
}

/// L(I) table of one coil from the non-linear F2: a small table and L_app, L_diff over I.
class _InductanceCurveView extends StatelessWidget {
  const _InductanceCurveView({
    super.key,
    required this.curve,
    required this.lUnit,
    required this.psiUnit,
  });

  final InductanceCurveDto curve;
  final String lUnit, psiUnit;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final c = curve;
    final x = c.currentA;
    PlotSeries series(String label, Float64List y) => PlotSeries(
      label: label,
      decimate: (lo, hi, _) => samplesInRange(x, y, lo, hi),
    );
    Widget cell(String t, {bool head = false}) => Padding(
      padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 2),
      child: Text(
        t,
        textAlign: TextAlign.right,
        style: head ? theme.textTheme.labelMedium : theme.textTheme.bodySmall,
      ),
    );
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        const SizedBox(height: 8),
        Text(
          context.l10n.field2dGeoCurveTitle(c.coil, c.newtonIterations),
          style: theme.textTheme.titleSmall,
        ),
        SingleChildScrollView(
          scrollDirection: Axis.horizontal,
          child: Table(
            defaultColumnWidth: const IntrinsicColumnWidth(),
            children: [
              TableRow(
                children: [
                  cell('I', head: true),
                  cell('Ψ', head: true),
                  cell('L_app', head: true),
                  cell('L_diff', head: true),
                ],
              ),
              for (var i = 0; i < x.length; i++)
                TableRow(
                  children: [
                    cell(formatSi(x[i], 'A')),
                    cell(formatSi(c.fluxLinkageWbPerM[i], psiUnit)),
                    cell(formatSi(c.lApparentHPerM[i], lUnit)),
                    cell(formatSi(c.lDifferentialHPerM[i], lUnit)),
                  ],
                ),
            ],
          ),
        ),
        if (x.length >= 2 && x.first < x.last)
          SizedBox(
            height: 220,
            child: LinePlot(
              series: [
                series('L_app', c.lApparentHPerM),
                series('L_diff', c.lDifferentialHPerM),
              ],
              xStart: x.first,
              xEnd: x.last,
              xFormat: (v) => formatSi(v, 'A'),
              yFormat: (v) => formatSi(v, lUnit),
              showStatus: false,
              autofocus: false,
            ),
          ),
      ],
    );
  }
}

/// F5 transient of the model: winding coil, R_dc of its stranded parts, drive and time; the
/// waveforms on the shared plot.
class _TransientSection extends ConsumerWidget {
  const _TransientSection();

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final geo = ref.watch(geometryProvider);
    final s = ref.watch(geoTransientProvider);
    final ctl = ref.read(geoTransientProvider.notifier);
    final theme = Theme.of(context);
    final coils = geo.check?.coils ?? const <String>[];
    final limits = transientLimits();
    final steps = transientStepCount(s.tStop, s.h);
    final overLimit = steps != null && steps > limits.maxSteps;
    final voltage = s.drive == TransientDriveKind.voltageStep;
    Widget number(
      String key,
      String label,
      String unit,
      double value,
      ValueChanged<double> onChanged, {
      bool signed = false,
      bool positive = true,
    }) => SizedBox(
      width: fieldWidthForLabel(context, label, min: 150),
      child: FieldNumberField(
        fieldKey: 'geo.transient.$key',
        label: label,
        unit: unit,
        value: value,
        signed: signed,
        positive: positive,
        onChanged: onChanged,
        onError: ctl.setFieldError,
      ),
    );
    final r = s.result;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        WithBook(
          Article.fieldTransient,
          child: OutlineHeading(context.l10n.field2dGeoTransientHeading),
        ),
        const SizedBox(height: 4),
        Text(
          geo.model.axisymmetric
              ? context.l10n.field2dGeoTransientHintAxi
              : context.l10n.field2dGeoTransientHintPlanar,
          style: theme.textTheme.bodySmall,
        ),
        const SizedBox(height: 8),
        Wrap(
          spacing: 12,
          runSpacing: 8,
          crossAxisAlignment: WrapCrossAlignment.end,
          children: [
            if (coils.length > 1)
              SizedBox(
                width: 160,
                child: DropdownButtonFormField<String>(
                  key: const Key('geo.transient.coil'),
                  initialValue: coils.contains(s.coil) ? s.coil : coils.first,
                  isExpanded: true,
                  decoration: InputDecoration(
                    labelText: context.l10n.field2dGeoCoilLabel,
                  ),
                  items: [
                    for (final c in coils)
                      DropdownMenuItem(value: c, child: Text(c)),
                  ],
                  onChanged: ctl.setCoil,
                ),
              ),
            number(
              'rDc',
              context.l10n.field2dGeoTransientRDcLabel,
              'Ω',
              s.rDc,
              ctl.setRDc,
              positive: false,
            ),
            SizedBox(
              // Wide enough for the longest drive name ("Spannungssprung über R") and the
              // dropdown arrow.
              width:
                  [
                    for (final k in TransientDriveKind.values)
                      fieldWidthForLabel(context, transientDriveLabel(k)),
                  ].reduce(math.max) +
                  32,
              child: DropdownButtonFormField<TransientDriveKind>(
                key: const Key('geo.transient.drive'),
                initialValue: s.drive,
                isExpanded: true,
                decoration: InputDecoration(
                  labelText: context.l10n.field2dTransientDriveHeading,
                ),
                items: [
                  for (final k in TransientDriveKind.values)
                    DropdownMenuItem(
                      value: k,
                      child: Text(
                        transientDriveLabel(k),
                        overflow: TextOverflow.ellipsis,
                      ),
                    ),
                ],
                onChanged: (k) {
                  if (k != null) ctl.setDrive(k);
                },
              ),
            ),
            number(
              'amplitude',
              voltage
                  ? context.l10n.field2dTransientStepVoltageLabel
                  : context.l10n.field2dTransientAmplitudeLabel,
              voltage ? 'V' : 'A',
              s.amplitude,
              ctl.setAmplitude,
              signed: true,
            ),
            if (s.drive == TransientDriveKind.currentSine)
              number(
                'frequency',
                context.l10n.field2dFrequencyLabel,
                'Hz',
                s.frequency,
                ctl.setFrequency,
              ),
            if (voltage)
              number(
                'rSeries',
                context.l10n.field2dTransientSeriesLabel,
                'Ω',
                s.rSeries,
                ctl.setRSeries,
              ),
            number(
              'tStop',
              context.l10n.field2dTransientEndLabel,
              's',
              s.tStop,
              ctl.setTStop,
            ),
            number(
              'h',
              context.l10n.field2dTransientStepLabel,
              's',
              s.h,
              ctl.setH,
            ),
            FilledButton.icon(
              key: const Key('geo.transient.compute'),
              onPressed:
                  s.valid &&
                      geo.valid &&
                      !s.busy &&
                      !overLimit &&
                      geo.checkError == null &&
                      coils.isNotEmpty
                  ? ctl.compute
                  : null,
              icon: const Icon(Icons.timeline),
              label: Text(context.l10n.field2dTransientComputeButton),
            ),
          ],
        ),
        if (overLimit)
          Padding(
            padding: const EdgeInsets.only(top: 8),
            child: Text(
              context.l10n.field2dTransientOverLimit(
                steps,
                limits.maxSteps,
                formatDurationApprox(
                  estimateTransientDuration(
                    steps,
                    r?.summary.triangles ?? limits.maxTriangles,
                  ),
                ),
              ),
              key: const Key('geo.transient.overLimit'),
              style: theme.textTheme.bodySmall?.copyWith(
                color: theme.colorScheme.error,
              ),
            ),
          ),
        if (s.busy) ...[
          const SizedBox(height: 12),
          FieldProgressBar(progress: () => ctl.progress),
          Row(
            children: [
              Expanded(child: Text(context.l10n.field2dBusyInRust)),
              TextButton(
                key: const Key('geo.transient.cancel'),
                onPressed: ctl.cancel,
                child: Text(context.l10n.field2dCancelButton),
              ),
            ],
          ),
        ],
        if (s.error != null)
          Text(
            context.l10n.field2dTransientFailed(
              withoutCalculationFailed(s.error!),
            ),
            key: const Key('geo.transient.error'),
            style: TextStyle(color: theme.colorScheme.error),
          ),
        if (r != null) ...[
          const SizedBox(height: 8),
          TransientRunView(prefix: 'geo.transient', result: r),
        ],
      ],
    );
  }
}

// ---------------------------------------------------------------------------------------------
// Gmsh import
// ---------------------------------------------------------------------------------------------

/// Draws an imported mesh: triangles coloured by region, region outlines on top.
class GmshPreviewPainter extends CustomPainter {
  GmshPreviewPainter(this.p, this.outline);

  final GmshPreviewDto p;
  final Color outline;

  @override
  void paint(Canvas canvas, Size size) {
    if (p.xs.isEmpty) return;
    var (x0, x1, y0, y1) = (p.xs.first, p.xs.first, p.ys.first, p.ys.first);
    for (var i = 0; i < p.xs.length; i++) {
      x0 = math.min(x0, p.xs[i]);
      x1 = math.max(x1, p.xs[i]);
      y0 = math.min(y0, p.ys[i]);
      y1 = math.max(y1, p.ys[i]);
    }
    final w = math.max(x1 - x0, 1e-12), h = math.max(y1 - y0, 1e-12);
    final k = 0.92 * math.min(size.width / w, size.height / h);
    final ox = (size.width - k * w) / 2 - k * x0;
    final oy = (size.height + k * h) / 2 + k * y0;
    Offset map(double x, double y) => Offset(ox + k * x, oy - k * y);
    final positions = <Offset>[];
    final colors = <Color>[];
    for (var t = 0; t < p.meshRegions.length; t++) {
      final c = materialColor('region ${p.meshRegions[t]}')
          .withValues(alpha: 0.7);
      for (var j = 0; j < 3; j++) {
        final v = p.meshTriangles[3 * t + j];
        positions.add(map(p.xs[v], p.ys[v]));
        colors.add(c);
      }
    }
    canvas.drawVertices(
      ui.Vertices(ui.VertexMode.triangles, positions, colors: colors),
      BlendMode.srcOver,
      Paint(),
    );
    final line = Paint()
      ..color = outline
      ..strokeWidth = 1;
    final o = p.outlines;
    for (var i = 0; i + 3 < o.length; i += 4) {
      canvas.drawLine(map(o[i], o[i + 1]), map(o[i + 2], o[i + 3]), line);
    }
  }

  @override
  bool shouldRepaint(GmshPreviewPainter old) =>
      !identical(old.p, p) || old.outline != outline;
}

String _gmshRoleLabel(GmshRegionRole r) => switch (r) {
  GmshRegionRole.dielectric => currentL10n.field2dGmshRoleDielectric,
  GmshRegionRole.electrode => currentL10n.field2dGmshRoleElectrode,
  GmshRegionRole.ground => currentL10n.field2dGmshRoleGround,
};

String _gmshModeLabel(GmshMode m) => switch (m) {
  GmshMode.electrostatic => currentL10n.field2dSolveElectrostatic,
  GmshMode.magnetostatic => currentL10n.field2dGmshModeMagnetostatic,
  GmshMode.thermal => currentL10n.field2dSolveThermal,
};

String _gmshBoundaryRoleLabel(GmshBoundaryRole r) => switch (r) {
  GmshBoundaryRole.adiabatic => currentL10n.field2dGeoBoundaryNeumann,
  GmshBoundaryRole.fixedTemperature => currentL10n.field2dGeoThermalFixed,
  GmshBoundaryRole.convection => currentL10n.field2dGeoThermalConvection,
};

class _GmshSection extends ConsumerWidget {
  const _GmshSection();

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final s = ref.watch(gmshProvider);
    final ctl = ref.read(gmshProvider.notifier);
    final theme = Theme.of(context);
    final p = s.preview;
    final quantities = gmshQuantities(
      s.mode,
      axisymmetric: s.solvesAxisymmetric,
    );
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        OutlineHeading(context.l10n.field2dGmshTitle),
        const SizedBox(height: 4),
        Text(context.l10n.field2dGmshHint, style: theme.textTheme.bodySmall),
        const SizedBox(height: 8),
        Wrap(
          spacing: 12,
          runSpacing: 8,
          crossAxisAlignment: WrapCrossAlignment.center,
          children: [
            OutlinedButton.icon(
              key: const Key('gmsh.import'),
              onPressed: ctl.import,
              icon: const Icon(Icons.upload_file),
              label: Text(context.l10n.field2dGmshImportButton),
            ),
            SizedBox(
              width: 160,
              child: DropdownButtonFormField<double>(
                key: const Key('gmsh.scale'),
                isExpanded: true,
                initialValue: s.scale,
                decoration: InputDecoration(
                  labelText: context.l10n.field2dGmshUnitLabel,
                ),
                items: [
                  for (final (label, f) in gmshScales)
                    DropdownMenuItem(value: f, child: Text(label)),
                ],
                onChanged: (f) {
                  if (f != null) ctl.setScale(f);
                },
              ),
            ),
          ],
        ),
        if (s.loading) const LinearProgressIndicator(),
        if (s.error != null)
          Text(
            context.l10n.field2dGmshFailed(s.error!),
            key: const Key('gmsh.error'),
            style: TextStyle(color: theme.colorScheme.error),
          ),
        if (p != null) ...[
          const SizedBox(height: 8),
          Text(
            p.skippedElements > 0
                ? context.l10n.field2dGmshInfoSkipped(
                    s.name ?? '',
                    p.version,
                    p.triangles,
                    p.vertices,
                    p.skippedElements,
                  )
                : context.l10n.field2dGmshInfo(
                    s.name ?? '',
                    p.version,
                    p.triangles,
                    p.vertices,
                  ),
            key: const Key('gmsh.info'),
          ),
          const SizedBox(height: 8),
          SizedBox(
            height: 260,
            child: RepaintBoundary(
              child: CustomPaint(
                key: const Key('gmsh.preview'),
                painter: GmshPreviewPainter(p, theme.colorScheme.onSurface),
                child: const SizedBox.expand(),
              ),
            ),
          ),
          const SizedBox(height: 8),
          Wrap(
            spacing: 12,
            runSpacing: 8,
            crossAxisAlignment: WrapCrossAlignment.center,
            children: [
              SizedBox(
                width: 240,
                child: DropdownButtonFormField<GmshMode>(
                  key: const Key('gmsh.mode'),
                  isExpanded: true,
                  initialValue: s.mode,
                  decoration: InputDecoration(
                    labelText: context.l10n.field2dGeoSolveKindLabel,
                  ),
                  items: [
                    for (final m in GmshMode.values)
                      DropdownMenuItem(
                        value: m,
                        child: Text(
                          _gmshModeLabel(m),
                          overflow: TextOverflow.ellipsis,
                        ),
                      ),
                  ],
                  onChanged: (m) {
                    if (m != null) ctl.setMode(m);
                  },
                ),
              ),
              if (s.mode != GmshMode.electrostatic)
                FilterChip(
                  key: const Key('gmsh.axisymmetric'),
                  label: Text(context.l10n.field2dGmshAxisymmetricChip),
                  selected: s.axisymmetric,
                  onSelected: ctl.setAxisymmetric,
                ),
            ],
          ),
          const SizedBox(height: 8),
          Text(
            context.l10n.field2dGmshRegionsHeading,
            style: theme.textTheme.titleSmall,
          ),
          for (final reg in p.regions) _GmshRegionRow(region: reg),
          if (p.boundaries.isNotEmpty) ...[
            const SizedBox(height: 8),
            Text(
              context.l10n.field2dGmshBoundariesHeading,
              style: theme.textTheme.titleSmall,
            ),
            for (final b in p.boundaries)
              _GmshBoundaryRow(group: b, thermal: s.mode == GmshMode.thermal),
          ],
          if (s.mode == GmshMode.magnetostatic)
            Text(
              context.l10n.field2dGmshMagnetostaticHint,
              style: theme.textTheme.bodySmall,
            ),
          const SizedBox(height: 8),
          Wrap(
            spacing: 12,
            runSpacing: 8,
            crossAxisAlignment: WrapCrossAlignment.end,
            children: [
              SizedBox(
                key: ValueKey(('gmsh.quantity', s.mode, s.axisymmetric)),
                width: 240,
                child: DropdownButtonFormField<FieldQuantityDto>(
                  key: const Key('gmsh.quantity'),
                  isExpanded: true,
                  initialValue: quantities.contains(s.quantity)
                      ? s.quantity
                      : quantities.first,
                  decoration: InputDecoration(
                    labelText: context.l10n.field2dQuantityLabel,
                  ),
                  items: [
                    for (final q in quantities)
                      DropdownMenuItem(
                        value: q,
                        child: Text(
                          fieldQuantityLabel(q),
                          overflow: TextOverflow.ellipsis,
                        ),
                      ),
                  ],
                  onChanged: (q) {
                    if (q != null) ctl.setQuantity(q);
                  },
                ),
              ),
              if (s.mode == GmshMode.magnetostatic)
                SizedBox(
                  width: 140,
                  child: FieldNumberField(
                    fieldKey: 'gmsh.current',
                    label: context.l10n.field2dGeoCurrentLabel,
                    unit: 'A',
                    signed: true,
                    value: s.current,
                    onChanged: ctl.setCurrent,
                    onError: ctl.setFieldError,
                  ),
                ),
              FilledButton.icon(
                key: const Key('gmsh.solve'),
                onPressed: !s.busy && s.fieldErrors.isEmpty ? ctl.solve : null,
                icon: const Icon(Icons.bolt),
                label: Text(switch (s.mode) {
                  GmshMode.electrostatic => context.l10n.field2dGmshSolveButton,
                  _ => context.l10n.field2dGeoSolveButton,
                }),
              ),
            ],
          ),
          if (s.busy) ...[
            const SizedBox(height: 8),
            FieldProgressBar(progress: () => ctl.progress),
            TextButton(
              key: const Key('gmsh.cancel'),
              onPressed: ctl.cancel,
              child: Text(context.l10n.field2dCancelButton),
            ),
          ],
          if (s.solveError != null)
            Text(
              context.l10n.field2dGeoSolveFailed(
                withoutCalculationFailed(s.solveError!),
              ),
              key: const Key('gmsh.solveError'),
              style: TextStyle(color: theme.colorScheme.error),
            ),
          if (s.result case final r?) ...[
            const SizedBox(height: 8),
            _SolveResult(
              prefix: 'gmsh',
              result: r,
              showIsoLines: true,
              onIsoLines: (_) {},
              probeSource: s.probeSource,
            ),
          ],
        ],
      ],
    );
  }
}

class _GmshRegionRow extends ConsumerWidget {
  const _GmshRegionRow({required this.region});

  final GmshRegionDto region;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final s = ref.watch(gmshProvider);
    final ctl = ref.read(gmshProvider.notifier);
    final setup = s.setup[region.id]!;
    final k = 'gmsh.region.${region.id}';
    void set(GmshRegionSetup Function(GmshRegionSetup) f) =>
        ctl.setRegion(region.id, f);
    Widget number(
      String key,
      String label,
      String unit,
      double value,
      ValueChanged<double> onChanged, {
      bool prefix = true,
      bool signed = false,
    }) => SizedBox(
      width: 110,
      child: FieldNumberField(
        fieldKey: '$k.$key',
        label: label,
        unit: unit,
        prefix: prefix,
        signed: signed,
        value: value,
        onChanged: onChanged,
        onError: ctl.setFieldError,
      ),
    );
    return Padding(
      padding: const EdgeInsets.symmetric(vertical: 2),
      child: Wrap(
        key: Key(k),
        spacing: 12,
        runSpacing: 16,
        crossAxisAlignment: WrapCrossAlignment.end,
        children: [
          SizedBox(
            width: 180,
            child: Row(
              children: [
                Container(
                  width: 12,
                  height: 12,
                  color: materialColor('region ${region.id}'),
                ),
                const SizedBox(width: 6),
                Expanded(
                  child: Text(
                    context.l10n.field2dGmshRegion(
                      region.name ??
                          context.l10n.field2dGmshGroupName(region.id),
                      region.triangles,
                    ),
                    overflow: TextOverflow.ellipsis,
                  ),
                ),
              ],
            ),
          ),
          ...switch (s.mode) {
            GmshMode.electrostatic => [
              SizedBox(
                width: 150,
                child: DropdownButtonFormField<GmshRegionRole>(
                  key: Key('$k.role'),
                  initialValue: setup.role,
                  isExpanded: true,
                  decoration: InputDecoration(
                    labelText: context.l10n.field2dGmshRoleLabel,
                  ),
                  items: [
                    for (final r in GmshRegionRole.values)
                      DropdownMenuItem(
                        value: r,
                        child: Text(_gmshRoleLabel(r)),
                      ),
                  ],
                  onChanged: (r) {
                    if (r != null) set((x) => x.copyWith(role: r));
                  },
                ),
              ),
              if (setup.role == GmshRegionRole.dielectric)
                number(
                  'epsR',
                  'ε_r',
                  '',
                  setup.epsR,
                  (v) => set((x) => x.copyWith(epsR: v)),
                  prefix: false,
                ),
              if (setup.role == GmshRegionRole.electrode)
                number(
                  'voltage',
                  'U',
                  'V',
                  setup.voltage,
                  (v) => set((x) => x.copyWith(voltage: v)),
                  signed: true,
                ),
            ],
            GmshMode.magnetostatic => [
              number(
                'muR',
                'μ_r',
                '',
                setup.muR,
                (v) => set((x) => x.copyWith(muR: v)),
                prefix: false,
              ),
              SizedBox(
                width: 120,
                child: _TextInput(
                  key: Key('$k.coil'),
                  label: context.l10n.field2dGmshCoilLabel,
                  value: setup.coil,
                  onChanged: (v) => set((x) => x.copyWith(coil: v)),
                ),
              ),
              if (setup.coil.trim().isNotEmpty) ...[
                number(
                  'turns',
                  'N',
                  '',
                  setup.turns,
                  (v) => set((x) => x.copyWith(turns: v)),
                  prefix: false,
                ),
                SegmentedButton<bool>(
                  key: Key('$k.direction'),
                  segments: [
                    ButtonSegment(
                      value: true,
                      label: Text(s.axisymmetric ? '+φ' : '+z'),
                    ),
                    ButtonSegment(
                      value: false,
                      label: Text(s.axisymmetric ? '−φ' : '−z'),
                    ),
                  ],
                  selected: {setup.positive},
                  onSelectionChanged: (v) =>
                      set((x) => x.copyWith(positive: v.single)),
                ),
              ],
            ],
            GmshMode.thermal => [
              number(
                'lambda',
                'λ',
                'W/(m·K)',
                setup.lambda,
                (v) => set((x) => x.copyWith(lambda: v)),
                prefix: false,
              ),
              number(
                'q',
                'q',
                'W/m³',
                setup.q,
                (v) => set((x) => x.copyWith(q: v)),
                signed: true,
              ),
            ],
          },
        ],
      ),
    );
  }
}

/// A 1D group of the mesh: its size, and in F6 its thermal condition.
class _GmshBoundaryRow extends ConsumerWidget {
  const _GmshBoundaryRow({required this.group, required this.thermal});

  final GmshBoundaryDto group;
  final bool thermal;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final s = ref.watch(gmshProvider);
    final ctl = ref.read(gmshProvider.notifier);
    final b = group;
    final k = 'gmsh.boundary.${b.tag}';
    final label = Text(
      context.l10n.field2dGmshBoundary(
        b.name ?? context.l10n.field2dGmshGroupName(b.tag),
        b.tag,
        b.edges,
      ),
      key: Key(k),
    );
    if (!thermal) return label;
    final setup = s.boundarySetup[b.tag] ?? const GmshBoundarySetup();
    return Padding(
      padding: const EdgeInsets.symmetric(vertical: 2),
      child: Wrap(
        spacing: 12,
        runSpacing: 16,
        crossAxisAlignment: WrapCrossAlignment.end,
        children: [
          SizedBox(width: 180, child: label),
          SizedBox(
            width: 170,
            child: DropdownButtonFormField<GmshBoundaryRole>(
              key: Key('$k.role'),
              initialValue: setup.role,
              isExpanded: true,
              decoration: InputDecoration(
                labelText: context.l10n.field2dGeoThermalKindLabel,
              ),
              items: [
                for (final r in GmshBoundaryRole.values)
                  DropdownMenuItem(
                    value: r,
                    child: Text(
                      _gmshBoundaryRoleLabel(r),
                      overflow: TextOverflow.ellipsis,
                    ),
                  ),
              ],
              onChanged: (r) {
                if (r != null) {
                  ctl.setBoundary(b.tag, (x) => x.copyWith(role: r));
                }
              },
            ),
          ),
          if (setup.role == GmshBoundaryRole.convection)
            SizedBox(
              width: 120,
              child: FieldNumberField(
                fieldKey: '$k.h',
                label: 'h',
                unit: 'W/(m²·K)',
                prefix: false,
                value: setup.h,
                onChanged: (v) =>
                    ctl.setBoundary(b.tag, (x) => x.copyWith(h: v)),
                onError: ctl.setFieldError,
              ),
            ),
          if (setup.role != GmshBoundaryRole.adiabatic)
            SizedBox(
              width: 110,
              child: FieldNumberField(
                fieldKey: '$k.t',
                label: setup.role == GmshBoundaryRole.convection
                    ? 'T_amb'
                    : 'T',
                unit: '°C',
                prefix: false,
                signed: true,
                value: setup.tC,
                onChanged: (v) =>
                    ctl.setBoundary(b.tag, (x) => x.copyWith(tC: v)),
                onError: ctl.setFieldError,
              ),
            ),
        ],
      ),
    );
  }
}

String _boundaryKindLabel(GeoBoundaryKind k) => switch (k) {
  GeoBoundaryKind.dirichlet => currentL10n.field2dGeoBoundaryDirichlet,
  GeoBoundaryKind.neumann => currentL10n.field2dGeoBoundaryNeumann,
  GeoBoundaryKind.convection => currentL10n.field2dGeoThermalConvection,
  GeoBoundaryKind.fixedTemperature => currentL10n.field2dGeoThermalFixed,
};

/// Boundary conditions of the model on a shape's domain-boundary edges or on a straight
/// segment: Dirichlet A (F2/F3/F5), adiabatic (Neumann), convection or fixed temperature (F6).
class _Boundaries extends ConsumerWidget {
  const _Boundaries({required this.model, required this.shapeNames});

  final GeoModel model;
  final List<String> shapeNames;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final ctl = ref.read(geometryProvider.notifier);
    final theme = Theme.of(context);
    final targets = [if (model.airBox) airBoxName, ...shapeNames];
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        fieldHeading(context.l10n.field2dGeoBoundariesHeading),
        Text(
          context.l10n.field2dGeoBoundariesHint,
          style: theme.textTheme.bodySmall,
        ),
        for (final (i, b) in model.boundaries.indexed)
          _BoundaryCard(index: i, boundary: b, targets: targets),
        Align(
          alignment: Alignment.centerLeft,
          child: TextButton.icon(
            key: const Key('geo.boundary.add'),
            onPressed: targets.isEmpty
                ? null
                : () => ctl.addBoundary(GeoBoundaryKind.convection),
            icon: const Icon(Icons.add),
            label: Text(context.l10n.field2dGeoAddBoundaryButton),
          ),
        ),
      ],
    );
  }
}

class _BoundaryCard extends ConsumerWidget {
  const _BoundaryCard({
    required this.index,
    required this.boundary,
    required this.targets,
  });

  final int index;
  final GeoBoundary boundary;
  final List<String> targets;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final ctl = ref.read(geometryProvider.notifier);
    final b = boundary;
    final k = 'geo.boundary.$index';
    void set(GeoBoundary Function(GeoBoundary) f) =>
        ctl.updateBoundary(index, f);
    Widget number(
      String key,
      String label,
      String unit,
      double value,
      ValueChanged<double> onChanged, {
      bool prefix = true,
      bool signed = true,
    }) => SizedBox(
      width: 120,
      child: FieldNumberField(
        fieldKey: '$k.$key',
        label: label,
        unit: unit,
        prefix: prefix,
        signed: signed,
        value: value,
        onChanged: onChanged,
        onError: ctl.setFieldError,
      ),
    );
    return Card(
      key: Key(k),
      margin: const EdgeInsets.symmetric(vertical: 4),
      child: Padding(
        padding: const EdgeInsets.all(8),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          // Room between the rows, so a label does not touch the field above.
          spacing: 12,
          children: [
            Row(
              children: [
                Expanded(
                  child: _TextInput(
                    key: Key('$k.name'),
                    label: context.l10n.field2dGeoNameLabel,
                    value: b.name,
                    onChanged: (v) => set((x) => x.copyWith(name: v)),
                  ),
                ),
                IconButton(
                  key: Key('$k.delete'),
                  tooltip: context.l10n.field2dGeoDeleteBoundaryTooltip,
                  onPressed: () => ctl.deleteBoundary(index),
                  icon: const Icon(Icons.delete_outline),
                ),
              ],
            ),
            const SizedBox(height: 4),
            Wrap(
              spacing: 8,
              runSpacing: 8,
              crossAxisAlignment: WrapCrossAlignment.end,
              children: [
                SegmentedButton<bool>(
                  key: Key('$k.on'),
                  segments: [
                    ButtonSegment(
                      value: false,
                      label: Text(context.l10n.field2dGeoShapeLabel),
                    ),
                    ButtonSegment(
                      value: true,
                      label: Text(context.l10n.field2dGeoSegmentLabel),
                    ),
                  ],
                  selected: {b.onSegment},
                  onSelectionChanged: (v) =>
                      set((x) => x.copyWith(onSegment: v.single)),
                ),
                if (!b.onSegment)
                  SizedBox(
                    width: 150,
                    child: DropdownButtonFormField<String>(
                      key: Key('$k.shape'),
                      initialValue: targets.contains(b.shape) ? b.shape : null,
                      isExpanded: true,
                      decoration: InputDecoration(
                        labelText: context.l10n.field2dGeoShapeLabel,
                      ),
                      items: [
                        for (final n in targets)
                          DropdownMenuItem(
                            value: n,
                            child: Text(n, overflow: TextOverflow.ellipsis),
                          ),
                      ],
                      onChanged: (v) {
                        if (v != null) set((x) => x.copyWith(shape: v));
                      },
                    ),
                  ),
                SizedBox(
                  width: 190,
                  child: DropdownButtonFormField<GeoBoundaryKind>(
                    key: Key('$k.kind'),
                    initialValue: b.kind,
                    isExpanded: true,
                    decoration: InputDecoration(
                      labelText: context.l10n.field2dGeoThermalKindLabel,
                    ),
                    items: [
                      for (final kind in GeoBoundaryKind.values)
                        DropdownMenuItem(
                          value: kind,
                          child: Text(
                            _boundaryKindLabel(kind),
                            overflow: TextOverflow.ellipsis,
                          ),
                        ),
                    ],
                    onChanged: (v) {
                      if (v != null) set((x) => x.copyWith(kind: v));
                    },
                  ),
                ),
              ],
            ),
            if (b.onSegment)
              Wrap(
                spacing: 8,
                runSpacing: 16,
                children: [
                  number(
                    'x0',
                    'x₁',
                    'm',
                    b.from[0],
                    (v) => set((x) => x.copyWith(from: [v, x.from[1]])),
                  ),
                  number(
                    'y0',
                    'y₁',
                    'm',
                    b.from[1],
                    (v) => set((x) => x.copyWith(from: [x.from[0], v])),
                  ),
                  number(
                    'x1',
                    'x₂',
                    'm',
                    b.to[0],
                    (v) => set((x) => x.copyWith(to: [v, x.to[1]])),
                  ),
                  number(
                    'y1',
                    'y₂',
                    'm',
                    b.to[1],
                    (v) => set((x) => x.copyWith(to: [x.to[0], v])),
                  ),
                ],
              ),
            Wrap(
              spacing: 8,
              runSpacing: 16,
              children: [
                if (b.kind == GeoBoundaryKind.dirichlet)
                  number(
                    'value',
                    'A',
                    'Wb/m',
                    b.value,
                    (v) => set((x) => x.copyWith(value: v)),
                  ),
                if (b.kind == GeoBoundaryKind.convection)
                  number(
                    'h',
                    'h',
                    'W/(m²·K)',
                    b.h,
                    (v) => set((x) => x.copyWith(h: v)),
                    prefix: false,
                    signed: false,
                  ),
                if (b.kind == GeoBoundaryKind.convection ||
                    b.kind == GeoBoundaryKind.fixedTemperature)
                  number(
                    't',
                    b.kind == GeoBoundaryKind.convection ? 'T_amb' : 'T',
                    '°C',
                    b.t,
                    (v) => set((x) => x.copyWith(t: v)),
                    prefix: false,
                  ),
              ],
            ),
          ],
        ),
      ),
    );
  }
}
