// "Thermal" tab of the field page: a heat-conduction template (F6) with its SI inputs,
// convection h / T_amb, the heat source (uniform q, losses of an eddy-current solve, or the
// electro-thermal fixed point), and the temperature map with isotherms, T_max/T_min and the
// heat flow per boundary.
//
// Every number comes from jouleon-fem2d through jouleon-ffi (`field2d_thermal_controlled`);
// Dart only edits inputs and shows results.
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:material_ui/material_ui.dart';

import '../encyclopedia/encyclopedia.dart';
import '../encyclopedia/book_button.dart';
import '../../messages.dart';
import '../../platform_android.dart';
import '../../rust/api.dart';
import '../../units.dart';
import '../../widgets/colormap.dart';
import '../../widgets/field_3d_view.dart';
import '../../widgets/outline_page.dart';
import 'field_controller.dart';
import 'field_page.dart';
import '../../../l10n/l10n.dart';

/// One input of a thermal template (SI unit; `signed`: any finite value, e.g. °C).
typedef ThermalParam = ({
  String key,
  String label,
  String unit,
  bool prefix,
  bool signed,
});

ThermalParam _p(
  String key,
  String label,
  String unit, {
  bool prefix = true,
  bool signed = false,
}) => (key: key, label: label, unit: unit, prefix: prefix, signed: signed);

/// Label, description, inputs and defaults (SI) of each heat-conduction template.
typedef ThermalTemplateInfo = ({
  ThermalTemplateKind kind,
  String label,
  String description,
  List<ThermalParam> params,
  Map<String, double> defaults,
});

const _lambdaUnit = 'W/(m·K)';

/// The heat-conduction templates of jouleon-fem2d. Default values are generic example values
/// (copper, aluminium, a polymer insulation), not data of a real part.
List<ThermalTemplateInfo> get thermalTemplates => [
  (
    kind: ThermalTemplateKind.insulatedRoundWire,
    label: currentL10n.field2dThermalTemplateWireLabel,
    description: currentL10n.field2dThermalTemplateWireDescription,
    params: [
      _p('rWire', currentL10n.field2dThermalParamWireRadius, 'm'),
      _p('rInsulation', currentL10n.field2dThermalParamInsulationRadius, 'm'),
      _p(
        'lambdaWire',
        currentL10n.field2dThermalParamLambdaWire,
        _lambdaUnit,
        prefix: false,
      ),
      _p(
        'lambdaInsulation',
        currentL10n.field2dThermalParamLambdaInsulation,
        _lambdaUnit,
        prefix: false,
      ),
    ],
    defaults: {
      'rWire': 1e-3,
      'rInsulation': 1.5e-3,
      'lambdaWire': 400,
      'lambdaInsulation': 0.2,
    },
  ),
  (
    kind: ThermalTemplateKind.busbarOnPlate,
    label: currentL10n.field2dThermalTemplateBarLabel,
    description: currentL10n.field2dThermalTemplateBarDescription,
    params: [
      _p('width', currentL10n.field2dThermalParamBarWidth, 'm'),
      _p('thickness', currentL10n.field2dThermalParamBarThickness, 'm'),
      _p(
        'insulationThickness',
        currentL10n.field2dThermalParamInsulationThickness,
        'm',
      ),
      _p('plateWidth', currentL10n.field2dThermalParamPlateWidth, 'm'),
      _p('plateThickness', currentL10n.field2dThermalParamPlateThickness, 'm'),
      _p(
        'lambdaBar',
        currentL10n.field2dThermalParamLambdaBar,
        _lambdaUnit,
        prefix: false,
      ),
      _p(
        'lambdaInsulation',
        currentL10n.field2dThermalParamLambdaInsulation,
        _lambdaUnit,
        prefix: false,
      ),
      _p(
        'lambdaPlate',
        currentL10n.field2dThermalParamLambdaPlate,
        _lambdaUnit,
        prefix: false,
      ),
      _p(
        'tSink',
        currentL10n.field2dThermalParamSink,
        '°C',
        prefix: false,
        signed: true,
      ),
    ],
    defaults: {
      'width': 10e-3,
      'thickness': 2e-3,
      'insulationThickness': 0.2e-3,
      'plateWidth': 30e-3,
      'plateThickness': 3e-3,
      'lambdaBar': 390,
      'lambdaInsulation': 1,
      'lambdaPlate': 200,
      'tSink': 40,
    },
  ),
];

ThermalTemplateInfo thermalTemplateInfo(ThermalTemplateKind k) =>
    thermalTemplates.firstWhere((t) => t.kind == k);

