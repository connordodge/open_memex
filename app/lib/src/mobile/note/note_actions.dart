// WI #263 (B6, Spec #248 Req 32, 43, 44, 44a; boards A2.3, A2.4, A2.5;
// pack 263; rulings D8, D22, Q1, Q16): the note actions. The "…" note menu
// (Edit, Rename, Delete…), the Rename alert, the delete confirm, the
// refused-write alert, and creating a note (New note, an unresolved
// Wikilink's Create) that then opens in the editor.
import 'dart:async';

import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:lucide_icons_flutter/lucide_icons.dart';
import 'package:material_ui/material_ui.dart';

import '../../db.dart';
import '../../memex_cli.dart' show MemexException;
import '../../state/editor_controller.dart';
import '../../state/mobile/mobile_selection.dart';
import '../../state/mobile/note_actions_state.dart';
import '../../state/pending_saves.dart';
import '../../state/tabs_state.dart' show VirtualTodayTab;
import '../../state/topic_actions.dart'
    show flushThenWrite, saveFirstFailedMessage;
import '../../state/vault_access_state.dart';
import '../../state/vault_state.dart';
import '../../theme/colors.dart';
import '../../theme/typography.dart';
import '../../vault_access/errors.dart';
import '../connect/connect_flow.dart' show mobileNavigatorKeyProvider;
import '../read/read_view.dart';
import '../shell/mobile_chrome.dart';
import 'note_screen.dart';

// Pack 263 Keys.
const _menuEditKey = Key('mobile-note-menu-edit');
const _menuRenameKey = Key('mobile-note-menu-rename');
const _menuDeleteKey = Key('mobile-note-menu-delete');
const _renameFieldKey = Key('mobile-rename-field');
const _writeErrorKey = Key('mobile-write-error');
const _writeErrorOkKey = Key('mobile-write-error-ok');

/// The scrim behind the alerts (common.md: black alpha 140).
const _alertScrim = Color(0x8C000000);

/// The notes a rename or delete is running for: a second one waits for
/// nothing and sends nothing (two presses, one request).
final Set<String> _writing = {};

/// True while a create is in flight: a second create sends nothing.
bool _creating = false;

/// The note menu of note [noteId] (A2.3, the note screen's "…" slot):
/// "Edit", "Rename" and "Delete…", in that order, for a note that is not a
/// Daily note; none for a Daily note, Today's included (Q16), and none
/// while the note has not loaded yet (its role is not known). While the
/// server is unreachable Rename and Delete… are disabled with "Needs a
/// connection to `<server>`" (Req 44a); Edit stays.
List<MobileNoteMenuItem> mobileNoteMenuItems(Ref ref, String noteId) {
  if (_isDailyOrUnknown(ref, noteId)) return const [];
  final blocked = ref.watch(mobileWritesBlockedProvider);
  return [
    MobileNoteMenuItem(
      key: _menuEditKey,
      label: 'Edit',
      icon: LucideIcons.pencil,
      onSelected: _nothing,
      onSelectedWithContext: (_, controller) => controller.edit(),
    ),
    MobileNoteMenuItem(
      key: _menuRenameKey,
      label: 'Rename',
      icon: LucideIcons.type,
      enabled: blocked == null,
      detail: blocked,
      onSelected: _nothing,
      onSelectedWithContext: (context, _) =>
          unawaited(showMobileRename(context, noteId)),
    ),
    MobileNoteMenuItem(
      key: _menuDeleteKey,
      label: 'Delete…',
      icon: LucideIcons.trash,
      destructive: true,
      enabled: blocked == null,
      detail: blocked,
      onSelected: _nothing,
      onSelectedWithContext: (context, _) =>
          unawaited(confirmMobileDelete(context, noteId)),
    ),
  ];
}

void _nothing() {}

