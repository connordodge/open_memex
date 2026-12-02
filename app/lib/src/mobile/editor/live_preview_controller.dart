// WI #304 (Spec #299 Reqs 1-7, 9, 10, 18, 22; rulings D7, D16, D17): the
// mobile editor field's live-preview controller.
//
// Skeleton (test author, red mode): signatures only. The implementer fills
// in the behaviour; see the WI for the contract.
import 'package:material_ui/material_ui.dart';

/// The mobile editor field's controller (Spec #299 Req 1): draws the field's
/// markdown rendered in place, with markup hidden (zero width, its
/// characters kept) except around the caret or selection while the field
/// has focus.
class LivePreviewController extends TextEditingController {
  LivePreviewController({super.text});

  /// Whether the field has focus (D7: the editor's focus listener sets it).
  /// Without focus nothing is revealed. A change notifies listeners with the
  /// value unchanged.
  bool get focused => false;
  set focused(bool value) {}

  /// Keeps the revealed set as it is now: later selection changes don't
  /// change it until [thawReveal]. Never changes the value.
  void freezeReveal() {}

  /// Ends [freezeReveal]: the reveal follows the current selection again,
  /// and listeners are notified with the value unchanged.
  void thawReveal() {}
}
