// WI #411 (Spec #394 req 13, 15, 22-30, 46; design pack
// design/394-agents-sheet/packs/411.md, RULINGS #3, #12, #15-#17): the
// Agents sheet's Connect tab.
//
// Token lifetime (req 27): the access token is read from
// `tokenStoreProvider` only (a) when the tab opens, to derive the mask,
// then dropped; (b) inside each token-bearing Copy's `text` function; and
// (c) on each Reveal. While revealed it lives only in this tab's State
// (`_revealed`), so closing the sheet drops it. It never reaches a
// provider, a Semantics label, a log line or an error.
//
// WI #217 (Spec #197 R65-R67, TD11; ruling D17; design pack 217): on each
// open the tab sends one `GET /api/v1/agent-token` with the access token
// and keeps the answer in the token store under `agentTokenStoreId`. The
// agent token then follows the same lifetime rules: masked from the open,
// read from the keychain on each Copy and Reveal. Against an older server
// (404 `not_found`) the access token stays, with the update notice. The
// Claude Desktop detection compares the config's token with the access
// token here, in this State, per detection.
import 'package:flutter/widgets.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:lucide_icons_flutter/lucide_icons.dart';
import 'package:path/path.dart' as p;

import '../../agents_sheet/connect/claude_config_match.dart';
import '../../agents_sheet/connect/claude_config_reader.dart';
import '../../agents_sheet/connect/snippets.dart';
import '../../agents_sheet/connect/token_text.dart';
import '../../state/agents_sheet/connect_tab_state.dart';
import '../../state/app_focus.dart';
import '../../state/hosted_connection_state.dart';
import '../../state/settings.dart';
import '../../state/token_store.dart';
import '../../state/vault_open_hosted.dart';
import '../../state/vault_state.dart';
import '../../vault_access/hosted/hosted_client.dart';
import '../../vault_access/hosted/hosted_vault_access.dart'
    show hostedHttpClientProvider;
import '../../vault_access/hosted/utc_offset.dart';
import '../../theme/colors.dart';
import '../../theme/typography.dart';
import '../atoms.dart';
import '../memex_too_old_dialog.dart' show locateMemexBinary;
import '../om_copy_button.dart';
import 'agents_sheet.dart' show agentsHostedDocsUrl;
import 'agents_tab_loading.dart';
import 'connect/code_block.dart';
import 'connect/controls.dart';
import 'connect/detection_line.dart';
import 'connect/older_server_notice.dart';
import 'connect/step.dart';
import 'connect/token_row.dart';

/// Sends one `GET /api/v1/agent-token` to [server] with [accessToken]
/// (WI #217): a [HostedClient] built as the picker probes build one,
/// through `hostedHttpClientProvider`. Holds no token: both are passed per
/// call.
final _agentTokenFetchProvider =
    Provider<Future<AgentTokenResult> Function(SavedServer, String)>(
      (ref) =>
          (server, accessToken) => HostedClient(
            ref,
            serverId: server.id,
            serverName: server.name,
            serverUrl: server.url,
            accessToken: accessToken,
            httpClient: ref.read(hostedHttpClientProvider),
          ).agentToken(),
    );

/// Which token the hosted tab hands agents, once the open-time keychain
/// read and agent-token request have answered (WI #217).
enum _HostedToken {
  /// The agent token, fetched now or kept from before (R65).
  agent,

  /// The access token: the server is older than the agent-token route
  /// (R67).
  access,

  /// No access token in the keychain: nothing was asked of the server.
  noAccessToken,

  /// None kept and the server did not answer (R66).
  unreachable,

  /// The server refused the access token: 401 (R66).
  refused,
}

/// The Agents sheet's `Connect` tab body: setup snippets for Claude
/// Desktop and Claude Code on the open vault.
class ConnectTab extends ConsumerWidget {
  const ConnectTab({super.key});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final vault = ref.watch(currentVaultProvider);
    if (vault == null) return const SizedBox.shrink();
    // A new vault starts afresh: its own reads, masked, recall on.
    return _ConnectBody(key: ValueKey(vault), vault: vault);
  }
}

const _localIntro =
    'Give an MCP client this vault. The snippets already hold this vault’s '
    'path and the memex this app runs.';
const _bundledIntro =
    'Give an MCP client this vault. The snippets already hold this vault’s '
    'path and the memex that ships inside Open Memex.';
