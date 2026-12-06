// Find in map on the desktop Map view (Spec #349 R40-R42, TD13; rulings
// D12, D13, D16; WI #376): the top bar's Find button (Key
// `mind-map-find-button`) and the map area's Find layer, which performs the
// native Edit > Find items (`findMenuActionsProvider`, ⌘F / ⌘G / ⇧⌘G)
// while its tab shows Map view and draws the folded-match hint (D3 cell
// 13). The bar itself is the shared `MindMapFindBar`.

import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:lucide_icons_flutter/lucide_icons.dart';
import 'package:material_ui/material_ui.dart';

import '../../mind_map/mind_map_document.dart';
import '../../state/find_in_note_state.dart';
import '../../state/mind_map_controller.dart';
import '../../state/mind_map_find_state.dart';
import '../../state/mind_map_view_providers.dart';
import '../../state/tabs_state.dart' show activeTabProvider;
import '../../theme/colors.dart';
import 'mind_map_find_bar.dart';
import 'mind_map_glyph.dart';
import 'mind_map_pressable.dart';

/// The top bar's Find button (pack 359: 28x28, r6, 1 line2, 14 px `search`
/// glyph fg1): opens map note [noteId]'s Find bar with the field focused.
class MindMapFindButton extends ConsumerWidget {
  const MindMapFindButton({super.key, required this.noteId});

  final String noteId;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    void open() => ref.read(mindMapFindStateProvider(noteId).notifier).open();
    return Semantics(
      key: const Key('mind-map-find-button'),
      container: true,
      button: true,
      label: 'Find in map',
      onTap: open,
      excludeSemantics: true,
      child: MindMapPressable(
        onTap: open,
        child: Container(
          width: 28,
          height: 28,
          alignment: Alignment.center,
          decoration: BoxDecoration(
            borderRadius: BorderRadius.circular(6),
            border: Border.all(color: OmColors.line2),
          ),
          child: const MindMapGlyph(
            LucideIcons.search,
            size: 14,
            color: OmColors.fg1,
          ),
        ),
      ),
    );
  }
}

/// The Map view's Find layer for map note [noteId] in the tab whose
/// [mindMapModeKey] is [tabId]: it performs the native Find menu's items
/// while that tab is active and in Map view (D12; `useSelection` does
/// nothing in a map), and shows the folded-match hint at the map area's
/// bottom left (16 in, 16 up; pack 376). Mount it as a direct child of the
/// map area's Stack.
class MindMapFindLayer extends ConsumerStatefulWidget {
  const MindMapFindLayer({
    super.key,
    required this.noteId,
    required this.tabId,
  });

  final String noteId;
  final String tabId;

  @override
  ConsumerState<MindMapFindLayer> createState() => _MindMapFindLayerState();
}

class _MindMapFindLayerState extends ConsumerState<MindMapFindLayer> {
  @override
  void initState() {
    super.initState();
    ref.listenManual<FindMenuDispatch?>(findMenuActionsProvider, (_, d) {
      if (d != null) _perform(d.action);
    });
  }

  /// Whether this layer's tab is the active one and shows Map view.
  bool get _shown {
    final active = ref.read(activeTabProvider);
    if (active == null || mindMapModeKey(active) != widget.tabId) return false;
    return ref.read(mindMapViewModeProvider(widget.tabId)) ==
        MindMapViewMode.map;
  }

  void _perform(FindMenuAction action) {
    if (!_shown) return;
    final find = ref.read(mindMapFindStateProvider(widget.noteId).notifier);
    switch (action) {
      case FindMenuAction.show:
        find.open();
      case FindMenuAction.next:
        find.next();
      case FindMenuAction.previous:
        find.previous();
      case FindMenuAction.useSelection:
        // A map has no text selection to search for (AC 13).
        break;
    }
  }

  @override
  Widget build(BuildContext context) {
    final find = ref.watch(mindMapFindStateProvider(widget.noteId));
    final ms = ref.watch(mindMapControllerProvider(widget.noteId));
    final MindMapNode? opened = mindMapFindOpenedFold(
      find,
      ms.doc,
      ms.viewState,
    );
    if (opened == null) return const SizedBox.shrink();
    return Positioned(
      left: 16,
      bottom: 16,
      right: 16,
      child: Align(
        alignment: Alignment.bottomLeft,
        child: MindMapFindHint(name: mindMapFindName(opened)),
      ),
    );
  }
}
