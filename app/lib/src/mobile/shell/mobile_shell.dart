import 'dart:async';

import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:lucide_icons_flutter/lucide_icons.dart';
import 'package:material_ui/material_ui.dart';

import '../../state/app_lifecycle.dart';
import '../../state/editor_controller.dart';
import '../../state/hosted_connection_state.dart';
import '../../state/mobile/editor_focus.dart';
import '../../state/mobile/mobile_map_chrome.dart';
import '../../state/mobile/mobile_selection.dart';
import '../../state/revision_poller.dart';
import '../../state/tabs_state.dart' show VirtualTodayTab;
import '../../state/vault_state.dart';
import '../../theme/colors.dart';
import '../mind_map/mobile_map_screen.dart';
import '../note/note_screen.dart';
import 'mobile_banner.dart';
import 'mobile_chrome.dart';
import 'mobile_slots.dart';
import 'mobile_tab_bar.dart';

/// The list column's width on iPad (A5.1): 359 plus a 1 pt divider.
const mobileListColumnWidth = 360.0;

/// The iPad top bar's height (A5.1).
const mobileTopBarHeight = 54.0;

/// The Mobile app shell (option A, Req 22, 24, 25): six tabs, one push
/// stack each ([mobileSelectionProvider]).
///
/// - Below a window width of 700 (iPhone, iPad Split View): one column.
///   The selected tab's top note screen, or its root (nav bar, the large
///   title of a list tab, the root slot), over the bottom tab bar.
/// - From 700: two columns (A5.1). A top bar (sidebar toggle, vault chip,
///   the tab pill, search and the note's "Edit" and "…"), the selected
///   tab's root in the list column (Key `mobile-list-column`, 360 wide) and
///   the top of its stack in the note column (Key `mobile-note-column`).
///   Today has no list: its root (centred at 640 wide), or the top of its
///   stack, fills the note column.
///
/// The layouts switch live. Every root and note screen keeps its State
/// across a switch (GlobalKeys), so an open editor keeps its text and
/// caret and nothing loads again.
///
/// While the app is resumed it watches `revisionPollerProvider` (D15), so
/// polling stops on `inactive` or `paused`.
class MobileShell extends ConsumerStatefulWidget {
  const MobileShell({super.key});

  @override
  ConsumerState<MobileShell> createState() => _MobileShellState();
}

class _MobileShellState extends ConsumerState<MobileShell> {
  final Map<MobileTab, GlobalKey> _rootKeys = {
    for (final tab in MobileTab.values)
      tab: GlobalKey(debugLabel: 'mobile-root-${tab.name}'),
  };
  final Map<int, GlobalKey> _noteKeys = {};
  final Map<int, MobileNoteController> _noteControllers = {};

  /// The tabs shown so far: their roots stay built (a list keeps its
  /// scroll), the others are built when first selected.
  final Set<MobileTab> _visited = {};

  /// The iPad's list column is hidden by its sidebar toggle.
  bool _listHidden = false;

  @override
  void dispose() {
    for (final c in _noteControllers.values) {
      c.dispose();
    }
    super.dispose();
  }

  /// Forgets the keys and controllers of entries no longer on any stack.
  void _prune(MobileSelectionState selection) {
    final live = {
      for (final stack in selection.stacks.values)
        for (final e in stack) e.id,
    };
    _noteKeys.removeWhere((id, _) => !live.contains(id));
    final gone = [
      for (final id in _noteControllers.keys)
        if (!live.contains(id)) id,
    ];
    for (final id in gone) {
      final controller = _noteControllers.remove(id)!;
      // Still listened to by the outgoing note screen until this frame ends.
      WidgetsBinding.instance.addPostFrameCallback((_) => controller.dispose());
    }
  }

  GlobalKey _noteKey(MobileStackEntry entry) => _noteKeys.putIfAbsent(
    entry.id,
    () => GlobalKey(debugLabel: 'mobile-note-${entry.id}'),
  );

  MobileNoteController _controller(MobileStackEntry entry) =>
      _noteControllers.putIfAbsent(entry.id, MobileNoteController.new);

  MobileSelection get _selection => ref.read(mobileSelectionProvider.notifier);

