// WI #263 (B6, Spec #248 Req 44, 44a, 44b; pack 263 "Rename alert",
// "Deleted elsewhere"; rulings D10, D22): the editor's title slot for a note
// that is not a Daily note. Its title field renames the note (A2.7), and
// while the server answers `not_found` for the open note it shows "This
// note was deleted on <server>" with "Copy my text" and "Close".
import 'dart:async';

import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:lucide_icons_flutter/lucide_icons.dart';
import 'package:material_ui/material_ui.dart';

import '../../state/clock.dart';
import '../../state/editor_controller.dart';
import '../../state/mobile/mobile_selection.dart';
import '../../state/mobile/note_actions_state.dart';
import '../../state/pending_saves.dart';
import '../../state/vault_access_state.dart';
import '../../state/vault_state.dart';
import '../../theme/colors.dart';
import '../../theme/typography.dart';
import '../note/note_actions.dart' show mobileRenameNote;

const _titleKey = Key('mobile-editor-title');
const _bannerKey = Key('mobile-deleted-banner');
const _copyKey = Key('mobile-deleted-copy');
const _closeKey = Key('mobile-deleted-close');
const _offlineKey = Key('mobile-editor-title-offline');

/// The editor header's title for note [noteId] (B4's title slot, filled by
/// B6): an editable title field (Key `mobile-editor-title`, Newsreader 500
/// 30/1.2) that renames the note the way the Rename alert does: one direct
/// `updateNote` (`mobileRenameNote`, the server renaming the Wikilinks to
/// it) once typing pauses for the save debounce, on the keyboard's Done,
/// when the field loses focus and when it goes away or shows another note,
/// also once the person has left the note (Back before the debounce ran
/// out: the note's server copy is renamed). A rename never goes
/// through the debounced text save, so it is never queued to send later
/// (Req 44a, L26); a refused one shows "Could not rename note: `<message>`"
/// and the field shows the note's title again. An empty title renames
/// nothing. The field is read-only while the controller does not hold the
/// note, while the server is unreachable (renames need a connection, Req
/// 44a: "Needs a connection to `<server>`" shows under it) and while the
/// deleted notice shows.
///
/// It also watches for the note being deleted on the server (Req 44b): a
/// save or queued retry of the note failing, or the vault revision moving
/// (a resume, a poll, a save landing), reads the note once; when the server
/// has no such note the deleted notice shows above the title. The note's
/// unsent text then stays in the durable queue (`PendingSaveQueue`, D10):
/// a failed save the editor did not queue is queued here, held, so nothing
/// retries it. "Copy my text" copies the whole local text and keeps the
/// entry; "Close" removes the entry and closes the note.
class MobileNoteTitle extends ConsumerStatefulWidget {
  const MobileNoteTitle({super.key, required this.noteId});

  final String noteId;

  @override
  ConsumerState<MobileNoteTitle> createState() => _MobileNoteTitleState();
}

class _MobileNoteTitleState extends ConsumerState<MobileNoteTitle> {
  final _text = TextEditingController();
  final _focus = FocusNode();

  /// The app's providers, read where `ref` cannot be ([dispose]).
  late final ProviderContainer _container;

  /// True while the field holds a title typed and not renamed to yet: the
  /// field shows it, not the note's title.
  bool _dirty = false;

  /// The save debounce of the title typed: it renames once it runs out.
  Timer? _commitTimer;

  /// The rename from the field in flight, and the title it renames to.
  Future<String?>? _inFlight;
  String? _inFlightTitle;

  /// The note's title as last known: the controller's while it held the
  /// note, a rename's from the field, else the title last read. A title
  /// typed renames the note when it differs, the note held or not (the
  /// person may have left it before the debounce ran out).
  String? _known;

  /// The vault the title was typed in: a rename sends nothing once another
  /// vault is open.
  VaultRef? _vault;

  /// The number of the latest deleted check: an older one lands nowhere.
  int _check = 0;

