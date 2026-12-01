// WI #256 (A7): the server sheet rig, on top of A0's `mobile_pump.dart`
// (never edited here), B1's shell stand-ins and A5's recording store. It
// pumps the Mobile app with two saved servers and the vault "home" open on
// "nas":
// - "nas" (id `srv-nas`, http://100.101.102.103:7878) lists the vaults home,
//   recipes and work, each seeded with the fixture rows;
// - "office" (id `srv-office`, http://100.88.4.12:7878) lists the vault team.
// The queue writes through to a [RecordingUnsentStore] (in memory unless a
// test hands it another store). Every value is invented. Hosted paths are
// always built from the vault-name constants.
import 'dart:typed_data';

import 'package:flutter/rendering.dart';
import 'package:flutter/widgets.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:open_memex_app/src/state/mobile/mobile_selection.dart';
import 'package:open_memex_app/src/state/mobile/unsent_store.dart';
import 'package:open_memex_app/src/state/pending_saves.dart';
import 'package:open_memex_app/src/state/vault_state.dart';

import 'fake_vault_server.dart';
import 'hosted_harness.dart';
import 'mobile_pump.dart';
import 'mobile_shell_rig.dart';
import 'mobile_unsent_rig.dart';

/// The iOS variant every mobile widget test runs under.
final wi256Ios = TargetPlatformVariant.only(TargetPlatform.iOS);

/// Saved server "nas" (the open vault's server).
const wi256NasId = fakeServerId;
const wi256NasName = fakeServerName;
const wi256NasUrl = mobileServerUrl;

/// Saved server "office".
const wi256OfficeId = 'srv-office';
const wi256OfficeName = 'office';
const wi256OfficeUrl = 'http://100.88.4.12:7878';

/// The vaults: home, recipes and work on nas; team on office.
const wi256Home = 'home';
const wi256Recipes = 'recipes';
const wi256Work = 'work';
const wi256Team = 'team';

const wi256HomeRef = HostedVaultRef(wi256NasId, wi256Home);
const wi256RecipesRef = HostedVaultRef(wi256NasId, wi256Recipes);
const wi256WorkRef = HostedVaultRef(wi256NasId, wi256Work);
const wi256TeamRef = HostedVaultRef(wi256OfficeId, wi256Team);

/// The access token both fakes accept (the fixture's default).
const wi256Token = fakeServerToken;

/// Robot Keys (pack 256 "Keys").
const wi256ChipKey = Key('mobile-vault-chip');
const wi256BadgeKey = Key('mobile-vault-chip-badge');
const wi256SheetKey = Key('mobile-server-sheet');
const wi256DoneKey = Key('mobile-server-sheet-done');
const wi256ConnectAnotherKey = Key('mobile-server-connect-another');
const wi256UrlFieldKey = Key('mobile-edit-url-field');
const wi256SaveKey = Key('mobile-edit-url-save');
const wi256UrlErrorKey = Key('mobile-edit-url-error');
const wi256ConfirmKey = Key('mobile-remove-confirm');
const wi256ConfirmRemoveKey = Key('mobile-remove-confirm-remove');
const wi256ConfirmCancelKey = Key('mobile-remove-confirm-cancel');

/// The sheet row of vault [name] on saved server [serverId].
Key wi256VaultRowKey(String serverId, String name) =>
    Key('mobile-server-vault-$serverId-$name');

/// The "Edit server URL" row of saved server [serverId].
Key wi256EditUrlKey(String serverId) => Key('mobile-server-edit-url-$serverId');

/// The "Remove server…" row of saved server [serverId].
Key wi256RemoveKey(String serverId) => Key('mobile-server-remove-$serverId');

/// The "Retry" of saved server [serverId]'s unreachable row.
Key wi256RetryKey(String serverId) => Key('mobile-server-retry-$serverId');

/// Answers `GET /api/v1/vaults` on [server] with [vaults].
void wi256ServeVaultList(FakeVaultServer server, List<String> vaults) =>
    server.route(
      'GET',
      '/api/v1/vaults',
      json: {
        'vaults': [
          for (final v in vaults)
            {
              'name': v,
              'vault_id': '01M5DK9Z8CWPQGFA893JX9V${v.length}${v[0]}',
            },
        ],
      },
    );

/// Saved server "nas" at [url]: lists [vaults] (home, recipes, work by
/// default) and serves the fixture rows for each of them.
HostedServerFixture wi256Nas({
  String url = wi256NasUrl,
  List<String> vaults = const [wi256Home, wi256Recipes, wi256Work],
}) {
  final f = mobileServer(url: url, vaultName: wi256Home);
  for (final v in vaults) {
    if (v != wi256Home) f.serveFixturesAs(v);
  }
  wi256ServeVaultList(f.server, vaults);
  return f;
}

