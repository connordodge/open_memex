// WI #206 (A0, ruling D13, D18): the remove dialog's placeholder. U2 (#215)
// replaces it. A0's placeholder shows a dialog keyed `backupsRemoveDialogKey`
// whose `backupsRemoveConfirmKey` button completes true and whose
// `backupsRemoveCancelKey` button completes false.
import 'package:material_ui/material_ui.dart';

import '../../state/backup_models.dart';
import '../../state/vault_ref.dart';

/// Asks whether to remove [destination] from [vault] (R7: no backup file is
/// deleted). Completes true when the person confirms, false otherwise.
Future<bool> showRemoveDestinationDialog(
  BuildContext context, {
  required VaultRef vault,
  required DestinationView destination,
}) async => false;
