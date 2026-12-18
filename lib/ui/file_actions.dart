import 'dart:io';
import 'dart:typed_data';

import 'package:file_picker/file_picker.dart';

abstract interface class FileActions {
  Future<String?> pickFileToImport();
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
    return uri?.toString();
  }
}
