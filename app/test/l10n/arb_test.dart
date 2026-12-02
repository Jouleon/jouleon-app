// The ARB files must stay in step: same keys, same placeholders, a description for every key of
// the template (translators and later tasks read it), and keys that follow the convention.
import 'dart:convert';
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';

Map<String, dynamic> _arb(String name) =>
    jsonDecode(File('lib/l10n/$name').readAsStringSync())
        as Map<String, dynamic>;

Set<String> _keys(Map<String, dynamic> arb) =>
    arb.keys.where((k) => !k.startsWith('@')).toSet();

Set<String> _placeholders(String message) => {
  for (final m in RegExp(r'\{(\w+)\}').allMatches(message)) m.group(1)!,
};

void main() {
  final de = _arb('app_de.arb');
  final en = _arb('app_en.arb');

  test('app_en.arb has exactly the keys of the template app_de.arb', () {
    expect(_keys(en), _keys(de));
  });

  test('both languages use the same placeholders in every message', () {
    for (final k in _keys(de)) {
      expect(
        _placeholders(en[k] as String),
        _placeholders(de[k] as String),
        reason: k,
      );
    }
  });

  test('every template key has a description, no orphan metadata', () {
    for (final k in _keys(de)) {
      final meta = de['@$k'];
      expect(meta, isA<Map>(), reason: 'missing @$k in app_de.arb');
      expect((meta as Map)['description'], isA<String>(), reason: k);
    }
    for (final k in de.keys.where(
      (k) => k.startsWith('@') && k != '@@locale',
    )) {
      expect(_keys(de), contains(k.substring(1)), reason: k);
    }
  });

  test('every placeholder of a message is declared', () {
    for (final k in _keys(de)) {
      final declared =
          ((de['@$k'] as Map)['placeholders'] as Map?)?.keys.toSet() ?? {};
      expect(_placeholders(de[k] as String), declared, reason: k);
    }
  });

  test(
    'keys are camelCase, start with a feature name and have a text part',
    () {
      final shape = RegExp(r'^[a-z][a-z0-9]*([A-Z][a-z0-9]*)+$');
      for (final k in _keys(de)) {
        expect(
          shape.hasMatch(k),
          isTrue,
          reason: '$k is not feature+Element+Text',
        );
      }
    },
  );

  test('no translation is an empty string or a copy of a TODO', () {
    for (final arb in [de, en]) {
      for (final k in _keys(arb)) {
        final v = arb[k] as String;
        expect(v.trim(), isNotEmpty, reason: k);
        expect(v, isNot(contains('TODO')), reason: k);
      }
    }
  });
}
