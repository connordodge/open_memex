import 'package:flutter/scheduler.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:lucide_icons_flutter/lucide_icons.dart';
import 'package:material_ui/material_ui.dart';

import '../../state/hosted_connection_state.dart';
import '../../state/pending_saves.dart';
import '../../state/vault_state.dart';
import '../../theme/colors.dart';
import '../../theme/typography.dart';
import 'server_sheet.dart';

/// The unsent badge's text colour (pack common.md: #1B1608 on `warn`).
const _badgeInk = Color(0xFF1B1608);

/// The badge text for [total] unsent items: the count, "99+" above 99
/// (lead ruling 2026-11-30).
String vaultChipBadgeText(int total) => total > 99 ? '99+' : '$total';

/// The widest the chip draws in a window [windowWidth] wide: half of it.
double vaultChipMaxWidth(double windowWidth) => windowWidth / 2;

/// The chip's VoiceOver label: the vault, its server and, when any, the
/// unsent count ("Vault home on nas, 2 not saved").
String vaultChipLabel(String vault, String server, int unsent) => unsent > 0
    ? 'Vault $vault on $server, $unsent not saved'
    : 'Vault $vault on $server';

/// The vault chip (Req 23, ruling C4, pack 256; Key `mobile-vault-chip`):
/// fills B1's nav-bar chip slot. It shows the open hosted vault's server
/// status dot, the vault's name, a badge counting every unsent item on that
/// server (edits plus photos across its vaults, Key
/// `mobile-vault-chip-badge`) and a chevron. Tapping it opens the server
/// sheet (A4.6); a second tap while the sheet shows opens nothing. Drawn 32
/// high inside a 44 high target. Shows nothing with no hosted vault open.
///
/// B1's slot is not flexible, so the chip bounds itself: it is at most half
/// the window wide ([vaultChipMaxWidth]) and the name, cut at 160, gives way
/// first, so a long name with a "99+" badge still leaves the nav bar's search
/// and Done on a 390 wide phone.
class VaultChip extends ConsumerStatefulWidget {
  const VaultChip({super.key});

  @override
  ConsumerState<VaultChip> createState() => _VaultChipState();
}

class _VaultChipState extends ConsumerState<VaultChip> {
  /// The sheet this chip opened is showing: further taps open nothing.
  bool _open = false;

  void _openSheet() {
    if (_open) return;
    _open = true;
    // The sheet opens after this frame, so every tap in this frame meets the
    // guard above (and one sheet opens).
    SchedulerBinding.instance
      ..addPostFrameCallback((_) => _showSheet())
      ..ensureVisualUpdate();
  }

  Future<void> _showSheet() async {
    if (!mounted) return;
    try {
      await showServerSheet(context);
    } finally {
      if (mounted) _open = false;
    }
  }

  @override
  Widget build(BuildContext context) {
    final vault = ref.watch(currentVaultProvider);
    if (vault is! HostedVaultRef) return const SizedBox.shrink();
    final serverId = vault.serverId;
    final server = ref.watch(hostedServerNameProvider(serverId));
    final total = ref.watch(unsentCountsProvider(serverId)).total;
    final status = ref.watch(hostedConnectionStatusProvider(serverId));
    final dot = switch (status) {
      HostedConnectionStatus.tokenRejected => OmColors.danger,
      HostedConnectionStatus.unreachable => OmColors.warn,
      _ => total > 0 ? OmColors.warn : OmColors.accent,
    };
    return Semantics(
      key: const Key('mobile-vault-chip'),
      container: true,
      button: true,
      label: vaultChipLabel(vault.vaultName, server, total),
      excludeSemantics: true,
      onTap: _openSheet,
      child: GestureDetector(
        behavior: HitTestBehavior.opaque,
        onTap: _openSheet,
        child: ConstrainedBox(
          constraints: const BoxConstraints(minHeight: 44, minWidth: 44),
          child: Center(
            widthFactor: 1,
            child: Container(
              constraints: BoxConstraints(
                minHeight: 32,
                maxWidth: vaultChipMaxWidth(MediaQuery.sizeOf(context).width),
              ),
              padding: const EdgeInsets.only(left: 10, right: 8),
              decoration: BoxDecoration(
                color: OmColors.surface3,
                borderRadius: BorderRadius.circular(16),
                border: Border.all(color: OmColors.line2),
              ),
              child: Row(
                mainAxisSize: MainAxisSize.min,
                children: [
                  Container(
                    width: 7,
                    height: 7,
                    decoration: BoxDecoration(
                      color: dot,
                      shape: BoxShape.circle,
                    ),
                  ),
                  const SizedBox(width: 6),
                  Flexible(
                    child: ConstrainedBox(
                      constraints: const BoxConstraints(maxWidth: 160),
                      child: Text(
                        vault.vaultName,
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        style: OmType.mono(
                          size: 14,
                          height: 1.2,
                          weight: FontWeight.w500,
                          color: OmColors.fg0,
                        ),
                      ),
                    ),
                  ),
                  if (total > 0) ...[
                    const SizedBox(width: 6),
                    Container(
                      key: const Key('mobile-vault-chip-badge'),
                      constraints: const BoxConstraints(
                        minWidth: 20,
                        minHeight: 20,
                      ),
                      padding: const EdgeInsets.symmetric(horizontal: 6),
                      decoration: BoxDecoration(
                        color: OmColors.warn,
                        borderRadius: BorderRadius.circular(10),
                      ),
                      child: Center(
                        widthFactor: 1,
                        heightFactor: 1,
                        child: Text(
                          vaultChipBadgeText(total),
                          maxLines: 1,
                          style: OmType.mono(
                            size: 12,
                            height: 1.2,
                            weight: FontWeight.w700,
                            color: _badgeInk,
                          ),
                        ),
                      ),
                    ),
                  ],
                  const SizedBox(width: 6),
                  const Icon(
                    LucideIcons.chevronDown,
                    size: 16,
                    color: OmColors.fg0,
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