  EditorController get _editor =>
      _container.read(editorControllerProvider.notifier);

  bool get _active => _editor.activeNoteId == widget.noteId;

  @override
  void initState() {
    super.initState();
    _container = ProviderScope.containerOf(context, listen: false);
    _focus.addListener(() {
      if (!_focus.hasFocus) unawaited(_commit(leaving: true));
    });
    ref.listenManual(editorControllerProvider, (previous, next) {
      _sync();
      if (_active &&
          next.status == SaveStatus.error &&
          previous?.status != SaveStatus.error) {
        unawaited(_checkDeleted(failedSave: true));
      }
    });
    ref.listenManual(vaultRevisionProvider, (_, _) {
      unawaited(_checkDeleted(failedSave: false));
    });
    _sync();
    if (_active &&
        ref.read(editorControllerProvider).status == SaveStatus.error) {
      unawaited(_checkDeleted(failedSave: true));
    }
  }

  @override
  void didUpdateWidget(MobileNoteTitle old) {
    super.didUpdateWidget(old);
    if (old.noteId != widget.noteId) {
      _commitTimer?.cancel();
      // A title typed for the note shown before still renames it.
      _leave(old.noteId);
      _known = null;
      _sync();
    }
  }

  @override
  void dispose() {
    _commitTimer?.cancel();
    // A title typed and not renamed to yet still renames the note, whether
    // or not the editor still holds it (Back, an iPad note switch: the
    // selection drops the note before this goes away).
    _leave(widget.noteId);
    _focus.dispose();
    _text.dispose();
    super.dispose();
  }

  /// Renames note [noteId] to the title typed and not renamed to yet, if
  /// any, without waiting: the field is going (or showing another note).
  /// A rename in flight to another title renames again once it ends.
  void _leave(String noteId) {
    if (!_dirty) return;
    _dirty = false;
    final title = _text.text.trim();
    if (title.isEmpty) return;
    final vault = _vault;
    final pending = _inFlight;
    if (pending != null) {
      if (title == _inFlightTitle) return;
      unawaited(
        pending.then(
          (_) => mobileRenameNote(_container, noteId, title, vault: vault),
        ),
      );
      return;
    }
    if (title == _titleOf(noteId)) return;
    unawaited(mobileRenameNote(_container, noteId, title, vault: vault));
  }

  /// Note [noteId]'s title: the controller's while it holds the note, else
  /// the title last known.
  String? _titleOf(String noteId) => _editor.activeNoteId == noteId
      ? _container.read(editorControllerProvider).title
      : _known;

  /// Shows the controller's title while it holds the note (a rename from
  /// the menu, a load), else the title last read; the person's own edits
  /// are already the controller's.
  void _sync() {
    if (!mounted) return;
    if (_active) {
      _known = _container.read(editorControllerProvider).title;
    } else {
      _known ??= _noteTitle();
    }
    if (_dirty) return;
    final title = _noteTitle() ?? _text.text;
    if (title == _text.text) return;
    final old = _text.selection;
    _text.value = TextEditingValue(
      text: title,
      selection: old.isValid
          ? TextSelection(
              baseOffset: old.baseOffset.clamp(0, title.length),
              extentOffset: old.extentOffset.clamp(0, title.length),
            )
          : TextSelection.collapsed(offset: title.length),
    );
  }

  /// The note's title: the controller's while it holds the note, else the
  /// title last read.
  String? _noteTitle() => _active
      ? _container.read(editorControllerProvider).title
      : _container
            .read(mobileSelectionProvider.notifier)
            .lastRead(widget.noteId)
            ?.title;

  /// True when [title] (trimmed) renames the note: not empty and not its
  /// title, the controller holding the note or not.
  bool _renames(String title) =>
      title.isNotEmpty && title != _titleOf(widget.noteId);