/// True for a Daily note (Today's, a virtual Today note, or a note whose
/// role is `daily`) and for a note not read yet.
bool _isDailyOrUnknown(Ref ref, String noteId) {
  if (VirtualTodayTab.dateOf(noteId) != null) return true;
  final selection = ref.watch(mobileSelectionProvider);
  if (selection.todayNoteId == noteId) return true;
  // A load (and every save) changes the editor's version: the note's last
  // read copy may have arrived.
  ref.watch(editorControllerProvider.select((s) => s.lastSavedVersion));
  final read = ref.read(mobileSelectionProvider.notifier).lastRead(noteId);
  return read == null || read.role == 'daily';
}

/// The text a refused write [error] shows after "Could not … note: ": the
/// server's message without its `'<operation> failed: '` label.
String _errorText(Object error) => switch (error) {
  MemexException(:final message) => mobileServerText(message),
  VaultUnreachableException(:final serverName) => mobileNeedsConnection(
    serverName,
  ),
  _ => '$error',
};

/// A context to show an alert on once a write has finished (its caller
/// may be gone by then): the Mobile app's navigator's.
BuildContext? _alertContext(ProviderContainer container) =>
    container.read(mobileNavigatorKeyProvider).currentContext;

/// Note [noteId] as the editor holds it (its title, text and base version),
/// else as last read; null when neither knows it.
Note? _noteOf(ProviderContainer container, String noteId) {
  final read = container
      .read(mobileSelectionProvider.notifier)
      .lastRead(noteId);
  final editor = container.read(editorControllerProvider.notifier);
  if (editor.activeNoteId != noteId) return read;
  final shown = container.read(editorControllerProvider);
  final version = shown.lastSavedVersion ?? read?.version;
  if (version == null) return read;
  return Note(
    id: noteId,
    title: shown.title,
    contentMd: shown.contentMd,
    frontmatter: read?.frontmatter ?? '{}',
    version: version,
    createdAt: read?.createdAt ?? 0,
    updatedAt: read?.updatedAt ?? 0,
    tags: read?.tags ?? const [],
    footerTags: read?.footerTags ?? const [],
  );
}

// ------------------------------------------------------------------ create

/// Creates a note titled [title] on the open vault's server (one
/// `addNote`) and returns its id. Throws what the server refused.
Future<String> _addNote(ProviderContainer container, String title) async {
  final access = container.read(vaultAccessProvider);
  if (access == null) throw MemexException('add failed: no vault is open');
  final id = await access.notes.addNote(title: title, contentMd: '');
  container.read(vaultRevisionProvider.notifier).state++;
  return id;
}

/// Creates a note titled [title] and opens it in the editor (A2.6 Create,
/// A2.5 Create): [fromList] shows it as the only note of the selected
/// tab's stack (the Notes list's "+"), else pushes it (a link followed).
/// Completes with false, having shown "Could not create note: `<message>`",
/// when the server refused it, and with false at once while another create
/// is in flight or writes are disabled.
Future<bool> mobileCreateNote(
  BuildContext context,
  String title, {
  required bool fromList,
}) async {
  final container = ProviderScope.containerOf(context, listen: false);
  if (_creating || container.read(mobileWritesBlockedProvider) != null) {
    return false;
  }
  _creating = true;
  final String id;
  try {
    id = await _addNote(container, title);
  } on Object catch (e) {
    final at = _alertContext(container);
    if (at != null && at.mounted) {
      await showMobileWriteError(at, 'Could not create note: ${_errorText(e)}');
    }
    return false;
  } finally {
    _creating = false;
  }
  container.read(mobileEditOnOpenProvider.notifier).state = id;
  final selection = container.read(mobileSelectionProvider.notifier);
  unawaited(fromList ? selection.openFromList(id) : selection.open(id));
  return true;
}

/// B3's read view with B6's create from an unresolved Wikilink (A2.5,
/// disabled while writes are, Req 44a), opening in the editor when it shows
/// a note just created ([mobileEditOnOpenProvider]).
class MobileActionsReadView extends ConsumerWidget {
  const MobileActionsReadView({super.key, required this.noteId});

