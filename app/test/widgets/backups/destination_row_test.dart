// WI #214 (U1b, Spec #197 R38-R42, rulings D13, D18, D25, D29, D32, D33):
// the Backups sheet's destination row, its strip and its menu. Copy is the
// Sketch's (`design/196-backup-destinations.sketch`, design pack 214.md and
// the lead's RULINGS-g4.md): where the WI quotes a shorter string, these
// tests assert the Sketch string.
//
// Every time here is a UTC instant. The harness's `utcOffsetAtProvider`
// answers UTC+1 (unless a test passes its own zone), and the FakeClock starts
// at 13:30 UTC, so the row reads "now" as 14:30 today.
import 'dart:convert';
import 'dart:ui' show PointerDeviceKind, Tristate;

import 'package:material_ui/material_ui.dart';
import 'package:flutter/rendering.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:lucide_icons_flutter/lucide_icons.dart';
import 'package:open_memex_app/src/state/backup_controller.dart';
import 'package:open_memex_app/src/state/backup_models.dart';
import 'package:open_memex_app/src/state/backup_schedule.dart';
import 'package:open_memex_app/src/state/vault_ref.dart';
import 'package:open_memex_app/src/theme/colors.dart';
import 'package:open_memex_app/src/widgets/backups/backup_keys.dart';
import 'package:open_memex_app/src/widgets/backups/destination_row.dart';

import '../../support/backup_fakes.dart';
import '../../support/backup_harness.dart';
import '../../support/fake_clock.dart';
import '../../support/font_fetch_hold.dart';

// ---------------------------------------------------------------------------
// Fixtures
// ---------------------------------------------------------------------------

const _hosted = HostedVaultRef('srv-1', 'work');
const _local = LocalVaultRef('/vaults/My Vault');

/// 13:30 UTC: 14:30 at the harness's UTC+1.
final _now = DateTime.utc(2026, 11, 28, 13, 30);

/// A UTC instant in November 2026.
DateTime _utc(int day, int hour, [int minute = 0]) =>
    DateTime.utc(2026, 11, day, hour, minute);

/// The saved vault server `srv-1`, named `nas`.
final Map<String, Object> _prefs = {
  'memex.vault_servers': [
    jsonEncode({
      'id': 'srv-1',
      'name': 'nas',
      'url': 'http://nas.example:7878',
    }),
  ],
};

const _google = CloudPlace(
  provider: BackupProvider.googleDrive,
  account: 'connor@example.com',
  path: '/Volumes/cloud/My Drive/Open Memex Backups',
);

const _icloud = CloudPlace(
  provider: BackupProvider.icloud,
  path: '/Volumes/cloud/iCloud Drive/Open Memex Backups',
);

const _onedrive = CloudPlace(
  provider: BackupProvider.oneDrive,
  account: 'Personal',
  path: '/Volumes/cloud/OneDrive-Personal/Open Memex Backups',
);

ServerPlace _server(String path) => ServerPlace(
  serverName: 'nas',
  locationId: 'loc_0123456789abcdef',
  locationPath: path,
);

const _utcZone = HostedTimeZone(name: 'UTC', utcOffsetMinutes: 0);

/// A last success today at 03:00 (02:00 UTC), 41.0 MB.
final _okToday = BackupStatus(
  lastAttemptAt: _utc(28, 2),
  lastSuccessAt: _utc(28, 2),
  lastResult: 'created',
  lastBytes: 41000000,
);

DestinationView _view({
  String id = 'dest-1',
  BackupPlace place = _google,
  BackupSchedule schedule = const BackupScheduleEveryHours(6),
  bool onlyWhenChanged = true,
  int keep = 14,
  HostedTimeZone? serverTimeZone,
  BackupStatus? status,
  DestinationFailure? failure,
  DestinationWaiting? waiting,
  DateTime? dueSince,
  DateTime? nextRunAt,
  DateTime? retryAt,
  bool overdue = false,
  bool inProgress = false,
  DateTime? startedAt,
  DateTime? asOf,
}) => DestinationView(
  id: id,
  place: place,
  schedule: schedule,
  onlyWhenChanged: onlyWhenChanged,
  keep: keep,
  serverTimeZone: serverTimeZone,
  status: status,
  failure: failure,
  waiting: waiting,
  dueSince: dueSince,
  nextRunAt: nextRunAt,
  retryAt: retryAt,
  overdue: overdue,
  inProgress: inProgress,
  startedAt: startedAt,
  asOf: asOf,
);

// ---------------------------------------------------------------------------
// Pump and finders
// ---------------------------------------------------------------------------

/// Pumps [rows] (each a vault and its row's view) stacked in a column [width]
/// wide (the 568 px row of the Sketch), under the shared backup harness: a
/// FakeClock at [now], the fixed UTC+1 zone unless [utcOffsetAt], and the
/// saved server `nas`.
Future<BackupHarness> _pump(
  WidgetTester tester,
  List<(VaultRef, DestinationView)> rows, {
  DateTime? now,
  UtcOffsetAt? utcOffsetAt,
  double textScale = 1,
  Size surfaceSize = const Size(1200, 1600),
  double width = 568,
}) async {
  if (textScale != 1) {
    tester.platformDispatcher.textScaleFactorTestValue = textScale;
    addTearDown(tester.platformDispatcher.clearTextScaleFactorTestValue);
  }
  return pumpBackupWidget(
    tester,
    Align(
      alignment: Alignment.topCenter,
      child: Padding(
        padding: const EdgeInsets.only(top: 40),
        child: SizedBox(
          width: width,
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              for (final (vault, view) in rows)
                DestinationRow(vault: vault, destination: view),
            ],
          ),
        ),
      ),
    ),
    clock: FakeClock(now ?? _now),
    utcOffsetAt: utcOffsetAt,
    prefs: _prefs,
    surfaceSize: surfaceSize,
  );
}

/// The whole DestinationRow of destination [id], strip included.
Finder _whole(String id) => find.ancestor(
  of: find.byKey(backupDestinationRowKey(id)),
  matching: find.byType(DestinationRow),
);

/// The plain text of every paragraph in [scope] (itself included), icon
/// glyphs left out.
List<String> _texts(WidgetTester tester, Finder scope) => tester
    .widgetList<RichText>(
      find.descendant(
        of: scope,
        matching: find.byType(RichText),
        matchRoot: true,
      ),
    )
    .map((r) => r.text.toPlainText())
    .where((t) => !_isGlyph(t))
    .toList();

/// An icon's private-use glyph.
bool _isGlyph(String text) =>
    text.isNotEmpty && text.runes.every((r) => r >= 0xE000 && r <= 0xF8FF);

/// [scope]'s texts joined with single spaces.
String _joined(WidgetTester tester, Finder scope) =>
    _texts(tester, scope).join(' ').replaceAll(RegExp(r'\s+'), ' ').trim();

/// The fills (box, coloured box or material colour) drawn in [scope].
Set<Color> _fills(WidgetTester tester, Finder scope) {
  final out = <Color>{};
  for (final e
      in find
          .descendant(
            of: scope,
            matching: find.byWidgetPredicate((_) => true),
            matchRoot: true,
          )
          .evaluate()) {
    final w = e.widget;
    if (w is DecoratedBox) {
      final d = w.decoration;
      if (d is BoxDecoration && d.color != null) out.add(d.color!);
    } else if (w is ColoredBox) {
      out.add(w.color);
    } else if (w is Material && w.color != null) {
      out.add(w.color!);
    }
  }
  return out;
}

/// The colour [icon] is drawn in under [scope] (its own, or the icon theme's).
Color? _iconColor(WidgetTester tester, Finder scope, IconData icon) {
  final e = find
      .descendant(of: scope, matching: find.byIcon(icon))
      .evaluate()
      .single;
  return (e.widget as Icon).color ?? IconTheme.of(e).color;
}

/// The paragraph under [scope] whose text is exactly [text].
Finder _paragraph(Finder scope, String text) => find.descendant(
  of: scope,
  matching: find.byWidgetPredicate(
    (w) => w is RichText && w.text.toPlainText() == text,
  ),
);

/// The colour of the paragraph [text] under [scope].
Color? _textColor(WidgetTester tester, Finder scope, String text) =>
    tester.widget<RichText>(_paragraph(scope, text)).text.style?.color;

/// Opens destination [id]'s menu with a tap on its button.
Future<void> _openMenu(WidgetTester tester, String id) async {
  expect(
    find.byKey(backupDestinationMenuKey(id)),
    findsOneWidget,
    reason: 'the row has a menu button',
  );
  await tester.tap(find.byKey(backupDestinationMenuKey(id)));
  await tester.pump();
  await tester.pump(const Duration(milliseconds: 300));
  expect(
    find.byKey(backupsMenuNowKey),
    findsOneWidget,
    reason: 'the menu opened',
  );
}

/// Tabs until the focused node is [key]'s box (same place, similar size).
Future<void> _tabTo(WidgetTester tester, Key key) async {
  expect(find.byKey(key), findsOneWidget);
  final target = tester.getRect(find.byKey(key));
  for (var i = 0; i < 80; i++) {
    await tester.sendKeyEvent(LogicalKeyboardKey.tab);
    await tester.pump();
    final focus = FocusManager.instance.primaryFocus;
    if (focus == null || focus.context == null) continue;
    final r = focus.rect;
    final a = r.width * r.height;
    final b = target.width * target.height;
    if (r.overlaps(target) && a <= 4 * b && b <= 4 * a) return;
  }
  fail('Tab never reached $key');
}

