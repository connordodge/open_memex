// WI #376 (C6, Spec #349 R40-R42, TD13; rulings D3, D11, D12, D13, D16, D18;
// design pack design/348-mind-maps/packs/376.md): Find in map on the
// desktop Map view, through A5's pump (`mind_map_pump.dart`).
//
// Keys: `mind-map-find-bar`, `mind-map-find-field` (the field box; its
// EditableText inside), `mind-map-find-counter`, `mind-map-find-previous`,
// `mind-map-find-next`, `mind-map-find-close`, the top bar's
// `mind-map-find-button` and the folded-match hint `mind-map-find-hint`.
// Match styles are asserted through the painter's inputs (D14, lead ruling
// L-C6-1): the `MindMapDecorations` the Map view hands the painter on the
// map's CustomPaint. Never pixel probes on outlines.
//
// D1's map (index keys in `mind_map_pump.dart`): Belém bakery 2.0.1, Belém
// Tower 3.1, Miradouros 3.2 folded. Invented note text only.
import 'dart:convert';

import 'package:flutter/gestures.dart';
import 'package:flutter/rendering.dart' show SemanticsNode;
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:open_memex_app/src/mind_map/mind_map_edits.dart';
import 'package:open_memex_app/src/mind_map/mind_map_paint.dart';
import 'package:open_memex_app/src/mind_map/mind_map_view_state.dart';
import 'package:open_memex_app/src/state/find_in_note_state.dart';
import 'package:open_memex_app/src/state/mind_map_animation_config.dart';
import 'package:open_memex_app/src/state/mind_map_view_providers.dart';
import 'package:open_memex_app/src/state/tabs_state.dart';
import 'package:open_memex_app/src/state/vault_state.dart' show SaveStatus;
import 'package:open_memex_app/src/widgets/mind_map/mind_map_view.dart'
    show kMindMapGlowDuration, kMindMapGlowFade;

import '../../support/font_fetch_hold.dart';
import '../../support/mind_map_pump.dart';

final _mac = TargetPlatformVariant.only(TargetPlatform.macOS);

final _mapTab = const NoteTab(mindMapPumpId).tabId;

/// Graça market sits outside the folded Miradouros; Graça inside it.
/// Index keys: Eat & drink 0, Graça market 0.0, See 1, Miradouros 1.0,
/// Graça 1.0.0, Senhora do Monte 1.0.1.
const _foldBody =
    '- Eat & drink\n'
    '  - Graça market\n'
    '- See\n'
    '  - Miradouros\n'
    '    - Graça\n'
    '    - Senhora do Monte\n';

final _foldState = MindMapViewState(
  collapsed: const [
    ['See', 'Miradouros'],
  ],
);

Finder _key(String key) => find.byKey(Key(key));

Finder get _bar => _key('mind-map-find-bar');
Finder get _counterBox => _key('mind-map-find-counter');
Finder get _hint => _key('mind-map-find-hint');

/// The Find field's EditableText.
Finder get _field => find.descendant(
  of: _key('mind-map-find-field'),
  matching: find.byType(EditableText),
  matchRoot: true,
);

bool _fieldFocused(WidgetTester tester) {
  expect(_field, findsOneWidget, reason: 'the Find field shows');
  return tester.widget<EditableText>(_field).focusNode.hasFocus;
}

String _fieldText(WidgetTester tester) =>
    tester.widget<EditableText>(_field).controller.text;

/// The counter as drawn (`1 of 2`, `None`); empty when nothing is drawn.
String _counter() {
  if (_counterBox.evaluate().isEmpty) return '';
  return [
    for (final e
        in find
            .descendant(
              of: _counterBox,
              matching: find.byType(RichText),
              matchRoot: true,
            )
            .evaluate())
      (e.widget as RichText).text.toPlainText(),
  ].join().trim();
}

/// The decorations the Map view hands its map painter (lead ruling L-C6-1).
MindMapDecorations _decorations(MindMapHarness h) {
  final found = <MindMapDecorations>[];
  for (final e
      in find
          .descendant(of: h.canvas, matching: find.byType(CustomPaint))
          .evaluate()) {
    final painter = (e.widget as CustomPaint).painter;
    if (painter == null) continue;
    try {
      final d = (painter as dynamic).decorations;
      if (d is MindMapDecorations) found.add(d);
    } on NoSuchMethodError {
      // Another painter (an icon, a shadow): not the map's.
    }
  }
  expect(found, hasLength(1), reason: 'one map painter in the map area');
  return found.single;
}

