// WI #359 (A5, Spec #349 R91, R52; pack 359): the Map view's controls keep
// their labels whole at larger text scales and in narrow windows: the
// board's sizes are minimums that grow with the text, never fixed boxes.
//
// This file does not call holdFontFetches(): the bundled fonts
// (`flutter_test_config.dart` preloads them) give the real text widths,
// which the test font would not. The host fills the window (`workspace:
// false`). Invented note text only.
import 'package:flutter/rendering.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:open_memex_app/src/state/vault_state.dart';

import '../../support/editor_mind_map_rig.dart';
import '../../support/mind_map_pump.dart';

/// A node name long enough to wrap in a narrow window.
const _longName =
    'Eat and drink: a long evening of small plates across the tascas of '
    'Alfama, Mouraria and the riverside kiosks';

/// The paragraph that shows [text] under [under].
RenderParagraph _paragraph(WidgetTester tester, Finder under, String text) =>
    tester.renderObject<RenderParagraph>(
      find.descendant(of: under, matching: find.textContaining(text)),
    );

/// Every text under [under] fits its box: no ellipsis, no clipped line.
void _expectWhole(WidgetTester tester, Finder under, String reason) {
  final texts = find.descendant(of: under, matching: find.byType(RichText));
  expect(texts, findsWidgets, reason: reason);
  for (final e in texts.evaluate()) {
    final paragraph = e.renderObject! as RenderParagraph;
    expect(paragraph.didExceedMaxLines, isFalse, reason: reason);
  }
}

