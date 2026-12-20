import 'dart:io';

import 'package:android_file_picker/android_file_picker.dart';
import 'package:file_picker/file_picker.dart';
import 'package:flutter/services.dart';

class PickedDirectory {
  const PickedDirectory({this.path, this.safUri, required this.displayName});

  final String? path;
  final String? safUri;
  final String displayName;

  bool get isSaf => safUri != null;
}

abstract interface class FileActions {
  Future<String?> pickFileToImport();
  Future<List<String>?> pickFiles();
  Future<String?> pickDirectory();
  Future<PickedDirectory?> pickDirectoryForExtraction();
  Future<String?> saveFile({
    required String suggestedName,
    required File source,
  });
  Future<void> openLocalFile({required File file, required String mimeType});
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
  Future<PickedDirectory?> pickDirectoryForExtraction() async {
    if (Platform.isAndroid) {
      final uri = await FilePicker.pickDirectory(
        dialogTitle: 'Выбрать папку',
        androidOptions: const FilePickerAndroidOptions(
          safOptions: AndroidSAFOptions(
            grant: AndroidSAFGrant.lifetime,
            accessMode: AndroidSAFAccessMode.readWrite,
            persistGrant: true,
          ),
        ),
      );
      if (uri == null) {
        return null;
      }
      final raw = uri.toString();
      var displayName = 'Выбранная папка';
      try {
        final decoded = Uri.decodeComponent(raw);
        final slash = decoded.lastIndexOf('/');
        final candidate = slash == -1 ? decoded : decoded.substring(slash + 1);
        final colon = candidate.lastIndexOf(':');
        final clean = colon == -1 ? candidate : candidate.substring(colon + 1);
        if (clean.isNotEmpty) {
          displayName = clean;
        }
      } catch (_) {}
      return PickedDirectory(safUri: raw, displayName: displayName);
    }
    final path = await pickDirectory();
    if (path == null || path.isEmpty) {
      return null;
    }
    final parts = path.replaceAll(r'\', '/').split('/');
    return PickedDirectory(
      path: path,
      displayName: parts.where((p) => p.isNotEmpty).lastOrNull ?? path,
    );
  }

  @override
  Future<void> openLocalFile({
    required File file,
    required String mimeType,
  }) async {
    if (!await file.exists()) {
      throw FileSystemException('Файл не найден', file.path);
    }
    if (Platform.isAndroid) {
      const channel = MethodChannel('notes/fs');
      try {
        await channel.invokeMethod<dynamic>('openFile', {
          'path': file.path,
          'mimeType': mimeType,
        });
      } on PlatformException catch (error) {
        throw Exception(error.message ?? 'Не удалось открыть файл');
      }
      return;
    }
    final String command;
    final List<String> args;
    if (Platform.isLinux) {
      command = 'xdg-open';
      args = [file.path];
    } else if (Platform.isMacOS) {
      command = 'open';
      args = [file.path];
    } else if (Platform.isWindows) {
      command = 'cmd';
      args = ['/c', 'start', '', file.path];
    } else {
      throw UnsupportedError('Открытие файлов не поддержано на этой ОС');
    }
    try {
      await Process.start(command, args, mode: ProcessStartMode.detached);
    } on ProcessException catch (error) {
      throw Exception('Не удалось открыть файл: ${error.message}');
    }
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
    return displaySavedLocation(uri, suggestedName: suggestedName);
  }
}

/// Converts a file URI to a readable local path so Cyrillic/Unicode names are
/// shown as text rather than percent-encoded (%D0%97...) in notifications.
String displaySavedLocation(Uri uri, {String? suggestedName}) {
  if (uri.scheme == 'file') {
    return uri.toFilePath();
  }
  if (suggestedName != null && suggestedName.isNotEmpty) {
    return suggestedName;
  }
  try {
    return Uri.decodeComponent(uri.toString());
  } catch (_) {
    return uri.toString();
  }
}
