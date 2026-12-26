import 'dart:io';
import 'dart:typed_data';

import 'package:file_selector/file_selector.dart';

Future<String?> saveLabFile(
  String filename,
  Uint8List bytes,
  String mimeType,
) async {
  if (Platform.isAndroid || Platform.isIOS) {
    throw UnsupportedError('Use Copy Hex on mobile or export on desktop/web.');
  }
  final extension = filename.split('.').last;
  final location = await getSaveLocation(
    suggestedName: filename,
    acceptedTypeGroups: [
      XTypeGroup(
        label: extension,
        extensions: [extension],
        mimeTypes: [mimeType],
      ),
    ],
  );
  if (location == null) return null;
  await XFile.fromData(
    bytes,
    name: filename,
    mimeType: mimeType,
  ).saveTo(location.path);
  return location.path;
}
