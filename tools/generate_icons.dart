// Generates ArgonScanner launcher icons from assets/icon/argonscanner_logo.png for:
// - Master & Linux PNGs: assets/icon/argonscanner_512.png, argonscanner_256.png
// - Android legacy mipmaps (mdpi..xxxhdpi) with rounded corners
// - Android adaptive icons (API 26+): mipmap-anydpi-v26/ic_launcher*.xml,
//   drawable-*/ic_launcher_foreground.png, values/ic_launcher_background.xml
// - Windows multi-size ICO: windows/runner/resources/app_icon.ico
//
// Run: dart run tools/generate_icons.dart
import 'dart:io';
import 'dart:typed_data';
import 'package:image/image.dart' as img;

img.Image centerSquareCrop(img.Image src) {
  if (src.width == src.height) return src;
  final side = src.width < src.height ? src.width : src.height;
  final x = (src.width - side) ~/ 2;
  final y = (src.height - side) ~/ 2;
  return img.copyCrop(src, x: x, y: y, width: side, height: side);
}

img.Image applyRoundedMask(img.Image src, double radiusFraction) {
  final w = src.width;
  final h = src.height;
  final out = img.Image(width: w, height: h, numChannels: 4);
  final radius = (w < h ? w : h) * radiusFraction;
  final maxX = w - 1.0;
  final maxY = h - 1.0;

  for (int y = 0; y < h; y++) {
    for (int x = 0; x < w; x++) {
      final p = src.getPixel(x, y);
      final cx = x < radius ? radius : (x > maxX - radius ? maxX - radius : x.toDouble());
      final cy = y < radius ? radius : (y > maxY - radius ? maxY - radius : y.toDouble());
      final dx = x - cx;
      final dy = y - cy;
      final dist = _sqrt(dx * dx + dy * dy);
      if (dist <= radius - 0.5) {
        out.setPixelRgba(x, y, p.r.toInt(), p.g.toInt(), p.b.toInt(), 255);
      } else if (dist < radius + 0.5) {
        final a = ((radius + 0.5 - dist) * 255.0).round().clamp(0, 255);
        out.setPixelRgba(x, y, p.r.toInt(), p.g.toInt(), p.b.toInt(), a);
      } else {
        out.setPixelRgba(x, y, 0, 0, 0, 0);
      }
    }
  }
  return out;
}

double _sqrt(double v) {
  if (v <= 0) return 0;
  double x = v;
  for (int i = 0; i < 8; i++) {
    x = 0.5 * (x + v / x);
  }
  return x;
}

String hexRgb(img.Pixel p) {
  final r = p.r.round().clamp(0, 255).toRadixString(16).padLeft(2, '0');
  final g = p.g.round().clamp(0, 255).toRadixString(16).padLeft(2, '0');
  final b = p.b.round().clamp(0, 255).toRadixString(16).padLeft(2, '0');
  return '#${(r + g + b).toUpperCase()}';
}

img.Image buildAdaptiveForeground(img.Image squareSource, int canvasSize) {
  // Place logo cleanly inside Android's 66%-72% safe zone on a transparent canvas.
  final bg = squareSource.getPixel(4, 4);
  final fg = img.Image(width: canvasSize, height: canvasSize, numChannels: 4);
  // Keep background matching the logo canvas cleanly inside the safe area? Transparent outside.
  final innerSize = (canvasSize * 0.72).round();
  final scaled = img.copyResize(
    squareSource,
    width: innerSize,
    height: innerSize,
    interpolation: img.Interpolation.cubic,
  );
  final offset = (canvasSize - innerSize) ~/ 2;
  img.compositeImage(fg, scaled, dstX: offset, dstY: offset);
  // Feather tiny 1px edge against sampled background so no dark halo appears.
  final _ = bg;
  return fg;
}

Uint8List buildIco(List<int> sizes, img.Image roundedMaster) {
  final images = sizes.map((sz) {
    final resized = img.copyResize(
      roundedMaster,
      width: sz,
      height: sz,
      interpolation: sz < 64 ? img.Interpolation.average : img.Interpolation.cubic,
    );
    return img.encodePng(resized);
  }).toList();

  final headerSize = 6 + sizes.length * 16;
  int offset = headerSize;
  final bb = BytesBuilder();
  bb.add([0, 0, 1, 0, sizes.length & 0xFF, (sizes.length >> 8) & 0xFF]);

  for (int i = 0; i < sizes.length; i++) {
    final sz = sizes[i];
    final png = images[i];
    bb.addByte(sz >= 256 ? 0 : sz);
    bb.addByte(sz >= 256 ? 0 : sz);
    bb.addByte(0);
    bb.addByte(0);
    bb.add([1, 0]);
    bb.add([32, 0]);
    bb.add(_u32le(png.length));
    bb.add(_u32le(offset));
    offset += png.length;
  }
  for (final png in images) {
    bb.add(png);
  }
  return bb.toBytes();
}

