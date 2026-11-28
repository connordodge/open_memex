// WI #206 (A0, ruling D13, D18): the edit page's placeholder. U2 (#215)
// replaces it. A0's placeholder is a box keyed `backupsEditPageKey`.
import 'package:material_ui/material_ui.dart';

import '../../state/vault_ref.dart';
import 'backup_keys.dart';

/// The page that edits [vault]'s destination [destinationId] (R6, R44).
class EditDestinationPage extends StatelessWidget {
  const EditDestinationPage({
    super.key,
    required this.vault,
    required this.destinationId,
  });

  final VaultRef vault;
  final String destinationId;

  @override
  Widget build(BuildContext context) => const SizedBox(key: backupsEditPageKey);
}
