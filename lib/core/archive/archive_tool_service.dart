import 'dart:io';

import 'archive_errors.dart';
import 'archive_models.dart';
import 'archive_tool_models.dart';
import 'seven_zip_backend.dart';

/// Standalone 7z archiving/extracting service for arbitrary user files.
///
/// It is completely isolated from Заметки.7z, notes state and Git.
class ArchiveToolService {
  ArchiveToolService({required this.backend, required this.tempRoot});

  final SevenZipBackend backend;
  final Directory tempRoot;

  Future<ArchiveCreateResult> createArchive({
    required List<FileSystemEntity> sources,
    required File outputFile,
    String? password,
  }) async {
    if (sources.isEmpty) {
      throw const ArchiveToolException(
        ArchiveToolErrorCode.emptySources,
        'Выберите файлы или папку для архивации.',
      );
    }
    if (password != null) {
      _validatePassword(password);
    }

    final sourcePaths = <String>[];
    final seenNames = <String, String>{};
    for (final source in sources) {
      final absPath = source.absolute.path;
      final type = await FileSystemEntity.type(absPath);
      if (type == FileSystemEntityType.notFound) {
        throw ArchiveToolException(
          ArchiveToolErrorCode.ioFailure,
          'Источник не найден: $absPath',
        );
      }
      final name = _baseName(absPath);
      final lower = name.toLowerCase();
      final duplicate = seenNames[lower];
      if (duplicate != null) {
        throw ArchiveToolException(
          ArchiveToolErrorCode.duplicateSourceNames,
          'Нельзя добавить два объекта с одинаковым именем в корень архива: $name',
        );
      }
      seenNames[lower] = absPath;
      sourcePaths.add(absPath);
    }

    final outputAbs = outputFile.absolute.path;
    for (final source in sources) {
      final sourceAbs = source.absolute.path;
      if (await FileSystemEntity.isDirectory(sourceAbs)) {
        final prefix = sourceAbs.endsWith(Platform.pathSeparator)
            ? sourceAbs
            : '$sourceAbs${Platform.pathSeparator}';
        if (outputAbs == sourceAbs || outputAbs.startsWith(prefix)) {
          throw const ArchiveToolException(
            ArchiveToolErrorCode.outputInsideSource,
            'Нельзя сохранять архив внутрь архивируемой папки.',
          );
        }
      } else if (outputAbs == sourceAbs) {
        throw const ArchiveToolException(
          ArchiveToolErrorCode.outputInsideSource,
          'Нельзя сохранять архив поверх исходного файла.',
        );
      }
    }

    await outputFile.parent.create(recursive: true);
    final temp = File(
      '${outputFile.parent.path}${Platform.pathSeparator}'
      '.${_baseName(outputAbs)}.tmp-${DateTime.now().microsecondsSinceEpoch}',
    );
    try {
      await backend.createArchiveFromPaths(
        sourcePaths: sourcePaths,
        outputFile: temp,
        password: password,
      );
      final report = password == null
          ? await backend.verifyPlainArchive(archive: temp)
          : await backend.verifyArchive(archive: temp, password: password);
      if (await outputFile.exists()) {
        await outputFile.delete();
      }
      await temp.rename(outputAbs);
      return ArchiveCreateResult(
        archive: outputFile,
        report: VerificationReport(
          archivePath: outputAbs,
          entryCount: report.entryCount,
          nonEmptyFileCount: report.nonEmptyFileCount,
          methods: report.methods,
        ),
      );
    } catch (_) {
      if (await temp.exists()) {
        await temp.delete();
      }
      rethrow;
    }
  }

  Future<bool> archiveNeedsPassword(File archive) {
    return backend.archiveNeedsPassword(archive: archive);
  }

