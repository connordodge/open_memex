import 'dart:async';

import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:lucide_icons_flutter/lucide_icons.dart';
import 'package:material_ui/material_ui.dart';

import '../../memex_cli.dart';
import '../../state/settings.dart';
import '../../state/vault_open_controller.dart';
import '../../state/vault_state.dart';
import '../../theme/colors.dart';
import '../../theme/typography.dart';
import '../../vault_access/errors.dart';
import '../../widgets/hosted/server_select.dart';
import '../servers/server_sheet.dart';
import 'connect_widgets.dart';
import 'manual_entry.dart' show serverAuthority;

/// Where the vault list's `GET /api/v1/vaults` is.
enum _ListState { loading, loaded, failed }

/// Pick a vault (board A3.4, Spec #248 Req 8): the vaults of [server], just
/// connected. Tapping one opens it through `vaultOpenControllerProvider`
/// and pops back to the app's first route (the shell). A vault that is
/// gone, or a refused schema, shows its error and stays on the list. As the
/// app's first route (a saved server and no vault open, #291) it has no
/// Back but a "Servers" button that opens the server sheet (ruling D23a),
/// and lists the vaults only once it is the top route.
class VaultListScreen extends ConsumerStatefulWidget {
  const VaultListScreen({super.key, required this.server});

  final SavedServer server;

  @override
  ConsumerState<VaultListScreen> createState() => _VaultListScreenState();
}

class _VaultListScreenState extends ConsumerState<VaultListScreen> {
  _ListState _list = _ListState.loading;
  List<String> _vaults = const [];
  String? _listError;

  /// The vault being opened; taps are ignored meanwhile.
  String? _opening;

  /// The last open's failure, shown in a banner.
  String? _openError;

  /// The number of the newest list request.
  int _epoch = 0;

  ModalRoute<Object?>? _route;

  SavedServer get _server {
    for (final s in ref.read(settingsProvider).savedServers) {
      if (s.id == widget.server.id) return s;
    }
    return widget.server;
  }

