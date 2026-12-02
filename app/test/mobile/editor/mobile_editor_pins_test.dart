// WI #261 (B4, Req 38, 39a, 41, 42; rulings C1, 3 and Q2): contracts the
// editor documents on top of the mapped ACs. The note stack's nav "Done"
// hides under the keyboard and retries a refused save; Today's nav "Done"
// saves at once; a Daily note opened from Days shows its date header and
// never B7's conflict view; a body changed elsewhere refills the field and
// keeps the caret, and an editor whose note was left drops the focus; a
// guide is not split; the meta line's age; the save pill's lines and
// radius; the live preview stays while the input method composes; a virtual
// Today create that lands after the day changed leaves Today alone.
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:open_memex_app/src/mobile/editor/mobile_editor.dart';
import 'package:open_memex_app/src/mobile/note/note_screen.dart';
import 'package:open_memex_app/src/mobile/today/today_screen.dart';
import 'package:open_memex_app/src/state/editor_controller.dart';
import 'package:open_memex_app/src/state/mobile/mobile_selection.dart';
import 'package:open_memex_app/src/state/tabs_state.dart';
import 'package:open_memex_app/src/theme/colors.dart';

import '../../support/fake_clock.dart';
import '../../support/fake_vault_server.dart';
import '../../support/font_fetch_hold.dart';
import '../../support/mobile_live_preview_rig.dart';
import '../../support/mobile_shell_rig.dart'
    show readStandInKey, shown, shownNavBar;

final _ios = TargetPlatformVariant.only(TargetPlatform.iOS);

const _debounce = Duration(milliseconds: 500);

const _conflictKey = ValueKey('wi261-pins-conflict');

/// A Daily note of the day before [wi261Today], and a guide.
const _wi261Yesterday = '2026-11-29';
const _wi261YesterdayNote = '01M6B4YDAY0000000000000A05';
const _wi261GuideNote = '01M6B4GDE00000000000000A06';
const _wi261GuideBody = 'Vault guide\n<!-- memex:topics -->\n[[Bread~about]]\n';

/// Done inside the shown nav bar.
Finder _navDone() => find.descendant(
  of: shownNavBar(),
  matching: find.byKey(mobileEditorDoneKey),
);

/// Opens note [id] from the Topics tab, and enters edit through the note
/// screen's controller (so it works at any text scale).
Future<void> _edit(WidgetTester tester, EditorRig rig, String id) async {
  final tab = rig.selection.selectTab(MobileTab.topics);
  await settleMobile(tester);
  await tab;
  final opened = rig.selection.openFromList(id);
  await settleMobile(tester);
  await opened;
  final controller = MobileNoteController.maybeOf(
    tester.element(find.byKey(readStandInKey(id))),
  );
  expect(controller, isNotNull, reason: 'the read view has a controller');
  controller!.edit();
  await settleMobile(tester);
}