  Future<ArchiveExtractionPlan> planExtraction({
    required File archive,
    required Directory destinationDir,
    String? password,
  }) async {
    final needsPassword = await backend.archiveNeedsPassword(archive: archive);
    if (needsPassword && (password == null || password.isEmpty)) {
      throw const ArchiveToolException(
        ArchiveToolErrorCode.passwordRequired,
        'Архив зашифрован — введите пароль.',
      );
    }
    final effectivePassword = needsPassword ? password : null;
    try {
      await backend.testArchive(archive: archive, password: effectivePassword);
    } on ArchiveException {
      rethrow;
    }
    final listing = await backend.inspectArchive(
      archive: archive,
      password: effectivePassword,
    );
    final conflicts = <String>[];
    for (final entry in listing.entries) {
      _validateEntryPath(entry.path);
      final target = _targetFor(destinationDir, entry.path);
      final existing = await FileSystemEntity.type(target);
      if (existing == FileSystemEntityType.notFound) {
        continue;
      }
      if (entry.isDirectory && existing == FileSystemEntityType.directory) {
        continue;
      }
      conflicts.add(entry.path);
    }
    return ArchiveExtractionPlan(
      needsPassword: needsPassword,
      entryPaths: listing.entries.map((entry) => entry.path).toList(),
      conflicts: conflicts,
    );
  }

  Future<ArchiveExtractionPlan> planExtractionWithConflictProbe({
    required File archive,
    required String? password,
    required Future<List<String>> Function(List<String> filePaths)
    findConflicts,
  }) async {
    final needsPassword = await backend.archiveNeedsPassword(archive: archive);
    if (needsPassword && (password == null || password.isEmpty)) {
      throw const ArchiveToolException(
        ArchiveToolErrorCode.passwordRequired,
        'Архив зашифрован — введите пароль.',
      );
    }
    final effectivePassword = needsPassword ? password : null;
    await backend.testArchive(archive: archive, password: effectivePassword);
    final listing = await backend.inspectArchive(
      archive: archive,
      password: effectivePassword,
    );
    for (final entry in listing.entries) {
      _validateEntryPath(entry.path);
    }
    final filePaths = listing.entries
        .where((entry) => !entry.isDirectory)
        .map((entry) => entry.path)
        .toList();
    final conflicts = await findConflicts(filePaths);
    return ArchiveExtractionPlan(
      needsPassword: needsPassword,
      entryPaths: listing.entries.map((entry) => entry.path).toList(),
      conflicts: conflicts,
    );
  }

  Future<ArchiveExtractionResult> extractArchive({
    required File archive,
    required Directory destinationDir,
    String? password,
    required ArchiveConflictPolicy policy,
  }) async {
    final plan = await planExtraction(
      archive: archive,
      destinationDir: destinationDir,
      password: password,
    );
    if (plan.hasConflicts && policy == ArchiveConflictPolicy.cancel) {
      throw const ArchiveToolException(
        ArchiveToolErrorCode.conflict,
        'Распаковка отменена из-за конфликта имён.',
      );
    }
    final needsPassword = plan.needsPassword;
    final effectivePassword = needsPassword ? password : null;

    await tempRoot.create(recursive: true);
    final tempDir = Directory(
      '${tempRoot.path}${Platform.pathSeparator}'
      'extract-${DateTime.now().microsecondsSinceEpoch}',
    );
    await tempDir.create(recursive: true);
    try {
      await backend.extractArchive(
        archive: archive,
        destination: tempDir,
        password: effectivePassword,
      );
      await destinationDir.create(recursive: true);

      final listing = await backend.inspectArchive(
        archive: archive,
        password: effectivePassword,
      );
      final sorted = listing.entries.toList()
        ..sort((a, b) {
          final byLength = a.path.length.compareTo(b.path.length);
          return byLength != 0 ? byLength : a.path.compareTo(b.path);
        });
      final written = <String>[];
      final renamed = <String, String>{};
      final overwritten = <String>[];

      for (final entry in sorted) {
        _validateEntryPath(entry.path);
        final sourcePath = _targetFor(tempDir, entry.path);
        final desiredPath = _targetFor(destinationDir, entry.path);
        if (entry.isDirectory) {
          final existingType = await FileSystemEntity.type(desiredPath);
          if (existingType == FileSystemEntityType.file ||
              existingType == FileSystemEntityType.link) {
            if (policy == ArchiveConflictPolicy.overwrite) {
              await File(desiredPath).delete();
              overwritten.add(entry.path);
            } else if (policy == ArchiveConflictPolicy.rename) {
              final renamedPath = await _uniquePath(
                desiredPath,
                isDirectory: true,
              );
              renamed[entry.path] = _relativePath(destinationDir, renamedPath);
              await Directory(renamedPath).create(recursive: true);
              continue;
            } else {
              throw const ArchiveToolException(
                ArchiveToolErrorCode.conflict,
                'Конфликт имён при распаковке.',
              );
            }
          }
          await Directory(desiredPath).create(recursive: true);
          continue;
        }

        var targetPath = desiredPath;
        final existingType = await FileSystemEntity.type(desiredPath);
        if (existingType != FileSystemEntityType.notFound) {
          if (policy == ArchiveConflictPolicy.overwrite) {
            final entity = FileSystemEntity.typeSync(desiredPath);
            if (entity == FileSystemEntityType.directory) {
              await Directory(desiredPath).delete(recursive: true);
            } else {
              await File(desiredPath).delete();
            }
            overwritten.add(entry.path);
          } else if (policy == ArchiveConflictPolicy.rename) {
            targetPath = await _uniquePath(desiredPath, isDirectory: false);
            renamed[entry.path] = _relativePath(destinationDir, targetPath);
          } else {
            throw const ArchiveToolException(
              ArchiveToolErrorCode.conflict,
              'Конфликт имён при распаковке.',
            );
          }
        }
        final sourceFile = File(sourcePath);
        if (await sourceFile.exists()) {
          await File(targetPath).parent.create(recursive: true);
          await sourceFile.copy(targetPath);
          written.add(entry.path);
        } else {
          // Some archives may contain only file metadata; keep directory layout.
          final parent = File(targetPath).parent;
          await parent.create(recursive: true);
        }
      }

      return ArchiveExtractionResult(
        destination: destinationDir,
        writtenFiles: written,
        renamed: renamed,
        overwritten: overwritten,
      );
    } finally {
      if (await tempDir.exists()) {
        await tempDir.delete(recursive: true);
      }
    }
  }

