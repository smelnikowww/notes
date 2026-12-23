import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';
import 'dart:math';

import 'package:crypto/crypto.dart';

import '../archive/archive_layout.dart';
import '../archive/archive_models.dart';
import '../archive/archive_service.dart';
import '../archive/archive_errors.dart';
import 'atomic_file.dart';
import 'attachment_names.dart';
import 'book_meta.dart';
import 'config.dart';
import 'default_readme.dart';
import 'note_name.dart';
import 'note_path.dart';

enum WorkspaceErrorCode {
  readmeMissing,
  configMissing,
  noteNotFound,
  noteAlreadyExists,
  invalidNoteName,
  invalidFolderName,
  folderNotFound,
  folderAlreadyExists,
  attachmentNotFound,
  attachmentExists,
  attachmentSourceNotFound,
  bookNotFound,
  invalidBookFormat,
  invalidConfig,
  ioFailure,
}

class WorkspaceException implements Exception {
  const WorkspaceException(this.code, this.message, {this.cause});

  final WorkspaceErrorCode code;
  final String message;
  final Object? cause;

  @override
  String toString() => 'WorkspaceException(${code.name}): $message';
}

/// Local notes workspace that mirrors the archive layout on disk.
///
/// The directory contains README.md, config.json, *.txt notes and Вложения/.
class NotesWorkspace {
  NotesWorkspace._(this.root, this._config, this._readme, this._notes);

  final Directory root;
  NotesConfig _config;
  String _readme;
  final Map<String, String> _notes;

  NotesConfig get config => _config;
  String get readme => _readme;
  List<String> get orderedNotes => List.unmodifiable(_config.order);
  List<String> get orderedFolders => List.unmodifiable(_config.folders);
  List<String> get orderedItems => List.unmodifiable(_config.items);
  List<String> get folders => orderedFolders;
  List<String> get noteNames => List.unmodifiable(_notes.keys);
  Map<String, String> get noteContents => Map.unmodifiable(_notes);

  File get _configFile => File('${root.path}/${ArchiveLayout.configFileName}');
  Directory get _attachmentsDir =>
      Directory('${root.path}/${ArchiveLayout.attachmentsDirName}');
  Directory get _booksDir =>
      Directory('${root.path}/${ArchiveLayout.booksDirName}');

  static Future<NotesWorkspace> createEmpty(
    Directory root, {
    String readme = defaultArchiveReadme,
  }) async {
    await root.create(recursive: true);
    await AtomicFile.writeString(
      File('${root.path}/${ArchiveLayout.readmeFileName}'),
      readme,
    );
    final config = NotesConfig.empty();
    await AtomicFile.writeString(
      File('${root.path}/${ArchiveLayout.configFileName}'),
      config.toPrettyJson(),
    );
    return NotesWorkspace._(root, config, readme, {});
  }

