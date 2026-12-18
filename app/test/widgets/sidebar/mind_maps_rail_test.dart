// WI #361 (A7, Spec #349 R23, R74, R76, L36; boards D1, D3-18; pack 361
// "Sidebar section"): the sidebar's Mind maps section, after the Canvases
// rail: a `mind maps` header with the map count and `+ new`, then the rail
// (Key `mind-maps-rail`, rows `mind-map-row-<id>` 26 px high, at most six
// rows tall before it scrolls): the map glyph, the title, `edited <relative
// time>` (no node count, L36), the active map highlighted (surface4), a tap
// following `NoteTab(id)`. With no maps: `A central idea with branches,
// kept as a note.` and `+ New mind map`.
//
// Seams: `mind_map_entry_rig.dart` over A5's pump (FakeVaultDb with the
// pump's two maps and its text note, FakeClock at 2026-12-05 09:00), a
// TabsRecorder on the navigation seam. Pixel probes sit 4 px inside the row
// at an edge midpoint (D14a). Invented note text only.
import 'package:flutter/gestures.dart';
import 'package:flutter/semantics.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:lucide_icons_flutter/lucide_icons.dart';
import 'package:material_ui/material_ui.dart';
import 'package:open_memex_app/src/state/mind_map_view_providers.dart';
import 'package:open_memex_app/src/state/tabs_state.dart';
import 'package:open_memex_app/src/state/vault_state.dart';
import 'package:open_memex_app/src/widgets/sidebar/days_pane.dart';
import 'package:open_memex_app/src/theme/colors.dart';
import 'package:open_memex_app/src/widgets/atoms.dart';

import '../../support/fake_vault_db.dart';
import '../../support/font_fetch_hold.dart';
import '../../support/mind_map_entry_rig.dart';
import '../../support/recording_tabs.dart';

/// 2026-12-05 06:00: three hours before the pump's clock.
final _threeHoursAgo = DateTime(2026, 12, 5, 6).millisecondsSinceEpoch;

const _launchId = '01J9MAP00000000000000002361';
const _topicId = '01J9TOPIC000000000000000361';

/// A vault holding the map "Q1 product launch" (edited three hours before
/// the pump's clock) and [extra] more maps; the pump adds its own two maps
/// and its text note.
FakeVaultDb _vault({int extra = 0}) {
  final db = FakeVaultDb.v5()
    ..seedNote(
      id: _launchId,
      title: 'Q1 product launch',
      content: '- Pricing\n- Launch notes\n',
      role: 'mind-map',
      createdAt: _threeHoursAgo,
      updatedAt: _threeHoursAgo,
    );
  for (var i = 0; i < extra; i++) {
    db.seedNote(
      id: '01J9MAP0000000000000000${300 + i}',
      title: 'Reading list $i',
      content: '- Books\n',
      role: 'mind-map',
      createdAt: _threeHoursAgo - i,
      updatedAt: _threeHoursAgo - i,
    );
  }
  // A topic note is never a map.
  db.seedNote(
    id: _topicId,
    title: 'Travel',
    content: 'Places to go.\n',
    role: 'topic',
  );
  return db;
}

/// The colour 4 px inside [row]'s right edge, at its vertical middle.
Future<Color> _fill(MindMapHarness h, Finder row) {
  final r = h.tester.getRect(row);
  return h.pixel(Offset(r.right - 4, r.center.dy));
}

/// The `edited ...` words of map [id]'s row.
String _editedOf(MindMapHarness h, String id) => h.tester
    .widgetList<Text>(
      find.descendant(of: h.row(id), matching: find.byType(Text)),
    )
    .map((t) => t.data!)
    .firstWhere((t) => t.startsWith('edited '))
    .substring('edited '.length);

