// "Load profile" page (simulation mode 4, V20-APP-02): the load profile of the open project as
// an editable table with CSV import/export and a plot, the cancellable mission run and its
// results (T_j(t), P(t), max T_j, rainflow cycles).
//
// No physics here: the profile is project data; the mission, the losses, the decimated series
// and the rainflow count come from Rust (`mission_run_controlled`).
import 'dart:typed_data';

import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:material_ui/material_ui.dart';

import '../encyclopedia/encyclopedia.dart';
import '../encyclopedia/book_button.dart';
import '../../messages.dart';
import '../../platform_android.dart';
import '../../rust/api.dart';
import '../../rust/mission.dart';
import '../../rust/params.dart';
import '../../units.dart';
import '../../widgets/line_plot.dart';
import '../../widgets/outline_page.dart';
import '../../widgets/segment_label.dart';
import '../project/circuit_parts.dart'
    show circuitSweepTargets, sweepTargetLabel;
import '../project/project_controller.dart';
import '../project/project_edit.dart';
import '../results/results_format.dart'
    show inductorDeviceId, resultDeviceLabel;
import '../schematic/schematic_api.dart';
import '../schematic/schematic_texts.dart' show isThermalKind;
import '../start/start_actions.dart';
import '../studies/study_files.dart';
import '../studies/study_run.dart';
import '../studies/study_widgets.dart';
import '../../../l10n/l10n.dart';

/// Pixel columns the mission series are decimated to in Rust.
const missionPlotWidth = 1200;

/// Bridge call of the mission run; tests may override it.
final missionApiProvider =
    Provider<
      Future<MissionOutput> Function(ProjectFileDto file, FieldControl control)
    >(
      (ref) =>
          (file, control) => missionRunControlled(
            file: file,
            control: control,
            width: missionPlotWidth,
          ),
    );

final missionRunProvider =
    NotifierProvider<MissionRunController, StudyRun<MissionOutput>>(
      MissionRunController.new,
    );

class MissionRunController extends Notifier<StudyRun<MissionOutput>> {
  @override
  StudyRun<MissionOutput> build() => const StudyRun();

  /// Runs mode 4 of the open project.
  Future<void> run() {
    final file = ref.read(projectProvider).file;
    final api = ref.read(missionApiProvider);
    return runStudy<MissionOutput>(
      call: (c) => api(file, c),
      emit: (s) => state = s,
      isCurrent: (c) => identical(state.control, c),
      previous: state.result,
    );
  }

  void cancel() => state.control?.cancel();
}

/// The project's load current in A (the parameter `load_current`), for a new profile.
double projectLoadCurrent(ProjectDto p) =>
    p.study.buck?.iOut ?? p.study.halfBridge?.iLAvg ?? p.study.b6?.iPeak ?? 1;

