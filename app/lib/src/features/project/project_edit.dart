// Copy helpers for the generated project DTOs (they have no `copyWith`).
//
// Pure data mapping for the editor: no physics, no validation (that is `projectValidate` in
// Rust). Lists are copied so an edited project never shares a list with the previous one.
import 'dart:typed_data';

import '../../rust/api.dart';
import '../../rust/magnetics.dart';
import '../../rust/mission.dart';
import '../../rust/optimizer.dart';
import '../../rust/schematic.dart';
import '../../rust/transformer.dart';
import '../../../l10n/l10n.dart';
import 'template_registry.dart';

extension ProjectDtoEdit on ProjectDto {
  ProjectDto copyWith({
    String? name,
    List<PartDto>? parts,
    ThermalDto? thermal,
    StudyDto? study,
    String? componentsJson,
    LoadProfileDto? Function()? loadProfile,
    OptimizerSettingsDto? Function()? optimizer,
    TransformerDto? Function()? transformer,
    ProjectSweepDto? Function()? sweep,
  }) => ProjectDto(
    name: name ?? this.name,
    parts: List.of(parts ?? this.parts),
    thermal: thermal ?? this.thermal,
    study: study ?? this.study,
    componentsJson: componentsJson ?? this.componentsJson,
    loadProfile: loadProfile != null ? loadProfile() : this.loadProfile,
    optimizer: optimizer != null ? optimizer() : this.optimizer,
    transformer: transformer != null ? transformer() : this.transformer,
    sweep: sweep != null ? sweep() : this.sweep,
  );

  /// Sets the library id of the part placement [partId].
  ProjectDto withPartLibraryId(String partId, String libraryId) => copyWith(
    parts: [
      for (final p in parts)
        p.id == partId
            ? PartDto(id: p.id, libraryId: libraryId, kind: p.kind)
            : p,
    ],
  );
}

extension B6PartsEdit on ProjectDto {
  /// "B6 from one IGBT + one diode": every IGBT placement gets library record [igbtId],
  /// every diode placement [diodeId] (a diode placement uses the record of an IGBT with its
  /// antiparallel diode). Only the library ids change; the 12 placements stay and remain
  /// editable one by one.
  ProjectDto withB6Parts(String igbtId, String diodeId) => copyWith(
    parts: [
      for (final p in parts)
        switch (p.kind) {
          DeviceKind.igbt => PartDto(id: p.id, libraryId: igbtId, kind: p.kind),
          DeviceKind.diode => PartDto(
            id: p.id,
            libraryId: diodeId,
            kind: p.kind,
          ),
          DeviceKind.mosfet || DeviceKind.thyristor => p,
        },
    ],
  );
}

extension CircuitStudyDtoEdit on CircuitStudyDto {
  CircuitStudyDto copyWith({
    SchematicDto? schematic,
    SchematicSimDto? analysis,
    double? Function()? junctionTemperature,
  }) => CircuitStudyDto(
    schematic: schematic ?? this.schematic,
    analysis: analysis ?? this.analysis,
    junctionTemperature: junctionTemperature != null
        ? junctionTemperature()
        : this.junctionTemperature,
  );
}

extension ThermalDtoEdit on ThermalDto {
  /// Copy with the device entries [devices].
  ThermalDto withDevices(List<ThermalDeviceDto> devices) => ThermalDto(
    kind: kind,
    tAmbient: tAmbient,
    rSinkAmbient: rSinkAmbient,
    devices: List.of(devices),
  );

  /// Copy with a new [kind]; [rSinkAmbient] (K/W) is used for a shared heat sink only.
  ThermalDto withKind(ThermalKind kind, double? rSinkAmbient) => ThermalDto(
    kind: kind,
    tAmbient: tAmbient,
    rSinkAmbient: kind == ThermalKind.sharedHeatsink ? rSinkAmbient : null,
    devices: List.of(devices),
  );

  ThermalDto withTAmbient(double tAmbient) => ThermalDto(
    kind: kind,
    tAmbient: tAmbient,
    rSinkAmbient: rSinkAmbient,
    devices: List.of(devices),
  );

  ThermalDto withRSinkAmbient(double rSinkAmbient) => ThermalDto(
    kind: kind,
    tAmbient: tAmbient,
    rSinkAmbient: rSinkAmbient,
    devices: List.of(devices),
  );

