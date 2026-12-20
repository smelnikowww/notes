import 'package:flutter_test/flutter_test.dart';
import 'package:notes/core/state/attachment_preview.dart';
import 'package:notes/core/state/config.dart';

AttachmentMeta _meta(String name, String ext) => AttachmentMeta(
  id: 'id',
  note: 'Заметка.txt',
  name: name,
  ext: ext,
  size: 1,
  sha256: 'x',
);

void main() {
  test('detects image attachments and MIME types case-insensitively', () {
    for (final ext in ['png', 'JPG', 'jpeg', 'gif', 'webp', 'bmp']) {
      final meta = _meta('photo.$ext', ext.toLowerCase());
      expect(AttachmentPreviewSupport.isImage(meta), isTrue, reason: ext);
      expect(
        AttachmentPreviewSupport.mimeType(meta),
        startsWith('image/'),
        reason: ext,
      );
    }
    final byName = _meta('Photo.PNG', '');
    expect(AttachmentPreviewSupport.isImage(byName), isTrue);
    expect(AttachmentPreviewSupport.mimeType(byName), 'image/png');
    final pdf = _meta('doc.pdf', 'pdf');
    expect(AttachmentPreviewSupport.isImage(pdf), isFalse);
    expect(AttachmentPreviewSupport.mimeType(pdf), 'application/pdf');
    final unknown = _meta('data.bin', 'bin');
    expect(AttachmentPreviewSupport.isImage(unknown), isFalse);
    expect(
      AttachmentPreviewSupport.mimeType(unknown),
      'application/octet-stream',
    );
  });
}
