// WI #202 (A1, Spec #197 R29-R33, R39, TD6; architecture D1, D2, D24, D30):
// schedule evaluation in Dart. `evaluateSchedule`, `lastSlotAtOrBefore` and
// `firstSlotAfter` against every row of the shared table
// `test/fixtures/backup/schedule_cases.json` (the same table the Rust port in
// memex-core `backup::schedule` reads), plus hand-built cases for each
// acceptance criterion. Wall time becomes an instant only through the
// injected `UtcOffsetAt`; the test zones replay a zone's offset transitions.
import 'dart:convert';
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:open_memex_app/src/state/backup_models.dart';
import 'package:open_memex_app/src/state/backup_schedule.dart';

const _tablePath = 'test/fixtures/backup/schedule_cases.json';
const _sourcePath = 'lib/src/state/backup_schedule.dart';

const _min = 60000;
const _hour = 3600000;
const _day = 86400000;

// ---------------------------------------------------------------------------
// Test seam: zones built from explicit offset transitions.
// ---------------------------------------------------------------------------

Map<String, Object?> _table() =>
    jsonDecode(File(_tablePath).readAsStringSync()) as Map<String, Object?>;

/// A zone given as `(fromMs, offsetMinutes)` transitions sorted by `fromMs`:
/// the offset at `t` is that of the last transition with `fromMs <= t` (a
/// transition applies from its own instant). Reads only the instant of `t`,
/// never its `isUtc` flag or the machine's zone.
UtcOffsetAt _zone(List<(int, int)> transitions) => (DateTime t) {
  final ms = t.millisecondsSinceEpoch;
  var minutes = transitions.first.$2;
  for (final (from, offset) in transitions) {
    if (from > ms) break;
    minutes = offset;
  }
  return Duration(minutes: minutes);
};

List<(int, int)> _transitionsOf(Map<String, Object?> table, String name) {
  final zones = (table['zones']! as Map).cast<String, Object?>();
  final zone = (zones[name]! as Map).cast<String, Object?>();
  return [
    for (final t in (zone['transitions']! as List).cast<Map>())
      (t['from_ms']! as int, t['offset_minutes']! as int),
  ];
}

final Map<String, Object?> _shared = _table();
final UtcOffsetAt _utcZone = _zone(const [(0, 0)]);
UtcOffsetAt _fixed(int offsetMinutes) => _zone([(0, offsetMinutes)]);
final UtcOffsetAt _london = _zone(_transitionsOf(_shared, 'london_2026_2027'));
final UtcOffsetAt _newYork = _zone(
  _transitionsOf(_shared, 'new_york_2026_2027'),
);

/// The unix ms of `y-mo-d h:mi` UTC.
int _utc(int y, int mo, int d, [int h = 0, int mi = 0]) =>
    DateTime.utc(y, mo, d, h, mi).millisecondsSinceEpoch;

DateTime _t(int ms) => DateTime.fromMillisecondsSinceEpoch(ms, isUtc: true);

DateTime? _tOrNull(int? ms) => ms == null ? null : _t(ms);

// ---------------------------------------------------------------------------
// Schedules and histories.
// ---------------------------------------------------------------------------

BackupSchedule _every(int hours) => BackupScheduleEveryHours(hours);

BackupSchedule _daily(int hour, int minute) =>
    BackupScheduleDaily(BackupWallTime(hour, minute));

BackupSchedule _weekly(BackupWeekday day, int hour, int minute) =>
    BackupScheduleWeekly(day, BackupWallTime(hour, minute));

/// A history whose last attempt at [at] succeeded with [result].
BackupStatus _succeeded(int at, String result) => BackupStatus(
  lastAttemptAt: _t(at),
  lastSuccessAt: _t(at),
  lastResult: result,
);

/// A history whose last attempt at [attempt] failed, after a success at
/// [success] (or none).
BackupStatus _failed(int attempt, int? success) =>
    _state(attempt, success, 'backup_failed');

/// A history with an explicit attempt, success and result.
BackupStatus _state(int attempt, int? success, String result) => BackupStatus(
  lastAttemptAt: _t(attempt),
  lastSuccessAt: _tOrNull(success),
  lastResult: result,
);

// ---------------------------------------------------------------------------
// Evaluations as comparable records (instants as unix ms).
// ---------------------------------------------------------------------------

typedef _Ev = ({bool due, bool failurePending, int? nextRunAt, int? retryAt});

_Ev _ev(bool due, bool failurePending, int? nextRunAt, int? retryAt) => (
  due: due,
  failurePending: failurePending,
  nextRunAt: nextRunAt,
  retryAt: retryAt,
);

void _expectUtc(DateTime? t, String what) {
  if (t != null) expect(t.isUtc, isTrue, reason: '$what is a UTC DateTime');
}

_Ev _evalAt(
  BackupSchedule schedule,
  BackupStatus? status,
  int now,
  UtcOffsetAt zone,
) {
  final e = evaluateSchedule(schedule, status, _t(now), zone);
  _expectUtc(e.nextRunAt, 'nextRunAt');
  _expectUtc(e.retryAt, 'retryAt');
  return _ev(
    e.due,
    e.failurePending,
    e.nextRunAt?.millisecondsSinceEpoch,
    e.retryAt?.millisecondsSinceEpoch,
  );
}

int? _last(BackupSchedule schedule, int at, UtcOffsetAt zone) {
  final slot = lastSlotAtOrBefore(schedule, _t(at), zone);
  _expectUtc(slot, 'lastSlotAtOrBefore');
  return slot?.millisecondsSinceEpoch;
}

int? _first(BackupSchedule schedule, int at, UtcOffsetAt zone) {
  final slot = firstSlotAfter(schedule, _t(at), zone);
  _expectUtc(slot, 'firstSlotAfter');
  return slot?.millisecondsSinceEpoch;
}

/// [source] with `/* */` and `//` comments removed: only code lines.
String _codeOnly(String source) => source
    .replaceAll(RegExp(r'/\*[\s\S]*?\*/'), '')
    .split('\n')
    .map((line) {
      final i = line.indexOf('//');
      return i < 0 ? line : line.substring(0, i);
    })
    .join('\n');

