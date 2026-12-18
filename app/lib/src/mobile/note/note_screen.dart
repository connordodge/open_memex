import 'dart:async' show scheduleMicrotask;
import 'dart:math' show max, min;

import 'package:flutter/foundation.dart' show ValueListenable;
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:lucide_icons_flutter/lucide_icons.dart';
import 'package:material_ui/material_ui.dart';

import '../../state/mobile/editor_focus.dart';
import '../../state/mobile/mobile_map_chrome.dart';
import '../../theme/colors.dart';
import '../../theme/typography.dart';
import '../editor/mobile_editor.dart';
import '../mind_map/mobile_map_screen.dart';
import 'note_actions.dart';
import '../shell/mobile_banner.dart';
import '../shell/mobile_chrome.dart';

/// The read view slot of the note screen. B3 fills it with
/// `ReadView(noteId:)`, one line, in place; B6 wraps that read view
/// (`MobileActionsReadView`: create from an unresolved Wikilink).
typedef MobileReadViewSlot = Widget Function(String noteId);

/// The editor slot of the note screen. B4 fills it with
/// `MobileEditor(noteId:, onDone:)`, one line, in place. [onDone] leaves
/// edit for the read view.
typedef MobileEditorSlot = Widget Function(String noteId, VoidCallback onDone);

/// The note screen's read view slot.
final mobileReadViewSlotProvider = Provider<MobileReadViewSlot>(
  (ref) =>
      (noteId) => MobileActionsReadView(noteId: noteId),
);

/// The note screen's editor slot.
final mobileEditorSlotProvider = Provider<MobileEditorSlot>(
  (ref) =>
      (noteId, onDone) => MobileEditor(noteId: noteId, onDone: onDone),
);

/// One item of the note screen's "…" note menu (ruling Q1).
@immutable
class MobileNoteMenuItem {
  const MobileNoteMenuItem({
    required this.label,
    required this.icon,
    required this.onSelected,
    this.destructive = false,
    this.enabled = true,
    this.detail,
    this.key,
    this.onSelectedWithContext,
  });

  /// The item's sentence-case label.
  final String label;
  final IconData icon;
  final VoidCallback onSelected;

  /// Drawn in `danger` (delete, remove).
  final bool destructive;

  /// False: the row is drawn in `fg2` and a tap does nothing (D22).
  final bool enabled;

  /// A second line under the label (Inter 13/1.38 `fg2`), e.g. why the
  /// item is disabled; null: none (D22).
  final String? detail;

  /// The row's Key (D22).
  final Key? key;

  /// Called instead of [onSelected], once the menu has closed, with the
  /// "…" button's context and the note screen's controller (D22). Null:
  /// [onSelected] is called.
  final void Function(BuildContext context, MobileNoteController controller)?
  onSelectedWithContext;
}

/// The "…" note-menu slot of note [noteId]. B6 fills it, one line, in
/// place. Empty: the nav bar has no "…" button (Q16: daily notes, Today
/// included).
final mobileNoteMenuProvider =
    Provider.family<List<MobileNoteMenuItem>, String>(
      (ref, noteId) => mobileNoteMenuItems(ref, noteId),
    );

/// Whether a note screen shows its read view or its editor. The shell keeps
/// one per stack entry, so the mode survives the note screen moving
/// between the iPhone stack and the iPad's right column, whose "Edit" and
/// "Done" sit in the top bar.
class MobileNoteController extends ChangeNotifier {
  bool _editing = false;
  final _collapsedTitle = ValueNotifier<String?>(null);

  /// True while the editor slot is shown.
  bool get editing => _editing;

  /// The note title the one-column nav bar shows centred (pack 258
  /// "Collapsed title", A2.2) while the read view's own title has scrolled
  /// out of view; null while it is in view and while editing.
  ValueListenable<String?> get collapsedTitle => _collapsedTitle;

  /// The read view reports [title] once its title has scrolled out of
  /// view, null once it is back. Ignored while editing.
  void showCollapsedTitle(String? title) {
    if (_editing) return;
    _collapsedTitle.value = title;
  }

