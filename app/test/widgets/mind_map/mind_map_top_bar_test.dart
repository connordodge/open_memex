// WI #359 (A5, Spec #349 R24, R36, L32; board D1, pack 359): the Map view's
// top bar: breadcrumb, Map/Text toggle, the Layout menu (A2's SetLayout
// through A4: undoable and saved) and the map variant of the note menu.
import 'package:flutter/gestures.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:open_memex_app/src/memex_cli.dart';
import 'package:open_memex_app/src/mind_map/mind_map_view_state.dart';
import 'package:open_memex_app/src/state/note_edits_state.dart';
import 'package:open_memex_app/src/state/tabs_state.dart';
import 'package:open_memex_app/src/widgets/note_editor.dart';

import '../../support/font_fetch_hold.dart';
import '../../support/mind_map_pump.dart';

const _layoutButton = Key('mind-map-layout-button');
const _menuButton = Key('note-menu-button');

/// The four note menu items the map variant keeps or hides (R24, L32).
const _delete = Key('note-menu-delete');
const _agentReadOnly = Key('note-menu-agent-read-only');
const _attach = Key('note-menu-attach-file');
const _insertTable = Key('note-menu-insert-table');
const _inlineError = Key('inline-error');

final _agentEdits = agentEditsAvailableProvider.overrideWith((_) => true);