  final String noteId;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final blocked = ref.watch(mobileWritesBlockedProvider);
    if (ref.watch(mobileEditOnOpenProvider) == noteId) {
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (!context.mounted) return;
        final pending = ref.read(mobileEditOnOpenProvider.notifier);
        if (pending.state != noteId) return;
        pending.state = null;
        MobileNoteController.maybeOf(context)?.edit();
      });
    }
    return ReadView(
      noteId: noteId,
      createEnabled: blocked == null,
      createDisabledHint: blocked,
      onCreateFromUnresolved: (title) =>
          unawaited(mobileCreateNote(context, title, fromList: false)),
    );
  }
}

// ------------------------------------------------------------------ rename

/// Shows the Rename alert for note [noteId] ("Rename note", its title
/// selected in the field, Cancel / Rename). Rename renames the note while
/// the alert stays up, then closes it; a refusal then shows "Could not
/// rename note: `<message>`".
Future<void> showMobileRename(BuildContext context, String noteId) async {
  final container = ProviderScope.containerOf(context, listen: false);
  if (container.read(mobileWritesBlockedProvider) != null) return;
  final current = _noteOf(container, noteId)?.title ?? '';
  final error = await _showAlert(
    context,
    (_) => _RenameAlert(
      current: current,
      onRename: (title) => _rename(container, noteId, title),
    ),
  );
  await _showRefusal(container, 'Could not rename note', error);
}

/// Renames note [noteId] to [title] from the editor's title field (A2.7)
/// the way the Rename alert does: one direct `updateNote`, never the
/// debounced text save, so a rename is never queued to send later (Req
/// 44a, L26). While writes are blocked it sends nothing. A refusal (the
/// server's, or no connection) shows "Could not rename note: `<message>`"
/// without waiting for it. Completes with the refusal's text, else null.
///
/// It also renames a note the person has left (the editor no longer holds
/// it: a title typed, then Back before the debounce ran out). It waits for
/// the save the leaving flushed, then renames the server's copy of the
/// note (one read, then the update), so the text and version are the ones
/// that save left. A left note whose save did not land (it is queued) is
/// not renamed: the refusal says the save failed first. With [vault] (the
/// vault the title was typed in) set, it sends nothing once another vault
/// is open.
Future<String?> mobileRenameNote(
  ProviderContainer container,
  String noteId,
  String title, {
  VaultRef? vault,
}) async {
  if (vault != null && container.read(currentVaultProvider) != vault) {
    return null;
  }
  final error =
      container.read(mobileWritesBlockedProvider) ??
      await _rename(container, noteId, title, readIfLeft: true);
  unawaited(_showRefusal(container, 'Could not rename note', error));
  return error;
}