  static Future<NotesWorkspace> load(
    Directory root, {
    bool createIfMissing = false,
  }) async {
    if (!await root.exists()) {
      if (createIfMissing) {
        return createEmpty(root);
      }
      throw WorkspaceException(
        WorkspaceErrorCode.ioFailure,
        'Каталог состояния не существует: ${root.path}',
      );
    }

    final readmeFile = File('${root.path}/${ArchiveLayout.readmeFileName}');
    final configFile = File('${root.path}/${ArchiveLayout.configFileName}');
    final readmeType = await FileSystemEntity.type(readmeFile.path);
    if (readmeType == FileSystemEntityType.directory) {
      throw const WorkspaceException(
        WorkspaceErrorCode.ioFailure,
        'README.md должен быть файлом, а не каталогом.',
      );
    }
    if (readmeType == FileSystemEntityType.notFound) {
      await AtomicFile.writeString(readmeFile, defaultArchiveReadme);
    } else {
      final readmeBytes = await readmeFile.readAsBytes();
      final currentReadme = utf8.decode(readmeBytes, allowMalformed: true);
      if (currentReadme != defaultArchiveReadme) {
        await AtomicFile.writeString(readmeFile, defaultArchiveReadme);
      }
    }
    if (!await configFile.exists()) {
      if (createIfMissing) {
        await AtomicFile.writeString(
          configFile,
          NotesConfig.empty().toPrettyJson(),
        );
      } else {
        throw const WorkspaceException(
          WorkspaceErrorCode.configMissing,
          'В архиве отсутствует config.json.',
        );
      }
    }

    const readme = defaultArchiveReadme;
    var config = NotesConfig.empty();
    try {
      config = NotesConfig.parse(await configFile.readAsString());
    } on ConfigException catch (error) {
      throw WorkspaceException(
        WorkspaceErrorCode.invalidConfig,
        error.message,
        cause: error,
      );
    }

    // Legacy note folders named `Книги` are migrated to a free name so the
    // reserved top-level books directory can be used safely.
    final possibleBooksDir = Directory(
      '${root.path}${Platform.pathSeparator}${ArchiveLayout.booksDirName}',
    );
    if (await possibleBooksDir.exists()) {
      bool hasLegacyNoteContent(Directory dir) {
        for (final entity in dir.listSync(
          recursive: true,
          followLinks: false,
        )) {
          if (entity is Directory) return true;
          if (entity is File) {
            final name = entity.path
                .split(Platform.pathSeparator)
                .last
                .toLowerCase();
            if (name.endsWith(NoteName.extension)) return true;
          }
        }
        return false;
      }

      if (hasLegacyNoteContent(possibleBooksDir)) {
        if (config.books.isNotEmpty) {
          throw const WorkspaceException(
            WorkspaceErrorCode.invalidConfig,
            'Папка Книги содержит и заметки, и книги. Переименуйте папку заметок вручную.',
          );
        }
        var migratedName = 'Книги-заметки';
        var counter = 2;
        while (await Directory(
          '${root.path}${Platform.pathSeparator}$migratedName',
        ).exists()) {
          migratedName = 'Книги-заметки (${counter++})';
        }
        await possibleBooksDir.rename(
          '${root.path}${Platform.pathSeparator}$migratedName',
        );
        String replaceBooksPrefix(String value) {
          final lower = value.toLowerCase();
          if (lower == 'книги') return migratedName;
          if (lower.startsWith('книги/')) {
            return '$migratedName${value.substring('книги'.length)}';
          }
          return value;
        }

        final migratedAttachments = <String, AttachmentMeta>{
          for (final entry in config.attachments.entries)
            entry.key: entry.value.copyWith(
              note: replaceBooksPrefix(entry.value.note),
            ),
        };
        config = config.copyWith(
          order: config.order.map(replaceBooksPrefix).toList(),
          folders: config.folders.map(replaceBooksPrefix).toList(),
          items: config.items.map(replaceBooksPrefix).toList(),
          attachments: migratedAttachments,
        );
        await AtomicFile.writeString(configFile, config.toPrettyJson());
      }
    }

    // Discover notes and folders recursively and reject duplicates / invalid names.
    final notes = <String, String>{};
    final lowerNames = <String, String>{};
    final discoveredFolders = <String>{};

    Future<void> scan(Directory dir, String relFolder) async {
      final entities = dir.listSync(followLinks: false)
        ..sort((a, b) {
          final an = a.path.split(Platform.pathSeparator).last.toLowerCase();
          final bn = b.path.split(Platform.pathSeparator).last.toLowerCase();
          return an.compareTo(bn);
        });
      for (final entity in entities) {
        final name = entity.path.split(Platform.pathSeparator).last;
        if (entity is Directory) {
          if (relFolder.isEmpty &&
              (name.toLowerCase() ==
                      ArchiveLayout.attachmentsDirName.toLowerCase() ||
                  name.toLowerCase() ==
                      ArchiveLayout.booksDirName.toLowerCase())) {
            continue;
          }
          final folderPath = NotePath.join(relFolder, name);
          final error = NotePath.validateFolderPath(folderPath);
          if (error != null) {
            throw WorkspaceException(
              WorkspaceErrorCode.invalidFolderName,
              error,
            );
          }
          discoveredFolders.add(folderPath);
          await scan(entity, folderPath);
        } else if (entity is File) {
          if (!name.endsWith(NoteName.extension)) {
            continue;
          }
          final notePath = NotePath.join(relFolder, name);
          final error = NotePath.validateNotePath(notePath);
          if (error != null) {
            throw WorkspaceException(WorkspaceErrorCode.invalidNoteName, error);
          }
          final lower = notePath.toLowerCase();
          final duplicate = lowerNames[lower];
          if (duplicate != null) {
            throw WorkspaceException(
              WorkspaceErrorCode.noteAlreadyExists,
              'Заметки с одинаковыми именами недопустимы: $duplicate и $notePath',
            );
          }
          lowerNames[lower] = notePath;
          notes[notePath] = await entity.readAsString();
        }
      }
    }

    await scan(root, '');

    // Reconcile order: keep existing entries in configured order, append
    // newly discovered notes at the end, drop entries for missing files.
    final reconciledOrder = <String>[];
    final seen = <String>{};
    for (final name in config.order) {
      if (notes.containsKey(name) && seen.add(name.toLowerCase())) {
        reconciledOrder.add(name);
      }
    }
    final remaining =
        notes.keys.where((name) => !seen.contains(name.toLowerCase())).toList()
          ..sort((a, b) => a.toLowerCase().compareTo(b.toLowerCase()));
    reconciledOrder.addAll(remaining);

    // Reconcile folders: keep configured existing folders first, then add
    // discovered folders so empty directories are preserved in config.json.
    final reconciledFolders = <String>[];
    final seenFolders = <String>{};
    for (final folder in config.folders) {
      if (discoveredFolders.contains(folder) &&
          seenFolders.add(folder.toLowerCase())) {
        reconciledFolders.add(folder);
      }
    }
    final sortedFolders = discoveredFolders.toList()
      ..sort((a, b) => a.toLowerCase().compareTo(b.toLowerCase()));
    for (final folder in sortedFolders) {
      if (seenFolders.add(folder.toLowerCase())) {
        reconciledFolders.add(folder);
      }
    }

    // Validate attachment metadata references and safe storage extension.
    for (final meta in config.attachments.values.toList()) {
      final noteError = NotePath.validateNotePath(meta.note);
      if (noteError != null) {
        throw WorkspaceException(
          WorkspaceErrorCode.invalidConfig,
          'Вложение "${meta.id}" ссылается на недопустимый путь заметки: ${meta.note} ($noteError)',
        );
      }
      final ext = AttachmentNames.storageExtension(meta.name, meta.ext);
      if (ext != meta.ext) {
        // Normalize legacy/manual extension in the stored configuration.
        config.attachments[meta.id] = meta.copyWith(ext: ext);
      }
    }

    // Reconcile unified item order: notes and folders can interleave.
    final reconciledItems = <String>[];
    final seenItems = <String>{};
    bool isKnownItem(String item) =>
        notes.containsKey(item) || discoveredFolders.contains(item);
    for (final item in config.items) {
      if (isKnownItem(item) && seenItems.add(item.toLowerCase())) {
        reconciledItems.add(item);
      }
    }
    for (final note in reconciledOrder) {
      if (seenItems.add(note.toLowerCase())) {
        reconciledItems.add(note);
      }
    }
    for (final folder in reconciledFolders) {
      if (seenItems.add(folder.toLowerCase())) {
        reconciledItems.add(folder);
      }
    }

    return NotesWorkspace._(
      root,
      config.copyWith(
        order: reconciledOrder,
        folders: reconciledFolders,
        items: reconciledItems,
      ),
      readme,
      notes,
    );
  }

