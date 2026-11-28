// WI #206 (A0, ruling D26): the Backups sheet's shared primitives, moved
// out of the #315 sheet (`backups_sheet_widgets.dart`) and made public with
// their bodies unchanged: the focusable press target, the sheet button, the
// icon button, the card disc and spinner, the switch, the keep stepper, the
// radio, the menu panel and its items, and the small text helpers. The
// destinations sheet (U1a-U3) imports them and never copies them. Frozen
// after A0: changes by ruling only, like the Keys.
//
// `Switch`, `Radio` and `MenuItem` share names with Flutter widgets: an
// importer hides those from `material_ui`.
import 'dart:math' as math;

import 'package:lucide_icons_flutter/lucide_icons.dart';
import 'package:material_ui/material_ui.dart' hide Radio, Switch;

import '../../state/backup_models.dart';
import '../../theme/colors.dart';
import '../../theme/typography.dart';
import '../atoms.dart';
import 'backup_keys.dart';

// The keep stepper's cells (pack 325, "Mismatches").
const _keepDecKey = Key('backups-keep-dec');
const _keepIncKey = Key('backups-keep-inc');

/// Card and disc border of an error state (pack 325 `dangerLine`).
final dangerLine = OmColors.danger.withAlpha(77);

/// Card and disc border of a warning state (pack 325 `warnLine`).
final warnLine = OmColors.warn.withAlpha(77);

TextStyle get smallStyle =>
    OmType.sans(size: 12, height: 1.5, color: OmColors.fg2);

Widget small(String text) => Text(text, style: smallStyle);

/// A control's whole box as one focusable, labelled press target: Tab
/// reaches it, Enter and Space activate it, and its semantics carry the
/// label, the role and the enabled state. Disabled when [onPressed] is null:
/// still focusable, so a screen reader finds it, but nothing activates it.
class Pressable extends StatefulWidget {
  const Pressable({
    super.key,
    required this.label,
    required this.onPressed,
    required this.child,
    this.handlesTap = true,
    this.toggled,
    this.checked,
    this.radius = 6,
  });

  final String label;
  final VoidCallback? onPressed;
  final Widget child;

  /// False when [child] takes its own taps (an [OmButton]).
  final bool handlesTap;

  /// A switch's state.
  final bool? toggled;

  /// A radio row's state.
  final bool? checked;

  /// The focus ring's corner radius.
  final double radius;

  @override
  State<Pressable> createState() => _PressableState();
}

class _PressableState extends State<Pressable> {
  bool _focusRing = false;

  Object? _activate([Intent? _]) {
    widget.onPressed?.call();
    return null;
  }

  @override
  Widget build(BuildContext context) {
    final enabled = widget.onPressed != null;
    Widget child = ExcludeSemantics(child: widget.child);
    if (widget.handlesTap) {
      child = GestureDetector(
        behavior: HitTestBehavior.opaque,
        onTap: widget.onPressed,
        child: child,
      );
    }
    return Semantics(
      container: true,
      button: widget.toggled == null && widget.checked == null,
      enabled: enabled,
      toggled: widget.toggled,
      checked: widget.checked,
      inMutuallyExclusiveGroup: widget.checked == null ? null : true,
      label: widget.label,
      onTap: widget.onPressed,
      child: FocusableActionDetector(
        // A disabled control stays reachable with Tab (its state is read
        // out as disabled); Enter and Space then do nothing.
        mouseCursor: enabled && widget.handlesTap
            ? SystemMouseCursors.click
            : MouseCursor.defer,
        onShowFocusHighlight: (on) => setState(() => _focusRing = on),
        actions: {
          ActivateIntent: CallbackAction<ActivateIntent>(onInvoke: _activate),
          ButtonActivateIntent: CallbackAction<ButtonActivateIntent>(
            onInvoke: _activate,
          ),
        },
        child: DecoratedBox(
          position: DecorationPosition.foreground,
          decoration: BoxDecoration(
            border: _focusRing ? Border.all(color: OmColors.accent) : null,
            borderRadius: BorderRadius.circular(widget.radius),
          ),
          child: child,
        ),
      ),
    );
  }
}

/// An [OmButton] that Tab reaches and Enter and Space press. Its height
/// grows with the text scale (a minimum, never a fixed box).
class SheetButton extends StatelessWidget {
  const SheetButton({
    super.key,
    required this.label,
    required this.onPressed,
    this.kind = OmButtonKind.primary,
    this.icon,
    this.small = false,
  });

  final String label;
  final VoidCallback? onPressed;
  final OmButtonKind kind;
  final IconData? icon;

  /// The small ghost button (24 high, 12 px label).
  final bool small;

  @override
  Widget build(BuildContext context) {
    final fontSize = small ? 12.0 : 13.0;
    final size = math.max(
      small ? 24.0 : 30.0,
      MediaQuery.textScalerOf(context).scale(fontSize) * 1.5 + 4,
    );
    return Pressable(
      label: label,
      onPressed: onPressed,
      handlesTap: false,
      child: OmButton(
        onPressed: onPressed,
        kind: kind,
        size: size,
        label: label,
        icon: icon,
        dense: small,
      ),
    );
  }
}

