import 'dart:io';

import '../state/atomic_file.dart';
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
    String? rootFolderName,
  }) async {
    await targetFile.parent.create(recursive: true);
    final tempFile = File(
      '${targetFile.parent.path}/.${targetFile.path.split(Platform.pathSeparator).last}'
      '.tmp-${DateTime.now().microsecondsSinceEpoch}',
    );
    Directory? stagingRoot;
    try {
      Directory archiveSource = sourceDir;
      if (rootFolderName != null && rootFolderName.isNotEmpty) {
        if (rootFolderName.contains('/') ||
            rootFolderName.contains(r'\') ||
            rootFolderName == '.' ||
            rootFolderName == '..') {
          throw ArchiveException(
            ArchiveErrorCode.unsafeArchivePath,
            'Invalid archive root folder name: $rootFolderName',
          );
        }
        stagingRoot = Directory(
          '${targetFile.parent.path}/.stage-${DateTime.now().microsecondsSinceEpoch}',
        );
        await stagingRoot.create(recursive: true);
        final linkPath =
            '${stagingRoot.path}${Platform.pathSeparator}$rootFolderName';
        try {
          await Link(linkPath).create(sourceDir.absolute.path);
        } on FileSystemException {
          await _mirrorForArchive(sourceDir, Directory(linkPath));
        }
        archiveSource = stagingRoot;
      }
      await _sevenZip.createArchive(
        sourceDir: archiveSource,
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
      if (stagingRoot != null && await stagingRoot.exists()) {
        await stagingRoot.delete(recursive: true);
      }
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
      if (stagingRoot != null && await stagingRoot.exists()) {
        await stagingRoot.delete(recursive: true);
      }
      rethrow;
    }
  }

  Future<ArchiveListing> extractVerifiedArchive({
    required File archive,
    required Directory destination,
    required String password,
    String? expectedRootFolder,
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

    if (expectedRootFolder == null || expectedRootFolder.isEmpty) {
      await _sevenZip.extractArchive(
        archive: archive,
        destination: destination,
        password: password,
      );
      return listing;
    }

    await destination.parent.create(recursive: true);
    final rawDir = Directory(
      '${destination.parent.path}${Platform.pathSeparator}.extract-${DateTime.now().microsecondsSinceEpoch}-$pid',
    );
    if (await rawDir.exists()) {
      await rawDir.delete(recursive: true);
    }
    try {
      await _sevenZip.extractArchive(
        archive: archive,
        destination: rawDir,
        password: password,
      );
      final rootEntries = <String>[];
      final outsideEntries = <String>[];
      for (final entry in listing.entries) {
        final normalized = entry.path.replaceAll(r'\', '/');
        final trimmed = normalized.endsWith('/')
            ? normalized.substring(0, normalized.length - 1)
            : normalized;
        if (trimmed == expectedRootFolder ||
            trimmed.startsWith('$expectedRootFolder/')) {
          rootEntries.add(trimmed);
        } else if (trimmed.isNotEmpty) {
          outsideEntries.add(trimmed);
        }
      }
      if (rootEntries.isNotEmpty && outsideEntries.isNotEmpty) {
        throw const ArchiveException(
          ArchiveErrorCode.invalidArchive,
          'Archive contains both wrapped and flat entries.',
        );
      }
      final sourceDir = rootEntries.isNotEmpty
          ? Directory(
              '${rawDir.path}${Platform.pathSeparator}$expectedRootFolder',
            )
          : rawDir;
      if (rootEntries.isNotEmpty && !await sourceDir.exists()) {
        throw const ArchiveException(
          ArchiveErrorCode.invalidArchive,
          'Archive root folder is missing after extraction.',
        );
      }
      if (await destination.exists()) {
        await destination.delete(recursive: true);
      }
      await sourceDir.rename(destination.path);
      return listing;
    } finally {
      if (await rawDir.exists()) {
        await rawDir.delete(recursive: true);
      }
    }
  }

  Future<void> _mirrorForArchive(Directory source, Directory target) async {
    await target.create(recursive: true);
    await for (final entity in source.list(followLinks: false)) {
      final name = entity.path.split(Platform.pathSeparator).last;
      final targetPath = '${target.path}${Platform.pathSeparator}$name';
      if (entity is Directory) {
        await _mirrorForArchive(entity, Directory(targetPath));
      } else if (entity is File) {
        await AtomicFile.copy(entity, File(targetPath));
      } else if (entity is Link) {
        final linked = await entity.resolveSymbolicLinks();
        final type = await FileSystemEntity.type(linked);
        if (type == FileSystemEntityType.directory) {
          await _mirrorForArchive(Directory(linked), Directory(targetPath));
        } else if (type == FileSystemEntityType.file) {
          await AtomicFile.copy(File(linked), File(targetPath));
        }
      }
    }
  }
}
