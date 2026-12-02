import 'dart:async' show scheduleMicrotask;
import 'dart:math' as math;

import 'package:flutter/services.dart' show TextInputFormatter;
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:material_ui/material_ui.dart';

import '../../dates.dart';
import '../../db.dart';
import '../../editor/editor_rows.dart' show SegmentSelection;
import '../../editor/segments.dart';
import '../../state/app_lifecycle.dart';
import '../../state/clock.dart';
import '../../state/daily_state.dart';
import '../../state/editor_controller.dart';
import '../../state/mobile/editor_focus.dart';
import '../../state/mobile/mobile_selection.dart';
import '../../state/mobile/note_actions_state.dart';
import '../../state/mobile/photo_insert.dart' show photoPillSuffix;
import '../../state/pending_saves.dart';
import '../../state/tabs_state.dart' show VirtualTodayTab;
import '../../state/vault_access_state.dart';
import '../../state/vault_state.dart';
import '../../theme/colors.dart';
import '../../theme/typography.dart';
import '../photos/add_photo_sheet.dart' show addPhotoFlowProvider;
import '../photos/photo_strip.dart';
import '../shell/mobile_chrome.dart';
import 'accessory_bar.dart';
import 'conflict_view.dart';
import 'hardware_keys.dart';
import 'note_title_field.dart';
import 'return_edits.dart';

/// The Key of every "Done" that leaves the editor: the keyboard row's and
/// the nav bar's (pack 261 "Keys": `mobile-editor-done`).
const mobileDoneKey = Key('mobile-editor-done');

// The rest of pack 261's Keys.
const _fieldKey = Key('mobile-editor-field');
const _titleKey = Key('mobile-editor-title');
const _dailyHeaderKey = Key('mobile-today-header');
const _pillKey = Key('mobile-save-pill');
const _pillErrorKey = Key('mobile-save-pill-error');

/// The keyboard row's leading slot (B5 fills it, one line, in place, with
/// `AccessoryBar(controller:, onAddPhoto:)`): [controller] is the editor
/// field's own controller; [onAddPhoto] runs [mobileAddPhotoProvider] for
/// the open note. Null: the row holds only "Done".
typedef MobileAccessoryBarSlot = Widget Function(
  TextEditingController controller,
  VoidCallback onAddPhoto,
);

final mobileAccessoryBarSlotProvider = Provider<MobileAccessoryBarSlot?>(
  (ref) =>
      (controller, onAddPhoto) =>
          AccessoryBar(controller: controller, onAddPhoto: onAddPhoto),
);

/// What "add photo" does for note [noteId], inserting into [controller]
/// (B8 fills it, one line, in place). Null: nothing.
typedef MobileAddPhoto = void Function(
  String noteId,
  TextEditingController controller,
);

final mobileAddPhotoProvider = Provider<MobileAddPhoto?>(
  (ref) => ref.watch(addPhotoFlowProvider).start, // B8 (#265)
);

/// A slot of the editor that shows something for note [noteId].
typedef MobileEditorNoteSlot = Widget Function(String noteId);

/// The title and menu slot above the field (B6 fills it, one line, in
/// place). Null: the editor's own title.
final mobileEditorTitleSlotProvider = Provider<MobileEditorNoteSlot?>(
  (ref) =>
      (noteId) => MobileNoteTitle(noteId: noteId),
);

/// Whether note [noteId] takes no edits even while the controller holds it
/// (D22): its field takes no typing, its photo strip is hidden and "add
/// photo" does nothing. B6 fills it, one line, in place (true while the
/// note deleted elsewhere notice shows). False: the field is read-only
/// only while the controller does not hold the note.
final mobileEditorReadOnlyProvider = Provider.family<bool, String>(
  (ref, noteId) => ref.watch(mobileNoteDeletedProvider(noteId)),
);

/// The conflict view slot below the title (B7 fills it, one line, in
/// place). Null: none.
final mobileEditorConflictSlotProvider = Provider<MobileEditorNoteSlot?>(
  (ref) =>
      (noteId) => ConflictView(noteId: noteId),
);

