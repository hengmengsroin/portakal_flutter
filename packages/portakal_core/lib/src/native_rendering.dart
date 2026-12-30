import 'dart:typed_data';

import 'encoding.dart';
import 'native/cpcl.dart';
import 'native/escpos.dart';
import 'native/tsc.dart';
import 'native/zpl.dart';
import 'preview_from_bytes.dart';
import 'profiles.dart';

/// Reason for retaining the original raster print job.
enum NativeRenderingDecision {
  native,
  notVerified,
  unsupportedContent,
  invalidGeometry,
  unsupportedProtocol,
  notSmaller,
}

/// A simple explicitly designed native field. Positions are in physical dots
/// for page languages. ESC/POS fields are emitted sequentially on their own
/// lines; use x and y of zero for that protocol.
class NativePrintField {
  final String content;
  final int x;
  final int y;
  final bool isBarcode;

  const NativePrintField.text(this.content, {this.x = 0, this.y = 0})
      : isBarcode = false;

  /// A native Code 128 barcode restricted to unambiguous ASCII identifiers.
  const NativePrintField.code128(this.content, {this.x = 0, this.y = 0})
      : isBarcode = true;
}

/// Selected bytes are immutable. No job is sent, and switching after a
/// transport error is not supported: it could duplicate a physical print.
class NativeRenderingPlan {
  final NativeRenderingDecision decision;
  final Uint8List bytes;
  final int rasterByteCount;
  final int? nativeByteCount;

  /// Optional read-only, software-only comparison candidate. Never selected
  /// automatically. Available only when inspection was explicitly requested.
  final Uint8List? nativeCandidateBytes;

  NativeRenderingPlan._(this.decision, Uint8List bytes, this.rasterByteCount,
      this.nativeByteCount,
      [Uint8List? candidate])
      : bytes = Uint8List.fromList(bytes).asUnmodifiableView(),
        nativeCandidateBytes = candidate == null
            ? null
            : Uint8List.fromList(candidate).asUnmodifiableView();

  bool get usesNative => decision == NativeRenderingDecision.native;
  int get savedBytes => rasterByteCount - bytes.length;
}

