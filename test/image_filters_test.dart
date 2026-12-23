import 'package:argon_scanner/core/imaging/image_filters.dart';
import 'package:argon_scanner/core/models/filter_params.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:image/image.dart' as img;

void main() {
  img.Image makeShadowedDoc() {
    final im = img.Image(width: 160, height: 120);
    for (int y = 0; y < im.height; y++) {
      for (int x = 0; x < im.width; x++) {
        // Left side in heavy shadow (100), right side bright paper (235)
        final bg = (100 + (x / im.width) * 135).round();
        final isInk = (y > 40 && y < 52 && x > 20 && x < 140);
        final v = isInk ? (bg * 0.25).round() : bg;
        im.setPixelRgb(x, y, v, v, v);
      }
    }
    return im;
  }

  test('shadow removal evens illumination across shadowed page', () {
    final doc = makeShadowedDoc();
    final res = ImageFilters.apply(
      doc,
      const FilterParams(filter: DocumentFilter.shadowRemoval),
    );
    final leftPaper = res.getPixel(15, 15).r;
    final rightPaper = res.getPixel(145, 15).r;
    expect(leftPaper, greaterThan(190));
    expect((leftPaper - rightPaper).abs(), lessThan(45));
  });

  test('crisp black & white separates dark ink from shadowed paper', () {
    final doc = makeShadowedDoc();
    final res = ImageFilters.apply(
      doc,
      const FilterParams(filter: DocumentFilter.crispBw),
    );
    expect(res.getPixel(30, 15).r, greaterThan(230));
    expect(res.getPixel(30, 46).r, lessThan(30));
  });

  test('90 degree rotation swaps width and height', () {
    final im = img.Image(width: 120, height: 80);
    final rot = ImageFilters.apply(
      im,
      const FilterParams(filter: DocumentFilter.original, quarterTurns: 1),
    );
    expect(rot.width, 80);
    expect(rot.height, 120);
  });

  test('transparent signature extraction removes white paper background', () {
    final im = img.Image(width: 100, height: 60);
    img.fill(im, color: img.ColorRgb8(255, 255, 255));
    img.fillRect(im, x1: 20, y1: 20, x2: 75, y2: 35, color: img.ColorRgb8(15, 15, 15));
    final sig = ImageFilters.extractTransparentSignature(im);
    expect(sig.width, lessThan(80));
    expect(sig.getPixel(0, 0).a, 0);
  });
}
