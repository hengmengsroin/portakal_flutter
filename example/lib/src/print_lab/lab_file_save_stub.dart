import 'dart:typed_data';

Future<String?> saveLabFile(
  String filename,
  Uint8List bytes,
  String mimeType,
) => Future.error(
  UnsupportedError('File export is unavailable on this platform.'),
);
