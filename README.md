<img width="1366" height="729" alt="image" src="https://github.com/user-attachments/assets/fd26c4d5-d2bf-43ca-9d0b-26fdab5c579e" />
# Scankel

**Built by Kosmoric — Free, Open-Source & Offline**

Website & downloads: [https://kosmoric.github.io/scankel/](https://kosmoric.github.io/scankel/)

A fast, minimalist, privacy-first offline document scanner with:
- **ZERO ads**
- **ZERO watermarks**
- **ZERO user accounts**
- **ZERO cloud or server dependencies**

Licensed under the [MIT License](LICENSE).

## Platforms
- **Android** (`.apk`)
- **Windows** (`.exe` installer & portable `.zip`)
- **Linux** (`.AppImage` & `.tar.gz`)

## Features
- **Document Capture & Import:** Android live camera with flash toggle, auto-capture, and batch scanning; Windows webcam capture; drag-and-drop and file-picker import for JPG, PNG, WebP, BMP, and PDFs.
- **Smart Edge Detection & Perspective Crop:** Native Android live corner detection (`DocCornerNet-CoordClass`, MIT License via LiteRT 1.4.0) with instant `Matrix.setPolyToPoly` perspective deskew, optional Google ML Kit scanner, pure-Dart desktop fallback, and a manual 4-corner draggable crop overlay with a 2.5× zoom magnifier loupe.
- **Document Enhancement Filters:** On-device AI Enhance (`GCDRNet`, MIT License via ONNX Runtime on Android, with fast morphological paper-division fallback), Original, Crisp Black & White (adaptive threshold), Grayscale (auto-levels), and Shadow Removal, plus Brightness, Contrast, Sharpness sliders and 90° rotation.
- **PDF & Image Tools:** Multi-page PDF generation, drag-and-drop reordering, compression profiles (Original, Medium, Small/Email-friendly), optional ISO 32000-1 RC4-128 PDF password protection, PDF merge, PDF split, PDF import, and JPG/PNG/PDF export with zero watermarks.
- **Offline OCR:** On-device Google ML Kit on Android; local Tesseract (`eng`, `ara`, `ckb`) on Windows & Linux, with automatic fallback to built-in offline Windows Media OCR on Windows 10/11.
- **E-Signature & Annotations:** Draw smooth signatures or import transparent PNGs (with automatic white-paper removal), save locally, place/resize/rotate on pages, plus pen & multiply-blended highlighter tools with undo/redo.
- **ID Card Mode:** Capture or import front and back sides and place both neatly onto a single A4 PDF page at standard ISO/IEC 7810 ID-1 dimensions (85.6 × 53.98 mm).
- **Local Organization:** Folders, rename, live search across titles and OCR text, sort by date/name, and Trash/Recycle Bin with restore and permanent delete.
- **Theme & Languages:** Follows OS theme (Kosmoric monochrome dark mode: `#0A0A0A` background, `#121212` panels, `#18181A` cards/inputs, `#27272A` borders, crisp `#FFFFFF` accents; clean `#FFFFFF` light mode with `#000000` accents). Supports English (LTR), Arabic (RTL), and Kurdish Sorani (RTL).
- **Kynstel (Kosmoric):** [https://kynstel.pages.dev](https://kynstel.pages.dev)

## Building Locally
```bash
flutter pub get
dart run tools/generate_icons.dart
flutter analyze
flutter test

# Android
flutter build apk --release

# Windows (requires Visual Studio 2022 Desktop development with C++)
flutter build windows --release

# Linux
flutter build linux --release
```

## Automated Releases (CI/CD)
Pushing to `main` or pushing a version tag (`v1.0.0`) triggers [`.github/workflows/build.yml`](.github/workflows/build.yml), which builds and attaches the Android `.apk`, Windows `.exe` installer (+ portable zip), and Linux `.AppImage` (+ tar.gz) to GitHub Releases.

## Desktop Offline OCR Setup
- **Linux:** `sudo apt install tesseract-ocr tesseract-ocr-eng tesseract-ocr-ara` (optional `tesseract-ocr-kur`)
- **Windows:** Uses Windows 10/11 built-in offline OCR automatically; install Tesseract for additional languages such as Arabic or Kurdish Sorani.
