// WI #261 (B4, fix round 1; Req 41, 42; rulings D19, C1 and 3): contracts of
// the editor that review r1 found unpinned.
// - D19: any change of the field's own controller saves, whoever makes it
//   (the accessory bar's wikilink, add photo's photo line), once after the
//   debounce; the editor's own load and refill writes never save.
// - Done after the first edit of a day with no Daily note keeps the keyboard
//   down once the create lands and Today moves onto the new note.
// - The field takes no typing while the controller does not hold its note.
// - A refused save's danger pill stays through the next edit, whatever the
//   status, until a save goes through.
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:open_memex_app/src/mobile/editor/mobile_editor.dart';
import 'package:open_memex_app/src/state/editor_controller.dart';
import 'package:open_memex_app/src/state/mobile/mobile_selection.dart';

import '../../support/font_fetch_hold.dart';
import '../../support/mobile_editor_rig.dart';
import '../../support/mobile_pump.dart';
import '../../support/mobile_shell_rig.dart' show shown, shownNavBar;

final _ios = TargetPlatformVariant.only(TargetPlatform.iOS);

const _debounce = Duration(milliseconds: 500);

const _barKey = ValueKey('wi261-r1-bar');
const _addPhotoKey = ValueKey('wi261-r1-add-photo');

/// The field's controller as the accessory bar slot gets it.
class _Slot {
  TextEditingController? controller;
}

/// Overrides that hand the field's controller to [slot] and let a tap on
/// the bar's add photo button run [addPhoto].
List<Override> _slots(
  _Slot slot, {
  void Function(String noteId, TextEditingController c)? addPhoto,
}) => [
  mobileAccessoryBarSlotProvider.overrideWithValue((controller, onAddPhoto) {
    slot.controller = controller;
    return GestureDetector(
      key: _addPhotoKey,
      behavior: HitTestBehavior.opaque,
      onTap: onAddPhoto,
      child: const SizedBox(key: _barKey, width: 44, height: 44),
    );
  }),
  if (addPhoto != null) mobileAddPhotoProvider.overrideWithValue(addPhoto),
];

/// Today's body saved with person text [person].
String _todaySaved(String person) =>
    '$person<!-- memex:topics -->\n[[Garden plan~about]]\n';

