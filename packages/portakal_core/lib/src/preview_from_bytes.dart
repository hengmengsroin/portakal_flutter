import 'dart:convert';
import 'dart:typed_data';

import 'parsers/cpcl.dart';
import 'parsers/escpos.dart';
import 'parsers/tsc.dart';
import 'preview_scene.dart';
import 'types.dart';
import 'utils.dart';

/// Printer language for [previewFromBytes] (PREVIEW-02 scope).
enum PreviewByteProtocol {
  /// TSC / TSPL2 label commands (Latin-1 text lines + optional BITMAP payloads).
  tsc,

  /// Comtec / Zebra CPCL (Latin-1 text).
  cpcl,

  /// ESC/POS binary receipt stream.
  escpos,
}

/// Preview reconstruction fidelity for a byte stream.
enum PreviewFidelity {
  /// All visually relevant commands in scope were mapped to preview items.
  complete,

  /// Some content rendered; visually relevant gaps were reported in [PreviewFromBytesResult.diagnostics].
  partial,

  /// No usable preview (empty input, unknown protocol, or unrecoverable parse).
  failed,
}

/// Structured diagnostic for preview-from-bytes (simulated unless noted otherwise).
class PreviewDiagnostic {
  /// Machine-readable category, e.g. `unknown_command`, `unsupported_visual`.
  final String code;

  final String message;

  /// Command or opcode label when applicable (TSPL command name, ESC/POS name).
  final String? command;

  /// Byte offset in the source [Uint8List] when known.
  final int? offset;

  const PreviewDiagnostic({
    required this.code,
    required this.message,
    this.command,
    this.offset,
  });

  @override
  String toString() =>
      command != null ? '[$code] $command: $message' : '[$code] $message';
}

/// Result of [previewFromBytes].
class PreviewFromBytesResult {
  final PreviewByteProtocol? protocol;

  /// Scene when fidelity is not [PreviewFidelity.failed]; otherwise `null`.
  final PreviewScene? scene;

  final List<PreviewDiagnostic> diagnostics;

  final PreviewFidelity fidelity;

  /// Width in dots from the job or receipt fallback.
  final int widthDots;

  /// Height in dots from SIZE/job header, or `0` for continuous receipts.
  final int heightDots;

  /// DPI used for mm→dot conversion.
  final int dpi;

  /// Width/height actually used by [PreviewScene] (includes continuous-height fallback).
  final int effectiveWidthDots;

  final int effectiveHeightDots;

  const PreviewFromBytesResult({
    required this.protocol,
    required this.scene,
    required this.diagnostics,
    required this.fidelity,
    required this.widthDots,
    required this.heightDots,
    required this.dpi,
    required this.effectiveWidthDots,
    required this.effectiveHeightDots,
  });
}

/// Conservative default receipt width when ESC/POS streams omit explicit width.
const double kPreviewDefaultReceiptWidthMm = 80;

/// Future hook: virtual transports may deliver bounded jobs between PRINT markers.
/// Byte preview treats each buffer as one job slice; multi-job splitting is out of scope for PREVIEW-02.
const String kPreviewPrintBoundaryNote =
    'PRINT-delimited job boundaries are not split automatically; '
    'pass one job per buffer or slice externally.';

