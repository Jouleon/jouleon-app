// "Transient" tab of the field page: an F5 template (stranded coax loop or solid round wire)
// driven by a current sine, a current step or a voltage step through a series resistor, with
// i(t), v(t), P(t) and W_mag(t) on the shared waveform plot.
//
// Every number comes from jouleon-fem2d / jouleon-core through jouleon-ffi
// (`field2d_transient_controlled`); the waveforms stay in Rust and are decimated per view.
// On phones the run is limited in time steps and mesh size (strategy §6.7: large F5 runs on
// the desktop only); Rust checks the limits and names them in its message.
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:material_ui/material_ui.dart';

import '../../messages.dart';
import '../../platform.dart';
import '../../platform_android.dart';
import '../../rust/api.dart';
import '../../units.dart';
import '../results/results_providers.dart' show WaveformSource;
import '../results/waveform_panel.dart';
import 'field_controller.dart';
import 'field_page.dart';

/// One input of a transient template (SI unit).
typedef TransientParam = ({String key, String label, String unit, bool prefix});

TransientParam _p(
  String key,
  String label,
  String unit, {
  bool prefix = true,
}) => (key: key, label: label, unit: unit, prefix: prefix);

/// Label, description, inputs and defaults (SI) of each transient template.
typedef TransientTemplateInfo = ({
  TransientTemplateKind kind,
  String label,
  String description,
  List<TransientParam> params,
  Map<String, double> defaults,
});

/// The F5 templates of jouleon-fem2d (generic example dimensions).
final List<TransientTemplateInfo> transientTemplates = [
  (
    kind: TransientTemplateKind.strandedCoaxLoop,
    label: 'Koax-Schleife (Litze)',
    description:
        'Innenleiter und Rückleiter als Litze mit N Windungen (gleichmäßige '
        'Stromdichte, keine Wirbelströme), Widerstand R_s.',
    params: [
      _p('rInner', 'r_i (Innenleiter)', 'm'),
      _p('rOuterInner', 'r_a1 (Rückleiter innen)', 'm'),
      _p('rOuterOuter', 'r_a2 (Rückleiter außen)', 'm'),
      _p('turns', 'N (Windungen)', '', prefix: false),
      _p('rDc', 'R_s (Wicklungswiderstand)', 'Ω'),
    ],
    defaults: {
      'rInner': 1e-3,
      'rOuterInner': 3e-3,
      'rOuterOuter': 4e-3,
      'turns': 10,
      'rDc': 0.01,
    },
  ),
  (
    kind: TransientTemplateKind.solidRoundWire,
    label: 'Massiver Runddraht',
    description:
        'Massiver Draht mit koaxialem Rückleiter (Stromverdrängung); das Netz löst '
        'die Eindringtiefe bei f_Netz auf.',
    params: [
      _p('radius', 'r (Drahtradius)', 'm'),
      _p('rReturn', 'r_R (Rückleiter)', 'm'),
      _p('sigma', 'σ (Leitfähigkeit)', 'S/m'),
      _p('muR', 'μ_r', '', prefix: false),
      _p('fMesh', 'f_Netz (Auslegungsfrequenz)', 'Hz'),
    ],
    defaults: {
      'radius': 1e-3,
      'rReturn': 5e-3,
      'sigma': 5.8e7,
      'muR': 1,
      'fMesh': 10e3,
    },
  ),
];

TransientTemplateInfo transientTemplateInfo(TransientTemplateKind k) =>
    transientTemplates.firstWhere((t) => t.kind == k);

String transientDriveLabel(TransientDriveKind k) => switch (k) {
  TransientDriveKind.currentSine => 'Strom: Sinus',
  TransientDriveKind.currentStep => 'Strom: Sprung',
  TransientDriveKind.voltageStep => 'Spannungssprung über R',
};

/// Limits of a run on the desktop and on phones (strategy §6.7).
const desktopTransientLimits = TransientLimitsDto(
  maxSteps: 100000,
  maxTriangles: 200000,
);
const mobileTransientLimits = TransientLimitsDto(
  maxSteps: 2000,
  maxTriangles: 20000,
);

/// Limits for the current platform ([isDesktopPlatform]).
TransientLimitsDto transientLimits() =>
    isDesktopPlatform ? desktopTransientLimits : mobileTransientLimits;

/// Immutable snapshot of the transient tab.
class TransientState {
  const TransientState({
    required this.template,
    required this.values,
    required this.lengthZ,
    required this.fineness,
    required this.drive,
    required this.amplitude,
    required this.frequency,
    required this.rSeries,
    required this.tStop,
    required this.h,
    required this.refinement,
    this.fieldErrors = const {},
    this.busy = false,
    this.result,
    this.error,
  });

