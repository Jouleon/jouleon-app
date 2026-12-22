// "Messkette" page (release 2.14.0, #308 A4): what a controller or a data logger sees of a
// signal. A test signal (DC plus two tones, e.g. an inductor current with its switching
// ripple) passes an optional sensor (sensitivity, offset, one pole, noise, input range,
// output rails) and a converter (data rate, sinc filter of order 0 to 5 with decimation,
// input range, bits, noise). The page shows the key figures (LSB, noise, group delay), the
// chain response at the two tones with their alias frequency, the converter samples against
// the input and the frequency response of the chain.
//
// No physics here: the signal samples, the chain and every number are Rust
// (`measurement_chain_run` in jouleon-ffi, `jouleon_core::measurement`). Dart only holds the
// form values and maps the results to tables and plots.
import 'dart:typed_data';

import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:material_ui/material_ui.dart';

import '../../messages.dart';
import '../../rust/measurement.dart';
import '../../units.dart';
import '../../widgets/line_plot.dart';
import '../studies/study_widgets.dart' show SiField;
import '../../layout.dart';
import '../../../l10n/l10n.dart';

/// Bridge call of the page; tests may override it.
class MeasurementApi {
  const MeasurementApi();

  Future<MeasurementChainResultDto> run(MeasurementChainInputDto input) =>
      measurementChainRun(input: input);
}

final measurementApiProvider = Provider<MeasurementApi>(
  (ref) => const MeasurementApi(),
);

/// Points of the frequency-response sweep (0 Hz … f_max).
const measurementResponsePoints = 801;

/// What the signal is: the unit of the input (and of the sensor's sensitivity, V per unit).
enum MeasurementQuantity {
  current('A'),
  voltage('V');

  const MeasurementQuantity(this.unit);

  /// SI unit of the input signal.
  final String unit;
}

/// Form values of the page. Numbers are SI values; `null` means empty or not a number (an
/// optional field may be empty, a required one blocks the run).
class MeasurementForm {
  const MeasurementForm({
    required this.values,
    this.quantity = MeasurementQuantity.current,
    this.sensorOn = true,
    this.sincOrder = 3,
  });

  /// Example chain (generic values, no part): an inductor current of 10 A DC with a 50 Hz
  /// tone of 5 A and a 20.1 kHz ripple of 2 A, a 50 mV/A sensor with 100 kHz bandwidth and a
  /// 16-bit sinc³ converter at 25.6 kHz over 0 … 3.3 V.
  static const example = MeasurementForm(
    values: {
      'dc': 10,
      'amplitude': 5,
      'frequency': 50,
      'rippleAmplitude': 2,
      'rippleFrequency': 20.1e3,
      'duration': 40e-3,
      'step': null,
      'sensitivity': 0.05,
      'offset': 1.65,
      'fBw': 100e3,
      'sensorNoise': 0,
      'inputRange': 30,
      'railMin': 0,
      'railMax': 3.3,
      'fData': 25.6e3,
      'vMin': 0,
      'vMax': 3.3,
      'bits': 16,
      'adcNoise': 0,
      'seed': null,
      'fMax': null,
    },
  );

  final Map<String, double?> values;
  final MeasurementQuantity quantity;

  /// `false`: the signal is already the converter input voltage (unit V).
  final bool sensorOn;

  /// Order N of the sinc filter, 0 … 5.
  final int sincOrder;

  /// Unit of the input signal and of the estimate.
  String get inputUnit => sensorOn ? quantity.unit : 'V';

  MeasurementForm copyWith({
    Map<String, double?>? values,
    MeasurementQuantity? quantity,
    bool? sensorOn,
    int? sincOrder,
  }) => MeasurementForm(
    values: values ?? this.values,
    quantity: quantity ?? this.quantity,
    sensorOn: sensorOn ?? this.sensorOn,
    sincOrder: sincOrder ?? this.sincOrder,
  );
}

/// Fields that may be left empty.
const _optional = {'step', 'inputRange', 'railMin', 'railMax', 'seed', 'fMax'};

/// Fields of the sensor (ignored while the sensor is off).
const _sensorFields = {
  'sensitivity',
  'offset',
  'fBw',
  'sensorNoise',
  'inputRange',
  'railMin',
  'railMax',
};

/// Integer fields.
const _integers = {'bits', 'seed'};

/// State of the page: the form, the last result (or error) and whether a run is going on.
class MeasurementState {
  const MeasurementState({
    this.form = MeasurementForm.example,
    this.result,
    this.resultUnit = 'A',
    this.error,
    this.running = false,
  });

