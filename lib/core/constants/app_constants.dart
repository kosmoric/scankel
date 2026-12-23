/// Core application constants and branding metadata for ArgonScanner.
class AppConstants {
  AppConstants._();

  static const String appName = 'ArgonScanner';
  static const String organization = 'ArgonForge AI';
  static const String appVersion = '1.0.0';
  static const String aboutTagline =
      'Built by ArgonForge AI — Free, Open-Source & Offline';
  static const String websiteUrl = 'https://argon-forge.pages.dev';
  static const String githubUrl = 'https://github.com/argonforgeai/argonscanner';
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
