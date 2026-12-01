// WI #249 (A0, D1, Spec #248 Req 2): source scans of main.dart's shell
// selection. No test pumps through `main()` itself, so these pin that it
// reads `Platform.isIOS` once (never `defaultTargetPlatform`), runs one
// `runApp(ProviderScope(...))` whose overrides pick the mobile or the
// desktop arm, shows `AppRoot`, and hands both arms the app version and
// build number of its one `PackageInfo`. `flutter test` runs with `app/` as
// the working directory.
import 'dart:io';

import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:open_memex_app/src/state/app_platform.dart';
import 'package:path/path.dart' as p;

/// [source] with `//` line comments and `/* */` block comments removed.
String _wi249StripComments(String source) => source
    .replaceAll(RegExp(r'/\*[\s\S]*?\*/'), '')
    .replaceAll(RegExp(r'//[^\n]*'), '');

/// The text between the bracket at [open] and its matching close bracket.
String? _wi249Enclosed(String s, int open) {
  final opener = s[open];
  final closer = switch (opener) {
    '(' => ')',
    '[' => ']',
    '{' => '}',
    _ => null,
  };
  if (closer == null) return null;
  var depth = 0;
  for (var i = open; i < s.length; i++) {
    if (s[i] == opener) depth++;
    if (s[i] == closer && --depth == 0) return s.substring(open + 1, i);
  }
  return null;
}

/// The code of lib/main.dart, comments removed.
String _wi249MainSource() =>
    _wi249StripComments(File(p.join('lib', 'main.dart')).readAsStringSync());

/// The body of `main()` in [code], or null.
String? _wi249MainBody(String code) {
  final head = RegExp(
    r'(?:^|\n)\s*(?:Future<void>|void)\s+main\s*\(\s*\)\s*(?:async\s*)?\{',
  ).firstMatch(code);
  if (head == null) return null;
  return _wi249Enclosed(code, head.end - 1);
}

/// The arguments of the `ProviderScope(` that `main()` hands to `runApp`.
String? _wi249RootScopeArgs(String body) {
  final run = RegExp(r'\brunApp\s*\(\s*ProviderScope\s*\(').firstMatch(body);
  if (run == null) return null;
  return _wi249Enclosed(body, run.end - 1);
}

/// The `overrides:` list of the root scope.
String? _wi249RootOverrides(String body) {
  final args = _wi249RootScopeArgs(body);
  if (args == null) return null;
  final overrides = RegExp(r'\boverrides\s*:\s*\[').firstMatch(args);
  if (overrides == null) return null;
  return _wi249Enclosed(args, overrides.end - 1);
}

/// The arm selection inside an overrides list:
/// `if (<cond>) ...mobileRootOverrides else ...appRootOverrides`.
final _wi249Arms = RegExp(
  r'\bif\s*\((?<cond>[^()]*(?:\([^()]*\)[^()]*)*)\)\s*'
  r'\.\.\.\s*mobileRootOverrides\s*\belse\s*\.\.\.\s*appRootOverrides\b',
);

/// The variable `main()` assigns from `appPlatformOf(isIOS: Platform.isIOS)`
/// (the one platform read), or null.
String? _wi249PlatformVar(String body) => RegExp(
  r'\b(?:final|var)\s+(\w+)\s*=\s*appPlatformOf\s*\(\s*isIOS\s*:\s*'
  r'Platform\s*\.\s*isIOS\s*\)',
).firstMatch(body)?.group(1);

/// True when [overrides] picks the arms on exactly `<id> == AppPlatform.ios`
/// (not negated, not constant, not another variable).
bool _wi249ArmsOnPlatform(String overrides, String id) {
  final arms = _wi249Arms.firstMatch(overrides);
  if (arms == null) return false;
  final cond = arms.namedGroup('cond')!.replaceAll(RegExp(r'\s+'), '');
  return cond == '$id==AppPlatform.ios';
}

/// True when [overrides] sets appPlatformProvider to the variable [id].
bool _wi249OverridesPlatformWith(String overrides, String id) => RegExp(
  r'\bappPlatformProvider\s*\.\s*overrideWithValue\s*\(\s*'
  '${RegExp.escape(id)}'
  r'\s*\)',
).hasMatch(overrides);

