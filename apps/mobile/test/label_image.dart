import 'dart:typed_data';
import 'dart:ui' as ui;

import 'package:zxing_lib/zxing.dart';

Future<Uint8List> labelImage(String data, BarcodeFormat format) async {
  final linear = format == BarcodeFormat.code128 || format == BarcodeFormat.ean13;
  final matrix = MultiFormatWriter().encode(
    data,
    format,
    linear ? 960 : 340,
    linear ? 164 : 340,
    const EncodeHint(dataMatrixCompact: true, gs1Format: true),
  );
  final recorder = ui.PictureRecorder();
  final canvas = ui.Canvas(recorder)..drawColor(const ui.Color(0xffffffff), ui.BlendMode.src);
  final ink = ui.Paint()
    ..isAntiAlias = false
    ..color = const ui.Color(0xff123c35);
  for (var y = 0; y < matrix.height; y++) {
    var start = -1;
    for (var x = 0; x <= matrix.width; x++) {
      if (x < matrix.width && matrix.get(x, y)) {
        if (start < 0) start = x;
      } else if (start >= 0) {
        canvas.drawRect(
          ui.Rect.fromLTWH(24.0 + start, 24.0 + y, (x - start).toDouble(), 1),
          ink,
        );
        start = -1;
      }
    }
  }
  final picture = recorder.endRecording();
  final image = await picture.toImage(matrix.width + 48, matrix.height + 48);
  picture.dispose();
  try {
    return (await image.toByteData(format: ui.ImageByteFormat.png))!.buffer.asUint8List();
  } finally {
    image.dispose();
  }
}
