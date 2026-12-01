// WI #250 (Spec #248; ruling D16): scripts/ci/ios-build-check.sh and the
// `ios-build` job in .github/workflows/test.yml.
//
// The script runs in a fixture checkout: a temp git repo holding a copy of
// the script and a committed app/ios. A fake `flutter` sits first on a
// minimal PATH (fake bin, /usr/bin, /bin, /usr/sbin, /sbin). It appends one
// line per call to $FAKE_LOG (its physical working directory, then each
// argument, tab-separated), can write to a file under its working directory
// ($FAKE_FLUTTER_TOUCH, relative), and exits with $FAKE_FLUTTER_EXIT
// (default 0). Nothing real is built, and the developer's own checkout is
// never written to.
//
// The exit-code mapping is read from the script's behaviour, not assumed:
// a failed build and an app/ios left dirty must give two different codes,
// both from {1, 2}, and the script header must document both.
@Timeout(Duration(minutes: 4))
library;

import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:yaml/yaml.dart';

import 'support/script_harness.dart';

const _script = 'scripts/ci/ios-build-check.sh';
const _workflow = '.github/workflows/test.yml';
const _buildArgs = ['build', 'ios', '--simulator', '--debug', '--no-codesign'];
const _plist = 'app/ios/Runner/Info.plist';

const _fakeFlutter = r'''#!/bin/bash
{
  printf '%s' "$(pwd -P)"
  for a in "$@"; do printf '\t%s' "$a"; done
  printf '\n'
} >>"$FAKE_LOG"
if [ -n "${FAKE_FLUTTER_TOUCH:-}" ]; then
  mkdir -p "$(dirname "$FAKE_FLUTTER_TOUCH")"
  printf 'changed by the build\n' >>"$FAKE_FLUTTER_TOUCH"
fi
exit "${FAKE_FLUTTER_EXIT:-0}"
''';

/// A fixture checkout with the script, a committed app/ios and a fake
/// `flutter` on PATH.
class _Fixture {
  _Fixture(this.iso, this.repo, this.log, this.env);

  final IsolatedEnv iso;

  /// The fixture repo root (physical path).
  final String repo;
  final String log;
  final Map<String, String> env;

  String get app => '$repo/app';

  /// The fake flutter's calls: working directory, then the arguments.
  List<List<String>> calls() {
    final f = File(log);
    if (!f.existsSync()) return [];
    return f
        .readAsLinesSync()
        .where((l) => l.isNotEmpty)
        .map((l) => l.split('\t'))
        .toList();
  }

  /// Runs the fixture's copy of the script from [cwd] (default: the repo
  /// root) with [extra] env. A missing script exits 127, as a shell would.
  Future<ScriptResult> run({
    Map<String, String> extra = const {},
    String? cwd,
  }) async {
    final path = '$repo/$_script';
    if (!File(path).existsSync()) {
      return ScriptResult(127, '', 'script not found: $_script');
    }
    final r = await Process.run(
      path,
      const [],
      environment: {...env, ...extra},
      includeParentEnvironment: false,
      workingDirectory: cwd ?? repo,
    ).timeout(const Duration(minutes: 2));
    return ScriptResult(r.exitCode, r.stdout as String, r.stderr as String);
  }
}

Future<_Fixture> _fixture() async {
  final iso = await isolatedEnv();
  final repo = Directory('${iso.work.path}/checkout')
    ..createSync(recursive: true);
  final repoPath = repo.resolveSymbolicLinksSync();
  final src = File('${repoRoot()}/$_script');
  if (src.existsSync()) {
    final dst = File('$repoPath/$_script')..parent.createSync(recursive: true);
    src.copySync(dst.path);
    final chmod = await Process.run('/bin/chmod', ['755', dst.path]);
    expect(chmod.exitCode, 0, reason: '${chmod.stderr}');
  }
  File('$repoPath/$_plist')
    ..parent.createSync(recursive: true)
    ..writeAsStringSync('<plist version="1.0"><dict/></plist>\n');
  File('$repoPath/app/lib/main.dart')
    ..parent.createSync(recursive: true)
    ..writeAsStringSync('void main() {}\n');
  File('$repoPath/app/macos/Podfile.lock')
    ..parent.createSync(recursive: true)
    ..writeAsStringSync('PODFILE CHECKSUM: fixture\n');
  final bin = Directory('${iso.root.path}/fake-bin')..createSync();
  final flutter = File('${bin.path}/flutter')..writeAsStringSync(_fakeFlutter);
  final chmod = await Process.run('/bin/chmod', ['755', flutter.path]);
  expect(chmod.exitCode, 0, reason: '${chmod.stderr}');
  final log = '${iso.root.path}/fake.log';
  final env = {
    ...iso.env,
    'PATH': '${bin.path}:/usr/bin:/bin:/usr/sbin:/sbin',
    'FAKE_LOG': log,
  };
  await runGit(iso, repoPath, ['init', '-q']);
  await runGit(iso, repoPath, ['add', '-A']);
  await runGit(iso, repoPath, ['commit', '-q', '-m', 'fixture']);
  return _Fixture(iso, repoPath, log, env);
}