/// Display text of a heat source.
String thermalSourceLabel(ThermalSourceKind k) => switch (k) {
  ThermalSourceKind.uniform => currentL10n.field2dThermalSourceUniform,
  ThermalSourceKind.losses => currentL10n.field2dThermalSourceLosses,
  ThermalSourceKind.electroThermal => currentL10n.field2dThermalSourceCoupled,
};

/// Largest refinement level offered (desktop; phones one less, smaller meshes).
const int thermalMaxRefinement = 4;

/// Immutable snapshot of the thermal tab.
class ThermalState {
  const ThermalState({
    required this.template,
    required this.values,
    required this.h,
    required this.tAmb,
    required this.fineness,
    required this.source,
    required this.q,
    required this.currentRms,
    required this.frequency,
    required this.sigma,
    required this.alpha,
    required this.refinement,
    this.fieldErrors = const {},
    this.busy = false,
    this.result,
    this.error,
    this.showIsoLines = true,
    this.scale = ColorScale.linear,
  });

  factory ThermalState.initial() => ThermalState(
    template: ThermalTemplateKind.insulatedRoundWire,
    values: {for (final t in thermalTemplates) t.kind: t.defaults},
    h: 10,
    tAmb: 25,
    fineness: 1,
    source: ThermalSourceKind.uniform,
    q: 1e7,
    currentRms: 10,
    frequency: 0,
    sigma: 5.8e7,
    alpha: 3.93e-3,
    refinement: 1,
  );

  final ThermalTemplateKind template;

  /// Entered values per template (SI units), kept when switching templates.
  final Map<ThermalTemplateKind, Map<String, double>> values;

  /// Heat transfer coefficient in W/(m²·K) and ambient temperature in °C.
  final double h, tAmb;

  /// Mesh fineness (dimensionless).
  final double fineness;
  final ThermalSourceKind source;

  /// Heat source density in W/m³ (uniform source).
  final double q;

  /// RMS current in A, frequency in Hz, σ (σ_20) in S/m, α in 1/K (loss sources).
  final double currentRms, frequency, sigma, alpha;
  final int refinement;
  final Set<String> fieldErrors;
  final bool busy;
  final ThermalResultDto? result;
  final String? error;
  final bool showIsoLines;
  final ColorScale scale;

  ThermalTemplateInfo get info => thermalTemplateInfo(template);
  Map<String, double> get currentValues => values[template]!;
  bool get valid => fieldErrors.isEmpty;

  ThermalState copyWith({
    ThermalTemplateKind? template,
    Map<ThermalTemplateKind, Map<String, double>>? values,
    double? h,
    double? tAmb,
    double? fineness,
    ThermalSourceKind? source,
    double? q,
    double? currentRms,
    double? frequency,
    double? sigma,
    double? alpha,
    int? refinement,
    Set<String>? fieldErrors,
    bool? busy,
    ThermalResultDto? Function()? result,
    String? Function()? error,
    bool? showIsoLines,
    ColorScale? scale,
  }) => ThermalState(
    template: template ?? this.template,
    values: values ?? this.values,
    h: h ?? this.h,
    tAmb: tAmb ?? this.tAmb,
    fineness: fineness ?? this.fineness,
    source: source ?? this.source,
    q: q ?? this.q,
    currentRms: currentRms ?? this.currentRms,
    frequency: frequency ?? this.frequency,
    sigma: sigma ?? this.sigma,
    alpha: alpha ?? this.alpha,
    refinement: refinement ?? this.refinement,
    fieldErrors: fieldErrors ?? this.fieldErrors,
    busy: busy ?? this.busy,
    result: result != null ? result() : this.result,
    error: error != null ? error() : this.error,
    showIsoLines: showIsoLines ?? this.showIsoLines,
    scale: scale ?? this.scale,
  );
}

/// The thermal template DTO of [s] (inputs not used by the template stay `null`).
ThermalTemplateDto thermalTemplateDto(ThermalState s) {
  final v = s.currentValues;
  final wire = s.template == ThermalTemplateKind.insulatedRoundWire;
  return ThermalTemplateDto(
    kind: s.template,
    rWire: wire ? v['rWire'] : null,
    rInsulation: wire ? v['rInsulation'] : null,
    lambdaWire: wire ? v['lambdaWire'] : null,
    width: wire ? null : v['width'],
    thickness: wire ? null : v['thickness'],
    insulationThickness: wire ? null : v['insulationThickness'],
    plateWidth: wire ? null : v['plateWidth'],
    plateThickness: wire ? null : v['plateThickness'],
    lambdaBar: wire ? null : v['lambdaBar'],
    lambdaPlate: wire ? null : v['lambdaPlate'],
    tSinkC: wire ? null : v['tSink'],
    lambdaInsulation: v['lambdaInsulation']!,
    h: s.h,
    tAmbC: s.tAmb,
    fineness: s.fineness,
  );
}