  /// The root of [tab]: its slot, keyed so it keeps its State wherever the
  /// layout puts it.
  Widget _rootContent(MobileTab tab) => KeyedSubtree(
    key: _rootKeys[tab],
    child: DefaultTextStyle(
      style: mobileBodyStyle(),
      child: _RootSlot(tab: tab),
    ),
  );

  /// The note screen of [entry], the top of [tab]'s stack.
  Widget _noteScreen(
    MobileSelectionState selection,
    MobileStackEntry entry, {
    required bool twoColumns,
  }) {
    final stack = selection.stackOf(selection.tab);
    final below = stack.length > 1 ? stack[stack.length - 2] : null;
    return NoteScreen(
      key: _noteKey(entry),
      noteId: entry.noteId,
      controller: _controller(entry),
      backLabel: below?.title ?? mobileTabLabel(selection.tab),
      onBack: () => unawaited(_selection.pop()),
      showNavBar: !twoColumns,
      showBanner: !twoColumns,
    );
  }

  @override
  Widget build(BuildContext context) {
    final selection = ref.watch(mobileSelectionProvider);
    _visited.add(selection.tab);
    _prune(selection);
    final twoColumns =
        MediaQuery.sizeOf(context).width >= mobileTwoColumnMinWidth;
    final padding = MediaQuery.paddingOf(context);
    return _ShellListeners(
      child: Material(
        color: OmColors.surface1,
        child: Padding(
          padding: EdgeInsets.only(
            top: padding.top,
            left: padding.left,
            right: padding.right,
          ),
          child: MediaQuery.removePadding(
            context: context,
            removeTop: true,
            removeLeft: true,
            removeRight: true,
            child: twoColumns
                ? _twoColumns(context, selection)
                : _oneColumn(context, selection),
          ),
        ),
      ),
    );
  }

  Widget _oneColumn(BuildContext context, MobileSelectionState selection) {
    final top = selection.top;
    // The tab bar hides while the keyboard row shows (ruling D9).
    final keyboardRow = mobileKeyboardRowShown(
      active: true,
      bottomInset: MediaQuery.viewInsetsOf(context).bottom,
      editorFocused: ref.watch(mobileFocusedEditorProvider) != null,
    );
    return Column(
      children: [
        Expanded(
          child: Stack(
            children: [
              for (final tab in MobileTab.values)
                if (_visited.contains(tab))
                  _shownWhen(
                    tab == selection.tab && top == null,
                    _RootPage(
                      tab: tab,
                      showBanner: tab == selection.tab && top == null,
                      child: _rootContent(tab),
                    ),
                  ),
              if (top != null)
                Positioned.fill(
                  child: _noteScreen(selection, top, twoColumns: false),
                ),
            ],
          ),
        ),
        // It also hides while a map node is selected or dragged (#372, #375).
        if (!keyboardRow && !ref.watch(mobileMapTabBarHiddenProvider))
          const MobileTabBar(),
      ],
    );
  }

