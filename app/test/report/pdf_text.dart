// Reads the shown text of an uncompressed PDF from `buildReportPdf(..., compress: false)`.
//
// The report embeds Noto Sans as CID fonts: the pdf package writes each word as a hex string of
// glyph codes (`[<0001 0002>]TJ`) and gives every font a /ToUnicode CMap (`<code> <unicode>`
// pairs). This reader follows the font selected by `/Fx size Tf`, decodes the codes through
// that font's CMap and joins the words with single spaces in page order. Literal strings
// (`(...) Tj`, standard fonts) are read as Latin-1.
import 'dart:convert';
import 'dart:typed_data';

final _obj = RegExp(r'(\d+) 0 obj\s*(.*?)endobj', dotAll: true);
final _fontDict = RegExp(r'/Font\s*<<(.*?)>>', dotAll: true);
final _fontRef = RegExp(r'/(\w+)\s+(\d+) 0 R');
final _toUnicode = RegExp(r'/ToUnicode\s+(\d+) 0 R');
final _bfchar = RegExp(r'<([0-9A-Fa-f]{4})>\s*<([0-9A-Fa-f]+)>');
final _token = RegExp(
  r'/(\w+)\s+[\d.]+\s+Tf|\[((?:<[0-9A-Fa-f]*>|\((?:\\.|[^\\)])*\)|[-\d.\s])*)\]\s*TJ|'
  r'<([0-9A-Fa-f]*)>\s*Tj|\(((?:\\.|[^\\)])*)\)\s*Tj',
);

/// The words of all `Tj`/`TJ` strings in [pdf], joined with single spaces.
String pdfText(Uint8List pdf) {
  final raw = latin1.decode(pdf);
  final objects = {
    for (final m in _obj.allMatches(raw)) m.group(1)!: m.group(2)!,
  };
  // Font resource name → code → text, for every font with a ToUnicode CMap.
  final cmaps = <String, Map<int, String>>{};
  for (final d in _fontDict.allMatches(raw)) {
    for (final f in _fontRef.allMatches(d.group(1)!)) {
      final font = objects[f.group(2)!] ?? '';
      final tu = _toUnicode.firstMatch(font);
      if (tu == null) continue;
      final cmap = objects[tu.group(1)!] ?? '';
      cmaps[f.group(1)!] = {
        for (final b in _bfchar.allMatches(cmap))
          int.parse(b.group(1)!, radix: 16): _utf16(b.group(2)!),
      };
    }
  }

  final words = <String>[];
  String? font;
  String hex(String h) {
    final map = cmaps[font] ?? const {};
    final b = StringBuffer();
    for (var i = 0; i + 4 <= h.length; i += 4) {
      final code = int.parse(h.substring(i, i + 4), radix: 16);
      b.write(map[code] ?? '�');
    }
    return b.toString();
  }

  for (final m in _token.allMatches(raw)) {
    if (m.group(1) != null) {
      font = m.group(1);
    } else if (m.group(2) != null) {
      final b = StringBuffer();
      for (final s in RegExp(
        r'<([0-9A-Fa-f]*)>|\(((?:\\.|[^\\)])*)\)',
      ).allMatches(m.group(2)!)) {
        b.write(s.group(1) != null ? hex(s.group(1)!) : _literal(s.group(2)!));
      }
      words.add(b.toString());
    } else if (m.group(3) != null) {
      words.add(hex(m.group(3)!));
    } else {
      words.add(_literal(m.group(4)!));
    }
  }
  return words.join(' ');
}

String _utf16(String hex) => String.fromCharCodes([
  for (var i = 0; i + 4 <= hex.length; i += 4)
    int.parse(hex.substring(i, i + 4), radix: 16),
]);

String _literal(String s) => s.replaceAllMapped(
  RegExp(r'\\(.)'),
  (m) => switch (m.group(1)) {
    'n' => '\n',
    'r' => '\r',
    't' => '\t',
    final c => c!,
  },
);
