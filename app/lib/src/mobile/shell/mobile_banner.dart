import 'dart:async';

import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:lucide_icons_flutter/lucide_icons.dart';
import 'package:material_ui/material_ui.dart';

import '../../state/hosted_connection_state.dart';
import '../../state/hosted_identity.dart';
import '../../state/vault_state.dart';
import '../../theme/colors.dart';
import '../../theme/typography.dart';
import 'mobile_chrome.dart';

/// The open hosted vault's server banner (Req 46, boards A4.1, A4.2), shown
/// under the nav bar (or the large title) of the screen on show, with 6 px
/// below it. Loaded content stays visible under it.
///
/// - Unreachable (Key `mobile-banner-unreachable`): "Can't reach `<server>`.
///   Showing what's loaded." with "Retry" (Key `mobile-banner-retry`),
///   which re-probes the server once (`/api/v1/info`), as the desktop
///   banner's retry does.
/// - Token rejected (Key `mobile-banner-unauthorized`): "`<server>` rejected
///   the access token" with "Update token" (Key
///   `mobile-banner-update-token`), which hands the server id to
///   `hostedUpdateTokenProvider`.
///
/// Nothing otherwise. The server name is `hostedServerNameProvider`'s.
class MobileHostedBanner extends ConsumerWidget {
  const MobileHostedBanner({super.key});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final vault = ref.watch(currentVaultProvider);
    if (vault is! HostedVaultRef) return const SizedBox.shrink();
    final serverId = vault.serverId;
    final status = ref.watch(hostedConnectionStatusProvider(serverId));
    final server = ref.watch(hostedServerNameProvider(serverId));
    final Widget? banner = switch (status) {
      HostedConnectionStatus.unreachable => _Banner(
        key: const Key('mobile-banner-unreachable'),
        fill: OmColors.warnBg,
        ring: OmColors.warn.withAlpha(64),
        icon: LucideIcons.wifiOff,
        iconColor: OmColors.warn,
        text: "Can't reach $server. Showing what's loaded.",
        button: _RetryButton(serverId: serverId),
      ),
      HostedConnectionStatus.tokenRejected => _Banner(
        key: const Key('mobile-banner-unauthorized'),
        fill: OmColors.dangerBg,
        ring: OmColors.dangerLine,
        icon: LucideIcons.keyRound,
        iconColor: OmColors.danger,
        text: '$server rejected the access token',
        button: _BannerButton(
          key: const Key('mobile-banner-update-token'),
          label: 'Update token',
          onTap: () => ref.read(hostedUpdateTokenProvider)(serverId),
        ),
      ),
      HostedConnectionStatus.connected ||
      HostedConnectionStatus.incompatible ||
      null => null,
    };
    if (banner == null) return const SizedBox.shrink();
    return Padding(
      padding: const EdgeInsets.fromLTRB(12, 0, 12, 6),
      child: banner,
    );
  }
}

/// One banner: at least 56 high, r12, its [fill] ringed by [ring], padded
/// [8, 6, 8, 12]: the icon, the text (Inter Tight 15/1.33 `fg0`) and the
/// button in a row; in the 200% layouts the button goes under the text.
class _Banner extends StatelessWidget {
  const _Banner({
    super.key,
    required this.fill,
    required this.ring,
    required this.icon,
    required this.iconColor,
    required this.text,
    required this.button,
  });

  final Color fill;
  final Color ring;
  final IconData icon;
  final Color iconColor;
  final String text;
  final Widget button;

  @override
  Widget build(BuildContext context) {
    final large = mobileLargeText(context);
    final message = Row(
      children: [
        Icon(icon, size: 22, color: iconColor),
        const SizedBox(width: 10),
        Expanded(
          child: Text(
            text,
            style: OmType.sans(size: 15, height: 1.33, color: OmColors.fg0),
          ),
        ),
      ],
    );
    return ConstrainedBox(
      constraints: const BoxConstraints(minHeight: 56),
      child: DecoratedBox(
        decoration: BoxDecoration(
          color: fill,
          borderRadius: BorderRadius.circular(12),
          border: Border.all(color: ring),
        ),
        child: Padding(
          padding: const EdgeInsets.fromLTRB(12, 4, 6, 4),
          child: large
              ? Column(
                  crossAxisAlignment: CrossAxisAlignment.end,
                  children: [
                    Padding(
                      padding: const EdgeInsets.only(top: 4),
                      child: message,
                    ),
                    button,
                  ],
                )
              : Row(
                  children: [
                    Expanded(child: message),
                    const SizedBox(width: 10),
                    button,
                  ],
                ),
        ),
      ),
    );
  }
}

/// "Retry": re-probes the server once per press, and not again while that
/// probe is in flight.
class _RetryButton extends ConsumerStatefulWidget {
  const _RetryButton({required this.serverId});

  final String serverId;

  @override
  ConsumerState<_RetryButton> createState() => _RetryButtonState();
}

class _RetryButtonState extends ConsumerState<_RetryButton> {
  bool _probing = false;

  Future<void> _retry() async {
    if (_probing) return;
    final client = ref.read(hostedClientForServerProvider(widget.serverId));
    if (client == null) return;
    _probing = true;
    try {
      await client.probeServer();
    } catch (_) {
      // The probe records its outcome in the connection status.
    } finally {
      _probing = false;
    }
  }

  @override
  Widget build(BuildContext context) => _BannerButton(
    key: const Key('mobile-banner-retry'),
    label: 'Retry',
    onTap: () => unawaited(_retry()),
  );
}

/// A banner button: a 44 pt target holding the 36 high `surface5` button
/// (r8, padded h12) with its label in Inter Tight 600 15 `fg0`.
class _BannerButton extends StatelessWidget {
  const _BannerButton({super.key, required this.label, required this.onTap});

  final String label;
  final VoidCallback onTap;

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
        constraints: const BoxConstraints(minWidth: 44, minHeight: 44),
        child: Center(
          widthFactor: 1,
          heightFactor: 1,
          child: Container(
            constraints: const BoxConstraints(minHeight: 36),
            padding: const EdgeInsets.symmetric(horizontal: 12),
            decoration: BoxDecoration(
              color: OmColors.surface5,
              borderRadius: BorderRadius.circular(8),
            ),
            child: Center(
              widthFactor: 1,
              heightFactor: 1,
              child: Text(
                label,
                maxLines: 1,
                style: OmType.sans(
                  size: 15,
                  height: 1.2,
                  weight: FontWeight.w600,
                  color: OmColors.fg0,
                ),
              ),
            ),
          ),
        ),
      ),
    ),
  );
}
