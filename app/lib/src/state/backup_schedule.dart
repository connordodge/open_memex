import 'dart:math';

import 'package:flutter_riverpod/flutter_riverpod.dart';

import 'backup_models.dart';

// Backup schedules (Spec #197 R28-R34, R52; architecture D1, D2): the
// schedule types and their JSON shape, shared with the vault server. The due
// rule is pinned by `test/fixtures/backup/schedule_cases.json`.

/// The hour counts an every-N-hours schedule may use (R28).
const List<int> backupScheduleEveryHours = <int>[1, 2, 3, 4, 6, 8, 12, 24];

/// A day of the week, `mon`..`sun` on the wire.
enum BackupWeekday { mon, tue, wed, thu, fri, sat, sun }

/// A wall-clock time of day, `HH:MM` on the wire (00:00 to 23:59).
class BackupWallTime {
  const BackupWallTime(this.hour, this.minute)
    : assert(hour >= 0 && hour < 24),
      assert(minute >= 0 && minute < 60);

  /// Reads `HH:MM`; throws [FormatException] for anything else.
  factory BackupWallTime.parse(String text) {
    final match = _hhmm.firstMatch(text);
    if (match != null) {
      final hour = int.parse(match[1]!);
      final minute = int.parse(match[2]!);
      if (hour < 24 && minute < 60) return BackupWallTime(hour, minute);
    }
    throw FormatException('not a wall time HH:MM (00:00 to 23:59)', text);
  }

  /// Exactly two ASCII digits, a colon and two ASCII digits.
  static final _hhmm = RegExp(r'^([0-9]{2}):([0-9]{2})$');

  final int hour;
  final int minute;

  /// `HH:MM`.
  String format() =>
      '${hour.toString().padLeft(2, '0')}:${minute.toString().padLeft(2, '0')}';

  @override
  bool operator ==(Object other) =>
      identical(this, other) ||
      other is BackupWallTime && other.hour == hour && other.minute == minute;

  @override
  int get hashCode => Object.hash(hour, minute);

  @override
  String toString() => 'BackupWallTime(${format()})';
}

/// When a destination backs up automatically (R28, R52).
sealed class BackupSchedule {
  const BackupSchedule();

  /// Reads one of R52's four shapes; throws [FormatException] for an unknown
  /// kind or day, an hour count outside [backupScheduleEveryHours], an `at`
  /// that is not `HH:MM`, or a key the shape does not list (e.g. a `day` on a
  /// daily schedule).
  factory BackupSchedule.fromJson(Map<String, Object?> json) {
    final kind = json['kind'];
    final keys = _keys[kind];
    if (keys == null) {
      throw FormatException('unknown schedule kind', kind);
    }
    for (final key in json.keys) {
      if (!keys.contains(key)) {
        throw FormatException('$kind schedule has no key "$key"', json);
      }
    }
    switch (kind) {
      case 'off':
        return const BackupScheduleOff();
      case 'every_hours':
        final hours = json['hours'];
        if (hours is int && backupScheduleEveryHours.contains(hours)) {
          return BackupScheduleEveryHours(hours);
        }
        throw FormatException(
          'every_hours hours is not one of $backupScheduleEveryHours',
          hours,
        );
      case 'daily':
        return BackupScheduleDaily(_at(json));
      case 'weekly':
        return BackupScheduleWeekly(_day(json), _at(json));
      default:
        throw FormatException('unknown schedule kind', kind);
    }
  }

  /// The keys each kind's shape has (R52).
  static const Map<String, Set<String>> _keys = {
    'off': {'kind'},
    'every_hours': {'kind', 'hours'},
    'daily': {'kind', 'at'},
    'weekly': {'kind', 'day', 'at'},
  };

  static BackupWallTime _at(Map<String, Object?> json) {
    final at = json['at'];
    if (at is String) return BackupWallTime.parse(at);
    throw FormatException('schedule at is not HH:MM', at);
  }

  static BackupWeekday _day(Map<String, Object?> json) {
    final day = json['day'];
    for (final d in BackupWeekday.values) {
      if (d.name == day) return d;
    }
    throw FormatException('schedule day is not mon..sun', day);
  }

  Map<String, Object?> toJson();
}

