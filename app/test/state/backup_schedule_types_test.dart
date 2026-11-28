// WI #199 (W0a, Spec #197 R28, R52; architecture D1, D2): the Dart schedule
// types read and write exactly R52's JSON for every schedule in the shared
// table `test/fixtures/backup/schedule_cases.json`, reject what the Rust side
// rejects (its `invalid_schedules` list), and `utcOffsetAtProvider` is this
// computer's zone unless a test overrides it. The Rust half is
// `crates/memex-core/tests/backup_schedule_types.rs`.
import 'dart:convert';
import 'dart:io';

import 'package:flutter/widgets.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:open_memex_app/src/state/backup_schedule.dart';

const _tablePath = 'test/fixtures/backup/schedule_cases.json';
const _days = ['mon', 'tue', 'wed', 'thu', 'fri', 'sat', 'sun'];

Map<String, Object?> _table() =>
    jsonDecode(File(_tablePath).readAsStringSync()) as Map<String, Object?>;

List<Map<String, Object?>> _cases() {
  final rows = (_table()['cases']! as List).cast<Map<String, Object?>>();
  expect(rows, isNotEmpty);
  return rows;
}

List<Map<String, Object?>> _invalid() {
  final rows = (_table()['invalid_schedules']! as List)
      .cast<Map<String, Object?>>();
  expect(rows.length, greaterThanOrEqualTo(30));
  return rows;
}

String _hhmm(int h, int m) =>
    '${h.toString().padLeft(2, '0')}:${m.toString().padLeft(2, '0')}';

Matcher _throwsFormat() => throwsA(
  isA<FormatException>().having((e) => e.message, 'message', isNotEmpty),
);

