// WI #215 (U2, Spec #197 R3-R8, R34, R43, R44; P6; L-214-1; board A3, A6 · 5;
// flows F1.1-F1.5, F2.1-F2.2, F3.1-F3.2): the add page (kind picker, then
// schedule and keep), the edit page and the remove dialog. Each page is
// pumped inside a frame of the sheet's size (620 wide, padding 24) under the
// shared harness, with `backupsControllerProvider` a recording fake and
// `backupSheetRouteProvider` watched, so "back to the list" reads as the
// route turning `BackupSheetList`. The pages are asserted through A0's Keys
// and the Sketch's copy, never through a sibling's widgets.
import 'dart:async';
import 'dart:io';
import 'dart:math' as math;
import 'dart:ui' show CheckedState, PointerDeviceKind, Tristate;

import 'package:file_picker/file_picker.dart';
import 'package:flutter/rendering.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:lucide_icons_flutter/lucide_icons.dart';
import 'package:material_ui/material_ui.dart';
import 'package:open_memex_app/src/state/backup_controller.dart';
import 'package:open_memex_app/src/state/backup_models.dart';
import 'package:open_memex_app/src/state/backup_schedule.dart';
import 'package:open_memex_app/src/state/vault_ref.dart';
import 'package:open_memex_app/src/theme/colors.dart';
import 'package:open_memex_app/src/vault_access/hosted/backup.dart';
import 'package:open_memex_app/src/widgets/backups/add_destination_page.dart';
import 'package:open_memex_app/src/widgets/backups/backup_keys.dart';
import 'package:open_memex_app/src/widgets/backups/backup_sheet_primitives.dart';
import 'package:open_memex_app/src/widgets/backups/edit_destination_page.dart';
import 'package:open_memex_app/src/widgets/backups/remove_destination_dialog.dart';
import 'package:path/path.dart' as p;

import '../../support/backup_fakes.dart';
import '../../support/backup_harness.dart';
import '../../support/file_picker_fakes.dart';
import '../../support/flaky_prefs_store.dart';
import '../../support/font_fetch_hold.dart';

// ---------------------------------------------------------------------------
// Copy (the Sketch's, D29)
// ---------------------------------------------------------------------------

const _dupLine = 'already a backup destination of this vault';
const _limitLine = '8 is the most a vault can have here';
const _conflictLine =
    'these settings changed on another computer — check them and save again';

// The keep stepper's cells (backup_sheet_primitives.dart, D26).
const _keepIncKey = Key('backups-keep-inc');
const _keepDecKey = Key('backups-keep-dec');

// ---------------------------------------------------------------------------
// Vaults, locations and destinations
// ---------------------------------------------------------------------------

const _local = LocalVaultRef('/vaults/journal');
const _hosted = HostedVaultRef('srv-1', 'work');

const _locBackups = HostedBackupLocation(id: 'loc_backups', path: '/backups');
const _locArchive = HostedBackupLocation(
  id: 'loc_archive',
  path: '/mnt/archive',
);
const _locOffsite = HostedBackupLocation(
  id: 'loc_offsite',
  path: '/volume2/offsite',
);

DestinationView _server(
  String id,
  HostedBackupLocation location, {
  BackupSchedule schedule = const BackupScheduleEveryHours(24),
  bool onlyWhenChanged = true,
  int keep = 30,
}) => DestinationView(
  id: id,
  place: ServerPlace(
    serverName: 'nas',
    locationId: location.id,
    locationPath: location.path,
  ),
  schedule: schedule,
  onlyWhenChanged: onlyWhenChanged,
  keep: keep,
);

DestinationView _desktop(
  String id,
  BackupPlace place, {
  BackupSchedule schedule = const BackupScheduleEveryHours(24),
  bool onlyWhenChanged = true,
  int keep = 14,
}) => DestinationView(
  id: id,
  place: place,
  schedule: schedule,
  onlyWhenChanged: onlyWhenChanged,
  keep: keep,
);

VaultBackupsView _hostedView({
  List<HostedBackupLocation> locations = const [
    _locBackups,
    _locArchive,
    _locOffsite,
  ],
  List<DestinationView> server = const [],
  List<DestinationView> desktop = const [],
  int revision = 7,
  int defaultKeep = 14,
  bool conflict = false,
  HostedTimeZone timeZone = const HostedTimeZone(
    name: 'UTC',
    utcOffsetMinutes: 0,
  ),
}) => VaultBackupsView(
  vault: _hosted,
  server: ServerGroupView(
    serverName: 'nas',
    state: ServerGroupState.listed,
    destinations: server,
    locations: locations,
    defaultKeep: defaultKeep,
    revision: revision,
    timeZone: timeZone,
    conflict: conflict,
  ),
  desktop: desktop,
);

VaultBackupsView _localView({List<DestinationView> desktop = const []}) =>
    VaultBackupsView(vault: _local, desktop: desktop);

/// iCloud Drive, two Google Drive accounts and OneDrive "Personal".
FakeCloudFolderProbe _probe() => FakeCloudFolderProbe()
  ..seedIcloud()
  ..seedGoogleDrive('connor@example.com')
  ..seedGoogleDrive('connor.work@example.com')
  ..seedOneDrive('Personal');

String _icloudPath(FakeCloudFolderProbe probe) =>
    '${probe.icloudFolder}/Open Memex Backups';

String _googlePath(FakeCloudFolderProbe probe, String account) =>
    '${probe.googleDriveFolder(account)}/Open Memex Backups';

// Discovery lists accounts sorted: connor.work@ (0) before connor@ (1).
final _googleWork = backupDestinationKey(BackupProvider.googleDrive, 0);
final _googleConnor = backupDestinationKey(BackupProvider.googleDrive, 1);
final _icloudRow = backupDestinationKey(BackupProvider.icloud, 0);
final _oneDriveRow = backupDestinationKey(BackupProvider.oneDrive, 0);

// ---------------------------------------------------------------------------
// The controller fake: A0's recording fake, with saves that can be held and
// a hook that runs inside a server save (a conflict's re-read).
// ---------------------------------------------------------------------------

class _U2Backups extends FakeBackupsController {
  Completer<void>? hold;

  /// Runs inside each `saveServerDestinations` before it answers.
  void Function(_U2Backups backups)? onServerSave;

  /// Runs inside each `addDesktopDestination` before it answers.
  void Function(_U2Backups backups)? onDesktopAdd;

  /// Thrown by the next `removeDesktopDestination` (once). The real
  /// controller never throws; the dialog keeps a guard for it all the same.
  Exception? removeError;

  /// True: `removeDesktopDestination` acts like the real controller when the
  /// settings write fails (the view is left as it was, and it returns).
  bool removeFails = false;

  Future<void> _wait() async {
    final h = hold;
    if (h != null) await h.future;
  }

  /// Every save of any kind, in order.
  List<FakeBackupsCall> get saves => calls
      .where(
        (c) => const {
          'addDesktopDestination',
          'updateDesktopDestination',
          'removeDesktopDestination',
          'saveServerDestinations',
        }.contains(c.method),
      )
      .toList();

  @override
  Future<bool> addDesktopDestination(
    VaultRef vault,
    DesktopDestination destination,
  ) async {
    final answer = super.addDesktopDestination(vault, destination);
    await _wait();
    onDesktopAdd?.call(this);
    return answer;
  }

  @override
  Future<bool> updateDesktopDestination(
    VaultRef vault,
    DesktopDestination destination,
  ) async {
    final answer = super.updateDesktopDestination(vault, destination);
    await _wait();
    return answer;
  }

  @override
  Future<void> removeDesktopDestination(
    VaultRef vault,
    String destinationId,
  ) async {
    await super.removeDesktopDestination(vault, destinationId);
    await _wait();
    final error = removeError;
    removeError = null;
    if (error != null) throw error;
    if (removeFails) return;
    // Like the real controller: a saved removal drops the row from the view.
    final view = viewOf(vault);
    setView(
      VaultBackupsView(
        vault: view.vault,
        card: view.card,
        server: view.server,
        backUpNowDisabledReason: view.backUpNowDisabledReason,
        warningLine: view.warningLine,
        desktop: [
          for (final d in view.desktop)
            if (d.id != destinationId) d,
        ],
      ),
    );
  }

  @override
  Future<SaveDestinationsResult> saveServerDestinations(
    HostedVaultRef vault, {
    required int revision,
    required List<HostedDestinationEntry> entries,
  }) async {
    final answer = super.saveServerDestinations(
      vault,
      revision: revision,
      entries: entries,
    );
    await _wait();
    onServerSave?.call(this);
    return answer;
  }
}

/// A server save's (revision, entries) as plain records.
(int, List<(String?, String, BackupSchedule, bool, int)>) _put(
  FakeBackupsCall call,
) {
  final (revision, entries) =
      call.argument! as (int, List<HostedDestinationEntry>);
  return (
    revision,
    [
      for (final e in entries)
        (e.id, e.locationId, e.schedule, e.onlyWhenChanged, e.keep),
    ],
  );
}

// ---------------------------------------------------------------------------
// Pumping
// ---------------------------------------------------------------------------

class _U2Page {
  _U2Page(this.harness, this.backups);

  final BackupHarness harness;
  final _U2Backups backups;

  BackupSheetRoute get route => harness.read(backupSheetRouteProvider);
}

/// The sheet's frame around [page] (U1a's `_shell`): 16 px from the window's
/// top, at most 620 wide, padding [20, 24, 24, 24], the page Flexible in a
/// min-height column.
Widget _frame(Widget page) => Builder(
  builder: (context) {
    final window = MediaQuery.sizeOf(context);
    return Align(
      alignment: Alignment.topCenter,
      child: Padding(
        padding: const EdgeInsets.symmetric(vertical: 16),
        child: ConstrainedBox(
          constraints: BoxConstraints(
            maxHeight: math.max(0.0, window.height - 32),
          ),
          child: SizedBox(
            width: math.max(0.0, math.min(620.0, window.width - 32)),
            child: Padding(
              padding: const EdgeInsets.fromLTRB(24, 20, 24, 24),
              child: Column(
                mainAxisSize: MainAxisSize.min,
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [Flexible(child: page)],
              ),
            ),
          ),
        ),
      ),
    );
  },
);

Future<void> _settle(WidgetTester tester) async {
  for (var i = 0; i < 5; i++) {
    await tester.pump(const Duration(milliseconds: 100));
  }
}

Future<_U2Page> _pump(
  WidgetTester tester,
  Widget page, {
  required VaultBackupsView view,
  required BackupSheetRoute route,
  FakeCloudFolderProbe? probe,
  _U2Backups? backups,
  Size size = const Size(1200, 1600),
  double textScale = 1,
}) async {
  final fake = (backups ?? _U2Backups())..setView(view);
  if (textScale != 1) {
    tester.platformDispatcher.textScaleFactorTestValue = textScale;
    addTearDown(tester.platformDispatcher.clearTextScaleFactorTestValue);
  }
  final harness = await pumpBackupWidget(
    tester,
    _frame(page),
    backups: fake,
    probe: probe ?? _probe(),
    surfaceSize: size,
  );
  // The host watches the route; so does the test.
  harness.container.listen(backupSheetRouteProvider, (_, _) {});
  harness.container.read(backupSheetRouteProvider.notifier).state = route;
  await _settle(tester);
  return _U2Page(harness, fake);
}

Future<_U2Page> _pumpAdd(
  WidgetTester tester, {
  required VaultBackupsView view,
  DestinationKind kind = DestinationKind.desktop,
  FakeCloudFolderProbe? probe,
  _U2Backups? backups,
  Size size = const Size(1200, 1600),
  double textScale = 1,
}) => _pump(
  tester,
  AddDestinationPage(vault: view.vault, kind: kind),
  view: view,
  route: BackupSheetAdd(kind),
  probe: probe,
  backups: backups,
  size: size,
  textScale: textScale,
);

Future<_U2Page> _pumpEdit(
  WidgetTester tester, {
  required VaultBackupsView view,
  required String destinationId,
  FakeCloudFolderProbe? probe,
  _U2Backups? backups,
  Size size = const Size(1200, 1600),
  double textScale = 1,
}) => _pump(
  tester,
  EditDestinationPage(vault: view.vault, destinationId: destinationId),
  view: view,
  route: BackupSheetEdit(destinationId),
  probe: probe,
  backups: backups,
  size: size,
  textScale: textScale,
);

/// Opens the remove dialog for [destination] the way the row menu does.
/// Returns the page and the dialog's result; [done] tracks it.
Future<(_U2Page, _U2Result)> _openRemove(
  WidgetTester tester, {
  required VaultBackupsView view,
  required DestinationView destination,
  _U2Backups? backups,
  Size size = const Size(1200, 900),
  double textScale = 1,
}) async {
  late BuildContext host;
  final page = await _pump(
    tester,
    Builder(
      builder: (context) {
        host = context;
        return const SizedBox(height: 10);
      },
    ),
    view: view,
    route: const BackupSheetList(),
    backups: backups,
    size: size,
    textScale: textScale,
  );
  final result = _U2Result(
    showRemoveDestinationDialog(
      host,
      vault: view.vault,
      destination: destination,
    ),
  );
  await _settle(tester);
  return (page, result);
}

class _U2Result {
  _U2Result(Future<bool> future) {
    future.then((v) {
      done = true;
      value = v;
    });
  }

  bool done = false;
  bool? value;
}

Future<void> _tap(WidgetTester tester, Finder target) async {
  expect(target, findsWidgets, reason: 'nothing to tap: $target');
  await tester.ensureVisible(target.first);
  await tester.pump();
  await tester.tap(target.first);
  await _settle(tester);
}

Future<void> _pick(WidgetTester tester, Key option) =>
    _tap(tester, find.byKey(option));

Future<void> _next(WidgetTester tester) => _tap(tester, find.text('next'));

Future<void> _save(WidgetTester tester) =>
    _tap(tester, find.byKey(backupsPageSaveKey));

/// The schedule step is up: its "daily" segment is there.
bool _onScheduleStep() =>
    find.byKey(backupScheduleKindKey('daily')).evaluate().isNotEmpty;

Finder _inPage(Finder matching) => find.descendant(
  of: find.byKey(backupsAddPageKey).evaluate().isNotEmpty
      ? find.byKey(backupsAddPageKey)
      : find.byKey(backupsEditPageKey),
  matching: matching,
);

Finder _inKey(Key key, Finder matching) =>
    find.descendant(of: find.byKey(key), matching: matching);

/// Whether [row] has the picked row's filled and bordered box (surface4 with
/// a border; the icon box has no border).
bool _pickedFill(Finder row) => find
    .descendant(
      of: row,
      matching: find.byWidgetPredicate(
        (w) =>
            w is DecoratedBox &&
            w.decoration is BoxDecoration &&
            (w.decoration as BoxDecoration).color == OmColors.surface4 &&
            (w.decoration as BoxDecoration).border != null,
      ),
    )
    .evaluate()
    .isNotEmpty;

double _top(WidgetTester tester, Finder f) => tester.getTopLeft(f.first).dy;

/// Tabs until focus is inside [target].
Future<void> _tabTo(WidgetTester tester, Finder target) async {
  for (var i = 0; i < 40; i++) {
    await tester.sendKeyEvent(LogicalKeyboardKey.tab);
    await tester.pump();
    final focused = FocusManager.instance.primaryFocus?.context;
    if (focused != null && _within(focused, target)) return;
  }
  fail('Tab never reached $target');
}

bool _within(BuildContext context, Finder target) {
  final elements = target.evaluate().toSet();
  if (elements.contains(context)) return true;
  var found = false;
  context.visitAncestorElements((a) {
    if (elements.contains(a)) {
      found = true;
      return false;
    }
    return true;
  });
  return found;
}

/// Whether a box filled with [color] wraps, or sits in, [target].
bool _filled(WidgetTester tester, Finder target, Color color) {
  bool fills(Widget w) =>
      (w is DecoratedBox &&
          w.decoration is BoxDecoration &&
          (w.decoration as BoxDecoration).color == color) ||
      (w is ColoredBox && w.color == color);
  final boxes = find.byWidgetPredicate(
    (w) => w is DecoratedBox || w is ColoredBox,
  );
  return [
    ...find.ancestor(of: target, matching: boxes).evaluate(),
    ...find.descendant(of: target, matching: boxes).evaluate(),
    ...target.evaluate(),
  ].any((e) => fills(e.widget));
}

/// The innermost colour [text] is painted in.
Color? _textColor(WidgetTester tester, String text) {
  final paragraph = tester.renderObject<RenderParagraph>(find.text(text).first);
  Color? color;
  paragraph.text.visitChildren((span) {
    color = span.style?.color ?? color;
    return true;
  });
  return color;
}

/// A picker whose folder dialog stays open until [answer] completes.
class _HeldPicker extends FakeFilePicker {
  final answer = Completer<String?>();
  int opened = 0;

  @override
  Future<String?> getDirectoryPath({
    String? dialogTitle,
    bool lockParentWindow = false,
    String? initialDirectory,
  }) {
    opened++;
    return answer.future;
  }
}

