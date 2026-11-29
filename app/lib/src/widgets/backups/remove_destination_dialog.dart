// WI #215 (U2, Spec #197 R7, R53; P6; lead ruling L-214-1, L-215-1; board
// A3 · 5; flows F3.1-F3.2): the remove dialog. It confirms the removal, says
// no backup file is deleted, and performs the one save itself: a desktop
// destination through the controller's `removeDesktopDestination` (A2's
// save), a server one through `saveServerDestinations` with the current
// revision and the other destinations. It completes true only once that
// save succeeded; a refused or conflicting save keeps it open with why.
import 'dart:math' as math;

import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:material_ui/material_ui.dart' hide Radio, Switch;

import '../../state/backup_controller.dart';
import '../../state/backup_messages.dart';
import '../../state/backup_models.dart';
import '../../state/vault_ref.dart';
import '../../theme/colors.dart';
import '../../theme/typography.dart';
import '../../vault_access/hosted/backup.dart';
import '../atoms.dart' show OmButtonKind;
import 'add_destination_page.dart';
import 'backup_keys.dart';
import 'backup_sheet_primitives.dart';
import 'destination_pages_copy.dart';

typedef _C = DestinationPagesCopy;

/// Asks whether to remove [destination] from [vault] (R7: no backup file is
/// deleted) and, on "remove", saves the removal (L-214-1). Completes true
/// once removed, false when the person cancels.
Future<bool> showRemoveDestinationDialog(
  BuildContext context, {
  required VaultRef vault,
  required DestinationView destination,
}) async {
  // The dialog is built under the root navigator: hand it the caller's
  // container.
  final container = ProviderScope.containerOf(context, listen: false);
  final removed = await showDialog<bool>(
    context: context,
    // Board A3 · 5: a 55 % scrim over the sheet.
    barrierColor: OmColors.surface0.withAlpha(140),
    builder: (context) => UncontrolledProviderScope(
      container: container,
      child: _RemoveDialog(vault: vault, destination: destination),
    ),
  );
  return removed ?? false;
}

class _RemoveDialog extends ConsumerStatefulWidget {
  const _RemoveDialog({required this.vault, required this.destination});

  final VaultRef vault;
  final DestinationView destination;

  @override
  ConsumerState<_RemoveDialog> createState() => _RemoveDialogState();
}

class _RemoveDialogState extends ConsumerState<_RemoveDialog> {
  /// The removal is being saved, or has been: a second press does nothing.
  bool _busy = false;

  /// Why the removal wasn't saved.
  String? _error;

  /// It met a settings conflict (P6).
  bool _conflict = false;

  Future<void> _confirm() async {
    if (_busy) return;
    _busy = true;
    setState(() {
      _error = null;
      _conflict = false;
    });
    final backups = ref.read(backupsControllerProvider.notifier);
    final vault = widget.vault;
    final id = widget.destination.id;
    if (widget.destination.place is ServerPlace) {
      final server = backups.viewOf(vault).server;
      if (vault is! HostedVaultRef || server == null) {
        _fail(_C.serverRefused(const DestinationsUnreachable(), _name()));
        return;
      }
      final result = await backups.saveServerDestinations(
        vault,
        revision: server.revision,
        entries: [
          for (final d in server.destinations)
            if (d.id != id) serverEntryOf(d),
        ],
      );
      if (!mounted) return;
      switch (result) {
        case DestinationsSaved():
          Navigator.of(context).pop(true);
        case DestinationsConflict():
          setState(() {
            _conflict = true;
            _busy = false;
          });
        default:
          _fail(_C.serverRefused(result, server.serverName));
      }
      return;
    }
    try {
      await backups.removeDesktopDestination(vault, id);
    } on Exception {
      _fail(_C.removeFailed);
      return;
    }
    if (!mounted) return;
    // The controller reports a failed settings write by leaving the
    // destination in place, not by throwing: only its absence is success.
    if (backups.viewOf(vault).desktop.any((d) => d.id == id)) {
      _fail(_C.removeFailed);
      return;
    }
    Navigator.of(context).pop(true);
  }

