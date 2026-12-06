// WI #370 (B8, Spec #349 R84, AC 18): a desktop journey on a local vault.
// Right-click a canvas in the sidebar, rename it, see the new title in the
// rail and in its open tab, then delete it, confirm with ⌘⌫, and see its tab
// close and its row leave the rail.
//
// The whole workspace (#18 harness): FakeVaultDb, FakeMemexCli and FakeClock
// seams with the real LocalVaultAccess. The fake CLI answers `canvas rename`
// and `canvas rm` the way the real one does against the FakeVaultDb, so the
// rail and the tab re-read what the vault now holds. Never pumpAndSettle the
// workspace. Invented canvas titles only.
import 'dart:convert';

import 'package:flutter/gestures.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:open_memex_app/src/state/tabs_state.dart';

import '../support/app_harness.dart';
import '../support/canvas_seeds.dart';
import '../support/fake_memex_cli.dart';
import '../support/fake_vault_db.dart';
import '../support/font_fetch_hold.dart';

const _wi370Canvas = 'cv-370-journey';
const _wi370Other = 'cv-370-journey-other';

/// A CLI whose `canvas rename` and `canvas rm` behave like the real ones
/// against [db] (a stale expected version is a C1 `version_conflict`).
FakeMemexCli _wi370Cli(FakeVaultDb db) => FakeMemexCli()
  ..on('settings get', (_) => FakeMemexCli.ok(settingsGetMaxDepthStdout))
  ..on('canvas rename', (call) {
    final id = call.flag('canvas-id')!;
    final title = call.flag('title')!;
    final expected = int.parse(call.flag('expected-version')!);
    final row = db.db.select(
      'SELECT version, created_at FROM canvases WHERE id = ?',
      [id],
    );
    if (row.isEmpty) return FakeMemexCli.error('not_found', 'canvas gone');
    final version = row.first['version'] as int;
    if (version != expected) {
      return FakeMemexCli.error('version_conflict', 'version conflict');
    }
    db.db.execute(
      'UPDATE canvases SET title = ?, version = ?, updated_at = ? WHERE id = ?',
      [title, version + 1, 1759500020000, id],
    );
    return FakeMemexCli.ok(
      jsonEncode({
        'canvas_id': id,
        'title': title,
        'version': version + 1,
        'created_at': row.first['created_at'],
        'updated_at': 1759500020000,
      }),
    );
  })
  ..on('canvas rm', (call) {
    final id = call.flag('canvas-id')!;
    final expected = int.parse(call.flag('expected-version')!);
    final row = db.db.select('SELECT version FROM canvases WHERE id = ?', [id]);
    if (row.isEmpty) return FakeMemexCli.error('not_found', 'canvas gone');
    if (row.first['version'] != expected) {
      return FakeMemexCli.error('version_conflict', 'version conflict');
    }
    db.db.execute('DELETE FROM canvas_nodes WHERE canvas_id = ?', [id]);
    db.db.execute('DELETE FROM canvases WHERE id = ?', [id]);
    return FakeMemexCli.ok('{"deleted":true}');
  });

Finder _wi370Key(String key) => find.byKey(Key(key));

void main() {
  holdFontFetches();

  testWidgets(
    'right-click a canvas rename it see the new title in the rail and its tab then delete it with Cmd Backspace and see its tab closed',
    (tester) async {
      final db = FakeVaultDb.v5()
        ..seedCanvas(
          _wi370Canvas,
          'Weekly review',
          updatedAt: 1759500010000,
          version: 4,
        )
        ..seedCanvas(_wi370Other, 'Garden plan', updatedAt: 1759500005000);
      final cli = _wi370Cli(db);
      final h = await pumpWorkspace(tester, db: db, cli: cli);

      final row = _wi370Key('canvas-row-$_wi370Canvas');
      expect(row, findsOneWidget);

      // Open the canvas in a tab with a left click.
      await tester.tap(row, kind: PointerDeviceKind.mouse);
      await pumpFrames(tester);
      await tester.pump(const Duration(milliseconds: 350));
      final tab = _wi370Key('tab-canvas-$_wi370Canvas');
      expect(tab, findsOneWidget);
      expect(
        find.descendant(of: tab, matching: find.text('Weekly review')),
        findsOneWidget,
      );

      // Rename.
      await tester.tapAt(
        tester.getCenter(row),
        buttons: kSecondaryMouseButton,
        kind: PointerDeviceKind.mouse,
      );
      await pumpFrames(tester);
      expect(_wi370Key('canvas-row-menu'), findsOneWidget);
      await tester.tap(
        _wi370Key('canvas-row-menu-rename'),
        kind: PointerDeviceKind.mouse,
      );
      await pumpFrames(tester);
      expect(_wi370Key('canvas-rename-dialog'), findsOneWidget);
      await tester.enterText(
        _wi370Key('canvas-rename-field'),
        'Weekly review 2',
      );
      await tester.pump();
      await tester.sendKeyEvent(LogicalKeyboardKey.enter, platform: 'macos');
      await pumpFrames(tester, frames: 8);

      expect(_wi370Key('canvas-rename-dialog'), findsNothing);
      final rename = cli.calls.where((c) => c.subcommand == 'canvas rename');
      expect(rename, hasLength(1));
      expect(rename.single.flag('title'), 'Weekly review 2');
      expect(rename.single.flag('expected-version'), '4');
      expect(
        find.descendant(of: row, matching: find.text('Weekly review 2')),
        findsOneWidget,
        reason: 'the rail shows the new title',
      );
      expect(
        find.descendant(of: tab, matching: find.text('Weekly review 2')),
        findsOneWidget,
        reason: 'the open tab shows the new title',
      );

      // Delete, confirmed with Cmd-Backspace.
      await tester.pump(const Duration(milliseconds: 350));
      await tester.tapAt(
        tester.getCenter(row),
        buttons: kSecondaryMouseButton,
        kind: PointerDeviceKind.mouse,
      );
      await pumpFrames(tester);
      await tester.tap(
        _wi370Key('canvas-row-menu-delete'),
        kind: PointerDeviceKind.mouse,
      );
      await pumpFrames(tester);
      expect(_wi370Key('canvas-delete-dialog'), findsOneWidget);
      await tester.sendKeyDownEvent(
        LogicalKeyboardKey.metaLeft,
        platform: 'macos',
      );
      await tester.sendKeyEvent(
        LogicalKeyboardKey.backspace,
        platform: 'macos',
      );
      await tester.sendKeyUpEvent(
        LogicalKeyboardKey.metaLeft,
        platform: 'macos',
      );
      await pumpFrames(tester, frames: 8);

      expect(_wi370Key('canvas-delete-dialog'), findsNothing);
      final rm = cli.calls.where((c) => c.subcommand == 'canvas rm');
      expect(rm, hasLength(1));
      expect(rm.single.flag('expected-version'), '5');
      expect(tab, findsNothing, reason: 'its tab closed');
      expect(
        h
            .read(tabsProvider)
            .tabs
            .whereType<CanvasTab>()
            .where((t) => t.id == _wi370Canvas),
        isEmpty,
      );
      expect(row, findsNothing, reason: 'the row left the rail');
      expect(_wi370Key('canvas-row-$_wi370Other'), findsOneWidget);
    },
  );
}
