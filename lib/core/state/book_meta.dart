class BookConfigException implements Exception {
  const BookConfigException(this.message);
  final String message;

  @override
  String toString() => 'BookConfigException: $message';
}

class BookProgress {
  const BookProgress({
    this.chapter = 0,
    this.block = 0,
    this.offset = 0,
    this.percent = 0,
    this.updatedAt,
  });

  final int chapter;
  final int block;
  final int offset;
  final double percent;
  final DateTime? updatedAt;

  Map<String, dynamic> toJson() => {
    'chapter': chapter,
    'block': block,
    'offset': offset,
    'percent': percent,
    if (updatedAt != null) 'updatedAt': updatedAt!.toUtc().toIso8601String(),
  };

  static BookProgress fromJson(Object? raw) {
    if (raw == null) return const BookProgress();
    if (raw is! Map) {
      throw const BookConfigException('Поле "progress" должно быть объектом.');
    }
    final map = Map<String, dynamic>.from(raw);
    int intField(String key) {
      final value = map[key];
      if (value == null) return 0;
      if (value is! int || value < 0) {
        throw BookConfigException(
          'Поле "progress.$key" должно быть неотрицательным целым.',
        );
      }
      return value;
    }

    final rawPercent = map['percent'];
    final percent = rawPercent == null
        ? 0.0
        : rawPercent is num && rawPercent.isFinite
        ? rawPercent.toDouble()
        : throw const BookConfigException(
            'Поле "progress.percent" должно быть числом.',
          );
    DateTime? updatedAt;
    if (map['updatedAt'] is String) {
      updatedAt = DateTime.tryParse(map['updatedAt'] as String)?.toUtc();
    }
    return BookProgress(
      chapter: intField('chapter'),
      block: intField('block'),
      offset: intField('offset'),
      percent: percent.clamp(0.0, 1.0),
      updatedAt: updatedAt,
    );
  }

  BookProgress copyWith({
    int? chapter,
    int? block,
    int? offset,
    double? percent,
    DateTime? updatedAt,
  }) {
    return BookProgress(
      chapter: chapter ?? this.chapter,
      block: block ?? this.block,
      offset: offset ?? this.offset,
      percent: percent ?? this.percent,
      updatedAt: updatedAt ?? this.updatedAt,
    );
  }
}

class BookMeta {
  const BookMeta({
    required this.id,
    required this.name,
    required this.ext,
    required this.format,
    required this.title,
    required this.author,
    required this.size,
    required this.sha256,
    this.coverExt,
    this.progress = const BookProgress(),
    this.createdAt,
    this.updatedAt,
    this.extra = const {},
  });

  final String id;
  final String name;
  final String ext;
  final String format;
  final String title;
  final String author;
  final int size;
  final String sha256;
  final String? coverExt;
  final BookProgress progress;
  final DateTime? createdAt;
  final DateTime? updatedAt;
  final Map<String, dynamic> extra;

  static const Set<String> allowedExts = {'fb2', 'fb2.zip', 'epub'};
  static const Set<String> allowedFormats = {'fb2', 'epub'};

  Map<String, dynamic> toJson() => {
    'name': name,
    'ext': ext,
    'format': format,
    'title': title,
    'author': author,
    'size': size,
    'sha256': sha256,
    if (coverExt != null && coverExt!.isNotEmpty) 'coverExt': coverExt,
    'progress': progress.toJson(),
    if (createdAt != null) 'createdAt': createdAt!.toUtc().toIso8601String(),
    if (updatedAt != null) 'updatedAt': updatedAt!.toUtc().toIso8601String(),
    ...extra,
  };

  static BookMeta fromJson(String id, Object? raw) {
    if (raw is! Map) {
      throw BookConfigException('Книга "$id" должна быть объектом.');
    }
    if (!RegExp(r'^[A-Za-z0-9_-]{1,100}$').hasMatch(id)) {
      throw BookConfigException('Недопустимый идентификатор книги: "$id".');
    }
    final map = Map<String, dynamic>.from(raw);
    String requireString(String key) {
      final value = map[key];
      if (value is! String || value.isEmpty) {
        throw BookConfigException(
          'Книга "$id": поле "$key" должно быть непустой строкой.',
        );
      }
      return value;
    }

    final size = map['size'];
    if (size is! int || size < 0) {
      throw BookConfigException(
        'Книга "$id": поле "size" должно быть неотрицательным числом.',
      );
    }
    final ext = requireString('ext');
    if (!allowedExts.contains(ext)) {
      throw BookConfigException('Книга "$id": неподдерживаемый формат "$ext".');
    }
    final format = requireString('format');
    if (!allowedFormats.contains(format)) {
      throw BookConfigException(
        'Книга "$id": неподдерживаемый format "$format".',
      );
    }
    DateTime? createdAt;
    if (map['createdAt'] is String) {
      createdAt = DateTime.tryParse(map['createdAt'] as String)?.toUtc();
    }
    DateTime? updatedAt;
    if (map['updatedAt'] is String) {
      updatedAt = DateTime.tryParse(map['updatedAt'] as String)?.toUtc();
    }
    final coverExtRaw = map['coverExt'];
    String? coverExt;
    if (coverExtRaw is String && coverExtRaw.trim().isNotEmpty) {
      final cleaned = coverExtRaw.trim().toLowerCase().replaceAll(
        RegExp(r'[^a-z0-9]'),
        '',
      );
      if (cleaned.isNotEmpty) coverExt = cleaned;
    }
    const known = {
      'name',
      'ext',
      'format',
      'title',
      'author',
      'size',
      'sha256',
      'coverExt',
      'progress',
      'createdAt',
      'updatedAt',
    };
    final extra = <String, dynamic>{
      for (final entry in map.entries)
        if (!known.contains(entry.key)) entry.key: entry.value,
    };
    return BookMeta(
      id: id,
      name: requireString('name'),
      ext: ext,
      format: format,
      title: requireString('title'),
      author: map['author'] is String ? map['author'] as String : '',
      size: size,
      sha256: requireString('sha256'),
      coverExt: coverExt,
      progress: BookProgress.fromJson(map['progress']),
      createdAt: createdAt,
      updatedAt: updatedAt,
      extra: extra,
    );
  }

  BookMeta copyWith({
    String? name,
    String? title,
    String? author,
    String? coverExt,
    BookProgress? progress,
    DateTime? updatedAt,
  }) {
    return BookMeta(
      id: id,
      name: name ?? this.name,
      ext: ext,
      format: format,
      title: title ?? this.title,
      author: author ?? this.author,
      size: size,
      sha256: sha256,
      coverExt: coverExt ?? this.coverExt,
      progress: progress ?? this.progress,
      createdAt: createdAt,
      updatedAt: updatedAt ?? this.updatedAt,
      extra: extra,
    );
  }
}
