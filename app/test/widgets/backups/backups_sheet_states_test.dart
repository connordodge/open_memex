// WI #213 (U1a, Spec #197 R42, R45, R46, R5; rulings D18, D29 Q4, P7; design
// pack 213, boards A2 · 2-4, A4 · 2, A5 · 2): the "on <server>" group's
// states and the limit of 8 destinations of a kind.
//
// - offline (A2 · 2): the card's "back up now" disabled with "nas isn't
//   answering" beside it, "as of 08:55" in the ON NAS header in place of its
//   add button, server rows without a menu;
// - nothing known yet (R42, no board; lead ruling: #315's "can't reach nas");
// - not configured (A2 · 3): how to add --backup-dir; desktop still works;
// - too old (A2 · 4): the read-only #315 server status and the update strip;
// - vault gone from its server: no "on nas" group, back up now enabled;
// - at 8 of a kind the group's add button is disabled (A5 · 2, A4 · 2).
//
// Same conventions as `backups_sheet_test.dart`: A0's `pumpBackupsSheet`
// over a `FakeBackupsController`, rows and pages found only by A0's Keys,
// local DateTimes with the zone seam on this machine's offset, Sketch copy.
import 'dart:convert';

import 'package:flutter/rendering.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:lucide_icons_flutter/lucide_icons.dart';
import 'package:material_ui/material_ui.dart';
import 'package:open_memex_app/src/state/backup_controller.dart';
import 'package:open_memex_app/src/state/backup_models.dart';
import 'package:open_memex_app/src/state/backup_schedule.dart';
import 'package:open_memex_app/src/state/vault_open_hosted.dart'
    show hostedUnreachableMessage;
import 'package:open_memex_app/src/state/vault_ref.dart';
import 'package:open_memex_app/src/theme/colors.dart';
import 'package:open_memex_app/src/widgets/backups/add_destination_page.dart';
import 'package:open_memex_app/src/widgets/backups/backup_keys.dart';

import '../../support/backup_harness.dart';
import '../../support/fake_clock.dart';
import '../../support/font_fetch_hold.dart';

// ------------------------------------------------------------------ fixtures

const _journal = LocalVaultRef('/vaults/journal');
const _work = HostedVaultRef('srv-1', 'work');

/// The boards' "now": saturday 28 nov 2026, 14:20 local.
final _now = DateTime(2026, 11, 28, 14, 20);

DateTime _at(int h, [int m = 0]) => DateTime(2026, 11, 28, h, m);

Duration _machineOffset(DateTime t) => t.toLocal().timeZoneOffset;

final _prefs = <String, Object>{
  'memex.vault_servers': [
    jsonEncode({
      'id': 'srv-1',
      'name': 'nas',
      'url': 'https://nas.example.com',
    }),
  ],
};

const _tall = Size(1200, 2400);

const _nasIsntAnswering = "nas isn't answering";

const _command =
    'memex serve --root /volume1/memex --backup-dir /volume2/backups';

CloudPlace _googlePlace() => CloudPlace(
  provider: BackupProvider.googleDrive,
  account: 'connor@example.com',
  path: '/vaults/cloud/GoogleDrive-connor@example.com/My Drive/Open Memex Backups',
);

ServerPlace _nasPlace(String locationPath, String id) =>
    ServerPlace(serverName: 'nas', locationId: id, locationPath: locationPath);

DestinationView _dest(
  String id,
  BackupPlace place, {
  DateTime? success,
  int? bytes,
  DestinationFailure? failure,
  DestinationWaiting? waiting,
  DateTime? dueSince,
  DateTime? next,
  DateTime? asOf,
}) => DestinationView(
  id: id,
  place: place,
  schedule: const BackupScheduleEveryHours(6),
  onlyWhenChanged: true,
  keep: 14,
  status: success == null && failure == null
      ? null
      : BackupStatus(
          lastAttemptAt: failure?.at ?? success,
          lastSuccessAt: success,
          lastResult: failure?.code ?? 'created',
          lastFileCreatedAt: success,
          lastBytes: bytes,
        ),
  failure: failure,
  waiting: waiting,
  dueSince: dueSince,
  nextRunAt: next,
  asOf: asOf,
);

DestinationView _google({DestinationWaiting? waiting}) => _dest(
  'd-google',
  _googlePlace(),
  success: _at(12),
  bytes: 18600000,
  waiting: waiting,
  dueSince: waiting == null ? null : _at(9),
  next: waiting == null ? _at(18) : null,
);

BackupCardView _okCard(int total) => BackupCardView(
  state: BackupCardState.success,
  newestSuccessAt: _at(12),
  newestSuccessPlace: _googlePlace(),
  newestBytes: 18600000,
  backedUp: total,
  total: total,
);

/// Board A2 · 2: nas doesn't answer; its last-known status is from 08:55.
VaultBackupsView _offlineView() {
  final asOf = _at(8, 55);
  return VaultBackupsView(
    vault: _work,
    card: _okCard(3),
    server: ServerGroupView(
      serverName: 'nas',
      state: ServerGroupState.offline,
      asOf: asOf,
      destinations: [
        _dest(
          'default',
          _nasPlace('/backups', 'loc_b7e41f09c2d8a613'),
          success: _at(4),
          asOf: asOf,
        ),
        _dest(
          'srv-archive',
          _nasPlace('/mnt/archive', 'loc_0a1b2c3d4e5f6a7b'),
          failure: DestinationFailure(
            code: 'backup_destination_unavailable',
            at: _at(8),
          ),
          asOf: asOf,
        ),
      ],
    ),
    desktop: [_google(waiting: DestinationWaiting.serverUnreachable)],
    backUpNowDisabledReason: _nasIsntAnswering,
  );
}

/// R42: nas doesn't answer and the app has nothing from it yet.
VaultBackupsView _nothingKnownView() => VaultBackupsView(
  vault: _work,
  card: _okCard(1),
  server: const ServerGroupView(
    serverName: 'nas',
    state: ServerGroupState.nothingKnownYet,
  ),
  desktop: [_google(waiting: DestinationWaiting.serverUnreachable)],
  backUpNowDisabledReason: _nasIsntAnswering,
);

