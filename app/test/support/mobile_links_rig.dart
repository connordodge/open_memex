// WI #253 (A4, Spec #248 Req 13, rulings D3, D3a, D7 (4), D14, Q12): the
// incoming-links rig on top of mobile_pump, mobile_connect_rig and
// mobile_editor_rig (none of them edited). It plays the native side of
// `open_memex/links` itself ([Wi253LinksNative]: a cold-start link handed
// over by `takeInitialLink`, a held `takeInitialLink`, the scheduler phase
// and mount state at each `takeInitialLink`), records every provider value
// the app holds ([Wi253Holdings]) so a test can prove no provider keeps a
// parsed code, and drives the confirm through its pack-253 Keys
// ([Wi253LinkRobot]). Every value is invented: the server "nas", the vaults
// "notes" and "home", http://100.101.102.103:7878.
import 'dart:async';
import 'dart:convert';

import 'package:flutter/scheduler.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:material_ui/material_ui.dart';
import 'package:open_memex_app/src/connect_code.dart';
import 'package:open_memex_app/src/mobile/mobile_app.dart';
import 'package:open_memex_app/src/state/ios_links_channel.dart';
import 'package:open_memex_app/src/state/mobile/incoming_links.dart';
import 'package:open_memex_app/src/state/mobile/qr_scanner.dart';
import 'package:open_memex_app/src/state/settings.dart';
import 'package:open_memex_app/src/state/vault_state.dart';

import 'fake_clock.dart';
import 'fake_vault_server.dart';
import 'hosted_harness.dart';
import 'mobile_connect_rig.dart';
import 'mobile_editor_rig.dart';
import 'mobile_pump.dart';

/// The iOS variant every mobile widget test runs under.
final wi253Ios = TargetPlatformVariant.only(TargetPlatform.iOS);

/// Pack 253 Keys ("Journeys").
const wi253ConfirmKey = Key('mobile-link-confirm');
const wi253ConnectKey = Key('mobile-link-connect');
const wi253CancelKey = Key('mobile-link-cancel');
const wi253RetryKey = Key('mobile-link-retry');
const wi253ErrorKey = Key('mobile-link-error');
const wi253InvalidKey = Key('mobile-link-invalid');
const wi253InvalidOkKey = Key('mobile-link-invalid-ok');

/// The token the fake server accepts (a link carrying it connects).
const wi253GoodToken = fakeServerToken;

/// A distinctive token the fake server rejects (401): what leak scans look
/// for.
const wi253LinkToken = 'lnk253-Qx7vT2mRk9Zp4Lw8';

/// The token a saved "nas" holds before a link replaces it.
const wi253OldToken = 'old253-Hc5nB8sYe2Uj6Ka3';

/// The URL the confirm shows for every link to the test server.
const wi253Url = mobileServerUrl;

/// The same server as [wi253Url], written the way a link may carry it: the
/// scheme upper-cased and a trailing slash. [normalizeServerUrl] maps it to
/// [wi253Url].
const wi253LooseUrl = 'HTTP://100.101.102.103:7878/';

/// The host and port the probe-outcome copy shows.
const wi253Authority = '100.101.102.103:7878';

/// Req 13 confirm copy.
String wi253ConnectTitle({String name = 'nas', String url = wi253Url}) =>
    'Connect to $name at $url?';
String wi253ReplaceTitle({String name = 'nas'}) =>
    'Replace the access token for $name?';

/// Q12 copy.
const wi253InvalidText = "This link isn't a valid Open Memex connect code.";
const wi253UnreachableText = "Can't reach $wi253Authority";
String wi253RejectedText({String name = 'nas'}) =>
    "$name didn't accept this access token";

/// The `openmemex://connect?...` link for [server] named [name] with
/// [token].
String wi253Link({
  String server = wi253LooseUrl,
  String name = 'nas',
  String token = wi253GoodToken,
}) => ConnectCode(server: server, name: name, token: token).encode();

/// The vault J1 picks and the FakeClock day the journeys run on.
const wi253Vault = 'home';
const wi253Today = '2026-11-30';