/// The cursor a mouse shows over the centre of [target]; the mouse is removed
/// afterwards.
Future<MouseCursor?> _cursorOver(WidgetTester tester, Finder target) async {
  await tester.ensureVisible(target.first);
  await tester.pump();
  final at = tester.getCenter(target.first);
  final mouse = await tester.createGesture(kind: PointerDeviceKind.mouse);
  await mouse.addPointer(location: const Offset(1, 1));
  try {
    await tester.pump();
    await mouse.moveTo(at);
    await tester.pump();
    return RendererBinding.instance.mouseTracker.debugDeviceActiveCursor(1);
  } finally {
    await mouse.removePointer();
    await tester.pump();
  }
}

/// Whether a [Pressable] in [target] draws its focus ring (the accent border
/// over the control).
bool _ringOn(Finder target) => find
    .descendant(
      of: target,
      matching: find.byWidgetPredicate(
        (w) =>
            w is DecoratedBox &&
            w.position == DecorationPosition.foreground &&
            w.decoration is BoxDecoration &&
            (w.decoration as BoxDecoration).border is Border &&
            ((w.decoration as BoxDecoration).border! as Border).top.color ==
                OmColors.accent,
      ),
    )
    .evaluate()
    .isNotEmpty;

Future<void> _press(WidgetTester tester, LogicalKeyboardKey key) async {
  await tester.sendKeyEvent(key);
  await _settle(tester);
}

/// The "remove destination…" link of the edit page.
Finder _removeLink() => find.ancestor(
  of: find.text('remove destination…'),
  matching: find.byType(Pressable),
);

/// The "next" button of the add page.
Finder _nextButton() =>
    find.ancestor(of: find.text('next'), matching: find.byType(SheetButton));

/// A fresh destination at [place], daily at 03:00.
DestinationView _dailyDesktop(String id, BackupPlace place, {int keep = 14}) =>
    _desktop(
      id,
      place,
      schedule: const BackupScheduleDaily(BackupWallTime(3, 0)),
      keep: keep,
    );

