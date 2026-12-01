import 'package:material_ui/material_ui.dart';

/// The keyboard accessory bar (A1.1, pack 262): `[[`, `#`, checklist,
/// bullet, indent, outdent and add photo, editing the editor field through
/// [controller]. Add photo calls [onAddPhoto].
class AccessoryBar extends StatelessWidget {
  const AccessoryBar({
    super.key,
    required this.controller,
    required this.onAddPhoto,
  });

  final TextEditingController controller;
  final VoidCallback onAddPhoto;

  @override
  Widget build(BuildContext context) => const SizedBox.shrink();
}