  factory TransientState.initial() => TransientState(
    template: TransientTemplateKind.strandedCoaxLoop,
    values: {for (final t in transientTemplates) t.kind: t.defaults},
    lengthZ: 0.5,
    fineness: 1,
    drive: TransientDriveKind.voltageStep,
    amplitude: 1,
    frequency: 10e3,
    rSeries: 0.1,
    tStop: 500e-6,
    h: 5e-6,
    refinement: 0,
  );

  final TransientTemplateKind template;
  final Map<TransientTemplateKind, Map<String, double>> values;

  /// Model depth in m and mesh fineness (dimensionless).
  final double lengthZ, fineness;
  final TransientDriveKind drive;

  /// Amplitude (A, or V for the voltage step), sine frequency in Hz, series resistance in Ω,
  /// end time and step in s.
  final double amplitude, frequency, rSeries, tStop, h;
  final int refinement;
  final Set<String> fieldErrors;
  final bool busy;
  final TransientRunResult? result;
  final String? error;

  TransientTemplateInfo get info => transientTemplateInfo(template);
  Map<String, double> get currentValues => values[template]!;
  bool get valid => fieldErrors.isEmpty;

  TransientState copyWith({
    TransientTemplateKind? template,
    Map<TransientTemplateKind, Map<String, double>>? values,
    double? lengthZ,
    double? fineness,
    TransientDriveKind? drive,
    double? amplitude,
    double? frequency,
    double? rSeries,
    double? tStop,
    double? h,
    int? refinement,
    Set<String>? fieldErrors,
    bool? busy,
    TransientRunResult? Function()? result,
    String? Function()? error,
  }) => TransientState(
    template: template ?? this.template,
    values: values ?? this.values,
    lengthZ: lengthZ ?? this.lengthZ,
    fineness: fineness ?? this.fineness,
    drive: drive ?? this.drive,
    amplitude: amplitude ?? this.amplitude,
    frequency: frequency ?? this.frequency,
    rSeries: rSeries ?? this.rSeries,
    tStop: tStop ?? this.tStop,
    h: h ?? this.h,
    refinement: refinement ?? this.refinement,
    fieldErrors: fieldErrors ?? this.fieldErrors,
    busy: busy ?? this.busy,
    result: result != null ? result() : this.result,
    error: error != null ? error() : this.error,
  );
}

TransientTemplateDto transientTemplateDto(TransientState s) {
  final v = s.currentValues;
  final coax = s.template == TransientTemplateKind.strandedCoaxLoop;
  return TransientTemplateDto(
    kind: s.template,
    rInner: coax ? v['rInner'] : null,
    rOuterInner: coax ? v['rOuterInner'] : null,
    rOuterOuter: coax ? v['rOuterOuter'] : null,
    turns: coax ? v['turns'] : null,
    rDc: coax ? v['rDc'] : null,
    radius: coax ? null : v['radius'],
    rReturn: coax ? null : v['rReturn'],
    sigma: coax ? null : v['sigma'],
    muR: coax ? null : v['muR'],
    fMesh: coax ? null : v['fMesh'],
    lengthZ: s.lengthZ,
    fineness: s.fineness,
  );
}

TransientDriveDto transientDriveDto(TransientState s) => TransientDriveDto(
  kind: s.drive,
  amplitude: s.amplitude,
  fHz: s.drive == TransientDriveKind.currentSine ? s.frequency : null,
  rSeriesOhm: s.drive == TransientDriveKind.voltageStep ? s.rSeries : null,
  tStop: s.tStop,
  h: s.h,
);

final transientProvider = NotifierProvider<TransientController, TransientState>(
  TransientController.new,
);

class TransientController extends Notifier<TransientState> {
  int _token = 0;
  FieldRunControl? _control;
  // The source shown now; kept outside [state] so onDispose may free it.
  WaveformSource? _source;

  FieldProgress? get progress => state.busy ? _control?.progress : null;

  @override
  TransientState build() {
    ref.onDispose(() => _source?.dispose());
    return TransientState.initial();
  }

  FieldApi get _api => ref.read(fieldApiProvider);

  void selectTemplate(TransientTemplateKind t) {
    if (t == state.template) return;
    cancel();
    _setResult(null);
    state = state.copyWith(
      template: t,
      fieldErrors: const {},
      error: () => null,
    );
  }

  void setValue(String key, double v) {
    final values = {...state.values};
    values[state.template] = {...state.currentValues, key: v};
    state = state.copyWith(values: values);
  }

