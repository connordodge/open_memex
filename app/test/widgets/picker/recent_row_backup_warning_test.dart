// WI #216 (U3, Spec #197 R50; ledger P5; rulings D16, D18, D25, D29; lead
// design rulings RULINGS-g4): the vault picker row's backup warning line.
//
// Board A6 · 1 (design pack 216): a RECENT row whose vault has a failed
// destination, open or not, gets a third line under its path (or server)
// line, keyed `vault-picker-backup-warning` (A0): a 12 px warn triangle, gap
// 5, then A0's `backupWarningLine` in mono 10.5 warn ("google drive backup
// failed", "2 of 3 backups failed"). The row border turns warn at 89
// (#FFD27A59, the existing `_warnBorder`). A vault with no failure, or whose
// destinations only wait, keeps the plain row. The line takes no presses: a
// tap on it is a tap on the row. The row keeps its Keys and semantics, and
// its one semantics node also announces the warning. An open row keeps its
// OPEN tag and the warn border wins; a hosted row that can't reach its
// server keeps that line, with the warning under it.
//
// Seams: wi361PumpRows (bare rows, mock prefs, FakeFileRevealer) with a
// FakeBackupsController whose views the rows read; real temp vault folders.
import 'package:flutter/rendering.dart';
import 'package:material_ui/material_ui.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:lucide_icons_flutter/lucide_icons.dart';
import 'package:open_memex_app/src/state/backup_messages.dart';
import 'package:open_memex_app/src/state/backup_models.dart';
import 'package:open_memex_app/src/state/backup_schedule.dart';
import 'package:open_memex_app/src/state/vault_open_hosted.dart';
import 'package:open_memex_app/src/state/vault_ref.dart';
import 'package:open_memex_app/src/theme/colors.dart';
import 'package:open_memex_app/src/theme/typography.dart';
import 'package:open_memex_app/src/widgets/backups/backup_keys.dart';
import 'package:open_memex_app/src/widgets/picker/server_row.dart';

import '../../support/backup_fakes.dart';
import '../../support/fake_vault_server.dart';
import '../../support/font_fetch_hold.dart';
import '../../support/vault_picker_harness.dart';
import '../../support/wi361_rows.dart';

// ------------------------------------------------------------------ fixtures

const _work = HostedVaultRef(fakeServerId, 'work');

final _failedAt = DateTime(2026, 11, 9, 14);
final _okAt = DateTime(2026, 11, 9, 12);

/// The warned row's border (#FFD27A59).
final _warnBorder = OmColors.warn.withAlpha(89);

const _schedule = BackupScheduleEveryHours(6);

BackupStatus _okStatus() => BackupStatus(
  lastAttemptAt: _okAt,
  lastSuccessAt: _okAt,
  lastResult: 'created',
  lastFile: 'memex-backup.memex.zip',
  lastFileCreatedAt: _okAt,
);

BackupStatus _failedStatus() => BackupStatus(
  lastAttemptAt: _failedAt,
  lastSuccessAt: _okAt,
  lastResult: 'backup_destination_unavailable',
  lastError: 'the destination is not reachable',
);

DestinationFailure _failure() => DestinationFailure(
  code: 'backup_destination_unavailable',
  message: 'the destination is not reachable',
  at: _failedAt,
);

DestinationView _server({bool failed = false, BackupStatus? status}) =>
    DestinationView(
      id: 'default',
      place: const ServerPlace(
        serverName: fakeServerName,
        locationId: 'loc_00000000000000a1',
        locationPath: '/mnt/archive',
      ),
      schedule: _schedule,
      onlyWhenChanged: true,
      keep: 10,
      status: status ?? (failed ? _failedStatus() : _okStatus()),
      failure: failed ? _failure() : null,
    );

DestinationView _cloud({
  String id = 'd-google',
  BackupProvider provider = BackupProvider.googleDrive,
  String? account = 'connor@example.com',
  bool failed = false,
  DestinationWaiting? waiting,
}) => DestinationView(
  id: id,
  place: CloudPlace(
    provider: provider,
    account: account,
    path: '/vaults/cloud/${provider.wireId}/Open Memex Backups',
  ),
  schedule: _schedule,
  onlyWhenChanged: true,
  keep: 10,
  status: failed || waiting != null ? _failedStatus() : _okStatus(),
  failure: failed || waiting != null ? _failure() : null,
  waiting: waiting,
  dueSince: waiting == null ? null : _failedAt,
);

