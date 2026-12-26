import 'dart:convert';
import 'dart:typed_data';

import 'package:portakal_core/portakal_core.dart';
import 'package:test/test.dart';

const _productId = 'BN000000005360600101P1AL040000000002';

PreviewFromBytesResult _preview(String command) => previewFromBytes(
      Uint8List.fromList(ascii.encode('SIZE 40 mm,30 mm\n$command\nPRINT 1\n')),
    );

void main() {
  test('issue #1: canonical quoted and official unquoted TSPL match', () {
    final quoted = _preview('QRCODE 15,15,"L",5,"A",0,"$_productId"');
    final unquoted = _preview('QRCODE 15,15,L,5,A,0,"$_productId"');
    final item = quoted.scene!.items.whereType<PreviewQrItem>().single;
    expect(quoted.fidelity, PreviewFidelity.complete);
    expect(unquoted.fidelity, PreviewFidelity.complete);
    expect(item, unquoted.scene!.items.whereType<PreviewQrItem>().single);
    expect(item.payload, _productId);
    expect(item.matrixSize, 25);
    expect(item.moduleSize, 5);
    expect(item.quietZone, 4);
    expect(item.width, 165);
    expect(item.height, 165);
    expect(item.x + item.width, lessThan(190));
    // Data modules must still have the standard four-module margin.
    expect(
        item.modules.every((m) =>
            m.targetX >= 20 &&
            m.targetY >= 20 &&
            m.targetX + m.targetWidth <= 145 &&
            m.targetY + m.targetHeight <= 145),
        isTrue);
  });

  test('issue #1: quoted ECC, model and mask are individual fields', () {
    final cmd = parseTSPL(
      'QRCODE 15,15,"L",6,"A",0,"M2","S3","$_productId"',
    ).commands.single;
    expect(cmd.ecc, 'L');
    expect(cmd.cellWidth, 6);
    expect(cmd.mode, 'A');
    expect(cmd.model, 'M2');
    expect(cmd.mask, 'S3');
    expect(cmd.content, _productId);
  });

  test('malformed QR parameters never invent a valid-looking QR', () {
    for (final bad in [
      '''QRCODE 15,15,"L',6,'A",0,"$_productId"''',
      'QRCODE 15,15,X,6,A,0,"$_productId"',
      'QRCODE 15,15,L,0,A,0,"$_productId"',
      'QRCODE 15,15,L,11,A,0,"$_productId"',
      'QRCODE 15,15,L,6,A,45,"$_productId"',
    ]) {
      final result = _preview(bad);
      expect(result.fidelity, PreviewFidelity.partial, reason: bad);
      expect(result.scene!.items.whereType<PreviewQrItem>(), isEmpty);
      expect(
          result.diagnostics
              .any((d) => d.command == 'QRCODE' && d.code == 'malformed'),
          isTrue);
    }
  });

  test('uppercase compaction does not silently shrink specified cell width',
      () {
    final result = _preview('QRCODE 15,15,L,6,A,0,"$_productId"');
    final item = result.scene!.items.whereType<PreviewQrItem>().single;
    expect(item.matrixSize, 25);
    expect(item.moduleSize, 6);
    expect(item.width, 198);
    // A cell width of 6 cannot fit between x=15 and the adjacent x=190
    // field with a full scanning margin. Choose width 5 explicitly.
    expect(item.x + item.width, greaterThan(190));
  });

  test('mixed-case and manual mode retain existing byte geometry', () {
    final manual = _preview('QRCODE 15,15,L,5,M,0,"$_productId"');
    final lower =
        _preview('QRCODE 15,15,L,5,A,0,"${_productId.toLowerCase()}"');
    expect(
        manual.scene!.items.whereType<PreviewQrItem>().single.matrixSize, 29);
    expect(lower.scene!.items.whereType<PreviewQrItem>().single.matrixSize, 29);
    expect(
        manual.diagnostics
            .any((d) => d.command == 'QRCODE' && d.code == 'limitation'),
        isTrue);
  });
}
