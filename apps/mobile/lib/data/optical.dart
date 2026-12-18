import 'dart:math' as math;
import 'dart:typed_data';
import 'dart:ui' as ui;

import 'package:flutter/foundation.dart' show compute;
import 'package:zxing_lib/common.dart';
import 'package:zxing_lib/multi.dart';
import 'package:zxing_lib/zxing.dart';

String singleCode(Iterable<String> codes) {
  final values = codes.where((value) => value.isNotEmpty).toSet();
  if (values.length != 1) throw const FormatException('single');
  final value = values.single;
  if (value.length > 4096) throw const FormatException('length');
  return value;
}

typedef _Frame = ({Uint32List pixels, int width, int height, bool preview});

String _decode(_Frame frame) {
  final source = RGBLuminanceSource(frame.width, frame.height, frame.pixels);
  final bitmap = BinaryBitmap(HybridBinarizer(source));
  final reader = GenericMultipleBarcodeReader(MultiFormatReader());
  final hints = DecodeHint(
    tryHarder: true,
    assumeGs1: true,
    possibleFormats: [
      BarcodeFormat.qrCode,
      if (!frame.preview) ...[
        BarcodeFormat.dataMatrix,
        BarcodeFormat.code128,
        BarcodeFormat.ean8,
        BarcodeFormat.ean13,
        BarcodeFormat.upcA,
        BarcodeFormat.itf,
      ],
    ],
  );
  List<Result> results;
  try {
    results = reader.decodeMultiple(bitmap, hints);
  } on NotFoundException {
    if (!frame.preview) rethrow;
    final screenshot = BinaryBitmap(GlobalHistogramBinarizer(source));
    final bounds = screenshot.blackMatrix.getEnclosingRectangle();
    if (bounds == null || (bounds[2] - bounds[3]).abs() > 1) rethrow;
    screenshot.blackMatrix.rotate180();
    results = reader.decodeMultiple(screenshot, hints);
  }
  return singleCode(results.map((result) => result.text));
}

// Images stay on the device. Bound the raw buffer before decoding pixels and
// perform barcode detection off the UI isolate on both iPhone and simulator.
Future<String> decodeImageCode(Uint8List bytes, {required bool preview}) async {
  if (bytes.isEmpty || bytes.length > 16 * 1024 * 1024) throw const FormatException('size');
  final buffer = await ui.ImmutableBuffer.fromUint8List(bytes);
  ui.ImageDescriptor? descriptor;
  ui.Codec? codec;
  ui.Image? image;
  try {
    descriptor = await ui.ImageDescriptor.encoded(buffer);
    final longest = math.max(descriptor.width, descriptor.height);
    if (longest > 16384 || descriptor.width * descriptor.height > 64000000) {
      throw const FormatException('size');
    }
    final scale = math.min(1.0, 2048 / longest);
    codec = await descriptor.instantiateCodec(
      targetWidth: math.max(1, (scale * descriptor.width).round()),
      targetHeight: math.max(1, (scale * descriptor.height).round()),
    );
    image = (await codec.getNextFrame()).image;
    final pixels = await image.toByteData(format: ui.ImageByteFormat.rawRgba);
    if (pixels == null) throw const FormatException('image');
    return await compute(_decode, (
      pixels: pixels.buffer.asUint32List(pixels.offsetInBytes, image.width * image.height),
      width: image.width,
      height: image.height,
      preview: preview,
    ));
  } on FormatException {
    rethrow;
  } on Exception {
    throw const FormatException('image');
  } on RangeError {
    throw const FormatException('image');
  } finally {
    image?.dispose();
    codec?.dispose();
    descriptor?.dispose();
    buffer.dispose();
  }
}
