// The drawn symbols mean what the simulation computes: direction of the arrows of a MOSFET and
// an IGBT, polarity of the antiparallel diode, coils of a transformer, "−" of a turned source.
// Each check samples the ink of one symbol at points in grid units from its position (x to the
// right, y downwards, as on screen). Real Rust library for the pins and the default symbols.
import 'dart:ui' as ui;

import 'package:flutter_rust_bridge/flutter_rust_bridge_for_generated.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:jouleon/src/features/schematic/schematic_api.dart';
import 'package:jouleon/src/features/schematic/schematic_controller.dart';
import 'package:jouleon/src/features/schematic/schematic_model.dart';
import 'package:jouleon/src/features/schematic/schematic_painter.dart';
import 'package:jouleon/src/rust/frb_generated.dart';
import 'package:jouleon/src/rust/schematic.dart';
import 'package:material_ui/material_ui.dart';

import '../support/rust_library.dart';

/// Pixels per grid unit and half the width of the picture in grid units.
const _scale = 100, _half = 5;

/// Picture of one symbol, dark on white.
class _Drawing {
  const _Drawing(this._rgba);

  final ByteData _rgba;

  /// True if something is drawn within one pixel of ([x], [y]).
  bool ink(double x, double y) {
    const width = 2 * _half * _scale;
    final px = ((x + _half) * _scale).round();
    final py = ((y + _half) * _scale).round();
    for (var dy = -1; dy <= 1; dy++) {
      for (var dx = -1; dx <= 1; dx++) {
        if (_rgba.getUint8(((py + dy) * width + px + dx) * 4) < 128) {
          return true;
        }
      }
    }
    return false;
  }
}

