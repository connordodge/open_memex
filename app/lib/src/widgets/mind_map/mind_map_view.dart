// The desktop Map view (Spec #349 R10, R25, R33, R36, R37, R43, R52-R55,
// R89-R91, TD9; rulings D14, D16, D17, D18; WI #359), Key `mind-map-view`.

import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:material_ui/material_ui.dart';

/// Every `layoutMindMap` run the Map view makes (TD9: a pan or a zoom runs
/// none). A test-only work counter, never read by production code.
int debugMindMapLayoutRuns = 0;

/// The Map view of mind map note [noteId].
class MindMapView extends ConsumerStatefulWidget {
  const MindMapView({super.key, required this.noteId});

  final String noteId;

  @override
  ConsumerState<MindMapView> createState() => _MindMapViewState();
}

class _MindMapViewState extends ConsumerState<MindMapView> {
  @override
  Widget build(BuildContext context) => const SizedBox.shrink();
}
