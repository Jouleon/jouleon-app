import 'dart:js_interop';
import 'dart:typed_data';

import 'package:web/web.dart' as web;

/// Offers [bytes] as a download named [name] with MIME type [mimeType]: a blob URL and a
/// temporary `<a download>`; nothing is sent anywhere.
void downloadBytes(String name, Uint8List bytes, String mimeType) {
  final blob = web.Blob([bytes.toJS].toJS, web.BlobPropertyBag(type: mimeType));
  final url = web.URL.createObjectURL(blob);
  final a = web.HTMLAnchorElement()
    ..href = url
    ..download = name
    ..style.display = 'none';
  web.document.body!.append(a);
  a.click();
  a.remove();
  // Revoke later: some browsers start the download only after the click handler returned.
  Future<void>.delayed(
    const Duration(seconds: 30),
    () => web.URL.revokeObjectURL(url),
  );
}

/// Opens [url] in a new browser tab (`noopener`).
void openInNewTab(String url) {
  web.window.open(url, '_blank', 'noopener');
}

/// Lets the browser ask before the page is reloaded or left while [unsaved] is `true`. Returns
/// the function that ends this.
void Function() askBeforeLeaving(bool Function() unsaved) {
  final listener = (web.Event e) {
    if (unsaved()) e.preventDefault();
  }.toJS;
  web.window.addEventListener('beforeunload', listener);
  return () => web.window.removeEventListener('beforeunload', listener);
}