class MissionPage extends ConsumerWidget {
  const MissionPage({super.key});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final project = ref.watch(projectProvider.select((s) => s.project));
    final profile = project.loadProfile;
    void setProfile(LoadProfileDto? p) => ref
        .read(projectProvider.notifier)
        .update(project.copyWith(loadProfile: () => p));
    return OutlinePage(
      key: const Key('mission.page'),
      padding: const EdgeInsets.all(16),
      children: [
        WithBook(
          Article.missionLifetime,
          child: OutlineHeading(context.l10n.missionTitle),
        ),
        const SizedBox(height: 4),
        Text(context.l10n.missionIntro),
        const SizedBox(height: 12),
        if (profile == null) ...[
          Text(context.l10n.missionEmptyText, key: const Key('mission.empty')),
          const SizedBox(height: 12),
          Wrap(
            spacing: 12,
            runSpacing: 8,
            children: [
              FilledButton.icon(
                key: const Key('mission.create'),
                onPressed: () => setProfile(switch (project.study.circuit) {
                  null => loadProfileNew(
                    loadCurrent: projectLoadCurrent(project),
                  ),
                  final c => circuitLoadProfileNew(
                    schematic: c.schematic,
                    tAmbient: project.thermal.tAmbient,
                  ),
                }),
                icon: const Icon(Icons.add),
                label: Text(context.l10n.missionCreateButton),
              ),
              OutlinedButton.icon(
                key: const Key('mission.import'),
                onPressed: () => _importCsv(context, ref, setProfile),
                icon: const Icon(Icons.upload_file),
                label: Text(context.l10n.missionImportButton),
              ),
              const OpenExampleButton(
                key: Key('mission.openExample'),
                exampleId: 'buck-drive-cycle',
              ),
            ],
          ),
        ] else ...[
          _ProfileEditor(
            profile: profile,
            onChanged: setProfile,
            onImport: () => _importCsv(context, ref, setProfile),
            onExport: () => _exportCsv(context, ref),
          ),
          const SizedBox(height: 16),
          const _MissionResults(),
        ],
      ],
    );
  }

  static Future<void> _importCsv(
    BuildContext context,
    WidgetRef ref,
    void Function(LoadProfileDto?) setProfile,
  ) async {
    final fs = ref.read(studyFilesProvider);
    final messenger = ScaffoldMessenger.of(context);
    final path = await fs.pickOpenCsv();
    if (path == null) return;
    try {
      final old = ref.read(projectProvider).project.loadProfile;
      var p = projectLoadProfileFromCsv(
        text: await fs.read(path),
        file: ref.read(projectProvider).file,
      );
      if (old != null) {
        // The CSV holds the time series only; keep the options of the current profile.
        p = _copy(
          old,
          channels: p.channels,
          circuitChannels: p.circuitChannels,
          time: p.time,
          values: p.values,
        );
      }
      setProfile(p);
      messenger
        ..removeCurrentSnackBar()
        ..showSnackBar(
          SnackBar(content: Text(currentL10n.missionImported(p.time.length))),
        );
    } catch (e) {
      messenger
        ..removeCurrentSnackBar()
        ..showSnackBar(
          SnackBar(
            content: Text(currentL10n.missionImportFailed(localizedError(e))),
          ),
        );
    }
  }

  static Future<void> _exportCsv(BuildContext context, WidgetRef ref) async {
    final fs = ref.read(studyFilesProvider);
    final messenger = ScaffoldMessenger.of(context);
    String message;
    try {
      final path = await fs.pickSaveCsv(
        suggestedName: context.l10n.missionSuggestedFile,
      );
      if (path == null) return;
      await fs.write(
        path,
        projectLoadProfileToCsv(file: ref.read(projectProvider).file),
      );
      message = currentL10n.missionExported(displayPath(path));
    } catch (e) {
      message = currentL10n.missionExportFailed(localizedError(e));
    }
    messenger
      ..removeCurrentSnackBar()
      ..showSnackBar(SnackBar(content: Text(message)));
  }
}

LoadProfileDto _copy(
  LoadProfileDto p, {
  List<ProjectParameterDto>? channels,
  List<CircuitChannelDto>? circuitChannels,
  Float64List? time,
  List<Float64List>? values,
  ProfileInterpolationDto? interpolation,
  int? repeat,
  double? Function()? hMax,
  double? Function()? cSink,
  int? Function()? recordEvery,
  double? Function()? rainflowHysteresis,
  LifetimeModelDto? Function()? lifetime,
}) => LoadProfileDto(
  channels: channels ?? p.channels,
  circuitChannels: circuitChannels ?? p.circuitChannels,
  time: time ?? p.time,
  values: values ?? p.values,
  interpolation: interpolation ?? p.interpolation,
  repeat: repeat ?? p.repeat,
  hMax: hMax != null ? hMax() : p.hMax,
  cSink: cSink != null ? cSink() : p.cSink,
  recordEvery: recordEvery != null ? recordEvery() : p.recordEvery,
  rainflowHysteresis: rainflowHysteresis != null
      ? rainflowHysteresis()
      : p.rainflowHysteresis,
  lifetime: lifetime != null ? lifetime() : p.lifetime,
);

LifetimeModelDto _lifetime(
  LifetimeModelDto m, {
  double? a,
  double? alpha,
  double? eA,
  double? tOn,
  double? iBond,
  double? vBlock,
  double? dBond,
}) => LifetimeModelDto(
  kind: m.kind,
  a: a ?? m.a,
  alpha: alpha ?? m.alpha,
  eA: eA ?? m.eA,
  tOn: tOn ?? m.tOn,
  iBond: iBond ?? m.iBond,
  vBlock: vBlock ?? m.vBlock,
  dBond: dBond ?? m.dBond,
);

/// Lifetime-model options of the profile: hysteresis of the rainflow count and the model
/// (none, LESIT with its published coefficients, Bayerer / CIPS 2008 with test conditions).
class _LifetimeOptions extends StatelessWidget {
  const _LifetimeOptions({required this.profile, required this.onChanged});

