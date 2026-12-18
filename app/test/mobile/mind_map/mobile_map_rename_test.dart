// WI #373 (C3, Spec #349 R14, R54, L14, L16; board D3-02 at phone size;
// ruling D15): the central node is the note title on the phone too.
// Committing a changed central title goes through `renameOpenNote`: the
// pending body save first, then one title-only `PATCH /notes/<id>`; the nav
// bar's back label (the stack entry's title) and the central node follow.
// A duplicate (`title_conflict`) or another server title error shows inline
// (Key `mobile-map-title-error`, the phone chip 12 under the central card)
// and the node stays in edit mode; an empty commit and Esc restore the
// title and send nothing; offline a changed commit sends nothing and shows
// `Needs a connection to nas` inline. Invented note text only.
import 'dart:async';

import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';

import '../../support/font_fetch_hold.dart';
import '../../support/mobile_map_pump.dart';
import '../../support/wi373_map_edit.dart';

final _ios = TargetPlatformVariant.only(TargetPlatform.iOS);

/// Fails unless the title chip shows [message] 12 under the central card,
/// centred on it, while the central node is still edited with [typed].
void _expectChip(MobileMapRig rig, String message, String typed) {
  expect(rig.titleError, findsOneWidget);
  expect(rig.shows(message, under: rig.titleError), isTrue, reason: message);
  final chip = rig.tester.getRect(rig.titleError);
  // The central card as drawn: the field covers it while it is edited.
  final central = rig.tester.getRect(rig.editField);
  expect(chip.top - central.bottom, closeTo(12, 1.5), reason: '12 below');
  expect(chip.center.dx, closeTo(central.center.dx, 1.5), reason: 'centred');
  expect(chip.width, lessThanOrEqualTo(390 - 32 + 0.5), reason: 'max width');
  expect(rig.editField, findsOneWidget, reason: 'still in edit mode');
  expect(rig.editingKey, 'c');
  expect(rig.fieldText, typed);
}