/// Board A2 · 3: nas runs without --backup-dir.
VaultBackupsView _notConfiguredView() => VaultBackupsView(
  vault: _work,
  card: _okCard(1),
  server: const ServerGroupView(
    serverName: 'nas',
    state: ServerGroupState.notConfigured,
  ),
  desktop: [_google()],
);

/// Board A2 · 4: nas predates the destinations API; #315's status read.
VaultBackupsView _tooOldView() => VaultBackupsView(
  vault: _work,
  card: _okCard(2),
  server: ServerGroupView(
    serverName: 'nas',
    state: ServerGroupState.tooOld,
    legacyStatus: BackupStatus(
      lastAttemptAt: _at(4),
      lastSuccessAt: _at(4),
      lastResult: 'created',
      lastFileCreatedAt: _at(4),
      lastBytes: 18500000,
      enabled: true,
      keep: 30,
    ),
  ),
  desktop: [_google()],
);

/// The hosted vault is gone from its server: no "on nas" group.
VaultBackupsView _vaultGoneView() =>
    VaultBackupsView(vault: _work, card: _okCard(1), desktop: [_google()]);

/// [count] desktop destinations (folders), for the limit.
List<DestinationView> _folders(int count) => [
  for (var i = 0; i < count; i++)
    _dest(
      'd-$i',
      FolderPlace('/Volumes/disk-$i/backups'),
      success: _at(12),
      bytes: 1000,
    ),
];

/// [count] server destinations, for the limit.
List<DestinationView> _servers(int count) => [
  for (var i = 0; i < count; i++)
    _dest(
      's-$i',
      _nasPlace('/mnt/disk-$i', 'loc_${'$i'.padLeft(16, '0')}'),
      success: _at(4),
    ),
];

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

Future<void> _frames(WidgetTester tester) async {
  await tester.pump();
  await tester.pump(const Duration(milliseconds: 200));
  await tester.pump();
}

final _sheet = find.byKey(backupsSheetKey);
final _card = find.byKey(backupsCardKey);
final _serverGroup = find.byKey(backupsServerGroupKey);
final _desktopGroup = find.byKey(backupsDesktopGroupKey);
final _serverState = find.byKey(backupsServerStateKey);
final _addServer = find.byKey(backupsAddServerKey);
final _addDesktop = find.byKey(backupsAddDesktopKey);
final _now0 = find.byKey(backupsNowKey);

String _norm(String s) =>
    s.replaceAll(' ', ' ').replaceAll(RegExp(r'\s+'), ' ').trim();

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

BackupSheetRoute _route(BackupHarness h) => h.read(backupSheetRouteProvider);

int _backUpNowCalls(BackupHarness h) => h.backups!.callsTo('backUpNow').length;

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

/// The colour [text] is drawn in under [of].
Color? _textColor(WidgetTester tester, Finder of, String text) {
  final f = _exact(of, text);
  expect(f, findsOneWidget, reason: '"$text" under $of');
  final span = tester.widget<RichText>(f).text;
  Color? color = span.style?.color;
  if (span is TextSpan) {
    span.visitChildren((child) {
      color = child.style?.color ?? color;
      return true;
    });
  }
  return color;
}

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

/// The desktop group's rows and add button still work (R45: "desktop
/// destinations still work").
Future<void> _expectDesktopWorks(WidgetTester tester, BackupHarness h) async {
  expect(
    find.descendant(of: _desktopGroup, matching: _row('d-google')),
    findsOneWidget,
  );
  expect(_flat(tester, _desktopGroup), contains('ON THIS COMPUTER · 1'));
  await _tap(tester, _addDesktop);
  expect(_route(h), const BackupSheetAdd(DestinationKind.desktop));
  expect(
    tester.widget<AddDestinationPage>(find.byType(AddDestinationPage)).kind,
    DestinationKind.desktop,
  );
}

