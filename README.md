<img width="1366" height="729" alt="image" src="https://github.com/user-attachments/assets/fd26c4d5-d2bf-43ca-9d0b-26fdab5c579e" />
# Scankel

**Built by Kosmoric — Free, Open-Source & Offline**

Website & downloads: [https://kosmoric.github.io/scankel/](https://kosmoric.github.io/scankel/)

A fast, minimalist, privacy-first offline document scanner with:
- **ZERO ads**
- **ZERO watermarks**
- **ZERO user accounts**
- **ZERO cloud scanning, telemetry, or server dependencies**

Licensed under the [MIT License](LICENSE).

## Platforms
- **Android** (`.apk` split by ABI: `arm64-v8a`, `armeabi-v7a`, `x86_64`)
- **Windows** (`.exe` installer & portable `.zip`)
- **Linux** (`.AppImage`, `.deb`, & portable `.tar.gz`)

## Features
- **Document Capture & Import:** Android live camera with flash toggle, AUTO/MANUAL auto-capture, Single & Batch scanning; Windows webcam capture; drag-and-drop and file-picker import for JPG, PNG, WebP, BMP, and PDFs.
- **Smart Edge Detection & Perspective Crop:** Native Android live corner detection (`DocCornerNet-CoordClass`, MIT License via LiteRT 1.4.0) with instant `Matrix.setPolyToPoly` perspective deskew, optional Google ML Kit scanner, pure-Dart desktop fallback, and a manual 4-corner draggable crop overlay with a 2.5× zoom magnifier loupe.
- **Document Enhancement Filters:** On-device AI Enhance (`GCDRNet`, MIT License via ONNX Runtime on Android, with fast morphological paper-division fallback), Original, Crisp Black & White (adaptive threshold), Grayscale (auto-levels), and Shadow Removal, plus Brightness, Contrast, Sharpness sliders and 90° rotation.
- **PDF & Image Tools:** Multi-page PDF generation, drag-and-drop reordering, full-resolution Original + 4 graduated compression tiers (`Light`, `Balanced`, `High`, `Maximum`) with live Before → After size savings, real password protection (**AES-256** via Apache-2.0 `pdfbox-android` on Android; ISO 32000-1 **RC4-128** on Desktop), vector-preserving Android PDF merge/split, Office export (`.docx`, `.xlsx`, `.pptx`), PDF to images/long image, and streaming large-file saves with zero watermarks.
- **Offline OCR (EN · AR · CKB):** Native on-device **Tesseract 5** (`tesseract4android`, Apache-2.0) + zero-download ML Kit Latin fallback on Android; local Tesseract CLI + built-in Windows Media OCR fallback on Desktop. Optional user-initiated one-tap `tessdata_fast` language pack downloads (English, Arabic, Kurdish Sorani) are stored persistently in app files (never in cache) and work 100% offline once downloaded. Android's `INTERNET` permission is used exclusively when you explicitly download an OCR language pack — documents and scans never leave your device.
- **E-Signature, Photo Tools & Annotations:** Draw smooth signatures or import transparent PNGs (with automatic white-paper removal), save locally, place/resize/rotate on pages, pen & multiply-blended highlighter tools with undo/redo, plus Smart Erase, Photo Restore, Custom Watermark/Stamp, Timestamp, ID Photo Maker, CountCam, and offline QR Scanner/Generator.
- **ID Card Mode:** Capture or import front and back sides and place both neatly onto a single A4 PDF page at standard ISO/IEC 7810 ID-1 dimensions (85.6 × 53.98 mm).
- **Local Organization & Safe Cache Cleanup:** Folders, rename, live search across titles and OCR text, sort by date/name, Trash/Recycle Bin with restore/permanent delete, and a safe **Clear Cache** control in Settings that removes only temporary files while preserving all documents, signatures, and OCR packs.
- **Theme & Languages:** Kosmoric monochrome Dark & Light modes with subtle smoked-glass accents. Supports English (LTR), Arabic (RTL), and Kurdish Sorani (RTL).
- **More by Kosmoric:** [Kynstel](https://kynstel.pages.dev) · [Cutkel](https://kosmoric.github.io/cutkel/)

## Building Locally
```bash
flutter pub get
dart run tools/generate_icons.dart
flutter analyze --no-fatal-infos
flutter test

# Android (split APKs)
flutter build apk --release --split-per-abi

# Windows (requires Visual Studio 2022 Desktop development with C++)
flutter build windows --release

# Linux
flutter build linux --release
```

## Automated Releases (CI/CD)
Pushing to `main` or pushing a version tag (`v1.1.3`) triggers [`.github/workflows/build.yml`](.github/workflows/build.yml), which builds and attaches the Android split `.apk`s, Windows `.exe` installer (+ portable `.zip`), and Linux `.AppImage`, `.deb`, and `.tar.gz` to GitHub Releases.

## Desktop Offline OCR Setup
- **Linux:** `sudo apt install tesseract-ocr tesseract-ocr-eng tesseract-ocr-ara` (optional `tesseract-ocr-script-arab` for Kurdish Sorani)
- **Windows:** Uses Windows 10/11 built-in offline OCR automatically; install Tesseract for additional languages such as Arabic or Kurdish Sorani.
