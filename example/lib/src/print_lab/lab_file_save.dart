import 'dart:typed_data';

import 'lab_file_save_stub.dart'
    if (dart.library.io) 'lab_file_save_io.dart'
    if (dart.library.js_interop) 'lab_file_save_web.dart'
    as platform;

/// A null result means the user cancelled. No fallback silently writes a file.
typedef LabFileSaver = Future<String?> Function(
  String filename,
  Uint8List bytes,
  String mimeType,
);

Future<String?> saveLabFile(
  String filename,
  Uint8List bytes,
  String mimeType,
) => platform.saveLabFile(filename, bytes, mimeType);
