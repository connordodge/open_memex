// WI #260 (B3, Spec #248 Req 32, board A2.5, pack 260 + common.md "iOS
// alert"): the prompt a tap on an unresolved Wikilink shows.
import 'package:material_ui/material_ui.dart';

import '../../theme/colors.dart';
import '../../theme/typography.dart';

/// The alert's robot Keys (pack 260 "Keys").
const mobileUnresolvedAlertKey = Key('mobile-unresolved-alert');
const mobileUnresolvedCreateKey = Key('mobile-unresolved-create');

/// Shows "No note called [title]." / "Create it?" with "Cancel" and
/// "Create" over the read view (A2.5). Completes with true when the person
/// taps Create, false on Cancel or a tap on the scrim.
Future<bool> showUnresolvedLinkAlert(
  BuildContext context, {
  required String title,
}) async {
  final create = await showGeneralDialog<bool>(
    context: context,
    barrierDismissible: true,
    barrierLabel: 'Cancel',
    barrierColor: const Color(0x8C000000),
    transitionDuration: const Duration(milliseconds: 150),
    pageBuilder: (context, _, _) => UnresolvedLinkAlert(title: title),
    transitionBuilder: (_, animation, _, child) =>
        FadeTransition(opacity: animation, child: child),
  );
  return create ?? false;
}

/// The A2.5 alert: `surface4`, r16, 280 wide, its top at y=300 of 844
/// (centred), title, detail and a Cancel | Create button row.
class UnresolvedLinkAlert extends StatelessWidget {
  const UnresolvedLinkAlert({super.key, required this.title});

  /// The unresolved Wikilink's title.
  final String title;

  @override
  Widget build(BuildContext context) {
    final separator = const Color(0xFFFFFCF0).withAlpha(20);
    return Center(
      child: Padding(
        padding: const EdgeInsets.all(16),
        child: ConstrainedBox(
          constraints: const BoxConstraints(maxWidth: 280),
          child: Material(
            key: mobileUnresolvedAlertKey,
            color: OmColors.surface4,
            shape: RoundedRectangleBorder(
              borderRadius: BorderRadius.circular(16),
              side: BorderSide(color: const Color(0xFFFFFCF0).withAlpha(36)),
            ),
            clipBehavior: Clip.antiAlias,
            child: SingleChildScrollView(
              child: Column(
                mainAxisSize: MainAxisSize.min,
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  Padding(
                    padding: const EdgeInsets.fromLTRB(16, 20, 16, 4),
                    child: Semantics(
                      header: true,
                      child: Text(
                        'No note called $title.',
                        textAlign: TextAlign.center,
                        style: OmType.sans(
                          size: 17,
                          height: 1.29,
                          weight: FontWeight.w600,
                        ),
                      ),
                    ),
                  ),
                  Padding(
                    padding: const EdgeInsets.fromLTRB(16, 0, 16, 18),
                    child: Text(
                      'Create it?',
                      textAlign: TextAlign.center,
                      style: OmType.sans(
                        size: 14,
                        height: 1.36,
                        color: OmColors.fg1,
                      ),
                    ),
                  ),
                  Container(height: 1, color: separator),
                  IntrinsicHeight(
                    child: Row(
                      crossAxisAlignment: CrossAxisAlignment.stretch,
                      children: [
                        Expanded(
                          child: _AlertButton(
                            label: 'Cancel',
                            onTap: () => Navigator.of(context).pop(false),
                          ),
                        ),
                        Container(width: 1, color: separator),
                        Expanded(
                          child: _AlertButton(
                            key: mobileUnresolvedCreateKey,
                            label: 'Create',
                            bold: true,
                            onTap: () => Navigator.of(context).pop(true),
                          ),
                        ),
                      ],
                    ),
                  ),
                ],
              ),
            ),
          ),
        ),
      ),
    );
  }
}

/// One button of the alert's row: 46 high at least, Inter 17 `accent`,
/// 600 when [bold].
class _AlertButton extends StatelessWidget {
  const _AlertButton({
    super.key,
    required this.label,
    required this.onTap,
    this.bold = false,
  });

  final String label;
  final VoidCallback onTap;
  final bool bold;

  @override
  Widget build(BuildContext context) => Semantics(
    container: true,
    button: true,
    label: label,
    excludeSemantics: true,
    onTap: onTap,
    child: GestureDetector(
      behavior: HitTestBehavior.opaque,
      onTap: onTap,
      child: ConstrainedBox(
        constraints: const BoxConstraints(minHeight: 46),
        child: Center(
          child: Padding(
            padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 6),
            child: Text(
              label,
              textAlign: TextAlign.center,
              style: OmType.sans(
                size: 17,
                height: 1.2,
                weight: bold ? FontWeight.w600 : FontWeight.w400,
                color: OmColors.accent,
              ),
            ),
          ),
        ),
      ),
    ),
  );
}
