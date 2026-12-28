// The user guide (docs/user/README.md): links to its own sections lead somewhere
// (jouleon/jouleon-app#53).
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';

/// The anchor GitHub gives a [heading].
String anchor(String heading) => heading
    .toLowerCase()
    .replaceAll(RegExp(r'[^\p{L}\p{N}\p{M} _-]', unicode: true), '')
    .replaceAll(' ', '-');

void main() {
  test('links to sections have their heading', () {
    final guide = File('../docs/user/README.md').readAsStringSync();
    final anchors = <String>{
      for (final h in RegExp(r'^#+ (.+)$', multiLine: true).allMatches(guide))
        anchor(h[1]!.trim()),
    };
    final links = [
      for (final l in RegExp(r'\]\(#([^)]*)\)').allMatches(guide)) l[1]!,
    ];
    expect(links, isNotEmpty);
    expect(links.toSet().difference(anchors), isEmpty);
  });
}