void main() {
  holdFontFetches();

  // ------------------------------------------------------------------
  // AC5. Offline: board A2 · 2 (R42, D29 Q4)
  // ------------------------------------------------------------------
  group('AC5 offline', () {
    testWidgets(
      'offline disables back up now with nas isnt answering and shows as of in the on nas header',
      (tester) async {
        final h = await _open(tester, _offlineView());

        // The card waits for nas.
        expect(_exact(_card, 'waiting for nas to answer'), findsOneWidget);
        expect(
          _exact(
            _card,
            'nas keeps its own backups going; the one for this computer runs once as soon as nas answers. last heard from nas at 08:55.',
          ),
          findsOneWidget,
        );
        expect(
          _borderColor(_cardDecoration(tester)),
          OmColors.warn.withAlpha(69),
        );

        // "back up now" disabled, the reason beside it.
        final reason = find.byKey(backupsNowReasonKey);
        expect(find.descendant(of: _card, matching: reason), findsOneWidget);
        expect(_flat(tester, reason), _nasIsntAnswering);
        final reasonRect = tester.getRect(reason);
        final button = tester.getRect(_now0);
        expect(
          reasonRect.right,
          lessThanOrEqualTo(button.left + 0.5),
          reason: 'the reason sits to the left of the button',
        );
        expect(
          reasonRect.center.dy,
          closeTo(button.center.dy, button.height / 2),
          reason: 'beside it, on its line',
        );
        final handle = tester.ensureSemantics();
        await tester.pump();
        expect(
          _labelled(tester, _now0, 'back up now'),
          isSemantics(isButton: true, hasEnabledState: true, isEnabled: false),
        );
        handle.dispose();
        await tester.tap(_now0, warnIfMissed: false);
        await _frames(tester);
        expect(_backUpNowCalls(h), 0);

        // The ON NAS header: "as of 08:55" in place of its add button.
        final asOf = find.byKey(backupsServerAsOfKey);
        expect(
          find.descendant(of: _serverGroup, matching: asOf),
          findsOneWidget,
        );
        expect(_flat(tester, asOf), 'as of 08:55');
        expect(_addServer, findsNothing);
        expect(_flat(tester, _serverGroup), contains('ON NAS · 2'));

        // Server rows keep their last-known status, with no menu.
        for (final id in ['default', 'srv-archive']) {
          expect(
            find.descendant(of: _serverGroup, matching: _row(id)),
            findsOneWidget,
            reason: id,
          );
          expect(find.byKey(backupDestinationMenuKey(id)), findsNothing);
        }

        // "on this computer" keeps its add button.
        expect(
          find.descendant(of: _desktopGroup, matching: _addDesktop),
          findsOneWidget,
        );
      },
    );

    testWidgets(
      'a disabled back up now ignores Enter and Space while nas is away',
      (tester) async {
        final h = await _open(tester, _offlineView());
        expect(
          find.descendant(of: _card, matching: find.byKey(backupsNowReasonKey)),
          findsOneWidget,
        );
        // A disabled control stays reachable with Tab; Enter does nothing.
        await _tabTo(tester, _now0);
        await tester.sendKeyEvent(LogicalKeyboardKey.enter);
        await _frames(tester);
        await tester.sendKeyEvent(LogicalKeyboardKey.space);
        await _frames(tester);
        expect(_backUpNowCalls(h), 0);
        expect(_sheet, findsOneWidget);
      },
    );
  });

  // ------------------------------------------------------------------
  // AC6. Nothing known yet (R42; lead ruling: #315's can't-reach state)
  // ------------------------------------------------------------------
  group('AC6 nothing known yet', () {
    testWidgets('nothing known yet shows the cant reach nas state', (
      tester,
    ) async {
      await _open(tester, _nothingKnownView());
      expect(
        find.descendant(of: _serverGroup, matching: _serverState),
        findsOneWidget,
      );
      final state = _flat(tester, _serverState);
      expect(state, contains(hostedUnreachableMessage('nas')));
      expect(state, contains("can't reach nas"));
      expect(state, contains('its backups show as soon as nas answers.'));
      expect(_addServer, findsNothing);
      // No server rows: nothing is known.
      expect(
        find.descendant(
          of: _serverGroup,
          matching: find.byWidgetPredicate(
            (w) =>
                w.key is ValueKey<String> &&
                (w.key! as ValueKey<String>).value.startsWith('backups-row-'),
          ),
        ),
        findsNothing,
      );
      // The card's back up now waits for nas too.
      expect(_flat(tester, find.byKey(backupsNowReasonKey)), _nasIsntAnswering);
      // Desktop rows still show.
      expect(
        find.descendant(of: _desktopGroup, matching: _row('d-google')),
        findsOneWidget,
      );
    });
  });

  // ------------------------------------------------------------------
  // AC7. Not configured: board A2 · 3 (R45)
  // ------------------------------------------------------------------
  group('AC7 not configured', () {
    testWidgets(
      'not configured shows how to add --backup-dir and desktop destinations still work',
      (tester) async {
        final h = await _open(tester, _notConfiguredView());
        expect(_flat(tester, _serverGroup), contains('ON NAS · 0'));
        expect(_addServer, findsNothing);
        expect(
          find.descendant(of: _serverGroup, matching: _serverState),
          findsOneWidget,
        );
        final state = _flat(tester, _serverState);
        expect(
          state,
          contains(
            "nas wasn't started with a backup folder, so it can't keep backups of work on its own disks. add --backup-dir to memex serve on nas, once for each folder, and restart it:",
          ),
        );
        expect(_exact(_serverState, _command), findsOneWidget);
        expect(
          state,
          contains(
            'backups on this computer work without it. full guide: docs/backups.md',
          ),
        );

        // The card is the ok state of the one desktop destination.
        expect(_exact(_card, 'backed up today at 12:00'), findsOneWidget);
        expect(
          _exact(_card, '1 destination · Google Drive · 18.6 MB'),
          findsOneWidget,
        );
        await _tap(tester, _now0);
        expect(_backUpNowCalls(h), 1, reason: 'back up now still works');

        await _expectDesktopWorks(tester, h);
      },
    );

    testWidgets('not configured copies the memex serve command', (
      tester,
    ) async {
      final copied = <String>[];
      tester.binding.defaultBinaryMessenger.setMockMethodCallHandler(
        SystemChannels.platform,
        (call) async {
          if (call.method == 'Clipboard.setData') {
            final args = call.arguments as Map<Object?, Object?>;
            copied.add(args['text']! as String);
          }
          return null;
        },
      );
      addTearDown(
        () => tester.binding.defaultBinaryMessenger.setMockMethodCallHandler(
          SystemChannels.platform,
          null,
        ),
      );
      await _open(tester, _notConfiguredView());
      final copy = find.descendant(
        of: _serverState,
        matching: find.byWidgetPredicate(
          (w) => w is Icon && w.icon == LucideIcons.copy,
        ),
      );
      expect(copy, findsOneWidget);
      await _tap(tester, copy);
      expect(copied, [_command]);
    });
  });

  // ------------------------------------------------------------------
  // AC8. Too old: board A2 · 4 (R46, P7)
  // ------------------------------------------------------------------
  group('AC8 too old', () {
    testWidgets(
      'too old shows the read only server status and the update memex strip',
      (tester) async {
        final h = await _open(tester, _tooOldView());
        final group = _flat(tester, _serverGroup);
        expect(group, contains('ON NAS · 1'));
        expect(group, contains('READ-ONLY'));
        expect(_addServer, findsNothing);
        expect(
          find.descendant(of: _serverGroup, matching: _serverState),
          findsOneWidget,
        );
        final state = _flat(tester, _serverState);
        expect(state, contains('set on nas with --backup-dir'));
        expect(state, contains('today at 04:00'));
        expect(state, contains('once a day when work changed · keep 30'));
        expect(
          state,
          contains(
            'update memex on nas to choose its backup folders and schedules here.',
          ),
        );
        // Read-only: no menu anywhere in the server group.
        expect(
          find.descendant(
            of: _serverGroup,
            matching: find.byWidgetPredicate(
              (w) =>
                  w.key is ValueKey<String> &&
                  (w.key! as ValueKey<String>).value.endsWith('-menu'),
            ),
          ),
          findsNothing,
        );

        // P7: the card's back up now is the vault-wide action.
        await _tap(tester, _now0);
        expect(h.backups!.callsTo('backUpNow').map((c) => c.vault), [_work]);

        await _expectDesktopWorks(tester, h);
      },
    );
  });

  // ------------------------------------------------------------------
  // Variants no board draws, pinned so a flipped branch fails
  // ------------------------------------------------------------------
  group('state variants', () {
    testWidgets(
      'too old with nothing recorded reads no backup yet and the default keep without a check glyph',
      (tester) async {
        final withStatus = _tooOldView();
        await _open(tester, withStatus);
        expect(
          find.descendant(
            of: _serverState,
            matching: find.byIcon(LucideIcons.check),
          ),
          findsOneWidget,
          reason: 'a last success shows its check',
        );

        await _open(
          tester,
          VaultBackupsView(
            vault: _work,
            card: _okCard(1),
            server: const ServerGroupView(
              serverName: 'nas',
              state: ServerGroupState.tooOld,
            ),
            desktop: [_google()],
          ),
        );
        final state = _flat(tester, _serverState);
        expect(state, contains('no backup yet'));
        expect(state, contains('once a day when work changed · keep 30'));
        expect(
          find.descendant(
            of: _serverState,
            matching: find.byIcon(LucideIcons.check),
          ),
          findsNothing,
        );
        expect(
          state,
          contains(
            'update memex on nas to choose its backup folders and schedules here.',
          ),
        );
      },
    );

    testWidgets(
      'a short card title keeps the disabled button and its reason on the title line',
      (tester) async {
        // The test font is one em per glyph, so only a short title and a
        // short reason fit on one line of the 570 px card.
        await _open(
          tester,
          VaultBackupsView(
            vault: _journal,
            card: const BackupCardView(
              state: BackupCardState.neverBackedUp,
              total: 1,
            ),
            desktop: [_dest('d-google', _googlePlace())],
            backUpNowDisabledReason: 'wait',
          ),
        );
        final title = tester.getRect(_exact(_card, 'no backup yet'));
        final reason = tester.getRect(find.byKey(backupsNowReasonKey));
        final button = tester.getRect(_now0);
        expect(button.left, greaterThan(title.right), reason: 'one row');
        expect(button.top, lessThan(title.bottom), reason: 'one row');
        expect(reason.right, lessThanOrEqualTo(button.left));
        expect(reason.left, greaterThan(title.right));
        expect(
          tester.getRect(_card).right - button.right,
          closeTo(17, 1),
          reason: 'the button sits at the card right edge, inside its padding',
        );
        expect(_flat(tester, find.byKey(backupsNowReasonKey)), 'wait');
      },
    );

    testWidgets('too old keeps the keep count the server reports', (
      tester,
    ) async {
      await _open(
        tester,
        VaultBackupsView(
          vault: _work,
          card: _okCard(1),
          server: ServerGroupView(
            serverName: 'nas',
            state: ServerGroupState.tooOld,
            legacyStatus: BackupStatus(
              lastAttemptAt: _at(4),
              lastSuccessAt: _at(4),
              lastResult: 'created',
              lastFileCreatedAt: _at(4),
              enabled: true,
              keep: 7,
            ),
          ),
          desktop: [_google()],
        ),
      );
      expect(
        _flat(tester, _serverState),
        contains('once a day when work changed · keep 7'),
      );
    });

    testWidgets(
      'the waiting card falls back to nas isnt answering and counts the desktop destinations in its text',
      (tester) async {
        ServerGroupView offline(ServerGroupState state, {DateTime? asOf}) =>
            ServerGroupView(serverName: 'nas', state: state, asOf: asOf);

        // No reason from the view: the card words it itself, and a card
        // that waits never lets "back up now" run.
        final h = await _open(
          tester,
          VaultBackupsView(
            vault: _work,
            card: _okCard(1),
            server: offline(ServerGroupState.offline, asOf: _at(8, 55)),
            desktop: [_google()],
          ),
        );
        expect(
          _flat(tester, find.byKey(backupsNowReasonKey)),
          _nasIsntAnswering,
        );
        await tester.tap(_now0, warnIfMissed: false);
        await _frames(tester);
        expect(_backUpNowCalls(h), 0);
        expect(
          _exact(
            _card,
            'nas keeps its own backups going; the one for this computer runs once as soon as nas answers. last heard from nas at 08:55.',
          ),
          findsOneWidget,
        );

        // No desktop destination: nothing runs here once nas answers.
        await _open(
          tester,
          VaultBackupsView(
            vault: _work,
            card: _okCard(0),
            server: offline(ServerGroupState.offline, asOf: _at(8, 55)),
          ),
        );
        expect(
          _exact(
            _card,
            'nas keeps its own backups going. last heard from nas at 08:55.',
          ),
          findsOneWidget,
        );

        // Several desktop destinations, nothing heard yet.
        await _open(
          tester,
          VaultBackupsView(
            vault: _work,
            card: _okCard(2),
            server: offline(ServerGroupState.nothingKnownYet),
            desktop: _folders(2),
          ),
        );
        expect(
          _exact(
            _card,
            'nas keeps its own backups going; the ones for this computer run once as soon as nas answers.',
          ),
          findsOneWidget,
        );
        expect(
          _flat(tester, find.byKey(backupsNowReasonKey)),
          _nasIsntAnswering,
        );
      },
    );
  });

  // ------------------------------------------------------------------
  // The card's six looks (board A5 · 1) and the group header's parts
  // ------------------------------------------------------------------
  group('card looks', () {
    testWidgets(
      'each card state draws its badge, border and button in the board colours',
      (tester) async {
        final failedGoogle = _dest(
          'd-google',
          _googlePlace(),
          failure: DestinationFailure(code: 'backup_failed', at: _at(9)),
        );
        final fresh = _dest('d-google', _googlePlace());
        final cases =
            <
              (
                String,
                VaultBackupsView,
                Color border,
                Color badge,
                IconData icon,
                Color iconColor,
                Color fill,
                Color text,
              )
            >[
              (
                'success',
                VaultBackupsView(
                  vault: _journal,
                  card: _okCard(1),
                  desktop: [_google()],
                ),
                OmColors.line2,
                OmColors.successBg,
                LucideIcons.check,
                OmColors.accent,
                OmColors.accent,
                OmColors.accentFg,
              ),
              (
                'never',
                VaultBackupsView(
                  vault: _journal,
                  card: const BackupCardView(
                    state: BackupCardState.neverBackedUp,
                    total: 1,
                  ),
                  desktop: [fresh],
                ),
                OmColors.line2,
                OmColors.surface4,
                LucideIcons.archive,
                OmColors.fg1,
                OmColors.accent,
                OmColors.accentFg,
              ),
              (
                'backing up',
                VaultBackupsView(
                  vault: _journal,
                  card: const BackupCardView(
                    state: BackupCardState.backingUp,
                    total: 3,
                  ),
                  desktop: _folders(3),
                ),
                OmColors.line2,
                OmColors.infoBg,
                LucideIcons.loaderCircle,
                OmColors.info,
                OmColors.accentDeep,
                OmColors.fg0,
              ),
              (
                'failed',
                VaultBackupsView(
                  vault: _journal,
                  card: BackupCardView(
                    state: BackupCardState.failed,
                    total: 1,
                    failed: [failedGoogle],
                  ),
                  desktop: [failedGoogle],
                ),
                OmColors.dangerLine,
                OmColors.dangerBg,
                LucideIcons.triangleAlert,
                OmColors.danger,
                OmColors.accent,
                OmColors.accentFg,
              ),
              (
                'waiting',
                _offlineView(),
                OmColors.warn.withAlpha(69),
                OmColors.warnBg,
                LucideIcons.hourglass,
                OmColors.warn,
                OmColors.surface4,
                OmColors.fg2,
              ),
              (
                'empty',
                VaultBackupsView(vault: _journal),
                OmColors.line2,
                OmColors.surface4,
                LucideIcons.archive,
                OmColors.fg1,
                OmColors.accent,
                OmColors.accentFg,
              ),
            ];
        for (final c in cases) {
          final (name, view, border, badge, icon, iconColor, fill, text) = c;
          await _open(tester, view);
          expect(_borderColor(_cardDecoration(tester)), border, reason: name);

          final badgeBox = find.descendant(
            of: _card,
            matching: find.byWidgetPredicate(
              (w) =>
                  w is Container &&
                  w.decoration is BoxDecoration &&
                  (w.decoration! as BoxDecoration).shape == BoxShape.circle,
            ),
          );
          expect(badgeBox, findsOneWidget, reason: name);
          expect(
            (tester.widget<Container>(badgeBox).decoration! as BoxDecoration)
                .color,
            badge,
            reason: name,
          );
          expect(tester.getSize(badgeBox), const Size(36, 36), reason: name);
          final glyph = tester.widget<Icon>(
            find.descendant(of: badgeBox, matching: find.byType(Icon)),
          );
          expect(glyph.icon, icon, reason: name);
          expect(glyph.color, iconColor, reason: name);

          final button = find.descendant(
            of: _card,
            matching: find.byWidgetPredicate(
              (w) =>
                  w is Container &&
                  w.decoration is BoxDecoration &&
                  (w.decoration! as BoxDecoration).borderRadius ==
                      BorderRadius.circular(5),
            ),
          );
          expect(button, findsOneWidget, reason: name);
          expect(
            (tester.widget<Container>(button).decoration! as BoxDecoration)
                .color,
            fill,
            reason: name,
          );
          final label = tester.widget<Text>(
            find.descendant(of: button, matching: find.byType(Text)),
          );
          expect(label.style?.color, text, reason: name);
        }
      },
    );
  });

  group('group layout', () {
    testWidgets(
      'rows sit one hairline apart and a header without a trailing control is 17 high',
      (tester) async {
        await _open(
          tester,
          VaultBackupsView(
            vault: _journal,
            card: _okCard(3),
            desktop: _folders(3),
          ),
        );
        for (final ids in [
          ['d-0', 'd-1'],
          ['d-1', 'd-2'],
        ]) {
          expect(
            tester.getRect(_row(ids[1])).top -
                tester.getRect(_row(ids[0])).bottom,
            closeTo(1, 0.01),
            reason: '$ids',
          );
        }
        // The box is inside its 1 px border: the first row starts 1 px in.
        final box = tester.getRect(find.byKey(backupsDesktopGroupKey));
        expect(
          tester.getRect(_row('d-2')).bottom,
          closeTo(box.bottom - 1, 0.01),
          reason: 'the last row ends 1 px inside the group box',
        );

        // Not configured: no add button, so the header is the 17 px eyebrow
        // line, then 8 px, then the box.
        await _open(tester, _notConfiguredView());
        expect(
          tester.getRect(_serverState).top - tester.getRect(_serverGroup).top,
          closeTo(17 + 8, 0.01),
        );

        // With its add button the header is 26 high, then the 6 px note gap.
        await _open(
          tester,
          VaultBackupsView(
            vault: _work,
            card: _okCard(2),
            server: ServerGroupView(
              serverName: 'nas',
              state: ServerGroupState.listed,
              destinations: _servers(1),
            ),
            desktop: [_google()],
          ),
        );
        final add = tester.getRect(_addServer);
        expect(add.top, closeTo(tester.getRect(_serverGroup).top, 0.01));
      },
    );
  });

  // ------------------------------------------------------------------
  // The hosted vault is gone from its server (lead design ruling)
  // ------------------------------------------------------------------
  group('vault gone', () {
    testWidgets(
      'a hosted vault gone from its server keeps back up now enabled and has no on nas group',
      (tester) async {
        final h = await _open(tester, _vaultGoneView());
        expect(_serverGroup, findsNothing);
        expect(_desktopGroup, findsOneWidget);
        expect(find.byKey(backupsNowReasonKey), findsNothing);
        final handle = tester.ensureSemantics();
        await tester.pump();
        expect(
          _labelled(tester, _now0, 'back up now'),
          isSemantics(isButton: true, hasEnabledState: true, isEnabled: true),
        );
        handle.dispose();
        await _tap(tester, _now0);
        expect(h.backups!.callsTo('backUpNow').map((c) => c.vault), [_work]);
      },
    );
  });

  // ------------------------------------------------------------------
  // AC9. At 8 of a kind "add destination" is disabled (A5 · 2, R5)
  // ------------------------------------------------------------------
  group('AC9 limit', () {
    testWidgets(
      'add destination is disabled at 8 desktop destinations and enabled at 7',
      (tester) async {
        expect(maxDestinationsPerKind, 8);

        var h = await _open(
          tester,
          VaultBackupsView(
            vault: _journal,
            card: _okCard(7),
            desktop: _folders(7),
          ),
        );
        expect(
          _flat(tester, _desktopGroup),
          isNot(contains('8 is the most a vault can have here')),
        );
        expect(
          _textColor(tester, _addDesktop, 'add destination'),
          OmColors.fg1,
        );
        await _tap(tester, _addDesktop);
        expect(_route(h), const BackupSheetAdd(DestinationKind.desktop));

        h = await _open(
          tester,
          VaultBackupsView(
            vault: _journal,
            card: _okCard(8),
            desktop: _folders(8),
          ),
        );
        expect(_flat(tester, _desktopGroup), contains('ON THIS COMPUTER · 8'));
        expect(
          _flat(tester, _desktopGroup),
          contains('8 is the most a vault can have here'),
        );
        expect(
          _textColor(tester, _addDesktop, 'add destination'),
          OmColors.fg2,
        );
        final handle = tester.ensureSemantics();
        await tester.pump();
        expect(
          _labelled(tester, _addDesktop, 'add destination'),
          isSemantics(isButton: true, hasEnabledState: true, isEnabled: false),
        );
        handle.dispose();
        await _tap(tester, _addDesktop);
        expect(_route(h), const BackupSheetList());
        expect(find.byKey(backupsAddPageKey), findsNothing);
        expect(_card, findsOneWidget);
      },
    );

    testWidgets('add destination is disabled at 8 server destinations', (
      tester,
    ) async {
      final h = await _open(
        tester,
        VaultBackupsView(
          vault: _work,
          card: _okCard(9),
          server: ServerGroupView(
            serverName: 'nas',
            state: ServerGroupState.listed,
            destinations: _servers(8),
          ),
          desktop: [_google()],
        ),
      );
      expect(_flat(tester, _serverGroup), contains('ON NAS · 8'));
      expect(
        _flat(tester, _serverGroup),
        contains('8 is the most a vault can have here'),
      );
      expect(
        _flat(tester, _desktopGroup),
        isNot(contains('8 is the most a vault can have here')),
        reason: 'the limit counts each kind on its own',
      );
      expect(_textColor(tester, _addServer, 'add destination'), OmColors.fg2);
      await _tap(tester, _addServer);
      expect(_route(h), const BackupSheetList());
      // The desktop group, at 1, still adds.
      await _tap(tester, _addDesktop);
      expect(_route(h), const BackupSheetAdd(DestinationKind.desktop));
    });

    testWidgets(
      'at 720 px and 1.3x text a full group and the offline header lay out without overflow',
      (tester) async {
        for (final view in [
          VaultBackupsView(
            vault: _journal,
            card: _okCard(8),
            desktop: _folders(8),
          ),
          _offlineView(),
          _notConfiguredView(),
          _tooOldView(),
        ]) {
          await _open(tester, view, size: const Size(720, 800), textScale: 1.3);
          expect(
            tester.takeException(),
            isNull,
            reason: '${view.server?.state}',
          );
          expect(tester.getSize(_sheet).width, 620);
          expect(_card, findsOneWidget);
          expect(_desktopGroup, findsOneWidget);
          expect(
            _serverGroup,
            view.server == null ? findsNothing : findsOneWidget,
          );
          for (final e
              in find
                  .descendant(of: _sheet, matching: find.byType(RichText))
                  .evaluate()) {
            final p = e.renderObject! as RenderParagraph;
            // Rows are U1b's; everything else in the sheet is this WI's.
            final inRow = find
                .ancestor(
                  of: find.byElementPredicate((x) => x == e),
                  matching: find.byWidgetPredicate(
                    (w) =>
                        w.key is ValueKey<String> &&
                        (w.key! as ValueKey<String>).value.startsWith(
                          'backups-row-',
                        ),
                  ),
                )
                .evaluate()
                .isNotEmpty;
            if (inRow) continue;
            expect(
              p.didExceedMaxLines,
              isFalse,
              reason: '${view.server?.state}: "${p.text.toPlainText()}" is cut',
            );
          }
        }
      },
    );
  });

  // ------------------------------------------------------------------
  // Review round 1: a too-old server's legacy status is one destination of
  // the card (board A2 · 4, P7), never the empty card. These views are
  // shaped like the controller's: it lists no server row for a too-old
  // server, so its card counts the desktop rows alone.
  // ------------------------------------------------------------------
  group('too old legacy server on the card', () {
    BackupStatus legacy({
      DateTime? success,
      DateTime? created,
      DateTime? attempt,
      String? result,
      int? bytes,
      bool inProgress = false,
      bool? enabled = true,
    }) => BackupStatus(
      lastAttemptAt: attempt ?? success,
      lastSuccessAt: success,
      lastResult: result ?? (success == null ? null : 'created'),
      lastFileCreatedAt: created ?? success,
      lastBytes: bytes,
      enabled: enabled,
      keep: 30,
      inProgress: inProgress,
    );

    VaultBackupsView tooOld(
      BackupStatus? status, {
      BackupCardView card = const BackupCardView(),
      List<DestinationView> desktop = const [],
    }) => VaultBackupsView(
      vault: _work,
      card: card,
      server: ServerGroupView(
        serverName: 'nas',
        state: ServerGroupState.tooOld,
        legacyStatus: status,
      ),
      desktop: desktop,
    );

    final noCheck = find.descendant(
      of: _serverState,
      matching: find.byIcon(LucideIcons.check),
    );
    final noAlert = find.descendant(
      of: _serverState,
      matching: find.byIcon(LucideIcons.triangleAlert),
    );

    testWidgets(
      'a too old server with no desktop destination shows its backup on the card and a working back up now',
      (tester) async {
        final h = await _open(
          tester,
          tooOld(legacy(success: _at(4), bytes: 18500000)),
        );
        expect(_exact(_card, 'backed up today at 04:00'), findsOneWidget);
        expect(_exact(_card, '1 destination · nas · 18.5 MB'), findsOneWidget);
        final card = _flat(tester, _card);
        expect(card, isNot(contains('backups are off')));
        expect(_exact(_card, 'add destination…'), findsNothing);
        expect(_exact(_card, 'back up now'), findsOneWidget);
        expect(_flat(tester, _serverState), contains('today at 04:00'));
        expect(noCheck, findsOneWidget);

        // P7: the vault-wide action reaches the server through the controller.
        await _tap(tester, _now0);
        expect(h.backups!.callsTo('backUpNow').map((c) => c.vault), [_work]);
      },
    );

    testWidgets(
      'a too old server with no status reads no backup yet and one destination added',
      (tester) async {
        await _open(tester, tooOld(null));
        expect(_exact(_card, 'no backup yet'), findsOneWidget);
        expect(_exact(_card, '1 destination added'), findsOneWidget);
        expect(_exact(_card, 'back up now'), findsOneWidget);
        expect(_flat(tester, _card), isNot(contains('backups are off')));
        expect(_exact(_card, 'add destination…'), findsNothing);
      },
    );

    testWidgets(
      'a too old server counts as a destination next to a failing desktop one',
      (tester) async {
        final google = _dest(
          'd-google',
          _googlePlace(),
          failure: DestinationFailure(code: 'backup_failed', at: _at(14)),
        );
        await _open(
          tester,
          tooOld(
            legacy(success: _at(4), bytes: 18500000),
            // What the controller builds for the desktop rows alone.
            card: BackupCardView(
              state: BackupCardState.failed,
              total: 1,
              failed: [google],
            ),
            desktop: [google],
          ),
        );
        expect(_exact(_card, '1 of 2 destinations backed up'), findsOneWidget);
        expect(
          _exact(
            _card,
            'Google Drive failed at 14:00 · newest backup today at 04:00 on nas',
          ),
          findsOneWidget,
        );
        expect(_borderColor(_cardDecoration(tester)), OmColors.dangerLine);
      },
    );

    testWidgets(
      'a too old server counts as a destination next to a backed up desktop one whichever is newer',
      (tester) async {
        // The desktop one is newer: its place and size are the card's.
        final google = _dest(
          'd-google',
          _googlePlace(),
          success: _at(12),
          bytes: 18600000,
        );
        DestinationView desktop(DateTime at, int bytes) =>
            _dest('d-google', _googlePlace(), success: at, bytes: bytes);
        BackupCardView desktopCard(DateTime at, int bytes) => BackupCardView(
          state: BackupCardState.success,
          newestSuccessAt: at,
          newestSuccessPlace: _googlePlace(),
          newestBytes: bytes,
          backedUp: 1,
          total: 1,
        );
        await _open(
          tester,
          tooOld(
            legacy(success: _at(4), bytes: 18500000),
            card: desktopCard(_at(12), 18600000),
            desktop: [google],
          ),
        );
        expect(_exact(_card, 'backed up today at 12:00'), findsOneWidget);
        expect(
          _exact(
            _card,
            'all 2 destinations backed up · newest: Google Drive · 18.6 MB',
          ),
          findsOneWidget,
        );

        // The server one is newer: its place and size are.
        await _open(
          tester,
          tooOld(
            legacy(success: _at(4), bytes: 18500000),
            card: desktopCard(_at(3), 18600000),
            desktop: [desktop(_at(3), 18600000)],
          ),
        );
        expect(_exact(_card, 'backed up today at 04:00'), findsOneWidget);
        expect(
          _exact(_card, 'all 2 destinations backed up · newest: nas · 18.5 MB'),
          findsOneWidget,
        );
      },
    );

    testWidgets(
      'a too old server whose last backup failed reads nas failed at and shows the failure in its row',
      (tester) async {
        await _open(
          tester,
          tooOld(
            legacy(
              success: _at(4),
              attempt: _at(14),
              result: 'backup_failed',
              bytes: 18500000,
            ),
          ),
        );
        expect(_exact(_card, 'nas failed at 14:00'), findsOneWidget);
        expect(
          _exact(_card, 'newest backup today at 04:00 on nas'),
          findsOneWidget,
        );
        expect(_borderColor(_cardDecoration(tester)), OmColors.dangerLine);
        expect(_exact(_card, 'back up now'), findsOneWidget);

        // The row: the failure in place of the last good backup, with the
        // danger triangle in place of the check.
        final state = _flat(tester, _serverState);
        expect(state, contains('failed at 14:00'));
        expect(state, isNot(contains('today at 04:00')));
        expect(noAlert, findsOneWidget);
        expect(noCheck, findsNothing);
        expect(
          tester.widget<Icon>(noAlert).color,
          OmColors.danger,
          reason: 'the failure is in the danger colour',
        );
      },
    );

    testWidgets(
      'a too old server mid run makes the card back up and a run by another memex is not a failure',
      (tester) async {
        await _open(tester, tooOld(legacy(success: _at(4), inProgress: true)));
        expect(_exact(_card, 'backing up to 1 destination…'), findsOneWidget);
        expect(_exact(_card, 'backing up…'), findsOneWidget);

        // Together with a desktop destination: two.
        await _open(
          tester,
          tooOld(
            legacy(success: _at(4), inProgress: true),
            card: _okCard(1),
            desktop: [_google()],
          ),
        );
        expect(_exact(_card, 'backing up to 2 destinations…'), findsOneWidget);

        // `backup_in_progress`: another `memex backup` holds the vault.
        // That is not a failure (R23): the success stands.
        await _open(
          tester,
          tooOld(
            legacy(
              success: _at(4),
              attempt: _at(14),
              result: 'backup_in_progress',
            ),
          ),
        );
        expect(_exact(_card, 'backed up today at 04:00'), findsOneWidget);
        expect(_flat(tester, _card), isNot(contains('failed')));
        expect(_borderColor(_cardDecoration(tester)), OmColors.line2);
        expect(noCheck, findsOneWidget);
        expect(noAlert, findsNothing);
        expect(_flat(tester, _serverState), contains('today at 04:00'));
      },
    );

    testWidgets(
      'a too old server shows the time of its file when it differs from the last success',
      (tester) async {
        await _open(
          tester,
          tooOld(legacy(success: _at(4), created: _at(5), bytes: 1000)),
        );
        expect(_exact(_card, 'backed up today at 05:00'), findsOneWidget);
        final state = _flat(tester, _serverState);
        expect(state, contains('today at 05:00'));
        expect(state, isNot(contains('today at 04:00')));
      },
    );

    testWidgets(
      'a too old server that keeps no backups shows the not configured state',
      (tester) async {
        await _open(
          tester,
          tooOld(
            legacy(enabled: false),
            card: _okCard(1),
            desktop: [_google()],
          ),
        );
        final group = _flat(tester, _serverGroup);
        expect(group, contains('ON NAS · 0'));
        expect(group, isNot(contains('READ-ONLY')));
        expect(group, isNot(contains('set on nas with --backup-dir')));
        expect(group, isNot(contains('update memex')));
        final state = _flat(tester, _serverState);
        expect(state, contains("nas wasn't started with a backup folder"));
        expect(state, contains('--backup-dir'));
        expect(_addServer, findsNothing);
        // The legacy server is not a destination of the card.
        expect(
          _exact(_card, '1 destination · Google Drive · 18.6 MB'),
          findsOneWidget,
        );
      },
    );
  });

  // ------------------------------------------------------------------
  // Review round 1: before the server's first answer the group is the
  // controller's "listed" with no destination and no location: nothing is
  // known, so nothing is claimed and nothing can be added.
  // ------------------------------------------------------------------
  group('checking', () {
    const checking = ServerGroupView(
      serverName: 'nas',
      state: ServerGroupState.listed,
    );

    testWidgets(
      'a server that has not answered reads checking backups and offers no add',
      (tester) async {
        final h = await _open(
          tester,
          const VaultBackupsView(vault: _work, server: checking),
        );
        expect(
          find.descendant(of: _serverGroup, matching: _serverState),
          findsOneWidget,
        );
        final state = _flat(tester, _serverState);
        expect(state, contains('checking backups on nas…'));
        expect(state, contains('its backups show as soon as nas answers.'));
        final group = _flat(tester, _serverGroup);
        expect(group, isNot(contains('no destinations yet')));
        expect(group, isNot(contains('writes these on its own disks')));
        expect(group, isNot(contains('ON NAS · 0')));
        expect(_addServer, findsNothing);

        // The card claims nothing and sends nothing.
        expect(_exact(_card, 'checking backups on nas…'), findsOneWidget);
        expect(
          _exact(_card, 'its backups show as soon as nas answers.'),
          findsOneWidget,
        );
        expect(_flat(tester, _card), isNot(contains('backups are off')));
        expect(_exact(_card, 'add destination…'), findsNothing);
        final handle = tester.ensureSemantics();
        await tester.pump();
        expect(
          _labelled(tester, _card, 'back up now'),
          isSemantics(isButton: true, hasEnabledState: true, isEnabled: false),
        );
        handle.dispose();
        await tester.tap(_now0, warnIfMissed: false);
        await _frames(tester);
        expect(_backUpNowCalls(h), 0);

        // The restore footnote waits for an answer too.
        expect(_flat(tester, _sheet), isNot(contains('restore a hosted')));

        // This computer's group is its own: the add button stays.
        expect(_addDesktop, findsOneWidget);
        await _tap(tester, _addDesktop);
        expect(_route(h), const BackupSheetAdd(DestinationKind.desktop));
      },
    );

    testWidgets(
      'a checking server leaves a card with desktop destinations as it is',
      (tester) async {
        final h = await _open(
          tester,
          VaultBackupsView(
            vault: _work,
            card: _okCard(1),
            server: checking,
            desktop: [_google()],
          ),
        );
        expect(_exact(_card, 'backed up today at 12:00'), findsOneWidget);
        expect(_exact(_card, 'back up now'), findsOneWidget);
        expect(
          _flat(tester, _serverState),
          contains('checking backups on nas…'),
        );
        expect(_addServer, findsNothing);
        await _tap(tester, _now0);
        expect(_backUpNowCalls(h), 1);
      },
    );

    testWidgets(
      'a group that lists a location or a destination is listed and not checking',
      (tester) async {
        // A location and no destination: the server answered, add works.
        await _open(
          tester,
          const VaultBackupsView(
            vault: _work,
            server: ServerGroupView(
              serverName: 'nas',
              state: ServerGroupState.listed,
              locations: [HostedBackupLocation(id: 'loc_a', path: '/backups')],
            ),
          ),
        );
        expect(_serverState, findsNothing);
        expect(_flat(tester, _serverGroup), contains('ON NAS · 0'));
        expect(_flat(tester, _serverGroup), contains('no destinations yet'));
        expect(_addServer, findsOneWidget);

        // A destination and no location: listed too.
        await _open(
          tester,
          VaultBackupsView(
            vault: _work,
            card: _okCard(1),
            server: ServerGroupView(
              serverName: 'nas',
              state: ServerGroupState.listed,
              destinations: [
                _dest(
                  'default',
                  _nasPlace('/backups', 'loc_a'),
                  success: _at(4),
                ),
              ],
            ),
          ),
        );
        expect(_serverState, findsNothing);
        expect(_flat(tester, _serverGroup), contains('ON NAS · 1'));
        expect(_addServer, findsOneWidget);
      },
    );
  });
}