/// The photo strip slot above the keyboard row (B8 fills it, one line, in
/// place, with `PhotoStrip(vault:, noteId:)`). Null: none.
typedef MobilePhotoStripSlot = Widget Function(
  HostedVaultRef vault,
  String noteId,
);

final mobilePhotoStripSlotProvider = Provider<MobilePhotoStripSlot?>(
  (ref) =>
      (vault, noteId) => PhotoStrip(vault: vault, noteId: noteId), // B8 (#265)
);

/// The suffix of note [noteId]'s "Not saved to `<server>` yet" pill (B8
/// fills it, one line, in place: " · 1 photo"). Empty: none.
final mobileSavePillSuffixProvider = Provider.family<String, String>(
  photoPillSuffix, // B8 (#265)
);

/// The person section of note body [body]: the text the editor field shows
/// (`split`; the footer is never part of it). Transclusion lines stay in it
/// as raw text.
String mobilePersonText(String body, {required bool isDaily}) => join([
  for (final s in split(body, isDaily: isDaily))
    if (s is! FooterSegment) s,
]);

/// [body] with its person section replaced by [person] (`join`): the
/// footer is kept, a Note footer byte for byte. A body without a footer
/// (a virtual Today note's, or a note that has none) saves as [person].
String mobileBodyWithPerson(
  String body,
  String person, {
  required bool isDaily,
}) {
  final segments = split(body, isDaily: isDaily);
  final footer = segments.whereType<FooterSegment>().firstOrNull;
  if (footer == null) return person;
  // A daily body with no Topics marker yet has no footer to keep.
  if (isDaily && splitDailyBody(body).person == body) return person;
  return join([TextSegment(person), footer]);
}

/// Saves the open note's text at once (Done, Req 41): sends the pending
/// save. After a save the server refused (ruling 3: not queued) it sends
/// one retry of the text, as the next edit does; a retry in flight is not
/// sent twice.
void mobileSaveNow(WidgetRef ref) {
  final editor = ref.read(editorControllerProvider.notifier);
  final shown = ref.read(editorControllerProvider);
  if (shown.status == SaveStatus.error && editor.activeNoteId != null) {
    // The controller retries a refused save on the next edit: the text is
    // edited and put back, so the flush below sends it once.
    editor
      ..onContentChanged('${shown.contentMd} ')
      ..onContentChanged(shown.contentMd);
  }
  editor.flushPendingSave();
}

/// The server's message of a refused save [message], without the
/// `'<operation> failed: '` label `MemexException.fromC1` adds.
String _serverText(String message) =>
    message.replaceFirst(RegExp(r'^[A-Za-z][A-Za-z _-]* failed: '), '');

/// Note [noteId] as stored, for the editor's header (its role, title and
/// last update); read again after every save.
final _mobileEditorNoteProvider = FutureProvider.autoDispose
    .family<Note?, String>((ref, noteId) async {
      ref.watch(vaultRevisionProvider);
      final access = ref.watch(vaultAccessProvider);
      if (access == null) return null;
      return access.notes.getNote(noteId);
    });

/// How the editor splits a note's body.
enum _Kind { daily, note, guide }

/// "Monday, 30 November" for ISO date [iso], or [iso] when it is not one.
String _longDate(String iso) {
  final d = parseIsoDate(iso);
  if (d == null) return iso;
  final full = formatDailyHeader(d);
  return full.substring(0, full.length - ' ${d.year}'.length);
}

/// "just now", "5 minutes ago", ... since [unixMs].
String _updatedAgo(int unixMs, DateTime now) {
  final delta = now.millisecondsSinceEpoch - unixMs;
  if (delta < 60 * 1000) return 'just now';
  final m = delta ~/ 60000;
  if (m < 60) return '$m minute${m == 1 ? '' : 's'} ago';
  final h = m ~/ 60;
  if (h < 24) return '$h hour${h == 1 ? '' : 's'} ago';
  final d = h ~/ 24;
  return '$d day${d == 1 ? '' : 's'} ago';
}

