// WI #373 (C3, Spec #349 R7, R14, R26-R28, R44, R47, R53, R61, R62; boards
// P4; rulings D14, D15): editing a node on the phone. A tap on the selected
// node (or a double tap on any node) puts `mind-map-edit-field` over its
// card, focused, caret at the end, keyboard up; the accessory bar (Child,
// Sibling, link, task, Done) shows while a node is edited; Return and Done
// end the edit like desktop Return; Child and Sibling end it and add a node
// in edit mode; an empty new node is removed with no undo step; pasted line
// breaks become spaces; `[[` opens the LINK TO NOTE panel; the task key
// writes `- [ ] `; a server change during an edit applies once when it ends.
// Through C2's pump (D14) with the real edit slot (#373 fills it).
// Invented note text only.
import 'dart:ui' show SemanticsAction, Tristate;

import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:lucide_icons_flutter/lucide_icons.dart';
import 'package:material_ui/material_ui.dart';
import 'package:open_memex_app/src/mobile/mind_map/mobile_map_slots.dart';
import 'package:open_memex_app/src/state/mind_map_controller.dart';
import 'package:open_memex_app/src/state/mind_map_view_providers.dart'
    show MindMapViewport;

import '../../support/font_fetch_hold.dart';
import '../../support/mobile_map_pump.dart';
import '../../support/wi373_map_edit.dart';

final _ios = TargetPlatformVariant.only(TargetPlatform.iOS);

/// Fails unless the edit field lies over node [path]'s card box.
void _expectOverCard(MobileMapRig rig, String path) {
  final field = rig.tester.getRect(rig.editField);
  final card = rig.rectOf(path);
  expect(field.left, closeTo(card.left, 1), reason: 'field over $path');
  expect(field.top, closeTo(card.top, 1), reason: 'field over $path');
  expect(field.width, closeTo(card.width, 1), reason: 'field over $path');
  expect(field.height, closeTo(card.height, 1), reason: 'field over $path');
}