  /// Sets the thermal resistance (K/W) of device entry [index].
  ThermalDto withDeviceRTh(int index, double rTh) => ThermalDto(
    kind: kind,
    tAmbient: tAmbient,
    rSinkAmbient: rSinkAmbient,
    devices: [
      for (var i = 0; i < devices.length; i++)
        i == index
            ? ThermalDeviceDto(
                part_: devices[i].part_,
                rTh: rTh,
                junctionCase: devices[i].junctionCase,
              )
            : devices[i],
    ],
  );
}

extension StudyDtoEdit on StudyDto {
  /// Copy with the given parts replaced; everything else of the study stays, above all the
  /// inductor and the stored template schematic (format v11). [inductor] and [schematic] are
  /// passed as functions so that `() => null` removes one.
  StudyDto copyWith({
    BuckStudyDto? buck,
    HalfBridgeStudyDto? halfBridge,
    B6StudyDto? b6,
    TemplateStudyDto? template,
    InductorDto? Function()? inductor,
    SchematicDto? Function()? schematic,
  }) => StudyDto(
    topology: topology,
    buck: buck ?? this.buck,
    halfBridge: halfBridge ?? this.halfBridge,
    b6: b6 ?? this.b6,
    circuit: circuit,
    template: template ?? this.template,
    inductor: inductor != null ? inductor() : this.inductor,
    schematic: schematic != null ? schematic() : this.schematic,
  );
}

extension BuckStudyDtoEdit on BuckStudyDto {
  BuckStudyDto copyWith({
    double? vIn,
    double? vOut,
    double? iOut,
    double? iRipple,
    double? Function()? l,
    double? fSw,
  }) => BuckStudyDto(
    vIn: vIn ?? this.vIn,
    vOut: vOut ?? this.vOut,
    iOut: iOut ?? this.iOut,
    iRipple: iRipple ?? this.iRipple,
    l: l != null ? l() : this.l,
    fSw: fSw ?? this.fSw,
    highSide: highSide,
    lowSide: lowSide,
  );
}

extension InductorDtoEdit on InductorDto {
  /// Copy with the given fields replaced; [l] is passed as a function so that `() => null`
  /// clears it.
  InductorDto copyWith({
    double? Function()? l,
    double? vE,
    double? aE,
    int? turns,
    CoreMaterialDto? core,
    WindingDto? winding,
    InductorThermalDto? thermal,
    InductorDesignDto? Function()? design,
  }) => InductorDto(
    l: l != null ? l() : this.l,
    vE: vE ?? this.vE,
    aE: aE ?? this.aE,
    turns: turns ?? this.turns,
    core: core ?? this.core,
    winding: winding ?? this.winding,
    thermal: thermal ?? this.thermal,
    design: design != null ? design() : this.design,
  );

  /// Copy with the winding's AC factor replaced.
  InductorDto withAcFactor(AcFactorDto ac) => copyWith(
    winding: WindingDto(
      rDc20: winding.rDc20,
      alphaT: winding.alphaT,
      acFactor: ac,
    ),
  );
}

/// Core material from the built-in library.
CoreMaterialDto libraryCore(String id) =>
    CoreMaterialDto(kind: CoreMaterialKind.library_, material: id);

/// Core material with own Steinmetz parameters (k in W/m³, α and β dimensionless), their
/// optional fit range (format v6) and core-loss temperature factor c_T(T) (format v12).
CoreMaterialDto steinmetzCore(
  double k,
  double alpha,
  double beta, {
  SteinmetzFitRangeDto? fitRange,
  SteinmetzTemperatureDto? steinmetzT,
}) => CoreMaterialDto(
  fitRange: fitRange,
  steinmetzT: steinmetzT,
  kind: CoreMaterialKind.steinmetz,
  k: k,
  alpha: alpha,
  beta: beta,
);

/// F_R ≡ 1.
final AcFactorDto noAcFactor = AcFactorDto(
  kind: AcFactorKind.none,
  frequencies: Float64List(0),
  factors: Float64List(0),
);

/// Tabulated F_R: [frequencies] in Hz, [factors] dimensionless (e.g. from a field sweep).
AcFactorDto tableAcFactor(List<double> frequencies, List<double> factors) =>
    AcFactorDto(
      kind: AcFactorKind.table,
      frequencies: Float64List.fromList(frequencies),
      factors: Float64List.fromList(factors),
    );