/// The heat source DTO of [s].
ThermalSourceDto thermalSourceDto(ThermalState s) => switch (s.source) {
  ThermalSourceKind.uniform => ThermalSourceDto(kind: s.source, qWPerM3: s.q),
  ThermalSourceKind.losses => ThermalSourceDto(
    kind: s.source,
    currentRms: s.currentRms,
    fHz: s.frequency,
    sigma: s.sigma,
  ),
  ThermalSourceKind.electroThermal => ThermalSourceDto(
    kind: s.source,
    currentRms: s.currentRms,
    fHz: s.frequency,
    sigma: s.sigma,
    alpha: s.alpha,
  ),
};

final thermalProvider = NotifierProvider<ThermalController, ThermalState>(
  ThermalController.new,
);

class ThermalController extends Notifier<ThermalState> {
  int _token = 0;
  FieldRunControl? _control;

  /// Progress of the running solve; `null` when nothing runs.
  FieldProgress? get progress => state.busy ? _control?.progress : null;

  @override
  ThermalState build() => ThermalState.initial();

  FieldApi get _api => ref.read(fieldApiProvider);

  void selectTemplate(ThermalTemplateKind t) {
    if (t == state.template) return;
    cancel();
    state = state.copyWith(
      template: t,
      fieldErrors: const {},
      result: () => null,
      error: () => null,
    );
  }

  void setValue(String key, double v) {
    final values = {...state.values};
    values[state.template] = {...state.currentValues, key: v};
    state = state.copyWith(values: values);
  }

  void setH(double v) => state = state.copyWith(h: v);
  void setTAmb(double v) => state = state.copyWith(tAmb: v);
  void setFineness(double v) => state = state.copyWith(fineness: v);
  void setSource(ThermalSourceKind k) => state = state.copyWith(source: k);
  void setQ(double v) => state = state.copyWith(q: v);
  void setCurrentRms(double v) => state = state.copyWith(currentRms: v);
  void setFrequency(double v) => state = state.copyWith(frequency: v);
  void setSigma(double v) => state = state.copyWith(sigma: v);
  void setAlpha(double v) => state = state.copyWith(alpha: v);
  void setRefinement(int r) => state = state.copyWith(refinement: r);
  void setShowIsoLines(bool v) => state = state.copyWith(showIsoLines: v);
  void setScale(ColorScale s) => state = state.copyWith(scale: s);

  void setFieldError(String key, bool hasError) {
    if (!ref.mounted) return;
    if (state.fieldErrors.contains(key) == hasError) return;
    final e = {...state.fieldErrors};
    hasError ? e.add(key) : e.remove(key);
    state = state.copyWith(fieldErrors: e);
  }

  /// Solves the temperature field of the current template.
  Future<void> compute() async {
    if (!state.valid) return;
    final token = ++_token;
    _control?.cancel();
    final control = _control = _api.newControl();
    final s = state;
    state = s.copyWith(busy: true, error: () => null);
    try {
      final r = await BackgroundRuns.guard(
        _api.thermal(
          thermalTemplateDto(s),
          thermalSourceDto(s),
          refinement: s.refinement,
          maxTriangles: fieldMaxTriangles,
          isoLines: fieldIsoLines,
          control: control,
        ),
      );
      if (token != _token) return;
      state = state.copyWith(busy: false, result: () => r);
    } catch (e) {
      if (token != _token) return;
      state = state.copyWith(busy: false, error: () => localizedError(e));
    }
  }

  /// context.l10n.field2dCancelButton: stops the solve in Rust and drops its result.
  void cancel() {
    _token++;
    _control?.cancel();
    _control = null;
    if (state.busy) state = state.copyWith(busy: false);
  }
}

/// The "Thermal" tab.
class ThermalTab extends ConsumerWidget {
  const ThermalTab({super.key});

  @override
  Widget build(BuildContext context, WidgetRef ref) => fieldTabLayout(
    context,
    inputs: const [_ThermalInputs()],
    results: const [_ThermalResults()],
  );
}

