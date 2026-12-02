// "Geometrie" tab of the field page: the free-geometry editor (material and shape tables,
// live preview, inline validation by Rust, JSON save/load), the F2/F3/F4 solve of the model
// with its field map, and the Gmsh `.msh` import (mesh preview, region list, electrostatic
// solve with a role per region).
//
// The preview only draws the entered outlines; meshing, validation and every result come from
// jouleon-fem2d through jouleon-ffi.
import 'dart:math' as math;
import 'dart:ui' as ui;

import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:material_ui/material_ui.dart';

import '../../rust/api.dart';
import '../../units.dart';
import '../../widgets/colormap.dart';
import '../../widgets/field_map_view.dart';
import 'field_page.dart';
import 'geometry_controller.dart';
import 'geometry_model.dart';
import '../../../l10n/l10n.dart';

/// The "Geometrie" tab.
class GeometryTab extends ConsumerWidget {
  const GeometryTab({super.key});

  @override
  Widget build(BuildContext context, WidgetRef ref) => fieldTabLayout(
    context,
    inputs: const _Editor(),
    results: const [
      _PreviewAndCheck(),
      SizedBox(height: 24),
      _SolveSection(),
      Divider(height: 48),
      _GmshSection(),
    ],
  );
}

// ---------------------------------------------------------------------------------------------
// Inputs
// ---------------------------------------------------------------------------------------------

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
        : formatSiInput(widget.value!, prefix: widget.prefix),
  );
  String? _error;

  @override
  void dispose() {
    _c.dispose();
    super.dispose();
  }

  void _changed(String text) {
    final t = text.trim();
    final v = t.isEmpty ? null : parseSi(t);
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
      suffixText: widget.unit.isEmpty ? null : widget.unit,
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

/// Polygon vertices as text `x, y; x, y; …` (m, SI prefixes allowed).
String formatVertices(List<List<double>> v) =>
    v.map((p) => '${formatSiInput(p[0])}, ${formatSiInput(p[1])}').join('; ');

/// Parses [formatVertices] text; `null` if malformed.
List<List<double>>? parseVertices(String text) {
  final out = <List<double>>[];
  for (final part in text.split(';')) {
    if (part.trim().isEmpty) continue;
    final xy = part.split(',');
    if (xy.length != 2) return null;
    final x = parseSi(xy[0].trim()), y = parseSi(xy[1].trim());
    if (x == null || y == null || !x.isFinite || !y.isFinite) return null;
    out.add([x, y]);
  }
  return out;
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
      suffixText: 'm',
      errorText: _error,
      isDense: true,
    ),
  );
}

class _Editor extends ConsumerWidget {
  const _Editor();

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final s = ref.watch(geometryProvider);
    final ctl = ref.read(geometryProvider.notifier);
    final theme = Theme.of(context);
    final m = s.model;
    Widget heading(String t) => Padding(
      padding: const EdgeInsets.only(top: 20, bottom: 4),
      child: Text(t, style: theme.textTheme.titleMedium),
    );
    final shapeNames = [for (final x in m.shapes) x.name];
    return Column(
      key: ValueKey(s.generation),
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        Text(context.l10n.field2dGeoTitle, style: theme.textTheme.titleLarge),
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
        heading(context.l10n.field2dGeoMaterialsHeading),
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
        heading(context.l10n.field2dGeoShapesHeading),
        for (final shape in m.shapes)
          _ShapeCard(key: ValueKey(shape.id), shape: shape),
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
        heading(context.l10n.field2dGeoModelHeading),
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
        _ThermalBoundaries(model: m, shapeNames: shapeNames),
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
      width: 140,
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
          ],
        ),
      ),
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

class _ShapeCard extends ConsumerWidget {
  const _ShapeCard({super.key, required this.shape});

