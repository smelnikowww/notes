import 'dart:convert';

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
    this.extra = const {},
  });

  static const int currentSchemaVersion = 1;

  final int schemaVersion;
  final List<String> order;
  final Map<String, AttachmentMeta> attachments;
  final Map<String, dynamic> extra;

  static NotesConfig empty() => NotesConfig(order: [], attachments: {});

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
    final version = map['schemaVersion'];
    if (version is! int || version != currentSchemaVersion) {
      throw ConfigException(
        'Неподдерживаемая версия config.json: $version (ожидается $currentSchemaVersion).',
      );
    }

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
      final key = item.toLowerCase();
      if (!seen.add(key)) {
        throw ConfigException('Дубликат в порядке заметок: $item');
      }
      order.add(item);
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

    const known = {'schemaVersion', 'order', 'attachments'};
    final extra = <String, dynamic>{
      for (final entry in map.entries)
        if (!known.contains(entry.key)) entry.key: entry.value,
    };
    return NotesConfig(
      schemaVersion: version,
      order: order,
      attachments: attachments,
      extra: extra,
    );
  }

  Map<String, dynamic> toJson() {
    return {
      'schemaVersion': schemaVersion,
      'order': order,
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
  }) {
    return NotesConfig(
      schemaVersion: schemaVersion,
      order: List.unmodifiable(order ?? this.order),
      attachments: Map.unmodifiable(attachments ?? this.attachments),
      extra: extra,
    );
  }
}
