// The connect code (Spec #248 Req 12; rulings D7 (1)-(2)): the
// `openmemex://connect?server=<url>&name=<name>&token=<token>` link the
// desktop sheet shows as a QR and the mobile scanner and incoming links
// parse. Pure Dart: no Flutter imports.

/// What [ConnectCode.parse] returns: a [ConnectCode], or a
/// [ConnectCodeError] saying why the input was rejected.
sealed class ConnectCodeParseResult {}

/// Why [ConnectCode.parse] rejected its input. Each value names one rule;
/// none carries the input, so none can leak the token.
enum ConnectCodeError implements ConnectCodeParseResult {
  /// The input is over 1 KB.
  tooLong,

  /// The input is not a URL at all, or its query can't be decoded.
  malformed,

  /// The scheme is not `openmemex`.
  wrongScheme,

  /// The host or path is not `connect`.
  wrongTarget,

  /// There is no `server` parameter.
  missingServer,

  /// The server is not an `http` or `https` URL.
  serverNotHttp,

  /// The server URL has an empty host.
  emptyHost,

  /// The server URL carries userinfo (`http://nas@evil`).
  userinfo,

  /// The `token` parameter is missing or empty.
  missingToken,
}

/// A vault server's URL, its name and its access token, as a connect code
/// carries them.
class ConnectCode implements ConnectCodeParseResult {
  const ConnectCode({
    required this.server,
    required this.name,
    required this.token,
  });

  final String server;
  final String name;
  final String token;

  /// The `openmemex://connect?...` link for this code.
  String encode() => '';

  /// Parses [input] into a [ConnectCode], or the [ConnectCodeError] it
  /// breaks. Never throws.
  static ConnectCodeParseResult parse(String input) =>
      ConnectCodeError.malformed;
}
