import 'dart:async';
import 'dart:math' as math;

import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:lucide_icons_flutter/lucide_icons.dart';
import 'package:material_ui/material_ui.dart';

import '../../state/editor_controller.dart';
import '../../state/pending_saves.dart';
import '../../state/settings.dart';
import '../../state/vault_open_controller.dart';
import '../../state/vault_open_hosted.dart';
import '../../state/vault_state.dart';
import '../../theme/colors.dart';
import '../../theme/typography.dart';
import '../../widgets/hosted/server_select.dart' show sendServerDialogRequest;
import '../connect/connect_widgets.dart';
import '../connect/first_launch.dart';
import '../connect/manual_entry.dart' show serverAuthority;
import 'edit_server_url.dart';
import 'remove_server_confirm.dart';

/// The sheet's top on the board (A4.6: y=62 of 844).
const _sheetTop = 62.0;

/// Shows the server sheet (A4.6) from the vault chip as a modal bottom
/// sheet over the app. Completes once it closes.
Future<void> showServerSheet(BuildContext context) =>
    showModalBottomSheet<void>(
      context: context,
      isScrollControlled: true,
      useSafeArea: true,
      backgroundColor: Colors.transparent,
      barrierColor: const Color(0x8C000000),
      barrierLabel: 'Close vaults',
      builder: (context) {
        final height = MediaQuery.sizeOf(context).height;
        return SizedBox(
          height: math.max(0.0, height - _sheetTop),
          child: const ServerSheet(),
        );
      },
    );

/// Where a saved server's `GET /api/v1/vaults` is.
enum _ListState { loading, loaded, failed }

/// One saved server's vault list in the sheet.
class _ServerList {
  _ListState state = _ListState.loading;
  List<String> vaults = const [];

  /// The number of the newest request: an older answer lands nowhere.
  int epoch = 0;
}

/// The server sheet (board A4.6, Spec #248 Req 53, rulings Q13, Q14; Key
/// `mobile-server-sheet`). Every saved server, the open vault's first, has
/// a section: its eyebrow (name upper case · host:port), its vaults from
/// `GET /api/v1/vaults` (the open vault first and checked, the others in
/// the list's order, each with a line of its unsent items when it has any),
/// then "Edit server URL" and "Remove server…". A server whose list can't
/// be fetched shows `Can't reach SERVER` with Retry in place of its
/// vaults. "Connect another server" ends the sheet.
///
/// Tapping a vault sends the open note's pending save, then opens that
/// vault (the shell lands on Today) and closes the sheet. One action runs
/// at a time: presses while one runs do nothing.
class ServerSheet extends ConsumerStatefulWidget {
  const ServerSheet({super.key});

  @override
  ConsumerState<ServerSheet> createState() => _ServerSheetState();
}

class _ServerSheetState extends ConsumerState<ServerSheet> {
  final Map<String, _ServerList> _lists = {};

  /// An action (a switch, an edit, a removal, a push) is running.
  bool _busy = false;

  /// The vault being opened, if any.
  HostedVaultRef? _opening;

  /// The last switch's failure, shown over the sections.
  String? _openError;