/// Build a [PreviewScene] (and diagnostics) from a canonical printer byte stream.
///
/// Preview output is **simulated** (software encoders and heuristics). It is not
/// hardware-verified unless compared against captured device output separately.
///
/// [protocol] overrides auto-detection when set. [receiptWidthMm] applies when
/// ESC/POS (or CPCL without PAGE-WIDTH) does not define width.
PreviewFromBytesResult previewFromBytes(
  Uint8List data, {
  PreviewByteProtocol? protocol,
  double receiptWidthMm = kPreviewDefaultReceiptWidthMm,
}) {
  final diagnostics = <PreviewDiagnostic>[];

  if (data.isEmpty) {
    diagnostics.add(
      const PreviewDiagnostic(
        code: 'empty_input',
        message: 'Byte stream is empty; no preview produced.',
      ),
    );
    return _failedResult(diagnostics);
  }

  final detected = _detectProtocols(data);
  PreviewByteProtocol? resolved = protocol;
  if (resolved == null) {
    if (detected.isEmpty) {
      diagnostics.add(
        const PreviewDiagnostic(
          code: 'unknown_protocol',
          message: 'Could not detect TSC, CPCL, or ESC/POS from stream header.',
        ),
      );
      return _failedResult(diagnostics);
    }
    if (detected.length > 1) {
      diagnostics.add(
        PreviewDiagnostic(
          code: 'ambiguous_protocol',
          message:
              'Multiple protocols matched (${detected.map((p) => p.name).join(', ')}); '
              'pass an explicit `protocol` parameter.',
        ),
      );
      return _failedResult(diagnostics, protocolHint: detected.first);
    }
    resolved = detected.single;
  }

  switch (resolved) {
    case PreviewByteProtocol.tsc:
      return _previewTsc(data, diagnostics, resolved);
    case PreviewByteProtocol.cpcl:
      return _previewCpcl(data, diagnostics, resolved, receiptWidthMm);
    case PreviewByteProtocol.escpos:
      return _previewEscpos(data, diagnostics, resolved, receiptWidthMm);
  }
}

PreviewFromBytesResult _framingFailedResult(
  List<PreviewDiagnostic> diagnostics,
  PreviewByteProtocol protocol,
) {
  return PreviewFromBytesResult(
    protocol: protocol,
    scene: null,
    diagnostics: List.unmodifiable(diagnostics),
    fidelity: PreviewFidelity.failed,
    widthDots: 0,
    heightDots: 0,
    dpi: 203,
    effectiveWidthDots: 0,
    effectiveHeightDots: 0,
  );
}

PreviewFromBytesResult _failedResult(
  List<PreviewDiagnostic> diagnostics, {
  PreviewByteProtocol? protocolHint,
}) {
  return PreviewFromBytesResult(
    protocol: protocolHint,
    scene: null,
    diagnostics: List.unmodifiable(diagnostics),
    fidelity: PreviewFidelity.failed,
    widthDots: 0,
    heightDots: 0,
    dpi: 203,
    effectiveWidthDots: 0,
    effectiveHeightDots: 0,
  );
}

int _skipLeadingLineEndings(Uint8List data, int offset) {
  while (
      offset < data.length && (data[offset] == 0x0A || data[offset] == 0x0D)) {
    offset++;
  }
  return offset;
}

int _firstLineEnd(Uint8List data, int start) {
  var i = start;
  while (i < data.length && data[i] != 0x0A && data[i] != 0x0D) {
    i++;
  }
  return i;
}

/// Conservative header-only detection (ignores bytes inside binary payloads).
Set<PreviewByteProtocol> _detectProtocols(Uint8List data) {
  final found = <PreviewByteProtocol>{};
  if (data.isEmpty) return found;

  var i = _skipLeadingLineEndings(data, 0);
  if (i >= data.length) return found;

  if (i + 1 < data.length && data[i] == 0x1B && data[i + 1] == 0x40) {
    found.add(PreviewByteProtocol.escpos);
    return found;
  }
  if (data[i] == 0x1B) {
    found.add(PreviewByteProtocol.escpos);
    return found;
  }

  final firstLine =
      latin1.decode(data.sublist(i, _firstLineEnd(data, i))).trim();
  if (firstLine.toUpperCase().startsWith('SIZE ')) {
    found.add(PreviewByteProtocol.tsc);
  }
  if (firstLine.startsWith('! ')) {
    found.add(PreviewByteProtocol.cpcl);
  }
  return found;
}

