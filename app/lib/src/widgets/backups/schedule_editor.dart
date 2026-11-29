// WI #215 (U2, Spec #197 R28, R34, R52; ruling D18, D26): the schedule
// editor of the add and edit pages (board A4 · 2), and the "BACKUP SCHEDULE"
// group around it (board A3 · 2): back up, only when changed, keep.
import 'dart:math' as math;

import 'package:flutter/services.dart';
import 'package:lucide_icons_flutter/lucide_icons.dart';
import 'package:material_ui/material_ui.dart' hide Radio, Switch;

import '../../state/backup_models.dart';
import '../../state/backup_schedule.dart';
import '../../theme/colors.dart';
import '../../theme/typography.dart';
import 'backup_keys.dart';
import 'backup_sheet_primitives.dart';
import 'destination_pages_copy.dart';

typedef _C = DestinationPagesCopy;

/// The time a daily or weekly schedule starts at when none was set (R34).
const _defaultAt = BackupWallTime(3, 0);

/// The hour count "every…" starts at when none was set (board A4 · 2).
const _defaultHours = 4;

/// The day "weekly" starts on when none was set (board A4 · 2).
const _defaultDay = BackupWeekday.sun;

/// Lets a page take a time still being typed into a [ScheduleEditor]
/// before it saves: a press of "save" does not move focus out of the field.
class ScheduleEditorController {
  _ScheduleEditorState? _state;

  /// Reports a typed `HH:MM` that has not been submitted yet, as leaving
  /// the field does; a time that is not valid shows the last one again.
  void commit() => _state?._commitTime();
}

/// The "back up" field of the add and edit pages (board A4 · 2): a segmented
/// control (off, every…, daily, weekly) and its second line (the hours
/// select, the day select, the HH:MM field). It shows [schedule] and reports
/// each new R52 shape the person makes through [onChanged]; it never reports
/// a shape R52 does not allow.
class ScheduleEditor extends StatefulWidget {
  const ScheduleEditor({
    super.key,
    required this.schedule,
    required this.onChanged,
    this.controller,
    this.everyNote,
    this.zoneNote,
  });

  /// Commits a typed time on the page's demand (before a save).
  final ScheduleEditorController? controller;

  /// The schedule shown.
  final BackupSchedule schedule;

  /// Called with each new schedule the person makes.
  final ValueChanged<BackupSchedule> onChanged;

  /// Beside the hours select: "counted from the last backup here" (the edit
  /// page). Null shows nothing.
  final String? everyNote;

  /// After the time field: "nas time (UTC)" for a server whose zone differs
  /// from this computer's. Null shows nothing.
  final String? zoneNote;

  @override
  State<ScheduleEditor> createState() => _ScheduleEditorState();
}

class _ScheduleEditorState extends State<ScheduleEditor> {
  // The last value of each part, so switching kinds keeps them.
  int _hours = _defaultHours;
  BackupWeekday _day = _defaultDay;
  BackupWallTime _at = _defaultAt;

  /// The schedule shown: [ScheduleEditor.schedule], or the last one reported
  /// before the parent shows it back.
  late BackupSchedule _shown;

  late final TextEditingController _time;
  final _timeFocus = FocusNode(debugLabel: 'backups-schedule-time');

  @override
  void initState() {
    super.initState();
    _remember(widget.schedule);
    _time = TextEditingController(text: _at.format());
    _timeFocus.addListener(_onTimeFocus);
    widget.controller?._state = this;
  }

  @override
  void didUpdateWidget(ScheduleEditor oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (widget.controller != oldWidget.controller) {
      final old = oldWidget.controller;
      if (old?._state == this) old!._state = null;
      widget.controller?._state = this;
    }
    if (widget.schedule != oldWidget.schedule) {
      _remember(widget.schedule);
      final text = _at.format();
      if (_time.text != text) _time.text = text;
    }
  }

  @override
  void dispose() {
    if (widget.controller?._state == this) widget.controller!._state = null;
    _timeFocus.removeListener(_onTimeFocus);
    _timeFocus.dispose();
    _time.dispose();
    super.dispose();
  }

