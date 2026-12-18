import 'package:material_ui/material_ui.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:lucide_icons_flutter/lucide_icons.dart';

import '../db.dart' show NoteListItem;
import '../mind_map/mind_map_document.dart' show mindMapRole;
import '../state/canvas_state.dart';
import '../state/mind_map_list.dart';
import '../state/mind_map_view_providers.dart' show mindMapModeKey;
import '../state/new_mind_map.dart' show mindMapHandoffsProvider;
import '../state/pending_saves.dart';
import '../state/revision_poller.dart';
import '../state/tab_not_loaded.dart';
import '../state/tabs_state.dart';
import '../state/today_state.dart' show editorNoteAsyncProvider;
import '../state/vault_state.dart';
import '../state/workspace_actions.dart';
import '../theme/colors.dart';
import '../theme/typography.dart';
import '../widgets/agents_sheet/agents_sheet.dart' show AgentsWindowMenuAttach;
import '../widgets/atoms.dart';
import '../widgets/canvas_view.dart';
import '../widgets/command_palette/command_palette.dart';
import '../widgets/command_palette/command_palette_keys.dart';
import '../widgets/graph/graph_view.dart';
import '../widgets/hosted/not_loaded_state.dart';
import '../widgets/mind_map/mind_map_note_host.dart';
import '../widgets/mind_map/mind_map_view.dart' show MindMapView;
import '../widgets/note_editor.dart';
import '../widgets/outline/outline_keys.dart';
import '../widgets/right_panel.dart';
import '../widgets/sidebar.dart';
import '../widgets/vault_schema_banner.dart';

/// Top-level tabbed shell. Replaces the old single-pane `MainWindow`.
class Workspace extends ConsumerWidget {
  const Workspace({super.key});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    // The vault-wide revision poller (WI #79) runs while the workspace is up.
    ref.watch(revisionPollerProvider);
    final rightOpen = ref.watch(rightPanelOpenProvider);
    return Scaffold(
      backgroundColor: OmColors.surface1,
      body: Row(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Sidebar(
            onNewNote: () => createNote(context),
            onCommandBar: () => showCommandPalette(context),
          ),
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                const OutlineKeys(),
                const VaultSchemaBanner(),
                const _HistoryKeys(child: _WorkspaceTabBar()),
                Expanded(
                  child: _TabBody(
                    rightPanelOpen: rightOpen,
                    onToggleRightPanel: () =>
                        ref.read(rightPanelOpenProvider.notifier).state =
                            !rightOpen,
                  ),
                ),
                const AgentsWindowMenuAttach(), // Window ▸ Agents… (#407, D24)
                const CommandPaletteKeys(), // ⌘K (#77, D12)
              ],
            ),
          ),
          if (rightOpen)
            RightPanel(
              onClose: () =>
                  ref.read(rightPanelOpenProvider.notifier).state = false,
            ),
        ],
      ),
    );
  }
}

/// Registers the Cmd+[ and Cmd+] history chords on [HardwareKeyboard] for as
/// long as the workspace is mounted. A hardware handler rather than
/// `Shortcuts`, so the chord fires whatever has focus, or nothing (TD8).
class _HistoryKeys extends ConsumerStatefulWidget {
  const _HistoryKeys({required this.child});
  final Widget child;

  @override
  ConsumerState<_HistoryKeys> createState() => _HistoryKeysState();
}

class _HistoryKeysState extends ConsumerState<_HistoryKeys> {
  @override
  void initState() {
    super.initState();
    HardwareKeyboard.instance.addHandler(_onKey);
  }

  @override
  void dispose() {
    HardwareKeyboard.instance.removeHandler(_onKey);
    super.dispose();
  }

  bool _onKey(KeyEvent event) {
    if (event is KeyUpEvent) return false;
    final key = event.logicalKey;
    final back = key == LogicalKeyboardKey.bracketLeft;
    if (!back && key != LogicalKeyboardKey.bracketRight) return false;
    final keys = HardwareKeyboard.instance;
    if (!keys.isMetaPressed ||
        keys.isShiftPressed ||
        keys.isControlPressed ||
        keys.isAltPressed) {
      return false;
    }
    // A modal over the workspace owns the keyboard.
    if (ModalRoute.of(context)?.isCurrent == false) return false;
    // A held chord is claimed (so macOS does not beep) but steps only once.
    if (event is! KeyDownEvent) return true;
    final tabs = ref.read(tabsProvider.notifier);
    if (back) {
      tabs.back();
    } else {
      tabs.forward();
    }
    // Handled even at the ends of history, so macOS does not beep and the
    // editor gets no bracket.
    return true;
  }

  @override
  Widget build(BuildContext context) => widget.child;
}

