// WI #263 (B6, Spec #248 Req 44; pack 263 "Rename alert"; rulings Q16,
// question ruling 5): rename. "Rename" in the note menu opens the iOS alert
// "Rename note" whose field holds the current title (Cancel / Rename);
// in the editor the title field renames. Either sends `updateNote` with
// the new title, the note's current version and `noRenameLinks` false, so
// the server renames the Wikilinks to the note. A refused rename shows
// "Could not rename note: <message>"; two Rename presses in one frame send
// one request.
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:open_memex_app/src/theme/colors.dart';

import '../../support/font_fetch_hold.dart';
import '../../support/mobile_note_actions_rig.dart';
import '../../support/mobile_pump.dart';
import '../../support/mobile_shell_rig.dart' show shown, tapShown;

final _ios = TargetPlatformVariant.only(TargetPlatform.iOS);

/// The Rename alert's field EditableText.
Finder _renameField() => find.descendant(
  of: shown(find.byKey(wi263RenameFieldKey)),
  matching: find.byType(EditableText),
  matchRoot: true,
);

/// "Sourdough starter" open in the read view, then "Rename" chosen.
Future<NoteActionsRig> _wi263Rename(
  WidgetTester tester, {
  double? textScale,
  void Function(Wi263Server server)? setup,
}) async {
  final rig = await pumpNoteActions(tester, textScale: textScale, setup: setup);
  await rig.openFromNotes(tester, wi263Sourdough);
  await rig.menu(tester, 'Rename');
  return rig;
}

/// Opens "Bread baking" (the note linking to the renamed one) from the
/// Notes list: the read view shows the server's copy.
Future<void> _openLinkingNote(WidgetTester tester, NoteActionsRig rig) async {
  await rig.openFromNotes(tester, wi263Bread);
  expect(rig.state.visibleNoteId, wi263Bread);
}

/// The colour of the shown Text [text].
Color? _colorOf(WidgetTester tester, String text) => tester
    .widget<RichText>(
      find.descendant(
        of: shown(find.text(text)),
        matching: find.byType(RichText),
        matchRoot: true,
      ),
    )
    .text
    .style
    ?.color;