  void _remember(BackupSchedule schedule) {
    _shown = schedule;
    switch (schedule) {
      case BackupScheduleOff():
        break;
      case BackupScheduleEveryHours(:final hours):
        _hours = hours;
      case BackupScheduleDaily(:final at):
        _at = at;
      case BackupScheduleWeekly(:final day, :final at):
        _day = day;
        _at = at;
    }
  }

  void _report(BackupSchedule next) {
    _shown = next;
    widget.onChanged(next);
  }

  static String _kindOf(BackupSchedule schedule) => switch (schedule) {
    BackupScheduleOff() => 'off',
    BackupScheduleEveryHours() => 'every_hours',
    BackupScheduleDaily() => 'daily',
    BackupScheduleWeekly() => 'weekly',
  };

  void _selectKind(String kind) {
    if (_kindOf(_shown) == kind) return;
    _report(switch (kind) {
      'every_hours' => BackupScheduleEveryHours(_hours),
      'daily' => BackupScheduleDaily(_at),
      'weekly' => BackupScheduleWeekly(_day, _at),
      _ => const BackupScheduleOff(),
    });
  }

  void _selectHours(int hours) {
    // R52: only the allowed counts.
    if (!backupScheduleEveryHours.contains(hours)) return;
    _hours = hours;
    _report(BackupScheduleEveryHours(hours));
  }

  void _selectDay(BackupWeekday day) {
    _day = day;
    _report(BackupScheduleWeekly(day, _at));
  }

  void _onTimeFocus() {
    if (!_timeFocus.hasFocus) _commitTime();
  }

  /// Reports the typed time when it is a valid `HH:MM` that differs from
  /// the one shown; anything else shows the shown time again.
  void _commitTime() {
    final BackupWallTime typed;
    try {
      typed = BackupWallTime.parse(_time.text.trim());
    } on FormatException {
      _time.text = _at.format();
      return;
    }
    _time.text = typed.format();
    _at = typed;
    switch (_shown) {
      case BackupScheduleDaily(:final at) when at != typed:
        _report(BackupScheduleDaily(typed));
      case BackupScheduleWeekly(:final day, :final at) when at != typed:
        _report(BackupScheduleWeekly(day, typed));
      default:
        break;
    }
  }