const _hostedIntro =
    'Agents reach this vault through its vault server. Every client needs '
    'the MCP address and the access token.';
const _accessTokenLabel = 'Access token · from this computer’s keychain';
const _restartTitle = 'Quit and reopen Claude Desktop';
const _terminalTitle = 'Run this in a terminal';

class _ConnectBody extends ConsumerStatefulWidget {
  const _ConnectBody({super.key, required this.vault});

  final VaultRef vault;

  @override
  ConsumerState<_ConnectBody> createState() => _ConnectBodyState();
}

class _ConnectBodyState extends ConsumerState<_ConnectBody> {
  /// The `Include semantic recall` switch (local vaults); on by default.
  bool _withEmbeddings = true;

  /// The last detection result; null until the first read finishes.
  ClaudeDesktopSetup? _setup;

  /// This tab is waiting on a config read; further requests are dropped.
  /// [claudeConfigReadsProvider] keeps it to one read across remounts.
  bool _detecting = false;

  /// Which token the hosted tab hands agents; null until the open-time
  /// keychain read and agent-token request have answered (WI #217).
  _HostedToken? _hostedToken;

  /// A config read that finished before [_hostedToken] was known: matched
  /// again once it is, then dropped (WI #217).
  ClaudeConfigRead? _readBeforeToken;

  /// The open-time access token, held only from the moment [_hostedToken]
  /// is known until the config read then in flight has compared with it,
  /// so that opening reads the access token once (WI #217).
  String? _openAccessToken;

  /// The masked form of the keychain token handed out ([_hostedToken]);
  /// null when there is none.
  MaskedTokenText? _masked;

  /// The real token, only while revealed (req 27).
  String? _revealed;

  /// A Reveal's Keychain read is in flight; further presses are ignored.
  bool _revealing = false;

  /// The `Locate memex…` picker is open.
  bool _locating = false;

  /// [_loadToken] is running; further calls are dropped.
  bool _loadingToken = false;

  /// The saved server's URL changed while [_loadToken] ran: its answer is
  /// dropped and it runs again.
  bool _reloadToken = false;

  @override
  void initState() {
    super.initState();
    // Mounted means Connect is shown (the shell builds only the active
    // tab), so this read is the "shown" / "shown again" one.
    _detect();
    ref.listenManual<bool>(appFocusProvider, (previous, focused) {
      if (previous == false && focused) _detect();
    });
    if (widget.vault case HostedVaultRef(:final serverId)) {
      ref.listenManual<SavedServer?>(
        settingsProvider.select(
          (s) => s.savedServers.where((x) => x.id == serverId).firstOrNull,
        ),
        _serverSaved,
      );
      _loadToken();
    }
  }

  /// The saved server was written (the No-token row's `Update token`, an
  /// edit of the server): with no access token at the open, or a new URL,
  /// the open flow runs again, so agents still get the agent token (R65).
  void _serverSaved(SavedServer? previous, SavedServer? next) {
    if (next == null) return; // Removed: only the intro shows.
    final moved =
        previous == null ||
        normalizeServerUrl(previous.url) != normalizeServerUrl(next.url);
    if (_loadingToken) {
      if (moved) _reloadToken = true;
      return;
    }
    if (moved || _hostedToken == _HostedToken.noAccessToken) {
      // Detection compares with the access token only once agents get the
      // agent token, so it reads again after.
      _loadToken().then((_) {
        if (mounted) _detect();
      });
    }
  }

  // --- Claude Desktop detection (req 13, 29) -------------------------------

  /// What the config is matched against, or null when the hosted vault's
  /// server is no longer saved.
  ClaudeVaultTarget? _target() => switch (widget.vault) {
    LocalVaultRef(:final path) => LocalClaudeVaultTarget(p.absolute(path)),
    HostedVaultRef(:final vaultName) => switch (_server()) {
      null => null,
      final server => HostedClaudeVaultTarget(
        mcpAddress(serverUrl: server.url, vaultName: vaultName),
      ),
    },
  };

