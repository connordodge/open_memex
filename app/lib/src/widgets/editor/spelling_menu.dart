// WI #438 (Spec #392 req 10, 11, 12, 21): the spelling menu a right click
// on a flagged range opens (and Check Document Now, E6 #439), and what its
// items do.
//
// Frozen for E6 (#439): [showSpellingMenu].
import 'dart:async';

import 'package:flutter/foundation.dart' show defaultTargetPlatform;
import 'package:material_ui/material_ui.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../editor/editor_rows.dart' show SegmentEdit, SegmentSelection;
import '../../editor/spell_issues.dart';
import '../../state/learned_words_seam.dart';
import '../../state/spell_check_controller.dart';
import '../../state/spell_session_state.dart';
import '../../state/spelling_service.dart';
import 'editor_context_menu.dart';
import 'segment_view.dart';
import 'spell_check_host.dart';
import 'spell_issue_scope.dart';
import 'spelling_learn_error.dart';
import 'table_menu_items.dart';

/// The most checker guesses a spelling issue's menu lists.
const spellingMenuMaxGuesses = 5;

/// The most corrections a grammar issue's menu lists.
const spellingMenuMaxCorrections = 3;

/// The keyboard-navigable spelling menu of one flagged range, at [anchor]
/// (global): [issueEntries], a divider (Key `spelling-menu-divider`), then
/// [tableEntries] (WI #332) and a separator when there are any, then
/// [clipboardEntries], drawn by the shared [EditorContextMenu] (WI #330)
/// with its keyboard, pointer and [onClose] contract. It takes the focus
/// once it is built; with nothing highlighted, Enter closes it as Esc does.
///
/// It is 180 to 320 px wide; a disabled item (a grammar description) wraps
/// to three lines, an enabled one stays on one.
class SpellingMenu extends StatelessWidget {
  const SpellingMenu({
    super.key,
    required this.anchor,
    required this.issueEntries,
    required this.clipboardEntries,
    required this.onClose,
    this.tableEntries = const [],
  });

  final Offset anchor;
  final List<EditorMenuItem> issueEntries;
  final List<EditorMenuItem> clipboardEntries;

  /// `Insert Table…` and, in a table cell, `Table ▸` (WI #332).
  final List<EditorMenuItem> tableEntries;
  final void Function(EditorMenuItem? chosen, {required bool restoreFocus})
  onClose;

  @override
  Widget build(BuildContext context) => EditorContextMenu(
    anchor: anchor,
    items: [
      ...issueEntries,
      if (issueEntries.isNotEmpty &&
          (tableEntries.isNotEmpty || clipboardEntries.isNotEmpty))
        const EditorMenuItem.separator(key: Key('spelling-menu-divider')),
      ...tableEntries,
      if (tableEntries.isNotEmpty && clipboardEntries.isNotEmpty)
        const EditorMenuItem.separator(),
      ...clipboardEntries,
    ],
    onClose: onClose,
    minWidth: 180,
    maxWidth: 320,
    disabledMaxLines: 3,
  );
}

// ------------------------------------------------------------- opening

/// The issue a context menu over [field]'s selection opens SpellingMenu
/// for (Spec #392 req 10), or null for the field's default menu.
///
/// An issue of the field (`SpellIssueRegistry.issuesFor`) qualifies when
/// the selection is a caret in it (its ends included) or equals its range;
/// a grammar issue also when the selection lies wholly inside its range
/// (ruling D55: its actions still act on the whole range). A spelling issue
/// wins over a grammar issue. Inside a live preview row, none does while
/// the segment selection spans past the row.
SpellIssue? spellingIssueAtSelection(EditableTextState field) {
  if (!field.mounted) return null;
  final context = field.context;
  return _issueAtSelection(
    context,
    field.widget.controller,
    context.findAncestorStateOfType<SegmentViewState>(),
  );
}

/// The issue a context menu over row [row]'s selection opens SpellingMenu
/// for, as [spellingIssueAtSelection] finds it for the row's field, without
/// needing that field (WI #128: a row whose text slot is a `RichText`).
/// Null past the last row or while [view] is unmounted.
SpellIssue? rowSpellingIssue(SegmentViewState view, int row) {
  final ctrl = view.rowController(row);
  if (!view.mounted || ctrl == null) return null;
  return _issueAtSelection(view.context, ctrl, view);
}

