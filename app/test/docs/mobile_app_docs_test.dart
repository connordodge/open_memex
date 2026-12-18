// Source scans of the docs WI #257 (A8, Spec #248 Req 6, rulings D7 (7), D17)
// writes: the Mobile app section of docs/hosted-vault.md, the TestFlight
// part of docs/releasing.md and README.md's "What's deferred" list. cwd is
// app/, so repo files are found with repoRoot().
//
// The prose is read by hand; these tests pin the facts that can be checked:
// every feature the Mobile app section must name, both D7 (7) warnings, the
// uninstall and residual-risk text, the one-time pieces, every env var and
// keychain item the release script reads (cross-checked against the script's
// --help), invented examples only, and an unchanged GLOSSARY.md.
//
// Phrases are matched on flattened text: lower case, emphasis and code marks
// removed, runs of white space collapsed. Labels the app shows are also
// looked up in app/lib, so the docs cannot name a button the app lacks.
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';

import '../release/support/script_harness.dart';

const _hosted = 'docs/hosted-vault.md';
const _releasing = 'docs/releasing.md';
const _readme = 'README.md';
const _glossary = 'GLOSSARY.md';
const _script = 'scripts/release/ios-testflight.sh';

/// The path the Leak check reads as a home path, built at runtime.
final _vaultsHome = ['', 'vaults', 'home', ''].join('/');

/// Every env var the release script reads and the keychain item (service)
/// behind it. The keychain account is always `open-memex`.
const _envVars = [
  'MEMEX_TESTFLIGHT_TEAM_ID',
  'MEMEX_TESTFLIGHT_KEY_ID',
  'MEMEX_TESTFLIGHT_ISSUER_ID',
  'MEMEX_TESTFLIGHT_KEY_P8_BASE64',
];
const _services = [
  'open-memex-testflight-team-id',
  'open-memex-testflight-key-id',
  'open-memex-testflight-issuer-id',
  'open-memex-testflight-key-p8-base64',
];

/// [glossary] without its "Web link" entry (Spec #296, WI #298) and its
/// "Live preview" entry (Spec #299 Req 22, WI #304 rewords it): each term,
/// its definition, its _Avoid_ line and the blank line after them.
String _withoutWebLinkEntry(String glossary) => glossary
    .replaceFirst(RegExp(r'\*\*Web link\*\*:\n[^\n]+\n_Avoid_:[^\n]*\n\n'), '')
    .replaceFirst(
      RegExp(r'\*\*Live preview\*\*:\n[^\n]+\n_Avoid_:[^\n]*\n\n'),
      '',
    );

String _read(String rel) {
  final f = File('${repoRoot()}/$rel');
  expect(f.existsSync(), isTrue, reason: '$rel exists');
  return f.readAsStringSync();
}

/// Lower case, `*`, `_`-emphasis-free, backticks removed, curly quotes made
/// straight, white space collapsed.
String _flat(String md) => md
    .replaceAll('`', '')
    .replaceAll('*', '')
    .replaceAll('’', "'")
    .replaceAll('“', '"')
    .replaceAll('”', '"')
    .replaceAll(RegExp(r'\s+'), ' ')
    .toLowerCase();

int _level(String line) {
  final m = RegExp(r'^(#{1,6}) ').firstMatch(line);
  return m == null ? 0 : m.group(1)!.length;
}

/// The lines from the first heading that matches [title] to the next heading
/// of the same or a higher level (its own subsections included), outside
/// code fences. Null when there is no such heading.
String? _section(String md, RegExp title) {
  final lines = md.split('\n');
  var fenced = false;
  int? start;
  var level = 0;
  for (var i = 0; i < lines.length; i++) {
    final line = lines[i];
    if (line.startsWith('```')) {
      fenced = !fenced;
      continue;
    }
    if (fenced) continue;
    final l = _level(line);
    if (l == 0) continue;
    if (start == null) {
      if (title.hasMatch(line.replaceFirst(RegExp(r'^#+ '), ''))) {
        start = i;
        level = l;
      }
    } else if (l <= level) {
      return lines.sublist(start, i).join('\n');
    }
  }
  return start == null ? null : lines.sublist(start).join('\n');
}

