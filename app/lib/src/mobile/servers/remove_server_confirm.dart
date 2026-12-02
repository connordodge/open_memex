import 'dart:async';

import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:material_ui/material_ui.dart';

import '../../state/device_word.dart';
import '../../state/editor_controller.dart';
import '../../state/pending_saves.dart';
import '../../state/settings.dart';
import '../../state/vault_open_controller.dart';
import '../../state/vault_open_hosted.dart';
import '../../state/vault_state.dart';
import '../../theme/colors.dart';
import '../../theme/typography.dart';
import '../connect/connect_flow.dart';

/// `N edits and M photos not saved to SERVER yet` for [edits] queued
/// edits and [photos] queued photos: a zero part is left out and a count of
/// one reads singular (ruling Q13). Null when both are zero.
String? unsentPhrase(int edits, int photos, String server) {
  final parts = [
    if (edits > 0) '$edits ${edits == 1 ? 'edit' : 'edits'}',
    if (photos > 0) '$photos ${photos == 1 ? 'photo' : 'photos'}',
  ];
  if (parts.isEmpty) return null;
  return '${parts.join(' and ')} not saved to $server yet';
}

/// The Remove confirm's question (A4.8 and the states index board): what is
/// lost, then `Remove SERVER?`; only `Remove SERVER?` with nothing
/// unsent.
String removeServerQuestion(UnsentCounts counts, String server) {
  final lost = unsentPhrase(counts.edits, counts.photos, server);
  return lost == null
      ? 'Remove $server?'
      : '$lost will be lost. Remove $server?';
}

/// The Remove confirm's detail line (ruling C3: "iPad" on an iPad).
String removeServerDetail(String device) =>
    'This $device also forgets its URL and access token.';

/// The alert's ring (pack common.md: alpha 36) and separators (alpha 20).
final _alertRing = const Color(0xFFFFFCF0).withAlpha(36);
final _alertSeparator = const Color(0xFFFFFCF0).withAlpha(20);

/// Shows the Remove confirm for saved server [server] (A4.8, Key
/// `mobile-remove-confirm`). Completes true for Remove, false for Cancel or
/// a dismissal. Two presses in the same frame close it once.
Future<bool> confirmRemoveServer(
  BuildContext context,
  SavedServer server,
) async {
  final remove = await showGeneralDialog<bool>(
    context: context,
    barrierDismissible: false,
    barrierColor: const Color(0x8C000000),
    transitionDuration: const Duration(milliseconds: 150),
    pageBuilder: (context, _, _) => RemoveServerConfirm(server: server),
    transitionBuilder: (_, animation, _, child) =>
        FadeTransition(opacity: animation, child: child),
  );
  return remove ?? false;
}

/// The Remove confirm alert (A4.8, pack 256): the question naming what is
/// lost, the detail line, then Cancel and Remove.
class RemoveServerConfirm extends ConsumerStatefulWidget {
  const RemoveServerConfirm({super.key, required this.server});

  final SavedServer server;

  @override
  ConsumerState<RemoveServerConfirm> createState() =>
      _RemoveServerConfirmState();
}

class _RemoveServerConfirmState extends ConsumerState<RemoveServerConfirm> {
  /// A button already answered: a second press in the same frame does
  /// nothing (it would pop the route under the alert).
  bool _answered = false;

  void _answer(bool remove) {
    if (_answered) return;
    _answered = true;
    Navigator.of(context).pop(remove);
  }