void main() {
  holdFontFetches();

  // -------------------------------------------------------------------------
  // AC1 one add page: ON NAS, then ON THIS COMPUTER
  // -------------------------------------------------------------------------
  group('AC1 the kind picker', () {
    testWidgets(
      'the add page of a hosted vault lists ON NAS locations then ON THIS COMPUTER in order',
      (tester) async {
        final probe = _probe();
        await _pumpAdd(
          tester,
          view: _hostedView(),
          kind: DestinationKind.server,
          probe: probe,
        );

        expect(_inPage(find.text('add a destination')), findsOneWidget);
        expect(
          _inPage(find.text('where should backups of work go?')),
          findsOneWidget,
        );
        expect(_inPage(find.text('BACKUPS · WORK · NAS')), findsOneWidget);

        final order = <Finder>[
          find.text('ON NAS'),
          find.byKey(backupLocationOptionKey('loc_backups')),
          find.byKey(backupLocationOptionKey('loc_archive')),
          find.byKey(backupLocationOptionKey('loc_offsite')),
          find.text('ON THIS COMPUTER'),
          find.byKey(_icloudRow),
          find.byKey(_googleWork),
          find.byKey(_googleConnor),
          find.byKey(_oneDriveRow),
          find.byKey(backupsDestinationChooseKey),
        ];
        for (final f in order) {
          expect(f, findsOneWidget, reason: '$f');
        }
        for (var i = 1; i < order.length; i++) {
          expect(
            _top(tester, order[i]),
            greaterThan(_top(tester, order[i - 1])),
            reason: '${order[i]} comes after ${order[i - 1]}',
          );
        }
        // Exactly one row per Google Drive account and per OneDrive name.
        expect(
          find.byKey(backupDestinationKey(BackupProvider.googleDrive, 2)),
          findsNothing,
        );
        expect(
          find.byKey(backupDestinationKey(BackupProvider.oneDrive, 1)),
          findsNothing,
        );

        // Each row's name and path line (board A3 · 1).
        for (final (key, name, line) in [
          (
            backupLocationOptionKey('loc_offsite'),
            '/volume2/offsite',
            'nas writes /volume2/offsite/work',
          ),
          (
            backupLocationOptionKey('loc_backups'),
            '/backups',
            'nas writes /backups/work',
          ),
          (_icloudRow, 'iCloud Drive', 'iCloud Drive/Open Memex Backups'),
          (
            _googleWork,
            'Google Drive · connor.work@example.com',
            'My Drive/Open Memex Backups',
          ),
          (
            _googleConnor,
            'Google Drive · connor@example.com',
            'My Drive/Open Memex Backups',
          ),
          (
            _oneDriveRow,
            'OneDrive · Personal',
            'OneDrive-Personal/Open Memex Backups',
          ),
          (
            backupsDestinationChooseKey,
            'choose folder…',
            'a nas share, an external disk or any folder',
          ),
        ]) {
          expect(_inKey(key, find.text(name)), findsOneWidget, reason: name);
          expect(_inKey(key, find.text(line)), findsOneWidget, reason: line);
        }
      },
    );

    testWidgets('the add page of a local vault shows only ON THIS COMPUTER', (
      tester,
    ) async {
      await _pumpAdd(tester, view: _localView());

      expect(_inPage(find.text('add a destination')), findsOneWidget);
      expect(_inPage(find.text('BACKUPS · JOURNAL')), findsOneWidget);
      expect(find.text('ON THIS COMPUTER'), findsOneWidget);
      expect(find.text('ON NAS'), findsNothing);
      expect(
        find.byWidgetPredicate(
          (w) =>
              w.key is ValueKey<String> &&
              (w.key! as ValueKey<String>).value.startsWith(
                'backups-location-',
              ),
        ),
        findsNothing,
      );
      expect(find.byKey(_icloudRow), findsOneWidget);
      expect(find.byKey(backupsDestinationChooseKey), findsOneWidget);
    });

    testWidgets(
      'opening add from the desktop group scrolls to ON THIS COMPUTER',
      (tester) async {
        final locations = [
          for (var i = 0; i < 8; i++)
            HostedBackupLocation(id: 'loc_$i', path: '/volume$i/backups'),
        ];
        await _pumpAdd(
          tester,
          view: _hostedView(locations: locations),
          kind: DestinationKind.desktop,
          size: const Size(1200, 480),
        );
        await tester.pump(const Duration(seconds: 1));

        final header = find.text('ON THIS COMPUTER');
        expect(header, findsOneWidget);
        final viewport = tester.getRect(
          find.ancestor(of: header, matching: find.byType(Scrollable)).first,
        );
        final rect = tester.getRect(header);
        expect(rect.top, greaterThanOrEqualTo(viewport.top - 0.5));
        expect(rect.bottom, lessThanOrEqualTo(viewport.bottom + 0.5));
      },
    );

    testWidgets('opening add from the server group shows ON NAS', (
      tester,
    ) async {
      final locations = [
        for (var i = 0; i < 8; i++)
          HostedBackupLocation(id: 'loc_$i', path: '/volume$i/backups'),
      ];
      await _pumpAdd(
        tester,
        view: _hostedView(locations: locations),
        kind: DestinationKind.server,
        size: const Size(1200, 480),
      );
      await tester.pump(const Duration(seconds: 1));

      final header = find.text('ON NAS');
      expect(header, findsOneWidget);
      final viewport = tester.getRect(
        find.ancestor(of: header, matching: find.byType(Scrollable)).first,
      );
      final rect = tester.getRect(header);
      expect(rect.top, greaterThanOrEqualTo(viewport.top - 0.5));
      expect(rect.bottom, lessThanOrEqualTo(viewport.bottom + 0.5));
    });

    testWidgets('nothing is picked when the add page opens', (tester) async {
      final page = await _pumpAdd(tester, view: _localView());

      expect(find.byKey(_icloudRow), findsOneWidget);
      await _next(tester);

      expect(_onScheduleStep(), isFalse);
      expect(page.route, const BackupSheetAdd(DestinationKind.desktop));
    });
  });

  // -------------------------------------------------------------------------
  // AC2 duplicates
  // -------------------------------------------------------------------------
  group('AC2 a place already used', () {
    testWidgets(
      'a cloud folder already used is disabled with the duplicate line and cannot be picked',
      (tester) async {
        final probe = _probe();
        final page = await _pumpAdd(
          tester,
          probe: probe,
          view: _hostedView(
            desktop: [
              _desktop(
                'd1',
                CloudPlace(
                  provider: BackupProvider.googleDrive,
                  account: 'connor@example.com',
                  path: _googlePath(probe, 'connor@example.com'),
                ),
              ),
            ],
          ),
        );

        expect(_inKey(_googleConnor, find.text(_dupLine)), findsOneWidget);
        expect(
          _inKey(_googleConnor, find.text('My Drive/Open Memex Backups')),
          findsNothing,
        );
        expect(_inKey(_googleWork, find.text(_dupLine)), findsNothing);
        expect(_inKey(_icloudRow, find.text(_dupLine)), findsNothing);

        await _pick(tester, _googleConnor);
        await _next(tester);
        expect(_onScheduleStep(), isFalse);

        // A free row still goes through.
        await _pick(tester, _icloudRow);
        await _next(tester);
        expect(_onScheduleStep(), isTrue);
        expect(_inPage(find.text('iCloud Drive')), findsWidgets);
        expect(page.backups.saves, isEmpty);
      },
    );

    testWidgets(
      'a server location already used is disabled with the duplicate line and cannot be picked',
      (tester) async {
        final page = await _pumpAdd(
          tester,
          kind: DestinationKind.server,
          view: _hostedView(
            server: [
              _server('default', _locBackups),
              _server('s2', _locArchive),
            ],
          ),
        );

        for (final id in ['loc_backups', 'loc_archive']) {
          expect(
            _inKey(backupLocationOptionKey(id), find.text(_dupLine)),
            findsOneWidget,
            reason: id,
          );
        }
        expect(
          _inKey(backupLocationOptionKey('loc_offsite'), find.text(_dupLine)),
          findsNothing,
        );

        await _pick(tester, backupLocationOptionKey('loc_archive'));
        await _next(tester);
        expect(_onScheduleStep(), isFalse);

        await _pick(tester, backupLocationOptionKey('loc_offsite'));
        await _next(tester);
        expect(_onScheduleStep(), isTrue);
        expect(page.backups.saves, isEmpty);
      },
    );

    testWidgets(
      'choose folder of an existing destination folder is refused inline and next stays disabled',
      (tester) async {
        final picker = installFakeFilePicker()
          ..directories.add('/Volumes/nas/backups');
        final probe = _probe()..addDirectory('/Volumes/nas/backups');
        final page = await _pumpAdd(
          tester,
          probe: probe,
          view: _localView(
            desktop: [
              _desktop('d1', const FolderPlace('/Volumes/nas/backups')),
            ],
          ),
        );

        await _pick(tester, backupsDestinationChooseKey);

        expect(picker.calls, hasLength(1));
        expect(picker.calls.single.method, 'getDirectoryPath');
        expect(
          _inKey(backupsPageErrorKey, find.textContaining(_dupLine)),
          findsOneWidget,
        );
        await _next(tester);
        expect(_onScheduleStep(), isFalse);
        expect(page.backups.saves, isEmpty);
      },
    );

    testWidgets(
      'choose folder through a symlink to an existing destination folder is refused',
      (tester) async {
        installFakeFilePicker().directories.add('/Volumes/link');
        final probe = _probe()
          ..addDirectory('/Volumes/nas/backups')
          ..addSymlink('/Volumes/link', '/Volumes/nas/backups');
        final page = await _pumpAdd(
          tester,
          probe: probe,
          view: _localView(
            desktop: [
              _desktop('d1', const FolderPlace('/Volumes/nas/backups')),
            ],
          ),
        );

        await _pick(tester, backupsDestinationChooseKey);

        expect(
          _inKey(backupsPageErrorKey, find.textContaining(_dupLine)),
          findsOneWidget,
        );
        await _next(tester);
        expect(_onScheduleStep(), isFalse);
        expect(page.backups.saves, isEmpty);
      },
    );
  });

  // -------------------------------------------------------------------------
  // AC3 defaults after a kind is picked
  // -------------------------------------------------------------------------
  group('AC3 the schedule step defaults', () {
    testWidgets(
      'a picked cloud folder starts daily at 03:00 when changed keeping 30',
      (tester) async {
        final probe = _probe();
        final page = await _pumpAdd(tester, view: _localView(), probe: probe);

        await _pick(tester, _icloudRow);
        await _next(tester);

        expect(_inPage(find.text('iCloud Drive')), findsWidgets);
        expect(
          _inPage(
            find.text('iCloud Drive/Open Memex Backups · on this computer'),
          ),
          findsOneWidget,
        );
        expect(_inPage(find.text('ADD A DESTINATION')), findsOneWidget);
        expect(_inPage(find.text('BACKUP SCHEDULE')), findsOneWidget);
        expect(
          _inKey(backupsScheduleTimeKey, find.text('03:00')),
          findsOneWidget,
        );
        expect(_inKey(backupsKeepKey, find.text('30')), findsOneWidget);

        await _save(tester);

        final saved =
            page.backups.callsTo('addDesktopDestination').single.argument!
                as DesktopDestination;
        expect(saved.schedule, const BackupScheduleDaily(BackupWallTime(3, 0)));
        expect(saved.onlyWhenChanged, isTrue);
        expect(saved.keep, backupKeepDefault);
      },
    );

    testWidgets(
      'a picked server location starts daily at 03:00 when changed keeping the server default_keep',
      (tester) async {
        final page = await _pumpAdd(
          tester,
          kind: DestinationKind.server,
          view: _hostedView(
            server: [_server('default', _locBackups)],
            defaultKeep: int.parse('14'),
          ),
        );

        await _pick(tester, backupLocationOptionKey('loc_offsite'));
        await _next(tester);

        expect(_inPage(find.text('nas · /volume2/offsite')), findsWidgets);
        expect(
          _inPage(find.text('/volume2/offsite/work · on nas')),
          findsOneWidget,
        );
        expect(
          _inKey(backupsScheduleTimeKey, find.text('03:00')),
          findsOneWidget,
        );
        // The server's zone (UTC) differs from this computer's (UTC+1).
        expect(_inPage(find.text('nas time (UTC)')), findsOneWidget);
        expect(_inKey(backupsKeepKey, find.text('14')), findsOneWidget);

        await _save(tester);

        final (_, entries) = _put(
          page.backups.callsTo('saveServerDestinations').single,
        );
        expect(entries.last, (
          null,
          'loc_offsite',
          const BackupScheduleDaily(BackupWallTime(3, 0)),
          true,
          14,
        ));
      },
    );

    testWidgets('a desktop schedule step shows no server time note', (
      tester,
    ) async {
      await _pumpAdd(tester, view: _hostedView());

      await _pick(tester, _icloudRow);
      await _next(tester);

      expect(_onScheduleStep(), isTrue);
      expect(find.textContaining('nas time'), findsNothing);
    });
  });

  // -------------------------------------------------------------------------
  // AC4 the page saves what the schedule editor makes
  // -------------------------------------------------------------------------
  group('AC4 the add page saves the edited schedule', () {
    testWidgets('a weekly schedule made on the schedule step is saved', (
      tester,
    ) async {
      final page = await _pumpAdd(tester, view: _localView());

      await _pick(tester, _icloudRow);
      await _next(tester);
      await _tap(tester, find.byKey(backupScheduleKindKey('weekly')));
      await _tap(tester, find.byKey(backupsScheduleDayKey));
      await _tap(tester, find.text('saturday').last);
      await tester.enterText(find.byKey(backupsScheduleTimeKey), '21:00');
      await tester.testTextInput.receiveAction(TextInputAction.done);
      await _settle(tester);
      await _save(tester);

      final saved =
          page.backups.callsTo('addDesktopDestination').single.argument!
              as DesktopDestination;
      expect(
        saved.schedule,
        const BackupScheduleWeekly(BackupWeekday.sat, BackupWallTime(21, 0)),
      );
    });

    testWidgets(
      'an every 6 hours schedule made on the schedule step is saved',
      (tester) async {
        final page = await _pumpAdd(
          tester,
          kind: DestinationKind.server,
          view: _hostedView(server: [_server('default', _locBackups)]),
        );

        await _pick(tester, backupLocationOptionKey('loc_offsite'));
        await _next(tester);
        await _tap(tester, find.byKey(backupScheduleKindKey('every_hours')));
        await _tap(tester, find.byKey(backupsScheduleHoursKey));
        await _tap(tester, find.text('6 hours').last);
        await _save(tester);

        final (_, entries) = _put(
          page.backups.callsTo('saveServerDestinations').single,
        );
        expect(entries.last.$3, const BackupScheduleEveryHours(6));
      },
    );
  });

  // -------------------------------------------------------------------------
  // AC5 add saves once and returns to the list
  // -------------------------------------------------------------------------
  group('AC5 add', () {
    testWidgets(
      'add saves a cloud folder through A2 once and returns to the list',
      (tester) async {
        final probe = _probe();
        final page = await _pumpAdd(tester, view: _localView(), probe: probe);

        await _pick(tester, _icloudRow);
        await _next(tester);
        expect(
          find.descendant(
            of: find.byKey(backupsPageSaveKey),
            matching: find.text('add destination'),
          ),
          findsOneWidget,
        );
        await _save(tester);

        expect(page.backups.saves, hasLength(1));
        final call = page.backups.callsTo('addDesktopDestination').single;
        expect(call.vault, _local);
        final saved = call.argument! as DesktopDestination;
        expect(saved.id, isNotEmpty);
        expect(saved.kind, DesktopDestinationKind.cloud);
        expect(saved.provider, BackupProvider.icloud);
        expect(saved.account, isNull);
        expect(saved.path, _icloudPath(probe));
        // R3: the app makes the Open Memex Backups folder.
        expect(probe.createdDirectories, contains(_icloudPath(probe)));
        expect(page.route, const BackupSheetList());
      },
    );

    testWidgets('add saves a Google Drive account with its account', (
      tester,
    ) async {
      final probe = _probe();
      final page = await _pumpAdd(tester, view: _hostedView(), probe: probe);

      await _pick(tester, _googleWork);
      await _next(tester);
      await _save(tester);

      final call = page.backups.callsTo('addDesktopDestination').single;
      expect(call.vault, _hosted);
      final saved = call.argument! as DesktopDestination;
      expect(saved.kind, DesktopDestinationKind.cloud);
      expect(saved.provider, BackupProvider.googleDrive);
      expect(saved.account, 'connor.work@example.com');
      expect(saved.path, _googlePath(probe, 'connor.work@example.com'));
      expect(page.backups.callsTo('saveServerDestinations'), isEmpty);
      expect(page.route, const BackupSheetList());
    });

    testWidgets('add saves a chosen folder as a folder destination', (
      tester,
    ) async {
      installFakeFilePicker().directories.add('/Volumes/disk/backups');
      final probe = _probe()..addDirectory('/Volumes/disk/backups');
      final page = await _pumpAdd(
        tester,
        probe: probe,
        view: _localView(
          desktop: [_desktop('d1', const FolderPlace('/Volumes/nas/backups'))],
        ),
      );

      await _pick(tester, backupsDestinationChooseKey);
      expect(find.byKey(backupsPageErrorKey), findsNothing);
      await _next(tester);
      expect(_inPage(find.text('backups')), findsWidgets);
      await _save(tester);

      final saved =
          page.backups.callsTo('addDesktopDestination').single.argument!
              as DesktopDestination;
      expect(saved.id, isNot('d1'));
      expect(saved.kind, DesktopDestinationKind.folder);
      expect(saved.provider, isNull);
      expect(saved.path, '/Volumes/disk/backups');
      expect(page.route, const BackupSheetList());
    });

    testWidgets(
      'add saves a server location with the current revision in one PUT and returns to the list',
      (tester) async {
        final page = await _pumpAdd(
          tester,
          kind: DestinationKind.server,
          view: _hostedView(
            locations: const [_locBackups, _locOffsite],
            server: [_server('default', _locBackups)],
            revision: int.parse('7'),
          ),
        );

        await _pick(tester, backupLocationOptionKey('loc_offsite'));
        await _next(tester);
        await _save(tester);

        expect(page.backups.saves, hasLength(1));
        final call = page.backups.callsTo('saveServerDestinations').single;
        expect(call.vault, _hosted);
        final (revision, entries) = _put(call);
        expect(revision, 7);
        expect(entries, [
          (
            'default',
            'loc_backups',
            const BackupScheduleEveryHours(24),
            true,
            30,
          ),
          (
            null,
            'loc_offsite',
            const BackupScheduleDaily(BackupWallTime(3, 0)),
            true,
            14,
          ),
        ]);
        expect(page.route, const BackupSheetList());
      },
    );

    testWidgets(
      'a cloud folder that cannot be made keeps the add page open and saves nothing',
      (tester) async {
        final probe = _probe();
        probe.denyCreate(_icloudPath(probe));
        final page = await _pumpAdd(tester, view: _localView(), probe: probe);

        await _pick(tester, _icloudRow);
        await _next(tester);
        if (find.byKey(backupsPageSaveKey).evaluate().isNotEmpty) {
          await _save(tester);
        }

        expect(find.byKey(backupsPageErrorKey), findsOneWidget);
        expect(page.backups.saves, isEmpty);
        expect(page.route, const BackupSheetAdd(DestinationKind.desktop));
      },
    );

    testWidgets(
      'a refused server save keeps the add page open with the reason',
      (tester) async {
        final backups = _U2Backups()
          ..saveResult = const DestinationsInvalid(
            'invalid_argument',
            'a duplicate location',
          );
        final page = await _pumpAdd(
          tester,
          kind: DestinationKind.server,
          backups: backups,
          view: _hostedView(server: [_server('default', _locBackups)]),
        );

        await _pick(tester, backupLocationOptionKey('loc_offsite'));
        await _next(tester);
        await _save(tester);

        expect(page.backups.callsTo('saveServerDestinations'), hasLength(1));
        expect(find.byKey(backupsPageErrorKey), findsOneWidget);
        expect(page.route, const BackupSheetAdd(DestinationKind.server));
      },
    );
  });

  // -------------------------------------------------------------------------
  // AC6 the limit of 8
  // -------------------------------------------------------------------------
  group('AC6 the limit of 8', () {
    testWidgets('with 8 desktop destinations a save is refused inline', (
      tester,
    ) async {
      final backups = _U2Backups()..addResult = false;
      final page = await _pumpAdd(
        tester,
        backups: backups,
        view: _localView(
          desktop: [
            for (var i = 0; i < maxDestinationsPerKind; i++)
              _desktop('d$i', FolderPlace('/Volumes/disk$i')),
          ],
        ),
      );

      await _pick(tester, _icloudRow);
      await _next(tester);
      if (find.byKey(backupsPageSaveKey).evaluate().isNotEmpty) {
        await _save(tester);
      }

      expect(
        _inKey(backupsPageErrorKey, find.textContaining(_limitLine)),
        findsOneWidget,
      );
      expect(page.route, const BackupSheetAdd(DestinationKind.desktop));
    });

    testWidgets('with 8 server destinations a save is refused inline', (
      tester,
    ) async {
      final locations = [
        for (var i = 0; i <= maxDestinationsPerKind; i++)
          HostedBackupLocation(id: 'loc_$i', path: '/volume$i/backups'),
      ];
      final backups = _U2Backups()
        ..saveResult = const DestinationsInvalid(
          'invalid_argument',
          'more than 8 destinations',
        );
      final page = await _pumpAdd(
        tester,
        kind: DestinationKind.server,
        backups: backups,
        view: _hostedView(
          locations: locations,
          server: [
            for (var i = 0; i < maxDestinationsPerKind; i++)
              _server('s$i', locations[i]),
          ],
        ),
      );

      await _pick(tester, backupLocationOptionKey('loc_8'));
      await _next(tester);
      if (find.byKey(backupsPageSaveKey).evaluate().isNotEmpty) {
        await _save(tester);
      }

      expect(
        _inKey(backupsPageErrorKey, find.textContaining(_limitLine)),
        findsOneWidget,
      );
      expect(page.route, const BackupSheetAdd(DestinationKind.server));
    });
  });

  // -------------------------------------------------------------------------
  // AC7 the edit page
  // -------------------------------------------------------------------------
  DestinationView icloudDest(FakeCloudFolderProbe probe) => _desktop(
    'dst_icloud',
    CloudPlace(provider: BackupProvider.icloud, path: _icloudPath(probe)),
    schedule: const BackupScheduleEveryHours(24),
    keep: 14,
  );

  group('AC7 the edit page', () {
    testWidgets('the edit page shows the cloud folder as fixed text', (
      tester,
    ) async {
      final probe = _probe();
      await _pumpEdit(
        tester,
        probe: probe,
        view: _localView(desktop: [icloudDest(probe)]),
        destinationId: 'dst_icloud',
      );

      expect(_inPage(find.text('iCloud Drive')), findsWidgets);
      expect(
        _inPage(
          find.text('iCloud Drive/Open Memex Backups · on this computer'),
        ),
        findsOneWidget,
      );
      expect(
        _inPage(
          find.text(
            'to use another folder, remove this destination and add one.',
          ),
        ),
        findsOneWidget,
      );
      // Fixed: no picker row, no editable path.
      expect(find.byKey(backupsDestinationChooseKey), findsNothing);
      expect(find.byKey(_icloudRow), findsNothing);
      for (final field in tester.widgetList<EditableText>(
        find.byType(EditableText),
      )) {
        expect(field.controller.text, isNot(contains('Open Memex Backups')));
      }
      // The current values on the first frame.
      expect(_inKey(backupsKeepKey, find.text('14')), findsOneWidget);
      expect(
        _inKey(backupsScheduleHoursKey, find.text('24 hours')),
        findsOneWidget,
      );
    });

    testWidgets('the edit page shows the server location as fixed text', (
      tester,
    ) async {
      await _pumpEdit(
        tester,
        view: _hostedView(
          server: [
            _server('default', _locBackups),
            _server('s2', _locOffsite, keep: 90),
          ],
        ),
        destinationId: 's2',
      );

      expect(_inPage(find.text('nas · /volume2/offsite')), findsWidgets);
      expect(
        _inPage(find.text('/volume2/offsite/work · on nas')),
        findsOneWidget,
      );
      expect(
        find.byWidgetPredicate(
          (w) =>
              w.key is ValueKey<String> &&
              (w.key! as ValueKey<String>).value.startsWith(
                'backups-location-',
              ),
        ),
        findsNothing,
      );
      expect(_inKey(backupsKeepKey, find.text('90')), findsOneWidget);
    });

    testWidgets(
      'edit saves only schedule only when changed and keep of a desktop destination',
      (tester) async {
        final probe = _probe();
        final page = await _pumpEdit(
          tester,
          probe: probe,
          view: _localView(desktop: [icloudDest(probe)]),
          destinationId: 'dst_icloud',
        );

        await _tap(tester, find.byKey(backupScheduleKindKey('off')));
        await _tap(tester, find.byKey(backupsOnlyWhenChangedKey));
        await _tap(tester, find.byKey(_keepIncKey));
        expect(
          find.descendant(
            of: find.byKey(backupsPageSaveKey),
            matching: find.text('save'),
          ),
          findsOneWidget,
        );
        await _save(tester);

        expect(page.backups.saves, hasLength(1));
        final call = page.backups.callsTo('updateDesktopDestination').single;
        expect(call.vault, _local);
        expect(
          call.argument,
          DesktopDestination(
            id: 'dst_icloud',
            kind: DesktopDestinationKind.cloud,
            provider: BackupProvider.icloud,
            path: _icloudPath(probe),
            schedule: const BackupScheduleOff(),
            onlyWhenChanged: false,
            keep: int.parse('15'),
          ),
        );
        expect(page.route, const BackupSheetList());
      },
    );

    testWidgets(
      'edit saves a server destination in one PUT with the current revision keeping the others',
      (tester) async {
        final page = await _pumpEdit(
          tester,
          view: _hostedView(
            revision: int.parse('7'),
            server: [
              _server('default', _locBackups),
              _server(
                's2',
                _locOffsite,
                schedule: const BackupScheduleDaily(BackupWallTime(3, 0)),
                keep: 14,
              ),
            ],
          ),
          destinationId: 's2',
        );

        await _tap(tester, find.byKey(backupScheduleKindKey('off')));
        await _tap(tester, find.byKey(_keepDecKey));
        await _save(tester);

        expect(page.backups.saves, hasLength(1));
        final (revision, entries) = _put(
          page.backups.callsTo('saveServerDestinations').single,
        );
        expect(revision, 7);
        expect(entries, [
          (
            'default',
            'loc_backups',
            const BackupScheduleEveryHours(24),
            true,
            30,
          ),
          ('s2', 'loc_offsite', const BackupScheduleOff(), true, 13),
        ]);
        expect(page.route, const BackupSheetList());
      },
    );

    testWidgets(
      'a refused desktop update keeps the edit page open with the reason',
      (tester) async {
        final probe = _probe();
        final page = await _pumpEdit(
          tester,
          probe: probe,
          backups: _U2Backups()..updateResult = false,
          view: _localView(desktop: [icloudDest(probe)]),
          destinationId: 'dst_icloud',
        );

        await _tap(tester, find.byKey(_keepIncKey));
        await _save(tester);

        expect(page.backups.callsTo('updateDesktopDestination'), hasLength(1));
        expect(find.byKey(backupsPageErrorKey), findsOneWidget);
        expect(page.route, const BackupSheetEdit('dst_icloud'));
      },
    );

    testWidgets(
      'an unreachable server save keeps the edit page open with the reason',
      (tester) async {
        final page = await _pumpEdit(
          tester,
          backups: _U2Backups()..saveResult = const DestinationsUnreachable(),
          view: _hostedView(server: [_server('default', _locBackups)]),
          destinationId: 'default',
        );

        await _tap(tester, find.byKey(_keepIncKey));
        await _save(tester);

        expect(page.backups.callsTo('saveServerDestinations'), hasLength(1));
        expect(find.byKey(backupsPageErrorKey), findsOneWidget);
        expect(page.route, const BackupSheetEdit('default'));
      },
    );

    testWidgets('a typed keep above 365 saves 365', (tester) async {
      final probe = _probe();
      final page = await _pumpEdit(
        tester,
        probe: probe,
        view: _localView(desktop: [icloudDest(probe)]),
        destinationId: 'dst_icloud',
      );

      expect(find.byKey(backupsKeepKey), findsOneWidget);

      await tester.enterText(find.byKey(backupsKeepKey), '400');
      await tester.testTextInput.receiveAction(TextInputAction.done);
      await _settle(tester);
      expect(_inKey(backupsKeepKey, find.text('365')), findsOneWidget);
      await _save(tester);

      final saved =
          page.backups.callsTo('updateDesktopDestination').single.argument!
              as DesktopDestination;
      expect(saved.keep, backupKeepMax);
    });

    testWidgets('a typed keep below 1 saves 1', (tester) async {
      final probe = _probe();
      final page = await _pumpEdit(
        tester,
        probe: probe,
        view: _localView(desktop: [icloudDest(probe)]),
        destinationId: 'dst_icloud',
      );

      expect(find.byKey(backupsKeepKey), findsOneWidget);

      await tester.enterText(find.byKey(backupsKeepKey), '0');
      await tester.testTextInput.receiveAction(TextInputAction.done);
      await _settle(tester);
      expect(_inKey(backupsKeepKey, find.text('1')), findsOneWidget);
      await _save(tester);

      final saved =
          page.backups.callsTo('updateDesktopDestination').single.argument!
              as DesktopDestination;
      expect(saved.keep, backupKeepMin);
    });

    testWidgets(
      'an every schedule on the edit page counts from the last backup here',
      (tester) async {
        final probe = _probe();
        await _pumpEdit(
          tester,
          probe: probe,
          view: _localView(desktop: [icloudDest(probe)]),
          destinationId: 'dst_icloud',
        );

        expect(
          _inPage(find.textContaining('counted from the last backup here')),
          findsOneWidget,
        );
      },
    );

    testWidgets(
      'an every schedule of a server destination counts from the last backup there',
      (tester) async {
        await _pumpEdit(
          tester,
          view: _hostedView(server: [_server('default', _locBackups)]),
          destinationId: 'default',
        );

        expect(
          _inPage(find.textContaining('counted from the last backup there')),
          findsOneWidget,
        );
        expect(
          _inPage(find.textContaining('counted from the last backup here')),
          findsNothing,
        );
      },
    );
  });

  // -------------------------------------------------------------------------
  // AC8 settings conflict (P6, board A6 · 5)
  // -------------------------------------------------------------------------
  group('AC8 settings conflict', () {
    VaultBackupsView reRead() => _hostedView(
      revision: 8,
      conflict: true,
      server: [
        _server('default', _locBackups),
        _server(
          's2',
          _locOffsite,
          schedule: const BackupScheduleWeekly(
            BackupWeekday.mon,
            BackupWallTime(6, 0),
          ),
          keep: 60,
        ),
      ],
    );

    _U2Backups conflicting() => _U2Backups()
      ..saveResult = const DestinationsConflict()
      ..onServerSave = (b) {
        b.setView(reRead());
        b.onServerSave = null;
      };

    VaultBackupsView before() => _hostedView(
      revision: 7,
      server: [
        _server('default', _locBackups),
        _server('s2', _locOffsite, keep: 14),
      ],
    );

    testWidgets(
      'a settings conflict keeps the edit page open with the warn notice and the re-read values',
      (tester) async {
        final page = await _pumpEdit(
          tester,
          backups: conflicting(),
          view: before(),
          destinationId: 's2',
        );

        await _tap(tester, find.byKey(_keepIncKey));
        await _save(tester);

        expect(page.backups.callsTo('saveServerDestinations'), hasLength(1));
        expect(page.route, const BackupSheetEdit('s2'));
        expect(find.byKey(backupsEditPageKey), findsOneWidget);
        expect(
          _inKey(backupsConflictKey, find.text(_conflictLine)),
          findsOneWidget,
        );
        expect(
          _filled(tester, find.byKey(backupsConflictKey), OmColors.warnBg),
          isTrue,
          reason: 'the notice is warn-tinted',
        );
        // The fields show what the server holds now.
        expect(_inKey(backupsKeepKey, find.text('60')), findsOneWidget);
        expect(
          _inKey(backupsScheduleDayKey, find.text('monday')),
          findsOneWidget,
        );
        expect(
          _inKey(backupsScheduleTimeKey, find.text('06:00')),
          findsOneWidget,
        );
      },
    );

    testWidgets(
      'after a conflict save is enabled and sends the re-read revision',
      (tester) async {
        final backups = conflicting();
        final page = await _pumpEdit(
          tester,
          backups: backups,
          view: before(),
          destinationId: 's2',
        );

        await _tap(tester, find.byKey(_keepIncKey));
        await _save(tester);
        backups.saveResult = const DestinationsSaved(HostedDestinations());
        await _save(tester);

        final puts = page.backups.callsTo('saveServerDestinations');
        expect(puts, hasLength(2));
        final (revision, entries) = _put(puts.last);
        expect(revision, 8);
        expect(entries.last, (
          's2',
          'loc_offsite',
          const BackupScheduleWeekly(BackupWeekday.mon, BackupWallTime(6, 0)),
          true,
          60,
        ));
        expect(page.route, const BackupSheetList());
        expect(find.byKey(backupsConflictKey), findsNothing);
      },
    );
  });

  // -------------------------------------------------------------------------
  // AC9 the remove dialog (R7, L-214-1)
  // -------------------------------------------------------------------------
  group('AC9 the remove dialog', () {
    DestinationView google(FakeCloudFolderProbe probe) => _desktop(
      'dst_google',
      CloudPlace(
        provider: BackupProvider.googleDrive,
        account: 'connor@example.com',
        path: _googlePath(probe, 'connor@example.com'),
      ),
    );

    testWidgets('the remove dialog says removing deletes no backup file', (
      tester,
    ) async {
      final dest = google(_probe());
      await _openRemove(
        tester,
        view: _hostedView(desktop: [dest]),
        destination: dest,
      );

      expect(find.byKey(backupsRemoveDialogKey), findsOneWidget);
      expect(
        _inKey(
          backupsRemoveDialogKey,
          find.text('remove Google Drive · connor@example.com?'),
        ),
        findsOneWidget,
      );
      expect(
        _inKey(
          backupsRemoveDialogKey,
          find.textContaining('open memex stops backing up work there.'),
        ),
        findsOneWidget,
      );
      expect(
        _inKey(
          backupsRemoveDialogKey,
          find.textContaining('stay where they are: removing deletes none.'),
        ),
        findsOneWidget,
      );
    });

    testWidgets(
      'the server remove dialog names the location and deletes none',
      (tester) async {
        final dest = _server('s2', _locArchive);
        await _openRemove(
          tester,
          view: _hostedView(server: [_server('default', _locBackups), dest]),
          destination: dest,
        );

        expect(
          _inKey(
            backupsRemoveDialogKey,
            find.text('remove nas · /mnt/archive?'),
          ),
          findsOneWidget,
        );
        expect(
          _inKey(
            backupsRemoveDialogKey,
            find.textContaining('nas stops backing up work to /mnt/archive.'),
          ),
          findsOneWidget,
        );
        expect(
          _inKey(
            backupsRemoveDialogKey,
            find.textContaining(
              'the backups already in /mnt/archive/work stay where they are: '
              'removing deletes none.',
            ),
          ),
          findsOneWidget,
        );
      },
    );

    testWidgets(
      'confirming removal of a desktop destination removes it once and completes true',
      (tester) async {
        final dest = google(_probe());
        final (page, result) = await _openRemove(
          tester,
          view: _hostedView(desktop: [dest]),
          destination: dest,
        );

        await _tap(tester, find.byKey(backupsRemoveConfirmKey));

        expect(page.backups.saves, hasLength(1));
        final call = page.backups.callsTo('removeDesktopDestination').single;
        expect(call.vault, _hosted);
        expect(call.argument, 'dst_google');
        expect(result.done, isTrue);
        expect(result.value, isTrue);
        expect(find.byKey(backupsRemoveDialogKey), findsNothing);
      },
    );

    testWidgets(
      'confirming removal of a server destination saves the rest in one PUT with the current revision',
      (tester) async {
        final dest = _server('s2', _locArchive, keep: 14);
        final (page, result) = await _openRemove(
          tester,
          view: _hostedView(
            revision: int.parse('7'),
            server: [
              _server('default', _locBackups),
              dest,
              _server('s3', _locOffsite, keep: 90),
            ],
          ),
          destination: dest,
        );

        await _tap(tester, find.byKey(backupsRemoveConfirmKey));

        expect(page.backups.saves, hasLength(1));
        final (revision, entries) = _put(
          page.backups.callsTo('saveServerDestinations').single,
        );
        expect(revision, 7);
        expect(entries, [
          (
            'default',
            'loc_backups',
            const BackupScheduleEveryHours(24),
            true,
            30,
          ),
          ('s3', 'loc_offsite', const BackupScheduleEveryHours(24), true, 90),
        ]);
        expect(result.value, isTrue);
      },
    );

    testWidgets('cancel in the remove dialog changes nothing', (tester) async {
      final dest = google(_probe());
      final (page, result) = await _openRemove(
        tester,
        view: _hostedView(desktop: [dest]),
        destination: dest,
      );
      expect(
        _inKey(
          backupsRemoveDialogKey,
          find.textContaining('removing deletes none.'),
        ),
        findsOneWidget,
      );

      await _tap(tester, find.byKey(backupsRemoveCancelKey));

      expect(page.backups.saves, isEmpty);
      expect(result.done, isTrue);
      expect(result.value, isFalse);
      expect(find.byKey(backupsRemoveDialogKey), findsNothing);
    });

    testWidgets('a conflicting removal keeps the dialog open with the reason', (
      tester,
    ) async {
      final dest = _server('s2', _locArchive);
      final (page, result) = await _openRemove(
        tester,
        backups: _U2Backups()..saveResult = const DestinationsConflict(),
        view: _hostedView(server: [_server('default', _locBackups), dest]),
        destination: dest,
      );

      await _tap(tester, find.byKey(backupsRemoveConfirmKey));

      expect(page.backups.callsTo('saveServerDestinations'), hasLength(1));
      expect(find.byKey(backupsRemoveDialogKey), findsOneWidget);
      expect(
        _inKey(backupsRemoveDialogKey, find.textContaining(_conflictLine)),
        findsOneWidget,
      );
      expect(result.done, isFalse);
    });

    testWidgets(
      'remove destination on the edit page removes once and returns to the list',
      (tester) async {
        final probe = _probe();
        final page = await _pumpEdit(
          tester,
          probe: probe,
          view: _localView(desktop: [icloudDest(probe)]),
          destinationId: 'dst_icloud',
        );

        expect(find.text('remove destination…'), findsOneWidget);

        expect(_textColor(tester, 'remove destination…'), OmColors.danger);
        await _tap(tester, find.text('remove destination…'));
        expect(find.byKey(backupsRemoveDialogKey), findsOneWidget);
        await _tap(tester, find.byKey(backupsRemoveConfirmKey));

        expect(page.backups.saves, hasLength(1));
        expect(
          page.backups.callsTo('removeDesktopDestination').single.argument,
          'dst_icloud',
        );
        expect(page.route, const BackupSheetList());
      },
    );

    testWidgets('cancel of remove on the edit page stays on the edit page', (
      tester,
    ) async {
      final probe = _probe();
      final page = await _pumpEdit(
        tester,
        probe: probe,
        view: _localView(desktop: [icloudDest(probe)]),
        destinationId: 'dst_icloud',
      );

      await _tap(tester, find.text('remove destination…'));
      await _tap(tester, find.byKey(backupsRemoveCancelKey));

      expect(page.backups.saves, isEmpty);
      expect(page.route, const BackupSheetEdit('dst_icloud'));
      expect(find.byKey(backupsEditPageKey), findsOneWidget);
    });
  });

  // -------------------------------------------------------------------------
  // AC10 busy guards, back and Escape
  // -------------------------------------------------------------------------
  group('AC10 busy guards and leaving without saving', () {
    testWidgets('two presses of add in one frame save once', (tester) async {
      final backups = _U2Backups()..hold = Completer<void>();
      final page = await _pumpAdd(tester, backups: backups, view: _localView());
      await _pick(tester, _icloudRow);
      await _next(tester);
      final add = find.byKey(backupsPageSaveKey);
      expect(add, findsOneWidget);
      await tester.ensureVisible(add);
      await tester.pump();

      await tester.tap(add);
      await tester.tap(add);
      await tester.pump();
      backups.hold!.complete();
      await _settle(tester);

      expect(page.backups.callsTo('addDesktopDestination'), hasLength(1));
    });

    testWidgets(
      'two presses of add on a server location in one frame PUT once',
      (tester) async {
        final backups = _U2Backups()..hold = Completer<void>();
        final page = await _pumpAdd(
          tester,
          kind: DestinationKind.server,
          backups: backups,
          view: _hostedView(server: [_server('default', _locBackups)]),
        );
        await _pick(tester, backupLocationOptionKey('loc_offsite'));
        await _next(tester);
        final add = find.byKey(backupsPageSaveKey);
        expect(add, findsOneWidget);
        await tester.ensureVisible(add);
        await tester.pump();

        await tester.tap(add);
        await tester.tap(add);
        await tester.pump();
        backups.hold!.complete();
        await _settle(tester);

        expect(page.backups.callsTo('saveServerDestinations'), hasLength(1));
      },
    );

    testWidgets('two presses of save in one frame save once', (tester) async {
      final probe = _probe();
      final backups = _U2Backups()..hold = Completer<void>();
      final page = await _pumpEdit(
        tester,
        probe: probe,
        backups: backups,
        view: _localView(desktop: [icloudDest(probe)]),
        destinationId: 'dst_icloud',
      );
      final save = find.byKey(backupsPageSaveKey);
      expect(save, findsOneWidget);
      await tester.ensureVisible(save);
      await tester.pump();

      await tester.tap(save);
      await tester.tap(save);
      await tester.pump();
      backups.hold!.complete();
      await _settle(tester);

      expect(page.backups.callsTo('updateDesktopDestination'), hasLength(1));
    });

    testWidgets('two presses of remove in one frame remove once', (
      tester,
    ) async {
      final probe = _probe();
      final dest = icloudDest(probe);
      final backups = _U2Backups()..hold = Completer<void>();
      final (page, _) = await _openRemove(
        tester,
        backups: backups,
        view: _localView(desktop: [dest]),
        destination: dest,
      );
      final remove = find.byKey(backupsRemoveConfirmKey);
      expect(
        _inKey(
          backupsRemoveDialogKey,
          find.textContaining('removing deletes none.'),
        ),
        findsOneWidget,
      );

      await tester.tap(remove);
      await tester.tap(remove);
      await tester.pump();
      backups.hold!.complete();
      await _settle(tester);

      expect(page.backups.callsTo('removeDesktopDestination'), hasLength(1));
    });

    testWidgets('a held Enter on add saves once', (tester) async {
      final page = await _pumpAdd(tester, view: _localView());
      await _pick(tester, _icloudRow);
      await _next(tester);
      await _tabTo(tester, find.byKey(backupsPageSaveKey));

      await tester.sendKeyDownEvent(LogicalKeyboardKey.enter);
      await _settle(tester);
      await tester.sendKeyRepeatEvent(LogicalKeyboardKey.enter);
      await tester.pump();
      await tester.sendKeyRepeatEvent(LogicalKeyboardKey.enter);
      await tester.pump();
      await tester.sendKeyUpEvent(LogicalKeyboardKey.enter);
      await _settle(tester);

      expect(page.backups.callsTo('addDesktopDestination'), hasLength(1));
    });

    testWidgets('a held Enter on save saves once', (tester) async {
      final probe = _probe();
      final page = await _pumpEdit(
        tester,
        probe: probe,
        view: _localView(desktop: [icloudDest(probe)]),
        destinationId: 'dst_icloud',
      );
      await _tabTo(tester, find.byKey(backupsPageSaveKey));

      await tester.sendKeyDownEvent(LogicalKeyboardKey.enter);
      await _settle(tester);
      await tester.sendKeyRepeatEvent(LogicalKeyboardKey.enter);
      await tester.pump();
      await tester.sendKeyRepeatEvent(LogicalKeyboardKey.enter);
      await tester.pump();
      await tester.sendKeyUpEvent(LogicalKeyboardKey.enter);
      await _settle(tester);

      expect(page.backups.callsTo('updateDesktopDestination'), hasLength(1));
    });

    testWidgets(
      'the back arrow on the add page returns to the list without saving',
      (tester) async {
        final page = await _pumpAdd(tester, view: _localView());
        await _pick(tester, _icloudRow);

        await _tap(tester, find.byKey(backupsPageBackKey));

        expect(page.route, const BackupSheetList());
        expect(page.backups.saves, isEmpty);
      },
    );

    testWidgets(
      'the back arrow on the schedule step returns to the list without saving',
      (tester) async {
        final page = await _pumpAdd(tester, view: _localView());
        await _pick(tester, _icloudRow);
        await _next(tester);
        expect(_onScheduleStep(), isTrue);

        await _tap(tester, find.byKey(backupsPageBackKey));

        expect(page.route, const BackupSheetList());
        expect(page.backups.saves, isEmpty);
      },
    );

    testWidgets('Escape on the add page returns to the list without saving', (
      tester,
    ) async {
      final page = await _pumpAdd(tester, view: _localView());
      expect(find.byKey(_icloudRow), findsOneWidget);

      await tester.sendKeyEvent(LogicalKeyboardKey.escape);
      await _settle(tester);

      expect(page.route, const BackupSheetList());
      expect(page.backups.saves, isEmpty);
    });

    testWidgets(
      'Escape on the schedule step returns to the list without saving',
      (tester) async {
        final page = await _pumpAdd(tester, view: _localView());
        await _pick(tester, _icloudRow);
        await _next(tester);
        expect(_onScheduleStep(), isTrue);

        await tester.sendKeyEvent(LogicalKeyboardKey.escape);
        await _settle(tester);

        expect(page.route, const BackupSheetList());
        expect(page.backups.saves, isEmpty);
      },
    );

    testWidgets(
      'the back arrow on the edit page returns to the list without saving',
      (tester) async {
        final probe = _probe();
        final page = await _pumpEdit(
          tester,
          probe: probe,
          view: _localView(desktop: [icloudDest(probe)]),
          destinationId: 'dst_icloud',
        );
        await _tap(tester, find.byKey(_keepIncKey));

        await _tap(tester, find.byKey(backupsPageBackKey));

        expect(page.route, const BackupSheetList());
        expect(page.backups.saves, isEmpty);
      },
    );

    testWidgets('Escape on the edit page returns to the list without saving', (
      tester,
    ) async {
      final probe = _probe();
      final page = await _pumpEdit(
        tester,
        probe: probe,
        view: _localView(desktop: [icloudDest(probe)]),
        destinationId: 'dst_icloud',
      );
      await _tap(tester, find.byKey(_keepIncKey));

      await tester.sendKeyEvent(LogicalKeyboardKey.escape);
      await _settle(tester);

      expect(page.route, const BackupSheetList());
      expect(page.backups.saves, isEmpty);
    });

    testWidgets('cancel on the add page returns to the list without saving', (
      tester,
    ) async {
      final page = await _pumpAdd(tester, view: _localView());
      await _pick(tester, _icloudRow);

      await _tap(tester, find.byKey(backupsPageCancelKey));

      expect(page.route, const BackupSheetList());
      expect(page.backups.saves, isEmpty);
    });

    testWidgets('cancel on the edit page returns to the list without saving', (
      tester,
    ) async {
      final probe = _probe();
      final page = await _pumpEdit(
        tester,
        probe: probe,
        view: _localView(desktop: [icloudDest(probe)]),
        destinationId: 'dst_icloud',
      );
      await _tap(tester, find.byKey(_keepIncKey));

      await _tap(tester, find.byKey(backupsPageCancelKey));

      expect(page.route, const BackupSheetList());
      expect(page.backups.saves, isEmpty);
    });

    testWidgets('back on the schedule step returns to the kind picker', (
      tester,
    ) async {
      final page = await _pumpAdd(tester, view: _localView());
      await _pick(tester, _icloudRow);
      await _next(tester);
      expect(_onScheduleStep(), isTrue);

      await _tap(tester, find.text('back'));

      expect(_onScheduleStep(), isFalse);
      expect(find.byKey(_icloudRow), findsOneWidget);
      expect(page.route, const BackupSheetAdd(DestinationKind.desktop));
      expect(page.backups.saves, isEmpty);
    });
  });

  // -------------------------------------------------------------------------
  // AC11 720 px at 1.3x text
  // -------------------------------------------------------------------------
  group('AC11 720 px at 1.3x text', () {
    const narrow = Size(720, 800);

    testWidgets('the add page lays out at 720 px and 1.3x text', (
      tester,
    ) async {
      await _pumpAdd(
        tester,
        kind: DestinationKind.server,
        view: _hostedView(server: [_server('default', _locBackups)]),
        size: narrow,
        textScale: 1.3,
      );

      expect(_inPage(find.text('add a destination')), findsOneWidget);
      expect(
        find.byKey(backupLocationOptionKey('loc_backups')),
        findsOneWidget,
      );
      expect(tester.takeException(), isNull);
    });

    testWidgets('the schedule step lays out at 720 px and 1.3x text', (
      tester,
    ) async {
      const long = HostedBackupLocation(
        id: 'loc_long',
        path: '/volume2/offsite/a/rather/long/backup/location/path/name',
      );
      await _pumpAdd(
        tester,
        kind: DestinationKind.server,
        view: _hostedView(locations: const [_locBackups, long]),
        size: narrow,
        textScale: 1.3,
      );
      await _pick(tester, backupLocationOptionKey('loc_long'));
      await _next(tester);

      expect(_onScheduleStep(), isTrue);
      expect(find.byKey(backupsPageSaveKey), findsOneWidget);
      expect(tester.takeException(), isNull);
    });

    testWidgets(
      'the edit page with a conflict lays out at 720 px and 1.3x text',
      (tester) async {
        final backups = _U2Backups()
          ..saveResult = const DestinationsConflict()
          ..onServerSave = (b) => b.setView(
            _hostedView(
              conflict: true,
              server: [
                _server(
                  'default',
                  _locBackups,
                  schedule: const BackupScheduleWeekly(
                    BackupWeekday.wed,
                    BackupWallTime(21, 0),
                  ),
                ),
              ],
            ),
          );
        await _pumpEdit(
          tester,
          backups: backups,
          view: _hostedView(server: [_server('default', _locBackups)]),
          destinationId: 'default',
          size: narrow,
          textScale: 1.3,
        );
        await _tap(tester, find.byKey(_keepIncKey));
        await _save(tester);

        expect(find.byKey(backupsConflictKey), findsOneWidget);
        expect(tester.takeException(), isNull);
      },
    );

    testWidgets('the remove dialog lays out at 720 px and 1.3x text', (
      tester,
    ) async {
      final dest = _server('s2', _locArchive);
      await _openRemove(
        tester,
        view: _hostedView(server: [_server('default', _locBackups), dest]),
        destination: dest,
        size: narrow,
        textScale: 1.3,
      );

      expect(
        _inKey(backupsRemoveDialogKey, find.textContaining('deletes none')),
        findsOneWidget,
      );
      expect(tester.takeException(), isNull);
    });
  });

  // -------------------------------------------------------------------------
  // Contracts the doc comments promise (verify-mode pins)
  // -------------------------------------------------------------------------
  group('AC10 held keys press a button once', () {
    for (final (name, key) in [
      ('a held Space on add saves once', LogicalKeyboardKey.space),
      ('a held numpad Enter on add saves once', LogicalKeyboardKey.numpadEnter),
    ]) {
      testWidgets(name, (tester) async {
        final page = await _pumpAdd(tester, view: _localView());
        await _pick(tester, _icloudRow);
        await _next(tester);
        await _tabTo(tester, find.byKey(backupsPageSaveKey));

        await tester.sendKeyDownEvent(key);
        await _settle(tester);
        await tester.sendKeyRepeatEvent(key);
        await tester.pump();
        await tester.sendKeyRepeatEvent(key);
        await tester.pump();
        await tester.sendKeyUpEvent(key);
        await _settle(tester);

        expect(page.backups.callsTo('addDesktopDestination'), hasLength(1));
      });
    }

    // The page frame drops a held key's repeats before anything above it
    // sees them; a text field keeps them. An ancestor Focus records which
    // repeats get past the frame.
    Future<List<KeyEvent>> repeatsPastFrame(
      WidgetTester tester, {
      required Finder focus,
      required LogicalKeyboardKey key,
      bool tap = false,
    }) async {
      final seen = <KeyEvent>[];
      final probe = _probe();
      await _pump(
        tester,
        Focus(
          canRequestFocus: false,
          onKeyEvent: (_, event) {
            seen.add(event);
            return KeyEventResult.ignored;
          },
          child: EditDestinationPage(
            vault: _local,
            destinationId: 'dst_icloud',
          ),
        ),
        view: _localView(desktop: [icloudDest(probe)]),
        route: const BackupSheetEdit('dst_icloud'),
        probe: probe,
      );
      if (tap) {
        await tester.tap(focus);
        await tester.pump();
      } else {
        await _tabTo(tester, focus);
      }
      seen.clear();
      await tester.sendKeyDownEvent(key);
      await tester.sendKeyRepeatEvent(key);
      await tester.sendKeyRepeatEvent(key);
      await tester.sendKeyUpEvent(key);
      await tester.pump();
      return seen.whereType<KeyRepeatEvent>().toList();
    }

    for (final (name, key) in [
      ('a held Enter is dropped by the page frame', LogicalKeyboardKey.enter),
      (
        'a held numpad Enter is dropped by the page frame',
        LogicalKeyboardKey.numpadEnter,
      ),
      ('a held Space is dropped by the page frame', LogicalKeyboardKey.space),
    ]) {
      testWidgets(name, (tester) async {
        final repeats = await repeatsPastFrame(
          tester,
          focus: find.byKey(backupsPageSaveKey),
          key: key,
        );
        expect(repeats, isEmpty);
      });
    }

    testWidgets('a held key in a text field keeps its repeats', (tester) async {
      final repeats = await repeatsPastFrame(
        tester,
        focus: find.byKey(backupsKeepKey),
        key: LogicalKeyboardKey.space,
        tap: true,
      );
      expect(repeats, hasLength(2));
    });

    testWidgets('other held keys pass the page frame', (tester) async {
      final repeats = await repeatsPastFrame(
        tester,
        focus: find.byKey(backupsPageSaveKey),
        key: LogicalKeyboardKey.keyA,
      );
      expect(repeats, hasLength(2));
    });

    testWidgets('a held Space on save saves once', (tester) async {
      final probe = _probe();
      final page = await _pumpEdit(
        tester,
        probe: probe,
        view: _localView(desktop: [icloudDest(probe)]),
        destinationId: 'dst_icloud',
      );
      await _tabTo(tester, find.byKey(backupsPageSaveKey));

      await tester.sendKeyDownEvent(LogicalKeyboardKey.space);
      await _settle(tester);
      await tester.sendKeyRepeatEvent(LogicalKeyboardKey.space);
      await tester.pump();
      await tester.sendKeyUpEvent(LogicalKeyboardKey.space);
      await _settle(tester);

      expect(page.backups.callsTo('updateDesktopDestination'), hasLength(1));
    });
  });

  group('AC5 an add the controller refused', () {
    testWidgets(
      'an add refused by the controller with no duplicate and room left says the settings were not saved',
      (tester) async {
        final backups = _U2Backups()..addResult = false;
        final page = await _pumpAdd(
          tester,
          backups: backups,
          view: _localView(
            desktop: [_desktop('d1', const FolderPlace('/Volumes/disk1'))],
          ),
        );

        await _pick(tester, _icloudRow);
        await _next(tester);
        await _save(tester);

        expect(page.backups.callsTo('addDesktopDestination'), hasLength(1));
        expect(
          _inKey(
            backupsPageErrorKey,
            find.text(
              "open memex couldn't save these settings. go back to the list "
              'and try again.',
            ),
          ),
          findsOneWidget,
        );
        expect(find.text(_dupLine), findsNothing);
        expect(find.textContaining(_limitLine), findsNothing);
        expect(page.route, const BackupSheetAdd(DestinationKind.desktop));
      },
    );

    testWidgets(
      'an add refused by the controller once the place is listed shows the duplicate line',
      (tester) async {
        final probe = _probe();
        final backups = _U2Backups()..addResult = false;
        backups.onDesktopAdd = (b) {
          // Another computer's settings now list iCloud Drive.
          b.setView(
            _localView(
              desktop: [
                _desktop(
                  'dst_other',
                  CloudPlace(
                    provider: BackupProvider.icloud,
                    path: _icloudPath(probe),
                  ),
                ),
              ],
            ),
          );
          b.onDesktopAdd = null;
        };
        final page = await _pumpAdd(
          tester,
          backups: backups,
          probe: probe,
          view: _localView(),
        );

        await _pick(tester, _icloudRow);
        await _next(tester);
        await _save(tester);

        expect(
          _inKey(backupsPageErrorKey, find.text(_dupLine)),
          findsOneWidget,
        );
        expect(find.textContaining(_limitLine), findsNothing);
        expect(page.route, const BackupSheetAdd(DestinationKind.desktop));
      },
    );

    testWidgets(
      'an add refused by the controller once the vault is full shows the limit line',
      (tester) async {
        final backups = _U2Backups()..addResult = false;
        backups.onDesktopAdd = (b) {
          b.setView(
            _localView(
              desktop: [
                for (var i = 0; i < maxDestinationsPerKind; i++)
                  _desktop('d$i', FolderPlace('/Volumes/disk$i')),
              ],
            ),
          );
          b.onDesktopAdd = null;
        };
        final page = await _pumpAdd(
          tester,
          backups: backups,
          view: _localView(
            desktop: [_desktop('d1', const FolderPlace('/Volumes/disk1'))],
          ),
        );

        await _pick(tester, _icloudRow);
        await _next(tester);
        await _save(tester);

        expect(
          _inKey(backupsPageErrorKey, find.textContaining(_limitLine)),
          findsOneWidget,
        );
        expect(find.text(_dupLine), findsNothing);
        expect(page.route, const BackupSheetAdd(DestinationKind.desktop));
      },
    );

    testWidgets('a retry after a refused add saves and clears the line', (
      tester,
    ) async {
      final backups = _U2Backups()..addResult = false;
      final page = await _pumpAdd(tester, backups: backups, view: _localView());

      await _pick(tester, _icloudRow);
      await _next(tester);
      await _save(tester);
      expect(find.byKey(backupsPageErrorKey), findsOneWidget);

      backups.addResult = true;
      await _save(tester);

      expect(page.backups.callsTo('addDesktopDestination'), hasLength(2));
      expect(find.byKey(backupsPageErrorKey), findsNothing);
      expect(page.route, const BackupSheetList());
    });
  });

  group('AC2 choose folder that cannot be used', () {
    testWidgets(
      'choose folder of a folder that is gone shows the reason and next stays disabled',
      (tester) async {
        installFakeFilePicker().directories.add('/Volumes/gone');
        final page = await _pumpAdd(tester, view: _localView());

        await _pick(tester, backupsDestinationChooseKey);

        expect(
          _inKey(backupsPageErrorKey, find.textContaining('/Volumes/gone')),
          findsOneWidget,
        );
        expect(
          _inKey(backupsDestinationChooseKey, find.byKey(backupsPageErrorKey)),
          findsOneWidget,
        );
        await _next(tester);
        expect(_onScheduleStep(), isFalse);
        expect(page.backups.saves, isEmpty);
      },
    );

    testWidgets('a cancelled folder picker picks nothing and shows no line', (
      tester,
    ) async {
      final picker = installFakeFilePicker();
      final page = await _pumpAdd(tester, view: _localView());

      await _pick(tester, backupsDestinationChooseKey);

      expect(picker.calls, hasLength(1));
      expect(find.byKey(backupsPageErrorKey), findsNothing);
      expect(
        _inKey(
          backupsDestinationChooseKey,
          find.text('a nas share, an external disk or any folder'),
        ),
        findsOneWidget,
      );
      await _next(tester);
      expect(_onScheduleStep(), isFalse);
      expect(page.backups.saves, isEmpty);
    });

    testWidgets(
      'a usable folder after a refused one clears the line and goes on',
      (tester) async {
        final picker = installFakeFilePicker()
          ..directories.addAll(['/Volumes/gone', '/Volumes/nas/backups']);
        final probe = _probe()..addDirectory('/Volumes/nas/backups');
        await _pumpAdd(tester, probe: probe, view: _localView());

        await _pick(tester, backupsDestinationChooseKey);
        expect(find.byKey(backupsPageErrorKey), findsOneWidget);
        await _pick(tester, backupsDestinationChooseKey);

        expect(picker.calls, hasLength(2));
        expect(find.byKey(backupsPageErrorKey), findsNothing);
        expect(
          _inKey(
            backupsDestinationChooseKey,
            find.text('/Volumes/nas/backups'),
          ),
          findsOneWidget,
        );
        await _next(tester);
        expect(_onScheduleStep(), isTrue);
      },
    );
  });

  group('AC3 the server time note on the add page', () {
    testWidgets(
      'a server in the same zone as this computer shows no time note',
      (tester) async {
        await _pumpAdd(
          tester,
          kind: DestinationKind.server,
          view: _hostedView(
            timeZone: HostedTimeZone(
              name: 'UTC',
              utcOffsetMinutes: backupHarnessUtcOffset.inMinutes,
            ),
          ),
        );

        await _pick(tester, backupLocationOptionKey('loc_offsite'));
        await _next(tester);

        expect(_onScheduleStep(), isTrue);
        expect(find.textContaining('nas time'), findsNothing);
      },
    );
  });

  group('AC7 the edit page notes and missing destination', () {
    testWidgets('a destination removed meanwhile sends the edit page back', (
      tester,
    ) async {
      final probe = _probe();
      // The page opens once the route is the edit route, as the sheet does.
      final show = ValueNotifier<bool>(false);
      addTearDown(show.dispose);
      final page = await _pump(
        tester,
        ValueListenableBuilder<bool>(
          valueListenable: show,
          builder: (_, shown, _) => shown
              ? const EditDestinationPage(
                  vault: _local,
                  destinationId: 'dst_gone',
                )
              : const SizedBox.shrink(),
        ),
        view: _localView(desktop: [icloudDest(probe)]),
        route: const BackupSheetEdit('dst_gone'),
        probe: probe,
      );
      expect(page.route, const BackupSheetEdit('dst_gone'));

      show.value = true;
      await _settle(tester);

      expect(page.route, const BackupSheetList());
      expect(page.backups.saves, isEmpty);
    });

    DestinationView zoned(HostedTimeZone? zone) => DestinationView(
      id: 'default',
      place: const ServerPlace(
        serverName: 'nas',
        locationId: 'loc_backups',
        locationPath: '/backups',
      ),
      schedule: const BackupScheduleDaily(BackupWallTime(3, 0)),
      onlyWhenChanged: true,
      keep: 30,
      serverTimeZone: zone,
    );

    testWidgets('a server destination in another zone shows the zone name', (
      tester,
    ) async {
      await _pumpEdit(
        tester,
        view: _hostedView(
          server: [
            zoned(
              const HostedTimeZone(name: 'Europe/Berlin', utcOffsetMinutes: 60),
            ),
          ],
        ),
        destinationId: 'default',
      );

      expect(_inPage(find.text('nas time (Europe/Berlin)')), findsOneWidget);
    });

    testWidgets('a server zone without a name shows its UTC offset', (
      tester,
    ) async {
      await _pumpEdit(
        tester,
        view: _hostedView(
          server: [zoned(const HostedTimeZone(utcOffsetMinutes: 330))],
        ),
        destinationId: 'default',
      );
      expect(_inPage(find.text('nas time (UTC+05:30)')), findsOneWidget);
    });

    testWidgets('a negative server offset shows a minus and its minutes', (
      tester,
    ) async {
      await _pumpEdit(
        tester,
        view: _hostedView(
          server: [zoned(const HostedTimeZone(utcOffsetMinutes: -420))],
        ),
        destinationId: 'default',
      );
      expect(_inPage(find.text('nas time (UTC-07:00)')), findsOneWidget);
    });

    testWidgets('a zero server offset without a name shows UTC', (
      tester,
    ) async {
      await _pumpEdit(
        tester,
        view: _hostedView(
          server: [zoned(const HostedTimeZone(utcOffsetMinutes: 0))],
        ),
        destinationId: 'default',
      );
      expect(_inPage(find.text('nas time (UTC)')), findsOneWidget);
    });

    testWidgets('a server destination in this computers zone shows no note', (
      tester,
    ) async {
      await _pumpEdit(
        tester,
        view: _hostedView(server: [zoned(null)]),
        destinationId: 'default',
      );

      expect(_inPage(find.byKey(backupsScheduleTimeKey)), findsOneWidget);
      expect(find.textContaining('nas time'), findsNothing);
    });

    testWidgets('a desktop destination never shows a server time note', (
      tester,
    ) async {
      final desktop = DestinationView(
        id: 'd1',
        place: const FolderPlace('/Volumes/disk1'),
        schedule: const BackupScheduleDaily(BackupWallTime(3, 0)),
        onlyWhenChanged: true,
        keep: 14,
        serverTimeZone: const HostedTimeZone(
          name: 'Europe/Berlin',
          utcOffsetMinutes: 60,
        ),
      );
      await _pumpEdit(
        tester,
        view: _localView(desktop: [desktop]),
        destinationId: 'd1',
      );

      expect(_inPage(find.byKey(backupsScheduleTimeKey)), findsOneWidget);
      expect(find.textContaining('nas time'), findsNothing);
    });
  });

  group('AC7 the keep stepper on the pages', () {
    testWidgets('the keep steps one at a time and stops at 1 and 365', (
      tester,
    ) async {
      final probe = _probe();
      final page = await _pumpEdit(
        tester,
        probe: probe,
        view: _localView(desktop: [icloudDest(probe)]),
        destinationId: 'dst_icloud',
      );

      await _tap(tester, find.byKey(_keepIncKey));
      expect(_inKey(backupsKeepKey, find.text('15')), findsOneWidget);
      await _tap(tester, find.byKey(_keepDecKey));
      await _tap(tester, find.byKey(_keepDecKey));
      expect(_inKey(backupsKeepKey, find.text('13')), findsOneWidget);

      await tester.enterText(find.byKey(backupsKeepKey), '365');
      await tester.testTextInput.receiveAction(TextInputAction.done);
      await _settle(tester);
      await _tap(tester, find.byKey(_keepIncKey));
      expect(_inKey(backupsKeepKey, find.text('365')), findsOneWidget);

      await tester.enterText(find.byKey(backupsKeepKey), '1');
      await tester.testTextInput.receiveAction(TextInputAction.done);
      await _settle(tester);
      await _tap(tester, find.byKey(_keepDecKey));
      expect(_inKey(backupsKeepKey, find.text('1')), findsOneWidget);

      await _save(tester);
      final saved =
          page.backups.callsTo('updateDesktopDestination').single.argument!
              as DesktopDestination;
      expect(saved.keep, 1);
    });

    testWidgets('a typed keep is read when the field loses focus', (
      tester,
    ) async {
      final probe = _probe();
      final page = await _pumpEdit(
        tester,
        probe: probe,
        view: _localView(desktop: [icloudDest(probe)]),
        destinationId: 'dst_icloud',
      );

      await tester.enterText(find.byKey(backupsKeepKey), '900');
      await tester.pump();
      FocusManager.instance.primaryFocus?.unfocus();
      await _settle(tester);
      expect(_inKey(backupsKeepKey, find.text('365')), findsOneWidget);

      await _save(tester);
      final saved =
          page.backups.callsTo('updateDesktopDestination').single.argument!
              as DesktopDestination;
      expect(saved.keep, 365);
    });

    testWidgets('a typed keep that is not a number shows the last keep again', (
      tester,
    ) async {
      final probe = _probe();
      final page = await _pumpEdit(
        tester,
        probe: probe,
        view: _localView(desktop: [icloudDest(probe)]),
        destinationId: 'dst_icloud',
      );

      await tester.enterText(find.byKey(backupsKeepKey), 'lots');
      await tester.testTextInput.receiveAction(TextInputAction.done);
      await _settle(tester);
      expect(_inKey(backupsKeepKey, find.text('14')), findsOneWidget);

      await _save(tester);
      final saved =
          page.backups.callsTo('updateDesktopDestination').single.argument!
              as DesktopDestination;
      expect(saved.keep, 14);
    });

    testWidgets('a typed keep is saved without leaving the field first', (
      tester,
    ) async {
      final probe = _probe();
      final page = await _pumpEdit(
        tester,
        probe: probe,
        view: _localView(desktop: [icloudDest(probe)]),
        destinationId: 'dst_icloud',
      );

      await tester.enterText(find.byKey(backupsKeepKey), '45');
      await tester.pump();
      await _save(tester);

      final saved =
          page.backups.callsTo('updateDesktopDestination').single.argument!
              as DesktopDestination;
      expect(saved.keep, 45);
    });
  });

  group('AC9 the remove dialog while and after saving', () {
    DestinationView google(FakeCloudFolderProbe probe) => _desktop(
      'dst_google',
      CloudPlace(
        provider: BackupProvider.googleDrive,
        account: 'connor@example.com',
        path: _googlePath(probe, 'connor@example.com'),
      ),
    );

    testWidgets('a desktop removal that throws keeps the dialog and retries', (
      tester,
    ) async {
      final dest = google(_probe());
      final backups = _U2Backups()..removeError = Exception('disk');
      final (page, result) = await _openRemove(
        tester,
        backups: backups,
        view: _hostedView(desktop: [dest]),
        destination: dest,
      );

      await _tap(tester, find.byKey(backupsRemoveConfirmKey));

      expect(
        _inKey(
          backupsRemoveDialogKey,
          find.text("open memex couldn't remove this destination. try again."),
        ),
        findsOneWidget,
      );
      expect(result.done, isFalse);

      await _tap(tester, find.byKey(backupsRemoveConfirmKey));

      expect(page.backups.callsTo('removeDesktopDestination'), hasLength(2));
      expect(result.value, isTrue);
      expect(find.byKey(backupsRemoveDialogKey), findsNothing);
    });

    testWidgets(
      'escape the barrier and cancel cannot close the dialog while it saves',
      (tester) async {
        final dest = google(_probe());
        final backups = _U2Backups()..hold = Completer<void>();
        final (page, result) = await _openRemove(
          tester,
          backups: backups,
          view: _hostedView(desktop: [dest]),
          destination: dest,
        );

        await tester.tap(find.byKey(backupsRemoveConfirmKey));
        await tester.pump();

        await tester.sendKeyEvent(LogicalKeyboardKey.escape);
        await tester.pump(const Duration(milliseconds: 100));
        await tester.tapAt(const Offset(4, 4));
        await tester.pump(const Duration(milliseconds: 100));
        await tester.tap(find.byKey(backupsRemoveCancelKey));
        await tester.pump(const Duration(milliseconds: 100));

        expect(find.byKey(backupsRemoveDialogKey), findsOneWidget);
        expect(result.done, isFalse);

        backups.hold!.complete();
        await _settle(tester);

        expect(page.backups.callsTo('removeDesktopDestination'), hasLength(1));
        expect(result.value, isTrue);
        expect(find.byKey(backupsRemoveDialogKey), findsNothing);
      },
    );

    testWidgets('escape closes the dialog when nothing is saving', (
      tester,
    ) async {
      final dest = google(_probe());
      final (page, result) = await _openRemove(
        tester,
        view: _hostedView(desktop: [dest]),
        destination: dest,
      );

      await tester.sendKeyEvent(LogicalKeyboardKey.escape);
      await _settle(tester);

      expect(find.byKey(backupsRemoveDialogKey), findsNothing);
      expect(result.value, isFalse);
      expect(page.backups.saves, isEmpty);
    });

    for (final (name, answer, line) in <(String, SaveDestinationsResult, String)>[
      (
        'a removal on a server that is too old says to update it',
        const DestinationsServerTooOld(),
        'update memex on nas to choose its backup folders and schedules here.',
      ),
      (
        'a removal on a server without the vault says so',
        const DestinationsVaultGone(),
        'nas no longer has this vault.',
      ),
      (
        'a removal on an unreachable server says it is not answering',
        const DestinationsUnreachable(),
        "nas isn't answering. try again when it is.",
      ),
      (
        'a removal the server refused the token for says to check it',
        const DestinationsUnauthorized(),
        'nas refused the access token. check it in the server settings.',
      ),
      (
        'a removal the server could not save names its reason',
        const DestinationsError('internal', 'disk full'),
        "nas didn't save it: disk full.",
      ),
      (
        'a removal the server could not save without a reason says only that',
        const DestinationsError('internal', ''),
        "nas didn't save it.",
      ),
      (
        'a removal the server found invalid names its reason',
        const DestinationsInvalid('invalid_argument', 'no such location'),
        "nas didn't save it: no such location.",
      ),
    ]) {
      testWidgets(name, (tester) async {
        final dest = _server('s2', _locArchive);
        final backups = _U2Backups()..saveResult = answer;
        final (page, result) = await _openRemove(
          tester,
          backups: backups,
          view: _hostedView(server: [_server('default', _locBackups), dest]),
          destination: dest,
        );

        await _tap(tester, find.byKey(backupsRemoveConfirmKey));

        expect(_inKey(backupsRemoveDialogKey, find.text(line)), findsOneWidget);
        expect(find.byKey(backupsConflictKey), findsNothing);
        expect(result.done, isFalse);

        // Not busy any more: a second press saves again.
        await _tap(tester, find.byKey(backupsRemoveConfirmKey));
        expect(page.backups.callsTo('saveServerDestinations'), hasLength(2));
      });
    }

    testWidgets(
      'a removal that conflicts shows the notice and can be retried',
      (tester) async {
        final dest = _server('s2', _locArchive);
        final backups = _U2Backups()..saveResult = const DestinationsConflict();
        final (page, result) = await _openRemove(
          tester,
          backups: backups,
          view: _hostedView(server: [_server('default', _locBackups), dest]),
          destination: dest,
        );

        await _tap(tester, find.byKey(backupsRemoveConfirmKey));
        expect(
          _inKey(backupsRemoveDialogKey, find.text(_conflictLine)),
          findsOneWidget,
        );

        backups.saveResult = const DestinationsSaved(HostedDestinations());
        await _tap(tester, find.byKey(backupsRemoveConfirmKey));

        expect(page.backups.callsTo('saveServerDestinations'), hasLength(2));
        expect(result.value, isTrue);
      },
    );

    testWidgets('a retried removal clears the earlier reason while it saves', (
      tester,
    ) async {
      final dest = _server('s2', _locArchive);
      final backups = _U2Backups()
        ..saveResult = const DestinationsUnreachable();
      await _openRemove(
        tester,
        backups: backups,
        view: _hostedView(server: [_server('default', _locBackups), dest]),
        destination: dest,
      );
      await _tap(tester, find.byKey(backupsRemoveConfirmKey));
      expect(find.byKey(backupsPageErrorKey), findsOneWidget);

      backups.hold = Completer<void>();
      await tester.tap(find.byKey(backupsRemoveConfirmKey));
      await tester.pump();

      expect(find.byKey(backupsPageErrorKey), findsNothing);
      backups.hold!.complete();
      await _settle(tester);
    });
  });

  group('AC5 the view changes under a page that is open', () {
    testWidgets(
      'a server location another computer just added is refused with the duplicate line',
      (tester) async {
        final backups = _U2Backups();
        final page = await _pumpAdd(
          tester,
          backups: backups,
          kind: DestinationKind.server,
          view: _hostedView(server: [_server('default', _locBackups)]),
        );
        await _pick(tester, backupLocationOptionKey('loc_offsite'));
        await _next(tester);
        expect(_onScheduleStep(), isTrue);

        backups.setView(
          _hostedView(
            revision: 8,
            server: [
              _server('default', _locBackups),
              _server('s2', _locOffsite),
            ],
          ),
        );
        await _settle(tester);
        await _save(tester);

        expect(page.backups.saves, isEmpty);
        expect(
          _inKey(backupsPageErrorKey, find.text(_dupLine)),
          findsOneWidget,
        );
        expect(page.route, const BackupSheetAdd(DestinationKind.server));
      },
    );

    testWidgets(
      'a cloud folder just added elsewhere is refused with the line',
      (tester) async {
        final probe = _probe();
        final backups = _U2Backups();
        final page = await _pumpAdd(
          tester,
          backups: backups,
          probe: probe,
          view: _localView(),
        );
        await _pick(tester, _icloudRow);
        await _next(tester);

        backups.setView(
          _localView(
            desktop: [
              _desktop(
                'dst_icloud',
                CloudPlace(
                  provider: BackupProvider.icloud,
                  path: _icloudPath(probe),
                ),
              ),
            ],
          ),
        );
        await _settle(tester);
        await _save(tester);

        expect(page.backups.saves, isEmpty);
        expect(
          _inKey(backupsPageErrorKey, find.text(_dupLine)),
          findsOneWidget,
        );
      },
    );

    testWidgets('a server that stopped answering refuses the add and says so', (
      tester,
    ) async {
      final backups = _U2Backups();
      final page = await _pumpAdd(
        tester,
        backups: backups,
        kind: DestinationKind.server,
        view: _hostedView(),
      );
      await _pick(tester, backupLocationOptionKey('loc_offsite'));
      await _next(tester);

      backups.setView(
        const VaultBackupsView(
          vault: _hosted,
          server: ServerGroupView(
            serverName: 'nas',
            state: ServerGroupState.offline,
          ),
        ),
      );
      await _settle(tester);
      await _save(tester);

      expect(page.backups.saves, isEmpty);
      expect(
        _inKey(
          backupsPageErrorKey,
          find.textContaining("isn't answering. try again when it is."),
        ),
        findsOneWidget,
      );
    });
  });

  group('AC2 picking again after a refused folder', () {
    testWidgets('picking a cloud folder clears the choose folder line', (
      tester,
    ) async {
      installFakeFilePicker().directories.add('/Volumes/gone');
      await _pumpAdd(tester, view: _localView());

      await _pick(tester, backupsDestinationChooseKey);
      expect(find.byKey(backupsPageErrorKey), findsOneWidget);
      await _next(tester);
      expect(_onScheduleStep(), isFalse);

      await _pick(tester, _icloudRow);
      expect(find.byKey(backupsPageErrorKey), findsNothing);
      await _next(tester);

      expect(_onScheduleStep(), isTrue);
    });

    testWidgets('two presses of choose folder in one frame open one picker', (
      tester,
    ) async {
      final held = _HeldPicker();
      FilePicker.platform = held;
      await _pumpAdd(tester, view: _localView());
      final choose = find.byKey(backupsDestinationChooseKey);
      await tester.ensureVisible(choose);
      await tester.pump();

      await tester.tap(choose);
      await tester.tap(choose);
      await tester.pump();

      expect(held.opened, 1);
      held.answer.complete(null);
      await _settle(tester);

      // Closed again: it opens once more.
      await tester.tap(choose);
      await tester.pump();
      expect(held.opened, 2);
    });
  });

  group('AC7 the edit page while it saves and when it is gone', () {
    testWidgets('a destination removed after the page opened is not saved', (
      tester,
    ) async {
      final probe = _probe();
      final backups = _U2Backups();
      final page = await _pumpEdit(
        tester,
        backups: backups,
        probe: probe,
        view: _localView(desktop: [icloudDest(probe)]),
        destinationId: 'dst_icloud',
      );

      backups.setView(_localView());
      await _settle(tester);
      await _save(tester);

      expect(page.backups.saves, isEmpty);
      expect(page.route, const BackupSheetList());
    });

    testWidgets(
      'two presses of remove destination in one frame open one dialog',
      (tester) async {
        final probe = _probe();
        await _pumpEdit(
          tester,
          probe: probe,
          view: _localView(desktop: [icloudDest(probe)]),
          destinationId: 'dst_icloud',
        );
        final link = find.text('remove destination…');
        await tester.ensureVisible(link);
        await tester.pump();

        await tester.tap(link);
        await tester.tap(link, warnIfMissed: false);
        await _settle(tester);

        expect(find.byKey(backupsRemoveDialogKey), findsOneWidget);
      },
    );

    testWidgets('remove destination is disabled while a save runs', (
      tester,
    ) async {
      final backups = _U2Backups()..hold = Completer<void>();
      final page = await _pumpEdit(
        tester,
        backups: backups,
        view: _hostedView(server: [_server('default', _locBackups)]),
        destinationId: 'default',
      );

      await tester.tap(find.byKey(backupsPageSaveKey));
      await tester.pump();
      await tester.tap(find.text('remove destination…'), warnIfMissed: false);
      await _settle(tester);

      expect(find.byKey(backupsRemoveDialogKey), findsNothing);
      backups.hold!.complete();
      await _settle(tester);
      expect(page.backups.callsTo('saveServerDestinations'), hasLength(1));
    });

    testWidgets('a retried save clears the earlier reason while it runs', (
      tester,
    ) async {
      final backups = _U2Backups()
        ..saveResult = const DestinationsUnreachable();
      await _pumpEdit(
        tester,
        backups: backups,
        view: _hostedView(server: [_server('default', _locBackups)]),
        destinationId: 'default',
      );
      await _save(tester);
      expect(find.byKey(backupsPageErrorKey), findsOneWidget);

      backups.hold = Completer<void>();
      await tester.tap(find.byKey(backupsPageSaveKey));
      await tester.pump();

      expect(find.byKey(backupsPageErrorKey), findsNothing);
      backups.hold!.complete();
      await _settle(tester);
    });

    testWidgets('the close button pops the sheet route', (tester) async {
      await _pump(
        tester,
        const SizedBox.shrink(),
        view: _localView(),
        route: const BackupSheetList(),
      );
      final navigator = tester.state<NavigatorState>(
        find.byType(Navigator).first,
      );
      unawaited(
        navigator.push(
          MaterialPageRoute<void>(
            builder: (_) => _frame(
              const AddDestinationPage(
                vault: _local,
                kind: DestinationKind.desktop,
              ),
            ),
          ),
        ),
      );
      await _settle(tester);
      expect(find.byKey(backupsAddPageKey), findsOneWidget);

      await _tap(tester, find.byIcon(LucideIcons.x));
      await tester.pump(const Duration(seconds: 1));
      expect(navigator.canPop(), isFalse);

      expect(find.byKey(backupsAddPageKey), findsNothing);
    });
  });

  group('AC2 the picker rows read as buttons', () {
    testWidgets('a used row is disabled and named with its reason', (
      tester,
    ) async {
      final probe = _probe();
      final handle = tester.ensureSemantics();
      await _pumpAdd(
        tester,
        probe: probe,
        view: _localView(
          desktop: [
            _desktop(
              'dst_icloud',
              CloudPlace(
                provider: BackupProvider.icloud,
                path: _icloudPath(probe),
              ),
            ),
          ],
        ),
      );

      final used = tester
          .getSemantics(find.byKey(_icloudRow))
          .getSemanticsData();
      expect(used.label, contains('iCloud Drive'));
      expect(used.label, contains(_dupLine));
      expect(used.flagsCollection.isEnabled, isNot(Tristate.isTrue));

      final free = tester
          .getSemantics(find.byKey(_googleConnor))
          .getSemanticsData();
      expect(free.label, isNot(contains(_dupLine)));
      expect(free.flagsCollection.isEnabled, Tristate.isTrue);
      expect(free.flagsCollection.isChecked, CheckedState.isFalse);

      await _pick(tester, _googleConnor);
      expect(
        tester
            .getSemantics(find.byKey(_googleConnor))
            .getSemanticsData()
            .flagsCollection
            .isChecked,
        CheckedState.isTrue,
      );
      handle.dispose();
    });

    testWidgets('a used row is dimmed and the picked row is filled', (
      tester,
    ) async {
      final probe = _probe();
      await _pumpAdd(
        tester,
        probe: probe,
        view: _localView(
          desktop: [
            _desktop(
              'dst_icloud',
              CloudPlace(
                provider: BackupProvider.icloud,
                path: _icloudPath(probe),
              ),
            ),
          ],
        ),
      );

      expect(_textColor(tester, 'iCloud Drive'), OmColors.fg2);
      expect(
        _textColor(tester, 'Google Drive · connor@example.com'),
        OmColors.fg0,
      );
      expect(_pickedFill(find.byKey(_googleConnor)), isFalse);

      await _pick(tester, _googleConnor);

      expect(_pickedFill(find.byKey(_googleConnor)), isTrue);
    });
  });
  // -------------------------------------------------------------------------
  // Fix round 1: review r1 findings 1, 3, 4, 5 and the remove retry
  // -------------------------------------------------------------------------
  group('AC3 a desktop pick on a hosted vault', () {
    for (final (name, row) in <(String, Key)>[
      (
        'an iCloud pick on a hosted vault keeps 30 not the server default',
        _icloudRow,
      ),
      (
        'a Google Drive pick on a hosted vault keeps 30 not the server default',
        _googleConnor,
      ),
      (
        'a OneDrive pick on a hosted vault keeps 30 not the server default',
        _oneDriveRow,
      ),
    ]) {
      testWidgets(name, (tester) async {
        final page = await _pumpAdd(
          tester,
          view: _hostedView(
            server: [_server('default', _locBackups)],
            defaultKeep: 14,
          ),
        );

        await _pick(tester, row);
        await _next(tester);

        expect(_inKey(backupsKeepKey, find.text('30')), findsOneWidget);
        expect(_inKey(backupsKeepKey, find.text('14')), findsNothing);

        await _save(tester);

        final saved =
            page.backups.callsTo('addDesktopDestination').single.argument!
                as DesktopDestination;
        expect(saved.keep, backupKeepDefault);
        expect(saved.keep, 30);
      });
    }
  });

  group('AC8 the edit page sends the revision it was loaded from', () {
    testWidgets(
      'a save after the server list moved on sends the revision the draft came from',
      (tester) async {
        final backups = _U2Backups();
        final page = await _pumpEdit(
          tester,
          backups: backups,
          view: _hostedView(
            revision: 7,
            server: [
              _server('default', _locBackups),
              _server('s2', _locOffsite, keep: 14),
            ],
          ),
          destinationId: 's2',
        );

        // Another computer changed s2's keep; this computer's controller
        // re-read the list in the background.
        backups.setView(
          _hostedView(
            revision: 8,
            server: [
              _server('default', _locBackups),
              _server('s2', _locOffsite, keep: 99),
            ],
          ),
        );
        await _settle(tester);
        expect(_inKey(backupsKeepKey, find.text('14')), findsOneWidget);

        await _tap(tester, find.byKey(_keepIncKey));
        await _save(tester);

        final puts = page.backups.callsTo('saveServerDestinations');
        expect(puts, hasLength(1));
        final (revision, entries) = _put(puts.single);
        expect(revision, 7);
        expect(entries.last.$1, 's2');
        expect(entries.last.$5, 15);
      },
    );
  });

  group('AC4 a typed time is saved without leaving the field', () {
    testWidgets('a time typed on the add page is saved by add destination', (
      tester,
    ) async {
      final page = await _pumpAdd(tester, view: _localView());

      await _pick(tester, _icloudRow);
      await _next(tester);
      await tester.enterText(find.byKey(backupsScheduleTimeKey), '05:30');
      await tester.pump();
      await _save(tester);

      final saved =
          page.backups.callsTo('addDesktopDestination').single.argument!
              as DesktopDestination;
      expect(saved.schedule, const BackupScheduleDaily(BackupWallTime(5, 30)));
    });

    testWidgets(
      'a time that is not valid on the add page saves the last time',
      (tester) async {
        final page = await _pumpAdd(tester, view: _localView());

        await _pick(tester, _icloudRow);
        await _next(tester);
        await tester.enterText(find.byKey(backupsScheduleTimeKey), '99:99');
        await tester.pump();
        await _save(tester);

        final saved =
            page.backups.callsTo('addDesktopDestination').single.argument!
                as DesktopDestination;
        expect(saved.schedule, const BackupScheduleDaily(BackupWallTime(3, 0)));
      },
    );

    testWidgets('a time typed on the edit page is saved by save', (
      tester,
    ) async {
      final probe = _probe();
      final page = await _pumpEdit(
        tester,
        probe: probe,
        view: _localView(
          desktop: [
            _dailyDesktop(
              'dst_icloud',
              CloudPlace(
                provider: BackupProvider.icloud,
                path: _icloudPath(probe),
              ),
            ),
          ],
        ),
        destinationId: 'dst_icloud',
      );

      await tester.enterText(find.byKey(backupsScheduleTimeKey), '05:30');
      await tester.pump();
      await _save(tester);

      final saved =
          page.backups.callsTo('updateDesktopDestination').single.argument!
              as DesktopDestination;
      expect(saved.schedule, const BackupScheduleDaily(BackupWallTime(5, 30)));
    });

    testWidgets('a time typed on a server destination is saved by save', (
      tester,
    ) async {
      final page = await _pumpEdit(
        tester,
        view: _hostedView(
          server: [
            _server('default', _locBackups),
            _server(
              's2',
              _locOffsite,
              schedule: const BackupScheduleDaily(BackupWallTime(3, 0)),
            ),
          ],
        ),
        destinationId: 's2',
      );

      await tester.enterText(find.byKey(backupsScheduleTimeKey), '05:30');
      await tester.pump();
      await _save(tester);

      final (_, entries) = _put(
        page.backups.callsTo('saveServerDestinations').single,
      );
      expect(entries.last.$3, const BackupScheduleDaily(BackupWallTime(5, 30)));
    });
  });

  group('AC9 a removal that does not take', () {
    DestinationView google(FakeCloudFolderProbe probe) => _desktop(
      'dst_google',
      CloudPlace(
        provider: BackupProvider.googleDrive,
        account: 'connor@example.com',
        path: _googlePath(probe, 'connor@example.com'),
      ),
    );

    testWidgets(
      'a desktop removal that leaves the destination listed keeps the dialog with the reason',
      (tester) async {
        final dest = google(_probe());
        final backups = _U2Backups()..removeFails = true;
        final (page, result) = await _openRemove(
          tester,
          backups: backups,
          view: _hostedView(desktop: [dest]),
          destination: dest,
        );

        await _tap(tester, find.byKey(backupsRemoveConfirmKey));

        expect(
          _inKey(
            backupsRemoveDialogKey,
            find.text(
              "open memex couldn't remove this destination. try again.",
            ),
          ),
          findsOneWidget,
        );
        expect(result.done, isFalse);
        expect(find.byKey(backupsRemoveDialogKey), findsOneWidget);

        // Not busy any more: the next press saves again, and it takes.
        backups.removeFails = false;
        await _tap(tester, find.byKey(backupsRemoveConfirmKey));

        expect(page.backups.callsTo('removeDesktopDestination'), hasLength(2));
        expect(result.value, isTrue);
        expect(find.byKey(backupsRemoveDialogKey), findsNothing);
      },
    );

    testWidgets(
      'the edit page stays open when its destination could not be removed',
      (tester) async {
        final probe = _probe();
        final backups = _U2Backups()..removeFails = true;
        final page = await _pumpEdit(
          tester,
          backups: backups,
          probe: probe,
          view: _localView(desktop: [icloudDest(probe)]),
          destinationId: 'dst_icloud',
        );

        await _tap(tester, _removeLink());
        await _tap(tester, find.byKey(backupsRemoveConfirmKey));

        expect(find.byKey(backupsRemoveDialogKey), findsOneWidget);
        expect(page.route, const BackupSheetEdit('dst_icloud'));
        expect(find.byKey(backupsEditPageKey), findsOneWidget);
      },
    );

    testWidgets(
      'a removal retried after a conflict saves the re-read list with its revision',
      (tester) async {
        final dest = _server('s2', _locArchive);
        final backups = _U2Backups()
          ..saveResult = const DestinationsConflict()
          ..onServerSave = (b) {
            b.setView(
              _hostedView(
                revision: 8,
                conflict: true,
                server: [
                  _server('default', _locBackups),
                  dest,
                  _server('s3', _locOffsite),
                ],
              ),
            );
            b.onServerSave = null;
          };
        final (page, result) = await _openRemove(
          tester,
          backups: backups,
          view: _hostedView(server: [_server('default', _locBackups), dest]),
          destination: dest,
        );

        await _tap(tester, find.byKey(backupsRemoveConfirmKey));
        expect(
          _inKey(backupsRemoveDialogKey, find.text(_conflictLine)),
          findsOneWidget,
        );

        backups.saveResult = const DestinationsSaved(HostedDestinations());
        await _tap(tester, find.byKey(backupsRemoveConfirmKey));

        final puts = page.backups.callsTo('saveServerDestinations');
        expect(puts, hasLength(2));
        final (first, _) = _put(puts.first);
        expect(first, 7);
        final (revision, entries) = _put(puts.last);
        expect(revision, 8);
        expect([for (final e in entries) e.$1], ['default', 's3']);
        expect(result.value, isTrue);
      },
    );
  });

  // -------------------------------------------------------------------------
  // D38: focus, hover and the keyboard on the controls these pages build
  // -------------------------------------------------------------------------
  group('D38 the kind picker by keyboard and mouse', () {
    testWidgets('Tab reaches a picker row with a ring and Enter picks it', (
      tester,
    ) async {
      await _pumpAdd(tester, view: _localView());
      final row = find.byKey(_icloudRow);
      expect(_ringOn(row), isFalse);

      await _tabTo(tester, row);
      expect(_ringOn(row), isTrue);
      expect(_pickedFill(row), isFalse);

      await _press(tester, LogicalKeyboardKey.enter);

      expect(_pickedFill(row), isTrue);
    });

    testWidgets('Space picks the focused row and moves the pick off the last', (
      tester,
    ) async {
      await _pumpAdd(tester, view: _localView());
      await _pick(tester, _icloudRow);
      expect(_pickedFill(find.byKey(_icloudRow)), isTrue);

      await _tabTo(tester, find.byKey(_googleConnor));
      expect(_ringOn(find.byKey(_googleConnor)), isTrue);
      await _press(tester, LogicalKeyboardKey.space);

      expect(_pickedFill(find.byKey(_googleConnor)), isTrue);
      expect(_pickedFill(find.byKey(_icloudRow)), isFalse);
    });

    testWidgets('a used row takes focus but Enter and Space pick nothing', (
      tester,
    ) async {
      final probe = _probe();
      await _pumpAdd(
        tester,
        probe: probe,
        view: _localView(
          desktop: [
            _desktop(
              'dst_icloud',
              CloudPlace(
                provider: BackupProvider.icloud,
                path: _icloudPath(probe),
              ),
            ),
          ],
        ),
      );
      final row = find.byKey(_icloudRow);

      await _tabTo(tester, row);
      expect(_ringOn(row), isTrue);
      await _press(tester, LogicalKeyboardKey.enter);
      await _press(tester, LogicalKeyboardKey.space);

      expect(_pickedFill(row), isFalse);
      await _next(tester);
      expect(_onScheduleStep(), isFalse);
    });

    testWidgets('Tab reaches choose folder and Enter opens the folder dialog', (
      tester,
    ) async {
      final picker = installFakeFilePicker();
      await _pumpAdd(tester, view: _localView());
      final row = find.byKey(backupsDestinationChooseKey);

      await _tabTo(tester, row);
      expect(_ringOn(row), isTrue);
      expect(picker.calls, isEmpty);
      await _press(tester, LogicalKeyboardKey.enter);

      expect(picker.calls.map((c) => c.method), ['getDirectoryPath']);
    });

    testWidgets('Tab reaches next and Enter goes to the schedule step', (
      tester,
    ) async {
      await _pumpAdd(tester, view: _localView());
      await _pick(tester, _icloudRow);

      await _tabTo(tester, _nextButton());
      expect(_ringOn(_nextButton()), isTrue);
      await _press(tester, LogicalKeyboardKey.enter);

      expect(_onScheduleStep(), isTrue);
    });

    testWidgets('Tab reaches cancel and Enter returns to the list', (
      tester,
    ) async {
      final page = await _pumpAdd(tester, view: _localView());

      await _tabTo(tester, find.byKey(backupsPageCancelKey));
      expect(_ringOn(find.byKey(backupsPageCancelKey)), isTrue);
      await _press(tester, LogicalKeyboardKey.enter);

      expect(page.route, const BackupSheetList());
      expect(page.backups.saves, isEmpty);
    });

    testWidgets('Tab reaches the back arrow and Space returns to the list', (
      tester,
    ) async {
      final page = await _pumpAdd(tester, view: _localView());

      await _tabTo(tester, find.byKey(backupsPageBackKey));
      expect(_ringOn(find.byKey(backupsPageBackKey)), isTrue);
      await _press(tester, LogicalKeyboardKey.space);

      expect(page.route, const BackupSheetList());
    });

    testWidgets(
      'an enabled picker row shows the click cursor, a used one not',
      (tester) async {
        final probe = _probe();
        await _pumpAdd(
          tester,
          probe: probe,
          view: _localView(
            desktop: [
              _desktop(
                'dst_icloud',
                CloudPlace(
                  provider: BackupProvider.icloud,
                  path: _icloudPath(probe),
                ),
              ),
            ],
          ),
        );

        expect(
          await _cursorOver(tester, find.byKey(_googleConnor)),
          SystemMouseCursors.click,
        );
        expect(
          await _cursorOver(tester, find.byKey(backupsDestinationChooseKey)),
          SystemMouseCursors.click,
        );
        expect(
          await _cursorOver(tester, find.byKey(_icloudRow)),
          isNot(SystemMouseCursors.click),
        );
      },
    );

    testWidgets('the back arrow and the close button show the click cursor', (
      tester,
    ) async {
      await _pumpAdd(tester, view: _localView());

      expect(
        await _cursorOver(tester, find.byKey(backupsPageBackKey)),
        SystemMouseCursors.click,
      );
      expect(
        await _cursorOver(tester, find.byType(IconBtn)),
        SystemMouseCursors.click,
      );
    });

    testWidgets('the close button is filled while the mouse is over it', (
      tester,
    ) async {
      await _pumpAdd(tester, view: _localView());
      bool filled() => find
          .descendant(
            of: find.byType(IconBtn),
            matching: find.byWidgetPredicate(
              (w) =>
                  w is Container &&
                  w.decoration is BoxDecoration &&
                  (w.decoration! as BoxDecoration).color == OmColors.surface3,
            ),
          )
          .evaluate()
          .isNotEmpty;
      expect(filled(), isFalse, reason: 'first frame: not hovered');

      final mouse = await tester.createGesture(kind: PointerDeviceKind.mouse);
      await mouse.addPointer(location: const Offset(1, 1));
      await tester.pump();
      await mouse.moveTo(tester.getCenter(find.byType(IconBtn)));
      await tester.pump();
      expect(filled(), isTrue, reason: 'mouse in');

      await mouse.moveTo(const Offset(1, 1));
      await tester.pump();
      expect(filled(), isFalse, reason: 'mouse out');
      await mouse.removePointer();
    });
  });

  group('D38 the schedule and keep controls by keyboard and mouse', () {
    Future<_U2Page> scheduleStep(WidgetTester tester) async {
      final page = await _pumpAdd(tester, view: _localView());
      await _pick(tester, _icloudRow);
      await _next(tester);
      return page;
    }

    DesktopDestination savedAdd(_U2Page page) =>
        page.backups.callsTo('addDesktopDestination').single.argument!
            as DesktopDestination;

    testWidgets('Tab reaches a schedule segment and Space chooses it', (
      tester,
    ) async {
      final page = await scheduleStep(tester);
      final weekly = find.byKey(backupScheduleKindKey('weekly'));
      expect(find.byKey(backupsScheduleDayKey), findsNothing);

      await _tabTo(tester, weekly);
      expect(_ringOn(weekly), isTrue);
      await _press(tester, LogicalKeyboardKey.space);

      expect(find.byKey(backupsScheduleDayKey), findsOneWidget);
      await _save(tester);
      expect(savedAdd(page).schedule, isA<BackupScheduleWeekly>());
    });

    testWidgets('Enter chooses the focused every segment', (tester) async {
      final page = await scheduleStep(tester);

      await _tabTo(tester, find.byKey(backupScheduleKindKey('every_hours')));
      await _press(tester, LogicalKeyboardKey.enter);

      expect(find.byKey(backupsScheduleHoursKey), findsOneWidget);
      await _save(tester);
      expect(savedAdd(page).schedule, isA<BackupScheduleEveryHours>());
    });

    testWidgets('the focused day select opens its menu on Enter', (
      tester,
    ) async {
      await scheduleStep(tester);
      await _tap(tester, find.byKey(backupScheduleKindKey('weekly')));
      expect(find.text('saturday'), findsNothing);

      await _tabTo(tester, find.byKey(backupsScheduleDayKey));
      await _press(tester, LogicalKeyboardKey.enter);

      expect(find.text('saturday'), findsWidgets);
    });

    testWidgets('Tab reaches the time field and it takes typing', (
      tester,
    ) async {
      final page = await scheduleStep(tester);

      await _tabTo(tester, find.byKey(backupsScheduleTimeKey));
      await tester.enterText(find.byKey(backupsScheduleTimeKey), '07:15');
      await tester.testTextInput.receiveAction(TextInputAction.done);
      await _settle(tester);
      await _save(tester);

      expect(
        savedAdd(page).schedule,
        const BackupScheduleDaily(BackupWallTime(7, 15)),
      );
    });

    testWidgets('Tab reaches only when changed and Space turns it off', (
      tester,
    ) async {
      final page = await scheduleStep(tester);
      final toggle = find.byKey(backupsOnlyWhenChangedKey);

      await _tabTo(tester, toggle);
      expect(_ringOn(toggle), isTrue);
      await _press(tester, LogicalKeyboardKey.space);
      await _save(tester);

      expect(savedAdd(page).onlyWhenChanged, isFalse);
    });

    testWidgets('the keep stepper cells take Tab, Enter and Space', (
      tester,
    ) async {
      final page = await scheduleStep(tester);

      await _tabTo(tester, find.byKey(_keepDecKey));
      expect(_ringOn(find.byKey(_keepDecKey)), isTrue);
      await _press(tester, LogicalKeyboardKey.enter);
      expect(_inKey(backupsKeepKey, find.text('29')), findsOneWidget);

      await _tabTo(tester, find.byKey(_keepIncKey));
      expect(_ringOn(find.byKey(_keepIncKey)), isTrue);
      expect(_ringOn(find.byKey(_keepDecKey)), isFalse);
      await _press(tester, LogicalKeyboardKey.space);
      await _press(tester, LogicalKeyboardKey.enter);
      expect(_inKey(backupsKeepKey, find.text('31')), findsOneWidget);

      await _save(tester);
      expect(savedAdd(page).keep, 31);
    });

    testWidgets('the focused plus at 365 stays a stop and does nothing', (
      tester,
    ) async {
      final probe = _probe();
      final page = await _pumpEdit(
        tester,
        probe: probe,
        view: _localView(
          desktop: [
            _desktop(
              'dst_icloud',
              CloudPlace(
                provider: BackupProvider.icloud,
                path: _icloudPath(probe),
              ),
              keep: 365,
            ),
          ],
        ),
        destinationId: 'dst_icloud',
      );

      await _tabTo(tester, find.byKey(_keepIncKey));
      expect(_ringOn(find.byKey(_keepIncKey)), isTrue);
      await _press(tester, LogicalKeyboardKey.enter);
      await _press(tester, LogicalKeyboardKey.space);

      expect(_inKey(backupsKeepKey, find.text('365')), findsOneWidget);
      await _save(tester);
      final saved =
          page.backups.callsTo('updateDesktopDestination').single.argument!
              as DesktopDestination;
      expect(saved.keep, 365);
    });

    testWidgets('the focused minus at 1 stays a stop and does nothing', (
      tester,
    ) async {
      final probe = _probe();
      final page = await _pumpEdit(
        tester,
        probe: probe,
        view: _localView(
          desktop: [
            _desktop(
              'dst_icloud',
              CloudPlace(
                provider: BackupProvider.icloud,
                path: _icloudPath(probe),
              ),
              keep: 1,
            ),
          ],
        ),
        destinationId: 'dst_icloud',
      );

      await _tabTo(tester, find.byKey(_keepDecKey));
      expect(_ringOn(find.byKey(_keepDecKey)), isTrue);
      await _press(tester, LogicalKeyboardKey.enter);
      await _press(tester, LogicalKeyboardKey.space);

      expect(_inKey(backupsKeepKey, find.text('1')), findsOneWidget);
      await _save(tester);
      final saved =
          page.backups.callsTo('updateDesktopDestination').single.argument!
              as DesktopDestination;
      expect(saved.keep, 1);
    });

    testWidgets('Tab reaches add destination and Enter saves once', (
      tester,
    ) async {
      final page = await scheduleStep(tester);

      await _tabTo(tester, find.byKey(backupsPageSaveKey));
      expect(_ringOn(find.byKey(backupsPageSaveKey)), isTrue);
      await _press(tester, LogicalKeyboardKey.enter);

      expect(page.backups.callsTo('addDesktopDestination'), hasLength(1));
      expect(page.route, const BackupSheetList());
    });

    testWidgets(
      'the segments, the toggle and the stepper show the click cursor',
      (tester) async {
        await scheduleStep(tester);

        for (final key in [
          backupScheduleKindKey('off'),
          backupScheduleKindKey('weekly'),
          backupsOnlyWhenChangedKey,
          _keepIncKey,
          _keepDecKey,
        ]) {
          expect(
            await _cursorOver(tester, find.byKey(key)),
            SystemMouseCursors.click,
            reason: '$key',
          );
        }
      },
    );

    testWidgets('the stepper cell at its limit shows no click cursor', (
      tester,
    ) async {
      final probe = _probe();
      await _pumpEdit(
        tester,
        probe: probe,
        view: _localView(
          desktop: [
            _desktop(
              'dst_icloud',
              CloudPlace(
                provider: BackupProvider.icloud,
                path: _icloudPath(probe),
              ),
              keep: 365,
            ),
          ],
        ),
        destinationId: 'dst_icloud',
      );

      expect(
        await _cursorOver(tester, find.byKey(_keepIncKey)),
        isNot(SystemMouseCursors.click),
      );
      expect(
        await _cursorOver(tester, find.byKey(_keepDecKey)),
        SystemMouseCursors.click,
      );
    });
  });

  group('D38 the edit page and the remove dialog by keyboard and mouse', () {
    Future<_U2Page> editPage(WidgetTester tester) {
      final probe = _probe();
      return _pumpEdit(
        tester,
        probe: probe,
        view: _localView(desktop: [icloudDest(probe)]),
        destinationId: 'dst_icloud',
      );
    }

    DestinationView googleDest() => _desktop(
      'dst_google',
      CloudPlace(
        provider: BackupProvider.googleDrive,
        account: 'connor@example.com',
        path: _googlePath(_probe(), 'connor@example.com'),
      ),
    );

    testWidgets('Tab reaches remove destination and Enter opens the dialog', (
      tester,
    ) async {
      await editPage(tester);
      expect(_ringOn(_removeLink()), isFalse);

      await _tabTo(tester, _removeLink());
      expect(_ringOn(_removeLink()), isTrue);
      expect(find.byKey(backupsRemoveDialogKey), findsNothing);
      await _press(tester, LogicalKeyboardKey.enter);

      expect(find.byKey(backupsRemoveDialogKey), findsOneWidget);
    });

    testWidgets('remove destination shows the click cursor', (tester) async {
      await editPage(tester);

      expect(
        await _cursorOver(tester, _removeLink()),
        SystemMouseCursors.click,
      );
    });

    testWidgets('Tab reaches save on the edit page and Enter saves once', (
      tester,
    ) async {
      final page = await editPage(tester);

      await _tabTo(tester, find.byKey(backupsPageSaveKey));
      expect(_ringOn(find.byKey(backupsPageSaveKey)), isTrue);
      await _press(tester, LogicalKeyboardKey.enter);

      expect(page.backups.callsTo('updateDesktopDestination'), hasLength(1));
      expect(page.route, const BackupSheetList());
    });

    testWidgets('Tab reaches cancel on the edit page and Enter leaves', (
      tester,
    ) async {
      final page = await editPage(tester);

      await _tabTo(tester, find.byKey(backupsPageCancelKey));
      expect(_ringOn(find.byKey(backupsPageCancelKey)), isTrue);
      await _press(tester, LogicalKeyboardKey.enter);

      expect(page.route, const BackupSheetList());
      expect(page.backups.saves, isEmpty);
    });

    testWidgets('Tab reaches cancel in the dialog and Enter closes it', (
      tester,
    ) async {
      final dest = googleDest();
      final (page, result) = await _openRemove(
        tester,
        view: _hostedView(desktop: [dest]),
        destination: dest,
      );

      await _tabTo(tester, find.byKey(backupsRemoveCancelKey));
      expect(_ringOn(find.byKey(backupsRemoveCancelKey)), isTrue);
      expect(_ringOn(find.byKey(backupsRemoveConfirmKey)), isFalse);
      await _press(tester, LogicalKeyboardKey.enter);

      expect(result.value, isFalse);
      expect(find.byKey(backupsRemoveDialogKey), findsNothing);
      expect(page.backups.saves, isEmpty);
    });

    testWidgets('Tab reaches remove in the dialog and Space removes once', (
      tester,
    ) async {
      final dest = googleDest();
      final (page, result) = await _openRemove(
        tester,
        view: _hostedView(desktop: [dest]),
        destination: dest,
      );

      await _tabTo(tester, find.byKey(backupsRemoveConfirmKey));
      expect(_ringOn(find.byKey(backupsRemoveConfirmKey)), isTrue);
      await _press(tester, LogicalKeyboardKey.space);

      expect(page.backups.callsTo('removeDesktopDestination'), hasLength(1));
      expect(result.value, isTrue);
    });

    testWidgets('the remove button shows the click cursor when enabled', (
      tester,
    ) async {
      final dest = googleDest();
      await _openRemove(
        tester,
        view: _hostedView(desktop: [dest]),
        destination: dest,
      );

      expect(
        await _cursorOver(tester, find.byKey(backupsRemoveConfirmKey)),
        SystemMouseCursors.click,
      );
    });

    testWidgets('the remove button shows no click cursor while it saves', (
      tester,
    ) async {
      final dest = googleDest();
      final backups = _U2Backups()..hold = Completer<void>();
      await _openRemove(
        tester,
        backups: backups,
        view: _hostedView(desktop: [dest]),
        destination: dest,
      );

      await tester.tap(find.byKey(backupsRemoveConfirmKey));
      await tester.pump();

      expect(
        await _cursorOver(tester, find.byKey(backupsRemoveConfirmKey)),
        isNot(SystemMouseCursors.click),
      );
      backups.hold!.complete();
      await _settle(tester);
    });
  });

  // -------------------------------------------------------------------------
  // L-215-2: the real controller over real settings whose write fails
  // -------------------------------------------------------------------------
  group('a settings write that fails under the live controller', () {
    LocalVaultRef openFolder() {
      final root = Directory.systemTemp.createTempSync('wi215-');
      addTearDown(() {
        try {
          root.deleteSync(recursive: true);
        } on FileSystemException {
          // Best effort.
        }
      });
      final dir = Directory(p.join(root.path, 'journal'))..createSync();
      return LocalVaultRef(dir.path);
    }

    Future<(BackupHarness, FlakyPrefsStore)> pumpLive(
      WidgetTester tester,
      VaultRef vault,
      Widget page,
      BackupSheetRoute route,
    ) async {
      final harness = await pumpBackupWidget(
        tester,
        _frame(page),
        realBackupsController: true,
        vault: vault,
        probe: _probe(),
        surfaceSize: const Size(1200, 1600),
      );
      harness.container.listen(backupSheetRouteProvider, (_, _) {});
      harness.container.read(backupSheetRouteProvider.notifier).state = route;
      final store = await FlakyPrefsStore.install();
      await _settle(tester);
      return (harness, store);
    }

    List<String> listed(BackupHarness harness, VaultRef vault) => [
      for (final d
          in harness
              .read(backupsControllerProvider.notifier)
              .viewOf(vault)
              .desktop)
        d.id,
    ];

    for (final c in <(String, PrefsWrite)>[
      (
        'an add whose settings write throws says it could not save and lists nothing',
        PrefsWrite.throws,
      ),
      (
        'an add whose settings write is refused says it could not save and lists nothing',
        PrefsWrite.refuses,
      ),
    ]) {
      testWidgets(c.$1, (tester) async {
        final vault = openFolder();
        final (harness, store) = await pumpLive(
          tester,
          vault,
          AddDestinationPage(vault: vault, kind: DestinationKind.desktop),
          const BackupSheetAdd(DestinationKind.desktop),
        );
        store.mode = c.$2;

        await _pick(tester, _icloudRow);
        await _next(tester);
        await _save(tester);

        expect(
          _inKey(
            backupsPageErrorKey,
            find.text(
              "open memex couldn't save these settings. go back to the list "
              'and try again.',
            ),
          ),
          findsOneWidget,
        );
        expect(find.text(_dupLine), findsNothing);
        expect(listed(harness, vault), isEmpty);
        expect(
          harness.read(backupSheetRouteProvider),
          const BackupSheetAdd(DestinationKind.desktop),
        );

        // The disk works again: the same page saves, once.
        store.mode = PrefsWrite.saves;
        await _save(tester);

        expect(listed(harness, vault), hasLength(1));
        expect(harness.read(backupSheetRouteProvider), const BackupSheetList());
      });
    }

    for (final c in <(String, PrefsWrite)>[
      (
        'a removal whose settings write throws keeps the dialog open with the row listed',
        PrefsWrite.throws,
      ),
      (
        'a removal whose settings write is refused keeps the dialog open with the row listed',
        PrefsWrite.refuses,
      ),
    ]) {
      testWidgets(c.$1, (tester) async {
        final vault = openFolder();
        late BuildContext host;
        final (harness, store) = await pumpLive(
          tester,
          vault,
          Builder(
            builder: (context) {
              host = context;
              return const SizedBox(height: 10);
            },
          ),
          const BackupSheetList(),
        );
        final controller = harness.read(backupsControllerProvider.notifier);
        final candidate = DesktopDestination(
          id: 'dst_folder',
          kind: DesktopDestinationKind.folder,
          path: '/Volumes/disk1/Open Memex Backups',
          schedule: const BackupScheduleEveryHours(24),
          onlyWhenChanged: true,
          keep: 14,
        );
        expect(await controller.addDesktopDestination(vault, candidate), true);
        final row = controller.viewOf(vault).desktop.single;
        final result = _U2Result(
          showRemoveDestinationDialog(host, vault: vault, destination: row),
        );
        await _settle(tester);
        store.mode = c.$2;

        await _tap(tester, find.byKey(backupsRemoveConfirmKey));

        expect(
          _inKey(
            backupsRemoveDialogKey,
            find.text(
              "open memex couldn't remove this destination. try again.",
            ),
          ),
          findsOneWidget,
        );
        expect(result.done, isFalse);
        expect(listed(harness, vault), ['dst_folder']);

        // The disk works again: the next press removes it.
        store.mode = PrefsWrite.saves;
        await _tap(tester, find.byKey(backupsRemoveConfirmKey));

        expect(result.value, isTrue);
        expect(find.byKey(backupsRemoveDialogKey), findsNothing);
        expect(listed(harness, vault), isEmpty);
      });
    }
  });
}