Future<void> _dispatch(MindMapHarness h, FindMenuAction action) async {
  h.read(findMenuActionsProvider.notifier).dispatch(action);
  await h.settle();
}

Future<void> _type(WidgetTester tester, MindMapHarness h, String text) async {
  expect(_field, findsOneWidget, reason: 'the Find field shows');
  await tester.enterText(_field, text);
  await h.settle();
}

Future<void> _press(
  WidgetTester tester,
  MindMapHarness h,
  LogicalKeyboardKey key, {
  bool shift = false,
}) async {
  if (shift) await tester.sendKeyDownEvent(LogicalKeyboardKey.shiftLeft);
  await tester.sendKeyEvent(key);
  if (shift) await tester.sendKeyUpEvent(LogicalKeyboardKey.shiftLeft);
  await h.settle();
}

Future<void> _tapKey(WidgetTester tester, MindMapHarness h, String key) async {
  await tester.tap(_key(key), kind: PointerDeviceKind.mouse);
  await h.settle();
}

/// Opens the bar with ⌘F (the native menu's `show`) and types [query].
Future<void> _find(WidgetTester tester, MindMapHarness h, String query) async {
  await _dispatch(h, FindMenuAction.show);
  expect(_bar, findsOneWidget, reason: 'the Find bar opened');
  await _type(tester, h, query);
}

/// The distance from node [key]'s card centre to the map area's centre.
double _offCentre(MindMapHarness h, String key) =>
    (h.rectOf(key).center - h.canvasRect.center).distance;

void _expectCentred(MindMapHarness h, String key, {String? reason}) {
  final card = h.rectOf(key).center;
  final area = h.canvasRect.center;
  expect(card.dx, closeTo(area.dx, 1), reason: reason);
  expect(card.dy, closeTo(area.dy, 1), reason: reason);
}

/// The nearest Focus above the Map view has the primary focus: the map's
/// own focus node (A5), not a scope.
void _expectMapFocused(WidgetTester tester, MindMapHarness h) {
  final focus = tester.widget<Focus>(
    find.ancestor(of: h.view, matching: find.byType(Focus)).first,
  );
  expect(
    focus.focusNode?.hasPrimaryFocus,
    isTrue,
    reason: 'the focus is back on the map',
  );
}

