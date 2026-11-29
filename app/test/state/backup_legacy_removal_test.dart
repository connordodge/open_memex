// WI #220 (U5, Spec #197 R35-R44, R49; rulings D19, D35, D37): the #315
// backup path is gone. The destinations controller (`BackupsController`,
// `backupsControllerProvider`, A0 and A4b) is the only backup controller:
// - AC 1: `LiveBackupController`, its abstract `BackupController`, its
//   provider, `BackupViewState` (with `BackupSheetMode`) and `isBackupDue` are
//   deleted, and no file under `lib/` or `test/` names one. `VaultBackupSettings`
//   stays for A2's migration read. No widget file of the old single-destination
//   sheet is left under `lib/src/widgets/backups/`.
// - D37: the #315 `_providerOf` helper and its provider-folder patterns are
//   gone; `settings.dart`'s copy (A2's migration) is the only one.
//
// The scans read source text only (the way the AC says: "`rg` finds no
// reference"). Needles are split so this file's own source never matches.
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:path/path.dart' as p;

/// Every `.dart` file under [dir] (a path relative to `app/`), as
/// (relative path, text).
List<(String, String)> _sources(String dir) => [
  for (final entity in Directory(dir).listSync(recursive: true))
    if (entity is File && entity.path.endsWith('.dart'))
      (entity.path, entity.readAsStringSync()),
];

/// The files of [dir] that mention [needle] as a whole word.
List<String> _mentions(String dir, String needle, {String? except}) {
  final pattern = RegExp('(^|[^A-Za-z0-9_])$needle(\$|[^A-Za-z0-9_])');
  return [
    for (final (path, text) in _sources(dir))
      if (p.basename(path) != except && pattern.hasMatch(text)) path,
  ];
}

const _thisFile = 'backup_legacy_removal_test.dart';

void main() {
  group('AC 1 the #315 backup path is deleted', () {
    // (test name, the symbol). The names are literals for the AC map.
    final symbols = <(String, String)>[
      (
        'LiveBackupController is named nowhere under lib or test',
        'Live${'Backup'}Controller',
      ),
      (
        'the abstract BackupController is named nowhere under lib or test',
        '${'Backup'}Controller',
      ),
      (
        'backupControllerProvider is named nowhere under lib or test',
        '${'backup'}ControllerProvider',
      ),
      (
        'BackupViewState is named nowhere under lib or test',
        '${'Backup'}ViewState',
      ),
      (
        'BackupSheetMode is named nowhere under lib or test',
        '${'Backup'}SheetMode',
      ),
      ('isBackupDue is named nowhere under lib or test', 'is${'Backup'}Due'),
    ];
    for (final (name, symbol) in symbols) {
      test(name, () {
        expect(_mentions('lib', symbol), isEmpty, reason: 'under lib/');
        expect(
          _mentions('test', symbol, except: _thisFile),
          isEmpty,
          reason: 'under test/',
        );
      });
    }

    test('the destinations controller stays the one backup controller', () {
      final controller = File('lib/src/state/backup_controller.dart')
          .readAsStringSync();
      expect(controller, contains('abstract class BackupsController'));
      expect(controller, contains('class LiveBackupsController'));
      expect(controller, contains('final backupsControllerProvider'));
      expect(controller, contains('final backupInFlightProvider'));
      expect(controller, contains('final backupSheetRouteProvider'));
      final classes = RegExp(
        r'^(?:abstract |final )?class (\w*Controller)\b',
        multiLine: true,
      ).allMatches(controller).map((m) => m.group(1)).toList();
      expect(classes, ['BackupsController', 'LiveBackupsController']);
    });

    test('VaultBackupSettings remains for the migration read', () {
      final models = File('lib/src/state/backup_models.dart')
          .readAsStringSync();
      expect(models, contains('class VaultBackupSettings'));
      final settings = File('lib/src/state/settings.dart').readAsStringSync();
      expect(settings, contains('VaultBackupSettings'));
    });

    test('every widget file under widgets/backups is imported by another file of lib', () {
      final all = _sources('lib');
      final dir = p.join('lib', 'src', 'widgets', 'backups');
      final orphans = <String>[];
      for (final (path, text) in _sources(dir)) {
        // A `part of` file belongs to its library.
        if (RegExp(r'^part of ', multiLine: true).hasMatch(text)) continue;
        final name = p.basename(path);
        final used = all.any(
          (other) =>
              other.$1 != path &&
              RegExp(
                '''^(?:import|part) ['"][^'"]*\\b$name['"]''',
                multiLine: true,
              ).hasMatch(other.$2),
        );
        if (!used) orphans.add(path);
      }
      expect(orphans, isEmpty, reason: 'unused widget files stay deleted');
    });
  });

  group('D37 one copy of the provider-folder patterns', () {
    test('the #315 provider helper is gone and settings.dart keeps the migration patterns', () {
      expect(_mentions('lib', '_${'provider'}Of'), isEmpty);
      final controller = File('lib/src/state/backup_controller.dart')
          .readAsStringSync();
      expect(controller.contains('com~apple~CloudDocs'), isFalse);
      expect(controller.contains('CloudStorage/GoogleDrive-'), isFalse);
      expect(controller.contains('CloudStorage/OneDrive-'), isFalse);
      final settings = File('lib/src/state/settings.dart').readAsStringSync();
      expect(settings, contains('com~apple~CloudDocs'));
      expect(settings, contains('CloudStorage/GoogleDrive-'));
      expect(settings, contains('CloudStorage/OneDrive-'));
    });
  });

  group('L-213-1 no test is skipped by this run', () {
    test('no test under test is skipped for a rewrite U5 owes', () {
      final needle = 'rewritten ${'by'} #220';
      final hits = [
        for (final (path, text) in [..._sources('test'), ..._sources('lib')])
          if (p.basename(path) != _thisFile && text.contains(needle)) path,
      ];
      expect(hits, isEmpty);
    });
  });
}