  final MeasurementForm form;
  final MeasurementChainResultDto? result;

  /// Input unit the [result] was computed with.
  final String resultUnit;

  /// Localized error text of the last failed run.
  final String? error;
  final bool running;
}

final measurementProvider =
    NotifierProvider<MeasurementController, MeasurementState>(
      MeasurementController.new,
    );

class MeasurementController extends Notifier<MeasurementState> {
  @override
  MeasurementState build() => const MeasurementState();

  MeasurementForm get _form => state.form;

  void _setForm(MeasurementForm f) => state = MeasurementState(
    form: f,
    result: state.result,
    resultUnit: state.resultUnit,
    error: state.error,
    running: state.running,
  );

  void setValue(String key, double? v) =>
      _setForm(_form.copyWith(values: {..._form.values, key: v}));

  void setQuantity(MeasurementQuantity q) =>
      _setForm(_form.copyWith(quantity: q));

  void setSensorOn(bool on) => _setForm(_form.copyWith(sensorOn: on));

  void setSincOrder(int n) => _setForm(_form.copyWith(sincOrder: n));

  /// The keys of required fields that are empty or not a valid number.
  Set<String> invalidFields() {
    final f = _form;
    return {
      for (final e in f.values.entries)
        if (f.sensorOn || !_sensorFields.contains(e.key))
          if ((e.value == null && !_optional.contains(e.key)) ||
              (e.value != null &&
                  _integers.contains(e.key) &&
                  (e.value! < 0 || e.value! != e.value!.roundToDouble())))
            e.key,
    };
  }

  /// The bridge input of the form; `null` while a required field is invalid.
  MeasurementChainInputDto? input() {
    if (invalidFields().isNotEmpty) return null;
    final f = _form;
    double v(String k) => f.values[k]!;
    return MeasurementChainInputDto(
      sensor: f.sensorOn
          ? MeasurementSensorDto(
              sensitivity: v('sensitivity'),
              offset: v('offset'),
              fBw: v('fBw'),
              noiseRms: v('sensorNoise'),
              inputRange: f.values['inputRange'],
              railMin: f.values['railMin'],
              railMax: f.values['railMax'],
            )
          : null,
      converter: MeasurementConverterDto(
        fData: v('fData'),
        sincOrder: f.sincOrder,
        vMin: v('vMin'),
        vMax: v('vMax'),
        bits: v('bits').round(),
        noiseRms: v('adcNoise'),
      ),
      signal: MeasurementSignalDto(
        dc: v('dc'),
        amplitude: v('amplitude'),
        frequency: v('frequency'),
        rippleAmplitude: v('rippleAmplitude'),
        rippleFrequency: v('rippleFrequency'),
        duration: v('duration'),
        step: f.values['step'],
      ),
      seed: f.values['seed']?.round(),
      responseFMax: f.values['fMax'],
      responsePoints: measurementResponsePoints,
    );
  }

  /// Runs the chain in Rust. Does nothing while a field is invalid or a run is going on.
  Future<void> run() async {
    final input = this.input();
    if (input == null || state.running) return;
    final unit = _form.inputUnit;
    state = MeasurementState(
      form: _form,
      result: state.result,
      resultUnit: state.resultUnit,
      running: true,
    );
    try {
      final r = await ref.read(measurementApiProvider).run(input);
      state = MeasurementState(form: _form, result: r, resultUnit: unit);
    } catch (e) {
      state = MeasurementState(
        form: _form,
        result: state.result,
        resultUnit: state.resultUnit,
        error: localizedError(e),
      );
    }
  }
}

/// The measurement-chain page: inputs on the left (stacked above the results on narrow
/// windows), key figures, tone table and plots on the right.
class MeasurementPage extends ConsumerWidget {
  const MeasurementPage({super.key});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final l10n = context.l10n;
    final st = ref.watch(measurementProvider);
    final controller = ref.read(measurementProvider.notifier);
    final canRun = controller.input() != null && !st.running;
    final inputs = _Inputs(form: st.form, canRun: canRun, running: st.running);
    final results = _Results(state: st);
    return CallbackShortcuts(
      bindings: {
        const SingleActivator(LogicalKeyboardKey.enter, control: true):
            controller.run,
      },
      child: Scaffold(
        key: const Key('measurement.page'),
        appBar: isInPane(context)
            ? null
            : AppBar(title: Text(l10n.measurementTitle)),
        body: LayoutBuilder(
          builder: (context, c) {
            // Desktop first: inputs and results side by side; stacked on narrow windows.
            final wide = c.maxWidth > 900;
            if (wide) {
              return Row(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  SizedBox(
                    width: 380,
                    child: SingleChildScrollView(
                      key: const Key('measurement.inputs'),
                      padding: const EdgeInsets.all(16),
                      child: inputs,
                    ),
                  ),
                  const VerticalDivider(width: 1),
                  Expanded(
                    child: SingleChildScrollView(
                      padding: const EdgeInsets.all(16),
                      child: results,
                    ),
                  ),
                ],
              );
            }
            return SingleChildScrollView(
              key: const Key('measurement.inputs'),
              padding: const EdgeInsets.all(16),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [inputs, const SizedBox(height: 24), results],
              ),
            );
          },
        ),
      ),
    );
  }
}

