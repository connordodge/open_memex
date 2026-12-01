import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../vault_access/hosted/hosted_client.dart';
import '../vault_access/hosted/hosted_vault_access.dart'
    show hostedHttpClientProvider;
import 'hosted_connection_state.dart';
import 'settings.dart';
import 'token_store.dart';
import 'vault_open_controller.dart';

/// Shared connect logic (ruling D14): the desktop connect dialog, the Mobile
/// connect screens (#252), incoming connect links (#253) and the URL edit of
/// the server sheet (#256) all go through here.

/// The host of [url] when it is an `http` or `https` URL with a host (the
/// scheme in any case, surrounding whitespace ignored), else null.
String? httpServerHost(String url) {
  final uri = Uri.tryParse(url.trim());
  if (uri == null || uri.host.isEmpty) return null;
  final scheme = uri.scheme.toLowerCase();
  if (scheme != 'http' && scheme != 'https') return null;
  return uri.host;
}

/// The saved server in [servers] whose URL matches [url] after
/// [normalizeServerUrl], or null. When more than one matches, the last one
/// wins (the desktop dialog's loop).
SavedServer? savedServerMatching(Iterable<SavedServer> servers, String url) {
  final key = normalizeServerUrl(url);
  SavedServer? match;
  for (final s in servers) {
    if (normalizeServerUrl(s.url) == key) match = s;
  }
  return match;
}

/// What [ServerConnect.probeAndSave] or [ServerConnect.probeAndUpdateUrl]
/// did.
sealed class ConnectOutcome {
  const ConnectOutcome();
}

/// The probe connected and the server was saved (or updated) as [server].
final class ConnectSaved extends ConnectOutcome {
  const ConnectSaved(this.server);

  final SavedServer server;
}

/// The URL is not an `http` or `https` URL with a host: nothing was sent and
/// nothing saved.
final class ConnectBadUrl extends ConnectOutcome {
  const ConnectBadUrl();
}

/// URL edit only: the URL is already saved as [other], another server.
/// Nothing was sent and nothing saved.
final class ConnectUrlTaken extends ConnectOutcome {
  const ConnectUrlTaken(this.other);

  final SavedServer other;
}

/// The probe answered something other than connected ([probe]'s kind):
/// nothing was saved.
final class ConnectProbeFailed extends ConnectOutcome {
  const ConnectProbeFailed(this.probe);

  final ServerProbe probe;
}

/// The caller cancelled while the probe ran (`cancelled` answered true once
/// it answered): nothing was saved, whatever the probe said.
final class ConnectCancelled extends ConnectOutcome {
  const ConnectCancelled();
}

/// The status key a probe reports under when its URL is not a saved
/// server's (there is no saved-server id to report under). Its status is
/// dropped once the probe answered.
const _unsavedProbeId = 'server-connect';

/// Probe-then-save (D14, Spec #248 Req 14).
class ServerConnect {
  ServerConnect(this._ref);

  final Ref _ref;

