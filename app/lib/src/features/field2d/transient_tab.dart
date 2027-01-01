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

import '../encyclopedia/encyclopedia.dart';
import '../encyclopedia/book_button.dart';
import '../../device_limits.dart';
import '../../messages.dart';
import '../../platform.dart';
import '../../platform_android.dart';
import '../../rust/api.dart';
import '../../units.dart';
import '../../widgets/outline_page.dart';
import '../results/results_providers.dart' show WaveformSource;
import '../results/waveform_panel.dart';
import 'field_controller.dart';
import 'field_page.dart';
import '../../../l10n/l10n.dart';

export '../../device_limits.dart'
    show desktopTransientLimits, mobileTransientLimits, transientLimits;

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
List<TransientTemplateInfo> get transientTemplates => [
  (
    kind: TransientTemplateKind.strandedCoaxLoop,
    label: currentL10n.field2dTransientTemplateCoilLabel,
    description: currentL10n.field2dTransientTemplateCoilDescription,
    params: [
      _p('rInner', currentL10n.field2dTransientParamCoaxInner, 'm'),
      _p('rOuterInner', currentL10n.field2dTransientParamReturnInner, 'm'),
      _p('rOuterOuter', currentL10n.field2dTransientParamReturnOuter, 'm'),
      _p('turns', currentL10n.field2dTransientParamTurns, '', prefix: false),
      _p('rDc', currentL10n.field2dTransientParamRs, 'Ω'),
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
    label: currentL10n.field2dTransientTemplateWireLabel,
    description: currentL10n.field2dTransientTemplateWireDescription,
    params: [
      _p('radius', currentL10n.field2dParamWireRadius, 'm'),
      _p('rReturn', currentL10n.field2dTransientParamReturn, 'm'),
      _p('sigma', currentL10n.field2dParamSigma, 'S/m'),
      _p('muR', 'μ_r', '', prefix: false),
      _p('fMesh', currentL10n.field2dTransientParamFMesh, 'Hz'),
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
  TransientDriveKind.currentSine => currentL10n.field2dTransientDriveSine,
  TransientDriveKind.currentStep => currentL10n.field2dTransientDriveStep,
  TransientDriveKind.voltageStep => currentL10n.field2dTransientDriveVoltage,
};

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
    if (!ref.mounted) return;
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
    final clock = Stopwatch()..start();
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
      // The speed of this run feeds the duration estimate of the next one.
      recordTransientRun(r.summary.steps, r.summary.triangles, clock.elapsed);
      state = state.copyWith(busy: false);
      _setResult(r);
    } catch (e) {
      if (token != _token) return;
      state = state.copyWith(busy: false, error: () => localizedError(e));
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
    inputs: const [_TransientInputs()],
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
    final steps = transientStepCount(s.tStop, s.h);
    final overLimit = steps != null && steps > limits.maxSteps;
    final estimate = steps == null
        ? null
        : estimateTransientDuration(
            steps,
            s.result?.summary.triangles ?? limits.maxTriangles,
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
        WithBook(
          Article.fieldTransient,
          child: OutlineHeading(context.l10n.field2dTransientTitle),
        ),
        const SizedBox(height: 12),
        DropdownButtonFormField<TransientTemplateKind>(
          key: const Key('transient.template'),
          initialValue: s.template,
          isExpanded: true,
          decoration: InputDecoration(
            labelText: context.l10n.field2dTemplateLabel,
          ),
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
        fieldHeading(context.l10n.field2dGeometryAndMaterial),
        for (final p in s.info.params)
          number(
            p.key,
            p.label,
            p.unit,
            s.currentValues[p.key]!,
            (v) => ctl.setValue(p.key, v),
            prefix: p.prefix,
          ),
        number(
          'lengthZ',
          context.l10n.field2dGeoDepthLabel,
          'm',
          s.lengthZ,
          ctl.setLengthZ,
        ),
        fieldHeading(context.l10n.field2dTransientDriveHeading),
        DropdownButtonFormField<TransientDriveKind>(
          key: const Key('transient.drive'),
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
        fieldHeading(context.l10n.field2dTransientTimeHeading),
        number(
          'tStop',
          context.l10n.field2dTransientEndLabel,
          's',
          s.tStop,
          ctl.setTStop,
        ),
        number('h', context.l10n.field2dTransientStepLabel, 's', s.h, ctl.setH),
        number(
          'fineness',
          context.l10n.field2dThermalFinenessLabel,
          '',
          s.fineness,
          ctl.setFineness,
          prefix: false,
        ),
        DropdownButtonFormField<int>(
          key: const Key('transient.refinement'),
          initialValue: s.refinement,
          decoration: InputDecoration(
            labelText: context.l10n.field2dRefinementLabel,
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
              context.l10n.field2dTransientMobileLimit(
                limits.maxSteps,
                limits.maxTriangles,
              ),
              key: const Key('transient.mobileLimit'),
              style: theme.textTheme.bodySmall,
            ),
          ),
        // Duration estimate from the step count and the speed of the last run on this
        // device; the mesh size is that of the last run, else the triangle limit.
        if (steps != null && overLimit)
          Padding(
            padding: const EdgeInsets.only(top: 8),
            child: Text(
              context.l10n.field2dTransientOverLimit(
                steps,
                limits.maxSteps,
                formatDurationApprox(estimate!),
              ),
              key: const Key('transient.overLimit'),
              style: theme.textTheme.bodySmall?.copyWith(
                color: theme.colorScheme.error,
              ),
            ),
          )
        else if (steps != null && !desktop)
          Padding(
            padding: const EdgeInsets.only(top: 4),
            child: Text(
              context.l10n.field2dTransientEstimate(
                steps,
                formatDurationApprox(estimate!),
              ),
              key: const Key('transient.estimate'),
              style: theme.textTheme.bodySmall,
            ),
          ),
        const SizedBox(height: 12),
        FilledButton.icon(
          key: const Key('transient.compute'),
          onPressed: s.valid && !s.busy && !overLimit ? ctl.compute : null,
          icon: const Icon(Icons.timeline),
          label: Text(context.l10n.field2dTransientComputeButton),
        ),
        if (s.busy) ...[
          const SizedBox(height: 12),
          FieldProgressBar(progress: () => ctl.progress),
          Row(
            children: [
              Expanded(child: Text(context.l10n.field2dBusyInRust)),
              TextButton(
                key: const Key('transient.cancel'),
                onPressed: ctl.cancel,
                child: Text(context.l10n.field2dCancelButton),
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
        WithBook(
          Article.fieldTransient,
          child: OutlineHeading(context.l10n.field2dTransientWaveforms),
        ),
        const SizedBox(height: 8),
        if (s.error != null)
          Text(
            context.l10n.field2dTransientFailed(
              withoutCalculationFailed(s.error!),
            ),
            key: const Key('transient.error'),
            style: TextStyle(color: theme.colorScheme.error),
          ),
        if (r == null)
          SizedBox(
            height: 120,
            child: Center(
              child: Text(
                context.l10n.field2dTransientNoResult,
                key: Key('transient.empty'),
              ),
            ),
          )
        else
          TransientRunView(prefix: 'transient', result: r),
      ],
    );
  }
}

/// End values, run size and waveform plot of a finished F5 run (template or free geometry);
/// value keys are `<prefix>.iEnd`, `.vEnd`, `.pEnd`, `.wMag` and `.info`.
class TransientRunView extends StatelessWidget {
  const TransientRunView({
    super.key,
    required this.prefix,
    required this.result,
  });

  final String prefix;
  final TransientRunResult result;

  @override
  Widget build(BuildContext context) {
    final r = result;
    final theme = Theme.of(context);
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        Wrap(
          spacing: 32,
          runSpacing: 8,
          children: [
            fieldValue(
              '$prefix.iEnd',
              'i(t_end)',
              formatSi(r.summary.iEndA, 'A'),
            ),
            fieldValue(
              '$prefix.vEnd',
              'v(t_end)',
              formatSi(r.summary.vEndV, 'V'),
            ),
            fieldValue(
              '$prefix.pEnd',
              'P(t_end)',
              formatSi(r.summary.pEndW, 'W'),
            ),
            fieldValue(
              '$prefix.wMag',
              'W_mag(t_end)',
              formatSi(r.summary.wMagEndJ, 'J'),
            ),
          ],
        ),
        const SizedBox(height: 4),
        Text(
          context.l10n.field2dTransientInfo(
            r.summary.steps,
            r.summary.triangles,
            formatSi(r.summary.wNumEndJ, 'J'),
          ),
          key: Key('$prefix.info'),
          style: theme.textTheme.bodySmall,
        ),
        const SizedBox(height: 8),
        WaveformPanel(key: ObjectKey(r), source: r.source),
      ],
    );
  }
}
