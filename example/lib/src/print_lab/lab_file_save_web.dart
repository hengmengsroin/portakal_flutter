import 'dart:js_interop';
import 'dart:typed_data';

import 'package:web/web.dart' as web;

Future<String?> saveLabFile(
  String filename,
  Uint8List bytes,
  String mimeType,
) async {
  final blob = web.Blob([bytes.toJS].toJS, web.BlobPropertyBag(type: mimeType));
  final url = web.URL.createObjectURL(blob);
  final anchor = web.document.createElement('a') as web.HTMLAnchorElement;
  try {
    anchor.href = url;
    anchor.download = filename;
    web.document.body?.appendChild(anchor);
    anchor.click();
    return 'Browser downloads';
  } finally {
    anchor.remove();
    web.URL.revokeObjectURL(url);
  }
}