  /// Shows the editor slot. [caret] (an offset in the person section) and
  /// [lineTop] (the global y of the tapped line's top) come from a read view
  /// tap (WI #309, D15): the editor opens with the caret there and that
  /// line's top at [lineTop]. Null: the caret at the end of the text.
  void edit({int? caret, double? lineTop}) {
    if (_editing) return;
    _editing = true;
    _caret = caret == null ? null : (caret: caret, lineTop: lineTop);
    _collapsedTitle.value = null;
    notifyListeners();
  }

  /// The caret and line top of the last [edit] call, until the editor
  /// takes them.
  MobileEditCaret? _caret;

  /// The caret and line top the last [edit] call gave, once: the editor
  /// takes them when it opens, and a later call returns null (WI #309,
  /// D15). Null: [edit] gave no caret (the caret at the end of the text).
  MobileEditCaret? takeCaret() {
    final caret = _caret;
    _caret = null;
    return caret;
  }

  /// Shows the read view slot.
  void done() {
    _caret = null;
    if (!_editing) return;
    _editing = false;
    notifyListeners();
  }

  /// A map note's view (WI #372, R67): true while Text view shows, false
  /// (the default) while Map view does. Kept here, per stack entry, so it
  /// survives the note screen moving between the iPhone stack and the iPad's
  /// right column.
  bool get mapText => _mapText;
  bool _mapText = false;

  /// Shows a map note's Text view (the editor slot, in place).
  void showMapText() {
    if (_mapText) return;
    _mapText = true;
    notifyListeners();
  }

  /// Shows a map note's Map view.
  void showMap() {
    if (!_mapText) return;
    _mapText = false;
    notifyListeners();
  }

  /// The release of the map's controller retain this stack entry holds
  /// (R50, D11): the map's undo history lives while the entry does.
  void Function()? _mapRelease;
  bool _disposed = false;

  /// Holds [retain]'s retain once for this entry's life; released when the
  /// shell disposes this controller (the entry left every stack).
  void holdMap(void Function() Function() retain) {
    if (_mapRelease != null || _disposed) return;
    _mapRelease = retain();
  }

  @override
  void dispose() {
    _disposed = true;
    final release = _mapRelease;
    _mapRelease = null;
    // Never inside the widget tree's build or finalize: after it.
    if (release != null) scheduleMicrotask(release);
    _collapsedTitle.dispose();
    super.dispose();
  }

  /// The controller of the note screen around [context], or null outside
  /// one. Slot content enters edit through it: the read view's body tap
  /// (`mobile-read-body`, tap = Edit, pack 260) calls
  /// `MobileNoteController.maybeOf(context)?.edit()`, which is also the way
  /// into the editor in the 200% layouts, where "Edit" is hidden (A7.2).
  static MobileNoteController? maybeOf(BuildContext context) => context
      .dependOnInheritedWidgetOfExactType<_MobileNoteScope>()
      ?.controller;

  /// [maybeOf] without making [context] depend on the note screen, so a
  /// State can read it from `initState` (the editor takes its caret there).
  static MobileNoteController? readOf(BuildContext context) =>
      context.getInheritedWidgetOfExactType<_MobileNoteScope>()?.controller;

  /// The controller of the note screen last built for note [noteId], or
  /// null: the map ⋯ menu's `Edit as text` (#374), whose button sits in
  /// the nav bar, outside the screen's scope.
  static MobileNoteController? liveOf(String noteId) =>
      _liveControllers[noteId];
}

/// A caret offset in the person section and the global y the top of its
/// line had in the read view (null: none), given by
/// [MobileNoteController.edit] (WI #309, D15).
typedef MobileEditCaret = ({int caret, double? lineTop});

/// Gives a note screen's slot content its [MobileNoteController].
class _MobileNoteScope extends InheritedWidget {
  const _MobileNoteScope({required this.controller, required super.child});

  final MobileNoteController controller;

  @override
  bool updateShouldNotify(_MobileNoteScope oldWidget) =>
      controller != oldWidget.controller;
}

/// Leaves edit for the read view, saving at once first (Req 41: text
/// saves on Done; [mobileSaveNow]).
void mobileLeaveEdit(WidgetRef ref, MobileNoteController controller) {
  mobileSaveNow(ref);
  controller.done();
}