/// The daily note J1's Today shows (served with an empty body).
const wi253HomeTodayNote = '01M6B4LNKD0000000000000A53';

/// The vault-relative API path of [rest] in [vault].
String wi253VaultPath(String vault, String rest) =>
    '/vaults/$vault/api/v1$rest';

/// The native side of `open_memex/links`, played by the test. Unlike the
/// frozen `FakeLinksNative`, it can hold `takeInitialLink` open ([held]),
/// run [onTake] at the moment `takeInitialLink` is called, and records the
/// scheduler phase and whether the Mobile app was mounted at each call.
class Wi253LinksNative {
  /// Every Dart → native method called, oldest first.
  final List<String> methods = [];

  /// The scheduler phase at each `takeInitialLink` call.
  final List<SchedulerPhase> takePhases = [];

  /// Whether a [MobileApp] element was mounted at each `takeInitialLink`.
  final List<bool> takeMounted = [];

  /// The cold-start link, handed out once (then null), as native buffers
  /// it.
  String? initialLink;

  /// When set, `takeInitialLink` waits for it (and answers its value).
  Completer<String?>? held;

  /// Runs at the moment `takeInitialLink` is called, before it answers.
  void Function()? onTake;

  int get takes => methods.where((m) => m == 'takeInitialLink').length;

  /// Installs this fake on the channel; removed when the test ends.
  Wi253LinksNative install() {
    final messenger =
        TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger;
    messenger.setMockMethodCallHandler(_channel, _handle);
    addTearDown(() => messenger.setMockMethodCallHandler(_channel, null));
    return this;
  }

  Future<Object?> _handle(MethodCall call) async {
    methods.add(call.method);
    switch (call.method) {
      case 'openUrl':
      case 'openSettings':
        return true;
      case 'takeInitialLink':
        takePhases.add(SchedulerBinding.instance.schedulerPhase);
        takeMounted.add(find.byType(MobileApp).evaluate().isNotEmpty);
        onTake?.call();
        final hold = held;
        if (hold != null) return hold.future;
        final link = initialLink;
        initialLink = null;
        return link;
    }
    throw MissingPluginException();
  }

  static const _channel = MethodChannel(iosLinksChannelName);
}

/// True when [value] is, or (through lists, sets, maps and records' and
/// objects' `toString`) holds, [token] or a [ConnectCode] carrying it: its
/// token, or its server as the link wrote it. A parsed link
/// ([IncomingConnectLink]) is looked into, as both it and [ConnectCode]
/// redact themselves in `toString`.
bool wi253Holds(Object? value, String token) {
  if (value == null) return false;
  if (value is IncomingConnectLink) return wi253Holds(value.code, token);
  if (value is ConnectCode) {
    return value.token == token || value.server == token;
  }
  if (value is String) return value.contains(token);
  if (value is Map) {
    return value.entries.any(
      (e) => wi253Holds(e.key, token) || wi253Holds(e.value, token),
    );
  }
  if (value is Iterable) return value.any((v) => wi253Holds(v, token));
  if (value is AsyncData) return wi253Holds(value.value, token);
  try {
    return value.toString().contains(token);
  } on Object {
    return false;
  }
}

/// A gate on the `GET /api/v1/info` probes [server] answers: the
/// [holdNth] (1-based) is held until [release]. Install it with
/// [Wi253InfoGate.install] on a [MobileRig]'s router before the probe.
class Wi253InfoGate {
  Wi253InfoGate(this.server, {required this.holdNth});

  /// The server whose probes are counted and gated.
  final FakeVaultServer server;

  /// The probe held (1 = the first one).
  final int holdNth;

  /// The probes seen so far (the held one included).
  int probes = 0;

  /// Whether the held probe arrived.
  bool get reached => probes >= holdNth;

  final Completer<void> _open = Completer<void>();

  /// Lets the held probe through.
  void release() {
    if (!_open.isCompleted) _open.complete();
  }

