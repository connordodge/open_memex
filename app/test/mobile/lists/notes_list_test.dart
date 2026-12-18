// WI #259 (B2, Spec #248 Req 28, 54-56; board A1.5; pack 259 "Notes";
// rulings Q1, Q7): the Notes tab. It lists `notesListAsyncProvider`'s
// notes (the desktop Notes pane's 200 most recently edited, daily notes and
// the Vault Guide included) under "Recently edited"; "A–Z" re-orders those
// same notes with no second request. The Vault Guide opens in the read view
// like any note. The nav bar's "+" shows only while the `onNewNote` slot
// (`mobileNewNoteSlotProvider`) is wired, and one tap calls it once.
import 'dart:ui' show Tristate;

import 'package:flutter/foundation.dart';
import 'package:flutter/rendering.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:lucide_icons_flutter/lucide_icons.dart';
import 'package:open_memex_app/src/mobile/lists/notes_list.dart';
import 'package:open_memex_app/src/state/mobile/mobile_selection.dart';
import 'package:open_memex_app/src/theme/colors.dart';

import '../../support/font_fetch_hold.dart';
import '../../support/mobile_lists_rig.dart';
import '../../support/mobile_pump.dart';
import '../../support/mobile_shell_rig.dart';

final _ios = TargetPlatformVariant.only(TargetPlatform.iOS);

/// A lists rig on the Notes tab.
Future<ListsRig> _wi259Notes(
  WidgetTester tester, {
  bool empty = false,
  double? textScale,
  MobileNewNote? onNewNote,
  // WI #263 (B6) wires the slot by default; true restores the unwired state.
  bool unwired = false,
}) async {
  final rig = await pumpListsShell(
    tester,
    empty: empty,
    textScale: textScale,
    overrides: [
      if (onNewNote != null)
        mobileNewNoteSlotProvider.overrideWithValue(onNewNote),
      if (unwired) mobileNewNoteSlotProvider.overrideWithValue(null),
    ],
  );
  await rig.tapTab(tester, MobileTab.notes);
  return rig;
}

/// The shown Notes row of [id].
Finder _wi259Row(String id) => shown(find.byKey(listsNotesRowKey(id)));

/// The ids of the shown Notes rows, top to bottom.
List<String> _wi259Order(WidgetTester tester) {
  final rows = [
    for (final id in listsTitles.keys)
      if (_wi259Row(id).evaluate().isNotEmpty)
        (id, tester.getRect(_wi259Row(id)).top),
  ]..sort((a, b) => a.$2.compareTo(b.$2));
  return [for (final (id, _) in rows) id];
}

/// The segment of the sort control reading [label].
Finder _wi259Segment(String label) => shown(
  find.descendant(
    of: find.byKey(listsNotesSortKey),
    matching: find.text(label, findRichText: true),
  ),
);

/// The `GET /notes` requests so far.
int _wi259NotesGets(ListsRig rig) => rig.gets('/notes');