  /// Probes [url] with [token] (`GET /api/v1/info`) and saves only on a
  /// connected probe. A URL already saved (after [normalizeServerUrl]) gets
  /// its token replaced through `updateServer(id, token:)`, keeping its id
  /// and name; any other URL is added once as a new server named [name]
  /// (the URL's host when null or blank). A failed probe writes nothing to
  /// settings or the token store. When [cancelled] answers true once the
  /// probe answered, nothing is saved and the outcome is [ConnectCancelled].
  /// A saved server whose token was replaced hands the new token to the open
  /// hosted vault on it (`serverTokenChanged`) before this returns.
  ///
  /// [unacceptedToken] (an incoming connect link's token, #253; off by
  /// default): the probe reports under a temporary key that is dropped once
  /// it answered, never under the saved server's connection status, so a
  /// failed or cancelled probe leaves that status as it was. The saved
  /// server reads as connected only once the token is saved.
  Future<ConnectOutcome> probeAndSave({
    required String url,
    required String token,
    String? name,
    bool Function()? cancelled,
    bool unacceptedToken = false,
  }) async {
    final host = httpServerHost(url);
    if (host == null) return const ConnectBadUrl();
    final normalized = normalizeServerUrl(url);
    final match = savedServerMatching(
      _ref.read(settingsProvider).savedServers,
      normalized,
    );
    final typed = name?.trim() ?? '';
    final serverName = match?.name ?? (typed.isEmpty ? host : typed);

    final probe = await _probe(
      serverId: unacceptedToken ? null : match?.id,
      serverName: serverName,
      serverUrl: normalized,
      token: token,
    );
    if (cancelled?.call() ?? false) return const ConnectCancelled();
    if (probe.kind != ServerProbeKind.connected) {
      return ConnectProbeFailed(probe);
    }

    // Read again after the probe: a server saved meanwhile at this URL is
    // updated, never duplicated.
    final settings = _ref.read(settingsProvider.notifier);
    final now = savedServerMatching(
      _ref.read(settingsProvider).savedServers,
      normalized,
    );
    if (now == null) {
      final saved = await settings.saveServer(
        name: serverName,
        url: normalized,
        token: token,
      );
      if (unacceptedToken) _recordConnected(saved.id);
      return ConnectSaved(saved);
    }
    final saved = await settings.updateServer(now.id, token: token);
    if (unacceptedToken) _recordConnected(saved.id);
    // As the desktop edit-server dialog does: the open hosted vault on this
    // server sends its later requests with the new token.
    await _ref.read(vaultOpenControllerProvider).serverTokenChanged(now.id);
    return ConnectSaved(saved);
  }

  /// The URL-edit variant (#256): probes [url] with the saved server
  /// [serverId]'s stored token and, on a connected probe, saves the new URL
  /// through `updateServer(serverId, url:)`, keeping its id, name and
  /// token. A URL saved as another server is [ConnectUrlTaken]; nothing is
  /// written on any outcome but [ConnectSaved]. Throws a [StateError] when
  /// no saved server has the id [serverId].
  Future<ConnectOutcome> probeAndUpdateUrl(
    String serverId, {
    required String url,
  }) async {
    final host = httpServerHost(url);
    if (host == null) return const ConnectBadUrl();
    final normalized = normalizeServerUrl(url);
    final servers = _ref.read(settingsProvider).savedServers;
    final server = servers.firstWhere(
      (s) => s.id == serverId,
      orElse: () => throw StateError('no saved vault server $serverId'),
    );
    final other = savedServerMatching(servers, normalized);
    if (other != null && other.id != serverId) return ConnectUrlTaken(other);

    String? token;
    try {
      token = await _ref.read(tokenStoreProvider).read(serverId);
    } on Object {
      token = null;
    }
    // A probe of the new URL says nothing yet about the saved one: it
    // reports under the unsaved key.
    final probe = await _probe(
      serverId: null,
      serverName: server.name,
      serverUrl: normalized,
      token: token ?? '',
    );
    if (probe.kind != ServerProbeKind.connected) {
      return ConnectProbeFailed(probe);
    }
    final saved = await _ref
        .read(settingsProvider.notifier)
        .updateServer(serverId, url: normalized);
    return ConnectSaved(saved);
  }

  /// The saved server [serverId] reads as connected: its token was just
  /// saved after a probe under the temporary key connected with it.
  void _recordConnected(String serverId) =>
      _ref.read(hostedConnectionStatusProvider(serverId).notifier).state =
          HostedConnectionStatus.connected;

  /// `GET <serverUrl>/api/v1/info` with [token], reporting under the saved
  /// server [serverId], or under a temporary key that is cleared after.
  Future<ServerProbe> _probe({
    required String? serverId,
    required String serverName,
    required String serverUrl,
    required String token,
  }) async {
    final id = serverId ?? _unsavedProbeId;
    final probe = await HostedClient(
      _ref,
      serverId: id,
      serverName: serverName,
      serverUrl: serverUrl,
      accessToken: token,
      httpClient: _ref.read(hostedHttpClientProvider),
    ).probeServer();
    if (serverId == null) {
      _ref.invalidate(hostedConnectionStatusProvider(_unsavedProbeId));
    }
    return probe;
  }
}

/// The app's [ServerConnect].
final serverConnectProvider = Provider<ServerConnect>(ServerConnect.new);