/// A 24 px square icon button (radius 5, surface3 on hover).
class IconBtn extends StatefulWidget {
  const IconBtn({
    super.key,
    required this.icon,
    required this.iconSize,
    required this.label,
    required this.onTap,
  });

  final IconData icon;
  final double iconSize;
  final String label;
  final VoidCallback onTap;

  @override
  State<IconBtn> createState() => _IconBtnState();
}

class _IconBtnState extends State<IconBtn> {
  bool _hover = false;

  @override
  Widget build(BuildContext context) {
    return Pressable(
      label: widget.label,
      onPressed: widget.onTap,
      radius: 5,
      child: MouseRegion(
        onEnter: (_) => setState(() => _hover = true),
        onExit: (_) => setState(() => _hover = false),
        child: Container(
          width: 24,
          height: 24,
          alignment: Alignment.center,
          decoration: BoxDecoration(
            color: _hover ? OmColors.surface3 : Colors.transparent,
            borderRadius: BorderRadius.circular(5),
          ),
          child: Icon(widget.icon, size: widget.iconSize, color: OmColors.fg2),
        ),
      ),
    );
  }
}

/// The status card's look: normal, ok, running, error or warning.
enum Tone { normal, ok, running, error, warn }

/// The card's 36 px icon disc.
class Disc extends StatelessWidget {
  const Disc({super.key, required this.tone, required this.icon});

  final Tone tone;
  final IconData icon;

  @override
  Widget build(BuildContext context) {
    final (fill, line, fg) = switch (tone) {
      Tone.normal => (OmColors.surface2, OmColors.line2, OmColors.fg1),
      Tone.ok => (
        OmColors.successBg,
        OmColors.accent.withAlpha(77),
        OmColors.accent,
      ),
      Tone.running => (
        OmColors.infoBg,
        OmColors.info.withAlpha(77),
        OmColors.info,
      ),
      Tone.error => (OmColors.dangerBg, dangerLine, OmColors.danger),
      Tone.warn => (OmColors.warnBg, warnLine, OmColors.warn),
    };
    return Container(
      width: 36,
      height: 36,
      alignment: Alignment.center,
      decoration: BoxDecoration(
        shape: BoxShape.circle,
        color: fill,
        border: Border.all(color: line),
      ),
      child: tone == Tone.running
          ? Spinner(icon: icon, color: fg)
          : Icon(icon, size: 16, color: fg),
    );
  }
}

/// The running disc's turning loader (still when animations are off).
class Spinner extends StatefulWidget {
  const Spinner({super.key, required this.icon, required this.color});

  final IconData icon;
  final Color color;

  @override
  State<Spinner> createState() => _SpinnerState();
}

class _SpinnerState extends State<Spinner> with SingleTickerProviderStateMixin {
  late final AnimationController _turns = AnimationController(
    vsync: this,
    duration: const Duration(milliseconds: 1000),
  );

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    if (MediaQuery.disableAnimationsOf(context)) {
      _turns.stop();
    } else {
      _turns.repeat();
    }
  }

  @override
  void dispose() {
    _turns.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) => RotationTransition(
    turns: _turns,
    child: Icon(widget.icon, size: 16, color: widget.color),
  );
}

/// A section eyebrow (`SETTINGS`, `ON <SERVER>`).
Widget eyebrow(String text) => Text(text, style: OmType.eyebrow());

/// "back up automatically": a 32 x 18 switch.
class Switch extends StatelessWidget {
  const Switch({
    super.key,
    required this.value,
    required this.label,
    required this.onChanged,
  });

  final bool value;
  final String label;
  final VoidCallback onChanged;

  @override
  Widget build(BuildContext context) {
    return Pressable(
      label: label,
      toggled: value,
      onPressed: onChanged,
      radius: 9,
      child: Container(
        width: 32,
        height: 18,
        padding: const EdgeInsets.symmetric(horizontal: 2),
        alignment: value ? Alignment.centerRight : Alignment.centerLeft,
        decoration: BoxDecoration(
          color: value ? OmColors.accentDeep : OmColors.surface4,
          border: Border.all(
            color: value ? OmColors.accent.withAlpha(115) : OmColors.line2,
          ),
          borderRadius: BorderRadius.circular(9),
        ),
        child: Container(
          width: 12,
          height: 12,
          decoration: BoxDecoration(
            shape: BoxShape.circle,
            color: value ? OmColors.accent : OmColors.fg2,
          ),
        ),
      ),
    );
  }
}

/// The keep stepper: −, the value field (`backups-keep`), +.
class KeepStepper extends StatelessWidget {
  const KeepStepper({
    super.key,
    required this.keep,
    required this.controller,
    required this.focusNode,
    required this.onStep,
    required this.onSubmit,
  });

  /// Its width: two 28 px cells, the 46 px field and the border.
  static const width = 104.0;

  final int keep;
  final TextEditingController controller;
  final FocusNode focusNode;
  final void Function(int delta) onStep;
  final VoidCallback onSubmit;