/// F_R from a field-solver foil-winding template, recomputed on every evaluation.
AcFactorDto fem2dAcFactor(
  FoilWindingDto model,
  List<double> frequencies,
  int refinement,
) => AcFactorDto(
  kind: AcFactorKind.fem2D,
  frequencies: Float64List(0),
  factors: Float64List(0),
  fem2D: Fem2dAcFactorDto(
    model: model,
    frequencies: Float64List.fromList(frequencies),
    refinement: refinement,
  ),
);

extension HalfBridgeStudyDtoEdit on HalfBridgeStudyDto {
  HalfBridgeStudyDto copyWith({
    double? vDc,
    double? vOut,
    double? iLAvg,
    double? iRipple,
    double? fSw,
  }) => HalfBridgeStudyDto(
    vDc: vDc ?? this.vDc,
    vOut: vOut ?? this.vOut,
    iLAvg: iLAvg ?? this.iLAvg,
    iRipple: iRipple ?? this.iRipple,
    fSw: fSw ?? this.fSw,
    highSide: highSide,
    lowSide: lowSide,
  );
}

extension B6StudyDtoEdit on B6StudyDto {
  B6StudyDto copyWith({
    double? vDc,
    double? iPeak,
    double? m,
    double? cosPhi,
    double? fSw,
  }) => B6StudyDto(
    vDc: vDc ?? this.vDc,
    iPeak: iPeak ?? this.iPeak,
    m: m ?? this.m,
    cosPhi: cosPhi ?? this.cosPhi,
    fSw: fSw ?? this.fSw,
    igbts: List.of(igbts),
    diodes: List.of(diodes),
  );
}

/// One numeric input of a study form.
class StudyField {
  const StudyField(
    this.key,
    this._label,
    this.unit,
    this.get,
    this.set, {
    this.prefix = true,
  });

  /// Stable widget key suffix, e.g. `buck.fSw`.
  final String key;

  final String _label;

  /// Label: the description and the symbol, as the template registry words it ("Input
  /// voltage V_in"; registry label key `template.buck.v_in`), in the current language.
  String get label => switch (_registryLabelKey(key)) {
    null => _label,
    final k => templateText(k),
  };

  /// Registry label key of the field [key] (`buck.vIn` → `template.buck.v_in`).
  static String? _registryLabelKey(String key) => switch (key) {
    'buck.vIn' => 'template.buck.v_in',
    'buck.vOut' => 'template.buck.v_out',
    'buck.iOut' => 'template.buck.i_out',
    'buck.iRipple' => 'template.buck.i_ripple',
    'buck.fSw' => 'template.buck.f_sw',
    'halfBridge.vDc' => 'template.half_bridge.v_dc',
    'halfBridge.vOut' => 'template.half_bridge.v_out',
    'halfBridge.iLAvg' => 'template.half_bridge.i_l_avg',
    'halfBridge.iRipple' => 'template.half_bridge.i_ripple',
    'halfBridge.fSw' => 'template.half_bridge.f_sw',
    'b6.vDc' => 'template.b6.v_dc',
    'b6.iPeak' => 'template.b6.i_peak',
    'b6.m' => 'template.b6.m',
    'b6.cosPhi' => 'template.b6.cos_phi',
    'b6.fSw' => 'template.b6.f_sw',
    _ => null,
  };

  /// SI unit shown next to the field (empty for dimensionless).
  final String unit;

  /// Reads the value (SI unit) from the study.
  final double Function(StudyDto) get;

  /// Returns a study with the value (SI unit) replaced.
  final StudyDto Function(StudyDto, double) set;

  /// Whether input text uses SI prefixes (`false` for dimensionless numbers).
  final bool prefix;
}

// The inductor and the stored template schematic (format v11) are kept on every edit.
StudyDto _buck(StudyDto s, BuckStudyDto b) => s.copyWith(buck: b);
StudyDto _hb(StudyDto s, HalfBridgeStudyDto h) => s.copyWith(halfBridge: h);
StudyDto _b6(StudyDto s, B6StudyDto b) => s.copyWith(b6: b);