/// [vault]'s view as the controller publishes it: the warning line is A0's
/// `backupWarningLine` of every row.
VaultBackupsView _view(
  VaultRef vault, {
  List<DestinationView> server = const [],
  List<DestinationView> desktop = const [],
}) {
  final rows = [...server, ...desktop];
  final failed = [
    for (final r in rows)
      if (r.failure != null && r.waiting == null) r,
  ];
  return VaultBackupsView(
    vault: vault,
    card: BackupCardView(
      state: failed.isEmpty ? BackupCardState.success : BackupCardState.failed,
      newestSuccessAt: _okAt,
      total: rows.length,
      backedUp: rows.length - failed.length,
      failed: failed,
    ),
    server: vault is HostedVaultRef
        ? ServerGroupView(
            serverName: fakeServerName,
            state: ServerGroupState.listed,
            destinations: server,
          )
        : null,
    desktop: desktop,
    warningLine: backupWarningLine(rows),
  );
}

/// google drive failed on a local vault.
VaultBackupsView _cloudFailed(VaultRef vault) =>
    _view(vault, desktop: [_cloud(failed: true)]);

/// Two of three failed on work (board A6 · 1's hosted row).
VaultBackupsView _twoOfThree() => _view(
  _work,
  server: [_server(failed: true)],
  desktop: [
    _cloud(failed: true),
    _cloud(id: 'd-icloud', provider: BackupProvider.icloud, account: null),
  ],
);

/// A FakeBackupsController showing [views].
FakeBackupsController _backups(List<VaultBackupsView> views) {
  final fake = FakeBackupsController();
  for (final v in views) {
    fake.setView(v);
  }
  return fake;
}

// ------------------------------------------------------------------ finders

Finder _key(String k) => find.byKey(Key(k));

Finder _row(int i) => _key('recent-row-$i');

/// Row [i]'s warning line.
Finder _warning(int i) => find.descendant(
  of: _row(i),
  matching: find.byKey(vaultPickerBackupWarningKey),
);

/// The RichText inside row [i] whose whole plain text is [s].
Finder _rowText(int i, String s) => find.descendant(
  of: _row(i),
  matching: find.byWidgetPredicate(
    (w) => w is RichText && w.text.toPlainText() == s,
  ),
);

PickerRowShell _shell(WidgetTester tester, int i) =>
    tester.widget<PickerRowShell>(
      find.descendant(
        of: _row(i),
        matching: find.byType(PickerRowShell),
        matchRoot: true,
      ),
    );

/// Row [i] shows [text] as its warning line, drawn as board A6 · 1 does.
void _expectWarningLine(WidgetTester tester, int i, String text) {
  expect(_warning(i), findsOneWidget, reason: 'row $i has a warning line');
  final textFinder = find.descendant(
    of: _warning(i),
    matching: find.byWidgetPredicate(
      (w) => w is RichText && w.text.toPlainText() == text,
    ),
  );
  expect(textFinder, findsOneWidget, reason: 'row $i reads "$text"');
  final style = tester.widget<RichText>(textFinder).text.style;
  expect(style?.fontSize, 10.5);
  expect(style?.color, OmColors.warn);
  expect(style?.fontFamily, OmType.mono().fontFamily);
  final iconFinder = find.descendant(
    of: _warning(i),
    matching: find.byIcon(LucideIcons.triangleAlert),
  );
  expect(iconFinder, findsOneWidget);
  final icon = tester.widget<Icon>(iconFinder);
  expect(icon.size, 12);
  expect(icon.color, OmColors.warn);
  expect(
    tester.getRect(textFinder).left - tester.getRect(iconFinder).right,
    closeTo(5, 0.5),
    reason: 'gap 5 between the triangle and the text',
  );
  expect(_shell(tester, i).border, _warnBorder, reason: 'warn border');
}

/// Row [i] is the plain row: no warning line, no warn border.
void _expectNoWarningLine(WidgetTester tester, int i) {
  expect(_row(i), findsOneWidget);
  expect(_warning(i), findsNothing, reason: 'row $i has no warning line');
  expect(
    find.descendant(
      of: _row(i),
      matching: find.byIcon(LucideIcons.triangleAlert),
    ),
    findsNothing,
  );
  expect(_shell(tester, i).border, isNot(_warnBorder));
}

/// Sets the text scale for the rest of the test.
void _textScale(WidgetTester tester, double scale) {
  tester.platformDispatcher.textScaleFactorTestValue = scale;
  addTearDown(tester.platformDispatcher.clearTextScaleFactorTestValue);
}