  void setLengthZ(double v) => state = state.copyWith(lengthZ: v);
  void setFineness(double v) => state = state.copyWith(fineness: v);
  void setDrive(TransientDriveKind k) => state = state.copyWith(drive: k);
  void setAmplitude(double v) => state = state.copyWith(amplitude: v);
  void setFrequency(double v) => state = state.copyWith(frequency: v);
  void setRSeries(double v) => state = state.copyWith(rSeries: v);
  void setTStop(double v) => state = state.copyWith(tStop: v);
  void setH(double v) => state = state.copyWith(h: v);
  void setRefinement(int r) => state = state.copyWith(refinement: r);

  void setFieldError(String key, bool hasError) {
    if (state.fieldErrors.contains(key) == hasError) return;
    final e = {...state.fieldErrors};
    hasError ? e.add(key) : e.remove(key);
    state = state.copyWith(fieldErrors: e);
  }

  void _setResult(TransientRunResult? r) {
    final old = state.result;
    state = state.copyWith(result: () => r);
    _source = r?.source;
    if (old != null && !identical(old, r)) old.source.dispose();
  }

  /// Runs the transient of the current template with the platform's limits.
  Future<void> compute() async {
    if (!state.valid) return;
    final token = ++_token;
    _control?.cancel();
    final control = _control = _api.newControl();
    final s = state;
    state = s.copyWith(busy: true, error: () => null);
    try {
      final r = await BackgroundRuns.guard(
        _api.transient(
          transientTemplateDto(s),
          transientDriveDto(s),
          refinement: s.refinement,
          limits: transientLimits(),
          control: control,
        ),
      );
      if (token != _token) {
        r.source.dispose();
        return;
      }
      state = state.copyWith(busy: false);
      _setResult(r);
    } catch (e) {
      if (token != _token) return;
      state = state.copyWith(busy: false, error: () => germanError(e));
    }
  }

  void cancel() {
    _token++;
    _control?.cancel();
    _control = null;
    if (state.busy) state = state.copyWith(busy: false);
  }
}

/// The "Transient" tab.
class TransientTab extends ConsumerWidget {
  const TransientTab({super.key});

  @override
  Widget build(BuildContext context, WidgetRef ref) => fieldTabLayout(
    context,
    inputs: const _TransientInputs(),
    results: const [_TransientResults()],
  );
}

