import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:lucide_icons_flutter/lucide_icons.dart';
import 'package:material_ui/material_ui.dart';

import '../../state/server_connect.dart';
import '../../state/settings.dart';
import '../../state/vault_open_hosted.dart';
import '../../state/vault_state.dart';
import '../../theme/colors.dart';
import '../../theme/typography.dart';
import '../../vault_access/hosted/hosted_client.dart';
import '../connect/connect_widgets.dart';
import '../connect/manual_entry.dart'
    show agentTokenText, serverAuthority, urlRuleText;

/// The A4.7 hint under the URL field.
const editUrlHint =
    "To reach it away from home, use the server's Tailscale address.";

/// The error title for URL edit [outcome] of saved server [server] tried
/// at [url]: A3's outcome titles (pack 252), the desktop's "already saved
/// as" rule, or the URL rule. Null for a saved or cancelled edit.
String? editUrlError(ConnectOutcome outcome, SavedServer server, String url) =>
    switch (outcome) {
      ConnectSaved() || ConnectCancelled() => null,
      ConnectBadUrl() => urlRuleText,
      ConnectUrlTaken(:final other) =>
        '${normalizeServerUrl(url)} is already saved as ${other.name}',
      ConnectProbeFailed(:final probe) => switch (probe.kind) {
        ServerProbeKind.unauthorized =>
          "${server.name} didn't accept this access token",
        ServerProbeKind.agentToken => agentTokenText,
        ServerProbeKind.notMemex => hostedNotMemexMessage(
          normalizeServerUrl(url),
        ),
        ServerProbeKind.apiMismatch => _laterSentencesCapitalized(
          hostedApiMismatchMessage(server.name, probe.serverVersion ?? ''),
        ),
        ServerProbeKind.unreachable ||
        ServerProbeKind.connected => "Can't reach ${serverAuthority(url)}",
      },
    };

/// [text] with the first letter of each sentence after the first upper
/// case (as A3's Enter manually shows the desktop's lower-case copy).
String _laterSentencesCapitalized(String text) => text.replaceAllMapped(
  RegExp(r'([.!?] )([a-z])'),
  (m) => '${m[1]}${m[2]!.toUpperCase()}',
);

/// Edit server URL (board A4.7, Spec #248 Req 17, ruling D14): the saved
/// [server]'s URL in a field, and "Was" with the URL saved before the edit.
/// Save probes the new URL with the server's stored token through A3's
/// `probeAndUpdateUrl` and, on a connected probe only, saves the URL (the
/// id, name and token stay), moves the open vault's session onto it when
/// that vault is on the server, and pops with true. The keyboard's Done
/// saves too. Every other outcome keeps
/// the screen with its error and saves nothing. A second Save while the
/// probe runs does nothing. "Vaults" pops with false, saving nothing.
class EditServerUrlScreen extends ConsumerStatefulWidget {
  const EditServerUrlScreen({super.key, required this.server});

  final SavedServer server;

  @override
  ConsumerState<EditServerUrlScreen> createState() =>
      _EditServerUrlScreenState();
}

class _EditServerUrlScreenState extends ConsumerState<EditServerUrlScreen> {
  late final _url = TextEditingController(text: widget.server.url);

  /// The URL saved when the screen opened (lead ruling: "Was" shows it).
  late final String _was = widget.server.url;

  ModalRoute<Object?>? _route;

  /// A probe is running: Save shows a spinner and ignores presses.
  bool _busy = false;

  /// The screen was left: a late probe answer changes nothing.
  bool _closed = false;