  final GeoShape shape;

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
    final mine = err != null && err.contains("'${shape.name}'");
    final selected = s.selected == id;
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
                ],
              ),
              switch (shape.kind) {
                GeoShapeKind.rectangle => Wrap(
                  spacing: 8,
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
                    selected: shape.conductor,
                    onSelected: (v) => set((x) => x.copyWith(conductor: v)),
                  ),
                  if (shape.conductor) ...[
                    SizedBox(
                      width: 120,
                      child: _TextInput(
                        key: Key('$k.coil'),
                        label: context.l10n.field2dGeoCoilLabel,
                        value: shape.coil,
                        onChanged: (v) => set((x) => x.copyWith(coil: v)),
                      ),
                    ),
                    SegmentedButton<bool>(
                      key: Key('$k.direction'),
                      segments: const [
                        ButtonSegment(value: true, label: Text('+z')),
                        ButtonSegment(value: false, label: Text('−z')),
                      ],
                      selected: {shape.positive},
                      onSelectionChanged: (v) =>
                          set((x) => x.copyWith(positive: v.single)),
                    ),
                  ],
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
                    err,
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
    var r = Rect.fromPoints(shapes.first.$2.first, shapes.first.$2.first);
    for (final (_, pts) in shapes) {
      for (final p in pts) {
        r = r.expandToInclude(Rect.fromPoints(p, p));
      }
    }
    Rect? air;
    if (model.airBox) {
      final side = math.max(r.width, r.height) * model.airFactor;
      air = Rect.fromCenter(center: r.center, width: side, height: side);
      r = r.expandToInclude(air);
    }
    final w = math.max(r.width, 1e-12), h = math.max(r.height, 1e-12);
    final k = 0.92 * math.min(size.width / w, size.height / h);
    final o = Offset(
      (size.width - k * w) / 2 - k * r.left,
      (size.height + k * h) / 2 + k * r.top,
    );
    Offset map(Offset p) => Offset(o.dx + k * p.dx, o.dy - k * p.dy);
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
  const _PreviewAndCheck();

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
        Text(
          context.l10n.field2dGeoPreviewHeading,
          style: theme.textTheme.titleLarge,
        ),
        const SizedBox(height: 8),
        SizedBox(
          height: 320,
          child: DecoratedBox(
            decoration: BoxDecoration(
              border: Border.all(color: theme.colorScheme.outlineVariant),
            ),
            child: ClipRect(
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
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        Text(
          context.l10n.field2dGeoSolveHeading,
          style: theme.textTheme.titleLarge,
        ),
        const SizedBox(height: 8),
        Wrap(
          spacing: 12,
          runSpacing: 8,
          crossAxisAlignment: WrapCrossAlignment.end,
          children: [
            SizedBox(
              width: 240,
              child: DropdownButtonFormField<CustomSolveKind>(
                key: const Key('geo.solveKind'),
                initialValue: s.solveKind,
                isExpanded: true,
                decoration: InputDecoration(
                  labelText: context.l10n.field2dGeoSolveKindLabel,
                ),
                items: [
                  for (final k in CustomSolveKind.values)
                    DropdownMenuItem(
                      value: k,
                      child: Text(
                        customSolveLabel(k),
                        key: Key('geo.solveKind.${k.name}'),
                      ),
                    ),
                ],
                onChanged: (k) {
                  if (k != null) ctl.setSolveKind(k);
                },
              ),
            ),
            SizedBox(
              width: 200,
              child: DropdownButtonFormField<FieldQuantityDto>(
                key: ValueKey(('geo.quantity', s.solveKind)),
                initialValue: s.quantity,
                isExpanded: true,
                decoration: InputDecoration(
                  labelText: context.l10n.field2dQuantityLabel,
                ),
                items: [
                  for (final q in customQuantities(s.solveKind))
                    DropdownMenuItem(
                      value: q,
                      child: Text(fieldQuantityLabel(q)),
                    ),
                ],
                onChanged: (q) {
                  if (q != null) ctl.setQuantity(q);
                },
              ),
            ),
            if (s.solveKind != CustomSolveKind.electrostatic &&
                s.solveKind != CustomSolveKind.thermal)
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
              onPressed: s.valid && !s.busy && s.checkError == null
                  ? ctl.solve
                  : null,
              icon: const Icon(Icons.grid_on),
              label: Text(context.l10n.field2dGeoSolveButton),
            ),
          ],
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
            context.l10n.field2dGeoSolveFailed(s.solveError!),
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
          ),
        ],
      ],
    );
  }
}

/// Matrices or R'/L' of a solve and its field map.
class _SolveResult extends StatelessWidget {
  const _SolveResult({
    required this.prefix,
    required this.result,
    required this.showIsoLines,
    required this.onIsoLines,
  });

  final String prefix;
  final CustomSolveResultDto result;
  final bool showIsoLines;
  final ValueChanged<bool> onIsoLines;

