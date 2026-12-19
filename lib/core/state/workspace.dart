import 'dart:convert';
import 'dart:io';
import 'dart:math';

import 'package:crypto/crypto.dart';

import '../archive/archive_layout.dart';
import '../archive/archive_models.dart';
import '../archive/archive_service.dart';
import '../archive/archive_errors.dart';
import 'atomic_file.dart';
import 'attachment_names.dart';
import 'config.dart';
import 'default_readme.dart';
import 'note_name.dart';

enum WorkspaceErrorCode {
  readmeMissing,
  configMissing,
  noteNotFound,
  noteAlreadyExists,
  invalidNoteName,
  attachmentNotFound,
  attachmentExists,
  attachmentSourceNotFound,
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
  List<String> get noteNames => List.unmodifiable(_notes.keys);
  Map<String, String> get noteContents => Map.unmodifiable(_notes);

  File get _configFile => File('${root.path}/${ArchiveLayout.configFileName}');
  Directory get _attachmentsDir =>
      Directory('${root.path}/${ArchiveLayout.attachmentsDirName}');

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
    final NotesConfig config;
    try {
      config = NotesConfig.parse(await configFile.readAsString());
    } on ConfigException catch (error) {
      throw WorkspaceException(
        WorkspaceErrorCode.invalidConfig,
        error.message,
        cause: error,
      );
    }

    // Discover notes and reject case-insensitive duplicates.
    final notes = <String, String>{};
    final lowerNames = <String, String>{};
    for (final entity in root.listSync(followLinks: false)) {
      if (entity is! File) {
        continue;
      }
      final name = entity.path.split(Platform.pathSeparator).last;
      if (!name.endsWith(NoteName.extension)) {
        continue;
      }
      final error = NoteName.validate(name);
      if (error != null) {
        throw WorkspaceException(WorkspaceErrorCode.invalidNoteName, error);
      }
      final lower = name.toLowerCase();
      final duplicate = lowerNames[lower];
      if (duplicate != null) {
        throw WorkspaceException(
          WorkspaceErrorCode.noteAlreadyExists,
          'Заметки с одинаковыми именами недопустимы: $duplicate и $name',
        );
      }
      lowerNames[lower] = name;
      notes[name] = await entity.readAsString();
    }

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

    // Validate attachment metadata references and safe storage extension.
    for (final meta in config.attachments.values.toList()) {
      final noteError = NoteName.validate(meta.note);
      if (noteError != null) {
        throw WorkspaceException(
          WorkspaceErrorCode.invalidConfig,
          'Вложение "${meta.id}" ссылается на недопустимое имя заметки: ${meta.note}',
        );
      }
      final ext = AttachmentNames.storageExtension(meta.name, meta.ext);
      if (ext != meta.ext) {
        // Normalize legacy/manual extension in the stored configuration.
        config.attachments[meta.id] = meta.copyWith(ext: ext);
      }
    }

    return NotesWorkspace._(
      root,
      config.copyWith(order: reconciledOrder),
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

  Future<void> createNote(String title, {String content = ''}) async {
    final name = NoteName.normalize(title);
    final error = NoteName.validate(name);
    if (error != null) {
      throw WorkspaceException(WorkspaceErrorCode.invalidNoteName, error);
    }
    _ensureUniqueName(name);
    await AtomicFile.writeString(File('${root.path}/$name'), content);
    _notes[name] = content;
    _config = _config.copyWith(order: [..._config.order, name]);
    await _persistConfig();
  }

  Future<void> saveNote(String name, String content) async {
    _requireNote(name);
    await AtomicFile.writeString(File('${root.path}/$name'), content);
    _notes[name] = content;
  }

  Future<void> renameNote(String oldName, String newTitle) async {
    _requireNote(oldName);
    final newName = NoteName.normalize(newTitle);
    final error = NoteName.validate(newName);
    if (error != null) {
      throw WorkspaceException(WorkspaceErrorCode.invalidNoteName, error);
    }
    if (newName != oldName) {
      _ensureUniqueName(newName, ignore: oldName);
      final oldFile = File('${root.path}/$oldName');
      final newFile = File('${root.path}/$newName');
      try {
        await oldFile.rename(newFile.path);
      } on FileSystemException {
        // Case-only rename on case-insensitive filesystems needs a temp hop.
        final temp = File(
          '${root.path}/.rename-$pid-${DateTime.now().microsecondsSinceEpoch}.tmp',
        );
        await oldFile.rename(temp.path);
        await temp.rename(newFile.path);
      }
    }
    final content = _notes.remove(oldName)!;
    _notes[newName] = content;
    final newOrder = _config.order
        .map((name) => name == oldName ? newName : name)
        .toList();
    final updatedAttachments = <String, AttachmentMeta>{
      for (final entry in _config.attachments.entries)
        entry.key: entry.value.note == oldName
            ? entry.value.copyWith(note: newName)
            : entry.value,
    };
    _config = _config.copyWith(
      order: newOrder,
      attachments: updatedAttachments,
    );
    await _persistConfig();
  }

  Future<void> deleteNote(String name) async {
    _requireNote(name);
    final file = File('${root.path}/$name');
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
    );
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
    _config = _config.copyWith(order: List.of(newOrder));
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

  void _ensureUniqueName(String name, {String? ignore}) {
    for (final existing in _notes.keys) {
      if (ignore != null && existing == ignore) {
        continue;
      }
      if (NoteName.sameName(existing, name)) {
        throw WorkspaceException(
          WorkspaceErrorCode.noteAlreadyExists,
          'Заметка с таким именем уже существует: $name',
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
