import 'dart:io';

import 'package:file_picker/file_picker.dart';
import 'package:flutter/services.dart';

abstract interface class FileActions {
  Future<String?> pickFileToImport();
  Future<List<String>?> pickFiles();
  Future<String?> pickDirectory();
  Future<String?> saveFile({
    required String suggestedName,
    required File source,
  });
}

class PlatformFileActions implements FileActions {
  const PlatformFileActions();

  @override
  Future<String?> pickFileToImport() async {
    final picked = await FilePicker.pickFile(dialogTitle: 'Выбрать файл');
    return picked?.path;
  }

  @override
  Future<List<String>?> pickFiles() async {
    final picked = await FilePicker.pickFiles(dialogTitle: 'Выбрать файлы');
    final paths = picked
        .map((file) => file.path)
        .whereType<String>()
        .toList(growable: false);
    if (paths.isEmpty) {
      return null;
    }
    return paths;
  }

  @override
  Future<String?> pickDirectory() async {
    final uri = await FilePicker.pickDirectory(dialogTitle: 'Выбрать папку');
    if (uri == null) {
      return null;
    }
    if (uri.scheme == 'file') {
      return uri.toFilePath();
    }
    if (Platform.isAndroid) {
      const channel = MethodChannel('notes/fs');
      final materialized = await channel.invokeMethod<String>(
        'materializeDirectory',
        {'uri': uri.toString()},
      );
      return materialized;
    }
    return uri.toString();
  }

  @override
  Future<String?> saveFile({
    required String suggestedName,
    required File source,
  }) async {
    Uri? uri;
    if (FilePicker.supportsSaveFileFromStream) {
      final stream = source.openRead().map(
        (chunk) => chunk is Uint8List ? chunk : Uint8List.fromList(chunk),
      );
      uri = await FilePicker.saveFileFromStream(
        fileName: suggestedName,
        data: stream,
        dialogTitle: 'Сохранить',
      );
    } else {
      uri = await FilePicker.saveFile(
        fileName: suggestedName,
        bytes: await source.readAsBytes(),
        dialogTitle: 'Сохранить',
      );
    }
    if (uri == null) {
      return null;
    }
    return displaySavedLocation(uri);
  }
}

/// Converts a file URI to a readable local path so Cyrillic/Unicode names are
/// shown as text rather than percent-encoded (%D0%97...) in notifications.
String displaySavedLocation(Uri uri) {
  if (uri.scheme == 'file') {
    return uri.toFilePath();
  }
  return uri.toString();
}
