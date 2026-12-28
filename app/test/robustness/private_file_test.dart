// Files with secrets are readable by the user's account only.
@TestOn('linux || mac-os')
library;

import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:jouleon/src/features/mcp/mcp_controller.dart';
import 'package:jouleon/src/private_file.dart';

void main() {
  late Directory dir;
  setUp(() => dir = Directory.systemTemp.createTempSync('jouleon_private'));
  tearDown(() => dir.deleteSync(recursive: true));

  int mode(FileSystemEntity e) => e.statSync().mode & 0x1ff;

  File openToAll(String name, String text) {
    final f = File('${dir.path}/$name')..writeAsStringSync(text);
    Process.runSync('chmod', ['644', f.path]);
    expect(mode(f), 0x1a4); // 0644
    return f;
  }

  test('a private file replaces one that others could read', () async {
    final f = openToAll('s.json', 'old');
    await writePrivateFile(f, 'new');
    expect(f.readAsStringSync(), 'new');
    expect(mode(f), 0x180); // 0600
    expect(mode(dir), 0x1c0); // 0700
    expect(dir.listSync(), hasLength(1));
  });

  test('of overlapping saves the last one counts', () async {
    final f = File('${dir.path}/mcp_server.json');
    final store = JsonMcpSettingsStore(file: f);
    await Future.wait([
      for (final p in [8, 87, 876, 8765])
        store.save((enabled: true, port: p, token: 't')),
    ]);
    expect((await store.load())?.port, 8765);
    expect(dir.listSync(), hasLength(1));
  });

  test('the file of an older version is made private at the start', () async {
    final f = openToAll('mcp_server.json', '{}');
    await JsonMcpSettingsStore(file: f).protect();
    expect(mode(f), 0x180);
    f.deleteSync();
    await JsonMcpSettingsStore(file: f).protect();
  });

  test(
    'the MCP token is private, also in the file of an older version',
    () async {
      final f = openToAll(
        'mcp_server.json',
        '{"enabled": true, "port": 8765, "token": "t"}',
      );
      final store = JsonMcpSettingsStore(file: f);
      expect((await store.load())?.token, 't');
      expect(mode(f), 0x180);
      f.deleteSync();
      await store.save((enabled: true, port: 1, token: 'u'));
      expect(mode(f), 0x180);
      expect((await store.load())?.token, 'u');
    },
  );
}
