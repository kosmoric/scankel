import 'dart:io';
import 'dart:typed_data';
import 'package:argon_scanner/core/models/document_model.dart';
import 'package:argon_scanner/core/models/filter_params.dart';
import 'package:argon_scanner/core/storage/local_paths.dart';
import 'package:argon_scanner/core/storage/local_repository.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  late Directory tempDir;
  late LocalRepository repo;

  setUp(() async {
    tempDir = await Directory.systemTemp.createTemp('argon_repo_test_');
    repo = LocalRepository(LocalPaths(tempDir));
    await repo.load();
  });

  tearDown(() async {
    if (await tempDir.exists()) {
      await tempDir.delete(recursive: true);
    }
  });

  test('supports folders, OCR search, sorting, trash, and restore', () async {
    final folder = await repo.createFolder('Invoices');
    final now = DateTime.now();
    final orig = await repo.saveOriginalBytes('p1', Uint8List.fromList([1, 2, 3]));
    final proc = await repo.saveProcessedBytes('p1', Uint8List.fromList([4, 5, 6]));
    final thumb = await repo.saveThumbnailBytes('p1', Uint8List.fromList([7, 8, 9]));

    final doc = ScannedDocument(
      id: 'd1',
      title: 'Beta Receipt',
      folderId: folder.id,
      pages: [
        ScannedPage(
          id: 'p1',
          originalFile: orig,
          processedFile: proc,
          thumbnailFile: thumb,
          ocrText: 'Total Amount Due 450 USD',
          createdAt: now,
        ),
      ],
      createdAt: now,
      updatedAt: now,
    );
    await repo.upsertDocument(doc);

    // Search matches OCR text.
    expect(repo.queryDocuments(searchQuery: '450 usd').length, 1);
    expect(repo.countDocumentsInFolder(folder.id), 1);

    // Soft delete moves to trash.
    await repo.moveToTrash('d1');
    expect(repo.queryDocuments().isEmpty, isTrue);
    expect(repo.trashedCount, 1);

    // Restore brings it back.
    await repo.restoreFromTrash('d1');
    expect(repo.queryDocuments().length, 1);

    // Reload from disk verifies atomic persistence.
    final repo2 = LocalRepository(LocalPaths(tempDir));
    await repo2.load();
    expect(repo2.queryDocuments(sort: SortOption.nameAsc).first.title, 'Beta Receipt');

    // Permanent delete removes index entry & page files.
    await repo2.deletePermanently('d1');
    expect(repo2.allDocuments, isEmpty);
    expect(await File(repo2.paths.originalPath(orig)).exists(), isFalse);
  });
}