void main() {
  holdFontFetches();

  group('AC3 the native Find menu route', () {
    testWidgets(
      'dispatching show in Map view shows the map Find bar with the field focused',
      (tester) async {
        final h = await pumpMindMap(tester);
        expect(h.view, findsOneWidget);
        expect(_bar, findsNothing, reason: 'the bar starts closed');

        await _dispatch(h, FindMenuAction.show);

        expect(_bar, findsOneWidget);
        expect(_fieldFocused(tester), isTrue);
        expect(
          _key('find-bar'),
          findsNothing,
          reason: 'Find in note does not open in Map view',
        );
        expect(h.read(findInNoteProvider).open, isFalse);
      },
      variant: _mac,
    );

    testWidgets(
      'dispatching show in Text view opens Find in note and in Map view the map bar',
      (tester) async {
        final h = await pumpMindMap(tester);
        h.read(mindMapViewModeProvider(_mapTab).notifier).state =
            MindMapViewMode.text;
        await h.settle();
        expect(h.view, findsNothing, reason: 'Text view shows');

        await _dispatch(h, FindMenuAction.show);
        expect(_key('find-bar'), findsOneWidget, reason: 'Find in note opens');
        expect(_bar, findsNothing);

        // Find in note closes; back in Map view the map bar never opened.
        await tester.sendKeyEvent(LogicalKeyboardKey.escape);
        await h.settle();
        h.read(findInNoteProvider.notifier).close();
        h.read(mindMapViewModeProvider(_mapTab).notifier).state =
            MindMapViewMode.map;
        await h.settle();
        expect(h.view, findsOneWidget);
        expect(
          _bar,
          findsNothing,
          reason: 'the Text view dispatch did not open the map bar',
        );

        await _dispatch(h, FindMenuAction.show);
        expect(_bar, findsOneWidget);
        expect(_key('find-bar'), findsNothing);
        expect(_fieldFocused(tester), isTrue);
      },
      variant: _mac,
    );

    testWidgets(
      'a show dispatched while another tab is active does not open the map bar',
      (tester) async {
        final h = await pumpMindMap(tester);
        await h.openTab(const NoteTab(mindMapPumpTextId));
        expect(h.view, findsNothing);

        await _dispatch(h, FindMenuAction.show);
        h.read(findInNoteProvider.notifier).close();
        await h.settle();

        await h.openTab(const NoteTab(mindMapPumpId));
        expect(h.view, findsOneWidget);
        expect(_bar, findsNothing, reason: 'the map tab was not active');

        await _dispatch(h, FindMenuAction.show);
        expect(_bar, findsOneWidget);
      },
      variant: _mac,
    );
  });

  group('AC3 the menu listener\'s tab and mode guard', () {
    // The layer is unmounted a frame after its tab goes inactive or its
    // mode leaves Map view, so a dispatch that reaches it in that frame is
    // the only one its guard can refuse: no pump between the change and the
    // dispatch.
    testWidgets(
      'a show and a next dispatched as the view leaves Map view open nothing',
      (tester) async {
        final h = await pumpMindMap(tester);
        h.read(mindMapViewModeProvider(_mapTab).notifier).state =
            MindMapViewMode.text;
        h.read(findMenuActionsProvider.notifier).dispatch(FindMenuAction.show);
        h.read(findMenuActionsProvider.notifier).dispatch(FindMenuAction.next);
        h.read(mindMapViewModeProvider(_mapTab).notifier).state =
            MindMapViewMode.map;
        await h.settle();

        expect(h.view, findsOneWidget);
        expect(_bar, findsNothing, reason: 'Text view took the dispatches');
      },
      variant: _mac,
    );

    testWidgets(
      'a show and a next dispatched as another tab becomes active open nothing',
      (tester) async {
        final h = await pumpMindMap(tester);
        h.tabs.openOrFocus(const NoteTab(mindMapPumpTextId));
        h.read(findMenuActionsProvider.notifier).dispatch(FindMenuAction.show);
        h.read(findMenuActionsProvider.notifier).dispatch(FindMenuAction.next);
        h.tabs.openOrFocus(const NoteTab(mindMapPumpId));
        await h.settle();

        expect(h.view, findsOneWidget);
        expect(_bar, findsNothing, reason: 'the map tab was not active');
      },
      variant: _mac,
    );
  });

  group('AC4 stepping', () {
    testWidgets(
      'typing belem shows 1 of 2 and Return and the next dispatch step and wrap',
      (tester) async {
        final h = await pumpMindMap(tester);
        await _find(tester, h, 'belém');
        expect(_counter(), '1 of 2');

        await _press(tester, h, LogicalKeyboardKey.enter);
        expect(_counter(), '2 of 2');
        await _press(tester, h, LogicalKeyboardKey.enter);
        expect(_counter(), '1 of 2', reason: 'Return wraps from the last');

        await _dispatch(h, FindMenuAction.next);
        expect(_counter(), '2 of 2');
        await _dispatch(h, FindMenuAction.next);
        expect(_counter(), '1 of 2', reason: 'the next dispatch wraps');
        expect(_bar, findsOneWidget);
      },
      variant: _mac,
    );

    testWidgets('shift Return and the previous dispatch step back and wrap', (
      tester,
    ) async {
      final h = await pumpMindMap(tester);
      await _find(tester, h, 'belém');
      expect(_counter(), '1 of 2');

      await _press(tester, h, LogicalKeyboardKey.enter, shift: true);
      expect(_counter(), '2 of 2', reason: 'shift Return wraps from the first');
      await _press(tester, h, LogicalKeyboardKey.enter, shift: true);
      expect(_counter(), '1 of 2');

      await _dispatch(h, FindMenuAction.previous);
      expect(_counter(), '2 of 2', reason: 'the previous dispatch wraps');
      await _dispatch(h, FindMenuAction.previous);
      expect(_counter(), '1 of 2');
    }, variant: _mac);

    testWidgets('the up and down buttons step back and forward and wrap', (
      tester,
    ) async {
      final h = await pumpMindMap(tester);
      await _find(tester, h, 'belém');

      await _tapKey(tester, h, 'mind-map-find-next');
      expect(_counter(), '2 of 2');
      await _tapKey(tester, h, 'mind-map-find-next');
      expect(_counter(), '1 of 2');
      await _tapKey(tester, h, 'mind-map-find-previous');
      expect(_counter(), '2 of 2');
      await _tapKey(tester, h, 'mind-map-find-previous');
      expect(_counter(), '1 of 2');
    }, variant: _mac);

    testWidgets(
      'a next dispatch with the bar closed opens it on the last query and steps',
      (tester) async {
        final h = await pumpMindMap(tester);
        await _find(tester, h, 'belém');
        expect(_counter(), '1 of 2');
        await _press(tester, h, LogicalKeyboardKey.escape);
        expect(_bar, findsNothing);

        await _dispatch(h, FindMenuAction.next);
        expect(_bar, findsOneWidget, reason: 'next opens the closed bar');
        expect(_fieldText(tester), 'belém', reason: 'on the last query');
        expect(_counter(), endsWith(' of 2'));
        // It stepped: the next one steps on from there.
        final opened = _counter();
        await _dispatch(h, FindMenuAction.next);
        expect(_counter(), isNot(opened));

        await _press(tester, h, LogicalKeyboardKey.escape);
        await _dispatch(h, FindMenuAction.previous);
        expect(_bar, findsOneWidget, reason: 'previous opens it too');
        expect(_fieldText(tester), 'belém');
        expect(_counter(), endsWith(' of 2'));
      },
      variant: _mac,
    );
  });

  group('AC5 no match', () {
    testWidgets(
      'with no match the counter reads None and stepping changes nothing',
      (tester) async {
        final h = await pumpMindMap(tester);
        await _dispatch(h, FindMenuAction.show);
        expect(_counter(), isEmpty, reason: 'an empty query has no counter');

        await _type(tester, h, 'zzz');
        expect(_counter(), 'None');
        final viewport = h.viewport;
        expect(viewport, isNotNull);

        await _press(tester, h, LogicalKeyboardKey.enter);
        await _press(tester, h, LogicalKeyboardKey.enter, shift: true);
        await _dispatch(h, FindMenuAction.next);
        await _dispatch(h, FindMenuAction.previous);
        await tester.tap(
          _key('mind-map-find-next'),
          kind: PointerDeviceKind.mouse,
          warnIfMissed: false,
        );
        await tester.tap(
          _key('mind-map-find-previous'),
          kind: PointerDeviceKind.mouse,
          warnIfMissed: false,
        );
        await h.settle();

        expect(_counter(), 'None');
        expect(h.viewport, viewport, reason: 'stepping never pans');
        final d = _decorations(h);
        expect(d.currentMatch, isNull);
        expect(d.findMatches, isEmpty);
        expect(_bar, findsOneWidget);
      },
      variant: _mac,
    );
  });

  group('AC6 centring the current match (D18)', () {
    testWidgets(
      'after each step the current match is centred in the map area',
      (tester) async {
        final h = await pumpMindMap(tester);
        await _find(tester, h, 'belém');

        await _press(tester, h, LogicalKeyboardKey.enter);
        expect(_counter(), '2 of 2');
        _expectCentred(h, '3.1', reason: 'Belém Tower');

        await _press(tester, h, LogicalKeyboardKey.enter);
        expect(_counter(), '1 of 2');
        _expectCentred(h, '2.0.1', reason: 'Belém bakery');

        await _dispatch(h, FindMenuAction.previous);
        _expectCentred(h, '3.1', reason: 'Belém Tower again');
      },
      variant: _mac,
    );

    testWidgets('with motion on the centring animates to the centre', (
      tester,
    ) async {
      final h = await pumpMindMap(
        tester,
        animation: const MindMapAnimationConfig(
          reflowDuration: Duration(milliseconds: 200),
        ),
      );
      await _find(tester, h, 'belém');
      await tester.pump(const Duration(seconds: 1));
      await h.settle();
      expect(_offCentre(h, '3.1'), greaterThan(20), reason: 'Tower is away');

      await tester.sendKeyEvent(LogicalKeyboardKey.enter);
      await tester.pump();
      expect(
        _offCentre(h, '3.1'),
        greaterThan(2),
        reason: 'one frame in, the viewport is still on its way',
      );
      await tester.pump(const Duration(seconds: 1));
      await h.settle();
      _expectCentred(h, '3.1');
    }, variant: _mac);

    for (final (name, features) in [
      (
        'with Reduce Motion the current match is centred after one frame',
        const FakeAccessibilityFeatures(reduceMotion: true),
      ),
      (
        'with Remove animations the current match is centred after one frame',
        const FakeAccessibilityFeatures(disableAnimations: true),
      ),
    ]) {
      testWidgets(name, (tester) async {
        tester.platformDispatcher.accessibilityFeaturesTestValue = features;
        addTearDown(
          tester.platformDispatcher.clearAccessibilityFeaturesTestValue,
        );
        final h = await pumpMindMap(
          tester,
          animation: const MindMapAnimationConfig(
            reflowDuration: Duration(milliseconds: 200),
          ),
        );
        await _find(tester, h, 'belém');
        await h.settle();
        expect(_offCentre(h, '3.1'), greaterThan(20));

        await tester.sendKeyEvent(LogicalKeyboardKey.enter);
        await tester.pump();
        _expectCentred(h, '3.1');
      }, variant: _mac);
    }
  });

  group('AC7 a folded match opens for find', () {
    testWidgets(
      'a current match in a folded branch unfolds it and folds again when the match moves on or the bar closes',
      (tester) async {
        final h = await pumpMindMap(
          tester,
          body: _foldBody,
          viewState: _foldState,
        );
        expect(h.node('1.0.0'), findsNothing, reason: 'Graça starts folded');

        await _find(tester, h, 'graça');
        expect(_counter(), '1 of 2');
        expect(
          h.node('1.0.0'),
          findsNothing,
          reason: 'Graça market is current',
        );
        expect(_hint, findsNothing);

        await _press(tester, h, LogicalKeyboardKey.enter);
        expect(_counter(), '2 of 2');
        expect(h.node('1.0.0'), findsOneWidget, reason: 'Graça is laid out');
        expect(
          h.node('1.0.1'),
          findsOneWidget,
          reason: 'Miradouros shows open',
        );
        expect(_hint, findsOneWidget);
        expect(
          h.textUnder(_hint),
          'Miradouros open for find · folds again on close'.replaceAll(' ', ''),
          reason: 'pack wording, the node text as typed',
        );

        await _press(tester, h, LogicalKeyboardKey.enter);
        expect(_counter(), '1 of 2');
        expect(h.node('1.0.0'), findsNothing, reason: 'it folds again');
        expect(_hint, findsNothing);

        await _press(tester, h, LogicalKeyboardKey.enter);
        expect(h.node('1.0.0'), findsOneWidget);
        await _press(tester, h, LogicalKeyboardKey.escape);
        expect(_bar, findsNothing);
        expect(h.node('1.0.0'), findsNothing, reason: 'closing folds it again');
        expect(_hint, findsNothing);
      },
      variant: _mac,
    );

    testWidgets('closing with the close button folds the opened branch again', (
      tester,
    ) async {
      final h = await pumpMindMap(
        tester,
        body: _foldBody,
        viewState: _foldState,
      );
      await _find(tester, h, 'graça');
      await _dispatch(h, FindMenuAction.next);
      expect(h.node('1.0.0'), findsOneWidget);

      await _tapKey(tester, h, 'mind-map-find-close');
      expect(_bar, findsNothing);
      expect(h.node('1.0.0'), findsNothing);
      expect(h.node('1.0'), findsOneWidget, reason: 'Miradouros stays shown');
    }, variant: _mac);
  });

  group('AC8 a find unfold is never saved or undone', () {
    testWidgets(
      'opening stepping and closing over a folded match sends no update and keeps the undo history and mindMap',
      (tester) async {
        final h = await pumpMindMap(
          tester,
          body: _foldBody,
          viewState: _foldState,
        );
        // One undo step before Find opens.
        h.map.run(const SetLayout(MindMapLayoutStyle.right));
        await h.fireDebounce();
        expect(h.updates, hasLength(1));
        expect(h.ms.canUndo, isTrue);
        final label = h.ms.undoLabel;
        final mindMap = jsonEncode(h.editorState.mindMap);
        final collapsed = h.ms.viewState.collapsed;

        await _find(tester, h, 'graça');
        await _press(tester, h, LogicalKeyboardKey.enter);
        expect(h.node('1.0.0'), findsOneWidget, reason: 'opened for find');
        // The controller and the editor never see the reveal.
        expect(h.ms.viewState.collapsed, collapsed);
        expect(jsonEncode(h.editorState.mindMap), mindMap);
        await h.fireDebounce();
        expect(h.updates, hasLength(1), reason: 'no update while it is open');

        await _press(tester, h, LogicalKeyboardKey.enter);
        await _press(tester, h, LogicalKeyboardKey.enter);
        await _press(tester, h, LogicalKeyboardKey.escape);
        await h.fireDebounce();

        expect(h.updates, hasLength(1), reason: '0 updates from Find');
        expect(h.editorState.status, isNot(SaveStatus.dirty));
        expect(jsonEncode(h.editorState.mindMap), mindMap);
        expect(h.ms.viewState.collapsed, collapsed);
        expect(h.ms.canUndo, isTrue);
        expect(h.ms.undoLabel, label, reason: 'the same step is on top');
        // Exactly the one step: undoing it empties the history.
        h.map.undo();
        await h.settle();
        expect(h.ms.canUndo, isFalse);
      },
      variant: _mac,
    );
  });

  group('AC9 the painter inputs (R42)', () {
    testWidgets(
      'the painter gets the current match as current the others as matches and none once closed',
      (tester) async {
        final h = await pumpMindMap(tester);
        await h.tapNode('1');
        expect(h.ms.selection, [1]);
        var d = _decorations(h);
        expect(d.selected, '1');
        expect(d.currentMatch, isNull);
        expect(d.findMatches, isEmpty);

        await _find(tester, h, 'belém');
        d = _decorations(h);
        expect(d.currentMatch, '2.0.1');
        expect(d.findMatches, {'3.1'});
        expect(d.selected, '1', reason: 'Find never changes the selection');

        await _press(tester, h, LogicalKeyboardKey.enter);
        d = _decorations(h);
        expect(d.currentMatch, '3.1');
        expect(d.findMatches, {'2.0.1'});
        expect(d.selected, '1');

        await _press(tester, h, LogicalKeyboardKey.escape);
        d = _decorations(h);
        expect(d.currentMatch, isNull);
        expect(d.findMatches, isEmpty);
        expect(d.selected, '1');
        expect(h.ms.selection, [1], reason: 'the selection is unchanged');
      },
      variant: _mac,
    );

    testWidgets('a folded match is painted as current once it is laid out', (
      tester,
    ) async {
      final h = await pumpMindMap(
        tester,
        body: _foldBody,
        viewState: _foldState,
      );
      await _find(tester, h, 'graça');
      var d = _decorations(h);
      expect(d.currentMatch, '0.0');
      expect(d.findMatches, {'1.0.0'});

      await _press(tester, h, LogicalKeyboardKey.enter);
      d = _decorations(h);
      expect(d.currentMatch, '1.0.0');
      expect(d.findMatches, {'0.0'});
      expect(h.ms.selection, isNull, reason: 'Find selects nothing');
    }, variant: _mac);
  });

  group('AC10 focus in and out of the map', () {
    testWidgets(
      'Esc in the field closes the bar and returns focus to the map',
      (tester) async {
        final h = await pumpMindMap(tester);
        await h.tapNode('2');
        await _find(tester, h, 'belém');
        expect(_fieldFocused(tester), isTrue);

        await _press(tester, h, LogicalKeyboardKey.escape);
        expect(_bar, findsNothing);
        _expectMapFocused(tester, h);
        expect(h.ms.selection, [2]);
      },
      variant: _mac,
    );

    testWidgets('after Esc the next Tab adds a child through the map key map', (
      tester,
    ) async {
      final h = await pumpMindMap(tester);
      await h.tapNode('2');
      final children = h.ms.doc
          .nodeAtTextPath(['Eat & drink'])!
          .children
          .length;
      await _find(tester, h, 'belém');
      await _press(tester, h, LogicalKeyboardKey.escape);
      expect(_bar, findsNothing);

      await _press(tester, h, LogicalKeyboardKey.tab);
      expect(
        h.ms.doc.nodeAtTextPath(['Eat & drink'])!.children.length,
        children + 1,
        reason: '#360 key map: Tab adds a child of the selected node',
      );
    }, variant: _mac);

    testWidgets(
      'while the field has focus typing a and Tab change only the field',
      (tester) async {
        final h = await pumpMindMap(tester);
        await h.tapNode('2');
        final nodes = h.ms.doc.nodes.length;
        final body = h.ms.doc.toBody();
        await _find(tester, h, 'bel');
        expect(_fieldFocused(tester), isTrue);

        await tester.sendKeyEvent(LogicalKeyboardKey.keyA);
        tester.testTextInput.enterText('bela');
        await h.settle();
        expect(_fieldText(tester), 'bela');

        await tester.sendKeyEvent(LogicalKeyboardKey.tab);
        await h.settle();

        expect(h.ms.doc.nodes.length, nodes, reason: 'no node added');
        expect(h.ms.doc.toBody(), body);
        expect(h.ms.editing, isNull, reason: 'no node edit started');
        expect(h.ms.selection, [2]);
        expect(_bar, findsOneWidget);
        // Tab does nothing in the field: it neither leaves it (focus
        // traversal) nor changes its text.
        expect(_fieldFocused(tester), isTrue, reason: 'Tab keeps the focus');
        expect(_fieldText(tester), 'bela');
        await h.fireDebounce();
        expect(h.updates, isEmpty);
      },
      variant: _mac,
    );
  });

  group('AC11 matches follow the map', () {
    testWidgets(
      'a node added while the bar is open raises the match count by one',
      (tester) async {
        final h = await pumpMindMap(tester);
        await _find(tester, h, 'belém');
        expect(_counter(), '1 of 2');

        await h.externalChange(
          body: lisbonBody(ginjinha: false).replaceFirst(
            '    - Belém bakery\n',
            '    - Belém bakery\n    - Belém pier kiosk\n',
          ),
        );
        expect(
          h.ms.doc.nodeAtTextPath([
            'Eat & drink',
            'Pastéis de nata',
            'Belém pier kiosk',
          ]),
          isNotNull,
        );

        expect(_bar, findsOneWidget, reason: 'the bar stays open');
        expect(_counter(), endsWith(' of 3'));
      },
      variant: _mac,
    );
  });

  group('AC11 Find keeps its outlines while a live change glows', () {
    /// The brightest pixel (r + g + b) of the 1 px column over the top edge
    /// of node [key]'s card, 12 px tall: Find's outline sits 4 px outside the
    /// card and the card's own border is below it.
    Future<int> outlineLevel(MindMapHarness h, String key) async {
      final card = h.rectOf(key);
      final px = await h.pixels(
        Rect.fromLTWH(card.center.dx.floorToDouble(), card.top - 12, 1, 10),
      );
      var best = 0;
      for (var i = 0; i + 2 < px.length; i += 4) {
        final level = px[i] + px[i + 1] + px[i + 2];
        if (level > best) best = level;
      }
      return best;
    }

    testWidgets(
      'the current match outline stays at full strength while a glow fades',
      (tester) async {
        final h = await pumpMindMap(tester);
        await _find(tester, h, 'belém');
        expect(_decorations(h).currentMatch, '2.0.1', reason: 'Belém bakery');
        final steady = await outlineLevel(h, '2.0.1');
        expect(steady, greaterThan(300), reason: 'the outline is drawn');

        // A matching node arrives from elsewhere: it glows.
        await h.externalChange(
          body: lisbonBody(ginjinha: false).replaceFirst(
            '    - Belém bakery\n',
            '    - Belém bakery\n    - Belém pier kiosk\n',
          ),
        );
        expect(_decorations(h).currentMatch, '2.0.1');
        expect(_decorations(h).glow, isNotEmpty, reason: 'the new node glows');
        expect(await outlineLevel(h, '2.0.1'), steady);

        // The glow's duration passes and its fade is half way.
        h.clock.advance(kMindMapGlowDuration);
        await tester.pump();
        await tester.pump(kMindMapGlowFade ~/ 2);
        expect(_decorations(h).glow, isNotEmpty, reason: 'still fading');

        expect(
          await outlineLevel(h, '2.0.1'),
          steady,
          reason: 'the fading glow takes none of Find\'s outline with it',
        );
      },
      variant: _mac,
    );
  });

  group('AC12 Text view and the Find button', () {
    testWidgets(
      'switching to Text view closes the map bar and back in Map view it shows closed',
      (tester) async {
        final h = await pumpMindMap(tester);
        await _find(tester, h, 'belém');

        h.read(mindMapViewModeProvider(_mapTab).notifier).state =
            MindMapViewMode.text;
        await h.settle();
        h.read(mindMapViewModeProvider(_mapTab).notifier).state =
            MindMapViewMode.map;
        await h.settle();

        expect(h.view, findsOneWidget);
        expect(_bar, findsNothing, reason: 'the bar closed with Text view');
      },
      variant: _mac,
    );

    testWidgets('switching away from the tab closes the map bar', (
      tester,
    ) async {
      final h = await pumpMindMap(tester);
      await _find(tester, h, 'belém');

      await h.openTab(const NoteTab(mindMapPumpTextId));
      await h.openTab(const NoteTab(mindMapPumpId));

      expect(h.view, findsOneWidget);
      expect(_bar, findsNothing);
    }, variant: _mac);

    testWidgets(
      'a click on the top bar Find button opens the bar with the field focused',
      (tester) async {
        final h = await pumpMindMap(tester);
        expect(_key('mind-map-find-button'), findsOneWidget);
        expect(_bar, findsNothing);

        await _tapKey(tester, h, 'mind-map-find-button');

        expect(_bar, findsOneWidget);
        expect(_fieldFocused(tester), isTrue);
      },
      variant: _mac,
    );
  });

  group('AC13 Use Selection for Find', () {
    testWidgets('useSelection in Map view opens nothing and sets no query', (
      tester,
    ) async {
      final h = await pumpMindMap(tester);
      await h.tapNode('2');
      final reveals = h.reveal.requests.length;

      await _dispatch(h, FindMenuAction.useSelection);
      expect(_bar, findsNothing);
      expect(_key('find-bar'), findsNothing);
      expect(h.read(findInNoteProvider).open, isFalse);
      expect(h.reveal.requests, hasLength(reveals), reason: 'no request');

      await _dispatch(h, FindMenuAction.show);
      expect(_bar, findsOneWidget);
      expect(_fieldText(tester), isEmpty, reason: 'useSelection set no query');

      await _type(tester, h, 'belém');
      await _dispatch(h, FindMenuAction.useSelection);
      expect(_fieldText(tester), 'belém');
      expect(_counter(), '1 of 2');
      expect(h.ms.selection, [2]);
      await h.fireDebounce();
      expect(h.updates, isEmpty);
    }, variant: _mac);
  });

  group('AC16 the buttons semantics', () {
    // A node's transform is relative to its parent node, so the logical
    // (global) rect applies every ancestor's transform except the root's,
    // which only carries the device pixel ratio.
    Rect semanticsGlobalRect(SemanticsNode node) {
      var rect = node.rect;
      SemanticsNode? n = node;
      while (n != null && n.parent != null) {
        final t = n.transform;
        if (t != null) rect = MatrixUtils.transformRect(t, rect);
        n = n.parent;
      }
      return rect;
    }

    testWidgets(
      'the previous next and close buttons are each one leaf button with its label',
      (tester) async {
        final handle = tester.ensureSemantics();
        final h = await pumpMindMap(tester);
        await _find(tester, h, 'belém');

        for (final (key, label) in [
          ('mind-map-find-previous', 'Previous match'),
          ('mind-map-find-next', 'Next match'),
          ('mind-map-find-close', 'Close find'),
        ]) {
          final nodes = find.semantics.byLabel(label).evaluate().toList();
          expect(nodes, hasLength(1), reason: '$label is one node');
          final node = nodes.single;
          expect(node, isSemantics(isButton: true), reason: label);
          expect(node.childrenCount, 0, reason: '$label has no children');
          final box = tester.getRect(_key(key));
          final at = semanticsGlobalRect(node);
          expect(
            box.contains(at.center) || at.contains(box.center),
            isTrue,
            reason: '$label is the node of $key',
          );
        }
        handle.dispose();
      },
      variant: _mac,
    );
  });

  group('AC17 bar placement (pack 376)', () {
    testWidgets(
      'the bar is 330 by 42 16 from the right of the map area and 12 below the top bar',
      (tester) async {
        final h = await pumpMindMap(tester);
        await _find(tester, h, 'belém');
        final bar = tester.getRect(_bar);
        final area = h.canvasRect;
        expect(bar.width, closeTo(330, 0.5));
        expect(bar.height, closeTo(42, 0.5));
        expect(area.right - bar.right, closeTo(16, 0.5));
        expect(bar.top - area.top, closeTo(12, 0.5));
        final field = tester.getRect(_key('mind-map-find-field'));
        expect(field.height, closeTo(32, 0.5));
        expect(field.left - bar.left, closeTo(7, 0.5));
        for (final key in [
          'mind-map-find-previous',
          'mind-map-find-next',
          'mind-map-find-close',
        ]) {
          final r = tester.getRect(_key(key));
          expect(r.width, closeTo(24, 0.5), reason: key);
          expect(r.height, closeTo(24, 0.5), reason: key);
        }
        expect(
          bar.right - tester.getRect(_key('mind-map-find-close')).right,
          closeTo(7, 0.5),
        );
      },
      variant: _mac,
    );
  });
}