/// The Mobile app's plain markdown editor of note [noteId] (Req 38): a
/// plain multiline field in Inter Tight 17 holding the note's person
/// section (`split`/`join`: the footer is never shown and never dropped),
/// tinted but never laid out differently ([buildTextSpan]).
///
/// It drives the one shared `EditorController`: any change of the field's
/// text (typing, or a slot writing to its controller, D19) saves after the
/// debounce, "Done" saves at once ([mobileSaveNow]) and calls [onDone], and
/// `inactive` or `paused` flushes the pending save (D15). It mirrors the
/// controller only while the controller holds [noteId].
///
/// Above the field: the header (a Daily note's date and long date, else the
/// note's meta line and title, or B6's title slot), the save pill (problems
/// only, C1) and B7's conflict slot. While the keyboard is up, B8's photo
/// strip and the keyboard row (B5's accessory bar, then "Done") sit on it.
/// [onDone] leaves it.
class MobileEditor extends ConsumerStatefulWidget {
  const MobileEditor({super.key, required this.noteId, required this.onDone});

  final String noteId;
  final VoidCallback onDone;

  @override
  ConsumerState<MobileEditor> createState() => _MobileEditorState();
}

class _MobileEditorState extends ConsumerState<MobileEditor> {
  final _text = _MarkdownTintController();
  final _focus = FocusNode(debugLabel: 'mobile-editor');

  /// True while the controller held [MobileEditor.noteId] at the last sync.
  bool _wasActive = false;

  /// The controller body the field shows the person section of.
  String? _body;

  /// The split the field uses.
  _Kind _kind = _Kind.note;

  /// The field text the editor last saw or wrote itself (D19): a change of
  /// the field's controller to any other text is an edit and is saved,
  /// whoever made it (typing, B5's accessory bar, B8's photo insert); the
  /// editor's own load and refill writes are not.
  String _seen = '';

  /// The server's message of the open note's refused save (ruling 3), kept
  /// until a save succeeds; null when none.
  String? _refused;

  /// The focused editor flag (WI #308, ruling D9): set while [_focus] has
  /// the focus and the field takes edits ([_applyFocusFlag]).
  late final MobileFocusedEditor _focusFlag;

  /// The note's read-only state (D22) at the last build.
  bool _readOnlySeen = false;

  EditorController get _editor => ref.read(editorControllerProvider.notifier);

  bool get _active => _editor.activeNoteId == widget.noteId;

  @override
  void initState() {
    super.initState();
    _text.addListener(_onText);
    _focusFlag = ref.read(mobileFocusedEditorProvider.notifier);
    _focus.addListener(_onFocus);
    ref.listenManual(editorControllerProvider, (_, _) => _sync());
    ref.listenManual(appLifecycleProvider, (_, next) {
      if (next == AppLifecycleState.inactive ||
          next == AppLifecycleState.paused) {
        _editor.flushPendingSave();
      }
    });
    _sync();
  }

  @override
  void didUpdateWidget(MobileEditor old) {
    super.didUpdateWidget(old);
    if (old.noteId != widget.noteId) {
      _sync();
      // The focused field now edits the new note (after this build). The
      // new note takes the flag before the old one lets go of it, so it is
      // never empty in between.
      if (_focus.hasFocus) {
        final oldId = old.noteId;
        scheduleMicrotask(() {
          _applyFocusFlag();
          _focusFlag.lost(oldId);
        });
      }
    }
  }

  @override
  void dispose() {
    _text.dispose();
    _focus
      ..removeListener(_onFocus)
      ..dispose();
    // A disposed node may not report its loss; clear the flag after this
    // frame's tree work, only while it still holds this note.
    final noteId = widget.noteId;
    final flag = _focusFlag;
    scheduleMicrotask(() => flag.lost(noteId));
    super.dispose();
  }

  /// Sets or clears the focused editor flag as [_focus] gains or loses it.
  void _onFocus() => _applyFocusFlag();