  ModalRoute<Object?>? _route;

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    _route = ModalRoute.of(context);
  }

  _ServerList _listOf(String serverId) =>
      _lists.putIfAbsent(serverId, _ServerList.new);

  /// Fetches [server]'s vault list. A fetch already running for it is
  /// left to finish (Retry pressed twice fetches once).
  Future<void> _load(SavedServer server, {bool retry = false}) async {
    final list = _listOf(server.id);
    if (retry && list.state == _ListState.loading) return;
    final epoch = ++list.epoch;
    if (list.state != _ListState.loading) {
      setState(() => list.state = _ListState.loading);
    }
    try {
      final body = await sendServerDialogRequest(
        ref,
        server,
        'GET',
        '/vaults',
        operation: 'list vaults',
      );
      if (!mounted || epoch != list.epoch) return;
      final raw = body['vaults'];
      setState(() {
        list.state = _ListState.loaded;
        list.vaults = [
          if (raw is List)
            for (final v in raw)
              if (v is Map && v['name'] is String) v['name'] as String,
        ];
      });
    } on Object {
      if (!mounted || epoch != list.epoch) return;
      setState(() => list.state = _ListState.failed);
    }
  }

  bool get _current => _route?.isCurrent ?? true;

  void _close() {
    if (!_current) return;
    Navigator.of(context).pop();
  }

  /// Sends the open note's pending save, then opens [vault]; the shell
  /// resets to Today on the vault change. The open vault just closes the
  /// sheet.
  Future<void> _switchTo(HostedVaultRef vault) async {
    if (_busy || !_current) return;
    if (ref.read(currentVaultProvider) == vault) {
      _close();
      return;
    }
    setState(() {
      _busy = true;
      _opening = vault;
      _openError = null;
    });
    // Synchronous: the save is sent before the switch's first request.
    ref.read(editorControllerProvider.notifier).flushPendingSave();
    var outcome = await ref.read(vaultOpenControllerProvider).openVault(vault);
    if (outcome is HostedServerUnreachable && mounted) {
      // As at launch (Req 46a): a server that can't be reached opens offline.
      outcome = await ref.read(hostedOfflineOpenProvider)(vault);
    }
    if (!mounted) return;
    if (outcome is VaultOpened) {
      Navigator.of(context).pop();
      return;
    }
    setState(() {
      _busy = false;
      _opening = null;
      _openError = switch (outcome) {
        VaultOpenFailure(:final message) => message,
        _ => null,
      };
    });
  }

  Future<void> _editUrl(SavedServer server) async {
    if (_busy || !_current) return;
    _busy = true;
    try {
      final saved = await Navigator.of(context)
          .push<bool>(connectRoute<bool>(EditServerUrlScreen(server: server)));
      if (!mounted) return;
      if (saved ?? false) {
        final now = ref
            .read(settingsProvider)
            .savedServers
            .where((s) => s.id == server.id)
            .firstOrNull;
        if (now != null) unawaited(_load(now));
      }
    } finally {
      if (mounted) _busy = false;
    }
  }

  Future<void> _remove(SavedServer server) async {
    if (_busy || !_current) return;
    _busy = true;
    final container = ProviderScope.containerOf(context, listen: false);
    try {
      if (!await confirmRemoveServer(context, server)) return;
      await removeSavedServer(container, server);
    } finally {
      if (mounted) _busy = false;
    }
  }

  Future<void> _connectAnother() async {
    if (_busy || !_current) return;
    _busy = true;
    try {
      await Navigator.of(context)
          .push(connectRoute<void>(const _ConnectAnotherScreen()));
    } finally {
      if (mounted) _busy = false;
    }
  }

  @override
  Widget build(BuildContext context) {
    final settings = ref.watch(settingsProvider);
    final open = ref.watch(currentVaultProvider);
    final openVault = open is HostedVaultRef ? open : null;
    final queue = ref.watch(pendingSaveQueueProvider);
    final photos = ref.watch(unsentPhotosProvider);
    final servers = [...settings.savedServers];
    // A server with no list yet (the sheet just opened, or one was
    // connected from it) is fetched after this frame: a request writes its
    // server's status, never during build.
    final unlisted = [
      for (final s in servers)
        if (!_lists.containsKey(s.id)) s,
    ];
    if (unlisted.isNotEmpty) {
      for (final s in unlisted) {
        _listOf(s.id);
      }
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (!mounted) return;
        for (final s in unlisted) {
          unawaited(_load(s));
        }
      });
    }
    if (openVault != null) {
      final i = servers.indexWhere((s) => s.id == openVault.serverId);
      if (i > 0) servers.insert(0, servers.removeAt(i));
    }

    String? unsentLine(HostedVaultRef vault, String serverName) {
      final edits = queue.where((q) => q.vault == vault).length;
      final shots = photos.where((p) => p.vault == vault).length;
      final phrase = unsentPhrase(edits, shots, serverName);
      return phrase == null ? null : '$phrase · retrying';
    }

    final openError = _openError;
    return Container(
      key: const Key('mobile-server-sheet'),
      decoration: const BoxDecoration(
        color: OmColors.surface2,
        borderRadius: BorderRadius.vertical(top: Radius.circular(14)),
        boxShadow: [
          BoxShadow(
            color: Color(0x1F000000),
            offset: Offset(0, -1),
            blurRadius: 0,
          ),
        ],
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          const SizedBox(height: 6),
          Center(
            child: Container(
              width: 36,
              height: 5,
              decoration: BoxDecoration(
                color: OmColors.fg4,
                borderRadius: BorderRadius.circular(2.5),
              ),
            ),
          ),
          ServersNavBar(
            title: 'Vaults',
            trailing: ConnectNavButton(
              key: const Key('mobile-server-sheet-done'),
              label: 'Done',
              bold: true,
              onTap: _close,
            ),
          ),
          if (openError != null)
            Padding(
              padding: const EdgeInsets.fromLTRB(16, 4, 16, 4),
              child: ConnectBanner(
                key: const Key('mobile-server-sheet-error'),
                text: openError,
              ),
            ),
          Expanded(
            child: SingleChildScrollView(
              padding: EdgeInsets.only(
                bottom: 24 + MediaQuery.viewPaddingOf(context).bottom,
              ),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  for (final server in servers)
                    ..._section(server, openVault, unsentLine),
                  const SizedBox(height: 20),
                  _Group(
                    rows: [
                      _SheetRow(
                        key: const Key('mobile-server-connect-another'),
                        label: 'Connect another server',
                        onTap: _connectAnother,
                        leading: const Icon(
                          LucideIcons.plus,
                          size: 22,
                          color: OmColors.accent,
                        ),
                        color: OmColors.accent,
                      ),
                    ],
                  ),
                ],
              ),
            ),
          ),
        ],
      ),
    );
  }

  /// [server]'s eyebrow, its vault group (or its unreachable row) and its
  /// actions group.
  List<Widget> _section(
    SavedServer server,
    HostedVaultRef? open,
    String? Function(HostedVaultRef vault, String serverName) unsentLine,
  ) {
    final list = _listOf(server.id);
    final List<Widget> vaultRows;
    switch (list.state) {
      case _ListState.loading:
        vaultRows = [const _SpinnerRow()];
      case _ListState.failed:
        vaultRows = [
          _UnreachableRow(
            serverName: server.name,
            retryKey: Key('mobile-server-retry-${server.id}'),
            onRetry: () => _load(server, retry: true),
          ),
        ];
      case _ListState.loaded:
        final names = [...list.vaults];
        if (open != null && open.serverId == server.id) {
          if (names.remove(open.vaultName)) names.insert(0, open.vaultName);
        }
        vaultRows = [
          for (final name in names)
            _vaultRow(
              server,
              HostedVaultRef(server.id, name),
              open,
              unsentLine,
            ),
        ];
    }
    return [
      _Eyebrow('${server.name.toUpperCase()} · ${serverAuthority(server.url)}'),
      if (vaultRows.isNotEmpty) ...[
        _Group(rows: vaultRows),
        const SizedBox(height: 12),
      ],
      _Group(
        rows: [
          _SheetRow(
            key: Key('mobile-server-edit-url-${server.id}'),
            label: 'Edit server URL',
            onTap: () => _editUrl(server),
            trailing: const Icon(
              LucideIcons.chevronRight,
              size: 16,
              color: OmColors.fg2,
            ),
          ),
          _SheetRow(
            key: Key('mobile-server-remove-${server.id}'),
            label: 'Remove server…',
            color: OmColors.danger,
            onTap: () => _remove(server),
          ),
        ],
      ),
    ];
  }

  Widget _vaultRow(
    SavedServer server,
    HostedVaultRef vault,
    HostedVaultRef? open,
    String? Function(HostedVaultRef vault, String serverName) unsentLine,
  ) {
    final checked = vault == open;
    final line = unsentLine(vault, server.name);
    return _SheetRow(
      key: Key('mobile-server-vault-${server.id}-${vault.vaultName}'),
      label: vault.vaultName,
      detail: line,
      selected: checked,
      onTap: () => _switchTo(vault),
      trailing: _opening == vault
          ? const SizedBox.square(
              dimension: 16,
              child: CircularProgressIndicator(
                strokeWidth: 2,
                color: OmColors.accent,
              ),
            )
          : checked
          ? const Icon(LucideIcons.check, size: 22, color: OmColors.accent)
          : null,
    );
  }
}