/// `{"kind":"off"}`: only "back up now".
final class BackupScheduleOff extends BackupSchedule {
  const BackupScheduleOff();

  @override
  Map<String, Object?> toJson() => {'kind': 'off'};

  @override
  bool operator ==(Object other) => other is BackupScheduleOff;

  @override
  int get hashCode => (BackupScheduleOff).hashCode;

  @override
  String toString() => 'BackupScheduleOff()';
}

/// `{"kind":"every_hours","hours":N}`: every [hours] hours after the last
/// success.
final class BackupScheduleEveryHours extends BackupSchedule {
  const BackupScheduleEveryHours(this.hours);

  final int hours;

  @override
  Map<String, Object?> toJson() => {'kind': 'every_hours', 'hours': hours};

  @override
  bool operator ==(Object other) =>
      identical(this, other) ||
      other is BackupScheduleEveryHours && other.hours == hours;

  @override
  int get hashCode => Object.hash(BackupScheduleEveryHours, hours);

  @override
  String toString() => 'BackupScheduleEveryHours($hours)';
}

/// `{"kind":"daily","at":"HH:MM"}`: every day at [at].
final class BackupScheduleDaily extends BackupSchedule {
  const BackupScheduleDaily(this.at);

  final BackupWallTime at;

  @override
  Map<String, Object?> toJson() => {'kind': 'daily', 'at': at.format()};

  @override
  bool operator ==(Object other) =>
      identical(this, other) || other is BackupScheduleDaily && other.at == at;

  @override
  int get hashCode => Object.hash(BackupScheduleDaily, at);

  @override
  String toString() => 'BackupScheduleDaily(${at.format()})';
}

/// `{"kind":"weekly","day":"mon".."sun","at":"HH:MM"}`: every [day] at [at].
final class BackupScheduleWeekly extends BackupSchedule {
  const BackupScheduleWeekly(this.day, this.at);

  final BackupWeekday day;
  final BackupWallTime at;

  @override
  Map<String, Object?> toJson() => {
    'kind': 'weekly',
    'day': day.name,
    'at': at.format(),
  };

  @override
  bool operator ==(Object other) =>
      identical(this, other) ||
      other is BackupScheduleWeekly && other.day == day && other.at == at;

  @override
  int get hashCode => Object.hash(BackupScheduleWeekly, day, at);

  @override
  String toString() => 'BackupScheduleWeekly(${day.name}, ${at.format()})';
}

/// The UTC offset in force at an instant, in the zone schedules run in (D2).
/// Wall time becomes an instant only through this.
typedef UtcOffsetAt = Duration Function(DateTime);

/// This computer's zone. Tests override it with a zone built from explicit
/// offset transitions.
final utcOffsetAtProvider = Provider<UtcOffsetAt>(
  (ref) =>
      (t) => t.toLocal().timeZoneOffset,
);

/// What a destination's schedule says at `now` (R29-R33; D2, D24, D30).
class ScheduleEvaluation {
  const ScheduleEvaluation({
    required this.due,
    required this.failurePending,
    this.nextRunAt,
    this.retryAt,
  });

  /// A run should start now.
  final bool due;

  /// The last attempt failed and was not the last success's own attempt
  /// (D30: it counts even when made before that success, after the clock
  /// went back).
  final bool failurePending;

  /// The schedule's next run (UTC), or null for `off` or when it falls
  /// outside the DateTime range.
  final DateTime? nextRunAt;

  /// When a pending failure is tried again (UTC), or null.
  final DateTime? retryAt;

  @override
  bool operator ==(Object other) =>
      identical(this, other) ||
      other is ScheduleEvaluation &&
          other.due == due &&
          other.failurePending == failurePending &&
          other.nextRunAt == nextRunAt &&
          other.retryAt == retryAt;

  @override
  int get hashCode => Object.hash(due, failurePending, nextRunAt, retryAt);

  @override
  String toString() =>
      'ScheduleEvaluation(due: $due, failurePending: $failurePending, '
      'nextRunAt: ${nextRunAt?.toIso8601String()}, '
      'retryAt: ${retryAt?.toIso8601String()})';
}

