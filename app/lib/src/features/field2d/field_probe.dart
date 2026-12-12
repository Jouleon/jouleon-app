// Field probe of a shown 2D field result (v2.14.0): a click or tap in the 2D field image adds
// a probe; its potential (A_z or φ), field vector (B or E) and region come from Rust
// (`jouleon_fem2d::probe` through the `FieldProbeSession` of jouleon-ffi). The probes are
// listed next to the image (below it on narrow windows) and marked on it.
//
// No physics: the session solves the field again from the inputs of the shown result and
// keeps it in Rust; Dart keeps the list of points and formats the values.
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:material_ui/material_ui.dart';

import '../../../l10n/l10n.dart';
import '../../messages.dart';
import '../../platform_android.dart';
import '../../rust/field_probe.dart';
import '../../units.dart';
import '../../widgets/field_map_view.dart';
import 'field_controller.dart';

/// How to open the probe session of one shown field result: the inputs of that solve,
/// captured when it was started. Compared by identity, so each solve has its own probes.
class FieldProbeSource {
  FieldProbeSource(this.open);

  /// Opens the session (solves the field once more in Rust).
  final Future<FieldProbeHandle> Function(FieldApi api, FieldRunControl control)
  open;
}

/// One probe of the list: its number (shown on the marker) and the values from Rust.
class FieldProbePoint {
  const FieldProbePoint({required this.number, required this.value});

  final int number;
  final FieldProbeDto value;
}

/// The probes of one field result.
class FieldProbeState {
  const FieldProbeState({
    this.probes = const [],
    this.next = 1,
    this.busy = false,
    this.error,
  });

  final List<FieldProbePoint> probes;

  /// Number of the next probe.
  final int next;

  /// A session is opened or a point is read.
  final bool busy;

  /// Error of the last probe (e.g. a point outside the model).
  final String? error;

  FieldProbeState copyWith({
    List<FieldProbePoint>? probes,
    int? next,
    bool? busy,
    String? Function()? error,
  }) => FieldProbeState(
    probes: probes ?? this.probes,
    next: next ?? this.next,
    busy: busy ?? this.busy,
    error: error != null ? error() : this.error,
  );
}

/// Probes of the field result of [FieldProbeSource]; the Rust session is opened on the first
/// probe and freed (or its solve cancelled) when the result is no longer shown.
final fieldProbeProvider = NotifierProvider.autoDispose
    .family<FieldProbeController, FieldProbeState, FieldProbeSource>(
      FieldProbeController.new,
    );

class FieldProbeController extends Notifier<FieldProbeState> {
  FieldProbeController(this.source);

  final FieldProbeSource source;

  /// The open session; `null` until the first probe (or after a failed open).
  FieldProbeHandle? _handle;
  FieldRunControl? _control;
  bool _disposed = false;

  @override
  FieldProbeState build() {
    ref.onDispose(() {
      _disposed = true;
      _control?.cancel();
      _handle?.dispose();
      _handle = null;
    });
    return const FieldProbeState();
  }

  /// Opens the Rust session; `null` if the controller was disposed meanwhile.
  Future<FieldProbeHandle?> _open() async {
    final api = ref.read(fieldApiProvider);
    final control = _control = api.newControl();
    final h = await BackgroundRuns.guard(source.open(api, control));
    if (_disposed) {
      h.dispose();
      return null;
    }
    return _handle = h;
  }

  /// Adds a probe at (x, y) in m (axisymmetric: r, z). Ignored while a probe is read.
  Future<void> add(double x, double y) async {
    if (state.busy || _disposed) return;
    state = state.copyWith(busy: true, error: () => null);
    try {
      final h = _handle ?? await _open();
      if (h == null) return;
      final v = await h.probe(x, y);
      if (_disposed) return;
      state = state.copyWith(
        busy: false,
        next: state.next + 1,
        probes: [
          ...state.probes,
          FieldProbePoint(number: state.next, value: v),
        ],
      );
    } catch (e) {
      if (_disposed) return;
      state = state.copyWith(busy: false, error: () => localizedError(e));
    }
  }