  /// Sets the focused editor flag to this note while [_focus] has the focus
  /// and the field takes edits: the controller holds the note and it is not
  /// read-only (D22, deleted elsewhere). Otherwise clears it, only while it
  /// holds this note. A field that keeps the focus while it takes no edits
  /// (loading, or deleted elsewhere, where the keyboard goes down) shows no
  /// keyboard row, so the accessory bar cannot edit it and the nav-bar Done
  /// and the tab bar show. Never call it during a build (it writes a
  /// provider).
  void _applyFocusFlag() {
    if (!mounted) return;
    final editable =
        _active && !ref.read(mobileEditorReadOnlyProvider(widget.noteId));
    if (_focus.hasFocus && editable) {
      _focusFlag.gained(widget.noteId);
    } else {
      _focusFlag.lost(widget.noteId);
    }
  }

  String _personOf(String body) => switch (_kind) {
    _Kind.guide => body,
    _Kind.daily => mobilePersonText(body, isDaily: true),
    _Kind.note => mobilePersonText(body, isDaily: false),
  };

  String _bodyWith(String body, String person) => switch (_kind) {
    _Kind.guide => person,
    _Kind.daily => mobileBodyWithPerson(body, person, isDaily: true),
    _Kind.note => mobileBodyWithPerson(body, person, isDaily: false),
  };

  /// Brings the field in line with the controller while it holds the note:
  /// a newly held note fills the field with the caret at the end and takes
  /// the focus; a body that changed elsewhere (a server write, a merge)
  /// replaces the text, keeping the selection. A virtual Today note that
  /// became its Daily note under this editor (D9) is the same note going
  /// on, not a newly held one: the field keeps its text, selection and
  /// focus (after "Done" the keyboard stays down).
  void _sync() {
    if (!mounted) return;
    final wasActive = _wasActive;
    _syncField();
    // Holding the note or not changes whether the focused field takes
    // edits; this may run during a build, so the flag follows after it.
    if (_wasActive == wasActive) return;
    if (_wasActive || !_resolving) {
      // Before the next frame, so the row, the nav-bar Done and the tab bar
      // go straight to their new state.
      scheduleMicrotask(_applyFocusFlag);
    } else {
      // Like the focus above, the flag is re-checked once the frame is
      // built: a virtual Today note that becomes its Daily note moves this
      // editor onto that note in that frame, and clearing the flag first
      // would show the nav-bar Done and the tab bar for one frame.
      WidgetsBinding.instance.addPostFrameCallback((_) => _applyFocusFlag());
    }
  }

  /// True when this editor's virtual Today note just became its Daily note
  /// (D9): the controller moved from it straight to a real note, which only
  /// a create does; leaving it for another note or day loads null or a
  /// virtual note first.
  bool get _resolving {
    final active = _editor.activeNoteId;
    return VirtualTodayTab.dateOf(widget.noteId) != null &&
        active != null &&
        VirtualTodayTab.dateOf(active) == null;
  }

