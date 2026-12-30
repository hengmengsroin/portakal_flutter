import 'dart:typed_data';
import '../types.dart';

/// Parsed ESC/POS command.
class ESCPOSCommand {
  final String name;
  final Map<String, dynamic> params;
  ESCPOSCommand({required this.name, this.params = const {}});
}

/// Result of parsing ESC/POS binary data.
class ESCPOSParseResult {
  final List<ESCPOSCommand> commands;
  final List<LabelElement> elements;
  final List<String> warnings;

  final bool unrecoverableFramingError;

  ESCPOSParseResult({
    required this.commands,
    required this.elements,
    this.warnings = const [],
    this.unrecoverableFramingError = false,
  });
}

/// Parse ESC/POS binary data.
ESCPOSParseResult parseESCPOS(Uint8List data, {int? receiptWidthDots}) {
  if (receiptWidthDots != null && receiptWidthDots <= 0) {
    throw ArgumentError.value(receiptWidthDots, 'receiptWidthDots');
  }
  final commands = <ESCPOSCommand>[];
  final elements = <LabelElement>[];
  final warnings = <String>[];
  var unrecoverable = false;
  int i = 0;
  // State
  String? currentAlign;
  bool boldOn = false;
  int widthScale = 1, heightScale = 1;
  var receiptY = 0;
  var barcodeHeight = 80;
  var barcodeModuleWidth = 3;
  var barcodeHri = 0;

  parseLoop:
  while (i < data.length) {
    // DLE EOT (0x10 0x04)
    if (data[i] == 0x10 && i + 2 < data.length && data[i + 1] == 0x04) {
      commands.add(
        ESCPOSCommand(name: 'DLE EOT', params: {'type': data[i + 2]}),
      );
      i += 3;
      continue;
    }

    // ESC commands (0x1B)
    if (data[i] == 0x1B && i + 1 < data.length) {
      final next = data[i + 1];
      switch (next) {
        case 0x40: // ESC @
          commands.add(ESCPOSCommand(name: 'ESC @'));
          i += 2;
          continue;
        case 0x61: // ESC a (alignment)
          if (i + 2 < data.length) {
            final n = data[i + 2];
            final align = n == 0
                ? 'left'
                : n == 1
                    ? 'center'
                    : 'right';
            commands.add(
              ESCPOSCommand(name: 'ESC a', params: {'align': align}),
            );
            currentAlign = align;
          }
          i += 3;
          continue;
        case 0x45: // ESC E (bold)
          if (i + 2 < data.length) {
            boldOn = data[i + 2] != 0;
            commands.add(
              ESCPOSCommand(name: 'ESC E', params: {'bold': boldOn}),
            );
          }
          i += 3;
          continue;
        case 0x74: // ESC t (code page)
          if (i + 2 < data.length) {
            commands.add(
              ESCPOSCommand(name: 'ESC t', params: {'codePage': data[i + 2]}),
            );
          }
          i += 3;
          continue;
        case 0x4A: // ESC J (print and feed motion units)
        case 0x64: // ESC d (print and feed lines)
          final name = next == 0x4A ? 'ESC J' : 'ESC d';
          if (i + 2 >= data.length) {
            warnings.add('unrecoverable: $name feed parameter is missing.');
            unrecoverable = true;
            break parseLoop;
          }
          final n = data[i + 2];
          commands.add(ESCPOSCommand(name: name, params: {
            next == 0x4A ? 'motionUnits' : 'lines': n,
          }));
          // Approximate standard-mode blank feed only. Firmware motion units
          // and line spacing are device-specific. Explicitly report that risk.
          receiptY += next == 0x4A ? n : n * 12;
          i += 3;
          continue;
        case 0x70: // ESC p (cash drawer)
          if (i + 4 < data.length) {
            commands.add(
              ESCPOSCommand(
                name: 'ESC p',
                params: {
                  'pin': data[i + 2],
                  't1': data[i + 3],
                  't2': data[i + 4],
                },
              ),
            );
          }
          i += 5;
          continue;
      }
    }

    // GS commands (0x1D)
    if (data[i] == 0x1D && i + 1 < data.length) {
      final next = data[i + 1];
      switch (next) {
        case 0x21: // GS ! (character size)
          if (i + 2 < data.length) {
            final n = data[i + 2];
            widthScale = ((n >> 4) & 0x0F) + 1;
            heightScale = (n & 0x0F) + 1;
            commands.add(
              ESCPOSCommand(
                name: 'GS !',
                params: {'width': widthScale, 'height': heightScale},
              ),
            );
          }
          i += 3;
          continue;
        case 0x56: // GS V (cut)
          if (i + 2 >= data.length) {
            warnings.add('unrecoverable: GS V cut header incomplete.');
            unrecoverable = true;
            break parseLoop;
          }
          final mode = data[i + 2];
          if (const {0, 1, 48, 49}.contains(mode)) {
            commands.add(ESCPOSCommand(name: 'GS V', params: {'mode': mode}));
            i += 3;
          } else if (const {65, 66, 97, 98, 103, 104}.contains(mode)) {
            if (i + 3 >= data.length) {
              warnings.add('unrecoverable: GS V cut feed parameter missing.');
              unrecoverable = true;
              break parseLoop;
            }
            commands.add(ESCPOSCommand(name: 'GS V', params: {
              'mode': mode,
              'feed': data[i + 3],
            }));
            i += 4;
          } else {
            warnings
                .add('unrecoverable: GS V cut mode $mode is not supported.');
            unrecoverable = true;
            break parseLoop;
          }
          continue;
        case 0x68: // GS h (barcode height)
          if (i + 2 < data.length) {
            barcodeHeight = data[i + 2];
          }
          i += 3;
          continue;
        case 0x77: // GS w (barcode module width)
          if (i + 2 < data.length) {
            barcodeModuleWidth = data[i + 2];
          }
          i += 3;
          continue;
        case 0x48: // GS H (HRI position)
          if (i + 2 < data.length) {
            barcodeHri = data[i + 2];
          }
          i += 3;
          continue;
        case 0x66: // GS f (barcode HRI font)
          if (i + 2 >= data.length) {
            warnings.add('unrecoverable: GS f HRI font parameter missing.');
            unrecoverable = true;
            break parseLoop;
          }
          commands
              .add(ESCPOSCommand(name: 'GS f', params: {'font': data[i + 2]}));
          i += 3;
          continue;
        case 0x6B: // GS k (barcode)
          if (i + 3 < data.length) {
            final type = data[i + 2];
            final len = data[i + 3];
            if (i + 4 + len <= data.length) {
              var bcData = String.fromCharCodes(
                data.sublist(i + 4, i + 4 + len),
              );
              commands.add(
                ESCPOSCommand(
                  name: 'GS k',
                  params: {'type': type, 'data': bcData},
                ),
              );
              final sym = _escposBarcodeSymbology(type);
              if (sym == null) {
                warnings.add(
                  'GS k symbology type $type is not encoded for preview.',
                );
              }
              // Native Code 128 Function B starts with a code-set selector,
              // not literal printed data. Only the supported Code Set B
              // plain-text subset is decoded; other controls are diagnostic.
              if (sym == '128' && bcData.startsWith('{B')) {
                bcData = bcData.substring(2);
                if (bcData.contains('{')) {
                  warnings.add('GS k Code 128 set transitions not supported.');
                  bcData = '';
                }
              } else if (sym == '128' && bcData.startsWith('{')) {
                warnings.add('GS k Code 128 set transitions not supported.');
                bcData = '';
              }
              if (sym != null && bcData.isNotEmpty) {
                final h = barcodeHeight.clamp(1, 255);
                elements.add(
                  BarcodeElement(
                    content: bcData,
                    options: BarcodeOptions(
                      x: receiptWidthDots == null
                          ? 0
                          : currentAlign == 'center'
                              ? receiptWidthDots ~/ 2
                              : currentAlign == 'right'
                                  ? receiptWidthDots
                                  : 0,
                      alignment: receiptWidthDots == null
                          ? null
                          : currentAlign == 'center'
                              ? 2
                              : currentAlign == 'right'
                                  ? 3
                                  : null,
                      y: receiptY,
                      type: sym,
                      height: h,
                      readable: barcodeHri == 0 ? 0 : 1,
                      narrow: barcodeModuleWidth.clamp(2, 6),
                    ),
                  ),
                );
                receiptY += h + (barcodeHri == 0 ? 8 : 24);
              }
              i += 4 + len;
            } else {
              warnings.add(
                'unrecoverable: GS k barcode truncated (length $len).',
              );
              unrecoverable = true;
              break parseLoop;
            }
          } else {
            warnings.add('unrecoverable: GS k barcode header incomplete.');
            unrecoverable = true;
            break parseLoop;
          }
          continue;
        case 0x76: // GS v 0 (raster image)
          if (i + 7 < data.length && data[i + 2] == 0x30) {
            final mode = data[i + 3];
            final bytesPerRow = data[i + 4] | (data[i + 5] << 8);
            final rows = data[i + 6] | (data[i + 7] << 8);
            if (bytesPerRow == 0 || rows == 0) {
              warnings.add(
                  'unrecoverable: GS v 0 raster dimensions must be positive.');
              unrecoverable = true;
              break parseLoop;
            }
            final payload = bytesPerRow * rows;
            commands.add(
              ESCPOSCommand(
                name: 'GS v 0',
                params: {
                  'mode': mode,
                  'bytesPerRow': bytesPerRow,
                  'rows': rows,
                },
              ),
            );
            if (i + 8 + payload > data.length) {
              warnings.add(
                'unrecoverable: GS v 0 raster truncated (need $payload bytes).',
              );
              unrecoverable = true;
              break parseLoop;
            }
            final rasterBytes =
                Uint8List.sublistView(data, i + 8, i + 8 + payload);
            final width = bytesPerRow * 8;
            final bmp = MonochromeBitmap(
              data: rasterBytes,
              width: width,
              height: rows,
              bytesPerRow: bytesPerRow,
            );
            elements.add(
              ImageElement(
                bitmap: bmp,
                options: ImageOptions(
                  x: 0,
                  y: receiptY,
                  width: width,
                  height: rows,
                ),
              ),
            );
            // GS v 0 advances by the raster height, independent of line
            // spacing. Adjacent normal-size bands must not gain blank rows.
            receiptY += rows;
            if (mode != 0 && mode != 48) {
              warnings.add(
                'GS v 0 mode $mode compositing approximated as normal (0) in preview.',
              );
            }
            i += 8 + payload;
          } else {
            warnings.add(
              'unrecoverable: GS v 0 raster header incomplete or unsupported.',
            );
            unrecoverable = true;
            break parseLoop;
          }
          continue;
      }
    }

    // Regular text byte
    if (data[i] >= 0x20 && data[i] <= 0x7E) {
      final start = i;
      while (i < data.length && data[i] >= 0x20 && data[i] <= 0x7E) {
        i++;
      }
      final text = String.fromCharCodes(data.sublist(start, i));
      final lineHeight = 12 * heightScale;
      elements.add(
        TextElement(
          content: text,
          options: TextOptions(
            x: 0,
            y: receiptY,
            align: currentAlign,
            maxWidth: currentAlign == 'center' || currentAlign == 'right'
                ? receiptWidthDots
                : null,
            bold: boldOn ? true : null,
            xScale: widthScale,
            yScale: heightScale,
          ),
        ),
      );
      receiptY += lineHeight;
      continue;
    }

    if (data[i] == 0x0A || data[i] == 0x0D || data[i] == 0x09) {
      i++;
      continue;
    }
    warnings.add(
      'Non-ASCII byte 0x${data[i].toRadixString(16).padLeft(2, '0')} not decoded as text.',
    );
    i++;
  }

  return ESCPOSParseResult(
    commands: commands,
    elements: unrecoverable ? const [] : elements,
    warnings: warnings,
    unrecoverableFramingError: unrecoverable,
  );
}

String? _escposBarcodeSymbology(int typeByte) {
  switch (typeByte) {
    case 73:
      return '128';
    case 69:
      return '39';
    case 72:
      return 'EAN13';
    case 67:
      return 'EAN8';
    case 65:
      return 'UPCA';
    default:
      return null;
  }
}
