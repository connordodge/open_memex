// WI #361 (A7, Spec #349 R23, R76; boards D1, D3-19; pack 361 "Map icon",
// "Tab chip"; lead ruling 2026-12-06): the map icon wherever the desktop
// lists notes: Lucide `network` on a map note tab's chip (12 px, as the
// virtual map's), on a map's Command palette result and the New mind map
// command (14 px), and on a map's `[[` suggestion row; other notes keep
// `fileText`. (The sidebar rows: mind_maps_rail_test.dart.) A map opened
// from its palette result lands in Map view (R23).
//
// Seams: `mind_map_entry_rig.dart` (workspace over A5's pump),
// `palette_pump.dart` (rows in a palette host), `editor_scope.dart` (the
// `[[` popover over a titles list). Invented note text only.
import 'package:flutter/gestures.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:lucide_icons_flutter/lucide_icons.dart';
import 'package:material_ui/material_ui.dart';
import 'package:open_memex_app/src/db.dart';
import 'package:open_memex_app/src/state/command_palette_state.dart';
import 'package:open_memex_app/src/state/mind_map_view_providers.dart';
import 'package:open_memex_app/src/state/tabs_state.dart';
import 'package:open_memex_app/src/theme/colors.dart';
import 'package:open_memex_app/src/widgets/command_palette/palette_row.dart';
import 'package:open_memex_app/src/widgets/wikilink_autocomplete.dart';

import '../../support/editor_scope.dart';
import '../../support/fake_vault_db.dart';
import '../../support/font_fetch_hold.dart';
import '../../support/mind_map_entry_rig.dart';
import '../../support/palette_pump.dart';

Finder _icon(Finder of, IconData icon) =>
    find.descendant(of: of, matching: find.byIcon(icon));

NoteItem _noteItem(String id, String title, PaletteNoteKind kind) => NoteItem(
  noteId: [id].join(),
  kind: kind,
  title: [title].join(),
  meta: 'note · 2 h ago',
  matched: const [],
);

Finder _rowOf(PaletteItem item) => find.byWidgetPredicate(
  (w) => w is PaletteRow && identical(w.item, item),
  description: 'PaletteRow(${item.title})',
);

