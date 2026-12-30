/// Core application constants and branding metadata for Scankel.
class AppConstants {
  AppConstants._();

  static const String appName = 'Scankel';
  static const String organization = 'Kosmoric';
  static const String appVersion = '1.1.4';
  static const String aboutTagline =
      'Built by Kosmoric — Free, Open-Source & On-Device';
  static const String websiteUrl = 'https://kosmoric.github.io/scankel';
  static const String githubUrl = 'https://github.com/kosmoric/scankel';
  static const String kynstelUrl = 'https://kynstel.pages.dev';
  static const String cutkelUrl = 'https://kosmoric.github.io/cutkel';
  static const String licenseName = 'MIT License';

  /// Physical A4 dimensions in PDF points (72 pt / inch).
  static const double a4WidthPt = 595.2756;
  static const double a4HeightPt = 841.8898;

  /// ISO/IEC 7810 ID-1 standard card dimensions in mm (e.g., national ID, driver's license).
  static const double idCardWidthMm = 85.60;
  static const double idCardHeightMm = 53.98;
  static const double mmToPt = 72.0 / 25.4;

  /// Folder name inside the platform's application documents directory.
  static const String storageRootDir = 'ArgonScannerData';
  static const String dbFileName = 'library_index.json';
  static const int schemaVersion = 1;

  /// Maximum thumbnail width in pixels.
  static const int thumbnailMaxDim = 420;

  /// Max dimension used during interactive filter preview.
  static const int previewMaxDim = 1100;

  /// Supported image import extensions.
  static const List<String> supportedImageExtensions = [
    'jpg',
    'jpeg',
    'png',
    'webp',
    'bmp',
  ];

  /// Supported PDF import extension.
  static const List<String> supportedPdfExtensions = ['pdf'];
}