  void _onChanged(String value) {
    if (!_active ||
        ref.read(mobileWritesBlockedProvider) != null ||
        ref.read(mobileNoteDeletedProvider(widget.noteId))) {
      return;
    }
    _dirty = true;
    _vault = ref.read(currentVaultProvider);
    _commitTimer?.cancel();
    _commitTimer = ref
        .read(clockProvider)
        .after(saveDebounce, () => unawaited(_commit()));
  }

  /// Renames the note to the title typed (one direct `updateNote`). While
  /// typing ([leaving] false) an empty or unchanged title waits; when the
  /// person leaves the field it shows the note's title again. A refused
  /// rename shows the note's title again; a title typed during the rename
  /// renames after the next pause.
  Future<void> _commit({bool leaving = false}) async {
    _commitTimer?.cancel();
    if (!_dirty || _inFlight != null || !mounted) return;
    final noteId = widget.noteId;
    final title = _text.text.trim();
    if (!_renames(title)) {
      if (leaving) {
        _dirty = false;
        _sync();
      }
      return;
    }
    final rename = mobileRenameNote(_container, noteId, title, vault: _vault);
    _inFlight = rename;
    _inFlightTitle = title;
    final String? error;
    try {
      error = await rename;
    } finally {
      _inFlight = null;
      _inFlightTitle = null;
    }
    // Gone, or showing another note: [_leave] renamed what was typed since.
    if (!mounted || widget.noteId != noteId) return;
    if (error == null) _known = title;
    if (error == null && _text.text.trim() != title) {
      _commitTimer = ref
          .read(clockProvider)
          .after(saveDebounce, () => unawaited(_commit()));
      return;
    }
    _dirty = false;
    _sync();
    // A rename the server refused as not found: the note may be gone.
    if (error != null) unawaited(_checkDeleted(failedSave: false));
  }

  /// Reads the note once; when the server has no such note, shows the
  /// deleted notice. [failedSave]: a save or retry of the open note just
  /// failed, so its text is queued (held) when the editor did not queue it.
  Future<void> _checkDeleted({required bool failedSave}) async {
    final noteId = widget.noteId;
    final access = ref.read(vaultAccessProvider);
    final vault = ref.read(currentVaultProvider);
    if (ref.read(mobileNoteDeletedProvider(noteId))) {
      // Known deleted: a save that still went (typed before the notice)
      // keeps its text too.
      if (failedSave && vault is HostedVaultRef && _active) _queueText(vault);
      return;
    }
    if (access == null) return;
    final check = ++_check;
    try {
      if (await access.notes.getNote(noteId) != null) return;
    } on Object {
      // Not known (the server unreachable): the next check reads again.
      return;
    }
    if (!mounted ||
        check != _check ||
        ref.read(currentVaultProvider) != vault) {
      return;
    }
    if (failedSave && vault is HostedVaultRef && _active) _queueText(vault);
    final deleted = ref.read(mobileDeletedNotesProvider.notifier);
    deleted.state = {...deleted.state, noteId};
  }

  /// Keeps the open note's text in the durable queue (D10), held with the
  /// editor's error so no recovery retries it.
  void _queueText(HostedVaultRef vault) {
    final queue = ref.read(pendingSaveQueueProvider.notifier);
    final shown = ref.read(editorControllerProvider);
    if (queue.entryFor(vault, widget.noteId) == null) {
      final title = shown.title.trim();
      queue.put(
        vault: vault,
        noteId: widget.noteId,
        title: shown.title,
        text: shown.contentMd,
        baseVersion: shown.lastSavedVersion,
        now: ref.read(clockProvider).now(),
        serverName: ref.read(hostedServerNameProvider(vault.serverId)),
        sendTitle: title.isEmpty ? null : title,
        baseText: _editor.baseText,
      );
    }
    queue.hold(
      vault,
      widget.noteId,
      SaveStatus.error,
      shown.errorMessage ?? 'note ${widget.noteId} not found',
    );
  }

