// WI #206 (A0, ruling D13, D18): the remove dialog's placeholder. U2 (#215)
// replaces it. A0's placeholder shows a dialog keyed `backupsRemoveDialogKey`
// whose `backupsRemoveConfirmKey` button completes true and whose
// `backupsRemoveCancelKey` button completes false.
import 'package:material_ui/material_ui.dart' hide Radio, Switch;

import '../../state/backup_models.dart';
import '../../state/vault_ref.dart';
import '../atoms.dart' show OmButtonKind;
import 'backup_keys.dart';
import 'backup_sheet_primitives.dart';

/// Asks whether to remove [destination] from [vault] (R7: no backup file is
/// deleted). Completes true when the person confirms, false otherwise.
Future<bool> showRemoveDestinationDialog(
  BuildContext context, {
  required VaultRef vault,
  required DestinationView destination,
}) async {
  final confirmed = await showDialog<bool>(
    context: context,
    builder: (context) => Center(
      child: Material(
        key: backupsRemoveDialogKey,
        type: MaterialType.transparency,
        child: Row(
          mainAxisSize: MainAxisSize.min,
          children: [
            SheetButton(
              key: backupsRemoveCancelKey,
              kind: OmButtonKind.ghost,
              label: 'cancel',
              onPressed: () => Navigator.of(context).pop(false),
            ),
            const SizedBox(width: 8),
            SheetButton(
              key: backupsRemoveConfirmKey,
              kind: OmButtonKind.danger,
              label: 'remove',
              onPressed: () => Navigator.of(context).pop(true),
            ),
          ],
        ),
      ),
    ),
  );
  return confirmed ?? false;
}