  /// Puts the gate in front of [server] on [mobile]'s router.
  Wi253InfoGate install(MobileRig mobile) {
    mobile.router.servers.insert(0, _GatedServer(this));
    return this;
  }
}

class _GatedServer extends FakeVaultServer {
  _GatedServer(this.gate)
    : super(url: gate.server.url.toString(), token: gate.server.token);

  final Wi253InfoGate gate;

  @override
  // ignore: overridden_fields
  late final http.Client client = _GateClient(gate);
}

class _GateClient extends http.BaseClient {
  _GateClient(this.gate);

  final Wi253InfoGate gate;

  @override
  Future<http.StreamedResponse> send(http.BaseRequest request) async {
    if (request.method == 'GET' && request.url.path == '/api/v1/info') {
      gate.probes++;
      if (gate.probes == gate.holdNth) await gate._open.future;
    }
    return gate.server.client.send(request);
  }
}

/// Records the current value of every live provider (and how often
/// `settingsProvider` changed), so a test can name the providers still
/// holding a parsed code.
class Wi253Holdings extends ProviderObserver {
  final Map<ProviderBase<Object?>, Object?> _current = {};
  ProviderContainer? _container;

  /// `settingsProvider` updates seen.
  int settingsWrites = 0;

  @override
  void didAddProvider(
    ProviderBase<Object?> provider,
    Object? value,
    ProviderContainer container,
  ) {
    _container = container;
    _current[provider] = value;
  }

  @override
  void didUpdateProvider(
    ProviderBase<Object?> provider,
    Object? previousValue,
    Object? newValue,
    ProviderContainer container,
  ) {
    _container = container;
    _current[provider] = newValue;
    if (provider == settingsProvider) settingsWrites++;
  }

  @override
  void didDisposeProvider(
    ProviderBase<Object?> provider,
    ProviderContainer container,
  ) => _current.remove(provider);

  /// The value [provider] holds now. A listener that changes its provider
  /// while the update is notified (the link host taking a link) makes the
  /// observer see the older value last, so the live value is read.
  Object? _now(ProviderBase<Object?> provider, Object? seen) {
    final container = _container;
    if (container == null) return seen;
    try {
      return container.read(provider);
    } on Object {
      return seen;
    }
  }

  /// The live providers whose value (or family argument) holds [token].
  List<String> holding(String token) => [
    for (final e in _current.entries)
      if (wi253Holds(_now(e.key, e.value), token) ||
          wi253Holds(e.key.argument, token))
        '${e.key.name ?? e.key.runtimeType}',
  ];
}

/// Everything an incoming-links test needs.
class Wi253Rig {
  Wi253Rig({
    required this.mobile,
    required this.native,
    required this.server,
    required this.holdings,
    required this.scanner,
  });

  final MobileRig mobile;
  final Wi253LinksNative native;

  /// The fake vault server at [mobileServerUrl] (saved or not).
  final FakeVaultServer server;
  final Wi253Holdings holdings;
  final FakeQrScanner scanner;

  ProviderContainer get container => mobile.container;
  T read<T>(ProviderListenable<T> provider) => mobile.read(provider);
  AppSettings get settings => mobile.settings;

  /// The `GET /api/v1/info` probes [server] got.
  int get infoProbes => server.requests
      .where((r) => r.method == 'GET' && r.url.path == '/api/v1/info')
      .length;

  /// Every request sent with [token] as its bearer.
  List<http.BaseRequest> sentWith(String token) => [
    for (final r in mobile.router.sent)
      if (r.headers['authorization'] == 'Bearer $token') r,
  ];

  /// The token store's write and delete calls.
  List<String> get tokenWrites => [
    for (final c in mobile.tokens.calls)
      if (!c.startsWith('read ')) c,
  ];
}