  /// The whole local text of the note: the editor's while it holds the
  /// note, else the queued text.
  String? _localText() {
    if (_active) return ref.read(editorControllerProvider).contentMd;
    final vault = ref.read(currentVaultProvider);
    if (vault == null) return null;
    return ref
        .read(pendingSaveQueueProvider.notifier)
        .entryFor(vault, widget.noteId)
        ?.save
        .text;
  }

  void _copy() {
    final text = _localText();
    if (text == null) return;
    unawaited(Clipboard.setData(ClipboardData(text: text)));
  }

  void _close() {
    final noteId = widget.noteId;
    final vault = ref.read(currentVaultProvider);
    if (vault != null) {
      ref.read(pendingSaveQueueProvider.notifier).remove(vault, noteId);
    }
    final deleted = ref.read(mobileDeletedNotesProvider.notifier);
    final selection = ref.read(mobileSelectionProvider.notifier);
    unawaited(
      selection.pop().whenComplete(() {
        deleted.state = {...deleted.state}..remove(noteId);
      }),
    );
  }

  @override
  Widget build(BuildContext context) {
    final noteId = widget.noteId;
    final deleted = ref.watch(mobileNoteDeletedProvider(noteId));
    final blockedText = ref.watch(mobileWritesBlockedProvider);
    final blocked = blockedText != null;
    final active = ref.watch(
      editorControllerProvider.select((_) => _editor.activeNoteId == noteId),
    );
    final vault = ref.watch(currentVaultProvider);
    final server = vault is HostedVaultRef
        ? ref.watch(hostedServerNameProvider(vault.serverId))
        : null;
    final field = TextSelectionTheme(
      data: TextSelectionThemeData(
        cursorColor: OmColors.accent,
        selectionColor: OmColors.selection,
      ),
      child: TextField(
        key: _titleKey,
        controller: _text,
        focusNode: _focus,
        readOnly: !active || deleted || blocked,
        onChanged: _onChanged,
        onSubmitted: (_) => unawaited(_commit(leaving: true)),
        maxLines: null,
        keyboardType: TextInputType.text,
        textInputAction: TextInputAction.done,
        smartDashesType: SmartDashesType.disabled,
        smartQuotesType: SmartQuotesType.disabled,
        style: OmType.serif(size: 30, height: 1.2, letterSpacing: -0.3),
        cursorColor: OmColors.accent,
        cursorWidth: 2,
        decoration: const InputDecoration.collapsed(hintText: null),
      ),
    );
    // Renames need a connection (Req 44a): the field says why it takes no
    // typing (13/1.38 `fg2`, as the menu's disabled rows).
    final title = blockedText == null
        ? field
        : Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              field,
              Padding(
                padding: const EdgeInsets.only(top: 2),
                child: Text(
                  blockedText,
                  key: _offlineKey,
                  style: OmType.sans(
                    size: 13,
                    height: 1.38,
                    color: OmColors.fg2,
                  ),
                ),
              ),
            ],
          );
    if (!deleted) return title;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        _DeletedBanner(
          text: server == null
              ? 'This note was deleted on the server'
              : 'This note was deleted on $server',
        ),
        Padding(
          padding: const EdgeInsets.only(top: 10, bottom: 12),
          child: Row(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Expanded(
                child: _NoticeButton(
                  key: _copyKey,
                  icon: LucideIcons.copy,
                  label: 'Copy my text',
                  onTap: _copy,
                ),
              ),
              const SizedBox(width: 8),
              Expanded(
                child: _NoticeButton(
                  key: _closeKey,
                  icon: LucideIcons.x,
                  label: 'Close',
                  onTap: _close,
                ),
              ),
            ],
          ),
        ),
        title,
      ],
    );
  }
}

/// The deleted notice (pack 263, A4.5's pieces): a danger banner, min 56
/// high, `dangerBg` fill, `dangerLine` ring, r12, `triangleAlert` 22
/// `danger` and the text in Inter 15/1.33 `fg0`; no button.
class _DeletedBanner extends StatelessWidget {
  const _DeletedBanner({required this.text});