void main() {
  holdFontFetches();

  group('AC4 Notes list', () {
    testWidgets(
      'the Notes list shows the notes of notesListAsyncProvider with daily notes and the Vault Guide under Recently edited',
      (tester) async {
        final rig = await _wi259Notes(tester);

        expect(_wi259Segment('Recently edited'), findsOneWidget);
        expect(_wi259Segment('A–Z'), findsOneWidget);
        expect(_wi259Order(tester), [
          for (final (id, _) in listsNotesRecent) id,
        ]);
        for (final (id, _) in listsNotesRecent) {
          expect(
            listsTextOf(tester, _wi259Row(id)),
            contains(listsTitles[id]),
            reason: '${listsTitles[id]} row title',
          );
        }
        final reads = rig.requests.where(
          (r) => r.method == 'GET' && r.url.path == '$listsApi/notes',
        );
        expect(reads, hasLength(1));
        expect(reads.single.url.queryParameters['limit'], '200');
      },
      variant: _ios,
    );

    testWidgets(
      'A-Z reorders the same notes alphabetically with no second request',
      (tester) async {
        final rig = await _wi259Notes(tester);
        final gets = _wi259NotesGets(rig);

        await tapShown(tester, _wi259Segment('A–Z'));

        expect(_wi259Order(tester), listsNotesAz);
        expect(_wi259NotesGets(rig), gets, reason: 'no second request');
      },
      variant: _ios,
    );

    testWidgets(
      'Recently edited again restores the server order with no request',
      (tester) async {
        final rig = await _wi259Notes(tester);
        final gets = _wi259NotesGets(rig);
        await tapShown(tester, _wi259Segment('A–Z'));

        await tapShown(tester, _wi259Segment('Recently edited'));

        expect(_wi259Order(tester), [
          for (final (id, _) in listsNotesRecent) id,
        ]);
        expect(_wi259NotesGets(rig), gets);
      },
      variant: _ios,
    );

    testWidgets('the Vault Guide opens in the read view like any note', (
      tester,
    ) async {
      final rig = await _wi259Notes(tester);

      await tapShown(tester, find.byKey(listsNotesRowKey(listsVaultGuide)));

      expect(rig.state.tab, MobileTab.notes);
      expect(rig.state.stackOf(MobileTab.notes).map((e) => e.noteId), [
        listsVaultGuide,
      ]);
      expect(
        shown(find.byKey(readStandInKey(listsVaultGuide))),
        findsOneWidget,
      );
      expect(find.byKey(editorStandInKey(listsVaultGuide)), findsNothing);
      expect(rig.noteGets(listsVaultGuide), 1);
    }, variant: _ios);

    testWidgets(
      'on the iPad a Notes row opens the note in the right column and the list stays',
      (tester) async {
        final rig = await pumpListsShell(tester, size: MobileSize.iPad);
        await rig.tapTab(tester, MobileTab.notes);
        final list = find.byKey(mobileListColumnKey);
        expect(
          find.descendant(of: list, matching: _wi259Row(listsVaultGuide)),
          findsOneWidget,
        );

        await tapShown(tester, find.byKey(listsNotesRowKey(listsVaultGuide)));
        await tapShown(tester, find.byKey(listsNotesRowKey(listsSourdough)));

        expect(rig.state.stackOf(MobileTab.notes).map((e) => e.noteId), [
          listsSourdough,
        ], reason: 'a list row replaces the right column note');
        expect(
          find.descendant(
            of: find.byKey(mobileNoteColumnKey),
            matching: shown(find.byKey(readStandInKey(listsSourdough))),
          ),
          findsOneWidget,
        );
        expect(
          find.descendant(of: list, matching: _wi259Row(listsVaultGuide)),
          findsOneWidget,
          reason: 'the list stays',
        );
        expect(tester.takeException(), isNull);
      },
      variant: _ios,
    );

    testWidgets('tapping a daily note in the Notes list opens its read view', (
      tester,
    ) async {
      final rig = await _wi259Notes(tester);

      await tapShown(tester, find.byKey(listsNotesRowKey(listsDay1129)));

      expect(rig.state.stackOf(MobileTab.notes).map((e) => e.noteId), [
        listsDay1129,
      ]);
      expect(shown(find.byKey(readStandInKey(listsDay1129))), findsOneWidget);
    }, variant: _ios);

    testWidgets(
      'with onNewNote wired the Notes nav bar shows plus and one tap calls the slot once',
      (tester) async {
        var calls = 0;
        await _wi259Notes(tester, onNewNote: (_) => calls++);

        final plus = shown(find.byKey(listsNotesNewKey));
        expect(plus, findsOneWidget);
        expect(
          find.descendant(of: plus, matching: find.byIcon(LucideIcons.plus)),
          findsOneWidget,
        );
        expect(
          find.ancestor(of: plus, matching: find.byKey(mobileNavBarKey)),
          findsOneWidget,
          reason: 'in the nav bar',
        );
        expect(calls, 0);

        await tapShown(tester, find.byKey(listsNotesNewKey));

        expect(calls, 1);
      },
      variant: _ios,
    );

    testWidgets('with onNewNote unwired the Notes nav bar has no plus', (
      tester,
    ) async {
      await _wi259Notes(tester, unwired: true);

      expect(find.byKey(listsNotesNewKey), findsNothing);
      expect(
        find.descendant(
          of: shownNavBar(),
          matching: find.byIcon(LucideIcons.plus),
        ),
        findsNothing,
      );
      expect(_wi259Row(listsVaultGuide), findsOneWidget);
    }, variant: _ios);

    testWidgets('the wired plus shows only on the Notes tab', (tester) async {
      final rig = await _wi259Notes(tester, onNewNote: (_) {});
      expect(shown(find.byKey(listsNotesNewKey)), findsOneWidget);

      await rig.tapTab(tester, MobileTab.days);

      expect(shown(find.byKey(listsNotesNewKey)), findsNothing);
    }, variant: _ios);
  });

  group('AC12 Notes empty', () {
    testWidgets(
      'an empty vault shows No notes yet centred in fg2 with no error',
      (tester) async {
        await _wi259Notes(tester, empty: true);

        final empty = shown(find.text('No notes yet'));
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

  group('AC13 Notes at 200 percent', () {
    testWidgets(
      'at text scale 2.0 on 390x844 the Notes list and its sort control lay out without overflow',
      (tester) async {
        await _wi259Notes(tester, textScale: 2.0);

        expect(find.byKey(listsNotesSortKey), findsOneWidget);
        expect(_wi259Row(listsDayToday), findsOneWidget);
        expect(
          tester.getRect(find.byKey(listsNotesSortKey)).right,
          lessThanOrEqualTo(390 + 0.5),
        );
        expect(tester.takeException(), isNull);
      },
      variant: _ios,
    );
  });

  group('AC14 Notes rows and sort control', () {
    testWidgets(
      'the sort control and Notes rows are at least 44 tall with VoiceOver labels and the selected segment marked',
      (tester) async {
        final semantics = tester.ensureSemantics();
        await _wi259Notes(tester);

        expect(find.byKey(listsNotesSortKey), findsOneWidget);
        expect(
          tester.getSize(find.byKey(listsNotesSortKey)).height,
          greaterThanOrEqualTo(44 - 0.5),
        );
        var recent = listsSemanticsNode(RegExp(r'^Recently edited'));
        var az = listsSemanticsNode(RegExp(r'^A–Z'));
        expect(recent.rect.height, greaterThanOrEqualTo(44 - 0.5));
        expect(az.rect.height, greaterThanOrEqualTo(44 - 0.5));
        expect(
          recent.getSemanticsData().flagsCollection.isSelected,
          Tristate.isTrue,
        );
        expect(
          az.getSemanticsData().flagsCollection.isSelected,
          isNot(Tristate.isTrue),
        );
        expect(az.getSemanticsData().hasAction(SemanticsAction.tap), isTrue);

        await tapShown(tester, _wi259Segment('A–Z'));
        recent = listsSemanticsNode(RegExp(r'^Recently edited'));
        az = listsSemanticsNode(RegExp(r'^A–Z'));
        expect(
          recent.getSemanticsData().flagsCollection.isSelected,
          isNot(Tristate.isTrue),
        );
        expect(
          az.getSemanticsData().flagsCollection.isSelected,
          Tristate.isTrue,
        );

        final row = listsSemanticsNode(RegExp(r'^Vault Guide'));
        expect(row.getSemanticsData().hasAction(SemanticsAction.tap), isTrue);
        expect(row.rect.height, greaterThanOrEqualTo(44 - 0.5));
        expect(
          tester.getSize(_wi259Row(listsVaultGuide)).height,
          greaterThanOrEqualTo(44 - 0.5),
        );
        semantics.dispose();
      },
      variant: _ios,
    );

    testWidgets(
      'the wired plus is 44 by 44 with the VoiceOver label New and the hint Opens a menu',
      (tester) async {
        final semantics = tester.ensureSemantics();
        await _wi259Notes(tester, onNewNote: (_) {});

        expect(shown(find.byKey(listsNotesNewKey)), findsOneWidget);
        final size = tester.getSize(shown(find.byKey(listsNotesNewKey)));
        expect(size.width, greaterThanOrEqualTo(44 - 0.5));
        expect(size.height, greaterThanOrEqualTo(44 - 0.5));
        // #373 (TEST-CHANGE, pack 373): the "+" opens the New menu.
        final node = listsSemanticsNode('New');
        expect(node.getSemanticsData().hasAction(SemanticsAction.tap), isTrue);
        expect(node.getSemanticsData().hint, 'Opens a menu');
        semantics.dispose();
      },
      variant: _ios,
    );
  });
}