  @override
  Widget build(BuildContext context) {
    final schedule = widget.schedule;
    final kind = _kindOf(schedule);
    final hint = OmType.sans(size: 12.5, color: OmColors.fg2);
    final line = <Widget>[
      ...switch (schedule) {
        BackupScheduleOff() => [Text(_C.offHint, style: hint)],
        BackupScheduleEveryHours(:final hours) => [
          _Select<int>(
            selectKey: backupsScheduleHoursKey,
            label: _C.hoursLabel,
            value: hours,
            options: [
              for (final h in backupScheduleEveryHours) (h, _C.hours(h)),
            ],
            onChanged: _selectHours,
          ),
          if (widget.everyNote != null) Text(widget.everyNote!, style: hint),
        ],
        BackupScheduleDaily() => [
          Text(_C.at, style: hint),
          _timeField(context),
          if (widget.zoneNote != null) Text(widget.zoneNote!, style: hint),
        ],
        BackupScheduleWeekly(:final day) => [
          Text(_C.on, style: hint),
          _Select<BackupWeekday>(
            selectKey: backupsScheduleDayKey,
            label: _C.dayLabel,
            value: day,
            options: [for (final d in BackupWeekday.values) (d, _C.days[d]!)],
            onChanged: _selectDay,
          ),
          Text(_C.at, style: hint),
          _timeField(context),
          if (widget.zoneNote != null) Text(widget.zoneNote!, style: hint),
        ],
      },
    ];
    return Column(
      mainAxisSize: MainAxisSize.min,
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        Row(
          children: [
            Expanded(child: Text(_C.backUp, style: _fieldLabel)),
            const SizedBox(width: 12),
            _segments(kind),
          ],
        ),
        const SizedBox(height: 8),
        Wrap(
          alignment: WrapAlignment.end,
          crossAxisAlignment: WrapCrossAlignment.center,
          spacing: 8,
          runSpacing: 6,
          children: line,
        ),
      ],
    );
  }

  Widget _segments(String current) {
    Widget segment(String kind, String label) {
      final on = kind == current;
      return Pressable(
        key: backupScheduleKindKey(kind),
        label: '${_C.backUp} $label',
        checked: on,
        onPressed: () => _selectKind(kind),
        radius: 4,
        child: Container(
          padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 5),
          decoration: BoxDecoration(
            color: on ? OmColors.surface5 : Colors.transparent,
            borderRadius: BorderRadius.circular(4),
          ),
          child: Text(
            label,
            style: OmType.sans(
              size: 12.5,
              height: 1.4,
              color: on ? OmColors.fg0 : OmColors.fg2,
            ),
          ),
        ),
      );
    }

    return DecoratedBox(
      decoration: BoxDecoration(
        color: OmColors.surface2,
        border: Border.all(color: OmColors.line3),
        borderRadius: BorderRadius.circular(6),
      ),
      child: Padding(
        padding: const EdgeInsets.all(2),
        child: Row(
          mainAxisSize: MainAxisSize.min,
          children: [
            segment('off', _C.off),
            const SizedBox(width: 2),
            segment('every_hours', _C.every),
            const SizedBox(width: 2),
            segment('daily', _C.daily),
            const SizedBox(width: 2),
            segment('weekly', _C.weekly),
          ],
        ),
      ),
    );
  }

  Widget _timeField(BuildContext context) {
    // 55.5 wide at 1x (board A4 · 2), growing with the text.
    final scale = MediaQuery.textScalerOf(context).scale(12.5) / 12.5;
    return Semantics(
      label: _C.timeLabel,
      child: Container(
        width: math.max(55.5, 55.5 * scale),
        padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 4),
        decoration: BoxDecoration(
          color: OmColors.surface2,
          border: Border.all(color: OmColors.line3),
          borderRadius: BorderRadius.circular(5),
        ),
        child: TextField(
          key: backupsScheduleTimeKey,
          controller: _time,
          focusNode: _timeFocus,
          textAlign: TextAlign.center,
          keyboardType: TextInputType.datetime,
          textInputAction: TextInputAction.done,
          inputFormatters: [LengthLimitingTextInputFormatter(5)],
          style: OmType.mono(size: 12.5, color: OmColors.fg0),
          cursorColor: OmColors.accent,
          decoration: const InputDecoration.collapsed(hintText: null),
          onSubmitted: (_) => _commitTime(),
        ),
      ),
    );
  }
}

/// A 27 px select (board A4 · 2): the value and a chevron; its options open
/// in a menu.
class _Select<T> extends StatelessWidget {
  const _Select({
    required this.selectKey,
    required this.label,
    required this.value,
    required this.options,
    required this.onChanged,
  });

  /// The frozen Key, on the select itself.
  final Key selectKey;
  final String label;
  final T value;
  final List<(T, String)> options;
  final ValueChanged<T> onChanged;

  @override
  Widget build(BuildContext context) {
    final style = OmType.sans(size: 13, height: 1.4, color: OmColors.fg0);
    return Semantics(
      label: label,
      child: DecoratedBox(
        decoration: BoxDecoration(
          color: OmColors.surface2,
          border: Border.all(color: OmColors.line3),
          borderRadius: BorderRadius.circular(5),
        ),
        child: Padding(
          padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 1),
          child: DropdownButtonHideUnderline(
            child: DropdownButton<T>(
              key: selectKey,
              value: value,
              isDense: true,
              style: style,
              dropdownColor: OmColors.surface3,
              focusColor: Colors.transparent,
              borderRadius: BorderRadius.circular(6),
              icon: const Padding(
                padding: EdgeInsets.only(left: 6),
                child: Icon(
                  LucideIcons.chevronDown,
                  size: 14,
                  color: OmColors.fg2,
                ),
              ),
              items: [
                for (final (v, text) in options)
                  DropdownMenuItem<T>(
                    value: v,
                    child: Text(text, style: style),
                  ),
              ],
              onChanged: (v) {
                if (v != null) onChanged(v);
              },
            ),
          ),
        ),
      ),
    );
  }
}

TextStyle get _fieldLabel => OmType.sans(size: 14, height: 1.4);

TextStyle get _fieldHint =>
    OmType.sans(size: 12.5, height: 1.45, color: OmColors.fg2);

