// The stray field around the conductors of a 2D model: flux density over the distance, the distance from
// which on it stays below a value, and what it induces in a loop. Every number comes from
// jouleon-fem2d (`field2d_stray`); no physics here.
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:material_ui/material_ui.dart';

import '../encyclopedia/encyclopedia.dart';
import '../encyclopedia/book_button.dart';
import '../../../l10n/l10n.dart';
import '../../messages.dart';
import '../../platform_android.dart';
import '../../rust/stray.dart';
import '../../units.dart';
import '../../widgets/field_width.dart';
import '../../widgets/line_plot.dart';
import '../../widgets/outline_page.dart';
import 'field_controller.dart';
import 'field_page.dart' show FieldNumberField, fieldValue;

/// Points on the line; the field between them is smooth.
const _points = 201;

class StrayFieldCard extends ConsumerStatefulWidget {
  const StrayFieldCard({
    super.key,
    required this.source,
    required this.axisymmetric,
    required this.line,
    this.coils,
  });

  /// The conductors; `null` while an input is invalid.
  final StraySourceDto? source;

  /// Coils of a free model: the card asks for the coil, its frequency and its current. `null`: a
  /// template with inputs of its own.
  final List<String>? coils;
  final bool axisymmetric;

  /// Start and end of the line in m to begin with; the loop starts on it.
  final (Offset, Offset) line;

  @override
  ConsumerState<StrayFieldCard> createState() => _StrayFieldCardState();
}

class _StrayFieldCardState extends ConsumerState<StrayFieldCard> {
  late final Map<String, double> _v = {
    'fromX': _round(widget.line.$1.dx),
    'fromY': widget.line.$1.dy,
    'toX': _round(widget.line.$2.dx),
    'toY': widget.line.$2.dy,
    'bLimit': 100e-6,
    'goX': _round(Offset.lerp(widget.line.$1, widget.line.$2, 0.2)!.dx),
    'goY': widget.line.$1.dy,
    'backX': _round(Offset.lerp(widget.line.$1, widget.line.$2, 0.3)!.dx),
    'backY': widget.line.$1.dy,
    'length': 0.1,
    'turns': 1,
    'frequency': widget.source?.frequency ?? 100e3,
    'current': widget.source?.currentPeak ?? 1,
  };

  /// A starting value with three digits.
  static double _round(double v) => double.parse(v.toStringAsPrecision(3));

  final _errors = <String>{};
  String? _coil;
  bool _loop = true;
  int _token = 0;
  bool _busy = false;
  String? _error;

  /// The last result and what it was calculated from.
  (StrayResultDto, StraySourceDto, StrayRequestDto)? _result;

  @override
  void dispose() {
    _token++;
    super.dispose();
  }

  StraySourceDto? get _source {
    final s = widget.source;
    final coils = widget.coils;
    if (s == null || coils == null) return s;
    return StraySourceDto(
      modelJson: s.modelJson,
      coil: coils.contains(_coil) ? _coil : coils.first,
      frequency: _v['frequency']!,
      currentPeak: _v['current']!,
      refinement: s.refinement,
    );
  }

  StrayRequestDto get _request => StrayRequestDto(
    fromX: _v['fromX']!,
    fromY: _v['fromY']!,
    toX: _v['toX']!,
    toY: _v['toY']!,
    points: _points,
    bLimit: _v['bLimit'],
    victim: _loop
        ? StrayVictimDto(
            goX: _v['goX']!,
            goY: _v['goY']!,
            backX: _v['backX']!,
            backY: _v['backY']!,
            length: _v['length']!,
            turns: _v['turns']!,
          )
        : null,
  );

  Future<void> _compute(StraySourceDto source) async {
    final token = ++_token;
    final request = _request;
    setState(() {
      _busy = true;
      _error = null;
    });
    try {
      final r = await BackgroundRuns.guard(
        ref.read(fieldApiProvider).strayField(source, request),
      );
      if (token != _token) return;
      setState(() => _result = (r, source, request));
    } catch (e) {
      if (token != _token) return;
      setState(() {
        _result = null;
        _error = localizedError(e);
      });
    }
    if (token == _token) setState(() => _busy = false);
  }

  Widget _input(
    String key,
    String label,
    String unit, {
    bool signed = false,
    bool positive = true,
  }) => SizedBox(
    width: fieldWidthForLabel(context, label, min: 130),
    child: FieldNumberField(
      fieldKey: 'stray.$key',
      label: label,
      unit: unit,
      value: _v[key]!,
      signed: signed,
      positive: positive,
      onChanged: (v) => setState(() => _v[key] = v),
      onError: (k, bad) {
        if (!mounted) return;
        setState(() => bad ? _errors.add(k) : _errors.remove(k));
      },
    ),
  );

  Widget _row(List<Widget> children) => Padding(
    padding: const EdgeInsets.only(bottom: 8),
    child: Wrap(
      spacing: 12,
      runSpacing: 8,
      crossAxisAlignment: WrapCrossAlignment.end,
      children: children,
    ),
  );

