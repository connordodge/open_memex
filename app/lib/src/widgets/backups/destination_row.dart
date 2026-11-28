// WI #206 (A0, ruling D13, D18): the destination row's placeholder. U1b
// (#214) replaces it. A0's placeholder is a box keyed
// `backupDestinationRowKey(destination.id)` showing the row title.
import 'package:material_ui/material_ui.dart';

import '../../state/backup_messages.dart';
import '../../state/backup_models.dart';
import '../../state/vault_ref.dart';
import 'backup_keys.dart';

/// One destination of [vault] in the Backups sheet (R38-R42).
class DestinationRow extends StatelessWidget {
  const DestinationRow({
    super.key,
    required this.vault,
    required this.destination,
  });

  final VaultRef vault;
  final DestinationView destination;

  @override
  Widget build(BuildContext context) => SizedBox(
    key: backupDestinationRowKey(destination.id),
    child: Text(destinationTitle(destination.place)),
  );
}
