// The phone map's chrome state (WI #372, Spec #349 R23, R61, P2): which notes
// open as a map, and when the shell's tab bar hides (while a node is
// selected, #372, or dragged, #375).
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../editor_controller.dart';
import 'mobile_selection.dart';

/// Whether the phone map hides the shell's bottom tab bar (#375 sets it
/// while a node is dragged). The shell reads it through
/// [mobileMapTabBarHiddenProvider].
final mobileMapChromeHiddenProvider = StateProvider<bool>((ref) => false);

/// How many phone map selection sheets are up: the sheet counts itself in
/// while it is shown ([MobileMapSheetsUp.up]) and out once it is gone.
final mobileMapSheetsUpProvider = NotifierProvider<MobileMapSheetsUp, int>(
  MobileMapSheetsUp.new,
);

/// The count behind [mobileMapSheetsUpProvider].
class MobileMapSheetsUp extends Notifier<int> {
  @override
  int build() => 0;

  /// A selection sheet came up.
  void up() => state++;

  /// A selection sheet went away.
  void down() {
    if (state > 0) state--;
  }
}

/// Whether the shell hides its bottom tab bar for the phone map (P2): while
/// a selection sheet is up (a node is selected) or the map asks
/// ([mobileMapChromeHiddenProvider]).
final mobileMapTabBarHiddenProvider = Provider<bool>(
  (ref) =>
      ref.watch(mobileMapChromeHiddenProvider) ||
      ref.watch(mobileMapSheetsUpProvider) > 0,
);

/// Whether note [noteId] opens on the phone as its map (TD14, R23): the copy
/// of it the selection last read (the editor's loaded copy) has the
/// `mind-map` role. Read again whenever the selection or the editor changes,
/// so a note screen switches to the map once its note has loaded.
final mobileNoteIsMapProvider = Provider.autoDispose.family<bool, String>((
  ref,
  noteId,
) {
  ref.watch(mobileSelectionProvider);
  ref.watch(editorControllerProvider);
  return ref.read(mobileSelectionProvider.notifier).lastRead(noteId)?.role ==
      'mind-map';
});
