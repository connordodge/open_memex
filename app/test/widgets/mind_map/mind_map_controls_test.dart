// WI #359 (A5, Spec #349 R89, R52; pack 359): the Map view's controls are
// reachable and usable without a pointer (Tab to the control, Enter or
// Space runs it, a keyboard focus shows the accent ring).
// Invented note text only.
import 'package:flutter/gestures.dart';
import 'package:flutter/rendering.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:open_memex_app/src/mind_map/mind_map_edits.dart';
import 'package:open_memex_app/src/state/mind_map_view_providers.dart';
import 'package:open_memex_app/src/state/tabs_state.dart';
import 'package:open_memex_app/src/state/vault_state.dart';
import 'package:open_memex_app/src/theme/colors.dart';
import 'package:open_memex_app/src/widgets/note_editor.dart';

import '../../support/editor_mind_map_rig.dart';
import '../../support/font_fetch_hold.dart';
import '../../support/mind_map_pump.dart';

const _layoutButton = Key('mind-map-layout-button');
const _undo = Key('mind-map-undo');
const _zoomIn = Key('mind-map-zoom-in');
const _fit = Key('mind-map-fit');

/// A list, then one paragraph (the Text badge shows).
const _withParagraph =
    '- Getting there\n'
    '- See\n'
    '\n'
    'Packing list is in the shared doc.\n';

String _bodyWith(String name) => '- Getting there\n- $name\n- See\n';

/// Whether keyboard focus is inside the widget [target] shows.
bool _focusIn(Finder target) {
  final focus = FocusManager.instance.primaryFocus?.context;
  if (focus == null) return false;
  final elements = target.evaluate().toSet();
  if (elements.contains(focus)) return true;
  var found = false;
  focus.visitAncestorElements((e) {
    found = elements.contains(e);
    return !found;
  });
  return found;
}

/// Presses Tab until keyboard focus is inside [target] (Tab wraps around,
/// so one lap is enough).
Future<void> _tabTo(WidgetTester tester, Finder target) async {
  for (var i = 0; i < 80; i++) {
    if (_focusIn(target)) return;
    await tester.sendKeyEvent(LogicalKeyboardKey.tab);
    await tester.pump();
  }
  throw TestFailure('Tab never reached $target');
}

/// The accent focus ring drawn over [control].
Finder _ring(Finder control) => find.descendant(
  of: control,
  matching: find.byWidgetPredicate((w) {
    if (w is! DecoratedBox || w.position != DecorationPosition.foreground) {
      return false;
    }
    final d = w.decoration;
    return d is BoxDecoration && d.border?.top.color == OmColors.accent;
  }),
);

/// What a screen reader's double tap does: the tap action of the semantics
/// node [target] shows (no pointer event).
void _readerTap(WidgetTester tester, Finder target) {
  final node = tester.getSemantics(target);
  expect(
    node.getSemanticsData().hasAction(SemanticsAction.tap),
    isTrue,
    reason: '$target has no tap action',
  );
  node.owner!.performAction(node.id, SemanticsAction.tap);
}

