// WI #359 (A5, Spec #349 R1, R23, TD6, TD7; rulings D10, D12, D17): the
// routing of mind map notes to MindMapNoteHost, the host's hydration and the
// Map/Text switch (⌘1 / ⌘2) that never loads the note. Invented note text.
import 'package:flutter/gestures.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:open_memex_app/src/mind_map/mind_map_edits.dart';
import 'package:open_memex_app/src/state/mind_map_view_providers.dart';
import 'package:open_memex_app/src/state/tabs_state.dart';
import 'package:open_memex_app/src/widgets/editor/segmented_body.dart';
import 'package:open_memex_app/src/widgets/find/find_in_note_host.dart';
import 'package:open_memex_app/src/widgets/note_editor.dart';

import '../../support/font_fetch_hold.dart';
import '../../support/mind_map_pump.dart';

const _toolbar = Key('editor-toolbar');
const _mapSegment = Key('mind-map-mode-map');
const _textSegment = Key('mind-map-mode-text');

/// A canvas whose tab zooms into the map.
const _canvasId = '01J9CANVAS000000000000000359';

/// The typed line of the pending-save test.
const _typed = '- Ferry to Cacilhas\n';

void main() {
  holdFontFetches();

  Finder editorToolbar() => find.byKey(_toolbar);

  group('routing (R1, R23, D10)', () {
    testWidgets(
      'a note tab on a mind map note shows the Map view and a plain note shows the editor',
      (tester) async {
        final h = await pumpMindMap(tester);
        expect(h.view, findsOneWidget);
        expect(editorToolbar(), findsNothing);
        expect(find.byType(NoteEditor), findsNothing);

        await h.openTab(const NoteTab(mindMapPumpTextId));
        expect(editorToolbar(), findsOneWidget);
        expect(h.view, findsNothing);
        expect(find.byKey(_mapSegment), findsNothing);
      },
    );

    testWidgets('a map opened by navigate lands in Map view', (tester) async {
      final h = await pumpMindMap(tester, open: false);
      await h.openTab(const NoteTab(mindMapPumpTextId));
      expect(editorToolbar(), findsOneWidget);
      h.tabs.navigate(const NoteTab(mindMapPumpId));
      await h.settle();
      expect(h.view, findsOneWidget);
      expect(editorToolbar(), findsNothing);
    });

    testWidgets('a map opened by follow lands in Map view', (tester) async {
      final h = await pumpMindMap(tester, open: false);
      await h.openTab(const NoteTab(mindMapPumpTextId));
      h.tabs.follow(const NoteTab(mindMapPumpId));
      await h.settle();
      expect(h.view, findsOneWidget);
      expect(h.tabState.activeTab, const NoteTab(mindMapPumpId));
    });

    testWidgets('a persisted map tab restored on relaunch lands in Map view', (
      tester,
    ) async {
      final h = await pumpMindMap(
        tester,
        open: false,
        restore: const [NoteTab(mindMapPumpTextId), NoteTab(mindMapPumpId)],
        restoreActive: 1,
      );
      expect(h.tabState.activeTab, const NoteTab(mindMapPumpId));
      expect(h.view, findsOneWidget);
      expect(editorToolbar(), findsNothing);
    });

    testWidgets('a canvas tab zoomed into a map note shows the Map view', (
      tester,
    ) async {
      final h = await pumpMindMap(tester, open: false);
      await h.openTab(const CanvasTab(_canvasId, zoomedNoteId: mindMapPumpId));
      expect(h.view, findsOneWidget);
      expect(find.byType(NoteEditor), findsNothing);
      expect(h.loadsOf(mindMapPumpId), 1);
    });

    testWidgets('in Map mode no FindInNoteHost is in the tree', (tester) async {
      final h = await pumpMindMap(tester);
      expect(h.view, findsOneWidget);
      expect(find.byType(FindInNoteHost), findsNothing);
      // Text mode is the note editor, whose Find in note host is back.
      await h.tapEmpty();
      await h.shortcut(2);
      expect(find.byType(FindInNoteHost), findsOneWidget);
    });
  });

  group('every opening lands in Map view (R23, TD7)', () {
    testWidgets(
      'a map closed in Text view and opened again lands in Map view',
      (tester) async {
        final h = await pumpMindMap(tester);
        const tab = NoteTab(mindMapPumpId);
        await h.openTab(const NoteTab(mindMapPumpTextId));
        await h.openTab(tab);
        await h.tapEmpty();
        await h.shortcut(2);
        expect(h.modeOf(tab), MindMapViewMode.text);
        expect(find.byType(NoteEditor), findsOneWidget);

        h.tabs.close(tab);
        await h.settle();
        expect(h.tabState.tabs.contains(tab), isFalse);
        expect(h.view, findsNothing);

        await h.openTab(tab);
        expect(h.modeOf(tab), MindMapViewMode.map);
        expect(h.view, findsOneWidget);
        expect(find.byType(NoteEditor), findsNothing);
      },
    );

    testWidgets(
      'a tab that leaves a map shown in Text view and comes back lands in Map view',
      (tester) async {
        final h = await pumpMindMap(tester);
        const tab = NoteTab(mindMapPumpId);
        await h.tapEmpty();
        await h.shortcut(2);
        expect(find.byType(NoteEditor), findsOneWidget);

        h.tabs.navigate(const NoteTab(mindMapPumpTextId));
        await h.settle();
        expect(h.view, findsNothing);
        h.tabs.navigate(tab);
        await h.settle();
        expect(h.view, findsOneWidget, reason: 'navigate back to the map');

        // The same through history: Text, leave, Back.
        await h.tapEmpty();
        await h.shortcut(2);
        expect(find.byType(NoteEditor), findsOneWidget);
        h.tabs.navigate(const NoteTab(mindMapPumpTextId));
        await h.settle();
        h.tabs.back();
        await h.settle();
        expect(h.tabState.activeTab, tab);
        expect(h.view, findsOneWidget, reason: 'Back to the map');
      },
    );

    testWidgets('two maps zoomed from one canvas tab each open in Map view', (
      tester,
    ) async {
      final h = await pumpMindMap(tester, open: false);
      const first = CanvasTab(_canvasId, zoomedNoteId: mindMapPumpId);
      const second = CanvasTab(_canvasId, zoomedNoteId: mindMapPumpOtherMapId);
      await h.openTab(first);
      expect(h.view, findsOneWidget);
      await h.tapEmpty();
      await h.shortcut(2);
      expect(find.byType(NoteEditor), findsOneWidget);
      expect(h.modeOf(first), MindMapViewMode.text);

      h.tabs.navigate(second);
      await h.settle();
      expect(h.view, findsOneWidget, reason: 'the other map is its own');
      expect(find.byType(NoteEditor), findsNothing);

      h.tabs.navigate(first);
      await h.settle();
      expect(h.view, findsOneWidget, reason: 'zoomed in again: Map view');
      expect(find.byType(NoteEditor), findsNothing);
    });
  });

  group('hydration (D10)', () {
    testWidgets(
      'opening a map note calls loadNote exactly once from the host and never from NoteEditor',
      (tester) async {
        final h = await pumpMindMap(tester);
        expect(h.view, findsOneWidget);
        expect(h.loadsOf(mindMapPumpId), 1);
        await h.settle(10);
        expect(h.loadsOf(mindMapPumpId), 1, reason: 'no second load');
        await h.tapEmpty();
        await h.shortcut(2);
        await h.shortcut(1);
        await h.shortcut(2);
        expect(find.byType(NoteEditor), findsOneWidget);
        expect(h.loadsOf(mindMapPumpId), 1, reason: 'switching never loads');
        for (var i = 0; i < h.editor.loads.length; i++) {
          if (h.editor.loads[i] != mindMapPumpId) continue;
          expect(
            h.editor.loadStacks[i],
            isNot(contains('note_editor.dart')),
            reason: 'NoteEditor never hydrates a map note',
          );
        }
      },
    );

    testWidgets(
      'switching to another note and back loads each note once per arrival',
      (tester) async {
        final h = await pumpMindMap(tester);
        expect(h.view, findsOneWidget);
        await h.openTab(const NoteTab(mindMapPumpTextId));
        expect(h.loadsOf(mindMapPumpTextId), 1);
        await h.openTab(const NoteTab(mindMapPumpId));
        expect(h.view, findsOneWidget);
        expect(h.loadsOf(mindMapPumpId), 2);
        expect(h.editorState.contentMd, lisbonBody(ginjinha: false));
      },
    );
  });

  group('Map/Text switch (D10, TD6, TD7, D17)', () {
    testWidgets(
      'with a pending save the switch loads nothing and one updateNote carries the typed text',
      (tester) async {
        final h = await pumpMindMap(tester);
        expect(h.view, findsOneWidget);
        await h.tapEmpty();
        await h.shortcut(2);
        expect(find.byType(NoteEditor), findsOneWidget);
        // Type in Text view: focus the body, then the editor takes the text
        // as typing gives it (the debounce starts, nothing saves yet).
        final field = find.descendant(
          of: find.byType(SegmentedBody),
          matching: find.byType(EditableText),
        );
        expect(field, findsWidgets);
        await tester.tap(field.first, kind: PointerDeviceKind.mouse);
        await h.settle();
        final typed = '${h.editorState.contentMd}$_typed';
        h.editor.onContentChanged(typed);
        await tester.pump();
        final loads = h.editor.loads.length;

        await h.shortcut(1);
        expect(h.view, findsOneWidget);
        await h.shortcut(2);
        expect(find.byType(NoteEditor), findsOneWidget);
        await h.shortcut(1);
        expect(h.view, findsOneWidget);

        expect(h.editor.loads.length, loads, reason: '0 loadNote calls');
        expect(h.editorState.contentMd, typed, reason: 'nothing typed is lost');
        expect(h.updates, isEmpty, reason: 'the debounce has not elapsed');
        await h.fireDebounce();
        expect(h.updates, hasLength(1));
        expect(h.notes.updateBodies.single, contains('Ferry to Cacilhas'));
        expect(h.db.getNote(mindMapPumpId)!.contentMd, typed);
      },
    );

    testWidgets(
      'the mode defaults to Map, command 2 shows Text with the toggle in the toolbar and command 1 returns',
      (tester) async {
        final h = await pumpMindMap(tester);
        const tab = NoteTab(mindMapPumpId);
        expect(h.modeOf(tab), MindMapViewMode.map);
        expect(h.view, findsOneWidget);
        await h.tapEmpty();
        await h.shortcut(2);
        expect(h.modeOf(tab), MindMapViewMode.text);
        expect(h.view, findsNothing);
        expect(find.byType(NoteEditor), findsOneWidget);
        final inToolbar = find.descendant(
          of: editorToolbar(),
          matching: find.byKey(_mapSegment),
        );
        expect(inToolbar, findsOneWidget);
        expect(
          find.descendant(
            of: editorToolbar(),
            matching: find.byKey(_textSegment),
          ),
          findsOneWidget,
        );
        expect(h.textUnder(find.byKey(_mapSegment)), 'Map⌘1');
        expect(h.textUnder(find.byKey(_textSegment)), 'Text⌘2');

        await h.shortcut(1);
        expect(h.modeOf(tab), MindMapViewMode.map);
        expect(h.view, findsOneWidget);
        expect(find.byType(NoteEditor), findsNothing);
      },
    );

    testWidgets('the toggle segments switch views by click in both views', (
      tester,
    ) async {
      final h = await pumpMindMap(tester);
      expect(h.view, findsOneWidget);
      await tester.tap(find.byKey(_textSegment), kind: PointerDeviceKind.mouse);
      await h.settle();
      expect(find.byType(NoteEditor), findsOneWidget);
      expect(h.view, findsNothing);
      await tester.tap(find.byKey(_mapSegment), kind: PointerDeviceKind.mouse);
      await h.settle();
      expect(h.view, findsOneWidget);
      expect(h.loadsOf(mindMapPumpId), 1);
    });

    testWidgets('another map tab stays in Map view when one map shows Text', (
      tester,
    ) async {
      final h = await pumpMindMap(tester);
      expect(h.view, findsOneWidget);
      await h.tapEmpty();
      await h.shortcut(2);
      expect(find.byType(NoteEditor), findsOneWidget);

      await h.openTab(const NoteTab(mindMapPumpOtherMapId));
      expect(h.view, findsOneWidget);
      expect(
        h.modeOf(const NoteTab(mindMapPumpOtherMapId)),
        MindMapViewMode.map,
      );

      await h.openTab(const NoteTab(mindMapPumpId));
      expect(find.byType(NoteEditor), findsOneWidget, reason: 'per-tab mode');
      expect(h.view, findsNothing);
    });

    testWidgets('Text view shows the map edits the editor holds', (
      tester,
    ) async {
      final h = await pumpMindMap(tester);
      expect(h.view, findsOneWidget);
      // Getting there moves below Where to stay (an unsaved map edit).
      h.map.run(const MoveDown([0]));
      await h.settle();
      final edited = h.editorState.contentMd;
      expect(
        edited.indexOf('- Where to stay'),
        lessThan(edited.indexOf('- Getting there')),
      );
      await h.tapEmpty();
      await h.shortcut(2);
      expect(find.byType(NoteEditor), findsOneWidget);
      final body = tester.widget<SegmentedBody>(find.byType(SegmentedBody));
      expect(body.content, edited);
      expect(h.editorState.contentMd, edited);
      expect(h.loadsOf(mindMapPumpId), 1);
    });
  });
}
