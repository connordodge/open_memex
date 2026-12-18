// WI #361 (A7, Spec #349 R55, R74, TD8, TD16, D5, D6; lesson #304): the
// Mind maps section and New mind map on a hosted vault, over the real
// HostedClient and the fake vault server (no network).
//
// - Showing the sidebar sends `GET /vaults/<name>/api/v1/notes?…role=mind-map…`,
//   and the fake answers it (the seed fixture holds no map, so the section
//   shows its empty state, not an error).
// - The fake's info lists no `features` (an older server): `+ new` and the
//   Command palette's `New mind map` show the snackbar `Update memex to use
//   mind maps`, open no new-map tab and send no `POST /notes`.
//
// Seams: hosted_harness.dart (FakeVaultServer seeded from the api_v1
// fixtures, FakeTokenStore, FakeClock), the palette's production wiring.
import 'package:flutter/gestures.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:open_memex_app/src/screens/workspace.dart';
import 'package:open_memex_app/src/state/backup_controller.dart';
import 'package:open_memex_app/src/state/mind_map_support.dart';
import 'package:open_memex_app/src/state/tabs_state.dart';
import 'package:open_memex_app/src/widgets/atoms.dart';
import 'package:open_memex_app/src/widgets/command_palette/command_palette.dart';
import 'package:open_memex_app/src/widgets/command_palette/palette_row.dart';

import '../../support/app_harness.dart';
import '../../support/backup_fakes.dart';
import '../../support/font_fetch_hold.dart';
import '../../support/hosted_harness.dart';

final _mindMapsHeader = find.byWidgetPredicate(
  (w) => w is PanelHeader && w.eyebrow == 'mind maps',
  description: 'PanelHeader(mind maps)',
);

/// The workspace on the seed vault of nas (an older server: no
/// `features`), the palette wired as in the app.
Future<HostedHarness> _hosted(WidgetTester tester) async {
  final h = await pumpHostedApp(
    tester,
    servers: [HostedServerFixture()],
    recents: [seedHostedRef],
    overrides: [
      ...paletteShellOverrides,
      // The sidebar's backups row: keep its server reads out of the way.
      backupsControllerProvider.overrideWith((_) => FakeBackupsController()),
    ],
  );
  await pumpWhile(tester, () => h.controller.openVault(seedHostedRef));
  expect(find.byType(Workspace), findsOneWidget);
  await settleHosted(tester);
  return h;
}

/// The requests to the seed vault's notes list.
List<Uri> _noteLists(HostedHarness h) => [
  for (final r in h.first.server.requests)
    if (r.method == 'GET' && r.url.path == '/vaults/seed/api/v1/notes') r.url,
];

/// The `POST /notes` requests (creates).
int _creates(HostedHarness h) => h.first.server.requests
    .where(
      (r) => r.method == 'POST' && r.url.path == '/vaults/seed/api/v1/notes',
    )
    .length;

bool _onVirtualMap(HostedHarness h) =>
    h.read(tabsProvider).tabs.any((t) => t is VirtualMindMapTab);

void main() {
  holdFontFetches();

  testWidgets(
    'on a hosted rig the sidebar sends the notes role query and the rig answers it',
    (tester) async {
      final h = await _hosted(tester);

      final lists = _noteLists(h);
      final roleLists = [
        for (final u in lists)
          if (u.queryParameters['role'] == 'mind-map') u,
      ];
      expect(roleLists, isNotEmpty, reason: 'the role query is sent: $lists');
      expect(_mindMapsHeader, findsOneWidget);
      expect(
        find.textContaining('A central idea with branches'),
        findsOneWidget,
        reason: 'the fake answered: the seed vault has no map',
      );
      expect(tester.widget<PanelHeader>(_mindMapsHeader).count, 0);
    },
  );

  group('AC12 a hosted server without mind_maps (R55, TD16)', () {
    testWidgets(
      'on a hosted vault without mind maps the header new action shows Update memex to use mind maps and opens nothing',
      (tester) async {
        final h = await _hosted(tester);
        expect(h.read(mindMapSupportProvider), isFalse);
        final before = h.read(tabsProvider).tabs.toList();
        final action = find.descendant(
          of: _mindMapsHeader,
          matching: find.text('+ NEW'),
        );
        expect(action, findsOneWidget);

        await tester.tap(action, kind: PointerDeviceKind.mouse);
        await settleHosted(tester);

        expect(
          find.descendant(
            of: find.byType(SnackBar),
            matching: find.text(kUpdateMemexForMindMaps),
          ),
          findsOneWidget,
        );
        expect(_onVirtualMap(h), isFalse);
        expect(h.read(tabsProvider).tabs, before, reason: 'nothing opens');
        expect(find.byKey(const Key('mind-map-view')), findsNothing);
        expect(_creates(h), 0);
      },
    );

    testWidgets(
      'on a hosted vault without mind maps the palette New mind map shows Update memex to use mind maps and opens nothing',
      (tester) async {
        final h = await _hosted(tester);
        final before = h.read(tabsProvider).tabs.toList();
        await tester.tap(find.byKey(PaletteKeys.commandBar));
        await pumpFrames(tester);
        final row = find.byKey(const Key('palette-row-command-newMindMap'));
        expect(row, findsOneWidget, reason: 'a hosted vault can be written');

        await tester.tap(row, kind: PointerDeviceKind.mouse);
        await settleHosted(tester);

        expect(
          find.descendant(
            of: find.byType(SnackBar),
            matching: find.text(kUpdateMemexForMindMaps),
          ),
          findsOneWidget,
        );
        expect(_onVirtualMap(h), isFalse);
        expect(h.read(tabsProvider).tabs, before);
        expect(_creates(h), 0);
      },
    );
  });
}
