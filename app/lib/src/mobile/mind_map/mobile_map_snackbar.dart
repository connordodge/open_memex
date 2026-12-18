// The phone map's undo snackbar (WI #374, Spec #349 R49, R66; board P7, pack
// 374 "P7 snackbar"), Key `mobile-map-snackbar`, its Undo
// `mobile-map-snackbar-undo`. The phone has no `Scaffold`: this is the map's
// own layer, mounted once in #372's host ([MobileMapSnackbarLayer]).
//
// It follows A4's undo history (D11, TD10) rather than each button: every
// new delete, move and fold step shows it, whatever made the step (the node
// menu's Delete, Move…, the sheet's Fold, a drop, a key), for
// `MindMapAnimationConfig.snackbarDuration` on `clockProvider`. A new step's
// snackbar replaces the shown one; an undo, a redo and the other steps
// (task, link, layout, edit) leave it as it is. The map ⋯ menu's failed
// export shows its error here too, with no Undo.
//
// A4's state says when a step was undone (something is left to redo) but
// not whether a step that leaves nothing to redo is new or a redo of the
// last undone one: both look the same. So the phone's Redo rows redo
// through [MobileMapSnackbar.redo], which marks the change as a redo; any
// other change that adds a delete, move or fold step and leaves nothing to
// redo is new and shows its snackbar, also when it repeats the step just
// undone.
import 'dart:async';
import 'dart:convert' show jsonEncode;
import 'dart:math' as math;

import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:lucide_icons_flutter/lucide_icons.dart';
import 'package:material_ui/material_ui.dart';

import '../../mind_map/mind_map_document.dart';
import '../../state/clock.dart';
import '../../state/mind_map_animation_config.dart';
import '../../state/mind_map_controller.dart';
import '../../theme/colors.dart';
import '../../theme/typography.dart';
import '../../widgets/mind_map/mind_map_glyph.dart';

/// The snackbar's size and place (pack 374 P7): 366×48 at x12, 9 above the
/// selection sheet, or above the tab bar when no sheet shows.
const kMobileMapSnackbarHeight = 48.0;
const kMobileMapSnackbarInset = 12.0;
const kMobileMapSnackbarGap = 9.0;

/// The Undo control's tap area width (pack 374 P7: 76×48).
const _undoWidth = 76.0;

/// One snackbar the phone map shows.
@immutable
class MobileMapSnack {
  const MobileMapSnack({
    required this.message,
    required this.seq,
    this.undoLabel,
  });

  /// The one line it reads, e.g. `Deleted “Eat & drink” and 4 nodes`.
  final String message;

  /// The undo step its Undo undoes (`Delete “Eat & drink”`), or null: no
  /// Undo (an export failure).
  final String? undoLabel;

  /// Raised by each snackbar shown, so a replacement is a new one.
  final int seq;
}

/// ` and 1 node` / ` and N nodes` after a name, or empty for none (pack
/// 374: the node menu's Delete detail and the delete snackbar).
String mobileMapDescendantsText(int count) => switch (count) {
  <= 0 => '',
  1 => 'and 1 node',
  _ => 'and $count nodes',
};

/// The number of descendants of [node].
int mobileMapDescendants(MindMapNode node) {
  var n = 0;
  for (final child in node.children) {
    n += 1 + mobileMapDescendants(child);
  }
  return n;
}

/// The snackbar of map note [noteId]: null while none shows.
final mobileMapSnackbarProvider = NotifierProvider.autoDispose
    .family<MobileMapSnackbar, MobileMapSnack?, String>(MobileMapSnackbar.new);