/// Evaluates [schedule] for a destination with history [status] at [now];
/// wall times become instants only through [offsetAt]. The shared table
/// `test/fixtures/backup/schedule_cases.json` pins the rule.
ScheduleEvaluation evaluateSchedule(
  BackupSchedule schedule,
  BackupStatus? status,
  DateTime now,
  UtcOffsetAt offsetAt,
) {
  final nowMs = now.millisecondsSinceEpoch;
  final failurePending = status != null && _failurePending(status);
  final lastSuccess = status?.lastSuccessAt?.millisecondsSinceEpoch;

  final int? nextRunAt;
  switch (schedule) {
    case BackupScheduleOff():
      return ScheduleEvaluation(due: false, failurePending: failurePending);
    case BackupScheduleEveryHours(:final hours):
      nextRunAt = lastSuccess != null && lastSuccess <= nowMs
          ? lastSuccess + hours * _hourMs
          : nowMs;
    case BackupScheduleDaily() || BackupScheduleWeekly():
      // Null only when the slot falls outside the DateTime range (a corrupt
      // persisted timestamp).
      final slot = _lastSlotAtOrBefore(schedule, nowMs, offsetAt);
      nextRunAt = slot != null && (lastSuccess == null || lastSuccess < slot)
          ? slot
          : _firstSlotAfter(
              schedule,
              max(nowMs, lastSuccess ?? nowMs),
              offsetAt,
            );
  }

  final attempt = status?.lastAttemptAt?.millisecondsSinceEpoch;
  final retryAt = failurePending && attempt != null
      ? _retryAt(schedule, attempt, nowMs, offsetAt)
      : null;
  final due = retryAt != null
      ? nowMs >= retryAt
      : nextRunAt != null && nextRunAt <= nowMs;
  return ScheduleEvaluation(
    due: due,
    failurePending: failurePending,
    nextRunAt: _instant(nextRunAt),
    retryAt: _instant(retryAt),
  );
}

/// The greatest `daily` / `weekly` slot at or before [at] (UTC); null for
/// `off` and `every_hours`.
DateTime? lastSlotAtOrBefore(
  BackupSchedule schedule,
  DateTime at,
  UtcOffsetAt offsetAt,
) => _instant(
  _lastSlotAtOrBefore(schedule, at.millisecondsSinceEpoch, offsetAt),
);

/// The least `daily` / `weekly` slot strictly after [at] (UTC); null for
/// `off` and `every_hours`.
DateTime? firstSlotAfter(
  BackupSchedule schedule,
  DateTime at,
  UtcOffsetAt offsetAt,
) => _instant(_firstSlotAfter(schedule, at.millisecondsSinceEpoch, offsetAt));

/// How long a failed attempt waits before it is tried again (R31).
const int _retryAfterMs = 3600000;

const int _minuteMs = 60000;
const int _hourMs = 3600000;
const int _dayMs = 86400000;

/// The largest unix ms magnitude a [DateTime] can hold.
const int _maxInstantMs = 8640000000000000;

/// Whether unix ms [t] fits in a [DateTime]. Every probe instant is checked
/// first, so a timestamp near either end of the range gives null, never a
/// throw.
bool _inRange(int t) => t.abs() <= _maxInstantMs;

/// Local dates checked for a slot: the instant's own date plus 7, since a
/// weekly slot can be a week away.
const int _slotScanDays = 8;

/// How many wall minutes past a skipped (DST gap) wall time are searched.
const int _gapScanMinutes = 24 * 60;

/// The results that count as a success (D2); any other is a failure.
const Set<String> _successResults = {'created', 'unchanged'};

/// D30: the last attempt ended in an error code and was not the last
/// success's own attempt. A failed attempt before a later-dated success (the
/// clock went back) is still pending. A null [BackupStatus.lastResult] (never
/// ran) is not a failure.
bool _failurePending(BackupStatus status) {
  final result = status.lastResult;
  if (result == null || _successResults.contains(result)) return false;
  final success = status.lastSuccessAt;
  return success == null || status.lastAttemptAt != success;
}

