// WI #308 (Spec #299 Req 19, ruling D9): the keyboard row (accessory bar
// and Done) at a bottom inset of 0. One predicate, `mobileKeyboardRowShown`
// = the editor is active and (the bottom inset is above 0 or an editor
// field has the focus), places the row in the editor, the nav-bar Done on
// its complement (Today and the note screen) and hides the tab bar while it
// holds. At inset 0 the row sits at the bottom of the screen above the
// bottom safe area. A provider holds the focused editor's noteId: set when
// a field gains the focus, cleared on a loss only while it still holds that
// noteId. The rig's `keyboardDown` unfocuses the field; `hardwareKeyboard`
// keeps it focused at inset 0 (an iPad keyboard with the shortcuts bar
// hidden).
import 'dart:async';

import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:material_ui/material_ui.dart';
import 'package:open_memex_app/src/mobile/editor/accessory_bar.dart';
import 'package:open_memex_app/src/mobile/editor/mobile_editor.dart';
import 'package:open_memex_app/src/mobile/editor/web_link_dialog.dart';
import 'package:open_memex_app/src/state/editor_controller.dart'
    show editorControllerProvider;
import 'package:open_memex_app/src/state/mobile/editor_focus.dart';
import 'package:open_memex_app/src/state/mobile/mobile_selection.dart'
    show MobileTab;
import 'package:open_memex_app/src/state/mobile/note_actions_state.dart'
    show mobileDeletedNotesProvider;

import '../../support/font_fetch_hold.dart';
import '../../support/mobile_accessory_rig.dart';
import '../../support/mobile_editor_rig.dart';
import '../../support/mobile_pump.dart';
import '../../support/mobile_shell_rig.dart' show mobileTabKey, shown;

final _ios = TargetPlatformVariant.only(TargetPlatform.iOS);

/// Every shown Done (Key `mobile-editor-done`).
Finder _wi308Done() => shown(find.byKey(mobileEditorDoneKey));

/// The keyboard row's Done: the one inside the editor.
Finder _wi308RowDone() => shown(
  find.descendant(
    of: find.byType(MobileEditor),
    matching: find.byKey(mobileEditorDoneKey),
  ),
);

/// How many shown Dones are the nav bar's (outside the editor).
int _wi308NavDones() =>
    _wi308Done().evaluate().length - _wi308RowDone().evaluate().length;

/// The shown tab bar's Today tab (one column only).
Finder _wi308TabBar() => shown(find.byKey(mobileTabKey(MobileTab.today)));

/// Expects the keyboard row up with its Done the only one shown.
void _wi308ExpectRow(String state) {
  expect(_wi308Done(), findsOneWidget, reason: '$state: exactly one Done');
  expect(_wi308RowDone(), findsOneWidget, reason: '$state: the row Done');
  expect(_wi308NavDones(), 0, reason: '$state: no nav-bar Done');
  expect(find.byType(AccessoryBar), findsOneWidget, reason: '$state: bar');
}

/// Expects the keyboard row gone and the nav-bar Done the only one shown.
void _wi308ExpectNav(String state) {
  expect(_wi308Done(), findsOneWidget, reason: '$state: exactly one Done');
  expect(_wi308NavDones(), 1, reason: '$state: the nav-bar Done');
  expect(find.byType(AccessoryBar), findsNothing, reason: '$state: no bar');
  expect(
    find.descendant(
      of: find.byType(MobileEditor),
      matching: find.byKey(mobileEditorDoneKey),
    ),
    findsNothing,
    reason: '$state: the keyboard row is not built',
  );
}

/// The editor field's EditableText, painted or covered.
Finder _wi308Editable() => find.descendant(
  of: find.byKey(mobileEditorFieldKey),
  matching: find.byType(EditableText),
);

/// Unfocuses the editor field without touching the view's insets.
Future<void> _wi308Unfocus(WidgetTester tester) async {
  tester.widget<EditableText>(_wi308Editable()).focusNode.unfocus();
  await settleMobile(tester);
}

