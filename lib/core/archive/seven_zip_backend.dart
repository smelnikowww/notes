import 'dart:io';

import 'archive_models.dart';

abstract interface class SevenZipBackend {
  Future<void> createArchive({
    required Directory sourceDir,
    required File outputFile,
    required String password,
  });

  Future<void> testArchive({required File archive, required String password});

  Future<ArchiveListing> inspectArchive({
    required File archive,
    required String password,
  });

  Future<void> extractArchive({
    required File archive,
    required Directory destination,
    required String password,
  });

  Future<VerificationReport> verifyArchive({
    required File archive,
    required String password,
  });
}