/// [spellingIssueAtSelection] for [ctrl]'s selection, the registry read
/// from [context], inside live preview segment [view] (null in Source
/// mode).
SpellIssue? _issueAtSelection(
  BuildContext context,
  TextEditingController ctrl,
  SegmentViewState? view,
) {
  final registry = context
      .getInheritedWidgetOfExactType<SpellIssueScope>()
      ?.registry;
  if (registry == null) return null;
  final selection = ctrl.selection;
  if (!selection.isValid) return null;
  if (view != null) {
    final base = view.rowTextStartOf(ctrl);
    if (base == null) return null;
    final segment = view.selection;
    if (segment.isValid &&
        !segment.isCollapsed &&
        (segment.start < base || segment.end > base + ctrl.text.length)) {
      return null;
    }
  }
  SpellIssue? found;
  for (final issue in registry.issuesFor(ctrl).value) {
    final end = issue.start + issue.length;
    final hit = selection.isCollapsed
        ? issue.start <= selection.baseOffset && selection.baseOffset <= end
        : (selection.start == issue.start && selection.end == end) ||
              (issue.kind == SpellIssueKind.grammar &&
                  issue.start <= selection.start &&
                  selection.end <= end);
    if (!hit) continue;
    if (issue.kind == SpellIssueKind.spelling) return issue;
    found ??= issue;
  }
  return found;
}

/// [TextSegmentField]'s context menu: SpellingMenu (opened just after this
/// frame, the field's own menu left empty) when [spellingIssueAtSelection]
/// finds an issue, else the field's own items
/// (`EditableTextState.contextMenuButtonItems`): on desktop platforms in
/// the shared editor context menu (WI #330), which leaves the focus in the
/// field, none without items; on touch platforms in the platform's
/// toolbar (`AdaptiveTextSelectionToolbar.editableText`). SpellingMenu and
/// the shared menu put the field's table items (`fieldTableMenuItems`, WI
/// #332) first.
Widget spellingAwareContextMenu(
  BuildContext context,
  EditableTextState editable,
) {
  final issue = spellingIssueAtSelection(editable);
  if (issue == null) {
    if (SystemContextMenu.isSupportedByField(editable)) {
      return SystemContextMenu.editableText(editableTextState: editable);
    }
    // Touch platforms keep their own toolbar (above the selection, with
    // touch-sized targets): the shared menu is the desktop editor's.
    if (!_desktop) {
      return AdaptiveTextSelectionToolbar.editableText(
        editableTextState: editable,
      );
    }
    final buttons = editable.contextMenuButtonItems;
    // The table items show with no clipboard item too (a caret in an empty
    // note with an empty clipboard: Spec #327 R11).
    final leading = fieldTableMenuItems(editable);
    if (buttons.isEmpty && leading.isEmpty) return const SizedBox.shrink();
    return editorButtonsMenu(
      context,
      anchor: editable.contextMenuAnchors.primaryAnchor,
      buttons: buttons,
      hide: editable.hideToolbar,
      leading: leading,
    );
  }
  final anchor = editable.contextMenuAnchors.primaryAnchor;
  WidgetsBinding.instance.addPostFrameCallback((_) {
    if (editable.mounted) {
      unawaited(showSpellingMenu(editable, issue: issue, anchor: anchor));
    }
  });
  return const SizedBox.shrink();
}

/// Whether this is a desktop platform (the shared editor context menu's).
bool get _desktop => switch (defaultTargetPlatform) {
  TargetPlatform.macOS ||
  TargetPlatform.linux ||
  TargetPlatform.windows => true,
  TargetPlatform.android ||
  TargetPlatform.fuchsia ||
  TargetPlatform.iOS => false,
};

/// Bumped by every [showSpellingMenu]: an older call still waiting for its
/// guesses then shows nothing.
int _opens = 0;

/// The menu shown, or null.
_MenuSession? _shown;