class MobileMapSnackbar
    extends AutoDisposeFamilyNotifier<MobileMapSnack?, String> {
  Timer? _timer;
  int _seq = 0;

  /// True while [redo] runs A4's redo: the change it makes is no new step.
  bool _redoing = false;

  /// The map's fingerprint right after the shown snackbar's step, or null
  /// with no Undo. Labels repeat (two moves of one node are both
  /// `Move “X”`), so [undo] takes the step back only while the map is
  /// still exactly as that step left it.
  String? _stepPrint;

  @override
  MobileMapSnack? build(String noteId) {
    ref.onDispose(() => _timer?.cancel());
    ref.listen<MindMapControllerState>(
      mindMapControllerProvider(noteId),
      _onMap,
    );
    return null;
  }

  /// Shows [message] (with an Undo of step [undoLabel] when given) for the
  /// configured duration, replacing the shown snackbar. A zero duration
  /// shows nothing.
  void show(String message, {String? undoLabel}) {
    _timer?.cancel();
    _timer = null;
    _stepPrint = null;
    final duration = ref.read(mindMapAnimationConfigProvider).snackbarDuration;
    if (duration <= Duration.zero) {
      state = null;
      return;
    }
    state = MobileMapSnack(message: message, undoLabel: undoLabel, seq: ++_seq);
    _timer = ref.read(clockProvider).after(duration, () {
      _timer = null;
      _stepPrint = null;
      state = null;
    });
  }

  /// The snackbar's Undo: hides it and undoes its step once, if that step
  /// is still the one Undo takes back: the top undo step has its label and
  /// the map is as the step left it. After that step was undone some other
  /// way (a menu's Undo, ⌘Z), or after a later step, it undoes nothing,
  /// also when an earlier step has the same label. A second press does
  /// nothing.
  void undo() {
    final snack = state;
    final label = snack?.undoLabel;
    final stepPrint = _stepPrint;
    _stepPrint = null;
    if (snack == null || label == null) return;
    _timer?.cancel();
    _timer = null;
    state = null;
    final map = ref.read(mindMapControllerProvider(arg));
    if (map.undoLabel != label || stepPrint != _fingerprint(map)) return;
    ref.read(mindMapControllerProvider(arg).notifier).undo();
  }

  /// Redo through the phone (the node and map menus' `Redo`): A4's redo of
  /// map note [arg], whose change shows no snackbar and leaves a shown one
  /// as it is.
  void redo() {
    _redoing = true;
    try {
      ref.read(mindMapControllerProvider(arg).notifier).redo();
    } finally {
      _redoing = false;
    }
  }

  static String _fingerprint(MindMapControllerState s) =>
      '${s.doc.title}\u0000${s.doc.lines.join('\n')}\u0000'
      '${jsonEncode(s.viewState.toJson())}';

  /// A4's state changed: a new delete, move or fold step shows its
  /// snackbar. A step is new when the document or view state changed with
  /// nothing left to redo and the change is not [redo]'s; an undo always
  /// leaves a step to redo.
  void _onMap(MindMapControllerState? before, MindMapControllerState after) {
    if (before == null || _redoing) return;
    // An edit session adds no step until it ends with an add or an edit.
    if (before.editing != null || after.editing != null) return;
    if (_fingerprint(before) == _fingerprint(after)) return;
    final label = after.undoLabel;
    if (label == null || after.canRedo) return;
    final message = _messageFor(label, before.doc, after.doc);
    if (message == null) return;
    show(message, undoLabel: label);
    if (state != null) _stepPrint = _fingerprint(after);
  }

  /// The snackbar text of step [label] (pack 374 P7), or null for a step
  /// that shows none: `Deleted “X” and N nodes`, `Moved “X”`, `Folded “X”`,
  /// `Unfolded “X”`.
  static String? _messageFor(
    String label,
    MindMapDocument before,
    MindMapDocument after,
  ) {
    final open = label.indexOf('“');
    final close = label.lastIndexOf('”');
    if (open < 0 || close < open) return null;
    final name = label.substring(open, close + 1);
    final verb = label.substring(0, open).trim();
    switch (verb) {
      case 'Delete':
        final gone = before.nodes.length - after.nodes.length - 1;
        final more = mobileMapDescendantsText(gone);
        return more.isEmpty ? 'Deleted $name' : 'Deleted $name $more';
      case 'Move' || 'Indent' || 'Outdent' || 'Switch':
        return 'Moved $name';
      case 'Fold':
        return 'Folded $name';
      case 'Unfold':
        return 'Unfolded $name';
    }
    return null;
  }
}

