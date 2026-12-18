// WI #373 (C3, Spec #349 R14, R19-R22, R26, R54; boards P4, P6, D3-02):
// review round 1 pins. Typing after the create of a new map lands (the first
// branch's edit goes on), the central node's rename guard (two Done taps in
// one frame), Child on the central node of an existing map (rename, then a
// new main branch in edit mode), the accessory bar at 320 pt wide and at 1.5x
// text, the title chip as a live region, a server dropping during a rename,
// and the edited card moving above a keyboard that rises after the edit
// started. Invented note text only.
import 'dart:ui' show SemanticsAction;

import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:open_memex_app/src/mobile/mind_map/mobile_map_edit.dart'
    show MobileMapTitleError;
import 'package:open_memex_app/src/state/mind_map_view_providers.dart'
    show MindMapViewport;

import '../../support/fake_vault_server.dart';
import '../../support/font_fetch_hold.dart';
import '../../support/mobile_map_pump.dart';
import '../../support/wi373_map_edit.dart';

final _ios = TargetPlatformVariant.only(TargetPlatform.iOS);

const _title = 'Trip to Lisbon';

/// The two keys' rects overlap by more than a hairline.
bool _overlap(Rect a, Rect b) =>
    a.intersect(b).width > 0.5 && a.intersect(b).height > 0.5;