  /// [_sync]'s field work.
  void _syncField() {
    if (!_active) {
      if (_wasActive) {
        _wasActive = false;
        _refused = null;
        // Leaves the focus only when it still does not hold the note once
        // the frame is built (a virtual Today note becoming its Daily note
        // moves this editor onto that note in the same frame).
        WidgetsBinding.instance.addPostFrameCallback((_) {
          if (mounted && !_active) _focus.unfocus();
        });
      }
      return;
    }
    final shown = ref.read(editorControllerProvider);
    final opened = !_wasActive && !_editor.takeResolved(widget.noteId);
    _wasActive = true;
    final refused = switch (shown.status) {
      SaveStatus.error => _serverText(shown.errorMessage ?? ''),
      SaveStatus.clean || SaveStatus.idle => null,
      _ => opened ? null : _refused,
    };
    if (refused != _refused) setState(() => _refused = refused);
    if (!opened && shown.contentMd == _body) return;
    _body = shown.contentMd;
    final person = _personOf(shown.contentMd);
    if (_text.text != person) {
      final old = _text.selection;
      _seen = person;
      _text.value = TextEditingValue(
        text: person,
        selection: opened || !old.isValid
            ? TextSelection.collapsed(offset: person.length)
            : TextSelection(
                baseOffset: old.baseOffset.clamp(0, person.length),
                extentOffset: old.extentOffset.clamp(0, person.length),
              ),
      );
    } else if (opened && !_text.selection.isValid) {
      _text.selection = TextSelection.collapsed(offset: person.length);
    }
    if (opened) {
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (mounted && _active) _focus.requestFocus();
      });
    }
  }

  /// The field's controller changed: a text other than [_seen] is an edit.
  void _onText() {
    final text = _text.text;
    if (text == _seen) return;
    _seen = text;
    _onChanged(text);
  }

  void _onChanged(String person) {
    if (!_active) return;
    final body = _bodyWith(
      ref.read(editorControllerProvider).contentMd,
      person,
    );
    _body = body;
    _editor.onContentChanged(body);
  }

  void _done() {
    mobileSaveNow(ref);
    _focus.unfocus();
    widget.onDone();
  }

  void _addPhoto() {
    // A read-only note (D22: deleted elsewhere) takes no photo either.
    if (ref.read(mobileEditorReadOnlyProvider(widget.noteId))) return;
    ref.read(mobileAddPhotoProvider)?.call(widget.noteId, _text);
  }

  @override
  Widget build(BuildContext context) {
    final noteId = widget.noteId;
    final shown = ref.watch(editorControllerProvider);
    final active = _active;
    final vault = ref.watch(currentVaultProvider);
    final todayRow = ref.watch(todayNoteAsyncProvider).valueOrNull?.value;
    final today = ref.watch(todayDateProvider);
    final virtualDate = VirtualTodayTab.dateOf(noteId);
    final todayNoteId = ref.watch(
      mobileSelectionProvider.select((s) => s.todayNoteId),
    );
    final isToday =
        virtualDate != null ||
        todayRow?.noteId == noteId ||
        todayNoteId == noteId;
    final stored = isToday
        ? null
        : ref.watch(_mobileEditorNoteProvider(noteId)).valueOrNull;
    final kind = isToday || stored?.role == 'daily'
        ? _Kind.daily
        : stored?.role == 'guide'
        ? _Kind.guide
        : _Kind.note;
    if (kind != _kind) {
      _kind = kind;
      _body = null;
      WidgetsBinding.instance.addPostFrameCallback((_) => _sync());
    }

    final Widget header;
    if (kind == _Kind.daily) {
      final date =
          virtualDate ??
          (todayRow?.noteId == noteId ? todayRow!.date : null) ??
          stored?.title ??
          (active ? shown.title : '');
      header = _DailyHeader(date: date, today: date == today);
    } else {
      final titleSlot = ref.watch(mobileEditorTitleSlotProvider);
      final role = stored?.role;
      final now = ref.watch(clockProvider).now();
      header = _NoteHeader(
        meta: stored == null
            ? ''
            : '${role == null || role == 'note' ? '' : '$role '}note · '
                  'updated ${_updatedAgo(stored.updatedAt, now)}',
        title:
            titleSlot?.call(noteId) ??
            Text(
              active ? shown.title : stored?.title ?? '',
              key: _titleKey,
              style: _titleStyle(),
            ),
      );
    }

    Widget? pill;
    if (active) {
      QueuedSave? queued;
      if (vault is HostedVaultRef) {
        for (final q in ref.watch(pendingSaveQueueProvider)) {
          if (q.vault == vault && q.save.noteId == noteId) queued = q;
        }
      }
      final suffix = ref.watch(mobileSavePillSuffixProvider(noteId));
      final refused = _refused;
      if (queued != null && queued.heldStatus == null) {
        pill = _SavePill.unsent(queued.save.serverName, suffix);
      } else if (refused != null) {
        pill = _SavePill.refused(refused);
      } else if (queued != null) {
        pill = _SavePill.unsent(queued.save.serverName, suffix);
      }
    }

    final conflict = ref.watch(mobileEditorConflictSlotProvider);
    final insets = MediaQuery.viewInsetsOf(context).bottom;
    // The keyboard row (ruling D9): on the iOS keyboard, or at the bottom
    // above the safe area with a hardware keyboard (focused at inset 0).
    final keyboardRow = mobileKeyboardRowShown(
      active: active,
      bottomInset: insets,
      editorFocused: ref.watch(mobileFocusedEditorProvider) != null,
    );
    // Under the row: the keyboard, or at inset 0 the bottom safe area (the
    // tab bar that pads it is hidden while the row shows).
    final bottom = keyboardRow
        ? math.max(insets, MediaQuery.paddingOf(context).bottom)
        : insets;
    final strip = ref.watch(mobilePhotoStripSlotProvider);
    final accessory = ref.watch(mobileAccessoryBarSlotProvider);
    final readOnly = ref.watch(mobileEditorReadOnlyProvider(noteId));
    if (readOnly != _readOnlySeen) {
      _readOnlySeen = readOnly;
      // A note deleted elsewhere takes no edits: its focused field no longer
      // holds the flag (after this build), so the keyboard row goes.
      scheduleMicrotask(_applyFocusFlag);
    }

    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        header,
        if (pill != null)
          Padding(
            padding: const EdgeInsets.fromLTRB(20, 8, 20, 4),
            child: Align(alignment: Alignment.centerLeft, child: pill),
          ),
        // A Daily note never shows the conflict view (pack 264).
        if (conflict != null && active && kind != _Kind.daily) conflict(noteId),
        Expanded(
          child: Padding(
            padding: const EdgeInsets.fromLTRB(20, 4, 20, 0),
            child: TextSelectionTheme(
              data: TextSelectionThemeData(
                cursorColor: OmColors.accent,
                selectionColor: OmColors.selection,
              ),
              child: MobileHardwareKeys(
                controller: _text,
                editable: active && !readOnly,
                child: TextField(
                  key: _fieldKey,
                  controller: _text,
                  focusNode: _focus,
                  // Typing reaches the controller through [_onText]. While
                  // the controller does not hold the note (it is loading) the
                  // field takes no typing, which would be lost.
                  readOnly: !active || readOnly,
                  expands: true,
                  maxLines: null,
                  keyboardType: TextInputType.multiline,
                  // Return continues lists (Spec #296 Req 1-6): platform
                  // text input only, never programmatic controller writes.
                  inputFormatters: [_returnFormatter],
                  textAlignVertical: TextAlignVertical.top,
                  smartDashesType: SmartDashesType.disabled,
                  smartQuotesType: SmartQuotesType.disabled,
                  style: mobileBodyStyle(),
                  cursorColor: OmColors.accent,
                  cursorWidth: 2,
                  cursorHeight: 21,
                  decoration: const InputDecoration.collapsed(hintText: null),
                ),
              ),
            ),
          ),
        ),
        if (strip != null && active && !readOnly && vault is HostedVaultRef)
          strip(vault, noteId),
        if (keyboardRow)
          _KeyboardRow(
            accessory: accessory?.call(_text, _addPhoto),
            onDone: _done,
          ),
        SizedBox(height: bottom),
      ],
    );
  }
}

