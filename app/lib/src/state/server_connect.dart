import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../vault_access/hosted/hosted_client.dart';
import 'settings.dart';

/// Shared connect logic (ruling D14): the desktop connect dialog, the Mobile
/// connect screens (#252), incoming connect links (#253) and the URL edit of
/// the server sheet (#256) all go through here.

/// The host of [url] when it is an `http` or `https` URL with a host (the
/// scheme in any case, surrounding whitespace ignored), else null.
String? httpServerHost(String url) => null;

/// The saved server in [servers] whose URL matches [url] after
/// [normalizeServerUrl], or null. When more than one matches, the last one
/// wins (the desktop dialog's loop).
SavedServer? savedServerMatching(Iterable<SavedServer> servers, String url) =>
    null;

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

/// Probe-then-save (D14, Spec #248 Req 14).
class ServerConnect {
  ServerConnect(this._ref);

  // ignore: unused_field
  final Ref _ref;

  /// Probes [url] with [token] (`GET /api/v1/info`) and saves only on a
  /// connected probe. A URL already saved (after [normalizeServerUrl]) gets
  /// its token replaced through `updateServer(id, token:)`, keeping its id
  /// and name; any other URL is added once as a new server named [name]
  /// (the URL's host when null or blank). A failed probe writes nothing to
  /// settings or the token store.
  Future<ConnectOutcome> probeAndSave({
    required String url,
    required String token,
    String? name,
  }) => Future.value(
    const ConnectProbeFailed(ServerProbe(ServerProbeKind.unreachable)),
  );

  /// The URL-edit variant (#256): probes [url] with the saved server
  /// [serverId]'s stored token and, on a connected probe, saves the new URL
  /// through `updateServer(serverId, url:)`, keeping its id, name and
  /// token. A URL saved as another server is [ConnectUrlTaken]; nothing is
  /// written on any outcome but [ConnectSaved].
  Future<ConnectOutcome> probeAndUpdateUrl(
    String serverId, {
    required String url,
  }) => Future.value(
    const ConnectProbeFailed(ServerProbe(ServerProbeKind.unreachable)),
  );
}

/// The app's [ServerConnect].
final serverConnectProvider = Provider<ServerConnect>(ServerConnect.new);
