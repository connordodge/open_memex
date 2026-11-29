// WI #216 (U3, Spec #197 R49, R50; ledger L11, L17; P5; rulings D13, D18,
// D25, D29): the sidebar "backups" row of the open vault, read from the
// destinations controller (`backupsControllerProvider`) only.
//
// Board A4 · 3 (design pack 216): one failed destination reads "<label>
// backup failed" (A0 `backupWarningLine`), several "<k> of <n> backups
// failed" (the count, never the names), a missing server location "<label>
// backup location missing" (D25/D29, never "failed at"). A vault whose
// destinations only wait shows no warning: "backups" and "waiting for nas".
// The ok row: "backups" and its age ("2 h ago"). A press opens the Backups
// sheet, as before.
//
// This file replaces the #315 (WI #326) entry tests, which drove the #315
// `backupControllerProvider` that U3 stops reading (D13: U1a-U3 read only
// `backupsControllerProvider`; D19: U5 deletes the #315 path). The #315
// interaction contracts that still hold (one press, one sheet; Enter and
// Space; the tab stop; the hover fill; the focus border; 1.3x text; the age
// redraw) are pinned again here over the new controller.
//
// flutter_test draws every font as Ahem (one em per glyph), wider than the
// app's fonts: long warnings wrap in the 268-wide sidebar column.
import 'dart:convert';

import 'package:flutter/gestures.dart';
import 'package:material_ui/material_ui.dart';
import 'package:flutter/rendering.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:lucide_icons_flutter/lucide_icons.dart';
import 'package:open_memex_app/src/state/backup_messages.dart';
import 'package:open_memex_app/src/state/backup_models.dart';
import 'package:open_memex_app/src/state/backup_schedule.dart';
import 'package:open_memex_app/src/state/vault_state.dart';
import 'package:open_memex_app/src/theme/app_theme.dart';
import 'package:open_memex_app/src/theme/colors.dart';
import 'package:open_memex_app/src/widgets/backups/backup_entry.dart';
import 'package:open_memex_app/src/widgets/backups/backup_keys.dart';

import '../../support/backup_fakes.dart';
import '../../support/backup_harness.dart';
import '../../support/fake_clock.dart';
import '../../support/font_fetch_hold.dart';

// ------------------------------------------------------------------ fixtures

/// The hosted vault of board A4 · 3: "work" on the saved server "nas".
const _work = HostedVaultRef('srv-nas', 'work');

/// A local vault (board A4 · 3's ok row, "journal").
const _journal = LocalVaultRef('/vaults/journal');

/// Now: 16:03 local, 9 nov 2026.
final _now = DateTime(2026, 11, 9, 16, 3);

/// Today 14:00 local: the failure time of the board's semantic label.
final _failedAt = DateTime(2026, 11, 9, 14);

/// Two hours before [_now]: the ok row's "2 h ago".
final _okAt = DateTime(2026, 11, 9, 14, 3);

/// Yesterday: an older success.
final _yesterday = DateTime(2026, 11, 8, 10);

/// The board's warn border on the sidebar row (#FFD27A45, no token).
final _warnBorder = OmColors.warn.withAlpha(69);

const _schedule = BackupScheduleEveryHours(6);

BackupStatus _okStatus([DateTime? at]) {
  final when = at ?? _okAt;
  return BackupStatus(
    lastAttemptAt: when,
    lastSuccessAt: when,
    lastResult: 'created',
    lastFile: 'memex-backup.memex.zip',
    lastFileCreatedAt: when,
    lastBytes: 2400000,
  );
}

BackupStatus _failedStatus() => BackupStatus(
  lastAttemptAt: _failedAt,
  lastSuccessAt: _yesterday,
  lastResult: 'backup_destination_unavailable',
  lastError: 'the destination is not reachable',
  lastFile: 'memex-backup.memex.zip',
  lastFileCreatedAt: _yesterday,
);

DestinationFailure _failure() => DestinationFailure(
  code: 'backup_destination_unavailable',
  message: 'the destination is not reachable',
  at: _failedAt,
);

/// A server destination on nas at [path].
DestinationView _serverDest({
  String id = 'default',
  String path = '/mnt/archive',
  String locationId = 'loc_00000000000000a1',
  bool failed = false,
  BackupStatus? status,
}) => DestinationView(
  id: id,
  place: ServerPlace(
    serverName: 'nas',
    locationId: locationId,
    locationPath: path,
  ),
  schedule: _schedule,
  onlyWhenChanged: true,
  keep: 10,
  status: status ?? (failed ? _failedStatus() : _okStatus()),
  failure: failed ? _failure() : null,
);

