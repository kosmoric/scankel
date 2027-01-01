import 'dart:isolate';
import 'dart:math' as math;
import 'dart:typed_data';
import 'package:image/image.dart' as img;
import 'package:zxing2/qrcode.dart';

/// Pure-Dart on-device QR code scanner & generator (`zxing2`).
/// Works identically on Android, Windows, and Linux with zero native bloat.
class QrService {
  QrService._();

  /// Attempts to decode a QR code from arbitrary image bytes (JPG, PNG, WebP).
  /// Returns the decoded text or `null` if no QR code could be read.
  static Future<String?> decodeFromBytes(Uint8List rawBytes) {
    return Isolate.run(() {
      final decoded = img.decodeImage(rawBytes);
      if (decoded == null) return null;
      final upright = img.bakeOrientation(decoded);

      // Try native size first (capped at 1200px for speed), then a slightly smaller pass.
      final candidates = <img.Image>[];
      final maxSide = math.max(upright.width, upright.height);
      if (maxSide > 1200) {
        candidates.add(upright.width >= upright.height
            ? img.copyResize(upright, width: 1200, interpolation: img.Interpolation.linear)
            : img.copyResize(upright, height: 1200, interpolation: img.Interpolation.linear));
      } else {
        candidates.add(upright);
      }
      if (maxSide > 700) {
        candidates.add(upright.width >= upright.height
            ? img.copyResize(upright, width: 640, interpolation: img.Interpolation.average)
            : img.copyResize(upright, height: 640, interpolation: img.Interpolation.average));
      }

      final reader = QRCodeReader();
      for (final image in candidates) {
        final abgr = image
            .convert(numChannels: 4)
            .getBytes(order: img.ChannelOrder.abgr)
            .buffer
            .asInt32List();
        final source = RGBLuminanceSource(image.width, image.height, abgr);

        // Pass 1: HybridBinarizer (handles uneven shadows better on camera photos).
        try {
          final res = reader.decode(BinaryBitmap(HybridBinarizer(source)));
          if (res.text.isNotEmpty) return res.text;
        } catch (_) {}

        // Pass 2: GlobalHistogramBinarizer (cleaner for flat screenshots).
        try {
          final res = reader.decode(BinaryBitmap(GlobalHistogramBinarizer(source)));
          if (res.text.isNotEmpty) return res.text;
        } catch (_) {}
      }
      return null;
    });
  }

  /// Generates a crisp PNG QR code image for arbitrary text locally on-device.
  static Uint8List generateQrPng(String content, {int scale = 8, int quietZone = 4}) {
    final qr = Encoder.encode(content, ErrorCorrectionLevel.m);
    final matrix = qr.matrix!;
    final w = (matrix.width + quietZone * 2) * scale;
    final h = (matrix.height + quietZone * 2) * scale;
    final image = img.Image(width: w, height: h, numChannels: 3);
    img.fill(image, color: img.ColorRgb8(255, 255, 255));

    for (int y = 0; y < matrix.height; y++) {
      for (int x = 0; x < matrix.width; x++) {
        if (matrix.get(x, y) == 1) {
          final x1 = (x + quietZone) * scale;
          final y1 = (y + quietZone) * scale;
          img.fillRect(
            image,
            x1: x1,
            y1: y1,
            x2: x1 + scale - 1,
            y2: y1 + scale - 1,
            color: img.ColorRgb8(17, 17, 19),
          );
        }
      }
    }
    return Uint8List.fromList(img.encodePng(image));
  }
}
