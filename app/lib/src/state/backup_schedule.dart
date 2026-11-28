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

  /// The last attempt failed and was not the last success's own attempt.
  final bool failurePending;

  /// The schedule's next run (UTC), or null for `off`.
  final DateTime? nextRunAt;

  /// When a pending failure is tried again (UTC), or null.
  final DateTime? retryAt;
}

/// Evaluates [schedule] for a destination with history [status] at [now];
/// wall times become instants only through [offsetAt]. The shared table
/// `test/fixtures/backup/schedule_cases.json` pins the rule.
ScheduleEvaluation evaluateSchedule(
  BackupSchedule schedule,
  BackupStatus? status,
  DateTime now,
  UtcOffsetAt offsetAt,
) => const ScheduleEvaluation(due: false, failurePending: false);

/// The greatest `daily` / `weekly` slot at or before [at] (UTC); null for
/// `off` and `every_hours`.
DateTime? lastSlotAtOrBefore(
  BackupSchedule schedule,
  DateTime at,
  UtcOffsetAt offsetAt,
) => null;

/// The least `daily` / `weekly` slot strictly after [at] (UTC); null for
/// `off` and `every_hours`.
DateTime? firstSlotAfter(
  BackupSchedule schedule,
  DateTime at,
  UtcOffsetAt offsetAt,
) => null;