final _menus = ContextMenuController(onRemove: () => _shown?.removed());

/// Opens SpellingMenu for [issue], an issue the editor published for
/// [field] (field-local offsets), at global [anchor], in place of any other
/// context menu. A spelling issue lists the checker's guesses
/// (`SpellingService.guesses` on the field's text and the note's document
/// tag); a grammar issue its description and corrections. Copy and Cut are
/// offered while the field's selection is non-collapsed.
///
/// Completes with true once the menu shows; false when it doesn't: [field]
/// has no SpellCheckScope, [issue] is out of its text, or the field was
/// disposed, its text changed or another call started while the guesses
/// were asked for.
///
/// Closing it returns the focus to [field] (Esc, or an item's action)
/// with its selection as it was.
Future<bool> showSpellingMenu(
  EditableTextState field, {
  required SpellIssue issue,
  required Offset anchor,
}) async {
  if (!field.mounted) {
    ++_opens;
    return false;
  }
  return _openSpellingMenu(
    field.context,
    ctrl: field.widget.controller,
    focusNode: field.widget.focusNode,
    view: () => field.context.findAncestorStateOfType<SegmentViewState>(),
    field: () => field,
    issue: issue,
    anchor: anchor,
  );
}

/// [showSpellingMenu] for [issue], an issue the editor published for row
/// [row] of [view] (row-local offsets), without needing the row's field
/// (WI #128: a row whose text slot is a `RichText`). The menu hangs off
/// [view], so it outlives the row's text slot when the row swaps it for its
/// field; its actions act on the row through [view] and its focus node.
/// Closing it gives the focus back to the row's field, or makes the row the
/// active row again (`SegmentViewState.activateRow`) while it has none.
///
/// Completes with true once the menu shows; false as [showSpellingMenu]
/// does, and past the last row.
Future<bool> showRowSpellingMenu(
  SegmentViewState view,
  int row, {
  required SpellIssue issue,
  required Offset anchor,
}) async {
  final ctrl = view.rowController(row);
  final focusNode = view.rowFocusNode(row);
  if (!view.mounted || ctrl == null || focusNode == null) {
    ++_opens;
    return false;
  }
  return _openSpellingMenu(
    view.context,
    ctrl: ctrl,
    focusNode: focusNode,
    view: () => view,
    field: () => switch (view.rowIndexOf(ctrl)) {
      final i? when view.mounted => view.rowField(i),
      _ => null,
    },
    issue: issue,
    anchor: anchor,
    live: () => view.mounted && view.rowIndexOf(ctrl) != null,
  );
}

/// Opens SpellingMenu for [issue] of [ctrl] (see [showSpellingMenu]) from
/// [context], under the editor's spell check and issue scopes. When [live]
/// is given, the menu opens only if it still holds once the guesses arrive
/// (a row retired meanwhile gets no menu).
Future<bool> _openSpellingMenu(
  BuildContext context, {
  required TextEditingController ctrl,
  required FocusNode focusNode,
  required SegmentViewState? Function() view,
  required EditableTextState? Function() field,
  required SpellIssue issue,
  required Offset anchor,
  bool Function()? live,
}) async {
  final open = ++_opens;
  final checker = context
      .getInheritedWidgetOfExactType<SpellCheckScope>()
      ?.controller;
  final text = ctrl.text;
  final end = issue.start + issue.length;
  if (checker == null ||
      issue.start < 0 ||
      issue.length <= 0 ||
      end > text.length) {
    return false;
  }
  final container = ProviderScope.containerOf(context, listen: false);
  final noteId = checker.noteId;
  var guesses = const <String>[];
  if (issue.kind == SpellIssueKind.spelling) {
    final tag = await container.read(spellSessionProvider).documentTag(noteId);
    if (tag != null) {
      guesses = await container
          .read(spellingServiceProvider)
          .guesses(
            text: text,
            start: issue.start,
            length: issue.length,
            documentTag: tag,
          );
    }
  }
  if (open != _opens ||
      !context.mounted ||
      (live != null && !live()) ||
      ctrl.text != text) {
    return false;
  }
  final session = _MenuSession(
    checker: checker,
    container: container,
    field: field,
    ctrl: ctrl,
    focusNode: focusNode,
    view: view(),
    issue: issue,
    flagged: text.substring(issue.start, end),
    noteId: noteId,
  );
  final entries = session.issueEntries(guesses);
  final clipboard = session.clipboardEntries(
    collapsed: !ctrl.selection.isValid || ctrl.selection.isCollapsed,
  );
  final shownIn = session.view;
  final table = shownIn != null
      ? liveTableMenuItems(shownIn)
      : sourceTableMenuItems(context, ctrl);
  _shown?.removed();
  // A fresh overlay entry in [context]'s overlay: `show` would otherwise
  // rebuild the entry still marked shown in place, even when the overlay
  // holding it has gone.
  _menus.remove();
  _menus.show(
    context: context,
    contextMenuBuilder: (_) => SpellingMenu(
      // A fresh state (highlight, focus) for every menu, also when it
      // replaces one still shown.
      key: ObjectKey(session),
      anchor: anchor,
      issueEntries: entries,
      tableEntries: table,
      clipboardEntries: clipboard,
      onClose: session.close,
    ),
  );
  _shown = session;
  return true;
}