PreviewFromBytesResult _previewTsc(
  Uint8List data,
  List<PreviewDiagnostic> diagnostics,
  PreviewByteProtocol protocol,
) {
  final parsed = parseTSPLFromBytes(data);
  for (final w in parsed.warnings) {
    diagnostics.add(_tsplStreamWarningDiagnostic(w));
  }
  if (parsed.unrecoverableFramingError) {
    return _framingFailedResult(diagnostics, protocol);
  }
  _appendTsplCommandDiagnostics(parsed, diagnostics);
  _appendTsplMappingDiagnostics(parsed, diagnostics);
  _appendTsplStateAndJobDiagnostics(parsed, diagnostics);

  final width = parsed.widthDots;
  final height = parsed.heightDots;
  final dpi = parsed.dpi;
  final job = _resolvedFromParsed(
    elements: parsed.elements,
    widthDots: width,
    heightDots: height,
    dpi: dpi,
  );
  final scene = PreviewScene.fromResolved(job, languageName: 'TSC');
  final fidelity =
      _fidelityFromDiagnostics(diagnostics, parsed.elements.isEmpty);

  return PreviewFromBytesResult(
    protocol: protocol,
    scene: scene,
    diagnostics: List.unmodifiable(diagnostics),
    fidelity: fidelity,
    widthDots: width,
    heightDots: height,
    dpi: dpi,
    effectiveWidthDots: scene.widthDots,
    effectiveHeightDots: scene.heightDots,
  );
}

PreviewFromBytesResult _previewCpcl(
  Uint8List data,
  List<PreviewDiagnostic> diagnostics,
  PreviewByteProtocol protocol,
  double receiptWidthMm,
) {
  final parsed = parseCPCLFromBytes(data);
  for (final w in parsed.warnings) {
    diagnostics.add(_cpclStreamWarningDiagnostic(w));
  }
  if (parsed.unrecoverableFramingError) {
    return _framingFailedResult(diagnostics, protocol);
  }
  _appendCpclLineDiagnostics(parsed.scannedText, diagnostics);

  final dpi = parsed.dpi;
  final width = parsed.widthDots > 0
      ? parsed.widthDots
      : toDots(receiptWidthMm, Unit.mm, dpi);
  if (parsed.widthDots == 0) {
    diagnostics.add(
      PreviewDiagnostic(
        code: 'approximated',
        message:
            'PAGE-WIDTH missing; using ${receiptWidthMm}mm → $width dots at $dpi DPI.',
      ),
    );
  }
  final height = parsed.heightDots;

  final job = _resolvedFromParsed(
    elements: parsed.elements,
    widthDots: width,
    heightDots: height,
    dpi: dpi,
  );
  final scene = PreviewScene.fromResolved(job, languageName: 'CPCL');
  final fidelity =
      _fidelityFromDiagnostics(diagnostics, parsed.elements.isEmpty);

  return PreviewFromBytesResult(
    protocol: protocol,
    scene: scene,
    diagnostics: List.unmodifiable(diagnostics),
    fidelity: fidelity,
    widthDots: width,
    heightDots: height,
    dpi: dpi,
    effectiveWidthDots: scene.widthDots,
    effectiveHeightDots: scene.heightDots,
  );
}

PreviewFromBytesResult _previewEscpos(
  Uint8List data,
  List<PreviewDiagnostic> diagnostics,
  PreviewByteProtocol protocol,
  double receiptWidthMm,
) {
  const dpi = 203;
  final parsed = parseESCPOS(data);
  _mapEscposParserWarnings(parsed, diagnostics);
  if (parsed.unrecoverableFramingError) {
    return _framingFailedResult(diagnostics, protocol);
  }
  _appendEscposCommandDiagnostics(parsed, diagnostics);

  final width = toDots(receiptWidthMm, Unit.mm, dpi);
  diagnostics.add(
    PreviewDiagnostic(
      code: 'approximated',
      message: 'ESC/POS stream has no label SIZE; canvas width uses '
          '${receiptWidthMm}mm → $width dots (simulated preview layout).',
    ),
  );

  // Continuous receipts may be thousands of dots tall. Keep the legacy
  // minimum canvas but never crop recognized raster bands to 400 dots.
  var canvasWidth = width;
  var canvasHeight = 400;
  for (final image in parsed.elements.whereType<ImageElement>()) {
    final right = (image.options.x ?? 0) +
        (image.options.width ?? image.bitmap.width);
    final bottom = (image.options.y ?? 0) +
        (image.options.height ?? image.bitmap.height);
    if (right > canvasWidth) canvasWidth = right;
    if (bottom > canvasHeight) canvasHeight = bottom;
  }
  if (canvasWidth > width) {
    diagnostics.add(PreviewDiagnostic(
      code: 'limitation',
      message: 'Raster is wider than the nominal receipt canvas; all encoded '
          'dots are visible in this simulation, but hardware may clip.',
    ));
  }

  final job = _resolvedFromParsed(
    elements: parsed.elements,
    widthDots: canvasWidth,
    heightDots: canvasHeight,
    dpi: dpi,
  );
  final scene = PreviewScene.fromResolved(job, languageName: 'ESC/POS');
  final fidelity =
      _fidelityFromDiagnostics(diagnostics, parsed.elements.isEmpty);

  return PreviewFromBytesResult(
    protocol: protocol,
    scene: scene,
    diagnostics: List.unmodifiable(diagnostics),
    fidelity: fidelity,
    widthDots: width,
    heightDots: 0,
    dpi: dpi,
    effectiveWidthDots: scene.widthDots,
    effectiveHeightDots: scene.heightDots,
  );
}

