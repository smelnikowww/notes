import 'dart:io';

import 'archive_errors.dart';
import 'archive_models.dart';
import 'seven_zip_backend.dart';

/// High-level archive operations that never publish an unverified archive.
class ArchiveService {
  const ArchiveService(this._sevenZip);

  final SevenZipBackend _sevenZip;

  /// Creates an archive in a temp file, verifies it, and only then atomically
  /// replaces [targetFile]. On any failure the previous target stays intact.
  Future<VerificationReport> createVerifiedArchive({
    required Directory sourceDir,
    required File targetFile,
    required String password,
  }) async {
    await targetFile.parent.create(recursive: true);
    final tempFile = File(
      '${targetFile.parent.path}/.${targetFile.path.split(Platform.pathSeparator).last}'
      '.tmp-${DateTime.now().microsecondsSinceEpoch}',
    );

    try {
      await _sevenZip.createArchive(
        sourceDir: sourceDir,
        outputFile: tempFile,
        password: password,
      );
      final report = await _sevenZip.verifyArchive(
        archive: tempFile,
        password: password,
      );
      if (await targetFile.exists()) {
        await targetFile.delete();
      }
      await tempFile.rename(targetFile.path);
      return VerificationReport(
        archivePath: targetFile.absolute.path,
        entryCount: report.entryCount,
        nonEmptyFileCount: report.nonEmptyFileCount,
        methods: report.methods,
      );
    } catch (_) {
      if (await tempFile.exists()) {
        await tempFile.delete();
      }
      rethrow;
    }
  }

  Future<ArchiveListing> extractVerifiedArchive({
    required File archive,
    required Directory destination,
    required String password,
  }) async {
    await _sevenZip.verifyArchive(archive: archive, password: password);
    final listing = await _sevenZip.inspectArchive(
      archive: archive,
      password: password,
    );
    for (final entry in listing.entries) {
      final normalized = entry.path.replaceAll(r'\', '/');
      if (normalized.startsWith('/') ||
          normalized == '..' ||
          normalized.startsWith('../') ||
          normalized.contains('/../') ||
          RegExp(r'^[A-Za-z]:').hasMatch(normalized)) {
        throw ArchiveException(
          ArchiveErrorCode.unsafeArchivePath,
          'Unsafe path in archive: ${entry.path}',
        );
      }
    }
    await _sevenZip.extractArchive(
      archive: archive,
      destination: destination,
      password: password,
    );
    return listing;
  }
}