/// What one shown SpellingMenu acts on.
class _MenuSession {
  _MenuSession({
    required this.checker,
    required this.container,
    required this.field,
    required this.ctrl,
    required this.focusNode,
    required this.view,
    required this.issue,
    required this.flagged,
    required this.noteId,
  });

  final SpellCheckController checker;
  final ProviderContainer container;

  /// The field the menu acts on now, or null while it has none (a live
  /// preview row without a field, WI #128).
  final EditableTextState? Function() field;
  final TextEditingController ctrl;
  final FocusNode focusNode;

  /// The live preview segment holding the field, or null (Source mode).
  final SegmentViewState? view;
  final SpellIssue issue;

  /// The flagged text when the menu opened.
  final String flagged;
  final String noteId;

  bool _closed = false;

  /// Another context menu replaced this one.
  void removed() {
    _closed = true;
    if (identical(_shown, this)) _shown = null;
  }

  void close(EditorMenuItem? chosen, {required bool restoreFocus}) {
    if (_closed) return;
    if (restoreFocus) _restoreFocus();
    _menus.remove();
    removed();
    chosen?.onSelected?.call();
  }

  /// Gives the focus back to [field] with its selection as it was, and
  /// with the selection overlay its next context menu needs: the field
  /// dropped that overlay when the menu took the focus, and a right click
  /// on the unchanged selection would not rebuild it. Done as Flutter does
  /// for a right click on an unfocused field whose selection is already
  /// there (`userUpdateTextEditingValue` with the unchanged value). A live
  /// preview row with no field now becomes the active row again with the
  /// segment selection as it is (WI #128), which focuses it.
  void _restoreFocus() {
    final field = this.field();
    final view = this.view;
    final row = field == null && view != null && view.mounted
        ? view.rowIndexOf(ctrl)
        : null;
    if (field != null && field.mounted && !field.widget.focusNode.hasFocus) {
      field.userUpdateTextEditingValue(
        field.textEditingValue,
        SelectionChangedCause.toolbar,
      );
    } else if (row != null) {
      view!.activateRow(row, view.selection);
    } else {
      focusNode.requestFocus();
    }
  }