/// Choose a smaller native representation only before sending a job.
///
/// The caller supplies the equivalent, previously validated raster job and
/// explicitly authored semantic fields. [nativeLayoutVerified] means the
/// caller has verified native fonts, geometry and barcode readability on
/// this exact printer/media; it defaults to false. Arbitrary widgets must
/// not be converted or guessed from their pixels. Unsupported text (including
/// Khmer), special command characters, complex layout and unverified firmware
/// retain the original raster bytes. Printer-native font dimensions are
/// firmware-dependent; the conservative layout limits are not certification.
/// The byte-stream preview currently approximates ESC/POS and TSPL text;
/// CPCL barcode mapping and native ZPL preview are incomplete. Never treat
/// this plan or a preview as a replacement for physical verification.
///
/// Set [inspectUnverifiedCandidate] only for a software comparison or an
/// explicit physical trial; the selected bytes remain raster until verified.
/// Both representations must encode the same document, including its feed
/// behavior. This function never sends bytes or retries a job.
NativeRenderingPlan planNativeRendering({
  required Uint8List rasterBytes,
  required PrinterProfile profile,
  required PreviewByteProtocol protocol,
  required int heightDots,
  required List<NativePrintField> fields,
  bool nativeLayoutVerified = false,
  bool inspectUnverifiedCandidate = false,
}) {
  if (rasterBytes.isEmpty) {
    throw ArgumentError.value(rasterBytes.length, 'rasterBytes', 'Empty job');
  }
  NativeRenderingPlan fallback(
    NativeRenderingDecision decision, [
    int? nativeSize,
  ]) =>
      NativeRenderingPlan._(
        decision,
        rasterBytes,
        rasterBytes.length,
        nativeSize,
      );

  if (!nativeLayoutVerified && !inspectUnverifiedCandidate) {
    return fallback(NativeRenderingDecision.notVerified);
  }
  final expectedLanguage = protocol.name;
  if (profile.language != expectedLanguage) {
    return fallback(NativeRenderingDecision.unsupportedProtocol);
  }
  final width = profile.dotsPerLine;
  if (width <= 0 ||
      width > 2048 ||
      heightDots <= 0 ||
      heightDots > 8192 ||
      ![203, 300].contains(profile.dpi) ||
      fields.isEmpty ||
      fields.length > 64) {
    return fallback(NativeRenderingDecision.invalidGeometry);
  }
  if (profile.paperHeightMm != null) {
    final pitch = profile.dotsPerMm ?? profile.dpi / 25.4;
    if (!pitch.isFinite ||
        pitch <= 0 ||
        !profile.paperHeightMm!.isFinite ||
        heightDots > profile.paperHeightMm! * pitch + 0.5) {
      return fallback(NativeRenderingDecision.invalidGeometry);
    }
  }

  // Restrict this convenience path to a deliberately small, portable
  // vocabulary; no raw commands, escape characters, bidi, or replacement.
  final asciiText = RegExp(r'^[A-Za-z0-9 .,:;!?()/$%+@#=-]+$');
  final barcode = RegExp(r'^[A-Z0-9-]{1,24}$');
  final bounds = <({int x, int y, int w, int h})>[];
  var cursor = 0;
  for (final field in fields) {
    if (field.content.length > 128 ||
        !(field.isBarcode ? barcode : asciiText).hasMatch(field.content) ||
        field.content.codeUnits.any((c) => c < 32 || c > 126)) {
      return fallback(NativeRenderingDecision.unsupportedContent);
    }
    // Width estimates deliberately over-budget resident glyphs and include
    // quiet zones for Code 128. Calibrated firmware is still required.
    final w = field.isBarcode
        ? 2 * (11 * (field.content.length + 2) + 13 + 20)
        : field.content.length * 24;
    final h = field.isBarcode ? 96 : 40;
    final stream = protocol == PreviewByteProtocol.escpos;
    final x = stream ? 0 : field.x;
    final y = stream ? cursor : field.y;
    if ((stream && (field.x != 0 || field.y != 0)) ||
        x < 0 ||
        y < 0 ||
        x + w > width ||
        y + h > heightDots ||
        bounds.any(
          (b) => x < b.x + b.w && x + w > b.x && y < b.y + b.h && y + h > b.y,
        )) {
      return fallback(NativeRenderingDecision.invalidGeometry);
    }
    bounds.add((x: x, y: y, w: w, h: h));
    cursor += h;
  }

  final Uint8List nativeBytes;
  switch (protocol) {
    case PreviewByteProtocol.escpos:
      final p = EscPosPrinter(
        encoding: const EscPosEncoding.cp437(sendTableSelect: false),
      )..initialize();
      for (final f in fields) {
        if (f.isBarcode) {
          p.align(EscPosAlignment.center);
          p.barcode(
            content: '{B${f.content}',
            type: EscPosBarcodeType.code128,
            height: 64,
            width: 2,
          );
          p.lineFeed();
          p.align(EscPosAlignment.left);
        } else {
          p.textLine(f.content);
        }
      }
      nativeBytes = p.toBytes();
    case PreviewByteProtocol.tsc:
      final p = TscPrinter()
        ..sizeDots(width, heightDots)
        ..clear();
      for (final f in fields) {
        if (f.isBarcode) {
          p.barcode(
            x: f.x + 20,
            y: f.y,
            content: f.content,
            type: TscBarcodeType.code128,
            height: 64,
          );
        } else {
          p.text(x: f.x, y: f.y, text: f.content);
        }
      }
      nativeBytes = (p..print()).toBytes();
    case PreviewByteProtocol.cpcl:
      final p = CpclPrinter()
        ..startPage(
          hDpi: profile.dpi,
          vDpi: profile.dpi,
          heightDots: heightDots,
        )
        ..pageWidth(width);
      for (final f in fields) {
        if (f.isBarcode) {
          p.barcode(
            x: f.x + 20,
            y: f.y,
            content: f.content,
            height: 64,
            narrowBarWidth: 2,
          );
        } else {
          // Zebra CPCL TEXT requires inline data on the same command line.
          // The legacy builder preserves its historical two-line syntax.
          p.rawAscii('TEXT 2 0 ${f.x} ${f.y} ${f.content}',
              appendNewline: true);
        }
      }
      nativeBytes = (p
            ..form()
            ..print())
          .toBytes();
    case PreviewByteProtocol.zpl:
      final p = ZplPrinter(encoding: const ZplEncoding.legacy())
        ..startFormat()
        ..printWidth(width)
        ..labelLength(heightDots)
        ..rawAscii('^LH0,0', appendNewline: true)
        ..rawAscii('^BY2', appendNewline: true);
      for (final f in fields) {
        if (f.isBarcode) {
          p.barcode(x: f.x + 20, y: f.y, content: f.content, height: 64);
        } else {
          p.text(x: f.x, y: f.y, text: f.content, height: 30, width: 20);
        }
      }
      nativeBytes = (p
            ..printQuantity()
            ..endFormat())
          .toBytes();
  }
  // An inspected but unverified candidate may be reviewed or trialed
  // separately. The selected job remains exactly the raster.
  if (!nativeLayoutVerified) {
    return NativeRenderingPlan._(
      NativeRenderingDecision.notVerified,
      rasterBytes,
      rasterBytes.length,
      nativeBytes.length,
      nativeBytes,
    );
  }
  if (nativeBytes.length >= rasterBytes.length) {
    return NativeRenderingPlan._(
        NativeRenderingDecision.notSmaller,
        rasterBytes,
        rasterBytes.length,
        nativeBytes.length,
        inspectUnverifiedCandidate ? nativeBytes : null);
  }
  return NativeRenderingPlan._(
    NativeRenderingDecision.native,
    nativeBytes,
    rasterBytes.length,
    nativeBytes.length,
    inspectUnverifiedCandidate ? nativeBytes : null,
  );
}
