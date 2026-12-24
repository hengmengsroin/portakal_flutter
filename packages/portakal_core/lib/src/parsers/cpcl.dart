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
CPCLParseResult parseCPCL(String code) {
  final lines = code.split(RegExp(r'\r?\n'));
  final elements = <LabelElement>[];
  int widthDots = 0;
  int heightDots = 0;
  int dpi = 200;

  for (int i = 0; i < lines.length; i++) {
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
      widthDots = int.tryParse(line.split(RegExp(r'\s+'))[1]) ?? 0;
      continue;
    }

    // TEXT font size x y  (content on next line)
    final textMatch = RegExp(
      r'^(TEXT(?:90|180|270)?)\s+(\d+)\s+(\d+)\s+(\d+)\s+(\d+)$',
    ).firstMatch(line);
    if (textMatch != null) {
      final nextLine = (i + 1 < lines.length) ? lines[i + 1].trim() : '';
      i++; // consume next line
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

const int kCpclMaxGraphicPayloadBytes = 16 * 1024 * 1024;

/// Parse CPCL from a canonical [Uint8List] using Latin-1 line decoding.
///
/// `CG` / `VGRAPHIC` headers are a full text line; raw bytes follow immediately
/// after the header line terminator (payload may begin with `0x0D`/`0x0A`).
/// `EG` expanded graphics remain ASCII hex on one line.
CPCLParseResult parseCPCLFromBytes(Uint8List data) {
  if (data.isEmpty) {
    return CPCLParseResult(elements: []);
  }

  final warnings = <String>[];
  final textBuffer = StringBuffer();
  var offset = 0;

  while (offset < data.length) {
    while (offset < data.length &&
        (data[offset] == 0x0A || data[offset] == 0x0D)) {
      offset++;
    }
    if (offset >= data.length) break;

    final lineStart = offset;
    while (offset < data.length &&
        data[offset] != 0x0A &&
        data[offset] != 0x0D) {
      offset++;
    }
    final line = latin1.decode(data.sublist(lineStart, offset));
    final headerEnd = offset;

    textBuffer.writeln(line);
    final trimmed = line.trim();

    final binarySpec = _cpclBinaryGraphicSpec(trimmed);
    if (binarySpec != null) {
      final bytesPerRow = binarySpec.bytesPerRow;
      final height = binarySpec.height;
      if (bytesPerRow <= 0 || height <= 0) {
        warnings.add(
          'unrecoverable: ${binarySpec.command} dimensions must be positive.',
        );
        return _cpclFatal(textBuffer, warnings);
      }
      final payload = bytesPerRow * height;
      if (payload ~/ height != bytesPerRow || payload > kCpclMaxGraphicPayloadBytes) {
        warnings.add('unrecoverable: ${binarySpec.command} payload length invalid.');
        return _cpclFatal(textBuffer, warnings);
      }
      var payloadStart = headerEnd;
      while (payloadStart < data.length &&
          (data[payloadStart] == 0x0A || data[payloadStart] == 0x0D)) {
        payloadStart++;
      }
      final remaining = data.length - payloadStart;
      if (remaining < payload) {
        warnings.add(
          'unrecoverable: ${binarySpec.command} payload truncated '
          '(need $payload bytes, $remaining after header line).',
        );
        return _cpclFatal(textBuffer, warnings);
      }
      warnings.add(
        '${binarySpec.command} compressed payload consumed ($payload bytes) '
        'but not shown in preview.',
      );
      offset = payloadStart + payload;
      continue;
    }

    if (trimmed.startsWith('CG ') || trimmed.startsWith('VGRAPHIC ')) {
      warnings.add('unrecoverable: compressed graphic header malformed.');
      return _cpclFatal(textBuffer, warnings);
    }
  }

  final scanned = textBuffer.toString();
  final parsed = parseCPCL(scanned);
  return CPCLParseResult(
    elements: parsed.elements,
    widthDots: parsed.widthDots,
    heightDots: parsed.heightDots,
    dpi: parsed.dpi,
    warnings: warnings,
    scannedText: scanned,
  );
}

class _CpclBinaryGraphicSpec {
  final String command;
  final int bytesPerRow;
  final int height;
  const _CpclBinaryGraphicSpec({
    required this.command,
    required this.bytesPerRow,
    required this.height,
  });
}

_CpclBinaryGraphicSpec? _cpclBinaryGraphicSpec(String trimmed) {
  final cg = RegExp(r'^CG\s+(\d+)\s+(\d+)\s+(\d+)\s+(\d+)\s*$').firstMatch(trimmed);
  if (cg != null) {
    return _CpclBinaryGraphicSpec(
      command: 'CG',
      bytesPerRow: int.parse(cg.group(1)!),
      height: int.parse(cg.group(2)!),
    );
  }
  final vg = RegExp(r'^VGRAPHIC\s+(\d+)\s+(\d+)\s+(\d+)\s+(\d+)\s*$')
      .firstMatch(trimmed);
  if (vg != null) {
    return _CpclBinaryGraphicSpec(
      command: 'VGRAPHIC',
      bytesPerRow: int.parse(vg.group(1)!),
      height: int.parse(vg.group(2)!),
    );
  }
  return null;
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
