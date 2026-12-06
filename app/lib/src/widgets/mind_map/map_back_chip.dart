// The back chip of a note just opened from a mind map's link chip (Spec
// #349 R45; WI #362), Key `mind-map-back-chip`: `← <map title>` in that
// note's editor toolbar. A click is Tab history Back, which shows the map
// again with its viewport kept (A5's `mindMapViewportProvider`). It shows
// only while `mindMapBackLinkProvider` names this note.

import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:material_ui/material_ui.dart';

import '../../db.dart';
import '../../state/mind_map_links.dart';
import '../../state/note_state.dart';
import '../../state/tabs_state.dart';
import '../../theme/colors.dart';
import '../../theme/typography.dart';

/// The back chip's widest: a longer `← <map title>` ellipsizes.
const double kMapBackChipMaxWidth = 200;

/// The back chip in the toolbar of note [noteId]; nothing unless that note
/// was just opened from a map in the same tab.
class MapBackChip extends ConsumerWidget {
  const MapBackChip({super.key, required this.noteId});

  final String? noteId;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final link = ref.watch(mindMapBackLinkProvider);
    if (link == null || noteId == null || link.noteId != noteId) {
      return const SizedBox.shrink();
    }
    final titles = watchVaultValue(
      ref,
      noteTitlesAsyncProvider,
      const <NoteTitle>[],
    );
    final title =
        titles.where((t) => t.id == link.mapId).firstOrNull?.title ??
        link.mapTitle;
    return Padding(
      padding: const EdgeInsets.only(right: 8),
      child: MouseRegion(
        cursor: SystemMouseCursors.click,
        child: Semantics(
          button: true,
          child: GestureDetector(
            key: const Key('mind-map-back-chip'),
            behavior: HitTestBehavior.opaque,
            onTap: () => ref.read(tabsProvider.notifier).back(),
            child: Container(
              height: 26,
              // The toolbar row gives its chips unbounded width: a long map
              // title ellipsizes here instead of pushing the buttons out.
              constraints: const BoxConstraints(maxWidth: kMapBackChipMaxWidth),
              padding: const EdgeInsets.symmetric(horizontal: 8),
              decoration: BoxDecoration(
                border: Border.all(color: OmColors.line2),
                borderRadius: BorderRadius.circular(4),
              ),
              // widthFactor 1 hugs the text: a bare alignment would fill
              // the finite maxWidth, so a short title would get a 200 px box.
              child: Align(
                widthFactor: 1,
                child: Text(
                  '← $title',
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: OmType.mono(size: 11, color: OmColors.fg1),
                ),
              ),
            ),
          ),
        ),
      ),
    );
  }
}
