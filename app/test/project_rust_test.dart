// Project API (P2-FFI-01) through the real Rust library (jouleon-ffi).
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

  test('the registry decides which templates are calculated', () async {
    for (final info in templateRegistry()) {
      expect(
        topologyAvailable(info.topology),
        info.implemented,
        reason: info.key,
      );
      final p = projectNew(topology: info.topology);
      expect(p.study.topology, info.topology);
      projectValidate(project: p);
      if (!info.implemented) {
        // Opens and saves, but evaluating names the open task.
        expect(p.study.template, isNotNull);
        expect(
          () => projectEvaluate(project: p),
          throwsA(
            isA<String>().having((e) => e, 'error', contains(info.task!)),
          ),
          reason: info.key,
        );
        continue;
      }
      final b = await projectEvaluate(project: p);
      final placements = info.roles.fold<int>(0, (n, r) => n + r.count);
      expect(b.devices, hasLength(placements), reason: info.key);
      expect(b.totalW, greaterThan(0), reason: info.key);
      // The rows add up to the total: devices, the inductor and the clamp.
      final rows =
          b.devices.fold<double>(0, (s, d) => s + d.totalW) +
          (b.inductor?.totalW ?? 0) +
          (b.clampW ?? 0);
      expect(rows, closeTo(b.totalW, 1e-9 * b.totalW), reason: info.key);
      expect(
        b.clampW != null,
        info.topology == Topology.flyback || info.topology == Topology.pushPull,
        reason: info.key,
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
