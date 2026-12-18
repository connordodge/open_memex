// The phone map's slots (WI #372, Spec #349): the "filled one line in place"
// pattern of `mobile/shell/mobile_slots.dart`. #373 fills the edit slot, #374
// the menu slot. Unwired (null): a tap on the selected node does nothing,
// `+ Child`, `+ Sibling` and the sheet's `⋯` draw disabled, and the nav bar
// has no `⋯`.
import 'package:flutter/widgets.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import 'mobile_map_edit.dart' show mobileMapEdit;
import 'mobile_map_menus.dart' show showMobileMapMenus;

/// What the map asks its edit slot to do with a node.
enum MobileMapEditAction {
  /// Edit the node's text (a tap on the selected node).
  edit,

  /// Add a child under the node and edit it (`+ Child`).
  addChild,

  /// Add a sibling below the node and edit it (`+ Sibling`).
  addSibling,
}

/// The edit slot: [action] on the node at index path [path] (`[]` is the
/// central node) of map note [noteId].
typedef MobileMapEditSlot = void Function(
  BuildContext context,
  String noteId,
  List<int> path,
  MobileMapEditAction action,
);

/// The map's edit slot (#373 fills it: `mobileMapEdit`). Null: unwired.
final mobileMapEditSlotProvider = Provider<MobileMapEditSlot?>(
  (ref) => mobileMapEdit,
);

/// The menu slot: the node `⋯` menu of the node at index path [path], or the
/// map `⋯` menu when [path] is null, of map note [noteId].
typedef MobileMapMenuSlot = void Function(
  BuildContext context,
  String noteId,
  List<int>? path,
);

/// The map's menu slot (#374 fills it). Null: unwired.
final mobileMapMenuSlotProvider = Provider<MobileMapMenuSlot?>(
  (ref) => showMobileMapMenus, // #374
);