  final LoadProfileDto profile;
  final ValueChanged<LoadProfileDto?> onChanged;

  @override
  Widget build(BuildContext context) {
    final p = profile;
    final m = p.lifetime;
    void setModel(LifetimeModelDto n) => onChanged(_copy(p, lifetime: () => n));
    Widget field(
      String key,
      String label,
      double? value,
      String unit,
      LifetimeModelDto Function(double) f, {
      bool prefix = true,
    }) => SiField(
      key: Key('mission.lifetime.$key'),
      label: label,
      value: value,
      unit: unit,
      prefix: prefix,
      width: 170,
      onChanged: (v) {
        if (v != null && m != null) setModel(f(v));
      },
    );
    return Wrap(
      spacing: 12,
      runSpacing: 12,
      crossAxisAlignment: WrapCrossAlignment.center,
      children: [
        SiField(
          key: const Key('mission.hysteresis'),
          label: context.l10n.missionHysteresisLabel,
          value: p.rainflowHysteresis,
          unit: 'K',
          prefix: false,
          optional: true,
          onChanged: (v) => onChanged(_copy(p, rainflowHysteresis: () => v)),
        ),
        DropdownMenu<LifetimeModelKind?>(
          key: const Key('mission.lifetime'),
          label: Text(context.l10n.missionLifetimeLabel),
          width: 230,
          initialSelection: m?.kind,
          dropdownMenuEntries: [
            DropdownMenuEntry(
              value: null,
              label: context.l10n.missionLifetimeNone,
            ),
            const DropdownMenuEntry(
              value: LifetimeModelKind.lesit,
              label: 'LESIT',
            ),
            const DropdownMenuEntry(
              value: LifetimeModelKind.bayerer,
              label: 'Bayerer (CIPS 2008)',
            ),
          ],
          onSelected: (k) => onChanged(
            _copy(
              p,
              lifetime: () => k == null ? null : lifetimeModelNew(kind: k),
            ),
          ),
        ),
        if (m != null && m.kind == LifetimeModelKind.lesit) ...[
          field('a', 'A', m.a, '', (v) => _lifetime(m, a: v), prefix: false),
          field(
            'alpha',
            'α',
            m.alpha,
            '',
            (v) => _lifetime(m, alpha: v),
            prefix: false,
          ),
          field(
            'eA',
            'E_a',
            m.eA,
            'J',
            (v) => _lifetime(m, eA: v),
            prefix: false,
          ),
        ],
        if (m != null && m.kind == LifetimeModelKind.bayerer) ...[
          field(
            'tOn',
            context.l10n.missionLifetimeTOnLabel,
            m.tOn,
            's',
            (v) => _lifetime(m, tOn: v),
          ),
          field(
            'iBond',
            context.l10n.missionLifetimeIBondLabel,
            m.iBond,
            'A',
            (v) => _lifetime(m, iBond: v),
          ),
          field(
            'vBlock',
            context.l10n.missionLifetimeVBlockLabel,
            m.vBlock,
            'V',
            (v) => _lifetime(m, vBlock: v),
          ),
          // Shown with an SI prefix (300µ m), stored in m.
          field(
            'dBond',
            context.l10n.missionLifetimeDBondLabel,
            m.dBond,
            'm',
            (v) => _lifetime(m, dBond: v),
          ),
        ],
      ],
    );
  }
}

/// A column of the profile: a parameter of the project ([parameter]) or of a symbol of the own circuit
/// ([circuit]), with the label and unit it is shown with.
class _Column {
  const _Column(this.label, this.unit, {this.parameter, this.circuit});

  final String label, unit;
  final ProjectParameterDto? parameter;
  final CircuitChannelDto? circuit;

  String get title => unit.isEmpty ? label : '$label [$unit]';
}

/// The columns that the project offers.
List<_Column> _columnsOf(ProjectFileDto file, SchematicApi api) {
  final c = file.project.study.circuit;
  if (c == null) {
    return [
      for (final i in projectParameters(file: file))
        if (i.available)
          _Column(
            parameterLabel(i.parameter),
            parameterUnit(i),
            parameter: i.parameter,
          ),
    ];
  }
  final thermal = {
    for (final s in c.schematic.symbols)
      if (isThermalKind(s.kind)) s.name,
  };
  return [
    for (final i in projectParameters(file: file))
      if (i.parameter == ProjectParameterDto.ambientTemperature)
        _Column(
          parameterLabel(i.parameter),
          parameterUnit(i),
          parameter: i.parameter,
        ),
    for (final (t, unit) in circuitSweepTargets(api, c))
      if (t.symbol.isNotEmpty && !thermal.contains(t.symbol))
        _Column(
          sweepTargetLabel(t),
          unit,
          circuit: CircuitChannelDto(symbol: t.symbol, parameter: t.parameter),
        ),
  ];
}

