// Export of the plot screen: the plotted signals as CSV and the plot as a PNG image. The
// samples come from Rust undecimated (`samplesIn`); Dart only writes them out. No physics.
import 'dart:io';
import 'dart:typed_data';

import 'package:file_selector/file_selector.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../platform_android.dart';
import '../../rust/api.dart';
import '../../units.dart';

/// Save dialog and file writing of the plot export; the web demo and tests replace it.
class PlotExportApi {
  const PlotExportApi();

  /// Native save dialog for a file of type [extension] ([label] in the dialog, [mimeType] on
  /// Android); null if cancelled.
  Future<String?> pickSavePath(
    String suggestedName, {
    required String label,
    required String extension,
    required String mimeType,
  }) async => Platform.isAndroid
      ? AndroidPlatform.createDocument(suggestedName, mimeType)
      : (await getSaveLocation(
          suggestedName: suggestedName,
          acceptedTypeGroups: [
            XTypeGroup(label: label, extensions: [extension]),
          ],
        ))?.path;

  /// Whether [share] is offered (the Android app: share sheet).
  bool get canShare => AndroidPlatform.available;

  /// Opens the system share sheet for [bytes] as file [name] ([title] heads the sheet).
  Future<void> share(
    String name,
    Uint8List bytes, {
    required String mimeType,
    required String title,
  }) =>
      AndroidPlatform.shareBytes(name, bytes, mimeType: mimeType, title: title);

  /// Writes [bytes] to [path] ([mimeType] for the browser download of the web demo).
  Future<void> write(
    String path,
    Uint8List bytes, {
    required String mimeType,
  }) => isContentUri(path)
      ? AndroidPlatform.write(path, bytes)
      : File(path).writeAsBytes(bytes, flush: true);
}

/// The side effects of the plot export.
final plotExportApiProvider = Provider<PlotExportApi>(
  (ref) => const PlotExportApi(),
);

/// One exported column: header text and the undecimated samples of the exported range.
typedef CsvColumn = ({String header, DecimatedSeries samples});

/// [s] as a cell of a CSV file.
String csvCell(String s) =>
    s.contains(RegExp(r'[",\n]')) ? '"${s.replaceAll('"', '""')}"' : s;

/// CSV text of [columns] (all on the same time base): `#` comment lines ([comments]), a header
/// line `t (s),<header>,…` and one line per time point of the first column. A column with
/// fewer samples (must not happen on one time base) leaves its cells empty.
String buildPlotCsv(
  List<CsvColumn> columns, {
  List<String> comments = const [],
}) {
  final b = StringBuffer();
  for (final c in comments) {
    for (final line in c.split('\n')) {
      b.writeln('# $line');
    }
  }
  b.writeln(['t (s)', for (final c in columns) csvCell(c.header)].join(','));
  if (columns.isEmpty) return b.toString();
  final x = columns.first.samples.x;
  for (var i = 0; i < x.length; i++) {
    b.writeln(
      [
        formatCsvNumber(x[i]),
        for (final c in columns)
          i < c.samples.y.length ? formatCsvNumber(c.samples.y[i]) : '',
      ].join(','),
    );
  }
  return b.toString();
}
