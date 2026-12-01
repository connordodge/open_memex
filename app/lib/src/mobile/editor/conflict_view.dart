import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:material_ui/material_ui.dart';

/// The Mobile app's version conflict view of note [noteId] (A4.5, Req 45),
/// shown in the editor's conflict slot (`mobileEditorConflictSlotProvider`).
///
/// Skeleton (WI #264 red mode): shows nothing yet.
class ConflictView extends ConsumerStatefulWidget {
  const ConflictView({super.key, required this.noteId});

  final String noteId;

  @override
  ConsumerState<ConflictView> createState() => _ConflictViewState();
}

class _ConflictViewState extends ConsumerState<ConflictView> {
  @override
  Widget build(BuildContext context) => const SizedBox.shrink();
}
