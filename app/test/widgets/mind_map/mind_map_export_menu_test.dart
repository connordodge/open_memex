// WI #377 (C7, Spec #349 R56-R59, TD11; boards D3-20, D3-21; pack 377): the
// desktop Export button and menu on #359's top bar, and what each outcome
// shows.
//
// The Export button (Key `mind-map-export-button`) opens a menu (Key
// `mind-map-export-menu`) with `Export as PNG…` (`mind-map-export-png`) and
// `Export as PDF…` (`mind-map-export-pdf`). Choosing one runs
// `exportMindMap`: the composed bytes go to `mapExportSinkProvider` (a
// recording fake here, never a real save panel). Exported shows `Exported
// <file name>` with `Show in Finder` (the fake file revealer); cancelled
// shows nothing; failed shows `Couldn’t export “<file name>”: <reason>`.
// While an export of the map runs, another request is ignored.
//
// The export composes from the controller's document and saved view state:
// not the viewport, the selection or the edit session.
//
// `Picture.toImage` needs real async: [_until] alternates `runAsync` with a
// frame until the export reaches the sink.
import 'dart:async';
import 'dart:io';
import 'dart:ui';

import 'package:flutter/rendering.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:open_memex_app/src/mind_map/mind_map_edits.dart';
import 'package:open_memex_app/src/mind_map/mind_map_find.dart' show revealFor;
import 'package:open_memex_app/src/mind_map/mind_map_export.dart';
import 'package:open_memex_app/src/mind_map/mind_map_layout.dart';
import 'package:open_memex_app/src/mind_map/mind_map_paint.dart';
import 'package:open_memex_app/src/mind_map/mind_map_view_state.dart';
import 'package:open_memex_app/src/state/file_revealer.dart';
import 'package:open_memex_app/src/state/find_in_note_state.dart';
import 'package:open_memex_app/src/state/mind_map_export.dart';
import 'package:open_memex_app/src/state/mind_map_export_sink.dart';
import 'package:open_memex_app/src/state/mind_map_view_providers.dart';
import 'package:open_memex_app/src/theme/colors.dart';

import '../../support/fake_file_revealer.dart';
import '../../support/font_fetch_hold.dart';
import '../../support/mind_map_pump.dart';
import '../../support/wi377_export_fakes.dart';

const _button = Key('mind-map-export-button');
const _menu = Key('mind-map-export-menu');
const _png = Key('mind-map-export-png');
const _pdf = Key('mind-map-export-pdf');

/// Graça market sits outside the folded Miradouros; Graça inside it (the
/// fold #376's find tests use). The second `graça` match is the folded one.
const _findFoldBody =
    '- Eat & drink\n'
    '  - Graça market\n'
    '- See\n'
    '  - Miradouros\n'
    '    - Graça\n'
    '    - Senhora do Monte\n';

final _findFoldState = MindMapViewState(
  collapsed: const [
    ['See', 'Miradouros'],
  ],
);

class _Rig {
  _Rig(this.h, this.sink, this.revealer);

  final MindMapHarness h;
  final Wi377FakeSink sink;
  final FakeFileRevealer revealer;

  WidgetTester get tester => h.tester;
}

Future<_Rig> _pump(
  WidgetTester tester, {
  String title = lisbonTitle,
  String? body,
  MindMapViewState? viewState,
}) async {
  final sink = Wi377FakeSink();
  final revealer = FakeFileRevealer();
  final h = await pumpMindMap(
    tester,
    title: title,
    body: body,
    viewState: viewState,
    overrides: [
      mapExportSinkProvider.overrideWithValue(sink),
      fileRevealerProvider.overrideWithValue(revealer),
    ],
  );
  return _Rig(h, sink, revealer);
}

/// Alternates real async with a frame until [done] (bounded).
Future<void> _until(
  WidgetTester tester,
  bool Function() done, {
  int max = 400,
}) async {
  for (var i = 0; i < max && !done(); i++) {
    await tester.runAsync(
      () => Future<void>.delayed(const Duration(milliseconds: 5)),
    );
    await tester.pump();
  }
}

/// Lets the export reach the sink and its outcome land: until the sink has
/// answered [answers] times, then a few more turns and the snackbar's
/// entrance.
Future<void> _finish(_Rig r, {int answers = 1}) async {
  await _until(r.tester, () => r.sink.answered >= answers);
  for (var i = 0; i < 6; i++) {
    await r.tester.runAsync(
      () => Future<void>.delayed(const Duration(milliseconds: 5)),
    );
    await r.tester.pump();
  }
  await r.tester.pump(const Duration(milliseconds: 750));
}