/// Renames note [noteId] to [title]: sends the open note's pending save
/// first, then one `updateNote` with [title], the note's text and its
/// current version, renaming the Wikilinks to it (`noRenameLinks` false).
/// The editor then holds the renamed version. Completes with the refusal's
/// text (a stale version included), having changed nothing, else null.
///
/// [readIfLeft]: when the editor does not hold the note, wait for the
/// editor's saves into the vault to settle and rename the server's copy
/// (one read) instead of the copy last read; see [mobileRenameNote].
Future<String?> _rename(
  ProviderContainer container,
  String noteId,
  String title, {
  bool readIfLeft = false,
}) async {
  if (!_writing.add(noteId)) return null;
  try {
    final access = container.read(vaultAccessProvider);
    final vault = container.read(currentVaultProvider);
    final editor = container.read(editorControllerProvider.notifier);
    if (access == null) return null;
    if (editor.activeNoteId == noteId) {
      editor.flushPendingSave();
      if (vault != null) await editor.savesSettled(vault);
      final status = container.read(editorControllerProvider).status;
      if (editor.activeNoteId == noteId &&
          status != SaveStatus.clean &&
          status != SaveStatus.idle) {
        return saveFirstFailedMessage;
      }
    }
    final Note? note;
    if (readIfLeft && editor.activeNoteId != noteId) {
      // A note the person left: rename the server's copy once the save
      // the leaving flushed has landed, not the copy last read (its text
      // and version are older than that save's).
      if (vault != null) await editor.savesSettled(vault);
      if (container.read(currentVaultProvider) != vault) return null;
      if (vault is HostedVaultRef &&
          container
                  .read(pendingSaveQueueProvider.notifier)
                  .entryFor(vault, noteId) !=
              null) {
        return saveFirstFailedMessage;
      }
      note = await access.notes.getNote(noteId);
    } else {
      note = _noteOf(container, noteId);
    }
    if (note == null) return null;
    final result = await access.notes.updateNote(
      noteId: noteId,
      expectedVersion: note.version,
      title: title,
      contentMd: note.contentMd,
    );
    if (editor.activeNoteId == noteId) {
      // Text typed while the rename was in flight stays, on top of the
      // renamed version (the person may be back on a note left).
      final typed = container.read(editorControllerProvider).contentMd;
      editor.loadNote(
        Note(
          id: noteId,
          title: title,
          contentMd: note.contentMd,
          frontmatter: note.frontmatter,
          version: result.version,
          createdAt: note.createdAt,
          updatedAt: result.updatedAt,
          tags: note.tags,
          footerTags: note.footerTags,
        ),
      );
      if (typed != note.contentMd) editor.onContentChanged(typed);
    }
    container.read(vaultRevisionProvider.notifier).state++;
    return null;
  } on Object catch (e) {
    return _errorText(e);
  } finally {
    _writing.remove(noteId);
  }
}

/// The Rename alert (pack 263, no board): the A2.4 alert with a field
/// holding [current], selected. "Rename" is disabled while the field is
/// empty or unchanged. It runs [onRename] once, the alert staying up (and
/// not closing) until it completes, then closes with its result.
class _RenameAlert extends StatefulWidget {
  const _RenameAlert({required this.current, required this.onRename});

  final String current;
  final Future<String?> Function(String title) onRename;

  @override
  State<_RenameAlert> createState() => _RenameAlertState();
}

class _RenameAlertState extends State<_RenameAlert> {
  late final _text = TextEditingController(text: widget.current)
    ..selection = TextSelection(
      baseOffset: 0,
      extentOffset: widget.current.length,
    );

  /// Set by the first Rename: a second press does nothing.
  bool _busy = false;

  @override
  void initState() {
    super.initState();
    _text.addListener(_changed);
  }

  @override
  void dispose() {
    _text.dispose();
    super.dispose();
  }

  void _changed() => setState(() {});

  String get _title => _text.text.trim();

  bool get _canRename => _title.isNotEmpty && _title != widget.current;

  Future<void> _rename() async {
    if (_busy || !_canRename) return;
    setState(() => _busy = true);
    final error = await widget.onRename(_title);
    if (mounted) Navigator.of(context).pop(error);
  }

  @override
  Widget build(BuildContext context) => PopScope(
    canPop: !_busy,
    child: MobileAlert(
      title: 'Rename note',
      body: DecoratedBox(
        decoration: BoxDecoration(
          color: OmColors.surface1,
          borderRadius: BorderRadius.circular(8),
          border: Border.all(color: const Color(0xFFFFFCF0).withAlpha(31)),
        ),
        child: ConstrainedBox(
          constraints: const BoxConstraints(minHeight: 36),
          child: Padding(
            padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 8),
            child: TextSelectionTheme(
              data: TextSelectionThemeData(
                cursorColor: OmColors.accent,
                selectionColor: OmColors.selection,
              ),
              child: TextField(
                key: _renameFieldKey,
                controller: _text,
                autofocus: true,
                readOnly: _busy,
                maxLines: 1,
                textInputAction: TextInputAction.done,
                onSubmitted: (_) => unawaited(_rename()),
                style: OmType.sans(size: 17, height: 1.2),
                cursorColor: OmColors.accent,
                decoration: const InputDecoration.collapsed(hintText: null),
              ),
            ),
          ),
        ),
      ),
      actions: [
        MobileAlertAction(
          label: 'Cancel',
          onTap: () {
            if (!_busy) Navigator.of(context).pop();
          },
        ),
        MobileAlertAction(
          label: 'Rename',
          bold: true,
          onTap: _canRename ? () => unawaited(_rename()) : null,
        ),
      ],
    ),
  );
}