/// The keep count being edited: the stepper's text and focus, and the
/// value. A typed count is read on submit, when the field loses focus and
/// before a save ([commit]), clamped to 1–365 as #315 does.
class KeepDraft {
  KeepDraft(int keep, {required this.onChanged})
    : value = _clamp(keep),
      controller = TextEditingController(text: '${_clamp(keep)}') {
    focusNode.addListener(_onFocus);
  }

  /// Called after [value] or the text changed.
  final VoidCallback onChanged;

  int value;
  final TextEditingController controller;
  final focusNode = FocusNode(debugLabel: 'backups-keep');

  static int _clamp(int keep) =>
      math.min(backupKeepMax, math.max(backupKeepMin, keep));

  /// Shows [keep], clamped to 1–365.
  void set(int keep) {
    value = _clamp(keep);
    final text = '$value';
    if (controller.text != text) controller.text = text;
  }

  /// One more or one fewer.
  void step(int delta) {
    set(value + delta);
    onChanged();
  }

  /// Reads the typed count: a whole number is clamped to 1–365; anything
  /// else shows [value] again.
  void commit() {
    set(int.tryParse(controller.text.trim()) ?? value);
    onChanged();
  }

  void _onFocus() {
    if (!focusNode.hasFocus) commit();
  }

  void dispose() {
    focusNode.removeListener(_onFocus);
    focusNode.dispose();
    controller.dispose();
  }
}

/// The "BACKUP SCHEDULE" group (board A3 · 2): back up ([ScheduleEditor]),
/// only when changed, keep.
class DestinationSettingsFields extends StatelessWidget {
  const DestinationSettingsFields({
    super.key,
    required this.vaultName,
    required this.schedule,
    required this.onScheduleChanged,
    required this.onlyWhenChanged,
    required this.onOnlyWhenChangedChanged,
    required this.keep,
    this.scheduleController,
    this.everyNote,
    this.zoneNote,
  });

  /// See [ScheduleEditor.controller].
  final ScheduleEditorController? scheduleController;

  /// The vault's name, for the "only when changed" hint.
  final String vaultName;
  final BackupSchedule schedule;
  final ValueChanged<BackupSchedule> onScheduleChanged;
  final bool onlyWhenChanged;
  final ValueChanged<bool> onOnlyWhenChangedChanged;
  final KeepDraft keep;

  /// See [ScheduleEditor.everyNote] and [ScheduleEditor.zoneNote].
  final String? everyNote;
  final String? zoneNote;

  @override
  Widget build(BuildContext context) {
    Widget field(Widget child) => Padding(
      padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 12),
      child: child,
    );
    Widget labelled(String label, String hint, Widget control) => Row(
      children: [
        Expanded(
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Text(label, style: _fieldLabel),
              const SizedBox(height: 2),
              Text(hint, style: _fieldHint),
            ],
          ),
        ),
        const SizedBox(width: 12),
        control,
      ],
    );
    final divider = Container(height: 1, color: OmColors.line1);
    return Column(
      mainAxisSize: MainAxisSize.min,
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        eyebrow(_C.scheduleEyebrow),
        const SizedBox(height: 8),
        DecoratedBox(
          decoration: BoxDecoration(
            color: OmColors.surface3,
            border: Border.all(color: OmColors.line2),
            borderRadius: BorderRadius.circular(8),
          ),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              field(
                ScheduleEditor(
                  schedule: schedule,
                  onChanged: onScheduleChanged,
                  controller: scheduleController,
                  everyNote: everyNote,
                  zoneNote: zoneNote,
                ),
              ),
              divider,
              field(
                labelled(
                  _C.onlyWhenChanged,
                  _C.onlyWhenChangedHint(vaultName),
                  Switch(
                    key: backupsOnlyWhenChangedKey,
                    value: onlyWhenChanged,
                    label: _C.onlyWhenChanged,
                    onChanged: () => onOnlyWhenChangedChanged(!onlyWhenChanged),
                  ),
                ),
              ),
              divider,
              field(
                labelled(
                  _C.keep,
                  _C.keepHint,
                  KeepStepper(
                    keep: keep.value,
                    controller: keep.controller,
                    focusNode: keep.focusNode,
                    onStep: keep.step,
                    onSubmit: keep.commit,
                  ),
                ),
              ),
            ],
          ),
        ),
      ],
    );
  }
}