/// Numeric inputs per topology, in display order.
final Map<Topology, List<StudyField>> studyFields = {
  Topology.buck: [
    StudyField(
      'buck.vIn',
      'V_in',
      'V',
      (s) => s.buck!.vIn,
      (s, v) => _buck(s, s.buck!.copyWith(vIn: v)),
    ),
    StudyField(
      'buck.vOut',
      'V_out',
      'V',
      (s) => s.buck!.vOut,
      (s, v) => _buck(s, s.buck!.copyWith(vOut: v)),
    ),
    StudyField(
      'buck.iOut',
      'I_out',
      'A',
      (s) => s.buck!.iOut,
      (s, v) => _buck(s, s.buck!.copyWith(iOut: v)),
    ),
    StudyField(
      'buck.iRipple',
      'ΔI_L',
      'A',
      (s) => s.buck!.iRipple,
      (s, v) => _buck(s, s.buck!.copyWith(iRipple: v)),
    ),
    StudyField(
      'buck.fSw',
      'f_sw',
      'Hz',
      (s) => s.buck!.fSw,
      (s, v) => _buck(s, s.buck!.copyWith(fSw: v)),
    ),
  ],
  Topology.halfBridge: [
    StudyField(
      'halfBridge.vDc',
      'V_dc',
      'V',
      (s) => s.halfBridge!.vDc,
      (s, v) => _hb(s, s.halfBridge!.copyWith(vDc: v)),
    ),
    StudyField(
      'halfBridge.vOut',
      'V_out',
      'V',
      (s) => s.halfBridge!.vOut,
      (s, v) => _hb(s, s.halfBridge!.copyWith(vOut: v)),
    ),
    StudyField(
      'halfBridge.iLAvg',
      'I_L,avg',
      'A',
      (s) => s.halfBridge!.iLAvg,
      (s, v) => _hb(s, s.halfBridge!.copyWith(iLAvg: v)),
    ),
    StudyField(
      'halfBridge.iRipple',
      'ΔI_L',
      'A',
      (s) => s.halfBridge!.iRipple,
      (s, v) => _hb(s, s.halfBridge!.copyWith(iRipple: v)),
    ),
    StudyField(
      'halfBridge.fSw',
      'f_sw',
      'Hz',
      (s) => s.halfBridge!.fSw,
      (s, v) => _hb(s, s.halfBridge!.copyWith(fSw: v)),
    ),
  ],
  Topology.b6: [
    StudyField(
      'b6.vDc',
      'V_dc',
      'V',
      (s) => s.b6!.vDc,
      (s, v) => _b6(s, s.b6!.copyWith(vDc: v)),
    ),
    StudyField(
      'b6.iPeak',
      'Î',
      'A',
      (s) => s.b6!.iPeak,
      (s, v) => _b6(s, s.b6!.copyWith(iPeak: v)),
    ),
    StudyField(
      'b6.m',
      'm',
      '',
      (s) => s.b6!.m,
      (s, v) => _b6(s, s.b6!.copyWith(m: v)),
      prefix: false,
    ),
    StudyField(
      'b6.cosPhi',
      'cos φ',
      '',
      (s) => s.b6!.cosPhi,
      (s, v) => _b6(s, s.b6!.copyWith(cosPhi: v)),
      prefix: false,
    ),
    StudyField(
      'b6.fSw',
      'f_sw',
      'Hz',
      (s) => s.b6!.fSw,
      (s, v) => _b6(s, s.b6!.copyWith(fSw: v)),
    ),
  ],
  // The own circuit has no operating-point fields: its values are in the schematic.
  Topology.circuit: [],
  // The v2.3.0 templates have no hand-written fields: their form is built from the template
  // registry of Rust (`TemplateOperatingPointForm`).
  Topology.boost: [],
  Topology.dab: [],
  Topology.fullBridge: [],
  Topology.flyback: [],
  Topology.pushPull: [],
  Topology.cllc: [],
  Topology.bidirectionalCll: [],
};

/// Library record kind that a placement of [kind] uses: a diode placement uses the diode of an
/// IGBT record.
DeviceKind libraryKindOf(DeviceKind kind) =>
    kind == DeviceKind.diode ? DeviceKind.igbt : kind;

/// Whether projects of [t] can be calculated: the registry's `implemented` flag
/// (`TemplateInfoDto.implemented` of `templateRegistry()`); the own circuit always can.
///
/// Buck, half bridge and B6 are always calculated (they have their own forms and DTOs, so they
/// do not need the registry here).
bool topologyAvailable(Topology t) =>
    !isGenericTemplate(t) || (templateInfoOf(t)?.implemented ?? true);