/// Continues a list on a platform Return (Spec #296 Req 4-6): the one
/// final value [returnEdit] gives, else the update as sent. An update is
/// left as sent while either value carries a composing range (ruling D6).
final _returnFormatter = TextInputFormatter.withFunction((oldValue, newValue) {
  final result = returnEdit(
    oldText: oldValue.text,
    oldSelection: SegmentSelection(
      baseOffset: oldValue.selection.baseOffset,
      extentOffset: oldValue.selection.extentOffset,
    ),
    newText: newValue.text,
    newSelection: SegmentSelection(
      baseOffset: newValue.selection.baseOffset,
      extentOffset: newValue.selection.extentOffset,
    ),
    composing: _composing(oldValue) || _composing(newValue),
  );
  if (result == null) return newValue;
  return TextEditingValue(
    text: result.text,
    selection: TextSelection(
      baseOffset: result.selection.baseOffset,
      extentOffset: result.selection.extentOffset,
    ),
  );
});

/// Whether [value] carries an active (valid, non-empty) composing range.
bool _composing(TextEditingValue value) =>
    value.composing.isValid && !value.composing.isCollapsed;

/// The editor title: Newsreader 500 30/1.2, ls -0.3, `fg0` (pack 261).
TextStyle _titleStyle() =>
    OmType.serif(size: 30, height: 1.2, letterSpacing: -0.3);