/// Pumps the Mobile app root with a [Wi253LinksNative] (handing out
/// [initialLink] at a cold start), a [FakeQrScanner] and a [Wi253Holdings]
/// observer. With no saved server at [mobileServerUrl] in [servers], an
/// unsaved fake server there is added to the router; either way it lists
/// [wi252Vaults]. [native] lets a test configure the fake before the pump.
Future<Wi253Rig> pumpWi253App(
  WidgetTester tester, {
  String? initialLink,
  Wi253LinksNative? native,
  MobileSize size = MobileSize.iPhone,
  List<HostedServerFixture> servers = const [],
  List<VaultRef> recents = const [],
  VaultRef? lastVault,
  FakeClock? clock,
  double? textScale,
  List<Override> overrides = const [],
}) async {
  final links = (native ?? Wi253LinksNative()).install();
  if (initialLink != null) links.initialLink = initialLink;
  final scanner = FakeQrScanner();
  addTearDown(scanner.dispose);
  final holdings = Wi253Holdings();
  FakeVaultServer? server;
  for (final s in servers) {
    if (s.saved.url == mobileServerUrl) server = s.server;
  }
  final unsaved = server == null
      ? mobileServer(vaultName: wi253Vault).server
      : null;
  server ??= unsaved!;
  server.route(
    'GET',
    '/api/v1/vaults',
    json: {
      'vaults': [
        for (final v in wi252Vaults)
          {'name': v, 'vault_id': '01M5DK9Z8CWPQGFA893JX9VRZ${v.length}'},
      ],
    },
  );
  final mobile = await pumpMobileApp(
    tester,
    size: size,
    servers: servers,
    recents: recents,
    lastVault: lastVault,
    clock: clock,
    textScale: textScale,
    observers: [holdings],
    overrides: [
      qrScannerProvider.overrideWithValue(() {
        scanner.made++;
        return scanner;
      }),
      ...overrides,
    ],
  );
  if (unsaved != null) mobile.router.servers.add(unsaved);
  return Wi253Rig(
    mobile: mobile,
    native: links,
    server: server,
    holdings: holdings,
    scanner: scanner,
  );
}

/// A saved "nas" at [mobileServerUrl] whose fake accepts [wi253GoodToken]
/// while the token store holds [storedToken] for it.
HostedServerFixture wi253SavedNas({String storedToken = wi253OldToken}) =>
    HostedServerFixture(
      id: fakeServerId,
      name: 'nas',
      url: mobileServerUrl,
      storedToken: storedToken,
      vaultName: mobileVaultName,
    );

/// The editor rig (#261: "nas" with "notes" open, Today in the editor) with
/// a [Wi253LinksNative] installed first and a [Wi253Holdings] observer.
Future<(EditorRig, Wi253LinksNative, Wi253Holdings)> pumpWi253EditorApp(
  WidgetTester tester,
) async {
  final native = Wi253LinksNative().install();
  final holdings = Wi253Holdings();
  final rig = await pumpEditorApp(tester, observers: [holdings]);
  return (rig, native, holdings);
}

/// Serves Today for [wi253Vault] on [server] at [wi253Today]: the daily
/// note [wi253HomeTodayNote] with an empty body, and its saves.
void wi253ServeHomeToday(FakeVaultServer server, FakeClock clock) {
  String path(String rest) => wi253VaultPath(wi253Vault, rest);
  const entry = {
    'date': wi253Today,
    'note_id': wi253HomeTodayNote,
    'preview': '',
    'review_state': 'Unreviewed',
  };
  server
    ..route(
      'GET',
      path('/daily-notes'),
      json: {
        'daily_notes': [entry],
      },
    )
    ..route(
      'GET',
      path('/daily-notes/$wi253Today'),
      json: {'daily_note': entry},
    )
    ..route('GET', path('/daily-notes/2026-12-01'), json: {'daily_note': null})
    ..route(
      'GET',
      path('/notes/$wi253HomeTodayNote'),
      json: wi261NoteJson(
        id: wi253HomeTodayNote,
        title: wi253Today,
        body: '',
        role: 'daily',
        updatedAt: clock.now().millisecondsSinceEpoch,
      ),
    )
    ..route(
      'PATCH',
      path('/notes/$wi253HomeTodayNote'),
      json: {
        'note_id': wi253HomeTodayNote,
        'version': 2,
        'updated_at': clock.now().millisecondsSinceEpoch,
      },
    );
}

