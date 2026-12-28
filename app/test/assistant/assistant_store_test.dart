// The stored assistant settings: the API key goes to the key store, and withdrawing the consent
// deletes it everywhere.
import 'dart:convert';
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:jouleon/src/features/assistant/assistant_settings.dart';

class _Keys implements ApiKeyStore {
  String? key;
  bool missing = false;
  bool locked = false;
  final writes = <String>[];

  void _check() {
    if (missing || locked) throw StateError('no key store');
  }

  @override
  Future<String?> read() async {
    _check();
    return key;
  }

  @override
  Future<void> write(String k) async {
    _check();
    writes.add(k);
    key = k;
  }

  @override
  Future<void> delete() async {
    _check();
    key = null;
  }
}

void main() {
  late Directory dir;
  late File file;
  late _Keys keys;
  setUp(() {
    dir = Directory.systemTemp.createTempSync('jouleon_assistant');
    file = File('${dir.path}/assistant.json');
    keys = _Keys();
  });
  tearDown(() => dir.deleteSync(recursive: true));

  JsonAssistantSettingsStore store() =>
      JsonAssistantSettingsStore(file: file, keys: keys);
  Map<String, Object?> stored() =>
      jsonDecode(file.readAsStringSync()) as Map<String, Object?>;

  const cloud = AssistantSettings(
    mode: AssistantMode.cloud,
    cloudConsent: true,
    apiKey: 'sk-1',
  );
  final withdrawn = cloud.copyWith(
    mode: AssistantMode.off,
    cloudConsent: false,
    apiKey: '',
  );

  test('the key is in the key store, not in the file', () async {
    await store().save(cloud);
    expect(keys.key, 'sk-1');
    expect(file.readAsStringSync(), isNot(contains('sk-1')));
    final s = await store().load();
    expect(s!.apiKey, 'sk-1');
    expect(s.cloudAllowed, isTrue);
  });

  test('withdrawing the consent deletes the key', () async {
    await store().save(cloud);
    final s = store();
    await s.load();
    await s.save(withdrawn);
    expect(keys.key, isNull);
    expect((await store().load())!.apiKey, isEmpty);
  });

  test('a key in the file of an older version moves', () async {
    file.writeAsStringSync(
      jsonEncode({'mode': 'cloud', 'cloud_consent': true, 'api_key': 'sk-0'}),
    );
    final s = await store().load();
    expect(s!.apiKey, 'sk-0');
    expect(keys.key, 'sk-0');
    expect(file.readAsStringSync(), isNot(contains('sk-0')));
  });

  test(
    'without a key store the key stays in the file and is deleted there',
    () async {
      keys.missing = true;
      await store().save(cloud);
      expect(stored()['api_key'], 'sk-1');
      final s = store();
      expect((await s.load())!.apiKey, 'sk-1');
      await s.save(withdrawn);
      expect(file.readAsStringSync(), isNot(contains('sk-1')));
      // Settings without a key never need the key store.
      await s.save(withdrawn.copyWith(nCtx: 4096));
    },
  );

  test('a locked key store loses no key and hides no failed delete', () async {
    await store().save(cloud);
    keys.locked = true;
    final s = store();
    final loaded = (await s.load())!;
    expect(loaded.apiKey, isEmpty);
    await s.save(loaded.copyWith(nCtx: 4096));
    keys.locked = false;
    expect((await store().load())!.apiKey, 'sk-1');

    keys.locked = true;
    final t = store();
    await t.load();
    await expectLater(t.save(withdrawn), throwsException);
    expect(stored()['cloud_consent'], isFalse);
    // The next save tries again.
    keys.locked = false;
    await t.save(withdrawn);
    expect(keys.key, isNull);
  });

  test(
    'a key of an outdated consent stays while the key store is locked',
    () async {
      file.writeAsStringSync(
        jsonEncode({
          'mode': 'cloud',
          'cloud_consent': true,
          'api_key_in_key_store': true,
        }),
      );
      keys.key = 'sk-1';
      keys.locked = true;
      final s = store();
      final loaded = (await s.load())!;
      expect(loaded.consentOutdated, isTrue);
      keys.locked = false;
      await s.save(loaded.copyWith(nCtx: 4096));
      expect(keys.key, 'sk-1');
      expect((await store().load())!.apiKey, 'sk-1');
    },
  );

  test('saves run one after the other and the last one counts', () async {
    final s = store();
    await Future.wait([
      for (final k in ['a', 'ab', 'abc']) s.save(cloud.copyWith(apiKey: k)),
      s.save(withdrawn),
    ]);
    expect(keys.key, isNull);
    expect(stored()['cloud_consent'], isFalse);
  });
}
