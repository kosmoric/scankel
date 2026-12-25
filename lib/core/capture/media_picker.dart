import 'dart:io';
import 'package:file_picker/file_picker.dart';
import 'package:image_picker/image_picker.dart';
import '../constants/app_constants.dart';

/// Unified image picker:
/// - **Android:** Uses the native System Photo Picker (`image_picker`) so users
///   see Photos / Collections directly instead of DocumentsUI "Recent files".
/// - **Desktop (Windows / Linux):** Uses `file_picker` restricted to image files.
///
/// PDF picking and combined file+PDF picking continue to use `FilePicker`.
class MediaPicker {
  MediaPicker._();

  static final ImagePicker _androidPicker = ImagePicker();

  static Future<List<File>> pickImages({bool multiple = true}) async {
    if (Platform.isAndroid) {
      if (multiple) {
        final picked = await _androidPicker.pickMultiImage();
        return picked.map((x) => File(x.path)).toList();
      } else {
        final picked = await _androidPicker.pickImage(
          source: ImageSource.gallery,
        );
        return picked != null ? [File(picked.path)] : const [];
      }
    }

    if (multiple) {
      final files = await FilePicker.pickFiles(
        type: FileType.custom,
        allowedExtensions: AppConstants.supportedImageExtensions,
      );
      return files
          .map((f) => f.path)
          .whereType<String>()
          .map(File.new)
          .toList();
    } else {
      final picked = await FilePicker.pickFile(
        type: FileType.custom,
        allowedExtensions: AppConstants.supportedImageExtensions,
      );
      final path = picked?.path;
      return path != null ? [File(path)] : const [];
    }
  }

  static Future<File?> pickSingleImage() async {
    final list = await pickImages(multiple: false);
    return list.isNotEmpty ? list.first : null;
  }
}