  Widget _twoColumns(BuildContext context, MobileSelectionState selection) {
    final tab = selection.tab;
    final top = selection.top;
    final today = tab == MobileTab.today;
    final listShown = !today && !_listHidden;
    final Widget note;
    if (top != null) {
      note = _noteScreen(selection, top, twoColumns: true);
    } else if (today) {
      // Q1 ruling: Today's root fills the note column, its content block
      // centred at the note column's 640 width like a note screen's body.
      note = Align(
        alignment: Alignment.topCenter,
        child: ConstrainedBox(
          constraints: const BoxConstraints(maxWidth: 640),
          child: _rootContent(MobileTab.today),
        ),
      );
    } else {
      note = const SizedBox.expand();
    }
    final stack = selection.stackOf(tab);
    final canPop = stack.length > (today ? 0 : 1);
    return Column(
      children: [
        SizedBox(
          key: const Key('mobile-top-bar'),
          height: mobileTopBarHeight,
          child: Padding(
            padding: const EdgeInsets.symmetric(horizontal: 12),
            child: Row(
              children: [
                if (!today)
                  MobileIconButton(
                    key: const Key('mobile-sidebar-toggle'),
                    icon: LucideIcons.panelLeft,
                    label: _listHidden ? 'Show list' : 'Hide list',
                    onTap: () => setState(() => _listHidden = !_listHidden),
                  ),
                const SizedBox(width: 8),
                const MobileVaultChipSlot(),
                if (canPop)
                  MobileIconButton(
                    key: const Key('mobile-nav-back'),
                    icon: LucideIcons.chevronLeft,
                    label: 'Back',
                    color: OmColors.accent,
                    onTap: () => _topBarBack(top),
                  ),
                const SizedBox(width: 8),
                const Expanded(child: Center(child: MobileTabPill())),
                const SizedBox(width: 8),
                ..._topBarActions(selection),
              ],
            ),
          ),
        ),
        const MobileHostedBanner(),
        Expanded(
          child: Stack(
            children: [
              Positioned(
                left: 0,
                top: 0,
                bottom: 0,
                width: mobileListColumnWidth,
                child: Offstage(
                  offstage: !listShown,
                  child: DecoratedBox(
                    key: const Key('mobile-list-column'),
                    decoration: BoxDecoration(
                      border: Border(
                        right: BorderSide(
                          color: const Color(0xFFFFFCF0).withAlpha(26),
                        ),
                      ),
                    ),
                    child: Padding(
                      padding: const EdgeInsets.only(right: 1),
                      child: Stack(
                        children: [
                          for (final t in MobileTab.values)
                            if (_visited.contains(t) &&
                                !(today && t == MobileTab.today && top == null))
                              _shownWhen(
                                t == tab,
                                _ListColumnRoot(tab: t, child: _rootContent(t)),
                              ),
                        ],
                      ),
                    ),
                  ),
                ),
              ),
              Positioned(
                left: listShown ? mobileListColumnWidth : 0,
                top: 0,
                right: 0,
                bottom: 0,
                child: KeyedSubtree(
                  key: const Key('mobile-note-column'),
                  child: note,
                ),
              ),
            ],
          ),
        ),
      ],
    );
  }

  /// The top bar's Back: on a map note in Text view it returns to Map view
  /// and leaves the stack as it is (#372, R67); otherwise it pops.
  void _topBarBack(MobileStackEntry? top) {
    if (top != null && ref.read(mobileNoteIsMapProvider(top.noteId))) {
      final controller = _controller(top);
      if (controller.mapText) {
        controller.showMap();
        return;
      }
    }
    unawaited(_selection.pop());
  }

  /// The top bar's right side: the note's search, "Edit" and "…" when the
  /// note column shows a note, else the root's actions and search.
  List<Widget> _topBarActions(MobileSelectionState selection) {
    final top = selection.top;
    if (top != null) {
      final controller = _controller(top);
      // A map note: `Map | Text` and the map's `⋯` (#372).
      if (ref.watch(mobileNoteIsMapProvider(top.noteId))) {
        return mobileMapNavActions(top.noteId, controller);
      }
      return [
        const MobileSearchButton(),
        NoteEditButton(controller: controller),
        NoteMoreButton(noteId: top.noteId),
      ];
    }
    return [const MobileSearchButton(), _RootActions(tab: selection.tab)];
  }

  /// [child] filling its Stack, painted and hit only while [shown]; its
  /// tickers stop while hidden.
  Widget _shownWhen(bool shown, Widget child) => Positioned.fill(
    child: Offstage(
      offstage: !shown,
      child: TickerMode(enabled: shown, child: child),
    ),
  );
}

/// Watches the revision poller while the app is resumed (D15), and bumps
/// the vault revision once when the open hosted vault's server comes back
/// (as the desktop banner does), so views that could not load read again.
///
/// The poller restarts on resume with a fresh baseline, so it never sees
/// what changed while the app was away. On each return to resumed the shell
/// therefore does what a changed revision does: it hands the selected
/// stored note to `EditorController.serverChanged` and bumps the vault
/// revision once, so the visible screen reloads (Spec TD "Resume re-polls
/// ... and reloads the visible screen").
class _ShellListeners extends ConsumerWidget {
  const _ShellListeners({required this.child});