class _ThermalInputs extends ConsumerWidget {
  const _ThermalInputs();

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final s = ref.watch(thermalProvider);
    final ctl = ref.read(thermalProvider.notifier);
    final theme = Theme.of(context);
    Widget number(
      String key,
      String label,
      String unit,
      double value,
      ValueChanged<double> onChanged, {
      bool prefix = true,
      bool signed = false,
      bool positive = true,
    }) => FieldNumberField(
      fieldKey: 'thermal.$key',
      label: label,
      unit: unit,
      value: value,
      prefix: prefix,
      signed: signed,
      positive: positive,
      onChanged: onChanged,
      onError: ctl.setFieldError,
    );
    final loss = s.source != ThermalSourceKind.uniform;
    return Column(
      key: ValueKey(s.template),
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        WithBook(
          Article.fieldThermal,
          child: OutlineHeading(context.l10n.field2dThermalTitle),
        ),
        const SizedBox(height: 12),
        DropdownButtonFormField<ThermalTemplateKind>(
          key: const Key('thermal.template'),
          initialValue: s.template,
          isExpanded: true,
          decoration: InputDecoration(
            labelText: context.l10n.field2dTemplateLabel,
          ),
          items: [
            for (final t in thermalTemplates)
              DropdownMenuItem(
                value: t.kind,
                child: Text(
                  t.label,
                  key: Key('thermal.template.${t.kind.name}'),
                ),
              ),
          ],
          onChanged: (t) {
            if (t != null) ctl.selectTemplate(t);
          },
        ),
        const SizedBox(height: 4),
        Text(s.info.description, style: theme.textTheme.bodySmall),
        fieldHeading(context.l10n.field2dThermalGeometryHeading),
        for (final p in s.info.params)
          number(
            p.key,
            p.label,
            p.unit,
            s.currentValues[p.key]!,
            (v) => ctl.setValue(p.key, v),
            prefix: p.prefix,
            signed: p.signed,
          ),
        fieldHeading(context.l10n.field2dThermalBoundaryHeading),
        number(
          'h',
          context.l10n.field2dThermalHLabel,
          'W/(m²·K)',
          s.h,
          ctl.setH,
          prefix: false,
        ),
        number(
          'tAmb',
          context.l10n.field2dThermalTAmbLabel,
          '°C',
          s.tAmb,
          ctl.setTAmb,
          prefix: false,
          signed: true,
        ),
        fieldHeading(context.l10n.field2dThermalSourceHeading),
        DropdownButtonFormField<ThermalSourceKind>(
          key: const Key('thermal.source'),
          initialValue: s.source,
          isExpanded: true,
          decoration: InputDecoration(
            labelText: context.l10n.field2dThermalSourceLabel,
          ),
          items: [
            for (final k in ThermalSourceKind.values)
              DropdownMenuItem(value: k, child: Text(thermalSourceLabel(k))),
          ],
          onChanged: (k) {
            if (k != null) ctl.setSource(k);
          },
        ),
        if (!loss)
          number('q', context.l10n.field2dThermalQLabel, 'W/m³', s.q, ctl.setQ)
        else ...[
          number(
            'currentRms',
            context.l10n.field2dThermalCurrentLabel,
            'A',
            s.currentRms,
            ctl.setCurrentRms,
          ),
          number(
            'frequency',
            context.l10n.field2dThermalFrequencyLabel,
            'Hz',
            s.frequency,
            ctl.setFrequency,
            positive: false,
          ),
          number(
            'sigma',
            s.source == ThermalSourceKind.electroThermal
                ? context.l10n.field2dThermalSigma20Label
                : context.l10n.field2dParamSigma,
            'S/m',
            s.sigma,
            ctl.setSigma,
          ),
          if (s.source == ThermalSourceKind.electroThermal)
            number(
              'alpha',
              context.l10n.field2dThermalAlphaLabel,
              '1/K',
              s.alpha,
              ctl.setAlpha,
              prefix: false,
              signed: true,
            ),
          Padding(
            padding: const EdgeInsets.only(top: 4),
            child: Text(
              context.l10n.field2dThermalLossNote,
              style: theme.textTheme.bodySmall,
            ),
          ),
        ],
        fieldHeading(context.l10n.field2dThermalMeshHeading),
        number(
          'fineness',
          context.l10n.field2dThermalFinenessLabel,
          '',
          s.fineness,
          ctl.setFineness,
          prefix: false,
        ),
        DropdownButtonFormField<int>(
          key: const Key('thermal.refinement'),
          initialValue: s.refinement,
          decoration: InputDecoration(
            labelText: context.l10n.field2dRefinementLabel,
          ),
          items: [
            for (var r = 0; r <= thermalMaxRefinement; r++)
              DropdownMenuItem(value: r, child: Text('$r')),
          ],
          onChanged: (r) {
            if (r != null) ctl.setRefinement(r);
          },
        ),
        const SizedBox(height: 12),
        FilledButton.icon(
          key: const Key('thermal.compute'),
          onPressed: s.valid && !s.busy ? ctl.compute : null,
          icon: const Icon(Icons.thermostat),
          label: Text(context.l10n.field2dThermalComputeButton),
        ),
        if (s.busy) ...[
          const SizedBox(height: 12),
          FieldProgressBar(progress: () => ctl.progress),
          Row(
            children: [
              Expanded(child: Text(context.l10n.field2dBusyInRust)),
              TextButton(
                key: const Key('thermal.cancel'),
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

/// Display text of one boundary of the result.
String thermalBoundaryLabel(ThermalBoundaryHeatDto b) => switch (b.kind) {
  ThermalBoundaryKindDto.fixedTemperature =>
    currentL10n.field2dThermalBoundarySink(formatCelsius(b.tC)),
  ThermalBoundaryKindDto.convection =>
    currentL10n.field2dThermalBoundaryConvection(
      formatSiAny(b.h ?? 0, 'W/(m²·K)'),
      formatCelsius(b.tC),
    ),
};

class _ThermalResults extends ConsumerWidget {
  const _ThermalResults();

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final s = ref.watch(thermalProvider);
    final ctl = ref.read(thermalProvider.notifier);
    final theme = Theme.of(context);
    final r = s.result;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        WithBook(
          Article.fieldThermal,
          child: OutlineHeading(context.l10n.field2dThermalResultsHeading),
        ),
        const SizedBox(height: 8),
        if (s.error != null)
          Text(
            context.l10n.field2dThermalFailed(
              withoutCalculationFailed(s.error!),
            ),
            key: const Key('thermal.error'),
            style: TextStyle(color: theme.colorScheme.error),
          ),
        if (r == null)
          SizedBox(
            height: 120,
            child: Center(
              child: Text(
                context.l10n.field2dThermalNoResult,
                key: Key('thermal.empty'),
              ),
            ),
          )
        else ...[
          Wrap(
            spacing: 32,
            runSpacing: 8,
            children: [
              fieldValue('thermal.tMax', 'T_max', formatCelsius(r.tMaxC)),
              fieldValue('thermal.tMin', 'T_min', formatCelsius(r.tMinC)),
              fieldValue(
                'thermal.tConductor',
                context.l10n.field2dThermalConductorMean,
                formatCelsius(r.conductorTC),
              ),
              fieldValue(
                'thermal.source',
                context.l10n.field2dThermalSourcePerLength,
                formatSi(r.sourceWPerM, 'W/m'),
              ),
              if (r.rOhmPerM case final rp?)
                fieldValue('thermal.rPerM', "R'", formatSi(rp, 'Ω/m')),
              if (r.sigmaSPerM case final sg?)
                fieldValue('thermal.sigma', 'σ(T)', formatSi(sg, 'S/m')),
              if (r.iterations case final it?)
                fieldValue(
                  'thermal.iterations',
                  context.l10n.field2dThermalIterations,
                  '$it',
                ),
            ],
          ),
          const SizedBox(height: 12),
          Text(
            context.l10n.field2dThermalHeatFlows,
            style: theme.textTheme.titleSmall,
          ),
          for (final (i, b) in r.boundaries.indexed)
            Text(
              '${thermalBoundaryLabel(b)}: ${formatSi(b.heatWPerM, 'W/m')}',
              key: Key('thermal.boundary.$i'),
            ),
          Text(
            context.l10n.field2dThermalEnergyBalance(
              formatSi(r.energyBalanceErrorWPerM, 'W/m', digits: 2),
            ),
            style: theme.textTheme.bodySmall,
          ),
          const SizedBox(height: 8),
          Row(
            children: [
              Expanded(
                child: Text(
                  context.l10n.field2dThermalInfo(
                    r.maps.map.values.length,
                    r.maps.map.trianglesSolved,
                  ),
                  key: const Key('thermal.info'),
                  style: theme.textTheme.bodySmall,
                ),
              ),
              if (r.maps.isoLines.isNotEmpty)
                FilterChip(
                  key: const Key('thermal.isoLines'),
                  label: Text(context.l10n.field2dThermalIsotherms),
                  selected: s.showIsoLines,
                  onSelected: ctl.setShowIsoLines,
                ),
            ],
          ),
          const SizedBox(height: 8),
          SizedBox(
            height: 480,
            child: FieldMapPanel(
              keyPrefix: 'thermal',
              map: r.maps.map,
              kind: Field3dKind.planar,
              scale: s.scale,
              isoLines: s.showIsoLines ? r.maps.isoLines : const [],
            ),
          ),
        ],
      ],
    );
  }
}