/// The snackbar layer of map note [noteId] in the map host's Stack:
/// [kMobileMapSnackbarGap] above [bottom] (the selection sheet's height, 0
/// with no sheet, where the tab bar starts).
class MobileMapSnackbarLayer extends ConsumerWidget {
  const MobileMapSnackbarLayer({
    super.key,
    required this.noteId,
    required this.bottom,
  });

  final String noteId;
  final double bottom;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final snack = ref.watch(mobileMapSnackbarProvider(noteId));
    return Positioned(
      left: kMobileMapSnackbarInset,
      right: kMobileMapSnackbarInset,
      bottom: bottom + kMobileMapSnackbarGap,
      child: snack == null
          ? const SizedBox.shrink()
          : MobileMapSnackbarBar(
              key: ValueKey(snack.seq),
              message: snack.message,
              onUndo: snack.undoLabel == null
                  ? null
                  : ref.read(mobileMapSnackbarProvider(noteId).notifier).undo,
            ),
    );
  }
}

/// The snackbar itself (pack 374 P7): `surface5`, r10, the message (Inter
/// Tight 14 `fg0`, one line, cut with an ellipsis) and, with
/// [onUndo], `Undo` in `accent`. 48 high with a 76 wide Undo at the
/// standard text size; both grow with a larger one.
class MobileMapSnackbarBar extends StatelessWidget {
  const MobileMapSnackbarBar({super.key, required this.message, this.onUndo});

  final String message;
  final VoidCallback? onUndo;

  @override
  Widget build(BuildContext context) {
    final undo = onUndo;
    final scaler = MediaQuery.textScalerOf(context);
    final messageStyle = OmType.sans(size: 14, height: 1.2);
    final undoStyle = OmType.sans(
      size: 15,
      height: 1.2,
      weight: FontWeight.w600,
      color: OmColors.accent,
    );
    final height = math.max(
      kMobileMapSnackbarHeight,
      scaler.scale(15 * 1.2) + 28,
    );
    final undoWidth = math.max(_undoWidth, scaler.scale(_undoWidth));
    return Container(
      key: const Key('mobile-map-snackbar'),
      height: height,
      decoration: BoxDecoration(
        color: OmColors.surface5,
        borderRadius: BorderRadius.circular(10),
        boxShadow: const [
          BoxShadow(
            color: OmColors.findBarShadow,
            offset: Offset(0, 10),
            blurRadius: 28,
          ),
        ],
      ),
      child: Stack(
        children: [
          Positioned(
            left: 14,
            right: undo == null ? 14 : undoWidth + 8,
            top: 2, // Sketch sets text 1 lower than Flutter.
            bottom: 0,
            child: Semantics(
              container: true,
              liveRegion: true,
              child: Align(
                alignment: Alignment.centerLeft,
                child: Text(
                  message,
                  maxLines: 1,
                  softWrap: false,
                  overflow: TextOverflow.ellipsis,
                  style: messageStyle,
                ),
              ),
            ),
          ),
          if (undo != null)
            Positioned(
              right: 0,
              top: 0,
              bottom: 0,
              width: undoWidth,
              child: Semantics(
                key: const Key('mobile-map-snackbar-undo'),
                container: true,
                button: true,
                label: 'Undo',
                excludeSemantics: true,
                onTap: undo,
                child: GestureDetector(
                  behavior: HitTestBehavior.opaque,
                  onTap: undo,
                  child: Stack(
                    children: [
                      Positioned(
                        left: 0,
                        top: (height - 16) / 2,
                        child: const MindMapGlyph(
                          LucideIcons.undo2,
                          size: 16,
                          color: OmColors.accent,
                        ),
                      ),
                      Positioned(
                        left: 21.6,
                        top: 2,
                        bottom: 0,
                        child: Align(
                          alignment: Alignment.centerLeft,
                          widthFactor: 1,
                          child: Text(
                            'Undo',
                            maxLines: 1,
                            softWrap: false,
                            style: undoStyle,
                          ),
                        ),
                      ),
                    ],
                  ),
                ),
              ),
            ),
        ],
      ),
    );
  }
}