/// A note in a tab's stack (iPhone) or the iPad's right column: the read
/// view slot for [noteId], or the editor slot while [controller] edits.
///
/// With [showNavBar] (one column) it draws its nav bar: back to
/// [backLabel] when [onBack] is given, search, "Edit" (or "Done" while
/// editing) and "…" when the note menu slot has items. With [showBanner]
/// the hosted banner sits under the nav bar. The slot content keeps its
/// State whichever of these the note screen draws.
class NoteScreen extends ConsumerStatefulWidget {
  const NoteScreen({
    super.key,
    required this.noteId,
    required this.controller,
    this.backLabel,
    this.onBack,
    this.showNavBar = true,
    this.showBanner = true,
  });

  final String noteId;
  final MobileNoteController controller;

  /// The back button's label: the previous screen's title.
  final String? backLabel;

  /// Pops this note; null: no back button.
  final VoidCallback? onBack;
  final bool showNavBar;
  final bool showBanner;

  @override
  ConsumerState<NoteScreen> createState() => _NoteScreenState();
}

class _NoteScreenState extends ConsumerState<NoteScreen> {
  /// Keeps the slot content's State when the nav bar or banner come and go.
  final _bodyKey = GlobalKey(debugLabel: 'mobile-note-body');

  @override
  void initState() {
    super.initState();
    _liveControllers[widget.noteId] = widget.controller;
  }

  @override
  void didUpdateWidget(NoteScreen old) {
    super.didUpdateWidget(old);
    if (identical(_liveControllers[old.noteId], old.controller)) {
      _liveControllers.remove(old.noteId);
    }
    _liveControllers[widget.noteId] = widget.controller;
  }

  @override
  void dispose() {
    if (identical(_liveControllers[widget.noteId], widget.controller)) {
      _liveControllers.remove(widget.noteId);
    }
    super.dispose();
  }

  void _leaveEdit() => mobileLeaveEdit(ref, widget.controller);

  /// Back on a map note: Text view returns to Map view (R67), Map view pops.
  void _mapBack() {
    if (widget.controller.mapText) {
      widget.controller.showMap();
    } else {
      widget.onBack?.call();
    }
  }

  /// A map note (WI #372, TD14): its nav bar (back, `Map | Text`, `⋯`) and
  /// the map screen in place of the read view and the editor.
  Widget _mapScreen() => Column(
    crossAxisAlignment: CrossAxisAlignment.stretch,
    children: [
      if (widget.showNavBar)
        MobileNavBar(
          children: [
            Expanded(
              child: Align(
                alignment: Alignment.centerLeft,
                child: widget.onBack == null
                    ? const SizedBox.shrink()
                    : MobileBackButton(
                        label: widget.backLabel,
                        onTap: _mapBack,
                      ),
              ),
            ),
            ...mobileMapNavActions(widget.noteId, widget.controller),
          ],
        ),
      if (widget.showBanner) const MobileHostedBanner(),
      Expanded(
        child: KeyedSubtree(
          key: _mapKey,
          child: _MobileNoteScope(
            controller: widget.controller,
            child: MobileMapScreen(
              noteId: widget.noteId,
              controller: widget.controller,
            ),
          ),
        ),
      ),
    ],
  );

  /// Keeps the map screen's State when the nav bar or banner come and go.
  final _mapKey = GlobalKey(debugLabel: 'mobile-map-body');