class _WorkspaceTabBar extends ConsumerWidget {
  const _WorkspaceTabBar();

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final state = ref.watch(tabsProvider);
    if (state.tabs.isEmpty) {
      return const SizedBox(height: 32);
    }
    final notifier = ref.read(tabsProvider.notifier);
    return Container(
      key: const Key('workspace-tab-bar'),
      height: 32,
      decoration: BoxDecoration(
        color: OmColors.surface1,
        border: Border(bottom: BorderSide(color: OmColors.line1, width: 1)),
      ),
      child: Row(
        children: [
          const SizedBox(width: 6),
          Center(
            child: OmButton(
              key: const Key('nav-back-button'),
              kind: OmButtonKind.ghost,
              size: 24,
              icon: LucideIcons.arrowLeft,
              tooltip: 'Back ⌘[',
              onPressed: state.canGoBack ? notifier.back : null,
            ),
          ),
          const SizedBox(width: 2),
          Center(
            child: OmButton(
              key: const Key('nav-forward-button'),
              kind: OmButtonKind.ghost,
              size: 24,
              icon: LucideIcons.arrowRight,
              tooltip: 'Forward ⌘]',
              onPressed: state.canGoForward ? notifier.forward : null,
            ),
          ),
          const SizedBox(width: 6),
          SizedBox(
            width: 1,
            height: 16,
            child: ColoredBox(color: OmColors.line1),
          ),
          Expanded(
            child: ListView.builder(
              scrollDirection: Axis.horizontal,
              padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 4),
              itemCount: state.tabs.length,
              itemBuilder: (_, i) {
                final t = state.tabs[i];
                final active = i == state.activeIndex;
                return _TabChip(
                  tab: t,
                  active: active,
                  onTap: () => ref.read(tabsProvider.notifier).setActive(i),
                  onClose: () => ref.read(tabsProvider.notifier).closeAt(i),
                );
              },
            ),
          ),
        ],
      ),
    );
  }
}

class _TabChip extends ConsumerWidget {
  const _TabChip({
    required this.tab,
    required this.active,
    required this.onTap,
    required this.onClose,
  });
  final WorkspaceTab tab;
  final bool active;
  final VoidCallback onTap;
  final VoidCallback onClose;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final title = _titleFor(tab, ref);
    // A hosted save of this note waits for the vault server (#102).
    final pending =
        tab is NoteTab && ref.watch(notePendingSaveProvider(tab.id));
    // A mind map's chip shows the map glyph (R76), a new map's too: a map
    // the sidebar lists, or the map the editor shows (past the list's cap).
    final map =
        tab is VirtualMindMapTab ||
        (tab is NoteTab &&
            (watchVaultValue(
                  ref,
                  mindMapsAsyncProvider,
                  const <NoteListItem>[],
                ).any((m) => m.id == tab.id) ||
                _mindMapShown(ref, tab.id)));
    return Padding(
      padding: const EdgeInsets.only(right: 4),
      child: MouseRegion(
        cursor: SystemMouseCursors.click,
        child: GestureDetector(
          key: Key('tab-${tab.tabId}'),
          onTap: onTap,
          child: Stack(
            children: [
              Container(
                constraints: const BoxConstraints(maxWidth: 200),
                padding: const EdgeInsets.fromLTRB(10, 0, 4, 0),
                decoration: BoxDecoration(
                  color: active ? OmColors.surface3 : Colors.transparent,
                  border: Border.all(
                    color: active ? OmColors.line2 : OmColors.line1,
                    width: 1,
                  ),
                  borderRadius: BorderRadius.circular(4),
                ),
                child: Row(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    Icon(
                      switch (tab) {
                        NoteTab() when map => LucideIcons.network,
                        NoteTab() => LucideIcons.fileText,
                        CanvasTab() => LucideIcons.layoutDashboard,
                        GraphTab() => LucideIcons.network,
                      },
                      // A map's glyph is 12 px (pack 361, "Tab chip").
                      size: map ? 12 : 11,
                      color: active ? OmColors.fg1 : OmColors.fg3,
                    ),
                    const SizedBox(width: 6),
                    Flexible(
                      child: Text(
                        title,
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        style: OmType.sans(
                          size: 12,
                          color: active ? OmColors.fg0 : OmColors.fg2,
                        ),
                      ),
                    ),
                    if (pending) ...[
                      const SizedBox(width: 6),
                      Tooltip(
                        message: 'not saved yet',
                        child: StatusDot(
                          key: Key('tab-pending-${tab.tabId}'),
                          state: StatusDotState.cantReach,
                        ),
                      ),
                    ],
                    const SizedBox(width: 4),
                    // GestureDetector with opaque hit-test, not InkWell — InkWell
                    // defers hits to its child so the outer tab GestureDetector
                    // still sees the tap on the X and "wins" the switch-tab tap.
                    GestureDetector(
                      key: Key('tab-close-${tab.tabId}'),
                      behavior: HitTestBehavior.opaque,
                      onTap: onClose,
                      child: const Padding(
                        padding: EdgeInsets.all(4),
                        child: Icon(
                          LucideIcons.x,
                          size: 11,
                          color: OmColors.fg3,
                        ),
                      ),
                    ),
                  ],
                ),
              ),
              // Accent underline spanning the full width of the active tab,
              // flush with its rounded bottom corners.
              if (active)
                Positioned(
                  left: 0,
                  right: 0,
                  bottom: 0,
                  child: Container(
                    height: 2.5,
                    decoration: const BoxDecoration(
                      color: OmColors.accent,
                      borderRadius: BorderRadius.only(
                        bottomLeft: Radius.circular(4),
                        bottomRight: Radius.circular(4),
                      ),
                    ),
                  ),
                ),
            ],
          ),
        ),
      ),
    );
  }

  String _titleFor(WorkspaceTab tab, WidgetRef ref) =>
      workspaceTabTitle(ref, tab);
}

