// WI #213 (U1a, Spec #197 R35-R37, R41, R47; rulings D18, D29, D29a; design
// pack 213, boards A1, A2, A4, A5; flows F1.2, F4.1, F4.2): the Backups sheet
// host of design option A. It reads only `backupsControllerProvider` (a
// `FakeBackupsController` here, through A0's `pumpBackupsSheet`): the status
// card on top, the "on <server>" group (hosted vaults only) and the "on this
// computer" group, each with its header and "add destination", which opens
// U2's page through `backupSheetRouteProvider`.
//
// The #315 tests of the single-destination sheet that used to live in this
// file covered UI this WI replaces (TEST-CHANGE, see the PR body). The
// open/close tests are rewritten against the destinations controller.
//
// Rows are A0's `DestinationRow` (U1b fills it): these tests find them by
// A0's row Key only, never by what the placeholder draws. Pages are A0's
// placeholders (U2 fills them): found by their Keys and constructor fields.
//
// The group states (not configured, too old, can't reach, offline, vault
// gone) and the 8-destination limit are in `backups_sheet_states_test.dart`.
//
// Copy is the Sketch's (D29: the Sketch wins over the WI's quoted strings);
// copy owned by A0 (`backup_messages.dart`) is the helper's own output.
// Times are local DateTimes and the zone seam answers this machine's offset,
// so every literal time holds in any time zone.
import 'dart:convert';

import 'package:flutter/rendering.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:open_memex_app/src/state/backup_controller.dart';
import 'package:open_memex_app/src/state/backup_messages.dart';
import 'package:open_memex_app/src/state/backup_models.dart';
import 'package:open_memex_app/src/state/backup_schedule.dart';
import 'package:open_memex_app/src/state/vault_ref.dart';
import 'package:open_memex_app/src/theme/colors.dart';
import 'package:open_memex_app/src/widgets/backups/add_destination_page.dart';
import 'package:open_memex_app/src/widgets/backups/backup_keys.dart';
import 'package:open_memex_app/src/widgets/backups/edit_destination_page.dart';

import '../../support/backup_harness.dart';
import '../../support/fake_clock.dart';
import '../../support/font_fetch_hold.dart';

// ------------------------------------------------------------------ fixtures

const _journal = LocalVaultRef('/vaults/journal');
const _work = HostedVaultRef('srv-1', 'work');

/// The sheet's close button (a sheet-local Key the command palette test and
/// the backups robot also use).
const _closeKey = Key('backups-close');

/// The boards' "now": saturday 28 nov 2026, 14:20 local.
final _now = DateTime(2026, 11, 28, 14, 20);

/// [h]:[m] today, local.
DateTime _at(int h, [int m = 0]) => DateTime(2026, 11, 28, h, m);

/// The zone seam answers this machine's own offset, so local DateTimes read
/// the same whether the sheet formats with `toLocal` or with the seam.
Duration _machineOffset(DateTime t) => t.toLocal().timeZoneOffset;

/// The saved vault server `srv-1` is called `nas`.
final _prefs = <String, Object>{
  'memex.vault_servers': [
    jsonEncode({
      'id': 'srv-1',
      'name': 'nas',
      'url': 'https://nas.example.com',
    }),
  ],
};

/// A window tall enough that no content test needs to scroll.
const _tall = Size(1200, 2400);

CloudPlace _googlePlace() => CloudPlace(
  provider: BackupProvider.googleDrive,
  account: 'connor@example.com',
  path: '/vaults/cloud/GoogleDrive-connor@example.com/My Drive/Open Memex Backups',
);

CloudPlace _icloudPlace() => const CloudPlace(
  provider: BackupProvider.icloud,
  path: '/vaults/cloud/iCloud Drive/Open Memex Backups',
);

ServerPlace _nasPlace(
  String locationPath, {
  String id = 'loc_b7e41f09c2d8a613',
}) =>
    ServerPlace(serverName: 'nas', locationId: id, locationPath: locationPath);

/// One destination row's view, its status built from [success] and
/// [failure].
DestinationView _dest(
  String id,
  BackupPlace place, {
  DateTime? success,
  int? bytes,
  DestinationFailure? failure,
  DestinationWaiting? waiting,
  DateTime? next,
  DateTime? asOf,
  bool inProgress = false,
  DateTime? startedAt,
  BackupStatus? status,
  BackupSchedule schedule = const BackupScheduleDaily(BackupWallTime(3, 0)),
  int keep = 30,
}) => DestinationView(
  id: id,
  place: place,
  schedule: schedule,
  onlyWhenChanged: true,
  keep: keep,
  status:
      status ??
      (success == null && failure == null
          ? null
          : BackupStatus(
              lastAttemptAt: failure?.at ?? success,
              lastSuccessAt: success,
              lastResult: failure?.code ?? 'created',
              lastError: failure?.message,
              lastFileCreatedAt: success,
              lastBytes: bytes,
            )),
  failure: failure,
  waiting: waiting,
  nextRunAt: next,
  asOf: asOf,
  inProgress: inProgress,
  startedAt: startedAt,
);

DestinationFailure _failedAt(DateTime at, {String code = 'backup_failed'}) =>
    DestinationFailure(code: code, message: 'disk full', at: at);

/// Board A1 · 1: a local vault with three desktop destinations in success.
VaultBackupsView _a1View() {
  final google = _dest(
    'd-google',
    _googlePlace(),
    success: _at(12),
    bytes: 41200000,
  );
  return VaultBackupsView(
    vault: _journal,
    card: BackupCardView(
      state: BackupCardState.success,
      newestSuccessAt: _at(12),
      newestSuccessPlace: google.place,
      newestBytes: 41200000,
      backedUp: 3,
      total: 3,
    ),
    desktop: [
      _dest('d-icloud', _icloudPlace(), success: _at(3), bytes: 41100000),
      google,
      _dest(
        'd-archive',
        const FolderPlace('/Volumes/archive/backups'),
        success: DateTime(2026, 11, 22, 21),
        bytes: 40800000,
      ),
    ],
  );
}

/// Board A2 · 1: a hosted vault, two server destinations (one failed) and
/// one desktop destination.
VaultBackupsView _a2View() {
  final archive = _dest(
    'srv-archive',
    _nasPlace('/mnt/archive', id: 'loc_0a1b2c3d4e5f6a7b'),
    success: DateTime(2026, 11, 27, 3),
    failure: _failedAt(_at(14), code: 'backup_destination_unavailable'),
  );
  final google = _dest(
    'd-google',
    _googlePlace(),
    success: _at(12),
    bytes: 18600000,
  );
  return VaultBackupsView(
    vault: _work,
    card: BackupCardView(
      state: BackupCardState.failed,
      newestSuccessAt: _at(12),
      newestSuccessPlace: google.place,
      newestBytes: 18600000,
      backedUp: 2,
      total: 3,
      failed: [archive],
    ),
    server: ServerGroupView(
      serverName: 'nas',
      state: ServerGroupState.listed,
      destinations: [
        _dest(
          'default',
          _nasPlace('/backups'),
          success: _at(4),
          bytes: 18500000,
        ),
        archive,
      ],
      locations: const [
        HostedBackupLocation(id: 'loc_b7e41f09c2d8a613', path: '/backups'),
        HostedBackupLocation(id: 'loc_0a1b2c3d4e5f6a7b', path: '/mnt/archive'),
      ],
      revision: 3,
      timeZone: const HostedTimeZone(name: 'UTC', utcOffsetMinutes: 0),
    ),
    desktop: [google],
  );
}