  List<EditorMenuItem> issueEntries(List<String> guesses) =>
      switch (issue.kind) {
        SpellIssueKind.spelling => [
          if (guesses.isEmpty)
            const EditorMenuItem(
              key: Key('editor-menu-no-guesses'),
              label: 'No Guesses Found',
              enabled: false,
            ),
          for (final (i, g) in guesses.take(spellingMenuMaxGuesses).indexed)
            EditorMenuItem(
              key: Key('editor-menu-guess-$i'),
              label: g,
              onSelected: () => _replace(g),
            ),
          EditorMenuItem(
            key: const Key('editor-menu-learn-spelling'),
            label: 'Learn Spelling',
            onSelected: _learn,
          ),
          EditorMenuItem(
            key: const Key('editor-menu-ignore-spelling'),
            label: 'Ignore Spelling',
            onSelected: () {
              if (_stillFlagged) {
                unawaited(checker.ignoreSpelling(issue, ctrl));
              }
            },
          ),
        ],
        SpellIssueKind.grammar => [
          if (issue.description case final description?)
            EditorMenuItem(
              key: const Key('editor-menu-grammar-description'),
              label: description,
              enabled: false,
            ),
          for (final (i, c)
              in issue.corrections.take(spellingMenuMaxCorrections).indexed)
            EditorMenuItem(
              key: Key('editor-menu-correction-$i'),
              label: c,
              onSelected: () => _replace(c),
            ),
          EditorMenuItem(
            key: const Key('editor-menu-ignore-grammar'),
            label: 'Ignore Grammar',
            onSelected: () {
              if (_stillFlagged) checker.ignoreGrammar(issue, ctrl);
            },
          ),
        ],
      };

  /// The field's text at the issue range is still [flagged]: Ignore and a
  /// replacement act on nothing once the text under the menu has changed.
  bool get _stillFlagged {
    final end = issue.start + issue.length;
    final text = ctrl.text;
    return end <= text.length && text.substring(issue.start, end) == flagged;
  }

  List<EditorMenuItem> clipboardEntries({required bool collapsed}) => [
    if (!collapsed) ...[
      EditorMenuItem(
        key: const Key('editor-menu-copy'),
        label: 'Copy',
        onSelected: () => _invoke(CopySelectionTextIntent.copy),
      ),
      EditorMenuItem(
        key: const Key('editor-menu-cut'),
        label: 'Cut',
        onSelected: () => _invoke(
          const CopySelectionTextIntent.cut(SelectionChangedCause.toolbar),
        ),
      ),
    ],
    EditorMenuItem(
      key: const Key('editor-menu-paste'),
      label: 'Paste',
      onSelected: () =>
          _invoke(const PasteTextIntent(SelectionChangedCause.toolbar)),
    ),
    EditorMenuItem(
      key: const Key('editor-menu-select-all'),
      label: 'Select All',
      onSelected: () =>
          _invoke(const SelectAllTextIntent(SelectionChangedCause.toolbar)),
    ),
  ];

  /// Runs [intent] as the field's own context menu item does.
  void _invoke(Intent intent) {
    final context = focusNode.context;
    if (context != null && context.mounted) {
      Actions.maybeInvoke(context, intent);
    }
  }

  /// Replaces the flagged range with [replacement] as one undoable edit
  /// through the editor's edit path (req 11): the segment's
  /// `SegmentViewState.applyEdit` in a live preview row, else the field's
  /// value (one step of its undo history). The caret goes after it. Nothing
  /// happens once the flagged text has changed.
  void _replace(String replacement) {
    final start = issue.start;
    final end = start + issue.length;
    final text = ctrl.text;
    if (!_stillFlagged) return;
    final view = this.view;
    if (view != null) {
      if (!view.mounted) return;
      final base = view.rowTextStartOf(ctrl);
      if (base == null) return;
      final at = base + start;
      final segment = view.text;
      if (at + issue.length > segment.length ||
          segment.substring(at, at + issue.length) != flagged) {
        return;
      }
      view.applyEdit(
        SegmentEdit(
          start: at,
          end: at + issue.length,
          replacement: replacement,
          selection: SegmentSelection.collapsed(at + replacement.length),
        ),
      );
      return;
    }
    ctrl.value = TextEditingValue(
      text: text.replaceRange(start, end, replacement),
      selection: TextSelection.collapsed(offset: start + replacement.length),
    );
  }

  /// Learn Spelling (req 12): `learnedWordsActionsProvider.learn`. A false
  /// answer shows `Could not learn "<word>".` above the editor body; a true
  /// one clears that error for the note.
  Future<void> _learn() async {
    final word = flagged;
    final learned = await container
        .read(learnedWordsActionsProvider)
        .learn(word);
    final error = container.read(spellingLearnErrorProvider.notifier);
    if (!learned) {
      error.state = (noteId: noteId, word: word);
    } else if (error.state?.noteId == noteId) {
      error.state = null;
    }
  }
}