  final String text;

  @override
  Widget build(BuildContext context) => Semantics(
    key: _bannerKey,
    container: true,
    liveRegion: true,
    child: ConstrainedBox(
      constraints: const BoxConstraints(minHeight: 56),
      child: DecoratedBox(
        decoration: BoxDecoration(
          color: OmColors.dangerBg,
          borderRadius: BorderRadius.circular(12),
          border: Border.all(color: OmColors.dangerLine),
        ),
        child: Padding(
          padding: const EdgeInsets.fromLTRB(12, 8, 6, 8),
          child: Row(
            children: [
              const _Glyph(
                icon: LucideIcons.triangleAlert,
                size: 22,
                color: OmColors.danger,
              ),
              const SizedBox(width: 10),
              Expanded(
                child: Text(text, style: OmType.sans(size: 15, height: 1.33)),
              ),
            ],
          ),
        ),
      ),
    ),
  );
}

/// A button of the deleted notice: at least 46 high, r10, `surface3`, ring
/// alpha 31, [icon] 16 and [label] in Inter 500 16/1.2 `fg0`.
class _NoticeButton extends StatelessWidget {
  const _NoticeButton({
    super.key,
    required this.icon,
    required this.label,
    required this.onTap,
  });

  final IconData icon;
  final String label;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) => Semantics(
    container: true,
    button: true,
    label: label,
    excludeSemantics: true,
    onTap: onTap,
    child: GestureDetector(
      behavior: HitTestBehavior.opaque,
      onTap: onTap,
      child: ConstrainedBox(
        constraints: const BoxConstraints(minHeight: 46),
        child: DecoratedBox(
          decoration: BoxDecoration(
            color: OmColors.surface3,
            borderRadius: BorderRadius.circular(10),
            border: Border.all(color: const Color(0xFFFFFCF0).withAlpha(31)),
          ),
          child: Padding(
            padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 6),
            child: Row(
              mainAxisAlignment: MainAxisAlignment.center,
              children: [
                _Glyph(icon: icon, size: 16, color: OmColors.fg0),
                const SizedBox(width: 8),
                Flexible(
                  child: Text(
                    label,
                    textAlign: TextAlign.center,
                    style: OmType.sans(
                      size: 16,
                      height: 1.2,
                      weight: FontWeight.w500,
                    ),
                  ),
                ),
              ],
            ),
          ),
        ),
      ),
    ),
  );
}

/// [icon] painted at [size] in [color]. Painted, not an [Icon], so the
/// notice's text is the only text under its Keys.
class _Glyph extends StatelessWidget {
  const _Glyph({required this.icon, required this.size, required this.color});

  final IconData icon;
  final double size;
  final Color color;

  @override
  Widget build(BuildContext context) => SizedBox.square(
    dimension: size,
    child: CustomPaint(painter: _GlyphPainter(icon, size, color)),
  );
}

class _GlyphPainter extends CustomPainter {
  _GlyphPainter(this.icon, this.size, this.color);

  final IconData icon;
  final double size;
  final Color color;

  @override
  void paint(Canvas canvas, Size box) {
    final painter = TextPainter(
      textDirection: TextDirection.ltr,
      text: TextSpan(
        text: String.fromCharCode(icon.codePoint),
        style: TextStyle(
          fontFamily: icon.fontFamily,
          package: icon.fontPackage,
          fontSize: size,
          height: 1,
          color: color,
        ),
      ),
    )..layout();
    painter.paint(
      canvas,
      Offset(
        (box.width - painter.width) / 2,
        (box.height - painter.height) / 2,
      ),
    );
    painter.dispose();
  }

  @override
  bool shouldRepaint(_GlyphPainter old) =>
      old.icon != icon || old.size != size || old.color != color;
}
