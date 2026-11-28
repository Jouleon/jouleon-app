// Reads the shown text of an uncompressed PDF from `buildReportPdf(..., compress: false)`.
//
// The pdf package writes each word with the standard fonts as a Latin-1 literal string
// (`[(...)]TJ` or `(...) Tj`); the words are joined with single spaces in page order.
import 'dart:convert';
import 'dart:typed_data';

/// The words of all `Tj`/`TJ` strings in [pdf], joined with single spaces.
String pdfText(Uint8List pdf) {
  final raw = latin1.decode(pdf);
  final words = <String>[];
  var i = 0;
  while ((i = raw.indexOf('(', i)) >= 0) {
    final b = StringBuffer();
    var depth = 1, j = i + 1;
    for (; j < raw.length && depth > 0; j++) {
      final c = raw[j];
      if (c == r'\') {
        j++;
        final e = raw[j];
        b.write(switch (e) {
          'n' => '\n',
          'r' => '\r',
          't' => '\t',
          _ => e,
        });
        continue;
      }
      if (c == '(') depth++;
      if (c == ')' && --depth == 0) break;
      b.write(c);
    }
    final rest = raw.substring(j + 1, (j + 6).clamp(0, raw.length)).trimLeft();
    if (rest.startsWith('Tj') || rest.startsWith(']TJ')) {
      words.add(b.toString());
    }
    i = j + 1;
  }
  return words.join(' ');
}
