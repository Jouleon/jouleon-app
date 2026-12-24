import 'dart:typed_data';

/// Offers [bytes] as a download named [name] with MIME type [mimeType]. Only in the browser.
void downloadBytes(String name, Uint8List bytes, String mimeType) =>
    throw UnsupportedError('downloads exist only in the web demo');

/// Opens [url] in a new browser tab. Only in the browser.
void openInNewTab(String url) =>
    throw UnsupportedError('browser tabs exist only in the web demo');

/// Lets the browser ask before the page is left. Does nothing outside the browser, where the
/// app itself asks before the window closes.
void Function() askBeforeLeaving(bool Function() unsaved) => () {};
