// WI #206 (A0, ruling D13, D18): the destination row's seam. WI #214 (U1b,
// Spec #197 R38-R42, rulings D13, D18, D25, D26, D29, D32, D33) fills it: the
// row (leading icon, title, path, schedule line, last attempt, next run), its
// strip and its menu (back up now, edit…, remove…), as design pack 214.md
// draws them (boards A1 · 2, A2, A4 · 2, A5 · 2, A5 · 3, A6 · 4).
//
// The row container's Key (`backupDestinationRowKey`) leaves the strip out;
// the strip has its own Key, and the menu button's Key wraps its hit box. The
// row body has no action (D18): only the menu button does anything.
import 'dart:async';

import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:lucide_icons_flutter/lucide_icons.dart';
import 'package:material_ui/material_ui.dart';

import '../../state/backup_controller.dart';
import '../../state/backup_messages.dart';
import '../../state/backup_models.dart';
import '../../state/backup_schedule.dart';
import '../../state/clock.dart';
import '../../state/hosted_identity.dart';
import '../../state/vault_ref.dart';
import '../../theme/colors.dart';
import '../../theme/typography.dart';
import '../dialog_button.dart' show keyboardButtonShortcuts;
import 'backup_keys.dart';
import 'backup_sheet_primitives.dart' show Pressable;
import 'destination_row_copy.dart';
import 'remove_destination_dialog.dart';

// Row geometry (pack 214, "Row").
const double _padTop = 12;
const double _padRight = 10;
const double _padBottom = 12;
const double _padLeft = 14;
const double _gap = 12;
const double _iconBox = 28;
const double _menuBox = 28;

/// One destination of [vault] in the Backups sheet (R38-R42).
class DestinationRow extends ConsumerStatefulWidget {
  const DestinationRow({
    super.key,
    required this.vault,
    required this.destination,
  });

  final VaultRef vault;
  final DestinationView destination;

  @override
  ConsumerState<DestinationRow> createState() => _DestinationRowState();
}

class _DestinationRowState extends ConsumerState<DestinationRow> {
  final _menu = OverlayPortalController();
  final _menuLink = LayerLink();
  final _menuGroup = Object();
  bool _menuOpen = false;
  bool _menuHover = false;

  /// A "back up now" this row started has not ended yet: a second press
  /// starts nothing.
  bool _busy = false;

  DestinationView get _d => widget.destination;

  @override
  void didUpdateWidget(DestinationRow oldWidget) {
    super.didUpdateWidget(oldWidget);
    // The row went offline (asOf set): this build drops the menu button and
    // its portal, and neither onExit nor the portal reports it. Forget the
    // open and hover state now, so the button comes back plain and its
    // first press opens the menu. The portal is torn down with the button,
    // so the controller is left hidden without a hide() call.
    if (oldWidget.destination.asOf == null && widget.destination.asOf != null) {
      _menuOpen = false;
      _menuHover = false;
    }
  }

  /// The server the strips name: the server destination's own, or the
  /// hosted vault's saved server.
  String _serverName() {
    final place = _d.place;
    if (place is ServerPlace) return place.serverName;
    final vault = widget.vault;
    return switch (vault) {
      HostedVaultRef(:final serverId) => ref.watch(
        hostedServerNameProvider(serverId),
      ),
      LocalVaultRef() => 'the server',
    };
  }

  void _openMenu() {
    if (_menuOpen) return;
    setState(() => _menuOpen = true);
    _menu.show();
  }

  void _closeMenu() {
    if (!_menuOpen) return;
    setState(() => _menuOpen = false);
    _menu.hide();
  }

  Future<void> _backUpNow() async {
    if (_busy) return;
    _busy = true;
    _closeMenu();
    try {
      await ref
          .read(backupsControllerProvider.notifier)
          .backUpDestinationNow(widget.vault, _d.id);
    } finally {
      _busy = false;
    }
  }

  void _edit() {
    _closeMenu();
    ref.read(backupSheetRouteProvider.notifier).state = BackupSheetEdit(_d.id);
  }