void main() {
  holdFontFetches();

  Future<void> tapKey(MindMapHarness h, Key key) async {
    await h.tester.tap(find.byKey(key), kind: PointerDeviceKind.mouse);
    await h.settle();
  }

  group('top bar strings (D1)', () {
    testWidgets(
      'the D1 top bar reads the breadcrumb, Map command 1, Text command 2 and Layout Balanced',
      (tester) async {
        final h = await pumpMindMap(tester);
        expect(h.view, findsOneWidget);
        final bar = h.textUnder(h.view);
        expect(bar, contains('mindmaps/TriptoLisbon'));
        expect(
          h.textUnder(find.byKey(const Key('mind-map-mode-map'))),
          'Map⌘1',
        );
        expect(
          h.textUnder(find.byKey(const Key('mind-map-mode-text'))),
          'Text⌘2',
        );
        expect(h.textUnder(find.byKey(_layoutButton)), 'Layout·Balanced');
        // The breadcrumb comes first, then the toggle, then Layout.
        final crumb = tester.getRect(find.textContaining('mind maps'));
        final toggle = tester.getRect(
          find.byKey(const Key('mind-map-mode-map')),
        );
        final layout = tester.getRect(find.byKey(_layoutButton));
        final more = tester.getRect(find.byKey(_menuButton));
        expect(crumb.left, lessThan(toggle.left));
        expect(toggle.right, lessThanOrEqualTo(layout.left));
        expect(layout.right, lessThan(more.left));
      },
    );

    testWidgets('a map in the Right layout reads Layout Right', (tester) async {
      final h = await pumpMindMap(
        tester,
        viewState: const MindMapViewState(layout: MindMapLayoutStyle.right),
      );
      expect(h.textUnder(find.byKey(_layoutButton)), 'Layout·Right');
    });
  });

  group('Layout menu (R36)', () {
    testWidgets(
      'choosing Right shows Layout Right and saves one updateNote with the right layout and Undo restores Balanced',
      (tester) async {
        final h = await pumpMindMap(tester);
        expect(h.view, findsOneWidget);
        await tapKey(h, _layoutButton);
        expect(
          find.byKey(const Key('mind-map-layout-balanced')),
          findsOneWidget,
        );
        await tapKey(h, const Key('mind-map-layout-right'));
        expect(h.textUnder(find.byKey(_layoutButton)), 'Layout·Right');
        expect(h.ms.viewState.layout, MindMapLayoutStyle.right);
        expect(h.updates, isEmpty, reason: 'saved by the debounce');

        await h.fireDebounce();
        expect(h.updates, hasLength(1));
        final sent = h.notes.updateMindMaps.single;
        expect(sent, isNotNull);
        expect(sent!['layout'], 'right');
        expect(h.notes.updateBodies.single, lisbonBody(ginjinha: false));

        await tapKey(h, const Key('mind-map-undo'));
        expect(h.textUnder(find.byKey(_layoutButton)), 'Layout·Balanced');
        expect(h.ms.viewState.layout, MindMapLayoutStyle.balanced);
        await h.fireDebounce();
        expect(h.updates, hasLength(2));
        expect(
          MindMapViewState.fromJson(h.notes.updateMindMaps.last).layout,
          MindMapLayoutStyle.balanced,
        );
      },
    );

    testWidgets('choosing the layout already shown writes nothing', (
      tester,
    ) async {
      final h = await pumpMindMap(tester);
      await tapKey(h, _layoutButton);
      await tapKey(h, const Key('mind-map-layout-balanced'));
      expect(h.textUnder(find.byKey(_layoutButton)), 'Layout·Balanced');
      await h.fireDebounce();
      expect(h.updates, isEmpty);
      expect(h.ms.canUndo, isFalse);
    });
  });

  group('More menu (R24, L32)', () {
    testWidgets(
      'the map More menu lists only Delete note and Read-only for agents and Text view lists all four',
      (tester) async {
        final h = await pumpMindMap(tester, overrides: [_agentEdits]);
        expect(h.view, findsOneWidget);
        await tapKey(h, _menuButton);
        expect(find.byKey(_delete), findsOneWidget);
        expect(find.byKey(_agentReadOnly), findsOneWidget);
        expect(find.byKey(_attach), findsNothing);
        expect(find.byKey(_insertTable), findsNothing);
        expect(h.shows('Delete note'), isTrue);
        expect(h.shows('Read-only for agents'), isTrue);

        // Close the menu, then Text view's menu is the note editor's own.
        await tester.sendKeyEvent(LogicalKeyboardKey.escape);
        await h.settle();
        expect(find.byKey(_delete), findsNothing);
        await h.tapEmpty();
        await h.shortcut(2);
        expect(find.byType(NoteEditor), findsOneWidget);
        await tapKey(h, _menuButton);
        expect(find.byKey(_delete), findsOneWidget);
        expect(find.byKey(_agentReadOnly), findsOneWidget);
        expect(find.byKey(_attach), findsOneWidget);
        expect(find.byKey(_insertTable), findsOneWidget);
      },
    );

    testWidgets(
      'Delete note from the map menu opens the dialog and confirming deletes the note and closes its tab',
      (tester) async {
        final h = await pumpMindMap(tester, overrides: [_agentEdits]);
        expect(h.view, findsOneWidget);
        await tapKey(h, _menuButton);
        await tapKey(h, _delete);
        expect(find.byKey(const Key('delete-note-dialog')), findsOneWidget);
        expect(
          h.notes.writes.where((w) => w.startsWith('deleteNote:')),
          isEmpty,
        );

        await tapKey(h, const Key('delete-note-confirm'));
        await h.settle();
        expect(find.byKey(const Key('delete-note-dialog')), findsNothing);
        expect(h.notes.writes, contains('deleteNote:$mindMapPumpId@3'));
        expect(
          h.tabState.tabs.contains(const NoteTab(mindMapPumpId)),
          isFalse,
          reason: 'the map tab closes',
        );
        expect(h.view, findsNothing);
      },
    );

    testWidgets('cancelling Delete note keeps the map and its tab', (
      tester,
    ) async {
      final h = await pumpMindMap(tester);
      expect(h.view, findsOneWidget);
      await tapKey(h, _menuButton);
      await tapKey(h, _delete);
      await tapKey(h, const Key('delete-note-cancel'));
      expect(h.notes.writes.where((w) => w.startsWith('deleteNote:')), isEmpty);
      expect(h.tabState.activeTab, const NoteTab(mindMapPumpId));
      expect(h.view, findsOneWidget);
    });
  });

  group('More menu errors show over the map (R24, R54)', () {
    Finder inlineError(MindMapHarness h) =>
        find.descendant(of: h.view, matching: find.byKey(_inlineError));

    testWidgets(
      'a failed Delete note shows its error over the map and dismissing it clears it',
      (tester) async {
        final h = await pumpMindMap(tester, overrides: [_agentEdits]);
        expect(h.view, findsOneWidget);
        h.notes.writeError = MemexException('The vault refused the delete.');
        await tapKey(h, _menuButton);
        await tapKey(h, _delete);
        await tapKey(h, const Key('delete-note-confirm'));
        await h.settle();
        expect(h.notes.writes, contains('deleteNote:$mindMapPumpId@3'));
        expect(h.tabState.tabs.contains(const NoteTab(mindMapPumpId)), isTrue);
        expect(h.view, findsOneWidget);
        expect(inlineError(h), findsOneWidget);
        expect(
          h.shows('The vault refused the delete.', under: inlineError(h)),
          isTrue,
        );

        await tapKey(h, const Key('inline-error-dismiss'));
        expect(inlineError(h), findsNothing);
        expect(h.view, findsOneWidget);
      },
    );

    testWidgets(
      'Read-only for agents on a vault with no memex CLI shows its error over the map',
      (tester) async {
        final h = await pumpMindMap(
          tester,
          canWrite: false,
          overrides: [_agentEdits],
        );
        expect(h.view, findsOneWidget);
        expect(inlineError(h), findsNothing);
        await tapKey(h, _menuButton);
        await tapKey(h, _agentReadOnly);
        expect(find.byKey(_agentReadOnly), findsNothing, reason: 'menu closed');
        expect(inlineError(h), findsOneWidget);
        expect(
          h.shows('The memex CLI is not available.', under: inlineError(h)),
          isTrue,
        );
        expect(h.notes.writes, isEmpty, reason: 'no call was made');
      },
    );
  });
}