  void _validatePassword(String password) {
    if (password.isEmpty) {
      throw const ArchiveToolException(
        ArchiveToolErrorCode.invalidPassword,
        'Пароль не может быть пустым.',
      );
    }
    if (password.contains('\n') ||
        password.contains('\r') ||
        password.contains('\u0000')) {
      throw const ArchiveToolException(
        ArchiveToolErrorCode.invalidPassword,
        'Пароль не должен содержать перевод строки или NUL.',
      );
    }
  }

  void _validateEntryPath(String entryPath) {
    final normalized = entryPath.replaceAll(r'\', '/');
    if (normalized.startsWith('/') ||
        normalized == '..' ||
        normalized.startsWith('../') ||
        normalized.contains('/../') ||
        RegExp(r'^[A-Za-z]:').hasMatch(normalized)) {
      throw ArchiveToolException(
        ArchiveToolErrorCode.unsafePath,
        'Архив содержит недопустимый путь: $entryPath',
      );
    }
  }

  String _baseName(String path) {
    final normalized = path.replaceAll(r'\', '/');
    final trimmed = normalized.endsWith('/')
        ? normalized.substring(0, normalized.length - 1)
        : normalized;
    final slash = trimmed.lastIndexOf('/');
    return slash == -1 ? trimmed : trimmed.substring(slash + 1);
  }

  String _targetFor(Directory root, String archivePath) {
    final parts = archivePath
        .replaceAll(r'\', '/')
        .split('/')
        .where((part) => part.isNotEmpty);
    return [root.path, ...parts].join(Platform.pathSeparator);
  }

  String _relativePath(Directory root, String absolutePath) {
    final prefix = root.path.endsWith(Platform.pathSeparator)
        ? root.path
        : '${root.path}${Platform.pathSeparator}';
    return absolutePath.startsWith(prefix)
        ? absolutePath.substring(prefix.length)
        : absolutePath;
  }

  Future<String> _uniquePath(
    String desiredPath, {
    required bool isDirectory,
  }) async {
    final parent = File(desiredPath).parent.path;
    final name = _baseName(desiredPath);
    final dot = isDirectory ? -1 : name.lastIndexOf('.');
    final stem = dot > 0 ? name.substring(0, dot) : name;
    final ext = dot > 0 ? name.substring(dot) : '';
    var counter = 2;
    while (true) {
      final candidate = '$parent${Platform.pathSeparator}$stem ($counter)$ext';
      final type = await FileSystemEntity.type(candidate);
      if (type == FileSystemEntityType.notFound) {
        return candidate;
      }
      counter++;
    }
  }
}
