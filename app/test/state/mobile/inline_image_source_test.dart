// WI #260 (B3) AC11, ruling Q1 (image source), D6: the default
// `inlineImageSourceProvider` reads an inline image's bytes through
// `attachmentsProvider` -> `AttachmentsAccess.read` (the hosted
// attachments route on a hosted vault), with no status label, and reads
// again on every load (Retry).
import 'dart:typed_data';

import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:open_memex_app/src/state/attachments_state.dart';
import 'package:open_memex_app/src/state/mobile/inline_image_source.dart';
import 'package:open_memex_app/src/vault_access/attachments_access.dart';

import '../../support/attachments_fakes.dart';

const _path =
    'objects/ab/ab12340000000000000000000000000000000000000000000000000000000000/IMG_2041.jpg';

void main() {
  late FakeAttachmentsAccess attachments;
  late ProviderContainer container;

  setUp(() {
    attachments = FakeAttachmentsAccess();
    container = ProviderContainer(
      overrides: [attachmentsProvider.overrideWithValue(attachments)],
    );
    addTearDown(container.dispose);
  });

  InlineImageSource sourceFor(String noteId, String path) =>
      container.read(inlineImageSourceProvider((noteId: noteId, path: path)));

  group('AC11 inline image source', () {
    test('the default inline image source reads the attachment bytes through AttachmentsAccess', () async {
      final bytes = Uint8List.fromList([for (var i = 0; i < 16; i++) i * 3]);
      attachments.readResults.add(AttachmentBytes(bytes));

      final source = sourceFor('01M5RDPH0T0N0TE00000000009', _path);
      final result = await source.load();

      expect(attachments.readCalls, [_path]);
      expect(result, isA<AttachmentBytes>());
      expect((result as AttachmentBytes).bytes, bytes);
      expect(source.statusLabel, isNull);
    });

    test('the default source passes a failed read through', () async {
      attachments.readResults.add(
        const AttachmentReadFailed(AttachmentLookupFailure.offline),
      );

      final result = await sourceFor('n1', _path).load();

      expect(attachments.readCalls, [_path]);
      expect(result, isA<AttachmentReadFailed>());
      expect(
        (result as AttachmentReadFailed).failure,
        AttachmentLookupFailure.offline,
      );
    });

    test('each load of the default source reads again', () async {
      attachments.readResults
        ..add(const AttachmentReadFailed(AttachmentLookupFailure.missing))
        ..add(AttachmentBytes(Uint8List.fromList([1, 2, 3])));
      final source = sourceFor('n1', _path);

      final first = await source.load();
      final second = await source.load();

      expect(attachments.readCalls, [_path, _path]);
      expect(first, isA<AttachmentReadFailed>());
      expect(second, isA<AttachmentBytes>());
    });

    test('the source is keyed by note id and attachment path', () async {
      const other =
          'objects/cd/cd56780000000000000000000000000000000000000000000000000000000000/b.png';
      await sourceFor('n1', _path).load();
      await sourceFor('n2', other).load();

      expect(attachments.readCalls, [_path, other]);
    });
  });
}