/// The Mobile app at [size], with the topic note in the editor when
/// [topic], else Today's, and the bottom safe area [safeBottom].
Future<EditorRig> _wi308Pump(
  WidgetTester tester, {
  required MobileSize size,
  bool topic = false,
  double safeBottom = 0,
}) async {
  tester.view.padding = FakeViewPadding(bottom: safeBottom);
  final rig = await pumpEditorApp(tester, size: size);
  if (topic) await rig.editTopic(tester);
  return rig;
}

void main() {
  holdFontFetches();

  group('AC6 the keyboard row at inset 0', () {
    for (final (name, size, topic, safe) in [
      (
        'with a hardware keyboard on iPhone the Today keyboard row shows at the bottom of the screen above the safe area',
        MobileSize.iPhone,
        false,
        34.0,
      ),
      (
        'with a hardware keyboard on iPhone the note editor keyboard row shows at the bottom of the screen above the safe area',
        MobileSize.iPhone,
        true,
        34.0,
      ),
      (
        'with a hardware keyboard on iPad the Today keyboard row shows at the bottom of the screen above the safe area',
        MobileSize.iPad,
        false,
        20.0,
      ),
      (
        'with a hardware keyboard on iPad the note editor keyboard row shows at the bottom of the screen above the safe area',
        MobileSize.iPad,
        true,
        20.0,
      ),
    ]) {
      testWidgets(name, (tester) async {
        final rig = await _wi308Pump(
          tester,
          size: size,
          topic: topic,
          safeBottom: safe,
        );
        await rig.hardwareKeyboard(tester);

        expect(rig.fieldFocused(tester), isTrue);
        expect(
          MediaQuery.viewInsetsOf(tester.element(rig.field)).bottom,
          0,
          reason: 'no keyboard inset',
        );
        _wi308ExpectRow('hardware keyboard');
        final done = tester.getRect(_wi308RowDone());
        final height = size.window.height;
        expect(done.bottom, closeTo(height - safe, 1), reason: 'above safe');
        expect(done.height, greaterThanOrEqualTo(44));
        final editor = tester.getRect(
          find.ancestor(
            of: _wi308RowDone(),
            matching: find.byType(MobileEditor),
          ),
        );
        expect(done.right, closeTo(editor.right, 1), reason: 'trailing end');
        final bar = tester.getRect(find.byType(AccessoryBar));
        expect(bar.center.dy, closeTo(done.center.dy, 1), reason: 'one row');
        // The bar scrolls horizontally in the room beside Done (on iPhone it
        // is wider than that room), so the viewport sits left of Done.
        final viewport = tester.getRect(
          find
              .ancestor(
                of: find.byType(AccessoryBar),
                matching: find.byType(SingleChildScrollView),
              )
              .first,
        );
        expect(viewport.right, lessThanOrEqualTo(done.left + 0.5));
        expect(viewport.left, closeTo(editor.left, 1), reason: 'leading end');
        expect(tester.takeException(), isNull);
      }, variant: _ios);
    }

    testWidgets(
      'with the focus lost at inset 0 the keyboard row hides and the nav bar Done shows',
      (tester) async {
        final rig = await _wi308Pump(tester, size: MobileSize.iPhone);
        await rig.hardwareKeyboard(tester);
        _wi308ExpectRow('focused at inset 0');

        await _wi308Unfocus(tester);

        expect(rig.fieldFocused(tester), isFalse);
        _wi308ExpectNav('focus lost at inset 0');
        expect(_wi308TabBar(), findsOneWidget, reason: 'the tab bar is back');
      },
      variant: _ios,
    );

    testWidgets(
      'with the keyboard up the keyboard row sits on the keyboard as before with or without the field focus',
      (tester) async {
        final rig = await _wi308Pump(
          tester,
          size: MobileSize.iPhone,
          safeBottom: 34,
        );
        await rig.hardwareKeyboard(tester);
        _wi308ExpectRow('hardware keyboard');

        await rig.keyboardUp(tester);
        _wi308ExpectRow('keyboard up');
        final keyboardTop = 844.0 - wi261KeyboardHeight;
        expect(
          tester.getRect(_wi308RowDone()).bottom,
          closeTo(keyboardTop, 1),
          reason: 'on the keyboard, no safe area added under it',
        );

        await _wi308Unfocus(tester);
        _wi308ExpectRow('keyboard up, field unfocused');
        expect(tester.getRect(_wi308RowDone()).bottom, closeTo(keyboardTop, 1));
        expect(_wi308TabBar(), findsNothing, reason: 'hidden on the keyboard');
      },
      variant: _ios,
    );
  });

  group('AC7 exactly one Done in every keyboard state', () {
    for (final (name, size, topic) in [
      (
        'exactly one Done shows on Today on iPhone in every keyboard state and the tab bar hides while the row shows',
        MobileSize.iPhone,
        false,
      ),
      (
        'exactly one Done shows in the note editor on iPhone in every keyboard state and the tab bar hides while the row shows',
        MobileSize.iPhone,
        true,
      ),
      (
        'exactly one Done shows on Today on iPad in every keyboard state',
        MobileSize.iPad,
        false,
      ),
      (
        'exactly one Done shows in the note editor on iPad in every keyboard state',
        MobileSize.iPad,
        true,
      ),
    ]) {
      testWidgets(name, (tester) async {
        final rig = await _wi308Pump(tester, size: size, topic: topic);
        final oneColumn = size == MobileSize.iPhone;

        Future<void> step(String state, {required bool row}) async {
          if (row) {
            _wi308ExpectRow(state);
          } else {
            _wi308ExpectNav(state);
          }
          if (oneColumn) {
            expect(
              _wi308TabBar(),
              row ? findsNothing : findsOneWidget,
              reason: '$state: the tab bar hides only while the row shows',
            );
          }
        }

        await rig.hardwareKeyboard(tester);
        await step('hardware keyboard', row: true);

        await rig.keyboardDown(tester);
        await step('keyboard down', row: false);

        await rig.keyboardUp(tester);
        await tester.showKeyboard(_wi308Editable());
        await settleMobile(tester);
        await step('soft keyboard up', row: true);

        await _wi308Unfocus(tester);
        await step('keyboard up, field unfocused', row: true);

        await rig.keyboardDown(tester);
        await step('keyboard down again', row: false);

        await rig.hardwareKeyboard(tester);
        await step('hardware keyboard again', row: true);
      }, variant: _ios);
    }
  });

  group('AC8 the focus provider', () {
    test('the focus provider holds the noteId of the editor field that gained the focus', () {
      final container = ProviderContainer();
      addTearDown(container.dispose);
      final focus = container.read(mobileFocusedEditorProvider.notifier);
      expect(container.read(mobileFocusedEditorProvider), isNull);

      focus.gained('note-a');
      expect(container.read(mobileFocusedEditorProvider), 'note-a');

      focus.lost('note-a');
      expect(container.read(mobileFocusedEditorProvider), isNull);
    });

    test('a focus loss from another note editor after the new note gained the focus does not clear it', () {
      final container = ProviderContainer();
      addTearDown(container.dispose);
      final focus = container.read(mobileFocusedEditorProvider.notifier);
      final noteIds = ['note-a', 'note-b'];

      focus.gained(noteIds[0]);
      focus.gained(noteIds[1]);
      focus.lost(noteIds[0]);
      expect(container.read(mobileFocusedEditorProvider), 'note-b');

      focus.lost(noteIds[1]);
      expect(container.read(mobileFocusedEditorProvider), isNull);
    });

    test('a focus loss reported before the new note gains the focus leaves the new note focused', () {
      final container = ProviderContainer();
      addTearDown(container.dispose);
      final focus = container.read(mobileFocusedEditorProvider.notifier);

      focus.gained('note-a');
      focus.lost('note-a');
      focus.gained('note-b');
      expect(container.read(mobileFocusedEditorProvider), 'note-b');

      focus.lost('note-a');
      expect(
        container.read(mobileFocusedEditorProvider),
        'note-b',
        reason: 'a late loss from the old note changes nothing',
      );
    });

    test(
      'a focus loss while no editor field holds the focus leaves it empty',
      () {
        final container = ProviderContainer();
        addTearDown(container.dispose);
        final focus = container.read(mobileFocusedEditorProvider.notifier);

        focus.lost('note-a');
        expect(container.read(mobileFocusedEditorProvider), isNull);

        focus.gained('note-a');
        focus.gained('note-a');
        expect(container.read(mobileFocusedEditorProvider), 'note-a');
      },
    );

    // Each case is a flipping pair: the same inputs but one, the row shown
    // with the first and hidden with the second.
    for (final (name, shownWith, hiddenWith) in [
      (
        'the keyboard row predicate inset arm shows the row with the keyboard up and no field focus but not at inset 0',
        (active: true, inset: wi261KeyboardHeight, focused: false),
        (active: true, inset: 0.0, focused: false),
      ),
      (
        'the keyboard row predicate counts a fractional inset above 0 as the keyboard up',
        (active: true, inset: 0.5, focused: false),
        (active: true, inset: 0.0, focused: false),
      ),
      (
        'the keyboard row predicate focus arm shows the row at inset 0 with an editor field focused but not without',
        (active: true, inset: 0.0, focused: true),
        (active: true, inset: 0.0, focused: false),
      ),
      (
        'the keyboard row predicate hides the row for an inactive editor with the keyboard up and the field focused',
        (active: true, inset: wi261KeyboardHeight, focused: true),
        (active: false, inset: wi261KeyboardHeight, focused: true),
      ),
      (
        'the keyboard row predicate hides the row for an inactive editor with the keyboard up and no field focus',
        (active: true, inset: wi261KeyboardHeight, focused: false),
        (active: false, inset: wi261KeyboardHeight, focused: false),
      ),
      (
        'the keyboard row predicate hides the row for an inactive editor at inset 0 with an editor field focused',
        (active: true, inset: 0.0, focused: true),
        (active: false, inset: 0.0, focused: true),
      ),
    ]) {
      test(name, () {
        bool shows(({bool active, double inset, bool focused}) c) =>
            mobileKeyboardRowShown(
              active: c.active,
              bottomInset: c.inset,
              editorFocused: c.focused,
            );
        expect(shows(shownWith), isTrue, reason: 'shown with $shownWith');
        expect(shows(hiddenWith), isFalse, reason: 'hidden with $hiddenWith');
      });
    }

    testWidgets(
      'the editor field focus sets the focus provider to its noteId and losing it clears it',
      (tester) async {
        final rig = await _wi308Pump(tester, size: MobileSize.iPhone);
        await rig.hardwareKeyboard(tester);
        expect(rig.read(mobileFocusedEditorProvider), wi261TodayNote);

        await rig.keyboardDown(tester);
        expect(rig.read(mobileFocusedEditorProvider), isNull);

        await rig.hardwareKeyboard(tester);
        expect(rig.read(mobileFocusedEditorProvider), wi261TodayNote);
      },
      variant: _ios,
    );

    testWidgets(
      'on iPad editing a note after Today leaves the focus provider on the new note with the keyboard row shown',
      (tester) async {
        final rig = await _wi308Pump(tester, size: MobileSize.iPad);
        await rig.hardwareKeyboard(tester);
        expect(rig.read(mobileFocusedEditorProvider), wi261TodayNote);

        await rig.editTopic(tester);
        await settleMobile(tester);

        expect(rig.read(mobileFocusedEditorProvider), wi261TopicNote);
        expect(rig.fieldFocused(tester), isTrue);
        _wi308ExpectRow('the new note focused');
      },
      variant: _ios,
    );

    testWidgets(
      'leaving the note editor with back while its field has the focus clears the focus provider and the tab bar shows again',
      (tester) async {
        final rig = await _wi308Pump(
          tester,
          size: MobileSize.iPhone,
          topic: true,
        );
        await rig.hardwareKeyboard(tester);
        expect(rig.read(mobileFocusedEditorProvider), wi261TopicNote);
        expect(_wi308TabBar(), findsNothing, reason: 'the row shows');

        final popped = rig.selection.pop();
        await settleMobile(tester);
        await popped;
        await settleMobile(tester);

        expect(find.byKey(mobileEditorFieldKey), findsNothing);
        expect(rig.read(mobileFocusedEditorProvider), isNull);
        expect(_wi308TabBar(), findsOneWidget, reason: 'no row, tab bar');
        expect(find.byType(AccessoryBar), findsNothing);
      },
      variant: _ios,
    );
  });

  group('AC9 the Add web link dialog with a hardware keyboard', () {
    testWidgets(
      'with the Add web link dialog open and a hardware keyboard the keyboard row unmounts',
      (tester) async {
        final rig = await pumpAccessoryEditor(tester, keyboardUp: false);
        await rig.hardwareKeyboard(tester);
        await wi262Type(tester, rig, 'Buy flour today\n');
        await wi262Select(
          tester,
          rig,
          const TextSelection(baseOffset: 4, extentOffset: 9),
        );
        expect(find.byType(AccessoryBar), findsOneWidget, reason: 'row up');

        await wi262Tap(tester, wi262WebLinkKey);
        expect(find.byKey(mobileWebLinkDialogKey), findsOneWidget);
        expect(wi262FieldFocused(tester), isFalse, reason: 'the dialog has it');
        expect(
          rig.read(mobileFocusedEditorProvider),
          isNull,
          reason: 'no editor field has the focus',
        );
        expect(find.byType(AccessoryBar), findsNothing, reason: 'unmounted');
        expect(
          find.descendant(
            of: find.byType(MobileEditor),
            matching: find.byKey(mobileEditorDoneKey),
          ),
          findsNothing,
          reason: 'the keyboard row is not built',
        );

        await tester.enterText(
          find.descendant(
            of: find.byKey(mobileWebLinkUrlFieldKey),
            matching: find.byType(EditableText),
            matchRoot: true,
          ),
          'example.com/flour',
        );
        await settleMobile(tester);
        await tester.tap(shown(find.byKey(mobileWebLinkAddKey)));
        await settleMobile(tester);

        expect(find.byKey(mobileWebLinkDialogKey), findsNothing);
        expect(
          wi262Controller(tester).text,
          'Buy [flour](https://example.com/flour) today\n',
          reason: 'Add still applies after the bar unmounted',
        );
        expect(wi262FieldFocused(tester), isTrue, reason: 'focus back');
        expect(find.byType(AccessoryBar), findsOneWidget, reason: 'row back');
        expect(tester.takeException(), isNull);
      },
      variant: _ios,
    );
  });

  group('the focus flag follows an editor that takes edits', () {
    for (final (name, soft) in [
      (
        'a note deleted elsewhere while focused with a hardware keyboard unmounts the keyboard row and shows the nav bar Done and sends no save',
        false,
      ),
      (
        'a note deleted elsewhere while focused after the soft keyboard went down unmounts the keyboard row and shows the nav bar Done and sends no save',
        true,
      ),
    ]) {
      testWidgets(name, (tester) async {
        final rig = await _wi308Pump(tester, size: MobileSize.iPhone);
        if (soft) {
          await rig.keyboardUp(tester);
          await tester.showKeyboard(_wi308Editable());
          await settleMobile(tester);
          tester.view.viewInsets = FakeViewPadding.zero;
          await settleMobile(tester);
          expect(rig.fieldFocused(tester), isTrue, reason: 'focus survives');
        } else {
          await rig.hardwareKeyboard(tester);
        }
        _wi308ExpectRow('focused and editable');
        expect(rig.read(mobileFocusedEditorProvider), wi261TodayNote);
        final before = rig.patches(wi261TodayNote).length;

        rig.read(mobileDeletedNotesProvider.notifier).state = {wi261TodayNote};
        await settleMobile(tester);

        expect(rig.fieldFocused(tester), isTrue, reason: 'field keeps focus');
        expect(rig.read(mobileFocusedEditorProvider), isNull);
        _wi308ExpectNav('deleted while focused');
        expect(_wi308TabBar(), findsOneWidget, reason: 'tab bar is back');
        await rig.advance(tester, const Duration(seconds: 3));
        expect(rig.patches(wi261TodayNote), hasLength(before), reason: 'save');

        rig.read(mobileDeletedNotesProvider.notifier).state = {};
        await settleMobile(tester);

        expect(rig.read(mobileFocusedEditorProvider), wi261TodayNote);
        _wi308ExpectRow('no longer deleted');
        expect(_wi308TabBar(), findsNothing, reason: 'the row shows again');
      }, variant: _ios);
    }

    testWidgets(
      'a field focused while the editor holds no note shows no keyboard row at inset 0 and the row comes back once it holds the note',
      (tester) async {
        final rig = await _wi308Pump(tester, size: MobileSize.iPhone);
        await rig.hardwareKeyboard(tester);
        _wi308ExpectRow('focused and editable');

        final editor = rig.read(editorControllerProvider.notifier);
        editor.loadNote(null);
        await settleMobile(tester);
        expect(editor.activeNoteId, isNull);
        tester.widget<EditableText>(_wi308Editable()).focusNode.requestFocus();
        await settleMobile(tester);

        expect(rig.fieldFocused(tester), isTrue, reason: 'loading, focused');
        expect(rig.read(mobileFocusedEditorProvider), isNull);
        _wi308ExpectNav('focused while loading');
        expect(_wi308TabBar(), findsOneWidget, reason: 'tab bar shows');

        final reload = rig.selection.selectTab(MobileTab.days);
        await settleMobile(tester);
        await reload;
        final back = rig.selection.selectTab(MobileTab.today);
        await settleMobile(tester);
        await back;
        await tester.showKeyboard(_wi308Editable());
        await settleMobile(tester);

        expect(editor.activeNoteId, wi261TodayNote);
        expect(rig.read(mobileFocusedEditorProvider), wi261TodayNote);
        _wi308ExpectRow('holds the note again');
      },
      variant: _ios,
    );

    testWidgets(
      'the first edit of a day never shows the nav bar Done or the tab bar in any frame while the hardware keyboard is up',
      (tester) async {
        final rig = await pumpEditorApp(
          tester,
          todayNote: false,
          setup: (r) => r.serveCreate(
            wi261CreatedNote,
            title: wi261Today,
            body: 'Planted garlic',
          ),
        );
        await rig.hardwareKeyboard(tester);
        final frames = <String>[];
        var recording = true;
        tester.binding.addPersistentFrameCallback((_) {
          if (!recording) return;
          final tabs = _wi308TabBar().evaluate().length;
          final rows = _wi308RowDone().evaluate().length;
          final navs = _wi308NavDones();
          frames.add(
            'flag=${rig.read(mobileFocusedEditorProvider) != null} '
            'tabs=$tabs row=$rows nav=$navs',
          );
        });

        await rig.type(tester, 'Planted garlic');
        await rig.advance(tester, const Duration(milliseconds: 500));
        recording = false;

        expect(rig.selection.state.todayNoteId, wi261CreatedNote);
        expect(frames, isNotEmpty);
        expect(
          frames.where((f) => f != 'flag=true tabs=0 row=1 nav=0'),
          isEmpty,
          reason:
              'every frame has the flag, the row and no tab bar or nav Done',
        );
      },
      variant: _ios,
    );

    testWidgets(
      'a day change while focused clears the flag of the old note when the new note is still loading',
      (tester) async {
        const nextNote = '01M6B4NEXT0000000000000A04';
        final rig = await pumpEditorApp(
          tester,
          setup: (r) => r
            ..serveDays({wi261Today: wi261TodayNote, wi261Tomorrow: nextNote})
            ..serveNote(
              nextNote,
              title: wi261Tomorrow,
              body: 'Pruned the figs',
              role: 'daily',
            )
            ..serveSave(nextNote),
        );
        await rig.hardwareKeyboard(tester);
        expect(rig.read(mobileFocusedEditorProvider), wi261TodayNote);
        rig.server.onRequest = (request) =>
            request.url.path.endsWith('/notes/$nextNote')
            ? Completer<http.Response>().future
            : null;

        rig.clock.advanceTo(DateTime(2026, 12, 1, 0, 5));
        await settleMobile(tester);

        expect(rig.selection.state.todayNoteId, nextNote, reason: 'rolled');
        expect(
          rig.read(editorControllerProvider.notifier).activeNoteId,
          isNull,
          reason: 'the new note is still loading',
        );
        expect(
          rig.read(mobileFocusedEditorProvider),
          isNull,
          reason: 'the old note no longer holds the flag',
        );
        _wi308ExpectNav('the new note is loading');
        expect(_wi308TabBar(), findsOneWidget, reason: 'tab bar shows');
      },
      variant: _ios,
    );

    testWidgets(
      'a day change while focused never shows a frame with no keyboard row no nav bar Done and no tab bar',
      (tester) async {
        const nextNote = '01M6B4NEXT0000000000000A04';
        final rig = await pumpEditorApp(
          tester,
          setup: (r) => r
            ..serveDays({wi261Today: wi261TodayNote, wi261Tomorrow: nextNote})
            ..serveNote(
              nextNote,
              title: wi261Tomorrow,
              body: 'Pruned the figs',
              role: 'daily',
            )
            ..serveSave(nextNote),
        );
        await rig.hardwareKeyboard(tester);
        rig.server.onRequest = (request) =>
            request.url.path.endsWith('/notes/$nextNote')
            ? Completer<http.Response>().future
            : null;
        final frames = <String>[];
        var recording = true;
        tester.binding.addPersistentFrameCallback((_) {
          if (!recording) return;
          final tabs = _wi308TabBar().evaluate().length;
          final rows = _wi308RowDone().evaluate().length;
          final navs = _wi308NavDones();
          frames.add(
            'flag=${rig.read(mobileFocusedEditorProvider) != null} '
            'tabs=$tabs row=$rows nav=$navs',
          );
        });

        rig.clock.advanceTo(DateTime(2026, 12, 1, 0, 5));
        await settleMobile(tester);
        recording = false;

        expect(rig.selection.state.todayNoteId, nextNote, reason: 'rolled');
        expect(frames, isNotEmpty);
        expect(
          frames.where((f) => f.contains('tabs=0 row=0 nav=0')),
          isEmpty,
          reason: 'no frame without the row, the nav bar Done and the tab bar',
        );
        expect(
          frames.last,
          'flag=false tabs=1 row=0 nav=1',
          reason: 'ends on the nav bar Done and the tab bar',
        );
      },
      variant: _ios,
    );

    testWidgets(
      'the first edit of a day moves the focus flag from the virtual note to the created note and the row stays until the keyboard goes down',
      (tester) async {
        final rig = await pumpEditorApp(
          tester,
          todayNote: false,
          setup: (r) => r.serveCreate(
            wi261CreatedNote,
            title: wi261Today,
            body: 'Planted garlic',
          ),
        );
        await rig.hardwareKeyboard(tester);
        final virtual = rig.read(mobileFocusedEditorProvider);
        expect(virtual, isNotNull, reason: 'the virtual note holds the flag');
        expect(virtual, isNot(wi261CreatedNote));

        await rig.type(tester, 'Planted garlic');
        await rig.advance(tester, const Duration(milliseconds: 500));

        expect(rig.selection.state.todayNoteId, wi261CreatedNote);
        expect(rig.fieldFocused(tester), isTrue, reason: 'still typing');
        expect(rig.read(mobileFocusedEditorProvider), wi261CreatedNote);
        _wi308ExpectRow('after the create');
        expect(_wi308TabBar(), findsNothing, reason: 'the row shows');

        await rig.keyboardDown(tester);

        expect(rig.read(mobileFocusedEditorProvider), isNull);
        _wi308ExpectNav('keyboard down after the create');
        expect(_wi308TabBar(), findsOneWidget, reason: 'tab bar is back');
      },
      variant: _ios,
    );
  });

  group('AC10 the rig keyboard helpers', () {
    testWidgets(
      'the rig hardwareKeyboard keeps the field focused at inset 0 with the keyboard row shown and keyboardDown unfocuses it',
      (tester) async {
        final rig = await _wi308Pump(tester, size: MobileSize.iPhone);
        await rig.keyboardUp(tester);
        await tester.showKeyboard(_wi308Editable());
        await settleMobile(tester);
        expect(rig.fieldFocused(tester), isTrue);

        await rig.hardwareKeyboard(tester);
        expect(
          MediaQuery.viewInsetsOf(tester.element(rig.field)).bottom,
          0,
          reason: 'hardware keyboard: inset 0',
        );
        expect(rig.fieldFocused(tester), isTrue, reason: 'keeps the focus');
        _wi308ExpectRow('hardware keyboard');

        await rig.keyboardDown(tester);
        expect(rig.fieldFocused(tester), isFalse, reason: 'keyboardDown');
        _wi308ExpectNav('keyboard down');

        await rig.hardwareKeyboard(tester);
        expect(rig.fieldFocused(tester), isTrue, reason: 'takes the focus');
        _wi308ExpectRow('hardware keyboard again');
      },
      variant: _ios,
    );
  });
}
