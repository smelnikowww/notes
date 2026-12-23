import 'dart:convert';

import 'book_meta.dart';
import 'note_path.dart';

class ConfigException implements Exception {
  const ConfigException(this.message);
  final String message;

  @override
  String toString() => 'ConfigException: $message';
}

class AttachmentMeta {
  const AttachmentMeta({
    required this.id,
    required this.note,
    required this.name,
    required this.ext,
    required this.size,
    required this.sha256,
    this.createdAt,
    this.extra = const {},
  });

  final String id;
  final String note;
  final String name;
  final String ext;
  final int size;
  final String sha256;
  final DateTime? createdAt;
  final Map<String, dynamic> extra;

  Map<String, dynamic> toJson() {
    return {
      'note': note,
      'name': name,
      'ext': ext,
      'size': size,
      'sha256': sha256,
      if (createdAt != null) 'createdAt': createdAt!.toUtc().toIso8601String(),
      ...extra,
    };
  }

  static AttachmentMeta fromJson(String id, Object? raw) {
    if (raw is! Map) {
      throw ConfigException('Вложение "$id" должно быть объектом.');
    }
    if (!RegExp(r'^[A-Za-z0-9_-]{1,100}$').hasMatch(id)) {
      throw ConfigException('Недопустимый идентификатор вложения: "$id".');
    }
    final map = Map<String, dynamic>.from(raw);
    String requireString(String key) {
      final value = map[key];
      if (value is! String || value.isEmpty) {
        throw ConfigException(
          'Вложение "$id": поле "$key" должно быть непустой строкой.',
        );
      }
      return value;
    }

    final size = map['size'];
    if (size is! int || size < 0) {
      throw ConfigException(
        'Вложение "$id": поле "size" должно быть неотрицательным числом.',
      );
    }
    DateTime? createdAt;
    if (map['createdAt'] is String) {
      createdAt = DateTime.tryParse(map['createdAt'] as String);
    }
    const known = {'note', 'name', 'ext', 'size', 'sha256', 'createdAt'};
    final extra = <String, dynamic>{
      for (final entry in map.entries)
        if (!known.contains(entry.key)) entry.key: entry.value,
    };
    return AttachmentMeta(
      id: id,
      note: requireString('note'),
      name: requireString('name'),
      ext: requireString('ext'),
      size: size,
      sha256: requireString('sha256'),
      createdAt: createdAt,
      extra: extra,
    );
  }

  AttachmentMeta copyWith({
    String? note,
    String? name,
    String? ext,
    int? size,
    String? sha256,
  }) {
    return AttachmentMeta(
      id: id,
      note: note ?? this.note,
      name: name ?? this.name,
      ext: ext ?? this.ext,
      size: size ?? this.size,
      sha256: sha256 ?? this.sha256,
      createdAt: createdAt,
      extra: extra,
    );
  }
}

class NotesConfig {
  NotesConfig({
    this.schemaVersion = currentSchemaVersion,
    required this.order,
    required this.attachments,
    this.folders = const [],
    this.items = const [],
    this.books = const {},
    this.extra = const {},
  });

  static const int currentSchemaVersion = 3;

  final int schemaVersion;
  final List<String> order;
  final Map<String, AttachmentMeta> attachments;
  final List<String> folders;

  /// Unified order of notes and folders at all levels (mixed paths).
  final List<String> items;
  final Map<String, BookMeta> books;
  final Map<String, dynamic> extra;

  static NotesConfig empty() => NotesConfig(
    order: [],
    attachments: {},
    folders: const [],
    items: const [],
    books: const {},
  );

  static NotesConfig parse(String text) {
    final Object? decoded;
    try {
      decoded = jsonDecode(text);
    } on FormatException catch (error) {
      throw ConfigException(
        'config.json не является корректным JSON: ${error.message}',
      );
    }
    return fromJson(decoded);
  }