  @override
  Widget build(BuildContext context) {
    if (ref.watch(mobileNoteIsMapProvider(widget.noteId))) return _mapScreen();
    final onBack = widget.onBack;
    final readView = ref.watch(mobileReadViewSlotProvider);
    final editor = ref.watch(mobileEditorSlotProvider);
    final body = KeyedSubtree(
      key: _bodyKey,
      child: _MobileNoteScope(
        controller: widget.controller,
        child: Align(
          alignment: Alignment.topCenter,
          child: ConstrainedBox(
            constraints: const BoxConstraints(maxWidth: 640),
            child: DefaultTextStyle(
              style: mobileBodyStyle(),
              child: ListenableBuilder(
                listenable: widget.controller,
                builder: (context, _) => widget.controller.editing
                    ? editor(widget.noteId, _leaveEdit)
                    : readView(widget.noteId),
              ),
            ),
          ),
        ),
      ),
    );
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        if (widget.showNavBar)
          MobileNavBar(
            children: [
              Expanded(
                child: ValueListenableBuilder<String?>(
                  valueListenable: widget.controller.collapsedTitle,
                  builder: (context, title, _) => CustomMultiChildLayout(
                    delegate: _NoteNavLayout(),
                    children: [
                      LayoutId(
                        id: _NoteNavSlot.back,
                        child: Align(
                          alignment: Alignment.centerLeft,
                          child: onBack == null
                              ? const SizedBox.shrink()
                              : MobileBackButton(
                                  label: widget.backLabel,
                                  onTap: onBack,
                                ),
                        ),
                      ),
                      if (title != null)
                        LayoutId(
                          id: _NoteNavSlot.title,
                          child: NoteNavTitle(title: title),
                        ),
                      LayoutId(
                        id: _NoteNavSlot.actions,
                        child: Row(
                          mainAxisSize: MainAxisSize.min,
                          children: [
                            const MobileSearchButton(),
                            NoteEditButton(controller: widget.controller),
                            NoteMoreButton(
                              noteId: widget.noteId,
                              controller: widget.controller,
                            ),
                          ],
                        ),
                      ),
                    ],
                  ),
                ),
              ),
            ],
          ),
        if (widget.showBanner) const MobileHostedBanner(),
        Expanded(child: body),
      ],
    );
  }
}

enum _NoteNavSlot { back, title, actions }

/// Lays out a note screen's nav bar: the actions (search, "Edit", "…") at
/// the right, the collapsed title (when shown) centred, or as near the
/// centre as the actions leave room for, and the back button in the space
/// left of it. With no title the back button gets all the space left of
/// the actions.
class _NoteNavLayout extends MultiChildLayoutDelegate {
  /// The space between the title and the controls beside it.
  static const _gap = 8.0;

  @override
  void performLayout(Size size) {
    final actions = layoutChild(
      _NoteNavSlot.actions,
      BoxConstraints.loose(size),
    );
    final actionsLeft = max(0.0, size.width - actions.width);
    positionChild(
      _NoteNavSlot.actions,
      Offset(actionsLeft, (size.height - actions.height) / 2),
    );
    var backWidth = actionsLeft;
    if (hasChild(_NoteNavSlot.title)) {
      // The back button keeps at least its square chevron target.
      final minBack = size.height + _gap;
      final title = layoutChild(
        _NoteNavSlot.title,
        BoxConstraints(
          maxWidth: max(0.0, actionsLeft - _gap - minBack),
          maxHeight: size.height,
        ),
      );
      final left = min(
        max((size.width - title.width) / 2, minBack),
        max(minBack, actionsLeft - _gap - title.width),
      );
      positionChild(
        _NoteNavSlot.title,
        Offset(left, (size.height - title.height) / 2),
      );
      backWidth = max(0.0, left - _gap);
    }
    layoutChild(
      _NoteNavSlot.back,
      BoxConstraints.tightFor(width: backWidth, height: size.height),
    );
    positionChild(_NoteNavSlot.back, Offset.zero);
  }

  @override
  bool shouldRelayout(_NoteNavLayout oldDelegate) => false;
}

/// The collapsed title of a scrolled note (Key `mobile-nav-title`, pack
/// 258): [title] in Inter Tight 600 17 `fg0`, one line, ellipsized.
class NoteNavTitle extends StatelessWidget {
  const NoteNavTitle({super.key, required this.title});

  final String title;

  @override
  Widget build(BuildContext context) => Semantics(
    key: const Key('mobile-nav-title'),
    header: true,
    child: Text(
      title,
      maxLines: 1,
      overflow: TextOverflow.ellipsis,
      textAlign: TextAlign.center,
      style: OmType.sans(
        size: 17,
        height: 1.2,
        weight: FontWeight.w600,
        color: OmColors.fg0,
      ),
    ),
  );
}

