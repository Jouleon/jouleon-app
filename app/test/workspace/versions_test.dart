// Released versions (Git support G5): a version opens read-only in the editor, and the results
// of two versions are shown side by side.
//
// The controller tests call the real Rust library (see test/support/rust_library.dart).
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_rust_bridge/flutter_rust_bridge_for_generated.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:jouleon/l10n/l10n.dart';
import 'package:jouleon/src/features/project/project_controller.dart';
import 'package:jouleon/src/features/project/project_edit.dart';
import 'package:jouleon/src/features/workspace/compare_results.dart';
import 'package:jouleon/src/rust/api.dart';
import 'package:jouleon/src/rust/frb_generated.dart';

import '../results/fixtures.dart';
import '../support/rust_library.dart';

void main() {
  setUpAll(() async {
    await RustLib.init(
      externalLibrary: ExternalLibrary.open(rustLibraryPath()),
    );
  });

  group('read-only version', () {
    late ProviderContainer c;
    late String json;

    setUp(() {
      c = ProviderContainer();
      addTearDown(c.dispose);
      json = projectFileToJson(file: projectFileNew(topology: Topology.buck));
    });

    test('opens without a path, takes no edits and can be calculated', () {
      final ctl = c.read(projectProvider.notifier);
      ctl.openVersion(json, '1.0.0');
      var s = c.read(projectProvider);
      expect(s.readOnly, isTrue);
      expect(s.readOnlyVersion, '1.0.0');
      expect(s.path, isNull);
      expect(s.dirty, isFalse);

      final name = s.project.name;
      ctl.update(s.project.copyWith(name: 'changed'));
      s = c.read(projectProvider);
      expect(s.project.name, name);
      expect(s.dirty, isFalse);
      expect(s.canUndo, isFalse);

      ctl.calculate();
      s = c.read(projectProvider);
      expect(s.calculated, isNotNull);
      expect(s.readOnly, isTrue, reason: 'calculating keeps the version');
    });

    test('"Edit as copy" makes an unsaved editable project', () {
      final ctl = c.read(projectProvider.notifier);
      ctl.openVersion(json, '1.0.0');
      ctl.editCopy();
      var s = c.read(projectProvider);
      expect(s.readOnly, isFalse);
      expect(s.path, isNull);
      expect(s.dirty, isTrue);

      ctl.update(s.project.copyWith(name: 'changed'));
      s = c.read(projectProvider);
      expect(s.project.name, 'changed');
    });

    test('opening another project ends the read-only view', () {
      final ctl = c.read(projectProvider.notifier);
      ctl.openVersion(json, '1.0.0');
      ctl.newProject(Topology.buck);
      expect(c.read(projectProvider).readOnly, isFalse);
    });
  });

  group('compareBalances', () {
    late ProjectDto project;

    setUp(() {
      setActiveLanguageCode('en');
      project = projectNew(topology: Topology.buck);
    });
    tearDown(() => setActiveLanguageCode('de'));

    test('puts both versions side by side and marks what changed', () {
      final newer = LossBalance(
        warnings: const [],
        devices: [
          buckBalance.devices.first,
          DeviceLoss(
            id: 'ls',
            role: 'low_side',
            kind: DeviceKind.mosfet,
            libraryId: 'example-b',
            conductionW: 2.5,
            switchingW: 0,
            reverseRecoveryW: 0.12,
            totalW: 2.62,
            tJ: 72.5,
          ),
        ],
        totalW: 4.97,
      );
      final rows = compareBalances(project, buckBalance, project, newer);
      final total = rows.firstWhere((r) => r.label == 'Total losses');
      expect(total.before, '4.72 W');
      expect(total.after, '4.97 W');
      expect(total.changed, isTrue);
      // No efficiency, heat sink, inductor or clamp in either version: no such rows.
      expect(rows.where((r) => r.label == 'Efficiency'), isEmpty);
      expect(rows.where((r) => r.label == 'T_sink'), isEmpty);
      // Two devices with loss and T_j each; the high side is the same in both versions.
      expect(rows, hasLength(1 + 4));
      expect(rows.where((r) => r.changed), hasLength(3));
    });

    test('a device of only one version shows a dash on the other side', () {
      const older = LossBalance(warnings: [], devices: [], totalW: 0);
      final rows = compareBalances(project, older, project, buckBalance);
      final hs = rows.where((r) => r.before == null).toList();
      expect(hs, hasLength(4));
      expect(hs.every((r) => r.after != null), isTrue);
    });
  });
}