class _Inputs extends ConsumerWidget {
  const _Inputs({
    required this.form,
    required this.canRun,
    required this.running,
  });

  final MeasurementForm form;
  final bool canRun;
  final bool running;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final l10n = context.l10n;
    final theme = Theme.of(context);
    final c = ref.read(measurementProvider.notifier);
    final u = form.inputUnit;
    Widget field(
      String key,
      String label,
      String unit, {
      bool optional = false,
      bool prefix = true,
    }) => SiField(
      key: Key('measurement.$key'),
      label: label,
      value: form.values[key],
      unit: unit,
      width: 170,
      optional: optional,
      prefix: prefix,
      onChanged: (v) => c.setValue(key, v),
    );
    Widget section(String title, List<Widget> children, {String? hint}) =>
        Padding(
          padding: const EdgeInsets.only(bottom: 16),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Text(title, style: theme.textTheme.titleMedium),
              if (hint != null) ...[
                const SizedBox(height: 4),
                Text(hint, style: theme.textTheme.bodySmall),
              ],
              const SizedBox(height: 8),
              Wrap(spacing: 8, runSpacing: 12, children: children),
            ],
          ),
        );
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        Text(l10n.measurementIntro, style: theme.textTheme.bodySmall),
        const SizedBox(height: 12),
        section(
          l10n.measurementSignalHeading,
          hint: l10n.measurementSignalHint,
          [
            if (form.sensorOn)
              SegmentedButton<MeasurementQuantity>(
                key: const Key('measurement.quantity'),
                segments: [
                  ButtonSegment(
                    value: MeasurementQuantity.current,
                    label: Text(l10n.measurementQuantityCurrent),
                  ),
                  ButtonSegment(
                    value: MeasurementQuantity.voltage,
                    label: Text(l10n.measurementQuantityVoltage),
                  ),
                ],
                selected: {form.quantity},
                onSelectionChanged: (s) => c.setQuantity(s.first),
              ),
            field('dc', l10n.measurementDcLabel, u),
            field('amplitude', l10n.measurementAmplitudeLabel, u),
            field('frequency', l10n.measurementFrequencyLabel, 'Hz'),
            field('rippleAmplitude', l10n.measurementRippleAmplitudeLabel, u),
            field(
              'rippleFrequency',
              l10n.measurementRippleFrequencyLabel,
              'Hz',
            ),
            field('duration', l10n.measurementDurationLabel, 's'),
            field('step', l10n.measurementStepLabel, 's', optional: true),
          ],
        ),
        SwitchListTile(
          key: const Key('measurement.sensorOn'),
          contentPadding: EdgeInsets.zero,
          title: Text(l10n.measurementSensorOnLabel),
          subtitle: Text(l10n.measurementSensorOnHint),
          value: form.sensorOn,
          onChanged: c.setSensorOn,
        ),
        if (form.sensorOn)
          section(l10n.measurementSensorHeading, [
            field('sensitivity', l10n.measurementSensitivityLabel, 'V/$u'),
            field('offset', l10n.measurementOffsetLabel, 'V'),
            field('fBw', l10n.measurementBandwidthLabel, 'Hz'),
            field('sensorNoise', l10n.measurementSensorNoiseLabel, 'V'),
            field(
              'inputRange',
              l10n.measurementInputRangeLabel,
              u,
              optional: true,
            ),
            field('railMin', l10n.measurementRailMinLabel, 'V', optional: true),
            field('railMax', l10n.measurementRailMaxLabel, 'V', optional: true),
          ]),
        section(l10n.measurementConverterHeading, [
          field('fData', l10n.measurementDataRateLabel, 'Hz'),
          SizedBox(
            width: 170,
            child: DropdownButtonFormField<int>(
              key: const Key('measurement.sincOrder'),
              initialValue: form.sincOrder,
              isExpanded: true,
              decoration: InputDecoration(
                labelText: l10n.measurementSincOrderLabel,
                isDense: true,
              ),
              items: [
                for (var n = 0; n <= 5; n++)
                  DropdownMenuItem(
                    value: n,
                    child: Text(
                      n == 0
                          ? l10n.measurementSincOrderHold
                          : l10n.measurementSincOrderValue(n),
                    ),
                  ),
              ],
              onChanged: (n) {
                if (n != null) c.setSincOrder(n);
              },
            ),
          ),
          field('vMin', l10n.measurementVMinLabel, 'V'),
          field('vMax', l10n.measurementVMaxLabel, 'V'),
          field('bits', l10n.measurementBitsLabel, '', prefix: false),
          field('adcNoise', l10n.measurementConverterNoiseLabel, 'V'),
        ]),
        section(
          l10n.measurementOptionsHeading,
          hint: l10n.measurementOptionsHint,
          [
            field(
              'seed',
              l10n.measurementSeedLabel,
              '',
              optional: true,
              prefix: false,
            ),
            field('fMax', l10n.measurementFMaxLabel, 'Hz', optional: true),
          ],
        ),
        FilledButton.icon(
          key: const Key('measurement.run'),
          onPressed: canRun ? c.run : null,
          icon: running
              ? const SizedBox(
                  width: 16,
                  height: 16,
                  child: CircularProgressIndicator(strokeWidth: 2),
                )
              : const Icon(Icons.play_arrow),
          label: Text(l10n.measurementRunButton),
        ),
        if (!canRun && !running) ...[
          const SizedBox(height: 8),
          Text(
            l10n.measurementInvalidHint,
            key: const Key('measurement.invalid'),
            style: theme.textTheme.bodySmall!.copyWith(
              color: theme.colorScheme.error,
            ),
          ),
        ],
      ],
    );
  }
}

