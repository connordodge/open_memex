// WI #206 (A0, ruling D13, D18): the add page's placeholder. U2 (#215)
// replaces it. A0's placeholder is a box keyed `backupsAddPageKey`.
import 'package:material_ui/material_ui.dart';

import '../../state/backup_models.dart';
import '../../state/vault_ref.dart';
import 'backup_keys.dart';

/// The page that adds a destination of [kind] to [vault] (R43).
class AddDestinationPage extends StatelessWidget {
  const AddDestinationPage({
    super.key,
    required this.vault,
    required this.kind,
  });

  final VaultRef vault;
  final DestinationKind kind;

  @override
  Widget build(BuildContext context) => const SizedBox(key: backupsAddPageKey);
}
