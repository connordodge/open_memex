// WI #215 (U2, Spec #197 R28, R52; board A4 · 2): the schedule editor makes
// only R52's shapes: off; every N hours for N in 1, 2, 3, 4, 6, 8, 12, 24;
// daily at a valid HH:MM; weekly on a day at a valid HH:MM. It shows the
// schedule it is given on its first frame and reports nothing until the
// person changes it.
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:open_memex_app/src/state/backup_schedule.dart';
import 'package:open_memex_app/src/widgets/backups/backup_keys.dart';
import 'package:open_memex_app/src/widgets/backups/schedule_editor.dart';

import '../../support/backup_harness.dart';
import '../../support/font_fetch_hold.dart';

/// Every schedule the editor reported, in order.
class _U2Emitted {
  final List<BackupSchedule> all = [];

  BackupSchedule? get last => all.isEmpty ? null : all.last;
}

/// Pumps the editor showing [initial]. Each reported schedule is recorded
/// and shown back, as a page holding the schedule does.
Future<_U2Emitted> _pumpEditor(
  WidgetTester tester,
  BackupSchedule initial, {
  String? everyNote,
  String? zoneNote,
  ValueNotifier<BackupSchedule>? parent,
}) async {
  final emitted = _U2Emitted();
  var current = initial;
  await pumpBackupWidget(
    tester,
    Center(
      child: SizedBox(
        width: 540,
        child: StatefulBuilder(
          builder: (context, setState) {
            parent?.addListener(() => setState(() => current = parent.value));
            return ScheduleEditor(
              schedule: current,
              everyNote: everyNote,
              zoneNote: zoneNote,
              onChanged: (next) {
                emitted.all.add(next);
                setState(() => current = next);
              },
            );
          },
        ),
      ),
    ),
  );
  await tester.pump();
  return emitted;
}

/// The hour counts listed under the open "every" select, read from texts
/// like "4 hours" (and "1 hour").
final _hoursLabel = RegExp(r'^(\d+) hours?$');

Finder _hoursOption(int hours) => find.byWidgetPredicate((w) {
  final text = w is Text ? w.data : null;
  final m = text == null ? null : _hoursLabel.firstMatch(text);
  return m != null && int.parse(m[1]!) == hours;
});

Set<int> _listedHours(WidgetTester tester) => {
  for (final w in tester.widgetList<Text>(find.byType(Text)))
    if (w.data != null && _hoursLabel.hasMatch(w.data!))
      int.parse(_hoursLabel.firstMatch(w.data!)![1]!),
};

Future<void> _tapOn(WidgetTester tester, Finder target) async {
  expect(target, findsWidgets, reason: 'nothing to tap: $target');
  await tester.tap(target);
}

Future<void> _typeTime(WidgetTester tester, String text) async {
  expect(find.byKey(backupsScheduleTimeKey), findsOneWidget);
  await tester.enterText(find.byKey(backupsScheduleTimeKey), text);
  await tester.testTextInput.receiveAction(TextInputAction.done);
  await tester.pump();
}

const _dayNames = {
  BackupWeekday.mon: 'monday',
  BackupWeekday.tue: 'tuesday',
  BackupWeekday.wed: 'wednesday',
  BackupWeekday.thu: 'thursday',
  BackupWeekday.fri: 'friday',
  BackupWeekday.sat: 'saturday',
  BackupWeekday.sun: 'sunday',
};

