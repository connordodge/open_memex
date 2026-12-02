// WI #304 (Spec #299 Req 22, ledger L3): GLOSSARY.md's Live preview entry
// covers the mobile app: markup is hidden except around the caret or
// selection (on the desktop app, the lines they touch; on the mobile app,
// the tokens and heading lines they touch). One entry, no new terms. A
// pure source scan (cwd app/, so the repo file is `../GLOSSARY.md`).
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';

String _glossary() => File('../GLOSSARY.md').readAsStringSync();

/// The Live preview entry: its term line, definition and _Avoid_ line.
String _entry(String glossary) {
  final match = RegExp(r'\*\*Live preview\*\*:\n([^\n]+)\n(_Avoid_:[^\n]*)\n')
      .allMatches(glossary)
      .toList();
  expect(match, hasLength(1), reason: 'one Live preview entry');
  return match.single.group(1)!;
}

/// Lower case, emphasis and code marks removed, white space collapsed.
String _flat(String md) => md
    .replaceAll('`', '')
    .replaceAll('*', '')
    .replaceAll('’', "'")
    .toLowerCase()
    .replaceAll(RegExp(r'\s+'), ' ');

void main() {
  test('the Live preview entry covers the desktop line reveal and the mobile token and heading line reveal', () {
    final glossary = _glossary();
    final definition = _flat(_entry(glossary));
    expect(definition, contains('the caret or selection'));
    expect(definition, contains('desktop app'));
    expect(definition, contains('the lines they touch'));
    expect(definition, contains('mobile app'));
    expect(definition, contains('the tokens and heading lines they touch'));
    expect(
      definition.indexOf('desktop app'),
      lessThan(definition.indexOf('the lines they touch')),
      reason: 'the desktop app reveals lines',
    );
    expect(
      definition.indexOf('mobile app'),
      lessThan(definition.indexOf('the tokens and heading lines')),
      reason: 'the mobile app reveals tokens and heading lines',
    );
    expect(
      definition,
      contains('the saved body is still the plain markdown'),
      reason: 'the rest of the entry stays',
    );
    expect(
      glossary,
      contains('_Avoid_: WYSIWYG, rich text, preview pane, rendered mode\n'),
      reason: 'the _Avoid_ line is unchanged',
    );
  });
}