void main() {
  holdFontFetches();

  group('AC6 the Rename alert', () {
    testWidgets(
      'Rename opens the Rename note alert holding Sourdough starter selected with Cancel and Rename and Cancel sends no request',
      (tester) async {
        final rig = await _wi263Rename(tester);

        expect(shown(find.text('Rename note')), findsOneWidget);
        expect(shown(find.text('Cancel')), findsOneWidget);
        expect(shown(find.text('Rename')), findsOneWidget);
        expect(_renameField(), findsOneWidget);
        final field = tester.widget<EditableText>(_renameField());
        expect(field.controller.text, wi263SourdoughTitle);
        expect(
          field.controller.selection,
          const TextSelection(
            baseOffset: 0,
            extentOffset: wi263SourdoughTitle.length,
          ),
          reason: 'the current title is selected',
        );

        await tapShown(tester, find.text('Cancel'));

        expect(find.text('Rename note'), findsNothing);
        expect(rig.noteWrites, 0);
        expect(rig.state.visibleNoteId, wi263Sourdough);
        expect(rig.server.notes[wi263Sourdough]!.title, wi263SourdoughTitle);
      },
      variant: _ios,
    );

    testWidgets(
      'the Rename button is disabled while the field is empty or unchanged',
      (tester) async {
        final rig = await _wi263Rename(tester);

        expect(_colorOf(tester, 'Rename'), OmColors.fg2, reason: 'unchanged');
        await tester.tap(shown(find.text('Rename')));
        await settleMobile(tester);
        expect(rig.noteWrites, 0);
        expect(shown(find.text('Rename note')), findsOneWidget);

        await tester.enterText(_renameField(), '');
        await tester.pump();
        expect(_colorOf(tester, 'Rename'), OmColors.fg2, reason: 'empty');
        await tester.tap(shown(find.text('Rename')));
        await settleMobile(tester);
        expect(rig.noteWrites, 0);
        expect(shown(find.text('Rename note')), findsOneWidget);

        await tester.enterText(_renameField(), wi263NewTitle);
        await tester.pump();
        expect(_colorOf(tester, 'Rename'), OmColors.accent);
      },
      variant: _ios,
    );
  });

  group('AC7 rename sends updateNote and the server renames links', () {
    testWidgets(
      'renaming through the alert sends updateNote with the new title the current version and link renaming on and the linking note shows the new link',
      (tester) async {
        final rig = await _wi263Rename(tester);
        await tester.enterText(_renameField(), wi263NewTitle);
        await tester.pump();

        await tapShown(tester, find.text('Rename'));

        final patches = rig.patches(wi263Sourdough);
        expect(patches, hasLength(1));
        final sent = patches.single;
        expect(sent['title'], wi263NewTitle);
        expect(sent['expected_version'], wi263SourdoughVersion);
        expect(sent['content_md'], wi263SourdoughBody, reason: 'text kept');
        expect(
          sent.containsKey('no_rename_links'),
          isFalse,
          reason: 'noRenameLinks false: the server renames the links',
        );
        expect(find.text('Rename note'), findsNothing);
        expect(rig.state.visibleNoteId, wi263Sourdough);
        expect(rig.editorState.title, wi263NewTitle);
        expect(
          rig.editorState.lastSavedVersion,
          wi263SourdoughVersion + 1,
          reason: 'the editor is on the renamed version',
        );
        expect(
          shown(find.text(wi263NewTitle)),
          findsWidgets,
          reason: 'the note shows its new title',
        );

        await _openLinkingNote(tester, rig);

        expect(
          shown(
            find.textContaining(
              'Use the $wi263NewTitle at its peak',
              findRichText: true,
            ),
          ),
          findsWidgets,
        );
        expect(
          rig.server.notes[wi263Bread]!.body,
          'Use the [[$wi263NewTitle]] at its peak\n',
        );
      },
      variant: _ios,
    );

    testWidgets(
      'renaming through the editor title field sends updateNote with the new title and the current version and the linking note shows the new link',
      (tester) async {
        final rig = await pumpNoteActions(tester);
        await rig.openFromNotes(tester, wi263Sourdough);
        await rig.tapEdit(tester);
        expect(rig.titleField, findsOneWidget);

        await tester.enterText(rig.titleField, wi263NewTitle);
        await tester.pump();
        await rig.advance(tester);

        final patches = rig.patches(wi263Sourdough);
        expect(patches, isNotEmpty);
        expect(patches.first['title'], wi263NewTitle);
        expect(patches.first['expected_version'], wi263SourdoughVersion);
        expect(patches.first['content_md'], wi263SourdoughBody);
        expect(patches.first.containsKey('no_rename_links'), isFalse);
        expect(rig.server.notes[wi263Sourdough]!.title, wi263NewTitle);

        await tapShown(tester, find.byKey(wi263DoneKey));
        await _openLinkingNote(tester, rig);

        expect(
          shown(
            find.textContaining(
              'Use the $wi263NewTitle at its peak',
              findRichText: true,
            ),
          ),
          findsWidgets,
        );
      },
      variant: _ios,
    );
  });

  group('AC10 a refused rename', () {
    testWidgets(
      'a refused rename shows Could not rename note with the server message and keeps the old title',
      (tester) async {
        final rig = await _wi263Rename(tester);
        // Another device saved the note: the server's copy is at version 8,
        // so the rename on 7 is stale.
        rig.server.bumpElsewhere(wi263Sourdough);
        await tester.enterText(_renameField(), wi263NewTitle);
        await tester.pump();

        await tapShown(tester, find.text('Rename'));

        expect(rig.patches(wi263Sourdough), hasLength(1));
        expect(
          rig.writeError(tester),
          'Could not rename note: $wi263StaleMessage',
        );
        await tapShown(tester, find.byKey(wi263WriteErrorOkKey));
        expect(find.byKey(wi263WriteErrorKey), findsNothing);
        expect(rig.server.notes[wi263Sourdough]!.title, wi263SourdoughTitle);
        expect(rig.server.notes[wi263Bread]!.body, wi263BreadBody);
        expect(rig.editorState.title, wi263SourdoughTitle);
        expect(rig.state.visibleNoteId, wi263Sourdough);
        expect(shown(find.byKey(wi263ReadViewKey)), findsOneWidget);
        expect(
          rig.patches(wi263Sourdough),
          hasLength(1),
          reason: 'not retried',
        );
      },
      variant: _ios,
    );

    testWidgets(
      'a rename the server refuses with another error shows its message with the label stripped',
      (tester) async {
        final rig = await _wi263Rename(
          tester,
          setup: (server) => server.refuseUpdate = (
            status: 400,
            code: 'invalid_argument',
            message: 'title contains a newline',
          ),
        );
        await tester.enterText(_renameField(), wi263NewTitle);
        await tester.pump();

        await tapShown(tester, find.text('Rename'));

        expect(
          rig.writeError(tester),
          'Could not rename note: title contains a newline',
        );
      },
      variant: _ios,
    );
  });

  group('AC11 one rename per frame', () {
    testWidgets('two Rename presses in one frame send one rename', (
      tester,
    ) async {
      final rig = await _wi263Rename(tester);
      await tester.enterText(_renameField(), wi263NewTitle);
      await tester.pump();

      final rename = shown(find.text('Rename'));
      await tester.tap(rename);
      await tester.tap(rename);
      await settleMobile(tester);

      expect(rig.patches(wi263Sourdough), hasLength(1));
      expect(rig.server.notes[wi263Sourdough]!.title, wi263NewTitle);
      expect(find.byKey(wi263WriteErrorKey), findsNothing);
    }, variant: _ios);
  });

  group('AC16 the Rename alert sizes and large text', () {
    testWidgets(
      'the Rename alert buttons are at least 44 pt with VoiceOver labels',
      (tester) async {
        await _wi263Rename(tester);
        final semantics = tester.ensureSemantics();
        await tester.enterText(_renameField(), wi263NewTitle);
        await tester.pump();

        for (final label in ['Cancel', 'Rename']) {
          final node = wi263Button(tester, label);
          expect(node.rect.height, greaterThanOrEqualTo(44), reason: label);
          expect(node.rect.width, greaterThanOrEqualTo(44), reason: label);
        }
        semantics.dispose();
      },
      variant: _ios,
    );

    testWidgets('the Rename alert at text scale 2 lays out without overflow', (
      tester,
    ) async {
      await _wi263Rename(tester, textScale: 2);
      await tester.enterText(_renameField(), wi263NewTitle);
      await tester.pump();

      expect(tester.takeException(), isNull);
      for (final text in ['Rename note', 'Cancel', 'Rename']) {
        final rect = tester.getRect(shown(find.text(text)));
        expect(rect.left, greaterThanOrEqualTo(0), reason: text);
        expect(rect.right, lessThanOrEqualTo(390), reason: text);
        expect(rect.bottom, lessThanOrEqualTo(844), reason: text);
      }
    }, variant: _ios);
  });
}
