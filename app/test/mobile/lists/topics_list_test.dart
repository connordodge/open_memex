// WI #259 (B2, Spec #248 Req 27, 54-56; board A1.4; pack 259 "Topics";
// ruling Q7): the Topics tab, a read-only tree of the Smart Folders
// (`smartFolderTreeAsyncProvider`) and their Topic notes. Folders show
// their counts, a chevron expands or collapses a folder, a Topic note leaf
// opens its read view through MobileSelection, and nothing creates,
// renames, moves or deletes: no context menu, no long-press action, no
// swipe.
import 'package:flutter/rendering.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:open_memex_app/src/state/mobile/mobile_selection.dart';
import 'package:open_memex_app/src/theme/colors.dart';

import '../../support/font_fetch_hold.dart';
import '../../support/mobile_lists_rig.dart';
import '../../support/mobile_pump.dart';
import '../../support/mobile_shell_rig.dart';

final _ios = TargetPlatformVariant.only(TargetPlatform.iOS);

/// A lists rig on the Topics tab.
Future<ListsRig> _wi259Topics(
  WidgetTester tester, {
  bool empty = false,
  double? textScale,
}) async {
  final rig = await pumpListsShell(tester, empty: empty, textScale: textScale);
  await rig.tapTab(tester, MobileTab.topics);
  return rig;
}

/// Whether [text] is shown (painted and hit-testable).
bool _wi259Shown(String text) =>
    shown(find.text(text, findRichText: true)).evaluate().isNotEmpty;

/// Taps [folderId]'s chevron.
Future<void> _wi259Toggle(WidgetTester tester, String folderId) =>
    tapShown(tester, find.byKey(listsTopicsToggleKey(folderId)));

/// Expands [folderId] (whose first child shows [child]) unless it already
/// is.
Future<void> _wi259Expand(
  WidgetTester tester,
  String folderId,
  String child,
) async {
  if (_wi259Shown(child)) return;
  await _wi259Toggle(tester, folderId);
  expect(_wi259Shown(child), isTrue, reason: '$folderId expanded');
}