/// An empty local vault (board A1 · 3).
VaultBackupsView _emptyView() => VaultBackupsView(vault: _journal);

// ------------------------------------------------------------------ helpers

Future<BackupHarness> _open(
  WidgetTester tester,
  VaultBackupsView view, {
  Size size = _tall,
  double textScale = 1,
}) async {
  // A fresh tree per open: a test that opens the sheet twice never stacks
  // two sheets on one navigator.
  await tester.pumpWidget(const SizedBox.shrink());
  final h = await pumpBackupsSheet(
    tester,
    vault: view.vault,
    views: [view],
    clock: FakeClock(_now),
    utcOffsetAt: _machineOffset,
    prefs: _prefs,
    surfaceSize: size,
    textScale: textScale,
  );
  await _frames(tester);
  return h;
}

/// A few frames (never pumpAndSettle: the busy card's spinner repeats).
Future<void> _frames(WidgetTester tester) async {
  await tester.pump();
  await tester.pump(const Duration(milliseconds: 200));
  await tester.pump();
}

final _sheet = find.byKey(backupsSheetKey);
final _card = find.byKey(backupsCardKey);
final _serverGroup = find.byKey(backupsServerGroupKey);
final _desktopGroup = find.byKey(backupsDesktopGroupKey);

/// [s] with no-break spaces as spaces and runs of white space as one.
String _norm(String s) =>
    s.replaceAll(' ', ' ').replaceAll(RegExp(r'\s+'), ' ').trim();

/// Every paragraph under [of], joined by spaces and normalised.
String _flat(WidgetTester tester, Finder of) {
  expect(of, findsOneWidget, reason: '$of');
  return _norm(
    tester
        .widgetList<RichText>(
          find.descendant(of: of, matching: find.byType(RichText)),
        )
        .map((w) => w.text.toPlainText())
        .join(' '),
  );
}

/// A paragraph under [of] whose whole (normalised) text is [s].
Finder _exact(Finder of, String s) => find.descendant(
  of: of,
  matching: find.byWidgetPredicate(
    (w) => w is RichText && _norm(w.text.toPlainText()) == s,
  ),
);

Finder _row(String id) => find.byKey(backupDestinationRowKey(id));

Future<void> _tap(WidgetTester tester, Finder f) async {
  expect(f, findsOneWidget, reason: '$f');
  await tester.ensureVisible(f);
  await tester.pump();
  await tester.tap(f, warnIfMissed: false);
  await _frames(tester);
}

/// The status card's own decoration: the surface3 box at or under
/// `backups-card`.
BoxDecoration _cardDecoration(WidgetTester tester) {
  final f = find.descendant(
    of: _card,
    matchRoot: true,
    matching: find.byWidgetPredicate(
      (w) =>
          w is DecoratedBox &&
          w.decoration is BoxDecoration &&
          (w.decoration as BoxDecoration).color == OmColors.surface3,
    ),
  );
  expect(f, findsWidgets, reason: 'a surface3 box at backups-card');
  return tester.widget<DecoratedBox>(f.first).decoration as BoxDecoration;
}

Color? _borderColor(BoxDecoration d) => switch (d.border) {
  final Border b => b.top.color,
  _ => null,
};

/// The semantics nodes inside [of]'s box (global rects, 2 px slack). Needs
/// `tester.ensureSemantics()` and a frame after it.
List<SemanticsNode> _semanticsIn(WidgetTester tester, Finder of) {
  expect(of, findsOneWidget, reason: '$of');
  final box = tester.getRect(of).inflate(2);
  var root = tester.getSemantics(_sheet);
  while (root.parent != null) {
    root = root.parent!;
  }
  final out = <SemanticsNode>[];
  void walk(SemanticsNode n, Matrix4 parent) {
    final m = n.transform == null ? parent : parent.multiplied(n.transform!);
    final r = MatrixUtils.transformRect(m, n.rect);
    if (!n.isInvisible &&
        r.width > 0 &&
        box.contains(r.topLeft) &&
        box.contains(r.bottomRight)) {
      out.add(n);
    }
    n.visitChildren((c) {
      walk(c, m);
      return true;
    });
  }

  walk(root, Matrix4.identity());
  return out;
}

/// The node inside [of] whose label contains [label].
SemanticsNode _labelled(WidgetTester tester, Finder of, String label) {
  final nodes = _semanticsIn(
    tester,
    of,
  ).where((n) => n.label.toLowerCase().contains(label)).toList();
  expect(nodes, isNotEmpty, reason: 'a semantics label "$label" in $of');
  return nodes.first;
}

/// Tabs until the focused node is [of]'s box (same place, similar size).
Future<void> _tabTo(WidgetTester tester, Finder of) async {
  expect(of, findsOneWidget, reason: '$of');
  final target = tester.getRect(of);
  for (var i = 0; i < 60; i++) {
    await tester.sendKeyEvent(LogicalKeyboardKey.tab);
    await tester.pump();
    final focus = FocusManager.instance.primaryFocus;
    if (focus == null || focus.context == null) continue;
    final r = focus.rect;
    final a = r.width * r.height;
    final b = target.width * target.height;
    if (r.overlaps(target) && a <= 4 * b && b <= 4 * a) return;
  }
  fail('Tab never reached $of');
}

BackupSheetRoute _route(BackupHarness h) => h.read(backupSheetRouteProvider);

int _backUpNowCalls(BackupHarness h) => h.backups!.callsTo('backUpNow').length;

