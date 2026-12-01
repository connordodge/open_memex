// Tests for scripts/release/ios-testflight.sh (#257 A8, Spec #248 Req 6,
// ruling D17).
//
// The script builds the iOS release with `flutter build ipa` and uploads it
// to TestFlight with `xcrun altool` from this Mac. Every run uses a fixture
// checkout: a temp tree holding a copy of scripts/release/ and a fixture
// app/pubspec.yaml, so the script finds app/ from its own location and the
// developer's pubspec is never read or written. Fake `flutter`, `xcrun` and
// `security` sit first on PATH. Each fake appends lines to $FAKE_LOG (the
// tool name, then each argument, tab-separated, plus the evidence lines
// below). Nothing is built, signed or uploaded.
//
// The script's contract (what these tests pin):
//   pieces    four values, each read from an env var, else (when the env var
//             is unset or empty) from the login keychain with
//             `security find-generic-password -a open-memex -s <service> -w`:
//               env var                           keychain service
//               MEMEX_TESTFLIGHT_TEAM_ID          open-memex-testflight-team-id
//               MEMEX_TESTFLIGHT_KEY_ID           open-memex-testflight-key-id
//               MEMEX_TESTFLIGHT_ISSUER_ID        open-memex-testflight-issuer-id
//               MEMEX_TESTFLIGHT_KEY_P8_BASE64    open-memex-testflight-key-p8-base64
//             The .p8 is stored as base64 of the file (a keychain password
//             cannot hold the file's newlines reliably). Surrounding
//             whitespace (the newline `security -w` prints) is stripped. An
//             env var wins over the keychain. A missing piece exits non-zero
//             with the env var's name on stderr, before any flutter or xcrun
//             call and before a key file is written.
//   build     in app/: `flutter build ipa --release --build-name <pubspec
//             version before +> --build-number <date -u +%Y%m%d.%H%M%S>`.
//             The team id reaches the build (an --export-options-plist file,
//             DEVELOPMENT_TEAM or an argument: the test only looks for its
//             value anywhere in what the fake flutter saw). pubspec.yaml is
//             never written.
//   upload    `xcrun altool --upload-app --type ios --file <ipa> --apiKey <key
//             id> --apiIssuer <issuer>`, with API_PRIVATE_KEYS_DIR naming a
//             directory that holds `AuthKey_<key id>.p8` (the place altool
//             looks), a mode 0600 file with the decoded key, made in $TMPDIR.
//             Everything the script made in $TMPDIR is gone when it exits,
//             on success, on a failed build and on a failed upload.
//   output    no key material on stdout or stderr or on any command line.
//
// Fixtures never hold a literal leak or a literal private key: the key's
// armor lines and every home path are built at runtime.
@Timeout(Duration(minutes: 4))
library;

import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';

import 'support/script_harness.dart';

const _script = 'scripts/release/ios-testflight.sh';

const _account = 'open-memex';

/// One piece the script needs: its env var and its keychain service.
class _Piece {
  const _Piece(this.envVar, this.service);
  final String envVar;
  final String service;
}

const _teamPiece = _Piece(
  'MEMEX_TESTFLIGHT_TEAM_ID',
  'open-memex-testflight-team-id',
);
const _keyIdPiece = _Piece(
  'MEMEX_TESTFLIGHT_KEY_ID',
  'open-memex-testflight-key-id',
);
const _issuerPiece = _Piece(
  'MEMEX_TESTFLIGHT_ISSUER_ID',
  'open-memex-testflight-issuer-id',
);
const _p8Piece = _Piece(
  'MEMEX_TESTFLIGHT_KEY_P8_BASE64',
  'open-memex-testflight-key-p8-base64',
);
const _pieces = [_teamPiece, _keyIdPiece, _issuerPiece, _p8Piece];

// Invented values. The team id and the key id are shaped like the real ones
// but belong to nobody.
const _teamId = 'TEAM123456';
const _keyId = 'FAKEKEY123';
const _issuerId = '00000000-1111-4222-8333-444444444444';

/// The fixture key: PEM armor built at runtime, a body no real key has.
final _p8Text = [
  ['-----BEGIN', 'PRIVATE KEY-----'].join(' '),
  'RkFLRUtFWUJPRFlMSU5FT05FMDEyMzQ1Njc4OWFiY2RlZmdoaWo',
  'RkFLRUtFWUJPRFlMSU5FVFdPQUJDREVGR0hJSktMTU5PUFFSU1Q',
  ['-----END', 'PRIVATE KEY-----'].join(' '),
  '',
].join('\n');

String get _p8Base64 => base64.encode(utf8.encode(_p8Text));

/// Strings that must never reach stdout, stderr or a command line.
List<String> get _secretFragments => [
  'RkFLRUtFWUJPRFlMSU5FT05FMDEyMzQ1Njc4OWFiY2RlZmdoaWo',
  'RkFLRUtFWUJPRFlMSU5FVFdPQUJDREVGR0hJSktMTU5PUFFSU1Q',
  _p8Base64.substring(0, 32),
];

const _pubspecText =
    '# version: 7.7.7+1 (a comment, not the version)\n'
    'name: open_memex_app\n'
    'description:   "A fixture."   \n'
    'publish_to: none\n'
    'version: 0.8.0+10\n'
    '\n'
    'environment:\n'
    '  sdk: ^3.0.0\n'
    'dependencies:\n'
    '  some_package:\n'
    '    version: 9.9.9+9\n';

