import 'dart:convert';
import 'dart:typed_data';

import '../types.dart';

/// Result of parsing CPCL code.
class CPCLParseResult {
  final List<LabelElement> elements;
  int widthDots;
  int heightDots;
  int dpi;
  final List<String> warnings;

  /// Text lines collected during byte scan (excludes binary graphic payloads).
  final String scannedText;

  final bool unrecoverableFramingError;

  CPCLParseResult({
    required this.elements,
    this.widthDots = 0,
    this.heightDots = 0,
    this.dpi = 200,
    this.warnings = const [],
    this.scannedText = '',
    this.unrecoverableFramingError = false,
  });
}

/// Parse CPCL code.
CPCLParseResult parseCPCL(String code) => _parseCPCL(code);

CPCLParseResult _parseCPCL(
  String code, {
  Map<int, ImageElement> graphics = const {},
}) {
  final lines = code.split(RegExp(r'\r?\n'));
  final elements = <LabelElement>[];
  int widthDots = 0;
  int heightDots = 0;
  int dpi = 200;

  for (int i = 0; i < lines.length; i++) {
    final graphic = graphics[i];
    if (graphic != null) {
      elements.add(graphic);
      continue;
    }
    final line = lines[i].trim();
    if (line.isEmpty) continue;

    // Session header: ! offset hDPI vDPI height qty
    if (line.startsWith('! ')) {
      final p = line.substring(2).split(RegExp(r'\s+'));
      if (p.length >= 4) {
        dpi = int.tryParse(p[1]) ?? 200;
        heightDots = int.tryParse(p[3]) ?? 0;
      }
      continue;
    }

    if (line.startsWith('PAGE-WIDTH')) {
      final parts = line.split(RegExp(r'\s+'));
      widthDots = parts.length > 1 ? int.tryParse(parts[1]) ?? 0 : 0;
      continue;
    }

    // Standard CPCL TEXT carries inline data on the same line.
    final inline =
        RegExp(r'^TEXT\s+(\d{1,4})\s+(\d{1,4})\s+(\d{1,5})\s+(\d{1,5}) (.+)$')
            .firstMatch(line);
    if (inline != null) {
      elements.add(TextElement(
          content: inline.group(5)!,
          options: TextOptions(
            x: int.parse(inline.group(3)!),
            y: int.parse(inline.group(4)!),
            font: inline.group(1),
            size: int.parse(inline.group(2)!),
          )));
      continue;
    }

    // Map only the known horizontal, numeric-ratio Code 128 subset.
    // The command's x is the start of ink, so include its quiet zone to
    // the left in the preview footprint (negative extent flags clipping).
    final barcode = RegExp(
      r'^BARCODE 128 ([1-6]) 2 (\d{1,4}) (\d{1,5}) (\d{1,5}) ([A-Z0-9-]{1,24})$',
    ).firstMatch(line);
    if (barcode != null && int.parse(barcode.group(2)!) > 0) {
      final module = int.parse(barcode.group(1)!);
      elements.add(BarcodeElement(
          content: barcode.group(5)!,
          options: BarcodeOptions(
            x: int.parse(barcode.group(3)!) - 10 * module,
            y: int.parse(barcode.group(4)!),
            height: int.parse(barcode.group(2)!),
            type: '128',
            narrow: module,
          )));
      continue;
    }

    // TEXT font size x y  (content on next line)
    final textMatch = RegExp(
      r'^(TEXT(?:90|180|270)?)\s+(\d+)\s+(\d+)\s+(\d+)\s+(\d+)$',
    ).firstMatch(line);
    if (textMatch != null) {
      final hasNextText = i + 1 < lines.length && !graphics.containsKey(i + 1);
      final nextLine = hasNextText ? lines[i + 1].trim() : '';
      if (hasNextText) i++; // consume next line
      elements.add(
        TextElement(
          content: nextLine,
          options: TextOptions(
            x: int.parse(textMatch.group(4)!),
            y: int.parse(textMatch.group(5)!),
            font: textMatch.group(2),
          ),
        ),
      );
      continue;
    }

    // BOX x1 y1 x2 y2 thickness
    if (line.startsWith('BOX ')) {
      final p = line.substring(4).split(RegExp(r'\s+'));
      if (p.length >= 5) {
        final x1 = int.tryParse(p[0]) ?? 0;
        final y1 = int.tryParse(p[1]) ?? 0;
        final x2 = int.tryParse(p[2]) ?? 0;
        final y2 = int.tryParse(p[3]) ?? 0;
        elements.add(
          BoxElement(
            options: BoxOptions(
              x: x1,
              y: y1,
              width: x2 - x1,
              height: y2 - y1,
              thickness: int.tryParse(p[4]),
            ),
          ),
        );
      }
      continue;
    }

    // LINE x1 y1 x2 y2 thickness
    if (line.startsWith('LINE ')) {
      final p = line.substring(5).split(RegExp(r'\s+'));
      if (p.length >= 5) {
        elements.add(
          LineElement(
            options: LineOptions(
              x1: int.tryParse(p[0]) ?? 0,
              y1: int.tryParse(p[1]) ?? 0,
              x2: int.tryParse(p[2]) ?? 0,
              y2: int.tryParse(p[3]) ?? 0,
              thickness: int.tryParse(p[4]),
            ),
          ),
        );
      }
    }
  }

  return CPCLParseResult(
    elements: elements,
    widthDots: widthDots,
    heightDots: heightDots,
    dpi: dpi,
  );
}