  @override
  Widget build(BuildContext context) {
    final l = context.l10n;
    final small = Theme.of(context).textTheme.bodySmall;
    final axi = widget.axisymmetric;
    final (x, y) = axi ? ('r', 'z') : ('x', 'y');
    final source = _source;
    final coils = widget.coils;
    final r = _result;
    return Column(
      key: const Key('field.stray'),
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        WithBook(
          Article.fieldMagnetic,
          child: OutlineHeading(l.field2dStrayTitle),
        ),
        const SizedBox(height: 4),
        Text(l.field2dStrayHint, style: small),
        const SizedBox(height: 12),
        if (coils != null)
          _row([
            if (coils.length > 1)
              SizedBox(
                width: 160,
                child: DropdownButtonFormField<String>(
                  key: const Key('field.stray.coil'),
                  initialValue: coils.contains(_coil) ? _coil : coils.first,
                  decoration: InputDecoration(labelText: l.field2dGeoCoilLabel),
                  items: [
                    for (final c in coils)
                      DropdownMenuItem(value: c, child: Text(c)),
                  ],
                  onChanged: (c) => setState(() => _coil = c),
                ),
              ),
            _input('frequency', 'f', 'Hz', positive: false),
            _input('current', l.field2dCurrentPeakLabel, 'A'),
          ]),
        _row([
          _input('fromX', l.field2dStrayFrom(x), 'm', signed: true),
          _input('fromY', l.field2dStrayFrom(y), 'm', signed: true),
          _input('toX', l.field2dStrayTo(x), 'm', signed: true),
          _input('toY', l.field2dStrayTo(y), 'm', signed: true),
          _input('bLimit', l.field2dStrayLimit, 'T'),
        ]),
        SwitchListTile(
          key: const Key('field.stray.loop'),
          contentPadding: EdgeInsets.zero,
          title: Text(axi ? l.field2dStrayLoopCoaxial : l.field2dStrayLoop),
          value: _loop,
          onChanged: (v) => setState(() => _loop = v),
        ),
        if (_loop)
          _row([
            _input('goX', '${x}1', 'm', signed: true),
            _input('goY', '${y}1', 'm', signed: true),
            if (!axi) ...[
              _input('backX', '${x}2', 'm', signed: true),
              _input('backY', '${y}2', 'm', signed: true),
              _input('length', l.field2dStrayLength, 'm'),
            ],
            _input('turns', l.field2dStrayTurns, ''),
          ]),
        Align(
          alignment: Alignment.centerLeft,
          child: FilledButton.tonalIcon(
            key: const Key('field.stray.compute'),
            onPressed: source == null || _busy || _errors.isNotEmpty
                ? null
                : () => _compute(source),
            icon: const Icon(Icons.ssid_chart),
            label: Text(l.field2dStrayCompute),
          ),
        ),
        if (_busy)
          const Padding(
            key: Key('field.stray.busy'),
            padding: EdgeInsets.only(top: 12),
            child: LinearProgressIndicator(),
          ),
        if (_error case final e?)
          Padding(
            padding: const EdgeInsets.only(top: 12),
            child: Text(
              l.field2dFieldFailed(e),
              key: const Key('field.stray.error'),
              style: TextStyle(color: Theme.of(context).colorScheme.error),
            ),
          ),
        if (r != null) ...[
          if (r.$2 != source || r.$3 != _request)
            Padding(
              padding: const EdgeInsets.only(top: 12),
              child: Text(
                l.switchingOutdated,
                key: const Key('field.stray.outdated'),
                style: TextStyle(color: Theme.of(context).colorScheme.tertiary),
              ),
            ),
          const SizedBox(height: 12),
          _StrayResult(result: r.$1, request: r.$3),
        ],
      ],
    );
  }
}

class _StrayResult extends StatelessWidget {
  const _StrayResult({required this.result, required this.request});

  final StrayResultDto result;
  final StrayRequestDto request;

  @override
  Widget build(BuildContext context) {
    final l = context.l10n;
    final r = result;
    final small = Theme.of(context).textTheme.bodySmall;
    final induced = r.induced;
    return Column(
      key: const Key('field.stray.result'),
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        SizedBox(
          height: 280,
          child: LinePlot(
            key: const Key('field.stray.plot'),
            decimate: (lo, hi, _) => samplesInRange(r.distance, r.b, lo, hi),
            xStart: r.distance.first,
            xEnd: r.distance.last,
            xUnit: 'm',
            yUnit: 'T',
            showStatus: false,
            autofocus: false,
          ),
        ),
        Text(l.field2dStrayAxis, style: small),
        const SizedBox(height: 12),
        Wrap(
          spacing: 32,
          runSpacing: 8,
          children: [
            if (request.bLimit case final b?)
              fieldValue(
                'field.stray.below',
                l.field2dStrayBelow(formatSi(b, 'T')),
                switch (r.belowFrom) {
                  null => l.field2dStrayBeyond,
                  0 => l.field2dStrayEverywhere,
                  final d => formatSi(d, 'm'),
                },
              ),
            if (induced != null) ...[
              fieldValue(
                'field.stray.voltage',
                l.field2dStrayVoltage,
                formatSi(induced.voltage, 'V'),
              ),
              fieldValue(
                'field.stray.flux',
                l.field2dStrayFlux,
                formatSi(induced.fluxLinkage, 'Wb'),
              ),
              fieldValue(
                'field.stray.mutual',
                l.field2dStrayMutual,
                formatSi(induced.mutual, 'H'),
              ),
            ],
          ],
        ),
        const SizedBox(height: 8),
        Text(l.field2dStrayPeak, style: small),
        Text(
          r.axisymmetric ? l.field2dStrayNoteAxi : l.field2dStrayNotePlanar,
          key: const Key('field.stray.note'),
          style: small,
        ),
      ],
    );
  }
}
