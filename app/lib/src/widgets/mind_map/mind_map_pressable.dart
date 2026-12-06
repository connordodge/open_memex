// A pressable control of the Map view (Spec #349 R89; WI #359): a click,
// or Tab to it and Enter or Space, runs [MindMapPressable.onTap]. A
// keyboard focus shows an accent ring; a pointer never does.

import 'package:flutter/services.dart';
import 'package:material_ui/material_ui.dart';

import '../../theme/colors.dart';

/// Makes [child] a focusable button: [onTap] on a click, or on Enter or
/// Space while it has keyboard focus. Null [onTap] disables it (no focus,
/// no click cursor). Callers give the semantics, including the tap action:
/// a screen reader cannot activate it otherwise.
class MindMapPressable extends StatefulWidget {
  const MindMapPressable({
    super.key,
    required this.onTap,
    required this.child,
    this.radius = 6,
  });

  final VoidCallback? onTap;
  final Widget child;

  /// The corner radius of the focus ring.
  final double radius;

  @override
  State<MindMapPressable> createState() => _MindMapPressableState();
}

class _MindMapPressableState extends State<MindMapPressable> {
  bool _ring = false;

  static const _keys = <ShortcutActivator, Intent>{
    SingleActivator(LogicalKeyboardKey.enter): ActivateIntent(),
    SingleActivator(LogicalKeyboardKey.numpadEnter): ActivateIntent(),
    SingleActivator(LogicalKeyboardKey.space): ActivateIntent(),
  };

  @override
  Widget build(BuildContext context) {
    final onTap = widget.onTap;
    return FocusableActionDetector(
      enabled: onTap != null,
      includeFocusSemantics: false,
      mouseCursor: onTap == null ? MouseCursor.defer : SystemMouseCursors.click,
      shortcuts: _keys,
      actions: {
        ActivateIntent: CallbackAction<ActivateIntent>(
          onInvoke: (_) {
            widget.onTap?.call();
            return null;
          },
        ),
      },
      onShowFocusHighlight: (on) => setState(() => _ring = on),
      child: GestureDetector(
        behavior: HitTestBehavior.opaque,
        excludeFromSemantics: true,
        onTap: onTap,
        child: DecoratedBox(
          position: DecorationPosition.foreground,
          decoration: _ring
              ? BoxDecoration(
                  borderRadius: BorderRadius.circular(widget.radius),
                  border: Border.all(color: OmColors.accent, width: 1.5),
                )
              : const BoxDecoration(),
          child: widget.child,
        ),
      ),
    );
  }
}
