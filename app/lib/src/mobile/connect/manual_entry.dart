import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:lucide_icons_flutter/lucide_icons.dart';
import 'package:material_ui/material_ui.dart';

import '../../state/device_word.dart';
import '../../state/server_connect.dart';
import '../../state/settings.dart';
import '../../state/vault_open_hosted.dart';
import '../../theme/colors.dart';
import '../../theme/typography.dart';
import '../../vault_access/hosted/hosted_client.dart';
import 'connect_widgets.dart';
import 'scan_screen.dart';
import 'vault_list.dart';

/// The URL rule (desktop `_schemeError`, sentence case; Spec #248 Req 11).
const urlRuleText = 'Enter a URL starting with http:// or https://';

/// The agent-token outcome (desktop connect dialog, sentence case).
const agentTokenText =
    "That's the agent token — paste the access token from "
    '<vault root>/.memex/access-token';

/// The rejected-token hint (board A3.6).
const tokenRejectedHint =
    'Scan a new connect code, or copy the token from '
    '<vault root>/.memex/access-token on the server.';

/// The Local Network line under the unreachable hint (ruling Q3).
const localNetworkText =
    'Check that Local Network is on for Open Memex in Settings.';

/// What the error box offers under the fields.
enum _ErrorAction { none, retry, scan }

/// Which field an error rings in `danger`.
enum _ErrorField { url, token }

/// An Enter manually error (boards A3.5, A3.6; desktop copy for the
/// outcomes with no board).
class _ManualError {
  const _ManualError(
    this.title, {
    this.lines = const [],
    required this.field,
    this.action = _ErrorAction.none,
  });

  final String title;
  final List<String> lines;
  final _ErrorField field;
  final _ErrorAction action;
}

/// The host and port [url] shows as (`100.101.102.103:7878`).
String serverAuthority(String url) {
  final uri = Uri.tryParse(normalizeServerUrl(url));
  if (uri == null || uri.host.isEmpty) return url.trim();
  final host = uri.host.contains(':') ? '[${uri.host}]' : uri.host;
  return uri.hasPort ? '$host:${uri.port}' : host;
}

/// [text] with the first letter of each sentence after the first upper
/// case (the desktop copy is lower case; the first sentence may start with
/// a server name, which keeps its case).
String _laterSentencesCapitalized(String text) => text.replaceAllMapped(
  RegExp(r'([.!?] )([a-z])'),
  (m) => '${m[1]}${m[2]!.toUpperCase()}',
);

/// Enter manually (boards A3.3, A3.5, A3.6; Spec #248 Req 11, 14, 15). The
/// token field is obscured with autocorrect, suggestions, IME learning and
/// autofill off (ruling D7 (5)). Connect probes first and saves only on a
/// connected probe, then shows the server's vaults; every other outcome
/// keeps the entered URL and token and shows its error.
///
/// [url] and [token] fill the fields. [codeName] is the name of the
/// scanned connect code this screen was filled from (the server is saved
/// under it), and [failure] that code's failed probe, shown at once.
class ManualEntryScreen extends ConsumerStatefulWidget {
  const ManualEntryScreen({
    super.key,
    this.url = '',
    this.token = '',
    this.codeName,
    this.failure,
  });

  final String url;
  final String token;
  final String? codeName;
  final ServerProbe? failure;

  @override
  ConsumerState<ManualEntryScreen> createState() => _ManualEntryScreenState();
}

class _ManualEntryScreenState extends ConsumerState<ManualEntryScreen> {
  late final _url = TextEditingController(text: widget.url);
  late final _token = TextEditingController(text: widget.token);
  ModalRoute<Object?>? _route;

  bool _showToken = false;

  /// A probe is running: Connect shows a spinner and ignores presses.
  bool _busy = false;

  /// Cancel or Scan connect code left the screen: a late probe answer
  /// changes nothing.
  bool _closed = false;

  _ManualError? _error;