  Widget _cell(Key key, String glyph, String label, VoidCallback? onPressed) {
    return Pressable(
      key: key,
      label: label,
      onPressed: onPressed,
      radius: 5,
      child: Opacity(
        opacity: onPressed == null ? 0.4 : 1,
        child: Container(
          constraints: const BoxConstraints(minWidth: 28, minHeight: 28),
          alignment: Alignment.center,
          child: Text(
            glyph,
            style: OmType.sans(size: 16, height: 1, color: OmColors.fg1),
          ),
        ),
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    return DecoratedBox(
      decoration: BoxDecoration(
        color: OmColors.surface3,
        border: Border.all(color: OmColors.line2),
        borderRadius: BorderRadius.circular(6),
      ),
      child: Padding(
        // Inside the border, so the cells never paint over it.
        padding: const EdgeInsets.all(1),
        child: Row(
          mainAxisSize: MainAxisSize.min,
          children: [
            _cell(
              _keepDecKey,
              '−',
              'keep one fewer backup',
              keep > backupKeepMin ? () => onStep(-1) : null,
            ),
            Container(
              width: 46,
              constraints: const BoxConstraints(minHeight: 28),
              alignment: Alignment.center,
              decoration: BoxDecoration(
                color: OmColors.surface2,
                border: Border.symmetric(
                  vertical: BorderSide(color: OmColors.line2),
                ),
              ),
              child: MergeSemantics(
                child: Semantics(
                  label: 'keep',
                  child: TextField(
                    key: backupsKeepKey,
                    controller: controller,
                    focusNode: focusNode,
                    textAlign: TextAlign.center,
                    keyboardType: TextInputType.number,
                    textInputAction: TextInputAction.done,
                    style: OmType.mono(size: 12.5, color: OmColors.fg0),
                    cursorColor: OmColors.accent,
                    decoration: const InputDecoration.collapsed(hintText: null),
                    onSubmitted: (_) => onSubmit(),
                  ),
                ),
              ),
            ),
            _cell(
              _keepIncKey,
              '+',
              'keep one more backup',
              keep < backupKeepMax ? () => onStep(1) : null,
            ),
          ],
        ),
      ),
    );
  }
}

/// The picking list's radio (14 px; selected: accent ring and 7 px dot).
class Radio extends StatelessWidget {
  const Radio({super.key, required this.selected});

  final bool selected;

  @override
  Widget build(BuildContext context) {
    return Container(
      width: 14,
      height: 14,
      alignment: Alignment.center,
      decoration: BoxDecoration(
        shape: BoxShape.circle,
        border: Border.all(color: selected ? OmColors.accent : OmColors.fg2),
      ),
      child: selected
          ? Container(
              width: 7,
              height: 7,
              decoration: const BoxDecoration(
                shape: BoxShape.circle,
                color: OmColors.accent,
              ),
            )
          : null,
    );
  }
}

/// One destination menu item.
class MenuItem {
  const MenuItem({
    required this.key,
    required this.label,
    required this.current,
    required this.onTap,
  });

  final Key key;
  final String label;
  final bool current;
  final VoidCallback onTap;
}

/// The destination menu (B2-9): the discovered destinations, a separator,
/// then "choose folder…".
class MenuPanel extends StatelessWidget {
  const MenuPanel({super.key, required this.providers, required this.choose});

  final List<MenuItem> providers;
  final MenuItem choose;

  Widget _item(MenuItem item) {
    return Pressable(
      key: item.key,
      label: item.label,
      onPressed: item.onTap,
      radius: 4,
      child: Container(
        constraints: const BoxConstraints(minHeight: 30),
        padding: const EdgeInsets.symmetric(horizontal: 10),
        alignment: Alignment.centerLeft,
        decoration: BoxDecoration(
          color: item.current ? OmColors.surface4 : Colors.transparent,
          borderRadius: BorderRadius.circular(4),
        ),
        child: Row(
          children: [
            if (item.current) ...[
              const Icon(LucideIcons.check, size: 12, color: OmColors.fg0),
              const SizedBox(width: 10),
            ],
            Expanded(
              child: Text(
                item.label,
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
                style: OmType.sans(
                  size: 13,
                  color: item.current ? OmColors.fg0 : OmColors.fg1,
                ),
              ),
            ),
          ],
        ),
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    return Container(
      width: 300,
      padding: const EdgeInsets.all(4),
      decoration: BoxDecoration(
        color: OmColors.surface3,
        border: Border.all(color: OmColors.line3),
        borderRadius: BorderRadius.circular(6),
        boxShadow: [
          BoxShadow(
            color: OmColors.dialogShadow.withAlpha(128),
            offset: const Offset(0, 12),
            blurRadius: 32,
          ),
        ],
      ),
      child: Column(
        mainAxisSize: MainAxisSize.min,
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          for (final item in providers) _item(item),
          if (providers.isNotEmpty)
            Container(
              height: 1,
              margin: const EdgeInsets.symmetric(vertical: 4),
              color: OmColors.line2,
            ),
          _item(choose),
        ],
      ),
    );
  }
}