/// The back button (Key `mobile-nav-back`): `chevronLeft` 22 and [label]
/// in `accent`; the chevron only in the 200% layouts (A7.2) or with no
/// label. VoiceOver "Back".
class MobileBackButton extends StatelessWidget {
  const MobileBackButton({super.key, required this.label, required this.onTap});

  final String? label;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final large = mobileLargeText(context);
    final text = large ? null : label;
    return Semantics(
      key: const Key('mobile-nav-back'),
      container: true,
      button: true,
      label: 'Back',
      excludeSemantics: true,
      onTap: onTap,
      child: GestureDetector(
        behavior: HitTestBehavior.opaque,
        onTap: onTap,
        child: ConstrainedBox(
          constraints: BoxConstraints(
            minWidth: mobileNavBarHeight(context),
            minHeight: mobileNavBarHeight(context),
          ),
          child: Padding(
            padding: const EdgeInsets.symmetric(horizontal: 6),
            child: Row(
              mainAxisSize: MainAxisSize.min,
              children: [
                Icon(
                  LucideIcons.chevronLeft,
                  size: large ? 28 : 22,
                  color: OmColors.accent,
                ),
                if (text != null)
                  Flexible(
                    child: Text(
                      text,
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: mobileNavTextStyle(),
                    ),
                  ),
              ],
            ),
          ),
        ),
      ),
    );
  }
}

/// "Edit" (read view) or "Done" (editor, Key `mobile-editor-done`) for the
/// note [controller] shows. "Edit" is hidden in the 200% layouts (A7.2),
/// where the read view's body tap enters edit
/// ([MobileNoteController.maybeOf]); "Done" never is, but while the
/// editor's keyboard row shows ([mobileKeyboardRowShown], ruling D9) it is
/// the row's instead (pack 261).
class NoteEditButton extends ConsumerWidget {
  const NoteEditButton({super.key, required this.controller});

  final MobileNoteController controller;

  @override
  Widget build(BuildContext context, WidgetRef ref) => ListenableBuilder(
    listenable: controller,
    builder: (context, _) {
      if (controller.editing) {
        if (mobileKeyboardRowShown(
          active: true,
          bottomInset: MediaQuery.viewInsetsOf(context).bottom,
          editorFocused: ref.watch(mobileFocusedEditorProvider) != null,
        )) {
          return const SizedBox.shrink();
        }
        return MobileNavTextButton(
          key: mobileDoneKey,
          label: 'Done',
          bold: true,
          onTap: () => mobileLeaveEdit(ref, controller),
        );
      }
      if (mobileLargeText(context)) return const SizedBox.shrink();
      return MobileNavTextButton(label: 'Edit', onTap: controller.edit);
    },
  );
}

/// The controller of the note screen last built for each note id: the
/// iPad top bar's "…" ([NoteMoreButton] with no controller) uses it (D22).
final Map<String, MobileNoteController> _liveControllers = {};

/// The "…" button (Key `mobile-nav-more`, VoiceOver "More") of note
/// [noteId]: absent while the note menu slot has no item for it (Q16),
/// else it opens the menu listing them. A chosen item's
/// `onSelectedWithContext` gets [controller] (D22), or, when null, that of
/// the note screen showing [noteId].
class NoteMoreButton extends ConsumerStatefulWidget {
  const NoteMoreButton({super.key, required this.noteId, this.controller});

  final String noteId;
  final MobileNoteController? controller;

  @override
  ConsumerState<NoteMoreButton> createState() => _NoteMoreButtonState();
}

class _NoteMoreButtonState extends ConsumerState<NoteMoreButton> {
  bool _open = false;