void main() {
  holdFontFetches();

  // ================================================================ AC 4
  group('AC4 a picker row shows the warning line', () {
    testWidgets(
      'a picker row for a vault that is not open shows google drive backup failed under its path',
      (tester) async {
        final path = wi361VaultNamed('work-notes');
        final notes = LocalVaultRef(path);
        await wi361PumpRows(
          tester,
          entries: [notes],
          backups: _backups([_cloudFailed(notes)]),
        );
        _expectWarningLine(tester, 0, 'google drive backup failed');
        // The third line: under the path line, inside the row.
        final pathRect = tester.getRect(_rowText(0, path));
        final warnRect = tester.getRect(_warning(0));
        expect(warnRect.top, greaterThanOrEqualTo(pathRect.bottom - 0.5));
        final rowRect = tester.getRect(_row(0));
        expect(warnRect.bottom, lessThanOrEqualTo(rowRect.bottom));
        expect(warnRect.left, closeTo(pathRect.left, 0.5));
      },
    );

    testWidgets(
      'a hosted picker row shows 2 of 3 backups failed under its server line',
      (tester) async {
        await wi361PumpRows(
          tester,
          entries: const [_work],
          backups: _backups([_twoOfThree()]),
        );
        _expectWarningLine(tester, 0, '2 of 3 backups failed');
        final server = tester.getRect(
          _rowText(0, '$fakeServerName · nas.local:7878'),
        );
        expect(
          tester.getRect(_warning(0)).top,
          greaterThanOrEqualTo(server.bottom - 0.5),
        );
        // The count, never the names.
        expect(_rowText(0, 'google drive backup failed'), findsNothing);
      },
    );

    testWidgets(
      'a picker row for a vault with no failure shows no warning line beside a warned one',
      (tester) async {
        final notes = LocalVaultRef(wi361VaultNamed('work-notes'));
        final journal = LocalVaultRef(wi361VaultNamed('journal'));
        await wi361PumpRows(
          tester,
          entries: [notes, _work, journal],
          backups: _backups([
            _cloudFailed(notes),
            _twoOfThree(),
            _view(journal, desktop: [_cloud()]),
          ]),
        );
        _expectWarningLine(tester, 0, 'google drive backup failed');
        _expectWarningLine(tester, 1, '2 of 3 backups failed');
        _expectNoWarningLine(tester, 2);
        expect(_shell(tester, 2).border, isNull, reason: 'the plain line2');
        // Each row reads its own vault: the plain row is two lines high.
        expect(
          tester.getRect(_row(2)).height,
          lessThan(tester.getRect(_row(0)).height),
        );
      },
    );

    testWidgets(
      'a picker row whose destinations only wait shows no warning line',
      (tester) async {
        final notes = LocalVaultRef(wi361VaultNamed('work-notes'));
        await wi361PumpRows(
          tester,
          entries: [notes, _work],
          backups: _backups([
            _view(
              notes,
              desktop: [_cloud(waiting: DestinationWaiting.vaultFolderMissing)],
            ),
            _view(
              _work,
              desktop: [_cloud(waiting: DestinationWaiting.serverUnreachable)],
            ),
          ]),
        );
        _expectNoWarningLine(tester, 0);
        _expectNoWarningLine(tester, 1);
      },
    );

    testWidgets(
      'a picker row for a vault the controller has not seen shows no warning line',
      (tester) async {
        final notes = LocalVaultRef(wi361VaultNamed('work-notes'));
        await wi361PumpRows(tester, entries: [notes], backups: _backups([]));
        _expectNoWarningLine(tester, 0);
      },
    );

    testWidgets(
      'a picker row for a missing server location reads backup location missing',
      (tester) async {
        final view = _view(
          _work,
          server: [
            _server(
              status: BackupStatus(
                lastAttemptAt: _okAt,
                lastSuccessAt: _okAt,
                lastResult: 'backup_location_missing',
                lastError: 'the backup location /mnt/archive is missing',
              ),
            ),
          ],
        );
        await wi361PumpRows(
          tester,
          entries: const [_work],
          backups: _backups([view]),
        );
        _expectWarningLine(
          tester,
          0,
          'nas · /mnt/archive backup location missing',
        );
      },
    );

    testWidgets(
      'the open picker row with a failure keeps its OPEN tag and takes the warn border',
      (tester) async {
        final notes = LocalVaultRef(wi361VaultNamed('work-notes'));
        await wi361PumpRows(
          tester,
          entries: [notes],
          openIndex: 0,
          backups: _backups([_cloudFailed(notes)]),
        );
        expect(_key('recent-row-open-tag-0'), findsOneWidget);
        _expectWarningLine(tester, 0, 'google drive backup failed');
        expect(_shell(tester, 0).border, isNot(OmColors.accentLine30));
      },
    );

    testWidgets(
      'the open picker row without a failure keeps its accent border',
      (tester) async {
        final notes = LocalVaultRef(wi361VaultNamed('work-notes'));
        await wi361PumpRows(
          tester,
          entries: [notes],
          openIndex: 0,
          backups: _backups([
            _view(notes, desktop: [_cloud()]),
          ]),
        );
        _expectNoWarningLine(tester, 0);
        expect(_shell(tester, 0).border, OmColors.accentLine30);
      },
    );

    testWidgets(
      'a hosted picker row that cannot reach its server keeps that line with the warning under it',
      (tester) async {
        const message = "can't reach nas";
        await wi361PumpRows(
          tester,
          entries: const [_work],
          recorded: {
            _work: const RecentRowFailed(
              HostedServerUnreachable(_work, fakeServerName, message),
            ),
          },
          backups: _backups([_twoOfThree()]),
        );
        final reach = _rowText(0, message);
        expect(reach, findsOneWidget, reason: 'the can not reach line stays');
        expect(
          find.descendant(
            of: _row(0),
            matching: find.byIcon(LucideIcons.wifiOff),
          ),
          findsOneWidget,
        );
        _expectWarningLine(tester, 0, '2 of 3 backups failed');
        expect(
          tester.getRect(_warning(0)).top,
          greaterThanOrEqualTo(tester.getRect(reach).bottom - 0.5),
        );
        // The retry action stays.
        expect(_key('recent-row-retry-0'), findsOneWidget);
      },
    );

    // Lead ruling L-216-2: danger outranks warn, so a hosted row in a danger
    // state keeps its danger border under a backup warning line, and the line
    // still shows.
    testWidgets(
      'a hosted picker row with a rejected token keeps its danger border under the warning line',
      (tester) async {
        const message = 'token rejected by nas';
        await wi361PumpRows(
          tester,
          entries: const [_work],
          recorded: {
            _work: const RecentRowFailed(
              HostedTokenRejected(_work, fakeServerName, message),
            ),
          },
          backups: _backups([_twoOfThree()]),
        );
        expect(_rowText(0, message), findsOneWidget);
        expect(_warning(0), findsOneWidget);
        expect(
          find.descendant(
            of: _warning(0),
            matching: find.byWidgetPredicate(
              (w) =>
                  w is RichText &&
                  w.text.toPlainText() == '2 of 3 backups failed',
            ),
          ),
          findsOneWidget,
        );
        expect(_shell(tester, 0).border, OmColors.danger.withAlpha(89));
        expect(_shell(tester, 0).border, isNot(_warnBorder));
      },
    );

    // Review r1 finding 3: the hosted branch has its own border chain.
    testWidgets(
      'the open hosted picker row with a failure keeps its OPEN tag and takes the warn border',
      (tester) async {
        await wi361PumpRows(
          tester,
          entries: const [_work],
          openIndex: 0,
          backups: _backups([_twoOfThree()]),
        );
        expect(_key('recent-row-open-tag-0'), findsOneWidget);
        _expectWarningLine(tester, 0, '2 of 3 backups failed');
        expect(_shell(tester, 0).border, _warnBorder);
        expect(_shell(tester, 0).border, isNot(OmColors.accentLine30));
      },
    );

    testWidgets(
      'the open hosted picker row without a failure keeps its accent border',
      (tester) async {
        await wi361PumpRows(
          tester,
          entries: const [_work],
          openIndex: 0,
          backups: _backups([
            _view(_work, desktop: [_cloud()]),
          ]),
        );
        expect(_key('recent-row-open-tag-0'), findsOneWidget);
        _expectNoWarningLine(tester, 0);
        expect(_shell(tester, 0).border, OmColors.accentLine30);
      },
    );

    // The danger border outranks the backup warning only while a warning
    // shows (L-216-2); without one the row is as on main.
    testWidgets(
      'the open hosted picker row in a danger state without a warning keeps its accent border',
      (tester) async {
        const message = 'token rejected by nas';
        await wi361PumpRows(
          tester,
          entries: const [_work],
          openIndex: 0,
          recorded: {
            _work: const RecentRowFailed(
              HostedTokenRejected(_work, fakeServerName, message),
            ),
          },
          backups: _backups([]),
        );
        expect(_rowText(0, message), findsOneWidget);
        _expectNoWarningLine(tester, 0);
        expect(_shell(tester, 0).border, OmColors.accentLine30);
      },
    );

    testWidgets(
      'the open hosted picker row in a danger state keeps its danger border under the warning line',
      (tester) async {
        const message = 'token rejected by nas';
        await wi361PumpRows(
          tester,
          entries: const [_work],
          openIndex: 0,
          recorded: {
            _work: const RecentRowFailed(
              HostedTokenRejected(_work, fakeServerName, message),
            ),
          },
          backups: _backups([_twoOfThree()]),
        );
        expect(_rowText(0, message), findsOneWidget);
        expect(_warning(0), findsOneWidget);
        expect(_shell(tester, 0).border, OmColors.danger.withAlpha(89));
      },
    );

    testWidgets(
      'a hosted picker row in a danger state without a warning keeps its danger border',
      (tester) async {
        const message = 'token rejected by nas';
        await wi361PumpRows(
          tester,
          entries: const [_work],
          recorded: {
            _work: const RecentRowFailed(
              HostedTokenRejected(_work, fakeServerName, message),
            ),
          },
          backups: _backups([]),
        );
        expect(_rowText(0, message), findsOneWidget);
        expect(_warning(0), findsNothing);
        expect(_shell(tester, 0).border, OmColors.danger.withAlpha(89));
      },
    );

    testWidgets(
      'a picker row gains and drops its warning line as the controller view changes',
      (tester) async {
        final notes = LocalVaultRef(wi361VaultNamed('work-notes'));
        final fake = _backups([
          _view(notes, desktop: [_cloud()]),
        ]);
        await wi361PumpRows(tester, entries: [notes], backups: fake);
        _expectNoWarningLine(tester, 0);
        fake.setView(_cloudFailed(notes));
        await tester.pump();
        _expectWarningLine(tester, 0, 'google drive backup failed');
        fake.setView(_view(notes, desktop: [_cloud()]));
        await tester.pump();
        _expectNoWarningLine(tester, 0);
      },
    );
  });

  // ================================================================ AC 5
  group('AC5 the warning line takes no presses', () {
    testWidgets(
      'a tap on the picker warning line opens the row once and does nothing more',
      (tester) async {
        final notes = LocalVaultRef(wi361VaultNamed('work-notes'));
        final fake = _backups([_cloudFailed(notes)]);
        final env = await wi361PumpRows(
          tester,
          entries: [notes],
          backups: fake,
        );
        expect(_warning(0), findsOneWidget);
        // Nothing under the line handles a press of its own.
        for (final type in [GestureDetector, InkWell, InkResponse]) {
          expect(
            find.descendant(
              of: _warning(0),
              matching: find.byType(type),
              matchRoot: true,
            ),
            findsNothing,
            reason: 'no $type in the warning line',
          );
        }
        final callsBefore = fake.calls.length;
        await tester.tapAt(tester.getCenter(_warning(0)));
        await wi97Settle(tester);
        expect(env.opened, [notes], reason: 'the row opened, once');
        expect(fake.calls.length, callsBefore, reason: 'no backups call');
        expect(find.byKey(backupsSheetKey), findsNothing);
        expect(env.revealer.paths, isEmpty);
      },
    );

    testWidgets(
      'a tap on the warning line of a row that cannot open does nothing',
      (tester) async {
        final notes = LocalVaultRef(wi361VaultNamed('work-notes'));
        final env = await wi361PumpRows(
          tester,
          entries: [notes],
          binaryMissing: true,
          backups: _backups([_cloudFailed(notes)]),
        );
        expect(_warning(0), findsOneWidget);
        await tester.tapAt(tester.getCenter(_warning(0)));
        await wi97Settle(tester);
        expect(env.opened, isEmpty);
        expect(find.byKey(backupsSheetKey), findsNothing);
      },
    );

    testWidgets('a tap on the hosted warning line opens the hosted row once', (
      tester,
    ) async {
      final env = await wi361PumpRows(
        tester,
        entries: const [_work],
        backups: _backups([_twoOfThree()]),
      );
      expect(_warning(0), findsOneWidget);
      await tester.tap(_rowText(0, '2 of 3 backups failed'));
      await wi97Settle(tester);
      expect(env.opened, [_work]);
    });
  });

  // ================================================================ AC 6
  group('AC6 the warned row keeps its Keys and semantics', () {
    testWidgets('the warned picker row keeps its Keys and buttons', (
      tester,
    ) async {
      final notes = LocalVaultRef(wi361VaultNamed('work-notes'));
      await wi361PumpRows(
        tester,
        entries: [notes, _work],
        backups: _backups([_cloudFailed(notes), _twoOfThree()]),
      );
      expect(_warning(0), findsOneWidget);
      expect(_warning(1), findsOneWidget);
      for (final k in [
        'recent-row-0',
        'recent-row-finder-0',
        'recent-row-delete-0',
        'recent-row-remove-0',
        'recent-row-1',
        'recent-row-remove-1',
      ]) {
        expect(_key(k), findsOneWidget, reason: k);
      }
      // The buttons still sit on the name line's right, one line.
      final f = tester.getRect(_key('recent-row-finder-0'));
      final x = tester.getRect(_key('recent-row-remove-0'));
      expect(f.size, const Size(24, 24));
      expect((f.center.dy - x.center.dy).abs(), lessThan(1));
    });

    testWidgets(
      'the warned picker row announces its warning as part of the row',
      (tester) async {
        final handle = tester.ensureSemantics();
        final path = wi361VaultNamed('work-notes');
        final notes = LocalVaultRef(path);
        await wi361PumpRows(
          tester,
          entries: [notes],
          backups: _backups([_cloudFailed(notes)]),
        );
        expect(_warning(0), findsOneWidget);
        final rowNode = tester.getSemantics(find.text('work-notes'));
        final warnNode = tester.getSemantics(
          find.text('google drive backup failed'),
        );
        expect(warnNode.id, rowNode.id, reason: 'one node for the row');
        final data = rowNode.getSemanticsData();
        expect(data.label, contains('work-notes'));
        expect(data.label, contains(path));
        expect(data.label, contains('google drive backup failed'));
        expect(data.hasAction(SemanticsAction.tap), isTrue);
        // The row's buttons keep their own labelled nodes.
        expect(
          find.bySemanticsLabel('show work-notes in Finder'),
          findsOneWidget,
        );
        expect(
          find.bySemanticsLabel('delete vault work-notes'),
          findsOneWidget,
        );
        handle.dispose();
      },
    );

    testWidgets(
      'the hosted warned picker row announces the count with the row',
      (tester) async {
        final handle = tester.ensureSemantics();
        await wi361PumpRows(
          tester,
          entries: const [_work],
          backups: _backups([_twoOfThree()]),
        );
        expect(_warning(0), findsOneWidget);
        final rowNode = tester.getSemantics(find.text('work'));
        final data = rowNode.getSemanticsData();
        expect(data.label, contains('work'));
        expect(data.label, contains('$fakeServerName · nas.local:7878'));
        expect(data.label, contains('2 of 3 backups failed'));
        expect(data.hasAction(SemanticsAction.tap), isTrue);
        expect(
          tester.getSemantics(find.text('2 of 3 backups failed')).id,
          rowNode.id,
        );
        handle.dispose();
      },
    );
  });

  // ================================================================ AC 7
  group('AC7 the picker row at 1.3x text', () {
    testWidgets(
      'the warned picker rows lay out without overflow at 1.3x text',
      (tester) async {
        _textScale(tester, 1.3);
        final notes = LocalVaultRef(wi361VaultNamed('work-notes'));
        await wi361PumpRows(
          tester,
          entries: [notes, _work],
          backups: _backups([_cloudFailed(notes), _twoOfThree()]),
        );
        expect(tester.takeException(), isNull, reason: 'no overflow');
        for (final (i, text) in [
          (0, 'google drive backup failed'),
          (1, '2 of 3 backups failed'),
        ]) {
          final f = _rowText(i, text);
          expect(f, findsOneWidget, reason: 'row $i reads "$text"');
          final p = tester.renderObject<RenderParagraph>(f);
          expect(p.didExceedMaxLines, isFalse, reason: '"$text" is cut');
          expect(
            p.size.width + 0.5,
            greaterThanOrEqualTo(p.getMaxIntrinsicWidth(double.infinity)),
            reason: '"$text" is shown in full',
          );
          final row = tester.getRect(_row(i)).inflate(0.5);
          final line = tester.getRect(_warning(i));
          expect(
            row.contains(line.topLeft) && row.contains(line.bottomRight),
            isTrue,
            reason: 'row $i holds its warning line',
          );
        }
      },
    );
  });
}
