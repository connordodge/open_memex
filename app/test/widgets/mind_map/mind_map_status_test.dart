// WI #359 (A5, Spec #349 R10, R26, R52-R55, L26, L37; boards D1, D2, D3-09,
// D3-14, D3-16, D3-17; pack 359): what the Map view says about the note:
// the status bar, the Text badge, the note marker card, the conflict
// banner, live updates and the error and gate messages.
import 'dart:convert';
import 'dart:ui' show PointerDeviceKind;

import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:open_memex_app/src/editor/segments.dart';
import 'package:open_memex_app/src/memex_cli.dart';
import 'package:open_memex_app/src/mind_map/mind_map_document.dart'
    show MindMapOffMap;
import 'package:open_memex_app/src/mind_map/mind_map_edits.dart';
import 'package:open_memex_app/src/state/mind_map_animation_config.dart';
import 'package:open_memex_app/src/state/mind_map_support.dart';
import 'package:open_memex_app/src/state/mind_map_view_providers.dart';
import 'package:open_memex_app/src/state/note_reveal.dart';
import 'package:open_memex_app/src/state/tabs_state.dart';
import 'package:open_memex_app/src/state/vault_state.dart';
import 'package:open_memex_app/src/widgets/inline_error.dart';
import 'package:open_memex_app/src/widgets/mind_map/mind_map_reveal.dart';
import 'package:open_memex_app/src/widgets/mind_map/mind_map_status_bar.dart';
import 'package:open_memex_app/src/widgets/note_editor.dart';

import '../../support/editor_mind_map_rig.dart';
import '../../support/font_fetch_hold.dart';
import '../../support/mind_map_pump.dart';

const _statusBar = Key('mind-map-status-bar');
const _badge = Key('mind-map-text-badge');
const _banner = Key('mind-map-conflict-banner');

const _paragraph = 'Packing list is in the shared doc.';

/// A list, then one paragraph, then one heading (R10).
const _offMapBody =
    '- Getting there\n'
    '- See\n'
    '\n'
    '$_paragraph\n'
    '\n'
    '## Later\n';

/// A list, an Auto-added links section and the Note footer: all on the map
/// (L26).
const _listOnlyBody =
    '- Getting there\n'
    '  - Metro from airport\n'
    '\n'
    '## Auto-added links\n'
    '\n'
    '- [[Lisbon stays]]\n'
    '\n'
    '<!-- memex:topics -->\n'
    '[[Travel~about]]\n';

/// Three main branches, one with a child (opens at 100%).
const _small =
    '- Getting there\n'
    '  - Metro from airport\n'
    '- Where to stay\n'
    '- Eat & drink\n';

/// [_small] with a new child under Getting there (index key 0.1, on the
/// right of the centre: a live change never pans the map to show it, so the
/// new node has to land inside the map area on its own).
const _smallPlusOne =
    '- Getting there\n'
    '  - Metro from airport\n'
    '  - Airport bus\n'
    '- Where to stay\n'
    '- Eat & drink\n';

List<int> _rgb(Color c) => [
  (c.r * 255).round(),
  (c.g * 255).round(),
  (c.b * 255).round(),
];

/// The live-update ring's agent lavender (#B9A6FF).
bool _agentLike(Color c) {
  final v = _rgb(c);
  return v[2] > 215 && v[0] > 150 && v[0] < 220 && v[1] > 130 && v[1] < 200;
}

Matcher get _isAgent => predicate<Color>(_agentLike, 'the agent glow ring');

/// [s] with typographic apostrophes read as plain ones.
String _plain(String s) => s.replaceAll('’', "'");

/// The note line [r] reveals: the line of [stored] (or of the request's
/// live text) holding the request's anchor.
String _revealedLine(NoteRevealRequest r, String stored) {
  final at = r.at;
  final String text;
  final int offset;
  switch (at) {
    case RevealAtText(:final segment, :final start, :final content):
      final segs = split(content, isDaily: false);
      text = (segs[segment] as TextSegment).text;
      offset = start;
    case RevealAtByte(:final startByte):
      final bytes = utf8.encode(stored);
      text = stored;
      offset = utf8.decode(bytes.sublist(0, startByte ?? 0)).length;
    default:
      throw TestFailure('a text or byte reveal, got $at');
  }
  final from = text.lastIndexOf('\n', offset == 0 ? 0 : offset - 1) + 1;
  final end = text.indexOf('\n', offset);
  return text.substring(from, end < 0 ? text.length : end);
}