  String? _error;

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    _route = ModalRoute.of(context);
  }

  @override
  void dispose() {
    _closed = true;
    _url.dispose();
    super.dispose();
  }

  Future<void> _save() async {
    if (_busy || _closed) return;
    final url = _url.text;
    if (httpServerHost(url) == null) {
      setState(() => _error = urlRuleText);
      return;
    }
    setState(() => _busy = true);
    final outcome = await ref
        .read(serverConnectProvider)
        .probeAndUpdateUrl(widget.server.id, url: url);
    if (!mounted || _closed) return;
    if (outcome is ConnectSaved) {
      _closed = true;
      await _moveOpenVault(outcome.server);
      if (!mounted) return;
      Navigator.of(context).pop(true);
      return;
    }
    setState(() {
      _busy = false;
      _error = editUrlError(outcome, widget.server, url) ?? _error;
    });
  }

  /// The open vault is on [saved], whose URL just changed: its session was
  /// built with the old URL, so it is opened again over [saved]'s new URL
  /// (as the launch's offline open does, sending nothing). Its polls, reads
  /// and saves, and the access token they carry, go to the new URL only.
  Future<void> _moveOpenVault(SavedServer saved) async {
    final open = ref.read(currentVaultProvider);
    if (open is! HostedVaultRef || open.serverId != saved.id) return;
    if (saved.url == widget.server.url) return;
    await ref.read(hostedOfflineOpenProvider)(open);
  }

  void _back() {
    if (!(_route?.isCurrent ?? true)) return;
    _closed = true;
    Navigator.of(context).pop(false);
  }

  @override
  Widget build(BuildContext context) {
    final error = _error;
    return Scaffold(
      backgroundColor: OmColors.surface1,
      body: SafeArea(
        child: Column(
          children: [
            ServersNavBar(
              leading: ConnectNavButton(
                key: const Key('mobile-edit-url-back'),
                label: 'Vaults',
                icon: LucideIcons.chevronLeft,
                onTap: _back,
              ),
              title: widget.server.name,
              trailing: ConnectNavButton(
                key: const Key('mobile-edit-url-save'),
                label: 'Save',
                bold: true,
                busy: _busy,
                onTap: _save,
              ),
            ),
            Expanded(
              child: SingleChildScrollView(
                padding: const EdgeInsets.fromLTRB(20, 18, 20, 24),
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.stretch,
                  children: [
                    if (error != null) ...[
                      Semantics(
                        liveRegion: true,
                        child: ConnectErrorBox(
                          key: const Key('mobile-edit-url-error'),
                          title: error,
                        ),
                      ),
                      const SizedBox(height: 18),
                    ],
                    ExcludeSemantics(
                      child: Text(
                        'Server URL',
                        style: OmType.sans(
                          size: 15,
                          height: 1.2,
                          color: OmColors.fg1,
                        ),
                      ),
                    ),
                    const SizedBox(height: 8),
                    _UrlField(
                      controller: _url,
                      error: error != null,
                      onSubmitted: _save,
                    ),
                    const SizedBox(height: 10),
                    Text(editUrlHint, style: _hintStyle),
                    const SizedBox(height: 18),
                    Text('Was $_was', style: _hintStyle),
                  ],
                ),
              ),
            ),
          ],
        ),
      ),
    );
  }
}

final _hintStyle = OmType.sans(size: 14, height: 1.43, color: OmColors.fg2);

/// The URL field (pack common.md Field): 50 high, mono 16, the `connect`
/// ring, or a 1.5 px `danger` ring with an [error].
class _UrlField extends StatelessWidget {
  const _UrlField({
    required this.controller,
    required this.error,
    required this.onSubmitted,
  });

  final TextEditingController controller;
  final bool error;

  /// The keyboard's Done: Save.
  final VoidCallback onSubmitted;

  @override
  Widget build(BuildContext context) => Container(
    constraints: const BoxConstraints(minHeight: 50),
    padding: const EdgeInsets.symmetric(horizontal: 14),
    decoration: BoxDecoration(
      color: OmColors.surface3,
      borderRadius: BorderRadius.circular(10),
      border: error
          ? Border.all(color: OmColors.danger, width: 1.5)
          : Border.all(color: connectRing),
    ),
    child: Semantics(
      label: 'Server URL',
      child: TextField(
        key: const Key('mobile-edit-url-field'),
        controller: controller,
        autocorrect: false,
        enableSuggestions: false,
        enableIMEPersonalizedLearning: false,
        smartDashesType: SmartDashesType.disabled,
        smartQuotesType: SmartQuotesType.disabled,
        keyboardType: TextInputType.url,
        textInputAction: TextInputAction.done,
        onSubmitted: (_) => onSubmitted(),
        cursorColor: OmColors.accent,
        style: OmType.mono(size: 16, height: 1.2, color: OmColors.fg0),
        decoration: const InputDecoration(
          isCollapsed: true,
          border: InputBorder.none,
          enabledBorder: InputBorder.none,
          focusedBorder: InputBorder.none,
          filled: false,
          contentPadding: EdgeInsets.symmetric(vertical: 14),
        ),
      ),
    ),
  );
}

/// The nav bar of the server sheet and the edit screen (pack 256): 44
/// high, [leading] at the left, [title] centred on the bar, [trailing] at
/// the right. The title's column is half the bar, so it stays centred
/// whatever the side controls' widths.
class ServersNavBar extends StatelessWidget {
  const ServersNavBar({
    super.key,
    required this.title,
    this.leading,
    this.trailing,
  });

  final String title;
  final Widget? leading;
  final Widget? trailing;

  @override
  Widget build(BuildContext context) => ConstrainedBox(
    constraints: const BoxConstraints(minHeight: 44),
    child: Padding(
      padding: const EdgeInsets.symmetric(horizontal: 8),
      child: Row(
        children: [
          Expanded(
            child: Align(
              alignment: Alignment.centerLeft,
              child: leading ?? const SizedBox.shrink(),
            ),
          ),
          Expanded(
            flex: 2,
            child: Semantics(
              header: true,
              child: Text(
                title,
                textAlign: TextAlign.center,
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
                style: OmType.sans(
                  size: 17,
                  height: 1.2,
                  weight: FontWeight.w600,
                ),
              ),
            ),
          ),
          Expanded(
            child: Align(
              alignment: Alignment.centerRight,
              child: trailing ?? const SizedBox.shrink(),
            ),
          ),
        ],
      ),
    ),
  );
}
