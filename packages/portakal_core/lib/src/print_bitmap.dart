import 'dart:math' as math;
import 'dart:typed_data';

import 'native/escpos.dart';
import 'encoding.dart';
import 'native/tsc.dart';
import 'native/cpcl.dart';
import 'native/zpl.dart';
import 'preview_from_bytes.dart';
import 'types.dart';

/// Compile a canonical one-bit raster using the SDK writers. One means black.
/// Validates bounds before writing; no cutter, transport or automatic retry.
Uint8List compilePrintBitmap(
  MonochromeBitmap bitmap,
  PreviewByteProtocol protocol, {
  int dpi = 203,
  bool tsplBitmapInverted = false,
}) {
  if (bitmap.width <= 0 ||
      bitmap.width > 2048 ||
      bitmap.width % 8 != 0 ||
      bitmap.height <= 0 ||
      bitmap.height > 8192 ||
      bitmap.width * bitmap.height > 4000000 ||
      bitmap.bytesPerRow != bitmap.width ~/ 8 ||
      bitmap.data.length != bitmap.bytesPerRow * bitmap.height ||
      dpi <= 0 ||
      dpi > 1200) {
    throw ArgumentError('Invalid or oversized monochrome print bitmap.');
  }
  final rowBytes = bitmap.bytesPerRow;
  switch (protocol) {
    case PreviewByteProtocol.escpos:
      final printer = EscPosPrinter()..initialize();
      for (var y = 0; y < bitmap.height; y += 256) {
        final rows = math.min(256, bitmap.height - y);
        printer.raster(
          data: Uint8List.sublistView(
              bitmap.data, y * rowBytes, (y + rows) * rowBytes),
          bytesPerRow: rowBytes,
          height: rows,
        );
      }
      return printer.toBytes();
    case PreviewByteProtocol.tsc:
      final data = tsplBitmapInverted
          ? Uint8List.fromList([for (final value in bitmap.data) value ^ 255])
          : bitmap.data;
      return (TscPrinter()
            ..sizeDots(bitmap.width, bitmap.height)
            ..clear()
            ..bitmap(
              x: 0,
              y: 0,
              data: data,
              bytesPerRow: rowBytes,
              height: bitmap.height,
            )
            ..print())
          .toBytes();
    case PreviewByteProtocol.cpcl:
      final printer = CpclPrinter()
        ..startPage(hDpi: dpi, vDpi: dpi, heightDots: bitmap.height)
        ..pageWidth(bitmap.width);
      for (var y = 0; y < bitmap.height; y += 256) {
        final rows = math.min(256, bitmap.height - y);
        printer.graphic(
          x: 0,
          y: y,
          data: Uint8List.sublistView(
              bitmap.data, y * rowBytes, (y + rows) * rowBytes),
          bytesPerRow: rowBytes,
          height: rows,
        );
      }
      return (printer
            ..form()
            ..print())
          .toBytes();
    case PreviewByteProtocol.zpl:
      final printer = ZplPrinter(encoding: const ZplEncoding.legacy())
        ..startFormat()
        ..printWidth(bitmap.width)
        ..labelLength(bitmap.height)
        ..rawAscii('^LH0,0');
      for (var y = 0; y < bitmap.height; y += 256) {
        final rows = math.min(256, bitmap.height - y);
        printer.graphicField(
          x: 0,
          y: y,
          data: Uint8List.sublistView(
              bitmap.data, y * rowBytes, (y + rows) * rowBytes),
          bytesPerRow: rowBytes,
          height: rows,
        );
      }
      return (printer
            ..printQuantity()
            ..endFormat())
          .toBytes();
  }
}