/// The `content_md` of every save (`PATCH`) of [noteId] in [vault] that
/// [server] got, in order.
List<String> wi253SavedBodies(
  FakeVaultServer server,
  String vault,
  String noteId,
) => [
  for (final r in server.requests)
    if (r.method == 'PATCH' &&
        r.url.path == wi253VaultPath(vault, '/notes/$noteId'))
      ((jsonDecode(r.body) as Map<String, Object?>)['content_md'] ?? '')
          as String,
];

/// Plays native delivering [link] while the app runs, then settles.
Future<void> wi253Send(WidgetTester tester, String link) async {
  wi253SendNativeLink(link);
  await settleMobile(tester);
}

/// Plays native delivering [link] (`link(String)`) on `open_memex/links`.
void wi253SendNativeLink(String link) {
  const codec = StandardMethodCodec();
  TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
      .handlePlatformMessage(
        iosLinksChannelName,
        codec.encodeMethodCall(MethodCall('link', link)),
        (_) {},
      );
}

/// Every modal route on any navigator in the tree. It reads each route's
/// own scope element (the framework's `_ModalScopeStatus`) rather than
/// calling `ModalRoute.of`, which would make every element depend on it.
Set<Route<Object?>> wi253Routes(WidgetTester tester) {
  final routes = <Route<Object?>>{};
  void visit(Element el) {
    if (el is InheritedElement &&
        el.widget.runtimeType.toString() == '_ModalScopeStatus') {
      final Object? route = (el.widget as dynamic).route;
      if (route is Route<Object?>) routes.add(route);
    }
    el.visitChildren(visit);
  }

  final root = tester.binding.rootElement;
  if (root != null) visit(root);
  return routes;
}

/// Drives the link confirm and the invalid-link alert by their Keys.
class Wi253LinkRobot {
  Wi253LinkRobot(this.tester);

  final WidgetTester tester;

  Finder get confirm => find.byKey(wi253ConfirmKey);
  Finder get connect => find.byKey(wi253ConnectKey);
  Finder get cancel => find.byKey(wi253CancelKey);
  Finder get retry => find.byKey(wi253RetryKey);
  Finder get error => find.byKey(wi253ErrorKey);
  Finder get invalid => find.byKey(wi253InvalidKey);
  Finder get invalidOk => find.byKey(wi253InvalidOkKey);

  /// [text] shown inside the confirm.
  Finder inConfirm(Finder f) => find.descendant(of: confirm, matching: f);

  void expectConfirm(String title) {
    expect(confirm, findsOneWidget, reason: 'the link confirm is up');
    expect(inConfirm(find.text(title)), findsOneWidget, reason: title);
  }

  void expectNoConfirm() {
    expect(confirm, findsNothing, reason: 'the link confirm is closed');
  }

  Future<void> tap(Finder finder) async {
    expect(finder, findsOneWidget);
    await tester.tap(finder);
    await settleMobile(tester);
  }

  Future<void> tapConnect() => tap(connect);
  Future<void> tapCancel() => tap(cancel);
  Future<void> tapRetry() => tap(retry);

  /// Pumps one frame at a time (real async in between, never before the
  /// first frame) until the confirm is visible, then runs [atFirstFrame]
  /// on that frame. Fails if it never shows.
  Future<void> pumpUntilConfirm(void Function() atFirstFrame) =>
      pumpUntilShown(confirm, atFirstFrame);

  /// Like [pumpUntilConfirm] for any [finder] (the invalid-link alert).
  Future<void> pumpUntilShown(
    Finder finder,
    void Function() atFirstFrame,
  ) async {
    for (var i = 0; i < 40; i++) {
      await tester.pump();
      if (finder.evaluate().isNotEmpty) {
        atFirstFrame();
        return;
      }
      await tester.runAsync(
        () => Future<void>.delayed(const Duration(milliseconds: 10)),
      );
    }
    fail('the finder never showed: $finder');
  }
}
