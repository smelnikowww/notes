import 'package:flutter_test/flutter_test.dart';
import 'package:notes/core/state/attachment_names.dart';
import 'package:notes/core/state/config.dart';

AttachmentMeta meta({
  required String id,
  String name = 'doc.pdf',
  String ext = 'pdf',
  DateTime? createdAt,
}) {
  return AttachmentMeta(
    id: id,
    note: 'Note.txt',
    name: name,
    ext: ext,
    size: 1,
    sha256: 'x',
    createdAt: createdAt,
  );
}

void main() {
  test('sanitizes export names and extensions', () {
    expect(
      AttachmentNames.sanitizeDisplayName('C:\\tmp\\my:file?.pdf'),
      'my_file_.pdf',
    );
    expect(AttachmentNames.sanitizeDisplayName('trailing...  '), 'trailing');
    expect(AttachmentNames.sanitizeDisplayName('..'), 'attachment');
    expect(AttachmentNames.sanitizeDisplayName(''), 'attachment');
    expect(AttachmentNames.extensionOf('photo.PNG'), 'png');
    expect(AttachmentNames.extensionOf('noext'), 'bin');
    expect(AttachmentNames.sanitizeExtension('..TAR/'), 'tar');
    expect(AttachmentNames.sanitizeExtension(''), 'bin');
  });

  test('suggests unique names for duplicate attachment display names', () {
    final first = meta(id: 'a', createdAt: DateTime.utc(2026, 1, 1));
    final second = meta(id: 'b', createdAt: DateTime.utc(2026, 1, 2));
    final third = meta(id: 'c', createdAt: DateTime.utc(2026, 1, 3));
    final siblings = [second, third, first];

    expect(AttachmentNames.suggestExportName(first, siblings), 'doc.pdf');
    expect(AttachmentNames.suggestExportName(second, siblings), 'doc (2).pdf');
    expect(AttachmentNames.suggestExportName(third, siblings), 'doc (3).pdf');
  });

  test('avoids collision with existing suffixed name', () {
    final first = meta(
      id: 'a',
      name: 'doc.pdf',
      createdAt: DateTime.utc(2026, 1, 1),
    );
    final second = meta(
      id: 'b',
      name: 'doc.pdf',
      createdAt: DateTime.utc(2026, 1, 2),
    );
    final alreadySuffixed = meta(
      id: 'c',
      name: 'doc (2).pdf',
      createdAt: DateTime.utc(2026, 1, 3),
    );
    final siblings = [first, second, alreadySuffixed];
    final names = siblings
        .map((item) => AttachmentNames.suggestExportName(item, siblings))
        .toList();
    expect(names.toSet().length, 3);
    expect(names.first, 'doc.pdf');
    expect(names.contains('doc (2).pdf'), isTrue);
  });

  test('falls back to uuid name for empty display names', () {
    final first = meta(id: 'a', name: '', createdAt: DateTime.utc(2026, 1, 1));
    expect(AttachmentNames.suggestExportName(first, [first]), 'a.pdf');
  });
}
