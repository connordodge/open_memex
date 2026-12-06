// WI #360 (A6, Spec #349 R14, L14, ruling D15): the phone renames through
// the shared `renameOpenNote`, so a rename to a title another note has
// (the server's `title_conflict`) reads "A note called “<title>” already
// exists" on the phone too, through the Rename alert and the editor's title
// field. Invented note text only.
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';

import '../../support/font_fetch_hold.dart';
import '../../support/mobile_note_actions_rig.dart';
import '../../support/mobile_shell_rig.dart' show shown, tapShown;

final _ios = TargetPlatformVariant.only(TargetPlatform.iOS);

/// The server's answer to a rename to [wi263BreadTitle].
Wi263Refusal get _taken => (
  status: 409,
  code: 'title_conflict',
  message: 'title conflicts with existing note $wi263Bread: $wi263BreadTitle',
);

const _message =
    'Could not rename note: A note called “$wi263BreadTitle” already exists';

void main() {
  holdFontFetches();

  group('AC25 a phone rename to a duplicate title (D15)', () {
    testWidgets(
      'a phone rename through the alert to a duplicate title shows A note called X already exists',
      (tester) async {
        final rig = await pumpNoteActions(tester);
        await rig.openFromNotes(tester, wi263Sourdough);
        await rig.menu(tester, 'Rename');
        rig.server.refuseUpdate = _taken;
        final field = find.descendant(
          of: shown(find.byKey(wi263RenameFieldKey)),
          matching: find.byType(EditableText),
          matchRoot: true,
        );
        await tester.enterText(field, wi263BreadTitle);
        await tester.pump();

        await tapShown(tester, find.text('Rename'));

        expect(rig.writeError(tester), _message);
        expect(rig.patches(wi263Sourdough), hasLength(1));
        expect(rig.server.notes[wi263Sourdough]!.title, wi263SourdoughTitle);
        expect(rig.editorState.title, wi263SourdoughTitle);
      },
      variant: _ios,
    );

    testWidgets(
      'a duplicate title typed in the phone title field shows A note called X already exists',
      (tester) async {
        final rig = await pumpNoteActions(tester);
        await rig.openFromNotes(tester, wi263Sourdough);
        await rig.tapEdit(tester);
        expect(rig.titleField, findsOneWidget);
        rig.server.refuseUpdate = _taken;

        await tester.enterText(rig.titleField, wi263BreadTitle);
        await tester.pump();
        await rig.advance(tester);

        expect(rig.writeError(tester), _message);
        expect(
          tester.widget<EditableText>(rig.titleField).controller.text,
          wi263SourdoughTitle,
        );
        expect(rig.server.notes[wi263Sourdough]!.title, wi263SourdoughTitle);
      },
      variant: _ios,
    );
  });
}
