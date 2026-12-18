// WI #373 (C3, Spec #349 R19-R22, R55, TD7, TD14; boards P1c, P6; rulings
// D5, D6, D10, D15): New mind map on the phone. The Notes "+" opens the P1c
// menu (`New note`, `New mind map`); the Maps "+" and the empty-state button
// open the new-map screen at once: the central node in edit mode with the
// placeholder `Central idea`, the hint `Child starts the first branch` and
// `Sibling` disabled. Nothing is created until the first commit of a title
// (Return, Done, Child, or Back with a title): one `POST /notes` with
// `role: "mind-map"` and `content_md: ""` (D5, `createMindMap`, D15); the
// screen then is the created map on the tab it was opened from. Edits made
// while the create is in flight are kept; a duplicate first title shows
// inline and creates nothing; two Done taps in the same frame create once;
// an unsupported server (D6) shows `Update memex to use mind maps`.
// Through C2's pump with the fake server's inline JSON routes (D5).
// Invented note text only.
import 'dart:ui' show SemanticsAction, Tristate;

import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:lucide_icons_flutter/lucide_icons.dart';
import 'package:material_ui/material_ui.dart';
import 'package:open_memex_app/src/state/mind_map_support.dart';
import 'package:open_memex_app/src/state/mobile/mobile_selection.dart';

import '../../support/font_fetch_hold.dart';
import '../../support/mobile_map_pump.dart';
import '../../support/wi373_map_edit.dart';

final _ios = TargetPlatformVariant.only(TargetPlatform.iOS);

const _title = 'Trip to Lisbon';
const _menu = Key('mobile-notes-new-menu');
const _menuNote = Key('mobile-notes-new-note');
const _menuMap = Key('mobile-notes-new-map');

/// The app with the map pump's notes (the Lisbon map retitled so `Trip to
/// Lisbon` is free), nothing opened, and the real server's title refusals.
Future<(MobileMapRig, Wi373Server)> _pump(
  WidgetTester tester, {
  List<String>? features = mobileMapFeatures,
}) async {
  final rig = await pumpMobileMap(
    tester,
    title: wi373OtherMapTitle,
    features: features,
    open: false,
  );
  return (rig, Wi373Server(rig));
}

/// Leaves only notes without a role on the server (the Maps list is
/// empty).
void _noMaps(MobileMapRig rig) =>
    rig.notes.notes.removeWhere((_, n) => n.role == 'mind-map');

/// Fails unless the new-map screen shows: the central node edited, empty,
/// with the placeholder and the hint.
void _expectNewMapScreen(MobileMapRig rig) {
  expect(rig.editField, findsOneWidget, reason: 'the central node edits');
  expect(rig.fieldText, isEmpty);
  expect(rig.fieldFocused, isTrue);
  expect(rig.shows('Central idea'), isTrue, reason: 'the placeholder');
  expect(rig.newHint.hitTestable(), findsOneWidget);
  expect(
    rig.shows('Child starts the first branch', under: rig.newHint),
    isTrue,
  );
}

/// Fails unless no new-map screen shows.
void _expectNoNewMapScreen(MobileMapRig rig) {
  expect(rig.newHint, findsNothing);
  expect(rig.editField, findsNothing);
  expect(rig.shows('Central idea'), isFalse);
}

