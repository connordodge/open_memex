// WI #264 (Spec #248 Req 45 TD "Conflict data", D12) part 1: desktop
// regression pin. The conflict data the shared editor state now carries is
// additive: on the released desktop app a non-daily save that meets a line
// changed on both sides still shows the toolbar chip "conflict — reload"
// (editor_toolbar.dart) and the status bar's "conflict" (note_editor.dart),
// and no conflict view or server text. Green on main by design.
import 'package:material_ui/material_ui.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:open_memex_app/src/db.dart';
import 'package:open_memex_app/src/state/editor_controller.dart';
import 'package:open_memex_app/src/state/vault_state.dart';
import 'package:open_memex_app/src/theme/app_theme.dart';
import 'package:open_memex_app/src/vault_access/vault_scoped.dart';
import 'package:open_memex_app/src/widgets/note_editor.dart';

import '../support/editor_access_doubles.dart';
import '../support/fake_memex_cli.dart';
import '../support/fake_vault_db.dart';
import '../support/font_fetch_hold.dart';
import '../support/today_cli_fakes.dart';

const _vaultPath = '/vaults/garden';
const _vault = LocalVaultRef(_vaultPath);
const _planId = '01J9PLAN0000000000000000264';

const _base = 'Beds\nTomatoes\nBeans\n';
const _mine = 'Beds\nTomatoes and basil\nBeans\n';
const _theirs = 'Beds\nTomatoes in pots\nBeans\n';

Finder _in(Finder parent, Finder child) =>
    find.descendant(of: parent, matching: child);

Finder _toolbar() => find.byKey(const Key('editor-toolbar'));
Finder _indicator() => find.byKey(const Key('save-indicator'));

Finder _bodyField() => find.descendant(
  of: find.byKey(const Key('editor-source-surface')),
  matching: find.byWidgetPredicate(
    (w) => w is TextField && w.key != const Key('editor-title'),
  ),
);

/// Pumps the desktop note editor on "Garden plan" ([_base], version 3) in a
/// local vault whose `memex update` checks the expected version.
Future<(ProviderContainer, FakeVaultDb)> _pumpDesktopEditor(
  WidgetTester tester,
) async {
  tester.view.physicalSize = const Size(1400, 1000);
  tester.view.devicePixelRatio = 1;
  addTearDown(tester.view.reset);
  final db = FakeVaultDb.v5()
    ..seedNote(
      id: _planId,
      title: 'Garden plan',
      content: _base,
      role: 'topic',
      version: 3,
    );
  addTearDown(db.close);
  final cli = FakeMemexCli()..onUpdateWrites(db);
  final doubles = EditorVaultDoubles(notesDb: db, dailyDb: db, cli: cli);
  final note = db.getNote(_planId);
  await tester.pumpWidget(
    ProviderScope(
      overrides: [
        selectedNoteAsyncProvider.overrideWith(
          (ref) => VaultScoped(_vault, note),
        ),
        currentVaultProvider.overrideWith((ref) => _vault),
        memexCliProvider.overrideWithValue(cli),
        vaultDbProvider.overrideWithValue(null),
        editorSingleVaultOverride(doubles),
        noteTitlesAsyncProvider.overrideWith(
          (ref) => const VaultScoped(_vault, <NoteTitle>[]),
        ),
        linkKindsAsyncProvider.overrideWith(
          (ref) => const VaultScoped(_vault, <String>[]),
        ),
      ],
      child: MaterialApp(
        theme: buildOmTheme(),
        home: Scaffold(
          body: NoteEditor(rightPanelOpen: true, onToggleRightPanel: () {}),
        ),
      ),
    ),
  );
  await tester.pump();
  await tester.pump();
  final container = ProviderScope.containerOf(
    tester.element(find.byType(NoteEditor)),
  );
  return (container, db);
}

void main() {
  holdFontFetches();

  testWidgets(
    'a desktop non daily overlap still shows the conflict reload chip and the conflict status',
    (tester) async {
      final (container, db) = await _pumpDesktopEditor(tester);
      await tester.tap(find.byKey(const Key('editor-source-toggle')));
      await tester.pump();

      // Another writer changes the same line on the server.
      db.db.execute(
        'UPDATE notes SET content_md = ?, version = 4 WHERE id = ?',
        [_theirs, _planId],
      );
      await tester.enterText(_bodyField(), _mine);
      await tester.pump();
      await tester.pump(saveDebounce);
      await tester.pump();
      await tester.pump();

      final state = container.read(editorControllerProvider);
      expect(state.status, SaveStatus.conflict);
      expect(state.contentMd, _mine);
      expect(db.getNote(_planId)!.contentMd, _theirs);

      // The toolbar chip ("conflict — reload", shown in upper case) and the
      // status bar label are unchanged.
      expect(_in(_toolbar(), find.text('CONFLICT — RELOAD')), findsOneWidget);
      expect(_in(_indicator(), find.text('conflict')), findsOneWidget);
      // The desktop shows no conflict view: no server text, no mobile copy.
      expect(find.textContaining('Tomatoes in pots'), findsNothing);
      expect(find.text('Copy my text'), findsNothing);
      expect(find.textContaining('Reload from'), findsNothing);
    },
  );

  testWidgets(
    'a desktop conflict chip and status clear once the person edits again',
    (tester) async {
      final (container, db) = await _pumpDesktopEditor(tester);
      await tester.tap(find.byKey(const Key('editor-source-toggle')));
      await tester.pump();
      db.db.execute(
        'UPDATE notes SET content_md = ?, version = 4 WHERE id = ?',
        [_theirs, _planId],
      );
      await tester.enterText(_bodyField(), _mine);
      await tester.pump();
      await tester.pump(saveDebounce);
      await tester.pump();
      await tester.pump();
      expect(_in(_toolbar(), find.text('CONFLICT — RELOAD')), findsOneWidget);

      await tester.enterText(_bodyField(), '${_mine}Peas\n');
      await tester.pump();

      expect(_in(_toolbar(), find.text('CONFLICT — RELOAD')), findsNothing);
      expect(_in(_indicator(), find.text('unsaved')), findsOneWidget);
      expect(container.read(editorControllerProvider).status, SaveStatus.dirty);
    },
  );
}
