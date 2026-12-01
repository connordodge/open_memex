import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:material_ui/material_ui.dart';

import '../../state/vault_state.dart';

// Skeleton (#261 red): the frozen constructor, the slots B5, B6, B7 and B8
// fill and the person-section helpers, with no behavior yet.

/// The keyboard row's leading slot (B5 fills it, one line, in place, with
/// `AccessoryBar(controller:, onAddPhoto:)`): [controller] is the editor
/// field's own controller; [onAddPhoto] runs [mobileAddPhotoProvider] for
/// the open note. Null: the row holds only "Done".
typedef MobileAccessoryBarSlot = Widget Function(
  TextEditingController controller,
  VoidCallback onAddPhoto,
);

final mobileAccessoryBarSlotProvider = Provider<MobileAccessoryBarSlot?>(
  (ref) => null,
);

/// What "add photo" does for note [noteId], inserting into [controller]
/// (B8 fills it, one line, in place). Null: nothing.
typedef MobileAddPhoto = void Function(
  String noteId,
  TextEditingController controller,
);

final mobileAddPhotoProvider = Provider<MobileAddPhoto?>((ref) => null);

/// A slot of the editor that shows something for note [noteId].
typedef MobileEditorNoteSlot = Widget Function(String noteId);

/// The title and menu slot above the field (B6 fills it, one line, in
/// place). Null: the editor's own title.
final mobileEditorTitleSlotProvider = Provider<MobileEditorNoteSlot?>(
  (ref) => null,
);

/// The conflict view slot below the title (B7 fills it, one line, in
/// place). Null: none.
final mobileEditorConflictSlotProvider = Provider<MobileEditorNoteSlot?>(
  (ref) => null,
);

/// The photo strip slot above the keyboard row (B8 fills it, one line, in
/// place, with `PhotoStrip(vault:, noteId:)`). Null: none.
typedef MobilePhotoStripSlot = Widget Function(
  HostedVaultRef vault,
  String noteId,
);

final mobilePhotoStripSlotProvider = Provider<MobilePhotoStripSlot?>(
  (ref) => null,
);

/// The suffix of note [noteId]'s "Not saved to `<server>` yet" pill (B8
/// fills it, one line, in place: " · 1 photo"). Empty: none.
final mobileSavePillSuffixProvider = Provider.family<String, String>(
  (ref, noteId) => '',
);

/// The person section of note body [body]: the text the editor field shows
/// (`split`; the footer is never part of it).
String mobilePersonText(String body, {required bool isDaily}) => '';

/// [body] with its person section replaced by [person] (`join`): the
/// footer is kept.
String mobileBodyWithPerson(
  String body,
  String person, {
  required bool isDaily,
}) => '';

/// The Mobile app's plain markdown editor of note [noteId] (Req 38).
/// [onDone] leaves it.
class MobileEditor extends ConsumerStatefulWidget {
  const MobileEditor({super.key, required this.noteId, required this.onDone});

  final String noteId;
  final VoidCallback onDone;

  @override
  ConsumerState<MobileEditor> createState() => _MobileEditorState();
}

class _MobileEditorState extends ConsumerState<MobileEditor> {
  @override
  Widget build(BuildContext context) => const SizedBox.shrink();
}
