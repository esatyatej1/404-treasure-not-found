import 'dart:js_interop';
import 'dart:typed_data';

import 'package:web/web.dart' as web;

String? storeGet(String key) {
  try {
    return web.window.localStorage.getItem(key);
  } catch (_) {
    return null;
  }
}

void storeSet(String key, String value) {
  try {
    web.window.localStorage.setItem(key, value);
  } catch (_) {}
}

void storeRemove(String key) {
  try {
    web.window.localStorage.removeItem(key);
  } catch (_) {}
}

/// The sticker code in the page address (?scan=CODE), if any.
String? scanCodeInAddress() {
  final code = Uri.base.queryParameters['scan']?.trim().toUpperCase();
  return (code == null || code.isEmpty) ? null : code;
}

/// Removes ?scan=CODE from the address bar so a reload does not scan again.
void clearScanFromAddress() {
  try {
    final u = Uri.base;
    final q = Map<String, String>.from(u.queryParameters)..remove('scan');
    final clean = u.replace(queryParameters: q.isEmpty ? null : q);
    var s = clean.toString();
    if (q.isEmpty && s.endsWith('?')) s = s.substring(0, s.length - 1);
    web.window.history.replaceState(null, '', s);
  } catch (_) {}
}

/// Saves bytes as a file download.
void downloadFile(String name, List<int> bytes, String mime) {
  final blob = web.Blob([Uint8List.fromList(bytes).toJS].toJS, web.BlobPropertyBag(type: mime));
  final url = web.URL.createObjectURL(blob);
  final a = web.HTMLAnchorElement()
    ..href = url
    ..download = name;
  web.document.body?.append(a);
  a.click();
  a.remove();
  Future<void>.delayed(const Duration(seconds: 5), () => web.URL.revokeObjectURL(url));
}

/// Opens an address in a new browser tab.
void openInNewTab(String url) {
  web.window.open(url, '_blank');
}