void main() {
  group('BackupSchedule JSON (AC 5)', () {
    test(
      'BackupSchedule round-trips every schedule in schedule_cases.json',
      () {
        for (final row in _cases()) {
          final json = (row['schedule']! as Map).cast<String, Object?>();
          final schedule = BackupSchedule.fromJson(json);
          expect(schedule.toJson(), json, reason: '${row['name']}');
          expect(
            BackupSchedule.fromJson(schedule.toJson()).toJson(),
            json,
            reason: '${row['name']}: parses back',
          );
          switch (json['kind']) {
            case 'off':
              expect(
                schedule,
                isA<BackupScheduleOff>(),
                reason: '${row['name']}',
              );
            case 'every_hours':
              expect(
                schedule,
                isA<BackupScheduleEveryHours>().having(
                  (s) => s.hours,
                  'hours',
                  json['hours'],
                ),
                reason: '${row['name']}',
              );
            case 'daily':
              expect(
                schedule,
                isA<BackupScheduleDaily>().having(
                  (s) => _hhmm(s.at.hour, s.at.minute),
                  'at',
                  json['at'],
                ),
                reason: '${row['name']}',
              );
            case 'weekly':
              expect(
                schedule,
                isA<BackupScheduleWeekly>()
                    .having((s) => s.day.name, 'day', json['day'])
                    .having(
                      (s) => _hhmm(s.at.hour, s.at.minute),
                      'at',
                      json['at'],
                    ),
                reason: '${row['name']}',
              );
            default:
              fail('${row['name']}: unexpected kind ${json['kind']}');
          }
        }
      },
    );

    test('BackupSchedule.toJson writes exactly the four R52 shapes', () {
      // Built from run-time values, so the constructors run.
      final hours = int.parse('6');
      final at = BackupWallTime(int.parse('3'), int.parse('0'));
      expect(const BackupScheduleOff().toJson(), {'kind': 'off'});
      expect(BackupScheduleEveryHours(hours).toJson(), {
        'kind': 'every_hours',
        'hours': 6,
      });
      expect(BackupScheduleDaily(at).toJson(), {
        'kind': 'daily',
        'at': '03:00',
      });
      for (final day in BackupWeekday.values) {
        final i = day.index;
        final want = {
          'kind': 'weekly',
          'day': _days[i],
          'at': _hhmm(23 - i, 59 - i),
        };
        final weekly = BackupScheduleWeekly(
          day,
          BackupWallTime(23 - i, 59 - i),
        );
        expect(weekly.toJson(), want);
        final parsed = BackupSchedule.fromJson(want);
        expect(
          parsed,
          isA<BackupScheduleWeekly>()
              .having((s) => s.day, 'day', day)
              .having((s) => s.at.hour, 'hour', 23 - i)
              .having((s) => s.at.minute, 'minute', 59 - i),
        );
      }
      expect(BackupWeekday.values.map((d) => d.name), _days);
    });

    test('BackupWallTime reads and writes every HH:MM from 00:00 to 23:59', () {
      for (var h = 0; h < 24; h++) {
        for (var m = 0; m < 60; m++) {
          final text = _hhmm(h, m);
          final w = BackupWallTime.parse(text);
          expect((w.hour, w.minute), (h, m), reason: text);
          expect(w.format(), text);
          expect(BackupWallTime(h, m).format(), text);
          final daily = BackupSchedule.fromJson({'kind': 'daily', 'at': text});
          expect(daily.toJson(), {'kind': 'daily', 'at': text});
        }
      }
    });

    test('backupScheduleEveryHours is 1, 2, 3, 4, 6, 8, 12, 24', () {
      expect(backupScheduleEveryHours, [1, 2, 3, 4, 6, 8, 12, 24]);
      expect(_table()['every_hours'], backupScheduleEveryHours);
    });

    test('BackupSchedule.fromJson rejects every_hours outside 1, 2, 3, 4, 6, 8, 12, 24', () {
      const allowed = {1, 2, 3, 4, 6, 8, 12, 24};
      for (var n = -1; n <= 256; n++) {
        final json = {'kind': 'every_hours', 'hours': n};
        if (allowed.contains(n)) {
          expect(
            BackupSchedule.fromJson(json),
            isA<BackupScheduleEveryHours>().having((s) => s.hours, 'hours', n),
          );
        } else {
          expect(
            () => BackupSchedule.fromJson(json),
            _throwsFormat(),
            reason: 'every_hours $n',
          );
        }
      }
      for (final bad in <Object?>[6.5, '6', null]) {
        final json = {'kind': 'every_hours', 'hours': bad};
        expect(() => BackupSchedule.fromJson(json), _throwsFormat());
      }
    });

    test('BackupSchedule.fromJson rejects an at that is not HH:MM', () {
      for (final at in [
        '24:00',
        '7:5',
        '12:60',
        '7:05',
        '07:5',
        '+1:00',
        '03:00:00',
        '0300',
        '',
        '12.30',
        '12-30',
        '12 30',
        '03:00\n',
      ]) {
        final daily = {'kind': 'daily', 'at': at};
        expect(() => BackupSchedule.fromJson(daily), _throwsFormat());
        final weekly = {'kind': 'weekly', 'day': 'mon', 'at': at};
        expect(() => BackupSchedule.fromJson(weekly), _throwsFormat());
        expect(
          () => BackupWallTime.parse(at),
          throwsFormatException,
          reason: at,
        );
      }
    });

    test('BackupSchedule.fromJson rejects every invalid schedule in schedule_cases.json', () {
      final rows = _invalid();
      for (final row in rows) {
        final json = (row['json']! as Map).cast<String, Object?>();
        expect(
          () => BackupSchedule.fromJson(json),
          _throwsFormat(),
          reason: '${row['name']}: $json',
        );
      }
      final names = rows.map((r) => r['name']).toSet();
      for (final want in [
        'weekly day monday',
        'kind hourly',
        'every_hours 5',
        'daily at 24:00',
        'off with hours',
        'daily with a day',
        'weekly with hours',
      ]) {
        expect(names, contains(want));
      }
    });

    test('BackupSchedule.fromJson rejects a key the shape does not list', () {
      final shapes = <Map<String, Object?>>[
        {'kind': 'off'},
        {'kind': 'every_hours', 'hours': 6},
        {'kind': 'daily', 'at': '03:00'},
        {'kind': 'weekly', 'day': 'mon', 'at': '03:00'},
      ];
      for (final shape in shapes) {
        expect(BackupSchedule.fromJson(shape).toJson(), shape);
        for (final extra in <String, Object?>{
          'hours': 6,
          'at': '03:00',
          'day': 'mon',
          'tz': 'UTC',
          'kind2': null,
        }.entries) {
          if (shape.containsKey(extra.key)) continue;
          final json = {...shape, extra.key: extra.value};
          expect(
            () => BackupSchedule.fromJson(json),
            _throwsFormat(),
            reason: '$json',
          );
        }
      }
    });

    test('BackupSchedule values compare by value and print their fields', () {
      // Built from run-time values, so equal values are distinct objects.
      BackupWallTime at(String hhmm) {
        final parts = hhmm.split(':').map(int.parse).toList();
        return BackupWallTime(parts[0], parts[1]);
      }

      final a = at('03:00');
      expect(a, at('03:00'));
      expect(a.hashCode, at('03:00').hashCode);
      expect(a, isNot(at('03:01')));
      expect(a, isNot(at('04:00')));
      expect(a.toString(), 'BackupWallTime(03:00)');

      final groups = <List<BackupSchedule>>[
        [
          const BackupScheduleOff(),
          BackupSchedule.fromJson({'kind': 'off'}),
        ],
        [
          BackupScheduleEveryHours(int.parse('6')),
          BackupSchedule.fromJson({'kind': 'every_hours', 'hours': 6}),
        ],
        [
          BackupScheduleDaily(at('03:00')),
          BackupSchedule.fromJson({'kind': 'daily', 'at': '03:00'}),
        ],
        [
          BackupScheduleWeekly(BackupWeekday.mon, at('03:00')),
          BackupSchedule.fromJson({
            'kind': 'weekly',
            'day': 'mon',
            'at': '03:00',
          }),
        ],
      ];
      for (final group in groups) {
        expect(group[0], group[1], reason: '${group[0]}');
        expect(group[0].hashCode, group[1].hashCode, reason: '${group[0]}');
        expect({group[0]}, contains(group[1]));
      }
      // Different values, and different kinds with the same numbers, differ.
      final different = <BackupSchedule>[
        BackupScheduleEveryHours(int.parse('12')),
        BackupScheduleDaily(at('03:01')),
        BackupScheduleDaily(at('04:00')),
        BackupScheduleWeekly(BackupWeekday.tue, at('03:00')),
        BackupScheduleWeekly(BackupWeekday.mon, at('03:01')),
        BackupScheduleEveryHours(int.parse('3')),
      ];
      for (final other in different) {
        for (final group in groups) {
          expect(group[0], isNot(other), reason: '${group[0]} vs $other');
        }
      }
      expect(
        BackupScheduleDaily(at('03:00')),
        isNot(BackupScheduleWeekly(BackupWeekday.mon, at('03:00'))),
      );

      expect(const BackupScheduleOff().toString(), 'BackupScheduleOff()');
      expect(
        BackupScheduleEveryHours(int.parse('6')).toString(),
        'BackupScheduleEveryHours(6)',
      );
      expect(
        BackupScheduleDaily(at('03:00')).toString(),
        'BackupScheduleDaily(03:00)',
      );
      expect(
        BackupScheduleWeekly(BackupWeekday.mon, at('03:00')).toString(),
        'BackupScheduleWeekly(mon, 03:00)',
      );
    });

    test('BackupWallTime rejects a time outside 00:00 to 23:59', () {
      for (final (h, m) in [(24, 0), (0, 60), (-1, 0), (0, -1), (99, 99)]) {
        expect(
          () => BackupWallTime(h, m),
          throwsA(isA<AssertionError>()),
          reason: '$h:$m',
        );
      }
    });
  });

  group('utcOffsetAtProvider (AC 6)', () {
    test(
      'utcOffsetAtProvider defaults to the local offset of the given instant',
      () {
        final c = ProviderContainer();
        addTearDown(c.dispose);
        final offsetAt = c.read(utcOffsetAtProvider);
        // Winter and summer instants, plus each side of a US and an EU change:
        // the default follows this computer's zone at each instant.
        for (final t in [
          DateTime.utc(2027, 1, 15, 12),
          DateTime.utc(2027, 7, 15, 12),
          DateTime.utc(2026, 3, 8, 6, 59),
          DateTime.utc(2026, 3, 8, 7),
          DateTime.utc(2026, 10, 25, 0, 59),
          DateTime.utc(2026, 10, 25, 1),
          DateTime(2026, 11, 28, 14, 20),
        ]) {
          expect(offsetAt(t), t.toLocal().timeZoneOffset, reason: '$t');
        }
      },
    );

    // CI runs in UTC, where a constant zero offset passes the test above. A
    // child `flutter test` under a real TZ is the only way to see the default
    // follow a zone that has DST (or a +05:30 offset).
    test('utcOffsetAtProvider follows the zone the process runs in, with and without DST', () async {
      const probe = '''
import 'dart:convert';
import 'dart:io';

import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:open_memex_app/src/state/backup_schedule.dart';

void main() {
  test('the default offset in this process zone', () {
    final want = jsonDecode(Platform.environment['ZONE_PROBE_EXPECT']!) as List;
    final c = ProviderContainer();
    addTearDown(c.dispose);
    final offsetAt = c.read(utcOffsetAtProvider);
    for (final [iso as String, minutes as int] in want.cast<List<Object?>>()) {
      expect(offsetAt(DateTime.parse(iso)).inMinutes, minutes, reason: iso);
    }
  });
}
''';
      final zones = <String, List<List<Object>>>{
        // America/New_York: EST and EDT, each side of both 2026 changes.
        'America/New_York': [
          ['2027-01-15T12:00:00Z', -300],
          ['2027-07-15T12:00:00Z', -240],
          ['2026-03-08T06:59:59Z', -300],
          ['2026-03-08T07:00:00Z', -240],
          ['2026-11-01T05:59:59Z', -240],
          ['2026-11-01T06:00:00Z', -300],
        ],
        // Asia/Kolkata: +05:30 all year.
        'Asia/Kolkata': [
          ['2027-01-15T12:00:00Z', 330],
          ['2027-07-15T12:00:00Z', 330],
        ],
      };
      final dir = Directory(
        '${Directory.current.path}/.dart_tool/zone_probe_$pid',
      )..createSync(recursive: true);
      addTearDown(() => dir.deleteSync(recursive: true));
      final file = File('${dir.path}/zone_probe_test.dart')
        ..writeAsStringSync(probe);

      // One child at a time: two `flutter test` runs in one package race on
      // the native-assets build ("Failed to code sign binary"). A child that
      // loses that race with another flutter command is run again.
      for (final z in zones.entries) {
        late ProcessResult run;
        for (var attempt = 0; attempt < 5; attempt++) {
          run = await Process.run(
            'flutter',
            ['test', '--no-pub', file.path],
            workingDirectory: Directory.current.path,
            environment: {
              'TZ': z.key,
              'ZONE_PROBE_EXPECT': jsonEncode(z.value),
            },
          );
          final output = '${run.stdout}${run.stderr}';
          if (run.exitCode == 0 || !output.contains('native_assets')) break;
          await Future<void>.delayed(Duration(seconds: 1 + attempt));
        }
        expect(
          run.exitCode,
          0,
          reason: '${z.key}:\n${run.stdout}\n${run.stderr}',
        );
      }
    }, timeout: const Timeout(Duration(minutes: 5)));

    testWidgets('utcOffsetAtProvider can be overridden in a ProviderScope', (
      tester,
    ) async {
      // A zone like Europe/London around 25 October 2026 01:00 UTC.
      final change = DateTime.utc(2026, 10, 25, 1);
      Duration london(DateTime t) =>
          t.isBefore(change) ? const Duration(hours: 1) : Duration.zero;
      final before = DateTime.utc(2026, 10, 25, 0, 30);
      final after = DateTime.utc(2026, 10, 25, 1, 30);
      final seen = <String, List<Duration>>{};

      Widget reader(String key) => Consumer(
        builder: (context, ref, _) {
          final offsetAt = ref.watch(utcOffsetAtProvider);
          seen[key] = [offsetAt(before), offsetAt(after)];
          return const SizedBox.shrink();
        },
      );

      await tester.pumpWidget(
        Directionality(
          textDirection: TextDirection.ltr,
          child: Column(
            children: [
              ProviderScope(
                overrides: [utcOffsetAtProvider.overrideWithValue(london)],
                child: reader('overridden'),
              ),
              ProviderScope(child: reader('default')),
            ],
          ),
        ),
      );

      expect(seen['overridden'], [const Duration(hours: 1), Duration.zero]);
      expect(seen['default'], [
        before.toLocal().timeZoneOffset,
        after.toLocal().timeZoneOffset,
      ]);
    });
  });
}