void main() {
  group('AC1 platform read', () {
    test(
      'appPlatformOf maps Platform isIOS true to ios and false to desktop',
      () {
        // Built from run-time values so the mapping is not folded away.
        final answers = [
          for (final b in [true, false]) appPlatformOf(isIOS: b),
        ];
        expect(answers, [AppPlatform.ios, AppPlatform.desktop]);

        final container = ProviderContainer();
        addTearDown(container.dispose);
        expect(
          container.read(appPlatformProvider),
          AppPlatform.desktop,
          reason: 'not overridden, the app is the desktop app',
        );

        final ios = ProviderContainer(
          overrides: [
            appPlatformProvider.overrideWithValue(appPlatformOf(isIOS: true)),
          ],
        );
        addTearDown(ios.dispose);
        expect(ios.read(appPlatformProvider), AppPlatform.ios);
      },
    );

    test('main reads Platform isIOS once into appPlatformProvider and never reads defaultTargetPlatform', () {
      final code = _wi249MainSource();
      final body = _wi249MainBody(code);
      expect(body, isNotNull, reason: 'main() not found');

      expect(
        RegExp(r'\bdefaultTargetPlatform\b').hasMatch(code),
        isFalse,
        reason: 'flutter_test reports android; main.dart never reads it',
      );
      expect(
        RegExp(r"import\s+'dart:io'").hasMatch(code),
        isTrue,
        reason: 'Platform comes from dart:io',
      );
      final reads = RegExp(r'\bPlatform\s*\.\s*isIOS\b').allMatches(code);
      expect(reads, hasLength(1), reason: 'main.dart reads it exactly once');
      final inMain = RegExp(r'\bPlatform\s*\.\s*isIOS\b').firstMatch(body!);
      expect(inMain, isNotNull, reason: 'the one read is inside main()');
      final run = body.indexOf('runApp(');
      expect(inMain!.start, lessThan(run), reason: 'read before runApp');

      final overrides = _wi249RootOverrides(body);
      expect(overrides, isNotNull, reason: 'runApp(ProviderScope(overrides:))');
      expect(
        RegExp(r'\bappPlatformProvider\s*\.\s*overrideWithValue\s*\(')
            .hasMatch(overrides!),
        isTrue,
        reason: 'the root scope sets appPlatformProvider from the read',
      );
      final id = _wi249PlatformVar(body);
      expect(
        id,
        isNotNull,
        reason: 'the one read is assigned: final x = appPlatformOf(isIOS: ...)',
      );
      expect(
        _wi249OverridesPlatformWith(overrides, id!),
        isTrue,
        reason:
            'appPlatformProvider is overridden with the platform it read, '
            'not a constant',
      );

      // No other app code reads the host platform for the shell.
      final others = <String>[];
      for (final f in Directory(
        p.join('lib', 'src'),
      ).listSync(recursive: true)) {
        if (f is! File || !f.path.endsWith('.dart')) continue;
        final src = _wi249StripComments(f.readAsStringSync());
        if (RegExp(r'\bPlatform\s*\.\s*isIOS\b').hasMatch(src)) {
          others.add(f.path);
        }
      }
      expect(others, isEmpty, reason: 'only main() reads Platform.isIOS');
    });
  });

  group('AC2 one runApp', () {
    test('the arm scan finds the mobile and desktop spreads and rejects look alikes', () {
      String wrap(String list) =>
          'Future<void> main() async {\n  runApp(\n    ProviderScope(\n'
          '      overrides: [\n$list\n      ],\n      child: AppRoot(child: const OpenMemexApp()),\n'
          '    ),\n  );\n}\n';
      const good =
          '        settingsProvider.overrideWith((_) => settings),\n'
          '        if (platform == AppPlatform.ios) ...mobileRootOverrides '
          'else ...appRootOverrides,';
      expect(_wi249Arms.hasMatch(_wi249RootOverrides(wrap(good))!), isTrue);
      expect(
        _wi249Arms.hasMatch(
          _wi249RootOverrides(
            wrap(
              '        ...mobileRootOverrides,\n        ...appRootOverrides,',
            ),
          )!,
        ),
        isFalse,
        reason: 'both spread unconditionally',
      );
      expect(
        _wi249Arms.hasMatch(
          _wi249RootOverrides(
            wrap(
              '        if (ios) ...appRootOverrides else ...mobileRootOverrides,',
            ),
          )!,
        ),
        isFalse,
        reason: 'the arms swapped',
      );
    });

    test(
      'the arm condition scan accepts only the platform read equal to ios',
      () {
        String arms(String cond) =>
            'if ($cond) ...mobileRootOverrides else ...appRootOverrides';
        expect(
          _wi249ArmsOnPlatform(arms('platform == AppPlatform.ios'), 'platform'),
          isTrue,
        );
        expect(
          _wi249ArmsOnPlatform(arms('platform==AppPlatform.ios'), 'platform'),
          isTrue,
        );
        for (final bad in [
          'platform != AppPlatform.ios',
          'true',
          'false',
          'other == AppPlatform.ios',
          'platform == AppPlatform.desktop',
          'AppPlatform.ios == platform || true',
        ]) {
          expect(
            _wi249ArmsOnPlatform(arms(bad), 'platform'),
            isFalse,
            reason:
                'a condition of "$bad" is not the platform read equal to ios',
          );
        }
        expect(
          _wi249PlatformVar('final p = appPlatformOf(isIOS: Platform.isIOS);'),
          'p',
        );
        expect(
          _wi249PlatformVar('final p = appPlatformOf(isIOS: true);'),
          isNull,
        );
        expect(
          _wi249OverridesPlatformWith(
            'appPlatformProvider.overrideWithValue(p),',
            'p',
          ),
          isTrue,
        );
        expect(
          _wi249OverridesPlatformWith(
            'appPlatformProvider.overrideWithValue(AppPlatform.desktop),',
            'p',
          ),
          isFalse,
        );
        expect(
          _wi249OverridesPlatformWith(
            'appPlatformProvider.overrideWithValue(pp),',
            'p',
          ),
          isFalse,
        );
      },
    );

    test('main runs one runApp whose root scope spreads mobileRootOverrides on ios and appRootOverrides otherwise', () {
      final body = _wi249MainBody(_wi249MainSource());
      expect(body, isNotNull, reason: 'main() not found');
      expect(
        RegExp(r'\brunApp\s*\(').allMatches(body!),
        hasLength(1),
        reason: 'one runApp for both shells',
      );
      final args = _wi249RootScopeArgs(body);
      expect(args, isNotNull, reason: 'runApp(ProviderScope(...))');
      final overrides = _wi249RootOverrides(body)!;
      final arms = _wi249Arms.firstMatch(overrides);
      expect(
        arms,
        isNotNull,
        reason:
            'overrides: [..., if (ios) ...mobileRootOverrides else '
            '...appRootOverrides]',
      );
      final id = _wi249PlatformVar(body);
      expect(id, isNotNull, reason: 'main() assigns the one platform read');
      expect(
        _wi249ArmsOnPlatform(overrides, id!),
        isTrue,
        reason:
            'the arm is picked by `$id == AppPlatform.ios`: mobile on ios, '
            'the desktop overrides otherwise (not negated, not constant)',
      );
      expect(
        RegExp(r'\.\.\.\s*appRootOverrides\b').allMatches(overrides),
        hasLength(1),
        reason: 'appRootOverrides only in the desktop arm',
      );
      expect(
        RegExp(r'\.\.\.\s*mobileRootOverrides\b').allMatches(overrides),
        hasLength(1),
        reason: 'mobileRootOverrides only in the mobile arm',
      );
      expect(
        RegExp(
          r'\bchild\s*:\s*(?:const\s+)?AppRoot\s*\(\s*child\s*:\s*'
          r'(?:const\s+)?OpenMemexApp\s*\(\s*\)',
        ).hasMatch(args!),
        isTrue,
        reason:
            'the root scope shows AppRoot over the desktop OpenMemexApp; '
            'AppRoot picks the shell',
      );
    });
  });

  group('AC16 one version for both builds', () {
    test('the mobile arm takes the app version and build number from the one PackageInfo and the app has one pubspec with no flavor', () {
      final body = _wi249MainBody(_wi249MainSource());
      expect(body, isNotNull, reason: 'main() not found');
      expect(
        RegExp(r'\bPackageInfo\s*\.\s*fromPlatform\s*\(').allMatches(body!),
        hasLength(1),
        reason: 'one PackageInfo read for both shells',
      );
      final overrides = _wi249RootOverrides(body)!;
      final arms = _wi249Arms.firstMatch(overrides);
      expect(arms, isNotNull, reason: 'main() has a mobile arm');
      final shared = overrides.substring(0, arms!.start);
      expect(
        RegExp(
          r'\bappVersionProvider\s*\.\s*overrideWithValue\s*\(\s*info\s*\.\s*version\s*\)',
        ).hasMatch(shared),
        isTrue,
        reason: 'the version override is shared by both arms',
      );
      expect(
        RegExp(
          r'\bappBuildNumberProvider\s*\.\s*overrideWithValue\s*\(\s*info\s*\.\s*buildNumber\s*\)',
        ).hasMatch(shared),
        isTrue,
        reason: 'the build number override is shared by both arms',
      );
      expect(
        RegExp(r'\bapp(?:Version|BuildNumber)Provider\b')
            .hasMatch(overrides.substring(arms.start)),
        isFalse,
        reason: 'no arm overrides them again',
      );

      // One Flutter project: the only tracked pubspec is app/pubspec.yaml.
      final listed = Process.runSync('git', [
        'ls-files',
        '--',
        ':(glob)**/pubspec.yaml',
      ], workingDirectory: '..');
      expect(listed.exitCode, 0, reason: '${listed.stderr}');
      final pubspecs = (listed.stdout as String)
          .split('\n')
          .where((l) => l.trim().isNotEmpty)
          .toList();
      expect(pubspecs, ['app/pubspec.yaml']);
      final pubspec = File('pubspec.yaml').readAsStringSync();
      expect(
        RegExp(r'^version:\s', multiLine: true).allMatches(pubspec),
        hasLength(1),
      );
      expect(pubspec.toLowerCase().contains('flavor'), isFalse);
    });
  });
}