/// The lines of every heading of [md] outside code fences.
List<String> _headings(String md) {
  final out = <String>[];
  var fenced = false;
  for (final line in md.split('\n')) {
    if (line.startsWith('```')) fenced = !fenced;
    if (!fenced && _level(line) > 0) out.add(line);
  }
  return out;
}

String _mobileSection() {
  final s = _section(_read(_hosted), RegExp(r'^Mobile app\b'));
  expect(s, isNotNull, reason: '$_hosted has a Mobile app section');
  return s!;
}

/// Every .dart file under app/lib/[sub], one string.
String _source(String sub) {
  final buf = StringBuffer();
  for (final e in Directory(
    '${repoRoot()}/app/lib/$sub',
  ).listSync(recursive: true)) {
    if (e is File && e.path.endsWith('.dart')) {
      buf.writeln(e.readAsStringSync());
    }
  }
  return buf.toString();
}

/// The mobile app's code. Labels the docs name for the mobile app are looked
/// up here only: the desktop app shares words like Today, Tags and Retry, so
/// a lookup in all of app/lib would pass with the mobile label gone.
String _appSource() => _source('src/mobile');

/// Everything under app/lib, for the desktop app's own labels.
String _desktopSource() => _source('src');

/// One file under app/lib/src/mobile.
String _mobileFile(String rel) {
  final f = File('${repoRoot()}/app/lib/src/mobile/$rel');
  expect(f.existsSync(), isTrue, reason: '$rel exists');
  return f.readAsStringSync();
}

void _expectPhrases(String flat, List<String> phrases, String where) {
  for (final p in phrases) {
    expect(flat, contains(p), reason: '$where names `$p`');
  }
}

void _expectPattern(String flat, String pattern, String why) {
  expect(
    RegExp(pattern).hasMatch(flat),
    isTrue,
    reason: '$why (pattern /$pattern/ in: $flat)',
  );
}

/// A team id or key id shape: ten upper-case letters and digits, both kinds.
final _idShape = RegExp(
  r'(?<![A-Za-z0-9_])(?=[A-Z0-9]*\d)(?=[A-Z0-9]*[A-Z])[A-Z0-9]{10}(?![A-Za-z0-9_])',
);