  final Widget child;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final resumed = ref.watch(
      appLifecycleProvider.select((s) => s == AppLifecycleState.resumed),
    );
    if (resumed) ref.watch(revisionPollerProvider);
    ref.listen<AppLifecycleState>(appLifecycleProvider, (previous, next) {
      if (previous == null ||
          previous == AppLifecycleState.resumed ||
          next != AppLifecycleState.resumed) {
        return;
      }
      try {
        final noteId = ref.read(selectedNoteIdProvider);
        if (noteId != null && VirtualTodayTab.dateOf(noteId) == null) {
          unawaited(_serverChanged(ref, noteId));
        }
      } finally {
        ref.read(vaultRevisionProvider.notifier).state++;
      }
    });
    final vault = ref.watch(currentVaultProvider);
    if (vault is HostedVaultRef) {
      ref.listen(hostedConnectionStatusProvider(vault.serverId), (
        previous,
        next,
      ) {
        if (previous == HostedConnectionStatus.unreachable &&
            next == HostedConnectionStatus.connected) {
          ref.read(vaultRevisionProvider.notifier).state++;
        }
      });
    }
    return child;
  }

  /// Rereads the stored note [noteId] on resume. A failed read (the server
  /// unreachable, which is routine for a LAN-only server) changes nothing:
  /// the editor keeps the note it shows, and the next poll or resume reads
  /// again.
  static Future<void> _serverChanged(WidgetRef ref, String noteId) async {
    try {
      await ref.read(editorControllerProvider.notifier).serverChanged(noteId);
    } catch (_) {
      // Keep the shown note; the banner reports an unreachable server.
    }
  }
}

/// A tab's root slot content.
class _RootSlot extends ConsumerWidget {
  const _RootSlot({required this.tab});

  final MobileTab tab;

  @override
  Widget build(BuildContext context, WidgetRef ref) =>
      ref.watch(mobileTabRootSlot(tab))(context);
}

/// A root's extra nav bar actions ([mobileRootNavActionsSlotProvider]).
class _RootActions extends ConsumerWidget {
  const _RootActions({required this.tab});

  final MobileTab tab;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final slot = ref.watch(mobileRootNavActionsSlotProvider(tab));
    if (slot == null) return const SizedBox.shrink();
    return Builder(builder: slot);
  }
}

/// A tab root in one column: the nav bar (vault chip, search, the root's
/// actions), a list tab's large title, the banner, then [child]. While the
/// root shows a sub-page ([mobileRootSubpageProvider]) the nav bar holds
/// its back control and search, and the large title is the sub-page's.
class _RootPage extends ConsumerWidget {
  const _RootPage({
    required this.tab,
    required this.showBanner,
    required this.child,
  });

  final MobileTab tab;
  final bool showBanner;
  final Widget child;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final subpage = ref.watch(mobileRootSubpageProvider(tab));
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        MobileNavBar(
          children: subpage == null
              ? [
                  const SizedBox(width: 6),
                  const MobileVaultChipSlot(),
                  const Spacer(),
                  const MobileSearchButton(),
                  _RootActions(tab: tab),
                ]
              : [
                  Expanded(
                    child: Align(
                      alignment: Alignment.centerLeft,
                      child: MobileBackButton(
                        label: subpage.backLabel,
                        onTap: subpage.onBack,
                      ),
                    ),
                  ),
                  const MobileSearchButton(),
                ],
        ),
        if (subpage != null)
          MobileLargeTitle(subpage.title, style: subpage.titleStyle)
        else if (tab != MobileTab.today)
          MobileLargeTitle(mobileTabLabel(tab)),
        if (showBanner) const MobileHostedBanner(),
        Expanded(child: child),
      ],
    );
  }
}

/// A list tab's root in the iPad's list column: its large title, then
/// [child]. While the root shows a sub-page ([mobileRootSubpageProvider])
/// its back control sits above the sub-page's large title.
class _ListColumnRoot extends ConsumerWidget {
  const _ListColumnRoot({required this.tab, required this.child});

  final MobileTab tab;
  final Widget child;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final subpage = ref.watch(mobileRootSubpageProvider(tab));
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        if (subpage != null) ...[
          Padding(
            padding: const EdgeInsets.only(left: 8),
            child: Align(
              alignment: Alignment.centerLeft,
              child: MobileBackButton(
                label: subpage.backLabel,
                onTap: subpage.onBack,
              ),
            ),
          ),
          MobileLargeTitle(subpage.title, style: subpage.titleStyle),
        ] else if (tab != MobileTab.today)
          MobileLargeTitle(mobileTabLabel(tab), top: 6),
        Expanded(child: child),
      ],
    );
  }
}