void main() {
  holdFontFetches();

  group('AC1 the Mind maps section (R74, D1)', () {
    testWidgets(
      'the mind maps header shows the map count and new below the canvases rail',
      (tester) async {
        final (h, _) = await pumpWi361(tester, vault: _vault());

        expect(h.mindMapsHeader, findsOneWidget);
        final header = tester.widget<PanelHeader>(h.mindMapsHeader);
        expect(header.count, 3, reason: 'three maps, the topic note left out');
        expect(header.action, '+ new');
        expect(header.onAction, isNotNull);
        expect(h.newAction, findsOneWidget);

        final canvases = tester.getRect(h.canvasesHeader);
        final maps = tester.getRect(h.mindMapsHeader);
        final noCanvases = tester.getRect(find.text('no canvases yet.'));
        expect(maps.top, greaterThanOrEqualTo(canvases.bottom));
        expect(
          maps.top,
          greaterThanOrEqualTo(noCanvases.bottom),
          reason: 'after the canvases rail',
        );
        expect(
          tester.getRect(h.rail).top,
          greaterThanOrEqualTo(maps.bottom),
          reason: 'the rail under its header',
        );
      },
    );

    testWidgets(
      'mind map rows are 26 px tall with the map glyph the title and the edited time and no node count',
      (tester) async {
        final (h, _) = await pumpWi361(tester, vault: _vault());

        for (final id in [_launchId, mindMapPumpId, mindMapPumpOtherMapId]) {
          expect(h.row(id), findsOneWidget, reason: id);
          expect(tester.getSize(h.row(id)).height, closeTo(26, 0.5));
          final glyph = find.descendant(
            of: h.row(id),
            matching: find.byIcon(LucideIcons.network),
          );
          expect(glyph, findsOneWidget, reason: 'the map glyph on $id');
          expect(tester.getSize(glyph), const Size(13, 13));
          expect(
            find.descendant(
              of: h.row(id),
              matching: find.byIcon(LucideIcons.fileText),
            ),
            findsNothing,
          );
        }
        expect(h.shows('Q1 product launch', under: h.row(_launchId)), isTrue);
        expect(
          h.shows('Garden plan', under: h.row(mindMapPumpOtherMapId)),
          isTrue,
        );
        expect(
          h.shows('edited 3 hours ago', under: h.row(_launchId)),
          isTrue,
          reason: 'L36: the edited time from the injected clock',
        );
        // L36: no node count (Q1 product launch has 2 nodes).
        expect(
          h.textUnder(h.row(_launchId)).replaceAll('edited3hoursago', ''),
          isNot(contains('2')),
        );
        expect(h.row('01J9TOPIC000000000000000361'), findsNothing);
        expect(h.row(mindMapPumpTextId), findsNothing);
      },
    );

    testWidgets('seven maps give a 156 px rail that scrolls', (tester) async {
      final (h, _) = await pumpWi361(tester, vault: _vault(extra: 4));

      expect(h.mindMapsHeader, findsOneWidget);
      expect(h.rail, findsOneWidget);
      expect(
        tester.widget<PanelHeader>(h.mindMapsHeader).count,
        7,
        reason: 'the pump two, Q1 product launch and four more',
      );
      expect(tester.getSize(h.rail).height, closeTo(156, 0.5));
      final scrollable = find.descendant(
        of: h.rail,
        matching: find.byType(Scrollable),
      );
      expect(scrollable, findsWidgets);
      final position = tester.state<ScrollableState>(scrollable.first).position;
      expect(position.maxScrollExtent, closeTo(26, 0.5), reason: 'one row');
    });

    testWidgets('three maps give a rail three rows tall that does not scroll', (
      tester,
    ) async {
      final (h, _) = await pumpWi361(tester, vault: _vault());

      expect(h.rail, findsOneWidget);
      expect(tester.getSize(h.rail).height, closeTo(78, 0.5));
      final scrollable = find.descendant(
        of: h.rail,
        matching: find.byType(Scrollable),
      );
      if (scrollable.evaluate().isNotEmpty) {
        final position = tester
            .state<ScrollableState>(scrollable.first)
            .position;
        expect(position.maxScrollExtent, 0);
      }
    });

    testWidgets(
      'the active map row is highlighted and tapping a row follows the map note tab',
      (tester) async {
        final recorder = TabsRecorder();
        final (h, _) = await pumpWi361(
          tester,
          vault: _vault(),
          overrides: [recorder.override],
        );
        await h.openTab(const NoteTab(mindMapPumpId));
        expect(h.row(mindMapPumpId), findsOneWidget);
        expect(h.row(mindMapPumpOtherMapId), findsOneWidget);

        expect(await _fill(h, h.row(mindMapPumpId)), OmColors.surface4);
        expect(await _fill(h, h.row(mindMapPumpOtherMapId)), OmColors.surface1);
        expect(
          h.shows('Weekend in Porto', under: h.row(mindMapPumpId)),
          isTrue,
        );

        recorder.followed.clear();
        await tester.tap(
          h.row(mindMapPumpOtherMapId),
          kind: PointerDeviceKind.mouse,
        );
        await h.settle();

        expect(recorder.followed, [const NoteTab(mindMapPumpOtherMapId)]);
        expect(h.tabState.activeTab, const NoteTab(mindMapPumpOtherMapId));
        expect(h.tabState.tabs, hasLength(1), reason: 'the same tab');
        expect(await _fill(h, h.row(mindMapPumpOtherMapId)), OmColors.surface4);
        expect(await _fill(h, h.row(mindMapPumpId)), OmColors.surface1);
      },
    );
  });

  group('AC1 a row reads as one button (R74, verify)', () {
    testWidgets(
      'a mind map row hovers to surface3 and the active row stays surface4',
      (tester) async {
        final (h, _) = await pumpWi361(tester, vault: _vault());
        await h.openTab(const NoteTab(mindMapPumpId));
        final other = h.row(mindMapPumpOtherMapId);
        expect(await _fill(h, other), OmColors.surface1, reason: 'at rest');

        final mouse = await tester.createGesture(kind: PointerDeviceKind.mouse);
        addTearDown(mouse.removePointer);
        await mouse.moveTo(tester.getRect(other).center);
        await h.settle();

        expect(await _fill(h, other), OmColors.surface3, reason: 'hovered');

        await mouse.moveTo(tester.getRect(h.row(mindMapPumpId)).center);
        await h.settle();

        expect(await _fill(h, other), OmColors.surface1, reason: 'left');
        expect(
          await _fill(h, h.row(mindMapPumpId)),
          OmColors.surface4,
          reason: 'the active row keeps its fill under the pointer',
        );
      },
    );

    testWidgets(
      'a mind map row is one selected-when-active button leaf with its title and edited time',
      (tester) async {
        final handle = tester.ensureSemantics();
        final recorder = TabsRecorder();
        final (h, _) = await pumpWi361(
          tester,
          vault: _vault(),
          overrides: [recorder.override],
        );
        await h.openTab(const NoteTab(mindMapPumpId));
        SemanticsNode node(String id) => tester.getSemantics(
          find
              .ancestor(
                of: h.row(id),
                matching: find.byWidgetPredicate(
                  (w) => w is Semantics && w.properties.button == true,
                ),
              )
              .first,
        );

        final active = node(mindMapPumpId);
        final idle = node(_launchId);

        expect(
          active.label,
          'Weekend in Porto, edited ${_editedOf(h, mindMapPumpId)}',
        );
        for (final n in [active, idle]) {
          final flags = n.getSemanticsData().flagsCollection;
          expect(flags.isButton, true, reason: 'a row is a button');
        }
        expect(
          active.getSemanticsData().flagsCollection.isSelected.name,
          'isTrue',
        );
        expect(
          idle.getSemanticsData().flagsCollection.isSelected.name,
          'isFalse',
        );
        expect(idle.label, 'Q1 product launch, edited 3 hours ago');
        expect(idle.childrenCount, 0, reason: 'a leaf: children excluded');
        expect(active.childrenCount, 0);

        // A screen reader can activate it (review r1 F6): the leaf keeps the
        // tap action and it follows the map.
        for (final n in [active, idle]) {
          expect(
            n.getSemanticsData().hasAction(SemanticsAction.tap),
            isTrue,
            reason: 'a button with a tap action',
          );
        }
        recorder.followed.clear();
        tester.semantics.tap(
          find.semantics.byLabel('Q1 product launch, edited 3 hours ago'),
        );
        await h.settle();
        expect(recorder.followed, [const NoteTab(_launchId)]);
        handle.dispose();
      },
    );

    testWidgets(
      'the active mind map row draws its title and glyph in fg0 and the others in fg1',
      (tester) async {
        final (h, _) = await pumpWi361(tester, vault: _vault());
        await h.openTab(const NoteTab(mindMapPumpId));
        Color title(String id, String text) => tester
            .widget<Text>(
              find.descendant(of: h.row(id), matching: find.text(text)),
            )
            .style!
            .color!;
        Color glyph(String id) => tester
            .widget<Icon>(
              find.descendant(
                of: h.row(id),
                matching: find.byIcon(LucideIcons.network),
              ),
            )
            .color!;

        expect(title(mindMapPumpId, 'Weekend in Porto'), OmColors.fg0);
        expect(glyph(mindMapPumpId), OmColors.fg0);
        expect(title(_launchId, 'Q1 product launch'), OmColors.fg1);
        expect(glyph(_launchId), OmColors.fg1);
        expect(
          title(_launchId, 'edited 3 hours ago'),
          OmColors.fg2,
          reason: 'the edited time stays fg2',
        );
      },
    );
  });

  group('AC2 no maps yet (R74, D3-18)', () {
    testWidgets(
      'with no maps the section shows the empty line and New mind map opens the new map tab',
      (tester) async {
        final (h, _) = await pumpWi361(tester);
        await h.dropMaps();

        expect(h.mindMapsHeader, findsOneWidget, reason: 'the section stays');
        expect(tester.widget<PanelHeader>(h.mindMapsHeader).count, 0);
        expect(h.rail, findsNothing);
        expect(
          h.shows('A central idea with branches, kept as a note.'),
          isTrue,
        );
        expect(h.emptyNew, findsOneWidget);
        final line = tester.getRect(
          find.textContaining('A central idea with branches'),
        );
        expect(
          tester.getRect(h.emptyNew).top,
          greaterThan(line.top),
          reason: 'the link under the line',
        );

        await tester.tap(h.emptyNew);
        await h.settle();

        expect(h.view, findsOneWidget);
        expect(h.onVirtualMap, isTrue);
        expect(h.editField, findsOneWidget);
        expect(h.adds, isEmpty);
      },
    );
  });

  group('AC18 a map opened from the sidebar (R23)', () {
    testWidgets('opening a map from its sidebar row lands in Map view', (
      tester,
    ) async {
      final (h, _) = await pumpWi361(tester, vault: _vault());
      await h.openTab(const NoteTab(mindMapPumpTextId));
      expect(h.row(_launchId), findsOneWidget);

      await tester.tap(h.row(_launchId), kind: PointerDeviceKind.mouse);
      await h.settle();

      expect(h.tabState.activeTab, const NoteTab(_launchId));
      expect(h.view, findsOneWidget, reason: 'the Map view, not the editor');
      expect(h.modeOf(const NoteTab(_launchId)), MindMapViewMode.map);
      expect(h.of(_launchId).node('0'), findsOneWidget);
    });
  });

  group('AC3 the rail keeps only maps (R74, TD8, review r1 F7)', () {
    testWidgets(
      'the rail lists only role mind-map rows when the server ignores the role filter',
      (tester) async {
        final (h, _) = await pumpWi361(tester, vault: _vault());
        // An older server ignores `?role=` and answers every note: the
        // topic note "Travel", the plain notes and the maps.
        h.notes.listIgnoresRole = true;
        h.container.read(vaultRevisionProvider.notifier).state++;
        await h.settle();

        expect(
          tester.widget<PanelHeader>(h.mindMapsHeader).count,
          3,
          reason: 'only the three maps count',
        );
        for (final id in [_launchId, mindMapPumpId, mindMapPumpOtherMapId]) {
          expect(h.row(id), findsOneWidget, reason: 'a map row: $id');
        }
        expect(h.row(mindMapPumpTextId), findsNothing, reason: 'no role');
        expect(h.row(_topicId), findsNothing, reason: 'a topic is no map');
        expect(h.shows('Packing list', under: h.rail), isFalse);
        expect(h.shows('Travel', under: h.rail), isFalse);
      },
    );
  });

  group('AC1 a short window (R74, review r1 F5)', () {
    for (final (name, height) in <(String, double)>[
      (
        'with ten maps in a 560 px window the rail gives up rows without overflow and the list keeps three',
        560,
      ),
      (
        'with ten maps in a 620 px window the rail gives up rows without overflow and the list keeps three',
        620,
      ),
      (
        'with ten maps in a 700 px window the rail gives up rows without overflow and the list keeps three',
        700,
      ),
      (
        'with ten maps in a 760 px window the rail gives up rows without overflow and the list keeps three',
        760,
      ),
    ]) {
      testWidgets(name, (tester) async {
        final (h, _) = await pumpWi361(
          tester,
          vault: _vault(extra: 7),
          surfaceSize: Size(1440, height),
        );

        expect(tester.takeException(), isNull, reason: 'no overflow');
        expect(tester.widget<PanelHeader>(h.mindMapsHeader).count, 10);
        final rail = tester.getSize(h.rail).height;
        expect(rail, greaterThanOrEqualTo(26 - 0.5), reason: 'one row');
        expect(rail, lessThanOrEqualTo(156 + 0.5));
        expect(
          tester.getSize(find.byType(DaysPane)).height,
          greaterThanOrEqualTo(78 - 0.5),
          reason: 'the list under the rail keeps three 26 px rows',
        );
        expect(
          tester.getRect(find.byType(DaysPane)).bottom,
          lessThanOrEqualTo(height + 0.5),
        );
      });
    }

    testWidgets('with ten maps in a tall window the rail keeps six rows', (
      tester,
    ) async {
      final (h, _) = await pumpWi361(
        tester,
        vault: _vault(extra: 7),
        surfaceSize: const Size(1440, 1200),
      );

      expect(tester.takeException(), isNull);
      expect(tester.getSize(h.rail).height, closeTo(156, 0.5));
    });
  });

  group('AC1 the rail keeps the pane its room (R74, verify r2)', () {
    Future<(double, double)> railAndPane(WidgetTester tester, double h) async {
      final (hh, _) = await pumpWi361(
        tester,
        vault: _vault(extra: 7),
        surfaceSize: Size(1440, h),
      );
      expect(tester.takeException(), isNull, reason: 'no overflow at $h');
      return (
        tester.getSize(hh.rail).height,
        tester.getSize(find.byType(DaysPane)).height,
      );
    }

    // At 560 and 620 px the cap is what holds the pane at AgentFooter's 120
    // px: the rail gives up rows (58.25 and 118.25 px, partial rows scroll).
    for (final (name, height, rail) in <(String, double, double)>[
      (
        'with ten maps in a 560 px window the rail is capped so the pane keeps 120 px',
        560,
        58.25,
      ),
      (
        'with ten maps in a 620 px window the rail is capped so the pane keeps 120 px',
        620,
        118.25,
      ),
    ]) {
      testWidgets(name, (tester) async {
        final (r, pane) = await railAndPane(tester, height);

        expect(r, closeTo(rail, 1), reason: 'the rail gave up rows');
        expect(r, lessThan(156 - 1), reason: 'below its own cap');
        expect(pane, greaterThanOrEqualTo(120 - 0.5), reason: 'the pane');
        expect(pane, lessThan(120 + 1), reason: 'the rail took the rest');
      });
    }

    testWidgets(
      'with ten maps in a 500 px window the rail never goes under one 26 px row',
      (tester) async {
        final (r, _) = await railAndPane(tester, 500);

        expect(r, closeTo(26, 0.5));
      },
    );

    testWidgets(
      'with ten maps in a 700 px window the cap does not bind and the rail keeps its 156 px',
      (tester) async {
        final (r, pane) = await railAndPane(tester, 700);

        expect(r, closeTo(156, 0.5));
        expect(pane, greaterThanOrEqualTo(120 - 0.5));
      },
    );

    testWidgets(
      'the empty state keeps its full height in a short window and the cap never squeezes it',
      (tester) async {
        final (tall, _) = await pumpWi361(tester);
        await tall.dropMaps();
        final full = tester.getRect(tall.emptyNew).height;
        final line = find.textContaining('A central idea with branches');
        final fullLine = tester.getRect(line).height;

        // The window shrinks under the same pump: the empty state is not
        // capped (it does not scroll), so its box keeps its height.
        tester.view.physicalSize = const Size(1440, 520);
        await tall.settle();

        expect(tester.takeException(), isNull);
        expect(tester.getRect(tall.emptyNew).height, closeTo(full, 0.5));
        expect(tester.getRect(line).height, closeTo(fullLine, 0.5));
      },
    );
  });
}