/// When a failed attempt at [attempt] is tried again (R31, D24): at once when
/// the attempt is after [now] (the clock went back), else an hour later, or
/// at the first slot after it when that is sooner. `off` never calls this.
int _retryAt(
  BackupSchedule schedule,
  int attempt,
  int now,
  UtcOffsetAt offsetAt,
) {
  if (attempt > now) return now;
  final afterAnHour = attempt + _retryAfterMs;
  final slot = _firstSlotAfter(schedule, attempt, offsetAt);
  return slot == null ? afterAnHour : min(slot, afterAnHour);
}

int? _lastSlotAtOrBefore(
  BackupSchedule schedule,
  int at,
  UtcOffsetAt offsetAt,
) {
  final today = _localDate(at, offsetAt);
  if (today == null) return null;
  for (var back = 0; back < _slotScanDays; back++) {
    final slot = _slotOn(schedule, today, -back, offsetAt);
    if (slot != null && slot <= at) return slot;
  }
  return null;
}

int? _firstSlotAfter(BackupSchedule schedule, int at, UtcOffsetAt offsetAt) {
  final today = _localDate(at, offsetAt);
  if (today == null) return null;
  for (var ahead = 0; ahead < _slotScanDays; ahead++) {
    final slot = _slotOn(schedule, today, ahead, offsetAt);
    if (slot != null && slot > at) return slot;
  }
  return null;
}

/// The slot [schedule] has on the local date [days] days from [date] (a UTC
/// midnight standing for a local date), or null when it has none that day.
int? _slotOn(
  BackupSchedule schedule,
  DateTime date,
  int days,
  UtcOffsetAt offsetAt,
) {
  final dayMs = date.millisecondsSinceEpoch + days * _dayMs;
  if (!_inRange(dayMs)) return null;
  final day = DateTime.fromMillisecondsSinceEpoch(dayMs, isUtc: true);
  final BackupWallTime at;
  switch (schedule) {
    case BackupScheduleDaily(at: final a):
      at = a;
    case BackupScheduleWeekly(day: final d, at: final a)
        when day.weekday == DateTime.monday + d.index:
      at = a;
    default:
      return null;
  }
  return _wallToInstant(
    dayMs + at.hour * _hourMs + at.minute * _minuteMs,
    offsetAt,
  );
}

/// The instant of wall time [n] (a local date and time read as if it were
/// UTC), per the table's `wall_time_to_instant` steps: the earliest instant
/// that shows it (DST overlap), or for a skipped wall time (DST gap) the
/// first valid minute after it. A probe outside the DateTime range is no
/// candidate.
int? _wallToInstant(int n, UtcOffsetAt offsetAt) {
  for (var step = 0; step <= _gapScanMinutes; step++) {
    final wall = n + step * _minuteMs;
    int? earliest;
    for (final o in [
      _offsetMs(wall - _dayMs, offsetAt),
      _offsetMs(wall + _dayMs, offsetAt),
    ]) {
      if (o == null) continue;
      final t = wall - o;
      if (_offsetMs(t, offsetAt) == o) {
        earliest = earliest == null ? t : min(earliest, t);
      }
    }
    if (earliest != null) return earliest;
  }
  return null;
}

/// The local calendar date of instant [t] as a UTC midnight, or null when
/// [t] (a persisted timestamp) is out of range.
DateTime? _localDate(int t, UtcOffsetAt offsetAt) {
  final offset = _offsetMs(t, offsetAt);
  if (offset == null) return null;
  final local = t + offset;
  if (!_inRange(local)) return null;
  final d = DateTime.fromMillisecondsSinceEpoch(local, isUtc: true);
  return DateTime.utc(d.year, d.month, d.day);
}

/// The zone's UTC offset at instant [t], in milliseconds, or null when [t]
/// is outside the DateTime range.
int? _offsetMs(int t, UtcOffsetAt offsetAt) => _inRange(t)
    ? offsetAt(DateTime.fromMillisecondsSinceEpoch(t, isUtc: true))
          .inMilliseconds
    : null;

/// [ms] as a UTC [DateTime], or null when it is null or outside the
/// DateTime range (an every_hours run or retry an hour past a timestamp at
/// the range's end).
DateTime? _instant(int? ms) => ms == null || !_inRange(ms)
    ? null
    : DateTime.fromMillisecondsSinceEpoch(ms, isUtc: true);
