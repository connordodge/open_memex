// WI #308 (Spec #299 Req 19, ruling D10): the iPad hardware keyboard's Tab
// and Shift-Tab in the mobile editor field.
import 'package:flutter/services.dart';
import 'package:flutter/widgets.dart';

import '../../editor/editor_rows.dart' show SegmentSelection;
import 'accessory_edits.dart' show indentLines;

/// The field value after a hardware Tab ([outdent] false) or Shift-Tab on
/// [value]: [indentLines] over its text and selection (the desktop's
/// Source-mode list rule), with the selection it gives. Null when nothing
/// changes: no list item is touched, the selection is invalid, or the
/// field composes (no edit is made while composing, ruling D6).
TextEditingValue? mobileTabEdit(
  TextEditingValue value, {
  required bool outdent,
}) {
  final selection = value.selection;
  if (!selection.isValid) return null;
  if (value.composing.isValid && !value.composing.isCollapsed) return null;
  final edit = indentLines(
    value.text,
    SegmentSelection(
      baseOffset: selection.baseOffset,
      extentOffset: selection.extentOffset,
    ),
    outdent: outdent,
  );
  if (edit == null) return null;
  final after = edit.selection;
  return TextEditingValue(
    text: edit.apply(value.text),
    selection: after == null
        ? TextSelection.collapsed(offset: edit.start)
        : TextSelection(
            baseOffset: after.baseOffset,
            extentOffset: after.extentOffset,
          ),
  );
}

/// The key layer around the mobile editor field (ruling D10). It consumes
/// only Tab and Shift-Tab (key down and key repeat) and the
/// [NextFocusIntent] and [PreviousFocusIntent] they map to: Tab indents and
/// Shift-Tab outdents the list items the caret or selection touches, as one
/// write of [controller]'s value ([mobileTabEdit]), and only while
/// [editable]. The key is consumed either way, so it never moves the focus
/// and never goes back to iOS to be typed as a tab character. Every other
/// key (Return, Backspace, the arrows) passes through untouched: iOS sends
/// a hardware Return and Backspace as text input (Spec #296 TD2).
class MobileHardwareKeys extends StatelessWidget {
  const MobileHardwareKeys({
    super.key,
    required this.controller,
    required this.editable,
    required this.child,
  });

  final TextEditingController controller;
  final bool editable;
  final Widget child;

  static const _tab = SingleActivator(LogicalKeyboardKey.tab);
  static const _shiftTab = SingleActivator(LogicalKeyboardKey.tab, shift: true);

  KeyEventResult _onKeyEvent(FocusNode node, KeyEvent event) {
    final keyboard = HardwareKeyboard.instance;
    final bool outdent;
    if (_tab.accepts(event, keyboard)) {
      outdent = false;
    } else if (_shiftTab.accepts(event, keyboard)) {
      outdent = true;
    } else {
      return KeyEventResult.ignored;
    }
    if (editable) {
      final next = mobileTabEdit(controller.value, outdent: outdent);
      if (next != null) controller.value = next;
    }
    return KeyEventResult.handled;
  }

  @override
  Widget build(BuildContext context) => Actions(
    actions: <Type, Action<Intent>>{
      NextFocusIntent: DoNothingAction(),
      PreviousFocusIntent: DoNothingAction(),
    },
    child: Focus(
      canRequestFocus: false,
      skipTraversal: true,
      includeSemantics: false,
      onKeyEvent: _onKeyEvent,
      child: child,
    ),
  );
}