Future<void> _openMenu(_Rig r) async {
  expect(find.byKey(_button), findsOneWidget, reason: 'the Export button');
  await r.tester.tap(find.byKey(_button), kind: PointerDeviceKind.mouse);
  await r.h.settle();
  expect(find.byKey(_menu), findsOneWidget, reason: 'the Export menu');
}

Future<void> _choose(_Rig r, Key row) async {
  await _openMenu(r);
  await r.tester.tap(find.byKey(row), kind: PointerDeviceKind.mouse);
  await r.tester.pump();
}

/// The PNG size TD11 gives the map the controller holds now, laid out as
/// the desktop view lays it out.
(int, int) _expectedPixels(MindMapHarness h) {
  final ms = h.ms;
  final b = layoutMindMap(
    ms.doc,
    ms.viewState.forDocument(ms.doc),
    MindMapMetrics.desktop,
    mindMapTextMeasurer(MindMapMetrics.desktop),
  ).bounds;
  return wi377PixelSize(Size(b.width + 96, b.height + 96));
}

void _expectPixels((int, int) got, (int, int) want) {
  expect(got.$1, closeTo(want.$1, 1), reason: 'width $got vs $want');
  expect(got.$2, closeTo(want.$2, 1), reason: 'height $got vs $want');
}

/// The export of the controller's map composed directly, with nothing
/// selected or edited and no viewport (the reference bytes).
Future<Uint8List> _reference(_Rig r) async {
  final ms = r.h.ms;
  final out = await r.tester.runAsync(
    () => composeMindMapPng(doc: ms.doc, viewState: ms.viewState),
  );
  return out!.bytes;
}