/// A desktop cloud destination.
DestinationView _cloudDest({
  String id = 'd-google',
  BackupProvider provider = BackupProvider.googleDrive,
  String? account = 'connor@example.com',
  bool failed = false,
  DestinationWaiting? waiting,
  BackupStatus? status,
  DestinationFailure? failure,
  bool inProgress = false,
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
  status: status ?? (failed ? _failedStatus() : _okStatus()),
  failure: failure ?? (failed ? _failure() : null),
  waiting: waiting,
  dueSince: waiting == null ? null : _failedAt,
  inProgress: inProgress,
);

/// The card the controller (`LiveBackupsController._card`) builds from
/// [rows], so each view here is one the real controller could publish.
BackupCardView _card(List<DestinationView> rows) {
  if (rows.isEmpty) return const BackupCardView();
  final failed = [
    for (final r in rows)
      if (r.failure != null && r.waiting == null) r,
  ];
  DestinationView? newest;
  for (final r in rows) {
    final at = r.status?.lastSuccessAt;
    final best = newest?.status?.lastSuccessAt;
    if (at != null && (best == null || at.isAfter(best))) newest = r;
  }
  return BackupCardView(
    state: rows.any((r) => r.inProgress)
        ? BackupCardState.backingUp
        : failed.isNotEmpty
        ? BackupCardState.failed
        : newest != null
        ? BackupCardState.success
        : BackupCardState.neverBackedUp,
    newestSuccessAt: newest?.status?.lastSuccessAt,
    newestSuccessPlace: newest?.place,
    newestBytes: newest?.status?.lastBytes,
    backedUp: rows
        .where((r) => r.failure == null && r.status?.lastSuccessAt != null)
        .length,
    total: rows.length,
    failed: failed,
  );
}

/// [vault]'s view as the controller publishes it: the card from the rows and
/// the warning line from A0's `backupWarningLine` of every row.
VaultBackupsView _view(
  VaultRef vault, {
  List<DestinationView> server = const [],
  List<DestinationView> desktop = const [],
  ServerGroupState serverState = ServerGroupState.listed,
  BackupStatus? legacy,
}) {
  final rows = [...server, ...desktop];
  return VaultBackupsView(
    vault: vault,
    card: _card(rows),
    server: vault is HostedVaultRef
        ? ServerGroupView(
            serverName: 'nas',
            state: serverState,
            destinations: server,
            legacyStatus: legacy,
          )
        : null,
    desktop: desktop,
    warningLine: backupWarningLine(rows),
  );
}

/// One failed cloud destination (google drive) on the local vault.
VaultBackupsView _oneCloudFailed() =>
    _view(_journal, desktop: [_cloudDest(failed: true)]);

/// One failed server destination (nas · /mnt/archive) on work.
VaultBackupsView _oneServerFailed() =>
    _view(_work, server: [_serverDest(failed: true)]);

/// Two of three failed on work: the server destination and google drive;
/// iCloud Drive is fine.
VaultBackupsView _twoOfThreeFailed() => _view(
  _work,
  server: [_serverDest(failed: true)],
  desktop: [
    _cloudDest(failed: true),
    _cloudDest(id: 'd-icloud', provider: BackupProvider.icloud, account: null),
  ],
);

/// D25: nas reports its stored location missing (`last_result` only, no
/// failure, the stored times unchanged).
VaultBackupsView _locationMissing() => _view(
  _work,
  server: [
    _serverDest(
      status: BackupStatus(
        lastAttemptAt: _yesterday,
        lastSuccessAt: _yesterday,
        lastResult: 'backup_location_missing',
        lastError: 'the backup location /mnt/archive is missing',
        lastFile: 'memex-backup.memex.zip',
        lastFileCreatedAt: _yesterday,
      ),
    ),
  ],
);

/// Board A4 · 3 "waiting only": work's one desktop destination waits for nas
/// to answer. Its last attempt failed before the server went away and it
/// succeeded yesterday; waiting still never warns (R23).
VaultBackupsView _waitingOnly() => _view(
  _work,
  serverState: ServerGroupState.nothingKnownYet,
  desktop: [
    _cloudDest(
      waiting: DestinationWaiting.serverUnreachable,
      status: _failedStatus(),
      failure: _failure(),
    ),
  ],
);

/// Board A4 · 3 ok: journal's one destination backed up 2 h ago.
VaultBackupsView _ok() => _view(_journal, desktop: [_cloudDest()]);

// ------------------------------------------------------------------- the rig

/// Pumps the entry the way the sidebar holds it: in a 268-wide column (the
/// sidebar's fixed width, also its narrowest), under the backup harness with
/// a [FakeBackupsController] showing [view]. A saved server `srv-nas` is
/// named "nas".
Future<BackupHarness> _pump(
  WidgetTester tester, {
  required VaultBackupsView view,
  VaultRef? vault,
  double textScale = 1.0,
  FakeClock? clock,
}) async {
  final harness = await createBackupContainer(
    clock: clock ?? FakeClock(_now),
    controller: FakeBackupController(),
    backups: FakeBackupsController(),
    vault: vault ?? view.vault,
    prefs: {
      'memex.vault_servers': [
        jsonEncode({
          'id': 'srv-nas',
          'name': 'nas',
          'url': 'http://nas.local:7878',
        }),
      ],
    },
  );
  harness.backups!.setView(view);
  tester.view.physicalSize = const Size(1200, 900);
  tester.view.devicePixelRatio = 1;
  tester.platformDispatcher.textScaleFactorTestValue = textScale;
  addTearDown(tester.view.reset);
  addTearDown(tester.platformDispatcher.clearTextScaleFactorTestValue);
  await tester.pumpWidget(
    UncontrolledProviderScope(
      container: harness.container,
      child: MaterialApp(
        key: ObjectKey(harness.container),
        theme: buildOmTheme(),
        home: const Scaffold(
          body: Align(
            alignment: Alignment.topLeft,
            child: SizedBox(
              width: 268,
              child: Column(
                mainAxisSize: MainAxisSize.min,
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [BackupEntry()],
              ),
            ),
          ),
        ),
      ),
    ),
  );
  await _frames(tester);
  return harness;
}

/// A few frames (never pumpAndSettle: a spinner may repeat).
Future<void> _frames(WidgetTester tester) async {
  await tester.pump();
  await tester.pump(const Duration(milliseconds: 200));
  await tester.pump();
}

// ------------------------------------------------------------------ finders

final _entry = find.byKey(backupsEntryKey);
final _badge = find.byKey(backupsEntryWarningKey);
final _sheet = find.byKey(backupsSheetKey);

/// The RichText inside the entry whose whole plain text is [s].
Finder _rowText(String s) => find.descendant(
  of: _entry,
  matching: find.byWidgetPredicate(
    (w) => w is RichText && w.text.toPlainText() == s,
  ),
);

/// All the entry's text, one paragraph per line (icon glyphs left out).
String _entryText(WidgetTester tester) => tester
    .widgetList<RichText>(
      find.descendant(of: _entry, matching: find.byType(RichText)),
    )
    .map((w) => w.text.toPlainText())
    .where((t) => !t.codeUnits.every((c) => c > 0xE000))
    .join('\n');

TextStyle? _style(WidgetTester tester, String s) {
  final f = _rowText(s);
  expect(f, findsOneWidget, reason: '"$s" in the row');
  return tester.widget<RichText>(f).text.style;
}

/// The one [icon] in the entry.
Icon _iconIn(WidgetTester tester, IconData icon) {
  final f = find.descendant(of: _entry, matching: find.byIcon(icon));
  expect(f, findsOneWidget, reason: 'one $icon in the row');
  return tester.widget<Icon>(f);
}

Rect _entryRect(WidgetTester tester) {
  expect(_entry, findsOneWidget, reason: 'backups-entry shows');
  return tester.getRect(_entry);
}

Rect _globalRect(Element e) {
  final box = e.renderObject! as RenderBox;
  return box.localToGlobal(Offset.zero) & box.size;
}

/// The bordered box `backups-entry` wraps: the DecoratedBox under the Key
/// with a border that fills the Key's rect.
BoxDecoration _box(WidgetTester tester) {
  final rect = _entryRect(tester);
  for (final e
      in find
          .descendant(
            of: _entry,
            matching: find.byType(DecoratedBox),
            matchRoot: true,
          )
          .evaluate()) {
    final d = (e.widget as DecoratedBox).decoration;
    if (d is! BoxDecoration || d.border == null) continue;
    final r = _globalRect(e);
    if ((r.width - rect.width).abs() <= 0.5 &&
        (r.height - rect.height).abs() <= 0.5) {
      return d;
    }
  }
  fail('no bordered box fills backups-entry');
}

Color _borderColor(BoxDecoration d) => (d.border! as Border).top.color;

bool _noFill(BoxDecoration d) => d.color == null || d.color!.a == 0;

/// The entry's own semantics node (the Key's box).
SemanticsData _entrySemantics(WidgetTester tester) =>
    tester.getSemantics(_entry).getSemanticsData();

/// Tabs until the focused node is the entry's box.
Future<void> _tabToEntry(WidgetTester tester) async {
  final target = _entryRect(tester);
  for (var i = 0; i < 20; i++) {
    await tester.sendKeyEvent(LogicalKeyboardKey.tab);
    await tester.pump();
    if (_entryFocused(tester, target)) return;
  }
  fail('Tab never reached backups-entry');
}

bool _entryFocused(WidgetTester tester, [Rect? target]) {
  final rect = target ?? _entryRect(tester);
  final focus = FocusManager.instance.primaryFocus;
  if (focus == null || focus.context == null) return false;
  final r = focus.rect;
  final a = r.width * r.height;
  final b = rect.width * rect.height;
  return r.overlaps(rect) && a <= 4 * b && b <= 4 * a;
}

/// No paragraph in the entry is cut, and each lies inside the entry's box.
void _expectNothingClipped(WidgetTester tester, String state) {
  expect(tester.takeException(), isNull, reason: '$state: no overflow');
  final box = _entryRect(tester).inflate(0.5);
  final paragraphs = find
      .descendant(of: _entry, matching: find.byType(RichText))
      .evaluate()
      .toList();
  expect(paragraphs, isNotEmpty, reason: '$state: the row has text');
  for (final e in paragraphs) {
    final p = e.renderObject! as RenderParagraph;
    final text = p.text.toPlainText();
    if (text.trim().isEmpty || text.codeUnits.every((c) => c > 0xE000)) {
      continue; // an icon glyph
    }
    expect(p.didExceedMaxLines, isFalse, reason: '$state: "$text" is cut');
    expect(
      p.size.height + 0.5,
      greaterThanOrEqualTo(p.getMinIntrinsicHeight(p.size.width)),
      reason: '$state: "$text" is laid out shorter than its lines',
    );
    final r = _globalRect(e);
    expect(
      box.contains(r.topLeft) && box.contains(r.bottomRight),
      isTrue,
      reason: '$state: "$text" ($r) lies inside the row ($box)',
    );
  }
}

/// The warning row of board A4 · 3: warnBg fill, the warn border at 69, the
/// 14 px warn triangle (inside the `backups-entry-warning` badge), [text] in
/// sans 13 warn, nothing on the right.
void _expectWarningRow(WidgetTester tester, String text) {
  expect(_rowText(text), findsOneWidget, reason: 'the warning "$text"');
  expect(_entryText(tester), text, reason: 'the warning is all the row says');
  expect(_badge, findsOneWidget, reason: 'the warning badge');
  expect(
    find.descendant(
      of: _badge,
      matching: find.byIcon(LucideIcons.triangleAlert),
    ),
    findsOneWidget,
  );
  final icon = _iconIn(tester, LucideIcons.triangleAlert);
  expect(icon.size, 14);
  expect(icon.color, OmColors.warn);
  final style = _style(tester, text);
  expect(style?.fontSize, 13);
  expect(style?.color, OmColors.warn);
  final box = _box(tester);
  expect(box.color, OmColors.warnBg);
  expect(_borderColor(box), _warnBorder);
}

/// No warning anywhere in the row.
void _expectNoWarning(WidgetTester tester) {
  expect(_badge, findsNothing, reason: 'no warning badge');
  expect(
    find.descendant(
      of: _entry,
      matching: find.byIcon(LucideIcons.triangleAlert),
    ),
    findsNothing,
  );
  expect(_entryText(tester), isNot(contains('failed')));
  expect(_entryText(tester), isNot(contains('missing')));
  expect(_box(tester).color, isNot(OmColors.warnBg));
  expect(_borderColor(_box(tester)), isNot(_warnBorder));
}

void main() {
  holdFontFetches();

  // ================================================================ AC 1
  group('AC1 the sidebar row reads the warning line', () {
    testWidgets(
      'one failed cloud destination makes the sidebar row read google drive backup failed',
      (tester) async {
        await _pump(tester, view: _oneCloudFailed());
        _expectWarningRow(tester, 'google drive backup failed');
        // Running copy: lower case, never the account.
        expect(_entryText(tester), isNot(contains('Google Drive')));
        expect(_entryText(tester), isNot(contains('connor@example.com')));
      },
    );

    testWidgets(
      'one failed server destination makes the sidebar row read nas mnt archive backup failed',
      (tester) async {
        await _pump(tester, view: _oneServerFailed());
        _expectWarningRow(tester, 'nas · /mnt/archive backup failed');
      },
    );

    testWidgets(
      'two of three failed destinations make the sidebar row read 2 of 3 backups failed and never name them',
      (tester) async {
        await _pump(tester, view: _twoOfThreeFailed());
        _expectWarningRow(tester, '2 of 3 backups failed');
        final text = _entryText(tester);
        expect(text, isNot(contains('google drive')));
        expect(text, isNot(contains('/mnt/archive')));
      },
    );

    testWidgets(
      'a missing server location makes the sidebar row read backup location missing and never failed at',
      (tester) async {
        final handle = tester.ensureSemantics();
        await _pump(tester, view: _locationMissing());
        _expectWarningRow(tester, 'nas · /mnt/archive backup location missing');
        final label = _entrySemantics(tester).label;
        expect(
          label,
          'backups for work: nas · /mnt/archive backup location missing. '
          'open backups',
        );
        expect(label, isNot(contains('failed at')));
        handle.dispose();
      },
    );

    testWidgets(
      'the one failure sidebar row announces the board label with its failure time',
      (tester) async {
        final handle = tester.ensureSemantics();
        await _pump(tester, view: _oneServerFailed());
        final node = tester.getSemantics(_entry);
        final data = node.getSemanticsData();
        expect(
          data.label,
          'backups for work: nas · /mnt/archive backup failed at 14:00. '
          'open backups',
        );
        expect(data.flagsCollection.isButton, isTrue);
        expect(data.hasAction(SemanticsAction.tap), isTrue);
        // One leaf node: the visible texts are not announced twice.
        expect(node.childrenCount, 0);
        handle.dispose();
      },
    );

    testWidgets(
      'the several failures sidebar row announces the count and never the names',
      (tester) async {
        final handle = tester.ensureSemantics();
        await _pump(tester, view: _twoOfThreeFailed());
        final label = _entrySemantics(tester).label;
        // The whole label: several failures carry no failure time.
        expect(label, 'backups for work: 2 of 3 backups failed. open backups');
        expect(label, isNot(contains('failed at')));
        expect(label, isNot(contains('google drive')));
        expect(label, isNot(contains('/mnt/archive')));
        expect(tester.getSemantics(_entry).childrenCount, 0);
        handle.dispose();
      },
    );

    testWidgets(
      'the warning goes when the controller view no longer has a failure',
      (tester) async {
        final h = await _pump(tester, view: _oneServerFailed());
        expect(_rowText('nas · /mnt/archive backup failed'), findsOneWidget);
        // The next attempt succeeded: the controller publishes the ok view.
        h.backups!.setView(_view(_work, server: [_serverDest()]));
        await _frames(tester);
        expect(_rowText('nas · /mnt/archive backup failed'), findsNothing);
        _expectNoWarning(tester);
        expect(_rowText('backups'), findsOneWidget);
      },
    );

    testWidgets('a warning appears when the controller view gains a failure', (
      tester,
    ) async {
      final h = await _pump(
        tester,
        view: _view(_work, server: [_serverDest()]),
      );
      _expectNoWarning(tester);
      h.backups!.setView(_oneServerFailed());
      await _frames(tester);
      _expectWarningRow(tester, 'nas · /mnt/archive backup failed');
    });
  });

  // ================================================================ AC 2
  group('AC2 waiting destinations never warn', () {
    testWidgets(
      'a vault whose destinations only wait shows no warning and reads waiting for nas',
      (tester) async {
        final view = _waitingOnly();
        expect(view.warningLine, isNull, reason: 'fixture: A0 says no warning');
        await _pump(tester, view: view);
        _expectNoWarning(tester);
        // Board A4 · 3 waiting: hourglass fg2, "backups" sans 13 fg0, the
        // mono 11 fg2 "waiting for nas" on the right, line2 border, no fill.
        final icon = _iconIn(tester, LucideIcons.hourglass);
        expect(icon.size, 14);
        expect(icon.color, OmColors.fg2);
        final label = _style(tester, 'backups');
        expect(label?.fontSize, 13);
        expect(label?.color, OmColors.fg0);
        final right = _style(tester, 'waiting for nas');
        expect(right?.fontSize, 11);
        expect(right?.color, OmColors.fg2);
        expect(
          tester.getRect(_rowText('waiting for nas')).left,
          greaterThan(tester.getRect(_rowText('backups')).right),
          reason: 'right of the label',
        );
        final box = _box(tester);
        expect(_noFill(box), isTrue);
        expect(_borderColor(box), OmColors.line2);
      },
    );

    testWidgets(
      'a waiting destination beside one failure is not counted as failed',
      (tester) async {
        final view = _view(
          _work,
          server: [_serverDest(failed: true)],
          desktop: [
            _cloudDest(
              waiting: DestinationWaiting.serverUnreachable,
              status: _failedStatus(),
              failure: _failure(),
            ),
          ],
        );
        final handle = tester.ensureSemantics();
        await _pump(tester, view: view);
        _expectWarningRow(tester, 'nas · /mnt/archive backup failed');
        expect(_entryText(tester), isNot(contains('2 of 2')));
        // The row's own failure count ignores the waiting destination: one
        // failure, so the label carries its time.
        expect(
          _entrySemantics(tester).label,
          'backups for work: nas · /mnt/archive backup failed at 14:00. '
          'open backups',
        );
        handle.dispose();
      },
    );

    testWidgets(
      'a local vault whose folder is missing waits and shows no warning',
      (tester) async {
        final view = _view(
          _journal,
          desktop: [
            _cloudDest(
              waiting: DestinationWaiting.vaultFolderMissing,
              status: _failedStatus(),
              failure: _failure(),
            ),
          ],
        );
        final handle = tester.ensureSemantics();
        await _pump(tester, view: view);
        _expectNoWarning(tester);
        expect(_rowText('backups'), findsOneWidget);
        expect(_rowText('vault folder not found'), findsOneWidget);
        expect(_iconIn(tester, LucideIcons.hourglass).color, OmColors.fg2);
        expect(
          _entrySemantics(tester).label,
          'backups for journal: vault folder not found. open backups',
        );
        handle.dispose();
      },
    );

    testWidgets('the ok row reads backups and its age as on board A4', (
      tester,
    ) async {
      await _pump(tester, view: _ok());
      _expectNoWarning(tester);
      final icon = _iconIn(tester, LucideIcons.check);
      expect(icon.size, 14);
      expect(icon.color, OmColors.accent);
      final label = _style(tester, 'backups');
      expect(label?.fontSize, 13);
      expect(label?.color, OmColors.fg0);
      final age = _style(tester, '2 h ago');
      expect(age?.fontSize, 11);
      expect(age?.color, OmColors.fg2);
      final box = _box(tester);
      expect(_noFill(box), isTrue);
      expect(_borderColor(box), OmColors.line2);
      // 242 x 34.89 on the board: pad 8 above and below a 13 x 1.3 line.
      expect(_entryRect(tester).height, closeTo(34.9, 0.6));
    });

    testWidgets('the ok row age turns to 3 h ago an hour later', (
      tester,
    ) async {
      final h = await _pump(tester, view: _ok());
      expect(_rowText('2 h ago'), findsOneWidget);
      h.clock.advance(const Duration(hours: 1));
      await _frames(tester);
      expect(_rowText('3 h ago'), findsOneWidget);
      expect(_rowText('2 h ago'), findsNothing);
    });

    testWidgets('a vault with no destinations reads backups off as in 315', (
      tester,
    ) async {
      await _pump(tester, view: _view(_journal));
      _expectNoWarning(tester);
      expect(_rowText('backups'), findsOneWidget);
      expect(_rowText('off'), findsOneWidget);
    });

    testWidgets('a hosted vault row is labelled backups as on board A4', (
      tester,
    ) async {
      await _pump(tester, view: _view(_work, server: [_serverDest()]));
      _expectNoWarning(tester);
      expect(_rowText('backups'), findsOneWidget);
      expect(_entryText(tester), isNot(contains('backups on nas')));
    });
  });

  // ================================================================ AC 3
  group('AC3 a press opens the Backups sheet as before', () {
    testWidgets(
      'pressing the warning sidebar row opens the Backups sheet exactly once',
      (tester) async {
        await _pump(tester, view: _oneCloudFailed());
        expect(_rowText('google drive backup failed'), findsOneWidget);
        await tester.tap(_rowText('google drive backup failed'));
        await _frames(tester);
        expect(_sheet, findsOneWidget);
      },
    );

    testWidgets(
      'two presses on the warning row in one frame open one Backups sheet',
      (tester) async {
        await _pump(tester, view: _oneServerFailed());
        expect(_badge, findsOneWidget);
        final at = _entryRect(tester).center;
        await tester.tapAt(at);
        await tester.tapAt(at);
        await tester.pump();
        await tester.pump(const Duration(milliseconds: 200));
        expect(_sheet, findsOneWidget);
      },
    );

    testWidgets(
      'a click on the warning badge opens the sheet and the badge takes no press',
      (tester) async {
        await _pump(tester, view: _oneServerFailed());
        expect(_badge, findsOneWidget);
        final centre = tester.getCenter(_badge);
        final hit = tester.hitTestOnBinding(centre);
        final targets = hit.path.map((e) => e.target).toSet();
        final badgeRenders = find
            .descendant(
              of: _badge,
              matching: find.byWidgetPredicate((_) => true),
              matchRoot: true,
            )
            .evaluate()
            .map((e) => e.renderObject)
            .whereType<RenderObject>()
            .toSet();
        expect(targets.intersection(badgeRenders), isEmpty);
        await tester.tapAt(centre);
        await _frames(tester);
        expect(_sheet, findsOneWidget);
      },
    );

    testWidgets(
      'Enter and Space on the focused warning row open the Backups sheet once',
      (tester) async {
        for (final key in [
          LogicalKeyboardKey.enter,
          LogicalKeyboardKey.space,
        ]) {
          await _pump(tester, view: _twoOfThreeFailed());
          expect(_rowText('2 of 3 backups failed'), findsOneWidget);
          await _tabToEntry(tester);
          expect(_sheet, findsNothing, reason: 'Tab only');
          await tester.sendKeyEvent(key);
          await _frames(tester);
          expect(_sheet, findsOneWidget, reason: key.keyLabel);
        }
      },
    );

    testWidgets('other keys on the focused waiting row open nothing', (
      tester,
    ) async {
      await _pump(tester, view: _waitingOnly());
      expect(_rowText('waiting for nas'), findsOneWidget);
      await _tabToEntry(tester);
      for (final key in [
        LogicalKeyboardKey.keyA,
        LogicalKeyboardKey.arrowDown,
        LogicalKeyboardKey.escape,
      ]) {
        await tester.sendKeyEvent(key);
        await _frames(tester);
        expect(_sheet, findsNothing, reason: key.keyLabel);
      }
      await tester.sendKeyEvent(LogicalKeyboardKey.enter);
      await _frames(tester);
      expect(_sheet, findsOneWidget);
    });

    testWidgets('the warning row is a tab stop never focused on its own', (
      tester,
    ) async {
      await _pump(tester, view: _oneServerFailed());
      expect(_badge, findsOneWidget);
      expect(_entryFocused(tester), isFalse, reason: 'not auto-focused');
      await _tabToEntry(tester);
      expect(_entryFocused(tester), isTrue);
    });

    testWidgets(
      'the ok row shows a click cursor and the hover fill and loses it on exit',
      (tester) async {
        await _pump(tester, view: _ok());
        expect(_rowText('2 h ago'), findsOneWidget);
        expect(_noFill(_box(tester)), isTrue);
        final gesture = await tester.createGesture(
          kind: PointerDeviceKind.mouse,
        );
        await gesture.addPointer(location: const Offset(1100, 800));
        addTearDown(gesture.removePointer);
        await gesture.moveTo(tester.getCenter(_entry));
        await _frames(tester);
        expect(
          RendererBinding.instance.mouseTracker.debugDeviceActiveCursor(1),
          SystemMouseCursors.click,
        );
        expect(_box(tester).color, OmColors.surface3, reason: 'hover fill');
        await gesture.moveTo(const Offset(1100, 800));
        await _frames(tester);
        expect(_noFill(_box(tester)), isTrue, reason: 'hover ends');
      },
    );

    testWidgets('the warning row keeps its warnBg fill under the pointer', (
      tester,
    ) async {
      await _pump(tester, view: _oneServerFailed());
      final gesture = await tester.createGesture(kind: PointerDeviceKind.mouse);
      await gesture.addPointer(location: const Offset(1100, 800));
      addTearDown(gesture.removePointer);
      await gesture.moveTo(tester.getCenter(_entry));
      await _frames(tester);
      expect(_box(tester).color, OmColors.warnBg);
      await gesture.moveTo(const Offset(1100, 800));
      await _frames(tester);
      expect(_box(tester).color, OmColors.warnBg);
    });

    testWidgets(
      'keyboard focus draws the strong border on the ok row and the warn border on the warning row',
      (tester) async {
        await _pump(tester, view: _ok());
        expect(_borderColor(_box(tester)), OmColors.line2);
        await _tabToEntry(tester);
        expect(_borderColor(_box(tester)), OmColors.lineStrong);

        await _pump(tester, view: _oneServerFailed());
        expect(_borderColor(_box(tester)), _warnBorder);
        await _tabToEntry(tester);
        expect(_borderColor(_box(tester)), OmColors.warn);
      },
    );

    testWidgets('the row renders nothing with no vault open', (tester) async {
      final harness = await createBackupContainer(
        clock: FakeClock(_now),
        controller: FakeBackupController(),
        backups: FakeBackupsController(),
      );
      harness.backups!.setView(_oneServerFailed());
      await tester.pumpWidget(
        UncontrolledProviderScope(
          container: harness.container,
          child: const MaterialApp(home: Scaffold(body: BackupEntry())),
        ),
      );
      await _frames(tester);
      expect(harness.read(currentVaultProvider), isNull);
      expect(_entry, findsNothing);
      expect(find.text('nas · /mnt/archive backup failed'), findsNothing);
    });
  });

  // ============================================== carried over from 315
  // The row states `_rowOf` still renders besides the warning (review r1
  // findings 1, 2, 6), driven through the controller views.
  group('the sidebar row states carried over from 315', () {
    /// A server's legacy `GET .../backup` status.
    BackupStatus legacy({
      bool? enabled = true,
      String? result,
      DateTime? attemptAt,
      DateTime? successAt,
      DateTime? fileAt,
      bool inProgress = false,
    }) => BackupStatus(
      enabled: enabled,
      lastResult: result,
      lastAttemptAt: attemptAt,
      lastSuccessAt: successAt,
      lastFile: fileAt == null ? null : 'memex-backup.memex.zip',
      lastFileCreatedAt: fileAt,
      inProgress: inProgress,
    );

    VaultBackupsView tooOld(
      BackupStatus? status, {
      List<DestinationView> desktop = const [],
    }) => _view(
      _work,
      serverState: ServerGroupState.tooOld,
      legacy: status,
      desktop: desktop,
    );

    /// The icon, the label, the right-hand text and the announcement.
    void expectRow(
      WidgetTester tester, {
      required IconData icon,
      required Color color,
      required String right,
      required String announced,
    }) {
      expect(_iconIn(tester, icon).color, color);
      expect(_rowText('backups'), findsOneWidget);
      if (right.isEmpty) {
        expect(_entryText(tester), 'backups');
      } else {
        expect(_rowText(right), findsOneWidget);
        expect(_entryText(tester), 'backups\n$right');
      }
      expect(_entrySemantics(tester).label, announced);
      _expectNoWarning(tester);
    }

    testWidgets(
      'a running destination reads backing up with a turning spinner',
      (tester) async {
        final handle = tester.ensureSemantics();
        await _pump(
          tester,
          view: _view(_journal, desktop: [_cloudDest(inProgress: true)]),
        );
        expectRow(
          tester,
          icon: LucideIcons.loaderCircle,
          color: OmColors.info,
          right: 'backing up…',
          announced: 'backups for journal: backing up. open backups',
        );
        final spin = find.descendant(
          of: _entry,
          matching: find.byType(RotationTransition),
        );
        expect(spin, findsOneWidget, reason: 'the icon turns');
        expect(
          tester.binding.transientCallbackCount,
          greaterThan(0),
          reason: 'the spinner is animating',
        );
        final before = tester.widget<RotationTransition>(spin).turns.value;
        await tester.pump(const Duration(milliseconds: 300));
        expect(
          tester.widget<RotationTransition>(spin).turns.value,
          isNot(before),
          reason: 'it has turned',
        );
        handle.dispose();
      },
    );

    testWidgets('the spinner stands still when animations are off', (
      tester,
    ) async {
      tester.platformDispatcher.accessibilityFeaturesTestValue =
          const FakeAccessibilityFeatures(disableAnimations: true);
      addTearDown(
        tester.platformDispatcher.clearAccessibilityFeaturesTestValue,
      );
      await _pump(
        tester,
        view: _view(_journal, desktop: [_cloudDest(inProgress: true)]),
      );
      expect(_rowText('backing up…'), findsOneWidget);
      expect(
        find.descendant(of: _entry, matching: find.byType(RotationTransition)),
        findsOneWidget,
      );
      expect(
        tester.binding.transientCallbackCount,
        0,
        reason: 'no animation with disableAnimations',
      );
    });

    testWidgets(
      'the spinner stops when animations are turned off while it turns',
      (tester) async {
        await _pump(
          tester,
          view: _view(_journal, desktop: [_cloudDest(inProgress: true)]),
        );
        expect(tester.binding.transientCallbackCount, greaterThan(0));
        tester.platformDispatcher.accessibilityFeaturesTestValue =
            const FakeAccessibilityFeatures(disableAnimations: true);
        addTearDown(
          tester.platformDispatcher.clearAccessibilityFeaturesTestValue,
        );
        await _frames(tester);
        expect(tester.binding.transientCallbackCount, 0);
      },
    );

    testWidgets('a too old server running a backup reads backing up', (
      tester,
    ) async {
      final handle = tester.ensureSemantics();
      await _pump(tester, view: tooOld(legacy(inProgress: true)));
      expectRow(
        tester,
        icon: LucideIcons.loaderCircle,
        color: OmColors.info,
        right: 'backing up…',
        announced: 'backups for work: backing up. open backups',
      );
      handle.dispose();
    });

    testWidgets('destinations that never backed up read never', (tester) async {
      final handle = tester.ensureSemantics();
      await _pump(
        tester,
        view: _view(
          _journal,
          desktop: [_cloudDest(status: const BackupStatus())],
        ),
      );
      expectRow(
        tester,
        icon: LucideIcons.archive,
        color: OmColors.fg2,
        right: 'never',
        announced: 'backups for journal: never backed up. open backups',
      );
      handle.dispose();
    });

    testWidgets(
      'a hosted vault with destinations that never ran reads never not off',
      (tester) async {
        await _pump(
          tester,
          view: _view(
            _work,
            server: [_serverDest(status: const BackupStatus())],
          ),
        );
        expect(_rowText('never'), findsOneWidget);
        expect(_rowText('off'), findsNothing);
      },
    );

    testWidgets('a server with no backup directory reads set on nas', (
      tester,
    ) async {
      final handle = tester.ensureSemantics();
      await _pump(
        tester,
        view: _view(_work, serverState: ServerGroupState.notConfigured),
      );
      expectRow(
        tester,
        icon: LucideIcons.archive,
        color: OmColors.fg2,
        right: 'set on nas',
        announced: 'backups for work: set on nas. open backups',
      );
      expect(_rowText('off'), findsNothing);
      handle.dispose();
    });

    testWidgets('a server not yet read shows the label only', (tester) async {
      final handle = tester.ensureSemantics();
      await _pump(
        tester,
        view: _view(_work, serverState: ServerGroupState.nothingKnownYet),
      );
      expectRow(
        tester,
        icon: LucideIcons.archive,
        color: OmColors.fg2,
        right: '',
        announced: 'backups for work: backups. open backups',
      );
      handle.dispose();
    });

    testWidgets(
      'a local vault whose folder is missing reads vault folder not found',
      (tester) async {
        await _pump(
          tester,
          view: _view(
            _journal,
            desktop: [
              _cloudDest(waiting: DestinationWaiting.vaultFolderMissing),
            ],
          ),
        );
        expect(_rowText('vault folder not found'), findsOneWidget);
        expect(_rowText('waiting for nas'), findsNothing);
      },
    );

    testWidgets(
      'a hosted vault waiting only for its folder reads vault folder not found',
      (tester) async {
        await _pump(
          tester,
          view: _view(
            _work,
            desktop: [
              _cloudDest(waiting: DestinationWaiting.vaultFolderMissing),
            ],
          ),
        );
        expect(_rowText('vault folder not found'), findsOneWidget);
        expect(_rowText('waiting for nas'), findsNothing);
      },
    );

    testWidgets(
      'a vault with one ok and one waiting destination reads its age',
      (tester) async {
        final handle = tester.ensureSemantics();
        await _pump(
          tester,
          view: _view(
            _work,
            serverState: ServerGroupState.nothingKnownYet,
            desktop: [
              _cloudDest(
                waiting: DestinationWaiting.serverUnreachable,
                status: _failedStatus(),
              ),
              _cloudDest(
                id: 'd-icloud',
                provider: BackupProvider.icloud,
                account: null,
              ),
            ],
          ),
        );
        expectRow(
          tester,
          icon: LucideIcons.check,
          color: OmColors.accent,
          right: '2 h ago',
          announced:
              'backups for work: last backup today at 14:03. open backups',
        );
        expect(_rowText('waiting for nas'), findsNothing);
        handle.dispose();
      },
    );

    testWidgets('a too old server reads the age of its last backup file', (
      tester,
    ) async {
      final handle = tester.ensureSemantics();
      await _pump(
        tester,
        view: tooOld(
          legacy(
            result: 'created',
            attemptAt: _okAt,
            successAt: _yesterday,
            fileAt: _okAt,
          ),
        ),
      );
      expectRow(
        tester,
        icon: LucideIcons.check,
        color: OmColors.accent,
        right: '2 h ago',
        announced: 'backups for work: last backup today at 14:03. open backups',
      );
      handle.dispose();
    });

    testWidgets('a too old server with only a success time reads that age', (
      tester,
    ) async {
      await _pump(
        tester,
        view: tooOld(legacy(result: 'created', successAt: _okAt)),
      );
      expect(_rowText('2 h ago'), findsOneWidget);
    });

    testWidgets('a too old server with an ok backup reads its age', (
      tester,
    ) async {
      await _pump(
        tester,
        view: tooOld(legacy(result: 'unchanged', fileAt: _okAt)),
      );
      expect(_rowText('2 h ago'), findsOneWidget);
      _expectNoWarning(tester);
    });

    testWidgets('a too old server that never ran reads never', (tester) async {
      final handle = tester.ensureSemantics();
      await _pump(tester, view: tooOld(legacy()));
      expectRow(
        tester,
        icon: LucideIcons.archive,
        color: OmColors.fg2,
        right: 'never',
        announced: 'backups for work: never backed up. open backups',
      );
      expect(_rowText('off'), findsNothing);
      handle.dispose();
    });

    testWidgets('a too old server with no backup directory reads set on nas', (
      tester,
    ) async {
      final handle = tester.ensureSemantics();
      await _pump(tester, view: tooOld(legacy(enabled: false)));
      expectRow(
        tester,
        icon: LucideIcons.archive,
        color: OmColors.fg2,
        right: 'set on nas',
        announced: 'backups for work: set on nas. open backups',
      );
      handle.dispose();
    });

    testWidgets('a too old server not yet read shows the label only', (
      tester,
    ) async {
      final handle = tester.ensureSemantics();
      await _pump(tester, view: tooOld(null));
      expectRow(
        tester,
        icon: LucideIcons.archive,
        color: OmColors.fg2,
        right: '',
        announced: 'backups for work: backups. open backups',
      );
      handle.dispose();
    });

    testWidgets(
      'a too old server whose last backup failed reads nas backup failed',
      (tester) async {
        final handle = tester.ensureSemantics();
        await _pump(
          tester,
          view: tooOld(
            legacy(
              result: 'internal',
              attemptAt: _failedAt,
              successAt: _yesterday,
              fileAt: _yesterday,
            ),
          ),
        );
        _expectWarningRow(tester, 'nas backup failed');
        expect(
          _entrySemantics(tester).label,
          'backups for work: nas backup failed at 14:00. open backups',
        );
        expect(tester.getSemantics(_entry).childrenCount, 0);
        handle.dispose();
      },
    );

    testWidgets('a too old server failure from a day ago announces its day', (
      tester,
    ) async {
      final handle = tester.ensureSemantics();
      await _pump(
        tester,
        view: tooOld(
          legacy(
            result: 'internal',
            attemptAt: _yesterday,
            successAt: _yesterday,
          ),
        ),
      );
      _expectWarningRow(tester, 'nas backup failed');
      expect(
        _entrySemantics(tester).label,
        'backups for work: nas backup failed yesterday at 10:00. open backups',
      );
      handle.dispose();
    });

    testWidgets(
      'a too old server failure with no attempt time announces no time',
      (tester) async {
        final handle = tester.ensureSemantics();
        await _pump(
          tester,
          view: tooOld(legacy(enabled: null, result: 'internal')),
        );
        _expectWarningRow(tester, 'nas backup failed');
        expect(
          _entrySemantics(tester).label,
          'backups for work: nas backup failed. open backups',
        );
        handle.dispose();
      },
    );

    testWidgets('a too old server without a backup directory never warns', (
      tester,
    ) async {
      await _pump(
        tester,
        view: tooOld(
          legacy(enabled: false, result: 'internal', attemptAt: _failedAt),
        ),
      );
      _expectNoWarning(tester);
      expect(_rowText('set on nas'), findsOneWidget);
    });

    testWidgets('a too old server failure beats its running backup', (
      tester,
    ) async {
      await _pump(
        tester,
        view: tooOld(
          legacy(result: 'internal', attemptAt: _failedAt, inProgress: true),
        ),
      );
      _expectWarningRow(tester, 'nas backup failed');
      expect(_rowText('backing up…'), findsNothing);
    });

    testWidgets(
      'a too old server failure shows beside destinations that are fine',
      (tester) async {
        await _pump(
          tester,
          view: tooOld(
            legacy(result: 'internal', attemptAt: _failedAt),
            desktop: [_cloudDest()],
          ),
        );
        _expectWarningRow(tester, 'nas backup failed');
      },
    );

    testWidgets('a destination warning outranks a too old server failure', (
      tester,
    ) async {
      await _pump(
        tester,
        view: tooOld(
          legacy(result: 'internal', attemptAt: _failedAt),
          desktop: [_cloudDest(failed: true)],
        ),
      );
      _expectWarningRow(tester, 'google drive backup failed');
    });
  });

  // ================================================================ AC 7
  group('AC7 the sidebar row at 1.3x text', () {
    testWidgets(
      'the sidebar row lays out without overflow at 1.3x text in every board state',
      (tester) async {
        final states = <(String, VaultBackupsView, String)>[
          (
            'one server failed',
            _oneServerFailed(),
            'nas · /mnt/archive backup failed',
          ),
          ('one cloud failed', _oneCloudFailed(), 'google drive backup failed'),
          ('two of three', _twoOfThreeFailed(), '2 of 3 backups failed'),
          (
            'location missing',
            _locationMissing(),
            'nas · /mnt/archive backup location missing',
          ),
          ('waiting', _waitingOnly(), 'waiting for nas'),
          ('ok', _ok(), '2 h ago'),
        ];
        for (final (state, view, text) in states) {
          await _pump(tester, view: view, textScale: 1.3);
          expect(_rowText(text), findsOneWidget, reason: '$state: "$text"');
          _expectNothingClipped(tester, state);
        }
      },
    );
  });
}