  Future<void> _detect() async {
    if (_detecting) return;
    final target = _target();
    if (target == null) return;
    _detecting = true;
    ClaudeConfigRead? read;
    String? accessToken;
    var tokenUnknown = false;
    try {
      read = await ref.read(claudeConfigReadsProvider).read();
      if (!mounted) return;
      if (widget.vault case HostedVaultRef(:final serverId)) {
        switch (_hostedToken) {
          case null:
            tokenUnknown = true;
          // Agents get the agent token: a config still holding the access
          // token says so (R66). Compared here, never kept.
          case _HostedToken.agent:
            accessToken = _openAccessToken ?? await _readEntry(serverId);
            if (!mounted) return;
          case _:
            break;
        }
      }
    } on Object {
      // Never shown or logged: only the fixed copy appears (req 29).
      read = null;
    } finally {
      _detecting = false;
      _openAccessToken = null;
    }
    if (tokenUnknown) _readBeforeToken = read;
    if (!mounted) return;
    setState(() => _setup = _match(read, target, accessToken));
  }

  /// [read] matched against [target], comparing a hosted match's token with
  /// [accessToken] when given; an unreadable result when [read] is null or
  /// matching throws.
  ClaudeDesktopSetup _match(
    ClaudeConfigRead? read,
    ClaudeVaultTarget target,
    String? accessToken,
  ) {
    if (read == null) return const ClaudeDesktopConfigUnreadable();
    try {
      return detectClaudeDesktopSetup(
        read,
        vault: target,
        homeDirectory: claudeHomeDirectory(),
        resolvePath: resolveSymlinksOrSelf,
        accessToken: accessToken,
      );
    } on Object {
      return const ClaudeDesktopConfigUnreadable();
    }
  }

  // --- The access token (req 26, 27) ---------------------------------------

  SavedServer? _server() => switch (widget.vault) {
    HostedVaultRef(:final serverId) =>
      ref
          .read(settingsProvider)
          .savedServers
          .where((s) => s.id == serverId)
          .firstOrNull,
    LocalVaultRef() => null,
  };

  /// One keychain read of the token store entry [id]; null when there is
  /// none or the read fails (the failure is dropped unlogged).
  Future<String?> _readEntry(String id) async {
    try {
      return await ref.read(tokenStoreProvider).read(id);
    } on Object {
      return null;
    }
  }

  /// One keychain read of the token handed out: the agent token's entry
  /// while agents get it, the access token's only for a server older than
  /// the agent-token route (R67). In every other state no token is handed
  /// out and nothing is read: never the access token in an agent's place.
  Future<String?> _readToken() async {
    final vault = widget.vault;
    if (vault is! HostedVaultRef) return null;
    return switch (_hostedToken) {
      _HostedToken.agent => _readEntry(agentTokenStoreId(vault.serverId)),
      _HostedToken.access => _readEntry(vault.serverId),
      _ => null,
    };
  }

  /// [token] masked, its Semantics label naming the token handed out.
  MaskedTokenText _maskOf(String token) => MaskedTokenText(
    token,
    name: _hostedToken == _HostedToken.agent ? 'agent token' : 'access token',
  );

  /// The open: one read of the access token, then (with one) one
  /// `GET /api/v1/agent-token` (R65). An answered token is kept under
  /// `agentTokenStoreId`; with no answer the kept one, if any, is used
  /// (R66); an older server keeps the access token (R67).
  Future<void> _loadToken() async {
    if (_loadingToken) return;
    _loadingToken = true;
    try {
      do {
        _reloadToken = false;
        await _loadTokenOnce();
      } while (_reloadToken && mounted);
    } finally {
      _loadingToken = false;
    }
  }

  Future<void> _loadTokenOnce() async {
    final vault = widget.vault;
    if (vault is! HostedVaultRef) return;
    final agentId = agentTokenStoreId(vault.serverId);
    final access = await _readEntry(vault.serverId);
    if (!mounted) return;
    final server = _server();
    final _HostedToken kind;
    String? handedOut;
    if (access == null) {
      kind = _HostedToken.noAccessToken;
    } else if (server == null) {
      // Nothing is shown but the intro; nothing to ask.
      kind = _HostedToken.access;
      handedOut = access;
    } else {
      final result = await ref.read(_agentTokenFetchProvider)(server, access);
      if (!mounted) return;
      // The server was removed or moved while asked: its answer is not
      // kept (P8); a move runs the open again ([_serverSaved]).
      if (_reloadToken || _server() == null) return;
      switch (result) {
        case AgentTokenOk(:final token):
          var kept = true;
          try {
            await ref.read(tokenStoreProvider).write(agentId, token);
          } on Object {
            // Dropped unlogged: the next open fetches it again.
            kept = false;
          }
          if (!mounted) return;
          kind = _HostedToken.agent;
          // A failed write shows what a Copy hands out: the kept one, if any.
          handedOut = kept ? token : await _readEntry(agentId);
          if (!mounted) return;
        case AgentTokenTooOld():
          kind = _HostedToken.access;
          handedOut = access;
        case AgentTokenUnauthorized():
          kind = _HostedToken.refused;
        case AgentTokenUnreachable():
          handedOut = await _readEntry(agentId);
          if (!mounted) return;
          kind = handedOut == null
              ? _HostedToken.unreachable
              : _HostedToken.agent;
      }
    }
    final compareWith = kind == _HostedToken.agent ? access : null;
    final readBefore = _readBeforeToken;
    _readBeforeToken = null;
    // A config read still in flight compares with this read's token.
    if (_detecting) _openAccessToken = compareWith;
    final target = _target();
    setState(() {
      _hostedToken = kind;
      _masked = handedOut == null ? null : _maskOf(handedOut);
      _revealed = null;
      if (readBefore != null && target != null) {
        _setup = _match(readBefore, target, compareWith);
      }
    });
  }