void main() {
  holdFontFetches();

  // ------------------------------------------------------------------
  // The sheet opens and closes (rewritten from #315 for the new controller)
  // ------------------------------------------------------------------
  group('open and close', () {
    testWidgets(
      'opening the sheet tells the backups controller once and the close button closes it',
      (tester) async {
        final h = await _open(tester, _a1View());
        expect(_sheet, findsOneWidget);
        expect(h.backups!.callsTo('openSheet').map((c) => c.vault), [_journal]);
        // A view change rebuilds the sheet without reopening it.
        h.backups!.setView(_emptyView());
        await _frames(tester);
        h.backups!.setView(_a1View());
        await _frames(tester);
        expect(h.backups!.callsTo('openSheet'), hasLength(1));
        expect(h.backups!.callsTo('closeSheet'), isEmpty);

        var closed = false;
        h.sheetClosed!.then((_) => closed = true);
        await _tap(tester, find.byKey(_closeKey));
        expect(_sheet, findsNothing);
        expect(closed, isTrue);
        expect(h.backups!.callsTo('closeSheet').map((c) => c.vault), [
          _journal,
        ]);
      },
    );

    testWidgets(
      'Escape closes the sheet and tells the backups controller once',
      (tester) async {
        final h = await _open(tester, _a2View());
        expect(h.backups!.callsTo('openSheet').map((c) => c.vault), [_work]);
        await tester.sendKeyEvent(LogicalKeyboardKey.escape);
        await _frames(tester);
        expect(_sheet, findsNothing);
        expect(h.backups!.callsTo('closeSheet').map((c) => c.vault), [_work]);
      },
    );

    testWidgets('a tap on the barrier closes the sheet', (tester) async {
      final h = await _open(tester, _a1View());
      await tester.tapAt(Offset(4, _tall.height - 4));
      await _frames(tester);
      expect(_sheet, findsNothing);
      expect(h.backups!.callsTo('closeSheet').map((c) => c.vault), [_journal]);
    });

    testWidgets(
      'the header eyebrow names the vault and for hosted the server',
      (tester) async {
        await _open(tester, _a1View());
        expect(_exact(_sheet, 'BACKUPS · JOURNAL'), findsOneWidget);
        expect(_card, findsOneWidget);

        await _open(tester, _a2View());
        expect(_exact(_sheet, 'BACKUPS · WORK · NAS'), findsOneWidget);
      },
    );
  });

  // ------------------------------------------------------------------
  // AC1. Board A1: a local vault
  // ------------------------------------------------------------------
  group('AC1 local vault', () {
    testWidgets(
      'a local vault with three desktop destinations shows the card and one on this computer group',
      (tester) async {
        await _open(tester, _a1View());

        // The card: the newest success.
        expect(_exact(_card, 'backed up today at 12:00'), findsOneWidget);
        expect(
          _exact(
            _card,
            'all 3 destinations backed up · newest: Google Drive · 41.2 MB',
          ),
          findsOneWidget,
        );
        expect(_exact(_card, 'back up now'), findsOneWidget);

        // One "on this computer" group with its three rows, in order.
        expect(_desktopGroup, findsOneWidget);
        expect(_serverGroup, findsNothing);
        final group = _flat(tester, _desktopGroup);
        expect(group, contains('ON THIS COMPUTER · 3'));
        expect(
          group,
          contains('open memex writes these while it runs on this computer.'),
        );
        final rows = ['d-icloud', 'd-google', 'd-archive'];
        for (final id in rows) {
          expect(
            find.descendant(of: _desktopGroup, matching: _row(id)),
            findsOneWidget,
            reason: id,
          );
        }
        final tops = [for (final id in rows) tester.getRect(_row(id)).top];
        expect(tops, orderedEquals([...tops]..sort()), reason: 'list order');

        // "add destination" in its header, no ellipsis.
        final add = find.byKey(backupsAddDesktopKey);
        expect(
          find.descendant(of: _desktopGroup, matching: add),
          findsOneWidget,
        );
        expect(_flat(tester, add), contains('add destination'));
        expect(_flat(tester, add), isNot(contains('…')));
        expect(
          tester.getRect(add).bottom,
          lessThanOrEqualTo(tester.getRect(_row('d-icloud')).top + 0.5),
          reason: 'the add button sits in the header, above the rows',
        );

        // The card is on top; the footnote under the group.
        expect(
          tester.getRect(_card).bottom,
          lessThanOrEqualTo(tester.getRect(_desktopGroup).top),
        );
        expect(
          _flat(tester, _sheet),
          contains(
            "a backup is one .memex.zip file of this vault, made safely while it's open. vaults in the vault picker are backed up while open memex runs, open or not.",
          ),
        );
      },
    );
  });

  // ------------------------------------------------------------------
  // AC2. Board A2: a hosted vault
  // ------------------------------------------------------------------
  group('AC2 hosted vault', () {
    testWidgets(
      'a hosted vault shows the on nas group first and then on this computer',
      (tester) async {
        await _open(tester, _a2View());

        expect(_serverGroup, findsOneWidget);
        expect(_desktopGroup, findsOneWidget);
        expect(
          tester.getRect(_card).bottom,
          lessThanOrEqualTo(tester.getRect(_serverGroup).top),
        );
        expect(
          tester.getRect(_serverGroup).bottom,
          lessThanOrEqualTo(tester.getRect(_desktopGroup).top),
          reason: '"on nas" comes first',
        );

        final server = _flat(tester, _serverGroup);
        expect(server, contains('ON NAS · 2'));
        expect(
          server,
          contains(
            'nas writes these on its own disks, even while this computer is off.',
          ),
        );
        for (final id in ['default', 'srv-archive']) {
          expect(
            find.descendant(of: _serverGroup, matching: _row(id)),
            findsOneWidget,
            reason: id,
          );
          expect(
            find.descendant(of: _desktopGroup, matching: _row(id)),
            findsNothing,
            reason: id,
          );
        }
        expect(
          find.descendant(
            of: _serverGroup,
            matching: find.byKey(backupsAddServerKey),
          ),
          findsOneWidget,
        );
        expect(
          _flat(tester, find.byKey(backupsAddServerKey)),
          contains('add destination'),
        );

        final desktop = _flat(tester, _desktopGroup);
        expect(desktop, contains('ON THIS COMPUTER · 1'));
        expect(
          desktop,
          contains(
            'open memex writes these while it runs here; nas makes each backup and sends it over.',
          ),
        );
        expect(
          find.descendant(of: _desktopGroup, matching: _row('d-google')),
          findsOneWidget,
        );
        expect(
          find.descendant(of: _serverGroup, matching: _row('d-google')),
          findsNothing,
        );
        expect(
          find.descendant(
            of: _desktopGroup,
            matching: find.byKey(backupsAddDesktopKey),
          ),
          findsOneWidget,
        );
      },
    );
  });

  // ------------------------------------------------------------------
  // AC3 and AC11. The card's states (board A5 · 1; D29, D29a)
  // ------------------------------------------------------------------
  group('AC3 card states', () {
    testWidgets(
      'one failed of three shows 2 of 3 destinations backed up and the failure line',
      (tester) async {
        await _open(tester, _a2View());
        expect(_exact(_card, '2 of 3 destinations backed up'), findsOneWidget);
        expect(
          _exact(
            _card,
            'nas · /mnt/archive failed at 14:00 · newest backup today at 12:00 in Google Drive',
          ),
          findsOneWidget,
        );
        expect(_exact(_card, 'back up now'), findsOneWidget);
        expect(_borderColor(_cardDecoration(tester)), OmColors.dangerLine);
      },
    );

    testWidgets(
      'a vault with no destinations shows backups are off and add destination opens the add page',
      (tester) async {
        final h = await _open(tester, _emptyView());
        expect(_exact(_card, 'backups are off'), findsOneWidget);
        expect(
          _exact(
            _card,
            'add a destination: a folder in iCloud Drive, Google Drive or OneDrive, whose app uploads each backup, or any folder, a nas share or an external disk. each one keeps its own schedule.',
          ),
          findsOneWidget,
        );
        expect(_exact(_card, 'back up now'), findsNothing);
        expect(_borderColor(_cardDecoration(tester)), OmColors.line2);

        // Board A1 · 3: the empty group, no add button in its header.
        final group = _flat(tester, _desktopGroup);
        expect(group, contains('ON THIS COMPUTER · 0'));
        expect(group, contains('no destinations yet.'));
        expect(find.byKey(backupsAddDesktopKey), findsNothing);
        expect(
          _flat(tester, _sheet),
          contains(
            "a backup is one .memex.zip file of this vault (notes, block ids, review state, smart folders, canvases and attachments) made safely while it's open.",
          ),
        );

        // The card's "add destination…" opens the add page.
        await _tap(tester, _exact(_card, 'add destination…'));
        expect(_route(h), const BackupSheetAdd(DestinationKind.desktop));
        expect(find.byKey(backupsAddPageKey), findsOneWidget);
        expect(h.backups!.callsTo('backUpNow'), isEmpty);
      },
    );

    testWidgets(
      'one destination failing reads its label failed at and never 0 of 1',
      (tester) async {
        final google = _dest(
          'd-google',
          _googlePlace(),
          failure: _failedAt(_at(9)),
        );
        await _open(
          tester,
          VaultBackupsView(
            vault: _journal,
            card: BackupCardView(
              state: BackupCardState.failed,
              backedUp: 0,
              total: 1,
              failed: [google],
            ),
            desktop: [google],
          ),
        );
        final card = _flat(tester, _card);
        expect(card, contains('Google Drive failed at 09:00'));
        expect(card, isNot(contains('0 of 1')));
        expect(card, isNot(contains('destinations backed up')));
        expect(_exact(_card, 'back up now'), findsOneWidget);
      },
    );

    testWidgets(
      'one destination backing up reads backing up to 1 destination',
      (tester) async {
        final google = _dest(
          'd-google',
          _googlePlace(),
          success: DateTime(2026, 11, 28, 3),
          inProgress: true,
          startedAt: _at(14, 20),
        );
        await _open(
          tester,
          VaultBackupsView(
            vault: _journal,
            card: BackupCardView(
              state: BackupCardState.backingUp,
              total: 1,
              startedAt: _at(14, 20),
            ),
            desktop: [google],
          ),
        );
        expect(_exact(_card, 'backing up to 1 destination…'), findsOneWidget);
        expect(_flat(tester, _card), isNot(contains('0 of 1')));
      },
    );

    testWidgets(
      'three destinations backing up show the busy card with a disabled backing up button',
      (tester) async {
        final view = _a1View();
        final h = await _open(
          tester,
          VaultBackupsView(
            vault: _journal,
            card: BackupCardView(
              state: BackupCardState.backingUp,
              backedUp: 1,
              total: 3,
              startedAt: _at(14, 20),
            ),
            desktop: [
              for (final d in view.desktop)
                _dest(d.id, d.place, inProgress: true, startedAt: _at(14, 20)),
            ],
          ),
        );
        expect(_exact(_card, 'backing up to 3 destinations…'), findsOneWidget);
        expect(_flat(tester, _card), contains('started 14:20'));
        expect(_exact(_card, 'backing up…'), findsOneWidget);
        expect(_exact(_card, 'back up now'), findsNothing);

        final handle = tester.ensureSemantics();
        await tester.pump();
        expect(
          _labelled(tester, _card, 'backing up…'),
          isSemantics(isButton: true, hasEnabledState: true, isEnabled: false),
        );
        handle.dispose();

        await tester.tap(_exact(_card, 'backing up…'), warnIfMissed: false);
        await _frames(tester);
        expect(_backUpNowCalls(h), 0);
      },
    );

    testWidgets('never backed up shows no backup yet with the first run', (
      tester,
    ) async {
      final view = _a1View();
      // The earliest is not the first listed (a pick-the-first mutant fails).
      final next = [_at(16), _at(15), DateTime(2026, 11, 29, 3)];
      await _open(
        tester,
        VaultBackupsView(
          vault: _journal,
          card: const BackupCardView(
            state: BackupCardState.neverBackedUp,
            total: 3,
          ),
          desktop: [
            for (var i = 0; i < 3; i++)
              _dest(view.desktop[i].id, view.desktop[i].place, next: next[i]),
          ],
        ),
      );
      expect(_exact(_card, 'no backup yet'), findsOneWidget);
      expect(
        _exact(_card, '3 destinations added; the first run is today at 15:00'),
        findsOneWidget,
      );
      expect(_exact(_card, 'back up now'), findsOneWidget);
      expect(_borderColor(_cardDecoration(tester)), OmColors.line2);
    });

    testWidgets('a single desktop destination in success reads 1 destination', (
      tester,
    ) async {
      final google = _dest(
        'd-google',
        _googlePlace(),
        success: _at(12),
        bytes: 18600000,
      );
      await _open(
        tester,
        VaultBackupsView(
          vault: _journal,
          card: BackupCardView(
            state: BackupCardState.success,
            newestSuccessAt: _at(12),
            newestSuccessPlace: google.place,
            newestBytes: 18600000,
            backedUp: 1,
            total: 1,
          ),
          desktop: [google],
        ),
      );
      expect(_exact(_card, 'backed up today at 12:00'), findsOneWidget);
      expect(
        _exact(_card, '1 destination · Google Drive · 18.6 MB'),
        findsOneWidget,
      );
      expect(_borderColor(_cardDecoration(tester)), OmColors.line2);
    });

    testWidgets(
      'an only destination whose location is missing shows the location missing summary',
      (tester) async {
        final missing = _dest(
          'default',
          _nasPlace('/mnt/old-disk'),
          success: DateTime(2026, 11, 27, 3),
          failure: const DestinationFailure(
            code: 'backup_location_missing',
            message: "nas can't find its backup location /mnt/old-disk",
          ),
        );
        final summary = backupLocationMissingSummary([missing]);
        expect(summary, 'nas · /mnt/old-disk backup location missing');
        await _open(
          tester,
          VaultBackupsView(
            vault: _work,
            card: BackupCardView(
              state: BackupCardState.failed,
              newestSuccessAt: DateTime(2026, 11, 27, 3),
              newestSuccessPlace: missing.place,
              backedUp: 0,
              total: 1,
              failed: [missing],
            ),
            server: ServerGroupView(
              serverName: 'nas',
              state: ServerGroupState.listed,
              destinations: [missing],
            ),
          ),
        );
        final card = _flat(tester, _card);
        expect(card, contains(summary));
        expect(card, isNot(contains('failed at')));
        expect(card, isNot(contains('0 of 1')));
      },
    );

    testWidgets('the card follows the view from backing up to backed up', (
      tester,
    ) async {
      final google = _dest(
        'd-google',
        _googlePlace(),
        success: _at(12),
        bytes: 41200000,
      );
      final h = await _open(
        tester,
        VaultBackupsView(
          vault: _journal,
          card: BackupCardView(
            state: BackupCardState.backingUp,
            total: 1,
            startedAt: _at(14, 20),
          ),
          desktop: [google],
        ),
      );
      expect(_exact(_card, 'backing up to 1 destination…'), findsOneWidget);

      // Board F4.2: the run ended at 14:21.
      h.backups!.setView(
        VaultBackupsView(
          vault: _journal,
          card: BackupCardView(
            state: BackupCardState.success,
            newestSuccessAt: _at(14, 21),
            newestSuccessPlace: google.place,
            newestBytes: 41200000,
            backedUp: 1,
            total: 1,
          ),
          desktop: [google],
        ),
      );
      await _frames(tester);
      expect(_exact(_card, 'backing up to 1 destination…'), findsNothing);
      expect(_exact(_card, 'backed up today at 14:21'), findsOneWidget);
      expect(_exact(_card, 'back up now'), findsOneWidget);
    });
  });

  // ------------------------------------------------------------------
  // AC4. The card's "back up now" and its busy guard
  // ------------------------------------------------------------------
  group('AC4 back up now', () {
    testWidgets('card back up now calls the vault wide action once', (
      tester,
    ) async {
      for (final view in [_a1View(), _a2View()]) {
        final h = await _open(tester, view);
        await _tap(tester, find.byKey(backupsNowKey));
        expect(h.backups!.callsTo('backUpNow').map((c) => c.vault), [
          view.vault,
        ], reason: '${view.vault}');
        expect(h.backups!.callsTo('backUpDestinationNow'), isEmpty);
        expect(h.queue.enqueueCalls, 0, reason: 'the controller runs it');
        expect(h.hostedApi.calls, isEmpty, reason: 'the controller runs it');
      }
    });

    testWidgets(
      'two presses of back up now in the same frame start one action',
      (tester) async {
        final h = await _open(tester, _a1View());
        final hold = h.backups!.holdBackUpNow();
        final now = find.byKey(backupsNowKey);
        expect(now, findsOneWidget);
        await tester.ensureVisible(now);
        await tester.pump();
        await tester.tap(now);
        await tester.tap(now, warnIfMissed: false);
        await tester.pump();
        expect(_backUpNowCalls(h), 1);

        // The guard lets go once the action ends.
        hold.complete();
        await _frames(tester);
        await _tap(tester, now);
        expect(_backUpNowCalls(h), 2);
      },
    );

    testWidgets('a held Enter or Space key on back up now starts one action', (
      tester,
    ) async {
      final h = await _open(tester, _a1View());
      final now = find.byKey(backupsNowKey);
      await _tabTo(tester, now);
      var expected = 0;
      for (final key in [LogicalKeyboardKey.enter, LogicalKeyboardKey.space]) {
        await tester.sendKeyDownEvent(key);
        await tester.pump();
        for (var i = 0; i < 3; i++) {
          await tester.sendKeyRepeatEvent(key);
          await tester.pump();
        }
        await tester.sendKeyUpEvent(key);
        await _frames(tester);
        expected++;
        expect(_backUpNowCalls(h), expected, reason: '$key held');
      }
    });
  });

  // ------------------------------------------------------------------
  // AC9. "add destination" opens U2's page through the route
  // ------------------------------------------------------------------
  group('AC9 add destination', () {
    testWidgets(
      'add destination in the on this computer group opens the add page for desktop',
      (tester) async {
        final h = await _open(tester, _a2View());
        expect(_route(h), const BackupSheetList());
        await _tap(tester, find.byKey(backupsAddDesktopKey));
        expect(_route(h), const BackupSheetAdd(DestinationKind.desktop));
        expect(find.byKey(backupsAddPageKey), findsOneWidget);
        final page = tester.widget<AddDestinationPage>(
          find.byType(AddDestinationPage),
        );
        expect(page.kind, DestinationKind.desktop);
        expect(page.vault, _work);
        // A page in place of the list, inside the same sheet.
        expect(_card, findsNothing);
        expect(_desktopGroup, findsNothing);
        expect(
          find.descendant(of: _sheet, matching: find.byKey(backupsAddPageKey)),
          findsOneWidget,
        );
      },
    );

    testWidgets(
      'add destination in the on nas group opens the add page for server',
      (tester) async {
        final h = await _open(tester, _a2View());
        await _tap(tester, find.byKey(backupsAddServerKey));
        expect(_route(h), const BackupSheetAdd(DestinationKind.server));
        final page = tester.widget<AddDestinationPage>(
          find.byType(AddDestinationPage),
        );
        expect(page.kind, DestinationKind.server);
        expect(page.vault, _work);
        expect(_serverGroup, findsNothing);
      },
    );

    testWidgets(
      'the sheet shows the edit page for an edit route and the list again for the list route',
      (tester) async {
        final h = await _open(tester, _a1View());
        h.container.read(backupSheetRouteProvider.notifier).state =
            const BackupSheetEdit('d-google');
        await _frames(tester);
        expect(find.byKey(backupsEditPageKey), findsOneWidget);
        final page = tester.widget<EditDestinationPage>(
          find.byType(EditDestinationPage),
        );
        expect(page.destinationId, 'd-google');
        expect(page.vault, _journal);
        expect(_card, findsNothing);

        h.container.read(backupSheetRouteProvider.notifier).state =
            const BackupSheetList();
        await _frames(tester);
        expect(find.byKey(backupsEditPageKey), findsNothing);
        expect(_card, findsOneWidget);
        expect(_desktopGroup, findsOneWidget);
      },
    );

    testWidgets(
      'the add destination buttons are enabled buttons named add destination',
      (tester) async {
        await _open(tester, _a2View());
        final handle = tester.ensureSemantics();
        await tester.pump();
        for (final key in [backupsAddServerKey, backupsAddDesktopKey]) {
          expect(
            _labelled(tester, find.byKey(key), 'add destination'),
            isSemantics(isButton: true, hasEnabledState: true, isEnabled: true),
            reason: '$key',
          );
        }
        expect(
          _labelled(tester, _card, 'back up now'),
          isSemantics(isButton: true, hasEnabledState: true, isEnabled: true),
        );
        handle.dispose();
      },
    );

    testWidgets('the card text is the one live region of the sheet', (
      tester,
    ) async {
      await _open(tester, _a1View());
      final handle = tester.ensureSemantics();
      await tester.pump();
      final live = _semanticsIn(tester, _sheet)
          .where((n) => n.getSemanticsData().flagsCollection.isLiveRegion)
          .toList();
      expect(live, hasLength(1));
      expect(live.single.label, contains('backed up today at 12:00'));
      expect(live.single.label, isNot(contains('back up now')));
      handle.dispose();
    });
  });

  // ------------------------------------------------------------------
  // AC10. Board A4 · 1: 720 px wide at 1.3x text
  // ------------------------------------------------------------------
  group('AC10 narrow window', () {
    testWidgets('at 720 px and 1.3x text the sheet lays out without overflow', (
      tester,
    ) async {
      final h = await _open(
        tester,
        _a2View(),
        size: const Size(720, 800),
        textScale: 1.3,
      );
      expect(tester.takeException(), isNull, reason: 'no overflow');
      expect(tester.getSize(_sheet).width, 620, reason: 'min(620, 720 - 32)');

      // The card's button drops under its text rather than over it.
      final title = _exact(_card, '2 of 3 destinations backed up');
      expect(title, findsOneWidget);
      final button = tester.getRect(find.byKey(backupsNowKey));
      final titleRect = tester.getRect(title);
      expect(button.top, greaterThanOrEqualTo(titleRect.bottom - 0.5));
      expect(button.overlaps(titleRect), isFalse);
      expect(
        tester.getRect(_card).contains(button.bottomRight - const Offset(1, 1)),
        isTrue,
        reason: 'the button stays inside the card',
      );

      // No card or header text is cut.
      for (final of in [
        _card,
        find.byKey(backupsAddServerKey),
        find.byKey(backupsAddDesktopKey),
      ]) {
        for (final e
            in find
                .descendant(of: of, matching: find.byType(RichText))
                .evaluate()) {
          final p = e.renderObject! as RenderParagraph;
          expect(
            p.didExceedMaxLines,
            isFalse,
            reason: '"${p.text.toPlainText()}" is cut',
          );
        }
      }

      // The body scrolls: the last group's add button is reachable.
      await _tap(tester, find.byKey(backupsAddDesktopKey));
      expect(tester.takeException(), isNull);
      expect(_route(h), const BackupSheetAdd(DestinationKind.desktop));
    });
  });

  // ------------------------------------------------------------------
  // Contracts the card, the header and the footnote promise beyond the
  // boards' happy paths (verify round: pinned so a flipped branch fails)
  // ------------------------------------------------------------------
  group('card and group contracts', () {
    testWidgets(
      'several failed destinations read the count and the newest failure time',
      (tester) async {
        final folder = _dest(
          'd-archive',
          const FolderPlace('/Volumes/archive/backups'),
          success: _at(12),
          bytes: 1000,
        );
        // Both orders: the newest time wins whichever is listed first.
        for (final order in [
          [_at(9), _at(11)],
          [_at(11), _at(9)],
        ]) {
          final a = _dest(
            'd-google',
            _googlePlace(),
            failure: _failedAt(order[0]),
          );
          final b = _dest(
            'd-icloud',
            _icloudPlace(),
            failure: _failedAt(order[1]),
          );
          await _open(
            tester,
            VaultBackupsView(
              vault: _journal,
              card: BackupCardView(
                state: BackupCardState.failed,
                newestSuccessAt: _at(12),
                newestSuccessPlace: _nasPlace('/backups'),
                backedUp: 1,
                total: 3,
                failed: [a, b],
              ),
              desktop: [a, b, folder],
            ),
          );
          expect(
            _exact(_card, '1 of 3 destinations backed up'),
            findsOneWidget,
            reason: '$order',
          );
          expect(
            _exact(
              _card,
              '2 destinations failed at 11:00 · newest backup today at 12:00 on nas',
            ),
            findsOneWidget,
            reason: '$order',
          );
        }
      },
    );

    testWidgets('several failures with no time read the count alone', (
      tester,
    ) async {
      final a = _dest(
        'd-google',
        _googlePlace(),
        failure: const DestinationFailure(code: 'backup_failed'),
      );
      final b = _dest(
        'd-icloud',
        _icloudPlace(),
        failure: const DestinationFailure(code: 'backup_failed'),
      );
      await _open(
        tester,
        VaultBackupsView(
          vault: _journal,
          card: BackupCardView(
            state: BackupCardState.failed,
            total: 2,
            failed: [a, b],
          ),
          desktop: [a, b],
        ),
      );
      expect(_exact(_card, '0 of 2 destinations backed up'), findsOneWidget);
      expect(_exact(_card, '2 destinations failed'), findsOneWidget);
    });

    testWidgets(
      'a failed card names the one destination even when the view lists no failure time',
      (tester) async {
        final google = _dest(
          'd-google',
          _googlePlace(),
          failure: const DestinationFailure(code: 'backup_failed'),
        );
        // The failure has no time: "<label> failed", never "failed at".
        await _open(
          tester,
          VaultBackupsView(
            vault: _journal,
            card: BackupCardView(
              state: BackupCardState.failed,
              total: 1,
              failed: [google],
            ),
            desktop: [google],
          ),
        );
        expect(_exact(_card, 'Google Drive failed'), findsOneWidget);
        expect(_flat(tester, _card), isNot(contains('failed at')));

        // The view lists no failure: the first destination is named.
        await _open(
          tester,
          VaultBackupsView(
            vault: _journal,
            card: const BackupCardView(state: BackupCardState.failed, total: 1),
            desktop: [google],
          ),
        );
        expect(_exact(_card, 'Google Drive failed'), findsOneWidget);

        // No failure and no destination at all: the card still says so.
        await _open(
          tester,
          const VaultBackupsView(
            vault: _journal,
            card: BackupCardView(state: BackupCardState.failed),
          ),
        );
        expect(_exact(_card, 'backup failed'), findsOneWidget);
      },
    );

    testWidgets(
      'a partial success names the destination that has not run yet',
      (tester) async {
        final google = _dest(
          'd-google',
          _googlePlace(),
          success: _at(12),
          bytes: 1000,
        );
        final other = _dest('d-b', _icloudPlace(), success: _at(3));
        final folder = _dest(
          'd-archive',
          const FolderPlace('/Volumes/archive'),
        );
        await _open(
          tester,
          VaultBackupsView(
            vault: _journal,
            card: BackupCardView(
              state: BackupCardState.success,
              newestSuccessAt: _at(12),
              newestSuccessPlace: google.place,
              newestBytes: 1000,
              backedUp: 2,
              total: 3,
            ),
            desktop: [google, other, folder],
          ),
        );
        expect(_exact(_card, '2 of 3 destinations backed up'), findsOneWidget);
        expect(_exact(_card, "archive hasn't run yet"), findsOneWidget);
        expect(_flat(tester, _card), isNot(contains('all 3 destinations')));

        // Several have not run: their count.
        await _open(
          tester,
          VaultBackupsView(
            vault: _journal,
            card: BackupCardView(
              state: BackupCardState.success,
              newestSuccessAt: _at(12),
              newestSuccessPlace: google.place,
              backedUp: 2,
              total: 4,
            ),
            desktop: [
              google,
              other,
              folder,
              _dest('d-new', const FolderPlace('/Volumes/second')),
            ],
          ),
        );
        expect(_exact(_card, '2 of 4 destinations backed up'), findsOneWidget);
        expect(_exact(_card, "2 destinations haven't run yet"), findsOneWidget);
      },
    );

    testWidgets(
      'the empty card adds from the card alone and the waiting card leaves the add button in the header',
      (tester) async {
        // Hosted, nothing anywhere, nas answers: the card has the add button.
        await _open(
          tester,
          const VaultBackupsView(
            vault: _work,
            server: ServerGroupView(
              serverName: 'nas',
              state: ServerGroupState.listed,
              // A server that answered lists a location (a group with
              // neither a destination nor a location is the checking state).
              locations: [
                HostedBackupLocation(
                  id: 'loc_b7e41f09c2d8a613',
                  path: '/backups',
                ),
              ],
            ),
          ),
        );
        expect(_exact(_card, 'add destination…'), findsOneWidget);
        expect(find.byKey(backupsAddDesktopKey), findsNothing);
        expect(find.byKey(backupsAddServerKey), findsOneWidget);
        final group = _flat(tester, _desktopGroup);
        expect(group, contains('ON THIS COMPUTER · 0'));
        expect(group, contains('no destinations yet.'));
        expect(group, isNot(contains('open memex writes these')));

        // Hosted, nothing listed, nas away: the card waits, and the desktop
        // group keeps its own add button.
        await _open(
          tester,
          VaultBackupsView(
            vault: _work,
            server: ServerGroupView(
              serverName: 'nas',
              state: ServerGroupState.offline,
              asOf: _at(8, 55),
            ),
          ),
        );
        expect(_exact(_card, 'add destination…'), findsNothing);
        expect(_exact(_card, 'waiting for nas to answer'), findsOneWidget);
        expect(find.byKey(backupsAddDesktopKey), findsOneWidget);
      },
    );

    testWidgets(
      'a hosted vault with no desktop destination shows the empty field and no note',
      (tester) async {
        final view = _a2View();
        await _open(
          tester,
          VaultBackupsView(vault: _work, card: view.card, server: view.server),
        );
        final group = _flat(tester, _desktopGroup);
        expect(group, contains('ON THIS COMPUTER · 0'));
        expect(group, contains('no destinations yet.'));
        expect(group, isNot(contains('open memex writes these')));
        expect(find.byKey(backupsAddDesktopKey), findsOneWidget);
      },
    );

    testWidgets(
      'the footnote is the local one for a local vault and the restore guide only for a listed hosted group',
      (tester) async {
        const restore = 'to restore a hosted vault, see docs/backups.md.';
        const local =
            "a backup is one .memex.zip file of this vault, made safely while it's open.";
        await _open(tester, _a1View());
        expect(_flat(tester, _sheet), contains(local));
        expect(_flat(tester, _sheet), isNot(contains('restore a hosted')));

        await _open(tester, _a2View());
        expect(_flat(tester, _sheet), contains(restore));
        expect(_flat(tester, _sheet), isNot(contains('.memex.zip')));

        // Every other server state: no footnote at all.
        for (final state in [
          ServerGroupState.offline,
          ServerGroupState.notConfigured,
          ServerGroupState.tooOld,
          ServerGroupState.nothingKnownYet,
        ]) {
          await _open(
            tester,
            VaultBackupsView(
              vault: _work,
              card: _a2View().card,
              server: ServerGroupView(serverName: 'nas', state: state),
              desktop: _a2View().desktop,
            ),
          );
          expect(
            _flat(tester, _sheet),
            isNot(contains('restore a hosted')),
            reason: '$state',
          );
          expect(
            _flat(tester, _sheet),
            isNot(contains('.memex.zip')),
            reason: '$state',
          );
        }

        // A hosted vault with no server group (gone from its server).
        await _open(
          tester,
          VaultBackupsView(
            vault: _work,
            card: _a2View().card,
            desktop: _a2View().desktop,
          ),
        );
        expect(_flat(tester, _sheet), isNot(contains('restore a hosted')));
        expect(_flat(tester, _sheet), isNot(contains('.memex.zip')));
      },
    );

    testWidgets(
      'a vault the controller has no view of yet shows the empty card',
      (tester) async {
        await tester.pumpWidget(const SizedBox.shrink());
        await pumpBackupsSheet(
          tester,
          vault: _journal,
          clock: FakeClock(_now),
          utcOffsetAt: _machineOffset,
          prefs: _prefs,
          surfaceSize: _tall,
        );
        await _frames(tester);
        expect(_exact(_card, 'backups are off'), findsOneWidget);
        expect(_desktopGroup, findsOneWidget);
      },
    );

    testWidgets(
      'the sheet floats 16 px under the top and is at most the window less 32 tall',
      (tester) async {
        await _open(tester, _a2View(), size: const Size(1200, 400));
        expect(tester.takeException(), isNull);
        final rect = tester.getRect(_sheet);
        expect(rect.top, 16);
        expect(rect.height, 400 - 32, reason: 'content taller than the window');
        expect(rect.width, 620);

        final box = tester.widget<DecoratedBox>(_sheet);
        final d = box.decoration as BoxDecoration;
        expect(d.color, OmColors.surface2);
        expect(d.borderRadius, BorderRadius.circular(10));
        expect(_borderColor(d), OmColors.line2);

        // Narrow window: 16 px each side.
        await _open(tester, _a1View(), size: const Size(500, 2400));
        expect(tester.getSize(_sheet).width, 500 - 32);
      },
    );

    testWidgets('a held numpad Enter key on back up now starts one action', (
      tester,
    ) async {
      final h = await _open(tester, _a1View());
      await _tabTo(tester, find.byKey(backupsNowKey));
      const key = LogicalKeyboardKey.numpadEnter;
      await tester.sendKeyDownEvent(key);
      await tester.pump();
      for (var i = 0; i < 3; i++) {
        await tester.sendKeyRepeatEvent(key);
        await tester.pump();
      }
      await tester.sendKeyUpEvent(key);
      await _frames(tester);
      expect(_backUpNowCalls(h), 1);
    });
  });

  // ------------------------------------------------------------------
  // Review round 1: the card's counts, its run progress and its failure
  // lines, pinned per branch
  // ------------------------------------------------------------------
  group('card counts and lines', () {
    /// A destination view with an explicit [status], for rows that finished
    /// in a way [_dest]'s shortcuts cannot draw.
    DestinationView run(
      String id, {
      BackupStatus? status,
      DestinationFailure? failure,
      bool inProgress = false,
    }) => DestinationView(
      id: id,
      place: FolderPlace('/Volumes/$id/backups'),
      schedule: const BackupScheduleDaily(BackupWallTime(3, 0)),
      onlyWhenChanged: true,
      keep: 30,
      status: status,
      failure: failure,
      inProgress: inProgress,
    );

    VaultBackupsView backingUp(
      List<DestinationView> rows, {
      DateTime? startedAt,
      VaultRef vault = _journal,
    }) => VaultBackupsView(
      vault: vault,
      card: BackupCardView(
        state: BackupCardState.backingUp,
        // The controller counts every row with a past success: all but one
        // here, which is not the number done in this run.
        backedUp: rows.length - 1,
        total: rows.length,
        startedAt: startedAt,
      ),
      desktop: rows,
    );

    testWidgets(
      'the backing up card counts the destinations that finished since the start',
      (tester) async {
        // 14:20 is the start. Each of the three finished rows shows only one
        // of the three times the count may read; a row still running never
        // counts, and a row finished before the start does not either.
        await _open(
          tester,
          backingUp([
            run('d-attempt', status: BackupStatus(lastAttemptAt: _at(14, 21))),
            run('d-success', status: BackupStatus(lastSuccessAt: _at(14, 20))),
            run(
              'd-failure',
              failure: DestinationFailure(
                code: 'backup_failed',
                at: _at(14, 22),
              ),
            ),
            run(
              'd-before',
              status: BackupStatus(
                lastAttemptAt: DateTime(2026, 11, 28, 14, 19, 59),
                lastSuccessAt: DateTime(2026, 11, 28, 14, 19, 59),
              ),
            ),
            run(
              'd-running',
              inProgress: true,
              status: BackupStatus(lastSuccessAt: _at(14, 25)),
            ),
          ], startedAt: _at(14, 20)),
        );
        expect(_exact(_card, 'backing up to 5 destinations…'), findsOneWidget);
        expect(
          _exact(_card, 'started 14:20 · 3 of 5 done'),
          findsOneWidget,
          reason: 'not backedUp (4), not the rows listed (5)',
        );
      },
    );

    testWidgets('a run that has just started reads none of the rows done', (
      tester,
    ) async {
      await _open(
        tester,
        backingUp([
          for (final id in ['d-a', 'd-b', 'd-c'])
            run(
              id,
              inProgress: true,
              status: BackupStatus(lastSuccessAt: _at(3)),
            ),
        ], startedAt: _at(14, 20)),
      );
      expect(_exact(_card, 'started 14:20 · 0 of 3 done'), findsOneWidget);
    });

    testWidgets(
      'the start of a run the card is not told of is the sheet press and clears when the run ends',
      (tester) async {
        final h = await _open(tester, _a1View());
        final hold = h.backups!.holdBackUpNow();
        await _tap(tester, find.byKey(backupsNowKey));
        expect(_backUpNowCalls(h), 1);

        // The view reports the run without a start: the press's time is it.
        final rows = [
          run('d-a', status: BackupStatus(lastSuccessAt: _at(14, 20))),
          run('d-b', inProgress: true),
          run('d-c', inProgress: true),
        ];
        h.backups!.setView(backingUp(rows));
        await _frames(tester);
        expect(_exact(_card, 'started 14:20 · 1 of 3 done'), findsOneWidget);

        // The run ends; the press's start is forgotten.
        hold.complete();
        await _frames(tester);
        h.backups!.setView(_a1View());
        await _frames(tester);
        expect(_exact(_card, 'backed up today at 12:00'), findsOneWidget);

        // Another run (scheduled, elsewhere) with no start: no stale time.
        h.backups!.setView(backingUp(rows));
        await _frames(tester);
        expect(_exact(_card, 'backing up to 3 destinations…'), findsOneWidget);
        expect(_flat(tester, _card), isNot(contains('started')));
        expect(_flat(tester, _card), isNot(contains('done')));
      },
    );

    testWidgets('the start the view gives wins over the sheet press', (
      tester,
    ) async {
      final h = await _open(tester, _a1View());
      final hold = h.backups!.holdBackUpNow();
      await _tap(tester, find.byKey(backupsNowKey));
      h.backups!.setView(
        backingUp([
          run('d-a', status: BackupStatus(lastSuccessAt: _at(14, 10))),
          run('d-b', inProgress: true),
          run('d-c', inProgress: true),
        ], startedAt: _at(14, 5)),
      );
      await _frames(tester);
      expect(_exact(_card, 'started 14:05 · 1 of 3 done'), findsOneWidget);
      hold.complete();
      await _frames(tester);
    });

    testWidgets(
      'a never backed up card names the earliest first run of every destination in any order',
      (tester) async {
        DestinationView desktop(String id, DateTime? next) =>
            _dest(id, FolderPlace('/Volumes/$id/backups'), next: next);
        DestinationView server(String id, DateTime? next) =>
            _dest(id, _nasPlace('/mnt/$id', id: 'loc_$id'), next: next);

        VaultBackupsView hosted(
          List<DestinationView> onServer,
          List<DestinationView> onComputer,
        ) => VaultBackupsView(
          vault: _work,
          card: BackupCardView(
            state: BackupCardState.neverBackedUp,
            total: onServer.length + onComputer.length,
          ),
          server: ServerGroupView(
            serverName: 'nas',
            state: ServerGroupState.listed,
            destinations: onServer,
            locations: const [
              HostedBackupLocation(id: 'loc_a', path: '/mnt/a'),
            ],
          ),
          desktop: onComputer,
        );

        final tomorrow = DateTime(2026, 11, 29, 3);
        // The earliest run is on the server, then on this computer.
        for (final view in [
          hosted(
            [server('a', _at(15))],
            [desktop('b', _at(16)), desktop('c', tomorrow)],
          ),
          hosted(
            [server('a', tomorrow)],
            [desktop('b', _at(16)), desktop('c', _at(15))],
          ),
          hosted(
            [server('a', _at(16))],
            [desktop('b', tomorrow), desktop('c', _at(15))],
          ),
        ]) {
          await _open(tester, view);
          expect(
            _exact(
              _card,
              '3 destinations added; the first run is today at 15:00',
            ),
            findsOneWidget,
          );
        }

        // No destination knows its next run: the count alone.
        await _open(
          tester,
          hosted([server('a', null)], [desktop('b', null), desktop('c', null)]),
        );
        expect(_exact(_card, '3 destinations added'), findsOneWidget);
      },
    );

    testWidgets('a server destination that never ran is named as not run yet', (
      tester,
    ) async {
      final ok = _dest('default', _nasPlace('/backups'), success: _at(4));
      final google = _dest('d-google', _googlePlace(), success: _at(12));
      // A server row always has a status: a never-run one has none of its
      // fields set.
      final never = _dest(
        'srv-archive',
        _nasPlace('/mnt/archive', id: 'loc_0a1b2c3d4e5f6a7b'),
        status: const BackupStatus(),
      );
      VaultBackupsView view(
        List<DestinationView> onServer, {
        required int backedUp,
      }) => VaultBackupsView(
        vault: _work,
        card: BackupCardView(
          state: BackupCardState.success,
          newestSuccessAt: _at(12),
          newestSuccessPlace: google.place,
          backedUp: backedUp,
          total: onServer.length + 1,
        ),
        server: ServerGroupView(
          serverName: 'nas',
          state: ServerGroupState.listed,
          destinations: onServer,
          locations: const [
            HostedBackupLocation(id: 'loc_a', path: '/backups'),
          ],
        ),
        desktop: [google],
      );

      await _open(tester, view([ok, never], backedUp: 2));
      expect(_exact(_card, '2 of 3 destinations backed up'), findsOneWidget);
      expect(
        _exact(_card, "nas · /mnt/archive hasn't run yet"),
        findsOneWidget,
      );

      // Two server rows never ran: the count, plural.
      final never2 = _dest(
        'srv-b',
        _nasPlace('/mnt/b', id: 'loc_b'),
        status: const BackupStatus(),
      );
      await _open(tester, view([never, never2], backedUp: 1));
      expect(_exact(_card, '1 of 3 destinations backed up'), findsOneWidget);
      expect(_exact(_card, "2 destinations haven't run yet"), findsOneWidget);
    });

    testWidgets(
      'rows that are waiting or failed are not counted as not run yet',
      (tester) async {
        final google = _dest('d-google', _googlePlace(), success: _at(12));
        final waiting = _dest(
          'd-waiting',
          const FolderPlace('/Volumes/waiting'),
          waiting: DestinationWaiting.serverUnreachable,
        );
        final failed = _dest(
          'd-failed',
          const FolderPlace('/Volumes/failed'),
          failure: _failedAt(_at(9)),
        );
        await _open(
          tester,
          VaultBackupsView(
            vault: _journal,
            card: BackupCardView(
              state: BackupCardState.success,
              newestSuccessAt: _at(12),
              newestSuccessPlace: google.place,
              backedUp: 1,
              total: 3,
            ),
            desktop: [google, waiting, failed],
          ),
        );
        expect(_exact(_card, '1 of 3 destinations backed up'), findsOneWidget);
        final card = _flat(tester, _card);
        expect(card, isNot(contains('run yet')));
        expect(card, isNot(contains('hasn')));
      },
    );

    testWidgets(
      'one location missing destination among several reads its summary and never failed',
      (tester) async {
        final missing = _dest(
          'default',
          _nasPlace('/mnt/old-disk'),
          success: DateTime(2026, 11, 27, 3),
          // The controller builds this failure without a time (D25).
          failure: const DestinationFailure(
            code: 'backup_location_missing',
            message: "nas can't find its backup location /mnt/old-disk",
          ),
        );
        final google = _dest('d-google', _googlePlace(), success: _at(12));
        final icloud = _dest('d-icloud', _icloudPlace(), success: _at(3));
        await _open(
          tester,
          VaultBackupsView(
            vault: _work,
            card: BackupCardView(
              state: BackupCardState.failed,
              newestSuccessAt: _at(12),
              newestSuccessPlace: google.place,
              backedUp: 2,
              total: 3,
              failed: [missing],
            ),
            server: ServerGroupView(
              serverName: 'nas',
              state: ServerGroupState.listed,
              destinations: [missing],
              locations: const [
                HostedBackupLocation(
                  id: 'loc_b7e41f09c2d8a613',
                  path: '/mnt/old-disk',
                ),
              ],
            ),
            desktop: [google, icloud],
          ),
        );
        expect(_exact(_card, '2 of 3 destinations backed up'), findsOneWidget);
        expect(
          _exact(
            _card,
            'nas · /mnt/old-disk backup location missing · newest backup today at 12:00 in Google Drive',
          ),
          findsOneWidget,
        );
        expect(_flat(tester, _card), isNot(contains('failed')));
      },
    );

    testWidgets(
      'one failure without a time among several reads its label failed',
      (tester) async {
        final google = _dest(
          'd-google',
          _googlePlace(),
          failure: const DestinationFailure(code: 'backup_failed'),
        );
        final icloud = _dest('d-icloud', _icloudPlace(), success: _at(12));
        final folder = _dest(
          'd-archive',
          const FolderPlace('/Volumes/archive/backups'),
          success: _at(3),
        );
        await _open(
          tester,
          VaultBackupsView(
            vault: _journal,
            card: BackupCardView(
              state: BackupCardState.failed,
              newestSuccessAt: _at(12),
              newestSuccessPlace: icloud.place,
              backedUp: 2,
              total: 3,
              failed: [google],
            ),
            desktop: [google, icloud, folder],
          ),
        );
        expect(_exact(_card, '2 of 3 destinations backed up'), findsOneWidget);
        expect(
          _exact(
            _card,
            'Google Drive failed · newest backup today at 12:00 in iCloud Drive',
          ),
          findsOneWidget,
        );
      },
    );

    testWidgets(
      'the eyebrow of a hosted vault gone from its server names the saved server',
      (tester) async {
        await _open(
          tester,
          VaultBackupsView(vault: _work, card: _a2View().card),
        );
        expect(_exact(_sheet, 'BACKUPS · WORK · NAS'), findsOneWidget);
      },
    );
  });
}
