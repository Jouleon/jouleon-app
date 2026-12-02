// Project API (P2-FFI-01) through the real Rust library (crates/jouleon-ffi).
//
// Needs the native library built first, see test/support/rust_library.dart.
import 'package:flutter_rust_bridge/flutter_rust_bridge_for_generated.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:jouleon/src/features/project/project_edit.dart'
    show topologyAvailable;
import 'package:jouleon/src/rust/api.dart';
import 'package:jouleon/src/rust/frb_generated.dart';

import 'support/rust_library.dart';

void main() {
  setUpAll(() async {
    await RustLib.init(
      externalLibrary: ExternalLibrary.open(rustLibraryPath()),
    );
  });

  test('new project survives a JSON round trip', () {
    for (final t in Topology.values) {
      final p = projectNew(topology: t);
      expect(p.study.topology, t);
      projectValidate(project: p);
      // Generated `==` compares List fields by identity, so compare the JSON text.
      final json = projectToJson(project: p);
      expect(projectToJson(project: projectFromJson(json: json)), json);
    }
  });

  test('v2.3.0 templates open but are not calculated yet', () async {
    for (final info in templateRegistry()) {
      expect(
        topologyAvailable(info.topology),
        info.implemented,
        reason: info.key,
      );
      if (info.implemented) continue;
      final p = projectNew(topology: info.topology);
      expect(p.study.template, isNotNull);
      expect(
        () => projectEvaluate(project: p),
        throwsA(isA<String>().having((e) => e, 'error', contains(info.task!))),
      );
    }
  });

  test('B6 evaluates to twelve devices on a shared heat sink', () async {
    final b = await projectEvaluate(project: projectNew(topology: Topology.b6));
    expect(b.devices, hasLength(12));
    expect(b.devices.first.role, 'igbt_a_upper');
    expect(b.tSink, isNotNull);
    expect(b.totalW, greaterThan(0));
  });

  test('sweep endpoints are the requested values', () async {
    final pts = await projectSweep(
      project: projectNew(topology: Topology.buck),
      param: SweepParam.loadCurrent,
      from: 5,
      to: 25,
      n: 5,
    );
    expect(pts.map((p) => p.value), [5, 10, 15, 20, 25]);
    expect(pts.every((p) => p.balance != null && p.error == null), isTrue);
  });

  test('inconsistent project and bad JSON give errors', () async {
    expect(() => projectFromJson(json: 'nope'), throwsA(isA<String>()));
    final buck = projectNew(topology: Topology.buck);
    final broken = ProjectDto(
      name: buck.name,
      parts: buck.parts,
      thermal: buck.thermal,
      study: StudyDto(topology: Topology.b6, buck: buck.study.buck),
      componentsJson: '',
    );
    expect(() => projectValidate(project: broken), throwsA(isA<String>()));
    await expectLater(projectEvaluate(project: broken), throwsA(isA<String>()));
  });
}