const _fakeFlutter = r'''#!/bin/bash
tab() { local o="$1" a; shift; printf '%s' "$o"; for a in "$@"; do printf '\t%s' "$a"; done; printf '\n'; }
tab flutter "$@" >>"$FAKE_LOG"
tab flutter-cwd "$(pwd -P)" >>"$FAKE_LOG"
tab flutter-testflight-env "$(env | grep -c '^MEMEX_TESTFLIGHT_')" >>"$FAKE_LOG"
tab flutter-env "DEVELOPMENT_TEAM=${DEVELOPMENT_TEAM-}" >>"$FAKE_LOG"
tab flutter-env "FLUTTER_XCODE_DEVELOPMENT_TEAM=${FLUTTER_XCODE_DEVELOPMENT_TEAM-}" >>"$FAKE_LOG"
tab flutter-env "FLUTTER_XCODE_DEVELOPMENT_TEAM=${FLUTTER_XCODE_DEVELOPMENT_TEAM-}" >>"$FAKE_LOG"
for a in "$@"; do
  p="${a#*=}"
  case "$p" in
    *.plist) if [ -f "$p" ]; then tab flutter-plist "$p" "$(tr '\n' ' ' <"$p")" >>"$FAKE_LOG"; fi ;;
  esac
done
if [ "${1-}" = build ] && [ "${2-}" = ipa ]; then
  if [ -n "${FAKE_FLUTTER_EXIT-}" ]; then
    echo "flutter: the fake build failed" >&2
    exit "$FAKE_FLUTTER_EXIT"
  fi
  if [ -n "${FAKE_FLUTTER_SLEEP-}" ]; then
    : >"$FAKE_SLEEPING"
    sleep "$FAKE_FLUTTER_SLEEP"
  fi
  mkdir -p build/ios/ipa
  if [ -z "${FAKE_FLUTTER_NO_IPA-}" ]; then
    printf 'FAKE-IPA' >"build/ios/ipa/Open Memex.ipa"
  fi
fi
exit 0
''';

const _fakeXcrun = r'''#!/bin/bash
tab() { local o="$1" a; shift; printf '%s' "$o"; for a in "$@"; do printf '\t%s' "$a"; done; printf '\n'; }
tab xcrun "$@" >>"$FAKE_LOG"
tab xcrun-testflight-env "$(env | grep -c '^MEMEX_TESTFLIGHT_')" >>"$FAKE_LOG"
keyid=""; ipa=""; prev=""
for a in "$@"; do
  case "$prev" in
    --apiKey) keyid="$a" ;;
    --file|-f) ipa="$a" ;;
  esac
  prev="$a"
done
tab xcrun-keys-dir "${API_PRIVATE_KEYS_DIR-}" >>"$FAKE_LOG"
f="${API_PRIVATE_KEYS_DIR-}/AuthKey_${keyid}.p8"
if [ -n "${API_PRIVATE_KEYS_DIR-}" ] && [ -f "$f" ]; then
  mode=$(stat -c %a "$f" 2>/dev/null || stat -f %Lp "$f")
  if cmp -s "$f" "$FAKE_P8_FILE"; then same=same; else same=differs; fi
  tab xcrun-key "$f" "$mode" "$same" >>"$FAKE_LOG"
else
  tab xcrun-key none >>"$FAKE_LOG"
fi
if [ -n "$ipa" ] && [ -f "$ipa" ]; then tab xcrun-ipa "$ipa" exists >>"$FAKE_LOG"; else tab xcrun-ipa "$ipa" missing >>"$FAKE_LOG"; fi
if [ -n "${FAKE_XCRUN_EXIT-}" ]; then
  echo "altool: the fake upload failed" >&2
  exit "$FAKE_XCRUN_EXIT"
fi
echo "No errors uploading the fake build."
exit 0
''';

const _fakeSecurity = r'''#!/bin/bash
tab() { local o="$1" a; shift; printf '%s' "$o"; for a in "$@"; do printf '\t%s' "$a"; done; printf '\n'; }
tab security "$@" >>"$FAKE_LOG"
if [ "${1-}" = find-generic-password ]; then
  service=""; account=""; w=0; prev=""
  for a in "$@"; do
    case "$prev" in -s) service="$a" ;; -a) account="$a" ;; esac
    [ "$a" = -w ] && w=1
    prev="$a"
  done
  f="$FAKE_KEYCHAIN/$account/$service"
  if [ "$w" = 1 ] && [ -f "$f" ]; then
    cat "$f"
    printf '\n'
    exit 0
  fi
  echo "security: SecKeychainSearchCopyNext: The specified item could not be found in the keychain." >&2
  exit 44
fi
exit 1
''';

/// One fixture checkout and its fake tools.
class _Rig {
  _Rig._(
    this.iso,
    this.repo,
    this.app,
    this.bin,
    this.tmp,
    this.log,
    this.keychain,
    this.p8File,
  );

  final IsolatedEnv iso;

  /// The fixture checkout (holds scripts/ and app/).
  final Directory repo;
  final Directory app;
  final Directory bin;

  /// $TMPDIR for the script: it must be empty again when the script exits.
  final Directory tmp;
  final File log;

  /// $FAKE_KEYCHAIN: one file per account and service.
  final Directory keychain;

  /// The fixture key as the fake xcrun compares it.
  final File p8File;

  File get pubspec => File('${app.path}/pubspec.yaml');
  String get scriptPath => '${repo.path}/$_script';