/// The columns of [p], in the order of its values; one the project does not know has no unit.
List<_Column> _profileColumns(LoadProfileDto p, List<_Column> offered) => [
  for (final c in p.channels)
    offered.where((o) => o.parameter == c).firstOrNull ??
        _Column(parameterLabel(c), '', parameter: c),
  for (final c in p.circuitChannels)
    offered.where((o) => o.circuit == c).firstOrNull ??
        _Column('${c.symbol}.${c.parameter}', '', circuit: c),
];

class _ProfileEditor extends ConsumerWidget {
  const _ProfileEditor({
    required this.profile,
    required this.onChanged,
    required this.onImport,
    required this.onExport,
  });

  final LoadProfileDto profile;
  final ValueChanged<LoadProfileDto?> onChanged;
  final VoidCallback onImport;
  final VoidCallback onExport;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final theme = Theme.of(context);
    final file = ref.watch(projectProvider.select((s) => s.file));
    final p = profile;
    final offered = _columnsOf(file, ref.read(schematicApiProvider));
    final columns = _profileColumns(p, offered);
    final unused = [
      for (final o in offered)
        if (!p.channels.contains(o.parameter) &&
            !p.circuitChannels.contains(o.circuit))
          o,
    ];
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Wrap(
          spacing: 12,
          runSpacing: 12,
          crossAxisAlignment: WrapCrossAlignment.center,
          children: [
            DropdownMenu<ProfileInterpolationDto>(
              key: const Key('mission.interpolation'),
              label: Text(context.l10n.missionInterpolationLabel),
              width: 200,
              initialSelection: p.interpolation,
              dropdownMenuEntries: [
                DropdownMenuEntry(
                  value: ProfileInterpolationDto.step,
                  label: context.l10n.missionInterpolationStep,
                ),
                DropdownMenuEntry(
                  value: ProfileInterpolationDto.linear,
                  label: context.l10n.missionInterpolationLinear,
                ),
              ],
              onSelected: (v) {
                if (v != null) onChanged(_copy(p, interpolation: v));
              },
            ),
            SiField(
              key: const Key('mission.repeat'),
              label: context.l10n.missionRepeatLabel,
              value: p.repeat.toDouble(),
              unit: '',
              prefix: false,
              width: 130,
              onChanged: (v) {
                if (v != null && v >= 1 && v == v.roundToDouble()) {
                  onChanged(_copy(p, repeat: v.toInt()));
                }
              },
            ),
            SiField(
              key: const Key('mission.hMax'),
              label: context.l10n.missionMaxStepLabel,
              value: p.hMax,
              unit: 's',
              optional: true,
              onChanged: (v) => onChanged(_copy(p, hMax: () => v)),
            ),
            SiField(
              key: const Key('mission.cSink'),
              label: context.l10n.missionHeatSinkCLabel,
              value: p.cSink,
              unit: 'J/K',
              optional: true,
              onChanged: (v) => onChanged(_copy(p, cSink: () => v)),
            ),
            OutlinedButton.icon(
              key: const Key('mission.import'),
              onPressed: onImport,
              icon: const Icon(Icons.upload_file),
              label: Text(context.l10n.missionImportButton),
            ),
            OutlinedButton.icon(
              key: const Key('mission.export'),
              onPressed: onExport,
              icon: const Icon(Icons.download),
              label: Text(context.l10n.missionExportButton),
            ),
            TextButton.icon(
              key: const Key('mission.remove'),
              onPressed: () => onChanged(null),
              icon: const Icon(Icons.delete_outline),
              label: Text(context.l10n.missionRemoveButton),
            ),
          ],
        ),
        const SizedBox(height: 12),
        _LifetimeOptions(profile: p, onChanged: onChanged),
        const SizedBox(height: 12),
        _ProfileTable(profile: p, columns: columns, onChanged: onChanged),
        Wrap(
          spacing: 8,
          children: [
            TextButton.icon(
              key: const Key('mission.addRow'),
              onPressed: () {
                final t = p.time.isEmpty ? 0.0 : p.time.last;
                final dt = p.time.length >= 2
                    ? p.time.last - p.time[p.time.length - 2]
                    : 60.0;
                onChanged(
                  _copy(
                    p,
                    time: Float64List.fromList([...p.time, t + dt]),
                    values: [
                      ...p.values,
                      p.values.isEmpty
                          ? Float64List(columns.length)
                          : Float64List.fromList(p.values.last),
                    ],
                  ),
                );
              },
              icon: const Icon(Icons.add),
              label: Text(context.l10n.missionAddRowButton),
            ),
            if (unused.isNotEmpty)
              PopupMenuButton<_Column>(
                key: const Key('mission.addChannel'),
                tooltip: context.l10n.missionAddColumnTooltip,
                onSelected: (o) {
                  // The parameters of the project come before those of the circuit.
                  final at = o.parameter == null
                      ? columns.length
                      : p.channels.length;
                  onChanged(
                    _copy(
                      p,
                      channels: [...p.channels, ?o.parameter],
                      circuitChannels: [...p.circuitChannels, ?o.circuit],
                      // Placeholder 0; the user enters the values.
                      values: [
                        for (final r in p.values)
                          Float64List.fromList([...r]..insert(at, 0)),
                      ],
                    ),
                  );
                },
                itemBuilder: (_) => [
                  for (final o in unused)
                    PopupMenuItem(value: o, child: Text(o.title)),
                ],
                child: Padding(
                  padding: EdgeInsets.all(8),
                  child: Row(
                    mainAxisSize: MainAxisSize.min,
                    children: [
                      Icon(Icons.view_column),
                      Text(' ${context.l10n.missionAddColumnTooltip}'),
                    ],
                  ),
                ),
              ),
          ],
        ),
        const SizedBox(height: 12),
        OutlineHeading(
          context.l10n.missionProfileHeading,
          level: 2,
          style: theme.textTheme.titleSmall,
        ),
        _ProfilePlot(profile: p, columns: columns),
      ],
    );
  }
}

