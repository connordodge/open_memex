// The phone map's Link… picker (WI #374, Spec #349 R44, R68): a note field
// prefilled with the node's text over the "LINK TO NOTE" rows the phone's
// `[[` panel lists (`wikilinkMatches`, `SuggestionPanel`/`SuggestionRow`).
// Choosing note T runs A2's `Link` through A4's controller: the node becomes
// `[[T]]` when its text is T ignoring case, else `[[T|<node text>]]` (one
// undo step). The node menu's `Link…` opens it, and so does ⌘L on an iPad's
// hardware keyboard for the selected node: A8's link intent
// (`mindMapLinkShortcuts`), whose phone Action is [MobileMapKeyAction]
// (which also routes #373's ⌘⇧Z redo through the undo snackbar).
import 'dart:async';
import 'dart:math' as math;

import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:material_ui/material_ui.dart';

import '../../db.dart' show NoteTitle;
import '../../editor/wikilink_suggestions.dart';
import '../../mind_map/mind_map_document.dart';
import '../../mind_map/mind_map_edits.dart';
import '../../state/mind_map_controller.dart';
import '../../state/vault_state.dart';
import '../../theme/colors.dart';
import '../../theme/typography.dart';
import '../../vault_access/vault_scoped.dart';
import '../../widgets/mind_map/mind_map_key_map.dart'
    show MindMapKeyAction, MindMapKeyIntent;
import '../editor/link_suggestions.dart';
import '../editor/mobile_editor.dart' show mobileEditorReadOnlyProvider;
import '../lists/list_parts.dart' show mobileNoteIcon;
import 'mobile_map_move.dart' show mobileMapNodeAt, mobileMapRefind;
import 'mobile_map_snackbar.dart' show mobileMapSnackbarProvider;

/// The scrim behind the picker (as the map menu's, 35 %).
const _scrim = Color(0x59000000);

/// The map notes whose picker shows, per provider container.
final _pickersOpenProvider = Provider<Set<String>>((ref) => <String>{});

/// Whether Link… acts on [node]: not the central node, and no `[` or `]` in
/// its text (A2's `Link` leaves such text as it is).
bool mobileMapCanLink(MindMapNode node) =>
    node.indexPath.isNotEmpty &&
    !node.text.contains('[') &&
    !node.text.contains(']');

/// The selected node ⌘L links on map note [noteId], or null: none or the
/// central node is selected, a node is being edited, the map is read-only,
/// or Link… refuses the node ([mobileMapCanLink]).
List<int>? _linkTarget(ProviderContainer container, String noteId) {
  final ms = container.read(mindMapControllerProvider(noteId));
  final path = ms.selection;
  if (path == null || path.isEmpty || ms.editing != null) return null;
  if (container.read(mobileEditorReadOnlyProvider(noteId))) return null;
  final node = mobileMapNodeAt(ms.doc, path);
  if (node == null || !mobileMapCanLink(node)) return null;
  return path;
}

/// ⌘L on map note [noteId] (R68): the picker for the selected node, when
/// [_linkTarget] gives one.
void openMobileMapLinkPickerForSelection(BuildContext context, String noteId) {
  final container = ProviderScope.containerOf(context, listen: false);
  final path = _linkTarget(container, noteId);
  if (path == null) return;
  unawaited(showMobileMapLinkPicker(context, noteId, path));
}

/// The phone map's Action for the map's key intents
/// (`MindMapKeyIntent`), mounted by the map view between its focus and
/// #373's key map (`MobileMapKeys`, A6's `MindMapKeyMap`) of map note
/// [noteId]. Being nearer the focus, it answers every such intent (Flutter
/// uses the nearest Action for an intent, enabled or not), so:
///
/// - A8's link intent (`mindMapLinkShortcuts`, ⌘L, R68) opens Link… on the
///   selected node, enabled only while [_linkTarget] gives one; the key map
///   never acts on it, so one ⌘L opens at most one picker.
/// - The redo intent (⌘⇧Z) redoes through [MobileMapSnackbar.redo] (lead
///   ruling L-C4-Q3), so a redo from the keyboard shows no step snackbar;
///   enabled exactly when the key map's own Action is.
/// - Every other intent goes to the key map's Action above [above] (the
///   map view's own context, outside this Action), as if this one were not
///   there.
class MobileMapKeyAction extends ContextAction<MindMapKeyIntent> {
  MobileMapKeyAction(this.noteId, {required this.above});

  final String noteId;

  /// A context above this Action's `Actions`, where the key map's Action
  /// is looked up.
  final BuildContext above;

  /// The key map's Action for [intent], or null with no key map above.
  Action<Intent>? _next(MindMapKeyIntent intent) {
    if (!above.mounted) return null;
    final next = Actions.maybeFind<Intent>(above, intent: intent);
    return identical(next, this) ? null : next;
  }

  static bool _enabled(
    Action<Intent> action,
    Intent intent,
    BuildContext? context,
  ) => action is ContextAction<Intent>
      ? action.isEnabled(intent, context)
      : action.isEnabled(intent);

  @override
  bool isEnabled(MindMapKeyIntent intent, [BuildContext? context]) {
    if (intent.action == MindMapKeyAction.link) {
      return context != null &&
          _linkTarget(
                ProviderScope.containerOf(context, listen: false),
                noteId,
              ) !=
              null;
    }
    final next = _next(intent);
    return next != null && _enabled(next, intent, context);
  }

  @override
  Object? invoke(MindMapKeyIntent intent, [BuildContext? context]) {
    switch (intent.action) {
      case MindMapKeyAction.link:
        if (context != null) {
          openMobileMapLinkPickerForSelection(context, noteId);
        }
        return null;
      case MindMapKeyAction.redo:
        if (!above.mounted) return null;
        ProviderScope.containerOf(above, listen: false)
            .read(mobileMapSnackbarProvider(noteId).notifier)
            .redo();
        return null;
      default:
        final next = _next(intent);
        if (next == null) return null;
        return next is ContextAction<Intent>
            ? next.invoke(intent, context)
            : next.invoke(intent);
    }
  }

  @override
  bool consumesKey(MindMapKeyIntent intent) =>
      intent.action == MindMapKeyAction.link ||
      intent.action == MindMapKeyAction.redo ||
      (_next(intent)?.consumesKey(intent) ?? true);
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
  final now = mobileMapRefind(
    container.read(mindMapControllerProvider(noteId)).doc,
    path,
    node.textPath,
  );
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
