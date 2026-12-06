// Arrow navigation on a laid-out mind map (Spec #349 R29, ruling D13; WI
// #360): a pure function over A3's MindMapLayout. Only visible nodes are
// ever chosen (folded-away ones are not laid out).

import 'mind_map_layout.dart';

/// An arrow key's direction.
enum MindMapDirection { up, down, left, right }

/// The node an arrow in [direction] moves the selection to from the node
/// at index path [path] (`[]` = central), or null when it stays.
///
/// ↑ / ↓: the previous / next sibling on the same side; at the ends, the
/// nearest visible node above / below on the same side. ← / →: toward the
/// central node / into the first visible child, mirrored on the left
/// side. From the central node → goes to the first right main branch and
/// ← to the first left one.
List<int>? neighbour(
  MindMapLayout layout,
  List<int> path,
  MindMapDirection direction,
) => null;