/// A section eyebrow (pack 256): mono 500 12, letter spacing 1, `fg2`,
/// padded [22, 32, 8, 32].
class _Eyebrow extends StatelessWidget {
  const _Eyebrow(this.text);

  final String text;

  @override
  Widget build(BuildContext context) => Padding(
    padding: const EdgeInsets.fromLTRB(32, 22, 32, 8),
    child: Semantics(
      header: true,
      child: Text(
        text,
        style: OmType.mono(
          size: 12,
          height: 1.33,
          weight: FontWeight.w500,
          letterSpacing: 1,
          color: OmColors.fg2,
        ),
      ),
    ),
  );
}

/// A rounded `surface3` group of [rows] (x=16, r12), a 1 px `line1`
/// divider between rows.
class _Group extends StatelessWidget {
  const _Group({required this.rows});

  final List<Widget> rows;

  @override
  Widget build(BuildContext context) => Padding(
    padding: const EdgeInsets.symmetric(horizontal: 16),
    child: Container(
      clipBehavior: Clip.antiAlias,
      decoration: BoxDecoration(
        color: OmColors.surface3,
        borderRadius: BorderRadius.circular(12),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          for (final (i, row) in rows.indexed)
            if (i == 0)
              row
            else
              DecoratedBox(
                position: DecorationPosition.foreground,
                decoration: BoxDecoration(
                  border: Border(top: BorderSide(color: OmColors.line1)),
                ),
                child: row,
              ),
        ],
      ),
    ),
  );
}

