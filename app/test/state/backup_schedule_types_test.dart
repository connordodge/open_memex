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
      ]) {
        expect(names, contains(want));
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
