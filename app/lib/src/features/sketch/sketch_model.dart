// Small helpers on the generated draft types of the sketch import (`rust/sketch.dart`): copies
// with changes, boxes and names. The meaning of a draft (pins, nets, values, questions) is Rust's.
import 'dart:ui';

import '../../rust/schematic.dart';
import '../../rust/sketch.dart';

extension SketchRectView on SketchRectDto {
  Rect get rect => Rect.fromLTRB(x0, y0, x1, y1);
}

extension RectToSketch on Rect {
  SketchRectDto get dto =>
      SketchRectDto(x0: left, y0: top, x1: right, y1: bottom);
}

extension SketchPointView on SketchPointDto {
  Offset get offset => Offset(x, y);
}

extension SketchPinText on SketchPinDto {
  /// `M1.drain`, as in the texts of Rust.
  String get text => '$part_.$pin';
}

extension SketchPartCopy on SketchPartDto {
  /// A copy with the given changes; the functions allow setting `null`.
  SketchPartDto copyWith({
    String? name,
    SchematicSymbolKind? Function()? kind,
    SketchRectDto? area,
    SketchSide? Function()? firstPin,
    List<bool>? dotsReversed,
    String? Function()? text,
    double? Function()? value,
    double? Function()? confidence,
  }) => SketchPartDto(
    name: name ?? this.name,
    kind: kind != null ? kind() : this.kind,
    area: area ?? this.area,
    firstPin: firstPin != null ? firstPin() : this.firstPin,
    dotsReversed: dotsReversed ?? this.dotsReversed,
    text: text != null ? text() : this.text,
    value: value != null ? value() : this.value,
    confidence: confidence != null ? confidence() : this.confidence,
    label: label,
  );
}

extension SketchDraftCopy on SketchDraftDto {
  SketchDraftDto copyWith({
    List<SketchPartDto>? parts,
    List<SketchRectDto>? texts,
    List<SketchCrossingDto>? crossings,
    List<SketchJoinDto>? joins,
    List<String>? accepted,
    SketchPinDto? Function()? ground,
    List<SketchReadNetDto>? readNets,
  }) => SketchDraftDto(
    width: width,
    height: height,
    parts: parts ?? this.parts,
    texts: texts ?? this.texts,
    crossings: crossings ?? this.crossings,
    joins: joins ?? this.joins,
    accepted: accepted ?? this.accepted,
    ground: ground != null ? ground() : this.ground,
    readNets: readNets ?? this.readNets,
  );

  /// The draft with part [index] replaced by [part].
  SketchDraftDto withPart(int index, SketchPartDto part) =>
      copyWith(parts: [...parts]..[index] = part);

  /// The draft with every pin mapped by [f]; pins that [f] maps to `null` are taken out, with the
  /// connection they belong to.
  SketchDraftDto _mapPins(SketchPinDto? Function(SketchPinDto) f) => copyWith(
    joins: [
      for (final j in joins)
        if ((f(j.a), f(j.b)) case (final a?, final b?))
          SketchJoinDto(a: a, b: b),
    ],
    ground: () => ground == null ? null : f(ground!),
    readNets: [
      for (final n in readNets)
        SketchReadNetDto(pins: [for (final p in n.pins) ?f(p)]),
    ],
  );

  /// Renames part [index]; its connections follow, unless another part has the same old name.
  SketchDraftDto renamed(int index, String name) {
    final old = parts[index].name;
    final d = withPart(index, parts[index].copyWith(name: name));
    if (parts.where((p) => p.name == old).length > 1) return d;
    return d
        .withoutAnswers(old)
        ._mapPins(
          (p) => p.part_ == old ? SketchPinDto(part_: name, pin: p.pin) : p,
        );
  }

  /// Takes part [index] out, with everything said about its pins.
  SketchDraftDto withoutPart(int index) {
    final old = parts[index].name;
    final d = copyWith(parts: [...parts]..removeAt(index));
    if (parts.where((p) => p.name == old).length > 1) return d;
    return d.withoutAnswers(old)._mapPins((p) => p.part_ == old ? null : p);
  }

  /// Forgets what the user accepted about the part [name], so that a changed part or another one
  /// that gets this name is asked about again. [code]: only questions whose code starts with it.
  SketchDraftDto withoutAnswers(String name, {String code = ''}) {
    // Keys of Rust: `value_missing:R1`, `open_pin:R1 a`, `gap:A.a/B.b`, `nets_differ:A.a=B.b`.
    final about = RegExp('[:/=]${RegExp.escape(name)}(?=[./= ]|\$)');
    return copyWith(
      accepted: [
        for (final k in accepted)
          if (!k.startsWith(code) || !about.hasMatch(k)) k,
      ],
    );
  }
}

/// Whether the ends of a part of [kind] differ, so that the side of its first pin matters.
bool hasDirection(SchematicSymbolKind? kind) => switch (kind) {
  SchematicSymbolKind.voltageSource ||
  SchematicSymbolKind.currentSource ||
  SchematicSymbolKind.diode ||
  SchematicSymbolKind.mosfet ||
  SchematicSymbolKind.igbt ||
  SchematicSymbolKind.thyristor ||
  SchematicSymbolKind.vcvs ||
  SchematicSymbolKind.vccs ||
  SchematicSymbolKind.opAmp => true,
  _ => false,
};
