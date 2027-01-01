import 'dart:io';
import 'package:path/path.dart' as p;
import 'package:path_provider/path_provider.dart';
import '../constants/app_constants.dart';

/// Manages all strictly local device directories for Scankel.
class LocalPaths {
  final Directory root;

  LocalPaths(this.root);

  Directory get pagesDir => Directory(p.join(root.path, 'pages'));
  Directory get processedDir => Directory(p.join(root.path, 'processed'));
  Directory get thumbsDir => Directory(p.join(root.path, 'thumbs'));
  Directory get signaturesDir => Directory(p.join(root.path, 'signatures'));
  Directory get exportsDir => Directory(p.join(root.path, 'exports'));
  Directory get tempDir => Directory(p.join(root.path, 'temp'));

  /// Persistent on-device OCR traineddata directory (outside cache/ so OS never evicts it).
  Directory get tessdataDir => Directory(p.join(root.path, 'tessdata'));

  File get indexFile => File(p.join(root.path, AppConstants.dbFileName));

  String originalPath(String fileName) => p.join(pagesDir.path, fileName);
  String processedPath(String fileName) => p.join(processedDir.path, fileName);
  String thumbnailPath(String fileName) => p.join(thumbsDir.path, fileName);
  String signaturePath(String fileName) => p.join(signaturesDir.path, fileName);

  Future<void> ensureCreated() async {
    await Future.wait([
      root.create(recursive: true),
      pagesDir.create(recursive: true),
      processedDir.create(recursive: true),
      thumbsDir.create(recursive: true),
      signaturesDir.create(recursive: true),
      exportsDir.create(recursive: true),
      tempDir.create(recursive: true),
      tessdataDir.create(recursive: true),
    ]);
  }

  /// Resolves the platform-appropriate application documents directory.
  static Future<LocalPaths> initDefault() async {
    final base = await getApplicationDocumentsDirectory();
    final root = Directory(p.join(base.path, AppConstants.storageRootDir));
    final paths = LocalPaths(root);
    await paths.ensureCreated();
    return paths;
  }
}