void main() {
  group('hosted-vault Mobile app section', () {
    test('hosted-vault has one Mobile app section before Troubleshooting', () {
      final heads = _headings(_read(_hosted));
      final mobile = [
        for (var i = 0; i < heads.length; i++)
          if (heads[i].startsWith('## Mobile app')) i,
      ];
      expect(mobile, hasLength(1), reason: 'one `## Mobile app` heading');
      final trouble = heads.indexWhere(
        (h) => h.startsWith('## Troubleshooting'),
      );
      expect(trouble, isNonNegative);
      expect(mobile.single, lessThan(trouble));
      expect(_mobileSection().length, greaterThan(800));
    });

    test('the Mobile app section uses the glossary terms', () {
      final flat = _flat(_mobileSection());
      _expectPhrases(flat, [
        'mobile app',
        'desktop app',
        'connect code',
        'hosted vault',
        'vault server',
      ], 'the Mobile app section');
    });

    test('the Mobile app section uses none of the avoided terms', () {
      final flat = _flat(_mobileSection());
      for (final term in [
        'phone app',
        'ios client',
        'companion app',
        'mac client',
        'pairing code',
        'qr login',
        'link code',
      ]) {
        expect(flat, isNot(contains(term)), reason: 'avoided term `$term`');
      }
    });

    test('the Mobile app section names the connect code route: the desktop sheet, the scanner and the Camera app confirm', () {
      final flat = _flat(_mobileSection());
      _expectPhrases(flat, [
        'connect a phone or ipad…',
        'scan connect code',
        'camera app',
      ], 'the Mobile app section');
      _expectPattern(
        flat,
        r'(confirm|confirmation)',
        'the Camera app link asks for a confirm',
      );
      expect(_desktopSource(), contains('connect a phone or iPad…'));
      expect(_appSource(), contains('Scan connect code'));
    });

    test(
      'the Mobile app section names Enter manually and the Tailscale address',
      () {
        final flat = _flat(_mobileSection());
        _expectPhrases(flat, [
          'enter manually',
          'tailscale address',
        ], 'the Mobile app section');
        expect(_appSource(), contains('Enter manually'));
      },
    );

    test('the Mobile app section names the six tabs and search', () {
      final section = _mobileSection();
      for (final tab in ['Today', 'Days', 'Topics', 'Notes', 'Tags', 'Maps']) {
        expect(
          RegExp('\\b$tab\\b').hasMatch(section),
          isTrue,
          reason: 'names the $tab tab',
        );
      }
      expect(_flat(section), contains('search'));
      final tabBar = _mobileFile('shell/mobile_tab_bar.dart');
      for (final label in [
        "'Today'",
        "'Days'",
        "'Topics'",
        "'Notes'",
        "'Tags'",
        "'Maps'",
      ]) {
        expect(tabBar, contains(label), reason: 'the app has a $label tab');
      }
      _expectPattern(
        _flat(section),
        r'six tabs.{0,80}bottom',
        'the tabs run along the bottom',
      );
      expect(_mobileFile('shell/mobile_chrome.dart'), contains("'Search'"));
    });

    test('the Mobile app section names the read view, the editor and the accessory bar', () {
      final flat = _flat(_mobileSection());
      _expectPhrases(flat, [
        'read view',
        'editor',
        'accessory bar',
      ], 'the Mobile app section');
      _expectPattern(
        flat,
        r'opening a note shows the read view',
        'opening a note shows the read view',
      );
      _expectPattern(
        flat,
        r'above the keyboard an accessory bar holds',
        'the accessory bar sits above the keyboard',
      );
      _expectPattern(
        flat,
        r'the editor saves as you type',
        'the editor saves as you type',
      );
    });

    test('the Mobile app section puts Edit in the top bar, not in the note menu, and says the largest text sizes hide it', () {
      final section = _mobileSection();
      final flat = _flat(section);
      _expectPattern(
        flat,
        r'choose edit in the top bar to open the editor',
        'Edit is a top bar button',
      );
      expect(
        flat,
        isNot(matches(RegExp(r'edit in the (note.s )?(menu|more)'))),
        reason: 'Edit is not described as a menu item',
      );
      _expectPattern(
        flat,
        r'largest text sizes.{0,40}hides edit.{0,60}tapping the note.s text opens the editor',
        'at the largest text sizes tapping the text opens the editor',
      );
      final note = _mobileFile('note/note_screen.dart');
      expect(
        note,
        contains("MobileNavTextButton(label: 'Edit'"),
        reason: 'the note screen has the Edit button in its nav bar',
      );
      expect(
        note,
        contains(
          'if (mobileLargeText(context)) return const SizedBox.shrink();',
        ),
        reason: 'the Edit button is hidden at large text',
      );
      expect(
        _mobileFile('read/read_view.dart'),
        contains("hint: 'Edit'"),
        reason: 'the read view opens the editor on a tap',
      );
    });

    test('the Mobile app section names new, rename, delete and photos', () {
      final flat = _flat(_mobileSection());
      _expectPhrases(flat, [
        'new note',
        'rename',
        'delete',
        'photo',
        'add photo',
      ], 'the Mobile app section');
      _expectPattern(
        flat,
        r'choose new note on the notes tab to start a note',
        'New note starts a note on the Notes tab',
      );
      _expectPattern(
        flat,
        r'the note.s menu, the more button in the top bar, has edit, rename and delete…; a daily note has no menu\. delete… asks first \(cancel or delete\) and leaves wikilinks to the note as unresolved links, and rename and delete… are disabled with "needs a connection to <server>" while the server cannot be reached',
        'the note menu has Edit, Rename and Delete…, delete asks first',
      );
      _expectPattern(
        flat,
        r'add photo in the accessory bar takes a photo or picks one from your library, and puts it in the note at the caret',
        'Add photo takes or picks a photo and puts it at the caret',
      );
      _expectPattern(
        flat,
        r'a photo you add while the server cannot be reached waits with its note',
        'a photo added offline waits with its note',
      );
      // #373 (TEST-CHANGE): New note is an item of the Notes "+" menu.
      expect(_mobileFile('lists/new_menu.dart'), contains("'New note'"));
      expect(_mobileFile('editor/accessory_bar.dart'), contains("'Add photo'"));
    });

    // The docs cannot name a menu item or message the app lacks: the shipped
    // labels are read from #263's mobile/note/note_actions.dart, always (no
    // existence guard, no skip). Not mapped to an AC row: the docs sentence
    // itself is pinned by the test above.
    test('the note menu labels the docs name exist in the app source', () {
      final src = File(
        '${repoRoot()}/app/lib/src/mobile/note/note_actions.dart',
      ).readAsStringSync();
      for (final label in ["'Edit'", "'Rename'", "'Delete…'"]) {
        expect(src, contains('label: $label'), reason: 'note menu $label');
      }
      expect(src, contains("label: 'Cancel'"));
      expect(src, contains("label: 'Delete'"));
      expect(
        File('${repoRoot()}/app/lib/src/state/mobile/note_actions_state.dart')
            .readAsStringSync(),
        contains("'Needs a connection to \$server'"),
      );
      expect(_mobileFile('note/note_screen.dart'), contains("label: 'More'"));
    });

    test('the Mobile app section names the unsent queue and conflicts with the labels the app shows', () {
      final flat = _flat(_mobileSection());
      _expectPhrases(flat, [
        'not saved to',
        'conflict',
        'reload from',
        'copy my text',
      ], 'the Mobile app section');
      _expectPattern(
        flat,
        r'(queue|survive[sd]? (a |an )?(quit|restart|kill|relaunch))',
        'the unsent queue is named and said to be durable',
      );
      expect(
        _mobileFile('editor/mobile_editor.dart'),
        contains('Not saved to \$server yet'),
      );
      final conflict = _mobileFile('editor/conflict_view.dart');
      expect(conflict, contains('Reload from \$server'));
      expect(conflict, contains("'Copy my text'"));
    });

    test('the Mobile app section names the held Today create and the conflict block labels the app shows', () {
      final flat = _flat(_mobileSection());
      _expectPattern(
        flat,
        r'a first edit to today in a vault you.ve switched away from is sent the next time you open that vault\.',
        'a first edit to Today in a vault switched away from is sent when that vault is opened',
      );
      expect(
        flat,
        isNot(contains('is held until you open that vault')),
        reason: 'the held Today create has one sentence, the ruled one',
      );
      _expectPattern(
        flat,
        r'your lines under "this iphone" \(or "this ipad"\) and the server.s lines under "on <server>"',
        'the conflict view labels both blocks',
      );
      final conflict = _mobileFile('editor/conflict_view.dart');
      expect(conflict, contains("'THIS \${device.toUpperCase()}'"));
      expect(conflict, contains("'ON \${server.toUpperCase()}'"));
    });

    test(
      'the Mobile app section lists every accessory bar button the app has',
      () {
        final section = _mobileSection();
        final lib = _mobileFile('editor/accessory_bar.dart');
        for (final label in [
          'Link to note',
          'Tag',
          'Checklist',
          'Bullet list',
          'Indent',
          'Outdent',
          'Add photo',
        ]) {
          expect(section, contains(label), reason: 'the docs name $label');
          expect(
            lib,
            contains("'$label'"),
            reason: 'the app has a $label button',
          );
        }
      },
    );

    test('the Mobile app section says the queue survives a quit and a restart and names the Retry button', () {
      final section = _mobileSection();
      final flat = _flat(section);
      _expectPattern(
        flat,
        r'durable.{0,80}survives quitting the app and restarting the phone',
        'the queue is durable across a quit and a phone restart',
      );
      _expectPattern(
        flat,
        r'retry button tries the server once',
        'the banner has a Retry button that tries the server once',
      );
      expect(_mobileFile('shell/mobile_banner.dart'), contains("'Retry'"));
    });

    test('the Mobile app section names the server sheet and the iPad two-column layout', () {
      final flat = _flat(_mobileSection());
      _expectPhrases(flat, ['server sheet', 'ipad'], 'the Mobile app section');
      _expectPattern(flat, r'two[- ]column', 'the iPad layout has two columns');
      _expectPattern(flat, r'edit.{0,20}url', 'the server sheet edits a URL');
      _expectPattern(
        flat,
        r'remov(e|ing) (a |the )?server',
        'a server is removed',
      );
    });

    test('the Mobile app section quotes the server sheet labels the app shows', () {
      final section = _mobileSection();
      final sheet = _mobileFile('servers/server_sheet.dart');
      for (final (doc, code) in [
        ('titled Vaults', "title: 'Vaults'"),
        ('"Connect another server"', "label: 'Connect another server'"),
        ('"Edit server URL"', "label: 'Edit server URL'"),
        ('"Remove server…"', "label: 'Remove server…'"),
      ]) {
        expect(section, contains(doc), reason: 'the docs quote $doc');
        expect(sheet, contains(code), reason: 'the server sheet has $code');
      }
      _expectPattern(
        _flat(section),
        r'the vault chip at the top shows the open vault.s name, with a badge that counts the unsent saves and photos on that server',
        'the vault chip and its badge',
      );
      expect(
        _mobileFile('servers/vault_chip.dart'),
        isNotEmpty,
        reason: 'the vault chip exists',
      );
      expect(
        _flat(section),
        contains(
          'use "remove server…" in the server sheet before you delete the app',
        ),
        reason: 'the uninstall advice quotes the sheet label',
      );
    });

    test('the Mobile app section says plain HTTP is for a trusted LAN or tailnet only', () {
      final flat = _flat(_mobileSection());
      _expectPhrases(flat, [
        'plain http',
        'trusted lan or tailnet',
      ], 'the Mobile app section');
    });

    test('the Mobile app section warns that a code gives full access until the token is rotated, and to rotate after a leaked photo or screenshot', () {
      final section = _mobileSection();
      final flat = _flat(section);
      _expectPhrases(flat, [
        'full access to every vault',
        'photo or screenshot',
      ], 'the Mobile app section');
      _expectPattern(
        flat,
        r'until .{0,60}rotated',
        'access lasts until rotation',
      );
      _expectPattern(
        flat,
        r'rotate (the|your) (access )?token',
        'it says to rotate',
      );
      expect(
        section,
        contains('#the-access-token-and-rotating-it'),
        reason: 'links to the rotation steps',
      );
    });

    test('the Mobile app section warns that a LAN IP URL on a roaming phone sends the token in clear', () {
      final flat = _flat(_mobileSection());
      _expectPhrases(flat, [
        'in clear',
        'use the tailscale address',
      ], 'the Mobile app section');
      _expectPattern(flat, r'roam', 'it names a phone that roams');
      _expectPattern(flat, r'lan[- ]ip', 'it names a LAN IP URL');
    });

    test('the Mobile app section says tokens survive an app uninstall and to remove the server first', () {
      final flat = _flat(_mobileSection());
      _expectPattern(
        flat,
        r'survives? (an? |the )?(app )?(un)?install',
        'tokens survive an uninstall',
      );
      _expectPattern(
        flat,
        r'remove (the|that|a) server (in the app )?first',
        'it says to remove the server first',
      );
      expect(flat, contains('keychain'));
    });

    test('the Mobile app section names the accepted residual risks', () {
      final flat = _flat(_mobileSection());
      _expectPhrases(flat, [
        'openmemex',
        'another app',
        'local network',
        'probe',
      ], 'the Mobile app section');
      _expectPattern(
        flat,
        r'another app.{0,120}openmemex|openmemex.{0,120}another app',
        'another app could claim the openmemex scheme',
      );
      _expectPattern(
        flat,
        r'local network.{0,200}fail|fail.{0,200}local network',
        'the first probe can fail while the Local Network prompt is up',
      );
    });

    test('the Mobile app section uses invented examples only', () {
      final section = _mobileSection();
      expect(section, isNot(contains(_vaultsHome)));
      final home = RegExp(r'/(?:Users|home)/[^/\s]+/');
      expect(home.hasMatch(section), isFalse, reason: 'no home path');
      for (final m in RegExp(
        r'http://(\d+\.\d+\.\d+\.\d+)',
      ).allMatches(section)) {
        expect(
          ['100.101.102.103', '192.168.1.20'],
          contains(m.group(1)),
          reason: 'only the invented addresses',
        );
      }
      expect(
        _idShape.allMatches(section).map((m) => m.group(0)).toList(),
        isEmpty,
        reason: 'no team id or key id',
      );
    });
  });

  group('releasing TestFlight step', () {
    String releasing() => _read(_releasing);

    test('releasing has a TestFlight heading', () {
      expect(
        _headings(releasing())
            .where((h) => h.toLowerCase().contains('testflight')),
        isNotEmpty,
      );
    });

    test('releasing runs scripts/release/ios-testflight.sh at staging and has no release.yml iOS job', () {
      final doc = releasing();
      final flat = _flat(doc);
      expect(doc, contains(_script));
      _expectPhrases(flat, ['staging', 'testflight'], _releasing);
      _expectPattern(flat, r'no ios job', 'it says release.yml has no iOS job');
      expect(flat, contains('release.yml'));
      _expectPattern(
        flat,
        r'(from|on) this mac',
        'the upload is from this Mac',
      );
      expect(
        File('${repoRoot()}/$_script').existsSync(),
        isTrue,
        reason: 'the script the doc names exists',
      );
    });

    test('releasing lists the one-time pieces: Xcode, bundle id, app record with Mac availability off, API key, internal group', () {
      final doc = releasing();
      final flat = _flat(doc);
      _expectPattern(flat, r'xcode.{0,60}signed in', 'Xcode is signed in');
      expect(doc, contains('dev.openmemex.openMemexApp'));
      _expectPattern(
        flat,
        r'app store connect.{0,80}open memex',
        'the App Store Connect app record named Open Memex',
      );
      _expectPattern(
        flat,
        r'mac availability.{0,80}off|off.{0,40}mac availability',
        'Mac availability is off',
      );
      _expectPhrases(flat, [
        'apple silicon',
        'api key',
        'app manager',
        'keychain',
      ], _releasing);
      _expectPattern(
        flat,
        r'internal.{0,40}(group|testing)',
        'an internal TestFlight group',
      );
    });

    test(
      'releasing names the accepted residual risk of the current Xcode SDK',
      () {
        final flat = _flat(releasing());
        _expectPattern(
          flat,
          r'current xcode',
          'uploads need the current Xcode SDK',
        );
        _expectPattern(flat, r'itms-\d+|sdk', 'it names the SDK requirement');
      },
    );

    test('releasing names every env var and every keychain item the script reads and shows the security command to add each', () {
      final doc = releasing();
      for (final v in _envVars) {
        expect(doc, contains(v), reason: 'names $v');
      }
      for (final s in _services) {
        expect(doc, contains(s), reason: 'names the keychain item $s');
        final line = doc
            .replaceAll('\\\n', ' ')
            .split('\n')
            .where((l) => l.contains('add-generic-password') && l.contains(s))
            .toList();
        expect(line, isNotEmpty, reason: 'an add-generic-password for $s');
        expect(
          line.first,
          contains('-a open-memex'),
          reason: 'the account is open-memex',
        );
        expect(line.first, contains('-s $s'));
      }
      expect(doc, isNot(contains(_vaultsHome)));
    });

    test(
      'releasing and the script help name the same env vars and keychain items',
      () async {
        final iso = await isolatedEnv();
        final r = await runScript(
          _script,
          ['--help'],
          env: iso.env,
          workingDirectory: iso.work.path,
        );
        expect(r.exitCode, 0, reason: '$r');
        final doc = releasing();
        final names = RegExp(r'MEMEX_TESTFLIGHT_[A-Z0-9_]+');
        final helpVars = names
            .allMatches(r.output)
            .map((m) => m.group(0))
            .toSet();
        final docVars = names.allMatches(doc).map((m) => m.group(0)).toSet();
        expect(
          helpVars,
          equals(_envVars.toSet()),
          reason: 'the help names them all',
        );
        expect(docVars, equals(helpVars), reason: 'the doc names the same');
        final items = RegExp(r'open-memex-testflight-[a-z0-9-]*[a-z0-9]');
        final helpItems = items
            .allMatches(r.output)
            .map((m) => m.group(0))
            .toSet();
        final docItems = items.allMatches(doc).map((m) => m.group(0)).toSet();
        expect(helpItems, equals(_services.toSet()));
        expect(docItems, equals(helpItems));
      },
    );

    test('releasing uses invented examples only', () {
      final doc = releasing();
      final section = _section(
        doc,
        RegExp(r'testflight', caseSensitive: false),
      );
      expect(section, isNotNull);
      final ids = _idShape
          .allMatches(section!)
          .map((m) => m.group(0))
          .where((s) => s != 'SHA256SUMS')
          .toList();
      expect(ids, isEmpty, reason: 'no team id, key id or issuer id literal');
      final home = RegExp(r'/(?:Users|home)/[^/\s]+/');
      expect(home.hasMatch(section), isFalse, reason: 'no home path');
      expect(section, isNot(contains(_vaultsHome)));
    });
  });

  group('README', () {
    String deferred() {
      final s = _section(_read(_readme), RegExp(r"^What's deferred"));
      expect(s, isNotNull, reason: "README has a What's deferred section");
      return s!;
    }

    test('README no longer lists Mobile platforms as deferred', () {
      expect(_flat(deferred()), isNot(contains('mobile platforms')));
    });

    test(
      'README keeps Windows and Linux deferred and says Android stays deferred',
      () {
        final d = deferred();
        expect(d, contains('Windows / Linux'));
        expect(
          d
              .split('\n')
              .where((l) => l.startsWith('- ') && l.contains('Android')),
          isNotEmpty,
          reason: 'a deferred item names Android',
        );
      },
    );

    test('README says the app runs on macOS, iPhone and iPad and the Mobile app opens hosted vaults only', () {
      final readme = _read(_readme);
      final before = readme.split("## What's deferred").first;
      final flat = _flat(before);
      _expectPattern(
        flat,
        r'macos, iphone and ipad',
        'the app runs on macOS, iPhone and iPad',
      );
      _expectPattern(
        flat,
        r'mobile app.{0,80}hosted vaults only',
        'the Mobile app opens hosted vaults only',
      );
    });
  });

  group('glossary', () {
    test('GLOSSARY.md defines Web link right after Wikilink', () {
      const entry =
          '**Web link**:\n'
          'A markdown link `[text](url)` in a note body whose target is a URL, '
          'not a note. Web links are not wikilinks: they join no notes in the '
          'graph.\n'
          '_Avoid_: hyperlink, external link, URL link\n\n';
      final glossary = _read(_glossary);
      expect(glossary, contains(entry));
      final wikilink = glossary.indexOf('**Wikilink**:');
      expect(wikilink, isNonNegative);
      final nextTerm = glossary.indexOf('\n\n**', wikilink);
      expect(
        glossary.indexOf(entry),
        nextTerm + 2,
        reason: 'Web link is the entry right after Wikilink',
      );
    });

    test('GLOSSARY.md is unchanged by the docs', () async {
      final root = repoRoot();
      final env = <String, String>{
        for (final e in Platform.environment.entries)
          if (!e.key.startsWith('GIT_')) e.key: e.value,
      };
      Future<ProcessResult> git(List<String> args) => Process.run(
        'git',
        args,
        workingDirectory: root,
        environment: env,
        includeParentEnvironment: false,
      );
      final ref = await git([
        'rev-parse',
        '--verify',
        '--quiet',
        'origin/main',
      ]);
      if (ref.exitCode == 0) {
        final base = await git(['merge-base', 'origin/main', 'HEAD']);
        expect(base.exitCode, 0, reason: '${base.stderr}');
        final before = await git([
          'show',
          '${(base.stdout as String).trim()}:$_glossary',
        ]);
        expect(before.exitCode, 0, reason: '${before.stderr}');
        // The docs add nothing: GLOSSARY.md is main's apart from the Web
        // link entry Spec #296 (WI #298) adds and the Live preview entry
        // Spec #299 (WI #304) rewords.
        expect(
          _withoutWebLinkEntry(_read(_glossary)),
          _withoutWebLinkEntry(before.stdout as String),
          reason:
              'GLOSSARY.md differs from main (Web link and Live preview aside)',
        );
      }
      // The pinned heading order holds either way (the cargo and Dart
      // glossary tests read it): Mobile app sits just before Agents sheet,
      // and Releases is last.
      final heads = [
        for (final l in _read(_glossary).split('\n'))
          if (l.startsWith('## ')) l,
      ];
      final mobile = heads.indexOf('## Mobile app (#246)');
      expect(mobile, isNonNegative);
      expect(heads[mobile + 1], '## Agents sheet (#394)');
      expect(heads.last, '## Releases (#356)');
    });
  });
}
