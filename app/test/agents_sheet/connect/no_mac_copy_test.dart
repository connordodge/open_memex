// WI #217 (U4) AC 9: no copy in the WI's touched files says "Mac". The app
// names "this computer" and its "keychain" instead (Spec #197 R67; ruling
// D29). Scans every string literal (comments dropped) of the touch set's
// Dart files under lib/; an identifier such as `MacOsOptions` is no copy.
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:path/path.dart' as p;

/// The WI's touched production files (directories are scanned recursively).
const _touchSet = [
  'lib/src/widgets/agents_sheet',
  'lib/src/agents_sheet/connect',
  'lib/src/widgets/hosted/connect_server_dialog.dart',
  'lib/src/vault_access/hosted/hosted_client.dart',
  'lib/src/state/vault_open_hosted.dart',
  'lib/src/state/token_store.dart',
];

/// [source] with `//` comments removed (a `//` inside a string literal is
/// kept: the scan walks quotes).
String _withoutComments(String source) {
  final out = StringBuffer();
  String? quote;
  for (var i = 0; i < source.length; i++) {
    final c = source[i];
    if (quote != null) {
      out.write(c);
      if (c == r'\' && i + 1 < source.length) {
        out.write(source[++i]);
      } else if (c == quote) {
        quote = null;
      }
      continue;
    }
    if (c == "'" || c == '"') {
      quote = c;
      out.write(c);
      continue;
    }
    if (c == '/' && i + 1 < source.length && source[i + 1] == '/') {
      while (i < source.length && source[i] != '\n') {
        i++;
      }
      out.write('\n');
      continue;
    }
    out.write(c);
  }
  return out.toString();
}

final _singleQuoted = RegExp(r"'(?:[^'\\\n]|\\.)*'");
final _doubleQuoted = RegExp(r'"(?:[^"\\\n]|\\.)*"');
final _literal = RegExp('${_singleQuoted.pattern}|${_doubleQuoted.pattern}');
final _mac = RegExp(r'\bMac\b');

List<File> _files() => [
  for (final path in _touchSet)
    if (FileSystemEntity.isDirectorySync(path))
      ...Directory(path)
          .listSync(recursive: true)
          .whereType<File>()
          .where((f) => f.path.endsWith('.dart'))
    else
      File(path),
];

void main() {
  test('no string literal in the touched files says Mac', () {
    final files = _files();
    expect(files.length, greaterThan(6), reason: 'the touch set was found');
    final hits = <String>[];
    for (final file in files) {
      final source = _withoutComments(file.readAsStringSync());
      for (final m in _literal.allMatches(source)) {
        if (_mac.hasMatch(m.group(0)!)) {
          hits.add('${p.normalize(file.path)}: ${m.group(0)}');
        }
      }
    }
    expect(hits, isEmpty);
  });

  test('the Mac scan finds Mac in a literal and ignores comments and names', () {
    final source = _withoutComments('''
// this Mac’s Keychain
const a = MacOsOptions();
const b = 'this Mac’s offset';
const c = "it's a Mac";
const d = 'https://x//y Macintosh';
''');
    final found = [
      for (final m in _literal.allMatches(source))
        if (_mac.hasMatch(m.group(0)!)) m.group(0),
    ];
    expect(found, ["'this Mac’s offset'", '"it\'s a Mac"']);
  });
}