  void _remove() {
    _closeMenu();
    // U2's dialog performs the removal itself (L-214-1): the row only asks.
    unawaited(
      showRemoveDestinationDialog(
        context,
        vault: widget.vault,
        destination: _d,
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final now = ref.watch(clockProvider).now();
    final offsetAt = ref.watch(utcOffsetAtProvider);
    final d = _d;
    final hasMenu = d.asOf == null;
    final strip = destinationStrip(
      d,
      vault: widget.vault,
      serverName: _serverName(),
      now: now,
      offsetAt: offsetAt,
    );
    final menuSpace = hasMenu ? _gap + _menuBox : 0.0;
    return Column(
      mainAxisSize: MainAxisSize.min,
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        Semantics(
          container: true,
          child: Padding(
            key: backupDestinationRowKey(d.id),
            padding: EdgeInsets.fromLTRB(
              _padLeft,
              _padTop,
              _padRight,
              strip == null ? _padBottom : 0,
            ),
            child: Row(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                _LeadingIcon(place: d.place),
                const SizedBox(width: _gap),
                Expanded(child: _body(d, now, offsetAt)),
                if (hasMenu) ...[const SizedBox(width: _gap), _menuButton()],
              ],
            ),
          ),
        ),
        if (strip case (final tone, final text))
          Padding(
            padding: EdgeInsets.fromLTRB(
              _padLeft + _iconBox + _gap,
              8,
              _padRight + menuSpace,
              _padBottom,
            ),
            child: _Strip(
              key: backupDestinationStripKey(d.id),
              tone: tone,
              text: text,
            ),
          ),
      ],
    );
  }