class _ProfileTable extends StatelessWidget {
  const _ProfileTable({
    required this.profile,
    required this.columns,
    required this.onChanged,
  });

  final LoadProfileDto profile;
  final List<_Column> columns;
  final ValueChanged<LoadProfileDto?> onChanged;

  static const _cell = 170.0;

  @override
  Widget build(BuildContext context) {
    final p = profile;
    final theme = Theme.of(context);
    Widget header(String t, {Widget? action}) => SizedBox(
      width: _cell,
      child: Row(
        children: [
          Flexible(child: WordSafeLabel(t, style: theme.textTheme.labelLarge)),
          ?action,
        ],
      ),
    );
    final rows = p.time.length;
    return SingleChildScrollView(
      scrollDirection: Axis.horizontal,
      child: SizedBox(
        width: _cell * (columns.length + 1) + 60,
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Row(
              children: [
                header(context.l10n.missionTimeHeader),
                for (var c = 0; c < columns.length; c++)
                  header(
                    columns[c].title,
                    action: columns.length > 1
                        ? IconButton(
                            key: Key('mission.removeChannel.$c'),
                            tooltip: context.l10n.missionRemoveColumnTooltip,
                            iconSize: 16,
                            visualDensity: VisualDensity.compact,
                            onPressed: () => onChanged(
                              _copy(
                                p,
                                channels: [
                                  for (final (k, x) in p.channels.indexed)
                                    if (k != c) x,
                                ],
                                circuitChannels: [
                                  for (final (k, x)
                                      in p.circuitChannels.indexed)
                                    if (k + p.channels.length != c) x,
                                ],
                                values: [
                                  for (final r in p.values)
                                    Float64List.fromList([...r]..removeAt(c)),
                                ],
                              ),
                            ),
                            icon: const Icon(Icons.close),
                          )
                        : null,
                  ),
              ],
            ),
            const SizedBox(height: 4),
            SizedBox(
              height: (rows * 48.0).clamp(48.0, 320.0),
              child: ListView.builder(
                key: const Key('mission.table'),
                itemCount: rows,
                itemExtent: 48,
                itemBuilder: (context, i) => Row(
                  children: [
                    _cellField('mission.t.$i', p.time[i], 's', (v) {
                      final t = Float64List.fromList(p.time)..[i] = v;
                      onChanged(_copy(p, time: t));
                    }),
                    for (var c = 0; c < columns.length; c++)
                      _cellField(
                        'mission.v.$i.$c',
                        p.values[i][c],
                        columns[c].unit,
                        (v) {
                          final vs = [
                            for (final r in p.values) Float64List.fromList(r),
                          ];
                          vs[i][c] = v;
                          onChanged(_copy(p, values: vs));
                        },
                      ),
                    if (rows > 2)
                      IconButton(
                        key: Key('mission.removeRow.$i'),
                        tooltip: context.l10n.missionDeleteRowTooltip,
                        onPressed: () => onChanged(
                          _copy(
                            p,
                            time: Float64List.fromList(
                              [...p.time]..removeAt(i),
                            ),
                            values: [...p.values]..removeAt(i),
                          ),
                        ),
                        icon: const Icon(Icons.delete_outline, size: 18),
                      ),
                  ],
                ),
              ),
            ),
          ],
        ),
      ),
    );
  }

  Widget _cellField(
    String key,
    double value,
    String unit,
    ValueChanged<double> onValue,
  ) => Padding(
    padding: const EdgeInsets.only(right: 4, bottom: 4),
    child: SiField(
      key: Key(key),
      label: '',
      value: value,
      unit: unit,
      prefix: unitTakesPrefix(unit),
      width: _cell - 4,
      onChanged: (v) {
        if (v != null) onValue(v);
      },
    ),
  );
}