/// A Daily note's header (A1.1, Key `mobile-today-header`): the ISO date
/// eyebrow ("· TODAY" in `accent` on today's), then the long date.
class _DailyHeader extends StatelessWidget {
  const _DailyHeader({required this.date, required this.today});

  final String date;
  final bool today;

  @override
  Widget build(BuildContext context) {
    TextStyle eyebrow(Color color) => OmType.mono(
      size: 12,
      height: 1.33,
      weight: FontWeight.w500,
      letterSpacing: 1,
      color: color,
    );
    return ColoredBox(
      key: _dailyHeaderKey,
      color: const Color(0x00000000),
      child: Padding(
        padding: const EdgeInsets.fromLTRB(20, 6, 20, 0),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Wrap(
              spacing: 8,
              children: [
                Text(date, style: eyebrow(OmColors.fg2)),
                if (today) Text('· TODAY', style: eyebrow(OmColors.accent)),
              ],
            ),
            const SizedBox(height: 2),
            Text(_longDate(date), style: _titleStyle()),
          ],
        ),
      ),
    );
  }
}

/// A note's header (A2.7): the meta line (mono 13/1.38 `fg2`), then
/// [title].
class _NoteHeader extends StatelessWidget {
  const _NoteHeader({required this.meta, required this.title});

  final String meta;
  final Widget title;

  @override
  Widget build(BuildContext context) => Padding(
    padding: const EdgeInsets.fromLTRB(20, 6, 20, 0),
    child: Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        if (meta.isNotEmpty)
          Text(
            meta,
            style: OmType.mono(size: 13, height: 1.38, color: OmColors.fg2),
          ),
        const SizedBox(height: 2),
        title,
      ],
    ),
  );
}

/// The save status pill (A4.3, C1): "Not saved to `<server>` yet" in
/// `warn` for a save waiting for the server, or "Not saved: `<message>`"
/// in `danger` for a save the server refused (ruling 3), at most two lines.
class _SavePill extends StatelessWidget {
  const _SavePill.unsent(String server, String suffix)
    : text = 'Not saved to $server yet$suffix',
      danger = false,
      super(key: _pillKey);

  const _SavePill.refused(String message)
    : text = 'Not saved: $message',
      danger = true,
      super(key: _pillErrorKey);

  final String text;
  final bool danger;