ResolvedLabel _resolvedFromParsed({
  required List<LabelElement> elements,
  required int widthDots,
  required int heightDots,
  required int dpi,
}) {
  return ResolvedLabel(
    widthDots: widthDots,
    heightDots: heightDots,
    dpi: dpi,
    speed: 4,
    density: 8,
    direction: 0,
    copies: 1,
    gap: 3,
    gapOffset: 0,
    unit: Unit.mm,
    elements: List.unmodifiable(elements),
  );
}

PreviewFidelity _fidelityFromDiagnostics(
  List<PreviewDiagnostic> diagnostics,
  bool noVisualElements,
) {
  final hasBlocking = diagnostics.any(
    (d) =>
        d.code == 'unknown_protocol' ||
        d.code == 'ambiguous_protocol' ||
        d.code == 'empty_input' ||
        d.code == 'framing_error',
  );
  if (hasBlocking) return PreviewFidelity.failed;
  // Valid empty label (e.g. SIZE/PRINT only): Partial with an empty scene, not Failed.
  final degradesFidelity = diagnostics.any(
    (d) =>
        d.code == 'unsupported_visual' ||
        d.code == 'unknown_command' ||
        d.code == 'truncated' ||
        d.code == 'malformed' ||
        d.code == 'approximated' ||
        d.code == 'unapplied_state' ||
        d.code == 'limitation' ||
        d.code == 'unsupported_encoding' ||
        d.code == 'protocol_override' ||
        d.code == 'unsupported_symbology' ||
        d.code == 'unsupported_compositing',
  );
  if (noVisualElements || degradesFidelity) return PreviewFidelity.partial;
  return PreviewFidelity.complete;
}

PreviewDiagnostic _tsplStreamWarningDiagnostic(String message) {
  if (message.startsWith('unrecoverable:')) {
    return PreviewDiagnostic(
      code: 'framing_error',
      message: message.substring('unrecoverable:'.length).trim(),
      command: 'BITMAP',
    );
  }
  var code = 'unsupported_visual';
  if (message.contains('truncated')) {
    code = 'truncated';
  } else if (message.contains('malformed')) {
    code = 'malformed';
  }
  return PreviewDiagnostic(
    code: code,
    message: message,
    command: message.contains('BITMAP') ? 'BITMAP' : null,
  );
}

PreviewDiagnostic _cpclStreamWarningDiagnostic(String message) {
  if (message.startsWith('unrecoverable:')) {
    final body = message.substring('unrecoverable:'.length).trim();
    final command =
        body.toUpperCase().startsWith('VGRAPHIC') ? 'VGRAPHIC' : 'CG';
    return PreviewDiagnostic(
      code: 'framing_error',
      message: body,
      command: command,
    );
  }
  var code = 'unsupported_visual';
  if (message.contains('truncated')) code = 'truncated';
  final command = message.startsWith('VGRAPHIC')
      ? 'VGRAPHIC'
      : message.startsWith('CG')
          ? 'CG'
          : null;
  return PreviewDiagnostic(
    code: code,
    message: message,
    command: command,
  );
}