void main() {
  holdFontFetches();

  group('AC3 Topics tree', () {
    testWidgets(
      'root folders show with their topic counts Kitchen 5 Garden 3 and Books 4',
      (tester) async {
        await _wi259Topics(tester);

        for (final (id, name, count) in [
          (listsKitchen, 'Kitchen', '5'),
          (listsGarden, 'Garden', '3'),
          (listsBooks, 'Books', '4'),
        ]) {
          final row = shown(find.byKey(listsTopicsRowKey(id)));
          expect(row, findsOneWidget, reason: '$name row shown');
          final text = listsTextOf(tester, row);
          expect(text, contains(name));
          expect(text, contains(count), reason: '$name count');
          expect(
            find.descendant(
              of: row,
              matching: find.byKey(listsTopicsToggleKey(id)),
            ),
            findsOneWidget,
            reason: '$name has a chevron',
          );
        }
      },
      variant: _ios,
    );

    testWidgets(
      'tapping a folder chevron expands it to its subfolders and topic note leaves and tapping again collapses it',
      (tester) async {
        await _wi259Topics(tester);
        final kitchenOpen = _wi259Shown('Baking');

        await _wi259Toggle(tester, listsKitchen);
        expect(_wi259Shown('Baking'), !kitchenOpen);
        expect(_wi259Shown('Preserves'), !kitchenOpen);

        await _wi259Toggle(tester, listsKitchen);
        expect(_wi259Shown('Baking'), kitchenOpen);

        await _wi259Expand(tester, listsKitchen, 'Baking');
        final baking = shown(find.byKey(listsTopicsRowKey(listsBaking)));
        expect(listsTextOf(tester, baking), contains('3'));
        await _wi259Expand(tester, listsBaking, 'Sourdough starter');
        for (final title in [
          'Sourdough starter',
          'Bread baking',
          'Rye bread',
        ]) {
          expect(_wi259Shown(title), isTrue, reason: '$title leaf shown');
        }
        expect(
          find.byKey(listsTopicsToggleKey(listsSourdough)),
          findsNothing,
          reason: 'a Topic note is a leaf with no chevron',
        );

        await _wi259Toggle(tester, listsKitchen);
        expect(_wi259Shown('Baking'), isFalse);
        expect(_wi259Shown('Sourdough starter'), isFalse);
      },
      variant: _ios,
    );

    testWidgets('tapping Sourdough starter opens its read view', (
      tester,
    ) async {
      final rig = await _wi259Topics(tester);
      await _wi259Expand(tester, listsKitchen, 'Baking');
      await _wi259Expand(tester, listsBaking, 'Sourdough starter');

      await tapShown(
        tester,
        find.text('Sourdough starter', findRichText: true),
      );

      expect(rig.state.tab, MobileTab.topics);
      expect(rig.state.stackOf(MobileTab.topics).map((e) => e.noteId), [
        listsSourdough,
      ]);
      expect(shown(find.byKey(readStandInKey(listsSourdough))), findsOneWidget);
      expect(find.byKey(editorStandInKey(listsSourdough)), findsNothing);
    }, variant: _ios);

    testWidgets(
      'the Topics tree offers no context menu long-press action or swipe and writes nothing',
      (tester) async {
        final rig = await _wi259Topics(tester);
        await _wi259Expand(tester, listsGarden, 'Garden plan');
        final writes = rig.writes;
        final gardenRow = shown(find.byKey(listsTopicsRowKey(listsGarden)));
        Finder leaf() => shown(find.text('Garden plan', findRichText: true));

        expect(find.byType(Dismissible), findsNothing);
        expect(find.byType(LongPressDraggable), findsNothing);
        expect(find.byType(Draggable), findsNothing);

        void noMenu(String what) {
          expect(find.byType(PopupMenuItem), findsNothing, reason: what);
          expect(find.byType(MenuItemButton), findsNothing, reason: what);
          expect(find.byType(BottomSheet), findsNothing, reason: what);
          expect(find.byType(Dialog), findsNothing, reason: what);
          for (final word in ['Rename', 'Delete', 'Move', 'New Smart Folder']) {
            expect(find.textContaining(word), findsNothing, reason: word);
          }
        }

        await tester.longPress(gardenRow);
        await settleMobile(tester);
        noMenu('long-press on a folder');
        await _wi259Expand(tester, listsGarden, 'Garden plan');

        await tester.longPress(leaf());
        await settleMobile(tester);
        noMenu('long-press on a topic note');
        // A long press may end as a plain tap that opens the note.
        if (rig.state.stackOf(MobileTab.topics).isNotEmpty) {
          await rig.selection.pop();
          await settleMobile(tester);
        }
        await _wi259Expand(tester, listsGarden, 'Garden plan');

        await tester.fling(gardenRow, const Offset(-300, 0), 1000);
        await settleMobile(tester);
        await tester.fling(leaf(), const Offset(-300, 0), 1000);
        await settleMobile(tester);
        noMenu('a swipe');
        expect(
          shown(find.byKey(listsTopicsRowKey(listsGarden))),
          findsOneWidget,
        );
        expect(_wi259Shown('Garden plan'), isTrue);
        expect(rig.writes, writes, reason: 'no write request of any kind');
      },
      variant: _ios,
    );
  });

  group('AC12 Topics empty', () {
    testWidgets(
      'an empty vault shows No Smart Folders yet centred in fg2 with no error',
      (tester) async {
        await _wi259Topics(tester, empty: true);

        final empty = shown(find.text('No Smart Folders yet'));
        expect(empty, findsOneWidget);
        expect(textStyleOf(tester, empty).color, OmColors.fg2);
        expect(
          tester.getRect(empty).center.dx,
          moreOrLessEquals(390 / 2, epsilon: 1),
        );
        expect(find.textContaining('Not loaded'), findsNothing);
        expect(tester.takeException(), isNull);
      },
      variant: _ios,
    );
  });

  group('AC13 Topics at 200 percent', () {
    testWidgets(
      'at text scale 2.0 on 390x844 the expanded Topics tree lays out without overflow',
      (tester) async {
        await _wi259Topics(tester, textScale: 2.0);
        await _wi259Expand(tester, listsKitchen, 'Baking');
        await _wi259Expand(tester, listsBaking, 'Sourdough starter');

        expect(_wi259Shown('Kitchen'), isTrue);
        expect(tester.takeException(), isNull);
      },
      variant: _ios,
    );
  });

  group('AC14 Topics rows', () {
    testWidgets(
      'Topics folder and leaf rows are at least 44 tall with VoiceOver labels',
      (tester) async {
        final semantics = tester.ensureSemantics();
        await _wi259Topics(tester);
        await _wi259Expand(tester, listsGarden, 'Garden plan');

        final folder = listsSemanticsNode(RegExp(r'^Garden(?! plan)'));
        expect(folder.rect.height, greaterThanOrEqualTo(44 - 0.5));
        expect(
          tester
              .getSize(shown(find.byKey(listsTopicsRowKey(listsGarden))))
              .height,
          greaterThanOrEqualTo(44 - 0.5),
        );
        final toggle = shown(find.byKey(listsTopicsToggleKey(listsGarden)));
        expect(tester.getSize(toggle).height, greaterThanOrEqualTo(44 - 0.5));
        final leaf = listsSemanticsNode(RegExp(r'^Garden plan'));
        expect(
          leaf.getSemanticsData().hasAction(SemanticsAction.tap),
          isTrue,
          reason: 'the leaf opens for VoiceOver',
        );
        expect(leaf.rect.height, greaterThanOrEqualTo(44 - 0.5));
        semantics.dispose();
      },
      variant: _ios,
    );
  });
}