void main() {
  holdFontFetches();

  test('the edit slot is filled by default', () {
    final c = ProviderContainer();
    addTearDown(c.dispose);
    expect(c.read(mobileMapEditSlotProvider), isNotNull);
  });

  group('AC1 edit entry', () {
    testWidgets(
      'a tap on the selected node shows the edit field over its card focused with its text and the caret at the end',
      (tester) async {
        final rig = await pumpMobileMap(tester);
        await rig.selectNode('2.1');
        expect(rig.editField, findsNothing);
        expect(rig.keyboardUp, isFalse);

        await tapMapNode(tester, '2.1');

        expect(rig.editField, findsOneWidget);
        expect(rig.editingKey, '2.1');
        expect(rig.selectedKey, '2.1');
        _expectOverCard(rig, '2.1');
        expect(rig.fieldText, 'Time Out Market');
        expect(
          rig.fieldSelection,
          const TextSelection.collapsed(offset: 'Time Out Market'.length),
        );
        expect(rig.fieldFocused, isTrue);
        expect(rig.keyboardUp, isTrue);
      },
      variant: _ios,
    );

    testWidgets(
      'a double tap on an unselected node selects it on the first tap and edits it on the second',
      (tester) async {
        final rig = await pumpMobileMap(tester);
        await rig.actualSizeOn('3.1');
        expect(rig.ms().selection, isNull);
        final at = rig.rectOf('3.1').center;

        await tester.tapAt(at);
        await tester.pump(const Duration(milliseconds: 60));
        expect(rig.ms().selection, [3, 1], reason: 'the first tap selects');
        expect(rig.editField, findsNothing);
        expect(rig.ms().editing, isNull);
        await tester.tapAt(at);
        await rig.settle();

        expect(rig.editingKey, '3.1');
        expect(rig.fieldText, 'Belém Tower');
        expect(rig.fieldFocused, isTrue);
        _expectOverCard(rig, '3.1');
      },
      variant: _ios,
    );

    testWidgets('a tap on the selected central node edits the title', (
      tester,
    ) async {
      final rig = await pumpMobileMap(tester);
      await rig.editNode('c');

      expect(rig.editField, findsOneWidget);
      expect(rig.fieldText, lisbonTitle);
      expect(
        rig.fieldSelection,
        const TextSelection.collapsed(offset: lisbonTitle.length),
      );
      expect(rig.fieldFocused, isTrue);
      _expectOverCard(rig, 'c');
    }, variant: _ios);
  });

  group('AC2 the accessory bar', () {
    testWidgets(
      'while a node is edited the accessory bar shows Child Sibling link task and Done and it is gone once editing ends',
      (tester) async {
        final rig = await pumpMobileMap(tester);
        await rig.selectNode('2.1');
        for (final name in wi373BarKeys) {
          expect(rig.barKey(name), findsNothing, reason: '$name before');
        }

        await tapMapNode(tester, '2.1');

        for (final name in wi373BarKeys) {
          expect(rig.barKey(name).hitTestable(), findsOneWidget, reason: name);
        }
        expect(rig.textsUnder(rig.barKey('child')), contains('Child'));
        expect(rig.textsUnder(rig.barKey('sibling')), contains('Sibling'));
        expect(rig.textsUnder(rig.barKey('done')), contains('Done'));
        expect(
          rig.hasGlyph(rig.barKey('child'), LucideIcons.cornerDownRight),
          isTrue,
        );
        expect(
          rig.hasGlyph(rig.barKey('sibling'), LucideIcons.arrowDown),
          isTrue,
        );
        expect(rig.hasGlyph(rig.barKey('link'), LucideIcons.link), isTrue);
        expect(
          rig.hasGlyph(rig.barKey('task'), LucideIcons.squareCheck),
          isTrue,
        );
        // Left to right in the bar's order.
        final lefts = [
          for (final name in wi373BarKeys)
            tester.getRect(rig.barKey(name)).left,
        ];
        expect(lefts, orderedEquals([...lefts]..sort()));
        // The keys never take the focus from the field.
        expect(rig.fieldFocused, isTrue);

        await rig.pressReturn();

        for (final name in wi373BarKeys) {
          expect(rig.barKey(name), findsNothing, reason: '$name after');
        }
      },
      variant: _ios,
    );

    testWidgets(
      'the accessory bar keys are buttons with labels for VoiceOver and enabled on a node',
      (tester) async {
        final semantics = tester.ensureSemantics();
        final rig = await pumpMobileMap(tester);
        await rig.editNode('2.1');

        for (final name in wi373BarKeys) {
          final data = tester.getSemantics(rig.barKey(name)).getSemanticsData();
          expect(data.flagsCollection.isButton, isTrue, reason: name);
          expect(data.label, isNotEmpty, reason: name);
          expect(data.hasAction(SemanticsAction.tap), isTrue, reason: name);
          expect(
            tester.getSemantics(rig.barKey(name)).childrenCount,
            0,
            reason: '$name is one leaf node',
          );
          expect(rig.barEnabled(name), isNot(Tristate.isFalse), reason: name);
        }
        expect(
          tester.getSemantics(rig.barKey('child')).getSemanticsData().label,
          'Child',
        );
        expect(
          tester.getSemantics(rig.barKey('done')).getSemanticsData().label,
          'Done',
        );
        semantics.dispose();
      },
      variant: _ios,
    );

    testWidgets('a tap on the Child key keeps the keyboard up', (tester) async {
      final rig = await pumpMobileMap(tester);
      await rig.editNode('2.1');

      await rig.tapBar('child');

      expect(rig.editField, findsOneWidget);
      expect(rig.fieldFocused, isTrue);
      expect(rig.keyboardUp, isTrue);
    }, variant: _ios);
  });

  group('AC3 typing Return and Done', () {
    testWidgets(
      'typing Ginjinha changes the card live and Return keeps it selected with the field and keyboard gone and one undo restores it',
      (tester) async {
        final rig = await pumpMobileMap(tester);
        await rig.editNode('3.1');
        final before = rig.rectOf('3.1').width;
        expect(rig.ms().canUndo, isFalse);

        // One typing burst.
        for (final text in ['G', 'Gin', 'Ginj', 'Ginjinha']) {
          await rig.type(text);
        }

        expect(rig.textOf('3.1'), 'Ginjinha', reason: 'live');
        expect(rig.rectOf('3.1').width, lessThan(before), reason: 'live card');
        expect(rig.editorState.contentMd, contains('  - Ginjinha\n'));

        await rig.pressReturn();

        expect(rig.editField, findsNothing);
        expect(rig.keyboardUp, isFalse);
        expect(rig.ms().editing, isNull);
        expect(rig.selectedKey, '3.1');
        expect(rig.textOf('3.1'), 'Ginjinha');

        rig.map().undo();
        await rig.settle();

        expect(rig.textOf('3.1'), 'Belém Tower');
        expect(rig.ms().canUndo, isFalse, reason: 'the burst was one step');
      },
      variant: _ios,
    );

    testWidgets(
      'Done ends editing like Return keeping the text and the selection',
      (tester) async {
        final rig = await pumpMobileMap(tester);
        await rig.editNode('3.1');
        await rig.type('Ginjinha');

        await rig.tapBar('done');

        expect(rig.editField, findsNothing);
        expect(rig.keyboardUp, isFalse);
        expect(rig.ms().editing, isNull);
        expect(rig.selectedKey, '3.1');
        expect(rig.textOf('3.1'), 'Ginjinha');
        await rig.fireDebounce();
        expect(rig.patches(), hasLength(1));
        expect(rig.patches().single['content_md'], contains('  - Ginjinha\n'));
      },
      variant: _ios,
    );

    testWidgets('the field text grows the edited card as typed', (
      tester,
    ) async {
      final rig = await pumpMobileMap(tester);
      await rig.editNode('2.1');
      final before = rig.rectOf('2.1').width;

      await rig.type('Time Out Market food hall');

      expect(rig.rectOf('2.1').width, greaterThan(before));
      _expectOverCard(rig, '2.1');
    }, variant: _ios);
  });

  group('AC4 Child and Sibling keys', () {
    testWidgets(
      'Child ends the edit and shows a new last child of the node in edit mode with empty text',
      (tester) async {
        final rig = await pumpMobileMap(tester);
        await rig.editNode('2.0');
        await rig.type('Pastéis de Belém');

        await rig.tapBar('child');

        expect(rig.textOf('2.0'), 'Pastéis de Belém', reason: 'kept');
        expect(rig.editingKey, '2.0.2', reason: 'a last child');
        expect(rig.ms().editing!.isNew, isTrue);
        expect(rig.textOf('2.0.2'), '');
        expect(rig.textOf('2.0.0'), 'Manteigaria');
        expect(rig.textOf('2.0.1'), 'Belém bakery');
        expect(rig.editField, findsOneWidget);
        expect(rig.fieldText, isEmpty);
        expect(rig.fieldFocused, isTrue);
        _expectOverCard(rig, '2.0.2');
      },
      variant: _ios,
    );

    testWidgets(
      'Sibling ends the edit and shows a new sibling directly below in edit mode',
      (tester) async {
        final rig = await pumpMobileMap(tester);
        await rig.editNode('2.0');

        await rig.tapBar('sibling');

        expect(rig.editingKey, '2.1', reason: 'directly below');
        expect(rig.textOf('2.1'), '');
        expect(rig.textOf('2.0'), 'Pastéis de nata');
        expect(rig.textOf('2.2'), 'Time Out Market', reason: 'pushed down');
        expect(rig.fieldText, isEmpty);
        expect(rig.fieldFocused, isTrue);
        _expectOverCard(rig, '2.1');
      },
      variant: _ios,
    );

    testWidgets(
      'Sibling is disabled while the central node is edited and a tap adds nothing',
      (tester) async {
        final semantics = tester.ensureSemantics();
        final rig = await pumpMobileMap(tester);
        await rig.editNode('2.1');
        expect(rig.barEnabled('sibling'), isNot(Tristate.isFalse));
        await rig.pressReturn();
        final count = rig.nodeTexts().length;
        await rig.editNode('c');

        expect(rig.barEnabled('sibling'), Tristate.isFalse);
        expect(rig.barEnabled('child'), isNot(Tristate.isFalse));
        await tester.tap(rig.barKey('sibling'));
        await rig.settle();

        expect(rig.nodeTexts(), hasLength(count));
        expect(rig.editingKey, 'c', reason: 'still editing the title');
        semantics.dispose();
      },
      variant: _ios,
    );
  });

  group('AC5 sheet adds', () {
    testWidgets(
      'plus Child on the sheet adds a child in edit mode with the keyboard up',
      (tester) async {
        final rig = await pumpMobileMap(tester);
        await rig.selectNode('2.1');

        await rig.tapKey('mobile-map-sheet-child');

        expect(rig.editingKey, '2.1.0');
        expect(rig.editField, findsOneWidget);
        expect(rig.fieldText, isEmpty);
        expect(rig.fieldFocused, isTrue);
        expect(rig.keyboardUp, isTrue);
        expect(rig.barKey('done').hitTestable(), findsOneWidget);
      },
      variant: _ios,
    );

    testWidgets(
      'plus Sibling on the sheet adds a sibling below in edit mode with the keyboard up',
      (tester) async {
        final rig = await pumpMobileMap(tester);
        await rig.selectNode('2.0');

        await rig.tapKey('mobile-map-sheet-sibling');

        expect(rig.editingKey, '2.1');
        expect(rig.textOf('2.2'), 'Time Out Market');
        expect(rig.fieldText, isEmpty);
        expect(rig.fieldFocused, isTrue);
        expect(rig.keyboardUp, isTrue);
      },
      variant: _ios,
    );

    testWidgets(
      'with the keyboard up the edited card stays above the accessory bar',
      (tester) async {
        final rig = await pumpMobileMap(tester);
        await rig.selectNode('3.1');
        // Put Belém Tower low on the screen, above the sheet.
        final vp = rig.viewport()!;
        final rect = rig.rectOf('3.1');
        final sheetTop = tester.getRect(rig.sheet).top;
        rig.viewportApi().set(
          MindMapViewport(
            offset: vp.offset + Offset(0, sheetTop - 8 - rect.bottom),
            zoom: vp.zoom,
          ),
        );
        await rig.settle();
        expect(rig.rectOf('3.1').bottom, greaterThan(500));

        rig.keyboardInset();
        await tapMapNode(tester, '3.1');

        expect(rig.editingKey, '3.1');
        final card = rig.rectOf('3.1');
        final bar = tester.getRect(rig.barKey('child'));
        expect(
          bar.bottom,
          lessThanOrEqualTo(844 - 291 + 0.5),
          reason: 'the bar sits on the keyboard',
        );
        expect(card.bottom, lessThanOrEqualTo(bar.top), reason: 'above it');
        expect(card.top, greaterThanOrEqualTo(rig.viewRect.top));
        _expectOverCard(rig, '3.1');
      },
      variant: _ios,
    );
  });

  group('AC6 empty new nodes', () {
    testWidgets(
      'a new node still empty when editing ends is removed and adds no undo step',
      (tester) async {
        final rig = await pumpMobileMap(tester);
        await rig.selectNode('2.1');
        expect(rig.ms().canUndo, isFalse);
        final texts = rig.nodeTexts();

        await rig.tapKey('mobile-map-sheet-child');
        expect(rig.editingKey, '2.1.0');
        await rig.tapBar('done');

        expect(rig.nodeAt('2.1.0'), isNull);
        expect(mapNode('2.1.0'), findsNothing);
        expect(rig.nodeTexts(), texts);
        expect(rig.ms().canUndo, isFalse, reason: 'no undo step');
        expect(rig.ms().undoLabel, isNull);
        expect(rig.selectedKey, '2.1', reason: 'back on the node acted from');
      },
      variant: _ios,
    );

    testWidgets(
      'a new node from the Child key left empty by Return is removed and the history keeps its last step',
      (tester) async {
        final rig = await pumpMobileMap(tester);
        await rig.editNode('3.1');
        await rig.type('Belém Tower at dusk');
        await rig.pressReturn();
        final label = rig.ms().undoLabel;
        expect(label, isNotNull);
        await tapMapNode(tester, '3.1');

        await rig.tapBar('child');
        expect(rig.editingKey, '3.1.0');
        await rig.pressReturn();

        expect(rig.nodeAt('3.1.0'), isNull);
        expect(rig.ms().undoLabel, label, reason: 'the history as before');
        rig.map().undo();
        await rig.settle();
        expect(rig.textOf('3.1'), 'Belém Tower');
        expect(rig.ms().canUndo, isFalse);
      },
      variant: _ios,
    );

    testWidgets('an existing node edited to empty stays with an empty text', (
      tester,
    ) async {
      final rig = await pumpMobileMap(tester);
      final count = rig.nodeTexts().length;
      await rig.editNode('3.1');

      await rig.type('');
      await rig.tapBar('done');

      expect(rig.nodeTexts(), hasLength(count));
      expect(rig.textOf('3.1'), '');
      expect(mapNode('3.1'), findsOneWidget);
      expect(rig.ms().canUndo, isTrue);
    }, variant: _ios);
  });

  group('AC7 single line', () {
    testWidgets('pasting one two three with line breaks gives one two three', (
      tester,
    ) async {
      final rig = await pumpMobileMap(tester);
      await rig.editNode('3.1');

      await rig.type('one\ntwo\r\nthree');

      expect(rig.fieldText, 'one two three');
      expect(rig.textOf('3.1'), 'one two three');
      await rig.pressReturn();
      expect(rig.textOf('3.1'), 'one two three');
      expect(rig.editorState.contentMd, contains('  - one two three\n'));
    }, variant: _ios);

    testWidgets(
      'a whole field enterText without line breaks is left exactly as typed',
      (tester) async {
        final rig = await pumpMobileMap(tester);
        await rig.editNode('3.1');
        const typed = 'Belém  Tower,  at   dusk';

        await rig.type(typed);

        expect(rig.fieldText, typed);
        expect(rig.ms().editing!.text, typed);
        expect(
          rig.fieldSelection,
          const TextSelection.collapsed(offset: typed.length),
        );
      },
      variant: _ios,
    );
  });

  group('AC8 link suggestions', () {
    testWidgets(
      'typing an open link shows LINK TO NOTE and choosing Lisbon stays makes the field the link',
      (tester) async {
        final rig = await pumpMobileMap(tester);
        await rig.editNode('3.1');
        expect(rig.linkPanel, findsNothing);

        await rig.type('[[Lis');

        expect(rig.linkPanel.hitTestable(), findsOneWidget);
        expect(rig.textsUnder(rig.linkPanel), contains('LINK TO NOTE'));
        expect(rig.textsUnder(rig.linkPanel), contains(mobileMapStaysTitle));
        final row = find.descendant(
          of: rig.linkPanel,
          matching: find.text(mobileMapStaysTitle, findRichText: true),
        );
        await tester.tap(row.first);
        await rig.settle();

        expect(rig.fieldText, '[[Lisbon stays]]');
        expect(
          rig.fieldSelection,
          const TextSelection.collapsed(offset: '[[Lisbon stays]]'.length),
        );
        expect(rig.linkPanel, findsNothing);
        expect(rig.editField, findsOneWidget, reason: 'still editing');
        await rig.pressReturn();
        expect(rig.textOf('3.1'), '[[Lisbon stays]]');
      },
      variant: _ios,
    );

    testWidgets(
      'the link key types two brackets at the caret and opens the panel',
      (tester) async {
        final rig = await pumpMobileMap(tester);
        await rig.editNode('3.1');
        await rig.caretAt('Belém'.length);

        await rig.tapBar('link');

        expect(rig.fieldText, 'Belém[[ Tower');
        expect(
          rig.fieldSelection,
          const TextSelection.collapsed(offset: 'Belém[['.length),
        );
        expect(rig.fieldFocused, isTrue, reason: 'keys keep the field focus');
        expect(rig.linkPanel.hitTestable(), findsOneWidget);
      },
      variant: _ios,
    );

    testWidgets(
      'on the central node the link key is disabled and two brackets open no panel',
      (tester) async {
        final semantics = tester.ensureSemantics();
        final rig = await pumpMobileMap(tester);
        await rig.editNode('c');

        expect(rig.barEnabled('link'), Tristate.isFalse);
        await tester.tap(rig.barKey('link'));
        await rig.settle();
        expect(rig.fieldText, lisbonTitle, reason: 'the key typed nothing');

        await rig.type('[[Lis');

        expect(rig.linkPanel, findsNothing);
        semantics.dispose();
      },
      variant: _ios,
    );
  });

  group('AC9 the task key', () {
    testWidgets(
      'the task key writes a task box into the edited item with one PATCH and one undo step and again removes it',
      (tester) async {
        final rig = await pumpMobileMap(tester);
        await rig.editNode('3.1');

        await rig.tapBar('task');

        expect(rig.editorState.contentMd, contains('  - [ ] Belém Tower\n'));
        expect(rig.editField, findsOneWidget, reason: 'still editing');
        expect(rig.fieldText, 'Belém Tower', reason: 'the box is not text');
        await rig.fireDebounce();
        expect(rig.patches(), hasLength(1));
        expect(
          rig.patches().single['content_md'],
          contains('  - [ ] Belém Tower\n'),
        );

        await rig.tapBar('task');

        expect(rig.editorState.contentMd, contains('  - Belém Tower\n'));
        expect(rig.editorState.contentMd, isNot(contains('[ ] Belém Tower')));
      },
      variant: _ios,
    );

    testWidgets('one undo removes the task box the task key added', (
      tester,
    ) async {
      final rig = await pumpMobileMap(tester);
      await rig.editNode('3.1');

      await rig.tapBar('task');
      await rig.tapBar('done');
      expect(rig.editorState.contentMd, contains('  - [ ] Belém Tower\n'));

      rig.map().undo();
      await rig.settle();

      expect(rig.editorState.contentMd, contains('  - Belém Tower\n'));
      expect(rig.editorState.contentMd, isNot(contains('[ ] Belém Tower')));
      expect(rig.ms().canUndo, isFalse, reason: 'exactly one step');
    }, variant: _ios);

    testWidgets('the task key is disabled on the central node', (tester) async {
      final semantics = tester.ensureSemantics();
      final rig = await pumpMobileMap(tester);
      await rig.editNode('c');
      final body = rig.editorState.contentMd;

      expect(rig.barEnabled('task'), Tristate.isFalse);
      await tester.tap(rig.barKey('task'));
      await rig.settle();

      expect(rig.editorState.contentMd, body);
      expect(rig.editorState.title, lisbonTitle);
      await rig.fireDebounce();
      expect(rig.patches(), isEmpty);
      semantics.dispose();
    }, variant: _ios);
  });

  group('AC14 a server change during an edit', () {
    testWidgets(
      'a server change arriving while a node is edited applies once when the edit ends and not before',
      (tester) async {
        final rig = await pumpMobileMap(tester);
        final states = <MindMapControllerState>[];
        rig.container.listen<MindMapControllerState>(
          mindMapControllerProvider(mobileMapId),
          (_, next) => states.add(next),
        );
        bool arrived(MindMapControllerState s) =>
            s.doc.nodes.any((n) => n.text == 'Arrival day');
        await rig.editNode('3.1');
        final stored = rig.notes.notes[mobileMapId]!.body;

        rig.notes.foreignWrite(mobileMapId, body: '- Arrival day\n$stored');
        await rig.poll();

        expect(states.where(arrived), isEmpty, reason: 'not before the end');
        expect(rig.editField, findsOneWidget, reason: 'the edit goes on');
        expect(rig.fieldText, 'Belém Tower');
        await rig.type('Belém Tower at dusk');
        expect(states.where(arrived), isEmpty, reason: 'still editing');

        await rig.tapBar('done');

        expect(rig.nodeTexts().where((t) => t == 'Arrival day'), hasLength(1));
        expect(rig.textOf('0'), 'Arrival day');
        expect(rig.nodeTexts(), contains('Belém Tower at dusk'));
        var rises = 0;
        var was = false;
        for (final s in states) {
          final now = arrived(s);
          if (now && !was) rises++;
          was = now;
        }
        expect(rises, 1, reason: 'applied once');
        await rig.fireDebounce();
        final sent = rig.patches().last['content_md']! as String;
        expect(sent, startsWith('- Arrival day\n'));
        expect(sent, contains('  - Belém Tower at dusk\n'));
      },
      variant: _ios,
    );
  });
}