  @override
  Widget build(BuildContext context) {
    final r = result;
    final theme = Theme.of(context);
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        if (r.lHPerM.isNotEmpty) ...[
          Text(
            context.l10n.field2dGeoInductancePerLength,
            style: theme.textTheme.titleSmall,
          ),
          matrixText('$prefix.l', r.coilNames, r.lHPerM, 'H/m'),
        ],
        if (r.cFPerM.isNotEmpty) ...[
          Text(
            context.l10n.field2dCapacitancePerLength,
            style: theme.textTheme.titleSmall,
          ),
          matrixText('$prefix.c', r.electrodeNames, r.cFPerM, 'F/m'),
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
        const SizedBox(height: 8),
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
        SizedBox(
          height: 400,
          child: FieldMapView(
            key: Key('$prefix.view'),
            map: r.maps.map,
            scale: ColorScale.linear,
            isoLines: showIsoLines ? r.maps.isoLines : const [],
          ),
        ),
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

class _GmshSection extends ConsumerWidget {
  const _GmshSection();

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final s = ref.watch(gmshProvider);
    final ctl = ref.read(gmshProvider.notifier);
    final theme = Theme.of(context);
    final p = s.preview;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        Text(context.l10n.field2dGmshTitle, style: theme.textTheme.titleLarge),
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
            child: CustomPaint(
              key: const Key('gmsh.preview'),
              painter: GmshPreviewPainter(p, theme.colorScheme.onSurface),
              child: const SizedBox.expand(),
            ),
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
              Text(
                context.l10n.field2dGmshBoundary(
                  b.name ?? context.l10n.field2dGmshGroupName(b.tag),
                  b.tag,
                  b.edges,
                ),
                key: Key('gmsh.boundary.${b.tag}'),
              ),
          ],
          const SizedBox(height: 8),
          Wrap(
            spacing: 12,
            crossAxisAlignment: WrapCrossAlignment.end,
            children: [
              SizedBox(
                width: 240,
                child: DropdownButtonFormField<FieldQuantityDto>(
                  key: const Key('gmsh.quantity'),
                  isExpanded: true,
                  initialValue: s.quantity,
                  decoration: InputDecoration(
                    labelText: context.l10n.field2dQuantityLabel,
                  ),
                  items: [
                    for (final q in const [
                      FieldQuantityDto.electricField,
                      FieldQuantityDto.potential,
                    ])
                      DropdownMenuItem(
                        value: q,
                        child: Text(fieldQuantityLabel(q)),
                      ),
                  ],
                  onChanged: (q) {
                    if (q != null) ctl.setQuantity(q);
                  },
                ),
              ),
              FilledButton.icon(
                key: const Key('gmsh.solve'),
                onPressed: !s.busy && s.fieldErrors.isEmpty ? ctl.solve : null,
                icon: const Icon(Icons.bolt),
                label: Text(context.l10n.field2dGmshSolveButton),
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
              context.l10n.field2dGeoSolveFailed(s.solveError!),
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
    return Wrap(
      key: Key(k),
      spacing: 12,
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
                    region.name ?? context.l10n.field2dGmshGroupName(region.id),
                    region.triangles,
                  ),
                  overflow: TextOverflow.ellipsis,
                ),
              ),
            ],
          ),
        ),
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
                DropdownMenuItem(value: r, child: Text(_gmshRoleLabel(r))),
            ],
            onChanged: (r) {
              if (r != null) {
                ctl.setRegion(
                  region.id,
                  (x) => (role: r, epsR: x.epsR, voltage: x.voltage),
                );
              }
            },
          ),
        ),
        if (setup.role == GmshRegionRole.dielectric)
          SizedBox(
            width: 110,
            child: FieldNumberField(
              fieldKey: '$k.epsR',
              label: 'ε_r',
              unit: '',
              prefix: false,
              value: setup.epsR,
              onChanged: (v) => ctl.setRegion(
                region.id,
                (x) => (role: x.role, epsR: v, voltage: x.voltage),
              ),
              onError: ctl.setFieldError,
            ),
          ),
        if (setup.role == GmshRegionRole.electrode)
          SizedBox(
            width: 110,
            child: FieldNumberField(
              fieldKey: '$k.voltage',
              label: 'U',
              unit: 'V',
              signed: true,
              value: setup.voltage,
              onChanged: (v) => ctl.setRegion(
                region.id,
                (x) => (role: x.role, epsR: x.epsR, voltage: v),
              ),
              onError: ctl.setFieldError,
            ),
          ),
      ],
    );
  }
}

