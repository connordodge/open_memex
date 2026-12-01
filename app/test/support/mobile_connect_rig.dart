// WI #252 (A3): the connect-flow rig on top of mobile_pump. It pumps the
// Mobile app root with a FakeQrScanner behind `qrScannerProvider`, a fake
// native side of the links channel, and (on a first launch) an unsaved
// FakeVaultServer at `mobileServerUrl` that serves the vaults home, recipes
// and work, so a scan or a manual entry has a server to probe. Every value is
// invented: the server "nas", the vault "home", 100.101.102.103:7878.
import 'dart:async';

import 'package:flutter/rendering.dart';
import 'package:flutter/widgets.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:open_memex_app/src/connect_code.dart';
import 'package:open_memex_app/src/state/mobile/qr_scanner.dart';
import 'package:open_memex_app/src/state/vault_state.dart';

import 'fake_vault_server.dart';
import 'hosted_harness.dart';
import 'ios_links_fakes.dart';
import 'mobile_pump.dart';

/// The iOS variant every mobile widget test runs under.
final wi252Ios = TargetPlatformVariant.only(TargetPlatform.iOS);

/// The vaults the connect server lists (`GET /api/v1/vaults`).
const wi252Vaults = ['home', 'recipes', 'work'];

/// The access token the connect server accepts (the fake's default).
const wi252Token = fakeServerToken;

/// A token the connect server rejects (401).
const wi252WrongToken = 'wrong-access-token-252';

/// The host and port the copy shows for [mobileServerUrl].
const wi252Authority = '100.101.102.103:7878';

/// The connect code for [server] named [name] with [token].
String wi252Code({
  String server = mobileServerUrl,
  String name = 'nas',
  String token = wi252Token,
}) => ConnectCode(server: server, name: name, token: token).encode();

/// A fake camera scanner: [access] decides what [start] answers, [detect]
/// plays the camera seeing a QR code.
class FakeQrScanner implements QrScanner {
  /// What [start] answers.
  QrCameraAccess access = QrCameraAccess.granted;

  int starts = 0;
  int stops = 0;

  /// Scanners made through `qrScannerProvider` (this fake each time).
  int made = 0;

  final _detections = StreamController<String>.broadcast();

  /// True while started and not stopped since.
  bool get active => _running;
  bool _running = false;

  @override
  Future<QrCameraAccess> start() async {
    starts++;
    _running = access == QrCameraAccess.granted;
    return access;
  }

  @override
  Stream<String> get detections => _detections.stream;

  @override
  Future<void> stop() async {
    stops++;
    _running = false;
  }

  @override
  Widget buildPreview(BuildContext context) =>
      const SizedBox.expand(key: Key('wi252-fake-preview'));

  /// The camera sees a QR code holding [raw].
  void detect(String raw) => _detections.add(raw);

  Future<void> dispose() => _detections.close();
}

/// Everything a connect-flow test needs.
class Wi252Rig {
  Wi252Rig({
    required this.mobile,
    required this.scanner,
    required this.server,
    required this.links,
  });

  final MobileRig mobile;
  final FakeQrScanner scanner;

  /// The fake vault server at [mobileServerUrl] (saved or not).
  final FakeVaultServer server;

  /// The native side of the links channel.
  final FakeLinksNative links;

  ProviderContainer get container => mobile.container;
  T read<T>(ProviderListenable<T> provider) => mobile.read(provider);

  /// The `GET /api/v1/info` probes [server] got.
  int get infoProbes => server.requests
      .where((r) => r.method == 'GET' && r.url.path == '/api/v1/info')
      .length;

  /// The `GET /api/v1/vaults` lists [server] got.
  int get vaultLists => server.requests
      .where((r) => r.method == 'GET' && r.url.path == '/api/v1/vaults')
      .length;
}

/// Pumps the Mobile app root over [pumpMobileApp] with a [FakeQrScanner].
/// With no saved server at [mobileServerUrl] in [servers], an unsaved fake
/// server there is added to the router (seeded with the fixture rows as
/// "home"). Either way that server lists [wi252Vaults].
Future<Wi252Rig> pumpWi252App(
  WidgetTester tester, {
  MobileSize size = MobileSize.iPhone,
  List<HostedServerFixture> servers = const [],
  List<VaultRef> recents = const [],
  VaultRef? lastVault,
  double? textScale,
  List<Override> overrides = const [],
}) async {
  final scanner = FakeQrScanner();
  addTearDown(scanner.dispose);
  final links = FakeLinksNative().install();
  final mobile = await pumpMobileApp(
    tester,
    size: size,
    servers: servers,
    recents: recents,
    lastVault: lastVault,
    textScale: textScale,
    overrides: [
      qrScannerProvider.overrideWithValue(() {
        scanner.made++;
        return scanner;
      }),
      ...overrides,
    ],
  );
  FakeVaultServer? server;
  for (final s in servers) {
    if (s.saved.url == mobileServerUrl) server = s.server;
  }
  if (server == null) {
    server = mobileServer(vaultName: wi252Vaults.first).server;
    mobile.router.servers.add(server);
  }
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
  return Wi252Rig(
    mobile: mobile,
    scanner: scanner,
    server: server,
    links: links,
  );
}