void _appendTsplStateAndJobDiagnostics(
  TSPLParseResult parsed,
  List<PreviewDiagnostic> diagnostics,
) {
  const unapplied = {
    'DIRECTION': 'Label rotation/mirror not applied in byte-stream preview.',
    'REFERENCE': 'REFERENCE offset not applied in byte-stream preview.',
    'SHIFT': 'SHIFT offset not applied in byte-stream preview.',
    'CODEPAGE': 'CODEPAGE selection not applied to text metrics.',
    'CLS': 'CLS canvas reset not simulated; elements accumulate in preview.',
  };
  for (final cmd in parsed.commands) {
    final msg = unapplied[cmd.cmd];
    if (msg != null) {
      diagnostics.add(
        PreviewDiagnostic(
          code: 'unapplied_state',
          message: msg,
          command: cmd.cmd,
        ),
      );
    }
  }
  final printJobs = parsed.commands.where((c) => c.cmd == 'PRINT').length;
  if (printJobs > 1) {
    diagnostics.add(
      PreviewDiagnostic(
        code: 'limitation',
        message:
            '$printJobs PRINT commands in one buffer; preview treats them as a '
            'single merged scene. $kPreviewPrintBoundaryNote',
        command: 'PRINT',
      ),
    );
  }
}

const _tsplNonVisual = {
  'SIZE',
  'GAP',
  'GAPDETECT',
  'BLINEDETECT',
  'AUTODETECT',
  'BLINE',
  'OFFSET',
  'SPEED',
  'DENSITY',
  'COUNTRY',
  'FEED',
  'BACKFEED',
  'BACKUP',
  'FORMFEED',
  'HOME',
  'PRINT',
  'SOUND',
  'SET',
  'SET COUNTER',
  'DOWNLOAD',
  'OPEN',
  'CLOSE',
  'KILL',
  'REM',
  'LABEL',
  'ASSIGNMENT',
  'FOR',
  'NEXT',
  'IF',
  'ELSE',
  'ENDIF',
  'END',
  'DELAY',
  'SELFTEST',
  'INITIALPRINTER',
  'WAIT',
  'PEEL',
  'TEAR',
  'CUT',
  'LIMITFEED',
  'RESTART',
};

const _tsplUnsupportedVisual = {
  'DMATRIX',
  'PDF417',
  'AZTEC',
  'MAXICODE',
  'RSS',
  'MPDF417',
  'CODABLOCK',
  'TLC39',
  'PUTBMP',
  'PUTPCX',
  'BLOCK',
};

const _tsplVisualMapped = {
  'TEXT',
  'BOX',
  'BAR',
  'CIRCLE',
  'ELLIPSE',
  'DIAGONAL',
  'REVERSE',
  'ERASE',
  'BARCODE',
  'QRCODE',
  'BITMAP',
};

/// Commands handled via [unapplied_state] / job diagnostics only.
const _tsplStateHandled = {
  'CLS',
  'DIRECTION',
  'REFERENCE',
  'SHIFT',
  'CODEPAGE',
  'PRINT',
};

void _appendTsplMappingDiagnostics(
  TSPLParseResult parsed,
  List<PreviewDiagnostic> diagnostics,
) {
  for (final note in tsplPreviewMappingNotes(parsed.commands)) {
    diagnostics.add(
      PreviewDiagnostic(
        code: note.code,
        message: note.message,
        command: note.command,
      ),
    );
  }
}