void main() {
  holdFontFetches();

  group('AC10 renaming through the central node', () {
    testWidgets(
      'committing a changed central title sends the pending body save first then exactly one title PATCH',
      (tester) async {
        final rig = await pumpMobileMap(tester);
        // A node edit leaves a body save pending (the debounce has not run).
        await rig.editNode('3.1');
        await rig.type('Belém Tower at dusk');
        await rig.tapBar('done');
        expect(rig.patches(), isEmpty, reason: 'the save is still pending');

        await rig.editNode('c');
        await rig.type('Lisbon trip');
        await rig.pressReturn();

        final patches = rig.patches();
        expect(patches, hasLength(2), reason: 'the save, then the rename');
        expect(
          patches.first['content_md'],
          contains('  - Belém Tower at dusk\n'),
        );
        expect(patches.first['title'], isNot('Lisbon trip'));
        expect(
          patches.where((p) => p['title'] == 'Lisbon trip'),
          hasLength(1),
          reason: 'exactly one rename',
        );
        expect(patches.last['title'], 'Lisbon trip');
        expect(
          patches.last['content_md'],
          patches.first['content_md'],
          reason: 'title only: the stored body',
        );
        expect(rig.notes.notes[mobileMapId]!.title, 'Lisbon trip');
        expect(
          rig.notes.notes[mobileMapId]!.body,
          contains('  - Belém Tower at dusk\n'),
        );
        expect(rig.textOf('c'), 'Lisbon trip');
        expect(rig.editorState.title, 'Lisbon trip');
        expect(rig.state.top!.title, 'Lisbon trip', reason: 'the back label');
        expect(rig.editField, findsNothing, reason: 'the edit ended');
        expect(rig.titleError, findsNothing);
        await rig.fireDebounce();
        expect(rig.patches(), hasLength(2), reason: 'nothing more to save');
      },
      variant: _ios,
    );

    testWidgets(
      'the renamed title shows as the back label of a note opened from the map',
      (tester) async {
        final rig = await pumpMobileMap(tester);
        await rig.editNode('c');
        await rig.type('Lisbon trip');
        await rig.tapBar('done');
        expect(rig.notes.notes[mobileMapId]!.title, 'Lisbon trip');

        unawaited(rig.selection.open(mobileMapPackingId));
        await rig.settle();

        expect(
          find.descendant(
            of: rig.byKey('mobile-nav-back').hitTestable(),
            matching: find.text('Lisbon trip'),
          ),
          findsOneWidget,
        );
      },
      variant: _ios,
    );

    testWidgets('committing the central title unchanged sends nothing', (
      tester,
    ) async {
      final rig = await pumpMobileMap(tester);
      await rig.editNode('c');

      await rig.pressReturn();

      expect(rig.editField, findsNothing);
      await rig.fireDebounce();
      expect(rig.patches(), isEmpty);
      expect(rig.selectedKey, 'c');
    }, variant: _ios);
  });

  group('AC11 refused titles inline', () {
    testWidgets(
      'a duplicate central title shows A note called X already exists inline and stays in edit mode',
      (tester) async {
        final rig = await pumpMobileMap(tester);
        Wi373Server(rig);
        await rig.editNode('c');
        await rig.type(mobileMapPackingTitle);

        await rig.pressReturn();

        _expectChip(
          rig,
          wi373Taken(mobileMapPackingTitle),
          mobileMapPackingTitle,
        );
        expect(rig.patches(), hasLength(1), reason: 'the refused rename');
        expect(rig.notes.notes[mobileMapId]!.title, lisbonTitle);
        expect(rig.editorState.title, lisbonTitle);
        expect(rig.writeError, findsNothing, reason: 'inline, not an alert');
      },
      variant: _ios,
    );

    testWidgets(
      'a server title error for a bar in the title shows the server message inline',
      (tester) async {
        final rig = await pumpMobileMap(tester);
        Wi373Server(rig);
        await rig.editNode('c');
        await rig.type('a|b');

        await rig.tapBar('done');

        _expectChip(rig, wi373Forbidden('a|b'), 'a|b');
        expect(
          rig.shows('update failed', under: rig.titleError),
          isFalse,
          reason: 'no operation label',
        );
        expect(rig.notes.notes[mobileMapId]!.title, lisbonTitle);
      },
      variant: _ios,
    );

    testWidgets('after a refusal a free title commits and the chip goes', (
      tester,
    ) async {
      final rig = await pumpMobileMap(tester);
      Wi373Server(rig);
      await rig.editNode('c');
      await rig.type(mobileMapPackingTitle);
      await rig.pressReturn();
      expect(rig.titleError, findsOneWidget);

      await rig.type('Lisbon trip');
      await rig.pressReturn();

      expect(rig.titleError, findsNothing);
      expect(rig.editField, findsNothing);
      expect(rig.notes.notes[mobileMapId]!.title, 'Lisbon trip');
      expect(rig.textOf('c'), 'Lisbon trip');
    }, variant: _ios);
  });

  group('AC12 restoring the title', () {
    testWidgets(
      'committing an empty central title restores the previous title and sends no PATCH',
      (tester) async {
        final rig = await pumpMobileMap(tester);
        await rig.editNode('c');

        await rig.type('');
        await rig.pressReturn();

        expect(rig.editField, findsNothing);
        expect(rig.textOf('c'), lisbonTitle);
        expect(rig.editorState.title, lisbonTitle);
        expect(rig.titleError, findsNothing);
        await rig.fireDebounce();
        expect(rig.patches(), isEmpty);
        expect(rig.notes.notes[mobileMapId]!.title, lisbonTitle);
      },
      variant: _ios,
    );

    testWidgets(
      'Esc on a hardware keyboard while editing the central node restores the previous title and sends no PATCH',
      (tester) async {
        final rig = await pumpMobileMap(tester);
        await rig.editNode('c');
        await rig.type('Lisbon trip');

        await tester.sendKeyEvent(LogicalKeyboardKey.escape);
        await rig.settle();

        expect(rig.editField, findsNothing);
        expect(rig.textOf('c'), lisbonTitle);
        expect(rig.editorState.title, lisbonTitle);
        await rig.fireDebounce();
        expect(rig.patches(), isEmpty);
        expect(rig.notes.notes[mobileMapId]!.title, lisbonTitle);
      },
      variant: _ios,
    );

    testWidgets(
      'Esc after a duplicate central title removes the chip and restores the title',
      (tester) async {
        final rig = await pumpMobileMap(tester);
        Wi373Server(rig);
        await rig.editNode('c');
        await rig.type(mobileMapPackingTitle);
        await rig.pressReturn();
        expect(rig.titleError, findsOneWidget);

        await tester.sendKeyEvent(LogicalKeyboardKey.escape);
        await rig.settle();

        expect(rig.titleError, findsNothing);
        expect(rig.editField, findsNothing);
        expect(rig.textOf('c'), lisbonTitle);
        expect(rig.patches(), hasLength(1), reason: 'no second write');
      },
      variant: _ios,
    );
  });

  group('AC13 offline rename', () {
    testWidgets(
      'with the server unreachable a changed central title sends nothing and shows Needs a connection to nas inline',
      (tester) async {
        final rig = await pumpMobileMap(tester);
        await rig.editNode('c');
        await rig.goOffline();
        final before = rig.requests.length;

        await rig.type('Lisbon trip');
        await rig.pressReturn();

        _expectChip(rig, 'Needs a connection to nas', 'Lisbon trip');
        expect(
          rig.requests.skip(before).where((r) => r.method == 'PATCH'),
          isEmpty,
          reason: 'sends nothing',
        );
        expect(rig.editorState.title, lisbonTitle);
        expect(rig.notes.notes[mobileMapId]!.title, lisbonTitle);
      },
      variant: _ios,
    );
  });
}