void main() {
  holdFontFetches();

  group('a new map whose create lands while its first branch is edited', () {
    testWidgets(
      'typing after the create lands keeps the first branch edit and its text',
      (tester) async {
        final rig = await pumpMobileMap(
          tester,
          title: wi373OtherMapTitle,
          open: false,
        );
        final server = Wi373Server(rig);
        await rig.newMapFromMaps();
        await rig.type(_title);
        server.holdPosts();
        await rig.tapBar('child');
        await rig.type('Get');

        server.releasePosts();
        await rig.settle();
        expect(rig.editField, findsOneWidget, reason: 'the edit goes on');

        await rig.type('Getting there');
        await rig.type('Getting there by train');

        expect(rig.editField, findsOneWidget, reason: 'not ended by typing');
        expect(rig.fieldText, 'Getting there by train');
        expect(rig.fieldFocused, isTrue);
        expect(rig.keyboardUp, isTrue);
        final id = rig.idOf(_title)!;
        expect(rig.editingKeyOf(id), '0', reason: 'the first branch edits');
        expect(rig.ms(id).selection, [0], reason: 'the branch stays selected');

        await rig.tapBar('done');
        await rig.fireDebounce();

        expect(rig.editField, findsNothing);
        expect(rig.textOf('0', id), 'Getting there by train');
        expect(rig.posts, hasLength(1));
        expect(rig.patches(id), hasLength(1));
        expect(rig.notes.notes[id]!.body, contains('- Getting there by train'));
      },
      variant: _ios,
    );

    testWidgets(
      'Return on a new map title selects the central node of the created map',
      (tester) async {
        final rig = await pumpMobileMap(
          tester,
          title: wi373OtherMapTitle,
          open: false,
        );
        await rig.newMapFromMaps();
        await rig.type(_title);

        await rig.pressReturn();

        final id = rig.idOf(_title)!;
        expect(rig.state.top!.noteId, id);
        expect(rig.ms(id).selection, isEmpty, reason: 'the central node');
        expect(rig.ms(id).editing, isNull);
        expect(rig.editField, findsNothing);
      },
      variant: _ios,
    );
  });

  group('renaming the central node of an existing map', () {
    testWidgets(
      'two semantics taps on Done in the same frame send exactly one title PATCH',
      (tester) async {
        final semantics = tester.ensureSemantics();
        final rig = await pumpMobileMap(tester);
        await rig.editNode('c');
        await rig.type('Lisbon trip');
        final done = tester.getSemantics(rig.barKey('done'));

        done.owner!.performAction(done.id, SemanticsAction.tap);
        done.owner!.performAction(done.id, SemanticsAction.tap);
        await rig.settle();

        expect(
          rig.patches().where((p) => p['title'] == 'Lisbon trip'),
          hasLength(1),
          reason: 'one rename, not two',
        );
        expect(rig.notes.notes[mobileMapId]!.title, 'Lisbon trip');
        expect(rig.editField, findsNothing);
        semantics.dispose();
      },
      variant: _ios,
    );

    testWidgets(
      'while the title PATCH is unanswered a second Done keeps the central node in edit mode and sends nothing more',
      (tester) async {
        final semantics = tester.ensureSemantics();
        final rig = await pumpMobileMap(tester);
        final server = Wi373Server(rig);
        await rig.editNode('c');
        await rig.type('Lisbon trip');
        server.holdPatches();
        final done = tester.getSemantics(rig.barKey('done'));

        done.owner!.performAction(done.id, SemanticsAction.tap);
        await rig.settle();
        expect(
          rig.patches().where((p) => p['title'] == 'Lisbon trip'),
          hasLength(1),
          reason: 'the rename is on its way',
        );
        expect(rig.editField, findsOneWidget, reason: 'not ended before it');

        done.owner!.performAction(done.id, SemanticsAction.tap);
        await rig.settle();

        expect(
          rig.editField,
          findsOneWidget,
          reason: 'the second Done does not end the edit',
        );
        expect(rig.fieldText, 'Lisbon trip');
        expect(rig.editingKey, 'c');
        expect(
          rig.patches().where((p) => p['title'] == 'Lisbon trip'),
          hasLength(1),
          reason: 'one rename',
        );
        expect(rig.notes.notes[mobileMapId]!.title, isNot('Lisbon trip'));

        server.releasePatches();
        await rig.settle();

        expect(rig.editField, findsNothing, reason: 'ends when it answers');
        expect(rig.notes.notes[mobileMapId]!.title, 'Lisbon trip');
        expect(rig.textOf('c'), 'Lisbon trip');
        expect(
          rig.patches().where((p) => p['title'] == 'Lisbon trip'),
          hasLength(1),
        );
        semantics.dispose();
      },
      variant: _ios,
    );

    testWidgets(
      'two semantics taps on Child in the same frame after a changed central title send one PATCH and add one branch',
      (tester) async {
        final semantics = tester.ensureSemantics();
        final rig = await pumpMobileMap(tester);
        final count = rig.nodeTexts().length;
        await rig.editNode('c');
        await rig.type('Lisbon trip');
        final child = tester.getSemantics(rig.barKey('child'));

        child.owner!.performAction(child.id, SemanticsAction.tap);
        child.owner!.performAction(child.id, SemanticsAction.tap);
        await rig.settle();

        expect(
          rig.patches().where((p) => p['title'] == 'Lisbon trip'),
          hasLength(1),
          reason: 'one rename',
        );
        expect(rig.nodeTexts(), hasLength(count + 1), reason: 'one branch');
        expect(rig.editField, findsOneWidget);
        expect(rig.fieldText, isEmpty);
        expect(rig.editingKey, isNot('c'));
        expect(rig.nodeAt(rig.editingKey!), isNotNull, reason: 'still there');
        semantics.dispose();
      },
      variant: _ios,
    );

    testWidgets(
      'a changed central title then Child renames once and adds a new last main branch in edit mode',
      (tester) async {
        final rig = await pumpMobileMap(tester);
        final texts = rig.nodeTexts();
        final mains = [
          for (final n in rig.ms().doc.nodes)
            if (!n.indexKey.contains('.')) n,
        ];
        await rig.editNode('c');
        await rig.type('Lisbon trip');

        await rig.tapBar('child');

        expect(
          rig.patches().where((p) => p['title'] == 'Lisbon trip'),
          hasLength(1),
          reason: 'one rename',
        );
        expect(rig.notes.notes[mobileMapId]!.title, 'Lisbon trip');
        expect(rig.textOf('c'), 'Lisbon trip');
        expect(rig.editingKey, '${mains.length}', reason: 'the new branch');
        expect(rig.selectedKey, '${mains.length}');
        expect(rig.editField, findsOneWidget);
        expect(rig.fieldText, isEmpty);
        expect(rig.fieldFocused, isTrue);
        expect(rig.nodeTexts(), [...texts, '']);
        expect(rig.titleError, findsNothing);
      },
      variant: _ios,
    );

    testWidgets(
      'an unchanged central title then Child adds a new main branch with no PATCH',
      (tester) async {
        final rig = await pumpMobileMap(tester);
        final count = rig.nodeTexts().length;
        await rig.editNode('c');

        await rig.tapBar('child');

        expect(rig.patches(), isEmpty, reason: 'no rename');
        expect(rig.nodeTexts(), hasLength(count + 1));
        expect(rig.editField, findsOneWidget);
        expect(rig.fieldText, isEmpty);
        expect(rig.editingKey, isNot('c'));
      },
      variant: _ios,
    );

    testWidgets(
      'a duplicate central title then Child shows the chip and adds no node',
      (tester) async {
        final rig = await pumpMobileMap(tester);
        Wi373Server(rig);
        final texts = rig.nodeTexts();
        await rig.editNode('c');
        await rig.type(mobileMapPackingTitle);

        await rig.tapBar('child');

        expect(rig.titleError, findsOneWidget);
        expect(
          rig.shows(wi373Taken(mobileMapPackingTitle), under: rig.titleError),
          isTrue,
        );
        expect(rig.editingKey, 'c', reason: 'still on the central node');
        expect(rig.fieldText, mobileMapPackingTitle);
        expect(rig.nodeTexts(), texts, reason: 'no node added');
        expect(rig.notes.notes[mobileMapId]!.title, lisbonTitle);
      },
      variant: _ios,
    );

    testWidgets(
      'a server dropping during the rename shows Needs a connection to nas inline',
      (tester) async {
        final rig = await pumpMobileMap(tester);
        await rig.editNode('c');
        await rig.type('Lisbon trip');
        // The server stops answering before the app has noticed (writes are
        // not blocked yet): the PATCH itself fails.
        rig.server.failure = FakeServerFailure.refused;

        await rig.pressReturn();

        expect(rig.titleError, findsOneWidget);
        expect(
          rig.shows('Needs a connection to nas', under: rig.titleError),
          isTrue,
          reason: 'the phone words, not the exception text',
        );
        expect(rig.shows('Exception', under: rig.titleError), isFalse);
        expect(rig.editingKey, 'c');
        expect(rig.fieldText, 'Lisbon trip');
      },
      variant: _ios,
    );

    testWidgets('the title chip is a live region for VoiceOver', (
      tester,
    ) async {
      final semantics = tester.ensureSemantics();
      final rig = await pumpMobileMap(tester);
      Wi373Server(rig);
      await rig.editNode('c');
      await rig.type(mobileMapPackingTitle);

      await rig.pressReturn();

      expect(find.byType(MobileMapTitleError), findsOneWidget);
      final node = tester.getSemantics(rig.titleError);
      final data = node.getSemanticsData();
      expect(data.flagsCollection.isLiveRegion, isTrue);
      expect(data.label, contains(wi373Taken(mobileMapPackingTitle)));
      semantics.dispose();
    }, variant: _ios);
  });

  group('the accessory bar at a narrow width and at large text', () {
    /// Fails unless the five keys sit inside [width], none over another, each
    /// tappable at its centre.
    void expectKeysFit(MobileMapRig rig, double width) {
      Rect rect(String name) => rig.tester.getRect(rig.barKey(name));
      final rects = [for (final n in wi373BarKeys) rect(n)];
      for (var i = 0; i < rects.length; i++) {
        expect(rects[i].left, greaterThanOrEqualTo(-0.5), reason: 'key $i');
        expect(
          rects[i].right,
          lessThanOrEqualTo(width + 0.5),
          reason: 'key $i on screen',
        );
        expect(
          rig.barKey(wi373BarKeys[i]).hitTestable(),
          findsOneWidget,
          reason: '${wi373BarKeys[i]} is tappable',
        );
        for (var j = i + 1; j < rects.length; j++) {
          expect(
            _overlap(rects[i], rects[j]),
            isFalse,
            reason: '${wi373BarKeys[i]} over ${wi373BarKeys[j]}',
          );
        }
      }
      // Child, Sibling, link, task, Done: left to right.
      for (var i = 1; i < rects.length; i++) {
        expect(rects[i].left, greaterThan(rects[i - 1].left));
      }
    }

    testWidgets(
      'at 320 points wide no accessory key covers another and each is tappable',
      (tester) async {
        final rig = await pumpMobileMap(tester);
        await rig.editNode('2.1');
        tester.view.physicalSize = const Size(320, 844);
        await rig.settle();

        expectKeysFit(rig, 320);
        expect(rig.editField, findsOneWidget, reason: 'the edit goes on');
        final bar = tester.getRect(rig.barKey('child'));
        expect(bar.height, lessThanOrEqualTo(36 + 0.5));

        await rig.tapBar('task');

        expect(
          rig.editorState.contentMd,
          contains('- [ ] Time Out Market'),
          reason: 'the task key lands',
        );
      },
      variant: _ios,
    );

    for (final (name, scale) in [
      (
        'at 1.3 times text the Child and Sibling labels fit inside their keys and the keys stay apart',
        1.3,
      ),
      (
        'at 1.5 times text the Child and Sibling labels fit inside their keys and the keys stay apart',
        1.5,
      ),
    ]) {
      testWidgets(name, (tester) async {
        final rig = await pumpMobileMap(tester, textScale: scale);
        await rig.editNode('2.1');

        expectKeysFit(rig, 390);
        for (final (key, label) in [
          ('child', 'Child'),
          ('sibling', 'Sibling'),
        ]) {
          final keyRect = tester.getRect(rig.barKey(key));
          final text = tester.getRect(
            find.descendant(of: rig.barKey(key), matching: find.text(label)),
          );
          expect(text.left, greaterThanOrEqualTo(keyRect.left), reason: label);
          expect(text.right, lessThanOrEqualTo(keyRect.right), reason: label);
          // The whole label is laid out: nothing is clipped to a narrower box.
          final paragraph = tester.renderObject<RenderBox>(
            find.descendant(of: rig.barKey(key), matching: find.text(label)),
          );
          expect(
            paragraph.getMaxIntrinsicWidth(double.infinity),
            lessThanOrEqualTo(paragraph.size.width + 0.5),
            reason: '$label is not clipped',
          );
        }
      }, variant: _ios);
    }
  });

  group('the keyboard rising after the edit started', () {
    testWidgets(
      'a card edited low on the screen moves above the accessory bar when the keyboard comes up after it',
      (tester) async {
        final rig = await pumpMobileMap(tester);
        await rig.selectNode('3.1');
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

        await tapMapNode(tester, '3.1');
        expect(rig.editingKey, '3.1', reason: 'the edit started first');
        rig.keyboardInset();
        await rig.settle();

        final card = rig.rectOf('3.1');
        final bar = tester.getRect(rig.barKey('child'));
        expect(
          bar.bottom,
          lessThanOrEqualTo(844 - 291 + 0.5),
          reason: 'the bar sits on the keyboard',
        );
        expect(card.bottom, lessThanOrEqualTo(bar.top), reason: 'above it');
        expect(card.top, greaterThanOrEqualTo(rig.viewRect.top));
        expect(rig.editField, findsOneWidget);
      },
      variant: _ios,
    );
  });
}