  /// Removes probe [number].
  void remove(int number) => state = state.copyWith(
    probes: [
      for (final p in state.probes)
        if (p.number != number) p,
    ],
  );

  /// Removes every probe; numbering starts again at 1.
  void clear() =>
      state = state.copyWith(probes: const [], next: 1, error: () => null);
}

/// The field image ([image], built with the probe markers and the click handler) with the
/// probe panel: side by side from 900 px width on, the panel below the image otherwise.
/// Without a [source] (a result without field probe) only the image, with [unsupportedNote]
/// below it when set.
class FieldProbeView extends ConsumerWidget {
  const FieldProbeView({
    super.key,
    required this.source,
    required this.height,
    required this.image,
    this.keyPrefix = 'field',
    this.unsupportedNote = false,
  });

  final FieldProbeSource? source;

  /// Height of the image in logical px.
  final double height;
  final Widget Function(
    List<FieldMapMarker> markers,
    void Function(double x, double y)? onPoint,
  )
  image;

  /// Prefix of the widget keys (`<prefix>.probe…`).
  final String keyPrefix;

  /// Shows [AppLocalizations.field2dProbeUnsupported] when [source] is `null`.
  final bool unsupportedNote;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final src = source;
    if (src == null) {
      return Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          SizedBox(height: height, child: image(const [], null)),
          if (unsupportedNote)
            Padding(
              padding: const EdgeInsets.only(top: 4),
              child: Text(
                context.l10n.field2dProbeUnsupported,
                key: Key('$keyPrefix.probe.unsupported'),
                style: Theme.of(context).textTheme.bodySmall,
              ),
            ),
        ],
      );
    }
    final s = ref.watch(fieldProbeProvider(src));
    final ctl = ref.read(fieldProbeProvider(src).notifier);
    final markers = [
      for (final p in s.probes)
        FieldMapMarker(x: p.value.x, y: p.value.y, label: '${p.number}'),
    ];
    final img = SizedBox(height: height, child: image(markers, ctl.add));
    final panel = _ProbePanel(state: s, ctl: ctl, keyPrefix: keyPrefix);
    return LayoutBuilder(
      builder: (context, box) => box.maxWidth >= 900
          ? Row(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Expanded(child: img),
                const SizedBox(width: 12),
                SizedBox(
                  width: 300,
                  height: height,
                  child: SingleChildScrollView(child: panel),
                ),
              ],
            )
          : Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [img, const SizedBox(height: 12), panel],
            ),
    );
  }
}

/// Symbols of the potential and the two field components of a probe kind.
({String pot, String fx, String fy, String abs, String potUnit, String fUnit})
_symbols(FieldProbeKind k) => switch (k) {
  FieldProbeKind.magnetostatic => (
    pot: 'A_z',
    fx: 'B_x',
    fy: 'B_y',
    abs: '|B|',
    potUnit: 'Wb/m',
    fUnit: 'T',
  ),
  FieldProbeKind.eddyCurrent => (
    pot: 'Â_z',
    fx: 'B̂_x',
    fy: 'B̂_y',
    abs: '|B̂|',
    potUnit: 'Wb/m',
    fUnit: 'T',
  ),
  FieldProbeKind.electrostatic => (
    pot: 'φ',
    fx: 'E_x',
    fy: 'E_y',
    abs: '|E|',
    potUnit: 'V',
    fUnit: 'V/m',
  ),
  FieldProbeKind.electrostaticAxisymmetric => (
    pot: 'φ',
    fx: 'E_r',
    fy: 'E_z',
    abs: '|E|',
    potUnit: 'V',
    fUnit: 'V/m',
  ),
};

class _ProbePanel extends StatelessWidget {
  const _ProbePanel({
    required this.state,
    required this.ctl,
    required this.keyPrefix,
  });

  final FieldProbeState state;
  final FieldProbeController ctl;
  final String keyPrefix;