  static Future<_Rig> create({String pubspec = _pubspecText}) async {
    final iso = await isolatedEnv();
    final repo = Directory('${iso.work.path}/repo')..createSync();
    final app = Directory('${repo.path}/app')..createSync();
    final scripts = Directory('${repo.path}/scripts')..createSync();
    final cp = await Process.run('cp', [
      '-Rp',
      '${repoRoot()}/scripts/release',
      '${scripts.path}/release',
    ]);
    if (cp.exitCode != 0) throw StateError('cp failed: ${cp.stderr}');
    File('${app.path}/pubspec.yaml').writeAsStringSync(pubspec);
    final bin = Directory('${iso.work.path}/fakebin')..createSync();
    for (final (name, body) in [
      ('flutter', _fakeFlutter),
      ('xcrun', _fakeXcrun),
      ('security', _fakeSecurity),
    ]) {
      final f = File('${bin.path}/$name')..writeAsStringSync(body);
      await Process.run('chmod', ['755', f.path]);
    }
    final tmp = Directory('${iso.work.path}/tmp')..createSync();
    final log = File('${iso.work.path}/fake.log')..writeAsStringSync('');
    final keychain = Directory('${iso.work.path}/keychain/$_account')
      ..createSync(recursive: true);
    final p8File = File('${iso.work.path}/expected.p8')
      ..writeAsStringSync(_p8Text);
    return _Rig._(iso, repo, app, bin, tmp, log, keychain.parent, p8File);
  }

  /// Puts [value] in the fake keychain for [piece]'s service.
  void keychainSet(_Piece piece, String value) {
    File('${keychain.path}/$_account/${piece.service}')
        .writeAsStringSync(value);
  }

  /// Every piece in the fake keychain.
  void keychainAll() {
    keychainSet(_teamPiece, _teamId);
    keychainSet(_keyIdPiece, _keyId);
    keychainSet(_issuerPiece, _issuerId);
    keychainSet(_p8Piece, _p8Base64);
  }

  /// Every piece as env vars.
  Map<String, String> get allEnv => {
    _teamPiece.envVar: _teamId,
    _keyIdPiece.envVar: _keyId,
    _issuerPiece.envVar: _issuerId,
    _p8Piece.envVar: _p8Base64,
  };

  /// Runs the fixture's copy of the script with [args] in [cwd] (default: the
  /// work dir, never app/, so the script must find app/ itself).
  Future<ScriptResult> run({
    List<String> args = const [],
    Map<String, String> env = const {},
    String? cwd,
    String? timeZone,
    Future<void> Function(Process proc)? whileRunning,
  }) async {
    if (!File(scriptPath).existsSync()) {
      return ScriptResult(127, '', 'script not found: $_script');
    }
    final childEnv = <String, String>{};
    Platform.environment.forEach((k, v) {
      if (k.startsWith('GIT_') ||
          k.startsWith('MEMEX_TESTFLIGHT_') ||
          k == 'API_PRIVATE_KEYS_DIR' ||
          k == 'DEVELOPMENT_TEAM' ||
          k.startsWith('FAKE_') ||
          k == 'TZ') {
        return;
      }
      childEnv[k] = v;
    });
    childEnv
      ..addAll(iso.env)
      ..['PATH'] = '${bin.path}:/usr/bin:/bin:/usr/sbin:/sbin'
      ..['TMPDIR'] = '${tmp.path}/'
      ..['FAKE_LOG'] = log.path
      ..['FAKE_SLEEPING'] = '${iso.work.path}/fake.sleeping'
      ..['FAKE_SLEEPING'] = '${iso.work.path}/fake.sleeping'
      ..['FAKE_KEYCHAIN'] = keychain.path
      ..['FAKE_P8_FILE'] = p8File.path;
    if (timeZone != null) childEnv['TZ'] = timeZone;
    childEnv.addAll(env);
    final proc = await Process.start(
      scriptPath,
      args,
      environment: childEnv,
      includeParentEnvironment: false,
      workingDirectory: cwd ?? iso.work.path,
    );
    if (whileRunning != null) unawaited(whileRunning(proc));
    if (whileRunning != null) unawaited(whileRunning(proc));
    const decoder = Utf8Decoder(allowMalformed: true);
    final out = proc.stdout.transform(decoder).join();
    final err = proc.stderr.transform(decoder).join();
    await proc.stdin.close().catchError((_) {});
    final code = await proc.exitCode.timeout(
      const Duration(minutes: 1),
      onTimeout: () {
        proc.kill(ProcessSignal.sigkill);
        return -9;
      },
    );
    return ScriptResult(code, await out, await err);
  }

  List<String> get logLines => log.readAsLinesSync();

  /// The argument lists of every call the fake [tool] saw.
  List<List<String>> calls(String tool) => [
    for (final l in logLines)
      if (l.split('\t').first == tool) l.split('\t').sublist(1),
  ];

  /// The fake flutter's `build ipa` call, or null.
  List<String>? get buildCall {
    for (final argv in calls('flutter')) {
      if (argv.length >= 2 && argv[0] == 'build' && argv[1] == 'ipa') {
        return argv;
      }
    }
    return null;
  }

  /// Everything left in $TMPDIR (relative paths).
  List<String> get tmpLeftovers => [
    for (final e in tmp.listSync(recursive: true)) e.path,
  ];

  String get logText => log.readAsStringSync();
}

/// The value of [name] in [argv], as `--name value` or `--name=value`.
String? _opt(List<String> argv, String name) {
  for (var i = 0; i < argv.length; i++) {
    if (argv[i] == name && i + 1 < argv.length) return argv[i + 1];
    if (argv[i].startsWith('$name=')) return argv[i].substring(name.length + 1);
  }
  return null;
}

/// The index of the first log line whose tool is [tool], or -1.
int _firstLine(_Rig rig, String tool) =>
    rig.logLines.indexWhere((l) => l.split('\t').first == tool);

