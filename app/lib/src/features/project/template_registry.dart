// The converter template registry of Rust (`template_registry()`), as the app uses it: which
// templates exist, which are calculated, their groups, inputs, part roles and texts. The
// registry is data only; nothing here is physics. Texts come from the ARB files through
// [templateText] (label key `template.dab.phase_shift` → ARB key `templateDabPhaseShift`).
import '../../rust/api.dart';
import '../../units.dart';
import '../help/field_help.dart' show FieldBounds;
import '../../../l10n/l10n.dart';
import 'template_texts.dart';

/// Every converter template of the registry, in dialog order (buck, half bridge, B6, then the
/// v2.3.0 templates). Read once: the registry is static data of the Rust library.
final List<TemplateInfoDto> templateRegistryEntries = templateRegistry();

/// The registry entry of [t]; `null` for the own circuit.
TemplateInfoDto? templateInfoOf(Topology t) {
  for (final i in templateRegistryEntries) {
    if (i.topology == t) return i;
  }
  return null;
}

/// `true` for the templates whose study the DTO carries generically (`StudyDto.template`):
/// every template except buck, half bridge and B6, which have their own DTOs and forms.
bool isGenericTemplate(Topology t) => switch (t) {
  Topology.buck ||
  Topology.halfBridge ||
  Topology.b6 ||
  Topology.circuit => false,
  _ => true,
};

/// Text of registry label key [key] (`template.…`) in the current language; the key itself if
/// the ARB files have none (the test of the registry texts keeps that from happening).
String templateText(String key) => templateTextIn(currentL10n, key) ?? key;

/// Name of a role position (`a_upper` → "Leg A upper").
String templatePositionText(String position) =>
    templateText('template.position.$position');

/// Label of placement [index] of role [role] of [info]: the role name, plus the position name
/// for a role with several positions ("Primary bridge · Leg A upper").
String templateRoleLabel(TemplateRoleDto role, [int index = 0]) {
  final name = templateText(role.labelKey);
  if (role.positions.isEmpty) return name;
  return '$name · ${templatePositionText(role.positions[index])}';
}

/// Label of the placement [partId] of a template study [p] as its part picker shows it
/// ([templateRoleLabel], e.g. "Schalter (Primärseite)"); `null` if [p] is no generic
/// template study or has no such placement.
String? templatePartLabel(ProjectDto p, String partId) {
  final tpl = p.study.template;
  final info = templateInfoOf(p.study.topology);
  if (tpl == null || info == null) return null;
  for (final role in info.roles) {
    final i = tpl.parts
        .where((r) => r.role == role.key)
        .expand((r) => r.parts)
        .toList()
        .indexOf(partId);
    if (i >= 0) return templateRoleLabel(role, i);
  }
  return null;
}

/// Display name of a device class of a part placement.
String deviceKindLabel(DeviceKind k) => switch (k) {
  DeviceKind.mosfet => currentL10n.projectPartKindMosfet,
  DeviceKind.igbt => currentL10n.projectPartKindIgbt,
  DeviceKind.diode => currentL10n.projectPartKindDiode,
  DeviceKind.thyristor => currentL10n.schematicKindThyristor,
};

