import 'dart:io';

import 'archive_models.dart';

enum ArchiveConflictPolicy { overwrite, rename, cancel }

enum ArchiveToolErrorCode {
  emptySources,
  duplicateSourceNames,
  outputInsideSource,
  invalidPassword,
  passwordRequired,
  unsafePath,
  conflict,
  ioFailure,
}

class ArchiveToolException implements Exception {
  const ArchiveToolException(this.code, this.message, {this.cause});

  final ArchiveToolErrorCode code;
  final String message;
  final Object? cause;

  @override
  String toString() => 'ArchiveToolException(${code.name}): $message';
}

class ArchiveCreateResult {
  const ArchiveCreateResult({required this.archive, required this.report});

  final File archive;
  final VerificationReport report;
}

class ArchiveExtractionPlan {
  const ArchiveExtractionPlan({
    required this.needsPassword,
    required this.entryPaths,
    required this.conflicts,
  });

  final bool needsPassword;
  final List<String> entryPaths;
  final List<String> conflicts;

  bool get hasConflicts => conflicts.isNotEmpty;
}

class ArchiveExtractionResult {
  const ArchiveExtractionResult({
    required this.destination,
    required this.writtenFiles,
    required this.renamed,
    required this.overwritten,
  });

  final Directory destination;
  final List<String> writtenFiles;
  final Map<String, String> renamed;
  final List<String> overwritten;
}