  /// Hide masks again at once (no read); Reveal reads the Keychain once.
  Future<void> _toggleReveal() async {
    if (_revealed != null) {
      setState(() => _revealed = null);
      return;
    }
    // Set before the first await so a second press is ignored.
    if (_revealing) return;
    _revealing = true;
    final token = await _readToken();
    _revealing = false;
    if (!mounted) return;
    setState(() {
      _masked = token == null ? null : _maskOf(token);
      _revealed = token;
    });
  }

  /// A Copy's token: read afresh on each press (the agent token's entry
  /// while agents get it), the placeholder when the keychain has none.
  Future<TokenText> _copyToken() async {
    final token = await _readToken();
    return token == null ? const PlaceholderTokenText() : RealTokenText(token);
  }

  // --- memex binary (req 15) -----------------------------------------------

  Future<void> _locate() async {
    if (_locating) return;
    _locating = true;
    try {
      await locateMemexBinary(ref.read(settingsProvider.notifier));
    } finally {
      _locating = false;
    }
  }

  // --- Build ---------------------------------------------------------------

  @override
  Widget build(BuildContext context) {
    final settings = ref.watch(settingsProvider);
    final binary = settings.memexBinaryPath;
    final memex = binary == null || binary.isEmpty ? null : binary;
    final client = ref.watch(connectClientProvider(widget.vault));
    final clientSwitch = ConnectClientSwitch(
      value: client,
      onChanged: (c) =>
          ref.read(connectClientProvider(widget.vault).notifier).state = c,
    );
    final children = switch (widget.vault) {
      LocalVaultRef(:final path) => _local(
        vaultPath: p.absolute(path),
        memex: memex,
        client: client,
        clientSwitch: clientSwitch,
      ),
      HostedVaultRef(:final vaultName) => _hosted(
        vaultName: vaultName,
        memex: memex,
        client: client,
        clientSwitch: clientSwitch,
      ),
    };
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: children,
    );
  }

  Widget _intro(String text) => Text(
    text,
    style: OmType.sans(size: 12.5, height: 1.55, color: OmColors.fg2),
  );

  /// The detection line (Claude Desktop pane), once a read has finished.
  List<Widget> _detection() => [
    if (_setup case final setup?)
      ConnectDetectionLine(setup: setup, onCheckAgain: _detect),
  ];

  /// `Move Open Memex to Applications first; this path changes.`, above
  /// step 1 in fg1 (req 15).
  List<Widget> _unstableWarning(String memex) => [
    if (isUnstableMemexPath(memex))
      Padding(
        padding: const EdgeInsets.only(top: 14),
        child: Text(
          'Move Open Memex to Applications first; this path changes.',
          style: OmType.sans(size: 12.5, height: 1.5, color: OmColors.fg1),
        ),
      ),
  ];

  /// `memex wasn't found.` and `Locate memex…`, in place of the snippets.
  Widget _noBinary() => Padding(
    padding: const EdgeInsets.only(top: 16),
    child: Wrap(
      spacing: 12,
      runSpacing: 8,
      crossAxisAlignment: WrapCrossAlignment.center,
      children: [
        Text(
          'memex wasn\'t found.',
          style: OmType.sans(
            size: 13,
            weight: FontWeight.w500,
            height: 1.4,
            color: OmColors.fg0,
          ),
        ),
        OmButton(
          onPressed: _locate,
          kind: OmButtonKind.secondary,
          focusable: true,
          label: 'Locate memex…',
        ),
      ],
    ),
  );

  List<Widget> _local({
    required String vaultPath,
    required String? memex,
    required ConnectClient client,
    required Widget clientSwitch,
  }) {
    final bundled = memex != null && isBundledMemexPath(memex);
    final recall = ConnectRecallSwitch(
      value: _withEmbeddings,
      onChanged: (on) => setState(() => _withEmbeddings = on),
    );
    return [
      _intro(bundled ? _bundledIntro : _localIntro),
      const SizedBox(height: 14),
      clientSwitch,
      if (client == ConnectClient.claudeDesktop) ..._detection(),
      if (memex == null)
        _noBinary()
      else ...[
        ..._unstableWarning(memex),
        ...switch (client) {
          ConnectClient.claudeDesktop => _localDesktop(
            memex,
            vaultPath,
            recall,
          ),
          ConnectClient.claudeCode => _localCode(memex, vaultPath, recall),
        },
      ],
    ];
  }

  List<Widget> _localDesktop(String memex, String vaultPath, Widget recall) {
    final config = localClaudeDesktopConfig(
      memexPath: memex,
      vaultPath: vaultPath,
      withEmbeddings: _withEmbeddings,
    );
    return [
      ConnectStep(
        number: 1,
        title: 'Open Claude Desktop’s config file',
        children: [
          ConnectCodeBlock(
            text: claudeDesktopConfigPath,
            copy: OmCopyButton(
              text: () => claudeDesktopConfigPath,
              semanticLabel: 'Copy config file path',
            ),
          ),
        ],
      ),
      ConnectStep(
        number: 2,
        title: 'Merge this into its mcpServers',
        children: [
          recall,
          ConnectCodeBlock(
            text: config,
            syntax: ConnectCodeSyntax.json,
            copy: OmCopyButton(
              text: () => config,
              semanticLabel: 'Copy Claude Desktop config',
            ),
          ),
        ],
      ),
      const ConnectStep(
        number: 3,
        title: _restartTitle,
        children: [
          ConnectStepNote(
            'Its tools menu then lists the memex tools, and it shows under '
            'Live as soon as it connects. Do this again after every Open '
            'Memex update.',
            top: 0,
          ),
        ],
      ),
    ];
  }

  List<Widget> _localCode(String memex, String vaultPath, Widget recall) {
    final command = localClaudeCodeCommand(
      memexPath: memex,
      vaultPath: vaultPath,
      withEmbeddings: _withEmbeddings,
    );
    return [
      ConnectStep(
        number: 1,
        title: _terminalTitle,
        children: [
          recall,
          ConnectCodeBlock(
            text: command,
            syntax: ConnectCodeSyntax.shell,
            copy: OmCopyButton(
              text: () => command,
              semanticLabel: 'Copy Claude Code command',
            ),
          ),
        ],
      ),
    ];
  }

  List<Widget> _hosted({
    required String vaultName,
    required String? memex,
    required ConnectClient client,
    required Widget clientSwitch,
  }) {
    final server = _server();
    if (server == null) return [_intro(_hostedIntro)];
    final address = mcpAddress(serverUrl: server.url, vaultName: vaultName);
    final addressHead = [
      _intro(_hostedIntro),
      const ConnectFieldLabel('MCP address'),
      ConnectAddressRow(address: address),
    ];
    final hostedToken = _hostedToken;
    if (hostedToken == null) {
      return [...addressHead, const AgentsTabLoading()];
    }
    final agents = switch (hostedToken) {
      _HostedToken.access || _HostedToken.noAccessToken => false,
      _ => true,
    };
    final head = [
      ...addressHead,
      if (hostedToken == _HostedToken.access)
        const ConnectOlderServerNotice(docsUrl: agentsHostedDocsUrl),
      ConnectFieldLabel(
        agents ? 'Agent token · from ${server.name}' : _accessTokenLabel,
      ),
    ];

    // No agent token to hand out (R66): the row, its message, nothing else.
    if (agents && _masked == null) {
      return [
        ...head,
        const ConnectTokenUnavailableRow(),
        if (hostedToken == _HostedToken.unreachable)
          ConnectTokenMessage(
            icon: LucideIcons.wifiOff,
            text: 'can’t reach ${server.name} to get the agent token',
            color: OmColors.warn,
          )
        else if (hostedToken == _HostedToken.refused)
          ConnectTokenMessage(
            icon: LucideIcons.triangleAlert,
            text:
                '${server.name} refused this computer’s access token — '
                'reconnect the vault server',
            color: OmColors.danger,
          ),
      ];
    }

    final masked = _masked;
    final revealed = _revealed;
    // What the snippets show, and what Semantics reads for them: never the
    // real token (req 27), the mask's label in its place.
    final TokenText shown = revealed != null
        ? RealTokenText(revealed)
        : masked ?? const PlaceholderTokenText();
    final TokenText spoken = masked ?? const PlaceholderTokenText();
    String speak(String snippet) => masked == null
        ? snippet
        : snippet.replaceAll(masked.text, masked.semanticsLabel);

    return [
      ...head,
      if (masked == null)
        ConnectNoTokenRow(
          onUpdateToken: () => ref.read(updateTokenSeamProvider)(server.id),
        )
      else
        ConnectTokenRow(
          shown: revealed ?? masked.text,
          semanticsLabel: masked.semanticsLabel,
          revealed: revealed != null,
          onToggle: _toggleReveal,
          copyToken: () async => (await _copyToken()).text,
          tokenName: agents ? 'agent token' : 'access token',
        ),
      const SizedBox(height: 16),
      clientSwitch,
      ...switch (client) {
        ConnectClient.claudeDesktop => [
          ..._detection(),
          if (memex == null)
            _noBinary()
          else ...[
            _hostedDesktopStep(
              memex: memex,
              vaultName: vaultName,
              address: address,
              shown: shown,
              spoken: speak(
                hostedClaudeDesktopEntry(
                  memexPath: memex,
                  vaultName: vaultName,
                  mcpAddress: address,
                  token: spoken,
                ),
              ),
            ),
            const ConnectStep(number: 2, title: _restartTitle),
          ],
        ],
        ConnectClient.claudeCode => [
          _hostedCodeStep(
            vaultName: vaultName,
            address: address,
            shown: shown,
            speak: speak,
            spoken: spoken,
          ),
        ],
      },
    ];
  }

  Widget _hostedDesktopStep({
    required String memex,
    required String vaultName,
    required String address,
    required TokenText shown,
    required String spoken,
  }) {
    return ConnectStep(
      number: 1,
      title: 'Merge this into Claude Desktop’s mcpServers',
      children: [
        ConnectCodeBlock(
          text: hostedClaudeDesktopEntry(
            memexPath: memex,
            vaultName: vaultName,
            mcpAddress: address,
            token: shown,
          ),
          semanticsLabel: spoken,
          syntax: ConnectCodeSyntax.json,
          copy: OmCopyButton(
            text: () async => hostedClaudeDesktopEntry(
              memexPath: memex,
              vaultName: vaultName,
              mcpAddress: address,
              token: await _copyToken(),
            ),
            semanticLabel: 'Copy Claude Desktop config',
            sensitive: true,
          ),
        ),
        const ConnectStepNote(
          'Copy puts the real token into the snippet. The bridge, memex serve '
          '--remote, sends your current UTC offset itself.',
        ),
      ],
    );
  }

  Widget _hostedCodeStep({
    required String vaultName,
    required String address,
    required TokenText shown,
    required String Function(String) speak,
    required TokenText spoken,
  }) {
    final offset = ref.read(utcOffsetProvider)();
    String command(TokenText token, Duration utcOffset) =>
        hostedClaudeCodeCommand(
          vaultName: vaultName,
          mcpAddress: address,
          token: token,
          utcOffset: utcOffset,
        );
    return ConnectStep(
      number: 1,
      title: _terminalTitle,
      children: [
        ConnectCodeBlock(
          text: command(shown, offset),
          semanticsLabel: speak(command(spoken, offset)),
          syntax: ConnectCodeSyntax.shell,
          copy: OmCopyButton(
            text: () async {
              final token = await _copyToken();
              return command(token, ref.read(utcOffsetProvider)());
            },
            semanticLabel: 'Copy Claude Code command',
            sensitive: true,
          ),
        ),
        ConnectStepNote(
          '${formatUtcOffset(offset)} is this computer’s offset now. Claude '
          'Code sends it as written, so add the server again after a '
          'daylight-saving change.',
        ),
        const ConnectStepNote(
          'Pasting this into a terminal keeps the token in your shell history.',
        ),
      ],
    );
  }
}
