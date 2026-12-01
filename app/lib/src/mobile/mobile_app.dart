import 'package:flutter/widgets.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

/// The Mobile app root (D1): a dark `MaterialApp` with launch routing.
///
/// - No saved server: the first-launch placeholder (Key
///   `mobile-first-launch`), which #252 replaces.
/// - A saved server and a hosted last vault: opens that vault through
///   `vaultOpenControllerProvider` and shows the shell placeholder (Key
///   `mobile-shell`), which #258 replaces.
/// - A local last vault is never opened (Req 5).
class MobileApp extends ConsumerWidget {
  const MobileApp({super.key});

  @override
  Widget build(BuildContext context, WidgetRef ref) => const SizedBox.shrink();
}
