// WI #261 (B4, Req 41, 42, D15, rulings C1 and 3): when the mobile editor
// saves, and what it shows about it. Typing saves once, 500 ms after the
// last keystroke on the FakeClock; Done saves at once; `inactive` and
// `paused` send a pending edit at once. The save status shows problems
// only: the "Not saved to nas yet" pill for a save that could not reach
// the server, the danger pill "Not saved: <server message>" for a refused
// one (not queued, retried by the next edit or Done), and nothing while
// saving or once saved.
import 'package:cupertino_ui/cupertino_ui.dart' show CupertinoActivityIndicator;
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:open_memex_app/src/mobile/editor/mobile_editor.dart';
import 'package:open_memex_app/src/mobile/note/note_screen.dart';
import 'package:open_memex_app/src/state/editor_controller.dart';
import 'package:open_memex_app/src/state/pending_saves.dart';
import 'package:open_memex_app/src/theme/colors.dart';

import '../../support/fake_vault_server.dart';
import '../../support/font_fetch_hold.dart';
import '../../support/mobile_editor_rig.dart';
import '../../support/mobile_pump.dart';
import '../../support/mobile_shell_rig.dart' show shown;

final _ios = TargetPlatformVariant.only(TargetPlatform.iOS);

const _debounce = Duration(milliseconds: 500);

const _todayTitle = 'Monday, 30 November';

/// Today's body saved with person text [person].
String _todaySaved(String person) =>
    '$person<!-- memex:topics -->\n[[Garden plan~about]]\n';

/// Taps the shown keyboard-row or nav-bar "Done" (Key
/// `mobile-editor-done`) without letting the app settle.
Future<void> _tapDone(WidgetTester tester) async {
  final done = shown(find.byKey(mobileEditorDoneKey));
  expect(done, findsOneWidget, reason: 'Done is shown');
  await tester.tap(done);
}

/// Expects no save status of any kind: no pill, no spinner, no "saving",
/// "saved" or "unsaved" text anywhere.
void _expectNoStatus(WidgetTester tester, String when) {
  expect(find.byKey(mobileSavePillKey), findsNothing, reason: when);
  expect(find.byKey(mobileSavePillErrorKey), findsNothing, reason: when);
  expect(find.byType(CircularProgressIndicator), findsNothing, reason: when);
  expect(find.byType(LinearProgressIndicator), findsNothing, reason: when);
  expect(find.byType(CupertinoActivityIndicator), findsNothing, reason: when);
  final all = textUnder(tester, find.byType(MaterialApp)).toLowerCase();
  for (final word in ['saving', 'saved', 'unsaved']) {
    expect(all, isNot(contains(word)), reason: '$when: "$word"');
  }
}

/// Expects [pill] to sit under Today's title and above the field.
void _expectUnderTitle(WidgetTester tester, EditorRig rig, Finder pill) {
  final title = tester.getRect(
    find.text(_todayTitle, findRichText: true).first,
  );
  final box = tester.getRect(pill);
  final field = tester.getRect(rig.field);
  expect(box.top, greaterThanOrEqualTo(title.bottom - 0.5), reason: 'title');
  expect(box.bottom, lessThanOrEqualTo(field.top + 0.5), reason: 'field');
}