/// Saved server "office": lists [vaults] (team by default) and serves the
/// fixture rows for each of them.
HostedServerFixture wi256Office({List<String> vaults = const [wi256Team]}) {
  final f = HostedServerFixture(
    id: wi256OfficeId,
    name: wi256OfficeName,
    url: wi256OfficeUrl,
    vaultName: wi256Team,
  );
  for (final v in vaults) {
    if (v != wi256Team) f.serveFixturesAs(v);
  }
  wi256ServeVaultList(f.server, vaults);
  return f;
}

/// Everything a server sheet test needs.
class Wi256Rig {
  Wi256Rig(this.mobile, this.log, this.store);

  final MobileRig mobile;
  final ShellSlotLog log;

  /// The store the queue writes through to.
  final RecordingUnsentStore store;

  ProviderContainer get container => mobile.container;
  T read<T>(ProviderListenable<T> provider) => mobile.read(provider);

  /// The saved fixture with id [id].
  HostedServerFixture fixture(String id) =>
      mobile.servers.firstWhere((s) => s.id == id);

  FakeVaultServer get nas => fixture(wi256NasId).server;
  FakeVaultServer get office => fixture(wi256OfficeId).server;

  PendingSaveQueue get queue => read(pendingSaveQueueProvider.notifier);
  MobileSelection get selection => read(mobileSelectionProvider.notifier);

  /// The `GET /api/v1/vaults` requests [server] got.
  int vaultLists(FakeVaultServer server) => server.requests
      .where((r) => r.method == 'GET' && r.url.path == '/api/v1/vaults')
      .length;

  /// The `GET /api/v1/info` probes [server] got.
  int infoProbes(FakeVaultServer server) => server.requests
      .where((r) => r.method == 'GET' && r.url.path == '/api/v1/info')
      .length;

  /// Queues a text edit of [noteId] in [vault] (a note no server knows, so
  /// a retry of it never succeeds and it stays counted).
  void queueEdit(HostedVaultRef vault, String noteId) => queue.put(
    vault: vault,
    noteId: noteId,
    title: 'Queued $noteId',
    text: 'queued text of $noteId',
    baseVersion: 1,
    now: mobile.clock.now(),
    serverName: vault.serverId == wi256OfficeId
        ? wi256OfficeName
        : wi256NasName,
  );

  /// Queues a photo named [name] in [vault]; returns it once its bytes and
  /// record are in the store.
  Future<UnsentPhoto> queuePhoto(
    WidgetTester tester,
    HostedVaultRef vault,
    String name,
  ) => wi256Await(
    tester,
    queue.putPhoto(
      vault: vault,
      name: name,
      sha256: 'a' * 64,
      bytes: Uint8List.fromList(const [0xFF, 0xD8, 0xFF, 0xE0, 1, 2, 3]),
    ),
  );

  /// Queues [edits] text edits and [photos] photos in [vault], then lets
  /// the app rebuild.
  Future<void> queueUnsent(
    WidgetTester tester,
    HostedVaultRef vault, {
    int edits = 0,
    int photos = 0,
  }) async {
    for (var i = 0; i < edits; i++) {
      queueEdit(vault, 'wi256-${vault.vaultName}-edit-$i');
    }
    for (var i = 0; i < photos; i++) {
      await queuePhoto(tester, vault, 'IMG_256${vault.vaultName.length}$i.jpg');
    }
    await settleMobile(tester);
  }
}

/// Pumps the Mobile app at [size] with [servers] saved (nas and office by
/// default), [recents] (home on nas, then team on office) and the last
/// vault [lastVault] (home on nas) open. The queue writes through to a
/// [RecordingUnsentStore] over [inner] (in memory by default). [overrides]
/// come last.
Future<Wi256Rig> pumpWi256App(
  WidgetTester tester, {
  MobileSize size = MobileSize.iPhone,
  List<HostedServerFixture>? servers,
  List<VaultRef> recents = const [wi256HomeRef, wi256TeamRef],
  VaultRef? lastVault = wi256HomeRef,
  UnsentStore? inner,
  List<Override> overrides = const [],
}) async {
  final log = ShellSlotLog();
  final store = RecordingUnsentStore(inner);
  final mobile = await pumpMobileApp(
    tester,
    size: size,
    servers: servers ?? [wi256Nas(), wi256Office()],
    recents: recents,
    lastVault: lastVault,
    overrides: [
      ...shellSlotOverrides(log),
      unsentStoreProvider.overrideWithValue(store),
      ...overrides,
    ],
  );
  return Wi256Rig(mobile, log, store);
}

/// Lets longer chains (a removal, then a vault open) land.
Future<void> wi256Settle(WidgetTester tester) async {
  await settleMobile(tester);
  await settleMobile(tester);
}