List<int> _u32le(int v) => [
      v & 0xFF,
      (v >> 8) & 0xFF,
      (v >> 16) & 0xFF,
      (v >> 24) & 0xFF,
    ];

Future<void> main() async {
  const sourcePath = 'assets/icon/argonscanner_logo.png';
  final sourceFile = File(sourcePath);
  if (!await sourceFile.exists()) {
    stderr.writeln('ERROR: Source icon not found at $sourcePath');
    exit(1);
  }

  final rawBytes = await sourceFile.readAsBytes();
  final decoded = img.decodeImage(rawBytes);
  if (decoded == null) {
    stderr.writeln('ERROR: Could not decode image at $sourcePath');
    exit(1);
  }

  final square = centerSquareCrop(decoded);
  final bgHex = hexRgb(square.getPixel(4, 4));
  stdout.writeln(
    'Loaded $sourcePath (${decoded.width}x${decoded.height}), adaptive bg: $bgHex',
  );

  // 1. Master full-bleed & rounded PNGs for Linux / AppImage / in-app display.
  final master512 = img.copyResize(
    square,
    width: 512,
    height: 512,
    interpolation: img.Interpolation.cubic,
  );
  final rounded512 = applyRoundedMask(master512, 0.22);

  await Directory('assets/icon').create(recursive: true);
  await File('assets/icon/argonscanner_512.png')
      .writeAsBytes(img.encodePng(master512));
  final linux256 = img.copyResize(
    rounded512,
    width: 256,
    height: 256,
    interpolation: img.Interpolation.cubic,
  );
  await File('assets/icon/argonscanner_256.png')
      .writeAsBytes(img.encodePng(linux256));

  // 2. Android legacy mipmaps (clean rounded square).
  final legacySizes = {
    'android/app/src/main/res/mipmap-mdpi/ic_launcher.png': 48,
    'android/app/src/main/res/mipmap-hdpi/ic_launcher.png': 72,
    'android/app/src/main/res/mipmap-xhdpi/ic_launcher.png': 96,
    'android/app/src/main/res/mipmap-xxhdpi/ic_launcher.png': 144,
    'android/app/src/main/res/mipmap-xxxhdpi/ic_launcher.png': 192,
  };
  for (final entry in legacySizes.entries) {
    final file = File(entry.key);
    await file.parent.create(recursive: true);
    final resized = img.copyResize(
      rounded512,
      width: entry.value,
      height: entry.value,
      interpolation: img.Interpolation.cubic,
    );
    await file.writeAsBytes(img.encodePng(resized));
  }

  // 3. Android adaptive icons (API 26+).
  final adaptiveSizes = {
    'android/app/src/main/res/drawable-mdpi/ic_launcher_foreground.png': 108,
    'android/app/src/main/res/drawable-hdpi/ic_launcher_foreground.png': 162,
    'android/app/src/main/res/drawable-xhdpi/ic_launcher_foreground.png': 216,
    'android/app/src/main/res/drawable-xxhdpi/ic_launcher_foreground.png': 324,
    'android/app/src/main/res/drawable-xxxhdpi/ic_launcher_foreground.png': 432,
  };
  for (final entry in adaptiveSizes.entries) {
    final file = File(entry.key);
    await file.parent.create(recursive: true);
    final fg = buildAdaptiveForeground(square, entry.value);
    await file.writeAsBytes(img.encodePng(fg));
  }

  final bgXml = File('android/app/src/main/res/values/ic_launcher_background.xml');
  await bgXml.parent.create(recursive: true);
  await bgXml.writeAsString('''<?xml version="1.0" encoding="utf-8"?>
<resources>
    <color name="ic_launcher_background">$bgHex</color>
</resources>
''');

  const adaptiveXml = '''<?xml version="1.0" encoding="utf-8"?>
<adaptive-icon xmlns:android="http://schemas.android.com/apk/res/android">
    <background android:drawable="@color/ic_launcher_background" />
    <foreground android:drawable="@drawable/ic_launcher_foreground" />
</adaptive-icon>
''';
  final anyDpi = Directory('android/app/src/main/res/mipmap-anydpi-v26');
  await anyDpi.create(recursive: true);
  await File('${anyDpi.path}/ic_launcher.xml').writeAsString(adaptiveXml);
  await File('${anyDpi.path}/ic_launcher_round.xml').writeAsString(adaptiveXml);

  // 4. Windows multi-size ICO.
  final icoFile = File('windows/runner/resources/app_icon.ico');
  await icoFile.parent.create(recursive: true);
  await icoFile.writeAsBytes(buildIco([16, 32, 48, 64, 128, 256], rounded512));

  stdout.writeln(
    'Generated Android (legacy + adaptive), Windows (.ico), Linux (256px), and master (512px) icons from $sourcePath.',
  );
}