void main() {
  holdFontFetches();

  group('D19 a change of the field controller saves', () {
    testWidgets(
      'a programmatic controller edit saves once after the debounce',
      (tester) async {
        final slot = _Slot();
        final rig = await pumpEditorApp(tester, overrides: _slots(slot));
        await rig.keyboardUp(tester);
        final controller = slot.controller!;
        expect(
          identical(controller, rig.fieldWidget(tester).controller),
          isTrue,
          reason: 'the slot gets the field own controller',
        );

        final edited = '$wi261TodayPerson[[Garden plan]]\n';
        controller.text = edited;
        await tester.pump();
        expect(
          rig.patches(wi261TodayNote),
          isEmpty,
          reason: 'debounce pending',
        );
        expect(rig.status, SaveStatus.dirty);

        await rig.advance(tester, const Duration(milliseconds: 499));
        expect(rig.patches(wi261TodayNote), isEmpty, reason: '499 ms in');
        await rig.advance(tester, const Duration(milliseconds: 1));
        expect(rig.savedBodies(wi261TodayNote), [_todaySaved(edited)]);

        await rig.advance(tester, _debounce * 6);
        expect(
          rig.patches(wi261TodayNote),
          hasLength(1),
          reason: 'the save is not echoed back into another save',
        );
        expect(rig.fieldText(tester), edited);
      },
      variant: _ios,
    );

    testWidgets('a programmatic edit followed by typing saves once with both', (
      tester,
    ) async {
      final slot = _Slot();
      final rig = await pumpEditorApp(tester, overrides: _slots(slot));
      await rig.keyboardUp(tester);

      slot.controller!.text = '$wi261TodayPerson[[Garden plan]]\n';
      await tester.pump();
      await rig.advance(tester, const Duration(milliseconds: 300));
      final typed = '$wi261TodayPerson[[Garden plan]] and bulbs\n';
      await rig.type(tester, typed);
      await rig.advance(tester, const Duration(milliseconds: 300));
      expect(rig.patches(wi261TodayNote), isEmpty, reason: 'one debounce');
      await rig.advance(tester, const Duration(milliseconds: 200));

      expect(rig.savedBodies(wi261TodayNote), [_todaySaved(typed)]);
    }, variant: _ios);

    testWidgets('a programmatic controller edit is sent at once by Done', (
      tester,
    ) async {
      final slot = _Slot();
      final rig = await pumpEditorApp(tester, overrides: _slots(slot));
      await rig.keyboardUp(tester);
      final edited = '$wi261TodayPerson[[Garden plan]]\n';
      slot.controller!.text = edited;
      await tester.pump();

      await tester.tap(shown(find.byKey(mobileEditorDoneKey)));
      await settleMobile(tester);

      expect(rig.savedBodies(wi261TodayNote), [_todaySaved(edited)]);
    }, variant: _ios);

    testWidgets('a programmatic controller edit is sent at once on paused', (
      tester,
    ) async {
      final slot = _Slot();
      final rig = await pumpEditorApp(tester, overrides: _slots(slot));
      await rig.keyboardUp(tester);
      final edited = '$wi261TodayPerson[[Garden plan]]\n';
      slot.controller!.text = edited;
      await tester.pump();

      rig.mobile.lifecycle.pause();
      await settleMobile(tester);

      expect(rig.savedBodies(wi261TodayNote), [_todaySaved(edited)]);
    }, variant: _ios);

    testWidgets(
      'an add photo line written to the controller saves in a topic note with the Note footer bytes kept',
      (tester) async {
        final slot = _Slot();
        final rig = await pumpEditorApp(
          tester,
          overrides: _slots(
            slot,
            addPhoto: (noteId, c) => c.value = TextEditingValue(
              text: '${c.text}![[photo-1.jpg]]\n',
              selection: TextSelection.collapsed(
                offset: c.text.length + '![[photo-1.jpg]]\n'.length,
              ),
            ),
          ),
        );
        await rig.editTopic(tester);
        await rig.keyboardUp(tester);

        await tester.tap(shown(find.byKey(_addPhotoKey)));
        await tester.pump();
        expect(rig.patches(wi261TopicNote), isEmpty, reason: 'debounce');
        await rig.advance(tester, _debounce);

        expect(rig.savedBodies(wi261TopicNote), [
          '$wi261TopicPerson![[photo-1.jpg]]\n$wi261TopicFooter',
        ]);
        await rig.advance(tester, _debounce * 4);
        expect(rig.patches(wi261TopicNote), hasLength(1));
      },
      variant: _ios,
    );

    testWidgets('a selection only change of the controller saves nothing', (
      tester,
    ) async {
      final slot = _Slot();
      final rig = await pumpEditorApp(tester, overrides: _slots(slot));
      await rig.keyboardUp(tester);

      slot.controller!.selection = const TextSelection.collapsed(offset: 3);
      await tester.pump();
      slot.controller!.value = slot.controller!.value.copyWith(
        selection: const TextSelection(baseOffset: 1, extentOffset: 5),
      );
      await tester.pump();
      await rig.advance(tester, _debounce * 4);

      expect(rig.patches(wi261TodayNote), isEmpty);
      expect(rig.status, isNot(SaveStatus.dirty));
    }, variant: _ios);

    testWidgets('typing in the field is one save per debounce', (tester) async {
      final rig = await pumpEditorApp(tester);
      final typed = '${wi261TodayPerson}Planted garlic\n';

      await rig.type(tester, '${wi261TodayPerson}Planted');
      await rig.type(tester, typed);
      await rig.advance(tester, _debounce);

      expect(rig.savedBodies(wi261TodayNote), [_todaySaved(typed)]);
      await rig.advance(tester, _debounce * 4);
      expect(rig.patches(wi261TodayNote), hasLength(1));
    }, variant: _ios);

    testWidgets(
      'loading a note and moving between notes writes the field without saving',
      (tester) async {
        final rig = await pumpEditorApp(tester);
        expect(rig.fieldText(tester), wi261TodayPerson);
        expect(rig.status, isNot(SaveStatus.dirty), reason: 'Today loaded');
        await rig.advance(tester, _debounce * 4);
        expect(rig.patches(wi261TodayNote), isEmpty, reason: 'load');

        await rig.editTopic(tester);
        expect(rig.fieldText(tester), wi261TopicPerson);
        expect(rig.status, isNot(SaveStatus.dirty), reason: 'topic loaded');
        await rig.advance(tester, _debounce * 4);
        expect(rig.patches(wi261TopicNote), isEmpty, reason: 'second load');

        final away = rig.selection.selectTab(MobileTab.today);
        await settleMobile(tester);
        await away;
        expect(rig.fieldText(tester), wi261TodayPerson);
        await rig.advance(tester, _debounce * 4);
        expect(rig.patches(wi261TodayNote), isEmpty, reason: 'back to Today');
        expect(rig.patches(wi261TopicNote), isEmpty);
      },
      variant: _ios,
    );

    testWidgets(
      'a change made on the server refills the field without saving it back',
      (tester) async {
        final rig = await pumpEditorApp(tester);
        const refilled = 'Changed on the laptop\n';
        rig.serveNote(
          wi261TodayNote,
          title: wi261Today,
          body: '$refilled<!-- memex:topics -->\n[[Garden plan~about]]\n',
          role: 'daily',
          version: 2,
        );

        rig.mobile.lifecycle.pause();
        await settleMobile(tester);
        rig.mobile.lifecycle.resume();
        await settleMobile(tester);

        expect(rig.fieldText(tester), refilled, reason: 'the refill landed');
        await rig.advance(tester, _debounce * 4);
        expect(
          rig.patches(wi261TodayNote),
          isEmpty,
          reason: 'the server own text is never sent back',
        );
        expect(rig.status, isNot(SaveStatus.dirty));
      },
      variant: _ios,
    );
  });

  group('Done after the first edit of a day keeps the keyboard down', () {
    testWidgets(
      'Done after a first edit keeps the keyboard down once the create lands and Today moves to the new note',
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
        await rig.keyboardUp(tester);
        await rig.type(tester, 'Planted garlic');
        expect(rig.fieldFocused(tester), isTrue);

        await tester.tap(shown(find.byKey(mobileEditorDoneKey)));
        await tester.pump();
        await rig.keyboardDown(tester);

        expect(rig.creates, hasLength(1), reason: 'Done sent the create');
        expect(
          rig.selection.state.todayNoteId,
          wi261CreatedNote,
          reason: 'Today moved onto the new Daily note',
        );
        expect(rig.fieldText(tester), 'Planted garlic');
        expect(rig.fieldFocused(tester), isFalse, reason: 'focus stays off');
        expect(tester.testTextInput.isVisible, isFalse, reason: 'keyboard');
        expect(find.byKey(_barKey), findsNothing);
      },
      variant: _ios,
    );

    testWidgets(
      'the Today nav bar Done after a first edit keeps the keyboard down once the create lands',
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
        await rig.type(tester, 'Planted garlic');
        expect(rig.fieldFocused(tester), isTrue);
        await rig.keyboardDown(tester);

        final done = find.descendant(
          of: shownNavBar(),
          matching: find.byKey(mobileEditorDoneKey),
        );
        expect(done, findsOneWidget, reason: 'keyboard down: Done in nav bar');
        await tester.tap(done);
        await settleMobile(tester);

        expect(rig.creates, hasLength(1));
        expect(rig.selection.state.todayNoteId, wi261CreatedNote);
        expect(rig.fieldText(tester), 'Planted garlic');
        expect(rig.fieldFocused(tester), isFalse);
        expect(tester.testTextInput.isVisible, isFalse, reason: 'keyboard');
      },
      variant: _ios,
    );

    testWidgets('typing on through the create keeps the focus and the caret', (
      tester,
    ) async {
      final rig = await pumpEditorApp(
        tester,
        todayNote: false,
        setup: (r) => r.serveCreate(
          wi261CreatedNote,
          title: wi261Today,
          body: 'Planted garlic',
        ),
      );
      await rig.type(tester, 'Planted garlic');
      await rig.advance(tester, _debounce);

      expect(rig.selection.state.todayNoteId, wi261CreatedNote);
      expect(rig.fieldFocused(tester), isTrue, reason: 'still typing');
      expect(rig.fieldText(tester), 'Planted garlic');
      expect(
        rig.fieldSelection(tester),
        const TextSelection.collapsed(offset: 'Planted garlic'.length),
      );
    }, variant: _ios);
  });

  group('the field while the controller holds no note', () {
    testWidgets(
      'the field is read only while the controller holds no note and takes typing again once it does',
      (tester) async {
        final rig = await pumpEditorApp(tester);
        expect(rig.fieldWidget(tester).readOnly, isFalse, reason: 'loaded');

        final editor = rig.read(editorControllerProvider.notifier);
        editor.loadNote(null);
        await tester.pump();
        await tester.pump();
        expect(editor.activeNoteId, isNull);
        expect(rig.fieldWidget(tester).readOnly, isTrue, reason: 'loading');

        final reload = rig.selection.selectTab(MobileTab.days);
        await settleMobile(tester);
        await reload;
        final back = rig.selection.selectTab(MobileTab.today);
        await settleMobile(tester);
        await back;
        expect(editor.activeNoteId, wi261TodayNote);
        expect(rig.fieldWidget(tester).readOnly, isFalse, reason: 'held');
        await rig.type(tester, '${wi261TodayPerson}x\n');
        await rig.advance(tester, _debounce);
        expect(rig.savedBodies(wi261TodayNote), [
          _todaySaved('${wi261TodayPerson}x\n'),
        ]);
      },
      variant: _ios,
    );

    testWidgets(
      'text pushed into the field while the controller holds no note is never sent as an edit',
      (tester) async {
        final slot = _Slot();
        final rig = await pumpEditorApp(tester, overrides: _slots(slot));
        await rig.keyboardUp(tester);
        final controller = slot.controller!;
        final before = controller.text;
        final editor = rig.read(editorControllerProvider.notifier);
        editor.loadNote(null);
        await tester.pump();

        controller.text = '${before}lost';
        await tester.pump();
        await rig.advance(tester, _debounce * 4);

        expect(rig.patches(wi261TodayNote), isEmpty);
        expect(editor.activeNoteId, isNull);
      },
      variant: _ios,
    );
  });

  group('the danger pill stays until a save goes through', () {
    testWidgets(
      'after a refused save the danger pill stays through the next edit while it is dirty saving and refused again until a save succeeds',
      (tester) async {
        final rig = await pumpEditorApp(
          tester,
          setup: (r) => r.refuseSave(wi261TodayNote),
        );
        await rig.type(tester, '${wi261TodayPerson}one\n');
        await rig.advance(tester, _debounce);
        expect(find.byKey(mobileSavePillErrorKey), findsOneWidget);

        // Dirty: the next keystroke does not clear it.
        await rig.type(tester, '${wi261TodayPerson}one two\n');
        expect(rig.status, SaveStatus.dirty);
        expect(find.byKey(mobileSavePillErrorKey), findsOneWidget);

        // Saving: the retry is in flight.
        rig.server.hold();
        await rig.advance(tester, _debounce);
        expect(rig.status, SaveStatus.saving);
        expect(find.byKey(mobileSavePillErrorKey), findsOneWidget);
        rig.server.release();
        await settleMobile(tester);

        // Refused again: still there, one pill.
        expect(rig.patches(wi261TodayNote), hasLength(2));
        expect(find.byKey(mobileSavePillErrorKey), findsOneWidget);
        expect(find.byKey(mobileSavePillKey), findsNothing);

        // A save that goes through clears it.
        rig.serveSave(wi261TodayNote);
        await rig.type(tester, '${wi261TodayPerson}one two three\n');
        expect(find.byKey(mobileSavePillErrorKey), findsOneWidget);
        await rig.advance(tester, _debounce);
        expect(rig.patches(wi261TodayNote), hasLength(3));
        expect(rig.status, SaveStatus.clean);
        expect(find.byKey(mobileSavePillErrorKey), findsNothing);
      },
      variant: _ios,
    );
  });
}