/// Scrolls [finder] into view when it sits in a scrollable, taps it, then
/// lets the work it starts land.
Future<void> wi256Tap(WidgetTester tester, Finder finder) async {
  expect(finder, findsOneWidget, reason: 'the control to tap is built');
  await tester.ensureVisible(finder);
  await tester.pump();
  await tester.tap(finder);
  await wi256Settle(tester);
}

/// The shown vault chip.
Finder wi256Chip() => find.byKey(wi256ChipKey).hitTestable();

/// Taps the vault chip and expects the server sheet.
Future<void> wi256OpenSheet(WidgetTester tester) async {
  expect(wi256Chip(), findsOneWidget, reason: 'the vault chip is shown');
  await tester.tap(wi256Chip());
  await wi256Settle(tester);
  expect(find.byKey(wi256SheetKey), findsOneWidget, reason: 'the sheet');
}

/// The string a Text or RichText under [of] draws, all joined by '|'.
String wi256TextsUnder(WidgetTester tester, Finder of) => [
  for (final w in tester.widgetList(
    find.descendant(of: of, matching: find.byType(RichText)),
  ))
    (w as RichText).text.toPlainText(),
].join('|');

/// The fill colour of the round status dot inside the vault chip.
Color? wi256DotColor(WidgetTester tester) {
  final dots = tester.widgetList(
    find.descendant(
      of: find.byKey(wi256ChipKey),
      matching: find.byWidgetPredicate((w) {
        final d = switch (w) {
          Container(:final decoration?) => decoration,
          DecoratedBox(:final decoration) => decoration,
          _ => null,
        };
        return d is BoxDecoration &&
            d.shape == BoxShape.circle &&
            d.color != null;
      }),
    ),
  );
  if (dots.isEmpty) return null;
  final w = dots.first;
  final d = switch (w) {
    Container(:final decoration?) => decoration,
    DecoratedBox(:final decoration) => decoration,
    _ => null,
  };
  return (d as BoxDecoration?)?.color;
}

/// The global top of [finder].
double wi256Top(WidgetTester tester, Finder finder) =>
    tester.getTopLeft(finder).dy;

/// Every semantics label in the tree (semantics must be on).
List<String> wi256SemanticsLabels(WidgetTester tester) {
  final out = <String>[];
  void visit(SemanticsNode node) {
    final data = node.getSemanticsData();
    if (data.label.isNotEmpty) out.add(data.label);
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

/// Waits for [work], started in the test's fake-async zone, letting real
/// I/O (store files) land and pumping frames until it completes. A store
/// future started in that zone never completes inside `runAsync` alone.
Future<T> wi256Await<T>(WidgetTester tester, Future<T> work) async {
  var done = false;
  T? value;
  Object? error;
  work.then(
    (v) {
      value = v;
      done = true;
    },
    onError: (Object e) {
      error = e;
      done = true;
    },
  );
  for (var i = 0; i < 100 && !done; i++) {
    await tester.runAsync(
      () => Future<void>.delayed(const Duration(milliseconds: 10)),
    );
    await tester.pump();
  }
  expect(done, isTrue, reason: 'the store work completed');
  if (error != null) throw error!;
  return value as T;
}

/// The EditableText inside the widget keyed [key].
EditableText wi256Field(WidgetTester tester, Key key) =>
    tester.widget<EditableText>(
      find.descendant(
        of: find.byKey(key),
        matching: find.byType(EditableText),
        matchRoot: true,
      ),
    );

/// Runs [body] with `debugPrint` captured, restoring it before returning.
/// Returns every line printed.
Future<List<String>> wi256CapturingDebugPrint(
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

/// Opens the sheet, then "Edit server URL" of saved server [serverId].
Future<void> wi256OpenEditUrl(WidgetTester tester, String serverId) async {
  await wi256OpenSheet(tester);
  await wi256Tap(tester, find.byKey(wi256EditUrlKey(serverId)));
  expect(find.byKey(wi256UrlFieldKey), findsOneWidget, reason: 'A4.7');
}

/// Replaces the URL field's text with [url], then taps Save.
Future<void> wi256SaveUrl(WidgetTester tester, String url) async {
  await tester.enterText(find.byKey(wi256UrlFieldKey), url);
  await tester.pump();
  await wi256Tap(tester, find.byKey(wi256SaveKey));
}

/// Opens the sheet, then "Remove server…" of saved server [serverId].
Future<void> wi256OpenRemove(WidgetTester tester, String serverId) async {
  await wi256OpenSheet(tester);
  await wi256Tap(tester, find.byKey(wi256RemoveKey(serverId)));
  expect(find.byKey(wi256ConfirmKey), findsOneWidget, reason: 'A4.8');
}
