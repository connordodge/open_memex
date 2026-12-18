// The phone map's Link… picker (WI #374, Spec #349 R44, R68): a note field
// prefilled with the node's text over the "LINK TO NOTE" rows the phone's
// `[[` panel lists (`wikilinkMatches`, `SuggestionPanel`/`SuggestionRow`).
// Choosing note T runs A2's `Link` through A4's controller: the node becomes
// `[[T]]` when its text is T ignoring case, else `[[T|<node text>]]` (one
// undo step). The node menu's `Link…` opens it, and so does ⌘L on an iPad's
// hardware keyboard for the selected node ([mobileMapLinkActivator]).
import 'dart:async';
import 'dart:math' as math;

import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:material_ui/material_ui.dart';

import '../../db.dart' show NoteTitle;
import '../../editor/wikilink_suggestions.dart';
import '../../mind_map/mind_map_edits.dart';
import '../../state/mind_map_controller.dart';
import '../../state/vault_state.dart';
import '../../theme/colors.dart';
import '../../theme/typography.dart';
import '../../vault_access/vault_scoped.dart';
import '../editor/link_suggestions.dart';
import '../editor/mobile_editor.dart' show mobileEditorReadOnlyProvider;
import '../lists/list_parts.dart' show mobileNoteIcon;
import 'mobile_map_move.dart' show mobileMapNodeAt;

/// ⌘L: Link… on the selected node (R68; the key A8 binds on desktop). Its
/// repeats do nothing.
const mobileMapLinkActivator = SingleActivator(
  LogicalKeyboardKey.keyL,
  meta: true,
  includeRepeats: false,
);

/// The scrim behind the picker (as the map menu's, 35 %).
const _scrim = Color(0x59000000);

/// The map notes whose picker shows, per provider container.
final _pickersOpenProvider = Provider<Set<String>>((ref) => <String>{});

/// ⌘L on map note [noteId] (R68): the picker for the selected node, when a
/// node other than the central one is selected and none is being edited.
void openMobileMapLinkPickerForSelection(BuildContext context, String noteId) {
  final container = ProviderScope.containerOf(context, listen: false);
  final ms = container.read(mindMapControllerProvider(noteId));
  final path = ms.selection;
  if (path == null || path.isEmpty || ms.editing != null) return;
  if (container.read(mobileEditorReadOnlyProvider(noteId))) return;
  unawaited(showMobileMapLinkPicker(context, noteId, path));
}

/// Shows the Link… picker for node [path] of map note [noteId] over
/// [context]; a chosen note links the node, a tap outside changes nothing.
Future<void> showMobileMapLinkPicker(
  BuildContext context,
  String noteId,
  List<int> path,
) async {
  final container = ProviderScope.containerOf(context, listen: false);
  final node = mobileMapNodeAt(
    container.read(mindMapControllerProvider(noteId)).doc,
    path,
  );
  if (path.isEmpty || node == null) return;
  final open = container.read(_pickersOpenProvider);
  if (!open.add(noteId)) return;
  final String? title;
  try {
    title = await showGeneralDialog<String>(
      context: context,
      barrierDismissible: true,
      barrierLabel: 'Close',
      barrierColor: _scrim,
      transitionDuration: Duration.zero,
      pageBuilder: (context, _, _) => Material(
        type: MaterialType.transparency,
        child: _LinkPicker(initial: node.text),
      ),
    );
  } finally {
    open.remove(noteId);
  }
  if (title == null) return;
  final map = container.read(mindMapControllerProvider(noteId).notifier);
  if (!map.mounted) return;
  // The node may have moved while the picker showed.
  final now = container
      .read(mindMapControllerProvider(noteId))
      .doc
      .nodeAtTextPath(node.textPath)
      ?.indexPath;
  if (now == null || now.isEmpty) return;
  map.run(Link(now, title));
}

/// The picker: the "LINK TO NOTE" rows for the field's text above the
/// field, at the bottom of the screen (above the keyboard).
class _LinkPicker extends ConsumerStatefulWidget {
  const _LinkPicker({required this.initial});

  final String initial;

  @override
  ConsumerState<_LinkPicker> createState() => _LinkPickerState();
}

class _LinkPickerState extends ConsumerState<_LinkPicker> {
  late final _query = TextEditingController(text: widget.initial);
  bool _chosen = false;

  @override
  void dispose() {
    _query.dispose();
    super.dispose();
  }

  void _choose(NoteTitle note) {
    if (_chosen) return;
    _chosen = true;
    Navigator.of(context).pop(note.title);
  }

  @override
  Widget build(BuildContext context) {
    final titles =
        currentVaultData(
          ref.watch(noteTitlesAsyncProvider),
          ref.watch(currentVaultProvider),
        )?.value ??
        const <NoteTitle>[];
    final media = MediaQuery.of(context);
    final bottom = math.max(media.viewInsets.bottom, media.padding.bottom) + 12;
    return Padding(
      padding: EdgeInsets.fromLTRB(12, media.padding.top + 56, 12, bottom),
      child: Align(
        alignment: Alignment.bottomCenter,
        child: ConstrainedBox(
          constraints: const BoxConstraints(maxWidth: 480),
          child: ListenableBuilder(
            listenable: _query,
            builder: (context, _) {
              final query = _query.text;
              final matches = wikilinkMatches(titles, query);
              return Column(
                mainAxisSize: MainAxisSize.min,
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  if (matches.isNotEmpty) ...[
                    Flexible(
                      child: SuggestionPanel(
                        panelKey: const Key('mobile-map-link-suggestions'),
                        header: 'LINK TO NOTE',
                        rows: [
                          for (final (i, note) in matches.indexed)
                            SuggestionRow(
                              icon: mobileNoteIcon(note.role),
                              label: matchedText(note.title, query),
                              first: i == 0,
                              onTap: () => _choose(note),
                            ),
                        ],
                      ),
                    ),
                    const SizedBox(height: 8),
                  ],
                  Container(
                    key: const Key('mobile-map-link-field'),
                    height: 44,
                    padding: const EdgeInsets.symmetric(horizontal: 14),
                    decoration: BoxDecoration(
                      color: OmColors.surface4,
                      borderRadius: BorderRadius.circular(12),
                      border: Border.all(color: OmColors.line3),
                    ),
                    alignment: Alignment.centerLeft,
                    child: TextField(
                      controller: _query,
                      autofocus: true,
                      textInputAction: TextInputAction.done,
                      onSubmitted: (_) {
                        if (matches.isNotEmpty) _choose(matches.first);
                      },
                      cursorColor: OmColors.accent,
                      cursorWidth: 2,
                      style: OmType.sans(size: 16, height: 1.2),
                      decoration: InputDecoration.collapsed(
                        hintText: 'Link to note',
                        hintStyle: OmType.sans(
                          size: 16,
                          height: 1.2,
                          color: OmColors.fg2,
                        ),
                      ),
                    ),
                  ),
                ],
              );
            },
          ),
        ),
      ),
    );
  }
}
