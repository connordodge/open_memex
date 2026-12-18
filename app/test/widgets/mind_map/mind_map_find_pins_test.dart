// WI #376 (C6, Spec #349 R40-R42; design pack 376): contracts of the desktop
// Find bar that mind_map_find_test.dart's journeys leave open: the numpad
// Return keys, the disabled Previous and Next without a match (semantics,
// glyph colour, hover, no tap), the counter colours, the field's focus
// border, a query set outside the field, a second Find asking for the
// field again, the hint naming the outermost fold, and the top bar's Find
// button as one leaf button. Invented note text only.
import 'dart:ui' show SemanticsAction;

import 'package:flutter/gestures.dart';
import 'package:flutter/rendering.dart' show RenderParagraph, SemanticsNode;
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:open_memex_app/src/mind_map/mind_map_view_state.dart';
import 'package:open_memex_app/src/state/find_in_note_state.dart';
import 'package:open_memex_app/src/state/mind_map_find_state.dart';
import 'package:open_memex_app/src/state/settings.dart';
import 'package:open_memex_app/src/theme/colors.dart';
import 'package:shared_preferences/shared_preferences.dart';

import '../../support/font_fetch_hold.dart';
import '../../support/mind_map_keyboard_rig.dart';
import '../../support/mind_map_pump.dart';
import '../../support/token_store_fakes.dart';

final _mac = TargetPlatformVariant.only(TargetPlatform.macOS);

Finder _key(String key) => find.byKey(Key(key));

Finder get _field => find.descendant(
  of: _key('mind-map-find-field'),
  matching: find.byType(EditableText),
  matchRoot: true,
);

EditableText _editable(WidgetTester tester) =>
    tester.widget<EditableText>(_field);

String _counter(WidgetTester tester) => [
  for (final e
      in find
          .descendant(
            of: _key('mind-map-find-counter'),
            matching: find.byType(RichText),
            matchRoot: true,
          )
          .evaluate())
    (e.widget as RichText).text.toPlainText(),
].join().trim();

Future<void> _dispatch(MindMapHarness h, FindMenuAction action) async {
  h.read(findMenuActionsProvider.notifier).dispatch(action);
  await h.settle();
}

Future<void> _show(WidgetTester tester, MindMapHarness h, String query) async {
  await _dispatch(h, FindMenuAction.show);
  expect(_field, findsOneWidget, reason: 'the Find field shows');
  await tester.enterText(_field, query);
  await h.settle();
}

/// The look of a bar button's box: its fill and its glyph colour.
Color? _boxFill(WidgetTester tester, String key) =>
    (tester.widget<Container>(_key(key)).decoration! as BoxDecoration).color;

/// The colour of the glyph painted in the box [key] (a MindMapGlyph's
/// painter, which is private; its `color` field is read dynamically).
Color _glyphColor(WidgetTester tester, String key) {
  final paint = find.descendant(
    of: _key(key),
    matching: find.byType(CustomPaint),
  );
  final painter = tester.widget<CustomPaint>(paint).painter;
  return (painter! as dynamic).color as Color;
}

Color? _fieldBorder(WidgetTester tester) {
  final box = tester.widget<DecoratedBox>(
    find
        .descendant(
          of: _key('mind-map-find-field'),
          matching: find.byType(DecoratedBox),
        )
        .first,
  );
  return ((box.decoration as BoxDecoration).border! as Border).top.color;
}

Color _counterColor(WidgetTester tester) {
  final text = find.descendant(
    of: _key('mind-map-find-counter'),
    matching: find.byType(Text),
  );
  return tester.widget<Text>(text).style!.color!;
}

SemanticsNode _node(String label) =>
    find.semantics.byLabel(label).evaluate().single;

const _nestedBody =
    '- Eat & drink\n'
    '  - Graça market\n'
    '- See\n'
    '  - Miradouros\n'
    '    - Graça\n';

