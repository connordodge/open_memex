import 'package:flutter_riverpod/flutter_riverpod.dart';

// Backup schedules (Spec #197 R28-R34, R52; architecture D1, D2): the
// schedule types and their JSON shape, shared with the vault server. The due
// rule is pinned by `test/fixtures/backup/schedule_cases.json`.

/// The hour counts an every-N-hours schedule may use (R28).
const List<int> backupScheduleEveryHours = <int>[];

/// A day of the week, `mon`..`sun` on the wire.
enum BackupWeekday { mon, tue, wed, thu, fri, sat, sun }

/// A wall-clock time of day, `HH:MM` on the wire (00:00 to 23:59).
class BackupWallTime {
  const BackupWallTime(this.hour, this.minute);

  /// Reads `HH:MM`; throws [FormatException] for anything else.
  factory BackupWallTime.parse(String text) => const BackupWallTime(0, 0);

  final int hour;
  final int minute;

  /// `HH:MM`.
  String format() => '';
}

/// When a destination backs up automatically (R28, R52).
sealed class BackupSchedule {
  const BackupSchedule();

  /// Reads one of R52's four shapes; throws [FormatException] for an unknown
  /// kind or day, an hour count outside [backupScheduleEveryHours], or an
  /// `at` that is not `HH:MM`.
  factory BackupSchedule.fromJson(Map<String, Object?> json) =>
      const BackupScheduleOff();

  Map<String, Object?> toJson();
}

/// `{"kind":"off"}`: only "back up now".
final class BackupScheduleOff extends BackupSchedule {
  const BackupScheduleOff();

  @override
  Map<String, Object?> toJson() => const {};
}

/// `{"kind":"every_hours","hours":N}`: every [hours] hours after the last
/// success.
final class BackupScheduleEveryHours extends BackupSchedule {
  const BackupScheduleEveryHours(this.hours);

  final int hours;

  @override
  Map<String, Object?> toJson() => const {};
}

/// `{"kind":"daily","at":"HH:MM"}`: every day at [at].
final class BackupScheduleDaily extends BackupSchedule {
  const BackupScheduleDaily(this.at);

  final BackupWallTime at;

  @override
  Map<String, Object?> toJson() => const {};
}

/// `{"kind":"weekly","day":"mon".."sun","at":"HH:MM"}`: every [day] at [at].
final class BackupScheduleWeekly extends BackupSchedule {
  const BackupScheduleWeekly(this.day, this.at);

  final BackupWeekday day;
  final BackupWallTime at;

  @override
  Map<String, Object?> toJson() => const {};
}

/// The UTC offset in force at an instant, in the zone schedules run in (D2).
/// Wall time becomes an instant only through this.
typedef UtcOffsetAt = Duration Function(DateTime);

/// This computer's zone. Tests override it with a zone built from explicit
/// offset transitions.
final utcOffsetAtProvider = Provider<UtcOffsetAt>(
  (ref) =>
      (t) => Duration.zero,
);
