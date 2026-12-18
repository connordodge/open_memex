// WI #263 (B6, Spec #248 Req 43, 44a; board A2.6, the "+" of A1.5; pack
// 263 "A2.6 New note"; ruling Q1, Q16, question ruling 5): New note. The
// Notes tab's "+" (B2's `onNewNote` slot) opens New note, which asks for a
// title, creates the note on the server (one `addNote`) and opens it in the
// editor. A refused create shows "Could not create note: <message>"; while
// the server is unreachable the "+" is disabled.
import 'package:flutter_test/flutter_test.dart';
import 'package:lucide_icons_flutter/lucide_icons.dart';
import 'package:material_ui/material_ui.dart';
import 'package:open_memex_app/src/state/mobile/mobile_selection.dart';
import 'package:open_memex_app/src/theme/colors.dart';

import '../../support/font_fetch_hold.dart';
import '../../support/mobile_note_actions_rig.dart';
import '../../support/mobile_pump.dart';
import '../../support/mobile_shell_rig.dart' show shown, tapShown;

final _ios = TargetPlatformVariant.only(TargetPlatform.iOS);

/// The New note title field's EditableText.
Finder _titleField() => find.descendant(
  of: shown(find.byKey(wi263NewNoteTitleKey)),
  matching: find.byType(EditableText),
  matchRoot: true,
);

/// Opens New note from the Notes tab's "+".
Future<NoteActionsRig> _wi263NewNote(
  WidgetTester tester, {
  double? textScale,
  void Function(Wi263Server server)? setup,
}) async {
  final rig = await pumpNoteActions(tester, textScale: textScale, setup: setup);
  await rig.tapTab(tester, MobileTab.notes);
  // #373 (TEST-CHANGE): the "+" opens the New menu; New note is its first
  // item.
  await tapShown(tester, find.byKey(wi263NotesNewKey));
  await tapShown(tester, find.byKey(const Key('mobile-notes-new-note')));
  return rig;
}

/// The effective style of the one shown Text [text].
TextStyle _styleOf(WidgetTester tester, String text) {
  final rich = tester.widget<RichText>(
    find.descendant(
      of: shown(find.text(text)),
      matching: find.byType(RichText),
      matchRoot: true,
    ),
  );
  return rich.text.style!;
}

