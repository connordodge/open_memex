// WI #259 (B2, Spec #248 Req 26, 54-56; boards A1.3, A7.1; pack 259
// "Days"; rulings Q6, Q7): the Days tab's list.
import 'dart:async';

import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:material_ui/material_ui.dart';

import '../../dates.dart';
import '../../db/daily_reads.dart';
import '../../state/daily_state.dart';
import '../../state/days_list.dart';
import '../../state/mobile/mobile_selection.dart';
import '../../theme/colors.dart';
import '../../theme/review_state_colors.dart';
import '../../theme/typography.dart';
import '../../widgets/atoms.dart' show OmDot;
import '../shell/mobile_chrome.dart';
import 'list_parts.dart';

const _weekdays = [
  'Monday',
  'Tuesday',
  'Wednesday',
  'Thursday',
  'Friday',
  'Saturday',
  'Sunday',
];

/// The weekday of the ISO [date], e.g. `Sunday`.
String _weekdayOf(String date) => _weekdays[parseIsoDate(date)!.weekday - 1];

/// The Days list (A1.3): the Today row first ("Today 2026-11-30" with
/// today's preview), then the daily notes newest first, grouped by month
/// under each `DaysMonthGroup.header` (pinned while its group scrolls).
/// Every row backed by a daily note shows its review dot in
/// `reviewStateColor`. Today goes to the Today tab; a dated row opens its
/// read view through `MobileSelection.openFromList`.
///
/// From text scale 1.75 (A7.1) a row shows only the weekday over the date:
/// no preview and no dot. With no daily notes "No daily notes yet" sits
/// under the Today row (Q7).
class MobileDaysList extends ConsumerWidget {
  const MobileDaysList({super.key});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final today = ref.watch(todayDateProvider);
    return MobileAsyncList<List<DailyNoteRow>>(
      value: ref.watch(dailyNotesAsyncProvider),
      onReload: () => ref.invalidate(dailyNotesAsyncProvider),
      builder: (context, rows) {
        final days = buildDaysList(rows, today: today);
        final selection = ref.read(mobileSelectionProvider.notifier);
        return CustomScrollView(
          slivers: [
            SliverToBoxAdapter(
              child: _DayRow(
                date: days.today.date,
                weekday: 'Today',
                note: days.today.note,
                onTap: () => unawaited(selection.selectTab(MobileTab.today)),
              ),
            ),
            if (days.groups.isEmpty)
              SliverToBoxAdapter(
                child: Padding(
                  padding: const EdgeInsets.fromLTRB(20, 32, 20, 16),
                  child: Text(
                    'No daily notes yet',
                    key: const Key('mobile-list-empty'),
                    textAlign: TextAlign.center,
                    style: mobileMessageStyle(),
                  ),
                ),
              ),
            for (final group in days.groups)
              SliverMainAxisGroup(
                slivers: [
                  PinnedHeaderSliver(child: _MonthHeader(group: group)),
                  SliverList.list(
                    children: [
                      for (final row in group.rows)
                        _DayRow(
                          date: row.date,
                          weekday: _weekdayOf(row.date),
                          note: row,
                          onTap: () =>
                              unawaited(selection.openFromList(row.noteId)),
                        ),
                    ],
                  ),
                ],
              ),
          ],
        );
      },
    );
  }
}

/// A month header (Q6, Key `mobile-days-month-<yyyy-mm>`): the iOS
/// grouped-list header, `surface1`, padded [10, 20, 6, 20], Inter Tight
/// 600 13/1.38 `fg2`, sentence case ("November 2026").
class _MonthHeader extends StatelessWidget {
  const _MonthHeader({required this.group});

  final DaysMonthGroup group;

  @override
  Widget build(BuildContext context) => Semantics(
    header: true,
    child: ColoredBox(
      key: Key('mobile-days-month-${group.month}'),
      color: OmColors.surface1,
      child: Padding(
        padding: const EdgeInsets.fromLTRB(20, 10, 20, 6),
        child: Text(
          group.header,
          style: OmType.sans(
            size: 13,
            height: 1.38,
            weight: FontWeight.w600,
            color: OmColors.fg2,
          ),
        ),
      ),
    ),
  );
}

/// One Days row (Key `mobile-days-row-<date>`): [weekday] (or "Today") and
/// the mono ISO [date], the preview under them, then the review dot (Key
/// `mobile-days-dot-<date>`, only with a [note]) and a chevron. VoiceOver
/// reads `Sunday, 2026-11-29, <preview>, <review state>`.
class _DayRow extends StatelessWidget {
  const _DayRow({
    required this.date,
    required this.weekday,
    required this.note,
    required this.onTap,
  });

  final String date;
  final String weekday;
  final DailyNoteRow? note;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final large = mobileLargeText(context);
    final note = this.note;
    final preview = note?.preview ?? '';
    final label = [
      weekday,
      date,
      if (!large && preview.isNotEmpty) preview,
      ?note?.reviewState.label,
    ].join(', ');
    final weekdayStyle = OmType.sans(
      size: 17,
      height: large ? 1.24 : 1.29,
      color: OmColors.fg0,
    );
    final dateStyle = OmType.mono(
      size: large ? 13 : 14,
      height: large ? 1.31 : 1.29,
      color: OmColors.fg2,
    );
    final Widget text;
    if (large) {
      text = Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Text(weekday, style: weekdayStyle),
          Text(date, style: dateStyle),
        ],
      );
    } else {
      text = Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Text.rich(
            TextSpan(
              children: [
                TextSpan(text: weekday, style: weekdayStyle),
                const TextSpan(text: ' '),
                TextSpan(text: date, style: dateStyle),
              ],
            ),
            maxLines: 1,
            overflow: TextOverflow.ellipsis,
            style: weekdayStyle,
          ),
          if (preview.isNotEmpty)
            Text(
              preview,
              maxLines: 1,
              overflow: TextOverflow.ellipsis,
              style: mobileRowSubtitleStyle(),
            ),
        ],
      );
    }
    return MobileListRow(
      key: Key('mobile-days-row-$date'),
      semanticsLabel: label,
      onTap: onTap,
      minHeight: large ? 101 : 58,
      padding: EdgeInsets.symmetric(horizontal: 20, vertical: large ? 12 : 7),
      child: Row(
        children: [
          Expanded(child: text),
          if (note != null && !large) ...[
            const SizedBox(width: 12),
            OmDot(
              key: Key('mobile-days-dot-$date'),
              color: reviewStateColor(note.reviewState),
              size: 7,
            ),
          ],
          const SizedBox(width: 12),
          MobileRowChevron(size: large ? 28 : 16),
        ],
      ),
    );
  }
}