void main() {
  holdFontFetches();

  group('AC4 the schedule editor makes each R52 shape', () {
    testWidgets('the four kind segments read off every daily weekly', (
      tester,
    ) async {
      await _pumpEditor(
        tester,
        BackupScheduleDaily(BackupWallTime(int.parse('3'), 0)),
      );

      for (final (kind, label) in const [
        ('off', 'off'),
        ('every_hours', 'every…'),
        ('daily', 'daily'),
        ('weekly', 'weekly'),
      ]) {
        expect(
          find.descendant(
            of: find.byKey(backupScheduleKindKey(kind)),
            matching: find.text(label),
          ),
          findsOneWidget,
          reason: '$kind segment',
        );
      }
    });

    testWidgets('the off segment makes the off schedule', (tester) async {
      final emitted = await _pumpEditor(
        tester,
        const BackupScheduleDaily(BackupWallTime(3, 0)),
      );

      await _tapOn(tester, find.byKey(backupScheduleKindKey('off')));
      await tester.pumpAndSettle();

      expect(emitted.last, const BackupScheduleOff());
      expect(find.text('only when I press back up now'), findsOneWidget);
    });

    testWidgets('every lists exactly the allowed hour counts and makes each', (
      tester,
    ) async {
      final emitted = await _pumpEditor(tester, const BackupScheduleOff());

      await _tapOn(tester, find.byKey(backupScheduleKindKey('every_hours')));
      await tester.pumpAndSettle();
      final first = emitted.last;
      expect(first, isA<BackupScheduleEveryHours>());
      expect(
        backupScheduleEveryHours,
        contains((first! as BackupScheduleEveryHours).hours),
      );

      await _tapOn(tester, find.byKey(backupsScheduleHoursKey));
      await tester.pumpAndSettle();
      expect(
        _listedHours(tester),
        backupScheduleEveryHours.toSet(),
        reason: 'the select lists 1, 2, 3, 4, 6, 8, 12 and 24 hours only',
      );
      // The select is open: pick each count in turn, reopening it after
      // the first.
      var open = true;
      for (final hours in backupScheduleEveryHours) {
        if (!open) {
          await _tapOn(tester, find.byKey(backupsScheduleHoursKey));
          await tester.pumpAndSettle();
        }
        open = false;
        await _tapOn(tester, _hoursOption(hours).last);
        await tester.pumpAndSettle();
        expect(emitted.last, BackupScheduleEveryHours(hours), reason: '$hours');
      }
      expect(
        emitted.all.whereType<BackupScheduleEveryHours>().every(
          (s) => backupScheduleEveryHours.contains(s.hours),
        ),
        isTrue,
      );
    });

    testWidgets('daily makes a typed HH:MM including 00:00 and 23:59', (
      tester,
    ) async {
      final emitted = await _pumpEditor(tester, const BackupScheduleOff());

      await _tapOn(tester, find.byKey(backupScheduleKindKey('daily')));
      await tester.pumpAndSettle();
      expect(emitted.last, isA<BackupScheduleDaily>());
      expect(find.text('at'), findsOneWidget);

      await _typeTime(tester, '21:30');
      expect(emitted.last, const BackupScheduleDaily(BackupWallTime(21, 30)));

      await _typeTime(tester, '00:00');
      expect(emitted.last, const BackupScheduleDaily(BackupWallTime(0, 0)));

      await _typeTime(tester, '23:59');
      expect(emitted.last, const BackupScheduleDaily(BackupWallTime(23, 59)));
    });

    testWidgets('a time that is not a valid HH:MM is never made', (
      tester,
    ) async {
      final emitted = await _pumpEditor(
        tester,
        const BackupScheduleDaily(BackupWallTime(3, 0)),
      );

      await _typeTime(tester, '05:15');
      expect(emitted.last, const BackupScheduleDaily(BackupWallTime(5, 15)));

      for (final bad in ['24:00', '12:60', '7:05', 'ab:cd', '', '99:99']) {
        await _typeTime(tester, bad);
        expect(
          emitted.last,
          const BackupScheduleDaily(BackupWallTime(5, 15)),
          reason: '"$bad" makes no schedule',
        );
      }
    });

    testWidgets('weekly makes each day mon to sun keeping its time', (
      tester,
    ) async {
      final emitted = await _pumpEditor(tester, const BackupScheduleOff());

      await _tapOn(tester, find.byKey(backupScheduleKindKey('weekly')));
      await tester.pumpAndSettle();
      expect(emitted.last, isA<BackupScheduleWeekly>());
      expect(find.text('on'), findsOneWidget);

      await _typeTime(tester, '21:00');
      final at = (emitted.last! as BackupScheduleWeekly).at;
      expect(at, const BackupWallTime(21, 0));

      for (final day in BackupWeekday.values) {
        await _tapOn(tester, find.byKey(backupsScheduleDayKey));
        await tester.pumpAndSettle();
        await _tapOn(tester, find.text(_dayNames[day]!).last);
        await tester.pumpAndSettle();
        expect(emitted.last, BackupScheduleWeekly(day, at), reason: day.name);
      }
    });

    testWidgets('weekly lists the seven days by their lower-case names', (
      tester,
    ) async {
      await _pumpEditor(
        tester,
        const BackupScheduleWeekly(BackupWeekday.wed, BackupWallTime(9, 0)),
      );

      await _tapOn(tester, find.byKey(backupsScheduleDayKey));
      await tester.pumpAndSettle();
      for (final name in _dayNames.values) {
        expect(find.text(name), findsWidgets, reason: name);
      }
      for (final name in ['Monday', 'Sunday', 'mon', 'sun']) {
        expect(find.text(name), findsNothing, reason: name);
      }
    });
  });

  group('AC4 the first frame shows the given schedule', () {
    testWidgets('weekly shows its day and time and reports nothing', (
      tester,
    ) async {
      final emitted = await _pumpEditor(
        tester,
        BackupScheduleWeekly(
          BackupWeekday.values[int.parse('6')],
          BackupWallTime(int.parse('21'), 0),
        ),
      );

      expect(
        find.descendant(
          of: find.byKey(backupsScheduleDayKey),
          matching: find.text('sunday'),
        ),
        findsOneWidget,
      );
      expect(
        find.descendant(
          of: find.byKey(backupsScheduleTimeKey),
          matching: find.text('21:00'),
        ),
        findsOneWidget,
      );
      expect(find.byKey(backupsScheduleHoursKey), findsNothing);
      expect(emitted.all, isEmpty);
    });

    testWidgets('every shows its hour count and no time field', (tester) async {
      final emitted = await _pumpEditor(
        tester,
        BackupScheduleEveryHours(int.parse('4')),
      );

      expect(
        find.descendant(
          of: find.byKey(backupsScheduleHoursKey),
          matching: find.text('4 hours'),
        ),
        findsOneWidget,
      );
      expect(find.byKey(backupsScheduleTimeKey), findsNothing);
      expect(find.byKey(backupsScheduleDayKey), findsNothing);
      expect(emitted.all, isEmpty);
    });

    testWidgets('daily shows its time and no day select', (tester) async {
      final emitted = await _pumpEditor(
        tester,
        const BackupScheduleDaily(BackupWallTime(3, 0)),
      );

      expect(
        find.descendant(
          of: find.byKey(backupsScheduleTimeKey),
          matching: find.text('03:00'),
        ),
        findsOneWidget,
      );
      expect(find.byKey(backupsScheduleDayKey), findsNothing);
      expect(find.text('only when I press back up now'), findsNothing);
      expect(emitted.all, isEmpty);
    });

    testWidgets('off shows its hint and no time field', (tester) async {
      final emitted = await _pumpEditor(tester, const BackupScheduleOff());

      expect(find.text('only when I press back up now'), findsOneWidget);
      expect(find.byKey(backupsScheduleTimeKey), findsNothing);
      expect(find.byKey(backupsScheduleHoursKey), findsNothing);
      expect(emitted.all, isEmpty);
    });
  });

  group('AC4 the editor keeps its parts and ignores no-ops', () {
    testWidgets('off makes every at 4 hours daily at 03:00 weekly on sunday', (
      tester,
    ) async {
      final emitted = await _pumpEditor(tester, const BackupScheduleOff());

      await _tapOn(tester, find.byKey(backupScheduleKindKey('every_hours')));
      await tester.pumpAndSettle();
      expect(emitted.last, const BackupScheduleEveryHours(4));

      await _tapOn(tester, find.byKey(backupScheduleKindKey('off')));
      await tester.pumpAndSettle();
      await _tapOn(tester, find.byKey(backupScheduleKindKey('daily')));
      await tester.pumpAndSettle();
      expect(emitted.last, const BackupScheduleDaily(BackupWallTime(3, 0)));

      await _tapOn(tester, find.byKey(backupScheduleKindKey('off')));
      await tester.pumpAndSettle();
      await _tapOn(tester, find.byKey(backupScheduleKindKey('weekly')));
      await tester.pumpAndSettle();
      expect(
        emitted.last,
        const BackupScheduleWeekly(BackupWeekday.sun, BackupWallTime(3, 0)),
      );
    });

    testWidgets('switching kinds keeps the last hours day and time', (
      tester,
    ) async {
      final emitted = await _pumpEditor(
        tester,
        const BackupScheduleWeekly(BackupWeekday.wed, BackupWallTime(21, 30)),
      );

      await _tapOn(tester, find.byKey(backupScheduleKindKey('every_hours')));
      await tester.pumpAndSettle();
      expect(emitted.last, const BackupScheduleEveryHours(4));
      await _tapOn(tester, find.byKey(backupsScheduleHoursKey));
      await tester.pumpAndSettle();
      await _tapOn(tester, _hoursOption(12).last);
      await tester.pumpAndSettle();
      expect(emitted.last, const BackupScheduleEveryHours(12));

      await _tapOn(tester, find.byKey(backupScheduleKindKey('daily')));
      await tester.pumpAndSettle();
      expect(emitted.last, const BackupScheduleDaily(BackupWallTime(21, 30)));

      await _tapOn(tester, find.byKey(backupScheduleKindKey('off')));
      await tester.pumpAndSettle();
      await _tapOn(tester, find.byKey(backupScheduleKindKey('every_hours')));
      await tester.pumpAndSettle();
      expect(emitted.last, const BackupScheduleEveryHours(12));

      await _tapOn(tester, find.byKey(backupScheduleKindKey('weekly')));
      await tester.pumpAndSettle();
      expect(
        emitted.last,
        const BackupScheduleWeekly(BackupWeekday.wed, BackupWallTime(21, 30)),
      );
    });

    testWidgets('a typed time is kept when switching from daily to weekly', (
      tester,
    ) async {
      final emitted = await _pumpEditor(
        tester,
        const BackupScheduleDaily(BackupWallTime(3, 0)),
      );

      await _typeTime(tester, '18:45');
      await _tapOn(tester, find.byKey(backupScheduleKindKey('weekly')));
      await tester.pumpAndSettle();

      expect(
        emitted.last,
        const BackupScheduleWeekly(BackupWeekday.sun, BackupWallTime(18, 45)),
      );
      expect(
        find.descendant(
          of: find.byKey(backupsScheduleTimeKey),
          matching: find.text('18:45'),
        ),
        findsOneWidget,
      );
    });

    testWidgets('pressing the shown kind again reports nothing', (
      tester,
    ) async {
      final emitted = await _pumpEditor(
        tester,
        const BackupScheduleDaily(BackupWallTime(3, 0)),
      );

      await _tapOn(tester, find.byKey(backupScheduleKindKey('daily')));
      await tester.pumpAndSettle();
      expect(emitted.all, isEmpty);

      await _tapOn(tester, find.byKey(backupScheduleKindKey('off')));
      await tester.pumpAndSettle();
      await _tapOn(tester, find.byKey(backupScheduleKindKey('off')));
      await tester.pumpAndSettle();
      expect(emitted.all, hasLength(1));
    });

    testWidgets('the time already shown is not reported again', (tester) async {
      final emitted = await _pumpEditor(
        tester,
        const BackupScheduleDaily(BackupWallTime(3, 0)),
      );

      await _typeTime(tester, '03:00');

      expect(emitted.all, isEmpty);
    });

    testWidgets('a hand edited weekly time keeps its day', (tester) async {
      final emitted = await _pumpEditor(
        tester,
        const BackupScheduleWeekly(BackupWeekday.fri, BackupWallTime(8, 0)),
      );

      await _typeTime(tester, '08:00');
      expect(emitted.all, isEmpty);
      await _typeTime(tester, '09:15');

      expect(
        emitted.last,
        const BackupScheduleWeekly(BackupWeekday.fri, BackupWallTime(9, 15)),
      );
    });

    testWidgets('a time typed and left by moving focus is made', (
      tester,
    ) async {
      final emitted = await _pumpEditor(
        tester,
        const BackupScheduleDaily(BackupWallTime(3, 0)),
      );

      await tester.enterText(find.byKey(backupsScheduleTimeKey), '07:45');
      await tester.pump();
      expect(emitted.all, isEmpty);
      FocusManager.instance.primaryFocus?.unfocus();
      await tester.pump();

      expect(emitted.last, const BackupScheduleDaily(BackupWallTime(7, 45)));
    });

    testWidgets('a bad time left by moving focus shows the shown time again', (
      tester,
    ) async {
      final emitted = await _pumpEditor(
        tester,
        const BackupScheduleDaily(BackupWallTime(5, 15)),
      );

      await tester.enterText(find.byKey(backupsScheduleTimeKey), '99:99');
      await tester.pump();
      FocusManager.instance.primaryFocus?.unfocus();
      await tester.pump();

      expect(emitted.all, isEmpty);
      expect(
        find.descendant(
          of: find.byKey(backupsScheduleTimeKey),
          matching: find.text('05:15'),
        ),
        findsOneWidget,
      );
    });

    testWidgets('a bad time typed and submitted shows the shown time again', (
      tester,
    ) async {
      await _pumpEditor(
        tester,
        const BackupScheduleDaily(BackupWallTime(5, 15)),
      );

      await _typeTime(tester, '25:00');

      expect(
        find.descendant(
          of: find.byKey(backupsScheduleTimeKey),
          matching: find.text('05:15'),
        ),
        findsOneWidget,
      );
    });

    testWidgets('a time field takes at most five characters', (tester) async {
      final emitted = await _pumpEditor(
        tester,
        const BackupScheduleDaily(BackupWallTime(3, 0)),
      );

      // An insert past five characters is cut from an empty field (a full
      // field refuses the insert).
      await tester.enterText(find.byKey(backupsScheduleTimeKey), '');
      await _typeTime(tester, '21:30999');

      expect(emitted.last, const BackupScheduleDaily(BackupWallTime(21, 30)));
    });

    testWidgets('a schedule the parent changes shows its time in the field', (
      tester,
    ) async {
      final parent = ValueNotifier<BackupSchedule>(
        const BackupScheduleDaily(BackupWallTime(3, 0)),
      );
      addTearDown(parent.dispose);
      final emitted = await _pumpEditor(tester, parent.value, parent: parent);

      parent.value = const BackupScheduleWeekly(
        BackupWeekday.mon,
        BackupWallTime(6, 0),
      );
      await tester.pumpAndSettle();

      expect(
        find.descendant(
          of: find.byKey(backupsScheduleTimeKey),
          matching: find.text('06:00'),
        ),
        findsOneWidget,
      );
      expect(
        find.descendant(
          of: find.byKey(backupsScheduleDayKey),
          matching: find.text('monday'),
        ),
        findsOneWidget,
      );
      expect(emitted.all, isEmpty);

      parent.value = const BackupScheduleEveryHours(8);
      await tester.pumpAndSettle();
      await _tapOn(tester, find.byKey(backupScheduleKindKey('daily')));
      await tester.pumpAndSettle();
      expect(emitted.last, const BackupScheduleDaily(BackupWallTime(6, 0)));
    });
  });

  group('AC3 the editor notes', () {
    const zone = 'nas time (UTC)';
    const every = 'counted from the last backup there';

    testWidgets('the zone note follows the time of daily and weekly', (
      tester,
    ) async {
      await _pumpEditor(
        tester,
        const BackupScheduleDaily(BackupWallTime(3, 0)),
        zoneNote: zone,
        everyNote: every,
      );
      expect(find.text(zone), findsOneWidget);
      expect(find.text(every), findsNothing);

      await _tapOn(tester, find.byKey(backupScheduleKindKey('weekly')));
      await tester.pumpAndSettle();
      expect(find.text(zone), findsOneWidget);
      expect(find.text(every), findsNothing);
    });

    testWidgets('the every note shows beside every and nowhere else', (
      tester,
    ) async {
      await _pumpEditor(
        tester,
        const BackupScheduleEveryHours(6),
        zoneNote: zone,
        everyNote: every,
      );
      expect(find.text(every), findsOneWidget);
      expect(find.text(zone), findsNothing);

      await _tapOn(tester, find.byKey(backupScheduleKindKey('off')));
      await tester.pumpAndSettle();
      expect(find.text(every), findsNothing);
      expect(find.text(zone), findsNothing);
    });

    testWidgets('no notes show when none are given', (tester) async {
      await _pumpEditor(tester, const BackupScheduleEveryHours(6));
      expect(find.textContaining('counted from'), findsNothing);
      await _tapOn(tester, find.byKey(backupScheduleKindKey('daily')));
      await tester.pumpAndSettle();
      expect(find.textContaining('nas time'), findsNothing);
    });
  });

  group('AC4 the editor fields are labelled', () {
    testWidgets('the time field and the selects carry their labels', (
      tester,
    ) async {
      final handle = tester.ensureSemantics();
      await _pumpEditor(
        tester,
        const BackupScheduleWeekly(BackupWeekday.mon, BackupWallTime(9, 0)),
      );
      expect(find.bySemanticsLabel(RegExp('time, HH:MM')), findsOneWidget);
      expect(find.bySemanticsLabel(RegExp('day of the week')), findsOneWidget);
      expect(find.bySemanticsLabel(RegExp('every how many hours')), findsNothing);

      await _tapOn(tester, find.byKey(backupScheduleKindKey('every_hours')));
      await tester.pumpAndSettle();
      expect(find.bySemanticsLabel(RegExp('every how many hours')), findsOneWidget);
      expect(find.bySemanticsLabel(RegExp('time, HH:MM')), findsNothing);
      handle.dispose();
    });
  });
}