void main() {
  final api = SchematicApi();

  setUpAll(() async {
    await RustLib.init(
      externalLibrary: ExternalLibrary.open(rustLibraryPath()),
    );
  });

  Future<_Drawing> draw(
    SchematicSymbolKind kind, {
    int rotation = 0,
    String? flag,
  }) async {
    final s = api.newSymbol(kind, 0, 0, const []);
    final symbol = SchematicSymbolDto(
      name: s.name,
      kind: s.kind,
      x: 0,
      y: 0,
      rotation: rotation,
      mirror: false,
      waveform: s.waveform,
      params: [
        for (final p in s.params)
          p.key == flag ? SchematicParamDto(key: p.key, value: 1) : p,
      ],
      net: s.net,
      pwlT: s.pwlT,
      pwlV: s.pwlV,
      part_: s.part_,
      permeability: s.permeability,
    );
    if (flag != null) expect(symbol.param(flag), 1);
    const side = 2 * _half * _scale;
    final recorder = ui.PictureRecorder();
    SchematicPainter(
      state: SchematicState(
        doc: SchematicDto(
          title: '',
          symbols: [symbol],
          wires: const [],
          junctions: const [],
        ),
      ),
      api: api,
      view: SchematicView(
        origin: Offset(side / 2, side / 2),
        scale: _scale.toDouble(),
      ),
      colors: SchematicColors.of(
        const ColorScheme.light(surface: Colors.white, onSurface: Colors.black),
      ),
      readOnly: true,
      labels: false,
      grid: false,
    ).paint(Canvas(recorder), Size(side.toDouble(), side.toDouble()));
    final image = await recorder.endRecording().toImage(side, side);
    final bytes = await image.toByteData();
    image.dispose();
    return _Drawing(bytes!);
  }

  test(
    'artificial network: resistors to the reference, earth clear of line 2',
    () async {
      final d = await draw(SchematicSymbolKind.lisn);
      // Coils on both lines, the resistor boxes between them.
      expect(d.ink(0, -2), isTrue);
      expect(d.ink(1.35, -1), isTrue);
      expect(d.ink(1.35, 1), isTrue);
      // Earth in the middle, a gap below it, then the coil of line 2.
      expect(d.ink(0, 0.6), isTrue);
      expect(d.ink(0, 1.3), isFalse);
    },
  );

  test('MOSFET: n-channel, normally off', () async {
    final d = await draw(SchematicSymbolKind.mosfet);
    // The channel is broken between drain, substrate and source.
    for (final y in [-0.6, 0.0, 0.6]) {
      expect(d.ink(-0.45, y), isTrue, reason: 'channel at $y');
    }
    expect(d.ink(-0.45, -0.3), isFalse);
    expect(d.ink(-0.45, 0.3), isFalse);
    // Substrate arrow: wide on the source side, its tip at the channel.
    for (final side in [-0.1, 0.1]) {
      expect(d.ink(-0.16, side), isTrue);
      expect(d.ink(-0.36, side), isFalse);
    }
    // The substrate is connected to the source, not to the drain.
    expect(d.ink(0, 0.3), isTrue);
    expect(d.ink(0, -0.3), isFalse);
  });

  test('IGBT: not the MOSFET symbol, emitter arrow points outwards', () async {
    final d = await draw(SchematicSymbolKind.igbt);
    expect(d.ink(-0.45, 0.3), isTrue, reason: 'unbroken bar');
    expect(d.ink(0, 0.3), isFalse, reason: 'no substrate connection');
    // Arrow on the emitter: wide on the side of the bar, its tip at the emitter pin.
    expect(d.ink(-0.288, 0.654), isTrue);
    expect(d.ink(-0.146, 0.796), isFalse);
    // No arrow on the collector.
    expect(d.ink(-0.288, -0.654), isFalse);
  });

  test('antiparallel diode: anode at source and emitter', () async {
    for (final (kind, flag) in [
      (SchematicSymbolKind.mosfet, 'body_diode'),
      (SchematicSymbolKind.igbt, 'diode'),
    ]) {
      final d = await draw(kind, flag: flag);
      // The triangle is wide at the bottom, the cathode bar is at the top.
      expect(d.ink(0.4, 0.38), isTrue, reason: '$kind');
      expect(d.ink(0.4, -0.3), isFalse, reason: '$kind');
      expect(d.ink(0.4, -0.4), isTrue, reason: '$kind');
      expect((await draw(kind)).ink(0.7, 0), isFalse, reason: '$kind');
    }
  });

  test('transformer: the coils bulge towards the core', () async {
    final d = await draw(SchematicSymbolKind.transformer);
    for (final side in [-1, 1]) {
      expect(d.ink(side * 0.75, -0.75), isTrue);
      expect(d.ink(side * 1.25, -0.75), isFalse);
    }
  });

  test('the minus sign stays horizontal at every rotation', () async {
    for (final (rotation, x, y) in [
      (0, 0.0, 0.5),
      (90, -0.5, 0.0),
      (180, 0.0, -0.5),
      (270, 0.5, 0.0),
    ]) {
      final d = await draw(
        SchematicSymbolKind.voltageSource,
        rotation: rotation,
      );
      expect(d.ink(x - 0.2, y), isTrue, reason: '$rotation°');
      expect(d.ink(x + 0.2, y), isTrue, reason: '$rotation°');
      expect(d.ink(x, y - 0.2), isFalse, reason: '$rotation°');
      expect(d.ink(x, y + 0.2), isFalse, reason: '$rotation°');
    }
  });

  test('thermal symbols: ambient below its pin, heat flows out of a chip', () async {
    final r = await draw(SchematicSymbolKind.thermalResistor);
    // The box of a resistor with a wave of heat in it instead of an empty one.
    expect(r.ink(-0.45, 0), isTrue);
    expect(r.ink(0.45, 0), isTrue);
    expect(r.ink(0, 0), isTrue);
    final c = await draw(SchematicSymbolKind.thermalCapacitor);
    // Two pins that close the circuit, for the heat source too.
    final p = await draw(SchematicSymbolKind.heatSource);
    for (final y in [-1.5, 1.5]) {
      expect(c.ink(0, y), isTrue);
      expect(p.ink(0, y), isTrue);
    }
    // The gap between the plate and the body.
    expect(c.ink(0, -0.2), isFalse);
    final a = await draw(SchematicSymbolKind.thermalAmbient);
    expect(a.ink(0, 0.3), isTrue);
    expect(a.ink(0.7, 0.5), isTrue);
    expect(a.ink(0, -0.5), isFalse);
    // The case line of the chip, or the dot of the junction.
    final atCase = await draw(SchematicSymbolKind.deviceHeat);
    expect(atCase.ink(0, 0.5), isTrue);
    expect(atCase.ink(0.5, -0.15), isTrue);
    expect(atCase.ink(0, -0.4), isFalse);
    final atJunction = await draw(
      SchematicSymbolKind.deviceHeat,
      flag: 'at_junction',
    );
    expect(atJunction.ink(0.5, -0.15), isFalse);
    expect(atJunction.ink(0, -0.4), isTrue);
  });
}