class _TransientInputs extends ConsumerWidget {
  const _TransientInputs();

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final s = ref.watch(transientProvider);
    final ctl = ref.read(transientProvider.notifier);
    final theme = Theme.of(context);
    final limits = transientLimits();
    final desktop = isDesktopPlatform;
    Widget heading(String t) => Padding(
      padding: const EdgeInsets.only(top: 20, bottom: 4),
      child: Text(t, style: theme.textTheme.titleMedium),
    );
    Widget number(
      String key,
      String label,
      String unit,
      double value,
      ValueChanged<double> onChanged, {
      bool prefix = true,
      bool signed = false,
    }) => FieldNumberField(
      fieldKey: 'transient.$key',
      label: label,
      unit: unit,
      value: value,
      prefix: prefix,
      signed: signed,
      onChanged: onChanged,
      onError: ctl.setFieldError,
    );
    final voltage = s.drive == TransientDriveKind.voltageStep;
    return Column(
      key: ValueKey(s.template),
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        Text('Transiente Feldrechnung (F5)', style: theme.textTheme.titleLarge),
        const SizedBox(height: 12),
        DropdownButtonFormField<TransientTemplateKind>(
          key: const Key('transient.template'),
          initialValue: s.template,
          isExpanded: true,
          decoration: const InputDecoration(labelText: 'Vorlage'),
          items: [
            for (final t in transientTemplates)
              DropdownMenuItem(
                value: t.kind,
                child: Text(
                  t.label,
                  key: Key('transient.template.${t.kind.name}'),
                ),
              ),
          ],
          onChanged: (t) {
            if (t != null) ctl.selectTemplate(t);
          },
        ),
        const SizedBox(height: 4),
        Text(s.info.description, style: theme.textTheme.bodySmall),
        heading('Geometrie und Material'),
        for (final p in s.info.params)
          number(
            p.key,
            p.label,
            p.unit,
            s.currentValues[p.key]!,
            (v) => ctl.setValue(p.key, v),
            prefix: p.prefix,
          ),
        number('lengthZ', 'l_z (Modelltiefe)', 'm', s.lengthZ, ctl.setLengthZ),
        heading('Anregung'),
        DropdownButtonFormField<TransientDriveKind>(
          key: const Key('transient.drive'),
          initialValue: s.drive,
          isExpanded: true,
          decoration: const InputDecoration(labelText: 'Anregung'),
          items: [
            for (final k in TransientDriveKind.values)
              DropdownMenuItem(
                value: k,
                child: Text(
                  transientDriveLabel(k),
                  key: Key('transient.drive.${k.name}'),
                ),
              ),
          ],
          onChanged: (k) {
            if (k != null) ctl.setDrive(k);
          },
        ),
        number(
          'amplitude',
          voltage ? 'U (Sprungspannung)' : 'Î (Amplitude des Stroms)',
          voltage ? 'V' : 'A',
          s.amplitude,
          ctl.setAmplitude,
          signed: true,
        ),
        if (s.drive == TransientDriveKind.currentSine)
          number(
            'frequency',
            'f (Frequenz)',
            'Hz',
            s.frequency,
            ctl.setFrequency,
          ),
        if (voltage)
          number(
            'rSeries',
            'R (Vorwiderstand)',
            'Ω',
            s.rSeries,
            ctl.setRSeries,
          ),
        heading('Zeitraster und Netz'),
        number('tStop', 't_end (Endzeit)', 's', s.tStop, ctl.setTStop),
        number('h', 'h (Zeitschritt)', 's', s.h, ctl.setH),
        number(
          'fineness',
          'Netzfeinheit',
          '',
          s.fineness,
          ctl.setFineness,
          prefix: false,
        ),
        DropdownButtonFormField<int>(
          key: const Key('transient.refinement'),
          initialValue: s.refinement,
          decoration: const InputDecoration(
            labelText: 'Verfeinerung (jede ×4 Dreiecke)',
          ),
          items: [
            for (var r = 0; r <= (desktop ? 3 : 1); r++)
              DropdownMenuItem(value: r, child: Text('$r')),
          ],
          onChanged: (r) {
            if (r != null) ctl.setRefinement(r);
          },
        ),
        if (!desktop)
          Padding(
            padding: const EdgeInsets.only(top: 8),
            child: Text(
              'Auf Mobilgeräten begrenzt: höchstens ${limits.maxSteps} Zeitschritte '
              'und ${limits.maxTriangles} Dreiecke. Große F5-Rechnungen nur am '
              'Desktop.',
              key: const Key('transient.mobileLimit'),
              style: theme.textTheme.bodySmall,
            ),
          ),
        const SizedBox(height: 12),
        FilledButton.icon(
          key: const Key('transient.compute'),
          onPressed: s.valid && !s.busy ? ctl.compute : null,
          icon: const Icon(Icons.timeline),
          label: const Text('Transiente berechnen'),
        ),
        if (s.busy) ...[
          const SizedBox(height: 12),
          FieldProgressBar(progress: () => ctl.progress),
          Row(
            children: [
              const Expanded(child: Text('Wird in Rust berechnet …')),
              TextButton(
                key: const Key('transient.cancel'),
                onPressed: ctl.cancel,
                child: const Text('Abbrechen'),
              ),
            ],
          ),
        ],
      ],
    );
  }
}

class _TransientResults extends ConsumerWidget {
  const _TransientResults();

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final s = ref.watch(transientProvider);
    final theme = Theme.of(context);
    final r = s.result;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        Text('Kurvenformen', style: theme.textTheme.titleLarge),
        const SizedBox(height: 8),
        if (s.error != null)
          Text(
            'Rechnung fehlgeschlagen: ${s.error}',
            key: const Key('transient.error'),
            style: TextStyle(color: theme.colorScheme.error),
          ),
        if (r == null)
          const SizedBox(
            height: 120,
            child: Center(
              child: Text(
                'Noch keine Transiente berechnet.',
                key: Key('transient.empty'),
              ),
            ),
          )
        else ...[
          Wrap(
            spacing: 32,
            runSpacing: 8,
            children: [
              fieldValue(
                'transient.iEnd',
                'i(t_end)',
                formatSi(r.summary.iEndA, 'A'),
              ),
              fieldValue(
                'transient.vEnd',
                'v(t_end)',
                formatSi(r.summary.vEndV, 'V'),
              ),
              fieldValue(
                'transient.pEnd',
                'P(t_end)',
                formatSi(r.summary.pEndW, 'W'),
              ),
              fieldValue(
                'transient.wMag',
                'W_mag(t_end)',
                formatSi(r.summary.wMagEndJ, 'J'),
              ),
            ],
          ),
          const SizedBox(height: 4),
          Text(
            '${r.summary.steps} Zeitschritte · ${r.summary.triangles} Dreiecke · '
            'numerische Dämpfung ${formatSi(r.summary.wNumEndJ, 'J')}',
            key: const Key('transient.info'),
            style: theme.textTheme.bodySmall,
          ),
          const SizedBox(height: 8),
          WaveformPanel(key: ObjectKey(r), source: r.source),
        ],
      ],
    );
  }
}