void main() {
  holdFontFetches();

  group('AC7 debounce and Done', () {
    testWidgets(
      'typing saves once 500 ms after the last keystroke on the FakeClock',
      (tester) async {
        final rig = await pumpEditorApp(tester);
        const first = '${wi261TodayPerson}Planted';
        const second = '${wi261TodayPerson}Planted garlic';

        await rig.type(tester, first);
        await rig.advance(tester, const Duration(milliseconds: 300));
        expect(rig.patches(wi261TodayNote), isEmpty, reason: '300 ms in');
        await rig.type(tester, second);
        await rig.advance(tester, const Duration(milliseconds: 300));
        expect(
          rig.patches(wi261TodayNote),
          isEmpty,
          reason: '300 ms after the last keystroke',
        );
        await rig.advance(tester, const Duration(milliseconds: 200));
        expect(rig.savedBodies(wi261TodayNote), [_todaySaved('$second\n')]);

        await rig.advance(tester, const Duration(seconds: 3));
        expect(rig.patches(wi261TodayNote), hasLength(1), reason: 'once');
      },
      variant: _ios,
    );

    testWidgets('Done saves at once and calls onDone', (tester) async {
      var done = 0;
      final rig = await pumpEditorApp(
        tester,
        overrides: [
          mobileEditorSlotProvider.overrideWithValue(
            (noteId, _) => MobileEditor(noteId: noteId, onDone: () => done++),
          ),
        ],
      );
      await rig.editTopic(tester);
      await rig.keyboardUp(tester);
      final typed = '$wi261TopicPerson- [ ] Bake on Sunday\n';
      await rig.type(tester, typed);

      await _tapDone(tester);
      await settleMobile(tester);

      expect(rig.savedBodies(wi261TopicNote), ['$typed$wi261TopicFooter']);
      expect(done, 1);
    }, variant: _ios);

    testWidgets('Done with nothing typed sends no save and calls onDone', (
      tester,
    ) async {
      var done = 0;
      final rig = await pumpEditorApp(
        tester,
        overrides: [
          mobileEditorSlotProvider.overrideWithValue(
            (noteId, _) => MobileEditor(noteId: noteId, onDone: () => done++),
          ),
        ],
      );
      await rig.editTopic(tester);
      await rig.keyboardUp(tester);

      await _tapDone(tester);
      await settleMobile(tester);
      await rig.advance(tester, const Duration(seconds: 1));

      expect(rig.patches(wi261TopicNote), isEmpty);
      expect(done, 1);
    }, variant: _ios);
  });

  group('AC8 flush on inactive and paused', () {
    for (final (name, toBackground, topic) in [
      (
        'on inactive a pending Today edit is sent at once',
        (EditorRig rig) => rig.mobile.lifecycle.inactive(),
        false,
      ),
      (
        'on paused a pending Today edit is sent at once',
        (EditorRig rig) => rig.mobile.lifecycle.pause(),
        false,
      ),
      (
        'on paused a pending note edit is sent at once',
        (EditorRig rig) => rig.mobile.lifecycle.pause(),
        true,
      ),
    ]) {
      testWidgets(name, (tester) async {
        final rig = await pumpEditorApp(tester);
        if (topic) await rig.editTopic(tester);
        final note = topic ? wi261TopicNote : wi261TodayNote;
        final typed = topic
            ? '${wi261TopicPerson}More rye\n'
            : '${wi261TodayPerson}Planted garlic\n';
        await rig.type(tester, typed);
        expect(rig.patches(note), isEmpty, reason: 'the debounce is pending');

        toBackground(rig);
        // Real async only: the FakeClock never moves, so no debounce fires.
        await settleMobile(tester);

        expect(rig.savedBodies(note), [
          topic ? '$typed$wi261TopicFooter' : _todaySaved(typed),
        ]);
      }, variant: _ios);
    }
  });

  group('AC10 save status shows problems only', () {
    testWidgets(
      'a save that cannot reach the server shows the Not saved to nas yet pill under the title until it goes through',
      (tester) async {
        final rig = await pumpEditorApp(tester);
        rig.server.failure = FakeServerFailure.refused;
        final typed = '${wi261TodayPerson}Planted garlic\n';
        await rig.type(tester, typed);
        await rig.advance(tester, _debounce);

        final pill = find.byKey(mobileSavePillKey);
        expect(pill, findsOneWidget);
        expect(textUnder(tester, pill), 'Not saved to nas yet');
        expect(find.byKey(mobileSavePillErrorKey), findsNothing);
        _expectUnderTitle(tester, rig, pill);
        final ink = runStyleContaining(tester, pill, 'Not saved');
        expect(ink.color, OmColors.warn);
        expect(ink.fontFamily, contains('JetBrainsMono'));
        expect(ink.fontSize, 13);
        expect(rig.fieldText(tester), typed, reason: 'the text stays');

        rig.server.failure = null;
        await rig.advance(tester, const Duration(seconds: 2));
        await rig.advance(tester, const Duration(seconds: 2));

        expect(rig.savedBodies(wi261TodayNote).last, _todaySaved(typed));
        expect(rig.read(pendingSaveQueueProvider), isEmpty);
        expect(find.byKey(mobileSavePillKey), findsNothing);
        expect(find.byKey(mobileSavePillErrorKey), findsNothing);
      },
      variant: _ios,
    );

    testWidgets(
      'while the status is dirty saving or clean no save status text chip or spinner shows',
      (tester) async {
        final rig = await pumpEditorApp(tester);
        final typed = '${wi261TodayPerson}Planted garlic\n';
        await rig.type(tester, typed);
        expect(rig.status, SaveStatus.dirty);
        _expectNoStatus(tester, 'dirty');

        rig.server.hold();
        await rig.advance(tester, _debounce);
        expect(rig.status, SaveStatus.saving);
        _expectNoStatus(tester, 'saving');

        rig.server.release();
        await settleMobile(tester);
        expect(rig.status, SaveStatus.clean);
        expect(rig.savedBodies(wi261TodayNote), [_todaySaved(typed)]);
        _expectNoStatus(tester, 'clean');
      },
      variant: _ios,
    );

    testWidgets(
      'a refused save shows the danger pill with the server message and queues nothing',
      (tester) async {
        final rig = await pumpEditorApp(
          tester,
          setup: (r) => r.refuseSave(wi261TodayNote),
        );
        final typed = '${wi261TodayPerson}Planted garlic\n';
        await rig.type(tester, typed);
        await rig.advance(tester, _debounce);

        final pill = find.byKey(mobileSavePillErrorKey);
        expect(pill, findsOneWidget);
        expect(textUnder(tester, pill), 'Not saved: body too large');
        expect(find.byKey(mobileSavePillKey), findsNothing);
        _expectUnderTitle(tester, rig, pill);
        final ink = runStyleContaining(tester, pill, 'Not saved');
        expect(ink.color, OmColors.danger);
        expect(ink.fontFamily, contains('JetBrainsMono'));
        expect(rig.fieldText(tester), typed, reason: 'the text stays');
        expect(rig.read(pendingSaveQueueProvider), isEmpty, reason: 'queued');

        await rig.advance(tester, const Duration(seconds: 4));
        expect(
          rig.patches(wi261TodayNote),
          hasLength(1),
          reason: 'a refused save is never retried on its own',
        );
        expect(find.byKey(mobileSavePillErrorKey), findsOneWidget);
      },
      variant: _ios,
    );

    testWidgets(
      'after a refused save the next edit sends one retry and a successful save clears the pill',
      (tester) async {
        final rig = await pumpEditorApp(
          tester,
          setup: (r) => r.refuseSave(wi261TodayNote),
        );
        await rig.type(tester, '${wi261TodayPerson}Planted garlic\n');
        await rig.advance(tester, _debounce);
        expect(find.byKey(mobileSavePillErrorKey), findsOneWidget);

        rig.serveSave(wi261TodayNote);
        final next = '${wi261TodayPerson}Planted garlic and onions\n';
        await rig.type(tester, next);
        await rig.advance(tester, _debounce);

        expect(rig.patches(wi261TodayNote), hasLength(2));
        expect(rig.savedBodies(wi261TodayNote).last, _todaySaved(next));
        expect(find.byKey(mobileSavePillErrorKey), findsNothing);
        expect(find.byKey(mobileSavePillKey), findsNothing);
        expect(rig.read(pendingSaveQueueProvider), isEmpty);
      },
      variant: _ios,
    );

    testWidgets(
      'after a refused save Done sends one retry at once and a successful save clears the pill',
      (tester) async {
        final rig = await pumpEditorApp(
          tester,
          setup: (r) => r.refuseSave(wi261TodayNote),
        );
        final typed = '${wi261TodayPerson}Planted garlic\n';
        await rig.type(tester, typed);
        await rig.advance(tester, _debounce);
        expect(find.byKey(mobileSavePillErrorKey), findsOneWidget);

        rig.serveSave(wi261TodayNote);
        await rig.keyboardUp(tester);
        await _tapDone(tester);
        await settleMobile(tester);

        expect(rig.patches(wi261TodayNote), hasLength(2));
        expect(rig.savedBodies(wi261TodayNote).last, _todaySaved(typed));
        expect(find.byKey(mobileSavePillErrorKey), findsNothing);
      },
      variant: _ios,
    );

    testWidgets(
      'two Done presses in the same frame after a refused save send one retry',
      (tester) async {
        final rig = await pumpEditorApp(
          tester,
          setup: (r) => r.refuseSave(wi261TodayNote),
        );
        await rig.type(tester, '${wi261TodayPerson}Planted garlic\n');
        await rig.advance(tester, _debounce);
        await rig.keyboardUp(tester);
        expect(rig.patches(wi261TodayNote), hasLength(1));

        final done = shown(find.byKey(mobileEditorDoneKey));
        expect(done, findsOneWidget);
        await tester.tap(done);
        await tester.tap(done);
        await tester.pump();
        await settleMobile(tester);

        expect(rig.patches(wi261TodayNote), hasLength(2));
      },
      variant: _ios,
    );
  });
}