  String readNote(String name) {
    final content = _notes[name];
    if (content == null) {
      throw WorkspaceException(
        WorkspaceErrorCode.noteNotFound,
        'Заметка не найдена: $name',
      );
    }
    return content;
  }

  File _fileForNote(String notePath) {
    return File(
      '${root.path}${Platform.pathSeparator}${NotePath.toOsPath(notePath)}',
    );
  }

  Directory _dirForFolder(String folderPath) {
    return Directory(
      '${root.path}${Platform.pathSeparator}${NotePath.toOsPath(folderPath)}',
    );
  }

  Future<void> createNote(
    String title, {
    String content = '',
    String folder = '',
  }) async {
    final name = NoteName.normalize(title);
    final error = NoteName.validate(name);
    if (error != null) {
      throw WorkspaceException(WorkspaceErrorCode.invalidNoteName, error);
    }
    if (folder.isNotEmpty) {
      final folderError = NotePath.validateFolderPath(folder);
      if (folderError != null) {
        throw WorkspaceException(
          WorkspaceErrorCode.invalidFolderName,
          folderError,
        );
      }
      await _requireFolder(folder);
    }
    final notePath = NotePath.join(folder, name);
    final pathError = NotePath.validateNotePath(notePath);
    if (pathError != null) {
      throw WorkspaceException(WorkspaceErrorCode.invalidNoteName, pathError);
    }
    _ensureUniqueNotePath(notePath);
    await AtomicFile.writeString(_fileForNote(notePath), content);
    _notes[notePath] = content;
    _config = _config.copyWith(
      order: [..._config.order, notePath],
      items: [..._config.items, notePath],
    );
    await _persistConfig();
  }

  Future<void> saveNote(String name, String content) async {
    _requireNote(name);
    await AtomicFile.writeString(_fileForNote(name), content);
    _notes[name] = content;
  }

  Future<void> createFolder(String folderPath) async {
    final error = NotePath.validateFolderPath(folderPath);
    if (error != null) {
      throw WorkspaceException(WorkspaceErrorCode.invalidFolderName, error);
    }
    if (folderPath.isEmpty) {
      throw const WorkspaceException(
        WorkspaceErrorCode.invalidFolderName,
        'Имя папки не может быть пустым.',
      );
    }
    for (final existing in _config.folders) {
      if (NotePath.samePath(existing, folderPath)) {
        throw WorkspaceException(
          WorkspaceErrorCode.folderAlreadyExists,
          'Папка уже существует: $folderPath',
        );
      }
    }
    final createParts = folderPath.split('/');
    for (var i = 1; i < createParts.length; i++) {
      final ancestor = createParts.take(i).join('/');
      for (final existing in _config.folders) {
        if (NotePath.samePath(existing, ancestor) && existing != ancestor) {
          throw WorkspaceException(
            WorkspaceErrorCode.folderAlreadyExists,
            'Папка уже существует с другим регистром: $existing',
          );
        }
      }
    }
    final existingType = await FileSystemEntity.type(
      _dirForFolder(folderPath).path,
    );
    if (existingType != FileSystemEntityType.notFound) {
      throw WorkspaceException(
        WorkspaceErrorCode.folderAlreadyExists,
        'Папка уже существует: $folderPath',
      );
    }
    // Ensure no ancestor path is occupied by a note file.
    final parts = folderPath.split('/');
    for (var i = 1; i <= parts.length; i++) {
      final ancestor = parts.take(i).join('/');
      if (_notes.keys.any(
        (note) => note.toLowerCase() == ancestor.toLowerCase(),
      )) {
        throw WorkspaceException(
          WorkspaceErrorCode.folderAlreadyExists,
          'Путь занят заметкой: $ancestor',
        );
      }
    }
    try {
      await _dirForFolder(folderPath).create(recursive: true);
    } on FileSystemException catch (error) {
      throw WorkspaceException(
        WorkspaceErrorCode.ioFailure,
        'Не удалось создать папку: $folderPath',
        cause: error,
      );
    }
    final updatedFolders = List<String>.from(_config.folders);
    final updatedItems = List<String>.from(_config.items);
    final seen = updatedFolders.map((f) => f.toLowerCase()).toSet();
    final seenItems = updatedItems.map((f) => f.toLowerCase()).toSet();
    var current = '';
    for (final part in parts) {
      current = NotePath.join(current, part);
      if (seen.add(current.toLowerCase())) {
        updatedFolders.add(current);
        if (seenItems.add(current.toLowerCase())) {
          updatedItems.add(current);
        }
      }
    }
    _config = _config.copyWith(folders: updatedFolders, items: updatedItems);
    await _persistConfig();
  }