void main() {
  holdFontFetches();

  group('AC1 the Notes plus opens New note', () {
    testWidgets(
      'the Notes plus opens New note with Cancel New note Create TITLE and the hint and the title field focused',
      (tester) async {
        final rig = await _wi263NewNote(tester);

        for (final text in [
          'Cancel',
          'New note',
          'Create',
          'TITLE',
          'Start writing after you name it.',
        ]) {
          expect(shown(find.text(text)), findsOneWidget, reason: text);
        }
        expect(_titleField(), findsOneWidget);
        final field = tester.widget<EditableText>(_titleField());
        expect(field.controller.text, isEmpty);
        expect(field.focusNode.hasFocus, isTrue, reason: 'focused on open');
        expect(field.textInputAction, TextInputAction.next);
        // Pack 263: TITLE mono 500 12 fg2, the hint fg2, the field
        // Newsreader 500 32 fg0, Create disabled (fg2) while empty.
        final eyebrow = _styleOf(tester, 'TITLE');
        expect(eyebrow.fontSize, 12);
        expect(eyebrow.color, OmColors.fg2);
        expect(
          _styleOf(tester, 'Start writing after you name it.').color,
          OmColors.fg2,
        );
        expect(field.style.fontSize, 32);
        expect(field.style.color, OmColors.fg0);
        expect(_styleOf(tester, 'Create').color, OmColors.fg2);
        // "TITLE" sits above the field, the hint below it.
        expect(
          tester.getRect(shown(find.text('TITLE'))).bottom,
          lessThanOrEqualTo(tester.getRect(_titleField()).top),
        );
        expect(
          tester.getRect(_titleField()).bottom,
          lessThanOrEqualTo(
            tester
                .getRect(shown(find.text('Start writing after you name it.')))
                .top,
          ),
        );
        expect(rig.noteWrites, 0, reason: 'opening sends nothing');
        expect(tester.takeException(), isNull);
      },
      variant: _ios,
    );

    testWidgets('Create turns accent once the title is not empty', (
      tester,
    ) async {
      await _wi263NewNote(tester);
      await tester.enterText(_titleField(), wi263RyeTitle);
      await tester.pump();

      expect(_styleOf(tester, 'Create').color, OmColors.accent);
    }, variant: _ios);
  });

  group('AC2 Create and Cancel', () {
    testWidgets(
      'Create with the title Rye bread calls addNote once and opens the new note in the editor',
      (tester) async {
        final rig = await _wi263NewNote(tester);
        await tester.enterText(_titleField(), wi263RyeTitle);
        await tester.pump();

        await tapShown(tester, find.text('Create'));

        expect(rig.creates, hasLength(1));
        expect(rig.creates.single['title'], wi263RyeTitle);
        final created = wi263CreatedIds.first;
        expect(rig.server.notes[created]?.title, wi263RyeTitle);
        expect(
          find.byKey(wi263NewNoteTitleKey),
          findsNothing,
          reason: 'New note closed',
        );
        expect(rig.state.visibleNoteId, created);
        expect(rig.activeNoteId, created);
        expect(rig.editorState.title, wi263RyeTitle);
        expect(rig.field, findsOneWidget, reason: 'the editor is shown');
        expect(tester.takeException(), isNull);
      },
      variant: _ios,
    );

    testWidgets(
      'the keyboard next action creates the note when the title is not empty',
      (tester) async {
        final rig = await _wi263NewNote(tester);
        await tester.showKeyboard(_titleField());
        await tester.enterText(_titleField(), wi263RyeTitle);
        await tester.pump();

        await tester.testTextInput.receiveAction(TextInputAction.next);
        await settleMobile(tester);

        expect(rig.creates, hasLength(1));
        expect(rig.creates.single['title'], wi263RyeTitle);
        expect(rig.state.visibleNoteId, wi263CreatedIds.first);
        expect(rig.field, findsOneWidget);
      },
      variant: _ios,
    );

    testWidgets(
      'the keyboard next action with an empty title creates nothing',
      (tester) async {
        final rig = await _wi263NewNote(tester);
        await tester.showKeyboard(_titleField());

        await tester.testTextInput.receiveAction(TextInputAction.next);
        await settleMobile(tester);

        expect(rig.creates, isEmpty);
        expect(shown(find.byKey(wi263NewNoteTitleKey)), findsOneWidget);
      },
      variant: _ios,
    );

    testWidgets(
      'Cancel on New note sends no request and returns to the Notes list',
      (tester) async {
        final rig = await _wi263NewNote(tester);
        await tester.enterText(_titleField(), wi263RyeTitle);
        await tester.pump();

        await tapShown(tester, find.text('Cancel'));

        expect(rig.noteWrites, 0);
        expect(find.byKey(wi263NewNoteTitleKey), findsNothing);
        expect(rig.state.tab, MobileTab.notes);
        expect(rig.state.visibleNoteId, isNull);
        expect(
          shown(find.byKey(wi263NotesRowKey(wi263Sourdough))),
          findsOneWidget,
        );
      },
      variant: _ios,
    );

    testWidgets('Create is disabled while the title is empty', (tester) async {
      final rig = await _wi263NewNote(tester);

      await tapShown(tester, find.text('Create'));
      await tester.enterText(_titleField(), '   ');
      await tester.pump();
      await tapShown(tester, find.text('Create'));

      expect(rig.creates, isEmpty);
      expect(shown(find.byKey(wi263NewNoteTitleKey)), findsOneWidget);
    }, variant: _ios);

    testWidgets('two Create presses in one frame send one create', (
      tester,
    ) async {
      final rig = await _wi263NewNote(tester);
      await tester.enterText(_titleField(), wi263RyeTitle);
      await tester.pump();

      final create = shown(find.text('Create'));
      await tester.tap(create);
      await tester.tap(create);
      await settleMobile(tester);

      expect(rig.creates, hasLength(1));
      expect(rig.state.visibleNoteId, wi263CreatedIds.first);
    }, variant: _ios);
  });

  group('AC10 a refused create', () {
    testWidgets(
      'a refused create shows Could not create note with the server message and stays on New note',
      (tester) async {
        final rig = await _wi263NewNote(
          tester,
          setup: (server) => server.refuseCreate = (
            status: 409,
            code: 'already_exists',
            message: 'a note titled Rye bread already exists',
          ),
        );
        await tester.enterText(_titleField(), wi263RyeTitle);
        await tester.pump();

        await tapShown(tester, find.text('Create'));

        expect(rig.creates, hasLength(1));
        expect(
          rig.writeError(tester),
          'Could not create note: a note titled Rye bread already exists',
        );
        await tapShown(tester, find.byKey(wi263WriteErrorOkKey));
        expect(find.byKey(wi263WriteErrorKey), findsNothing);
        expect(shown(find.byKey(wi263NewNoteTitleKey)), findsOneWidget);
        expect(
          tester.widget<EditableText>(_titleField()).controller.text,
          wi263RyeTitle,
          reason: 'the typed title is kept',
        );
        expect(rig.state.visibleNoteId, isNull, reason: 'nothing opened');
        expect(rig.creates, hasLength(1), reason: 'not sent again');
      },
      variant: _ios,
    );
  });

  group('AC10 a refused create can be retried', () {
    testWidgets(
      'after a refused create a second Create press sends a second create',
      (tester) async {
        final rig = await _wi263NewNote(
          tester,
          setup: (server) => server.refuseCreate = (
            status: 409,
            code: 'already_exists',
            message: 'a note titled Rye bread already exists',
          ),
        );
        await tester.enterText(_titleField(), wi263RyeTitle);
        await tester.pump();
        await tapShown(tester, find.text('Create'));
        expect(rig.creates, hasLength(1));
        await tapShown(tester, find.byKey(wi263WriteErrorOkKey));
        expect(find.byKey(wi263WriteErrorKey), findsNothing);

        await tapShown(tester, find.text('Create'));

        expect(rig.creates, hasLength(2), reason: 'the screen is usable again');
        expect(
          rig.writeError(tester),
          'Could not create note: a note titled Rye bread already exists',
        );
      },
      variant: _ios,
    );
  });

  group('AC12 offline', () {
    testWidgets(
      'with the server unreachable the Notes plus is disabled with Needs a connection to nas and opens nothing',
      (tester) async {
        final rig = await pumpNoteActions(tester);
        await rig.tapTab(tester, MobileTab.notes);
        expect(shown(find.byKey(wi263NotesNewKey)), findsOneWidget);
        await rig.goOffline(tester);
        final semantics = tester.ensureSemantics();

        final plus = shown(find.byKey(wi263NotesNewKey));
        expect(plus, findsOneWidget, reason: 'disabled, not hidden');
        expect(
          tester.getSemantics(plus).getSemanticsData().hint,
          contains(wi263Offline),
        );
        final icon = tester.widget<Icon>(
          find.descendant(of: plus, matching: find.byIcon(LucideIcons.plus)),
        );
        expect(icon.color, OmColors.fg2);

        await tester.tap(plus);
        await settleMobile(tester);

        expect(find.byKey(wi263NewNoteTitleKey), findsNothing);
        expect(find.text('Start writing after you name it.'), findsNothing);
        expect(rig.creates, isEmpty);
        semantics.dispose();
      },
      variant: _ios,
    );

    testWidgets('the Notes plus is enabled again once the server answers', (
      tester,
    ) async {
      final rig = await pumpNoteActions(tester);
      await rig.tapTab(tester, MobileTab.notes);
      await rig.goOffline(tester);
      await rig.goOnline(tester);

      await tapShown(tester, find.byKey(wi263NotesNewKey));
      await tapShown(tester, find.byKey(const Key('mobile-notes-new-note')));

      expect(shown(find.byKey(wi263NewNoteTitleKey)), findsOneWidget);
    }, variant: _ios);
  });

  group('AC16 New note sizes and large text', () {
    testWidgets('New note buttons are at least 44 pt with VoiceOver labels', (
      tester,
    ) async {
      await _wi263NewNote(tester);
      final semantics = tester.ensureSemantics();
      await tester.enterText(_titleField(), wi263RyeTitle);
      await tester.pump();

      for (final label in ['Cancel', 'Create']) {
        final node = wi263Button(tester, label);
        expect(node.rect.height, greaterThanOrEqualTo(44), reason: label);
        expect(node.rect.width, greaterThanOrEqualTo(44), reason: label);
      }
      semantics.dispose();
    }, variant: _ios);

    testWidgets('New note at text scale 2 lays out without overflow', (
      tester,
    ) async {
      await _wi263NewNote(tester, textScale: 2);
      await tester.enterText(_titleField(), wi263RyeTitle);
      await tester.pump();

      expect(tester.takeException(), isNull);
      for (final text in ['Cancel', 'Create', 'TITLE']) {
        final rect = tester.getRect(shown(find.text(text)));
        expect(rect.left, greaterThanOrEqualTo(0), reason: text);
        expect(rect.right, lessThanOrEqualTo(390), reason: text);
      }
      expect(
        shown(find.text('Start writing after you name it.')),
        findsOneWidget,
      );
    }, variant: _ios);
  });
}