/// The exit codes for a failed build and for a dirty app/ios, each checked
/// against {1, 2}.
Future<(int, int)> _failureCodes() async {
  final failed = await (await _fixture()).run(
    extra: const {'FAKE_FLUTTER_EXIT': '1'},
  );
  final dirty = await (await _fixture()).run(
    extra: const {'FAKE_FLUTTER_TOUCH': 'ios/Runner/Info.plist'},
  );
  expect(failed.exitCode, isIn([1, 2]), reason: 'failed build: $failed');
  expect(dirty.exitCode, isIn([1, 2]), reason: 'dirty app/ios: $dirty');
  return (failed.exitCode, dirty.exitCode);
}

Map<String, Object?> _jobs() {
  final f = File('${repoRoot()}/$_workflow');
  expect(f.existsSync(), isTrue);
  final doc = loadYaml(f.readAsStringSync()) as YamlMap;
  return (doc['jobs'] as YamlMap).cast<String, Object?>();
}

String _normalise(Object? v) => '$v'
    .replaceAll(RegExp(r'^\$\{\{\s*|\s*\}\}$'), '')
    .replaceAll(RegExp(r'\s+'), ' ')
    .replaceAll('"', "'")
    .trim();

void main() {
  group('ios-build-check.sh (AC10, D16)', () {
    test('the script is an executable bash script', () {
      final f = File('${repoRoot()}/$_script');
      expect(f.existsSync(), isTrue, reason: '$_script exists');
      expect(f.readAsLinesSync().first, startsWith('#!'));
      expect(f.statSync().mode & 0x49, 0x49, reason: 'mode has u+x, g+x, o+x');
    });

    test('a passing build that leaves app/ios clean exits 0', () async {
      final fx = await _fixture();
      final r = await fx.run();
      expect(r.exitCode, 0, reason: '$r');
    });

    test(
      'it runs flutter build ios for the simulator, debug, unsigned, in app',
      () async {
        final fx = await _fixture();
        final r = await fx.run();
        expect(r.exitCode, 0, reason: '$r');
        final builds = fx.calls().where((c) => c.contains('build')).toList();
        expect(builds, hasLength(1), reason: '${fx.calls()}');
        expect(builds.single.first, fx.app, reason: 'run in app/');
        expect(builds.single.sublist(1), _buildArgs);
      },
    );

    test(
      'it runs the build in app even when started from another directory',
      () async {
        final fx = await _fixture();
        final r = await fx.run(cwd: fx.iso.home);
        expect(r.exitCode, 0, reason: '$r');
        final builds = fx.calls().where((c) => c.contains('build')).toList();
        expect(builds, hasLength(1));
        expect(builds.single.first, fx.app);
      },
    );

    test(
      'a failed build and a dirty app/ios exit with two different codes',
      () async {
        final (failed, dirty) = await _failureCodes();
        expect(failed, isNot(dirty));
      },
    );

    test('a failed build exits with the build failure code whatever flutter returns', () async {
      final (failed, _) = await _failureCodes();
      for (final code in ['1', '2', '7', '64']) {
        final r = await (await _fixture()).run(
          extra: {'FAKE_FLUTTER_EXIT': code},
        );
        expect(r.exitCode, failed, reason: 'flutter exit $code: $r');
      }
    });

    test(
      'a failed build that also touches app/ios reports the build failure',
      () async {
        final (failed, _) = await _failureCodes();
        final r = await (await _fixture()).run(
          extra: const {
            'FAKE_FLUTTER_EXIT': '1',
            'FAKE_FLUTTER_TOUCH': 'ios/Runner/Info.plist',
          },
        );
        expect(r.exitCode, failed, reason: '$r');
      },
    );

    test(
      'a build that modifies a tracked app/ios file fails and names it',
      () async {
        final (_, dirty) = await _failureCodes();
        final r = await (await _fixture()).run(
          extra: const {'FAKE_FLUTTER_TOUCH': 'ios/Runner/Info.plist'},
        );
        expect(r.exitCode, dirty, reason: '$r');
        expect(r.output, contains('ios/Runner/Info.plist'));
      },
    );

    test(
      'a build that adds an untracked app/ios file fails as dirty',
      () async {
        final (_, dirty) = await _failureCodes();
        const added =
            'ios/Runner.xcworkspace/xcshareddata/swiftpm/Package.resolved';
        final r = await (await _fixture()).run(
          extra: const {'FAKE_FLUTTER_TOUCH': added},
        );
        expect(r.exitCode, dirty, reason: '$r');
        // git collapses a new untracked directory to its first new level.
        expect(r.output, contains('ios/Runner.xcworkspace'));
      },
    );

    test('changes outside app/ios do not fail the check', () async {
      for (final touched in [
        'lib/main.dart',
        'macos/Podfile.lock',
        'build/x',
      ]) {
        final fx = await _fixture();
        final r = await fx.run(extra: {'FAKE_FLUTTER_TOUCH': touched});
        expect(r.exitCode, 0, reason: '$touched: $r');
      }
    });

    test('the script header documents the exit codes', () async {
      final (failed, dirty) = await _failureCodes();
      final header = File('${repoRoot()}/$_script')
          .readAsLinesSync()
          .skip(1)
          .takeWhile((l) => l.startsWith('#') || l.trim().isEmpty)
          .join('\n');
      expect(header, matches(RegExp(r'\b0\b')), reason: 'documents exit 0');
      expect(
        header,
        matches(RegExp('\\b$failed\\b[^\\n]*fail', caseSensitive: false)),
        reason: 'documents $failed as the failed build',
      );
      expect(
        header,
        matches(
          RegExp(
            '\\b$dirty\\b[^\\n]*(dirty|status|clean|changed|modified)',
            caseSensitive: false,
          ),
        ),
        reason: 'documents $dirty as app/ios left dirty',
      );
    });
  });

  group('test.yml ios-build job (AC11, D16)', () {
    test('test.yml has an ios-build job that runs the script on pull requests only', () {
      final jobs = _jobs();
      expect(jobs.keys, contains('ios-build'));
      final job = (jobs['ios-build']! as YamlMap).cast<String, Object?>();
      expect(_normalise(job['if']), "github.event_name == 'pull_request'");
      final steps = (job['steps']! as YamlList).cast<YamlMap>();
      final runs = [for (final s in steps) '${s['run'] ?? ''}'];
      expect(
        runs.where((r) => r.contains(_script)),
        hasLength(1),
        reason: 'one step runs $_script',
      );
    });

    test(
      'the ios-build job runs on the flutter job runner with the same Flutter',
      () {
        final jobs = _jobs();
        final ios = (jobs['ios-build']! as YamlMap).cast<String, Object?>();
        final flutter = (jobs['flutter']! as YamlMap).cast<String, Object?>();
        expect(ios['runs-on'], flutter['runs-on']);
        expect('${ios['runs-on']}', startsWith('macos'));
        Map<String, Object?>? setup(Map<String, Object?> job) {
          for (final s in (job['steps']! as YamlList).cast<YamlMap>()) {
            if ('${s['uses'] ?? ''}'.startsWith('subosito/flutter-action@')) {
              return s.cast<String, Object?>();
            }
          }
          return null;
        }

        final a = setup(ios);
        final b = setup(flutter);
        expect(a, isNotNull, reason: 'ios-build sets up Flutter');
        expect(a!['uses'], b!['uses']);
        expect(
          (a['with'] as YamlMap)['flutter-version'],
          (b['with'] as YamlMap)['flutter-version'],
        );
        for (final s in (ios['steps']! as YamlList).cast<YamlMap>()) {
          final uses = s['uses'];
          if (uses == null) continue;
          expect(
            '$uses',
            matches(RegExp(r'@[0-9a-f]{40}$')),
            reason: '$uses is pinned to a commit',
          );
        }
      },
    );

    test('no other job needs ios-build, so it stays non-required', () {
      final jobs = _jobs();
      expect(jobs.keys, contains('ios-build'));
      for (final e in jobs.entries) {
        final needs = (e.value! as YamlMap)['needs'];
        final list = needs is YamlList ? needs.toList() : [needs];
        expect(list, isNot(contains('ios-build')), reason: e.key);
      }
    });

    test(
      'neither the script nor test.yml names integration_test or flutter drive',
      () {
        for (final path in [_script, _workflow]) {
          final f = File('${repoRoot()}/$path');
          expect(f.existsSync(), isTrue, reason: '$path exists');
          final text = f.readAsStringSync();
          expect(text, isNot(contains('integration_test')), reason: path);
          expect(text, isNot(contains('flutter drive')), reason: path);
        }
      },
    );
  });
}