void main() {
  holdFontFetches();

  group('AC15 the Notes plus menu', () {
    testWidgets(
      'the Notes plus opens the menu with New note then New mind map',
      (tester) async {
        final (rig, _) = await _pump(tester);

        await rig.openNotesMenu();

        expect(find.byKey(_menu).hitTestable(), findsOneWidget);
        final note = find.descendant(
          of: find.byKey(_menu),
          matching: find.byKey(_menuNote),
        );
        final map = find.descendant(
          of: find.byKey(_menu),
          matching: find.byKey(_menuMap),
        );
        expect(note.hitTestable(), findsOneWidget);
        expect(map.hitTestable(), findsOneWidget);
        expect(rig.textsUnder(note), contains('New note'));
        expect(rig.textsUnder(map), contains('New mind map'));
        expect(rig.hasGlyph(note, LucideIcons.filePlus), isTrue);
        expect(rig.hasGlyph(map, LucideIcons.network), isTrue);
        expect(
          tester.getRect(note).top,
          lessThan(tester.getRect(map).top),
          reason: 'New note then New mind map',
        );
        // P1c: the popover's right edge is the button's, 4 below it.
        final plus = tester.getRect(rig.byKey('mobile-notes-new'));
        final menu = tester.getRect(find.byKey(_menu));
        expect(menu.right, closeTo(plus.right, 1));
        expect(menu.top - plus.bottom, closeTo(4, 1));
        expect(menu.width, closeTo(232, 1));
        expect(rig.posts, isEmpty);
      },
      variant: _ios,
    );

    testWidgets(
      'New note in the Notes menu opens the existing New note screen',
      (tester) async {
        final (rig, _) = await _pump(tester);
        await rig.openNotesMenu();

        await tester.tap(find.byKey(_menuNote).hitTestable());
        await rig.settle();

        expect(
          rig.byKey('mobile-new-note-title').hitTestable(),
          findsOneWidget,
        );
        expect(find.byKey(_menu), findsNothing);
        _expectNoNewMapScreen(rig);
        expect(rig.posts, isEmpty);
      },
      variant: _ios,
    );

    testWidgets('New mind map in the Notes menu opens the new map screen', (
      tester,
    ) async {
      final (rig, _) = await _pump(tester);
      await rig.openNotesMenu();

      await tester.tap(find.byKey(_menuMap).hitTestable());
      await rig.settle();

      expect(find.byKey(_menu), findsNothing);
      _expectNewMapScreen(rig);
      expect(rig.byKey('mobile-new-note-title'), findsNothing);
      expect(rig.state.tab, MobileTab.notes);
      expect(rig.posts, isEmpty);
    }, variant: _ios);

    testWidgets(
      'the Notes plus reads New with the hint Opens a menu and the menu items read New note and New mind map',
      (tester) async {
        final semantics = tester.ensureSemantics();
        final (rig, _) = await _pump(tester);
        await rig.showTab(MobileTab.notes);

        final plus = tester.getSemantics(rig.byKey('mobile-notes-new'));
        expect(plus.getSemanticsData().label, 'New');
        expect(plus.getSemanticsData().hint, 'Opens a menu');
        expect(plus.getSemanticsData().flagsCollection.isButton, isTrue);
        expect(plus.childrenCount, 0, reason: 'one leaf node');

        await rig.tapKey('mobile-notes-new');

        expect(
          tester.getSemantics(find.byKey(_menuNote)).getSemanticsData().label,
          'New note',
        );
        expect(
          tester.getSemantics(find.byKey(_menuMap)).getSemanticsData().label,
          'New mind map',
        );
        expect(
          tester
              .getSemantics(find.byKey(_menuMap))
              .getSemanticsData()
              .hasAction(SemanticsAction.tap),
          isTrue,
        );
        semantics.dispose();
      },
      variant: _ios,
    );

    testWidgets('a tap on the scrim closes the Notes menu and opens nothing', (
      tester,
    ) async {
      final (rig, _) = await _pump(tester);
      await rig.openNotesMenu();
      expect(find.byKey(_menu), findsOneWidget);

      await tester.tapAt(const Offset(60, 640));
      await rig.settle();

      expect(find.byKey(_menu), findsNothing);
      _expectNoNewMapScreen(rig);
      expect(rig.byKey('mobile-new-note-title'), findsNothing);
      expect(rig.stackLength, 0, reason: 'the row under the scrim not opened');
    }, variant: _ios);

    testWidgets('Esc closes the Notes menu', (tester) async {
      final (rig, _) = await _pump(tester);
      await rig.openNotesMenu();
      expect(find.byKey(_menu), findsOneWidget);

      await tester.sendKeyEvent(LogicalKeyboardKey.escape);
      await rig.settle();

      expect(find.byKey(_menu), findsNothing);
      _expectNoNewMapScreen(rig);
    }, variant: _ios);
  });

  group('AC16 the Maps entry points', () {
    testWidgets(
      'the Maps plus opens the new map screen with Central idea the hint and Sibling disabled and sends no POST',
      (tester) async {
        final semantics = tester.ensureSemantics();
        final (rig, _) = await _pump(tester);

        await rig.newMapFromMaps();

        _expectNewMapScreen(rig);
        expect(rig.keyboardUp, isTrue);
        expect(rig.barEnabled('sibling'), Tristate.isFalse);
        expect(rig.barEnabled('child'), isNot(Tristate.isFalse));
        expect(rig.barEnabled('done'), isNot(Tristate.isFalse));
        expect(rig.barEnabled('link'), Tristate.isFalse, reason: 'central');
        expect(rig.barEnabled('task'), Tristate.isFalse, reason: 'central');
        expect(rig.state.tab, MobileTab.maps);
        expect(rig.posts, isEmpty);
        semantics.dispose();
      },
      variant: _ios,
    );

    testWidgets('the empty state New mind map opens the new map screen', (
      tester,
    ) async {
      final (rig, _) = await _pump(tester);
      _noMaps(rig);
      await rig.showTab(MobileTab.maps);
      expect(rig.byKey('mobile-maps-empty').hitTestable(), findsOneWidget);

      await rig.tapKey('mobile-maps-empty-new');

      _expectNewMapScreen(rig);
      expect(rig.posts, isEmpty);
    }, variant: _ios);

    testWidgets(
      'typing a new map title sends nothing and hides the placeholder',
      (tester) async {
        final (rig, _) = await _pump(tester);
        await rig.newMapFromMaps();

        await rig.type(_title);

        expect(rig.shows('Central idea'), isFalse);
        expect(rig.fieldText, _title);
        await rig.fireDebounce();
        expect(rig.posts, isEmpty);
        expect(rig.requests.where((r) => r.method == 'PATCH'), isEmpty);
      },
      variant: _ios,
    );
  });

  group('AC17 leaving without a title', () {
    testWidgets(
      'Back from the new map screen with no title sends no POST and shows the Maps list',
      (tester) async {
        final (rig, _) = await _pump(tester);
        await rig.newMapFromMaps();
        _expectNewMapScreen(rig);

        await rig.tapKey('mobile-nav-back');

        _expectNoNewMapScreen(rig);
        expect(rig.state.tab, MobileTab.maps);
        expect(rig.stackLength, 0);
        expect(rig.byKey('mobile-maps-sort').hitTestable(), findsOneWidget);
        await rig.fireDebounce();
        expect(rig.posts, isEmpty);
      },
      variant: _ios,
    );

    testWidgets(
      'Back from a new map opened from the Notes menu with no title shows the Notes list',
      (tester) async {
        final (rig, _) = await _pump(tester);
        await rig.openNotesMenu();
        await tester.tap(find.byKey(_menuMap).hitTestable());
        await rig.settle();
        _expectNewMapScreen(rig);

        await rig.tapKey('mobile-nav-back');

        _expectNoNewMapScreen(rig);
        expect(rig.state.tab, MobileTab.notes);
        expect(rig.byKey('mobile-notes-sort').hitTestable(), findsOneWidget);
        expect(rig.posts, isEmpty);
      },
      variant: _ios,
    );

    testWidgets('Back with only spaces typed sends no POST', (tester) async {
      final (rig, _) = await _pump(tester);
      await rig.newMapFromMaps();
      await rig.type('   ');

      await rig.tapKey('mobile-nav-back');

      _expectNoNewMapScreen(rig);
      expect(rig.posts, isEmpty);
    }, variant: _ios);

    testWidgets('Done with no title typed sends no POST', (tester) async {
      final (rig, _) = await _pump(tester);
      await rig.newMapFromMaps();

      await rig.tapBar('done');
      await rig.fireDebounce();

      expect(rig.posts, isEmpty);
    }, variant: _ios);
  });

  group('AC18 creating the map', () {
    testWidgets(
      'typing Trip to Lisbon then Return sends one POST and shows the created map on the tab it was opened from',
      (tester) async {
        final (rig, _) = await _pump(tester);
        await rig.newMapFromMaps();
        await rig.type(_title);

        await rig.pressReturn();

        expect(rig.posts, hasLength(1));
        final post = rig.posts.single;
        expect(post['title'], _title);
        expect(post['role'], 'mind-map');
        expect(post['content_md'], '');
        final id = rig.idOf(_title);
        expect(id, isNotNull, reason: 'the server holds the map');
        expect(rig.state.tab, MobileTab.maps);
        expect(rig.stackLength, 1, reason: 'no second push');
        expect(rig.state.top!.noteId, id);
        expect(rig.view.hitTestable(), findsOneWidget);
        expect(rig.textOf('c', id!), _title);
        expect(rig.ms(id).editing, isNull, reason: 'not in edit mode');
        expect(rig.editField, findsNothing);
        expect(rig.newHint, findsNothing);
        expect(rig.loadsOf(id), lessThanOrEqualTo(1), reason: 'no reload');

        await rig.tapKey('mobile-nav-back');

        expect(rig.stackLength, 0);
        expect(
          rig.byKey('mobile-maps-row-$id').hitTestable(),
          findsOneWidget,
          reason: 'the list lists the map',
        );
        expect(rig.posts, hasLength(1));
      },
      variant: _ios,
    );

    testWidgets('Done on a typed new map title creates the map', (
      tester,
    ) async {
      final (rig, _) = await _pump(tester);
      await rig.newMapFromMaps();
      await rig.type(_title);

      await rig.tapBar('done');

      expect(rig.posts, hasLength(1));
      final id = rig.idOf(_title)!;
      expect(rig.state.top!.noteId, id);
      expect(rig.editField, findsNothing);
    }, variant: _ios);

    testWidgets(
      'Back with a typed new map title creates the map and shows the list with it',
      (tester) async {
        final (rig, _) = await _pump(tester);
        await rig.newMapFromMaps();
        await rig.type(_title);

        await rig.tapKey('mobile-nav-back');

        expect(rig.posts, hasLength(1));
        expect(rig.posts.single['title'], _title);
        final id = rig.idOf(_title)!;
        _expectNoNewMapScreen(rig);
        expect(rig.byKey('mobile-maps-row-$id').hitTestable(), findsOneWidget);
      },
      variant: _ios,
    );

    testWidgets('a map created from the Notes menu shows on the Notes tab', (
      tester,
    ) async {
      final (rig, _) = await _pump(tester);
      await rig.openNotesMenu();
      await tester.tap(find.byKey(_menuMap).hitTestable());
      await rig.settle();
      await rig.type(_title);

      await rig.pressReturn();

      final id = rig.idOf(_title)!;
      expect(rig.state.tab, MobileTab.notes);
      expect(rig.stackLength, 1);
      expect(rig.state.top!.noteId, id);
      expect(rig.textOf('c', id), _title);
    }, variant: _ios);
  });

  group('AC19 edits while the create is in flight', () {
    testWidgets(
      'a title then Child and Getting there typed before the POST answers end with one POST and one PATCH holding the branch',
      (tester) async {
        final (rig, server) = await _pump(tester);
        await rig.newMapFromMaps();
        await rig.type(_title);
        server.holdPosts();

        await rig.tapBar('child');

        expect(rig.posts, hasLength(1), reason: 'Child commits the title');
        expect(rig.editField, findsOneWidget, reason: 'the first branch edits');
        expect(rig.fieldText, isEmpty);
        await rig.type('Getting there');
        await rig.fireDebounce();
        expect(
          rig.requests.where((r) => r.method == 'PATCH'),
          isEmpty,
          reason: 'held while the create runs',
        );

        server.releasePosts();
        await rig.settle();
        await rig.fireDebounce();

        final id = rig.idOf(_title)!;
        expect(rig.posts, hasLength(1));
        expect(rig.patches(id), hasLength(1), reason: 'one PATCH');
        expect(
          rig.patches(id).single['content_md'],
          contains('- Getting there'),
        );
        expect(rig.notes.notes[id]!.body, contains('- Getting there\n'));
        expect(rig.editField, findsOneWidget, reason: 'nothing typed is lost');
        expect(rig.fieldText, 'Getting there');

        await rig.tapBar('done');
        await rig.fireDebounce();

        expect(rig.patches(id), hasLength(1), reason: 'nothing more to save');
        expect(rig.textOf('0', id), 'Getting there');
        expect(rig.textOf('c', id), _title);
        expect(rig.state.top!.noteId, id);
      },
      variant: _ios,
    );

    testWidgets('Back while the create is in flight sends no second POST', (
      tester,
    ) async {
      final (rig, server) = await _pump(tester);
      await rig.newMapFromMaps();
      await rig.type(_title);
      server.holdPosts();
      await rig.tapBar('done');
      expect(rig.posts, hasLength(1));

      await rig.tapKey('mobile-nav-back');
      server.releasePosts();
      await rig.settle();

      expect(rig.posts, hasLength(1), reason: 'busy: no second create');
      expect(
        rig.notes.notes.values.where((n) => n.title == _title),
        hasLength(1),
      );
    }, variant: _ios);
  });

  group('AC20 a duplicate first title', () {
    testWidgets(
      'a duplicate first title shows A note called X already exists in edit mode and creates nothing and Back discards it',
      (tester) async {
        final (rig, _) = await _pump(tester);
        final stored = rig.notes.notes.length;
        await rig.newMapFromMaps();
        await rig.type(mobileMapPackingTitle);

        await rig.pressReturn();

        expect(rig.titleError, findsOneWidget);
        expect(
          rig.shows(wi373Taken(mobileMapPackingTitle), under: rig.titleError),
          isTrue,
        );
        expect(rig.editField, findsOneWidget, reason: 'stays in edit mode');
        expect(rig.fieldText, mobileMapPackingTitle);
        expect(rig.posts, hasLength(1), reason: 'the refused create');
        expect(rig.notes.notes, hasLength(stored), reason: 'no new note');
        expect(rig.writeError, findsNothing, reason: 'inline, not an alert');

        await rig.tapKey('mobile-nav-back');

        _expectNoNewMapScreen(rig);
        expect(rig.titleError, findsNothing);
        expect(rig.stackLength, 0);
        expect(rig.byKey('mobile-maps-sort').hitTestable(), findsOneWidget);
        await rig.fireDebounce();
        expect(rig.posts, hasLength(1), reason: 'Back creates nothing');
        expect(rig.notes.notes, hasLength(stored));
      },
      variant: _ios,
    );
  });

  group('AC21 the busy guard', () {
    testWidgets(
      'two semantics taps on Done in the same frame after a title is typed send exactly one POST',
      (tester) async {
        final semantics = tester.ensureSemantics();
        final (rig, _) = await _pump(tester);
        await rig.newMapFromMaps();
        await rig.type(_title);
        final done = tester.getSemantics(rig.barKey('done'));

        done.owner!.performAction(done.id, SemanticsAction.tap);
        done.owner!.performAction(done.id, SemanticsAction.tap);
        await rig.settle();

        expect(rig.posts, hasLength(1));
        expect(
          rig.notes.notes.values.where((n) => n.title == _title),
          hasLength(1),
        );
        expect(rig.state.top!.noteId, rig.idOf(_title));
        semantics.dispose();
      },
      variant: _ios,
    );
  });

  group('AC22 an unsupported server', () {
    Future<void> expectRefused(WidgetTester tester, MobileMapRig rig) async {
      expect(rig.writeError, findsOneWidget);
      expect(rig.shows(kUpdateMemexForMindMaps, under: rig.writeError), isTrue);
      _expectNoNewMapScreen(rig);
      await rig.tapKey('mobile-write-error-ok');
      expect(rig.writeError, findsNothing);
      _expectNoNewMapScreen(rig);
      expect(rig.posts, isEmpty);
    }

    testWidgets(
      'without mind_maps New mind map in the Notes menu shows Update memex to use mind maps and opens nothing',
      (tester) async {
        final (rig, _) = await _pump(tester, features: ['canvas_edits']);
        await rig.openNotesMenu();

        await tester.tap(find.byKey(_menuMap).hitTestable());
        await rig.settle();

        await expectRefused(tester, rig);
      },
      variant: _ios,
    );

    testWidgets(
      'without mind_maps the Maps plus shows Update memex to use mind maps and opens nothing',
      (tester) async {
        final (rig, _) = await _pump(tester, features: ['canvas_edits']);

        await rig.newMapFromMaps();

        await expectRefused(tester, rig);
      },
      variant: _ios,
    );

    testWidgets(
      'without mind_maps the empty state New mind map shows Update memex to use mind maps and opens nothing',
      (tester) async {
        final (rig, _) = await _pump(tester, features: ['canvas_edits']);
        _noMaps(rig);
        await rig.showTab(MobileTab.maps);

        await rig.tapKey('mobile-maps-empty-new');

        await expectRefused(tester, rig);
      },
      variant: _ios,
    );
  });
}
