// WI #255 (A6, Spec #248 Req 51, D4, D11): `attachmentContentHash` is the
// lowercase hex SHA-256 of a photo's bytes, the `<hash>` of its content
// address `objects/<h2>/<hash>/<name>`. Every row of the shared fixture
// `test/fixtures/attachments/content_address.json` is checked here and, with
// `Sha256::digest` and `store_bytes`, in memex-core's
// `tests/attachments_content_address.rs`, so the two can't drift.
import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import 'package:flutter_test/flutter_test.dart';
import 'package:open_memex_app/src/editor/attachment_ref.dart';
import 'package:path/path.dart' as p;

import '../support/wi255_content_address.dart';

void main() {
  group('AC1 attachmentContentHash is the lowercase hex SHA-256', () {
    test('attachmentContentHash of every shared fixture row equals the sha256 memex-core computes', () {
      final rows = wi255ContentAddressRows();
      expect(rows.length, greaterThanOrEqualTo(3));
      for (final row in rows) {
        expect(attachmentContentHash(row.bytes), row.sha256, reason: row.name);
      }
    });

    test(
      'attachmentContentHash is 64 lowercase hex characters for any bytes',
      () {
        final inputs = <List<int>>[
          const <int>[],
          utf8.encode('Waiting for nas'),
          Uint8List.fromList([for (var i = 0; i < 1000; i++) (i * 7) % 256]),
        ];
        for (final bytes in inputs) {
          final h = attachmentContentHash(bytes);
          expect(h, matches(RegExp(r'^[0-9a-f]{64}$')), reason: '$bytes');
        }
      },
    );

    test('attachmentContentHash of the empty input and of abc are the FIPS 180-2 digests', () {
      expect(
        attachmentContentHash(const <int>[]),
        'e3b0c44298fc1c149afbf4c8996fb92427ae41e4649b934ca495991b7852b855',
      );
      expect(
        attachmentContentHash(Uint8List.fromList(utf8.encode('abc'))),
        'ba7816bf8f01cfea414140de5dae2223b00361a396177a9cb410ff61f20015ad',
      );
    });

    test('attachmentContentHash of the same bytes is the same and one changed byte changes it', () {
      final row = wi255ContentAddressRows().first;
      final copy = Uint8List.fromList(row.bytes);
      expect(attachmentContentHash(copy), attachmentContentHash(row.bytes));
      final changed = Uint8List.fromList(row.bytes)..[0] ^= 0x01;
      expect(
        attachmentContentHash(changed),
        isNot(attachmentContentHash(row.bytes)),
      );
      expect(attachmentContentHash(changed), hasLength(64));
    });

    test('the shared fixture is the file memex-core reads', () {
      final rust = File(
        p.join(
          '..',
          'crates',
          'memex-core',
          'tests',
          'attachments_content_address.rs',
        ),
      ).readAsStringSync();
      expect(
        rust,
        contains('app/test/fixtures/attachments/content_address.json'),
      );
      expect(rust, contains('Sha256::digest'));
      // The Dart side reads it through the same path.
      expect(File(wi255ContentAddressFixture).existsSync(), isTrue);
      // The memex-core check must see a lowercase hash for every row too.
      for (final row in wi255ContentAddressRows()) {
        expect(
          attachmentContentHash(row.bytes),
          attachmentContentHash(row.bytes).toLowerCase(),
        );
        expect(attachmentContentHash(row.bytes), isNotEmpty);
      }
    });
  });

  group('AC2 the content address through attachmentMarkdown', () {
    test('attachmentMarkdown of IMG-20261130-091500.jpg and its content hash is the objects h2 sha name image line', () {
      final row = wi255ContentAddressRows().firstWhere(
        (r) => r.name == 'IMG-20261130-091500.jpg',
      );
      final sha = attachmentContentHash(row.bytes);
      final h2 = row.sha256.substring(0, 2);
      expect(
        attachmentMarkdown('IMG-20261130-091500.jpg', sha),
        '![IMG-20261130-091500.jpg]'
        '(objects/$h2/${row.sha256}/IMG-20261130-091500.jpg)',
      );
      expect(attachmentMarkdown(row.name, sha), row.markdown);
    });

    test('attachmentMarkdown of every fixture row and its content hash is the fixture markdown', () {
      for (final row in wi255ContentAddressRows()) {
        expect(
          attachmentMarkdown(row.name, attachmentContentHash(row.bytes)),
          row.markdown,
          reason: row.name,
        );
      }
    });

    test('the content address of a photo parses back to its hash and name', () {
      final row = wi255ContentAddressRows().first;
      final sha = attachmentContentHash(row.bytes);
      final parsed = parseAttachmentPath(
        'objects/${sha.substring(0, 2)}/$sha/${row.name}',
      );
      expect(parsed, isNotNull);
      expect(parsed!.hash, row.sha256);
      expect(parsed.name, row.name);
      expect(parsed.path, row.path);
    });
  });
}