  @override
  Widget build(BuildContext context) {
    final ink = danger ? OmColors.danger : OmColors.warn;
    return ConstrainedBox(
      constraints: const BoxConstraints(minHeight: 26, maxWidth: 350),
      child: DecoratedBox(
        decoration: BoxDecoration(
          color: danger ? OmColors.dangerBg : OmColors.warnBg,
          borderRadius: BorderRadius.circular(danger ? 12 : 13),
        ),
        child: Padding(
          padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 4),
          child: Row(
            mainAxisSize: MainAxisSize.min,
            children: [
              DecoratedBox(
                decoration: BoxDecoration(color: ink, shape: BoxShape.circle),
                child: const SizedBox(width: 7, height: 7),
              ),
              const SizedBox(width: 7),
              Flexible(
                child: Text(
                  text,
                  maxLines: danger ? 2 : 1,
                  overflow: TextOverflow.ellipsis,
                  style: OmType.mono(
                    size: 13,
                    height: 1.2,
                    weight: FontWeight.w500,
                    color: ink,
                  ),
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }
}

/// The keyboard row (A1.1, A2.7) sitting on the keyboard: 44 high,
/// `surface3` under a hairline; B5's [accessory] bar at its leading end
/// (null: none), "Done" at its trailing end.
class _KeyboardRow extends StatelessWidget {
  const _KeyboardRow({required this.accessory, required this.onDone});

  final Widget? accessory;
  final VoidCallback onDone;

  @override
  Widget build(BuildContext context) => DecoratedBox(
    decoration: BoxDecoration(
      color: OmColors.surface3,
      border: Border(top: BorderSide(color: OmColors.line2)),
    ),
    child: ConstrainedBox(
      constraints: const BoxConstraints(minHeight: 44),
      child: Row(
        children: [
          // B5's bar scrolls sideways when it does not fit beside "Done"
          // (large text).
          Expanded(
            child: SingleChildScrollView(
              scrollDirection: Axis.horizontal,
              child: accessory,
            ),
          ),
          _DoneButton(onTap: onDone),
        ],
      ),
    ),
  );
}

/// "Done" (Key `mobile-editor-done`, VoiceOver "Done"): Inter Tight 600 17
/// `accent`, padded h14, at least 44x44.
class _DoneButton extends StatelessWidget {
  const _DoneButton({required this.onTap});

  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) => Semantics(
    key: mobileDoneKey,
    container: true,
    button: true,
    label: 'Done',
    excludeSemantics: true,
    onTap: onTap,
    child: GestureDetector(
      behavior: HitTestBehavior.opaque,
      onTap: onTap,
      child: ConstrainedBox(
        constraints: const BoxConstraints(minWidth: 44, minHeight: 44),
        child: Padding(
          padding: const EdgeInsets.symmetric(horizontal: 14),
          child: Center(
            widthFactor: 1,
            child: Text(
              'Done',
              maxLines: 1,
              style: mobileNavTextStyle(bold: true),
            ),
          ),
        ),
      ),
    ),
  );
}

/// Markers (list, task, heading, quote) in `fg2` at a line's start.
final _marker = RegExp(
  r'^(?:#{1,6}(?= |$) ?|[ \t]*(?:[-*+] \[[ xX]\] |[-*+] |\d{1,9}[.)] |> ))',
);

/// Wikilinks (and transclusions) and tags in `accent`. A tag's `#` starts
/// the text or follows a space or "(".
final _inline = RegExp(
  r'!?\[\[[^\[\]\n]+\]\]|(?<![^\s(])#[\p{L}\p{N}_\-/]+',
  unicode: true,
);

/// The tinted runs of [text] (pack 261 tint ruling): markers `fg2`,
/// wikilinks and tags `accent`, the rest unstyled (the field's `fg0`).
/// Only colours change, so the metrics are the field's.
List<TextSpan> _tint(String text) {
  final spans = <TextSpan>[];
  final run = StringBuffer();
  Color? runColor;
  void add(String s, Color? color) {
    if (s.isEmpty) return;
    if (color != runColor && run.isNotEmpty) {
      spans.add(
        TextSpan(
          text: run.toString(),
          style: runColor == null ? null : TextStyle(color: runColor),
        ),
      );
      run.clear();
    }
    runColor = color;
    run.write(s);
  }

  var start = 0;
  while (true) {
    final newline = text.indexOf('\n', start);
    final end = newline < 0 ? text.length : newline;
    final line = text.substring(start, end);
    var at = 0;
    final marker = _marker.firstMatch(line);
    if (marker != null && marker.end > 0) {
      add(marker[0]!, OmColors.fg2);
      at = marker.end;
    }
    for (final m in _inline.allMatches(line, at)) {
      add(line.substring(at, m.start), null);
      add(m[0]!, OmColors.accent);
      at = m.end;
    }
    add(line.substring(at), null);
    if (newline < 0) break;
    add('\n', null);
    start = newline + 1;
  }
  if (run.isNotEmpty) {
    spans.add(
      TextSpan(
        text: run.toString(),
        style: runColor == null ? null : TextStyle(color: runColor),
      ),
    );
  }
  return spans;
}

/// The field's controller: draws the text tinted ([_tint]) unless the
/// input method is composing.
class _MarkdownTintController extends TextEditingController {
  @override
  TextSpan buildTextSpan({
    required BuildContext context,
    TextStyle? style,
    required bool withComposing,
  }) {
    if (withComposing && value.isComposingRangeValid) {
      return super.buildTextSpan(
        context: context,
        style: style,
        withComposing: withComposing,
      );
    }
    return TextSpan(style: style, children: _tint(text));
  }
}
