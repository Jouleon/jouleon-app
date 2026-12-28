// Saving to a file that the user chose: a failed save leaves the old file as it was
// (jouleon/jouleon-app#49).
@TestOn('linux || mac-os')
library;

import 'dart:async';
import 'dart:io';

import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:jouleon/src/features/field2d/geometry_files.dart';
import 'package:jouleon/src/features/plot/plot_export.dart';
import 'package:jouleon/src/features/project/project_io.dart';
import 'package:jouleon/src/features/report/report_export.dart';
import 'package:jouleon/src/features/schematic/schematic_api.dart';
import 'package:jouleon/src/features/studies/study_files.dart';
import 'package:jouleon/src/save_file.dart';

/// A file on a disk that is full after the first [room] bytes of a write.
class _FullDiskFile extends Fake implements File {
  _FullDiskFile(this._f, this.room);

  final File _f;
  final int room;

  @override
  String get path => _f.path;
  @override
  Directory get parent => _f.parent;
  @override
  Future<bool> exists() => _f.exists();
  @override
  Future<FileStat> stat() => _f.stat();
  @override
  Future<File> create({bool recursive = false, bool exclusive = false}) =>
      _f.create(recursive: recursive, exclusive: exclusive);
  @override
  Future<RandomAccessFile> open({FileMode mode = FileMode.read}) =>
      _f.open(mode: mode);
  @override
  Future<File> rename(String newPath) => _f.rename(newPath);
  @override
  Future<FileSystemEntity> delete({bool recursive = false}) => _f.delete();
  @override
  Future<File> writeAsBytes(
    List<int> bytes, {
    FileMode mode = FileMode.write,
    bool flush = false,
  }) async {
    await _f.writeAsBytes(bytes.take(room).toList(), mode: mode, flush: flush);
    throw FileSystemException(
      'write failed',
      path,
      const OSError('No space left on device', 28),
    );
  }
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  late Directory dir;
  setUp(() => dir = Directory.systemTemp.createTempSync('jouleon_save'));
  tearDown(() => dir.deleteSync(recursive: true));

  int mode(File f) => f.statSync().mode & 0x1ff;

  test(
    'writes a new file and replaces an old one, without leftovers',
    () async {
      final f = File('${dir.path}/p.jouleon');
      await writeTextFile(f.path, 'eins µ');
      expect(f.readAsStringSync(), 'eins µ');
      await writeTextFile(f.path, 'zwei');
      expect(f.readAsStringSync(), 'zwei');
      expect(dir.listSync(), hasLength(1));
    },
  );

  final bytes = Uint8List.fromList(List.filled(9000, 66));
  final text = 'B' * 9000;
  for (final (name, write) in <(String, Future<void> Function(String))>[
    ('project', (p) => const LocalProjectFileSystem().write(p, text)),
    ('schematic', (p) => const LocalSchematicFileSystem().write(p, text)),
    ('geometry', (p) => const LocalGeometryFileSystem().write(p, text)),
    ('load profile', (p) => const LocalStudyFileSystem().write(p, text)),
    ('report', (p) => const ReportApi().write(p, bytes)),
    ('plot', (p) => const PlotExportApi().write(p, bytes, mimeType: 'x/y')),
  ]) {
    test('a full disk leaves the old $name as it was', () async {
      final f = File('${dir.path}/file')..writeAsStringSync('the old one');
      final real = Zone.current;
      await expectLater(
        IOOverrides.runZoned(
          () => write(f.path),
          createFile: (path) => _FullDiskFile(real.run(() => File(path)), 4096),
        ),
        throwsA(isA<FileSystemException>()),
      );
      expect(f.readAsStringSync(), 'the old one');
      expect(dir.listSync(), hasLength(1));
    });
  }

  test('keeps the permissions of the old file', () async {
    final f = File('${dir.path}/shared.jouleon')..writeAsStringSync('old');
    Process.runSync('chmod', ['664', f.path]);
    await writeTextFile(f.path, 'new');
    expect(f.readAsStringSync(), 'new');
    expect(mode(f), 0x1b4); // 0664
  });

  test('a link stays a link, its target gets the content', () async {
    final sub = Directory('${dir.path}/real')..createSync();
    final target = File('${sub.path}/p.jouleon')..writeAsStringSync('old');
    final link = Link('${dir.path}/p.jouleon')..createSync(target.path);
    await writeTextFile(link.path, 'new');
    expect(FileSystemEntity.isLinkSync(link.path), isTrue);
    expect(target.readAsStringSync(), 'new');
    expect(sub.listSync(), hasLength(1));
  });

  test('a link to a missing file stays a link', () async {
    final target = File('${dir.path}/target');
    final link = Link('${dir.path}/p.jouleon')..createSync(target.path);
    await writeTextFile(link.path, 'new');
    expect(FileSystemEntity.isLinkSync(link.path), isTrue);
    expect(target.readAsStringSync(), 'new');
  });

  test('a name as long as the file system allows', () async {
    final f = File('${dir.path}/${'n' * 247}.jouleon');
    await writeTextFile(f.path, 'eins');
    await writeTextFile(f.path, 'zwei');
    expect(f.readAsStringSync(), 'zwei');
    expect(dir.listSync(), hasLength(1));
  });

  test('a write-protected file is not replaced', () async {
    final f = File('${dir.path}/p.jouleon')..writeAsStringSync('old');
    Process.runSync('chmod', ['444', f.path]);
    await expectLater(
      writeTextFile(f.path, 'new'),
      throwsA(isA<FileSystemException>()),
    );
    expect(f.readAsStringSync(), 'old');
    expect(dir.listSync(), hasLength(1));
  }, skip: _root ? 'root may write everything' : false);

  test(
    'in a folder that takes no new files the file is written in place',
    () async {
      final f = File('${dir.path}/p.jouleon')..writeAsStringSync('old');
      Process.runSync('chmod', ['555', dir.path]);
      addTearDown(() => Process.runSync('chmod', ['755', dir.path]));
      await writeTextFile(f.path, 'new');
      expect(f.readAsStringSync(), 'new');
    },
    skip: _root ? 'root may write everywhere' : false,
  );

  test('a document of Android is written through its content URI', () async {
    const channel = MethodChannel('dev.jouleon/platform');
    final messenger =
        TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger;
    final calls = <MethodCall>[];
    messenger.setMockMethodCallHandler(channel, (c) async {
      calls.add(c);
      return null;
    });
    addTearDown(() => messenger.setMockMethodCallHandler(channel, null));
    const uri = 'content://docs/document/profile.csv';
    // The export of a load profile (jouleon/jouleon-app#50).
    await const LocalStudyFileSystem().write(uri, 'a;b');
    expect(calls.single.method, 'writeUri');
    expect(calls.single.arguments, {
      'uri': uri,
      'bytes': Uint8List.fromList('a;b'.codeUnits),
    });
  });
}

final _root = Process.runSync('id', ['-u']).stdout.toString().trim() == '0';
