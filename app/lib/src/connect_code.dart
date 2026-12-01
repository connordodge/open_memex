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

  /// The longest input [parse] accepts, in characters.
  static const maxLength = 1024;

  /// The longest name [parse] keeps, in characters (after stripping).
  static const maxNameLength = 64;

  /// The `openmemex://connect?...` link for this code, each value
  /// query-encoded (a token of letters, digits and `-._~` reads as is),
  /// with a space written as `%20` rather than `+`.
  String encode() =>
      'openmemex://connect?server=${_encode(server)}'
      '&name=${_encode(name)}'
      '&token=${_encode(token)}';

  /// [value] query-encoded with a space as `%20`, which every URL parser
  /// reads as a space (some leave `+` as is). A literal `+` is already
  /// `%2B`, so every `+` left is a space.
  static String _encode(String value) =>
      Uri.encodeQueryComponent(value).replaceAll('+', '%20');

  /// Why [server] can't go in a connect code, or null when it can: it must
  /// be an `http` or `https` URL with a host and no userinfo. Never throws.
  static ConnectCodeError? serverError(String server) {
    final Uri? uri;
    try {
      uri = Uri.tryParse(server);
    } on Object {
      return ConnectCodeError.serverNotHttp;
    }
    if (uri == null) return ConnectCodeError.serverNotHttp;
    final scheme = uri.scheme.toLowerCase();
    if (scheme != 'http' && scheme != 'https') {
      return ConnectCodeError.serverNotHttp;
    }
    if (uri.userInfo.isNotEmpty || _authority(server).contains('@')) {
      return ConnectCodeError.userinfo;
    }
    if (uri.host.isEmpty) return ConnectCodeError.emptyHost;
    return null;
  }

  /// The authority of the URL [s] as written: between `//` and the first
  /// `/`, `?` or `#` after it.
  static String _authority(String s) {
    final start = s.indexOf('//');
    if (start < 0) return '';
    final rest = s.substring(start + 2);
    final end = rest.indexOf(RegExp('[/?#]'));
    return end < 0 ? rest : rest.substring(0, end);
  }

  /// Parses [input] into a [ConnectCode], or the [ConnectCodeError] it
  /// breaks. Unknown params are ignored; a missing or empty `name` falls
  /// back to the server's host. Never throws, and never puts [input] in
  /// anything it returns.
  static ConnectCodeParseResult parse(String input) {
    if (input.length > maxLength) return ConnectCodeError.tooLong;
    try {
      return _parse(input);
    } on Object {
      // A bad percent-escape or a broken URL: the error names no input.
      return ConnectCodeError.malformed;
    }
  }

  static ConnectCodeParseResult _parse(String input) {
    final uri = Uri.tryParse(input);
    if (uri == null || !uri.hasScheme) return ConnectCodeError.malformed;
    if (uri.scheme.toLowerCase() != 'openmemex') {
      return ConnectCodeError.wrongScheme;
    }
    if (uri.host.toLowerCase() != 'connect' ||
        (uri.path.isNotEmpty && uri.path != '/')) {
      return ConnectCodeError.wrongTarget;
    }
    final params = _queryParams(uri.query);
    final server = params['server'];
    if (server == null || server.isEmpty) {
      return ConnectCodeError.missingServer;
    }
    final error = serverError(server);
    if (error != null) return error;
    final token = params['token'];
    if (token == null || token.isEmpty) return ConnectCodeError.missingToken;
    final name = _cleanName(params['name'] ?? '');
    return ConnectCode(
      server: server,
      name: name.trim().isEmpty ? Uri.parse(server).host : name,
      token: token,
    );
  }

  /// The query's params, each decoded; the first of a repeated key wins.
  /// Throws on a bad escape (caught by [parse]).
  static Map<String, String> _queryParams(String query) {
    final out = <String, String>{};
    for (final part in query.split('&')) {
      if (part.isEmpty) continue;
      final eq = part.indexOf('=');
      final key = Uri.decodeQueryComponent(
        eq < 0 ? part : part.substring(0, eq),
      );
      final value = eq < 0
          ? ''
          : Uri.decodeQueryComponent(part.substring(eq + 1));
      out.putIfAbsent(key, () => value);
    }
    return out;
  }

  /// [raw] without control characters (C0, DEL, C1) and bidi controls
  /// (U+061C, U+200E-200F, U+202A-202E, U+2066-2069), capped at
  /// [maxNameLength] characters.
  static String _cleanName(String raw) {
    final kept = raw.runes.where((r) => !_stripped(r)).toList();
    final capped = kept.length > maxNameLength
        ? kept.sublist(0, maxNameLength)
        : kept;
    return String.fromCharCodes(capped);
  }

  static bool _stripped(int r) =>
      r < 0x20 ||
      (r >= 0x7F && r <= 0x9F) ||
      r == 0x061C ||
      r == 0x200E ||
      r == 0x200F ||
      (r >= 0x202A && r <= 0x202E) ||
      (r >= 0x2066 && r <= 0x2069);

  @override
  bool operator ==(Object other) =>
      other is ConnectCode &&
      other.server == server &&
      other.name == name &&
      other.token == token;

  @override
  int get hashCode => Object.hash(server, name, token);

  /// Names the server and its URL; the token is redacted.
  @override
  String toString() => 'ConnectCode($name, $server, token: <redacted>)';
}