void main() {
  holdFontFetches();

  group('AC17 the map icon (R76)', () {
    testWidgets(
      'a map note tab chip shows the network glyph at 12 px and a text note chip keeps fileText',
      (tester) async {
        final (h, _) = await pumpWi361(tester);
        await h.openTab(const NoteTab(mindMapPumpTextId));
        await h.openTab(const NoteTab(mindMapPumpId));

        final mapChip = h.byKey('tab-${const NoteTab(mindMapPumpId).tabId}');
        final textChip = h.byKey(
          'tab-${const NoteTab(mindMapPumpTextId).tabId}',
        );
        expect(mapChip, findsOneWidget);
        expect(textChip, findsOneWidget);

        expect(_icon(mapChip, LucideIcons.network), findsOneWidget);
        expect(
          tester.getSize(_icon(mapChip, LucideIcons.network)),
          const Size(12, 12),
        );
        expect(_icon(mapChip, LucideIcons.fileText), findsNothing);
        expect(_icon(textChip, LucideIcons.fileText), findsOneWidget);
        expect(_icon(textChip, LucideIcons.network), findsNothing);
        expect(h.shows(wi361SeededTitle, under: mapChip), isTrue);
      },
    );

    testWidgets(
      'a map note tab chip shows the network glyph although the sidebar list does not hold the map',
      (tester) async {
        final vault = FakeVaultDb.v5();
        // 200 maps edited later than the pump's: the sidebar list (the
        // newest 200) no longer holds the pump's map.
        for (var i = 0; i < 200; i++) {
          vault.seedNote(
            id: '01J9MAPBULK0000000000${1000 + i}',
            title: 'Reading list $i',
            content: '- Books\n',
            role: 'mind-map',
            createdAt: 1790000000000 + i,
            updatedAt: 1790000000000 + i,
          );
        }
        final (h, _) = await pumpWi361(tester, vault: vault);
        await h.openTab(const NoteTab(mindMapPumpTextId));
        await h.openTab(const NoteTab(mindMapPumpId));
        expect(
          h.row(mindMapPumpId),
          findsNothing,
          reason: 'the sidebar list has no row for the map',
        );

        final mapChip = h.byKey('tab-${const NoteTab(mindMapPumpId).tabId}');
        expect(_icon(mapChip, LucideIcons.network), findsOneWidget);
        expect(_icon(mapChip, LucideIcons.fileText), findsNothing);
        final textChip = h.byKey(
          'tab-${const NoteTab(mindMapPumpTextId).tabId}',
        );
        expect(_icon(textChip, LucideIcons.fileText), findsOneWidget);
      },
    );

    testWidgets(
      'the new map tab chip reads New mind map with the network glyph',
      (tester) async {
        final (h, _) = await pumpWi361(tester);
        await h.openTab(const NoteTab(mindMapPumpTextId));
        await h.tapNew();
        expect(h.onVirtualMap, isTrue);

        expect(h.shows('New mind map', under: h.activeChip), isTrue);
        expect(_icon(h.activeChip, LucideIcons.network), findsOneWidget);
        expect(_icon(h.activeChip, LucideIcons.fileText), findsNothing);
      },
    );

    testWidgets(
      'a palette mind map result and the New mind map command show the network glyph and a note result keeps fileText',
      (tester) async {
        final map = _noteItem('m1', 'Trip to Lisbon', PaletteNoteKind.mindMap);
        final note = _noteItem('n1', 'Packing list', PaletteNoteKind.note);
        final command = CommandItem(
          PaletteCommand.newMindMap,
          label: ['New mind map'].join(),
        );
        await pumpPaletteHost(
          tester,
          child: Align(
            alignment: Alignment.topLeft,
            child: SizedBox(
              width: 387,
              child: Column(
                mainAxisSize: MainAxisSize.min,
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  PaletteRow(item: command, selected: false),
                  PaletteRow(item: map, selected: false),
                  PaletteRow(item: note, selected: false),
                ],
              ),
            ),
          ),
        );

        for (final item in <PaletteItem>[command, map]) {
          final glyph = _icon(_rowOf(item), LucideIcons.network);
          expect(glyph, findsOneWidget, reason: item.title);
          expect(tester.getSize(glyph), const Size(14, 14));
          final icon = tester.widget<Icon>(glyph);
          expect(icon.color, OmColors.fg2, reason: item.title);
        }
        expect(_icon(_rowOf(map), LucideIcons.fileText), findsNothing);
        expect(_icon(_rowOf(note), LucideIcons.fileText), findsOneWidget);
        expect(_icon(_rowOf(note), LucideIcons.network), findsNothing);
      },
    );

    testWidgets(
      'a mind map title in the wikilink suggestions shows the network glyph and a note keeps fileText',
      (tester) async {
        final controller = TextEditingController();
        addTearDown(controller.dispose);
        await pumpEditorScoped(
          tester,
          MaterialApp(
            home: Scaffold(
              body: WikilinkAutocomplete(
                controller: controller,
                caretLocator: () => const Offset(20, 20),
                onNoteCreatedSelect: (_) {},
              ),
            ),
          ),
          titles: [
            NoteTitle(
              id: 'm1',
              title: 'Trip to Lisbon',
              updatedAt: 2,
              role: ['mind', 'map'].join('-'),
            ),
            NoteTitle(id: 'n1', title: 'Trip budget', updatedAt: 1),
            NoteTitle(id: 't1', title: 'Trips', updatedAt: 0, role: 'topic'),
          ],
        );
        await tester.pumpAndSettle();

        controller.value = const TextEditingValue(
          text: '[[Trip',
          selection: TextSelection.collapsed(offset: 6),
        );
        await tester.pumpAndSettle();

        final map = find.byKey(
          const Key('wikilink-popover-item-Trip to Lisbon'),
        );
        final note = find.byKey(const Key('wikilink-popover-item-Trip budget'));
        final topic = find.byKey(const Key('wikilink-popover-item-Trips'));
        expect(map, findsOneWidget);
        expect(note, findsOneWidget);
        expect(topic, findsOneWidget);
        expect(_icon(map, LucideIcons.network), findsOneWidget);
        expect(_icon(map, LucideIcons.fileText), findsNothing);
        expect(_icon(note, LucideIcons.fileText), findsOneWidget);
        expect(_icon(note, LucideIcons.network), findsNothing);
        expect(_icon(topic, LucideIcons.fileText), findsOneWidget);
      },
    );
  });

  group('AC18 a map opened from the palette (R23)', () {
    testWidgets('opening a map from its palette result lands in Map view', (
      tester,
    ) async {
      final (h, _) = await pumpWi361(tester);
      await h.openTab(const NoteTab(mindMapPumpTextId));
      await h.openPalette();
      await tester.enterText(find.byKey(PaletteKeys.input), 'Garden');
      await h.settle();
      final row = find.byWidgetPredicate(
        (w) =>
            w is PaletteRow &&
            w.item is NoteItem &&
            (w.item as NoteItem).noteId == mindMapPumpOtherMapId,
        description: 'the Garden plan result',
      );
      expect(row, findsOneWidget);
      await tester.ensureVisible(row);
      await h.settle();

      await tester.tap(row, kind: PointerDeviceKind.mouse);
      await h.settle();

      expect(h.tabState.activeTab, const NoteTab(mindMapPumpOtherMapId));
      expect(h.view, findsOneWidget, reason: 'the Map view, not the editor');
      expect(
        h.modeOf(const NoteTab(mindMapPumpOtherMapId)),
        MindMapViewMode.map,
      );
    });
  });
}
