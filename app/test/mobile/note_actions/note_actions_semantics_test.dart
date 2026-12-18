// WI #263 (B6, Spec #248 Req 43, 44, 44a, 44b; pack 263; D22): the
// accessibility flags, the in-flight guards and the keyboard layout of the
// note actions. A disabled control carries the disabled flag, its hint and
// no tap action, an enabled one carries no enabled flag; a control is one
// leaf node; an alert title is a header and the deleted banner a live
// region; an alert stays up and ignores Cancel and the scrim while its
// request runs, and a Rename alert's keyboard action renames; the alerts and
// New note keep clear of the keyboard.
import 'dart:async';
import 'dart:ui' show Tristate;

import 'package:flutter/semantics.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:open_memex_app/src/state/mobile/mobile_selection.dart';
import 'package:open_memex_app/src/theme/colors.dart';

import '../../support/font_fetch_hold.dart';
import '../../support/mobile_note_actions_rig.dart';
import '../../support/mobile_pump.dart';
import '../../support/mobile_read_rig.dart' show tapText;
import '../../support/mobile_shell_rig.dart' show shown, tapShown;

final _ios = TargetPlatformVariant.only(TargetPlatform.iOS);

const _menuKeys = {
  'Edit': Key('mobile-note-menu-edit'),
  'Rename': Key('mobile-note-menu-rename'),
  'Delete…': Key('mobile-note-menu-delete'),
};

/// The iPhone keyboard's height in the tests.
const _keyboard = 291.0;

/// The semantics data of the shown widget [finder].
SemanticsData _data(WidgetTester tester, Finder finder) =>
    tester.getSemantics(shown(finder)).getSemanticsData();

/// The first button semantics node labelled exactly [label], tappable or not.
SemanticsNode _button(WidgetTester tester, String label) {
  final nodes = find.semantics
      .byPredicate((node) {
        final data = node.getSemanticsData();
        return data.flagsCollection.isButton && data.label == label;
      })
      .evaluate()
      .toList();
  expect(nodes, isNotEmpty, reason: 'a button labelled "$label"');
  return nodes.first;
}

/// Expects [node] to be an enabled button: no enabled flag, a tap action.
void _expectEnabled(SemanticsNode node, String reason) {
  final data = node.getSemanticsData();
  expect(data.flagsCollection.isEnabled, Tristate.none, reason: reason);
  expect(data.hasAction(SemanticsAction.tap), isTrue, reason: reason);
  expect(node.childrenCount, 0, reason: '$reason is one leaf node');
}

/// Expects [node] to be a disabled button: the flag, no tap action, [hint].
void _expectDisabled(SemanticsNode node, String hint, String reason) {
  final data = node.getSemanticsData();
  expect(data.flagsCollection.isEnabled, Tristate.isFalse, reason: reason);
  expect(data.hasAction(SemanticsAction.tap), isFalse, reason: reason);
  expect(data.hint, hint, reason: '$reason hint');
  expect(node.childrenCount, 0, reason: '$reason is one leaf node');
}

/// The Rename alert's field EditableText.
Finder _renameField() => find.descendant(
  of: shown(find.byKey(wi263RenameFieldKey)),
  matching: find.byType(EditableText),
  matchRoot: true,
);

/// The Material card of the alert whose title is [title].
Finder _alertCard(String title) => find
    .ancestor(of: shown(find.text(title)), matching: find.byType(Material))
    .first;

/// A tap on the scrim, away from any alert.
Future<void> _tapScrim(WidgetTester tester) async {
  await tester.tapAt(const Offset(8, 8));
  await settleMobile(tester);
}

/// "Sourdough starter" open in the read view with its note menu chosen.
Future<NoteActionsRig> _wi263MenuItem(
  WidgetTester tester,
  String label, {
  double? textScale,
  void Function(Wi263Server server)? setup,
}) async {
  final rig = await pumpNoteActions(tester, textScale: textScale, setup: setup);
  await rig.openFromNotes(tester, wi263Sourdough);
  await rig.menu(tester, label);
  return rig;
}

