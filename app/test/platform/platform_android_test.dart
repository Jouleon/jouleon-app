import 'package:flutter_test/flutter_test.dart';
import 'package:jouleon/src/platform_android.dart';

void main() {
  group('content URIs', () {
    test('file system paths are not content URIs and display unchanged', () {
      expect(isContentUri('/home/a/buck.jouleon'), isFalse);
      expect(displayPath('/home/a/buck.jouleon'), '/home/a/buck.jouleon');
      expect(displayPath(r'C:\p\buck.jouleon'), r'C:\p\buck.jouleon');
    });

    test('external storage document shows its file name', () {
      const uri =
          'content://com.android.externalstorage.documents/document/primary%3ADownload%2Fbuck%2048V.jouleon';
      expect(isContentUri(uri), isTrue);
      expect(displayPath(uri), 'buck 48V.jouleon');
    });

    test('document id without a path shows the id', () {
      expect(
        displayPath(
          'content://com.android.providers.downloads.documents/document/msf%3A42',
        ),
        '42',
      );
      expect(
        displayPath(
          'content://com.google.android.apps.docs.storage/document/acc%3D1%3Bdoc%3Dabc',
        ),
        'acc=1;doc=abc',
      );
    });

    test('broken escapes fall back to the raw segment', () {
      expect(displayPath('content://x/document/a%ZZb'), 'a%ZZb');
    });
  });

  test(
    'BackgroundRuns counts nested runs and passes results and errors through',
    () async {
      expect(BackgroundRuns.active, 0);
      final outer = BackgroundRuns.guard(
        Future<int>.delayed(const Duration(milliseconds: 10), () => 1),
      );
      final inner = BackgroundRuns.guard(Future<int>.value(2));
      expect(BackgroundRuns.active, 2);
      expect(await inner, 2);
      expect(await outer, 1);
      expect(BackgroundRuns.active, 0);
      await expectLater(
        BackgroundRuns.guard(Future<void>.error(StateError('x'))),
        throwsStateError,
      );
      expect(BackgroundRuns.active, 0);
    },
  );
}