/// Display name of a topology: the registry text of a template, "own circuit" otherwise.
String topologyLabel(Topology t) => switch (t) {
  Topology.circuit => currentL10n.projectTopologyCircuit,
  // The label keys of the registry (`template.<topology>`); no registry call needed.
  Topology.buck => templateText('template.buck.name'),
  Topology.halfBridge => templateText('template.half_bridge.name'),
  Topology.b6 => templateText('template.b6.name'),
  _ => templateText(templateInfoOf(t)!.labelKey),
};

/// Display name of a simulation mode (the selector in the editor and the results).
String simulationModeLabel(SimulationModeDto m) => switch (m) {
  SimulationModeDto.analytic => currentL10n.projectSimModeAnalytic,
  SimulationModeDto.switching => currentL10n.projectSimModeSwitching,
  SimulationModeDto.shooting => currentL10n.projectSimModeShooting,
};

extension SimulationDtoEdit on SimulationDto {
  /// Copy with the given fields replaced. The optional values are passed as functions so
  /// that `() => null` clears one (back to the default of `jouleon_io::Simulation`).
  SimulationDto copyWith({
    SimulationModeDto? mode,
    double? Function()? tStop,
    double? Function()? relTol,
    BigInt? Function()? maxPeriods,
    double? Function()? ssTol,
    double? Function()? hMax,
    double? Function()? cOut,
    double? Function()? esr,
    double? Function()? fOut,
  }) => SimulationDto(
    mode: mode ?? this.mode,
    tStop: tStop != null ? tStop() : this.tStop,
    relTol: relTol != null ? relTol() : this.relTol,
    maxPeriods: maxPeriods != null ? maxPeriods() : this.maxPeriods,
    ssTol: ssTol != null ? ssTol() : this.ssTol,
    hMax: hMax != null ? hMax() : this.hMax,
    cOut: cOut != null ? cOut() : this.cOut,
    esr: esr != null ? esr() : this.esr,
    fOut: fOut != null ? fOut() : this.fOut,
  );
}

/// Edits of the generic template study (the v2.3.0 templates), by registry key.
extension TemplateStudyDtoEdit on TemplateStudyDto {
  /// The numeric value of parameter [key]; `null` if absent.
  double? valueOf(String key) =>
      values.where((v) => v.key == key).map((v) => v.value).firstOrNull;

  /// The chosen value of enum parameter [key]; `null` if the study leaves it at its default.
  String? choiceOf(String key) =>
      choices.where((c) => c.key == key).map((c) => c.choice).firstOrNull;

  /// The part ids of role [role], empty if the study has none.
  List<String> partsOf(String role) =>
      parts.where((p) => p.role == role).expand((p) => p.parts).toList();

  /// Copy with numeric parameter [key] set to [value] (`null`: absent, optional ones only).
  TemplateStudyDto withValue(String key, double? value) => TemplateStudyDto(
    values: [
      for (final v in values)
        v.key == key ? TemplateValueDto(key: key, value: value) : v,
      if (!values.any((v) => v.key == key))
        TemplateValueDto(key: key, value: value),
    ],
    choices: List.of(choices),
    parts: List.of(parts),
  );

  /// Copy with enum parameter [key] set to [choice].
  TemplateStudyDto withChoice(String key, String choice) => TemplateStudyDto(
    values: List.of(values),
    choices: [
      for (final c in choices)
        c.key == key ? TemplateChoiceValueDto(key: key, choice: choice) : c,
      if (!choices.any((c) => c.key == key))
        TemplateChoiceValueDto(key: key, choice: choice),
    ],
    parts: List.of(parts),
  );
}

extension TemplateProjectEdit on ProjectDto {
  /// Copy whose generic template study is [t]; the inductor and the stored schematic stay.
  ProjectDto withTemplate(TemplateStudyDto t) =>
      copyWith(study: study.copyWith(template: t));

  /// Sets the device class of part placement [partId] together with its library id.
  ProjectDto withPartKind(String partId, DeviceKind kind, String libraryId) =>
      copyWith(
        parts: [
          for (final p in parts)
            p.id == partId
                ? PartDto(id: p.id, libraryId: libraryId, kind: kind)
                : p,
        ],
      );
}