void main() {
  holdFontFetches();

  group('AC12 the disabled Notes plus', () {
    testWidgets(
      'the disabled Notes plus is one leaf button 44 by 44 with the hint and the disabled flag and an enabled one has no flag',
      (tester) async {
        final rig = await pumpNoteActions(tester);
        await rig.tapTab(tester, MobileTab.notes);
        final semantics = tester.ensureSemantics();
        final enabled = _data(tester, find.byKey(wi263NotesNewKey));
        expect(enabled.flagsCollection.isEnabled, Tristate.none);
        // #373 (TEST-CHANGE, pack 373): the "+" opens the New menu.
        expect(enabled.hint, 'Opens a menu');
        expect(enabled.label, 'New');

        await rig.goOffline(tester);

        final plus = shown(find.byKey(wi263NotesNewKey));
        final node = tester.getSemantics(plus);
        final data = node.getSemanticsData();
        expect(data.label, 'New');
        expect(data.flagsCollection.isButton, isTrue);
        expect(data.flagsCollection.isEnabled, Tristate.isFalse);
        expect(data.hint, wi263Offline);
        expect(data.hasAction(SemanticsAction.tap), isFalse);
        expect(node.childrenCount, 0, reason: 'one leaf node');
        expect(tester.getSize(plus), const Size(44, 44));
        final icon = tester.getSize(
          find.descendant(of: plus, matching: find.byType(Icon)),
        );
        expect(icon, const Size(22, 22));
        semantics.dispose();
      },
      variant: _ios,
    );

    testWidgets(
      'the disabled Notes plus at text scale 2 is 52 by 52 with a 28 icon',
      (tester) async {
        final rig = await pumpNoteActions(tester, textScale: 2);
        await rig.tapTab(tester, MobileTab.notes);
        await rig.goOffline(tester);

        final plus = shown(find.byKey(wi263NotesNewKey));

        expect(tester.getSize(plus), const Size(52, 52));
        expect(
          tester.getSize(
            find.descendant(of: plus, matching: find.byType(Icon)),
          ),
          const Size(28, 28),
        );
        expect(tester.takeException(), isNull);
      },
      variant: _ios,
    );
  });

  group('AC12 the note menu rows', () {
    testWidgets(
      'online the three menu rows are tappable leaf buttons with no enabled flag and no hint',
      (tester) async {
        final rig = await pumpNoteActions(tester);
        await rig.openFromNotes(tester, wi263Sourdough);
        final semantics = tester.ensureSemantics();
        await rig.openMenu(tester);

        for (final MapEntry(:key, :value) in _menuKeys.entries) {
          final node = tester.getSemantics(shown(find.byKey(value)));
          _expectEnabled(node, key);
          final data = node.getSemanticsData();
          expect(data.label, key);
          expect(data.hint, isEmpty, reason: key);
          expect(data.flagsCollection.isButton, isTrue, reason: key);
        }
        expect(
          shown(find.byKey(const Key('mobile-note-menu'))),
          findsOneWidget,
        );
        semantics.dispose();
      },
      variant: _ios,
    );

    testWidgets(
      'offline Rename and Delete are leaf buttons with the disabled flag the hint and no tap action while Edit stays enabled',
      (tester) async {
        final rig = await pumpNoteActions(tester);
        await rig.openFromNotes(tester, wi263Sourdough);
        await rig.goOffline(tester);
        final semantics = tester.ensureSemantics();
        await rig.openMenu(tester);

        _expectEnabled(
          tester.getSemantics(shown(find.byKey(_menuKeys['Edit']!))),
          'Edit',
        );
        for (final label in ['Rename', 'Delete…']) {
          final node = tester.getSemantics(
            shown(find.byKey(_menuKeys[label]!)),
          );
          _expectDisabled(node, wi263Offline, label);
          expect(node.getSemanticsData().label, label);
        }
        expect(
          tester
              .getSemantics(shown(find.byKey(_menuKeys['Edit']!)))
              .getSemanticsData()
              .hint,
          isEmpty,
          reason: 'Edit has no hint',
        );
        semantics.dispose();
      },
      variant: _ios,
    );
  });

  group('AC12 the disabled prompt and New note buttons', () {
    testWidgets(
      'the unresolved prompt Create is disabled offline with the flag and the hint and Cancel stays enabled',
      (tester) async {
        final rig = await pumpNoteActions(tester);
        await rig.openFromNotes(tester, wi263Sourdough);
        final semantics = tester.ensureSemantics();
        await tapText(tester, wi263Unresolved);
        expect(find.byKey(wi263UnresolvedAlertKey), findsOneWidget);
        _expectEnabled(_button(tester, 'Create'), 'Create online');
        expect(_button(tester, 'Create').getSemanticsData().hint, isEmpty);
        await tapShown(tester, find.text('Cancel'));
        await rig.goOffline(tester);
        await tapText(tester, wi263Unresolved);

        _expectDisabled(_button(tester, 'Create'), wi263Offline, 'Create');
        _expectEnabled(_button(tester, 'Cancel'), 'Cancel');
        expect(_button(tester, 'Cancel').getSemanticsData().hint, isEmpty);
        final color = tester
            .widget<RichText>(
              find.descendant(
                of: shown(find.text('Create')),
                matching: find.byType(RichText),
                matchRoot: true,
              ),
            )
            .text
            .style
            ?.color;
        expect(color, OmColors.fg2);
        final cancel = tester
            .widget<RichText>(
              find.descendant(
                of: shown(find.text('Cancel')),
                matching: find.byType(RichText),
                matchRoot: true,
              ),
            )
            .text
            .style
            ?.color;
        expect(cancel, OmColors.accent);
        expect(
          tester.getRect(shown(find.text(wi263Offline))).top,
          greaterThan(tester.getRect(shown(find.text('Create it?'))).top),
          reason: 'the hint line sits under Create it?',
        );
        semantics.dispose();
      },
      variant: _ios,
    );

    testWidgets(
      'New note Create is a disabled leaf button until the title is not empty and Cancel is always enabled',
      (tester) async {
        final rig = await pumpNoteActions(tester);
        await rig.tapTab(tester, MobileTab.notes);
        await tapShown(tester, find.byKey(wi263NotesNewKey));
        await tapShown(tester, find.byKey(const Key('mobile-notes-new-note')));
        final semantics = tester.ensureSemantics();

        _expectDisabled(_button(tester, 'Create'), '', 'Create empty');
        _expectEnabled(_button(tester, 'Cancel'), 'Cancel');

        await tester.enterText(
          find.descendant(
            of: shown(find.byKey(wi263NewNoteTitleKey)),
            matching: find.byType(EditableText),
            matchRoot: true,
          ),
          wi263RyeTitle,
        );
        await tester.pump();
        _expectEnabled(_button(tester, 'Create'), 'Create titled');

        await rig.goOffline(tester);
        _expectDisabled(
          _button(tester, 'Create'),
          wi263Offline,
          'Create offline',
        );
        _expectEnabled(_button(tester, 'Cancel'), 'Cancel offline');
        semantics.dispose();
      },
      variant: _ios,
    );
  });

  group('AC16 alert semantics', () {
    testWidgets(
      'the alert titles are headers and a disabled Rename carries the disabled flag while Cancel carries none',
      (tester) async {
        await _wi263MenuItem(tester, 'Rename');
        final semantics = tester.ensureSemantics();

        expect(
          _data(tester, find.text('Rename note')).flagsCollection.isHeader,
          isTrue,
        );
        _expectDisabled(_button(tester, 'Rename'), '', 'Rename unchanged');
        _expectEnabled(_button(tester, 'Cancel'), 'Cancel');

        await tester.enterText(_renameField(), wi263NewTitle);
        await tester.pump();

        _expectEnabled(_button(tester, 'Rename'), 'Rename changed');
        semantics.dispose();
      },
      variant: _ios,
    );

    testWidgets(
      'the delete confirm title is a header and its buttons are enabled leaf buttons',
      (tester) async {
        await _wi263MenuItem(tester, 'Delete…');
        final semantics = tester.ensureSemantics();

        expect(
          _data(
            tester,
            find.text('Delete $wi263SourdoughTitle?'),
          ).flagsCollection.isHeader,
          isTrue,
        );
        _expectEnabled(_button(tester, 'Delete'), 'Delete');
        _expectEnabled(_button(tester, 'Cancel'), 'Cancel');
        semantics.dispose();
      },
      variant: _ios,
    );

    testWidgets(
      'the write error alert title is a header and OK is an enabled leaf button',
      (tester) async {
        final rig = await _wi263MenuItem(
          tester,
          'Delete…',
          setup: (server) => server.refuseDelete = (
            status: 400,
            code: 'invalid_argument',
            message: 'not now',
          ),
        );
        await tapShown(tester, find.text('Delete'));
        final semantics = tester.ensureSemantics();
        expect(rig.writeError(tester), 'Could not delete note: not now');

        expect(
          _data(
            tester,
            find.byKey(wi263WriteErrorKey),
          ).flagsCollection.isHeader,
          isTrue,
        );
        _expectEnabled(_button(tester, 'OK'), 'OK');
        semantics.dispose();
      },
      variant: _ios,
    );

    testWidgets(
      'the deleted banner is a live region and Copy my text and Close are enabled leaf buttons',
      (tester) async {
        final rig = await pumpNoteActions(tester);
        await rig.openFromNotes(tester, wi263Sourdough);
        await rig.tapEdit(tester);
        rig.server.deleteElsewhere(wi263Sourdough);
        await rig.backgroundAndResume(tester);
        final semantics = tester.ensureSemantics();

        final banner = _data(tester, find.byKey(wi263DeletedBannerKey));
        expect(banner.flagsCollection.isLiveRegion, isTrue);
        expect(banner.label, contains('This note was deleted on nas'));
        for (final label in ['Copy my text', 'Close']) {
          final node = _button(tester, label);
          _expectEnabled(node, label);
          expect(node.getSemanticsData().flagsCollection.isButton, isTrue);
        }
        semantics.dispose();
      },
      variant: _ios,
    );
  });

  group('AC11 the alerts while a request runs', () {
    testWidgets(
      'a Rename alert stays up while its request runs and ignores Cancel the scrim and typing then closes',
      (tester) async {
        final rig = await _wi263MenuItem(tester, 'Rename');
        await tester.enterText(_renameField(), wi263NewTitle);
        await tester.pump();
        expect(tester.widget<EditableText>(_renameField()).readOnly, isFalse);
        final gate = rig.server.holdUpdates = Completer<void>();

        await tapShown(tester, find.text('Rename'));

        expect(rig.patches(wi263Sourdough), hasLength(1));
        expect(shown(find.text('Rename note')), findsOneWidget, reason: 'up');
        expect(tester.widget<EditableText>(_renameField()).readOnly, isTrue);
        await tester.tap(shown(find.text('Cancel')));
        await settleMobile(tester);
        expect(shown(find.text('Rename note')), findsOneWidget);
        await _tapScrim(tester);
        expect(shown(find.text('Rename note')), findsOneWidget);

        gate.complete();
        rig.server.holdUpdates = null;
        await settleMobile(tester);

        expect(find.text('Rename note'), findsNothing);
        expect(rig.patches(wi263Sourdough), hasLength(1));
        expect(rig.server.notes[wi263Sourdough]!.title, wi263NewTitle);
      },
      variant: _ios,
    );

    testWidgets(
      'a delete confirm stays up while its request runs and ignores Cancel and the scrim then closes',
      (tester) async {
        final rig = await _wi263MenuItem(tester, 'Delete…');
        final gate = rig.server.holdDeletes = Completer<void>();

        await tapShown(tester, find.text('Delete'));

        expect(rig.deletes(wi263Sourdough), hasLength(1));
        const title = 'Delete $wi263SourdoughTitle?';
        expect(shown(find.text(title)), findsOneWidget, reason: 'up');
        await tester.tap(shown(find.text('Cancel')));
        await settleMobile(tester);
        expect(shown(find.text(title)), findsOneWidget);
        await _tapScrim(tester);
        expect(shown(find.text(title)), findsOneWidget);

        gate.complete();
        rig.server.holdDeletes = null;
        await settleMobile(tester);

        expect(find.text(title), findsNothing);
        expect(rig.deletes(wi263Sourdough), hasLength(1));
        expect(rig.state.stackOf(MobileTab.notes), isEmpty);
      },
      variant: _ios,
    );

    testWidgets(
      'the scrim closes an idle Rename alert and delete confirm with no request but not the write error alert',
      (tester) async {
        final rig = await _wi263MenuItem(tester, 'Rename');
        await _tapScrim(tester);
        expect(find.text('Rename note'), findsNothing);
        expect(rig.noteWrites, 0);

        await rig.menu(tester, 'Delete…');
        await _tapScrim(tester);
        expect(find.text('Delete $wi263SourdoughTitle?'), findsNothing);
        expect(rig.noteWrites, 0);

        rig.server.refuseDelete = (
          status: 400,
          code: 'invalid_argument',
          message: 'not now',
        );
        await rig.menu(tester, 'Delete…');
        await tapShown(tester, find.text('Delete'));
        expect(rig.writeError(tester), 'Could not delete note: not now');
        await _tapScrim(tester);
        expect(
          shown(find.byKey(wi263WriteErrorKey)),
          findsOneWidget,
          reason: 'only OK closes the write error alert',
        );
        await tapShown(tester, find.byKey(wi263WriteErrorOkKey));
        expect(find.byKey(wi263WriteErrorKey), findsNothing);
      },
      variant: _ios,
    );

    testWidgets(
      'the keyboard done action in the Rename alert renames when the title changed and does nothing when it did not',
      (tester) async {
        final rig = await _wi263MenuItem(tester, 'Rename');

        await tester.testTextInput.receiveAction(TextInputAction.done);
        await settleMobile(tester);
        expect(rig.noteWrites, 0, reason: 'unchanged');
        expect(shown(find.text('Rename note')), findsOneWidget);

        await tester.enterText(_renameField(), wi263NewTitle);
        await tester.pump();
        await tester.testTextInput.receiveAction(TextInputAction.done);
        await settleMobile(tester);

        expect(rig.patches(wi263Sourdough), hasLength(1));
        expect(rig.patches(wi263Sourdough).single['title'], wi263NewTitle);
        expect(find.text('Rename note'), findsNothing);
      },
      variant: _ios,
    );
  });

  group('AC16 the keyboard', () {
    testWidgets('the Rename alert is centred above the keyboard', (
      tester,
    ) async {
      await _wi263MenuItem(tester, 'Rename');
      final before = tester.getRect(_alertCard('Rename note')).center.dy;
      expect(before, closeTo(422, 30), reason: 'centred without a keyboard');

      tester.view.viewInsets = const FakeViewPadding(bottom: _keyboard);
      addTearDown(tester.view.resetViewInsets);
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 300));

      final rect = tester.getRect(_alertCard('Rename note'));
      expect(rect.bottom, lessThanOrEqualTo(844 - _keyboard));
      expect(
        rect.center.dy,
        closeTo((16 + 844 - _keyboard - 16) / 2, 6),
        reason: 'centred in the space above the keyboard',
      );
    }, variant: _ios);

    testWidgets('New note ends above the keyboard', (tester) async {
      final rig = await pumpNoteActions(tester);
      await rig.tapTab(tester, MobileTab.notes);
      await tapShown(tester, find.byKey(wi263NotesNewKey));
      await tapShown(tester, find.byKey(const Key('mobile-notes-new-note')));
      final scroll = find
          .ancestor(
            of: shown(find.byKey(wi263NewNoteTitleKey)),
            matching: find.byType(SingleChildScrollView),
          )
          .first;
      expect(tester.getRect(scroll).bottom, closeTo(844, 1));

      tester.view.viewInsets = const FakeViewPadding(bottom: _keyboard);
      addTearDown(tester.view.resetViewInsets);
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 300));

      expect(tester.getRect(scroll).bottom, closeTo(844 - _keyboard, 1));
    }, variant: _ios);
  });
}
