// V23-APP-05: every label key of the Rust template registry has a German and an English text
// in the ARB files, so that no template shows a raw key. Real Rust library (registry data).
import 'package:flutter_rust_bridge/flutter_rust_bridge_for_generated.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:jouleon/l10n/app_localizations.dart';
import 'package:jouleon/src/features/project/project_edit.dart';
import 'package:jouleon/src/features/project/template_registry.dart';
import 'package:jouleon/src/features/project/template_texts.dart';
import 'package:jouleon/src/rust/api.dart';
import 'package:jouleon/src/rust/frb_generated.dart';
import 'package:material_ui/material_ui.dart';

import '../support/rust_library.dart';

/// Every label key the registry uses (groups, names, inputs, choices, roles, positions).
Set<String> registryLabelKeys() {
  final keys = <String>{};
  for (final i in templateRegistryEntries) {
    keys
      ..add(i.labelKey)
      ..add(i.groupLabelKey);
    for (final p in i.parameters) {
      keys.add(p.labelKey);
      for (final c in p.choices) {
        keys.add(c.labelKey);
      }
    }
    for (final r in i.roles) {
      keys.add(r.labelKey);
      for (final pos in r.positions) {
        keys.add('template.position.$pos');
      }
    }
  }
  return keys;
}

void main() {
  setUpAll(() async {
    await RustLib.init(
      externalLibrary: ExternalLibrary.open(rustLibraryPath()),
    );
  });

  test('the registry lists all ten templates', () {
    expect(templateRegistryEntries.map((i) => i.topology).toSet(), {
      for (final t in Topology.values)
        if (t != Topology.circuit) t,
    });
    expect(templateRegistryEntries, hasLength(10));
  });

  for (final code in ['de', 'en']) {
    test('every registry label key has a text in $code', () {
      final l = lookupAppLocalizations(Locale(code));
      final keys = registryLabelKeys();
      expect(keys.length, greaterThan(60));
      final missing = [
        for (final k in keys)
          if ((templateTextIn(l, k) ?? '').trim().isEmpty) k,
      ];
      expect(missing, isEmpty);
    });
  }

  test('topologyLabel of the hand-written templates matches the registry', () {
    for (final t in [Topology.buck, Topology.halfBridge, Topology.b6]) {
      final info = templateInfoOf(t)!;
      expect(topologyLabel(t), templateText(info.labelKey), reason: info.key);
    }
  });

  test('an unknown key has no text', () {
    expect(
      templateTextIn(lookupAppLocalizations(const Locale('en')), 'template.x'),
      isNull,
    );
  });

  test('the two languages differ where the words differ', () {
    final de = lookupAppLocalizations(const Locale('de'));
    final en = lookupAppLocalizations(const Locale('en'));
    expect(templateTextIn(de, 'template.group.isolated'), 'Isoliert');
    expect(templateTextIn(en, 'template.group.isolated'), 'Isolated');
  });

  test('every role id of a result maps to a label', () {
    for (final i in templateRegistryEntries) {
      for (final r in i.roles) {
        final ids = r.positions.isEmpty
            ? [r.key]
            : [for (final pos in r.positions) '${r.key}_$pos'];
        for (final id in ids) {
          expect(templateRoleIdLabel(id), isNotNull, reason: '${i.key} $id');
        }
      }
    }
  });
}