  @override
  Widget build(BuildContext context) {
    final counts = ref.watch(unsentCountsProvider(widget.server.id));
    final device = ref.watch(deviceWordProvider);
    final maxHeight = MediaQuery.sizeOf(context).height - 48;
    return Center(
      child: Padding(
        padding: const EdgeInsets.symmetric(horizontal: 16),
        child: ConstrainedBox(
          constraints: BoxConstraints(maxWidth: 300, maxHeight: maxHeight),
          child: Material(
            key: const Key('mobile-remove-confirm'),
            color: OmColors.surface4,
            shape: RoundedRectangleBorder(
              borderRadius: BorderRadius.circular(16),
              side: BorderSide(color: _alertRing),
            ),
            clipBehavior: Clip.antiAlias,
            child: Column(
              mainAxisSize: MainAxisSize.min,
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                // The question and detail scroll at large text sizes; the
                // buttons stay on screen.
                Flexible(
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
                              removeServerQuestion(counts, widget.server.name),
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
                            removeServerDetail(device),
                            textAlign: TextAlign.center,
                            style: OmType.sans(
                              size: 14,
                              height: 1.36,
                              color: OmColors.fg1,
                            ),
                          ),
                        ),
                      ],
                    ),
                  ),
                ),
                Container(height: 1, color: _alertSeparator),
                IntrinsicHeight(
                  child: Row(
                    crossAxisAlignment: CrossAxisAlignment.stretch,
                    children: [
                      Expanded(
                        child: _AlertButton(
                          key: const Key('mobile-remove-confirm-cancel'),
                          label: 'Cancel',
                          color: OmColors.accent,
                          onTap: () => _answer(false),
                        ),
                      ),
                      Container(width: 1, color: _alertSeparator),
                      Expanded(
                        child: _AlertButton(
                          key: const Key('mobile-remove-confirm-remove'),
                          label: 'Remove',
                          color: OmColors.danger,
                          bold: true,
                          onTap: () => _answer(true),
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
    );
  }
}

/// One alert button: at least 46 high, read as a button named [label].
class _AlertButton extends StatelessWidget {
  const _AlertButton({
    super.key,
    required this.label,
    required this.color,
    required this.onTap,
    this.bold = false,
  });

  final String label;
  final Color color;
  final bool bold;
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
      child: Container(
        constraints: const BoxConstraints(minHeight: 46),
        padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 6),
        alignment: Alignment.center,
        child: Text(
          label,
          textAlign: TextAlign.center,
          style: OmType.sans(
            size: 17,
            height: 1.2,
            color: color,
            weight: bold ? FontWeight.w600 : FontWeight.w400,
          ),
        ),
      ),
    ),
  );
}

/// Removes saved server [server] (Req 48, rulings D10, C2), through
/// [container]:
/// 1. when the open vault is on [server], sends the open note's pending
///    save and closes the vault, so nothing more is queued for or sent to
///    the server;
/// 2. waits for every editor write still running into a vault of [server]
///    (`savesSettled`), so none queues anything for it after step 3;
/// 3. `PendingSaveQueue.removeServer`, awaited: its queued edits, drafts,
///    photo records and bytes files;
/// 4. `settings.removeServer`: the server, its recents and both its tokens;
/// 5. closes every route over the app's first one (the sheet);
/// 6. when the open vault was on [server]: opens the most recently used
///    vault on a remaining saved server (the first such `HostedVaultRef` in
///    `recentRefs`) on its Today, offline when its server can't be reached;
///    with none of their vaults recent, or when that vault doesn't open,
///    the app root shows that server's vault list (A3.4, #291); with no
///    server left it shows first launch (A3.1). The shell stays up while
///    this runs (`mobileVaultRestoringProvider`).
Future<void> removeSavedServer(
  ProviderContainer container,
  SavedServer server,
) async {
  final open = container.read(currentVaultProvider);
  final wasOpen = open is HostedVaultRef && open.serverId == server.id;
  if (!wasOpen) return _removeServer(container, server, open);
  // No vault is open from here until the reopen ends: the app root keeps
  // the shell up meanwhile, then shows a vault list if none opened (#291).
  final restoring = container.read(mobileVaultRestoringProvider.notifier);
  restoring.state = true;
  try {
    await _removeServer(container, server, open);
    await _reopenAfterRemove(container);
  } finally {
    restoring.state = false;
  }
}

/// Steps 1 to 5 of [removeSavedServer]; [open] is the vault open before.
Future<void> _removeServer(
  ProviderContainer container,
  SavedServer server,
  VaultRef? open,
) async {
  final wasOpen = open is HostedVaultRef && open.serverId == server.id;
  final editor = container.read(editorControllerProvider.notifier);
  if (wasOpen) {
    editor.flushPendingSave();
    container.read(currentVaultProvider.notifier).state = null;
  }
  final vaults = {
    if (wasOpen) open,
    for (final r in container.read(settingsProvider).recentRefs)
      if (r is HostedVaultRef && r.serverId == server.id) r,
  };
  for (final vault in vaults) {
    await editor.savesSettled(vault);
  }
  await container
      .read(pendingSaveQueueProvider.notifier)
      .removeServer(server.id);
  await container.read(settingsProvider.notifier).removeServer(server.id);
  final navigator = container.read(mobileNavigatorKeyProvider).currentState;
  navigator?.popUntil((route) => route.isFirst);
}

/// Step 6 of [removeSavedServer]: opens the most recently used vault on a
/// remaining saved server, offline when its server can't be reached. With
/// none, or when it doesn't open, the app root shows the vault list of
/// `mobileListedServer` (that vault's server, else the first saved one):
/// never a shell with no vault (and no chip to reach the sheet).
Future<void> _reopenAfterRemove(ProviderContainer container) async {
  final settings = container.read(settingsProvider);
  final ids = {for (final s in settings.savedServers) s.id};
  for (final r in settings.recentRefs) {
    if (r is HostedVaultRef && ids.contains(r.serverId)) {
      final outcome = await container
          .read(vaultOpenControllerProvider)
          .openVault(r);
      if (outcome is HostedServerUnreachable &&
          container.read(currentVaultProvider) == null) {
        await container.read(hostedOfflineOpenProvider)(r);
      }
      return;
    }
  }
}
