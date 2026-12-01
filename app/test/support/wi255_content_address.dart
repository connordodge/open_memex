// WI #255 (A6, Spec #248 Req 51): the shared content-address fixture
// `test/fixtures/attachments/content_address.json`. memex-core's
// `tests/attachments_content_address.rs` reads the same file.
import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import 'package:path/path.dart' as p;

/// The fixture's path, relative to `app/` (where `flutter test` runs).
final wi255ContentAddressFixture = p.join(
  'test',
  'fixtures',
  'attachments',
  'content_address.json',
);

/// One row: a stored [name], its [bytes], their lowercase hex [sha256], the
/// stored [path] `objects/<h2>/<sha256>/<name>` and the reference
/// [markdown].
class Wi255ContentRow {
  Wi255ContentRow({
    required this.name,
    required this.bytes,
    required this.sha256,
    required this.path,
    required this.markdown,
  });

  final String name;
  final Uint8List bytes;
  final String sha256;
  final String path;
  final String markdown;
}

Uint8List _wi255Unhex(String hex) => Uint8List.fromList([
  for (var i = 0; i < hex.length; i += 2)
    int.parse(hex.substring(i, i + 2), radix: 16),
]);

/// Every row of the fixture, in file order.
List<Wi255ContentRow> wi255ContentAddressRows() {
  final json = jsonDecode(
    File(wi255ContentAddressFixture).readAsStringSync(),
  ) as Map<String, Object?>;
  return [
    for (final r
        in (json['rows']! as List<Object?>).cast<Map<String, Object?>>())
      Wi255ContentRow(
        name: r['name']! as String,
        bytes: _wi255Unhex(r['bytes_hex']! as String),
        sha256: r['sha256']! as String,
        path: r['path']! as String,
        markdown: r['markdown']! as String,
      ),
  ];
}

/// The fixture row named [name].
Wi255ContentRow wi255Row(String name) =>
    wi255ContentAddressRows().firstWhere((r) => r.name == name);

/// The photo the A6 tests queue: `IMG-20261130-091500.jpg`.
Wi255ContentRow get wi255Photo => wi255Row('IMG-20261130-091500.jpg');

/// A second photo: `Garden plan 2.png`.
Wi255ContentRow get wi255SecondPhoto => wi255Row('Garden plan 2.png');