void main() {
  holdFontFetches();

  group('AC4 the numpad Return keys', () {
    testWidgets('numpad Return steps and shift numpad Return steps back', (
      tester,
    ) async {
      final h = await pumpMindMap(tester);
      await _show(tester, h, 'belém');
      expect(_counter(tester), '1 of 2');

      await tester.sendKeyEvent(LogicalKeyboardKey.numpadEnter);
      await h.settle();
      expect(_counter(tester), '2 of 2');

      await tester.sendKeyDownEvent(LogicalKeyboardKey.shiftLeft);
      await tester.sendKeyEvent(LogicalKeyboardKey.numpadEnter);
      await tester.sendKeyUpEvent(LogicalKeyboardKey.shiftLeft);
      await h.settle();
      expect(_counter(tester), '1 of 2');
    }, variant: _mac);
  });

  group('AC5 no match leaves the step buttons off', () {
    testWidgets(
      'with no match Previous and Next are disabled buttons and Close still works',
      (tester) async {
        final handle = tester.ensureSemantics();
        final h = await pumpMindMap(tester);
        await _show(tester, h, 'belém');
        for (final label in ['Previous match', 'Next match']) {
          expect(
            _node(label),
            isSemantics(isButton: true, isEnabled: true, hasTapAction: true),
            reason: '$label steps while there is a match',
          );
        }
        expect(_glyphColor(tester, 'mind-map-find-next'), OmColors.fg1);
        expect(_counterColor(tester), OmColors.fg1);

        await tester.enterText(_field, 'zzz');
        await h.settle();
        expect(_counter(tester), 'None');
        for (final label in ['Previous match', 'Next match']) {
          expect(
            _node(label),
            isSemantics(isButton: true, isEnabled: false, hasTapAction: false),
            reason: '$label is disabled with no match',
          );
        }
        expect(_glyphColor(tester, 'mind-map-find-next'), OmColors.fg3);
        expect(_glyphColor(tester, 'mind-map-find-previous'), OmColors.fg3);
        expect(_glyphColor(tester, 'mind-map-find-close'), OmColors.fg1);
        expect(
          _counterColor(tester),
          OmColors.fg2,
          reason: 'None is quieter than a count',
        );
        expect(_node('Close find'), isSemantics(isEnabled: true));

        await tester.tap(
          _key('mind-map-find-close'),
          kind: PointerDeviceKind.mouse,
        );
        await h.settle();
        expect(_key('mind-map-find-bar'), findsNothing);
        handle.dispose();
      },
      variant: _mac,
    );

    testWidgets('a button takes the hover fill only while it is enabled', (
      tester,
    ) async {
      final h = await pumpMindMap(tester);
      await _show(tester, h, 'belém');
      final mouse = await tester.createGesture(kind: PointerDeviceKind.mouse);
      await mouse.addPointer(location: Offset.zero);
      addTearDown(mouse.removePointer);

      expect(_boxFill(tester, 'mind-map-find-next'), isNull, reason: 'at rest');
      await mouse.moveTo(tester.getCenter(_key('mind-map-find-next')));
      await tester.pump();
      expect(_boxFill(tester, 'mind-map-find-next'), OmColors.surface4);
      expect(_boxFill(tester, 'mind-map-find-previous'), isNull);
      await mouse.moveTo(Offset.zero);
      await tester.pump();
      expect(
        _boxFill(tester, 'mind-map-find-next'),
        isNull,
        reason: 'the pointer left',
      );

      await tester.enterText(_field, 'zzz');
      await h.settle();
      await mouse.moveTo(tester.getCenter(_key('mind-map-find-next')));
      await tester.pump();
      expect(
        _boxFill(tester, 'mind-map-find-next'),
        isNull,
        reason: 'a disabled button does not light up',
      );
      await mouse.moveTo(tester.getCenter(_key('mind-map-find-close')));
      await tester.pump();
      expect(_boxFill(tester, 'mind-map-find-close'), OmColors.surface4);
    }, variant: _mac);
  });

  group('AC3 the field', () {
    testWidgets(
      'the field border is accentSoft while it has focus and line3 without',
      (tester) async {
        final h = await pumpMindMap(tester);
        await _dispatch(h, FindMenuAction.show);
        expect(_editable(tester).focusNode.hasFocus, isTrue);
        expect(_fieldBorder(tester), OmColors.accentSoft);

        _editable(tester).focusNode.unfocus();
        await h.settle();
        expect(_editable(tester).focusNode.hasFocus, isFalse);
        expect(_fieldBorder(tester), OmColors.line3);
      },
      variant: _mac,
    );

    testWidgets('a second show focuses the field again and selects its text', (
      tester,
    ) async {
      final h = await pumpMindMap(tester);
      await _show(tester, h, 'belém');
      _editable(tester).focusNode.unfocus();
      await h.settle();
      expect(_editable(tester).focusNode.hasFocus, isFalse);
      expect(_counter(tester), '1 of 2');

      await _dispatch(h, FindMenuAction.show);

      expect(_editable(tester).focusNode.hasFocus, isTrue);
      expect(_editable(tester).controller.text, 'belém');
      expect(
        _editable(tester).controller.selection,
        const TextSelection(baseOffset: 0, extentOffset: 5),
        reason: 'the query is selected, ready to type over',
      );
      expect(_counter(tester), '1 of 2', reason: 'no step, no new query');
    }, variant: _mac);

    testWidgets('a reopened bar shows the last query selected', (tester) async {
      final h = await pumpMindMap(tester);
      await _show(tester, h, 'belém');
      await tester.sendKeyEvent(LogicalKeyboardKey.escape);
      await h.settle();
      expect(_field, findsNothing);

      await _dispatch(h, FindMenuAction.show);

      expect(_editable(tester).controller.text, 'belém');
      expect(_editable(tester).controller.selection.isCollapsed, isFalse);
      expect(_counter(tester), '1 of 2');
    }, variant: _mac);

    testWidgets(
      'a query set outside the field shows in the field with the caret at its end',
      (tester) async {
        final h = await pumpMindMap(tester);
        await _dispatch(h, FindMenuAction.show);
        h
            .read(mindMapFindStateProvider(mindMapPumpId).notifier)
            .setQuery('tower');
        await h.settle();

        expect(_editable(tester).controller.text, 'tower');
        expect(
          _editable(tester).controller.selection,
          const TextSelection.collapsed(offset: 5),
        );
        expect(_counter(tester), '1 of 1');
      },
      variant: _mac,
    );

    testWidgets('typing keeps the caret where the person typed it', (
      tester,
    ) async {
      final h = await pumpMindMap(tester);
      await _show(tester, h, 'belém');
      _editable(tester).controller.value = const TextEditingValue(
        text: 'belém',
        selection: TextSelection.collapsed(offset: 2),
      );
      await tester.pump();
      tester.testTextInput.updateEditingValue(
        const TextEditingValue(
          text: 'bexlém',
          selection: TextSelection.collapsed(offset: 3),
        ),
      );
      await h.settle();

      expect(_editable(tester).controller.text, 'bexlém');
      expect(
        _editable(tester).controller.selection.baseOffset,
        3,
        reason: 'the query echo does not move the caret to the end',
      );
    }, variant: _mac);
  });

  group('AC7 the hint', () {
    testWidgets(
      'the hint names the outermost fold when two nested folds opened',
      (tester) async {
        final h = await pumpMindMap(
          tester,
          body: _nestedBody,
          viewState: MindMapViewState(
            collapsed: const [
              ['See', 'Miradouros'],
              ['See'],
            ],
          ),
        );
        await _show(tester, h, 'graça');
        expect(_counter(tester), '1 of 2');
        await tester.sendKeyEvent(LogicalKeyboardKey.enter);
        await h.settle();
        expect(_counter(tester), '2 of 2');
        expect(h.node('1.0.0'), findsOneWidget, reason: 'both folds opened');

        expect(
          h.textUnder(_key('mind-map-find-hint')),
          'See open for find · folds again on close'.replaceAll(' ', ''),
        );
      },
      variant: _mac,
    );

    // The hint's bottom: 12 above #360's key-hint strip while it shows,
    // else 16 above the status bar (pack 376). The vault's write access and
    // the strip's stored flag decide whether the strip shows.
    Future<MindMapHarness> pumpFolded(
      WidgetTester tester, {
      bool canWrite = true,
      bool stripHidden = false,
    }) async {
      SharedPreferences.setMockInitialValues({
        if (stripHidden) 'memex.mind_map_key_hints_hidden': true,
      });
      final settings = await loadSettingsKeepingPickedBinary();
      final h = await pumpMindMap(
        tester,
        body: _nestedBody,
        canWrite: canWrite,
        viewState: MindMapViewState(
          collapsed: const [
            ['See'],
          ],
        ),
        overrides: [settingsProvider.overrideWith((_) => settings)],
      );
      await _show(tester, h, 'graça');
      expect(_counter(tester), '1 of 2');
      await tester.sendKeyEvent(LogicalKeyboardKey.enter);
      await h.settle();
      expect(_key('mind-map-find-hint'), findsOneWidget);
      return h;
    }

    testWidgets('the hint sits 12 above the key hint strip while it shows', (
      tester,
    ) async {
      final h = await pumpFolded(tester);

      expect(h.keyHints, findsOneWidget);
      final hint = tester.getRect(_key('mind-map-find-hint'));
      final strip = tester.getRect(h.keyHints);
      expect(hint.bottom, closeTo(strip.top - 12, 1));
      expect(hint.left, closeTo(h.canvasRect.left + 16, 1));
    }, variant: _mac);

    testWidgets(
      'the hint sits 16 above the status bar once the strip is hidden',
      (tester) async {
        final h = await pumpFolded(tester, stripHidden: true);

        expect(h.keyHints, findsNothing);
        final hint = tester.getRect(_key('mind-map-find-hint'));
        expect(hint.bottom, closeTo(tester.getRect(h.statusBar).top - 16, 1));
        expect(hint.left, closeTo(h.canvasRect.left + 16, 1));
      },
      variant: _mac,
    );

    testWidgets(
      'the hint sits 16 above the status bar in a vault that cannot be written',
      (tester) async {
        final h = await pumpFolded(tester, canWrite: false);

        expect(h.keyHints, findsNothing);
        final hint = tester.getRect(_key('mind-map-find-hint'));
        expect(hint.bottom, closeTo(tester.getRect(h.statusBar).top - 16, 1));
      },
      variant: _mac,
    );
  });

  group('AC4 the counter shows the whole count', () {
    // Twelve matches: `12 of 12` is 8 characters, more than the pack's 42 px
    // slot holds at 11.5 px Mono.
    final body = [for (var i = 1; i <= 12; i++) '- Tram $i\n'].join();

    /// Pumps [body], types `tram` and steps back to the last match.
    Future<MindMapHarness> pumpTwelve(
      WidgetTester tester, {
      bool workspace = true,
    }) async {
      final h = await pumpMindMap(tester, body: body, workspace: workspace);
      await _show(tester, h, 'tram');
      expect(_counter(tester), '1 of 12');
      await _dispatch(h, FindMenuAction.previous);
      expect(_counter(tester), '12 of 12', reason: 'wraps to the last');
      return h;
    }

    void expectWhole(WidgetTester tester) {
      final box = tester.getRect(_key('mind-map-find-counter'));
      final text = tester.getRect(
        find.descendant(
          of: _key('mind-map-find-counter'),
          matching: find.byType(Text),
        ),
      );
      final bar = tester.getRect(_key('mind-map-find-bar'));
      // A paragraph in a box narrower than its text reports the box's width
      // and clips the glyphs, so the rects above cannot tell: the paragraph
      // must be laid out at its own intrinsic width (a clipped count fails).
      final paragraph = tester.renderObject<RenderParagraph>(
        find.descendant(
          of: _key('mind-map-find-counter'),
          matching: find.byType(RichText),
        ),
      );
      expect(
        paragraph.size.width,
        greaterThanOrEqualTo(paragraph.getMaxIntrinsicWidth(double.infinity)),
        reason: 'the count is laid out whole, not clipped by its box',
      );
      expect(text.left, greaterThanOrEqualTo(box.left - 0.5));
      expect(text.right, lessThanOrEqualTo(box.right + 0.5), reason: 'whole');
      expect(box.right, lessThanOrEqualTo(bar.right));
      expect(bar.width, closeTo(330, 0.5), reason: 'the bar keeps its size');
      expect(bar.height, closeTo(42, 0.5));
      // The buttons keep their 24 px boxes and the field keeps room.
      expect(tester.getSize(_key('mind-map-find-next')), const Size(24, 24));
      expect(
        tester.getRect(_key('mind-map-find-field')).right,
        lessThanOrEqualTo(box.left),
      );
      expect(
        tester.getSize(_key('mind-map-find-field')).width,
        greaterThan(40),
      );
    }

    testWidgets(
      'a count of two digits shows in full and the field keeps its width',
      (tester) async {
        await pumpTwelve(tester);

        expect(_counter(tester), '12 of 12');
        expectWhole(tester);
        expect(
          tester.getSize(_key('mind-map-find-field')).width,
          closeTo(170.59, 0.5),
          reason: 'the pack\'s field width while the whole count fits',
        );
      },
      variant: _mac,
    );

    for (final (scale, name) in [
      (1.5, 'at text scale 1.5 the counter stays whole inside the bar'),
      (3.0, 'at text scale 3 the counter stays whole inside the bar'),
    ]) {
      testWidgets(name, (tester) async {
        addTearDown(tester.platformDispatcher.clearTextScaleFactorTestValue);
        tester.platformDispatcher.textScaleFactorTestValue = scale;
        // The Map view alone: the workspace's own chrome overflows at a
        // large text scale, which is not this bar's.
        await pumpTwelve(tester, workspace: false);

        expect(_counter(tester), '12 of 12');
        expectWhole(tester);
        // The counter never grows past its cap; past it the text scales.
        expect(
          tester.getSize(_key('mind-map-find-counter')).width,
          lessThanOrEqualTo(124.5),
        );
      }, variant: _mac);
    }
  });

  group('AC12 the top bar Find button', () {
    testWidgets('the top bar Find button is one leaf button with its label', (
      tester,
    ) async {
      final handle = tester.ensureSemantics();
      await pumpMindMap(tester);

      final nodes = find.semantics.byLabel('Find in map').evaluate().toList();
      final button = nodes.where(
        (n) =>
            n.childrenCount == 0 &&
            n.getSemanticsData().hasAction(SemanticsAction.tap),
      );
      expect(button, hasLength(1), reason: 'one leaf node with a tap action');
      expect(button.single, isSemantics(isButton: true));
      handle.dispose();
    }, variant: _mac);
  });
}