/// Plot of the profile's channels over time (a step profile drawn as steps): one pane with
/// its own y axis per unit (load current in A, ambient temperature in °C …), like the Plot
/// page, sharing the visible time range.
class _ProfilePlot extends StatefulWidget {
  const _ProfilePlot({required this.profile, required this.columns});

  final LoadProfileDto profile;
  final List<_Column> columns;

  /// Height of one pane in logical px.
  static const double paneHeight = 180;

  @override
  State<_ProfilePlot> createState() => _ProfilePlotState();
}

class _ProfilePlotState extends State<_ProfilePlot> {
  /// Shared visible time range of all panes; `null` shows everything.
  (double, double)? _view;

  @override
  Widget build(BuildContext context) {
    final p = widget.profile;
    if (p.time.length < 2 ||
        p.values.length != p.time.length ||
        p.time.last <= p.time.first) {
      return SizedBox(
        height: _ProfilePlot.paneHeight,
        child: Center(child: Text(context.l10n.missionTooFewRows)),
      );
    }
    final step = p.interpolation == ProfileInterpolationDto.step;
    // Channels per unit, in order of first appearance.
    final palette = plotColorsOf(Theme.of(context));
    final byUnit = <String, List<PlotSeries>>{};
    for (final (c, column) in widget.columns.indexed) {
      final xs = <double>[], ys = <double>[];
      for (var i = 0; i < p.time.length; i++) {
        if (step && i > 0) {
          xs.add(p.time[i]);
          ys.add(p.values[i - 1][c]);
        }
        xs.add(p.time[i]);
        ys.add(p.values[i][c]);
      }
      final x = Float64List.fromList(xs), y = Float64List.fromList(ys);
      (byUnit[column.unit] ??= []).add(
        PlotSeries(
          label: column.title,
          color: palette[c % palette.length],
          decimate: (lo, hi, _) => samplesInRange(x, y, lo, hi),
        ),
      );
    }
    return Column(
      key: const Key('mission.profilePlot'),
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        for (final MapEntry(key: unit, value: series) in byUnit.entries)
          Padding(
            padding: const EdgeInsets.only(bottom: 8),
            child: SizedBox(
              height: _ProfilePlot.paneHeight,
              child: LinePlot(
                key: Key('mission.profilePlot.${unit.isEmpty ? '1' : unit}'),
                series: series,
                xStart: p.time.first,
                xEnd: p.time.last,
                xUnit: 's',
                yUnit: unit,
                yFormat: (v) =>
                    unit == '°C' ? formatCelsius(v) : formatSiAny(v, unit),
                showStatus: false,
                autofocus: false,
                view: _view,
                onViewChanged: (v) => setState(() => _view = v),
              ),
            ),
          ),
      ],
    );
  }
}

class _MissionResults extends ConsumerStatefulWidget {
  const _MissionResults();