class _Results extends StatelessWidget {
  const _Results({required this.state});

  final MeasurementState state;

  @override
  Widget build(BuildContext context) {
    final l10n = context.l10n;
    final theme = Theme.of(context);
    final r = state.result;
    final error = state.error;
    final children = <Widget>[
      if (error != null)
        Padding(
          padding: const EdgeInsets.only(bottom: 12),
          child: Text(
            l10n.measurementErrorText(error),
            key: const Key('measurement.error'),
            style: TextStyle(color: theme.colorScheme.error),
          ),
        ),
      if (r == null && error == null)
        Text(l10n.measurementEmptyText, key: const Key('measurement.empty')),
      if (r != null) ..._resultWidgets(context, r, state.resultUnit),
    ];
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: children,
    );
  }

  List<Widget> _resultWidgets(
    BuildContext context,
    MeasurementChainResultDto r,
    String u,
  ) {
    final l10n = context.l10n;
    final theme = Theme.of(context);
    final gainUnit = 'V/$u';
    final rows = <(String, String)>[
      (l10n.measurementLsbLabel, formatSi(r.lsbV, 'V')),
      (l10n.measurementLsbInputLabel, formatSi(r.lsbInput, u)),
      (
        l10n.measurementQuantizationNoiseLabel,
        formatSi(r.quantizationNoiseRmsV, 'V'),
      ),
      (l10n.measurementNoiseLabel, formatSi(r.noiseRmsV, 'V')),
      (l10n.measurementGroupDelayLabel, formatSi(r.groupDelay, 's')),
      if (r.sensorNoiseBandwidth != null)
        (
          l10n.measurementNoiseBandwidthLabel,
          formatSi(r.sensorNoiseBandwidth!, 'Hz'),
        ),
      if (r.sensorNoiseDensity != null)
        (
          l10n.measurementNoiseDensityLabel,
          formatSi(r.sensorNoiseDensity!, 'V/√Hz'),
        ),
      (l10n.measurementInputStepLabel, formatSi(r.inputStep, 's')),
      (l10n.measurementInputSamplesLabel, '${r.inputSamples}'),
      (l10n.measurementSamplesLabel, '${r.samplesTotal}'),
      (l10n.measurementOverrangeLabel, '${r.overrange}'),
      if (r.sensorNoiseBandwidth != null) ...[
        (l10n.measurementInputClippedLabel, '${r.sensorInputClipped}'),
        (l10n.measurementOutputClippedLabel, '${r.sensorOutputClipped}'),
      ],
    ];
    final clipped =
        r.overrange + r.sensorInputClipped + r.sensorOutputClipped > 0;
    final t = r.times;
    final est = r.estimate;
    final x = r.input.x;
    final y = r.input.y;
    final f = Float64List.fromList([for (final p in r.response) p.f]);
    final gain = Float64List.fromList([for (final p in r.response) p.gain]);
    final phase = Float64List.fromList([for (final p in r.response) p.phase]);
    final tEnd = x.isEmpty ? (t.isEmpty ? 1.0 : t.last) : x.last;
    return [
      Text(l10n.measurementFiguresHeading, style: theme.textTheme.titleMedium),
      const SizedBox(height: 4),
      Table(
        key: const Key('measurement.figures'),
        columnWidths: const {0: IntrinsicColumnWidth(), 1: FlexColumnWidth()},
        children: [
          for (final (label, value) in rows)
            TableRow(
              children: [
                Padding(
                  padding: const EdgeInsets.only(right: 16, bottom: 4),
                  child: Text(label),
                ),
                Text(value),
              ],
            ),
        ],
      ),
      if (clipped) ...[
        const SizedBox(height: 8),
        Text(
          l10n.measurementClippedWarning,
          key: const Key('measurement.clipped'),
          style: TextStyle(color: theme.colorScheme.error),
        ),
      ],
      const SizedBox(height: 16),
      Text(l10n.measurementTonesHeading, style: theme.textTheme.titleMedium),
      SingleChildScrollView(
        scrollDirection: Axis.horizontal,
        child: DataTable(
          key: const Key('measurement.tones'),
          columns: [
            DataColumn(label: Text(l10n.measurementToneFrequencyColumn)),
            DataColumn(
              label: Text(l10n.measurementToneGainColumn),
              numeric: true,
            ),
            DataColumn(
              label: Text(l10n.measurementTonePhaseColumn),
              numeric: true,
            ),
            DataColumn(
              label: Text(l10n.measurementToneAliasColumn),
              numeric: true,
            ),
          ],
          rows: [
            for (final p in r.tones)
              DataRow(
                cells: [
                  DataCell(Text(formatSi(p.f, 'Hz'))),
                  DataCell(Text(formatSi(p.gain, gainUnit))),
                  DataCell(Text(formatSiAny(p.phase, 'rad'))),
                  DataCell(Text(formatSi(p.alias, 'Hz'))),
                ],
              ),
          ],
        ),
      ),
      const SizedBox(height: 16),
      Text(l10n.measurementTimeHeading, style: theme.textTheme.titleMedium),
      if (r.samplesTotal > t.length)
        Text(
          l10n.measurementSamplesShown(t.length, r.samplesTotal),
          style: theme.textTheme.bodySmall,
        ),
      SizedBox(
        height: 260,
        child: LinePlot(
          key: const Key('measurement.timePlot'),
          series: [
            PlotSeries(
              label: l10n.measurementSeriesInput,
              decimate: (a, b, _) => samplesInRange(x, y, a, b),
            ),
            PlotSeries(
              label: l10n.measurementSeriesEstimate,
              decimate: (a, b, _) => samplesInRange(t, est, a, b),
            ),
          ],
          xStart: 0,
          xEnd: tEnd > 0 ? tEnd : 1,
          xUnit: 's',
          yUnit: u,
          showStatus: false,
          autofocus: false,
        ),
      ),
      const SizedBox(height: 16),
      Text(l10n.measurementResponseHeading, style: theme.textTheme.titleMedium),
      Text(l10n.measurementResponseHint, style: theme.textTheme.bodySmall),
      SizedBox(
        height: 240,
        child: LinePlot(
          key: const Key('measurement.gainPlot'),
          series: [
            PlotSeries(
              label: l10n.measurementSeriesGain,
              decimate: (a, b, _) => samplesInRange(f, gain, a, b),
            ),
          ],
          xStart: f.isEmpty ? 0 : f.first,
          xEnd: f.isEmpty || f.last <= f.first ? 1 : f.last,
          xUnit: 'Hz',
          yUnit: gainUnit,
          showStatus: false,
          autofocus: false,
        ),
      ),
      const SizedBox(height: 8),
      SizedBox(
        height: 200,
        child: LinePlot(
          key: const Key('measurement.phasePlot'),
          series: [
            PlotSeries(
              label: l10n.measurementSeriesPhase,
              decimate: (a, b, _) => samplesInRange(f, phase, a, b),
            ),
          ],
          xStart: f.isEmpty ? 0 : f.first,
          xEnd: f.isEmpty || f.last <= f.first ? 1 : f.last,
          xUnit: 'Hz',
          yUnit: 'rad',
          yFormat: (v) => formatSiAny(v, 'rad', digits: 3),
          showStatus: false,
          autofocus: false,
        ),
      ),
    ];
  }
}