/// Taps [finder], then lets the work it starts land.
Future<void> wi252Tap(WidgetTester tester, Finder finder) async {
  await tester.tap(finder);
  await settleMobile(tester);
}

/// Opens the scan screen from first launch.
Future<void> wi252OpenScan(WidgetTester tester) =>
    wi252Tap(tester, find.byKey(const Key('mobile-first-scan')));

/// Opens Enter manually from first launch.
Future<void> wi252OpenManual(WidgetTester tester) =>
    wi252Tap(tester, find.byKey(const Key('mobile-first-manual')));

/// Plays the camera seeing [raw] on the open scan screen, then settles.
Future<void> wi252Scan(WidgetTester tester, Wi252Rig rig, String raw) async {
  rig.scanner.detect(raw);
  await settleMobile(tester);
}

/// The EditableText inside the widget keyed [key].
EditableText wi252Field(WidgetTester tester, String key) =>
    tester.widget<EditableText>(
      find.descendant(
        of: find.byKey(Key(key)),
        matching: find.byType(EditableText),
        matchRoot: true,
      ),
    );

/// Types [url] and [token] into Enter manually (either may be skipped).
Future<void> wi252Fill(
  WidgetTester tester, {
  String? url,
  String? token,
}) async {
  if (url != null) {
    await tester.enterText(find.byKey(const Key('mobile-manual-url')), url);
  }
  if (token != null) {
    await tester.enterText(find.byKey(const Key('mobile-manual-token')), token);
  }
  await tester.pump();
}

/// Fills Enter manually and taps Connect, then settles.
Future<void> wi252Connect(
  WidgetTester tester, {
  String? url = mobileServerUrl,
  String? token = wi252Token,
}) async {
  await wi252Fill(tester, url: url, token: token);
  await wi252Tap(tester, find.byKey(const Key('mobile-manual-connect')));
}

/// A finder for a Text whose whole plain text is [text], or
/// [text] with its first letter upper-cased (sentence case).
Finder wi252SentenceText(String text) {
  final upper = text.isEmpty ? text : text[0].toUpperCase() + text.substring(1);
  return find.byWidgetPredicate((w) {
    final String? plain = switch (w) {
      Text(:final data?) => data,
      Text(:final textSpan?) => textSpan.toPlainText(),
      _ => null,
    };
    return plain == text || plain == upper;
  });
}

/// Every label, value, hint and tooltip in the semantics tree (semantics
/// must be on: `tester.ensureSemantics()`).
List<String> wi252SemanticsStrings(WidgetTester tester) {
  final out = <String>[];
  void visit(SemanticsNode node) {
    final data = node.getSemanticsData();
    out
      ..add(data.label)
      ..add(data.value)
      ..add(data.hint)
      ..add(data.tooltip);
    node.visitChildren((child) {
      visit(child);
      return true;
    });
  }

  for (final view in tester.binding.renderViews) {
    final root = view.owner?.semanticsOwner?.rootSemanticsNode;
    if (root != null) visit(root);
  }
  return out.where((s) => s.isNotEmpty).toList();
}

/// The label of every text field in the semantics tree (semantics must be
/// on).
List<String> wi252TextFieldLabels(WidgetTester tester) {
  final out = <String>[];
  void visit(SemanticsNode node) {
    final data = node.getSemanticsData();
    if (data.flagsCollection.isTextField) out.add(data.label);
    node.visitChildren((child) {
      visit(child);
      return true;
    });
  }

  for (final view in tester.binding.renderViews) {
    final root = view.owner?.semanticsOwner?.rootSemanticsNode;
    if (root != null) visit(root);
  }
  return out;
}

/// Every string drawn by a Text or RichText on screen.
List<String> wi252DrawnTexts(WidgetTester tester) => [
  for (final w in tester.widgetList(find.byType(RichText)))
    (w as RichText).text.toPlainText(),
];

/// Runs [body] with `debugPrint` captured, restoring it before returning
/// (inside the test body, so flutter_test's foundation check sees it
/// restored). Returns every line printed.
Future<List<String>> wi252CapturingDebugPrint(
  Future<void> Function() body,
) async {
  final lines = <String>[];
  final previous = debugPrint;
  debugPrint = (String? message, {int? wrapWidth}) {
    if (message != null) lines.add(message);
  };
  try {
    await body();
  } finally {
    debugPrint = previous;
  }
  return lines;
}
