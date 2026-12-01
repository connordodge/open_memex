// WI #249 (A0, D1, D2, Spec #248 Req 3-4): the mobile import boundary, over
// direct imports. Only lib/main.dart imports lib/src/mobile/, and nothing
// under lib/src/mobile/ imports the updater, the desktop editor, the note
// editor, the desktop screens or desktop_drop: their hosts and channels
// start only in the desktop shell. `flutter test` runs with `app/` as the
// working directory.
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:path/path.dart' as p;

/// Every `import` and `export` URI in [source] (comments removed).
List<String> _wi249Directives(String source) {
  final code = source
      .replaceAll(RegExp(r'/\*[\s\S]*?\*/'), '')
      .replaceAll(RegExp(r'//[^\n]*'), '');
  return [
    for (final m in RegExp(
      r'''^\s*(?:import|export)\s+['"]([^'"]+)['"]''',
      multiLine: true,
    ).allMatches(code))
      m.group(1)!,
  ];
}

/// [uri] (as written in [fromFile], a path relative to `app/`) resolved to a
/// path relative to `app/lib`, or the URI itself for another package.
String _wi249Target(String fromFile, String uri) {
  const self = 'package:open_memex_app/';
  if (uri.startsWith(self)) return uri.substring(self.length);
  if (uri.contains(':')) return uri;
  final dir = p.posix.dirname(p.posix.joinAll(p.split(fromFile)));
  return p.posix.relative(
    p.posix.normalize(p.posix.join(dir, uri)),
    from: 'lib',
  );
}

/// The desktop-only code lib/src/mobile/ must not import, as a reason per
/// rule, or null when [target] (from [_wi249Target]) is allowed.
String? _wi249Forbidden(String target) {
  if (target.startsWith('src/updater/')) return 'updater/';
  if (target.startsWith('src/widgets/editor/')) return 'widgets/editor/';
  if (target == 'src/widgets/note_editor.dart') {
    return 'widgets/note_editor.dart';
  }
  if (target.startsWith('src/screens/')) return 'screens/';
  if (target.startsWith('package:desktop_drop/')) return 'desktop_drop';
  return null;
}

/// The forbidden imports of one file: `<uri> (<rule>)`.
List<String> _wi249ForbiddenImports(String file, String source) => [
  for (final uri in _wi249Directives(source))
    if (_wi249Forbidden(_wi249Target(file, uri)) case final rule?)
      '$uri ($rule)',
];

/// Every .dart file under [dir] (relative to `app/`), as posix paths.
List<String> _wi249DartFiles(String dir) => [
  for (final f in Directory(dir).listSync(recursive: true))
    if (f is File && f.path.endsWith('.dart'))
      p.posix.joinAll(p.split(p.normalize(f.path))),
]..sort();

void main() {
  test('only lib main.dart imports lib src mobile and mobile code imports no desktop only code', () {
    // Control fixtures: a forbidden import of each kind is caught, written
    // as a package import or a relative one; allowed imports are not.
    const fixture = 'lib/src/mobile/fixture.dart';
    const caught = '''
import 'package:open_memex_app/src/updater/update_controller.dart';
import '../widgets/editor/live_preview.dart';
import "../widgets/note_editor.dart";
import '../screens/workspace.dart';
import 'package:desktop_drop/desktop_drop.dart';
export '../updater/update_modal.dart';
''';
    expect(_wi249ForbiddenImports(fixture, caught), hasLength(6));
    const allowed = '''
import 'package:material_ui/material_ui.dart';
import '../state/vault_state.dart';
import '../widgets/atoms.dart';
// import '../screens/workspace.dart';
/* import 'package:desktop_drop/desktop_drop.dart'; */
''';
    expect(_wi249ForbiddenImports(fixture, allowed), isEmpty);
    expect(
      _wi249Target('lib/main.dart', 'src/mobile/mobile_app.dart'),
      'src/mobile/mobile_app.dart',
    );

    // Who imports lib/src/mobile/: exactly lib/main.dart.
    final importers = <String>{};
    for (final file in _wi249DartFiles('lib')) {
      if (file.startsWith('lib/src/mobile/')) continue;
      final source = File(file).readAsStringSync();
      for (final uri in _wi249Directives(source)) {
        if (_wi249Target(file, uri).startsWith('src/mobile/')) {
          importers.add(file);
        }
      }
    }
    expect(importers, {'lib/main.dart'});

    // What lib/src/mobile/ imports: nothing desktop-only.
    final mobile = _wi249DartFiles(p.join('lib', 'src', 'mobile'));
    expect(
      mobile,
      containsAll([
        'lib/src/mobile/mobile_app.dart',
        'lib/src/mobile/mobile_overrides.dart',
      ]),
    );
    final offenders = <String>[
      for (final file in mobile)
        for (final hit in _wi249ForbiddenImports(
          file,
          File(file).readAsStringSync(),
        ))
          '$file: $hit',
    ];
    expect(offenders, isEmpty);
  });
}