  @override
  ConsumerState<_MissionResults> createState() => _MissionResultsState();
}

class _MissionResultsState extends ConsumerState<_MissionResults> {
  /// The first result line: the page scrolls to it when a run finishes.
  final _resultsKey = GlobalKey();

  @override
  Widget build(BuildContext context) {
    // A finished run: bring its results into view (they start below the profile editor).
    ref.listen(missionRunProvider, (prev, next) {
      if (prev?.running != true || next.running || next.result == null) return;
      WidgetsBinding.instance.addPostFrameCallback((_) {
        final target = _resultsKey.currentContext;
        if (target == null || !target.mounted) return;
        Scrollable.ensureVisible(
          target,
          duration: const Duration(milliseconds: 300),
          curve: Curves.easeOut,
        );
      });
    });
    final run = ref.watch(missionRunProvider);
    final ctl = ref.read(missionRunProvider.notifier);
    final canRun = ref.watch(projectProvider.select((s) => s.canCalculate));
    final error = ref.watch(projectProvider.select((s) => s.validationError));
    final theme = Theme.of(context);
    final r = run.result;
    final hasLifetime = r?.devices.any((d) => d.lifetime != null) ?? false;
    final project = ref.watch(projectProvider.select((s) => s.project));
    String label(String id) => resultDeviceLabel(project, id);
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        FilledButton.icon(
          key: const Key('mission.run'),
          onPressed: canRun && !run.running ? ctl.run : null,
          icon: const Icon(Icons.play_arrow),
          label: Text(context.l10n.missionCalculateButton),
        ),
        // Below the button, so the progress bar has the full width on a phone too.
        if (run.running)
          Padding(
            padding: const EdgeInsets.only(top: 8),
            child: RunStatusBar(
              key: const Key('mission.progress'),
              progress: run.progress,
              onCancel: ctl.cancel,
            ),
          ),
        if (!canRun && error != null)
          Padding(
            padding: const EdgeInsets.only(top: 8),
            child: ErrorText(context.l10n.missionIncompleteProject(error)),
          ),
        if (run.error != null)
          Padding(
            padding: const EdgeInsets.only(top: 8),
            child: ErrorText(
              context.l10n.missionFailed(withoutCalculationFailed(run.error!)),
              key: const Key('mission.error'),
            ),
          ),
        if (r != null) ...[
          const SizedBox(height: 16),
          Text(
            key: _resultsKey,
            context.l10n.missionSummary(
              formatSi(r.duration, 's'),
              r.steps.toInt(),
            ),
            style: theme.textTheme.bodySmall,
          ),
          const SizedBox(height: 8),
          Wrap(
            spacing: 24,
            runSpacing: 8,
            children: [
              for (final d in r.devices)
                Column(
                  key: Key('mission.device.${d.id}'),
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(
                      label(d.id),
                      key: Key('mission.deviceTitle.${d.id}'),
                      style: theme.textTheme.titleSmall,
                    ),
                    Text(
                      context.l10n.missionTjMax(formatCelsius(d.tJMax)),
                      key: Key('mission.tjMax.${d.id}'),
                    ),
                    Text(context.l10n.missionTjMin(formatCelsius(d.tJMin))),
                    Text(context.l10n.missionEnergy(formatSi(d.energy, 'J'))),
                    if (hasLifetime) _LifetimeLine(device: d),
                  ],
                ),
            ],
          ),
          const SizedBox(height: 12),
          OutlineHeading(
            'T_j(t) [°C]',
            level: 2,
            style: theme.textTheme.titleSmall,
          ),
          SizedBox(
            height: 260,
            child: _seriesPlot(plotColorsOf(theme), 'mission.tjPlot', r, [
              for (final d in r.devices) (label(d.id), d.tJ),
            ], formatCelsius),
          ),
          const SizedBox(height: 12),
          OutlineHeading(
            'P(t) [W]',
            level: 2,
            style: theme.textTheme.titleSmall,
          ),
          SizedBox(
            height: 220,
            child: _seriesPlot(plotColorsOf(theme), 'mission.lossPlot', r, [
              for (final d in r.devices) (label(d.id), d.losses),
            ], (v) => formatSi(v, 'W')),
          ),
          const SizedBox(height: 12),
          OutlineHeading(
            context.l10n.missionRainflowHeading,
            level: 2,
            style: theme.textTheme.titleSmall,
          ),
          _RainflowTable(devices: r.devices, label: label),
        ],
      ],
    );
  }

  static Widget _seriesPlot(
    List<Color> palette,
    String key,
    MissionOutput r,
    List<(String, DecimatedSeries)> s,
    PlotFormatter fy,
  ) {
    if (r.duration <= 0) return const SizedBox.shrink();
    return LinePlot(
      key: Key(key),
      series: [
        for (var i = 0; i < s.length; i++)
          PlotSeries(
            label: s[i].$1,
            color: palette[i % palette.length],
            decimate: (lo, hi, _) =>
                samplesInRange(s[i].$2.x, s[i].$2.y, lo, hi),
          ),
      ],
      xStart: 0,
      xEnd: r.duration,
      xUnit: 's',
      yUnit: '',
      yFormat: fy,
      showStatus: false,
      autofocus: false,
    );
  }
}