  /// The first list request was scheduled.
  bool _loadStarted = false;

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    _route = ModalRoute.of(context);
    // The list loads once its route is the top one: as the app's first
    // route under a connect flow (#291) it waits until that flow is popped.
    // The request writes the server's status: never during build.
    if (!_loadStarted && (_route?.isCurrent ?? true)) {
      _loadStarted = true;
      WidgetsBinding.instance.addPostFrameCallback((_) => _load());
    }
  }

  Future<void> _load() async {
    if (!mounted) return;
    final epoch = ++_epoch;
    final server = _server;
    setState(() {
      _list = _ListState.loading;
      _listError = null;
    });
    try {
      final body = await sendServerDialogRequest(
        ref,
        server,
        'GET',
        '/vaults',
        operation: 'list vaults',
      );
      if (!mounted || epoch != _epoch) return;
      final raw = body['vaults'];
      setState(() {
        _list = _ListState.loaded;
        _vaults = [
          if (raw is List)
            for (final v in raw)
              if (v is Map && v['name'] is String) v['name'] as String,
        ];
      });
    } on Object catch (e) {
      if (!mounted || epoch != _epoch) return;
      setState(() {
        _list = _ListState.failed;
        _listError = _listFailure(e, server);
      });
    }
  }

  String _listFailure(Object e, SavedServer server) => switch (e) {
    VaultUnreachableException() => "Can't reach ${serverAuthority(server.url)}",
    MemexException(code: 'unauthorized') =>
      "${server.name} didn't accept this access token",
    _ => "Can't list the vaults on ${server.name}",
  };

  Future<void> _open(String name) async {
    if (_opening != null) return;
    setState(() {
      _opening = name;
      _openError = null;
    });
    final outcome = await ref
        .read(vaultOpenControllerProvider)
        .openVault(HostedVaultRef(widget.server.id, name));
    if (!mounted) return;
    switch (outcome) {
      case VaultOpened():
        Navigator.of(context).popUntil((route) => route.isFirst);
      case VaultOpenFailure(:final message):
        setState(() {
          _opening = null;
          _openError = message;
        });
      case VaultOpenCancelled() || NoVaultToReopen():
        setState(() => _opening = null);
    }
  }

  /// The server sheet this list opened is showing.
  bool _sheetOpen = false;

  /// The root list's way out (ruling D23a): the server sheet, which works
  /// with no vault open (another server's vaults, Connect another server,
  /// Edit server URL, Remove server). A list that failed loads again once
  /// the sheet closes (its URL may have been edited).
  Future<void> _openServers() async {
    if (_sheetOpen || !(_route?.isCurrent ?? true)) return;
    _sheetOpen = true;
    try {
      await showServerSheet(context);
    } finally {
      if (mounted) {
        _sheetOpen = false;
        if (_list == _ListState.failed && (_route?.isCurrent ?? true)) {
          unawaited(_load());
        }
      }
    }
  }

  void _back() {
    if (!(_route?.isCurrent ?? true)) return;
    Navigator.of(context).pop();
  }

  @override
  Widget build(BuildContext context) {
    final server =
        ref.watch(
          settingsProvider.select(
            (s) => s.savedServers
                .where((x) => x.id == widget.server.id)
                .firstOrNull,
          ),
        ) ??
        widget.server;
    final count = _list == _ListState.loaded ? ' · ${_vaults.length}' : '';
    final openError = _openError;
    return Scaffold(
      key: const Key('mobile-vault-list'),
      backgroundColor: OmColors.surface1,
      body: SafeArea(
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            ConnectNavBar(
              // As the app's first route (no vault open, #291) there is
              // nothing to go back to: Servers in place of Back (D23a).
              leading: (_route?.canPop ?? true)
                  ? ConnectNavButton(
                      key: const Key('mobile-vault-back'),
                      label: 'Back',
                      icon: LucideIcons.chevronLeft,
                      onTap: _back,
                    )
                  : ConnectNavButton(
                      key: const Key('mobile-vault-servers'),
                      label: 'Servers',
                      icon: LucideIcons.server,
                      onTap: _openServers,
                    ),
            ),
            if (openError != null)
              Padding(
                padding: const EdgeInsets.fromLTRB(12, 4, 12, 8),
                child: ConnectBanner(
                  key: const Key('mobile-vault-error'),
                  text: openError,
                ),
              ),
            Expanded(
              child: SingleChildScrollView(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.stretch,
                  children: [
                    Padding(
                      padding: const EdgeInsets.fromLTRB(20, 0, 20, 4),
                      child: Semantics(
                        header: true,
                        child: Text(
                          server.name,
                          style: OmType.serif(
                            size: 34,
                            height: 1.21,
                            letterSpacing: -0.4,
                          ),
                        ),
                      ),
                    ),
                    Padding(
                      padding: const EdgeInsets.fromLTRB(20, 0, 20, 18),
                      child: Row(
                        children: [
                          Container(
                            width: 7,
                            height: 7,
                            decoration: const BoxDecoration(
                              color: OmColors.accent,
                              shape: BoxShape.circle,
                            ),
                          ),
                          const SizedBox(width: 8),
                          Flexible(
                            child: Text(
                              '${serverAuthority(server.url)} · connected',
                              style: OmType.mono(
                                size: 14,
                                height: 1.2,
                                color: OmColors.fg2,
                              ),
                            ),
                          ),
                        ],
                      ),
                    ),
                    Padding(
                      padding: const EdgeInsets.fromLTRB(20, 8, 20, 8),
                      child: Text(
                        'VAULTS ON ${server.name.toUpperCase()}$count',
                        style: OmType.mono(
                          size: 12,
                          height: 1.33,
                          weight: FontWeight.w500,
                          letterSpacing: 1,
                          color: OmColors.fg2,
                        ),
                      ),
                    ),
                    ..._body(),
                  ],
                ),
              ),
            ),
          ],
        ),
      ),
    );
  }

  List<Widget> _body() => switch (_list) {
    _ListState.loading => const [
      Padding(
        padding: EdgeInsets.only(top: 16),
        child: Center(
          child: SizedBox.square(
            dimension: 20,
            child: CircularProgressIndicator(
              strokeWidth: 2,
              color: OmColors.accent,
            ),
          ),
        ),
      ),
    ],
    _ListState.failed => [
      Padding(
        padding: const EdgeInsets.fromLTRB(20, 8, 20, 18),
        child: ConnectErrorBox(title: _listError ?? ''),
      ),
      Padding(
        padding: const EdgeInsets.symmetric(horizontal: 20),
        child: ConnectButton(
          key: const Key('mobile-vault-retry'),
          label: 'Try again',
          onTap: _load,
        ),
      ),
    ],
    _ListState.loaded => [
      for (final name in _vaults)
        _VaultRow(
          key: Key('mobile-vault-row-$name'),
          name: name,
          opening: _opening == name,
          onTap: () => _open(name),
        ),
      Padding(
        padding: const EdgeInsets.fromLTRB(20, 12, 20, 24),
        child: Text(
          'Create or delete vaults from the desktop app.',
          style: OmType.sans(size: 14, height: 1.43, color: OmColors.fg2),
        ),
      ),
    ],
  };
}

/// One vault row (pack 252, A3.4): 55 high plus a 1 px divider, read as a
/// button named after the vault.
class _VaultRow extends StatelessWidget {
  const _VaultRow({
    super.key,
    required this.name,
    required this.opening,
    required this.onTap,
  });

  final String name;
  final bool opening;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) => Semantics(
    button: true,
    label: name,
    onTap: onTap,
    excludeSemantics: true,
    child: GestureDetector(
      behavior: HitTestBehavior.opaque,
      onTap: onTap,
      child: Container(
        constraints: const BoxConstraints(minHeight: 56),
        padding: const EdgeInsets.symmetric(horizontal: 20, vertical: 6),
        decoration: BoxDecoration(
          border: Border(bottom: BorderSide(color: OmColors.line1)),
        ),
        child: Row(
          children: [
            const Icon(LucideIcons.vault, size: 22, color: OmColors.fg2),
            const SizedBox(width: 12),
            Expanded(
              child: Text(name, style: OmType.sans(size: 17, height: 1.29)),
            ),
            if (opening)
              const SizedBox.square(
                dimension: 16,
                child: CircularProgressIndicator(
                  strokeWidth: 2,
                  color: OmColors.accent,
                ),
              )
            else
              const Icon(
                LucideIcons.chevronRight,
                size: 16,
                color: OmColors.fg2,
              ),
          ],
        ),
      ),
    ),
  );
}
