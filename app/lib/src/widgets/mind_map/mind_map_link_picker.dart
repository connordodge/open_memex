// The note picker of the desktop map's Link… and ⌘L (Spec #349 R44, L25,
// TD13; WI #362), Key `mind-map-link-picker`: the editor's `[[` list as a
// picker (pack 362: "it needs no new look"). A query field (Key
// `mind-map-link-picker-field`), prefilled with the node text, over the
// same suggestions (`wikilinkMatches`, `wikilinkShowCreate`) in the same
// popover and rows (`AutocompletePopover`, `AutocompleteRow`), each row
// keyed `mind-map-link-picker-item-<title>`, the create row
// `mind-map-link-picker-create`.
//
// Return chooses the highlighted row (the first one at the start), ↑/↓ move
// the highlight, Esc and a click outside close it.

import 'package:flutter/scheduler.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:lucide_icons_flutter/lucide_icons.dart';
import 'package:material_ui/material_ui.dart';

import '../../db.dart';
import '../../editor/wikilink_suggestions.dart';
import '../../state/mind_map_links.dart';
import '../../state/note_state.dart';
import '../../theme/colors.dart';
import '../../theme/typography.dart';
import '../wikilink_autocomplete.dart';

/// The picker, its top-left 6 px under global point [anchor] (the node
/// card's bottom-left), its query starting as [initialQuery].
class MindMapLinkPicker extends ConsumerStatefulWidget {
  const MindMapLinkPicker({
    super.key,
    required this.anchor,
    required this.initialQuery,
    required this.onChoose,
    required this.onCreate,
    required this.onClose,
  });

  final Offset anchor;
  final String initialQuery;

  /// An existing note was chosen.
  final ValueChanged<NoteTitle> onChoose;

  /// The create row was chosen with this title.
  final ValueChanged<String> onCreate;

  /// Esc or a click outside: nothing chosen.
  final VoidCallback onClose;

  @override
  ConsumerState<MindMapLinkPicker> createState() => _MindMapLinkPickerState();
}

class _MindMapLinkPickerState extends ConsumerState<MindMapLinkPicker> {
  late final TextEditingController _query =
      TextEditingController(text: widget.initialQuery)
        ..selection = TextSelection(
          baseOffset: 0,
          extentOffset: widget.initialQuery.length,
        );
  late final FocusNode _focus = FocusNode(
    debugLabel: 'mind-map-link-picker',
    onKeyEvent: _onKey,
  );
  String _text = '';
  int _selected = 0;

  /// The rows shown at the last build.
  List<NoteTitle> _matches = const [];
  bool _showCreate = false;

  @override
  void initState() {
    super.initState();
    _text = _query.text;
    _query.addListener(_onQuery);
    SchedulerBinding.instance.addPostFrameCallback((_) {
      if (mounted) _focus.requestFocus();
    });
  }

  @override
  void dispose() {
    _query.removeListener(_onQuery);
    _query.dispose();
    _focus.dispose();
    super.dispose();
  }

  void _onQuery() {
    if (_query.text == _text) return;
    setState(() {
      _text = _query.text;
      _selected = 0;
    });
  }

  int get _count => _matches.length + (_showCreate ? 1 : 0);

  void _choose(int index) {
    if (index < _matches.length) {
      widget.onChoose(_matches[index]);
    } else if (_showCreate) {
      widget.onCreate(_text.trim());
    }
  }

  KeyEventResult _onKey(FocusNode node, KeyEvent event) {
    if (event is KeyUpEvent) return KeyEventResult.ignored;
    final key = event.logicalKey;
    if (key == LogicalKeyboardKey.escape) {
      if (event is KeyDownEvent) widget.onClose();
      return KeyEventResult.handled;
    }
    if (key == LogicalKeyboardKey.enter ||
        key == LogicalKeyboardKey.numpadEnter) {
      // A held Return chooses once.
      if (event is KeyDownEvent && _count > 0) {
        _choose(_selected.clamp(0, _count - 1));
      }
      return KeyEventResult.handled;
    }
    if (key == LogicalKeyboardKey.arrowDown ||
        key == LogicalKeyboardKey.arrowUp) {
      if (_count > 0) {
        final step = key == LogicalKeyboardKey.arrowDown ? 1 : -1;
        setState(() => _selected = (_selected + step + _count) % _count);
      }
      return KeyEventResult.handled;
    }
    // Tab stays in the picker.
    if (key == LogicalKeyboardKey.tab) return KeyEventResult.handled;
    return KeyEventResult.ignored;
  }

  @override
  Widget build(BuildContext context) {
    final all = watchVaultValue(
      ref,
      noteTitlesAsyncProvider,
      const <NoteTitle>[],
    );
    _matches = wikilinkMatches(all, _text);
    // No create row for a title a link would not reach (`[ ] | ~`).
    _showCreate =
        wikilinkShowCreate(_text, _matches) && mindMapLinkableTitle(_text);
    final count = _count;
    final selected = count == 0 ? -1 : _selected.clamp(0, count - 1);
    final style = OmType.sans(size: 13, color: OmColors.fg0, height: 1.5);
    return AutocompletePopover(
      boxKey: const Key('mind-map-link-picker'),
      caret: widget.anchor,
      onDismiss: widget.onClose,
      children: [
        Padding(
          key: const Key('mind-map-link-picker-field'),
          padding: const EdgeInsets.fromLTRB(12, 8, 12, 8),
          child: Row(
            children: [
              const Icon(LucideIcons.link, size: 12, color: OmColors.fg2),
              const SizedBox(width: 8),
              Expanded(
                child: EditableText(
                  controller: _query,
                  focusNode: _focus,
                  style: style,
                  cursorColor: OmColors.accent,
                  backgroundCursorColor: OmColors.fg3,
                  selectionColor: OmColors.selection,
                  autocorrect: false,
                  enableSuggestions: false,
                  textInputAction: TextInputAction.done,
                  onSubmitted: (_) {
                    if (_count > 0) _choose(_selected.clamp(0, _count - 1));
                  },
                ),
              ),
            ],
          ),
        ),
        Divider(height: 1, thickness: 1, color: OmColors.line2),
        if (count == 0)
          Padding(
            padding: const EdgeInsets.all(12),
            child: Text(
              _text.trim().isEmpty ? 'type to search…' : 'no matches',
              style: OmType.mono(size: 11, color: OmColors.fg3),
            ),
          )
        else
          Flexible(
            child: ListView.builder(
              padding: const EdgeInsets.symmetric(vertical: 4),
              shrinkWrap: true,
              itemCount: count,
              itemBuilder: (_, i) {
                if (i < _matches.length) {
                  final n = _matches[i];
                  return AutocompleteRow(
                    key: Key('mind-map-link-picker-item-${n.title}'),
                    icon: LucideIcons.fileText,
                    label: n.title,
                    selected: i == selected,
                    onTap: () => _choose(i),
                  );
                }
                return AutocompleteRow(
                  key: const Key('mind-map-link-picker-create'),
                  icon: LucideIcons.plus,
                  label: 'Create new note titled "${_text.trim()}"',
                  accent: true,
                  selected: i == selected,
                  onTap: () => _choose(i),
                );
              },
            ),
          ),
      ],
    );
  }
}