void _appendTsplCommandDiagnostics(
  TSPLParseResult parsed,
  List<PreviewDiagnostic> diagnostics,
) {
  for (final cmd in parsed.commands) {
    if (cmd.cmd == 'UNKNOWN') {
      diagnostics.add(
        PreviewDiagnostic(
          code: 'unknown_command',
          message:
              'Unrecognized TSPL command line${cmd.raw != null ? ': ${cmd.raw}' : ''}.',
          command: 'UNKNOWN',
        ),
      );
      continue;
    }
    if (_tsplStateHandled.contains(cmd.cmd)) continue;

    if (_tsplUnsupportedVisual.contains(cmd.cmd)) {
      diagnostics.add(
        PreviewDiagnostic(
          code: 'unsupported_visual',
          message:
              'Command is parsed but not mapped to preview geometry yet (simulated preview).',
          command: cmd.cmd,
        ),
      );
      continue;
    }
    if (!_tsplNonVisual.contains(cmd.cmd) &&
        !_tsplUnsupportedVisual.contains(cmd.cmd) &&
        !_tsplVisualMapped.contains(cmd.cmd)) {
      diagnostics.add(
        PreviewDiagnostic(
          code: 'unsupported_visual',
          message:
              'No preview mapping for TSPL command (parser recognized command).',
          command: cmd.cmd,
        ),
      );
    }
  }
}

void _appendCpclLineDiagnostics(
    String code, List<PreviewDiagnostic> diagnostics) {
  final lines = code.split(RegExp(r'\r?\n'));
  for (var i = 0; i < lines.length; i++) {
    final line = lines[i].trim();
    if (line.isEmpty) continue;
    if (line.startsWith('! ') || line.startsWith('PAGE-WIDTH')) continue;
    if (RegExp(r'^TEXT(?:90|180|270)?\s').hasMatch(line)) continue;
    if (line.startsWith('BOX ') || line.startsWith('LINE ')) continue;
    if (!RegExp(r'^[A-Za-z]').hasMatch(line)) continue;

    final cmd = line.split(RegExp(r'\s+')).first.toUpperCase();
    const nonVisual = {'FORM', 'PRINT', 'LABEL', 'CONTRAST', 'SPEED', 'BEEP'};
    if (nonVisual.contains(cmd)) continue;

    const unsupportedVisual = {'BARCODE', 'BARCODER', 'VGRAPHIC', 'EG', 'CG'};
    diagnostics.add(
      PreviewDiagnostic(
        code: unsupportedVisual.contains(cmd)
            ? 'unsupported_visual'
            : 'unknown_command',
        message: unsupportedVisual.contains(cmd)
            ? 'CPCL graphics/barcode command not mapped to preview in PREVIEW-02.'
            : 'CPCL line not recognized by diagnostic parser.',
        command: cmd,
      ),
    );
  }
}

const _escposNonVisual = {
  'ESC @',
  'ESC a',
  'ESC E',
  'ESC t',
  'ESC p',
  'GS !',
  'GS V',
  'DLE EOT',
};

void _mapEscposParserWarnings(
  ESCPOSParseResult parsed,
  List<PreviewDiagnostic> diagnostics,
) {
  for (final w in parsed.warnings) {
    if (w.startsWith('unrecoverable:')) {
      final body = w.substring('unrecoverable:'.length).trim();
      String? command;
      if (body.startsWith('GS k')) {
        command = 'GS k';
      } else if (body.startsWith('GS v')) {
        command = 'GS v 0';
      }
      diagnostics.add(
        PreviewDiagnostic(
            code: 'framing_error', message: body, command: command),
      );
      continue;
    }
    var code = 'malformed';
    if (w.contains('truncated')) {
      code = 'truncated';
    } else if (w.contains('Non-ASCII')) {
      code = 'unsupported_encoding';
    } else if (w.contains('not encoded for preview')) {
      code = 'unsupported_symbology';
    } else if (w.contains('compositing approximated')) {
      code = 'unsupported_compositing';
    } else if (w.contains('not supported')) {
      code = 'unsupported_visual';
    }
    String? command;
    if (w.startsWith('GS k')) {
      command = 'GS k';
    } else if (w.startsWith('GS v')) {
      command = 'GS v 0';
    }
    diagnostics.add(
      PreviewDiagnostic(code: code, message: w, command: command),
    );
  }
}

void _appendEscposCommandDiagnostics(
  ESCPOSParseResult parsed,
  List<PreviewDiagnostic> diagnostics,
) {
  for (final cmd in parsed.commands) {
    if (_escposNonVisual.contains(cmd.name)) continue;
  }
}
