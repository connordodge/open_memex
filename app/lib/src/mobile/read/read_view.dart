// WI #260 (B3, Spec #248 Req 31-37): the read view of a note.
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:material_ui/material_ui.dart';

/// The read view of note [noteId] (frozen constructor `ReadView(noteId:)`).
/// It renders `editorControllerProvider.contentMd` of the loaded, visible
/// note (D13). [onCreateFromUnresolved] is called with an unresolved
/// Wikilink's title when the person taps Create in its prompt (ruling Q1;
/// B6 wires it); null: Create only closes the prompt.
class ReadView extends ConsumerStatefulWidget {
  const ReadView({
    super.key,
    required this.noteId,
    this.onCreateFromUnresolved,
  });

  final String noteId;
  final void Function(String title)? onCreateFromUnresolved;

  @override
  ConsumerState<ReadView> createState() => _ReadViewState();
}

class _ReadViewState extends ConsumerState<ReadView> {
  @override
  Widget build(BuildContext context) => const SizedBox.shrink();
}
