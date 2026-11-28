// WI #215 (U2, Spec #197 R28, R34, R52; ruling D18): the schedule editor of
// the add and edit pages. Skeleton: the implementer fills it.
import 'package:material_ui/material_ui.dart';

import '../../state/backup_schedule.dart';

/// The "back up" field of the add and edit pages (board A4 · 2): a segmented
/// control (off, every…, daily, weekly) and its second line (the hours
/// select, the day select, the HH:MM field). It shows [schedule] and reports
/// each new R52 shape the person makes through [onChanged]; it never reports
/// a shape R52 does not allow.
class ScheduleEditor extends StatelessWidget {
  const ScheduleEditor({
    super.key,
    required this.schedule,
    required this.onChanged,
  });

  /// The schedule shown.
  final BackupSchedule schedule;

  /// Called with each new schedule the person makes.
  final ValueChanged<BackupSchedule> onChanged;

  @override
  Widget build(BuildContext context) => const SizedBox.shrink();
}