  @override
  Widget build(BuildContext context) {
    final l = context.l10n;
    final theme = Theme.of(context);
    final p = keyPrefix;
    final eddy = state.probes.any(
      (q) => q.value.kind == FieldProbeKind.eddyCurrent,
    );
    return Column(
      key: Key('$p.probe.panel'),
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        Row(
          children: [
            Expanded(
              child: Text(
                l.field2dProbeTitle,
                style: theme.textTheme.titleSmall,
              ),
            ),
            if (state.probes.isNotEmpty)
              TextButton(
                key: Key('$p.probe.clear'),
                onPressed: ctl.clear,
                child: Text(l.field2dProbeClear),
              ),
          ],
        ),
        Text(l.field2dProbeHint, style: theme.textTheme.bodySmall),
        if (state.busy) ...[
          const SizedBox(height: 8),
          LinearProgressIndicator(key: Key('$p.probe.busy')),
          Text(l.field2dProbeBusy, style: theme.textTheme.bodySmall),
        ],
        if (state.error case final e?)
          Padding(
            padding: const EdgeInsets.only(top: 8),
            child: Text(
              l.field2dProbeFailed(e),
              key: Key('$p.probe.error'),
              style: TextStyle(color: theme.colorScheme.error),
            ),
          ),
        if (eddy)
          Padding(
            padding: const EdgeInsets.only(top: 8),
            child: Text(
              l.field2dProbePeakNote,
              style: theme.textTheme.bodySmall,
            ),
          ),
        const SizedBox(height: 8),
        for (final q in state.probes)
          _ProbeCard(
            key: Key('$p.probe.${q.number}'),
            point: q,
            keyPrefix: p,
            onRemove: () => ctl.remove(q.number),
          ),
      ],
    );
  }
}

class _ProbeCard extends StatelessWidget {
  const _ProbeCard({
    super.key,
    required this.point,
    required this.keyPrefix,
    required this.onRemove,
  });

  final FieldProbePoint point;
  final String keyPrefix;
  final VoidCallback onRemove;

  @override
  Widget build(BuildContext context) {
    final l = context.l10n;
    final theme = Theme.of(context);
    final v = point.value;
    final n = '${point.number}';
    final sym = _symbols(v.kind);
    final axi = v.kind == FieldProbeKind.electrostaticAxisymmetric;
    final x = formatSi(v.x, 'm', digits: 3);
    final y = formatSi(v.y, 'm', digits: 3);
    final region = switch ((v.regionName, v.material)) {
      (final name?, final material?) => l.field2dProbeRegionMaterial(
        name,
        material,
      ),
      (final name?, null) => l.field2dProbeRegion(name),
      _ => l.field2dProbeRegionId('${v.region}'),
    };
    String value(double re, double? im, String unit) =>
        im == null ? formatSi(re, unit) : formatSiComplex(re, im, unit);
    final rows = [
      (sym.pot, value(v.potential, v.potentialIm, sym.potUnit)),
      (sym.fx, value(v.fieldX, v.fieldXIm, sym.fUnit)),
      (sym.fy, value(v.fieldY, v.fieldYIm, sym.fUnit)),
      (sym.abs, formatSi(v.fieldAbs, sym.fUnit)),
    ];
    final p = '$keyPrefix.probe.$n';
    return Card(
      margin: const EdgeInsets.only(bottom: 8),
      child: Padding(
        padding: const EdgeInsets.fromLTRB(12, 4, 4, 8),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Row(
              children: [
                Expanded(
                  child: Text(
                    axi
                        ? l.field2dProbePointAxisymmetric(n, x, y)
                        : l.field2dProbePoint(n, x, y),
                    key: Key('$p.point'),
                    style: theme.textTheme.labelLarge,
                  ),
                ),
                IconButton(
                  key: Key('$p.remove'),
                  tooltip: l.field2dProbeRemove(n),
                  visualDensity: VisualDensity.compact,
                  icon: const Icon(Icons.close),
                  onPressed: onRemove,
                ),
              ],
            ),
            Text(
              region,
              key: Key('$p.region'),
              style: theme.textTheme.bodySmall,
            ),
            const SizedBox(height: 4),
            for (final (i, (s, t)) in rows.indexed)
              Text('$s = $t', key: Key('$p.value.$i')),
          ],
        ),
      ),
    );
  }
}