  Future<void> renameFolder(String oldPath, String newName) async {
    final oldError = NotePath.validateFolderPath(oldPath);
    if (oldError != null) {
      throw WorkspaceException(WorkspaceErrorCode.invalidFolderName, oldError);
    }
    if (oldPath.isEmpty) {
      throw const WorkspaceException(
        WorkspaceErrorCode.invalidFolderName,
        'Нельзя переименовать корень.',
      );
    }
    await _requireFolder(oldPath);
    if (newName.isEmpty || newName.contains('/') || newName.contains(r'\')) {
      throw const WorkspaceException(
        WorkspaceErrorCode.invalidFolderName,
        'Имя папки не должно содержать разделители пути.',
      );
    }
    final segmentError = NoteName.validateFolderSegment(newName);
    if (segmentError != null) {
      throw WorkspaceException(
        WorkspaceErrorCode.invalidFolderName,
        segmentError,
      );
    }
    final newPath = NotePath.join(NotePath.parent(oldPath), newName);
    final pathError = NotePath.validateFolderPath(newPath);
    if (pathError != null) {
      throw WorkspaceException(WorkspaceErrorCode.invalidFolderName, pathError);
    }
    if (newPath == oldPath) {
      return;
    }
    final count = _config.folders.length;
    for (var i = 0; i < count; i++) {
      final folder = _config.folders[i];
      if (folder == oldPath || NotePath.isUnderFolder(folder, oldPath)) {
        final candidate = NotePath.replaceFolderPrefix(
          folder,
          oldPath,
          newPath,
        );
        if (candidate.toLowerCase() != folder.toLowerCase()) {
          _ensureUniqueFolderPath(candidate, ignore: folder);
        }
      }
    }
    final oldDir = _dirForFolder(oldPath);
    final newDir = _dirForFolder(newPath);
    if (await newDir.exists() && newPath != oldPath) {
      throw WorkspaceException(
        WorkspaceErrorCode.folderAlreadyExists,
        'Папка уже существует: $newPath',
      );
    }
    try {
      await oldDir.rename(newDir.path);
    } on FileSystemException {
      final temp = Directory(
        '${root.path}${Platform.pathSeparator}.rename-folder-$pid-${DateTime.now().microsecondsSinceEpoch}.tmp',
      );
      await oldDir.rename(temp.path);
      await temp.rename(newDir.path);
    }
    final updatedNotes = <String, String>{};
    for (final entry in _notes.entries) {
      updatedNotes[NotePath.replaceFolderPrefix(entry.key, oldPath, newPath)] =
          entry.value;
    }
    _notes
      ..clear()
      ..addAll(updatedNotes);
    final newOrder = _config.order
        .map((item) => NotePath.replaceFolderPrefix(item, oldPath, newPath))
        .toList();
    final updatedAttachments = <String, AttachmentMeta>{
      for (final entry in _config.attachments.entries)
        entry.key:
            entry.value.note == oldPath ||
                NotePath.isUnderFolder(entry.value.note, oldPath)
            ? entry.value.copyWith(
                note: NotePath.replaceFolderPrefix(
                  entry.value.note,
                  oldPath,
                  newPath,
                ),
              )
            : entry.value,
    };
    final updatedFolders = _config.folders
        .map((item) => NotePath.replaceFolderPrefix(item, oldPath, newPath))
        .toList();
    final updatedItems = _config.items
        .map((item) => NotePath.replaceFolderPrefix(item, oldPath, newPath))
        .toList();
    _config = _config.copyWith(
      order: newOrder,
      attachments: updatedAttachments,
      folders: updatedFolders,
      items: updatedItems,
    );
    await _persistConfig();
  }

  Future<void> deleteFolder(String folderPath) async {
    final error = NotePath.validateFolderPath(folderPath);
    if (error != null) {
      throw WorkspaceException(WorkspaceErrorCode.invalidFolderName, error);
    }
    if (folderPath.isEmpty) {
      throw const WorkspaceException(
        WorkspaceErrorCode.invalidFolderName,
        'Нельзя удалить корень.',
      );
    }
    await _requireFolder(folderPath);
    final affectedNotes = _notes.keys
        .where((note) => NotePath.isUnderFolder(note, folderPath))
        .toList();
    final removedAttachmentIds = <String>[];
    for (final id in _config.attachments.keys.toList()) {
      final meta = _config.attachments[id]!;
      if (affectedNotes.contains(meta.note)) {
        removedAttachmentIds.add(id);
      }
    }
    for (final id in removedAttachmentIds) {
      final meta = _config.attachments[id]!;
      final file = await attachmentFileFor(meta);
      if (await file.exists()) {
        await file.delete();
      }
    }
    final dir = _dirForFolder(folderPath);
    if (await dir.exists()) {
      await dir.delete(recursive: true);
    }
    for (final note in affectedNotes) {
      _notes.remove(note);
    }
    final updatedAttachments = Map<String, AttachmentMeta>.from(
      _config.attachments,
    )..removeWhere((id, _) => removedAttachmentIds.contains(id));
    final updatedOrder = _config.order
        .where((note) => !affectedNotes.contains(note))
        .toList();
    final updatedFolders = _config.folders
        .where(
          (folder) =>
              folder != folderPath &&
              !NotePath.isUnderFolder(folder, folderPath),
        )
        .toList();
    final updatedItems = _config.items
        .where(
          (item) =>
              item != folderPath && !NotePath.isUnderFolder(item, folderPath),
        )
        .toList();
    _config = _config.copyWith(
      order: updatedOrder,
      attachments: updatedAttachments,
      folders: updatedFolders,
      items: updatedItems,
    );
    await _persistConfig();
  }

  Future<void> moveNote(String notePath, String targetFolder) async {
    _requireNote(notePath);
    if (targetFolder.isNotEmpty) {
      final error = NotePath.validateFolderPath(targetFolder);
      if (error != null) {
        throw WorkspaceException(WorkspaceErrorCode.invalidFolderName, error);
      }
      await _requireFolder(targetFolder);
    }
    final newPath = NotePath.join(targetFolder, NotePath.baseName(notePath));
    final pathError = NotePath.validateNotePath(newPath);
    if (pathError != null) {
      throw WorkspaceException(WorkspaceErrorCode.invalidNoteName, pathError);
    }
    if (newPath == notePath) {
      return;
    }
    _ensureUniqueNotePath(newPath, ignore: notePath);
    await _renameNoteFile(notePath, newPath);
    final content = _notes.remove(notePath)!;
    _notes[newPath] = content;
    final newOrder = _config.order
        .map((item) => item == notePath ? newPath : item)
        .toList();
    final updatedAttachments = <String, AttachmentMeta>{
      for (final entry in _config.attachments.entries)
        entry.key: entry.value.note == notePath
            ? entry.value.copyWith(note: newPath)
            : entry.value,
    };
    final updatedItems = _config.items
        .map((item) => item == notePath ? newPath : item)
        .toList();
    _config = _config.copyWith(
      order: newOrder,
      attachments: updatedAttachments,
      items: updatedItems,
    );
    await _persistConfig();
  }

  Future<void> renameNote(String oldName, String newTitle) async {
    _requireNote(oldName);
    final newName = NoteName.normalize(newTitle);
    final error = NoteName.validate(newName);
    if (error != null) {
      throw WorkspaceException(WorkspaceErrorCode.invalidNoteName, error);
    }
    final newPath = NotePath.join(NotePath.parent(oldName), newName);
    if (newPath == oldName) {
      return;
    }
    final pathError = NotePath.validateNotePath(newPath);
    if (pathError != null) {
      throw WorkspaceException(WorkspaceErrorCode.invalidNoteName, pathError);
    }
    _ensureUniqueNotePath(newPath, ignore: oldName);
    await _renameNoteFile(oldName, newPath);
    final content = _notes.remove(oldName)!;
    _notes[newPath] = content;
    final newOrder = _config.order
        .map((name) => name == oldName ? newPath : name)
        .toList();
    final updatedAttachments = <String, AttachmentMeta>{
      for (final entry in _config.attachments.entries)
        entry.key: entry.value.note == oldName
            ? entry.value.copyWith(note: newPath)
            : entry.value,
    };
    final updatedItems = _config.items
        .map((item) => item == oldName ? newPath : item)
        .toList();
    _config = _config.copyWith(
      order: newOrder,
      attachments: updatedAttachments,
      items: updatedItems,
    );
    await _persistConfig();
  }

  Future<void> _renameNoteFile(String oldPath, String newPath) async {
    final oldFile = _fileForNote(oldPath);
    final newFile = _fileForNote(newPath);
    await newFile.parent.create(recursive: true);
    try {
      await oldFile.rename(newFile.path);
    } on FileSystemException {
      // Case-only rename on case-insensitive filesystems needs a temp hop.
      final temp = File(
        '${root.path}${Platform.pathSeparator}.rename-$pid-${DateTime.now().microsecondsSinceEpoch}.tmp',
      );
      await oldFile.rename(temp.path);
      await temp.rename(newFile.path);
    }
  }

  Future<void> deleteNote(String name) async {
    _requireNote(name);
    final file = _fileForNote(name);
    if (await file.exists()) {
      await file.delete();
    }
    _notes.remove(name);

    final removedAttachmentIds = _config.attachments.entries
        .where((entry) => entry.value.note == name)
        .map((entry) => entry.key)
        .toList();
    for (final id in removedAttachmentIds) {
      final meta = _config.attachments[id];
      if (meta != null) {
        final attachmentFile = await attachmentFileFor(meta);
        if (await attachmentFile.exists()) {
          await attachmentFile.delete();
        }
      }
    }
    final attachments = Map<String, AttachmentMeta>.from(_config.attachments)
      ..removeWhere((id, _) => removedAttachmentIds.contains(id));
    _config = _config.copyWith(
      order: _config.order.where((item) => item != name).toList(),
      attachments: attachments,
      items: _config.items.where((item) => item != name).toList(),
    );
    await _persistConfig();
  }

  Future<void> reorderFolders(List<String> newOrder) async {
    if (newOrder.length != _config.folders.length) {
      throw const WorkspaceException(
        WorkspaceErrorCode.invalidFolderName,
        'Новый порядок должен содержать все папки.',
      );
    }
    final seen = <String>{};
    for (final folder in newOrder) {
      if (!_config.folders.contains(folder) ||
          !seen.add(folder.toLowerCase())) {
        throw WorkspaceException(
          WorkspaceErrorCode.invalidFolderName,
          'Некорректный порядок папок: $folder',
        );
      }
    }
    final folderSet = _config.folders.toSet();
    var index = 0;
    final updatedItems = _config.items
        .map((item) => folderSet.contains(item) ? newOrder[index++] : item)
        .toList();
    _config = _config.copyWith(folders: List.of(newOrder), items: updatedItems);
    await _persistConfig();
  }

  Future<void> reorderNotes(List<String> newOrder) async {
    if (newOrder.length != _notes.length) {
      throw const WorkspaceException(
        WorkspaceErrorCode.invalidNoteName,
        'Новый порядок должен содержать все заметки.',
      );
    }
    final seen = <String>{};
    for (final name in newOrder) {
      if (!_notes.containsKey(name) || !seen.add(name.toLowerCase())) {
        throw WorkspaceException(
          WorkspaceErrorCode.invalidNoteName,
          'Некорректный порядок заметок: $name',
        );
      }
    }
    final noteSet = _notes.keys.toSet();
    var index = 0;
    final updatedItems = _config.items
        .map((item) => noteSet.contains(item) ? newOrder[index++] : item)
        .toList();
    _config = _config.copyWith(order: List.of(newOrder), items: updatedItems);
    await _persistConfig();
  }

  /// Reorders notes and folders together at all levels.
  Future<void> reorderItems(List<String> newItems) async {
    final noteSet = _notes.keys.toSet();
    final folderSet = _config.folders.toSet();
    if (newItems.length != noteSet.length + folderSet.length) {
      throw const WorkspaceException(
        WorkspaceErrorCode.invalidNoteName,
        'Новый порядок должен содержать все заметки и папки.',
      );
    }
    final seen = <String>{};
    for (final item in newItems) {
      final known = noteSet.contains(item) || folderSet.contains(item);
      if (!known || !seen.add(item.toLowerCase())) {
        throw WorkspaceException(
          WorkspaceErrorCode.invalidNoteName,
          'Некорректный порядок элементов: $item',
        );
      }
    }
    final newOrder = newItems.where(noteSet.contains).toList();
    final newFolders = newItems.where(folderSet.contains).toList();
    _config = _config.copyWith(
      order: newOrder,
      folders: newFolders,
      items: List.of(newItems),
    );
    await _persistConfig();
  }

  String? resolveNoteLink(String rawTarget, {String? fromNote}) {
    final target = rawTarget.trim();
    if (target.isEmpty) {
      return null;
    }
    final targetLower = target.toLowerCase();
    final targetWithExt = targetLower.endsWith(NoteName.extension)
        ? targetLower
        : '$targetLower${NoteName.extension}';
    final targetWithoutExt = targetLower.endsWith(NoteName.extension)
        ? targetLower.substring(
            0,
            targetLower.length - NoteName.extension.length,
          )
        : targetLower;

    String? findExact(String pathLower) {
      for (final note in _notes.keys) {
        if (note.toLowerCase() == pathLower) {
          return note;
        }
      }
      return null;
    }

    var match = findExact(targetLower) ?? findExact(targetWithExt);
    if (match != null) {
      return match;
    }
    if (!target.contains('/')) {
      final parent = fromNote == null ? '' : NotePath.parent(fromNote);
      if (parent.isNotEmpty) {
        final sibling = NotePath.join(parent, target);
        match =
            findExact(sibling.toLowerCase()) ??
            findExact('${sibling.toLowerCase()}${NoteName.extension}');
        if (match != null) {
          return match;
        }
      }
      match = findExact(targetWithExt);
      if (match != null) {
        return match;
      }
    }

    final byBase = _notes.keys.where((note) {
      final lower = note.toLowerCase();
      if (lower == targetWithExt || lower == targetLower) {
        return true;
      }
      final stem = lower.endsWith(NoteName.extension)
          ? lower.substring(0, lower.length - NoteName.extension.length)
          : lower;
      final base = NotePath.baseName(stem);
      return base == targetWithoutExt || base == targetLower;
    }).toList();
    if (byBase.length == 1) {
      return byBase.first;
    }
    return null;
  }

  AttachmentMeta? resolveAttachmentLink(
    String rawTarget, {
    required String notePath,
  }) {
    final target = rawTarget.trim();
    if (target.isEmpty) {
      return null;
    }
    final lower = target.toLowerCase();
    final attachments = attachmentsForNote(notePath);
    for (final meta in attachments) {
      final ext = AttachmentNames.storageExtension(meta.name, meta.ext);
      if (meta.id.toLowerCase() == lower ||
          '${meta.id}.$ext'.toLowerCase() == lower) {
        return meta;
      }
    }
    final byName = attachments
        .where((meta) => meta.name.toLowerCase() == lower)
        .toList();
    if (byName.length == 1) {
      return byName.first;
    }
    return null;
  }

  List<BookMeta> get books => List.unmodifiable(_config.books.values);
  List<BookMeta> get orderedBooks => books;

  BookMeta? book(String id) => _config.books[id];

  Future<File> bookFileFor(BookMeta meta) async {
    return File('${_booksDir.path}/${meta.id}.${meta.ext}');
  }

  Future<File?> coverFileFor(BookMeta meta) async {
    final ext = meta.coverExt;
    if (ext == null || ext.isEmpty) {
      return null;
    }
    return File('${_booksDir.path}/${meta.id}.cover.$ext');
  }

  Future<Uint8List> readBookBytes(String id) async {
    final meta = _config.books[id];
    if (meta == null) {
      throw WorkspaceException(
        WorkspaceErrorCode.bookNotFound,
        'Книга не найдена: $id',
      );
    }
    final file = await bookFileFor(meta);
    if (!await file.exists()) {
      throw WorkspaceException(
        WorkspaceErrorCode.bookNotFound,
        'Файл книги отсутствует: $id',
      );
    }
    return file.readAsBytes();
  }

  Future<BookMeta> addBook({
    required File source,
    required String ext,
    required String format,
    required String title,
    required String author,
    String? displayName,
    Uint8List? coverBytes,
    String? coverExt,
  }) async {
    final normalizedExt = ext.trim().toLowerCase();
    if (!BookMeta.allowedExts.contains(normalizedExt) ||
        !BookMeta.allowedFormats.contains(format)) {
      throw WorkspaceException(
        WorkspaceErrorCode.invalidBookFormat,
        'Неподдерживаемый формат книги: $ext',
      );
    }
    if (!await source.exists()) {
      throw const WorkspaceException(
        WorkspaceErrorCode.ioFailure,
        'Файл книги не найден.',
      );
    }
    final rawName = displayName ?? AttachmentNames.baseName(source.path);
    final safeName = AttachmentNames.sanitizeDisplayName(
      rawName,
      fallback: 'book.$normalizedExt',
    );
    final size = await source.length();
    final digest = await sha256.bind(source.openRead()).first;
    var id = _generateUuidV4();
    while (_config.books.containsKey(id)) {
      id = _generateUuidV4();
    }
    String? normalizedCoverExt;
    if (coverBytes != null && coverBytes.isNotEmpty) {
      final rawCover = (coverExt ?? 'jpg').toLowerCase().replaceAll(
        RegExp(r'[^a-z0-9]'),
        '',
      );
      normalizedCoverExt = rawCover.isEmpty ? 'jpg' : rawCover;
    }
    final now = DateTime.now().toUtc();
    final meta = BookMeta(
      id: id,
      name: safeName,
      ext: normalizedExt,
      format: format,
      title: title.trim().isEmpty ? safeName : title.trim(),
      author: author.trim(),
      size: size,
      sha256: digest.toString(),
      coverExt: normalizedCoverExt,
      createdAt: now,
      updatedAt: now,
    );
    await _booksDir.create(recursive: true);
    final destination = await bookFileFor(meta);
    await AtomicFile.copy(source, destination);
    if (normalizedCoverExt != null) {
      final coverFile = File(
        '${_booksDir.path}/${meta.id}.cover.$normalizedCoverExt',
      );
      await AtomicFile.writeBytes(coverFile, coverBytes!);
    }
    final updated = Map<String, BookMeta>.from(_config.books)..[id] = meta;
    _config = _config.copyWith(books: updated);
    await _persistConfig();
    return meta;
  }

  Future<void> saveBookProgress(String id, BookProgress progress) async {
    final meta = _config.books[id];
    if (meta == null) {
      throw WorkspaceException(
        WorkspaceErrorCode.bookNotFound,
        'Книга не найдена: $id',
      );
    }
    final now = DateTime.now().toUtc();
    final updated = Map<String, BookMeta>.from(_config.books)
      ..[id] = meta.copyWith(
        progress: progress.copyWith(updatedAt: progress.updatedAt ?? now),
        updatedAt: now,
      );
    _config = _config.copyWith(books: updated);
    await _persistConfig();
  }

  Future<void> resetBookProgress(String id) async {
    final meta = _config.books[id];
    if (meta == null) {
      throw WorkspaceException(
        WorkspaceErrorCode.bookNotFound,
        'Книга не найдена: $id',
      );
    }
    final updated = Map<String, BookMeta>.from(_config.books)
      ..[id] = meta.copyWith(
        progress: const BookProgress(),
        updatedAt: DateTime.now().toUtc(),
      );
    _config = _config.copyWith(books: updated);
    await _persistConfig();
  }

  Future<void> removeBook(String id) async {
    final meta = _config.books[id];
    if (meta == null) {
      throw WorkspaceException(
        WorkspaceErrorCode.bookNotFound,
        'Книга не найдена: $id',
      );
    }
    final file = await bookFileFor(meta);
    if (await file.exists()) {
      await file.delete();
    }
    final cover = await coverFileFor(meta);
    if (cover != null && await cover.exists()) {
      await cover.delete();
    }
    final updated = Map<String, BookMeta>.from(_config.books)..remove(id);
    _config = _config.copyWith(books: updated);
    await _persistConfig();
  }

  List<AttachmentMeta> attachmentsForNote(String note) {
    final result = _config.attachments.values
        .where((meta) => meta.note == note)
        .toList();
    result.sort(_compareAttachmentOrder);
    return result;
  }

  List<AttachmentMeta> get allAttachments =>
      List.unmodifiable(_config.attachments.values);

  AttachmentMeta? attachment(String id) => _config.attachments[id];

  Future<File> attachmentFileFor(AttachmentMeta meta) async {
    final ext = AttachmentNames.storageExtension(meta.name, meta.ext);
    return File('${_attachmentsDir.path}/${meta.id}.$ext');
  }

  Future<AttachmentMeta> addAttachment({
    required String note,
    required File source,
    String? displayName,
  }) async {
    _requireNote(note);
    if (!await source.exists()) {
      throw WorkspaceException(
        WorkspaceErrorCode.attachmentSourceNotFound,
        'Файл вложения не найден: ${source.path}',
      );
    }
    final rawName = displayName ?? AttachmentNames.baseName(source.path);
    final safeName = AttachmentNames.sanitizeDisplayName(
      rawName,
      fallback: 'attachment',
    );
    final ext = AttachmentNames.extensionOf(safeName);
    final size = await source.length();
    final digest = await sha256.bind(source.openRead()).first;

    var id = _generateUuidV4();
    while (_config.attachments.containsKey(id)) {
      id = _generateUuidV4();
    }
    final meta = AttachmentMeta(
      id: id,
      note: note,
      name: safeName,
      ext: ext,
      size: size,
      sha256: digest.toString(),
      createdAt: DateTime.now().toUtc(),
    );
    await _attachmentsDir.create(recursive: true);
    final destination = await attachmentFileFor(meta);
    await AtomicFile.copy(source, destination);

    final updated = Map<String, AttachmentMeta>.from(_config.attachments)
      ..[id] = meta;
    _config = _config.copyWith(attachments: updated);
    await _persistConfig();
    return meta;
  }

  Future<void> removeAttachment(String id) async {
    final meta = _config.attachments[id];
    if (meta == null) {
      throw WorkspaceException(
        WorkspaceErrorCode.attachmentNotFound,
        'Вложение не найдено: $id',
      );
    }
    final file = await attachmentFileFor(meta);
    if (await file.exists()) {
      await file.delete();
    }
    final updated = Map<String, AttachmentMeta>.from(_config.attachments)
      ..remove(id);
    _config = _config.copyWith(attachments: updated);
    await _persistConfig();
  }

  String suggestExportName(String attachmentId) {
    final meta = _config.attachments[attachmentId];
    if (meta == null) {
      throw WorkspaceException(
        WorkspaceErrorCode.attachmentNotFound,
        'Вложение не найдено: $attachmentId',
      );
    }
    final siblings = attachmentsForNote(meta.note);
    final effectiveSiblings = siblings.any((item) => item.id == meta.id)
        ? siblings
        : [...siblings, meta];
    return AttachmentNames.suggestExportName(meta, effectiveSiblings);
  }

  /// Exports an attachment to [destinationDir] under a user-friendly name.
  ///
  /// Without [desiredName] the suggested non-conflicting name is used.
  /// Existing files are not overwritten unless [overwrite] is true.
  Future<File> exportAttachment({
    required String id,
    required Directory destinationDir,
    String? desiredName,
    bool overwrite = false,
  }) async {
    final meta = _config.attachments[id];
    if (meta == null) {
      throw WorkspaceException(
        WorkspaceErrorCode.attachmentNotFound,
        'Вложение не найдено: $id',
      );
    }
    final source = await attachmentFileFor(meta);
    if (!await source.exists()) {
      throw WorkspaceException(
        WorkspaceErrorCode.attachmentNotFound,
        'Файл вложения отсутствует в состоянии: $id',
      );
    }
    final suggested = suggestExportName(id);
    final targetName = desiredName == null
        ? suggested
        : AttachmentNames.sanitizeDisplayName(desiredName, fallback: suggested);
    await destinationDir.create(recursive: true);
    final target = File('${destinationDir.path}/$targetName');
    if (await target.exists() && !overwrite) {
      throw WorkspaceException(
        WorkspaceErrorCode.attachmentExists,
        'Файл уже существует: ${target.path}',
      );
    }
    await AtomicFile.copy(source, target);
    return target;
  }

  Future<VerificationReport> saveToArchive(
    ArchiveService archiveService,
    File targetArchive,
    String password,
  ) async {
    await _syncReadme();
    await _persistConfig();
    return archiveService.createVerifiedArchive(
      sourceDir: root,
      targetFile: targetArchive,
      password: password,
      rootFolderName: ArchiveLayout.notesRootDirName,
    );
  }

  static Future<NotesWorkspace> loadFromArchive(
    ArchiveService archiveService, {
    required File archive,
    required Directory destination,
    required String password,
  }) async {
    await archiveService.extractVerifiedArchive(
      archive: archive,
      destination: destination,
      password: password,
      expectedRootFolder: ArchiveLayout.notesRootDirName,
    );
    return load(destination);
  }

  Future<void> _syncReadme() async {
    final readmeFile = File('${root.path}/${ArchiveLayout.readmeFileName}');
    final type = await FileSystemEntity.type(readmeFile.path);
    if (type == FileSystemEntityType.directory) {
      throw const WorkspaceException(
        WorkspaceErrorCode.ioFailure,
        'README.md должен быть файлом, а не каталогом.',
      );
    }
    var current = '';
    if (type == FileSystemEntityType.file) {
      current = utf8.decode(
        await readmeFile.readAsBytes(),
        allowMalformed: true,
      );
    }
    if (current != defaultArchiveReadme) {
      await AtomicFile.writeString(readmeFile, defaultArchiveReadme);
    }
    _readme = defaultArchiveReadme;
  }

  Future<void> _persistConfig() async {
    await AtomicFile.writeString(_configFile, _config.toPrettyJson());
  }

  void _requireNote(String name) {
    if (!_notes.containsKey(name)) {
      throw WorkspaceException(
        WorkspaceErrorCode.noteNotFound,
        'Заметка не найдена: $name',
      );
    }
  }

  Future<void> _requireFolder(String folderPath) async {
    final exists = await _dirForFolder(folderPath).exists();
    if (!exists) {
      throw WorkspaceException(
        WorkspaceErrorCode.folderNotFound,
        'Папка не найдена: $folderPath',
      );
    }
  }

  void _ensureUniqueNotePath(String path, {String? ignore}) {
    for (final existing in _notes.keys) {
      if (ignore != null && existing == ignore) {
        continue;
      }
      if (NotePath.samePath(existing, path)) {
        throw WorkspaceException(
          WorkspaceErrorCode.noteAlreadyExists,
          'Заметка с таким путём уже существует: $path',
        );
      }
    }
  }

  void _ensureUniqueFolderPath(String path, {String? ignore}) {
    for (final existing in _config.folders) {
      if (ignore != null && existing == ignore) {
        continue;
      }
      if (NotePath.samePath(existing, path)) {
        throw WorkspaceException(
          WorkspaceErrorCode.folderAlreadyExists,
          'Папка уже существует: $path',
        );
      }
    }
  }

  int _compareAttachmentOrder(AttachmentMeta a, AttachmentMeta b) {
    final aTime = a.createdAt ?? DateTime.fromMillisecondsSinceEpoch(0);
    final bTime = b.createdAt ?? DateTime.fromMillisecondsSinceEpoch(0);
    final byTime = aTime.compareTo(bTime);
    if (byTime != 0) {
      return byTime;
    }
    return a.id.compareTo(b.id);
  }

  String _generateUuidV4() {
    final random = Random.secure();
    final bytes = List<int>.generate(16, (_) => random.nextInt(256));
    bytes[6] = (bytes[6] & 0x0f) | 0x40;
    bytes[8] = (bytes[8] & 0x3f) | 0x80;
    String hex(int value) => value.toRadixString(16).padLeft(2, '0');
    final buffer = StringBuffer();
    for (var i = 0; i < bytes.length; i++) {
      if (i == 4 || i == 6 || i == 8 || i == 10) {
        buffer.write('-');
      }
      buffer.write(hex(bytes[i]));
    }
    return buffer.toString();
  }
}

/// Convenience helper for callers that only have raw JSON text.
AttachmentMeta parseAttachmentForTest(String id, String jsonText) {
  return AttachmentMeta.fromJson(id, jsonDecode(jsonText));
}

/// Re-exported so callers can catch archive errors without extra imports.
typedef WorkspaceArchiveException = ArchiveException;