/// Whether the editor's note is [noteId] and a mind map (R1, D10): its tab
/// shows `MindMapNoteHost`, decided from the value `NoteEditor` reads.
bool _mindMapShown(WidgetRef ref, String noteId) {
  final note = watchVaultValue(ref, editorNoteAsyncProvider, null);
  return note != null && note.id == noteId && note.role == mindMapRole;
}

class _TabBody extends ConsumerWidget {
  const _TabBody({
    required this.rightPanelOpen,
    required this.onToggleRightPanel,
  });
  final bool rightPanelOpen;
  final VoidCallback onToggleRightPanel;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final active = ref.watch(activeTabProvider);
    if (active == null) {
      return Container(
        key: const Key('empty-workspace'),
        alignment: Alignment.center,
        color: OmColors.surface1,
        child: Text(
          'Open a canvas or note from the left to get started.',
          style: OmType.mono(size: 12, color: OmColors.fg3),
        ),
      );
    }
    // A new map not yet created (#361, TD7): its Map view, no note read.
    if (active is VirtualMindMapTab) {
      return MindMapView(
        key: ValueKey('new-mind-map-${active.id}'),
        noteId: active.id,
        tabId: active.tabId,
      );
    }
    final notLoadedServer = ref.watch(tabNotLoadedProvider(active));
    if (notLoadedServer != null) {
      return NotLoadedState(
        title: workspaceTabTitle(ref, active),
        serverName: notLoadedServer,
      );
    }
    if (active is NoteTab) {
      // A map just created from a new map goes straight to its host, which
      // hands it what the new map held (TD7).
      if (_mindMapShown(ref, active.id) ||
          ref.read(mindMapHandoffsProvider).containsKey(active.id)) {
        return MindMapNoteHost(
          key: ValueKey('mind-map-host-${active.tabId}-${active.id}'),
          noteId: active.id,
          tabId: active.tabId,
          rightPanelOpen: rightPanelOpen,
          onToggleRightPanel: onToggleRightPanel,
        );
      }
      return NoteEditor(
        rightPanelOpen: rightPanelOpen,
        onToggleRightPanel: onToggleRightPanel,
      );
    }
    if (active is GraphTab) {
      // Keyed by scope: another Graph tab gets a fresh view and layout.
      return GraphView(key: ValueKey(active), scope: active.scope);
    }
    if (active is CanvasTab) {
      return _CanvasTabContent(
        canvasId: active.id,
        zoomedNoteId: active.zoomedNoteId,
        rightPanelOpen: rightPanelOpen,
        onToggleRightPanel: onToggleRightPanel,
      );
    }
    return const SizedBox.shrink();
  }
}

/// Renders a canvas tab. Switches between the canvas view and the embedded
/// NoteEditor (double-click zoom-in path) via an `AnimatedSwitcher`. The zoom
/// is the tab's own current history entry ([zoomedNoteId]), so Back and
/// Forward move it and two tabs on one canvas zoom independently. The editor
/// loads the zoomed note because the tabs notifier selects it; this widget
/// writes no selection.
class _CanvasTabContent extends ConsumerWidget {
  const _CanvasTabContent({
    required this.canvasId,
    required this.zoomedNoteId,
    required this.rightPanelOpen,
    required this.onToggleRightPanel,
  });
  final String canvasId;
  final String? zoomedNoteId;
  final bool rightPanelOpen;
  final VoidCallback onToggleRightPanel;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final noteId = zoomedNoteId;
    final config = ref.watch(canvasAnimationConfigProvider);
    return AnimatedSwitcher(
      duration: config.zoomDuration,
      switchInCurve: Curves.easeInOut,
      switchOutCurve: Curves.easeInOut,
      transitionBuilder: (child, anim) =>
          FadeTransition(opacity: anim, child: child),
      child: noteId == null
          ? CanvasView(key: Key('canvas-tab-$canvasId'), canvasId: canvasId)
          : _mindMapShown(ref, noteId)
          ? MindMapNoteHost(
              key: Key('zoomed-map-$noteId'),
              noteId: noteId,
              tabId: mindMapModeKey(CanvasTab(canvasId, zoomedNoteId: noteId)),
              rightPanelOpen: rightPanelOpen,
              onToggleRightPanel: onToggleRightPanel,
            )
          : NoteEditor(
              key: Key('zoomed-$noteId'),
              rightPanelOpen: rightPanelOpen,
              onToggleRightPanel: onToggleRightPanel,
            ),
    );
  }
}