  @override
  void initState() {
    super.initState();
    if (widget.failure case final probe?) {
      _error = _errorFor(probe, widget.url, _displayName(widget.url));
    }
  }

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    _route = ModalRoute.of(context);
  }

  @override
  void dispose() {
    _closed = true;
    _url.dispose();
    _token.dispose();
    super.dispose();
  }

  /// The name the copy uses for the server at [url]: the saved server's
  /// when the URL is saved, else the scanned code's, else the URL's host
  /// (the desktop default; lead ruling Q1).
  String _displayName(String url) {
    final saved = savedServerMatching(
      ref.read(settingsProvider).savedServers,
      url,
    );
    if (saved != null) return saved.name;
    final code = widget.codeName?.trim() ?? '';
    if (code.isNotEmpty) return code;
    return httpServerHost(url) ?? url.trim();
  }

  _ManualError _errorFor(ServerProbe probe, String url, String name) {
    final device = ref.read(deviceWordProvider);
    return switch (probe.kind) {
      ServerProbeKind.unreachable => _ManualError(
        "Can't reach ${serverAuthority(url)}",
        lines: [
          'Check that the vault server is running and that this $device is '
              'on the same network or tailnet.',
          localNetworkText,
        ],
        field: _ErrorField.url,
        action: _ErrorAction.retry,
      ),
      ServerProbeKind.unauthorized => _ManualError(
        "$name didn't accept this access token",
        lines: const [tokenRejectedHint],
        field: _ErrorField.token,
        action: _ErrorAction.scan,
      ),
      ServerProbeKind.agentToken => const _ManualError(
        agentTokenText,
        field: _ErrorField.token,
      ),
      ServerProbeKind.notMemex => _ManualError(
        hostedNotMemexMessage(normalizeServerUrl(url)),
        field: _ErrorField.url,
      ),
      ServerProbeKind.apiMismatch => _ManualError(
        _laterSentencesCapitalized(
          hostedApiMismatchMessage(name, probe.serverVersion ?? ''),
        ),
        field: _ErrorField.url,
      ),
      // A connected probe is never an error; kept for exhaustiveness.
      ServerProbeKind.connected => _ManualError(
        "Can't reach ${serverAuthority(url)}",
        field: _ErrorField.url,
      ),
    };
  }

  Future<void> _connect() async {
    if (_busy || _closed) return;
    final url = _url.text;
    final token = _token.text.trim();
    if (httpServerHost(url) == null) {
      setState(
        () => _error = const _ManualError(urlRuleText, field: _ErrorField.url),
      );
      return;
    }
    final name = _displayName(url);
    setState(() => _busy = true);
    final outcome = await ref
        .read(serverConnectProvider)
        .probeAndSave(
          url: url,
          token: token,
          name: widget.codeName,
          cancelled: () => _closed,
        );
    if (!mounted || _closed) return;
    switch (outcome) {
      case ConnectSaved(:final server):
        setState(() {
          _busy = false;
          _error = null;
        });
        await Navigator.of(context)
            .push(connectRoute<void>(VaultListScreen(server: server)));
      case ConnectProbeFailed(:final probe):
        setState(() {
          _busy = false;
          _error = _errorFor(probe, url, name);
        });
      case ConnectBadUrl():
        setState(() {
          _busy = false;
          _error = const _ManualError(urlRuleText, field: _ErrorField.url);
        });
      case ConnectUrlTaken() || ConnectCancelled():
        setState(() => _busy = false);
    }
  }

  void _cancel() {
    if (!(_route?.isCurrent ?? true)) return;
    _closed = true;
    Navigator.of(context).pop();
  }

  void _scan() {
    if (_busy || !(_route?.isCurrent ?? true)) return;
    _closed = true;
    replaceConnect(context, const ScanScreen());
  }

  @override
  Widget build(BuildContext context) {
    final device = ref.watch(deviceWordProvider);
    final error = _error;
    final action = error?.action ?? _ErrorAction.none;
    return Scaffold(
      backgroundColor: OmColors.surface1,
      body: SafeArea(
        child: Column(
          children: [
            ConnectNavBar(
              leading: ConnectNavButton(
                key: const Key('mobile-manual-cancel'),
                label: 'Cancel',
                onTap: _cancel,
              ),
              title: 'Enter manually',
              trailing: ConnectNavButton(
                key: const Key('mobile-manual-connect'),
                label: 'Connect',
                bold: true,
                busy: _busy,
                onTap: _connect,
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
                          key: const Key('mobile-manual-error'),
                          title: error.title,
                          lines: error.lines,
                        ),
                      ),
                      const SizedBox(height: 18),
                    ],
                    _ConnectField(
                      label: 'Server URL',
                      fieldKey: const Key('mobile-manual-url'),
                      controller: _url,
                      error: error?.field == _ErrorField.url,
                      keyboardType: TextInputType.url,
                      textInputAction: TextInputAction.next,
                    ),
                    const SizedBox(height: 18),
                    _ConnectField(
                      label: 'Access token',
                      fieldKey: const Key('mobile-manual-token'),
                      controller: _token,
                      error: error?.field == _ErrorField.token,
                      obscure: !_showToken,
                      textInputAction: TextInputAction.go,
                      onSubmitted: (_) => _connect(),
                      trailing: ConnectNavButton(
                        key: const Key('mobile-manual-token-toggle'),
                        label: _showToken ? 'Hide token' : 'Show token',
                        onTap: () => setState(() => _showToken = !_showToken),
                        child: Icon(
                          _showToken ? LucideIcons.eyeOff : LucideIcons.eye,
                          size: 22,
                          color: OmColors.fg2,
                        ),
                      ),
                    ),
                    if (action == _ErrorAction.none) ...[
                      const SizedBox(height: 2),
                      Text(
                        'From <vault root>/.memex/access-token on the server. '
                        "Kept in this $device's Keychain.",
                        style: _hintStyle,
                      ),
                      const SizedBox(height: 24),
                      Text(
                        "Away from home? Use the server's Tailscale address.",
                        style: _hintStyle,
                      ),
                    ] else ...[
                      const SizedBox(height: 25),
                      if (action == _ErrorAction.retry)
                        ConnectButton(
                          key: const Key('mobile-manual-retry'),
                          label: 'Try again',
                          onTap: _connect,
                        )
                      else
                        ConnectButton(
                          key: const Key('mobile-manual-scan'),
                          label: 'Scan connect code',
                          icon: LucideIcons.qrCode,
                          onTap: _scan,
                        ),
                    ],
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

/// A labelled field (pack common.md Field): the label above, a 50 high box
/// holding the text in mono 16, and an optional [trailing] control inside
/// its right end. The field's own semantics node reads [label].
class _ConnectField extends StatelessWidget {
  const _ConnectField({
    required this.label,
    required this.fieldKey,
    required this.controller,
    required this.error,
    this.obscure = false,
    this.keyboardType,
    this.textInputAction,
    this.onSubmitted,
    this.trailing,
  });

  final String label;
  final Key fieldKey;
  final TextEditingController controller;
  final bool error;
  final bool obscure;
  final TextInputType? keyboardType;
  final TextInputAction? textInputAction;
  final ValueChanged<String>? onSubmitted;
  final Widget? trailing;

  @override
  Widget build(BuildContext context) => Column(
    crossAxisAlignment: CrossAxisAlignment.stretch,
    children: [
      ExcludeSemantics(
        child: Text(
          label,
          style: OmType.sans(size: 15, height: 1.2, color: OmColors.fg1),
        ),
      ),
      const SizedBox(height: 8),
      Container(
        constraints: const BoxConstraints(minHeight: 50),
        padding: EdgeInsets.only(left: 14, right: trailing == null ? 14 : 4),
        decoration: BoxDecoration(
          color: OmColors.surface3,
          borderRadius: BorderRadius.circular(10),
          border: error
              ? Border.all(color: OmColors.danger, width: 1.5)
              : Border.all(color: connectRing),
        ),
        child: Row(
          children: [
            Expanded(
              child: Semantics(
                label: label,
                child: TextField(
                  key: fieldKey,
                  controller: controller,
                  obscureText: obscure,
                  autocorrect: false,
                  enableSuggestions: false,
                  enableIMEPersonalizedLearning: false,
                  smartDashesType: SmartDashesType.disabled,
                  smartQuotesType: SmartQuotesType.disabled,
                  keyboardType: keyboardType,
                  textInputAction: textInputAction,
                  onSubmitted: onSubmitted,
                  cursorColor: OmColors.accent,
                  style: OmType.mono(
                    size: 16,
                    height: 1.2,
                    color: OmColors.fg0,
                  ),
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
            ),
            ?trailing,
          ],
        ),
      ),
    ],
  );
}
