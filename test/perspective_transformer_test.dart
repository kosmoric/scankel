import 'package:argon_scanner/core/imaging/perspective_transformer.dart';
import 'package:argon_scanner/core/models/document_model.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:image/image.dart' as img;

void main() {
  test('homography maps corners accurately', () {
    final src = [
      [0.0, 0.0],
      [100.0, 0.0],
      [100.0, 200.0],
      [0.0, 200.0],
    ];
    final dst = [
      [15.0, 10.0],
      [90.0, 22.0],
      [98.0, 190.0],
      [5.0, 180.0],
    ];
    final h = PerspectiveTransformer.computeHomography(src, dst);
    expect(h, isNotNull);
    for (int i = 0; i < 4; i++) {
      final x = src[i][0];
      final y = src[i][1];
      final w = h![6] * x + h[7] * y + 1.0;
      final ox = (h[0] * x + h[1] * y + h[2]) / w;
      final oy = (h[3] * x + h[4] * y + h[5]) / w;
      expect((ox - dst[i][0]).abs(), lessThan(0.01));
      expect((oy - dst[i][1]).abs(), lessThan(0.01));
    }
  });

  test('warps skewed white page to upright rectangle', () {
    final src = img.Image(width: 240, height: 240);
    img.fill(src, color: img.ColorRgb8(0, 0, 0));
    img.fillRect(
      src,
      x1: 60,
      y1: 60,
      x2: 180,
      y2: 180,
      color: img.ColorRgb8(255, 255, 255),
    );
    const quad = QuadPoints(
      topLeft: PointF(60 / 239, 60 / 239),
      topRight: PointF(180 / 239, 60 / 239),
      bottomRight: PointF(180 / 239, 180 / 239),
      bottomLeft: PointF(60 / 239, 180 / 239),
    );
    final warped = PerspectiveTransformer.warpQuad(src, quad);
    expect(warped.width, inInclusiveRange(115, 125));
    expect(warped.height, inInclusiveRange(115, 125));
    final center = warped.getPixel(warped.width ~/ 2, warped.height ~/ 2);
    expect(center.r, greaterThan(240));
  });
}