void main() {
  holdFontFetches();

  group('pins: the note stack Done (Q2)', () {
    testWidgets(
      'the note stack nav Done shows with the keyboard down and hides while the keyboard is up',
      (tester) async {
        final rig = await pumpEditorApp(tester);
        await rig.editTopic(tester);
        await rig.keyboardDown(tester);

        expect(_navDone(), findsOneWidget, reason: 'keyboard down');
        expect(shown(find.byKey(mobileEditorDoneKey)), findsOneWidget);

        await rig.keyboardUp(tester);
        expect(_navDone(), findsNothing, reason: 'keyboard up');
        expect(
          shown(find.byKey(mobileEditorDoneKey)),
          findsOneWidget,
          reason: 'the keyboard row has the one Done',
        );

        await rig.keyboardDown(tester);
        expect(_navDone(), findsOneWidget, reason: 'keyboard down again');
      },
      variant: _ios,
    );

    testWidgets(
      'after a refused save the note stack nav Done sends one retry and returns to the read view',
      (tester) async {
        final rig = await pumpEditorApp(
          tester,
          setup: (r) => r.refuseSave(wi261TopicNote),
        );
        await rig.editTopic(tester);
        final typed = '${wi261TopicPerson}More rye\n';
        await rig.type(tester, typed);
        await rig.advance(tester, _debounce);
        expect(find.byKey(mobileSavePillErrorKey), findsOneWidget);
        expect(rig.patches(wi261TopicNote), hasLength(1));
        await rig.keyboardDown(tester);

        rig.serveSave(wi261TopicNote);
        await tester.tap(_navDone());
        await settleMobile(tester);

        expect(rig.patches(wi261TopicNote), hasLength(2));
        expect(rig.savedBodies(wi261TopicNote).last, '$typed$wi261TopicFooter');
        expect(find.byKey(readStandInKey(wi261TopicNote)), findsOneWidget);
        expect(find.byKey(mobileSavePillErrorKey), findsNothing);
      },
      variant: _ios,
    );
  });

  group('pins: Today nav Done', () {
    testWidgets(
      'Today nav Done with the keyboard down saves at once and leaves the field',
      (tester) async {
        final rig = await pumpEditorApp(tester);
        final typed = '${wi261TodayPerson}Planted garlic\n';
        await rig.type(tester, typed);
        expect(rig.patches(wi261TodayNote), isEmpty, reason: 'debounced');
        await rig.keyboardDown(tester);
        expect(_navDone(), findsOneWidget);

        await tester.tap(_navDone());
        await tester.pump();
        await settleMobile(tester);

        expect(rig.patches(wi261TodayNote), hasLength(1), reason: 'at once');
        expect(rig.fieldFocused(tester), isFalse);
      },
      variant: _ios,
    );

    testWidgets(
      'after a refused save Today nav Done sends one retry and clears the pill',
      (tester) async {
        final rig = await pumpEditorApp(
          tester,
          setup: (r) => r.refuseSave(wi261TodayNote),
        );
        final typed = '${wi261TodayPerson}Planted garlic\n';
        await rig.type(tester, typed);
        await rig.advance(tester, _debounce);
        expect(find.byKey(mobileSavePillErrorKey), findsOneWidget);
        await rig.keyboardDown(tester);

        rig.serveSave(wi261TodayNote);
        await tester.tap(_navDone());
        await settleMobile(tester);

        expect(rig.patches(wi261TodayNote), hasLength(2));
        expect(find.byKey(mobileSavePillErrorKey), findsNothing);
      },
      variant: _ios,
    );
  });

  group('pins: Done semantics', () {
    testWidgets(
      'the keyboard row Done and the nav Done are one leaf node labelled Done',
      (tester) async {
        final semantics = tester.ensureSemantics();
        final rig = await pumpEditorApp(tester);
        for (final where in ['nav bar', 'keyboard row']) {
          if (where == 'keyboard row') await rig.keyboardUp(tester);
          final done = shown(find.byKey(mobileEditorDoneKey));
          expect(done, findsOneWidget, reason: where);
          final node = tester.getSemantics(done);
          expect(node.childrenCount, 0, reason: where);
          expect(node.label, 'Done', reason: where);
        }
        semantics.dispose();
      },
      variant: _ios,
    );
  });

  group('pins: a Daily note in a note stack', () {
    testWidgets(
      'a Daily note opened from Days shows the date header with no TODAY and no conflict slot',
      (tester) async {
        final rig = await pumpEditorApp(
          tester,
          overrides: [
            mobileEditorConflictSlotProvider.overrideWithValue(
              (noteId) => SizedBox(
                key: _conflictKey,
                height: 40,
                child: Text('conflict $noteId'),
              ),
            ),
          ],
          setup: (r) => r
            ..serveDays({
              wi261Today: wi261TodayNote,
              _wi261Yesterday: _wi261YesterdayNote,
            })
            ..serveNote(
              _wi261YesterdayNote,
              title: _wi261Yesterday,
              body: 'Walked the dog\n<!-- memex:topics -->\n[[Garden plan~about]]\n',
              role: 'daily',
            )
            ..serveSave(_wi261YesterdayNote),
        );
        await _edit(tester, rig, _wi261YesterdayNote);

        final header = shown(find.byKey(mobileTodayHeaderKey));
        expect(header, findsOneWidget);
        final text = textUnder(tester, header);
        expect(text, contains(_wi261Yesterday));
        expect(text, contains('Sunday, 29 November'));
        expect(text, isNot(contains('TODAY')));
        expect(rig.fieldText(tester), 'Walked the dog\n');
        expect(find.byKey(_conflictKey), findsNothing, reason: 'daily');

        rig.read(editorControllerProvider.notifier).loadNote(null);
      },
      variant: _ios,
    );

    testWidgets(
      'a topic note in a note stack shows the conflict slot below its title',
      (tester) async {
        final rig = await pumpEditorApp(
          tester,
          overrides: [
            mobileEditorConflictSlotProvider.overrideWithValue(
              (noteId) => const SizedBox(key: _conflictKey, height: 40),
            ),
          ],
        );
        await _edit(tester, rig, wi261TopicNote);

        expect(find.byKey(_conflictKey), findsOneWidget);
      },
      variant: _ios,
    );
  });

  group('pins: a guide', () {
    testWidgets(
      'a guide note shows its whole body in the field and saves it as typed',
      (tester) async {
        final rig = await pumpEditorApp(
          tester,
          setup: (r) => r
            ..serveNote(
              _wi261GuideNote,
              title: 'Vault guide',
              body: _wi261GuideBody,
              role: 'guide',
            )
            ..serveSave(_wi261GuideNote),
        );
        await _edit(tester, rig, _wi261GuideNote);

        expect(rig.fieldText(tester), _wi261GuideBody);
        expect(
          find.text('guide note · updated just now', findRichText: true),
          findsWidgets,
        );

        await rig.type(tester, '$_wi261GuideBody- more\n');
        await rig.advance(tester, _debounce);
        expect(rig.savedBodies(_wi261GuideNote), ['$_wi261GuideBody- more\n']);
      },
      variant: _ios,
    );
  });

  group('pins: the field follows the controller', () {
    testWidgets(
      'a body changed outside the field refills it and keeps the caret clamped to the new text',
      (tester) async {
        final rig = await pumpEditorApp(tester);
        final controller = rig.read(editorControllerProvider.notifier);
        expect(rig.fieldText(tester), wi261TodayPerson);

        final editable = find.descendant(
          of: rig.field,
          matching: find.byType(EditableText),
          matchRoot: true,
        );
        tester.widget<EditableText>(editable).controller.selection =
            const TextSelection.collapsed(offset: 6);
        await tester.pump();

        final elsewhere =
            'Written elsewhere in a longer line\n$wi261TodayPerson';
        controller.onContentChanged(
          '$elsewhere<!-- memex:topics -->\n[[Garden plan~about]]\n',
        );
        await tester.pump();
        expect(rig.fieldText(tester), elsewhere);
        expect(
          rig.fieldSelection(tester),
          const TextSelection.collapsed(offset: 6),
        );

        const shorter = 'Hi\n';
        controller.onContentChanged(
          '$shorter<!-- memex:topics -->\n[[Garden plan~about]]\n',
        );
        await tester.pump();
        expect(rig.fieldText(tester), shorter);
        expect(
          rig.fieldSelection(tester),
          const TextSelection.collapsed(offset: 3),
          reason: 'clamped to the end of the shorter text',
        );
        await rig.advance(tester, _debounce);
      },
      variant: _ios,
    );

    testWidgets(
      'a range selection survives a body change elsewhere with both ends clamped',
      (tester) async {
        final rig = await pumpEditorApp(tester);
        final controller = rig.read(editorControllerProvider.notifier);
        final editable = find.descendant(
          of: rig.field,
          matching: find.byType(EditableText),
          matchRoot: true,
        );
        tester.widget<EditableText>(editable).controller.selection =
            const TextSelection(baseOffset: 8, extentOffset: 20);
        await tester.pump();

        controller.onContentChanged(
          'Short text\n<!-- memex:topics -->\n[[Garden plan~about]]\n',
        );
        await tester.pump();

        expect(rig.fieldText(tester), 'Short text\n');
        expect(
          rig.fieldSelection(tester),
          const TextSelection(baseOffset: 8, extentOffset: 11),
        );
        await rig.advance(tester, _debounce);
      },
      variant: _ios,
    );

    testWidgets('an editor whose note the controller left drops the focus', (
      tester,
    ) async {
      final rig = await pumpEditorApp(tester);
      expect(rig.fieldFocused(tester), isTrue, reason: 'Today opens focused');

      rig.read(editorControllerProvider.notifier).loadNote(null);
      await tester.pump();
      await tester.pump();

      expect(rig.fieldFocused(tester), isFalse);
    }, variant: _ios);

    testWidgets(
      'the keyboard row shows only while the controller holds the note',
      (tester) async {
        final rig = await pumpEditorApp(tester);
        await rig.keyboardUp(tester);
        expect(shown(find.byKey(mobileEditorDoneKey)), findsOneWidget);

        rig.read(editorControllerProvider.notifier).loadNote(null);
        await settleMobile(tester);

        expect(
          find.byKey(mobileEditorDoneKey).hitTestable(),
          findsNothing,
          reason: 'no note is held, so no keyboard row',
        );
      },
      variant: _ios,
    );
  });

  group('pins: the meta line age', () {
    for (final (name, ago, expected) in <(String, Duration, String)>[
      (
        'the meta line says just now for a note updated 59 seconds ago',
        const Duration(seconds: 59),
        'just now',
      ),
      (
        'the meta line says 1 minute ago for a note updated 60 seconds ago',
        const Duration(seconds: 60),
        '1 minute ago',
      ),
      (
        'the meta line says 5 minutes ago for a note updated 5 minutes ago',
        const Duration(minutes: 5),
        '5 minutes ago',
      ),
      (
        'the meta line says 59 minutes ago for a note updated 59 minutes ago',
        const Duration(minutes: 59),
        '59 minutes ago',
      ),
      (
        'the meta line says 1 hour ago for a note updated 60 minutes ago',
        const Duration(minutes: 60),
        '1 hour ago',
      ),
      (
        'the meta line says 3 hours ago for a note updated 3 hours ago',
        const Duration(hours: 3),
        '3 hours ago',
      ),
      (
        'the meta line says 23 hours ago for a note updated 23 hours ago',
        const Duration(hours: 23),
        '23 hours ago',
      ),
      (
        'the meta line says 1 day ago for a note updated 24 hours ago',
        const Duration(hours: 24),
        '1 day ago',
      ),
      (
        'the meta line says 2 days ago for a note updated 48 hours ago',
        const Duration(hours: 48),
        '2 days ago',
      ),
    ]) {
      testWidgets(name, (tester) async {
        final clock = FakeClock(DateTime(2026, 11, 30, 9));
        final updated = clock.now().subtract(ago).millisecondsSinceEpoch;
        final rig = await pumpEditorApp(
          tester,
          clock: clock,
          setup: (r) => r.serveNote(
            wi261TopicNote,
            title: wi261TopicTitle,
            body: wi261TopicBody,
            role: 'topic',
            updatedAt: updated,
          ),
        );
        await _edit(tester, rig, wi261TopicNote);

        expect(
          find.text('topic note · updated $expected', findRichText: true),
          findsWidgets,
        );
      }, variant: _ios);
    }
  });

  group('pins: the save pill', () {
    testWidgets(
      'a long refusal wraps to two lines with an ellipsis and the unsent pill stays one line',
      (tester) async {
        final longMessage = List.filled(30, 'body too large').join(' ');
        final rig = await pumpEditorApp(
          tester,
          overrides: [
            mobileSavePillSuffixProvider.overrideWith(
              (ref, noteId) => ' · ${List.filled(40, 'photo').join(' ')}',
            ),
          ],
          setup: (r) => r.refuseSave(wi261TodayNote, message: longMessage),
        );
        await rig.type(tester, '${wi261TodayPerson}Planted garlic\n');
        await rig.advance(tester, _debounce);

        final pill = find.byKey(mobileSavePillErrorKey);
        expect(pill, findsOneWidget);
        final text = tester.widget<Text>(
          find.descendant(of: pill, matching: find.byType(Text)),
        );
        expect(text.maxLines, 2);
        expect(text.overflow, TextOverflow.ellipsis);
        final size = tester.getSize(pill);
        expect(size.height, greaterThan(34), reason: 'two lines');
        expect(size.height, lessThan(44), reason: 'never three');
        expect(size.width, lessThanOrEqualTo(350.5));
        final decoration =
            tester
                    .widget<DecoratedBox>(
                      find
                          .descendant(
                            of: pill,
                            matching: find.byType(DecoratedBox),
                          )
                          .first,
                    )
                    .decoration
                as BoxDecoration;
        expect(decoration.color, OmColors.dangerBg);
        expect(decoration.borderRadius, BorderRadius.circular(12));
      },
      variant: _ios,
    );

    testWidgets(
      'the unsent pill is warn on warnBg with a 13 radius and one line at most',
      (tester) async {
        final rig = await pumpEditorApp(
          tester,
          overrides: [
            mobileSavePillSuffixProvider.overrideWith(
              (ref, noteId) => ' · ${List.filled(40, 'photo').join(' ')}',
            ),
          ],
        );
        rig.server.failure = FakeServerFailure.refused;
        await rig.type(tester, '${wi261TodayPerson}Planted garlic\n');
        await rig.advance(tester, _debounce);

        final pill = find.byKey(mobileSavePillKey);
        expect(pill, findsOneWidget);
        final text = tester.widget<Text>(
          find.descendant(of: pill, matching: find.byType(Text)),
        );
        expect(text.maxLines, 1);
        expect(text.overflow, TextOverflow.ellipsis);
        expect(tester.getSize(pill).height, lessThan(34), reason: 'one line');
        final decoration =
            tester
                    .widget<DecoratedBox>(
                      find
                          .descendant(
                            of: pill,
                            matching: find.byType(DecoratedBox),
                          )
                          .first,
                    )
                    .decoration
                as BoxDecoration;
        expect(decoration.color, OmColors.warnBg);
        expect(decoration.borderRadius, BorderRadius.circular(13));
      },
      variant: _ios,
    );
  });

  group('pins: live preview while composing', () {
    testWidgets(
      'the field keeps the live preview while the input method is composing',
      (tester) async {
        final rig = await pumpEditorApp(
          tester,
          setup: (r) => serveNoteTitles(r, {
            '01M6B6SRDGH0000000000000A3': 'Sourdough starter',
          }),
        );
        final editable = tester.widget<EditableText>(
          find.descendant(
            of: rig.field,
            matching: find.byType(EditableText),
            matchRoot: true,
          ),
        );
        final controller = editable.controller;
        final context = tester.element(rig.field);
        const text = '- see [[Sourdough starter]] #baking';
        controller.value = const TextEditingValue(
          text: text,
          selection: TextSelection.collapsed(offset: 4),
          composing: TextRange(start: 2, end: 5),
        );

        for (final withComposing in [true, false]) {
          final span = controller.buildTextSpan(
            context: context,
            style: const TextStyle(),
            withComposing: withComposing,
          );
          expect(span.toPlainText(), text);
          final runs = styledRuns(span);
          Color? colorAt(int i) => styleAt(runs, i).color;
          final title = text.indexOf('Sourdough');
          expect(colorAt(title), OmColors.accent, reason: '$withComposing');
          expect(colorAt(text.indexOf('#baking')), OmColors.accent);
          expect(
            styleAt(runs, 3).decoration?.contains(TextDecoration.underline),
            withComposing ? isTrue : isNot(isTrue),
            reason: 'the composing range is underlined only while composing',
          );
        }
      },
      variant: _ios,
    );

    testWidgets(
      'the field sets a multiline keyboard with smart punctuation off',
      (tester) async {
        final rig = await pumpEditorApp(tester);
        final field = rig.fieldWidget(tester);
        expect(field.expands, isTrue);
        expect(field.keyboardType, TextInputType.multiline);
        expect(field.smartDashesType, SmartDashesType.disabled);
        expect(field.smartQuotesType, SmartQuotesType.disabled);
      },
      variant: _ios,
    );
  });

  group('pins: the virtual Today seam on a changed day', () {
    testWidgets(
      'a create that lands after the day changed leaves Today on the new day',
      (tester) async {
        final rig = await pumpEditorApp(tester, todayNote: false);
        rig.clock.advanceTo(DateTime(2026, 12, 1, 0, 5));
        await settleMobile(tester);
        final tomorrow = VirtualTodayTab(wi261Tomorrow).id;
        expect(rig.selection.state.todayNoteId, tomorrow, reason: 'rolled');

        mobileVirtualTodayResolved(
          rig.read,
          date: wi261Today,
          noteId: wi261CreatedNote,
        );
        await settleMobile(tester);

        expect(rig.selection.state.todayNoteId, tomorrow);
      },
      variant: _ios,
    );

    testWidgets(
      'a create that lands on the same day makes the Daily note Today note',
      (tester) async {
        final rig = await pumpEditorApp(
          tester,
          todayNote: false,
          setup: (r) => r
            ..serveNote(
              wi261CreatedNote,
              title: wi261Today,
              body: 'Planted garlic',
              role: 'daily',
            )
            ..serveSave(wi261CreatedNote),
        );

        mobileVirtualTodayResolved(
          rig.read,
          date: wi261Today,
          noteId: wi261CreatedNote,
        );
        await settleMobile(tester);

        expect(rig.selection.state.todayNoteId, wi261CreatedNote);
      },
      variant: _ios,
    );
  });

  group('pins: a daily body without a Topics marker', () {
    test(
      'a daily body with no Topics marker saves as the typed person text',
      () {
        const body = 'Only today so far\n';
        expect(mobilePersonText(body, isDaily: true), body);
        expect(
          mobileBodyWithPerson(body, 'Changed\n', isDaily: true),
          'Changed\n',
        );
      },
    );
  });
}
