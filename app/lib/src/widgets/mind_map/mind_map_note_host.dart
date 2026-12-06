// The host of a mind map note on desktop (Spec #349 R1, R23, TD6, TD7;
// rulings D10, D17; WI #359): it owns the note's hydration (`loadNote` once
// per note id) and shows the Map view or, in Text mode, the note editor
// with `hydrate: false`. ⌘1 / ⌘2 switch the mode and never load the note.

import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:material_ui/material_ui.dart';

import '../../db.dart';
import '../../state/editor_controller.dart';
import '../../state/mind_map_controller.dart';
import '../../state/mind_map_view_providers.dart';
import '../../state/new_mind_map.dart';
import '../../state/tabs_state.dart' show NoteTab;
import '../../state/today_state.dart';
import '../../state/vault_state.dart';
import '../../theme/colors.dart';
import '../../vault_access/vault_scoped.dart';
import '../note_editor.dart';
import 'mind_map_mode_toggle.dart';
import 'mind_map_view.dart';

/// Shows mind map note [noteId] in the active tab (a note tab, or a canvas
/// tab zoomed into the note).
class MindMapNoteHost extends ConsumerStatefulWidget {
  const MindMapNoteHost({
    super.key,
    required this.noteId,
    required this.rightPanelOpen,
    required this.onToggleRightPanel,
    this.tabId,
  });

  final String noteId;

  /// Passed through to the note editor in Text mode.
  final bool rightPanelOpen;
  final VoidCallback onToggleRightPanel;

  /// The [mindMapModeKey] of the tab showing the note, whose Map/Text mode
  /// this host shows (TD7); a note tab on [noteId] when null.
  final String? tabId;

  @override
  ConsumerState<MindMapNoteHost> createState() => _MindMapNoteHostState();
}

/// Switches the host to [mode] (⌘1 / ⌘2).
class _ModeIntent extends Intent {
  const _ModeIntent(this.mode);
  final MindMapViewMode mode;
}

class _MindMapNoteHostState extends ConsumerState<MindMapNoteHost> {
  final _focus = FocusNode(debugLabel: 'mind-map-host', skipTraversal: true);

  /// The note this host loaded into the editor (see [_hydrate]).
  String? _hydratedFor;

  String get _tabId => widget.tabId ?? NoteTab(widget.noteId).tabId;

  @override
  void initState() {
    super.initState();
    // The note is usually read already (the workspace routes on it); a
    // host shown before its note arrives hydrates when it does.
    ref.listenManual(editorNoteAsyncProvider, (_, _) => _hydrateSoon());
    _hydrateSoon();
  }

  /// [_hydrate]s the editor's note after this frame (never while building).
  void _hydrateSoon() {
    if (_hydratedFor == widget.noteId) return;
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (!mounted) return;
      _hydrate(
        currentVaultData(
          ref.read(editorNoteAsyncProvider),
          ref.read(currentVaultProvider),
        )?.value,
      );
    });
  }

  @override
  void dispose() {
    _focus.dispose();
    super.dispose();
  }

  /// Loads [note] into the editor once per note id, as `NoteEditor` does
  /// for other notes (D10): a virtual Today note that just became it keeps
  /// the editor's text. Switching views never comes here.
  void _hydrate(Note? note) {
    if (note == null || note.id != widget.noteId) return;
    if (_hydratedFor == note.id) return;
    _hydratedFor = note.id;
    final editor = ref.read(editorControllerProvider.notifier);
    if (!editor.takeResolved(note.id)) editor.loadNote(note);
    // A map just created from a new map (#361, TD7): what it held while
    // the create was in flight goes on now, in one write.
    final handoff = ref.read(mindMapHandoffsProvider).remove(note.id);
    if (handoff != null) {
      ref.read(mindMapControllerProvider(note.id).notifier).takeOver(handoff);
    }
    setState(() {});
  }

  void _setMode(MindMapViewMode mode) =>
      ref.read(mindMapViewModeProvider(_tabId).notifier).state = mode;

  @override
  Widget build(BuildContext context) {
    final mode = ref.watch(mindMapViewModeProvider(_tabId));
    ref.listen(mindMapViewModeProvider(_tabId), (_, next) {
      // The view just left took keyboard focus with it: keep ⌘1 / ⌘2 (and
      // the editor's keys) working. The Map view takes it itself.
      if (next != MindMapViewMode.text) return;
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (mounted && mindMapFocusLost()) _focus.requestFocus();
      });
    });
    final Widget child;
    if (_hydratedFor != widget.noteId) {
      child = const ColoredBox(color: OmColors.surface0);
    } else if (mode == MindMapViewMode.map) {
      child = MindMapView(noteId: widget.noteId, tabId: _tabId);
    } else {
      child = NoteEditor(
        hydrate: false,
        rightPanelOpen: widget.rightPanelOpen,
        onToggleRightPanel: widget.onToggleRightPanel,
        toolbarTrailing: MindMapModeToggle(mode: mode, onChanged: _setMode),
      );
    }
    return Shortcuts(
      shortcuts: const {
        SingleActivator(LogicalKeyboardKey.digit1, meta: true): _ModeIntent(
          MindMapViewMode.map,
        ),
        SingleActivator(LogicalKeyboardKey.digit2, meta: true): _ModeIntent(
          MindMapViewMode.text,
        ),
      },
      child: Actions(
        actions: {
          _ModeIntent: CallbackAction<_ModeIntent>(
            onInvoke: (intent) {
              _setMode(intent.mode);
              return null;
            },
          ),
        },
        child: Focus(focusNode: _focus, child: child),
      ),
    );
  }
}