void main() {
  holdFontFetches();

  group('the Export menu (AC 9)', () {
    testWidgets('the export button opens a menu with png and pdf rows', (
      tester,
    ) async {
      final r = await _pump(tester);
      expect(find.byKey(_menu), findsNothing, reason: 'closed at first');
      await _openMenu(r);
      expect(
        find.descendant(
          of: find.byKey(_png),
          matching: find.text('Export as PNG…'),
        ),
        findsOneWidget,
      );
      expect(
        find.descendant(
          of: find.byKey(_png),
          matching: find.text('2× · as shown, folds included'),
        ),
        findsOneWidget,
      );
      expect(
        find.descendant(
          of: find.byKey(_pdf),
          matching: find.text('Export as PDF…'),
        ),
        findsOneWidget,
      );
      expect(
        find.descendant(
          of: find.byKey(_pdf),
          matching: find.text('one page, sized to the map'),
        ),
        findsOneWidget,
      );
      expect(r.sink.requests, isEmpty, reason: 'opening exports nothing');
    });

    testWidgets('each export row is one button with no child semantics', (
      tester,
    ) async {
      final semantics = tester.ensureSemantics();
      final r = await _pump(tester);
      await _openMenu(r);
      for (final (key, label) in [
        (_png, 'Export as PNG…'),
        (_pdf, 'Export as PDF…'),
      ]) {
        final node = tester.getSemantics(find.byKey(key));
        final data = node.getSemanticsData();
        expect(data.flagsCollection.isButton, isTrue, reason: label);
        expect(data.hasAction(SemanticsAction.tap), isTrue, reason: label);
        expect(data.label, contains(label));
        expect(node.childrenCount, 0, reason: '$label is one leaf node');
      }
      semantics.dispose();
    });

    testWidgets('the export menu sits under the button at the pack size', (
      tester,
    ) async {
      final r = await _pump(tester);
      await _openMenu(r);
      final button = tester.getRect(find.byKey(_button));
      final menu = tester.getRect(find.byKey(_menu));
      expect(button.width, closeTo(28, 0.5));
      expect(button.height, closeTo(28, 0.5));
      expect(menu.width, closeTo(292, 0.5));
      expect(menu.height, closeTo(106, 0.5));
      // Pack 377: 4 below the button, right-aligned to it +3.
      expect(menu.top, closeTo(button.bottom + 4, 0.5));
      expect(menu.right, closeTo(button.right + 3, 0.5));
      for (final row in [_png, _pdf]) {
        final rect = tester.getRect(find.byKey(row));
        expect(rect.height, closeTo(47, 0.5));
        expect(rect.width, closeTo(280, 0.5));
        expect(rect.left, closeTo(menu.left + 6, 0.5));
      }
      expect(tester.getRect(find.byKey(_png)).top, closeTo(menu.top + 6, 0.5));
    });

    testWidgets('the open export button is filled surface4', (tester) async {
      final r = await _pump(tester);
      final closed = tester.getRect(find.byKey(_button));
      // D14a: 4 px inside the left edge at its midpoint.
      final probe = Offset(closed.left + 4, closed.center.dy);
      expect(await r.h.pixel(probe), isNot(OmColors.surface4));
      await _openMenu(r);
      expect(await r.h.pixel(probe), OmColors.surface4);
    });

    testWidgets('escape closes the export menu without exporting', (
      tester,
    ) async {
      final r = await _pump(tester);
      await _openMenu(r);
      await tester.sendKeyEvent(LogicalKeyboardKey.escape);
      await r.h.settle();
      expect(find.byKey(_menu), findsNothing);
      await _finish(r, answers: 0);
      expect(r.sink.requests, isEmpty);
    });

    testWidgets('enter in the open export menu exports the first row', (
      tester,
    ) async {
      final r = await _pump(tester);
      await _openMenu(r);
      await tester.sendKeyEvent(LogicalKeyboardKey.enter);
      await tester.pump();
      await _finish(r);
      expect(r.sink.requests, hasLength(1));
      expect(r.sink.requests.single.format, MapExportFormat.png);
      expect(find.byKey(_menu), findsNothing, reason: 'the menu closed');
    });

    testWidgets('numpad enter and space also choose the highlighted row', (
      tester,
    ) async {
      final r = await _pump(tester);
      await _openMenu(r);
      await tester.sendKeyEvent(LogicalKeyboardKey.numpadEnter);
      await tester.pump();
      await _finish(r);
      await _openMenu(r);
      await tester.sendKeyEvent(LogicalKeyboardKey.arrowDown);
      await tester.sendKeyEvent(LogicalKeyboardKey.space);
      await tester.pump();
      await _finish(r, answers: 2);
      expect(r.sink.requests.map((q) => q.format), [
        MapExportFormat.png,
        MapExportFormat.pdf,
      ]);
    });

    testWidgets('arrow down then enter exports the pdf row', (tester) async {
      final r = await _pump(tester);
      await _openMenu(r);
      await tester.sendKeyEvent(LogicalKeyboardKey.arrowDown);
      await tester.pump();
      await tester.sendKeyEvent(LogicalKeyboardKey.enter);
      await tester.pump();
      await _finish(r);
      expect(r.sink.requests.single.format, MapExportFormat.pdf);
    });

    testWidgets('arrow up wraps from the first row to the last', (
      tester,
    ) async {
      final r = await _pump(tester);
      await _openMenu(r);
      await tester.sendKeyEvent(LogicalKeyboardKey.arrowUp);
      await tester.sendKeyEvent(LogicalKeyboardKey.space);
      await tester.pump();
      await _finish(r);
      expect(r.sink.requests.single.format, MapExportFormat.pdf);
    });

    testWidgets('arrow down wraps from the last row to the first', (
      tester,
    ) async {
      final r = await _pump(tester);
      await _openMenu(r);
      await tester.sendKeyEvent(LogicalKeyboardKey.arrowDown);
      await tester.sendKeyEvent(LogicalKeyboardKey.arrowDown);
      await tester.sendKeyEvent(LogicalKeyboardKey.enter);
      await tester.pump();
      await _finish(r);
      expect(r.sink.requests.single.format, MapExportFormat.png);
    });

    testWidgets('the arrow keys move the highlighted row', (tester) async {
      final r = await _pump(tester);
      await _openMenu(r);
      Future<Color> fill(Key row) async {
        final rect = tester.getRect(find.byKey(row));
        return r.h.pixel(Offset(rect.left + 3, rect.center.dy));
      }

      expect(await fill(_png), OmColors.surface4);
      expect(await fill(_pdf), OmColors.surface3);
      await tester.sendKeyEvent(LogicalKeyboardKey.arrowDown);
      await tester.pump();
      expect(await fill(_png), OmColors.surface3);
      expect(await fill(_pdf), OmColors.surface4);
      await tester.sendKeyEvent(LogicalKeyboardKey.arrowUp);
      await tester.pump();
      expect(await fill(_png), OmColors.surface4);
      expect(await fill(_pdf), OmColors.surface3);
      expect(r.sink.requests, isEmpty, reason: 'arrows only move');
      expect(find.byKey(_menu), findsOneWidget, reason: 'the menu stays');
    });

    testWidgets('a held arrow key keeps moving the highlight', (tester) async {
      final r = await _pump(tester);
      await _openMenu(r);
      await tester.sendKeyDownEvent(LogicalKeyboardKey.arrowDown);
      await tester.sendKeyRepeatEvent(LogicalKeyboardKey.arrowDown);
      await tester.sendKeyUpEvent(LogicalKeyboardKey.arrowDown);
      await tester.pump();
      // Down (png -> pdf) then a repeat (pdf -> png).
      await tester.sendKeyEvent(LogicalKeyboardKey.enter);
      await tester.pump();
      await _finish(r);
      expect(r.sink.requests.single.format, MapExportFormat.png);
    });

    testWidgets('other keys in the export menu do nothing', (tester) async {
      final r = await _pump(tester);
      await _openMenu(r);
      await tester.sendKeyEvent(LogicalKeyboardKey.keyA);
      await tester.sendKeyEvent(LogicalKeyboardKey.tab);
      await tester.pump();
      expect(find.byKey(_menu), findsOneWidget);
      await _finish(r, answers: 0);
      expect(r.sink.requests, isEmpty);
    });

    testWidgets('a click outside closes the export menu without exporting', (
      tester,
    ) async {
      final r = await _pump(tester);
      await _openMenu(r);
      await tester.tapAt(r.h.emptyPoint(), kind: PointerDeviceKind.mouse);
      await r.h.settle();
      expect(find.byKey(_menu), findsNothing);
      await _finish(r, answers: 0);
      expect(r.sink.requests, isEmpty);
    });
  });

  group('choosing a row (AC 10)', () {
    testWidgets('export png sends the sink one png named after the map', (
      tester,
    ) async {
      final r = await _pump(tester);
      await _choose(r, _png);
      await _finish(r);
      expect(r.sink.requests, hasLength(1));
      final req = r.sink.requests.single;
      expect(req.format, MapExportFormat.png);
      expect(req.fileName, 'Trip to Lisbon.png');
      expect(req.dialogTitle, 'Export “Trip to Lisbon” as PNG');
      _expectPixels(pngIhdrSize(req.bytes), _expectedPixels(r.h));
      expect(find.byKey(_menu), findsNothing, reason: 'the menu closed');
    });

    testWidgets('export pdf sends the sink one pdf named after the map', (
      tester,
    ) async {
      final r = await _pump(tester);
      await _choose(r, _pdf);
      await _finish(r);
      expect(r.sink.requests, hasLength(1));
      final req = r.sink.requests.single;
      expect(req.format, MapExportFormat.pdf);
      expect(req.fileName, 'Trip to Lisbon.pdf');
      expect(req.dialogTitle, 'Export “Trip to Lisbon” as PDF');
      expect(String.fromCharCodes(req.bytes.take(5)), '%PDF-');
      expect(Wi377Pdf.parse(req.bytes).pageCount, 1);
    });

    testWidgets('the export file name replaces slashes and colons', (
      tester,
    ) async {
      final r = await _pump(tester, title: 'Q3/Q4: plan');
      await _choose(r, _png);
      await _finish(r);
      expect(r.sink.requests.single.fileName, 'Q3-Q4- plan.png');
    });
  });

  group('outcomes (AC 11, AC 12, AC 13)', () {
    testWidgets(
      'an exported png shows the snackbar and show in finder reveals it',
      (tester) async {
        final r = await _pump(tester);
        await _choose(r, _png);
        await _finish(r);
        expect(find.text('Exported Trip to Lisbon.png'), findsOneWidget);
        expect(find.text('Show in Finder'), findsOneWidget);
        expect(r.revealer.paths, isEmpty, reason: 'nothing revealed yet');
        await tester.tap(find.text('Show in Finder'));
        await tester.pump();
        expect(r.revealer.paths, [wi377SavedPath('Trip to Lisbon.png')]);
      },
    );

    testWidgets('a cancelled export shows nothing and writes nothing', (
      tester,
    ) async {
      final r = await _pump(tester);
      r.sink.respond = (_) => const MapExportOutcome.cancelled();
      final updates = r.h.updates.length;
      final note = r.h.db.getNote(mindMapPumpId)!;
      await _choose(r, _png);
      await _finish(r);
      await r.h.fireDebounce();
      expect(r.sink.requests, hasLength(1), reason: 'the sink was asked');
      expect(find.byType(SnackBar), findsNothing);
      expect(find.textContaining('Exported'), findsNothing);
      expect(find.textContaining('Couldn’t export'), findsNothing);
      expect(r.revealer.paths, isEmpty);
      expect(r.h.updates, hasLength(updates), reason: '0 PATCH');
      final after = r.h.db.getNote(mindMapPumpId)!;
      expect(after.contentMd, note.contentMd);
      expect(after.frontmatter, note.frontmatter);
    });

    testWidgets(
      'a failed write shows an error naming the file and throws nothing',
      (tester) async {
        final r = await _pump(tester);
        r.sink.respond = (_) => throw const FileSystemException(
          'Disk full',
          '/vaults/My Vault/Exports/Trip to Lisbon.png',
        );
        await _choose(r, _png);
        await _finish(r);
        expect(tester.takeException(), isNull);
        expect(
          find.text('Couldn’t export “Trip to Lisbon.png”: Disk full'),
          findsOneWidget,
        );
        expect(find.text('Show in Finder'), findsNothing);
        expect(r.revealer.paths, isEmpty);
      },
    );

    testWidgets('an export after a failure runs again', (tester) async {
      final r = await _pump(tester);
      r.sink.respond = (_) => throw StateError('broken');
      await _choose(r, _png);
      await _finish(r);
      expect(tester.takeException(), isNull);
      expect(
        find.textContaining('Couldn’t export “Trip to Lisbon.png”'),
        findsOneWidget,
      );
      r.sink.respond = (req) =>
          MapExportOutcome.exported(wi377SavedPath(req.fileName));
      ScaffoldMessenger.of(tester.element(r.h.view)).removeCurrentSnackBar();
      await tester.pump();
      await _choose(r, _png);
      await _finish(r, answers: 2);
      expect(r.sink.requests, hasLength(2), reason: 'the guard was released');
      expect(find.text('Exported Trip to Lisbon.png'), findsOneWidget);
    });
  });

  group('one export at a time (AC 14)', () {
    testWidgets('two taps on export png in one frame export once', (
      tester,
    ) async {
      final semantics = tester.ensureSemantics();
      final r = await _pump(tester);
      await _openMenu(r);
      final node = tester.getSemantics(find.byKey(_png));
      final owner = node.owner!;
      owner.performAction(node.id, SemanticsAction.tap);
      owner.performAction(node.id, SemanticsAction.tap);
      await _finish(r);
      await _finish(r, answers: 2); // give a second export every chance
      expect(r.sink.requests, hasLength(1));
      expect(find.text('Exported Trip to Lisbon.png'), findsOneWidget);
      semantics.dispose();
    });

    testWidgets(
      'a second request while the export runs is ignored, not queued',
      (tester) async {
        final r = await _pump(tester);
        final hold = Completer<void>();
        r.sink.hold = hold;
        await _choose(r, _png);
        await _until(tester, () => r.sink.requests.isNotEmpty);
        expect(r.sink.requests, hasLength(1), reason: 'the first is running');
        await _choose(r, _pdf);
        for (var i = 0; i < 20; i++) {
          await tester.runAsync(
            () => Future<void>.delayed(const Duration(milliseconds: 5)),
          );
          await tester.pump();
        }
        expect(r.sink.requests, hasLength(1), reason: 'the pdf was ignored');
        r.sink.hold = null;
        hold.complete();
        await _finish(r);
        await _finish(r, answers: 2);
        expect(r.sink.requests, hasLength(1), reason: 'not queued');
        expect(find.text('Exported Trip to Lisbon.png'), findsOneWidget);
        // Once it has finished, the map exports again.
        await _choose(r, _pdf);
        await _finish(r, answers: 2);
        expect(r.sink.requests, hasLength(2));
        expect(r.sink.requests.last.format, MapExportFormat.pdf);
      },
    );
  });

  group('what is exported (AC 3, AC 4, AC 5)', () {
    testWidgets('the export ignores the viewport pan and zoom', (tester) async {
      final r = await _pump(tester);
      await _choose(r, _png);
      await _finish(r);
      final first = r.sink.requests.single.bytes;
      // Zoom in on a corner: most nodes leave the map area.
      r.h.viewportApi.set(
        const MindMapViewport(offset: Offset(-1500, -900), zoom: 3),
      );
      await r.h.settle();
      ScaffoldMessenger.of(tester.element(r.h.view)).removeCurrentSnackBar();
      await tester.pump();
      await _choose(r, _png);
      await _finish(r, answers: 2);
      expect(r.sink.requests, hasLength(2));
      expect(r.sink.requests.last.bytes, first, reason: 'same bytes');
      expect(first, await _reference(r), reason: 'the whole map');
    });

    testWidgets('selection and an open edit are not exported', (tester) async {
      final r = await _pump(tester);
      r.h.map.select(const [2, 0]);
      r.h.map.startEdit();
      await r.h.settle();
      expect(r.h.ms.selection, const [2, 0]);
      expect(r.h.ms.editing, isNotNull, reason: 'an edit is open');
      final reference = await _reference(r);
      await _choose(r, _png);
      await _finish(r);
      expect(r.sink.requests, hasLength(1));
      expect(r.sink.requests.single.bytes, reference);
    });

    testWidgets('the export follows the saved folds of the map', (
      tester,
    ) async {
      final r = await _pump(tester);
      // D1: Miradouros folded (saved view state).
      expect(r.h.ms.viewState.collapsed, isNotEmpty);
      await _choose(r, _png);
      await _finish(r);
      final folded = r.sink.requests.single.bytes;
      _expectPixels(pngIhdrSize(folded), _expectedPixels(r.h));
      expect(folded, await _reference(r));
    });

    testWidgets('the open find bar and its reveals are not exported', (
      tester,
    ) async {
      final r = await _pump(
        tester,
        body: _findFoldBody,
        viewState: _findFoldState,
      );
      final h = r.h;
      expect(h.node('1.0.0'), findsNothing, reason: 'Graça starts folded');
      // Find opens on a query whose second match sits in the folded branch.
      h.read(findMenuActionsProvider.notifier).dispatch(FindMenuAction.show);
      await h.settle();
      final bar = find.byKey(const Key('mind-map-find-bar'));
      expect(bar, findsOneWidget, reason: 'the Find bar is open');
      await tester.enterText(
        find.descendant(
          of: find.byKey(const Key('mind-map-find-field')),
          matching: find.byType(EditableText),
          matchRoot: true,
        ),
        'graça',
      );
      await h.settle();
      h.read(findMenuActionsProvider.notifier).dispatch(FindMenuAction.next);
      await h.settle();
      expect(
        h.node('1.0.0'),
        findsOneWidget,
        reason: 'Find unfolded Miradouros to show its current match',
      );

      final ms = h.ms;
      final saved = await _reference(r);
      final revealedView = revealFor(ms.viewState, const [
        'See',
        'Miradouros',
        'Graça',
      ]);
      final revealed = await tester.runAsync(
        () => composeMindMapPng(doc: ms.doc, viewState: revealedView),
      );
      expect(
        revealed!.bytes,
        isNot(saved),
        reason: 'precondition: the revealed map would export differently',
      );
      final collapsed = ms.viewState.collapsed;

      await _choose(r, _png);
      await _finish(r);

      expect(r.sink.requests, hasLength(1));
      final bytes = r.sink.requests.single.bytes;
      expect(bytes, saved, reason: 'the saved folds, the Find reveal not in it');
      expect(bytes, isNot(revealed.bytes));
      _expectPixels(pngIhdrSize(bytes), _expectedPixels(h));
      expect(ms.viewState.collapsed, collapsed, reason: 'still folded');
      expect(
        find.byKey(const Key('mind-map-find-bar')),
        findsOneWidget,
        reason: 'the export leaves the bar open',
      );
    });
  });

  group('the export leaves the map alone (AC 20)', () {
    testWidgets(
      'export after a layout change sends one png and writes nothing',
      (tester) async {
        final r = await _pump(tester);
        r.h.map.run(const SetLayout(MindMapLayoutStyle.right));
        await r.h.fireDebounce();
        await r.h.settle();
        expect(r.h.ms.viewState.layout, MindMapLayoutStyle.right);
        final updates = r.h.updates.length;
        final note = r.h.db.getNote(mindMapPumpId)!;

        await _choose(r, _png);
        await _finish(r);
        await r.h.fireDebounce();

        expect(r.sink.requests, hasLength(1));
        final req = r.sink.requests.single;
        expect(req.format, MapExportFormat.png);
        expect(req.fileName, '$lisbonTitle.png');
        // The Right layout, as saved.
        _expectPixels(pngIhdrSize(req.bytes), _expectedPixels(r.h));
        expect(r.h.updates, hasLength(updates), reason: 'no write');
        final after = r.h.db.getNote(mindMapPumpId)!;
        expect(after.contentMd, note.contentMd, reason: 'body unchanged');
        expect(
          after.frontmatter,
          note.frontmatter,
          reason: 'mind_map unchanged',
        );
      },
    );
  });

  group('export menu contracts (AC 9, AC 11, AC 13)', () {
    /// Starts `exportMindMap` straight (no menu) and waits for its outcome.
    Future<MapExportOutcome> outcomeOf(
      _Rig r,
      Object error, {
      MapExportFormat format = MapExportFormat.png,
    }) async {
      r.sink.respond = (_) => throw error;
      MapExportOutcome? out;
      unawaited(
        exportMindMap(
          r.tester.element(r.h.view),
          noteId: mindMapPumpId,
          format: format,
        ).then((o) => out = o),
      );
      await _until(r.tester, () => out != null);
      return out!;
    }

    String reasonOf(MapExportOutcome o) {
      expect(o, isA<MapExportFailed>());
      return (o as MapExportFailed).message;
    }

    testWidgets('a short reason is kept and the os message is preferred', (
      tester,
    ) async {
      final r = await _pump(tester);
      expect(
        reasonOf(
          await outcomeOf(
            r,
            const FileSystemException(
              'Cannot write',
              '/vaults/My Vault/Exports/Trip to Lisbon.png',
              OSError('No space left on device', 28),
            ),
          ),
        ),
        'No space left on device',
        reason: 'osError.message beats FileSystemException.message',
      );
      expect(
        reasonOf(
          await outcomeOf(
            r,
            const FileSystemException(
              'Cannot write',
              '/vaults/My Vault/Exports/Trip to Lisbon.png',
              OSError('', 28),
            ),
          ),
        ),
        'Cannot write',
        reason: 'an empty os message falls back to the exception message',
      );
      expect(
        reasonOf(
          await outcomeOf(
            r,
            const FileSystemException(
              '  Disk full  ',
              '/vaults/My Vault/Exports/Trip to Lisbon.png',
            ),
          ),
        ),
        'Disk full',
        reason: 'trimmed',
      );
      expect(
        reasonOf(
          await outcomeOf(r, PlatformException(code: 'share', message: 'Busy')),
        ),
        'Busy',
      );
      expect(
        reasonOf(await outcomeOf(r, PlatformException(code: 'share'))),
        '',
        reason: 'a platform error with no message',
      );
      expect(
        reasonOf(await outcomeOf(r, StateError('internal detail'))),
        '',
        reason: 'other errors show no reason',
      );
      expect(
        (await outcomeOf(r, StateError('x')) as MapExportFailed).fileName,
        'Trip to Lisbon.png',
        reason: 'always names the file',
      );
    });

    testWidgets('a reason of 80 characters stays and 81 is dropped', (
      tester,
    ) async {
      final r = await _pump(tester);
      final ok = 'r' * 80;
      expect(
        reasonOf(await outcomeOf(r, FileSystemException(ok, '/vaults/x'))),
        ok,
      );
      expect(
        reasonOf(
          await outcomeOf(r, FileSystemException('r' * 81, '/vaults/x')),
        ),
        '',
      );
    });

    testWidgets('a reason with a new line is dropped', (tester) async {
      final r = await _pump(tester);
      expect(
        reasonOf(
          await outcomeOf(
            r,
            const FileSystemException('first line\nsecond line', '/vaults/x'),
          ),
        ),
        '',
      );
      expect(
        reasonOf(
          await outcomeOf(r, PlatformException(code: 'share', message: 'a\nb')),
        ),
        '',
      );
    });

    testWidgets('an empty title offers Mind map in the dialog title', (
      tester,
    ) async {
      final r = await _pump(tester, title: '');
      await _choose(r, _png);
      await _finish(r);
      var req = r.sink.requests.single;
      expect(req.fileName, 'Mind map.png');
      expect(req.dialogTitle, 'Export “Mind map” as PNG');
      await _choose(r, _pdf);
      await _finish(r, answers: 2);
      req = r.sink.requests.last;
      expect(req.fileName, 'Mind map.pdf');
      expect(req.dialogTitle, 'Export “Mind map” as PDF');
    });

    testWidgets('the exported snackbar names the file that was saved', (
      tester,
    ) async {
      final r = await _pump(tester);
      r.sink.respond = (_) =>
          MapExportOutcome.exported('/vaults/My Vault/Exports/Renamed.png');
      await _choose(r, _png);
      await _finish(r);
      expect(find.text('Exported Renamed.png'), findsOneWidget);
      expect(find.text('Exported Trip to Lisbon.png'), findsNothing);
      final action = tester.widget<SnackBarAction>(find.byType(SnackBarAction));
      expect(action.label, 'Show in Finder');
      expect(action.textColor, OmColors.info);
    });

    testWidgets('an export with no saved path names the file with no action', (
      tester,
    ) async {
      final r = await _pump(tester);
      r.sink.respond = (_) => const MapExportOutcome.exported();
      await _choose(r, _pdf);
      await _finish(r);
      expect(find.text('Exported Trip to Lisbon.pdf'), findsOneWidget);
      expect(find.byType(SnackBarAction), findsNothing);
      expect(find.text('Show in Finder'), findsNothing);
    });

    testWidgets('the export rows carry their detail as the semantics hint', (
      tester,
    ) async {
      final semantics = tester.ensureSemantics();
      final r = await _pump(tester);
      await _openMenu(r);
      final png = tester.getSemantics(find.byKey(_png)).getSemanticsData();
      final pdf = tester.getSemantics(find.byKey(_pdf)).getSemanticsData();
      expect(png.label, 'Export as PNG…');
      expect(png.hint, '2× · as shown, folds included');
      expect(pdf.label, 'Export as PDF…');
      expect(pdf.hint, 'one page, sized to the map');
      semantics.dispose();
    });

    testWidgets('the first row is highlighted and the hovered row follows', (
      tester,
    ) async {
      final r = await _pump(tester);
      await _openMenu(r);
      Future<Color> fill(Key row) async {
        final rect = tester.getRect(find.byKey(row));
        return r.h.pixel(Offset(rect.left + 3, rect.center.dy));
      }

      expect(await fill(_png), OmColors.surface4, reason: 'first by default');
      expect(await fill(_pdf), OmColors.surface3);

      // The menu's own tap left the mouse device in the tester: move it.
      final mouse = await tester.createGesture(kind: PointerDeviceKind.mouse);
      await mouse.moveTo(tester.getCenter(find.byKey(_pdf)));
      await tester.pump();
      expect(await fill(_pdf), OmColors.surface4, reason: 'hovered');
      expect(await fill(_png), OmColors.surface3, reason: 'not hovered');

      await mouse.moveTo(tester.getCenter(find.byKey(_png)));
      await tester.pump();
      expect(await fill(_png), OmColors.surface4);
      expect(await fill(_pdf), OmColors.surface3);

      await mouse.moveTo(const Offset(2, 2));
      await tester.pump();
      expect(await fill(_png), OmColors.surface4, reason: 'first again');
      expect(await fill(_pdf), OmColors.surface3);
    });

    testWidgets('the open button has the accent border and the closed line2', (
      tester,
    ) async {
      final r = await _pump(tester);
      final rect = tester.getRect(find.byKey(_button));
      final y = rect.center.dy;
      final bg = await r.h.pixel(Offset(rect.left - 4, y));
      // The 1 px border sits at a fractional x, so it spreads over two
      // pixels: the sum of their steps off the bar is the border's step.
      Future<int> step() async {
        var sum = 0;
        for (var dx = 0; dx < 2; dx++) {
          final c = await r.h.pixel(Offset(rect.left.floorToDouble() + dx, y));
          sum += (c.g * 255).round() - (bg.g * 255).round();
        }
        return sum;
      }

      final line2 = Color.alphaBlend(OmColors.line2, bg);
      final closedWant = (line2.g * 255).round() - (bg.g * 255).round();
      final closed = await step();
      expect(closed, closeTo(closedWant, 3), reason: 'line2 over the bar');
      await _openMenu(r);
      // The outer pixel is mostly border (the inner one is mixed with the
      // fill): accentSoft is green-heavy where line2 is grey.
      final open = await r.h.pixel(Offset(rect.left.floorToDouble(), y));
      expect(
        (open.g - open.r) * 255,
        greaterThan(60),
        reason: 'accentSoft border, not line2',
      );
    });

    testWidgets('the export button toggles the menu', (tester) async {
      final r = await _pump(tester);
      await _openMenu(r);
      // The open menu's barrier sits over the button: the press closes it.
      await tester.tap(
        find.byKey(_button),
        kind: PointerDeviceKind.mouse,
        warnIfMissed: false,
      );
      await r.h.settle();
      expect(find.byKey(_menu), findsNothing, reason: 'a second press closes');
      expect(r.sink.requests, isEmpty);
    });

    testWidgets('escape hands the focus back to where it was', (tester) async {
      final r = await _pump(tester);
      // A focused map, as in use (a node click focuses the map).
      await r.h.tapNode(r.h.nodeKeys.first);
      final before = FocusManager.instance.primaryFocus;
      expect(before, isNotNull, reason: 'something has focus');
      await _openMenu(r);
      expect(
        FocusManager.instance.primaryFocus,
        isNot(before),
        reason: 'the menu took the focus',
      );
      await tester.sendKeyEvent(LogicalKeyboardKey.escape);
      await r.h.settle();
      expect(FocusManager.instance.primaryFocus, before);
    });
  });

  group('failure text (AC 13)', () {
    test('the failure text names the file in curly quotes with the reason', () {
      expect(
        mapExportFailureText(
          const MapExportFailed('Trip to Lisbon.png', 'Disk full'),
        ),
        'Couldn’t export “Trip to Lisbon.png”: Disk full',
      );
      expect(
        mapExportFailureText(const MapExportFailed('Trip to Lisbon.pdf', '')),
        'Couldn’t export “Trip to Lisbon.pdf”',
      );
      expect(
        mapExportFailureText(const MapExportFailed('Trip to Lisbon.pdf', '  ')),
        'Couldn’t export “Trip to Lisbon.pdf”',
        reason: 'a blank reason shows no colon',
      );
    });
  });
}