/// The semantics nodes lying inside [scope]'s box (global rects, 2 px
/// slack). Needs `tester.ensureSemantics()`.
List<SemanticsNode> _semanticsIn(WidgetTester tester, Finder scope) {
  final box = tester.getRect(scope).inflate(2);
  var root = tester.getSemantics(find.byType(Scaffold));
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

/// Whether [inner] lies inside [outer] (0.5 px slack).
bool _inside(Rect inner, Rect outer) {
  final o = outer.inflate(0.5);
  return o.contains(inner.topLeft) && o.contains(inner.bottomRight);
}

/// The calls that remove or rewrite a destination.
List<FakeBackupsCall> _edits(FakeBackupsController backups) => backups.calls
    .where(
      (c) => const {
        'removeDesktopDestination',
        'saveServerDestinations',
        'updateDesktopDestination',
        'addDesktopDestination',
      }.contains(c.method),
    )
    .toList();

/// Pumps one server row that re-builds with every new value of [view],
/// inside an `Actions` that records the `DismissIntent`s the row lets
/// through to the sheet. Returns that record.
Future<List<DismissIntent>> _pumpSwappable(
  WidgetTester tester,
  ValueNotifier<DestinationView> view,
) async {
  final dismissed = <DismissIntent>[];
  await pumpBackupWidget(
    tester,
    Actions(
      actions: <Type, Action<Intent>>{
        DismissIntent: CallbackAction<DismissIntent>(
          onInvoke: (intent) {
            dismissed.add(intent);
            return null;
          },
        ),
      },
      child: Align(
        alignment: Alignment.topCenter,
        child: Padding(
          padding: const EdgeInsets.only(top: 40),
          child: SizedBox(
            width: 568,
            child: ValueListenableBuilder<DestinationView>(
              valueListenable: view,
              builder: (context, v, _) =>
                  DestinationRow(vault: _hosted, destination: v),
            ),
          ),
        ),
      ),
    ),
    clock: FakeClock(_now),
    prefs: _prefs,
    surfaceSize: const Size(1200, 1600),
  );
  return dismissed;
}

void main() {
  holdFontFetches();

  // -------------------------------------------------------------------------
  // AC1 (R38, R39, R41): titles and schedule lines
  // -------------------------------------------------------------------------
  group('AC1 titles and schedule lines', () {
    testWidgets(
      'row titles, icons and schedule lines for every schedule form',
      (tester) async {
        final cases =
            <
              (
                VaultRef,
                DestinationView,
                String title,
                String line,
                IconData icon,
              )
            >[
              (
                _local,
                _view(
                  id: 'ic',
                  place: _icloud,
                  schedule: const BackupScheduleEveryHours(6),
                  onlyWhenChanged: true,
                  keep: 14,
                ),
                'iCloud Drive',
                'every 6 hours · when changed · keep 14',
                LucideIcons.cloud,
              ),
              (
                _local,
                _view(
                  id: 'gd',
                  place: _google,
                  schedule: const BackupScheduleDaily(BackupWallTime(3, 0)),
                  onlyWhenChanged: true,
                  keep: 30,
                ),
                'Google Drive · connor@example.com',
                'daily at 03:00 · when changed · keep 30',
                LucideIcons.cloud,
              ),
              (
                _local,
                _view(
                  id: 'od',
                  place: _onedrive,
                  schedule: const BackupScheduleWeekly(
                    BackupWeekday.sun,
                    BackupWallTime(21, 0),
                  ),
                  onlyWhenChanged: false,
                  keep: 52,
                ),
                'OneDrive · Personal',
                'weekly on sunday at 21:00 · keep 52',
                LucideIcons.cloud,
              ),
              (
                _local,
                _view(
                  id: 'fo',
                  place: const FolderPlace('/Volumes/archive/backups'),
                  schedule: const BackupScheduleOff(),
                  onlyWhenChanged: false,
                  keep: 10,
                ),
                'backups',
                'off · only when I press back up now · keep 10',
                LucideIcons.folder,
              ),
              (
                _hosted,
                _view(
                  id: 's1',
                  place: _server('/backups'),
                  schedule: const BackupScheduleDaily(BackupWallTime(3, 0)),
                  onlyWhenChanged: true,
                  keep: 30,
                  serverTimeZone: _utcZone,
                ),
                'nas · /backups',
                'daily at 03:00 nas time (UTC) · when changed · keep 30',
                LucideIcons.server,
              ),
              (
                _hosted,
                _view(
                  id: 's2',
                  place: _server('/mnt/archive'),
                  schedule: const BackupScheduleDaily(BackupWallTime(2, 0)),
                  onlyWhenChanged: false,
                  keep: 90,
                  serverTimeZone: _utcZone,
                ),
                'nas · /mnt/archive',
                'daily at 02:00 nas time (UTC) · keep 90',
                LucideIcons.server,
              ),
              (
                _hosted,
                _view(
                  id: 's3',
                  place: _server('/srv/same-zone'),
                  schedule: const BackupScheduleEveryHours(4),
                  onlyWhenChanged: true,
                  keep: 14,
                ),
                'nas · /srv/same-zone',
                'every 4 hours · when changed · keep 14',
                LucideIcons.server,
              ),
            ];
        await _pump(tester, [for (final c in cases) (c.$1, c.$2)]);

        for (final (_, view, title, line, icon) in cases) {
          final row = find.byKey(backupDestinationRowKey(view.id));
          expect(row, findsOneWidget, reason: '${view.id}: its row Key');
          final texts = _texts(tester, row);
          expect(texts, contains(title), reason: '${view.id}: title');
          expect(texts, contains(line), reason: '${view.id}: schedule line');
          expect(
            find.descendant(of: row, matching: find.byIcon(icon)),
            findsOneWidget,
            reason: '${view.id}: leading icon',
          );
        }
        // "· when changed" only when only-when-changed is on.
        for (final id in ['od', 'fo', 's2']) {
          expect(
            _joined(tester, _whole(id)),
            isNot(contains('when changed')),
            reason: '$id has only-when-changed off',
          );
        }
        // Same zone as this computer: no "nas time".
        expect(_joined(tester, _whole('s3')), isNot(contains('nas time')));
      },
    );

    testWidgets('weekly schedule lines spell out the whole day', (
      tester,
    ) async {
      const days = {
        BackupWeekday.mon: 'monday',
        BackupWeekday.tue: 'tuesday',
        BackupWeekday.wed: 'wednesday',
        BackupWeekday.thu: 'thursday',
        BackupWeekday.fri: 'friday',
        BackupWeekday.sat: 'saturday',
        BackupWeekday.sun: 'sunday',
      };
      await _pump(tester, [
        for (final day in days.keys)
          (
            _local,
            _view(
              id: 'w-${day.name}',
              place: FolderPlace('/Volumes/disk-${day.name}/backups'),
              schedule: BackupScheduleWeekly(day, const BackupWallTime(9, 5)),
              onlyWhenChanged: false,
              keep: 52,
            ),
          ),
      ]);

      for (final MapEntry(key: day, value: name) in days.entries) {
        expect(
          _texts(tester, find.byKey(backupDestinationRowKey('w-${day.name}'))),
          contains('weekly on $name at 09:05 · keep 52'),
          reason: day.name,
        );
      }
    });

    testWidgets('every N hours lines use the hour count', (tester) async {
      const hours = [2, 3, 8, 12, 24];
      await _pump(tester, [
        for (final n in hours)
          (
            _local,
            _view(
              id: 'h$n',
              place: FolderPlace('/Volumes/disk-$n/backups'),
              schedule: BackupScheduleEveryHours(n),
              onlyWhenChanged: false,
              keep: 7,
            ),
          ),
      ]);

      for (final n in hours) {
        expect(
          _texts(tester, find.byKey(backupDestinationRowKey('h$n'))),
          contains('every $n hours · keep 7'),
        );
      }
    });
  });

  // -------------------------------------------------------------------------
  // AC2 (R39, R26, D33): the failure strip
  // -------------------------------------------------------------------------
  group('AC2 failure strip', () {
    testWidgets('failed cloud row shows the A5 strip with its retry time', (
      tester,
    ) async {
      await _pump(tester, [
        (
          _local,
          _view(
            status: BackupStatus(
              lastAttemptAt: _utc(28, 13),
              lastSuccessAt: _utc(28, 2),
              lastResult: 'backup_destination_unavailable',
              lastError: 'the folder is gone',
              lastBytes: 41000000,
            ),
            failure: DestinationFailure(
              code: 'backup_destination_unavailable',
              message: 'the folder is gone',
              at: _utc(28, 13),
            ),
            retryAt: _utc(28, 14),
            nextRunAt: _utc(28, 14),
          ),
        ),
      ]);

      final strip = find.byKey(backupDestinationStripKey('dest-1'));
      expect(strip, findsOneWidget);
      expect(
        _joined(tester, strip),
        "can't write to Open Memex Backups in google drive. check that it's "
        'still there and connected. last good backup: today at 03:00 · '
        '41.0 MB. tries again at 15:00.',
      );
      // D13: the row container's Key leaves the strip out.
      expect(
        find.descendant(
          of: find.byKey(backupDestinationRowKey('dest-1')),
          matching: strip,
        ),
        findsNothing,
      );
      // Failure tint: dangerBg, the danger triangle.
      final fills = _fills(tester, strip);
      expect(fills, contains(OmColors.dangerBg));
      expect(fills, isNot(contains(OmColors.warnBg)));
      expect(
        _iconColor(tester, strip, LucideIcons.triangleAlert),
        OmColors.danger,
      );
      // The right side: "failed at 14:00", its triangle in fg1 (not danger).
      final status = find.byKey(backupDestinationStatusKey('dest-1'));
      expect(_joined(tester, status), 'failed at 14:00');
      expect(
        _iconColor(tester, status, LucideIcons.triangleAlert),
        OmColors.fg1,
      );
    });

    testWidgets('failed row with schedule off has no tries again', (
      tester,
    ) async {
      await _pump(tester, [
        (
          _local,
          _view(
            place: const FolderPlace('/Volumes/usb-disk/backups'),
            schedule: const BackupScheduleOff(),
            onlyWhenChanged: false,
            keep: 10,
            status: BackupStatus(
              lastAttemptAt: _utc(28, 13),
              lastSuccessAt: _utc(27, 16, 40),
              lastResult: 'backup_destination_unavailable',
              lastBytes: 40800000,
            ),
            failure: DestinationFailure(
              code: 'backup_destination_unavailable',
              at: _utc(28, 13),
            ),
          ),
        ),
      ]);

      final strip = find.byKey(backupDestinationStripKey('dest-1'));
      expect(strip, findsOneWidget);
      expect(
        _joined(tester, strip),
        "can't write to /Volumes/usb-disk/backups. check that the disk is "
        'connected. last good backup: yesterday at 17:40 · 40.8 MB.',
      );
      expect(_joined(tester, _whole('dest-1')), isNot(contains('tries again')));
    });

    testWidgets('failed server row names the server path in its strip', (
      tester,
    ) async {
      await _pump(tester, [
        (
          _hosted,
          _view(
            place: _server('/mnt/archive'),
            schedule: const BackupScheduleDaily(BackupWallTime(3, 0)),
            keep: 30,
            serverTimeZone: _utcZone,
            status: BackupStatus(
              lastAttemptAt: _utc(28, 13),
              lastSuccessAt: _utc(27, 2),
              lastResult: 'backup_destination_unavailable',
              lastBytes: 18500000,
            ),
            failure: DestinationFailure(
              code: 'backup_destination_unavailable',
              at: _utc(28, 13),
            ),
            retryAt: _utc(28, 14),
          ),
        ),
      ]);

      expect(
        _joined(tester, find.byKey(backupDestinationStripKey('dest-1'))),
        "nas can't write to /mnt/archive/work. check that the disk is "
        'mounted on nas and writable. last good backup: yesterday at 03:00 · '
        '18.5 MB. tries again at 15:00.',
      );
    });

    // D33: the failures kept in memory (A4a #211's public codes; matched by
    // their string values until #211 is on main).
    for (final (name, code, message, copy)
        in <(String, String, String?, String)>[
          (
            'in-memory failure binary_not_found shows its copy in the strip',
            'binary_not_found',
            null,
            'memex binary not found',
          ),
          (
            'in-memory failure memex_too_old shows its copy in the strip',
            'memex_too_old',
            null,
            'this memex is too old to make backups',
          ),
          (
            'in-memory failure backup_timed_out shows its copy in the strip',
            'backup_timed_out',
            'the backup was stopped after 45 minutes',
            'the backup was stopped after 45 minutes',
          ),
        ]) {
      testWidgets(name, (tester) async {
        await _pump(tester, [
          (
            _local,
            _view(
              status: _okToday,
              failure: DestinationFailure(
                code: code,
                message: message,
                at: _utc(28, 13),
                recorded: false,
              ),
              retryAt: _utc(28, 14),
            ),
          ),
        ]);

        final strip = find.byKey(backupDestinationStripKey('dest-1'));
        expect(strip, findsOneWidget);
        final text = _joined(tester, strip);
        expect(text, startsWith(copy));
        expect(text, contains('tries again at 15:00'));
        expect(
          _joined(tester, find.byKey(backupDestinationStatusKey('dest-1'))),
          'failed at 14:00',
        );
      });
    }

    testWidgets('never-run hosted destination shows no failure strip', (
      tester,
    ) async {
      // D32: a hosted destination that never ran (null last result) is due,
      // not failed.
      await _pump(tester, [(_hosted, _view(status: const BackupStatus()))]);

      expect(
        _joined(tester, find.byKey(backupDestinationStatusKey('dest-1'))),
        'no backup yet',
      );
      expect(find.byKey(backupDestinationStripKey('dest-1')), findsNothing);
      expect(_joined(tester, _whole('dest-1')), isNot(contains('failed')));
    });
  });

  // -------------------------------------------------------------------------
  // AC3 (R23, D25, D29): waiting and location missing
  // -------------------------------------------------------------------------
  group('AC3 waiting and location missing', () {
    testWidgets('waiting row shows the waiting strip, not a failure', (
      tester,
    ) async {
      await _pump(tester, [
        (
          _hosted,
          _view(
            id: 'plain',
            status: _okToday,
            waiting: DestinationWaiting.serverUnreachable,
            dueSince: _utc(28, 8),
          ),
        ),
        // A failure kept from before the server stopped answering: waiting
        // still wins (R23).
        (
          _hosted,
          _view(
            id: 'kept',
            place: _onedrive,
            status: _okToday,
            failure: DestinationFailure(
              code: 'backup_destination_unavailable',
              at: _utc(28, 7),
            ),
            waiting: DestinationWaiting.serverUnreachable,
            dueSince: _utc(28, 8),
          ),
        ),
      ]);

      for (final id in ['plain', 'kept']) {
        final strip = find.byKey(backupDestinationStripKey(id));
        expect(strip, findsOneWidget, reason: id);
        expect(
          _joined(tester, strip),
          'waiting for nas to answer · due since 09:00',
          reason: id,
        );
        final fills = _fills(tester, strip);
        expect(fills, contains(OmColors.warnBg), reason: id);
        expect(fills, isNot(contains(OmColors.dangerBg)), reason: id);
        expect(
          _iconColor(tester, strip, LucideIcons.hourglass),
          OmColors.warn,
          reason: id,
        );
        final whole = _whole(id);
        expect(
          find.descendant(
            of: whole,
            matching: find.byIcon(LucideIcons.triangleAlert),
          ),
          findsNothing,
          reason: '$id: nothing failure-styled',
        );
        expect(_fills(tester, whole), isNot(contains(OmColors.dangerBg)));
        expect(_joined(tester, whole), isNot(contains('failed')));
        expect(
          _joined(tester, find.byKey(backupDestinationStatusKey(id))),
          'waiting',
          reason: id,
        );
        expect(_texts(tester, whole), contains('last: today at 03:00'));
      }
    });

    testWidgets(
      'vault folder missing row shows the waiting strip with due since',
      (tester) async {
        await _pump(tester, [
          (
            _local,
            _view(
              place: const FolderPlace('/Volumes/archive/backups'),
              status: _okToday,
              waiting: DestinationWaiting.vaultFolderMissing,
              dueSince: _utc(28, 2),
            ),
          ),
        ]);

        final strip = find.byKey(backupDestinationStripKey('dest-1'));
        expect(strip, findsOneWidget);
        expect(
          _joined(tester, strip),
          'vault folder not found · due since 03:00',
        );
        expect(_fills(tester, strip), contains(OmColors.warnBg));
        expect(
          _fills(tester, _whole('dest-1')),
          isNot(contains(OmColors.dangerBg)),
        );
      },
    );

    // D25, D29 Q1: keyed on last_result alone, with or without a failure.
    for (final (name, failure) in <(String, DestinationFailure?)>[
      (
        'location missing row shows the warn strip without failed at or tries again',
        null,
      ),
      (
        'location missing row with a failure shows the warn strip without failed at',
        const DestinationFailure(
          code: 'backup_location_missing',
          message: 'backup location /mnt/old-disk is missing',
        ),
      ),
    ]) {
      testWidgets(name, (tester) async {
        await _pump(tester, [
          (
            _hosted,
            _view(
              place: _server('/mnt/old-disk'),
              schedule: const BackupScheduleDaily(BackupWallTime(3, 0)),
              serverTimeZone: _utcZone,
              // The server keeps the stored times (D25).
              status: BackupStatus(
                lastAttemptAt: _utc(27, 2),
                lastSuccessAt: _utc(27, 2),
                lastResult: 'backup_location_missing',
                lastError: 'backup location /mnt/old-disk is missing',
              ),
              failure: failure,
            ),
          ),
        ]);

        final strip = find.byKey(backupDestinationStripKey('dest-1'));
        expect(strip, findsOneWidget);
        expect(
          _joined(tester, strip),
          "nas can't find its backup location /mnt/old-disk",
        );
        final fills = _fills(tester, strip);
        expect(fills, contains(OmColors.warnBg));
        expect(fills, isNot(contains(OmColors.dangerBg)));
        final all = _joined(tester, _whole('dest-1'));
        expect(all, isNot(contains('failed at')));
        expect(all, isNot(contains('tries again')));
      });
    }
  });

  // -------------------------------------------------------------------------
  // AC4 (R24, R25, P4): vault gone and too-old server
  // -------------------------------------------------------------------------
  group('AC4 vault gone and too old', () {
    testWidgets(
      'vault gone row shows the no vault named strip with its retry',
      (tester) async {
        await _pump(tester, [
          (
            _hosted,
            _view(
              status: BackupStatus(
                lastAttemptAt: _utc(28, 13),
                lastSuccessAt: _utc(28, 2),
                lastResult: 'vault_not_found',
                lastBytes: 41000000,
              ),
              failure: DestinationFailure(
                code: 'vault_not_found',
                message:
                    'the vault server at http://nas.example:7878 has no vault '
                    'named work',
                at: _utc(28, 13),
              ),
              retryAt: _utc(28, 14),
              nextRunAt: _utc(28, 18),
            ),
          ),
        ]);

        final strip = find.byKey(backupDestinationStripKey('dest-1'));
        expect(strip, findsOneWidget);
        expect(
          _joined(tester, strip),
          'nas has no vault named work any more · tries again at 15:00',
        );
        expect(_fills(tester, strip), contains(OmColors.dangerBg));
        expect(
          _joined(tester, find.byKey(backupDestinationStatusKey('dest-1'))),
          'failed at 14:00',
        );
      },
    );

    testWidgets('too old desktop row shows update memex on the server', (
      tester,
    ) async {
      await _pump(tester, [
        (
          _hosted,
          _view(
            status: BackupStatus(
              lastAttemptAt: _utc(28, 13),
              lastResult: 'server_too_old',
              lastError:
                  'memex on the vault server at http://nas.example:7878 is '
                  'too old to send backups; update it',
            ),
            failure: DestinationFailure(
              code: 'server_too_old',
              message:
                  'memex on the vault server at http://nas.example:7878 is '
                  'too old to send backups; update it',
              at: _utc(28, 13),
            ),
            retryAt: _utc(28, 14),
          ),
        ),
      ]);

      final strip = find.byKey(backupDestinationStripKey('dest-1'));
      expect(strip, findsOneWidget);
      expect(
        _joined(tester, strip),
        'update memex on nas to back up to this computer. no good backup '
        'here yet. tries again at 15:00.',
      );
      expect(_fills(tester, strip), contains(OmColors.dangerBg));
    });
  });

  // -------------------------------------------------------------------------
  // AC5 (R39, R41, D32): next run, in this computer's zone
  // -------------------------------------------------------------------------
  group('AC5 next run', () {
    testWidgets('next run reads today at 15:00', (tester) async {
      await _pump(tester, [
        (_local, _view(id: 'a', status: _okToday, nextRunAt: _utc(28, 14))),
        (
          _local,
          _view(
            id: 'b',
            place: _onedrive,
            schedule: const BackupScheduleDaily(BackupWallTime(3, 0)),
            status: _okToday,
            nextRunAt: _utc(29, 2),
          ),
        ),
      ]);

      expect(
        _joined(tester, find.byKey(backupDestinationNextKey('a'))),
        'next: today at 15:00',
      );
      expect(
        _joined(tester, find.byKey(backupDestinationNextKey('b'))),
        'next: tomorrow at 03:00',
      );
    });

    testWidgets('overdue desktop row reads when open memex next runs', (
      tester,
    ) async {
      await _pump(tester, [
        (
          _local,
          _view(
            place: const FolderPlace('/Volumes/archive/backups'),
            schedule: const BackupScheduleDaily(BackupWallTime(3, 0)),
            status: BackupStatus(
              lastAttemptAt: _utc(27, 2),
              lastSuccessAt: _utc(27, 2),
              lastResult: 'created',
            ),
            overdue: true,
            nextRunAt: _utc(28, 2),
          ),
        ),
      ]);

      expect(
        _joined(tester, find.byKey(backupDestinationNextKey('dest-1'))),
        'next: when open memex next runs',
      );
    });

    testWidgets('no next run text when the view has no next run', (
      tester,
    ) async {
      // D32: a corrupt timestamp leaves nextRunAt null: no next-run text.
      await _pump(tester, [
        (_local, _view(id: 'set', status: _okToday, nextRunAt: _utc(29, 2))),
        (
          _local,
          _view(
            id: 'none',
            place: _onedrive,
            schedule: const BackupScheduleDaily(BackupWallTime(3, 0)),
            status: _okToday,
          ),
        ),
      ]);

      expect(
        _joined(tester, find.byKey(backupDestinationNextKey('set'))),
        'next: tomorrow at 03:00',
      );
      expect(_joined(tester, find.byKey(backupDestinationNextKey('none'))), '');
      expect(_joined(tester, _whole('none')), isNot(contains('next:')));
    });

    testWidgets('times read in the injected zone, not the machine zone', (
      tester,
    ) async {
      // UTC+05:30: 13:30 UTC is 19:00.
      await _pump(tester, [
        (
          _local,
          _view(
            status: _okToday,
            failure: DestinationFailure(
              code: 'backup_destination_unavailable',
              at: _utc(28, 13),
            ),
            retryAt: _utc(28, 14),
            nextRunAt: _utc(28, 14),
          ),
        ),
      ], utcOffsetAt: (_) => const Duration(hours: 5, minutes: 30));

      expect(
        _joined(tester, find.byKey(backupDestinationNextKey('dest-1'))),
        'next: today at 19:30',
      );
      expect(
        _joined(tester, find.byKey(backupDestinationStatusKey('dest-1'))),
        'failed at 18:30',
      );
      expect(
        _joined(tester, find.byKey(backupDestinationStripKey('dest-1'))),
        "can't write to Open Memex Backups in google drive. check that it's "
        'still there and connected. last good backup: today at 07:30 · '
        '41.0 MB. tries again at 19:30.',
      );
    });

    testWidgets(
      'next run and last success read in the injected zone across midnight',
      (tester) async {
        // 23:30 UTC on the 28th is 00:30 on the 29th at UTC+1.
        await _pump(tester, [
          (
            _local,
            _view(
              schedule: const BackupScheduleDaily(BackupWallTime(3, 0)),
              status: BackupStatus(
                lastAttemptAt: _utc(28, 22, 30),
                lastSuccessAt: _utc(28, 22, 30),
                lastResult: 'created',
              ),
              nextRunAt: _utc(29, 2),
            ),
          ),
        ], now: _utc(28, 23, 30));

        expect(
          _joined(tester, find.byKey(backupDestinationNextKey('dest-1'))),
          'next: today at 03:00',
        );
        expect(
          _joined(tester, find.byKey(backupDestinationStatusKey('dest-1'))),
          'yesterday at 23:30',
        );
      },
    );

    testWidgets('times convert per instant across a daylight saving change', (
      tester,
    ) async {
      // A zone at UTC+2 until 01:00 UTC on 25 Oct 2026, UTC+1 after.
      final change = DateTime.utc(2026, 10, 25, 1);
      await _pump(
        tester,
        [
          (
            _local,
            _view(
              schedule: const BackupScheduleDaily(BackupWallTime(3, 0)),
              status: BackupStatus(
                lastAttemptAt: DateTime.utc(2026, 10, 25, 0, 30),
                lastSuccessAt: DateTime.utc(2026, 10, 25, 0, 30),
                lastResult: 'created',
              ),
              nextRunAt: DateTime.utc(2026, 10, 26, 2),
            ),
          ),
        ],
        now: DateTime.utc(2026, 10, 25, 12),
        utcOffsetAt: (t) => t.isBefore(change)
            ? const Duration(hours: 2)
            : const Duration(hours: 1),
      );

      expect(
        _joined(tester, find.byKey(backupDestinationStatusKey('dest-1'))),
        'today at 02:30',
      );
      expect(
        _joined(tester, find.byKey(backupDestinationNextKey('dest-1'))),
        'next: tomorrow at 03:00',
      );
    });
  });

  // -------------------------------------------------------------------------
  // The right side's last attempt (board A4 · 2)
  // -------------------------------------------------------------------------
  group('last attempt', () {
    testWidgets('a good last backup reads its time beside the accent check', (
      tester,
    ) async {
      await _pump(tester, [(_local, _view(status: _okToday))]);

      final status = find.byKey(backupDestinationStatusKey('dest-1'));
      expect(_joined(tester, status), 'today at 03:00');
      expect(_iconColor(tester, status, LucideIcons.check), OmColors.accent);
      expect(find.byKey(backupDestinationStripKey('dest-1')), findsNothing);
    });

    testWidgets('a running row reads backing up and when it started', (
      tester,
    ) async {
      await _pump(tester, [
        (
          _local,
          _view(
            status: _okToday,
            inProgress: true,
            startedAt: _utc(28, 13, 20),
          ),
        ),
      ]);

      final status = find.byKey(backupDestinationStatusKey('dest-1'));
      expect(_joined(tester, status), 'backing up…');
      expect(
        find.descendant(
          of: status,
          matching: find.byIcon(LucideIcons.loaderCircle),
        ),
        findsOneWidget,
      );
      expect(_texts(tester, _whole('dest-1')), contains('started 14:20'));
    });

    testWidgets('a row that never ran reads no backup yet', (tester) async {
      await _pump(tester, [(_local, _view())]);

      expect(
        _joined(tester, find.byKey(backupDestinationStatusKey('dest-1'))),
        'no backup yet',
      );
    });
  });

  // -------------------------------------------------------------------------
  // AC6 (R42, D29 Q4): offline server rows have no menu
  // -------------------------------------------------------------------------
  group('AC6 offline server row', () {
    testWidgets('offline server row has no menu button', (tester) async {
      await _pump(tester, [
        (
          _hosted,
          _view(
            id: 'online',
            place: _server('/backups'),
            schedule: const BackupScheduleDaily(BackupWallTime(3, 0)),
            status: _okToday,
          ),
        ),
        (
          _hosted,
          _view(
            id: 'offline',
            place: _server('/mnt/archive'),
            schedule: const BackupScheduleDaily(BackupWallTime(3, 0)),
            status: _okToday,
            asOf: _utc(28, 7, 55),
          ),
        ),
      ]);

      expect(find.byKey(backupDestinationMenuKey('online')), findsOneWidget);
      expect(find.byKey(backupDestinationRowKey('offline')), findsOneWidget);
      expect(find.byKey(backupDestinationMenuKey('offline')), findsNothing);
      // It keeps the last-known status.
      expect(
        _joined(tester, find.byKey(backupDestinationStatusKey('offline'))),
        'today at 03:00',
      );
    });
  });

  // -------------------------------------------------------------------------
  // AC7 (R40, D18): the menu
  // -------------------------------------------------------------------------
  group('AC7 menu', () {
    testWidgets('menu offers back up now, edit and remove', (tester) async {
      await _pump(tester, [(_local, _view(status: _okToday))]);
      await _openMenu(tester, 'dest-1');

      final now = find.byKey(backupsMenuNowKey);
      final edit = find.byKey(backupsMenuEditKey);
      final remove = find.byKey(backupsMenuRemoveKey);
      expect(_joined(tester, now), 'back up now');
      expect(_joined(tester, edit), 'edit…');
      expect(_joined(tester, remove), 'remove…');
      expect(_textColor(tester, now, 'back up now'), OmColors.fg0);
      expect(_textColor(tester, edit, 'edit…'), OmColors.fg0);
      expect(_textColor(tester, remove, 'remove…'), OmColors.danger);
      // In that order, top to bottom.
      expect(tester.getRect(now).top, lessThan(tester.getRect(edit).top));
      expect(tester.getRect(edit).top, lessThan(tester.getRect(remove).top));
    });

    testWidgets(
      'back up now calls the per-destination action once for two presses in one frame',
      (tester) async {
        final h = await _pump(tester, [
          (_hosted, _view(id: 'gd-1', status: _okToday)),
        ]);
        final backups = h.backups!;
        await _openMenu(tester, 'gd-1');
        final hold = backups.holdBackUpNow();

        await tester.tap(find.byKey(backupsMenuNowKey));
        await tester.tap(find.byKey(backupsMenuNowKey), warnIfMissed: false);

        final calls = backups.callsTo('backUpDestinationNow');
        expect(calls, hasLength(1));
        expect(calls.single.vault, _hosted);
        expect(calls.single.argument, 'gd-1');
        expect(backups.callsTo('backUpNow'), isEmpty, reason: 'not vault-wide');

        hold.complete();
        await tester.pump();
        await tester.pump(const Duration(milliseconds: 300));

        // The guard lets go once the action ends: a later press runs again.
        if (find.byKey(backupsMenuNowKey).evaluate().isEmpty) {
          await _openMenu(tester, 'gd-1');
        }
        await tester.tap(find.byKey(backupsMenuNowKey));
        await tester.pump();
        expect(backups.callsTo('backUpDestinationNow'), hasLength(2));
      },
    );

    testWidgets('back up now ignores Enter key repeats', (tester) async {
      final h = await _pump(tester, [(_local, _view(status: _okToday))]);
      await _openMenu(tester, 'dest-1');
      await _tabTo(tester, backupsMenuNowKey);

      await tester.sendKeyDownEvent(LogicalKeyboardKey.enter);
      await tester.pump();
      for (var i = 0; i < 3; i++) {
        await tester.sendKeyRepeatEvent(LogicalKeyboardKey.enter);
        await tester.pump();
      }
      await tester.sendKeyUpEvent(LogicalKeyboardKey.enter);
      await tester.pump();

      final calls = h.backups!.callsTo('backUpDestinationNow');
      expect(calls, hasLength(1));
      expect(calls.single.argument, 'dest-1');
    });

    testWidgets('menu button ignores Enter key repeats', (tester) async {
      final h = await _pump(tester, [(_local, _view(status: _okToday))]);
      await _tabTo(tester, backupDestinationMenuKey('dest-1'));

      await tester.sendKeyDownEvent(LogicalKeyboardKey.enter);
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 300));
      expect(find.byKey(backupsMenuNowKey), findsOneWidget, reason: 'opened');
      for (var i = 0; i < 2; i++) {
        await tester.sendKeyRepeatEvent(LogicalKeyboardKey.enter);
        await tester.pump();
        await tester.pump(const Duration(milliseconds: 300));
        expect(
          find.byKey(backupsMenuNowKey),
          findsOneWidget,
          reason: 'repeat ${i + 1} leaves the menu open',
        );
      }
      await tester.sendKeyUpEvent(LogicalKeyboardKey.enter);
      await tester.pump();

      expect(h.backups!.callsTo('backUpDestinationNow'), isEmpty);
    });

    testWidgets('edit routes to the edit page of this destination', (
      tester,
    ) async {
      final h = await _pump(tester, [
        (_local, _view(id: 'od-7', place: _onedrive)),
      ]);
      final sub = h.container.listen(backupSheetRouteProvider, (_, _) {});
      addTearDown(sub.close);
      expect(h.read(backupSheetRouteProvider), const BackupSheetList());

      await _openMenu(tester, 'od-7');
      await tester.tap(find.byKey(backupsMenuEditKey));
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 300));

      expect(h.read(backupSheetRouteProvider), const BackupSheetEdit('od-7'));
      expect(_edits(h.backups!), isEmpty);
      expect(h.backups!.callsTo('backUpDestinationNow'), isEmpty);
    });

    testWidgets('remove opens the remove dialog and cancel changes nothing', (
      tester,
    ) async {
      final h = await _pump(tester, [(_local, _view(status: _okToday))]);
      final sub = h.container.listen(backupSheetRouteProvider, (_, _) {});
      addTearDown(sub.close);

      await _openMenu(tester, 'dest-1');
      await tester.tap(find.byKey(backupsMenuRemoveKey));
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 400));

      expect(find.byKey(backupsRemoveDialogKey), findsOneWidget);

      await tester.tap(find.byKey(backupsRemoveCancelKey));
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 400));

      expect(find.byKey(backupsRemoveDialogKey), findsNothing);
      expect(_edits(h.backups!), isEmpty);
      expect(h.backups!.callsTo('backUpDestinationNow'), isEmpty);
      expect(h.read(backupSheetRouteProvider), const BackupSheetList());
      expect(find.byKey(backupDestinationRowKey('dest-1')), findsOneWidget);
    });

    testWidgets(
      'the menu button owns its hit box and the row body has no action',
      (tester) async {
        final h = await _pump(tester, [(_local, _view(status: _okToday))]);
        final sub = h.container.listen(backupSheetRouteProvider, (_, _) {});
        addTearDown(sub.close);

        // The row body: its title, and its middle.
        await tester.tap(
          _paragraph(
            find.byType(DestinationRow),
            'Google Drive · connor@example.com',
          ),
          warnIfMissed: false,
        );
        await tester.pump();
        await tester.tap(
          find.byKey(backupDestinationRowKey('dest-1')),
          warnIfMissed: false,
        );
        await tester.pump();
        expect(find.byKey(backupsMenuNowKey), findsNothing);
        expect(h.backups!.calls, isEmpty);
        expect(h.read(backupSheetRouteProvider), const BackupSheetList());

        // The menu button's Key wraps its hit box: a press at its very corner
        // opens the menu.
        final menu = find.byKey(backupDestinationMenuKey('dest-1'));
        expect(menu, findsOneWidget);
        await tester.tapAt(tester.getTopLeft(menu) + const Offset(1, 1));
        await tester.pump();
        await tester.pump(const Duration(milliseconds: 300));
        expect(find.byKey(backupsMenuNowKey), findsOneWidget);
      },
    );
  });

  // -------------------------------------------------------------------------
  // AC8 (R40): back up now while running
  // -------------------------------------------------------------------------
  group('AC8 running', () {
    testWidgets(
      'while running the menu back up now is disabled and reads backing up',
      (tester) async {
        final handle = tester.ensureSemantics();
        final h = await _pump(tester, [
          (
            _local,
            _view(
              status: _okToday,
              inProgress: true,
              startedAt: _utc(28, 13, 20),
            ),
          ),
        ]);
        final sub = h.container.listen(backupSheetRouteProvider, (_, _) {});
        addTearDown(sub.close);
        await _openMenu(tester, 'dest-1');

        final now = find.byKey(backupsMenuNowKey);
        expect(_joined(tester, now), 'backing up…');
        expect(_textColor(tester, now, 'backing up…'), OmColors.fg2);
        final nodes = _semanticsIn(
          tester,
          now,
        ).where((n) => n.label.contains('backing up…')).toList();
        expect(nodes, isNotEmpty);
        expect(
          nodes.any(
            (n) =>
                n.getSemanticsData().flagsCollection.isEnabled ==
                Tristate.isFalse,
          ),
          isTrue,
          reason: 'read out as disabled',
        );

        await tester.tap(now, warnIfMissed: false);
        await tester.pump();
        expect(h.backups!.callsTo('backUpDestinationNow'), isEmpty);
        expect(h.backups!.callsTo('backUpNow'), isEmpty);

        // "edit…" stays enabled.
        if (find.byKey(backupsMenuEditKey).evaluate().isEmpty) {
          await _openMenu(tester, 'dest-1');
        }
        await tester.tap(find.byKey(backupsMenuEditKey));
        await tester.pump();
        expect(
          h.read(backupSheetRouteProvider),
          const BackupSheetEdit('dest-1'),
        );
        handle.dispose();
      },
    );
  });

  // -------------------------------------------------------------------------
  // AC9: hover and semantics
  // -------------------------------------------------------------------------
  group('AC9 hover and semantics', () {
    /// Whether the menu button draws its "on" fill (surface5).
    bool filled(WidgetTester tester) => _fills(
      tester,
      find.byKey(backupDestinationMenuKey('dest-1')),
    ).contains(OmColors.surface5);

    Color? glyph(WidgetTester tester) => _iconColor(
      tester,
      find.byKey(backupDestinationMenuKey('dest-1')),
      LucideIcons.ellipsis,
    );

    testWidgets(
      'menu button shows its hover state on mouse in and clears it on mouse out',
      (tester) async {
        await _pump(tester, [(_local, _view(status: _okToday))]);
        final menu = find.byKey(backupDestinationMenuKey('dest-1'));
        expect(menu, findsOneWidget);

        final mouse = await tester.createGesture(kind: PointerDeviceKind.mouse);
        await mouse.addPointer(location: const Offset(1, 1));
        addTearDown(mouse.removePointer);
        await tester.pump();
        expect(filled(tester), isFalse, reason: 'first frame: not hovered');
        expect(glyph(tester), OmColors.fg2);

        await mouse.moveTo(tester.getCenter(menu));
        await tester.pump();
        expect(filled(tester), isTrue, reason: 'hovered');
        expect(glyph(tester), OmColors.fg0);

        await mouse.moveTo(const Offset(1, 1));
        await tester.pump();
        expect(filled(tester), isFalse, reason: 'left');
        expect(glyph(tester), OmColors.fg2);
      },
    );

    testWidgets('the menu button keeps its on state while the menu is open', (
      tester,
    ) async {
      await _pump(tester, [(_local, _view(status: _okToday))]);
      await _openMenu(tester, 'dest-1');

      final mouse = await tester.createGesture(kind: PointerDeviceKind.mouse);
      await mouse.addPointer(location: const Offset(1, 1));
      addTearDown(mouse.removePointer);
      await tester.pump();

      expect(filled(tester), isTrue);
      expect(glyph(tester), OmColors.fg0);
    });

    testWidgets('row semantics expose the title and the strip text is a leaf', (
      tester,
    ) async {
      final handle = tester.ensureSemantics();
      await _pump(tester, [
        (
          _hosted,
          _view(
            status: _okToday,
            failure: DestinationFailure(
              code: 'vault_not_found',
              at: _utc(28, 13),
            ),
            retryAt: _utc(28, 14),
          ),
        ),
      ]);
      await tester.pump();

      final whole = _whole('dest-1');
      // A node that is not the menu button: its label is "actions for
      // <title>", which would meet this assertion by itself.
      expect(
        _semanticsIn(tester, whole).where(
          (n) =>
              !n.getSemanticsData().flagsCollection.isButton &&
              n.label.contains('Google Drive · connor@example.com'),
        ),
        isNotEmpty,
        reason: 'the row exposes its title outside the menu button',
      );

      const stripText =
          'nas has no vault named work any more · tries again at 15:00';
      final strip = find.byKey(backupDestinationStripKey('dest-1'));
      expect(strip, findsOneWidget);
      final leaves = _semanticsIn(
        tester,
        strip,
      ).where((n) => n.label == stripText).toList();
      expect(leaves, hasLength(1), reason: 'one node reads the strip');
      expect(leaves.single.childrenCount, 0, reason: 'the strip is a leaf');

      final buttons = _semanticsIn(
        tester,
        find.byKey(backupDestinationMenuKey('dest-1')),
      ).where((n) => n.getSemanticsData().flagsCollection.isButton).toList();
      expect(buttons, isNotEmpty, reason: 'the menu button is a button');
      expect(
        buttons.any((n) => n.getSemanticsData().hasAction(SemanticsAction.tap)),
        isTrue,
      );
      handle.dispose();
    });
  });

  // -------------------------------------------------------------------------
  // AC10: 720 px at 1.3x text
  // -------------------------------------------------------------------------
  group('AC10 narrow window', () {
    testWidgets(
      'at 720 px and 1.3x text the row and strip lay out without overflow',
      (tester) async {
        const longPlace = CloudPlace(
          provider: BackupProvider.googleDrive,
          account: 'connor.backups.for.the.whole.family@example-company.com',
          path: '/Volumes/cloud/My Drive/Open Memex Backups',
        );
        const title =
            'Google Drive · connor.backups.for.the.whole.family@example-company.com';
        await _pump(
          tester,
          [
            (
              _local,
              _view(
                id: 'failed',
                place: longPlace,
                schedule: const BackupScheduleDaily(BackupWallTime(3, 0)),
                keep: 30,
                status: BackupStatus(
                  lastAttemptAt: _utc(28, 13),
                  lastSuccessAt: _utc(28, 2),
                  lastResult: 'backup_destination_unavailable',
                  lastBytes: 41000000,
                ),
                failure: DestinationFailure(
                  code: 'backup_destination_unavailable',
                  at: _utc(28, 13),
                ),
                retryAt: _utc(28, 14),
                nextRunAt: _utc(28, 14),
              ),
            ),
            (
              _local,
              _view(
                id: 'running',
                place: longPlace,
                status: _okToday,
                inProgress: true,
                startedAt: _utc(28, 13, 20),
              ),
            ),
          ],
          textScale: 1.3,
          surfaceSize: const Size(720, 800),
        );

        expect(tester.takeException(), isNull, reason: 'no overflow');
        for (final id in ['failed', 'running']) {
          final row = find.byKey(backupDestinationRowKey(id));
          final whole = _whole(id);
          final wholeRect = tester.getRect(whole);
          expect(wholeRect.width, closeTo(568, 0.5), reason: id);

          // The long account ellipsizes on one line.
          final titleText = _paragraph(row, title);
          expect(titleText, findsOneWidget, reason: '$id: title');
          final rich = tester.widget<RichText>(titleText);
          expect(rich.maxLines, 1, reason: '$id: title on one line');
          expect(rich.overflow, TextOverflow.ellipsis, reason: id);
          expect(
            tester.renderObject<RenderParagraph>(titleText).didExceedMaxLines,
            isTrue,
            reason: '$id: the account is cut with an ellipsis',
          );
          expect(_inside(tester.getRect(titleText), wholeRect), isTrue);

          // The menu button and the last attempt stay whole, inside the row.
          final menu = find.byKey(backupDestinationMenuKey(id));
          expect(menu, findsOneWidget, reason: id);
          expect(_inside(tester.getRect(menu), wholeRect), isTrue, reason: id);
          final status = find.byKey(backupDestinationStatusKey(id));
          expect(_inside(tester.getRect(status), wholeRect), isTrue);
          for (final p in tester.renderObjectList<RenderParagraph>(
            find.descendant(of: status, matching: find.byType(RichText)),
          )) {
            expect(p.didExceedMaxLines, isFalse, reason: '$id: status not cut');
          }
        }

        // The strip wraps inside the row, nothing cut.
        final strip = find.byKey(backupDestinationStripKey('failed'));
        expect(strip, findsOneWidget);
        expect(
          _inside(tester.getRect(strip), tester.getRect(_whole('failed'))),
          isTrue,
        );
        for (final p in tester.renderObjectList<RenderParagraph>(
          find.descendant(of: strip, matching: find.byType(RichText)),
        )) {
          expect(p.didExceedMaxLines, isFalse, reason: 'strip text not cut');
        }
        expect(
          _joined(tester, strip),
          "can't write to Open Memex Backups in google drive. check that it's "
          'still there and connected. last good backup: today at 03:00 · '
          '41.0 MB. tries again at 15:00.',
        );
      },
    );
  });

  // -------------------------------------------------------------------------
  // Verify round: contracts the first pass left unpinned (WI #214 handoff)
  // -------------------------------------------------------------------------
  group('verify: times and lines', () {
    testWidgets('times on other days read the weekday and date or tomorrow', (
      tester,
    ) async {
      await _pump(tester, [
        (
          _local,
          _view(
            id: 'week',
            status: BackupStatus(
              lastAttemptAt: _utc(22, 20),
              lastSuccessAt: _utc(22, 20),
              lastResult: 'created',
            ),
            nextRunAt: _utc(30, 2),
          ),
        ),
        (
          _local,
          _view(
            id: 'two-back',
            status: BackupStatus(
              lastAttemptAt: _utc(26, 2),
              lastSuccessAt: _utc(26, 2),
              lastResult: 'created',
            ),
            nextRunAt: _utc(29, 2),
          ),
        ),
      ]);

      expect(
        _joined(tester, find.byKey(backupDestinationStatusKey('week'))),
        'sun 22 nov at 21:00',
      );
      expect(
        _joined(tester, find.byKey(backupDestinationNextKey('week'))),
        'next: mon 30 nov at 03:00',
      );
      expect(
        _joined(tester, find.byKey(backupDestinationStatusKey('two-back'))),
        'thu 26 nov at 03:00',
        reason: 'two days back is not yesterday',
      );
      expect(
        _joined(tester, find.byKey(backupDestinationNextKey('two-back'))),
        'next: tomorrow at 03:00',
      );
    });

    for (final (name, now, success, next)
        in <(String, DateTime, DateTime, DateTime)>[
          (
            'yesterday and tomorrow roll over a month end',
            DateTime.utc(2026, 12, 1, 13, 30),
            DateTime.utc(2026, 11, 30, 2),
            DateTime.utc(2026, 12, 2, 2),
          ),
          (
            'tomorrow rolls over a month end',
            DateTime.utc(2026, 11, 30, 13, 30),
            DateTime.utc(2026, 11, 29, 2),
            DateTime.utc(2026, 12, 1, 2),
          ),
          (
            'yesterday and tomorrow roll over a year end',
            DateTime.utc(2027, 1, 1, 13, 30),
            DateTime.utc(2026, 12, 31, 2),
            DateTime.utc(2027, 1, 2, 2),
          ),
        ]) {
      testWidgets(name, (tester) async {
        await _pump(tester, [
          (
            _local,
            _view(
              status: BackupStatus(
                lastAttemptAt: success,
                lastSuccessAt: success,
                lastResult: 'created',
              ),
              nextRunAt: next,
            ),
          ),
        ], now: now);

        expect(
          _joined(tester, find.byKey(backupDestinationStatusKey('dest-1'))),
          'yesterday at 03:00',
        );
        expect(
          _joined(tester, find.byKey(backupDestinationNextKey('dest-1'))),
          'next: tomorrow at 03:00',
        );
      });
    }

    testWidgets(
      'hourly and off lines pin their words and the when changed rule',
      (tester) async {
        await _pump(tester, [
          (
            _local,
            _view(
              id: 'hourly',
              schedule: const BackupScheduleEveryHours(1),
              onlyWhenChanged: false,
              keep: 3,
            ),
          ),
          (
            _local,
            _view(
              id: 'two',
              schedule: const BackupScheduleEveryHours(2),
              onlyWhenChanged: false,
              keep: 5,
            ),
          ),
          (
            _local,
            _view(
              id: 'hourly-changed',
              schedule: const BackupScheduleEveryHours(1),
              onlyWhenChanged: true,
              keep: 3,
            ),
          ),
          (
            _local,
            _view(
              id: 'off',
              schedule: const BackupScheduleOff(),
              onlyWhenChanged: true,
              keep: 10,
            ),
          ),
        ]);

        List<String> lines(String id) => _texts(tester, _whole(id));
        expect(lines('hourly'), contains('every hour · keep 3'));
        expect(lines('two'), contains('every 2 hours · keep 5'));
        expect(
          lines('hourly-changed'),
          contains('every hour · when changed · keep 3'),
        );
        expect(
          lines('off'),
          contains('off · only when I press back up now · keep 10'),
          reason: 'back up now always writes: no when changed with it off',
        );
      },
    );

    testWidgets('a server time zone reads its name, else its offset', (
      tester,
    ) async {
      const daily = BackupScheduleDaily(BackupWallTime(3, 0));
      DestinationView server(String id, HostedTimeZone? zone) => _view(
        id: id,
        place: _server('/backups'),
        schedule: daily,
        onlyWhenChanged: false,
        keep: 7,
        serverTimeZone: zone,
      );
      await _pump(tester, [
        (
          _hosted,
          server(
            'named',
            const HostedTimeZone(
              name: 'America/Denver',
              utcOffsetMinutes: -420,
            ),
          ),
        ),
        (_hosted, server('utc', const HostedTimeZone(utcOffsetMinutes: 0))),
        (_hosted, server('india', const HostedTimeZone(utcOffsetMinutes: 330))),
        (_hosted, server('west', const HostedTimeZone(utcOffsetMinutes: -90))),
        (_hosted, server('none', null)),
        (
          _hosted,
          _view(
            id: 'cloud',
            schedule: daily,
            onlyWhenChanged: false,
            keep: 7,
            serverTimeZone: _utcZone,
          ),
        ),
        (
          _hosted,
          _view(
            id: 'weekly',
            place: _server('/backups'),
            schedule: const BackupScheduleWeekly(
              BackupWeekday.mon,
              BackupWallTime(9, 0),
            ),
            onlyWhenChanged: false,
            keep: 7,
            serverTimeZone: _utcZone,
          ),
        ),
      ]);

      List<String> lines(String id) => _texts(tester, _whole(id));
      expect(
        lines('named'),
        contains('daily at 03:00 nas time (America/Denver) · keep 7'),
      );
      expect(lines('utc'), contains('daily at 03:00 nas time (UTC) · keep 7'));
      expect(
        lines('india'),
        contains('daily at 03:00 nas time (UTC+05:30) · keep 7'),
      );
      expect(
        lines('west'),
        contains('daily at 03:00 nas time (UTC-01:30) · keep 7'),
      );
      expect(lines('none'), contains('daily at 03:00 · keep 7'));
      expect(lines('cloud'), contains('daily at 03:00 · keep 7'));
      expect(
        lines('weekly'),
        contains('weekly on monday at 09:00 nas time (UTC) · keep 7'),
      );
    });
  });

  group('verify: strips', () {
    String? strip(WidgetTester tester, [String id = 'dest-1']) {
      final f = find.byKey(backupDestinationStripKey(id));
      return f.evaluate().isEmpty ? null : _joined(tester, f);
    }

    testWidgets('failure leads for other codes come from the shared messages', (
      tester,
    ) async {
      DestinationFailure fail(String code, [String? message]) =>
          DestinationFailure(code: code, message: message, at: _utc(28, 13));
      await _pump(tester, [
        (
          _local,
          _view(
            id: 'cloud',
            status: _okToday,
            failure: fail('backup_failed', 'disk full'),
            retryAt: _utc(28, 14),
          ),
        ),
        (
          _local,
          _view(
            id: 'folder',
            place: const FolderPlace('/Volumes/usb-disk/backups'),
            status: BackupStatus(lastAttemptAt: _utc(28, 13)),
            failure: fail('backup_destination_inside_vault'),
          ),
        ),
        (
          _hosted,
          _view(
            id: 'server',
            place: _server('/mnt/archive'),
            status: BackupStatus(
              lastAttemptAt: _utc(28, 2),
              lastSuccessAt: _utc(28, 2),
              lastResult: 'created',
            ),
            failure: fail('backup_failed', 'out of space'),
          ),
        ),
        (_local, _view(id: 'bare', failure: fail('internal'))),
      ]);

      expect(
        strip(tester, 'cloud'),
        "the backup couldn't be made: disk full. last good backup: today at "
        '03:00 · 41.0 MB. tries again at 15:00.',
      );
      expect(
        strip(tester, 'folder'),
        'the backup folder is inside the vault. choose a folder outside it. '
        'no good backup here yet.',
      );
      expect(
        strip(tester, 'server'),
        "nas couldn't make the backup: out of space. last good backup: today "
        'at 03:00.',
        reason: 'no size when the last backup has none',
      );
      expect(
        strip(tester, 'bare'),
        "the backup couldn't be made. no good backup here yet.",
      );
    });

    testWidgets('the retry reads only for a schedule that retries', (
      tester,
    ) async {
      DestinationFailure fail(String code) =>
          DestinationFailure(code: code, at: _utc(28, 13));
      await _pump(tester, [
        (
          _hosted,
          _view(
            id: 'no-retry',
            status: _okToday,
            failure: fail('backup_destination_unavailable'),
          ),
        ),
        (
          _hosted,
          _view(
            id: 'gone-off',
            schedule: const BackupScheduleOff(),
            failure: fail('vault_not_found'),
            retryAt: _utc(28, 14),
          ),
        ),
        (
          _hosted,
          _view(
            id: 'gone-offline',
            place: _server('/mnt/archive'),
            failure: fail('vault_not_found'),
            retryAt: _utc(28, 14),
            asOf: _utc(28, 7, 55),
          ),
        ),
        (
          _hosted,
          _view(
            id: 'tomorrow',
            status: _okToday,
            failure: fail('vault_not_found'),
            retryAt: _utc(29, 2),
          ),
        ),
      ]);

      expect(
        strip(tester, 'no-retry'),
        "can't write to Open Memex Backups in google drive. check that it's "
        'still there and connected. last good backup: today at 03:00 · 41.0 '
        'MB.',
      );
      expect(strip(tester, 'gone-off'), 'nas has no vault named work any more');
      expect(
        strip(tester, 'gone-offline'),
        'nas has no vault named work any more',
        reason: 'an offline row does not promise a retry',
      );
      expect(
        strip(tester, 'tomorrow'),
        'nas has no vault named work any more · tries again tomorrow at 03:00',
      );
    });

    testWidgets(
      'an offline server row keeps its failure strip without a promise',
      (tester) async {
        await _pump(tester, [
          (
            _hosted,
            _view(
              place: _server('/mnt/archive'),
              status: _okToday,
              failure: DestinationFailure(
                code: 'backup_destination_unavailable',
                at: _utc(28, 7),
              ),
              retryAt: _utc(28, 14),
              asOf: _utc(28, 7, 55),
            ),
          ),
        ]);

        expect(
          strip(tester),
          "nas can't write to /mnt/archive/work. check that the disk is "
          'mounted on nas and writable.',
        );
        expect(find.byKey(backupDestinationMenuKey('dest-1')), findsNothing);
        expect(
          _joined(tester, find.byKey(backupDestinationStatusKey('dest-1'))),
          'failed at 08:00',
        );
      },
    );

    testWidgets(
      'the failed time falls back to the last attempt, then to nothing',
      (tester) async {
        await _pump(tester, [
          (
            _local,
            _view(
              id: 'earlier',
              failure: DestinationFailure(
                code: 'backup_failed',
                at: _utc(27, 16, 40),
              ),
            ),
          ),
          (
            _local,
            _view(
              id: 'attempt',
              status: BackupStatus(lastAttemptAt: _utc(28, 13)),
              failure: const DestinationFailure(code: 'backup_failed'),
            ),
          ),
          (
            _local,
            _view(
              id: 'unknown',
              failure: const DestinationFailure(code: 'backup_failed'),
            ),
          ),
        ]);

        String status(String id) =>
            _joined(tester, find.byKey(backupDestinationStatusKey(id)));
        expect(status('earlier'), 'failed yesterday at 17:40');
        expect(status('attempt'), 'failed at 14:00');
        expect(status('unknown'), 'failed');
      },
    );

    testWidgets('waiting strips name their server and their due time', (
      tester,
    ) async {
      await _pump(tester, [
        (
          _hosted,
          _view(id: 'plain', waiting: DestinationWaiting.serverUnreachable),
        ),
        (
          _hosted,
          _view(
            id: 'older',
            waiting: DestinationWaiting.serverUnreachable,
            dueSince: _utc(27, 2),
          ),
        ),
        (
          _hosted,
          _view(
            id: 'attic',
            place: const ServerPlace(
              serverName: 'attic',
              locationId: 'loc_0123456789abcdef',
              locationPath: '/backups',
            ),
            waiting: DestinationWaiting.serverUnreachable,
            dueSince: _utc(28, 8),
          ),
        ),
        (
          _local,
          _view(id: 'local', waiting: DestinationWaiting.serverUnreachable),
        ),
      ]);

      expect(strip(tester, 'plain'), 'waiting for nas to answer');
      expect(
        strip(tester, 'older'),
        'waiting for nas to answer · due since yesterday at 03:00',
      );
      expect(
        strip(tester, 'attic'),
        'waiting for attic to answer · due since 09:00',
        reason: 'a server destination names its own server',
      );
      expect(strip(tester, 'local'), 'waiting for the server to answer');
    });

    testWidgets('a running row shows no strip and when it started', (
      tester,
    ) async {
      await _pump(tester, [
        (
          _hosted,
          _view(
            id: 'busy',
            status: _okToday,
            failure: DestinationFailure(
              code: 'backup_failed',
              at: _utc(28, 13),
            ),
            waiting: DestinationWaiting.serverUnreachable,
            inProgress: true,
            startedAt: _utc(27, 22, 20),
            nextRunAt: _utc(28, 14),
          ),
        ),
        (
          _hosted,
          _view(
            id: 'no-start',
            status: _okToday,
            inProgress: true,
            nextRunAt: _utc(28, 14),
          ),
        ),
      ]);

      expect(find.byKey(backupDestinationStripKey('busy')), findsNothing);
      expect(
        _joined(tester, find.byKey(backupDestinationStatusKey('busy'))),
        'backing up…',
      );
      expect(
        _joined(tester, find.byKey(backupDestinationNextKey('busy'))),
        'started yesterday at 23:20',
      );
      expect(
        _joined(tester, find.byKey(backupDestinationNextKey('no-start'))),
        '',
        reason: 'no start time, no next run either',
      );
    });

    testWidgets('a missing location reads the same for any place', (
      tester,
    ) async {
      await _pump(tester, [
        (
          _hosted,
          _view(
            id: 'cloud',
            status: BackupStatus(
              lastAttemptAt: _utc(27, 2),
              lastResult: 'backup_location_missing',
            ),
          ),
        ),
        (
          _hosted,
          _view(
            id: 'with-last',
            place: _server('/mnt/old-disk'),
            status: BackupStatus(
              lastAttemptAt: _utc(27, 2),
              lastSuccessAt: _utc(27, 2),
              lastResult: 'backup_location_missing',
            ),
          ),
        ),
      ]);

      expect(strip(tester, 'cloud'), "nas can't find its backup location");
      expect(
        _joined(tester, find.byKey(backupDestinationNextKey('cloud'))),
        '',
      );
      expect(
        _joined(tester, find.byKey(backupDestinationStatusKey('cloud'))),
        'waiting',
      );
      expect(
        _joined(tester, find.byKey(backupDestinationNextKey('with-last'))),
        'last: yesterday at 03:00',
      );
    });
  });

  group('verify: layout and semantics', () {
    testWidgets(
      'the row, its strip and its menu sit where the design puts them',
      (tester) async {
        await _pump(tester, [
          (
            _hosted,
            _view(
              id: 'online',
              status: _okToday,
              failure: DestinationFailure(
                code: 'backup_failed',
                at: _utc(28, 13),
              ),
            ),
          ),
          (
            _hosted,
            _view(
              id: 'offline',
              place: _server('/mnt/archive'),
              status: _okToday,
              failure: DestinationFailure(
                code: 'backup_failed',
                at: _utc(28, 13),
              ),
              asOf: _utc(28, 7, 55),
            ),
          ),
          (_hosted, _view(id: 'calm', status: _okToday)),
        ]);

        for (final id in ['online', 'offline']) {
          final whole = tester.getRect(_whole(id));
          final row = tester.getRect(find.byKey(backupDestinationRowKey(id)));
          final strip = tester.getRect(
            find.byKey(backupDestinationStripKey(id)),
          );
          expect(row.left, whole.left, reason: id);
          expect(row.top, whole.top, reason: id);
          expect(row.width, whole.width, reason: id);
          expect(
            strip.left,
            closeTo(whole.left + 14 + 28 + 12, 0.01),
            reason: id,
          );
          expect(strip.top, closeTo(row.bottom + 8, 0.01), reason: '$id: gap');
          expect(strip.bottom, closeTo(whole.bottom - 12, 0.01), reason: id);
          expect(strip.height, greaterThanOrEqualTo(34.75), reason: id);
        }
        final online = tester.getRect(_whole('online'));
        expect(
          tester.getRect(find.byKey(backupDestinationStripKey('online'))).right,
          closeTo(online.right - (10 + 12 + 28), 0.01),
          reason: 'the strip leaves the menu column free',
        );
        final offline = tester.getRect(_whole('offline'));
        expect(
          tester
              .getRect(find.byKey(backupDestinationStripKey('offline')))
              .right,
          closeTo(offline.right - 10, 0.01),
          reason: 'no menu, no menu column',
        );

        // The menu button: 28 square, top right, 10 from the edge, 12 from
        // the top.
        final menu = tester.getRect(
          find.byKey(backupDestinationMenuKey('online')),
        );
        expect(menu.size, const Size(28, 28));
        expect(menu.right, closeTo(online.right - 10, 0.01));
        expect(menu.top, closeTo(online.top + 12, 0.01));

        // The leading icon box: 28 square, 14 from the left, 12 from the top.
        final calm = tester.getRect(
          find.byKey(backupDestinationRowKey('calm')),
        );
        final box = find
            .descendant(
              of: find.byKey(backupDestinationRowKey('calm')),
              matching: find.byWidgetPredicate(
                (w) =>
                    w is Container &&
                    w.constraints?.maxWidth == 28 &&
                    w.constraints?.maxHeight == 28 &&
                    w.decoration is BoxDecoration &&
                    (w.decoration! as BoxDecoration).color == OmColors.surface4,
              ),
            )
            .first;
        final boxRect = tester.getRect(box);
        expect(boxRect.size, const Size(28, 28));
        expect(boxRect.left, closeTo(calm.left + 14, 0.01));
        expect(boxRect.top, closeTo(calm.top + 12, 0.01));
        expect(
          tester.getRect(find.byKey(backupDestinationStatusKey('calm'))).right,
          closeTo(calm.right - 10 - 12 - 28, 0.01),
          reason: 'the last attempt ends before the menu column',
        );
      },
    );

    testWidgets('the menu opens under its button, right aligned, 200 wide', (
      tester,
    ) async {
      await _pump(tester, [(_local, _view(status: _okToday))]);
      await _openMenu(tester, 'dest-1');

      final button = tester.getRect(
        find.byKey(backupDestinationMenuKey('dest-1')),
      );
      final now = tester.getRect(find.byKey(backupsMenuNowKey));
      final remove = tester.getRect(find.byKey(backupsMenuRemoveKey));
      // 200 wide with a 1 px border and 4 px padding: items are 190 wide.
      expect(now.width, closeTo(190, 0.01));
      expect(now.right, closeTo(button.right + 2 - 1 - 4, 0.01));
      expect(now.top, closeTo(button.bottom + 2 + 1 + 4, 0.01));
      expect(remove.width, closeTo(190, 0.01));
    });

    testWidgets(
      'the menu button reads out its destination and acts as a button',
      (tester) async {
        final handle = tester.ensureSemantics();
        await _pump(tester, [(_local, _view(status: _okToday))]);

        final menu = find.byKey(backupDestinationMenuKey('dest-1'));
        final buttons = _semanticsIn(
          tester,
          menu,
        ).where((n) => n.getSemanticsData().flagsCollection.isButton).toList();
        expect(
          buttons.any(
            (n) => n.label == 'actions for Google Drive · connor@example.com',
          ),
          isTrue,
          reason: 'the button names the destination it acts on',
        );
        handle.dispose();
      },
    );

    testWidgets('the row is one semantics container holding its title', (
      tester,
    ) async {
      final handle = tester.ensureSemantics();
      await _pump(tester, [(_local, _view(status: _okToday))]);

      final rowRect = tester.getRect(
        find.byKey(backupDestinationRowKey('dest-1')),
      );
      var root = tester.getSemantics(find.byType(Scaffold));
      while (root.parent != null) {
        root = root.parent!;
      }
      final containers = <SemanticsNode>[];
      void walk(SemanticsNode n, Matrix4 parent) {
        final m = n.transform == null
            ? parent
            : parent.multiplied(n.transform!);
        final r = MatrixUtils.transformRect(m, n.rect);
        if ((r.left - rowRect.left).abs() < 1 &&
            (r.top - rowRect.top).abs() < 1 &&
            (r.right - rowRect.right).abs() < 1 &&
            (r.bottom - rowRect.bottom).abs() < 1 &&
            n.childrenCount > 0) {
          containers.add(n);
        }
        n.visitChildren((c) {
          walk(c, m);
          return true;
        });
      }

      walk(root, Matrix4.identity());
      expect(containers, isNotEmpty, reason: 'one node wraps the row');
      // The title is read by the container itself or by a non-button node
      // under it, never only by the menu button's "actions for" label.
      bool readsTitle(SemanticsNode n) {
        final data = n.getSemanticsData();
        if (!data.flagsCollection.isButton &&
            data.label.contains('Google Drive · connor@example.com')) {
          return true;
        }
        var found = false;
        n.visitChildren((c) {
          if (readsTitle(c)) found = true;
          return !found;
        });
        return found;
      }

      expect(
        containers.any(readsTitle),
        isTrue,
        reason: 'the row container holds the title',
      );
      handle.dispose();
    });
  });

  group('verify: menu behaviour', () {
    testWidgets('Escape closes the open menu and leaves the page alone', (
      tester,
    ) async {
      final h = await _pump(tester, [(_local, _view(status: _okToday))]);
      final sub = h.container.listen(backupSheetRouteProvider, (_, _) {});
      addTearDown(sub.close);
      await _openMenu(tester, 'dest-1');

      await tester.sendKeyEvent(LogicalKeyboardKey.escape);
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 300));

      expect(find.byKey(backupsMenuNowKey), findsNothing);
      expect(h.read(backupSheetRouteProvider), const BackupSheetList());
      expect(h.backups!.calls, isEmpty);
    });

    testWidgets(
      'a letter key leaves the open menu alone and Escape returns focus to the menu button',
      (tester) async {
        final h = await _pump(tester, [(_local, _view(status: _okToday))]);
        final sub = h.container.listen(backupSheetRouteProvider, (_, _) {});
        addTearDown(sub.close);
        final button = backupDestinationMenuKey('dest-1');
        await _tabTo(tester, button);
        await tester.sendKeyEvent(LogicalKeyboardKey.enter);
        await tester.pump();
        await tester.pump(const Duration(milliseconds: 300));
        expect(find.byKey(backupsMenuNowKey), findsOneWidget, reason: 'opened');

        await tester.sendKeyEvent(LogicalKeyboardKey.keyA);
        await tester.pump();
        await tester.pump(const Duration(milliseconds: 300));
        expect(
          find.byKey(backupsMenuNowKey),
          findsOneWidget,
          reason: 'a letter is not Escape',
        );

        await tester.sendKeyEvent(LogicalKeyboardKey.escape);
        await tester.pump();
        await tester.pump(const Duration(milliseconds: 300));
        expect(find.byKey(backupsMenuNowKey), findsNothing);
        expect(h.read(backupSheetRouteProvider), const BackupSheetList());

        final focus = FocusManager.instance.primaryFocus;
        expect(focus, isNotNull, reason: 'focus is not lost');
        expect(
          focus!.rect.overlaps(tester.getRect(find.byKey(button))),
          isTrue,
          reason: 'focus is back on the menu button',
        );
        expect(h.backups!.calls, isEmpty);
      },
    );

    testWidgets('a press outside closes the open menu and does nothing else', (
      tester,
    ) async {
      final h = await _pump(tester, [(_local, _view(status: _okToday))]);
      await _openMenu(tester, 'dest-1');

      await tester.tapAt(const Offset(5, 5));
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 300));

      expect(find.byKey(backupsMenuNowKey), findsNothing);
      expect(h.backups!.calls, isEmpty);
    });

    testWidgets('the menu button toggles the menu', (tester) async {
      await _pump(tester, [(_local, _view(status: _okToday))]);
      await _openMenu(tester, 'dest-1');

      await tester.tap(find.byKey(backupDestinationMenuKey('dest-1')));
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 300));
      expect(find.byKey(backupsMenuNowKey), findsNothing, reason: 'closed');

      await tester.tap(find.byKey(backupDestinationMenuKey('dest-1')));
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 300));
      expect(find.byKey(backupsMenuNowKey), findsOneWidget, reason: 'reopened');
    });

    for (final (name, key) in <(String, Key)>[
      ('back up now closes the menu', backupsMenuNowKey),
      ('edit closes the menu', backupsMenuEditKey),
      ('remove closes the menu', backupsMenuRemoveKey),
    ]) {
      testWidgets(name, (tester) async {
        await _pump(tester, [(_local, _view(status: _okToday))]);
        await _openMenu(tester, 'dest-1');

        await tester.tap(find.byKey(key));
        await tester.pump();
        await tester.pump(const Duration(milliseconds: 400));

        expect(find.byKey(backupsMenuNowKey), findsNothing);
        expect(find.byKey(backupsMenuEditKey), findsNothing);
      });
    }

    testWidgets('menu items highlight on mouse in and clear on mouse out', (
      tester,
    ) async {
      await _pump(tester, [(_local, _view(status: _okToday))]);
      await _openMenu(tester, 'dest-1');

      bool lit(Key key) =>
          _fills(tester, find.byKey(key)).contains(OmColors.surface5);
      final mouse = await tester.createGesture(kind: PointerDeviceKind.mouse);
      await mouse.addPointer(location: const Offset(1, 1));
      addTearDown(mouse.removePointer);
      await tester.pump();
      expect(lit(backupsMenuEditKey), isFalse, reason: 'first frame');

      await mouse.moveTo(tester.getCenter(find.byKey(backupsMenuEditKey)));
      await tester.pump();
      expect(lit(backupsMenuEditKey), isTrue, reason: 'in');
      expect(lit(backupsMenuNowKey), isFalse);
      expect(lit(backupsMenuRemoveKey), isFalse);

      await mouse.moveTo(tester.getCenter(find.byKey(backupsMenuRemoveKey)));
      await tester.pump();
      expect(lit(backupsMenuEditKey), isFalse, reason: 'out');
      expect(lit(backupsMenuRemoveKey), isTrue);

      await mouse.moveTo(const Offset(1, 1));
      await tester.pump();
      expect(lit(backupsMenuRemoveKey), isFalse, reason: 'left the menu');
    });

    testWidgets('a disabled menu item does not highlight', (tester) async {
      await _pump(tester, [
        (
          _local,
          _view(
            status: _okToday,
            inProgress: true,
            startedAt: _utc(28, 13, 20),
          ),
        ),
      ]);
      await _openMenu(tester, 'dest-1');

      final mouse = await tester.createGesture(kind: PointerDeviceKind.mouse);
      await mouse.addPointer(location: const Offset(1, 1));
      addTearDown(mouse.removePointer);
      await mouse.moveTo(tester.getCenter(find.byKey(backupsMenuNowKey)));
      await tester.pump();

      expect(
        _fills(tester, find.byKey(backupsMenuNowKey)),
        isNot(contains(OmColors.surface5)),
      );
    });

    testWidgets('back up now runs again once the first run ends', (
      tester,
    ) async {
      final h = await _pump(tester, [(_hosted, _view(status: _okToday))]);
      final backups = h.backups!;
      await _openMenu(tester, 'dest-1');
      final hold = backups.holdBackUpNow();

      await tester.tap(find.byKey(backupsMenuNowKey));
      await tester.pump();
      expect(backups.callsTo('backUpDestinationNow'), hasLength(1));
      hold.complete();
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 300));

      await _openMenu(tester, 'dest-1');
      await tester.tap(find.byKey(backupsMenuNowKey));
      await tester.pump();
      expect(backups.callsTo('backUpDestinationNow'), hasLength(2));
    });
  });

  group('verify r1: menu state when the row goes offline', () {
    final menuKey = backupDestinationMenuKey('dest-1');

    bool filled(WidgetTester tester) =>
        _fills(tester, find.byKey(menuKey)).contains(OmColors.surface5);

    Color? glyph(WidgetTester tester) =>
        _iconColor(tester, find.byKey(menuKey), LucideIcons.ellipsis);

    final other = BackupStatus(
      lastAttemptAt: _utc(28, 13),
      lastSuccessAt: _utc(28, 13),
      lastResult: 'created',
      lastBytes: 42000000,
    );
    DestinationView online({BackupStatus? status}) =>
        _view(place: _server('/mnt/archive'), status: status ?? _okToday);
    DestinationView offline() => _view(
      place: _server('/mnt/archive'),
      status: _okToday,
      asOf: _utc(28, 7, 55),
    );

    testWidgets(
      'an open menu is forgotten when the row goes offline and the button comes back plain',
      (tester) async {
        final view = ValueNotifier<DestinationView>(online());
        addTearDown(view.dispose);
        final dismissed = await _pumpSwappable(tester, view);
        await _openMenu(tester, 'dest-1');
        expect(filled(tester), isTrue, reason: 'on while the menu is open');

        view.value = offline();
        await tester.pump();
        await tester.pump(const Duration(milliseconds: 300));
        expect(find.byKey(menuKey), findsNothing, reason: 'no menu offline');
        expect(find.byKey(backupsMenuNowKey), findsNothing);

        view.value = online();
        await tester.pump();
        await tester.pump(const Duration(milliseconds: 300));
        expect(find.byKey(menuKey), findsOneWidget);
        expect(find.byKey(backupsMenuNowKey), findsNothing);
        expect(filled(tester), isFalse, reason: 'back plain, not stuck on');
        expect(glyph(tester), OmColors.fg2);

        await tester.tap(find.byKey(menuKey));
        await tester.pump();
        await tester.pump(const Duration(milliseconds: 300));
        expect(
          find.byKey(backupsMenuNowKey),
          findsOneWidget,
          reason: 'the first press opens the menu',
        );
        expect(dismissed, isEmpty);
      },
    );

    testWidgets(
      'escape on the button reaches the sheet after the row went offline and back',
      (tester) async {
        final view = ValueNotifier<DestinationView>(online());
        addTearDown(view.dispose);
        final dismissed = await _pumpSwappable(tester, view);
        await _openMenu(tester, 'dest-1');
        view.value = offline();
        await tester.pump();
        view.value = online();
        await tester.pump();
        await tester.pump(const Duration(milliseconds: 300));
        expect(find.byKey(backupsMenuNowKey), findsNothing);

        await _tabTo(tester, menuKey);
        await tester.sendKeyEvent(LogicalKeyboardKey.escape);
        await tester.pump();

        expect(dismissed, hasLength(1), reason: 'the sheet hears Escape');
      },
    );

    testWidgets(
      'a hovered button is forgotten when the row goes offline and comes back plain',
      (tester) async {
        final view = ValueNotifier<DestinationView>(online());
        addTearDown(view.dispose);
        await _pumpSwappable(tester, view);
        final centre = tester.getCenter(find.byKey(menuKey));

        final mouse = await tester.createGesture(kind: PointerDeviceKind.mouse);
        await mouse.addPointer(location: const Offset(1, 1));
        addTearDown(mouse.removePointer);
        await mouse.moveTo(centre);
        await tester.pump();
        expect(filled(tester), isTrue, reason: 'hovered');

        view.value = offline();
        await tester.pump();
        expect(find.byKey(menuKey), findsNothing);
        // The pointer leaves while the button is gone: no onExit reports it.
        await mouse.moveTo(const Offset(1, 1));
        await tester.pump();

        view.value = online();
        await tester.pump();
        expect(find.byKey(menuKey), findsOneWidget);
        expect(filled(tester), isFalse, reason: 'no stale hover tint');
        expect(glyph(tester), OmColors.fg2);
      },
    );

    testWidgets('an open menu stays open across an ordinary update', (
      tester,
    ) async {
      final view = ValueNotifier<DestinationView>(online());
      addTearDown(view.dispose);
      final dismissed = await _pumpSwappable(tester, view);
      await _openMenu(tester, 'dest-1');

      view.value = online(status: other);
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 300));

      expect(find.byKey(backupsMenuNowKey), findsOneWidget);
      expect(filled(tester), isTrue, reason: 'still on while open');
      expect(dismissed, isEmpty);

      await tester.sendKeyEvent(LogicalKeyboardKey.escape);
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 300));
      expect(find.byKey(backupsMenuNowKey), findsNothing);
      expect(dismissed, isEmpty, reason: 'the open menu took the Escape');
    });

    testWidgets('a hovered button stays hovered across an ordinary update', (
      tester,
    ) async {
      final view = ValueNotifier<DestinationView>(online());
      addTearDown(view.dispose);
      await _pumpSwappable(tester, view);
      final mouse = await tester.createGesture(kind: PointerDeviceKind.mouse);
      await mouse.addPointer(location: const Offset(1, 1));
      addTearDown(mouse.removePointer);
      await mouse.moveTo(tester.getCenter(find.byKey(menuKey)));
      await tester.pump();
      expect(filled(tester), isTrue);

      view.value = online(status: other);
      await tester.pump();
      expect(filled(tester), isTrue, reason: 'hover survives an update');
    });
  });
}