  Widget _body(DestinationView d, DateTime now, UtcOffsetAt offsetAt) {
    final (attempt, attemptText) = destinationLastAttempt(d, now, offsetAt);
    final next = destinationNextText(d, now, offsetAt);
    final meta = OmType.sans(size: 12.5, height: 1.5, color: OmColors.fg2);
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        Row(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Expanded(
              child: Padding(
                padding: const EdgeInsets.only(top: 1.4),
                child: Text(
                  destinationTitle(d.place),
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: OmType.sans(size: 14, height: 1.4),
                ),
              ),
            ),
            const SizedBox(width: _gap),
            _LastAttempt(
              key: backupDestinationStatusKey(d.id),
              attempt: attempt,
              text: attemptText,
            ),
          ],
        ),
        Text(
          destinationPathLine(d.place, widget.vault),
          maxLines: 1,
          overflow: TextOverflow.ellipsis,
          style: OmType.mono(size: 11, height: 1.5, color: OmColors.fg2),
        ),
        const SizedBox(height: 3),
        Row(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Expanded(child: Text(destinationScheduleLine(d), style: meta)),
            const SizedBox(width: _gap),
            KeyedSubtree(
              key: backupDestinationNextKey(d.id),
              child: next == null
                  ? const SizedBox.shrink()
                  : Text(next, textAlign: TextAlign.right, style: meta),
            ),
          ],
        ),
      ],
    );
  }

  Widget _menuButton() {
    final on = _menuHover || _menuOpen;
    return Actions(
      // Escape closes the open menu, not the sheet.
      actions: _menuOpen
          ? {
              DismissIntent: CallbackAction<DismissIntent>(
                onInvoke: (_) {
                  _closeMenu();
                  return null;
                },
              ),
            }
          : const <Type, Action<Intent>>{},
      child: TapRegion(
        groupId: _menuGroup,
        child: OverlayPortal(
          controller: _menu,
          overlayChildBuilder: _menuOverlay,
          child: CompositedTransformTarget(
            link: _menuLink,
            child: Shortcuts(
              shortcuts: keyboardButtonShortcuts,
              child: Pressable(
                key: backupDestinationMenuKey(_d.id),
                label: destinationMenuLabel(_d.place),
                onPressed: _menuOpen ? _closeMenu : _openMenu,
                child: MouseRegion(
                  onEnter: (_) => setState(() => _menuHover = true),
                  onExit: (_) => setState(() => _menuHover = false),
                  child: Container(
                    width: _menuBox,
                    height: _menuBox,
                    alignment: Alignment.center,
                    decoration: BoxDecoration(
                      color: on ? OmColors.surface5 : Colors.transparent,
                      borderRadius: BorderRadius.circular(6),
                    ),
                    child: Icon(
                      LucideIcons.ellipsis,
                      size: 16,
                      color: on ? OmColors.fg0 : OmColors.fg2,
                    ),
                  ),
                ),
              ),
            ),
          ),
        ),
      ),
    );
  }

  Widget _menuOverlay(BuildContext context) {
    final running = _d.inProgress;
    return Positioned(
      width: 200,
      child: CompositedTransformFollower(
        link: _menuLink,
        showWhenUnlinked: false,
        targetAnchor: Alignment.bottomRight,
        followerAnchor: Alignment.topRight,
        offset: const Offset(2, 2),
        child: TapRegion(
          groupId: _menuGroup,
          onTapOutside: (_) => _closeMenu(),
          // A click opens the menu without focusing anything: take focus
          // into it, so Escape reaches the menu's Actions. Opened from the
          // keyboard, the menu button keeps focus.
          child: Focus(
            autofocus: true,
            skipTraversal: true,
            child: Material(
              type: MaterialType.transparency,
              child: Container(
                padding: const EdgeInsets.all(4),
                decoration: BoxDecoration(
                  color: OmColors.surface4,
                  border: Border.all(color: OmColors.line3),
                  borderRadius: BorderRadius.circular(8),
                  boxShadow: const [
                    BoxShadow(
                      color: OmColors.menuShadow,
                      offset: Offset(0, 12),
                      blurRadius: 32,
                    ),
                  ],
                ),
                child: Column(
                  mainAxisSize: MainAxisSize.min,
                  crossAxisAlignment: CrossAxisAlignment.stretch,
                  children: [
                    _MenuEntry(
                      key: backupsMenuNowKey,
                      label: running
                          ? destinationMenuBackingUp
                          : destinationMenuBackUpNow,
                      color: running ? OmColors.fg2 : OmColors.fg0,
                      onPressed: running ? null : _backUpNow,
                    ),
                    _MenuEntry(
                      key: backupsMenuEditKey,
                      label: destinationMenuEdit,
                      color: OmColors.fg0,
                      onPressed: _edit,
                    ),
                    Container(
                      height: 1,
                      margin: const EdgeInsets.symmetric(
                        vertical: 4,
                        horizontal: 2,
                      ),
                      color: OmColors.line2,
                    ),
                    _MenuEntry(
                      key: backupsMenuRemoveKey,
                      label: destinationMenuRemove,
                      color: OmColors.danger,
                      onPressed: _remove,
                    ),
                  ],
                ),
              ),
            ),
          ),
        ),
      ),
    );
  }
}

/// The 28 px leading icon box: a cloud, a folder or the server.
class _LeadingIcon extends StatelessWidget {
  const _LeadingIcon({required this.place});

  final BackupPlace place;

  @override
  Widget build(BuildContext context) {
    final (icon, color) = switch (place) {
      CloudPlace() => (LucideIcons.cloud, OmColors.fg1),
      FolderPlace() => (LucideIcons.folder, OmColors.fg1),
      ServerPlace() => (LucideIcons.server, OmColors.fg0),
    };
    return Container(
      width: _iconBox,
      height: _iconBox,
      alignment: Alignment.center,
      decoration: BoxDecoration(
        color: OmColors.surface4,
        borderRadius: BorderRadius.circular(6),
      ),
      child: Icon(icon, size: 16, color: color),
    );
  }
}

/// The head row's right side: an icon and the last attempt's text.
class _LastAttempt extends StatelessWidget {
  const _LastAttempt({super.key, required this.attempt, required this.text});