  void _fail(String why) {
    if (!mounted) return;
    setState(() {
      _error = why;
      _busy = false;
    });
  }

  String _name() {
    final place = widget.destination.place;
    return place is ServerPlace ? place.serverName : _C.vaultName(widget.vault);
  }

  @override
  Widget build(BuildContext context) {
    final place = widget.destination.place;
    return PopScope(
      canPop: !_busy,
      child: Center(
        child: Padding(
          padding: const EdgeInsets.all(24),
          child: ConstrainedBox(
            constraints: const BoxConstraints(maxWidth: 460),
            child: Material(
              key: backupsRemoveDialogKey,
              type: MaterialType.transparency,
              child: DecoratedBox(
                decoration: BoxDecoration(
                  color: OmColors.surface3,
                  border: Border.all(color: OmColors.line3),
                  borderRadius: BorderRadius.circular(10),
                  boxShadow: const [
                    BoxShadow(
                      color: OmColors.dialogShadow,
                      offset: Offset(0, 24),
                      blurRadius: 60,
                    ),
                  ],
                ),
                child: Padding(
                  padding: const EdgeInsets.all(20),
                  child: SingleChildScrollView(
                    child: Column(
                      mainAxisSize: MainAxisSize.min,
                      crossAxisAlignment: CrossAxisAlignment.stretch,
                      children: [
                        Text(
                          _C.removeTitle(destinationTitle(place)),
                          style: OmType.sans(
                            size: 17,
                            weight: FontWeight.w600,
                            height: 1.35,
                          ),
                        ),
                        const SizedBox(height: 8),
                        Text(
                          _C.removeBody(place, widget.vault),
                          style: OmType.sans(
                            size: 13,
                            height: 1.55,
                            color: OmColors.fg1,
                          ),
                        ),
                        if (_conflict) ...[
                          const SizedBox(height: 14),
                          const DestinationConflictNotice(),
                        ],
                        if (_error != null) ...[
                          const SizedBox(height: 14),
                          DestinationPageError(_error!),
                        ],
                        const SizedBox(height: 18),
                        Row(
                          mainAxisAlignment: MainAxisAlignment.end,
                          children: [
                            SheetButton(
                              key: backupsRemoveCancelKey,
                              kind: OmButtonKind.ghost,
                              label: _C.cancel,
                              onPressed: _busy
                                  ? null
                                  : () => Navigator.of(context).pop(false),
                            ),
                            const SizedBox(width: 8),
                            _RemoveButton(
                              key: backupsRemoveConfirmKey,
                              onPressed: _busy ? null : _confirm,
                            ),
                          ],
                        ),
                      ],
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
}

/// "remove" (board A3 · 5): filled `danger`, text `accentFg`, the sheet
/// button's height.
class _RemoveButton extends StatelessWidget {
  const _RemoveButton({super.key, required this.onPressed});

  final VoidCallback? onPressed;

  @override
  Widget build(BuildContext context) {
    final height = math.max(
      30.0,
      MediaQuery.textScalerOf(context).scale(13) * 1.5 + 4,
    );
    return Pressable(
      label: _C.remove,
      onPressed: onPressed,
      radius: 5,
      child: Opacity(
        opacity: onPressed == null ? 0.4 : 1,
        child: Container(
          constraints: BoxConstraints(minHeight: height),
          padding: const EdgeInsets.symmetric(horizontal: 12),
          alignment: Alignment.center,
          decoration: BoxDecoration(
            color: OmColors.danger,
            borderRadius: BorderRadius.circular(5),
          ),
          child: Text(
            _C.remove,
            style: OmType.sans(
              size: 13,
              weight: FontWeight.w500,
              color: OmColors.accentFg,
            ),
          ),
        ),
      ),
    );
  }
}