/// Device id of the buck inductor in the mission results (`jouleon_io::INDUCTOR_DEVICE`).
const missionInductorId = inductorDeviceId;

/// Lifetime of one device: damage per pass, life and passes, cycles outside the fit range.
class _LifetimeLine extends StatelessWidget {
  const _LifetimeLine({required this.device});

  final MissionDeviceDto device;

  @override
  Widget build(BuildContext context) {
    final l = device.lifetime;
    final id = device.id;
    if (l == null) {
      return Text(
        context.l10n.missionLifetimeNoModel,
        key: Key('mission.lifetime.none.$id'),
      );
    }
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Text(
          context.l10n.missionLifetimeDamage(formatSiAny(l.damage, '')),
          key: Key('mission.damage.$id'),
        ),
        Text(switch ((l.life, l.repetitions)) {
          (final life?, final n?) => context.l10n.missionLifetimeLife(
            formatLifetime(life),
            formatSiAny(n, ''),
          ),
          _ => context.l10n.missionLifetimeNoDamage,
        }, key: Key('mission.life.$id')),
        if (l.cyclesOutsideRange > 0)
          Text(
            context.l10n.missionLifetimeOutside(
              formatSiAny(l.cyclesOutsideRange, ''),
              formatSiAny(l.cycles, ''),
            ),
            key: Key('mission.outside.$id'),
            style: TextStyle(color: Theme.of(context).colorScheme.tertiary),
          ),
      ],
    );
  }
}

class _RainflowTable extends StatelessWidget {
  const _RainflowTable({required this.devices, required this.label});

  final List<MissionDeviceDto> devices;

  /// Readable name of a device id ([resultDeviceLabel]).
  final String Function(String id) label;

  @override
  Widget build(BuildContext context) => Wrap(
    spacing: 24,
    runSpacing: 12,
    children: [
      for (final d in devices)
        SizedBox(
          width: 400,
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Text(
                d.cycleCount > BigInt.from(d.cycles.length)
                    ? context.l10n.missionRainflowSummaryCapped(
                        label(d.id),
                        '${d.cycleCount}',
                        d.cycles.length,
                      )
                    : context.l10n.missionRainflowSummary(
                        label(d.id),
                        '${d.cycleCount}',
                      ),
              ),
              SizedBox(
                height: 200,
                // Scrolls both ways: on a phone the table is wider than the screen.
                child: SingleChildScrollView(
                  child: SingleChildScrollView(
                    scrollDirection: Axis.horizontal,
                    child: DataTable(
                      key: Key('mission.rainflow.${d.id}'),
                      headingRowHeight: 32,
                      columnSpacing: 16,
                      horizontalMargin: 8,
                      dataRowMinHeight: 24,
                      dataRowMaxHeight: 28,
                      columns: [
                        DataColumn(label: Text('ΔT_j [K]'), numeric: true),
                        DataColumn(label: Text('T_j,m [°C]'), numeric: true),
                        DataColumn(
                          label: Text(context.l10n.missionRainflowCount),
                          numeric: true,
                        ),
                      ],
                      rows: [
                        for (final c in d.cycles.take(100))
                          DataRow(
                            cells: [
                              DataCell(Text(formatFixedDecimals(c.range, 2))),
                              DataCell(Text(formatFixedDecimals(c.mean, 1))),
                              DataCell(Text(c.count == 1 ? '1' : '½')),
                            ],
                          ),
                      ],
                    ),
                  ),
                ),
              ),
            ],
          ),
        ),
    ],
  );
}
