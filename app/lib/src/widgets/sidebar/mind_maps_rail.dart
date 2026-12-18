// The sidebar's Mind maps rail (Spec #349 R74, R76, L36; boards D1, D3-18;
// pack 361 "Sidebar section"; WI #361), under the `mind maps` header.

import 'dart:math' show max, min;

import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:lucide_icons_flutter/lucide_icons.dart';
import 'package:material_ui/material_ui.dart';

import '../../db.dart' show NoteListItem;
import '../../state/clock.dart';
import '../../state/tabs_state.dart';
import '../../theme/colors.dart';
import '../../theme/typography.dart';
import '../editor/note_header.dart' show formatRelativeAgo;

/// The rail's height at most: six 26 px rows (pack 361).
const kMindMapsRailMaxHeight = 156.0;

/// The empty state's line (D3-18).
const kMindMapsEmptyLine = 'A central idea with branches, kept as a note.';

/// The sidebar's mind map list (Key `mind-maps-rail`, one
/// `mind-map-row-<id>` row per map, 26 px a row, at most six rows tall
/// before it scrolls): the map glyph, the title and `edited <relative
/// time>` (no node count, L36), the active map highlighted. A tap follows
/// the map's note tab. With no maps: [kMindMapsEmptyLine] and `New mind
/// map`, which runs [onNew].
class MindMapsRail extends ConsumerWidget {
  const MindMapsRail({
    super.key,
    required this.maps,
    required this.onNew,
    this.activeNoteId,
    this.maxHeight = kMindMapsRailMaxHeight,
  });

  final List<NoteListItem> maps;

  /// The tallest the rail grows before it scrolls: six rows, less in a
  /// short window (never under one row).
  final double maxHeight;

  /// The map whose row is highlighted, if any.
  final String? activeNoteId;

  /// The empty state's `New mind map`.
  final VoidCallback onNew;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    if (maps.isEmpty) return _Empty(onNew: onNew);
    final now = ref.watch(clockProvider).now();
    return SizedBox(
      key: const Key('mind-maps-rail'),
      height: (maps.length * 26.0).clamp(
        26.0,
        max(26.0, min(maxHeight, kMindMapsRailMaxHeight)),
      ),
      child: ListView.builder(
        // Rows x7 to x262 of the sidebar (pack 361), its right border
        // inside.
        padding: const EdgeInsets.only(left: 7, right: 5),
        itemCount: maps.length,
        itemBuilder: (_, i) {
          final m = maps[i];
          return _MapRow(
            key: ValueKey(m.id),
            map: m,
            edited: 'edited ${formatRelativeAgo(m.updatedAt, now: now)}',
            active: m.id == activeNoteId,
            onTap: () => ref.read(tabsProvider.notifier).follow(NoteTab(m.id)),
          );
        },
      ),
    );
  }
}

class _MapRow extends StatefulWidget {
  const _MapRow({
    super.key,
    required this.map,
    required this.edited,
    required this.active,
    required this.onTap,
  });

  final NoteListItem map;
  final String edited;
  final bool active;
  final VoidCallback onTap;

  @override
  State<_MapRow> createState() => _MapRowState();
}

class _MapRowState extends State<_MapRow> {
  bool _hover = false;

  @override
  Widget build(BuildContext context) {
    final active = widget.active;
    return Semantics(
      button: true,
      selected: active,
      label: '${widget.map.title}, ${widget.edited}',
      excludeSemantics: true,
      onTap: widget.onTap,
      child: MouseRegion(
        cursor: SystemMouseCursors.click,
        onEnter: (_) => setState(() => _hover = true),
        onExit: (_) => setState(() => _hover = false),
        child: GestureDetector(
          onTap: widget.onTap,
          child: Container(
            key: Key('mind-map-row-${widget.map.id}'),
            height: 26,
            padding: const EdgeInsets.fromLTRB(21, 0, 10, 0),
            decoration: BoxDecoration(
              color: active
                  ? OmColors.surface4
                  : (_hover ? OmColors.surface3 : Colors.transparent),
              borderRadius: BorderRadius.circular(5),
            ),
            child: Row(
              children: [
                Icon(
                  LucideIcons.network,
                  size: 13,
                  color: active ? OmColors.fg0 : OmColors.fg1,
                ),
                const SizedBox(width: 7),
                Expanded(
                  child: Text(
                    widget.map.title,
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: OmType.sans(
                      size: 13,
                      color: active ? OmColors.fg0 : OmColors.fg1,
                    ),
                  ),
                ),
                const SizedBox(width: 8),
                Text(
                  widget.edited,
                  maxLines: 1,
                  softWrap: false,
                  style: OmType.mono(size: 10.5, color: OmColors.fg2),
                ),
              ],
            ),
          ),
        ),
      ),
    );
  }
}

/// No maps yet (D3-18): the line, then `+ New mind map`.
class _Empty extends StatelessWidget {
  const _Empty({required this.onNew});

  final VoidCallback onNew;

  @override
  Widget build(BuildContext context) {
    return Padding(
      // The line wraps at 207 (pack 361).
      padding: const EdgeInsets.fromLTRB(22, 0, 38, 12),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        mainAxisSize: MainAxisSize.min,
        children: [
          Text(
            kMindMapsEmptyLine,
            style: OmType.sans(
              size: 12.5,
              height: 18 / 12.5,
              color: OmColors.fg2,
            ),
          ),
          const SizedBox(height: 14),
          MouseRegion(
            cursor: SystemMouseCursors.click,
            child: GestureDetector(
              key: const Key('mind-maps-empty-new'),
              behavior: HitTestBehavior.opaque,
              onTap: onNew,
              child: Row(
                mainAxisSize: MainAxisSize.min,
                children: [
                  const Icon(
                    LucideIcons.plus,
                    size: 13,
                    color: OmColors.accent,
                  ),
                  const SizedBox(width: 6),
                  Text(
                    'New mind map',
                    style: OmType.sans(size: 13, color: OmColors.accent),
                  ),
                ],
              ),
            ),
          ),
        ],
      ),
    );
  }
}