/// Thermal boundary conditions (F6) of the model: convection or fixed temperature on a shape's
/// domain-boundary edges.
class _ThermalBoundaries extends ConsumerWidget {
  const _ThermalBoundaries({required this.model, required this.shapeNames});

  final GeoModel model;
  final List<String> shapeNames;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final ctl = ref.read(geometryProvider.notifier);
    final theme = Theme.of(context);
    final list = model.thermalBoundaries;
    void set(int i, GeoThermalBoundary b) => ctl.setModel(
      (x) => x.copyWith(thermalBoundaries: [...x.thermalBoundaries]..[i] = b),
    );
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        const SizedBox(height: 8),
        Text(
          context.l10n.field2dGeoThermalHeading,
          style: theme.textTheme.titleSmall,
        ),
        for (final (i, b) in list.indexed)
          Wrap(
            key: Key('geo.thermal.$i'),
            spacing: 8,
            crossAxisAlignment: WrapCrossAlignment.center,
            children: [
              SizedBox(
                width: 140,
                child: DropdownButtonFormField<String>(
                  key: Key('geo.thermal.$i.shape'),
                  initialValue: shapeNames.contains(b.shape) ? b.shape : null,
                  isExpanded: true,
                  decoration: InputDecoration(
                    labelText: context.l10n.field2dGeoShapeLabel,
                  ),
                  items: [
                    for (final n in shapeNames)
                      DropdownMenuItem(value: n, child: Text(n)),
                  ],
                  onChanged: (v) {
                    if (v != null) set(i, b.copyWith(shape: v));
                  },
                ),
              ),
              SizedBox(
                width: 170,
                child: DropdownButtonFormField<GeoThermalKind>(
                  key: Key('geo.thermal.$i.kind'),
                  initialValue: b.kind,
                  isExpanded: true,
                  decoration: InputDecoration(
                    labelText: context.l10n.field2dGeoThermalKindLabel,
                  ),
                  items: [
                    DropdownMenuItem(
                      value: GeoThermalKind.convection,
                      child: Text(context.l10n.field2dGeoThermalConvection),
                    ),
                    DropdownMenuItem(
                      value: GeoThermalKind.fixedTemperature,
                      child: Text(context.l10n.field2dGeoThermalFixed),
                    ),
                  ],
                  onChanged: (v) {
                    if (v != null) set(i, b.copyWith(kind: v));
                  },
                ),
              ),
              if (b.kind == GeoThermalKind.convection)
                SizedBox(
                  width: 120,
                  child: FieldNumberField(
                    fieldKey: 'geo.thermal.$i.h',
                    label: 'h',
                    unit: 'W/(m²·K)',
                    prefix: false,
                    value: b.h,
                    onChanged: (v) => set(i, b.copyWith(h: v)),
                    onError: ctl.setFieldError,
                  ),
                ),
              SizedBox(
                width: 120,
                child: FieldNumberField(
                  fieldKey: 'geo.thermal.$i.t',
                  label: b.kind == GeoThermalKind.convection ? 'T_amb' : 'T',
                  unit: '°C',
                  prefix: false,
                  signed: true,
                  value: b.t,
                  onChanged: (v) => set(i, b.copyWith(t: v)),
                  onError: ctl.setFieldError,
                ),
              ),
              IconButton(
                key: Key('geo.thermal.$i.delete'),
                tooltip: context.l10n.field2dGeoDeleteBoundaryTooltip,
                onPressed: () => ctl.setModel(
                  (x) => x.copyWith(
                    thermalBoundaries: [...x.thermalBoundaries]..removeAt(i),
                  ),
                ),
                icon: const Icon(Icons.delete_outline),
              ),
            ],
          ),
        Align(
          alignment: Alignment.centerLeft,
          child: TextButton.icon(
            key: const Key('geo.thermal.add'),
            onPressed: shapeNames.isEmpty
                ? null
                : () => ctl.setModel(
                    (x) => x.copyWith(
                      thermalBoundaries: [
                        ...x.thermalBoundaries,
                        GeoThermalBoundary(
                          name: currentL10n.field2dGeoThermalName(
                            x.thermalBoundaries.length + 1,
                          ),
                          shape: shapeNames.first,
                        ),
                      ],
                    ),
                  ),
            icon: const Icon(Icons.add),
            label: Text(context.l10n.field2dGeoAddThermalButton),
          ),
        ),
      ],
    );
  }
}