  final DestinationAttempt attempt;
  final String text;

  @override
  Widget build(BuildContext context) {
    final icon = switch (attempt) {
      DestinationAttempt.running => const Icon(
        LucideIcons.loaderCircle,
        size: 14,
        color: OmColors.fg1,
      ),
      DestinationAttempt.waiting => const Icon(
        LucideIcons.hourglass,
        size: 14,
        color: OmColors.fg1,
      ),
      DestinationAttempt.failed => const Icon(
        LucideIcons.triangleAlert,
        size: 14,
        color: OmColors.fg1,
      ),
      DestinationAttempt.ok => const Icon(
        LucideIcons.check,
        size: 14,
        color: OmColors.accent,
      ),
      DestinationAttempt.never => null,
    };
    return Row(
      mainAxisSize: MainAxisSize.min,
      children: [
        if (icon != null) ...[icon, const SizedBox(width: 5)],
        Text(
          text,
          style: OmType.sans(size: 12.5, height: 1.5, color: OmColors.fg1),
        ),
      ],
    );
  }
}

/// The strip under a row: a failure (danger) or a wait (warn). Read out as
/// one node, its text.
class _Strip extends StatelessWidget {
  const _Strip({super.key, required this.tone, required this.text});

  final DestinationStripTone tone;
  final String text;

  @override
  Widget build(BuildContext context) {
    final (fill, icon, iconColor) = switch (tone) {
      DestinationStripTone.failure => (
        OmColors.dangerBg,
        LucideIcons.triangleAlert,
        OmColors.danger,
      ),
      DestinationStripTone.waiting => (
        OmColors.warnBg,
        LucideIcons.hourglass,
        OmColors.warn,
      ),
    };
    return Semantics(
      container: true,
      label: text,
      excludeSemantics: true,
      child: Container(
        constraints: const BoxConstraints(minHeight: 34.75),
        padding: const EdgeInsets.symmetric(vertical: 8, horizontal: 10),
        decoration: BoxDecoration(
          color: fill,
          borderRadius: BorderRadius.circular(6),
        ),
        child: Row(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Padding(
              padding: const EdgeInsets.only(top: 2.5),
              child: Icon(icon, size: 14, color: iconColor),
            ),
            const SizedBox(width: 8),
            Expanded(
              child: Text(
                text,
                style: OmType.sans(
                  size: 12.5,
                  height: 1.5,
                  color: OmColors.fg1,
                ),
              ),
            ),
          ],
        ),
      ),
    );
  }
}

/// One menu item (pack 214, "Menu"): Tab reaches it, Enter and Space press
/// it once per key press. Disabled when [onPressed] is null.
class _MenuEntry extends StatefulWidget {
  const _MenuEntry({
    super.key,
    required this.label,
    required this.color,
    required this.onPressed,
  });

  final String label;
  final Color color;
  final VoidCallback? onPressed;

  @override
  State<_MenuEntry> createState() => _MenuEntryState();
}

class _MenuEntryState extends State<_MenuEntry> {
  bool _hover = false;

  @override
  Widget build(BuildContext context) {
    final highlighted = _hover && widget.onPressed != null;
    return Shortcuts(
      shortcuts: keyboardButtonShortcuts,
      child: Pressable(
        label: widget.label,
        onPressed: widget.onPressed,
        radius: 5,
        child: MouseRegion(
          onEnter: (_) => setState(() => _hover = true),
          onExit: (_) => setState(() => _hover = false),
          child: Container(
            padding: const EdgeInsets.symmetric(vertical: 7, horizontal: 10),
            decoration: BoxDecoration(
              color: highlighted ? OmColors.surface5 : Colors.transparent,
              borderRadius: BorderRadius.circular(5),
            ),
            child: Text(
              widget.label,
              maxLines: 1,
              overflow: TextOverflow.ellipsis,
              style: OmType.sans(size: 13, height: 1.3, color: widget.color),
            ),
          ),
        ),
      ),
    );
  }
}