void main() {
  // -------------------------------------------------------------------------
  // AC 1: every row of schedule_cases.json
  // -------------------------------------------------------------------------
  group('schedule_cases.json (AC 1)', () {
    test('evaluateSchedule matches every row of schedule_cases.json', () {
      expect(_shared['retry_after_ms'], _hour);
      final rows = (_shared['cases']! as List).cast<Map<String, Object?>>();
      expect(rows.length, greaterThanOrEqualTo(100));
      final zones = <String, UtcOffsetAt>{};
      for (final row in rows) {
        final name = row['name']! as String;
        final zoneName = row['zone']! as String;
        final zone = zones.putIfAbsent(
          zoneName,
          () => _zone(_transitionsOf(_shared, zoneName)),
        );
        final schedule = BackupSchedule.fromJson(
          (row['schedule']! as Map).cast<String, Object?>(),
        );
        final rawState = row['state'] as Map?;
        final status = rawState == null
            ? null
            : BackupStatus.fromStateJson(rawState.cast<String, Object?>());
        final want = (row['expected']! as Map).cast<String, Object?>();
        expect(
          _evalAt(schedule, status, row['now']! as int, zone),
          _ev(
            want['due']! as bool,
            want['failure_pending']! as bool,
            want['next_run_at'] as int?,
            want['retry_at'] as int?,
          ),
          reason: name,
        );
      }
    });

    test('ScheduleEvaluation compares all four fields by value', () {
      ScheduleEvaluation make({
        bool due = true,
        bool pending = true,
        int? next = 1795875600000,
        int? retry = 1795879200000,
      }) => ScheduleEvaluation(
        due: due,
        failurePending: pending,
        nextRunAt: _tOrNull(next),
        retryAt: _tOrNull(retry),
      );

      final a = make();
      final b = make();
      expect(identical(a, b), isFalse);
      expect(a == b, isTrue);
      expect(a.hashCode, b.hashCode);
      expect(a.due, isTrue);
      expect(a.failurePending, isTrue);
      expect(a.nextRunAt, _t(1795875600000));
      expect(a.retryAt, _t(1795879200000));
      for (final (what, other) in [
        ('due', make(due: false)),
        ('failurePending', make(pending: false)),
        ('nextRunAt', make(next: 1795875600001)),
        ('nextRunAt null', make(next: null)),
        ('retryAt', make(retry: 1795879200001)),
        ('retryAt null', make(retry: null)),
      ]) {
        expect(a == other, isFalse, reason: what);
      }
    });

    test('ScheduleEvaluation toString shows all four fields', () {
      ScheduleEvaluation make({
        bool due = false,
        bool pending = false,
        int? next = 1795875600000,
        int? retry = 1795879200000,
      }) => ScheduleEvaluation(
        due: due,
        failurePending: pending,
        nextRunAt: _tOrNull(next),
        retryAt: _tOrNull(retry),
      );

      final text = make().toString();
      expect(text, isNot(contains('Instance of')));
      for (final (what, other) in [
        ('due', make(due: true)),
        ('failurePending', make(pending: true)),
        ('nextRunAt', make(next: 1795875660000)),
        ('retryAt', make(retry: 1795879260000)),
      ]) {
        expect(other.toString(), isNot(text), reason: what);
      }
    });

    test('evaluateSchedule returns UTC instants for a local now', () {
      // A `now` without the UTC flag (as DateTime.now() gives) is the same
      // instant; the results are still UTC DateTimes.
      final nowMs = _utc(2026, 11, 25, 10, 0);
      final localNow = DateTime.fromMillisecondsSinceEpoch(nowMs);
      final hourly = evaluateSchedule(_every(6), null, localNow, _utcZone);
      expect(hourly.due, isTrue);
      expect(hourly.nextRunAt?.millisecondsSinceEpoch, nowMs);
      expect(hourly.nextRunAt?.isUtc, isTrue);

      final failed = evaluateSchedule(
        _daily(3, 0),
        _failed(nowMs + _hour, nowMs - _day),
        localNow,
        _utcZone,
      );
      expect(failed.retryAt?.millisecondsSinceEpoch, nowMs);
      expect(failed.retryAt?.isUtc, isTrue);
      expect(
        failed.nextRunAt?.millisecondsSinceEpoch,
        _utc(2026, 11, 25, 3, 0),
      );
      expect(failed.nextRunAt?.isUtc, isTrue);
    });

    test('daily missed slots are due once then not until the next slot', () {
      final sched = _daily(3, 0);
      final now = _utc(2026, 11, 25, 10, 0);
      final slot = _utc(2026, 11, 25, 3, 0);
      final tomorrow = slot + _day;

      expect(
        _evalAt(sched, null, now, _utcZone),
        _ev(true, false, slot, null),
        reason: 'never backed up',
      );
      expect(
        _evalAt(sched, _succeeded(slot - 3 * _day, 'created'), now, _utcZone),
        _ev(true, false, slot, null),
        reason: 'three missed slots',
      );
      final caughtUp = _succeeded(now, 'created');
      expect(
        _evalAt(sched, caughtUp, now, _utcZone),
        _ev(false, false, tomorrow, null),
        reason: 'after the catch-up run',
      );
      expect(
        _evalAt(sched, caughtUp, tomorrow - 1, _utcZone),
        _ev(false, false, tomorrow, null),
        reason: '1 ms before the next slot',
      );
      expect(
        _evalAt(sched, caughtUp, tomorrow, _utcZone),
        _ev(true, false, tomorrow, null),
        reason: 'at the next slot',
      );
      expect(
        _evalAt(sched, _succeeded(slot, 'created'), slot, _utcZone),
        _ev(false, false, tomorrow, null),
        reason: 'success at the slot, now at the slot',
      );
      final justBefore = _succeeded(slot - 1, 'created');
      expect(
        _evalAt(sched, justBefore, slot + _hour, _utcZone),
        _ev(true, false, slot, null),
        reason: 'success 1 ms before the slot',
      );
      expect(
        _evalAt(sched, justBefore, slot - 1, _utcZone),
        _ev(false, false, slot, null),
        reason: 'now 1 ms before the slot',
      );
    });

    test('a daily or weekly success after now is not due and runs next at the first slot after it', () {
      // D24: the clock went back past the last success (a backward jump).
      final sched = _daily(3, 0);
      final now = _utc(2026, 11, 25, 10, 0);
      final tomorrow = _utc(2026, 11, 26, 3, 0);
      for (final (success, wantNext) in [
        (_utc(2026, 11, 25, 12, 0), tomorrow),
        (tomorrow - 1, tomorrow),
        (tomorrow, tomorrow + _day),
        (tomorrow + _hour, tomorrow + _day),
      ]) {
        expect(
          _evalAt(sched, _succeeded(success, 'created'), now, _utcZone),
          _ev(false, false, wantNext, null),
          reason: 'daily, success at $success',
        );
      }
      // Weekly monday 03:00: a success on the coming Monday slot (the
      // clock went back five days) runs next on the Monday after.
      expect(
        _evalAt(
          _weekly(BackupWeekday.mon, 3, 0),
          _succeeded(_utc(2026, 11, 30, 3, 0), 'created'),
          now,
          _utcZone,
        ),
        _ev(false, false, _utc(2026, 12, 7, 3, 0), null),
        reason: 'weekly',
      );
    });

    test('weekly resolves to the latest matching day and the first slot after to the next', () {
      final sched = _weekly(BackupWeekday.mon, 9, 0);
      // 2026-11-25 is a Wednesday.
      final now = _utc(2026, 11, 25, 12, 0);
      final monday = _utc(2026, 11, 23, 9, 0);
      final nextMonday = _utc(2026, 11, 30, 9, 0);
      final lastMonday = _utc(2026, 11, 16, 9, 0);
      expect(_last(sched, now, _utcZone), monday);
      expect(_first(sched, now, _utcZone), nextMonday);
      expect(_last(sched, monday, _utcZone), monday);
      expect(_first(sched, monday, _utcZone), nextMonday);
      expect(_last(sched, monday - 1, _utcZone), lastMonday);
      expect(_first(sched, monday - 1, _utcZone), monday);
      expect(_last(sched, _utc(2026, 11, 29, 23, 59), _utcZone), monday);

      expect(
        _evalAt(sched, _succeeded(lastMonday, 'created'), now, _utcZone),
        _ev(true, false, monday, null),
        reason: 'last success the Monday before',
      );
      expect(
        _evalAt(sched, _succeeded(monday + 5 * _min, 'created'), now, _utcZone),
        _ev(false, false, nextMonday, null),
        reason: 'backed up Monday',
      );

      // London summer time: 2026-06-08 is a Monday; 09:00 BST is 08:00 UTC.
      final at = _utc(2026, 6, 10, 12, 0);
      expect(_last(sched, at, _london), _utc(2026, 6, 8, 8, 0));
      expect(_first(sched, at, _london), _utc(2026, 6, 15, 8, 0));

      // Across the March change: Sunday 12:00 is 12:00 UTC on 03-22 and
      // 11:00 UTC on 03-29.
      final sunday = _weekly(BackupWeekday.sun, 12, 0);
      expect(
        _first(sunday, _utc(2026, 3, 22, 12, 0), _london),
        _utc(2026, 3, 29, 11, 0),
      );
      expect(
        _last(sunday, _utc(2026, 3, 30, 0, 0), _london),
        _utc(2026, 3, 29, 11, 0),
      );
    });

    test('weekly slot lands on each named day', () {
      // 2026-11-28 12:00 UTC is a Saturday.
      final at = _utc(2026, 11, 28, 12, 0);
      for (final (day, last, first) in [
        (BackupWeekday.mon, (11, 23), (11, 30)),
        (BackupWeekday.tue, (11, 24), (12, 1)),
        (BackupWeekday.wed, (11, 25), (12, 2)),
        (BackupWeekday.thu, (11, 26), (12, 3)),
        (BackupWeekday.fri, (11, 27), (12, 4)),
        (BackupWeekday.sat, (11, 28), (12, 5)),
        (BackupWeekday.sun, (11, 22), (11, 29)),
      ]) {
        final sched = _weekly(day, 9, 0);
        expect(
          _last(sched, at, _utcZone),
          _utc(2026, last.$1, last.$2, 9, 0),
          reason: '${day.name} last',
        );
        expect(
          _first(sched, at, _utcZone),
          _utc(2026, first.$1, first.$2, 9, 0),
          reason: '${day.name} first',
        );
      }
    });
  });

  // -------------------------------------------------------------------------
  // AC 2: every_hours boundaries
  // -------------------------------------------------------------------------
  group('every_hours (AC 2)', () {
    test('every_hours is due exactly N hours after the last success and not 1 ms before', () {
      final now = _utc(2026, 11, 25, 12, 0);
      expect(backupScheduleEveryHours, [1, 2, 3, 4, 6, 8, 12, 24]);
      for (final n in backupScheduleEveryHours) {
        final span = n * _hour;
        for (final (zoneName, zone) in [
          ('utc', _utcZone),
          ('london', _london),
        ]) {
          expect(
            _evalAt(_every(n), null, now, zone),
            _ev(true, false, now, null),
            reason: 'every $n hours, never backed up ($zoneName)',
          );
          expect(
            _evalAt(_every(n), _succeeded(now - span, 'created'), now, zone),
            _ev(true, false, now, null),
            reason: 'every $n hours, last success exactly $n h ago ($zoneName)',
          );
          expect(
            _evalAt(
              _every(n),
              _succeeded(now - span + 1, 'created'),
              now,
              zone,
            ),
            _ev(false, false, now + 1, null),
            reason: 'every $n hours, last success $n h - 1 ms ago ($zoneName)',
          );
        }
      }
    });

    test('every_hours with the last success after now is due now', () {
      // A backward clock jump: a success after now makes it due at once.
      final now = _utc(2026, 11, 25, 12, 0);
      for (final later in [1, _hour, 2 * _day]) {
        expect(
          _evalAt(_every(6), _succeeded(now + later, 'created'), now, _utcZone),
          _ev(true, false, now, null),
          reason: 'last success $later ms after now',
        );
      }
      // A success exactly at now is not after now.
      expect(
        _evalAt(_every(6), _succeeded(now, 'created'), now, _utcZone),
        _ev(false, false, now + 6 * _hour, null),
        reason: 'success at now',
      );
    });

    test('every_hours counts instants across a DST change, not wall hours', () {
      // London 2026-10-25: 02:00 BST goes back to 01:00 GMT at 01:00 UTC.
      final success = _utc(2026, 10, 24, 12, 0);
      final next = success + 24 * _hour;
      expect(
        _evalAt(_every(24), _succeeded(success, 'created'), next - 1, _london),
        _ev(false, false, next, null),
        reason: '1 ms short of 24 h',
      );
      expect(
        _evalAt(_every(24), _succeeded(success, 'created'), next, _london),
        _ev(true, false, next, null),
        reason: 'exactly 24 h',
      );
    });

    test('an empty history evaluates like no history', () {
      // A hosted destination that never ran has every status key null.
      final now = _utc(2026, 11, 25, 10, 0);
      const empty = BackupStatus();
      expect(
        _evalAt(_every(6), empty, now, _utcZone),
        _ev(true, false, now, null),
        reason: 'every_hours',
      );
      expect(
        _evalAt(_daily(3, 0), empty, now, _utcZone),
        _ev(true, false, _utc(2026, 11, 25, 3, 0), null),
        reason: 'daily',
      );
    });
  });

  // -------------------------------------------------------------------------
  // AC 3: retry with a failure pending
  // -------------------------------------------------------------------------
  group('failure pending (AC 3)', () {
    test('every_hours failure retries one hour after the last attempt', () {
      final attempt = _utc(2026, 11, 25, 14, 0);
      final success = _utc(2026, 11, 25, 12, 0);
      final retry = attempt + _hour;
      final next = success + 6 * _hour;
      final s = _failed(attempt, success);
      expect(
        _evalAt(_every(6), s, retry - 1, _london),
        _ev(false, true, next, retry),
        reason: '1 ms before the retry',
      );
      expect(
        _evalAt(_every(6), s, retry, _london),
        _ev(true, true, next, retry),
        reason: 'at the retry',
      );

      // The schedule's next run can be at or before now while the retry waits.
      final oldSuccess = attempt - 7 * _hour;
      expect(
        _evalAt(
          _every(6),
          _failed(attempt, oldSuccess),
          attempt + 30 * _min,
          _utcZone,
        ),
        _ev(false, true, oldSuccess + 6 * _hour, retry),
        reason: 'a due schedule still waits for the retry',
      );

      // No success yet: next run now, retry an hour after the attempt.
      final now = attempt + 30 * _min;
      expect(
        _evalAt(_every(24), _failed(attempt, null), now, _utcZone),
        _ev(false, true, now, retry),
        reason: 'no success yet',
      );

      // The retry counts from the attempt, not the success.
      final hourly = _failed(attempt, attempt - 30 * _min);
      expect(
        _evalAt(_every(1), hourly, attempt + 45 * _min, _utcZone),
        _ev(false, true, attempt + 30 * _min, retry),
        reason: 'every 1 hour, last success + 1 h is past',
      );
    });

    test('every_hours failure after now retries at once', () {
      // D24, a backward clock jump after a failed attempt.
      final now = _utc(2026, 11, 25, 12, 0);
      final success = now - 2 * _hour;
      for (final later in [1, _hour, 2 * _day]) {
        expect(
          _evalAt(_every(6), _failed(now + later, success), now, _utcZone),
          _ev(true, true, success + 6 * _hour, now),
          reason: 'failed attempt $later ms after now',
        );
      }
      // An attempt exactly at now is not after now: it waits the hour.
      expect(
        _evalAt(_every(6), _failed(now, success), now, _utcZone),
        _ev(false, true, success + 6 * _hour, now + _hour),
        reason: 'failed attempt at now',
      );
      // No success yet and the clock back.
      expect(
        _evalAt(_every(24), _failed(now + _hour, null), now, _utcZone),
        _ev(true, true, now, now),
        reason: 'no success yet, attempt after now',
      );
    });

    test(
      'daily failure retries at the earlier of one hour and the next slot',
      () {
        final sched = _daily(3, 0);
        final slot = _utc(2026, 11, 25, 3, 0);
        final yesterday = slot - _day;

        // Failed at 02:30: the 03:00 slot comes before 03:30.
        final early = _failed(_utc(2026, 11, 25, 2, 30), yesterday);
        expect(
          _evalAt(sched, early, _utc(2026, 11, 25, 2, 45), _utcZone),
          _ev(false, true, slot, slot),
          reason: '02:30 failure at 02:45',
        );
        expect(
          _evalAt(sched, early, slot - 1, _utcZone),
          _ev(false, true, slot, slot),
          reason: '02:30 failure 1 ms before the slot',
        );
        expect(
          _evalAt(sched, early, slot, _utcZone),
          _ev(true, true, slot, slot),
          reason: '02:30 failure at the slot',
        );

        // Failed at 03:10: tomorrow's slot is later than 04:10.
        final late = _failed(_utc(2026, 11, 25, 3, 10), yesterday);
        final retry = _utc(2026, 11, 25, 4, 10);
        expect(
          _evalAt(sched, late, _utc(2026, 11, 25, 3, 20), _utcZone),
          _ev(false, true, slot, retry),
          reason: '03:10 failure at 03:20',
        );
        expect(
          _evalAt(sched, late, retry - 1, _utcZone),
          _ev(false, true, slot, retry),
          reason: '03:10 failure 1 ms before 04:10',
        );
        expect(
          _evalAt(sched, late, retry, _utcZone),
          _ev(true, true, slot, retry),
          reason: '03:10 failure at 04:10',
        );

        // An attempt exactly at the slot: the next slot is strictly after it.
        expect(
          _evalAt(sched, _failed(slot, yesterday), slot + 30 * _min, _utcZone),
          _ev(false, true, slot, slot + _hour),
          reason: 'failure at the slot',
        );

        // Both sides of the earlier of: attempt at 02:00 (equal), 1 ms after
        // (the slot is earlier), 1 ms before (the hour is earlier).
        final now = _utc(2026, 11, 25, 2, 10);
        for (final (attempt, wantRetry) in [
          (slot - _hour, slot),
          (slot - _hour + 1, slot),
          (slot - _hour - 1, slot - 1),
        ]) {
          expect(
            _evalAt(sched, _failed(attempt, yesterday), now, _utcZone),
            _ev(false, true, slot, wantRetry),
            reason: 'attempt $attempt',
          );
        }

        // In London summer time, daily 03:00 is 02:00 UTC.
        final bstSlot = _utc(2026, 6, 10, 2, 0);
        expect(
          _evalAt(
            sched,
            _failed(_utc(2026, 6, 10, 1, 30), bstSlot - _day),
            _utc(2026, 6, 10, 1, 45),
            _london,
          ),
          _ev(false, true, bstSlot, bstSlot),
          reason: 'BST 02:30 failure',
        );
        expect(
          _evalAt(
            sched,
            _failed(_utc(2026, 6, 10, 2, 10), bstSlot - _day),
            _utc(2026, 6, 10, 2, 20),
            _london,
          ),
          _ev(false, true, bstSlot, _utc(2026, 6, 10, 3, 10)),
          reason: 'BST 03:10 failure',
        );
      },
    );

    test(
      'weekly failure retries at the earlier of one hour and the next slot',
      () {
        final sched = _weekly(BackupWeekday.mon, 3, 0);
        final monday = _utc(2026, 11, 23, 3, 0);
        final before = monday - 7 * _day;
        // Failed Monday 02:30: the 03:00 slot comes first.
        expect(
          _evalAt(
            sched,
            _failed(monday - 30 * _min, before),
            monday - 15 * _min,
            _utcZone,
          ),
          _ev(false, true, monday, monday),
          reason: 'monday 02:30 failure',
        );
        // Failed Wednesday 09:00: the hour comes first.
        final wednesday = _utc(2026, 11, 25, 9, 0);
        expect(
          _evalAt(
            sched,
            _failed(wednesday, before),
            wednesday + 10 * _min,
            _utcZone,
          ),
          _ev(false, true, monday, wednesday + _hour),
          reason: 'wednesday 09:00 failure',
        );
        // Exactly at the slot waits the full hour.
        expect(
          _evalAt(sched, _failed(monday, before), monday + 10 * _min, _utcZone),
          _ev(false, true, monday, monday + _hour),
          reason: 'failure at the slot',
        );
      },
    );

    test('daily and weekly failure after now retries at once', () {
      // D24: a failed attempt after now (the clock went back) retries at now.
      final now = _utc(2026, 11, 25, 10, 0);
      final slot = _utc(2026, 11, 25, 3, 0);
      for (final later in [1, _hour, 2 * _day]) {
        expect(
          _evalAt(
            _daily(3, 0),
            _failed(now + later, slot - _day),
            now,
            _utcZone,
          ),
          _ev(true, true, slot, now),
          reason: 'daily, failed attempt $later ms after now',
        );
      }
      expect(
        _evalAt(_daily(3, 0), _failed(now, slot - _day), now, _utcZone),
        _ev(false, true, slot, now + _hour),
        reason: 'daily, failed attempt exactly at now',
      );

      // Weekly monday 03:00; 2026-11-25 is a Wednesday.
      final monday = _utc(2026, 11, 23, 3, 0);
      expect(
        _evalAt(
          _weekly(BackupWeekday.mon, 3, 0),
          _failed(now + 2 * _day, monday - 7 * _day),
          now,
          _utcZone,
        ),
        _ev(true, true, monday, now),
        reason: 'weekly, failed attempt after now',
      );
    });

    test('a failed attempt before a later dated success is still pending', () {
      // D30: the success is after now (the clock went back), and the attempt
      // failed before it.
      final now = _utc(2026, 11, 25, 10, 0);
      final success = now + 2 * _hour;

      final attempt = now - 30 * _min;
      final s = _failed(attempt, success);
      expect(
        _evalAt(_every(6), s, now, _utcZone),
        _ev(false, true, now, attempt + _hour),
        reason: 'every_hours, attempt 30 minutes before now',
      );
      final atRetry = attempt + _hour;
      expect(
        _evalAt(_every(6), s, atRetry, _utcZone),
        _ev(true, true, atRetry, atRetry),
        reason: 'every_hours, at the retry',
      );
      expect(
        _evalAt(_every(6), s, atRetry - 1, _utcZone),
        _ev(false, true, atRetry - 1, atRetry),
        reason: 'every_hours, 1 ms before the retry',
      );
      expect(
        _evalAt(_every(6), _failed(now, now + 1), now, _utcZone),
        _ev(false, true, now, now + _hour),
        reason: 'every_hours, success 1 ms after the attempt',
      );

      // daily 03:00: the success Thursday 01:00 is after Wednesday's slot.
      final nextSlot = _utc(2026, 11, 26, 3, 0);
      final dailyAttempt = _utc(2026, 11, 25, 9, 20);
      final d = _failed(dailyAttempt, _utc(2026, 11, 26, 1, 0));
      expect(
        _evalAt(_daily(3, 0), d, now, _utcZone),
        _ev(false, true, nextSlot, dailyAttempt + _hour),
        reason: 'daily, retry in 20 minutes',
      );
      expect(
        _evalAt(_daily(3, 0), d, dailyAttempt + _hour, _utcZone),
        _ev(true, true, nextSlot, dailyAttempt + _hour),
        reason: 'daily, at the retry',
      );

      // weekly monday 03:00: the next slot after the success is Monday.
      final monday = _utc(2026, 11, 30, 3, 0);
      final weekly = _weekly(BackupWeekday.mon, 3, 0);
      expect(
        _evalAt(weekly, d, now, _utcZone),
        _ev(false, true, monday, dailyAttempt + _hour),
        reason: 'weekly, retry in 20 minutes',
      );
      expect(
        _evalAt(weekly, d, dailyAttempt + _hour, _utcZone),
        _ev(true, true, monday, dailyAttempt + _hour),
        reason: 'weekly, at the retry',
      );

      // off: the failure is reported, nothing retries.
      expect(
        _evalAt(const BackupScheduleOff(), d, now, _utcZone),
        _ev(false, true, null, null),
        reason: 'off',
      );
    });

    test('only a failure at the success instant is not pending', () {
      final now = _utc(2026, 11, 25, 10, 0);
      final at = now - 30 * _min;
      expect(
        _evalAt(_every(6), _state(at, at, 'backup_failed'), now, _utcZone),
        _ev(false, false, at + 6 * _hour, null),
        reason: 'attempt at the success instant',
      );
      for (final (attempt, success) in [(at - 1, at), (at + 1, at)]) {
        expect(
          _evalAt(
            _every(6),
            _state(attempt, success, 'backup_failed'),
            now,
            _utcZone,
          ),
          _ev(false, true, success + 6 * _hour, attempt + _hour),
          reason: 'attempt $attempt vs success $success',
        );
      }
      for (final result in ['created', 'unchanged']) {
        expect(
          _evalAt(_every(6), _state(at - _hour, at, result), now, _utcZone),
          _ev(false, false, at + 6 * _hour, null),
          reason: '$result attempt before the success',
        );
      }
      // Any code other than created / unchanged is a failure (D2).
      for (final code in ['backup_failed', 'destination_unwritable', 'x']) {
        expect(
          _evalAt(_every(6), _state(at, at - _day, code), now, _utcZone),
          _ev(false, true, at - _day + 6 * _hour, at + _hour),
          reason: code,
        );
      }
    });
  });

  // -------------------------------------------------------------------------
  // AC 4: off
  // -------------------------------------------------------------------------
  group('off (AC 4)', () {
    test('off is never due and has no next run or retry', () {
      final now = _utc(2026, 11, 25, 12, 0);
      final cases = <(String, BackupStatus?, bool)>[
        ('a failure an hour ago', _failed(now - _hour, now - 2 * _day), true),
        ('a failure with no success', _failed(now - 3 * _hour, null), true),
        ('a failure after now', _failed(now + _hour, now - _day), true),
        ('a failure long ago', _failed(now - 30 * _day, null), true),
        ('never backed up', null, false),
        ('backed up a week ago', _succeeded(now - 7 * _day, 'created'), false),
      ];
      for (final (what, status, pending) in cases) {
        for (final (zoneName, zone) in [
          ('utc', _utcZone),
          ('london', _london),
        ]) {
          expect(
            _evalAt(const BackupScheduleOff(), status, now, zone),
            _ev(false, pending, null, null),
            reason: 'off, $what ($zoneName)',
          );
        }
      }

      // The slot functions have no slot for off or every_hours.
      expect(_last(const BackupScheduleOff(), now, _utcZone), isNull);
      expect(_first(const BackupScheduleOff(), now, _utcZone), isNull);
      for (final n in backupScheduleEveryHours) {
        expect(_last(_every(n), now, _utcZone), isNull, reason: 'every $n');
        expect(_first(_every(n), now, _utcZone), isNull, reason: 'every $n');
      }
      // ...while daily has one either side of now (the stubs give none).
      expect(_last(_daily(3, 0), now, _utcZone), _utc(2026, 11, 25, 3, 0));
      expect(_first(_daily(3, 0), now, _utcZone), _utc(2026, 11, 26, 3, 0));
    });
  });

  // -------------------------------------------------------------------------
  // AC 5: DST gap and overlap
  // -------------------------------------------------------------------------
  group('DST (AC 5)', () {
    test('a DST gap slot resolves to the first valid minute after', () {
      // New York, 2026-03-08: 02:00 EST jumps to 03:00 EDT at 07:00 UTC.
      final jump = _utc(2026, 3, 8, 7, 0);
      final before = _utc(2026, 3, 7, 7, 30); // 03-07 02:30 EST
      final after = _utc(2026, 3, 9, 6, 30); // 03-09 02:30 EDT
      final sched = _daily(2, 30);
      expect(_last(sched, jump, _newYork), jump);
      expect(_last(sched, jump - 1, _newYork), before);
      expect(_first(sched, before, _newYork), jump);
      expect(_first(sched, jump, _newYork), after);

      // Each skipped minute lands on 03:00 EDT; the minute before the gap and
      // 03:00 itself are their own instants.
      for (final (h, m, want) in [
        (1, 59, _utc(2026, 3, 8, 6, 59)),
        (2, 0, jump),
        (2, 1, jump),
        (2, 59, jump),
        (3, 0, jump),
        (3, 1, _utc(2026, 3, 8, 7, 1)),
      ]) {
        expect(
          _first(_daily(h, m), _utc(2026, 3, 8, 0, 0), _newYork),
          want,
          reason: 'new york daily $h:$m on 03-08',
        );
      }

      // London, 2026-03-29: 01:00 GMT jumps to 02:00 BST at 01:00 UTC.
      final londonJump = _utc(2026, 3, 29, 1, 0);
      expect(
        _last(_daily(1, 30), londonJump, _london),
        londonJump,
        reason: 'london daily 01:30 on 03-29',
      );
      expect(
        _last(_daily(1, 30), londonJump - 1, _london),
        _utc(2026, 3, 28, 1, 30),
      );

      // evaluateSchedule: not due 1 ms before the shifted slot, due at it.
      final s = _succeeded(before, 'created');
      expect(
        _evalAt(sched, s, jump - 1, _newYork),
        _ev(false, false, jump, null),
        reason: '1 ms before the shifted slot',
      );
      expect(
        _evalAt(sched, s, jump, _newYork),
        _ev(true, false, jump, null),
        reason: 'at the shifted slot',
      );
    });

    test('a DST overlap slot is the first occurrence and not due again at the second', () {
      // New York, 2026-11-01: 02:00 EDT goes back to 01:00 EST at 06:00
      // UTC, so 01:30 happens at 05:30 UTC (EDT) and 06:30 UTC (EST).
      final first = _utc(2026, 11, 1, 5, 30);
      final second = _utc(2026, 11, 1, 6, 30);
      final nextDay = _utc(2026, 11, 2, 6, 30); // 11-02 01:30 EST
      final sched = _daily(1, 30);
      expect(_last(sched, second, _newYork), first);
      expect(_last(sched, first, _newYork), first);
      expect(_last(sched, first - 1, _newYork), _utc(2026, 10, 31, 5, 30));
      expect(_first(sched, first, _newYork), nextDay);

      expect(
        _evalAt(
          sched,
          _succeeded(_utc(2026, 10, 31, 5, 30), 'created'),
          first,
          _newYork,
        ),
        _ev(true, false, first, null),
        reason: 'at the first 01:30',
      );
      expect(
        _evalAt(sched, _succeeded(first, 'created'), second, _newYork),
        _ev(false, false, nextDay, null),
        reason: 'at the second 01:30',
      );

      // Backward jump on the same day: a success at 06:40 UTC with now at
      // 05:40 UTC is at or after the latest slot (05:30 UTC); not due.
      expect(
        _evalAt(
          sched,
          _succeeded(_utc(2026, 11, 1, 6, 40), 'created'),
          _utc(2026, 11, 1, 5, 40),
          _newYork,
        ),
        _ev(false, false, nextDay, null),
        reason: 'clock went back an hour',
      );

      // London, 2026-10-25: 02:00 BST goes back to 01:00 GMT at 01:00 UTC.
      final londonFirst = _utc(2026, 10, 25, 0, 30);
      expect(
        _last(_daily(1, 30), _utc(2026, 10, 25, 1, 30), _london),
        londonFirst,
        reason: 'london 01:30 twice',
      );
      expect(
        _last(_daily(1, 0), _utc(2026, 10, 25, 1, 0), _london),
        _utc(2026, 10, 25, 0, 0),
        reason: 'london 01:00 twice',
      );
      // 02:00 happens once, in GMT: the offset at 01:00 UTC is already GMT.
      expect(
        _last(_daily(2, 0), _utc(2026, 10, 25, 2, 0), _london),
        _utc(2026, 10, 25, 2, 0),
      );
      expect(
        _last(_daily(2, 0), _utc(2026, 10, 25, 2, 0) - 1, _london),
        _utc(2026, 10, 24, 1, 0),
      );
    });

    test('slot functions use the local date of the instant', () {
      // 2026-06-10 02:00 UTC is 06-09 22:00 EDT: the latest 23:00 is 06-08
      // 23:00 EDT (06-09 03:00 UTC), the next is 06-09 23:00 EDT.
      final at = _utc(2026, 6, 10, 2, 0);
      expect(_last(_daily(23, 0), at, _newYork), _utc(2026, 6, 9, 3, 0));
      expect(_first(_daily(23, 0), at, _newYork), _utc(2026, 6, 10, 3, 0));
      // +05:30: 00:00 local on 2026-11-26 is 11-25 18:30 UTC.
      final plus = _fixed(330);
      final at2 = _utc(2026, 11, 25, 19, 0);
      expect(_last(_daily(0, 0), at2, plus), _utc(2026, 11, 25, 18, 30));
      expect(_first(_daily(0, 0), at2, plus), _utc(2026, 11, 26, 18, 30));
    });
  });

  // -------------------------------------------------------------------------
  // AC 6: unchanged counts as a success
  // -------------------------------------------------------------------------
  group('unchanged (AC 6)', () {
    test('unchanged is not a failure and counts as the slot success', () {
      final now = _utc(2026, 11, 25, 10, 0);
      final slot = _utc(2026, 11, 25, 3, 0);
      expect(
        _evalAt(
          _daily(3, 0),
          _succeeded(slot + 5 * _min, 'unchanged'),
          now,
          _utcZone,
        ),
        _ev(false, false, slot + _day, null),
        reason: 'daily',
      );

      final monday = _utc(2026, 11, 23, 3, 0);
      expect(
        _evalAt(
          _weekly(BackupWeekday.mon, 3, 0),
          _succeeded(monday + 5 * _min, 'unchanged'),
          now,
          _utcZone,
        ),
        _ev(false, false, monday + 7 * _day, null),
        reason: 'weekly',
      );

      expect(
        _evalAt(_every(6), _succeeded(now - _hour, 'unchanged'), now, _utcZone),
        _ev(false, false, now + 5 * _hour, null),
        reason: 'every_hours',
      );

      // The result decides: an unchanged or created attempt after the last
      // success is not a failure, a failure code there is.
      final attempt = now - 30 * _min;
      final success = now - 2 * _hour;
      for (final result in ['unchanged', 'created']) {
        expect(
          _evalAt(_every(6), _state(attempt, success, result), now, _utcZone),
          _ev(false, false, success + 6 * _hour, null),
          reason: '$result attempt after the success',
        );
      }
      expect(
        _evalAt(
          _every(6),
          _state(attempt, success, 'backup_failed'),
          now,
          _utcZone,
        ),
        _ev(false, true, success + 6 * _hour, attempt + _hour),
        reason: 'backup_failed attempt after the success',
      );
    });
  });

  // -------------------------------------------------------------------------
  // AC 7: no wall clock, timer or machine zone in backup_schedule.dart
  // -------------------------------------------------------------------------
  group('time sources (AC 7)', () {
    test('backup_schedule.dart has no DateTime.now, Timer or toLocal outside utcOffsetAtProvider', () {
      final code = _codeOnly(File(_sourcePath).readAsStringSync());
      expect(code, isNot(contains('DateTime.now(')));
      expect(code, isNot(contains('DateTime.timestamp(')));
      expect(RegExp(r'\bTimer\b').hasMatch(code), isFalse);
      // The one `.toLocal(` is the D1 seam: utcOffsetAtProvider's default.
      final toLocal = RegExp(r'\.toLocal\(').allMatches(code).toList();
      expect(toLocal, hasLength(1));
      final start = code.indexOf('final utcOffsetAtProvider');
      expect(start, greaterThanOrEqualTo(0));
      final end = code.indexOf(';', start);
      expect(toLocal.single.start, inInclusiveRange(start, end));
    });

    test('evaluateSchedule reads offsets only from the injected UtcOffsetAt', () {
      // Offsets no build machine runs in, so a toLocal() or DateTime.now()
      // read gives a different answer.
      final now = _utc(2026, 11, 25, 12, 0);
      // -09:30: now is 02:30 local; today's 00:00 is 09:30 UTC.
      expect(
        _evalAt(_daily(0, 0), null, now, _fixed(-570)),
        _ev(true, false, _utc(2026, 11, 25, 9, 30), null),
        reason: '-09:30',
      );
      // +13:45: now is 11-26 01:45 local; 11-26 00:00 local is 11-25 10:15 UTC.
      expect(
        _evalAt(_daily(0, 0), null, now, _fixed(825)),
        _ev(true, false, _utc(2026, 11, 25, 10, 15), null),
        reason: '+13:45',
      );
      // every_hours with no history runs at the given now, not the machine's.
      final otherNow = _utc(2027, 2, 3, 4, 5) + 6;
      expect(
        _evalAt(_every(6), null, otherNow, _utcZone),
        _ev(true, false, otherNow, null),
        reason: 'every_hours now',
      );
    });
  });

  // -------------------------------------------------------------------------
  // Contracts at the edges of the input (verify round)
  // -------------------------------------------------------------------------
  group('edges of the input (AC 3, AC 5)', () {
    test('a pending failure without an attempt instant has no retry', () {
      final now = _utc(2026, 11, 25, 10, 0);
      final slot = _utc(2026, 11, 25, 3, 0);
      final noAttempt = BackupStatus(
        lastSuccessAt: _t(slot - _day),
        lastResult: 'backup_failed',
      );
      expect(
        _evalAt(_daily(3, 0), noAttempt, now, _utcZone),
        _ev(true, true, slot, null),
        reason: 'daily, the slot is due and there is no retry to wait for',
      );
      expect(
        _evalAt(_every(6), noAttempt, now, _utcZone),
        _ev(true, true, slot - _day + 6 * _hour, null),
        reason: 'every_hours, due by the success age alone',
      );
      final recent = BackupStatus(
        lastSuccessAt: _t(now - 2 * _hour),
        lastResult: 'backup_failed',
      );
      expect(
        _evalAt(_every(24), recent, now, _utcZone),
        _ev(false, true, now + 22 * _hour, null),
        reason: 'every_hours, not due and no retry',
      );
    });

    test(
      'a local date past the DateTime range gives no slot and does not throw',
      () {
        const max = 8640000000000000;
        final hour2 = _fixed(120);
        // 01:00 before the largest instant is past the range once +02:00 is added.
        final nearMax = _t(max - _hour);
        expect(_last(_daily(3, 0), max - _hour, hour2), isNull);
        expect(_first(_daily(3, 0), max - _hour, hour2), isNull);
        final e = evaluateSchedule(_daily(3, 0), null, nearMax, hour2);
        expect(e.due, isFalse);
        expect(e.nextRunAt, isNull);
        expect(e.retryAt, isNull);
        // The same at the other end of the range with a negative offset.
        const min = -8640000000000000;
        final back2 = _fixed(-120);
        expect(_last(_daily(3, 0), min + _hour, back2), isNull);
        expect(_first(_daily(3, 0), min + _hour, back2), isNull);
      },
    );

    test('a last success near the largest instant with a real now gives no next run and does not throw', () {
      const max = 8640000000000000;
      final now = _utc(2026, 11, 25, 12, 0);
      final zones = {
        'utc': _utcZone,
        '+14:00': _fixed(840),
        '-12:00': _fixed(-720),
      };
      final schedules = {
        'daily': _daily(3, 0),
        'weekly': _weekly(BackupWeekday.wed, 3, 0),
      };
      for (final MapEntry(key: zoneName, value: zone) in zones.entries) {
        for (final MapEntry(key: scheduleName, value: schedule)
            in schedules.entries) {
          // From inside the last day to a few days before it: the slots
          // scanned past the success run off the end of the range.
          for (var back = 0; back <= 10 * _day; back += 7 * _hour) {
            final success = max - back;
            final reason = '$scheduleName $zoneName success max-$back ms';
            final ScheduleEvaluation e;
            try {
              e = evaluateSchedule(
                schedule,
                _succeeded(success, 'created'),
                _t(now),
                zone,
              );
            } on Object catch (error) {
              fail('$reason threw $error');
            }
            expect(e.due, isFalse, reason: '$reason is not due');
            expect(e.failurePending, isFalse, reason: reason);
            expect(e.retryAt, isNull, reason: reason);
            _expectUtc(e.nextRunAt, reason);
            // A next run is never before the success it follows.
            final next = e.nextRunAt?.millisecondsSinceEpoch;
            if (next != null) {
              expect(next, greaterThan(success), reason: reason);
            }
          }
        }
      }
      // Exactly at the end of the range, the next slot is out of it.
      final atMax = evaluateSchedule(
        _daily(3, 0),
        _succeeded(max, 'created'),
        _t(now),
        _utcZone,
      );
      expect(atMax.nextRunAt, isNull);
      expect(atMax.due, isFalse);
      // every_hours has no slot scan: a success after now is due now.
      expect(
        _evalAt(_every(6), _succeeded(max - _hour, 'created'), now, _utcZone),
        _ev(true, false, now, null),
        reason: 'every_hours, success after now',
      );
    });

    test('a failed attempt near the smallest instant with a real now retries without throwing', () {
      const min = -8640000000000000;
      final now = _utc(2026, 11, 25, 12, 0);
      final zones = {
        'utc': _utcZone,
        '+14:00': _fixed(840),
        '-12:00': _fixed(-720),
      };
      final schedules = {
        'daily': _daily(3, 0),
        'weekly': _weekly(BackupWeekday.wed, 3, 0),
      };
      for (final MapEntry(key: zoneName, value: zone) in zones.entries) {
        for (final MapEntry(key: scheduleName, value: schedule)
            in schedules.entries) {
          for (var fwd = 0; fwd <= 10 * _day; fwd += 7 * _hour) {
            final attempt = min + fwd;
            final reason = '$scheduleName $zoneName attempt min+$fwd ms';
            final ScheduleEvaluation e;
            try {
              e = evaluateSchedule(
                schedule,
                _failed(attempt, null),
                _t(now),
                zone,
              );
            } on Object catch (error) {
              fail('$reason threw $error');
            }
            // The attempt is long past, so the failure is pending and its
            // retry is already due.
            expect(e.failurePending, isTrue, reason: reason);
            expect(e.due, isTrue, reason: '$reason is due');
            _expectUtc(e.retryAt, reason);
            final retry = e.retryAt?.millisecondsSinceEpoch;
            if (retry != null) {
              expect(retry, greaterThan(attempt), reason: reason);
              expect(retry, lessThanOrEqualTo(attempt + _hour));
            }
          }
        }
      }
      // every_hours takes no slot scan: attempt + 1 h.
      expect(
        _evalAt(_every(6), _failed(min + _hour, null), now, _utcZone),
        _ev(true, true, now, min + 2 * _hour),
        reason: 'every_hours, attempt near the smallest instant',
      );
    });

    test('a failed attempt near the largest instant retries at once without throwing', () {
      const max = 8640000000000000;
      final now = _utc(2026, 11, 25, 12, 0);
      for (final schedule in [
        _every(6),
        _daily(3, 0),
        _weekly(BackupWeekday.mon, 3, 0),
      ]) {
        for (var back = 0; back <= 3 * _day; back += 5 * _hour) {
          final e = evaluateSchedule(
            schedule,
            _failed(max - back, null),
            _t(now),
            _fixed(840),
          );
          expect(e.failurePending, isTrue, reason: '$schedule max-$back');
          expect(e.retryAt, _t(now), reason: '$schedule max-$back');
          expect(e.due, isTrue, reason: '$schedule max-$back');
        }
      }
    });
  });
}