  static NotesConfig fromJson(Object? raw) {
    if (raw is! Map) {
      throw const ConfigException('config.json должен быть JSON-объектом.');
    }
    final map = Map<String, dynamic>.from(raw);
    final rawVersion = map['schemaVersion'];
    if (rawVersion is! int ||
        rawVersion < 1 ||
        rawVersion > currentSchemaVersion) {
      throw ConfigException(
        'Неподдерживаемая версия config.json: $rawVersion (ожидается 1..$currentSchemaVersion).',
      );
    }
    final version = currentSchemaVersion;

    final rawOrder = map['order'];
    if (rawOrder is! List) {
      throw const ConfigException(
        'Поле "order" в config.json должно быть массивом.',
      );
    }
    final order = <String>[];
    final seen = <String>{};
    for (final item in rawOrder) {
      if (item is! String || item.isEmpty) {
        throw const ConfigException(
          'Элементы "order" должны быть непустыми строками.',
        );
      }
      final pathError = NotePath.validateNotePath(item, allowBooksFolder: true);
      if (pathError != null) {
        throw ConfigException(
          'Недопустимый путь в "order": $item ($pathError)',
        );
      }
      final key = item.toLowerCase();
      if (!seen.add(key)) {
        throw ConfigException('Дубликат в порядке заметок: $item');
      }
      order.add(item);
    }

    final folders = <String>[];
    final rawFolders = map['folders'];
    if (rawFolders != null) {
      if (rawFolders is! List) {
        throw const ConfigException(
          'Поле "folders" в config.json должно быть массивом.',
        );
      }
      final seenFolders = <String>{};
      for (final item in rawFolders) {
        if (item is! String || item.isEmpty) {
          throw const ConfigException(
            'Элементы "folders" должны быть непустыми строками.',
          );
        }
        final pathError = NotePath.validateFolderPath(
          item,
          allowBooksFolder: true,
        );
        if (pathError != null) {
          throw ConfigException(
            'Недопустимый путь папки в "folders": $item ($pathError)',
          );
        }
        if (!seenFolders.add(item.toLowerCase())) {
          throw ConfigException('Дубликат папки: $item');
        }
        folders.add(item);
      }
    }

    final rawAttachments = map['attachments'];
    if (rawAttachments is! Map) {
      throw const ConfigException(
        'Поле "attachments" в config.json должно быть объектом.',
      );
    }
    final attachments = <String, AttachmentMeta>{};
    for (final entry in rawAttachments.entries) {
      final id = entry.key;
      if (id is! String || id.isEmpty) {
        throw const ConfigException(
          'Ключи вложений должны быть непустыми строками.',
        );
      }
      attachments[id] = AttachmentMeta.fromJson(id, entry.value);
    }

    final items = <String>[];
    final rawItems = map['items'];
    if (rawItems != null) {
      if (rawItems is! List) {
        throw const ConfigException(
          'Поле "items" в config.json должно быть массивом.',
        );
      }
      final seenItems = <String>{};
      for (final item in rawItems) {
        if (item is! String || item.isEmpty) {
          throw const ConfigException(
            'Элементы "items" должны быть непустыми строками.',
          );
        }
        final noteError = NotePath.validateNotePath(
          item,
          allowBooksFolder: true,
        );
        final folderError = NotePath.validateFolderPath(
          item,
          allowBooksFolder: true,
        );
        if (noteError != null && folderError != null) {
          throw ConfigException('Недопустимый путь в "items": $item');
        }
        if (!seenItems.add(item.toLowerCase())) {
          throw ConfigException('Дубликат в порядке элементов: $item');
        }
        items.add(item);
      }
    } else {
      final seenItems = <String>{};
      for (final folder in folders) {
        if (seenItems.add(folder.toLowerCase())) {
          items.add(folder);
        }
      }
      for (final note in order) {
        if (seenItems.add(note.toLowerCase())) {
          items.add(note);
        }
      }
    }

    final books = <String, BookMeta>{};
    final rawBooks = map['books'];
    if (rawBooks != null) {
      if (rawBooks is! Map) {
        throw const ConfigException(
          'Поле "books" в config.json должно быть объектом.',
        );
      }
      for (final entry in rawBooks.entries) {
        final id = entry.key;
        if (id is! String || id.isEmpty) {
          throw const ConfigException(
            'Ключи книг должны быть непустыми строками.',
          );
        }
        try {
          books[id] = BookMeta.fromJson(id, entry.value);
        } on BookConfigException catch (error) {
          throw ConfigException(error.message);
        }
      }
    }

    const known = {
      'schemaVersion',
      'order',
      'attachments',
      'folders',
      'items',
      'books',
    };
    final extra = <String, dynamic>{
      for (final entry in map.entries)
        if (!known.contains(entry.key)) entry.key: entry.value,
    };
    return NotesConfig(
      schemaVersion: version,
      order: order,
      attachments: attachments,
      folders: folders,
      items: items,
      books: books,
      extra: extra,
    );
  }

  Map<String, dynamic> toJson() {
    return {
      'schemaVersion': schemaVersion,
      'order': order,
      'folders': folders,
      'items': items,
      'books': {
        for (final entry in books.entries) entry.key: entry.value.toJson(),
      },
      'attachments': {
        for (final entry in attachments.entries)
          entry.key: entry.value.toJson(),
      },
      ...extra,
    };
  }

  String toPrettyJson() {
    return '${const JsonEncoder.withIndent('  ').convert(toJson())}\n';
  }

  NotesConfig copyWith({
    List<String>? order,
    Map<String, AttachmentMeta>? attachments,
    List<String>? folders,
    List<String>? items,
    Map<String, BookMeta>? books,
  }) {
    return NotesConfig(
      schemaVersion: schemaVersion,
      order: List.unmodifiable(order ?? this.order),
      attachments: Map.unmodifiable(attachments ?? this.attachments),
      folders: List.unmodifiable(folders ?? this.folders),
      items: List.unmodifiable(items ?? this.items),
      books: Map.unmodifiable(books ?? this.books),
      extra: extra,
    );
  }
}