/// Parses `YYYYMMDD.HHMMSS` as UTC.
DateTime _parseBuildNumber(String n) => DateTime.utc(
  int.parse(n.substring(0, 4)),
  int.parse(n.substring(4, 6)),
  int.parse(n.substring(6, 8)),
  int.parse(n.substring(9, 11)),
  int.parse(n.substring(11, 13)),
  int.parse(n.substring(13, 15)),
);

Future<void> _expectBuild(
  _Rig rig, {
  required String name,
  String? timeZone,
}) async {
  final before = DateTime.now().toUtc().subtract(const Duration(seconds: 2));
  final r = await rig.run(env: rig.allEnv, timeZone: timeZone);
  final after = DateTime.now().toUtc().add(const Duration(seconds: 2));
  expect(r.exitCode, 0, reason: '$r');
  final build = rig.buildCall;
  expect(build, isNotNull, reason: 'flutter build ipa ran: ${rig.logText}');
  expect(build, contains('--release'));
  expect(_opt(build!, '--build-name'), name);
  final number = _opt(build, '--build-number');
  expect(number, isNotNull, reason: 'a --build-number: $build');
  expect(number, matches(RegExp(r'^\d{8}\.\d{6}$')));
  final stamp = _parseBuildNumber(number!);
  expect(
    stamp.isBefore(before) || stamp.isAfter(after),
    isFalse,
    reason: 'the build number $number is the UTC time of the run',
  );
}