void main() {
  holdFontFetches();

  group('status bar (R26, R52)', () {
    testWidgets('the D1 status bar reads saved, mind map and 24 nodes', (
      tester,
    ) async {
      final h = await pumpMindMap(tester);
      expect(h.view, findsOneWidget);
      expect(
        h.textUnder(find.byKey(_statusBar)),
        startsWith('saved·mindmap·24nodes'),
      );
    });

    testWidgets('the status bar reads editing while a node is edited', (
      tester,
    ) async {
      final h = await pumpMindMap(tester);
      expect(h.view, findsOneWidget);
      h.map.select(const [0]);
      h.map.startEdit();
      await h.settle();
      expect(h.ms.editing, isNotNull);
      expect(
        h.textUnder(find.byKey(_statusBar)),
        startsWith('editing·mindmap·24nodes'),
      );
      h.map.endEdit();
      await h.settle();
      expect(h.textUnder(find.byKey(_statusBar)), startsWith('saved·'));
    });

    testWidgets('an unsaved map edit reads unsaved until the save lands', (
      tester,
    ) async {
      final h = await pumpMindMap(tester);
      expect(h.view, findsOneWidget);
      h.map.run(const ToggleFold([0]));
      await h.settle();
      expect(h.editorState.status, SaveStatus.dirty);
      expect(
        h.textUnder(find.byKey(_statusBar)),
        startsWith('unsaved·mindmap·24nodes'),
      );
      await h.fireDebounce();
      expect(h.textUnder(find.byKey(_statusBar)), startsWith('saved·'));
    });

    testWidgets('a map with only its title reads 1 node', (tester) async {
      final h = await pumpMindMap(tester, title: 'Garden', body: '');
      expect(h.view, findsOneWidget);
      expect(find.text(' · mind map · 1 node'), findsOneWidget);
      expect(find.textContaining('1 nodes'), findsNothing);
    });

    testWidgets('a map with its title and one item reads 2 nodes', (
      tester,
    ) async {
      final h = await pumpMindMap(tester, title: 'Garden', body: '- Seeds\n');
      expect(h.view, findsOneWidget);
      expect(find.text(' · mind map · 2 nodes'), findsOneWidget);
    });
  });

  group('status words (R26, R52)', () {
    test('a conflict and a failed save outrank editing and the rest read as the editor does', () {
      // (status, editing) -> the word.
      final rows = <(SaveStatus, bool, String)>[
        (SaveStatus.conflict, false, 'conflict'),
        (SaveStatus.conflict, true, 'conflict'),
        (SaveStatus.error, false, 'save failed'),
        (SaveStatus.error, true, 'save failed'),
        (SaveStatus.idle, false, 'idle'),
        (SaveStatus.idle, true, 'editing'),
        (SaveStatus.dirty, false, 'unsaved'),
        (SaveStatus.dirty, true, 'editing'),
        (SaveStatus.saving, false, 'saving…'),
        (SaveStatus.saving, true, 'editing'),
        (SaveStatus.clean, false, 'saved'),
        (SaveStatus.clean, true, 'editing'),
      ];
      for (final (status, editing, word) in rows) {
        expect(
          mindMapStatusLabel(status, editing: editing).$1,
          word,
          reason: '$status, editing $editing',
        );
      }
    });
  });

  group('Text badge wording (R10)', () {
    test('the off map sentence counts each kind and says one is not and several are not', () {
      String of(int p, int h, int t, int c, int y) => _plain(
        mindMapOffMapSentence(
          MindMapOffMap(
            paragraphs: p,
            headings: h,
            tables: t,
            codeBlocks: c,
            yamlBlocks: y,
          ),
        ),
      );
      const tail = ' on the map. Map edits never change them.';
      expect(of(1, 0, 0, 0, 0), "1 paragraph isn't$tail");
      expect(of(2, 0, 0, 0, 0), "2 paragraphs aren't$tail");
      expect(of(0, 1, 0, 0, 0), "1 heading isn't$tail");
      expect(of(0, 0, 1, 0, 0), "1 table isn't$tail");
      expect(of(0, 0, 0, 1, 0), "1 code block isn't$tail");
      expect(of(0, 0, 0, 0, 1), "1 YAML block isn't$tail");
      expect(of(1, 1, 0, 0, 0), "1 paragraph and 1 heading aren't$tail");
      expect(
        of(1, 2, 3, 4, 5),
        "1 paragraph, 2 headings, 3 tables, 4 code blocks and 5 YAML blocks aren't$tail",
      );
    });
  });

  group('Text badge (R10, L26)', () {
    testWidgets(
      'a body with one paragraph and one heading shows the Text badge with its tooltip and a click reveals the paragraph in Text view',
      (tester) async {
        final h = await pumpMindMap(tester, body: _offMapBody);
        expect(h.view, findsOneWidget);
        final badge = find.byKey(_badge);
        expect(badge, findsOneWidget);
        expect(h.textUnder(badge), 'Text');
        final crumb = tester.getRect(find.textContaining('mind maps'));
        expect(tester.getRect(badge).left, greaterThan(crumb.left));

        final mouse = await tester.createGesture(kind: PointerDeviceKind.mouse);
        await mouse.addPointer(location: Offset.zero);
        addTearDown(mouse.removePointer);
        await mouse.moveTo(tester.getCenter(badge));
        await tester.pump(const Duration(seconds: 2));
        await h.settle();
        final shown = _plain(h.textUnder(find.byType(MaterialApp)));
        expect(shown, contains('Thisnotehastextoutsidethelist'));
        expect(
          shown,
          contains(
            "1paragraphand1headingaren'tonthemap.Mapeditsneverchangethem.",
          ),
        );
        expect(shown, contains('ShowinTextview·⌘2'));
        await mouse.moveTo(h.emptyPoint());
        await tester.pump(const Duration(seconds: 2));
        await h.settle();

        expect(h.reveal.requests, isEmpty);
        await tester.tap(badge, kind: PointerDeviceKind.mouse);
        await h.settle();
        expect(h.modeOf(const NoteTab(mindMapPumpId)), MindMapViewMode.text);
        expect(find.byType(NoteEditor), findsOneWidget);
        expect(h.reveal.requests, hasLength(1));
        final r = h.reveal.requests.single;
        expect(r.noteId, mindMapPumpId);
        expect(_revealedLine(r, _offMapBody), _paragraph);
        expect(h.loadsOf(mindMapPumpId), 1);
      },
    );

    testWidgets(
      'a body with only a list, a Note footer and Auto-added links shows no badge',
      (tester) async {
        final h = await pumpMindMap(tester, body: _listOnlyBody);
        expect(h.view, findsOneWidget);
        expect(h.node('0.0'), findsOneWidget);
        expect(find.byKey(_badge), findsNothing);
      },
    );
  });

  group('note marker card (D3-09)', () {
    testWidgets(
      'hovering a note marker shows NOTE, the note lines and Edit in Text view and leaving hides it',
      (tester) async {
        final h = await pumpMindMap(tester);
        expect(h.view, findsOneWidget);
        final z = h.viewport!.zoom;
        // Tram 28 (3.0) has one note line. Its marker is a 13 px glyph
        // before the 13 px trailing pad (pack _common.md).
        final card = h.rectOf('3.0');
        final marker = Offset(card.right - 19.5 * z, card.center.dy);
        final mouse = await tester.createGesture(kind: PointerDeviceKind.mouse);
        await mouse.addPointer(location: h.emptyPoint());
        addTearDown(mouse.removePointer);
        await h.settle();
        expect(h.shows('NOTE', under: h.view), isFalse);

        await mouse.moveTo(marker);
        await h.settle();
        expect(h.shows('NOTE', under: h.view), isTrue);
        expect(
          h.shows(
            'Ride it early, before the queue at Martim Moniz.',
            under: h.view,
          ),
          isTrue,
        );
        expect(h.shows('Edit in Text view · ⌘2', under: h.view), isTrue);

        await mouse.moveTo(h.emptyPoint());
        await h.settle();
        expect(h.shows('NOTE', under: h.view), isFalse);

        // Belém Tower (3.1) has no note lines: no card at the same place.
        final other = h.rectOf('3.1');
        await mouse.moveTo(Offset(other.right - 19.5 * z, other.center.dy));
        await h.settle();
        expect(h.shows('NOTE', under: h.view), isFalse);
      },
    );
  });

  group('conflict banner (R52, D3-17)', () {
    /// Another device adds a note line under Eat & drink while this one
    /// adds a different one at the same place: the save conflicts there.
    Future<MindMapHarness> conflicted(WidgetTester tester) async {
      final h = await pumpMindMap(tester);
      final stored = lisbonBody(ginjinha: false);
      const at = '- Eat & drink\n';
      expect(stored, contains(at));
      wi366ForeignWrite(
        h.db,
        mindMapPumpId,
        version: 4,
        body: stored.replaceFirst(at, '$at  Try the bifanas too.\n'),
      );
      h.editor.onContentChanged(
        stored.replaceFirst(at, '$at  Book a table for Friday.\n'),
      );
      await h.fireDebounce();
      await h.settle();
      expect(h.editorState.status, SaveStatus.conflict);
      expect(h.editorState.conflictHunks, isNotEmpty);
      return h;
    }

    testWidgets(
      'a conflict shows the banner naming the node and Resolve in Text view reveals the hunk line',
      (tester) async {
        final h = await conflicted(tester);
        expect(h.view, findsOneWidget);
        final banner = find.byKey(_banner);
        expect(banner, findsOneWidget);
        expect(
          h.shows(
            'Not saved: “Eat & drink” changed on another device',
            under: banner,
          ),
          isTrue,
        );
        expect(
          h.shows(
            'Both edits touched the same line. Your change is kept here until you choose.',
            under: banner,
          ),
          isTrue,
        );
        expect(h.shows('Resolve in Text view', under: banner), isTrue);
        expect(h.shows('Reload', under: banner), isTrue);
        expect(
          h.textUnder(find.byKey(_statusBar)),
          startsWith('conflict·mindmap·'),
        );

        await tester.tap(
          find.byKey(const Key('mind-map-conflict-resolve')),
          kind: PointerDeviceKind.mouse,
        );
        await h.settle();
        expect(h.modeOf(const NoteTab(mindMapPumpId)), MindMapViewMode.text);
        expect(find.byType(NoteEditor), findsOneWidget);
        expect(h.reveal.requests, hasLength(1));
        final r = h.reveal.requests.single;
        expect(r.noteId, mindMapPumpId);
        expect(
          _revealedLine(r, h.editorState.contentMd).trim(),
          'Book a table for Friday.',
        );
        expect(h.editor.reloads, 0);
      },
    );

    testWidgets('a conflict in no node names the map title', (tester) async {
      final h = await pumpMindMap(
        tester,
        body: '- Getting there\n\nNotes for the trip.\n',
      );
      const stored = '- Getting there\n\nNotes for the trip.\n';
      wi366ForeignWrite(
        h.db,
        mindMapPumpId,
        version: 4,
        body: stored.replaceFirst(
          'Notes for the trip.',
          'Notes for the whole trip.',
        ),
      );
      h.editor.onContentChanged(
        stored.replaceFirst('Notes for the trip.', 'Notes for our trip.'),
      );
      await h.fireDebounce();
      await h.settle();
      expect(h.editorState.status, SaveStatus.conflict);
      expect(h.view, findsOneWidget);
      expect(
        h.shows(
          'Not saved: “$lisbonTitle” changed on another device',
          under: find.byKey(_banner),
        ),
        isTrue,
      );
    });

    testWidgets('Reload calls reloadFromServer once and the banner goes', (
      tester,
    ) async {
      final h = await conflicted(tester);
      expect(find.byKey(_banner), findsOneWidget);
      await tester.tap(
        find.byKey(const Key('mind-map-conflict-reload')),
        kind: PointerDeviceKind.mouse,
      );
      await h.settle();
      expect(h.editor.reloads, 1);
      expect(find.byKey(_banner), findsNothing);
      expect(h.view, findsOneWidget);
      expect(h.editorState.status, isNot(SaveStatus.conflict));
    });
  });

  group('live updates (R53, D3-16, L37)', () {
    testWidgets(
      'a live change adding a node shows its box, keeps the selection and glows until the duration passes',
      (tester) async {
        final h = await pumpMindMap(tester, body: _small);
        expect(h.view, findsOneWidget);
        await h.tapNode('0');
        expect(h.ms.selection, [0]);
        final plain = h.rectOf('0');
        expect(
          await h.pixel(Offset(plain.center.dx, plain.top + 1)),
          isNot(_isAgent),
        );

        await h.externalChange(body: _smallPlusOne);
        expect(h.node('0.1'), findsOneWidget);
        expect(h.ms.selection, [0]);
        final r = h.rectOf('0.1');
        expect(await h.pixel(Offset(r.center.dx, r.top + 1)), _isAgent);
        expect(h.shows('updated · just now', under: h.view), isTrue);
        // Nodes that were there before do not glow.
        final g = h.rectOf('2');
        expect(await h.pixel(Offset(g.center.dx, g.top + 1)), isNot(_isAgent));

        // Still glowing just before the duration passes.
        h.clock.advance(const Duration(milliseconds: 2900));
        await h.settle();
        expect(h.shows('updated · just now', under: h.view), isTrue);

        // Then the ring fades out.
        h.clock.advance(const Duration(milliseconds: 200));
        await tester.pump(const Duration(milliseconds: 400));
        h.clock.advance(const Duration(milliseconds: 400));
        await h.settle();
        expect(h.shows('updated · just now', under: h.view), isFalse);
        final after = h.rectOf('0.1');
        expect(
          await h.pixel(Offset(after.center.dx, after.top + 1)),
          isNot(_isAgent),
        );
      },
    );
  });

  group('local edits never glow (R53, L37)', () {
    testWidgets(
      'an indent and a typed new node made here show no glow and no updated label',
      (tester) async {
        final h = await pumpMindMap(tester, body: _small);
        expect(h.view, findsOneWidget);
        Future<void> expectNoGlow(String key) async {
          expect(h.node(key), findsOneWidget);
          final r = h.rectOf(key);
          expect(
            await h.pixel(Offset(r.center.dx, r.top + 1)),
            isNot(_isAgent),
            reason: 'node $key has no agent ring',
          );
          expect(h.shows('updated · just now', under: h.view), isFalse);
        }

        // Where to stay (1) becomes the second child of Getting there: its
        // node text path is new, as a live change's new node is.
        h.map.run(const Indent([1]));
        await h.settle();
        await expectNoGlow('0.1');

        // A new child typed here: the same.
        // Eat & drink is now the second main branch (1).
        h.map.run(const AddChild([1]));
        h.map.updateEditText('Airport bus');
        h.map.endEdit();
        await h.settle();
        expect(h.ms.doc.nodes.any((n) => n.text == 'Airport bus'), isTrue);
        await expectNoGlow('1.0');
        expect(h.ms.editing, isNull);

        // A change from elsewhere after these are saved still glows its
        // new node.
        await h.fireDebounce();
        expect(h.editorState.status, SaveStatus.clean);
        await h.externalChange(body: '${h.editorState.contentMd}- Elsewhere\n');
        expect(h.shows('updated · just now', under: h.view), isTrue);
      },
    );
  });

  group('live updates never move the viewport (R37, R53, ruling Q1)', () {
    testWidgets('a live change adding nodes out of view never pans or zooms', (
      tester,
    ) async {
      final tall = [
        '- Alpha',
        for (var i = 0; i < 12; i++) '  - child $i',
        '- Omega',
        '',
      ].join('\n');
      final h = await pumpMindMap(tester, body: tall);
      expect(h.view, findsOneWidget);
      h.viewportApi.actualSize();
      await h.settle();
      expect(h.ms.selection, isNull);
      final offset = h.viewport!.offset;
      final zoom = h.viewport!.zoom;
      final omega = h.rectOf('1');

      await h.externalChange(
        body: [
          '- Alpha',
          for (var i = 0; i < 12; i++) '  - child $i',
          for (var i = 0; i < 30; i++) '  - added $i',
          '- Omega',
          '',
        ].join('\n'),
      );
      expect(h.node('0.41'), findsOneWidget);
      expect(
        h.canvasRect.overlaps(h.rectOf('0.41')),
        isFalse,
        reason: 'the new node is out of view',
      );
      expect(h.viewport!.offset, offset);
      expect(h.viewport!.zoom, zoom);
      expect(h.rectOf('1').left, closeTo(omega.left, 0.5));
    });
  });

  group('errors and gates (R54, R55)', () {
    testWidgets(
      'a save error shows InlineError over the map and dismissing it clears the message',
      (tester) async {
        final h = await pumpMindMap(tester);
        expect(h.view, findsOneWidget);
        h.notes.writeError = MemexException('the disk is full');
        h.map.run(const ToggleFold([0]));
        await h.fireDebounce();
        expect(h.editorState.errorMessage, isNotNull);
        final error = find.descendant(
          of: h.view,
          matching: find.byType(InlineError),
        );
        expect(error, findsOneWidget);
        expect(h.shows(h.editorState.errorMessage!, under: error), isTrue);

        await tester.tap(
          find.descendant(
            of: error,
            matching: find.byKey(const Key('inline-error-dismiss')),
          ),
          kind: PointerDeviceKind.mouse,
        );
        await h.settle();
        expect(h.editorState.errorMessage, isNull);
        expect(find.byType(InlineError), findsNothing);
        expect(h.view, findsOneWidget);
      },
    );

    testWidgets(
      'on a vault that cannot be written the Layout menu and Undo are disabled and clicking still selects',
      (tester) async {
        final semantics = tester.ensureSemantics();
        final h = await pumpMindMap(tester, canWrite: false);
        expect(h.view, findsOneWidget);
        final layout = find.byKey(const Key('mind-map-layout-button'));
        expect(
          tester.getSemantics(layout),
          isSemantics(hasEnabledState: true, isEnabled: false),
        );
        expect(
          tester.getSemantics(find.byKey(const Key('mind-map-undo'))),
          isSemantics(hasEnabledState: true, isEnabled: false),
        );
        await tester.tap(
          layout,
          kind: PointerDeviceKind.mouse,
          warnIfMissed: false,
        );
        await h.settle();
        expect(find.byKey(const Key('mind-map-layout-right')), findsNothing);

        await h.tapNode('0');
        expect(h.ms.selection, [0]);
        semantics.dispose();
      },
    );

    testWidgets(
      'a vault that loses write access after an edit disables Layout and Undo although Undo has history',
      (tester) async {
        final semantics = tester.ensureSemantics();
        final h = await pumpMindMap(tester);
        expect(h.view, findsOneWidget);
        final layout = find.byKey(const Key('mind-map-layout-button'));
        final undo = find.byKey(const Key('mind-map-undo'));
        final enabled = isSemantics(hasEnabledState: true, isEnabled: true);
        final disabled = isSemantics(hasEnabledState: true, isEnabled: false);
        expect(tester.getSemantics(layout), enabled);

        h.map.run(const ToggleFold([3]));
        await h.fireDebounce();
        expect(h.ms.canUndo, isTrue);
        expect(tester.getSemantics(undo), enabled);

        h.container.read(mindMapPumpWritableProvider.notifier).state = false;
        await h.settle();
        expect(h.ms.canUndo, isTrue, reason: 'the history is still there');
        expect(tester.getSemantics(undo), disabled);
        expect(tester.getSemantics(layout), disabled);
        await tester.tap(
          undo,
          kind: PointerDeviceKind.mouse,
          warnIfMissed: false,
        );
        await h.settle();
        expect(h.node('3.0'), findsNothing, reason: 'nothing was undone');
        expect(h.ms.canUndo, isTrue);

        h.container.read(mindMapPumpWritableProvider.notifier).state = true;
        await h.settle();
        expect(tester.getSemantics(undo), enabled);
        expect(tester.getSemantics(layout), enabled);
        semantics.dispose();
      },
    );

    testWidgets(
      'without mind map support a fold attempt shows the update snackbar and saves nothing',
      (tester) async {
        final h = await pumpMindMap(
          tester,
          animation: const MindMapAnimationConfig(
            reflowDuration: Duration.zero,
          ),
          overrides: [mindMapSupportProvider.overrideWithValue(false)],
        );
        expect(h.view, findsOneWidget);
        h.map.run(const ToggleFold([3]));
        await h.settle();
        expect(find.text(kUpdateMemexForMindMaps), findsOneWidget);
        expect(
          find.descendant(
            of: find.byType(SnackBar),
            matching: find.text(kUpdateMemexForMindMaps),
          ),
          findsOneWidget,
        );
        await h.fireDebounce();
        expect(h.updates, isEmpty);
        expect(h.node('3.0'), findsOneWidget, reason: 'nothing folded');
      },
    );

    testWidgets(
      'without mind map support a second fold attempt shows the update snackbar again',
      (tester) async {
        final h = await pumpMindMap(
          tester,
          animation: const MindMapAnimationConfig(
            reflowDuration: Duration.zero,
          ),
          overrides: [mindMapSupportProvider.overrideWithValue(false)],
        );
        expect(h.view, findsOneWidget);
        h.map.run(const ToggleFold([3]));
        await h.settle();
        expect(
          find.widgetWithText(SnackBar, kUpdateMemexForMindMaps),
          findsOneWidget,
        );
        ScaffoldMessenger.of(tester.element(h.view)).removeCurrentSnackBar();
        await h.settle();
        expect(find.byType(SnackBar), findsNothing);

        h.map.run(const ToggleFold([3]));
        await h.settle();
        expect(
          find.widgetWithText(SnackBar, kUpdateMemexForMindMaps),
          findsOneWidget,
        );
        expect(h.ms.refusalSeq, 2);
        await h.fireDebounce();
        expect(h.updates, isEmpty);
      },
    );

    testWidgets(
      'a fold refused on a vault that cannot be written shows no snackbar',
      (tester) async {
        final h = await pumpMindMap(
          tester,
          canWrite: false,
          animation: const MindMapAnimationConfig(
            reflowDuration: Duration.zero,
          ),
        );
        expect(h.view, findsOneWidget);
        h.map.run(const ToggleFold([3]));
        await h.settle();
        expect(h.ms.refusalSeq, 1);
        expect(find.byType(SnackBar), findsNothing);
      },
    );

    testWidgets(
      'a map shown again after a refused attempt shows no snackbar for it',
      (tester) async {
        final h = await pumpMindMap(
          tester,
          animation: const MindMapAnimationConfig(
            reflowDuration: Duration.zero,
          ),
          overrides: [mindMapSupportProvider.overrideWithValue(false)],
        );
        expect(h.view, findsOneWidget);
        h.map.run(const ToggleFold([3]));
        await h.settle();
        expect(
          find.widgetWithText(SnackBar, kUpdateMemexForMindMaps),
          findsOneWidget,
        );
        ScaffoldMessenger.of(tester.element(h.view)).removeCurrentSnackBar();
        await h.settle();
        expect(h.ms.refusalSeq, 1);

        // Text view and back: the view is built again over the same
        // controller, which still counts the refused attempt.
        await h.tapEmpty();
        await h.shortcut(2);
        expect(find.byType(NoteEditor), findsOneWidget);
        await h.shortcut(1);
        expect(h.view, findsOneWidget);
        expect(h.ms.refusalSeq, 1);
        expect(find.byType(SnackBar), findsNothing);
        // The next change of the map (a selection) shows none either.
        await h.tapNode('0');
        expect(h.ms.selection, [0]);
        expect(find.byType(SnackBar), findsNothing);

        // A new attempt still shows it.
        h.map.run(const ToggleFold([3]));
        await h.settle();
        expect(
          find.widgetWithText(SnackBar, kUpdateMemexForMindMaps),
          findsOneWidget,
        );
      },
    );

    testWidgets('an edit the map itself refuses shows no snackbar', (
      tester,
    ) async {
      final h = await pumpMindMap(
        tester,
        animation: const MindMapAnimationConfig(reflowDuration: Duration.zero),
      );
      expect(h.view, findsOneWidget);
      // The first main branch cannot move up (an A2 refusal, no message).
      h.map.run(const MoveUp([0]));
      await h.settle();
      expect(find.byType(SnackBar), findsNothing);
      await h.fireDebounce();
      expect(h.updates, isEmpty);
    });
  });
}