// ------------------------------------------------------------------ delete

/// Shows the delete confirm for note [noteId] (A2.4: "Delete `<title>`?" /
/// "Wikilinks to it stay as unresolved links.", Cancel / Delete). Delete
/// deletes the note while the confirm stays up, then closes it; a refusal
/// then shows "Could not delete note: `<message>`".
Future<void> confirmMobileDelete(BuildContext context, String noteId) async {
  final container = ProviderScope.containerOf(context, listen: false);
  if (container.read(mobileWritesBlockedProvider) != null) return;
  final title = _noteOf(container, noteId)?.title ?? '';
  final error = await _showAlert(
    context,
    (_) => _DeleteConfirm(
      title: title,
      onDelete: () => _delete(container, noteId),
    ),
  );
  await _showRefusal(container, 'Could not delete note', error);
}

/// Deletes note [noteId]: stores the pending save first (`flushThenWrite`,
/// D19), then one `deleteNote` on the note's current version (the one the
/// flushed save stored), then shows the tab's list. Completes with the
/// refusal's text (a stale version included), having deleted nothing and
/// kept the note open, else null; once the server deleted the note, an
/// error after that still closes it.
Future<String?> _delete(ProviderContainer container, String noteId) async {
  if (!_writing.add(noteId)) return null;
  try {
    final access = container.read(vaultAccessProvider);
    final note = _noteOf(container, noteId);
    if (access == null || note == null) return null;
    var deleted = false;
    try {
      await flushThenWrite(
        container,
        note: note,
        waitForSaves: true,
        write: () async {
          final version = _noteOf(container, noteId)?.version ?? note.version;
          await access.notes.deleteNote(
            noteId: noteId,
            expectedVersion: version,
          );
          deleted = true;
          return version;
        },
      );
    } on Object {
      // Once the server deleted the note, a failure after it (the read
      // `flushThenWrite` does after the write) changes nothing: the note
      // is gone, so it still closes.
      if (!deleted) rethrow;
    }
    final vault = container.read(currentVaultProvider);
    if (vault != null) {
      container.read(pendingSaveQueueProvider.notifier).remove(vault, noteId);
    }
    final selection = container.read(mobileSelectionProvider.notifier);
    await selection.showTabRoot(container.read(mobileSelectionProvider).tab);
    container.read(vaultRevisionProvider.notifier).state++;
    return null;
  } on Object catch (e) {
    return _errorText(e);
  } finally {
    _writing.remove(noteId);
  }
}

/// The delete confirm (A2.4). Delete runs [onDelete] once, the confirm
/// staying up (and not closing) until it completes, then closes with its
/// result.
class _DeleteConfirm extends StatefulWidget {
  const _DeleteConfirm({required this.title, required this.onDelete});

  final String title;
  final Future<String?> Function() onDelete;

  @override
  State<_DeleteConfirm> createState() => _DeleteConfirmState();
}

class _DeleteConfirmState extends State<_DeleteConfirm> {
  /// Set by the first Delete: a second press does nothing.
  bool _busy = false;

  Future<void> _delete() async {
    if (_busy) return;
    setState(() => _busy = true);
    final error = await widget.onDelete();
    if (mounted) Navigator.of(context).pop(error);
  }

