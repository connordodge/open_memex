// WI #259 (B2, Spec #248 Req 27, 54-56; board A1.4; pack 259 "Topics";
// ruling Q7): the Topics tab's list.
import 'dart:async';

import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:lucide_icons_flutter/lucide_icons.dart';
import 'package:material_ui/material_ui.dart';

import '../../state/mobile/mobile_selection.dart';
import '../../state/topics_state.dart';
import '../../state/topics_tree.dart';
import '../../theme/colors.dart';
import 'list_parts.dart';

/// The number of distinct Topic notes in [folder] and its subfolders.
int mobileTopicCount(FolderNode folder) {
  final ids = <String>{};
  void walk(FolderNode f) {
    for (final t in f.topics) {
      ids.add(t.noteId);
    }
    f.children.forEach(walk);
  }

  walk(folder);
  return ids.length;
}

/// The Topics list (A1.4): the Smart Folders (`smartFolderTreeAsyncProvider`)
/// as a read-only tree. A folder row shows its name and the count of Topic
/// notes under it; tapping it (or its chevron) expands or collapses it
/// (`expandedTopicFoldersProvider`). A Topic note is a leaf that opens its
/// read view through `MobileSelection.openFromList`. Nothing creates,
/// renames, moves or deletes: no menu, long-press action or swipe.
class MobileTopicsList extends ConsumerWidget {
  const MobileTopicsList({super.key});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final expanded = ref.watch(expandedTopicFoldersProvider);
    return MobileAsyncList<TopicsTree>(
      value: ref.watch(smartFolderTreeAsyncProvider),
      onReload: () => ref.invalidate(smartFolderTreeAsyncProvider),
      builder: (context, tree) {
        if (tree.folders.isEmpty) {
          return const KeyedSubtree(
            key: Key('mobile-list-empty'),
            child: MobileCentredMessage('No Smart Folders yet'),
          );
        }
        final selection = ref.read(mobileSelectionProvider.notifier);
        final toggles = ref.read(expandedTopicFoldersProvider.notifier);
        final rows = <Widget>[];
        void add(FolderNode folder, double left) {
          final open = expanded.contains(folder.id);
          rows.add(
            _FolderRow(
              folder: folder,
              left: left,
              open: open,
              onTap: () => toggles.toggle(folder.id),
            ),
          );
          if (!open) return;
          for (final child in folder.children) {
            add(child, left + 24);
          }
          for (final topic in folder.topics) {
            rows.add(
              _LeafRow(
                key: Key('mobile-topics-leaf-${folder.id}-${topic.noteId}'),
                title: topic.title,
                left: left + 52,
                onTap: () => unawaited(selection.openFromList(topic.noteId)),
              ),
            );
          }
        }

        for (final folder in tree.folders) {
          add(folder, 20);
        }
        return ListView(padding: EdgeInsets.zero, children: rows);
      },
    );
  }
}

/// A folder row (Key `mobile-topics-row-<id>`): the chevron (Key
/// `mobile-topics-toggle-<id>`, a 44 pt target), the folder icon, the name
/// and the mono count. VoiceOver: "Kitchen, 5 topics", expanded or not.
class _FolderRow extends StatelessWidget {
  const _FolderRow({
    required this.folder,
    required this.left,
    required this.open,
    required this.onTap,
  });

  final FolderNode folder;
  final double left;
  final bool open;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final count = mobileTopicCount(folder);
    return MobileListRow(
      key: Key('mobile-topics-row-${folder.id}'),
      semanticsLabel:
          '${folder.name}, $count ${count == 1 ? 'topic' : 'topics'}',
      expanded: open,
      onTap: onTap,
      minHeight: 48,
      // The chevron's 44 pt target starts 14 left of the 16 pt icon.
      padding: EdgeInsets.fromLTRB(left - 14, 2, 20, 2),
      child: Row(
        children: [
          SizedBox(
            key: Key('mobile-topics-toggle-${folder.id}'),
            width: 44,
            height: 44,
            child: Padding(
              padding: const EdgeInsets.only(left: 14),
              child: Align(
                alignment: Alignment.centerLeft,
                child: Icon(
                  open ? LucideIcons.chevronDown : LucideIcons.chevronRight,
                  size: 16,
                  color: OmColors.fg2,
                ),
              ),
            ),
          ),
          const Icon(LucideIcons.folder, size: 22, color: OmColors.fg2),
          const SizedBox(width: 12),
          Expanded(
            child: Text(
              folder.name,
              maxLines: 2,
              overflow: TextOverflow.ellipsis,
              style: mobileRowTitleStyle(),
            ),
          ),
          const SizedBox(width: 12),
          Text('$count', style: mobileCountStyle()),
        ],
      ),
    );
  }
}

/// A Topic note leaf: the `fileText` icon and the title.
class _LeafRow extends StatelessWidget {
  const _LeafRow({
    super.key,
    required this.title,
    required this.left,
    required this.onTap,
  });

  final String title;
  final double left;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) => MobileListRow(
    semanticsLabel: title,
    onTap: onTap,
    minHeight: 48,
    padding: EdgeInsets.fromLTRB(left, 7, 20, 7),
    child: Row(
      children: [
        const Icon(LucideIcons.fileText, size: 22, color: OmColors.fg2),
        const SizedBox(width: 12),
        Expanded(
          child: Text(
            title,
            maxLines: 2,
            overflow: TextOverflow.ellipsis,
            style: mobileRowTitleStyle(),
          ),
        ),
      ],
    ),
  );
}