  Future<void> _openMenu(List<MobileNoteMenuItem> items) async {
    if (_open) return;
    final box = context.findRenderObject() as RenderBox?;
    if (box == null || !box.hasSize) return;
    final anchor = box.localToGlobal(Offset.zero) & box.size;
    setState(() => _open = true);
    final chosen = await showGeneralDialog<MobileNoteMenuItem>(
      context: context,
      barrierDismissible: true,
      barrierLabel: 'Close menu',
      barrierColor: const Color(0x59000000),
      transitionDuration: const Duration(milliseconds: 150),
      pageBuilder: (context, _, _) => _NoteMenu(anchor: anchor, items: items),
      transitionBuilder: (_, animation, _, child) =>
          FadeTransition(opacity: animation, child: child),
    );
    if (mounted) setState(() => _open = false);
    if (chosen == null) return;
    final withContext = chosen.onSelectedWithContext;
    final controller = widget.controller ?? _liveControllers[widget.noteId];
    if (withContext != null && controller != null && mounted) {
      withContext(context, controller);
    } else {
      chosen.onSelected();
    }
  }

  @override
  Widget build(BuildContext context) {
    final items = ref.watch(mobileNoteMenuProvider(widget.noteId));
    if (items.isEmpty) return const SizedBox.shrink();
    return MobileIconButton(
      key: const Key('mobile-nav-more'),
      icon: LucideIcons.ellipsis,
      label: 'More',
      background: _open ? OmColors.surface4 : null,
      onTap: () => _openMenu(items),
    );
  }
}

/// The note menu (A2.3): a `surface4` card under the "…" button, one row
/// per item. A row closes the menu with its item.
class _NoteMenu extends StatelessWidget {
  const _NoteMenu({required this.anchor, required this.items});

  final Rect anchor;
  final List<MobileNoteMenuItem> items;

  @override
  Widget build(BuildContext context) {
    final window = MediaQuery.sizeOf(context);
    return Stack(
      children: [
        Positioned(
          top: anchor.bottom + 4,
          right: 8,
          child: ConstrainedBox(
            constraints: BoxConstraints(
              minWidth: 220,
              maxWidth: 280,
              maxHeight: window.height - anchor.bottom - 12,
            ),
            child: Material(
              key: const Key('mobile-note-menu'),
              color: OmColors.surface4,
              shape: RoundedRectangleBorder(
                borderRadius: BorderRadius.circular(14),
                side: BorderSide(color: OmColors.line3),
              ),
              shadowColor: OmColors.menuShadow,
              elevation: 18,
              clipBehavior: Clip.antiAlias,
              child: SingleChildScrollView(
                child: Column(
                  mainAxisSize: MainAxisSize.min,
                  crossAxisAlignment: CrossAxisAlignment.stretch,
                  children: [
                    for (final (i, item) in items.indexed) ...[
                      if (i > 0) Divider(height: 1, color: OmColors.line1),
                      _NoteMenuRow(item: item),
                    ],
                  ],
                ),
              ),
            ),
          ),
        ),
      ],
    );
  }
}

class _NoteMenuRow extends StatelessWidget {
  const _NoteMenuRow({required this.item});

  final MobileNoteMenuItem item;

  @override
  Widget build(BuildContext context) {
    final enabled = item.enabled;
    final ink = !enabled
        ? OmColors.fg2
        : item.destructive
        ? OmColors.danger
        : OmColors.fg0;
    final detail = item.detail;
    final VoidCallback? choose = enabled
        ? () => Navigator.of(context).pop(item)
        : null;
    return Semantics(
      key: item.key,
      container: true,
      button: true,
      // Only a disabled row carries the flag (D22).
      enabled: enabled ? null : false,
      label: item.label,
      hint: detail,
      excludeSemantics: true,
      onTap: choose,
      child: GestureDetector(
        behavior: HitTestBehavior.opaque,
        onTap: choose,
        child: ConstrainedBox(
          constraints: const BoxConstraints(minHeight: 48),
          child: Padding(
            padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 8),
            child: Row(
              children: [
                Expanded(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    mainAxisSize: MainAxisSize.min,
                    children: [
                      Text(
                        item.label,
                        style: OmType.sans(size: 17, height: 1.29, color: ink),
                      ),
                      if (detail != null)
                        Text(
                          detail,
                          style: OmType.sans(
                            size: 13,
                            height: 1.38,
                            color: OmColors.fg2,
                          ),
                        ),
                    ],
                  ),
                ),
                const SizedBox(width: 12),
                Icon(item.icon, size: 22, color: ink),
              ],
            ),
          ),
        ),
      ),
    );
  }
}