  @override
  Widget build(BuildContext context) => PopScope(
    canPop: !_busy,
    child: MobileAlert(
      title: 'Delete ${widget.title}?',
      detail: 'Wikilinks to it stay as unresolved links.',
      actions: [
        MobileAlertAction(
          label: 'Cancel',
          onTap: () {
            if (!_busy) Navigator.of(context).pop();
          },
        ),
        MobileAlertAction(
          label: 'Delete',
          bold: true,
          danger: true,
          onTap: () => unawaited(_delete()),
        ),
      ],
    ),
  );
}

/// Shows the alert [builder] builds over [context]'s app; completes with
/// what it closed with (a refusal's text), null on Cancel.
Future<String?> _showAlert(BuildContext context, WidgetBuilder builder) =>
    showGeneralDialog<String>(
      context: context,
      barrierDismissible: true,
      barrierLabel: 'Cancel',
      barrierColor: _alertScrim,
      transitionDuration: const Duration(milliseconds: 150),
      pageBuilder: (context, _, _) => builder(context),
      transitionBuilder: (_, animation, _, child) =>
          FadeTransition(opacity: animation, child: child),
    );

/// Shows "[what]: [error]" in the refused-write alert, when [error] is
/// not null.
Future<void> _showRefusal(
  ProviderContainer container,
  String what,
  String? error,
) async {
  if (error == null) return;
  // A refusal can come while the tree is locked (the title field renames
  // from its dispose, and a blocked write refuses at once); push the alert
  // after the current frame's synchronous work.
  await Future<void>.value();
  final at = _alertContext(container);
  if (at != null && at.mounted) await showMobileWriteError(at, '$what: $error');
}
// ------------------------------------------------------------ write error

/// Shows the refused-write alert (pack 263 "Refused writes"): [text] as
/// its one title string (Key `mobile-write-error`) and "OK" (Key
/// `mobile-write-error-ok`).
Future<void> showMobileWriteError(BuildContext context, String text) =>
    showGeneralDialog<void>(
      context: context,
      barrierDismissible: false,
      barrierColor: _alertScrim,
      transitionDuration: const Duration(milliseconds: 150),
      pageBuilder: (context, _, _) => MobileAlert(
        title: text,
        titleKey: _writeErrorKey,
        actions: [
          MobileAlertAction(
            key: _writeErrorOkKey,
            label: 'OK',
            bold: true,
            onTap: () => Navigator.of(context).pop(),
          ),
        ],
      ),
      transitionBuilder: (_, animation, _, child) =>
          FadeTransition(opacity: animation, child: child),
    );

// ------------------------------------------------------------------- alert

/// One button of a [MobileAlert].
@immutable
class MobileAlertAction {
  const MobileAlertAction({
    required this.label,
    required this.onTap,
    this.bold = false,
    this.danger = false,
    this.key,
  });

  final String label;

  /// Null: disabled (`fg2`, a tap does nothing).
  final VoidCallback? onTap;

  /// Inter 600 (the action), else 400 (Cancel).
  final bool bold;

  /// `danger` (Delete), else `accent`.
  final bool danger;
  final Key? key;
}

/// The iOS alert (common.md, A2.4): `surface4`, r16, ring alpha 36, 280
/// wide and centred, [title] (Inter 600 17/1.29 `fg0`), then [detail]
/// (14/1.36 `fg1`) or [body], then a row of [actions] (46 high, alpha 20
/// separators). In the 200% layouts the actions stack. With
/// [pinActions], only the title and content scroll when the alert does not
/// fit (above the keyboard): the actions stay shown below them.
class MobileAlert extends StatelessWidget {
  const MobileAlert({
    super.key,
    required this.title,
    this.titleKey,
    this.detail,
    this.body,
    required this.actions,
    this.pinActions = false,
  });

  final String title;
  final Key? titleKey;
  final String? detail;
  final Widget? body;
  final List<MobileAlertAction> actions;
  final bool pinActions;

