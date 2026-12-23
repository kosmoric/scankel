# ArgonScanner

**Built by ArgonForge AI — Free, Open-Source & Offline**

A fast, minimalist, privacy-first document scanner alternative to CamScanner with:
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
- **Smart Edge Detection & Perspective Crop:** Automatic corner detection (Otsu/Sobel/convex-hull quadrilateral reduction) with exact 3×3 homography deskew and a manual 4-corner draggable crop overlay with a 2.5× zoom magnifier loupe.
- **Document Enhancement Filters:** Original, Magic Color, Crisp Black & White (Bradley-Roth adaptive threshold), Grayscale (auto-levels), and Shadow Removal, plus Brightness, Contrast, Sharpness sliders and 90° rotation.
- **PDF & Image Tools:** Multi-page PDF generation, drag-and-drop reordering, compression profiles (Original, Medium, Small/Email-friendly), optional ISO 32000-1 RC4-128 PDF password protection, PDF merge, PDF split, PDF import, and JPG/PNG/PDF export with zero watermarks.
- **Offline OCR:** On-device Google ML Kit on Android; local Tesseract (`eng`, `ara`, `ckb`) on Windows & Linux, with automatic fallback to built-in offline Windows Media OCR on Windows 10/11.
- **E-Signature & Annotations:** Draw smooth signatures or import transparent PNGs (with automatic white-paper removal), save locally, place/resize/rotate on pages, plus pen & multiply-blended highlighter tools with undo/redo.
- **ID Card Mode:** Capture or import front and back sides and place both neatly onto a single A4 PDF page at standard ISO/IEC 7810 ID-1 dimensions (85.6 × 53.98 mm).
- **Local Organization:** Folders, rename, live search across titles and OCR text, sort by date/name, and Trash/Recycle Bin with restore and permanent delete.
- **Theme & Languages:** Follows OS theme (ArgonForge dark mode: `#0D0D0E` background, `#161618` panels, `#1A1A1C` cards/inputs, `#2A2A2D` borders, `#8B5CF6` violet accent; clean `#FFFFFF` light mode). Supports English (LTR), Arabic (RTL), and Kurdish Sorani (RTL).
- **Website:** [https://argon-forge.pages.dev](https://argon-forge.pages.dev)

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