void main() {
  group('build', () {
    test('ios-testflight runs flutter build ipa in app with the pubspec version before the plus and a UTC build number', () async {
      final rig = await _Rig.create();
      await _expectBuild(rig, name: '0.8.0');
      final cwds = rig.calls('flutter-cwd');
      expect(cwds, isNotEmpty);
      expect(
        cwds.first.single,
        Directory(rig.app.path).resolveSymbolicLinksSync(),
        reason: 'flutter runs inside app/',
      );
    });

    test(
      'the build number is the UTC clock whatever the local time zone',
      () async {
        for (final tz in ['Pacific/Kiritimati', 'Pacific/Pago_Pago']) {
          final rig = await _Rig.create();
          await _expectBuild(rig, name: '0.8.0', timeZone: tz);
        }
      },
    );

    for (final (testName, version, expected) in [
      (
        'a pubspec version without a build suffix is the whole build name',
        '2.0.0',
        '2.0.0',
      ),
      (
        'a pre-release pubspec version keeps its pre-release part in the build name',
        '1.2.3-beta.1+77',
        '1.2.3-beta.1',
      ),
    ]) {
      test(testName, () async {
        final rig = await _Rig.create(
          pubspec: _pubspecText.replaceFirst(
            'version: 0.8.0+10',
            'version: $version',
          ),
        );
        await _expectBuild(rig, name: expected);
      });
    }

    test('the build runs before the upload', () async {
      final rig = await _Rig.create();
      final r = await rig.run(env: rig.allEnv);
      expect(r.exitCode, 0, reason: '$r');
      final build = rig.logLines.indexWhere(
        (l) => l.startsWith('flutter\tbuild\tipa'),
      );
      final upload = _firstLine(rig, 'xcrun');
      expect(build, isNonNegative, reason: rig.logText);
      expect(upload, isNonNegative, reason: rig.logText);
      expect(build, lessThan(upload));
    });

    test('a pubspec without a version stops the script before any build and names the pubspec', () async {
      final rig = await _Rig.create(
        pubspec: 'name: open_memex_app\npublish_to: none\n',
      );
      final r = await rig.run(env: rig.allEnv);
      expect(r.exitCode, isNot(0), reason: '$r');
      expect(r.output, contains('pubspec'));
      expect(rig.calls('flutter'), isEmpty);
      expect(rig.calls('xcrun'), isEmpty);
      expect(rig.tmpLeftovers, isEmpty);
    });

    test('the team id reaches the build', () async {
      final rig = await _Rig.create();
      final r = await rig.run(env: rig.allEnv);
      expect(r.exitCode, 0, reason: '$r');
      final flutterLines = rig.logLines
          .where((l) => l.startsWith('flutter'))
          .join('\n');
      expect(
        flutterLines,
        contains(_teamId),
        reason:
            'the fake flutter saw the team id in an argument, a plist or '
            'DEVELOPMENT_TEAM',
      );
    });
  });

  group('pubspec', () {
    test(
      'pubspec.yaml is byte-for-byte unchanged after a successful run',
      () async {
        final rig = await _Rig.create();
        final before = rig.pubspec.readAsBytesSync();
        final r = await rig.run(env: rig.allEnv);
        expect(r.exitCode, 0, reason: '$r');
        expect(rig.pubspec.readAsBytesSync(), before);
        expect(rig.buildCall, isNotNull, reason: 'the build really ran');
      },
    );

    test('pubspec.yaml is byte-for-byte unchanged after a failed build and after a failed upload', () async {
      for (final failure in [
        {'FAKE_FLUTTER_EXIT': '1'},
        {'FAKE_XCRUN_EXIT': '1'},
      ]) {
        final rig = await _Rig.create();
        final before = rig.pubspec.readAsBytesSync();
        final r = await rig.run(env: {...rig.allEnv, ...failure});
        expect(r.exitCode, isNot(0), reason: '$r');
        expect(rig.buildCall, isNotNull, reason: 'the build was tried');
        expect(rig.pubspec.readAsBytesSync(), before, reason: '$failure');
      }
    });

    test('the script writes nothing in app outside build', () async {
      final rig = await _Rig.create();
      final r = await rig.run(env: rig.allEnv);
      expect(r.exitCode, 0, reason: '$r');
      final names = [
        for (final e in rig.app.listSync())
          e.uri.pathSegments.where((s) => s.isNotEmpty).last,
      ]..sort();
      expect(names, ['build', 'pubspec.yaml']);
    });
  });

  group('pieces', () {
    for (final (testName, piece) in [
      (
        'a missing team id stops the script before any build or upload and names it',
        _teamPiece,
      ),
      (
        'a missing key id stops the script before any build or upload and names it',
        _keyIdPiece,
      ),
      (
        'a missing issuer id stops the script before any build or upload and names it',
        _issuerPiece,
      ),
      (
        'a missing key file stops the script before any build or upload and names it',
        _p8Piece,
      ),
    ]) {
      test(testName, () async {
        final rig = await _Rig.create();
        final env = {...rig.allEnv}..remove(piece.envVar);
        final r = await rig.run(env: env);
        expect(r.exitCode, isNot(0), reason: '$r');
        expect(r.stderr, contains(piece.envVar), reason: '$r');
        expect(
          rig.calls('security'),
          contains(
            predicate<List<String>>(
              (argv) => argv.contains(piece.service) && argv.contains('-w'),
              'asked the keychain for ${piece.service}',
            ),
          ),
          reason: 'the keychain is the fallback for ${piece.envVar}',
        );
        expect(rig.calls('xcrun'), isEmpty, reason: 'no upload');
        expect(rig.calls('flutter'), isEmpty, reason: 'no build either');
        expect(rig.tmpLeftovers, isEmpty);
      });
    }

    test('an empty env var counts as missing', () async {
      final rig = await _Rig.create();
      final r = await rig.run(env: {...rig.allEnv, _issuerPiece.envVar: ''});
      expect(r.exitCode, isNot(0), reason: '$r');
      expect(r.stderr, contains(_issuerPiece.envVar));
      expect(rig.calls('xcrun'), isEmpty);
    });

    test(
      'all four pieces come from the keychain when no env var is set',
      () async {
        final rig = await _Rig.create();
        rig.keychainAll();
        final r = await rig.run();
        expect(r.exitCode, 0, reason: '$r');
        for (final piece in _pieces) {
          expect(
            rig.calls('security'),
            contains(
              predicate<List<String>>(
                (argv) =>
                    argv.first == 'find-generic-password' &&
                    _opt(argv, '-s') == piece.service &&
                    _opt(argv, '-a') == _account &&
                    argv.contains('-w'),
                'security find-generic-password -a $_account '
                '-s ${piece.service} -w',
              ),
            ),
            reason: rig.logText,
          );
        }
        final upload = rig.calls('xcrun').single;
        expect(_opt(upload, '--apiKey'), _keyId);
        expect(_opt(upload, '--apiIssuer'), _issuerId);
        expect(
          rig.logLines.where((l) => l.startsWith('flutter')).join('\n'),
          contains(_teamId),
        );
        final key = rig.logLines.firstWhere((l) => l.startsWith('xcrun-key\t'));
        expect(key.split('\t').last, 'same', reason: 'the keychain p8 decodes');
      },
    );

    test('env vars win over the keychain', () async {
      final rig = await _Rig.create();
      for (final piece in _pieces) {
        rig.keychainSet(piece, 'KEYCHAIN-${piece.envVar}');
      }
      final r = await rig.run(env: rig.allEnv);
      expect(r.exitCode, 0, reason: '$r');
      final upload = rig.calls('xcrun').single;
      expect(_opt(upload, '--apiKey'), _keyId);
      expect(_opt(upload, '--apiIssuer'), _issuerId);
      expect(rig.logText, isNot(contains('KEYCHAIN-')));
      final key = rig.logLines.firstWhere((l) => l.startsWith('xcrun-key\t'));
      expect(key.split('\t').last, 'same');
    });
  });

  group('key file', () {
    test('the p8 reaches xcrun as a 0600 AuthKey file in API_PRIVATE_KEYS_DIR and is deleted after a successful run', () async {
      final rig = await _Rig.create();
      final r = await rig.run(env: rig.allEnv);
      expect(r.exitCode, 0, reason: '$r');
      final key = rig.logLines.firstWhere(
        (l) => l.startsWith('xcrun-key\t'),
        orElse: () => '',
      );
      final f = key.split('\t');
      expect(
        f.length,
        4,
        reason:
            'the fake xcrun found AuthKey_$_keyId.p8 in '
            'API_PRIVATE_KEYS_DIR: ${rig.logText}',
      );
      expect(f[2], '600', reason: 'the key file is mode 0600');
      expect(f[3], 'same', reason: 'it holds the decoded key');
      expect(f[1], endsWith('/AuthKey_$_keyId.p8'));
      expect(File(f[1]).existsSync(), isFalse, reason: 'deleted on exit');
      expect(rig.tmpLeftovers, isEmpty);
    });

    test(
      'the p8 is deleted when the upload fails and the script exits non-zero',
      () async {
        final rig = await _Rig.create();
        final r = await rig.run(env: {...rig.allEnv, 'FAKE_XCRUN_EXIT': '3'});
        expect(r.exitCode, isNot(0), reason: '$r');
        final key = rig.logLines.firstWhere(
          (l) => l.startsWith('xcrun-key\t'),
          orElse: () => '',
        );
        final f = key.split('\t');
        expect(f.length, 4, reason: 'xcrun saw the key file: ${rig.logText}');
        expect(f[2], '600');
        expect(File(f[1]).existsSync(), isFalse, reason: 'deleted on exit');
        expect(rig.tmpLeftovers, isEmpty);
      },
    );

    test('a failed build leaves nothing behind and skips the upload', () async {
      final rig = await _Rig.create();
      final r = await rig.run(env: {...rig.allEnv, 'FAKE_FLUTTER_EXIT': '1'});
      expect(r.exitCode, isNot(0), reason: '$r');
      expect(rig.buildCall, isNotNull);
      expect(rig.calls('xcrun'), isEmpty);
      expect(rig.tmpLeftovers, isEmpty);
    });
  });

  group('upload', () {
    test('xcrun altool uploads the ipa with the key id and issuer', () async {
      final rig = await _Rig.create();
      final r = await rig.run(env: rig.allEnv);
      expect(r.exitCode, 0, reason: '$r');
      final upload = rig.calls('xcrun').single;
      expect(upload.first, 'altool');
      expect(upload, contains('--upload-app'));
      expect(_opt(upload, '--type') ?? _opt(upload, '-t'), 'ios');
      final file = _opt(upload, '--file') ?? _opt(upload, '-f');
      expect(file, isNotNull, reason: 'a --file: $upload');
      expect(file, endsWith('.ipa'));
      expect(_opt(upload, '--apiKey'), _keyId);
      expect(_opt(upload, '--apiIssuer'), _issuerId);
      final seen = rig.logLines.firstWhere((l) => l.startsWith('xcrun-ipa'));
      expect(seen.split('\t').last, 'exists', reason: 'the ipa flutter built');
    });

    test('a failed upload is reported and makes the script fail', () async {
      final rig = await _Rig.create();
      final r = await rig.run(env: {...rig.allEnv, 'FAKE_XCRUN_EXIT': '3'});
      expect(r.exitCode, isNot(0), reason: '$r');
      expect(rig.calls('xcrun'), hasLength(1));
    });

    test('no key material reaches stdout, stderr or a command line', () async {
      for (final failure in [
        <String, String>{},
        {'FAKE_XCRUN_EXIT': '3'},
        {'FAKE_FLUTTER_EXIT': '1'},
      ]) {
        for (final fromKeychain in [false, true]) {
          final rig = await _Rig.create();
          if (fromKeychain) rig.keychainAll();
          final r = await rig.run(
            env: {...(fromKeychain ? {} : rig.allEnv), ...failure},
          );
          expect(
            rig.buildCall,
            isNotNull,
            reason: 'the build ran: $failure, keychain=$fromKeychain\n$r',
          );
          expect(
            rig.calls('xcrun').length,
            failure.containsKey('FAKE_FLUTTER_EXIT') ? 0 : 1,
            reason: 'the upload ran unless the build failed: $failure',
          );
          for (final secret in _secretFragments) {
            expect(
              r.output,
              isNot(contains(secret)),
              reason: 'output of $failure, keychain=$fromKeychain',
            );
            for (final l in rig.logLines) {
              if (l.startsWith('xcrun-key\t') || l.startsWith('flutter-env')) {
                continue;
              }
              expect(
                l,
                isNot(contains(secret)),
                reason: 'a command line of $failure, keychain=$fromKeychain',
              );
            }
          }
        }
      }
    });
    test('the four TestFlight variables are not in the environment of flutter or xcrun', () async {
      // The key given as an env var must not reach the build (xcodebuild turns
      // environment into build settings, plugin build phases are third-party
      // code) or the upload as an environment variable.
      for (final fromKeychain in [false, true]) {
        final rig = await _Rig.create();
        if (fromKeychain) rig.keychainAll();
        final r = await rig.run(env: fromKeychain ? {} : rig.allEnv);
        expect(r.exitCode, 0, reason: '$r');
        final flutterSeen = rig.calls('flutter-testflight-env');
        final xcrunSeen = rig.calls('xcrun-testflight-env');
        expect(
          flutterSeen,
          isNotEmpty,
          reason: 'the fake flutter recorded its environment',
        );
        expect(
          xcrunSeen,
          isNotEmpty,
          reason: 'the fake xcrun recorded its environment',
        );
        for (final seen in [...flutterSeen, ...xcrunSeen]) {
          expect(
            seen.single,
            '0',
            reason:
                'no MEMEX_TESTFLIGHT_ variable inherited, '
                'keychain=$fromKeychain\n${rig.logText}',
          );
        }
        expect(
          rig.logText,
          contains(_teamId),
          reason: 'the team id still reaches the build another way',
        );
      }
    });
  });

  group('usage', () {
    test('help lists every env var, every keychain service and the keychain account', () async {
      final rig = await _Rig.create();
      final r = await rig.run(args: ['--help']);
      expect(r.exitCode, 0, reason: '$r');
      final text = r.output;
      for (final piece in _pieces) {
        expect(text, contains(piece.envVar));
        expect(text, contains(piece.service));
      }
      expect(text, contains(_account));
      expect(text, contains('security add-generic-password'));
      expect(rig.calls('flutter'), isEmpty);
      expect(rig.calls('xcrun'), isEmpty);
      expect(rig.tmpLeftovers, isEmpty);
    });

    test('an unknown option exits non-zero and runs nothing', () async {
      final rig = await _Rig.create();
      final r = await rig.run(args: ['--nope'], env: rig.allEnv);
      expect(r.exitCode, 2, reason: '$r');
      expect(r.stderr, contains('--nope'));
      expect(rig.calls('flutter'), isEmpty);
      expect(rig.calls('xcrun'), isEmpty);
    });
  });

  group('hygiene', () {
    String source() {
      final f = File('${repoRoot()}/$_script');
      expect(f.existsSync(), isTrue, reason: '$_script exists');
      return f.readAsStringSync();
    }

    test(
      'the script is a bash script with the executable bit that parses',
      () async {
        final f = File('${repoRoot()}/$_script');
        expect(f.existsSync(), isTrue, reason: '$_script exists');
        expect(source(), startsWith('#!'));
        expect(source().split('\n').first, contains('bash'));
        final mode = f.statSync().mode;
        expect(mode & 0x40, isNonZero, reason: 'owner-executable');
        final r = await Process.run('bash', ['-n', f.path]);
        expect(r.exitCode, 0, reason: '${r.stderr}');
      },
    );

    test('the script has no integration test or flutter drive step', () {
      final src = source();
      expect(
        src,
        isNot(
          contains(
            'integration'
            '_test',
          ),
        ),
      );
      expect(
        src,
        isNot(
          contains(
            'flutter '
            'drive',
          ),
        ),
      );
    });

    test('the script never turns on shell tracing', () {
      final tracing = RegExp(
        r'\bset\s+-[a-zA-Z]*x|\bset\s+-o\s+xtrace|\b(?:ba)?sh\s+(?:-[a-zA-Z]+\s+)*-[a-zA-Z]*x|\bBASH_XTRACEFD\b|\bxtrace\b',
      );
      expect(tracing.hasMatch(source()), isFalse);
    });

    test('the script holds no home path and no team id literal', () {
      final src = source();
      final home = RegExp(r'/(?:Users|home)/[^/\s]+/');
      expect(home.hasMatch(src), isFalse, reason: 'no home path');
      // A team id: ten upper-case letters and digits with both kinds.
      final teamId = RegExp(
        r'(?<![A-Za-z0-9_])(?=[A-Z0-9]*\d)(?=[A-Z0-9]*[A-Z])[A-Z0-9]{10}(?![A-Za-z0-9_])',
      );
      expect(teamId.allMatches(src).map((m) => m.group(0)).toList(), isEmpty);
      expect(src, isNot(contains(_teamId)));
      expect(src, isNot(contains(_keyId)));
      expect(src, isNot(contains(_issuerId)));
    });

    test('release.yml has no iOS job and no workflow reads an iOS secret', () {
      final workflows = Directory('${repoRoot()}/.github/workflows');
      final release = File('${workflows.path}/release.yml');
      expect(release.existsSync(), isTrue);
      final text = release.readAsStringSync().toLowerCase();
      for (final needle in [
        'ios-testflight',
        'testflight',
        'flutter build ipa',
        'flutter build ios',
        'altool',
        'xcrun',
      ]) {
        expect(text, isNot(contains(needle)), reason: 'release.yml: $needle');
      }
      final jobHead = RegExp(r'^  ([A-Za-z0-9_-]+):\s*$', multiLine: true);
      final jobs = jobHead
          .allMatches(release.readAsStringSync())
          .map((m) => m.group(1)!)
          .toList();
      expect(jobs, isNotEmpty);
      for (final job in jobs) {
        expect(job.toLowerCase(), isNot(contains('ios')), reason: job);
      }
      final secret = RegExp(r'secrets\.([A-Za-z0-9_]+)');
      for (final f in workflows.listSync().whereType<File>()) {
        if (!f.path.endsWith('.yml') && !f.path.endsWith('.yaml')) continue;
        for (final m in secret.allMatches(f.readAsStringSync())) {
          expect(
            m.group(1),
            isNot(
              matches(
                RegExp(
                  r'IOS|TESTFLIGHT|APP_?STORE|ASC_|TEAM',
                  caseSensitive: false,
                ),
              ),
            ),
            reason: '${f.path} reads an iOS secret',
          );
        }
      }
    });
  });

  group('verify pins', () {
    String envLine(_Rig rig, String name) => rig.logLines.firstWhere(
      (l) => l.startsWith('flutter-env\t$name='),
      orElse: () => '',
    );

    test('the team id reaches the build as the signing team and in the export options plist', () async {
      final rig = await _Rig.create();
      final r = await rig.run(env: rig.allEnv);
      expect(r.exitCode, 0, reason: '$r');
      expect(
        envLine(rig, 'DEVELOPMENT_TEAM'),
        'flutter-env\tDEVELOPMENT_TEAM=$_teamId',
      );
      expect(
        envLine(rig, 'FLUTTER_XCODE_DEVELOPMENT_TEAM'),
        'flutter-env\tFLUTTER_XCODE_DEVELOPMENT_TEAM=$_teamId',
      );
      final build = rig.buildCall!;
      final plistPath = _opt(build, '--export-options-plist');
      expect(plistPath, isNotNull, reason: 'an options plist: $build');
      final plist = rig.logLines.firstWhere(
        (l) => l.startsWith('flutter-plist\t$plistPath\t'),
        orElse: () => '',
      );
      expect(plist, isNotEmpty, reason: 'the plist existed during the build');
      expect(
        plist,
        matches(
          RegExp(r'<key>teamID</key>\s*<string>' + _teamId + r'</string>'),
        ),
      );
      expect(
        plist,
        matches(
          RegExp(r'<key>method</key>\s*<string>app-store-connect</string>'),
        ),
      );
    });

    test('pieces are stripped of surrounding whitespace and a wrapped base64 key still decodes', () async {
      final rig = await _Rig.create();
      final wrapped = [
        for (var i = 0; i < _p8Base64.length; i += 40)
          _p8Base64.substring(
            i,
            i + 40 > _p8Base64.length ? _p8Base64.length : i + 40,
          ),
      ].join('\n');
      final r = await rig.run(
        env: {
          _teamPiece.envVar: '  $_teamId\n',
          _keyIdPiece.envVar: '\t$_keyId \n',
          _issuerPiece.envVar: '$_issuerId\n\n',
          _p8Piece.envVar: '\n$wrapped\n',
        },
      );
      expect(r.exitCode, 0, reason: '$r');
      final upload = rig.calls('xcrun').single;
      expect(_opt(upload, '--apiKey'), _keyId);
      expect(_opt(upload, '--apiIssuer'), _issuerId);
      expect(
        envLine(rig, 'DEVELOPMENT_TEAM'),
        'flutter-env\tDEVELOPMENT_TEAM=$_teamId',
      );
      final key = rig.logLines.firstWhere((l) => l.startsWith('xcrun-key\t'));
      expect(key.split('\t').last, 'same', reason: key);
      expect(key, contains('/AuthKey_$_keyId.p8\t'));
    });

    test(
      'several missing pieces are all named and the script exits 1',
      () async {
        final rig = await _Rig.create();
        final env = {...rig.allEnv}
          ..remove(_teamPiece.envVar)
          ..remove(_issuerPiece.envVar);
        final r = await rig.run(env: env);
        expect(r.exitCode, 1, reason: '$r');
        expect(r.stderr, contains(_teamPiece.envVar));
        expect(r.stderr, contains(_issuerPiece.envVar));
        expect(r.stderr, isNot(contains(_keyIdPiece.envVar)));
        expect(r.stderr, isNot(contains(_p8Piece.envVar)));
        expect(rig.calls('flutter'), isEmpty);
        expect(rig.calls('xcrun'), isEmpty);
      },
    );

    test('a key piece that is not base64 stops the script before any build and names it', () async {
      final rig = await _Rig.create();
      final r = await rig.run(
        env: {...rig.allEnv, _p8Piece.envVar: '!!!not-base64!!!'},
      );
      expect(r.exitCode, isNot(0), reason: '$r');
      expect(r.stderr, contains(_p8Piece.envVar));
      expect(r.output, isNot(contains('!!!not-base64!!!')));
      expect(rig.calls('flutter'), isEmpty);
      expect(rig.calls('xcrun'), isEmpty);
      expect(rig.tmpLeftovers, isEmpty);
    });

    for (final (testName, line, expected) in [
      (
        'a quoted pubspec version loses its quotes in the build name',
        'version: "1.4.0+3"',
        '1.4.0',
      ),
      (
        'a single quoted pubspec version loses its quotes in the build name',
        "version: '1.4.1+3'",
        '1.4.1',
      ),
      (
        'a pubspec version followed by a comment is only the version',
        'version: 1.5.0+2   # the next release',
        '1.5.0',
      ),
    ]) {
      test(testName, () async {
        final rig = await _Rig.create(
          pubspec: _pubspecText.replaceFirst('version: 0.8.0+10', line),
        );
        await _expectBuild(rig, name: expected);
      });
    }

    test('a pubspec version with nothing before the plus stops the script before any build', () async {
      final rig = await _Rig.create(
        pubspec: _pubspecText.replaceFirst('version: 0.8.0+10', 'version: +5'),
      );
      final r = await rig.run(env: rig.allEnv);
      expect(r.exitCode, isNot(0), reason: '$r');
      expect(r.stderr, contains('pubspec'));
      expect(rig.calls('flutter'), isEmpty);
      expect(rig.calls('xcrun'), isEmpty);
      expect(rig.tmpLeftovers, isEmpty);
    });

    test('an ipa left by an earlier build is never uploaded when the new build makes none', () async {
      final rig = await _Rig.create();
      File('${rig.app.path}/build/ios/ipa/AAA-stale.ipa')
        ..createSync(recursive: true)
        ..writeAsStringSync('STALE-IPA');
      final r = await rig.run(env: {...rig.allEnv, 'FAKE_FLUTTER_NO_IPA': '1'});
      expect(r.exitCode, isNot(0), reason: '$r');
      expect(r.stderr, contains('.ipa'));
      expect(rig.buildCall, isNotNull);
      expect(rig.calls('xcrun'), isEmpty, reason: 'nothing to upload');
      expect(rig.tmpLeftovers, isEmpty);
    });

    test(
      'an ipa left by an earlier build is replaced and the new one is uploaded',
      () async {
        final rig = await _Rig.create();
        File('${rig.app.path}/build/ios/ipa/AAA-stale.ipa')
          ..createSync(recursive: true)
          ..writeAsStringSync('STALE-IPA');
        final r = await rig.run(env: rig.allEnv);
        expect(r.exitCode, 0, reason: '$r');
        final upload = rig.calls('xcrun').single;
        final file = _opt(upload, '--file');
        expect(file, endsWith('/Open Memex.ipa'));
        expect(file, isNot(contains('stale')));
      },
    );

    for (final (testName, signal, code) in [
      (
        'a terminate signal during the build deletes the key file and exits 143',
        ProcessSignal.sigterm,
        143,
      ),
      (
        'an interrupt during the build deletes the key file and exits 130',
        ProcessSignal.sigint,
        130,
      ),
    ]) {
      test(testName, () async {
        final rig = await _Rig.create();
        final sleeping = File('${rig.iso.work.path}/fake.sleeping');
        final r = await rig.run(
          env: {...rig.allEnv, 'FAKE_FLUTTER_SLEEP': '2'},
          whileRunning: (proc) async {
            final deadline = DateTime.now().add(const Duration(seconds: 30));
            while (!sleeping.existsSync() &&
                DateTime.now().isBefore(deadline)) {
              await Future<void>.delayed(const Duration(milliseconds: 20));
            }
            proc.kill(signal);
          },
        );
        expect(r.exitCode, code, reason: '$r');
        expect(rig.calls('xcrun'), isEmpty, reason: 'no upload after a signal');
        expect(rig.tmpLeftovers, isEmpty, reason: 'the key file is gone');
      });
    }
  });
}
