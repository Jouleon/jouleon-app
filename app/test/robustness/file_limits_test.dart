// Size limit of files read by the app (#222): a file above 50 MiB is refused before it is
// read, with the same text as Rust's `IoError::TooLarge`, translated in German.
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:jouleon/l10n/l10n.dart';
import 'package:jouleon/src/file_limits.dart';
import 'package:jouleon/src/messages.dart';

void main() {
  test('the limit is 50 MiB, like jouleon_io::MAX_FILE_BYTES', () {
    expect(maxFileBytes, 52428800);
    checkFileSize(maxFileBytes);
    expect(
      () => checkFileSize(maxFileBytes + 1),
      throwsA(isA<FileTooLargeException>()),
    );
  });

  test(
    'an oversized file is refused before reading, a small one is read',
    () async {
      final dir = await Directory.systemTemp.createTemp('jouleon-limit');
      addTearDown(() => dir.delete(recursive: true));
      final small = File('${dir.path}/small.jouleon')..writeAsStringSync('{}');
      expect(await readTextFileLimited(small.path), '{}');
      // A sparse file: the length is above the limit without writing 50 MiB.
      final big = File('${dir.path}/big.jouleon');
      final raf = big.openSync(mode: FileMode.write)
        ..setPositionSync(maxFileBytes)
        ..writeByteSync(0x20);
      raf.closeSync();
      await expectLater(
        readTextFileLimited(big.path),
        throwsA(isA<FileTooLargeException>()),
      );
    },
  );

  test('the message matches Rust and is translated', () {
    const e = FileTooLargeException(52428801);
    expect(
      e.toString(),
      'file too large: 52428801 bytes, at most 52428800 bytes (50 MiB) are read',
    );
    setActiveLanguageCode('de');
    addTearDown(() => setActiveLanguageCode('en'));
    expect(
      localizedError(e),
      'Die Datei ist zu groß (52428801 Byte); Jouleon liest höchstens 50 MiB.',
    );
  });
}
