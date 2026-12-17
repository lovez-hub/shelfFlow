import 'dart:typed_data';

import 'package:flutter_test/flutter_test.dart';
import 'package:shelfflow/data/optical.dart';
import 'package:shelfflow/domain/gs1.dart';
import 'package:shelfflow/domain/preview.dart';
import 'package:zxing_lib/zxing.dart';

import '../label_image.dart';
import '../support.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  const raw = '010460123456789317280229';
  const address = 'shelfflow:preview:1:dairy:$inspectionId';
  test('a QR bitmap decodes to a locally scoped draft address', () async {
    final bytes = await labelImage(address, BarcodeFormat.qrCode);
    expect(
      PreviewAddress.parse(await decodeImageCode(bytes, preview: true)).id,
      inspectionId,
    );
  });
  for (final entry in {
    BarcodeFormat.code128: '\u00f1$raw',
    BarcodeFormat.dataMatrix: raw,
    BarcodeFormat.ean13: '4601234567893',
  }.entries) {
    test('a real PNG label decodes offline, including FNC1 for ${entry.key}', () async {
      final image = await labelImage(entry.value, entry.key);
      final result = Gs1Label.parse(await decodeImageCode(image, preview: false));
      expect(result.gtin, '04601234567893');
      expect(result.expiresOn, entry.key == BarcodeFormat.ean13 ? null : '2028-02-29');
    });
  }
  test('invalid images and multiple values are not accepted', () async {
    await expectLater(decodeImageCode(Uint8List(20), preview: false), throwsFormatException);
    expect(() => singleCode(['a', 'b']), throwsFormatException);
    expect(singleCode(['a', 'a']), 'a');
    expect(() => singleCode([]), throwsFormatException);
  });
}