  @override
  Widget build(BuildContext context) {
    final separator = const Color(0xFFFFFCF0).withAlpha(20);
    final detail = this.detail;
    final body = this.body;
    final stacked = mobileLargeText(context);
    final buttons = [for (final a in actions) _AlertButton(action: a)];
    final content = <Widget>[
      Padding(
        padding: EdgeInsets.fromLTRB(
          16,
          20,
          16,
          detail != null
              ? 4
              : body != null
              ? 12
              : 18,
        ),
        child: Semantics(
          header: true,
          child: Text(
            title,
            key: titleKey,
            textAlign: TextAlign.center,
            style: OmType.sans(size: 17, height: 1.29, weight: FontWeight.w600),
          ),
        ),
      ),
      if (detail != null)
        Padding(
          padding: const EdgeInsets.fromLTRB(16, 0, 16, 18),
          child: Text(
            detail,
            textAlign: TextAlign.center,
            style: OmType.sans(size: 14, height: 1.36, color: OmColors.fg1),
          ),
        ),
      if (body != null)
        Padding(padding: const EdgeInsets.fromLTRB(16, 0, 16, 18), child: body),
    ];
    final buttonRows = <Widget>[
      Container(height: 1, color: separator),
      if (stacked)
        for (final (i, b) in buttons.indexed) ...[
          if (i > 0) Container(height: 1, color: separator),
          b,
        ]
      else
        IntrinsicHeight(
          child: Row(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              for (final (i, b) in buttons.indexed) ...[
                if (i > 0) Container(width: 1, color: separator),
                Expanded(child: b),
              ],
            ],
          ),
        ),
    ];
    return Center(
      child: Padding(
        padding: EdgeInsets.fromLTRB(
          16,
          16,
          16,
          16 + MediaQuery.viewInsetsOf(context).bottom,
        ),
        child: ConstrainedBox(
          constraints: const BoxConstraints(maxWidth: 280),
          child: Material(
            color: OmColors.surface4,
            shape: RoundedRectangleBorder(
              borderRadius: BorderRadius.circular(16),
              side: BorderSide(color: const Color(0xFFFFFCF0).withAlpha(36)),
            ),
            clipBehavior: Clip.antiAlias,
            child: pinActions
                ? Column(
                    mainAxisSize: MainAxisSize.min,
                    crossAxisAlignment: CrossAxisAlignment.stretch,
                    children: [
                      Flexible(
                        child: SingleChildScrollView(
                          child: Column(
                            mainAxisSize: MainAxisSize.min,
                            crossAxisAlignment: CrossAxisAlignment.stretch,
                            children: content,
                          ),
                        ),
                      ),
                      ...buttonRows,
                    ],
                  )
                : SingleChildScrollView(
                    child: Column(
                      mainAxisSize: MainAxisSize.min,
                      crossAxisAlignment: CrossAxisAlignment.stretch,
                      children: [...content, ...buttonRows],
                    ),
                  ),
          ),
        ),
      ),
    );
  }
}

/// One button of an alert: at least 46 high, Inter 17, 600 when bold,
/// `danger` or `accent`, `fg2` while disabled.
class _AlertButton extends StatelessWidget {
  const _AlertButton({required this.action});

  final MobileAlertAction action;

  @override
  Widget build(BuildContext context) {
    final onTap = action.onTap;
    final color = onTap == null
        ? OmColors.fg2
        : action.danger
        ? OmColors.danger
        : OmColors.accent;
    return Semantics(
      key: action.key,
      container: true,
      button: true,
      enabled: onTap == null ? false : null,
      label: action.label,
      excludeSemantics: true,
      onTap: onTap,
      child: GestureDetector(
        behavior: HitTestBehavior.opaque,
        onTap: onTap,
        child: ConstrainedBox(
          constraints: const BoxConstraints(minHeight: 46),
          child: Center(
            child: Padding(
              padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 6),
              child: Text(
                action.label,
                textAlign: TextAlign.center,
                style: OmType.sans(
                  size: 17,
                  height: 1.2,
                  weight: action.bold ? FontWeight.w600 : FontWeight.w400,
                  color: color,
                ),
              ),
            ),
          ),
        ),
      ),
    );
  }
}