/// Parse CPCL from a canonical [Uint8List] using Latin-1 line decoding.
///
/// Horizontal EG and CG use identical MSB-first image data. CG consumes
/// exactly the declared byte count, including any embedded CR/LF or spaces.
/// EG is supported in the single-line form emitted by our label compiler.
/// Other binary graphic commands fail closed.
CPCLParseResult parseCPCLFromBytes(Uint8List data) {
  if (data.isEmpty) {
    return CPCLParseResult(elements: []);
  }

  final warnings = <String>[];
  final textBuffer = StringBuffer();
  final graphics = <int, ImageElement>{};
  var lineIndex = 0;
  var graphicBytes = 0;
  var offset = 0;

  while (offset < data.length) {
    while (offset < data.length &&
        (data[offset] == 0x0A || data[offset] == 0x0D)) {
      offset++;
    }
    if (offset >= data.length) break;

    final lineStart = offset;
    // Only inspect a bounded command prefix. Never decode/trim binary data
    // as a line, or skip spaces that could be the first graphic byte.
    var prefixEnd = offset;
    while (prefixEnd < data.length &&
        prefixEnd - lineStart < 128 &&
        data[prefixEnd] != 0x0A &&
        data[prefixEnd] != 0x0D) {
      prefixEnd++;
    }
    final prefix = latin1.decode(data.sublist(lineStart, prefixEnd));
    if (prefixEnd - lineStart == 128 && prefix.trim().isEmpty) {
      warnings.add('unrecoverable: CPCL command prefix exceeds preview limit.');
      return _cpclFatal(textBuffer, warnings);
    }
    final graphicCommand = _cpclGraphicCommand.firstMatch(prefix);
    if (graphicCommand != null) {
      final cmd = graphicCommand.group(1)!.toUpperCase();
      final header = _cpclGraphicHeader.firstMatch(prefix);
      final binary = cmd == 'CG' || cmd == 'COMPRESSED-GRAPHICS';
      final expanded = cmd == 'EG' || cmd == 'EXPANDED-GRAPHICS';

      if ((!binary && !expanded) || header == null) {
        warnings.add(
            'unrecoverable: $cmd unsupported or malformed graphic header.');
        return _cpclFatal(textBuffer, warnings);
      }
      final rowBytes = int.tryParse(header.group(2)!);
      final rows = int.tryParse(header.group(3)!);
      final x = int.tryParse(header.group(4)!);
      final y = int.tryParse(header.group(5)!);
      // Bound raster allocation and integer multiplication before reading
      // the payload. This is a software preview limit, not a device claim.
      if (rowBytes == null ||
          rows == null ||
          x == null ||
          y == null ||
          rowBytes < 1 ||
          rowBytes > 999 ||
          rows < 1 ||
          rows > 65535 ||
          x > 65535 ||
          y > 65535 ||
          rowBytes * rows > 512 * 1024 - graphicBytes) {
        warnings.add(
            'unrecoverable: $cmd invalid or oversized graphic dimensions.');
        return _cpclFatal(textBuffer, warnings);
      }
      final count = rowBytes * rows;
      graphicBytes += count;
      final payloadStart = lineStart + header.end;
      final payloadEnd = payloadStart + (binary ? count : count * 2);
      // A complete graphic must be followed by a line ending. Otherwise
      // the next command boundary is untrustworthy.
      if (payloadEnd >= data.length ||
          (data[payloadEnd] != 0x0A && data[payloadEnd] != 0x0D)) {
        warnings.add(
            'unrecoverable: $cmd truncated or incorrectly framed graphic.');
        return _cpclFatal(textBuffer, warnings);
      }
      final bytes = Uint8List(count);
      if (binary) {
        bytes.setRange(0, count, data, payloadStart);
      } else {
        for (var i = 0; i < count; i++) {
          final hi = _cpclHexDigit(data[payloadStart + i * 2]);
          final lo = _cpclHexDigit(data[payloadStart + i * 2 + 1]);
          if (hi < 0 || lo < 0) {
            warnings.add('unrecoverable: $cmd invalid ASCII hex graphic.');
            return _cpclFatal(textBuffer, warnings);
          }
          bytes[i] = (hi << 4) | lo;
        }
      }
      graphics[lineIndex] = ImageElement(
        bitmap: MonochromeBitmap(
          data: bytes,
          width: rowBytes * 8,
          height: rows,
          bytesPerRow: rowBytes,
        ),
        options: ImageOptions(
          x: x,
          y: y,
          width: rowBytes * 8,
          height: rows,
        ),
      );
      // Preserve command order in the text parser without ever including
      // graphic bytes in scannedText.
      textBuffer.writeln(prefix.substring(0, header.end).trimRight());
      lineIndex++;
      offset = payloadEnd;
      continue;
    }

    while (
        offset < data.length && data[offset] != 0x0A && data[offset] != 0x0D) {
      offset++;
    }
    textBuffer.writeln(latin1.decode(data.sublist(lineStart, offset)));
    lineIndex++;
  }

  final scanned = textBuffer.toString();
  final parsed = _parseCPCL(scanned, graphics: graphics);
  return CPCLParseResult(
    elements: parsed.elements,
    widthDots: parsed.widthDots,
    heightDots: parsed.heightDots,
    dpi: parsed.dpi,
    warnings: warnings,
    scannedText: scanned,
  );
}