/// Written-out name of the part placement [partId] of [p], as the part pickers, the thermal
/// inputs and the results name it: the role of a generic template ([templatePartLabel]), the
/// role of the buck and the half bridge ("High-side switch"), the device and leg of the B6
/// ("IGBT · Leg A upper"); `null` for an own circuit or an unknown id.
String? partPlacementLabel(ProjectDto p, String partId) {
  final generic = templatePartLabel(p, partId);
  if (generic != null) return generic;
  final info = templateInfoOf(p.study.topology);
  if (info == null) return null;
  // Buck and half bridge: the study names the part of each switch; a project file may use
  // any placement id for it (`hs`), the app's own projects use the role key (`high_side`).
  final (high, low) = switch (p.study) {
    StudyDto(buck: final b?) => (b.highSide, b.lowSide),
    StudyDto(halfBridge: final h?) => (h.highSide, h.lowSide),
    _ => (null, null),
  };
  final roleKey = partId == high
      ? 'high_side'
      : partId == low
      ? 'low_side'
      : partId;
  for (final role in info.roles) {
    if (role.positions.isEmpty && role.key == roleKey) {
      return templateText(role.labelKey);
    }
  }
  if (p.study.topology == Topology.b6) {
    // B6: the study's six IGBTs and six diodes in leg position order, or (without a match)
    // the app's placement ids `<device>_<leg position>`, e.g. `igbt_a_upper`.
    const positions = [
      'a_upper',
      'a_lower',
      'b_upper',
      'b_lower',
      'c_upper',
      'c_lower',
    ];
    final b6 = p.study.b6;
    for (final (kind, ids) in [
      (DeviceKind.igbt, b6?.igbts ?? const <String>[]),
      (DeviceKind.diode, b6?.diodes ?? const <String>[]),
    ]) {
      final i = ids.indexOf(partId);
      if (i >= 0 && i < positions.length) {
        return '${deviceKindLabel(kind)} · ${templatePositionText(positions[i])}';
      }
    }
    final m = RegExp(r'^(igbt|diode)_(.+)$').firstMatch(partId);
    if (m != null) {
      final kind = m[1] == 'igbt' ? DeviceKind.igbt : DeviceKind.diode;
      return '${deviceKindLabel(kind)} · ${templatePositionText(m[2]!)}';
    }
  }
  return null;
}

/// Readable name of the device placement [partId] of [p] with its device class, as the part
/// pickers and the load-profile results show it: the written-out role and the class
/// ("High-side switch (MOSFET)"); the B6 name holds the class already ("IGBT · Leg A
/// upper"); an own circuit shows the schematic part name ("HS (MOSFET)"). [partId] itself
/// for an id that is no part of [p].
String partDisplayLabel(ProjectDto p, String partId) {
  final part = p.parts.where((x) => x.id == partId).firstOrNull;
  final role = partPlacementLabel(p, partId);
  if (part == null) return role ?? partId;
  final kind = deviceKindLabel(part.kind);
  if (role == null) return '$partId ($kind)';
  return p.study.topology == Topology.b6 ? role : '$role ($kind)';
}

/// The unit shown next to an input: the registry's SI unit, empty for dimensionless (`1`).
String templateUnit(TemplateParameterDto p) => p.unit == '1' ? '' : p.unit;

/// Whether the input text of [p] uses SI prefixes (not for dimensionless values and angles).
bool templateUnitTakesPrefix(TemplateParameterDto p) =>
    p.unit != '1' && p.unit != 'rad';

/// Valid range of [p] as text, e.g. `> 0 V`, `≥ 0 A`, `−1.571 rad … 1.571 rad`; empty if
/// unbounded. Numbers go through `units.dart`.
String templateRangeText(TemplateParameterDto p) {
  final unit = templateUnit(p);
  String n(double v) => formatSiAny(v, unit);
  final lo = p.min.isFinite;
  final hi = p.max.isFinite;
  if (lo && hi) {
    return '${p.minInclusive ? '' : '> '}${n(p.min)} … '
        '${p.maxInclusive ? '' : '< '}${n(p.max)}';
  }
  if (lo) return '${p.minInclusive ? '≥' : '>'} ${n(p.min)}';
  if (hi) return '${p.maxInclusive ? '≤' : '<'} ${n(p.max)}';
  return '';
}

/// Valid range of [p] as the input fields check it (the registry's bounds).
FieldBounds templateBounds(TemplateParameterDto p) => FieldBounds(
  min: p.min,
  minInclusive: p.minInclusive,
  max: p.max,
  maxInclusive: p.maxInclusive,
);

/// Label of the device whose result role id is [id] (`primary_a_upper`, `rectifier`,
/// `switches_b`, …: the registry's placement ids, see `TemplateRoleDto.defaultPartIds`), or
/// `null` for an id that no template has. Roles of the same name have the same text in every
/// template, so the first template with the role gives it.
String? templateRoleIdLabel(String id) {
  _roleIds ??= {
    for (final info in templateRegistryEntries)
      for (final role in info.roles)
        if (role.positions.isEmpty)
          role.key: (role, 0)
        else
          for (final (i, p) in role.positions.indexed)
            '${role.key}_$p': (role, i),
  };
  final hit = _roleIds![id];
  return hit == null ? null : templateRoleLabel(hit.$1, hit.$2);
}

Map<String, (TemplateRoleDto, int)>? _roleIds;