void main() {
  holdFontFetches();

  /// A save conflict on the node named [name] (A5's banner), as the status
  /// tests make one: another device adds a note line there, this one adds
  /// a different one.
  Future<MindMapHarness> conflicted(
    WidgetTester tester, {
    required String name,
    Size surfaceSize = const Size(1440, 871),
  }) async {
    final body = _bodyWith(name);
    final h = await pumpMindMap(tester, body: body, surfaceSize: surfaceSize);
    final at = '- $name\n';
    wi366ForeignWrite(
      h.db,
      mindMapPumpId,
      version: 4,
      body: body.replaceFirst(at, '$at  Try the bifanas too.\n'),
    );
    h.editor.onContentChanged(
      body.replaceFirst(at, '$at  Book a table for Friday.\n'),
    );
    await h.fireDebounce();
    await h.settle();
    expect(h.editorState.status, SaveStatus.conflict);
    return h;
  }

  group('keyboard (R89)', () {
    // A desktop shows the focus ring whenever a control is focused by key.
    setUp(() {
      FocusManager.instance.highlightStrategy =
          FocusHighlightStrategy.alwaysTraditional;
    });
    tearDown(() {
      FocusManager.instance.highlightStrategy =
          FocusHighlightStrategy.automatic;
    });

    testWidgets(
      'Tab reaches the Layout menu and the cluster and Enter or Space runs each',
      (tester) async {
        final h = await pumpMindMap(tester);
        expect(h.view, findsOneWidget);
        h.map.run(const ToggleFold([3]));
        await h.settle();
        expect(h.node('3.0'), findsNothing);
        await h.tapEmpty();
        final fitZoom = h.viewport!.zoom;

        await _tabTo(tester, h.byKey('mind-map-layout-button'));
        expect(_ring(h.byKey('mind-map-layout-button')), findsOneWidget);
        await tester.sendKeyEvent(LogicalKeyboardKey.enter);
        await h.settle();
        expect(h.byKey('mind-map-layout-right'), findsOneWidget);
        await tester.sendKeyEvent(LogicalKeyboardKey.escape);
        await h.settle();
        expect(h.byKey('mind-map-layout-right'), findsNothing);

        await _tabTo(tester, h.byKey('mind-map-zoom-in'));
        expect(_ring(h.byKey('mind-map-zoom-in')), findsOneWidget);
        expect(_ring(h.byKey('mind-map-layout-button')), findsNothing);
        await tester.sendKeyEvent(LogicalKeyboardKey.enter);
        await h.settle();
        expect(h.viewport!.zoom, closeTo(fitZoom * 1.25, 1e-9));
        expect(
          h.textUnder(h.byKey('mind-map-zoom-label')),
          '${(fitZoom * 125).round()}%',
        );

        await _tabTo(tester, h.byKey('mind-map-fit'));
        await tester.sendKeyEvent(LogicalKeyboardKey.space);
        await h.settle();
        expect(h.viewport!.zoom, closeTo(fitZoom, 1e-9));

        await _tabTo(tester, h.byKey('mind-map-zoom-out'));
        await tester.sendKeyEvent(LogicalKeyboardKey.numpadEnter);
        await h.settle();
        expect(h.viewport!.zoom, closeTo(fitZoom / 1.25, 1e-9));

        await _tabTo(tester, h.byKey('mind-map-undo'));
        expect(h.ms.canUndo, isTrue);
        await tester.sendKeyEvent(LogicalKeyboardKey.enter);
        await h.settle();
        expect(h.node('3.0'), findsOneWidget, reason: 'Undo unfolded Sights');
        expect(h.ms.canUndo, isFalse);
      },
    );

    testWidgets(
      'a disabled control is not reached by Tab and a keyboard focus shows the ring until it moves on',
      (tester) async {
        final h = await pumpMindMap(tester);
        expect(h.view, findsOneWidget);
        await h.tapEmpty();
        expect(h.ms.canUndo, isFalse);
        expect(_ring(h.byKey('mind-map-zoom-in')), findsNothing);
        final reached = <Key>[];
        for (var i = 0; i < 40; i++) {
          await tester.sendKeyEvent(LogicalKeyboardKey.tab);
          await tester.pump();
          for (final key in [_undo, _zoomIn, _fit, _layoutButton]) {
            if (_focusIn(find.byKey(key)) && !reached.contains(key)) {
              reached.add(key);
            }
          }
        }
        expect(reached, containsAll([_zoomIn, _fit, _layoutButton]));
        expect(reached, isNot(contains(_undo)), reason: 'Undo is disabled');

        // The ring follows the focus.
        await _tabTo(tester, h.byKey('mind-map-zoom-in'));
        expect(_ring(h.byKey('mind-map-zoom-in')), findsOneWidget);
        await _tabTo(tester, h.byKey('mind-map-fit'));
        expect(_ring(h.byKey('mind-map-fit')), findsOneWidget);
        expect(_ring(h.byKey('mind-map-zoom-in')), findsNothing);
      },
    );

    testWidgets('a click runs a control without showing the ring', (
      tester,
    ) async {
      final h = await pumpMindMap(tester);
      expect(h.view, findsOneWidget);
      final fitZoom = h.viewport!.zoom;
      await tester.tap(
        h.byKey('mind-map-zoom-in'),
        kind: PointerDeviceKind.mouse,
      );
      await h.settle();
      expect(h.viewport!.zoom, closeTo(fitZoom * 1.25, 1e-9));
      expect(_ring(h.byKey('mind-map-zoom-in')), findsNothing);
      expect(_ring(h.byKey('mind-map-layout-button')), findsNothing);
    });

    testWidgets(
      'an enabled control shows the click cursor and a disabled one does not',
      (tester) async {
        final h = await pumpMindMap(tester);
        expect(h.view, findsOneWidget);
        expect(h.ms.canUndo, isFalse);
        final mouse = await tester.createGesture(kind: PointerDeviceKind.mouse);
        await mouse.addPointer(location: h.emptyPoint());
        addTearDown(mouse.removePointer);
        // The first mouse gesture of a test is device 1.
        MouseCursor cursor() =>
            RendererBinding.instance.mouseTracker.debugDeviceActiveCursor(1)!;

        for (final key in [
          'mind-map-zoom-in',
          'mind-map-fit',
          'mind-map-layout-button',
          'mind-map-mode-text',
        ]) {
          await mouse.moveTo(tester.getCenter(h.byKey(key)));
          await tester.pump();
          expect(cursor(), SystemMouseCursors.click, reason: key);
        }
        await mouse.moveTo(tester.getCenter(h.byKey('mind-map-undo')));
        await tester.pump();
        expect(
          cursor(),
          isNot(SystemMouseCursors.click),
          reason: 'Undo is disabled',
        );
      },
    );

    testWidgets(
      'Tab and Space on the Text segment and on the toolbar Map segment switch the view',
      (tester) async {
        final h = await pumpMindMap(tester);
        const tab = NoteTab(mindMapPumpId);
        expect(h.view, findsOneWidget);
        await h.tapEmpty();
        await _tabTo(tester, h.byKey('mind-map-mode-text'));
        expect(_ring(h.byKey('mind-map-mode-text')), findsOneWidget);
        await tester.sendKeyEvent(LogicalKeyboardKey.space);
        await h.settle();
        expect(h.modeOf(tab), MindMapViewMode.text);
        expect(find.byType(NoteEditor), findsOneWidget);

        await _tabTo(tester, h.byKey('mind-map-mode-map'));
        await tester.sendKeyEvent(LogicalKeyboardKey.enter);
        await h.settle();
        expect(h.modeOf(tab), MindMapViewMode.map);
        expect(h.view, findsOneWidget);
        expect(h.loadsOf(mindMapPumpId), 1);
      },
    );

    testWidgets(
      'Tab and Enter on the Text badge switch to Text view and reveal the paragraph',
      (tester) async {
        final h = await pumpMindMap(tester, body: _withParagraph);
        expect(h.byKey('mind-map-text-badge'), findsOneWidget);
        await h.tapEmpty();
        await _tabTo(tester, h.byKey('mind-map-text-badge'));
        await tester.sendKeyEvent(LogicalKeyboardKey.enter);
        await h.settle();
        expect(h.modeOf(const NoteTab(mindMapPumpId)), MindMapViewMode.text);
        expect(h.reveal.requests, hasLength(1));
      },
    );

    testWidgets(
      'a screen reader tap runs the Map and Text segments in both views',
      (tester) async {
        final semantics = tester.ensureSemantics();
        final h = await pumpMindMap(tester);
        const tab = NoteTab(mindMapPumpId);
        expect(h.view, findsOneWidget);
        final text = h.byKey('mind-map-mode-text');
        expect(
          tester.getSemantics(text),
          isSemantics(
            isButton: true,
            hasTapAction: true,
            hasSelectedState: true,
            isSelected: false,
          ),
          reason: 'the Text segment of the map top bar',
        );
        _readerTap(tester, text);
        await h.settle();
        expect(h.modeOf(tab), MindMapViewMode.text);

        final map = h.byKey('mind-map-mode-map');
        expect(
          tester.getSemantics(map),
          isSemantics(
            isButton: true,
            hasTapAction: true,
            hasSelectedState: true,
            isSelected: false,
          ),
          reason: 'the Map segment of the Text view toolbar',
        );
        _readerTap(tester, map);
        await h.settle();
        expect(h.modeOf(tab), MindMapViewMode.map);
        expect(h.view, findsOneWidget);
        semantics.dispose();
      },
    );

    testWidgets('a screen reader tap runs the Text badge', (tester) async {
      final semantics = tester.ensureSemantics();
      final h = await pumpMindMap(tester, body: _withParagraph);
      final badge = h.byKey('mind-map-text-badge');
      expect(badge, findsOneWidget);
      expect(
        tester.getSemantics(badge),
        isSemantics(
          label: 'Text outside the list',
          isButton: true,
          hasTapAction: true,
        ),
      );
      _readerTap(tester, badge);
      await h.settle();
      expect(h.modeOf(const NoteTab(mindMapPumpId)), MindMapViewMode.text);
      expect(h.reveal.requests, hasLength(1));
      semantics.dispose();
    });

    testWidgets('a screen reader tap runs the conflict banner buttons', (
      tester,
    ) async {
      final semantics = tester.ensureSemantics();
      final h = await conflicted(tester, name: 'Eat & drink');
      final resolve = h.byKey('mind-map-conflict-resolve');
      final reload = h.byKey('mind-map-conflict-reload');
      for (final button in [resolve, reload]) {
        expect(
          tester.getSemantics(button),
          isSemantics(isButton: true, hasTapAction: true),
        );
      }
      _readerTap(tester, resolve);
      await h.settle();
      expect(h.modeOf(const NoteTab(mindMapPumpId)), MindMapViewMode.text);
      expect(h.reveal.requests, hasLength(1));
      expect(h.editor.reloads, 0);

      await h.shortcut(1);
      expect(h.byKey('mind-map-conflict-banner'), findsOneWidget);
      _readerTap(tester, h.byKey('mind-map-conflict-reload'));
      await h.settle();
      expect(h.editor.reloads, 1);
      expect(h.byKey('mind-map-conflict-banner'), findsNothing);
      semantics.dispose();
    });

    testWidgets(
      'Tab and Enter on the conflict banner buttons resolve and reload',
      (tester) async {
        final h = await conflicted(tester, name: 'Eat & drink');
        expect(h.byKey('mind-map-conflict-banner'), findsOneWidget);
        await h.tapEmpty();
        await _tabTo(tester, h.byKey('mind-map-conflict-resolve'));
        expect(_ring(h.byKey('mind-map-conflict-resolve')), findsOneWidget);
        await tester.sendKeyEvent(LogicalKeyboardKey.space);
        await h.settle();
        expect(h.modeOf(const NoteTab(mindMapPumpId)), MindMapViewMode.text);
        expect(h.reveal.requests, hasLength(1));
        expect(h.editor.reloads, 0);

        await h.shortcut(1);
        expect(h.byKey('mind-map-conflict-banner'), findsOneWidget);
        await h.tapEmpty();
        await _tabTo(tester, h.byKey('mind-map-conflict-reload'));
        await tester.sendKeyEvent(LogicalKeyboardKey.enter);
        await h.settle();
        expect(h.editor.reloads, 1);
        expect(h.byKey('mind-map-conflict-banner'), findsNothing);
      },
    );
  });
}