final _cpclGraphicCommand = RegExp(
  r'^[ \t]*(CG|EG|COMPRESSED-GRAPHICS|EXPANDED-GRAPHICS|VCG|VEG|VGRAPHIC|VCOMPRESSED-GRAPHICS|VEXPANDED-GRAPHICS)(?=[ \t]|$)',
  caseSensitive: false,
);
final _cpclGraphicHeader = RegExp(
  r'^[ \t]*(CG|EG|COMPRESSED-GRAPHICS|EXPANDED-GRAPHICS)[ \t]+(\d+)[ \t]+(\d+)[ \t]+(\d+)[ \t]+(\d+)[ \t]',
  caseSensitive: false,
);

int _cpclHexDigit(int byte) {
  if (byte >= 0x30 && byte <= 0x39) return byte - 0x30;
  if (byte >= 0x41 && byte <= 0x46) return byte - 0x41 + 10;
  if (byte >= 0x61 && byte <= 0x66) return byte - 0x61 + 10;
  return -1;
}

CPCLParseResult _cpclFatal(StringBuffer textBuffer, List<String> warnings) {
  final scanned = textBuffer.toString();
  return CPCLParseResult(
    elements: const [],
    warnings: warnings,
    scannedText: scanned,
    unrecoverableFramingError: true,
  );
}
