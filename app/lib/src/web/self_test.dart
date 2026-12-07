// Self test of the web demo (v2.5.0): with `?selftest` in the URL, the demo evaluates bundled
// example projects through the WebAssembly core and prints the numbers as one console line
// `JOULEON_SELFTEST {json}`. `scripts/web/e2e.js` reads it and `scripts/web/compare.py` checks
// it against the native build (`crates/jouleon-ffi/examples/web_reference.rs`, same JSON
// shape). Normal visitors never run it.
import 'dart:convert';

import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart' show rootBundle;

import '../rust/api.dart';

/// Examples of the self test: one per mode-1 topology of the demo's acceptance criteria.
const selfTestExamples = ['buck-inductor', 'half-bridge', 'b6-heatsink'];

/// Sweep of the self test: f_sw from 10 kHz to 300 kHz in 20 points (same as the reference).
const _sweepFromHz = 10e3;
const _sweepToHz = 300e3;
const _sweepPoints = 20;

Map<String, Object?> _balance(LossBalance b) => {
  'total_w': b.totalW,
  'efficiency': b.efficiency,
  't_sink': b.tSink,
  'devices': [
    for (final d in b.devices) {'id': d.id, 'total_w': d.totalW, 't_j': d.tJ},
  ],
};

/// Runs the self test and returns the JSON (also printed with the `JOULEON_SELFTEST` prefix).
/// `sweep_ms` is the wall time of each 20-point sweep in milliseconds.
Future<String> runSelfTest() async {
  final cases = <Map<String, Object?>>[];
  for (final id in selfTestExamples) {
    final text = await rootBundle.loadString('assets/examples/$id.jouleon');
    final file = projectFileFromJson(json: text);
    final balance = await projectEvaluate(project: file.project);
    final watch = Stopwatch()..start();
    final sweep = await projectSweep(
      project: file.project,
      param: SweepParam.switchingFrequency,
      from: _sweepFromHz,
      to: _sweepToHz,
      n: _sweepPoints,
    );
    watch.stop();
    cases.add({
      ..._balance(balance),
      'id': id,
      'sweep_total_w': [for (final p in sweep) p.balance?.totalW],
      'sweep_ms': watch.elapsedMilliseconds,
    });
  }
  final out = jsonEncode({'cases': cases});
  debugPrint('JOULEON_SELFTEST $out');
  return out;
}
