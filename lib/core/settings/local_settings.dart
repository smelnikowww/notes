import 'dart:convert';
import 'dart:io';

import '../state/atomic_file.dart';

class SettingsException implements Exception {
  const SettingsException(this.message);
  final String message;

  @override
  String toString() => 'SettingsException: $message';
}

class LocalSettings {
  LocalSettings({
    this.initialized = false,
    this.repoUrl = '',
    this.branch = 'main',
    this.pinSalt = '',
    this.pinVerifier = '',
    this.pinUsesKey = true,
    this.failedPinAttempts = 0,
    this.pinLockedUntil,
    this.localDirty = false,
    this.secretsPersisted = true,
    this.lastSyncAt,
    this.lastBackupAt,
    this.showLineNumbers = false,
    this.alternateLineBackgrounds = false,
    this.readerFontSize = 18,
    this.readerTheme = 'day',
  });

  bool initialized;
  String repoUrl;
  String branch;
  String pinSalt;
  String pinVerifier;
  bool pinUsesKey;
  int failedPinAttempts;
  DateTime? pinLockedUntil;
  bool localDirty;
  bool secretsPersisted;
  DateTime? lastSyncAt;
  DateTime? lastBackupAt;
  bool showLineNumbers;
  bool alternateLineBackgrounds;
  double readerFontSize;
  String readerTheme;

  Map<String, dynamic> toJson() => {
    'schemaVersion': 1,
    'initialized': initialized,
    'repoUrl': repoUrl,
    'branch': branch,
    'pinSalt': pinSalt,
    'pinVerifier': pinVerifier,
    'pinUsesKey': pinUsesKey,
    'failedPinAttempts': failedPinAttempts,
    'pinLockedUntil': pinLockedUntil?.toUtc().toIso8601String(),
    'localDirty': localDirty,
    'secretsPersisted': secretsPersisted,
    'lastSyncAt': lastSyncAt?.toUtc().toIso8601String(),
    'lastBackupAt': lastBackupAt?.toUtc().toIso8601String(),
    'showLineNumbers': showLineNumbers,
    'alternateLineBackgrounds': alternateLineBackgrounds,
    'readerFontSize': readerFontSize,
    'readerTheme': readerTheme,
  };

  static LocalSettings fromJson(Object? raw) {
    if (raw is! Map) {
      throw const SettingsException('settings.json должен быть JSON-объектом.');
    }
    final map = Map<String, dynamic>.from(raw);
    final version = map['schemaVersion'];
    if (version != 1) {
      throw SettingsException(
        'Неподдерживаемая версия settings.json: $version',
      );
    }
    String stringField(String key, [String defaultValue = '']) {
      final value = map[key];
      return value is String ? value : defaultValue;
    }

    bool boolField(String key, bool defaultValue) {
      final value = map[key];
      return value is bool ? value : defaultValue;
    }

    int intField(String key, int defaultValue) {
      final value = map[key];
      return value is int ? value : defaultValue;
    }

    double doubleField(String key, double defaultValue) {
      final value = map[key];
      return value is num ? value.toDouble() : defaultValue;
    }

    DateTime? dateField(String key) {
      final value = map[key];
      return value is String ? DateTime.tryParse(value)?.toUtc() : null;
    }

    return LocalSettings(
      initialized: boolField('initialized', false),
      repoUrl: stringField('repoUrl'),
      branch: stringField('branch', 'main'),
      pinSalt: stringField('pinSalt'),
      pinVerifier: stringField('pinVerifier'),
      pinUsesKey: boolField('pinUsesKey', true),
      failedPinAttempts: intField('failedPinAttempts', 0),
      pinLockedUntil: dateField('pinLockedUntil'),
      localDirty: boolField('localDirty', false),
      secretsPersisted: boolField('secretsPersisted', true),
      lastSyncAt: dateField('lastSyncAt'),
      lastBackupAt: dateField('lastBackupAt'),
      showLineNumbers: boolField('showLineNumbers', false),
      alternateLineBackgrounds: boolField('alternateLineBackgrounds', false),
      readerFontSize: doubleField('readerFontSize', 18).clamp(12, 36),
      readerTheme:
          const {
            'day',
            'sepia',
            'night',
          }.contains(stringField('readerTheme', 'day'))
          ? stringField('readerTheme', 'day')
          : 'day',
    );
  }
}

class LocalSettingsStore {
  LocalSettingsStore._(this.file, this.settings);

  final File file;
  LocalSettings settings;

  static Future<LocalSettingsStore> open(Directory appDataDir) async {
    final file = File('${appDataDir.path}/settings.json');
    if (!await file.exists()) {
      return LocalSettingsStore._(file, LocalSettings());
    }
    final text = await file.readAsString();
    final Object? decoded;
    try {
      decoded = jsonDecode(text);
    } on FormatException catch (error) {
      throw SettingsException('settings.json повреждён: ${error.message}');
    }
    return LocalSettingsStore._(file, LocalSettings.fromJson(decoded));
  }

  Future<void> save() async {
    await AtomicFile.writeString(
      file,
      '${const JsonEncoder.withIndent('  ').convert(settings.toJson())}\n',
    );
  }
}