void main() {
  void scaleText(WidgetTester tester, double scale) {
    tester.platformDispatcher.textScaleFactorTestValue = scale;
    addTearDown(tester.platformDispatcher.clearTextScaleFactorTestValue);
  }

  /// A save conflict on the node named [name]: another device adds a note
  /// line there, this one adds a different one.
  Future<MindMapHarness> conflicted(
    WidgetTester tester, {
    required String name,
    Size surfaceSize = const Size(1440, 871),
  }) async {
    final body = '- Getting there\n- $name\n- See\n';
    final h = await pumpMindMap(
      tester,
      body: body,
      workspace: false,
      realFonts: true,
      surfaceSize: surfaceSize,
    );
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

  testWidgets(
    'at normal text the top bar and the cluster are the board sizes',
    (tester) async {
      final h = await pumpMindMap(tester, workspace: false, realFonts: true);
      expect(h.view, findsOneWidget);
      expect(
        tester.getSize(h.byKey('mind-map-top-bar')).height,
        closeTo(44, 0.5),
      );
      expect(
        tester.getSize(h.byKey('mind-map-mode-toggle')).height,
        closeTo(26, 0.5),
      );
      final segment = tester.getSize(h.byKey('mind-map-mode-text'));
      expect(segment.width, closeTo(60.7, 0.5));
      expect(segment.height, closeTo(20, 0.5));
      expect(
        tester.getSize(h.byKey('mind-map-undo')).width,
        closeTo(93.94, 0.5),
      );
      expect(tester.getSize(h.byKey('mind-map-undo')).height, closeTo(34, 0.5));
      expect(
        tester.getSize(h.byKey('mind-map-zoom-label')).width,
        greaterThan(0),
      );
    },
  );

  testWidgets(
    'at 1.5 times text the top bar and the cluster keep their labels whole and grow past the board sizes',
    (tester) async {
      scaleText(tester, 1.5);
      final h = await pumpMindMap(tester, workspace: false, realFonts: true);
      expect(h.view, findsOneWidget);
      expect(tester.takeException(), isNull, reason: 'no overflow');
      expect(h.textUnder(h.byKey('mind-map-mode-map')), 'Map⌘1');
      expect(h.textUnder(h.byKey('mind-map-mode-text')), 'Text⌘2');
      expect(h.textUnder(h.byKey('mind-map-layout-button')), 'Layout·Balanced');
      expect(h.textUnder(h.byKey('mind-map-undo')), 'Undo⌘Z');

      final segment = tester.getSize(h.byKey('mind-map-mode-text'));
      expect(segment.width, greaterThan(60.7 + 6));
      expect(segment.height, greaterThan(20 + 2));
      expect(
        tester.getSize(h.byKey('mind-map-mode-toggle')).height,
        greaterThan(segment.height),
        reason: 'the toggle holds its segments',
      );
      expect(
        tester.getSize(h.byKey('mind-map-top-bar')).height,
        greaterThanOrEqualTo(44),
      );
      expect(
        tester.getSize(h.byKey('mind-map-undo')).width,
        greaterThan(93.94 + 12),
      );
      expect(
        tester.getSize(h.byKey('mind-map-undo')).height,
        greaterThanOrEqualTo(34),
      );
      for (final key in [
        'mind-map-top-bar',
        'mind-map-undo',
        'mind-map-zoom-label',
      ]) {
        _expectWhole(tester, h.byKey(key), key);
      }
    },
  );

  testWidgets(
    'at 1.5 times text the conflict banner shows both lines and both buttons whole',
    (tester) async {
      scaleText(tester, 1.5);
      final h = await conflicted(tester, name: 'Eat & drink');
      expect(h.view, findsOneWidget);
      expect(tester.takeException(), isNull, reason: 'no overflow');
      final banner = h.byKey('mind-map-conflict-banner');
      expect(banner, findsOneWidget);
      expect(tester.getSize(banner).height, greaterThan(96.13));
      expect(
        _paragraph(
          tester,
          banner,
          'Not saved: “Eat & drink” changed on another device',
        ).didExceedMaxLines,
        isFalse,
      );
      expect(
        _paragraph(
          tester,
          banner,
          'Your change is kept here until you choose.',
        ).didExceedMaxLines,
        isFalse,
      );
      for (final key in [
        'mind-map-conflict-resolve',
        'mind-map-conflict-reload',
      ]) {
        final button = h.byKey(key);
        final size = tester.getSize(button);
        expect(size.height, greaterThanOrEqualTo(28), reason: key);
        final label = tester.renderObject<RenderParagraph>(
          find.descendant(of: button, matching: find.byType(RichText)),
        );
        expect(label.didExceedMaxLines, isFalse, reason: key);
        expect(size.width, greaterThanOrEqualTo(label.size.width + 20));
      }
      expect(tester.getRect(banner).bottom, lessThanOrEqualTo(871));
    },
  );

  testWidgets(
    'a long node name wraps in the conflict banner in a narrow window',
    (tester) async {
      final h = await conflicted(
        tester,
        name: _longName,
        surfaceSize: const Size(560, 700),
      );
      expect(h.view, findsOneWidget);
      expect(tester.takeException(), isNull, reason: 'no overflow');
      final banner = h.byKey('mind-map-conflict-banner');
      expect(banner, findsOneWidget);
      final name = _paragraph(tester, banner, 'Not saved:');
      expect(name.didExceedMaxLines, isFalse, reason: 'the name is whole');
      expect(
        h.shows(
          'Not saved: “$_longName” changed on another device',
          under: banner,
        ),
        isTrue,
      );
      final lines = name.getBoxesForSelection(
        TextSelection(
          baseOffset: 0,
          extentOffset: name.text.toPlainText().length,
        ),
      );
      expect(
        lines.map((b) => b.top.round()).toSet().length,
        greaterThan(1),
        reason: 'the line wrapped',
      );
      final kept = _paragraph(tester, banner, 'Your change is kept here');
      expect(kept.didExceedMaxLines, isFalse);
      expect(h.shows('Resolve in Text view', under: banner), isTrue);
      expect(h.shows('Reload', under: banner), isTrue);
      expect(tester.getRect(banner).right, lessThanOrEqualTo(560));
    },
  );
}