/// A sheet row (pack 256): at least 52 high, padded [6, 16], gap 12; an
/// optional [leading] icon, [label] (Inter 17 in [color]) with an optional
/// [detail] line under it (Inter 13/1.38 `warn`), and an optional
/// [trailing] widget. Read as one button: [label], then [detail].
class _SheetRow extends StatelessWidget {
  const _SheetRow({
    super.key,
    required this.label,
    required this.onTap,
    this.detail,
    this.leading,
    this.trailing,
    this.color = OmColors.fg0,
    this.selected = false,
  });

  final String label;
  final String? detail;
  final VoidCallback onTap;
  final Widget? leading;
  final Widget? trailing;
  final Color color;
  final bool selected;

  @override
  Widget build(BuildContext context) {
    final detail = this.detail;
    return Semantics(
      container: true,
      button: true,
      selected: selected,
      label: detail == null ? label : '$label, $detail',
      excludeSemantics: true,
      onTap: onTap,
      child: GestureDetector(
        behavior: HitTestBehavior.opaque,
        onTap: onTap,
        child: Container(
          constraints: const BoxConstraints(minHeight: 52, minWidth: 44),
          padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 6),
          child: Row(
            children: [
              if (leading case final leading?) ...[
                leading,
                const SizedBox(width: 12),
              ],
              Expanded(
                child: Column(
                  mainAxisSize: MainAxisSize.min,
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(
                      label,
                      style: OmType.sans(size: 17, height: 1.29, color: color),
                    ),
                    if (detail != null)
                      Text(
                        detail,
                        style: OmType.sans(
                          size: 13,
                          height: 1.38,
                          color: OmColors.warn,
                        ),
                      ),
                  ],
                ),
              ),
              if (trailing case final trailing?) ...[
                const SizedBox(width: 12),
                trailing,
              ],
            ],
          ),
        ),
      ),
    );
  }
}

/// A server whose vault list can't be fetched (ruling Q14, pack 256): a 52
/// row with wifiOff, `Can't reach SERVER` and Retry.
class _UnreachableRow extends StatelessWidget {
  const _UnreachableRow({
    required this.serverName,
    required this.retryKey,
    required this.onRetry,
  });

  final String serverName;
  final Key retryKey;
  final VoidCallback onRetry;

  @override
  Widget build(BuildContext context) => Container(
    constraints: const BoxConstraints(minHeight: 52),
    padding: const EdgeInsets.only(left: 16, right: 6, top: 4, bottom: 4),
    child: Row(
      children: [
        const ExcludeSemantics(
          child: Icon(LucideIcons.wifiOff, size: 22, color: OmColors.warn),
        ),
        const SizedBox(width: 12),
        Expanded(
          child: Semantics(
            liveRegion: true,
            child: Text(
              "Can't reach $serverName",
              style: OmType.sans(size: 17, height: 1.29),
            ),
          ),
        ),
        ConnectNavButton(
          key: retryKey,
          label: 'Retry',
          bold: true,
          onTap: onRetry,
        ),
      ],
    ),
  );
}

/// A server's vault list on its way (pack 256): a 52 row with a 20 px
/// `accent` spinner.
class _SpinnerRow extends StatelessWidget {
  const _SpinnerRow();

  @override
  Widget build(BuildContext context) => const SizedBox(
    height: 52,
    child: Center(
      child: SizedBox.square(
        dimension: 20,
        child: CircularProgressIndicator(
          strokeWidth: 2,
          color: OmColors.accent,
        ),
      ),
    ),
  );
}

/// "Connect another server" (Req 53): A3's first-launch choices, with a
/// "Vaults" back button to the sheet.
class _ConnectAnotherScreen extends StatelessWidget {
  const _ConnectAnotherScreen();

  @override
  Widget build(BuildContext context) => Stack(
    children: [
      const FirstLaunchScreen(),
      SafeArea(
        child: Align(
          alignment: Alignment.topLeft,
          child: ConnectNavButton(
            key: const Key('mobile-connect-another-back'),
            label: 'Vaults',
            icon: LucideIcons.chevronLeft,
            onTap: () {
              if (!(ModalRoute.isCurrentOf(context) ?? true)) return;
              Navigator.of(context).pop();
            },
          ),
        ),
      ),
    ],
  );
}
