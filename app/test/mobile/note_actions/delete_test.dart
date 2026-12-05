// WI #263 (B6, Spec #248 Req 44; board A2.4; pack 263 "A2.4 Delete
// confirm", "Refused writes"; rulings Q16, question ruling 5): delete.
// "Delete…" confirms "Delete <title>?" / "Wikilinks to it stay as
// unresolved links." (Cancel / Delete). Delete sends the pending save first,
// then `deleteNote` with the note's current version once, and returns to
// the list. A stale version deletes nothing, shows "Could not delete note:
// <message>" and keeps the note open; two Delete presses in one frame send
// one request.
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:open_memex_app/src/mobile/note/note_actions.dart'
    show MobileAlert;
import 'package:open_memex_app/src/state/mobile/mobile_selection.dart';
import 'package:open_memex_app/src/theme/colors.dart';

import '../../support/font_fetch_hold.dart';
import '../../support/mobile_note_actions_rig.dart';
import '../../support/mobile_pump.dart';
import '../../support/mobile_shell_rig.dart' show shown, tapShown;

final _ios = TargetPlatformVariant.only(TargetPlatform.iOS);

const _confirmTitle = 'Delete $wi263SourdoughTitle?';
const _confirmDetail = 'Wikilinks to it stay as unresolved links.';

/// "Sourdough starter" open from the Notes list in the read view (or the
/// editor with [edit]), then "Delete…" chosen.
Future<NoteActionsRig> _wi263Delete(
  WidgetTester tester, {
  double? textScale,
  bool edit = false,
  String? typed,
}) async {
  final rig = await pumpNoteActions(tester, textScale: textScale);
  await rig.openFromNotes(tester, wi263Sourdough);
  if (edit) {
    await rig.tapEdit(tester);
    if (typed != null) await rig.type(tester, typed);
  }
  await rig.menu(tester, 'Delete…');
  return rig;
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

/// The 1 point high hairlines drawn in the shown alert: above the actions
/// and, stacked, between them.
int _wi263Hairlines(WidgetTester tester) {
  final alert = find.ancestor(
    of: shown(find.text(_confirmTitle)),
    matching: find.byType(MobileAlert),
  );
  expect(alert, findsOneWidget, reason: 'the confirm alert');
  return find
      .descendant(
        of: alert,
        matching: find.byWidgetPredicate(
          (w) =>
              w is Container &&
              w.constraints == BoxConstraints.tightFor(height: 1),
        ),
      )
      .evaluate()
      .length;
}

void main() {
  holdFontFetches();

  group('AC8 the delete confirm', () {
    testWidgets(
      'Delete shows Delete Sourdough starter with the detail and Cancel and Delete and Cancel sends no request',
      (tester) async {
        final rig = await _wi263Delete(tester);

        expect(shown(find.text(_confirmTitle)), findsOneWidget);
        expect(shown(find.text(_confirmDetail)), findsOneWidget);
        expect(shown(find.text('Cancel')), findsOneWidget);
        expect(shown(find.text('Delete')), findsOneWidget);
        expect(_colorOf(tester, 'Delete'), OmColors.danger);
        expect(_colorOf(tester, 'Cancel'), OmColors.accent);
        expect(rig.noteWrites, 0, reason: 'the confirm sends nothing');

        await tapShown(tester, find.text('Cancel'));

        expect(find.text(_confirmTitle), findsNothing);
        expect(rig.noteWrites, 0);
        expect(rig.server.notes.containsKey(wi263Sourdough), isTrue);
        expect(rig.state.visibleNoteId, wi263Sourdough);
        expect(shown(find.byKey(wi263ReadViewKey)), findsOneWidget);
      },
      variant: _ios,
    );
  });

  group('AC9 delete', () {
    testWidgets(
      'Delete flushes the pending save then deletes once with the saved version and returns to the Notes list',
      (tester) async {
        const typed = 'Feed it at ten.\n';
        final rig = await _wi263Delete(tester, edit: true, typed: typed);
        expect(
          rig.patches(wi263Sourdough),
          isEmpty,
          reason: 'the debounce has not fired',
        );

        await tapShown(tester, find.text('Delete'));

        expect(rig.patches(wi263Sourdough), hasLength(1));
        expect(rig.patches(wi263Sourdough).single['content_md'], typed);
        expect(
          rig.indexOf('PATCH', wi263Sourdough),
          lessThan(rig.indexOf('DELETE', wi263Sourdough)),
          reason: 'the pending save goes first',
        );
        expect(rig.deletes(wi263Sourdough), [
          '${wi263SourdoughVersion + 1}',
        ], reason: 'once, on the version the flushed save stored');
        expect(rig.server.notes.containsKey(wi263Sourdough), isFalse);
        expect(rig.state.tab, MobileTab.notes);
        expect(
          rig.state.stackOf(MobileTab.notes),
          isEmpty,
          reason: 'back to the list',
        );
        expect(rig.state.visibleNoteId, isNull);
        expect(shown(find.byKey(wi263NotesRowKey(wi263Bread))), findsOneWidget);
        expect(
          find.byKey(wi263NotesRowKey(wi263Sourdough)),
          findsNothing,
          reason: 'the list no longer shows the deleted note',
        );
        expect(find.byKey(wi263WriteErrorKey), findsNothing);
        expect(tester.takeException(), isNull);
      },
      variant: _ios,
    );

    testWidgets(
      'Delete from the read view deletes once with the current version and sends no save',
      (tester) async {
        final rig = await _wi263Delete(tester);

        await tapShown(tester, find.text('Delete'));

        expect(rig.patches(wi263Sourdough), isEmpty);
        expect(rig.deletes(wi263Sourdough), ['$wi263SourdoughVersion']);
        expect(rig.state.stackOf(MobileTab.notes), isEmpty);
        expect(find.byKey(wi263NotesRowKey(wi263Sourdough)), findsNothing);
        expect(
          rig.server.notes[wi263Bread]!.body,
          wi263BreadBody,
          reason: 'Wikilinks to it stay',
        );
      },
      variant: _ios,
    );
  });

  group('AC10 a refused delete', () {
    testWidgets(
      'a stale version delete shows Could not delete note with the server message deletes nothing and keeps the note open',
      (tester) async {
        final rig = await _wi263Delete(tester);
        // Another device saved the note: the server's copy is at version 8.
        rig.server.bumpElsewhere(wi263Sourdough);

        await tapShown(tester, find.text('Delete'));

        expect(rig.deletes(wi263Sourdough), ['$wi263SourdoughVersion']);
        expect(
          rig.writeError(tester),
          'Could not delete note: $wi263StaleMessage',
        );
        await tapShown(tester, find.byKey(wi263WriteErrorOkKey));
        expect(find.byKey(wi263WriteErrorKey), findsNothing);
        expect(rig.server.notes.containsKey(wi263Sourdough), isTrue);
        expect(rig.state.visibleNoteId, wi263Sourdough);
        expect(rig.state.stackOf(MobileTab.notes), isNotEmpty);
        expect(shown(find.byKey(wi263ReadViewKey)), findsOneWidget);
        expect(
          rig.deletes(wi263Sourdough),
          hasLength(1),
          reason: 'not retried',
        );
      },
      variant: _ios,
    );

    testWidgets(
      'a delete the server refuses with another error shows its message with the label stripped',
      (tester) async {
        final rig = await _wi263Delete(tester);
        rig.server.refuseDelete = (
          status: 403,
          code: 'forbidden',
          message: 'the note is Agent read-only',
        );

        await tapShown(tester, find.text('Delete'));

        expect(
          rig.writeError(tester),
          'Could not delete note: the note is Agent read-only',
        );
        expect(rig.state.visibleNoteId, wi263Sourdough);
      },
      variant: _ios,
    );
  });

  group('AC11 one delete per frame', () {
    testWidgets('two Delete presses in one frame send one delete', (
      tester,
    ) async {
      final rig = await _wi263Delete(tester);

      final delete = shown(find.text('Delete'));
      await tester.tap(delete);
      await tester.tap(delete);
      await settleMobile(tester);

      expect(rig.deletes(wi263Sourdough), hasLength(1));
      expect(find.byKey(wi263WriteErrorKey), findsNothing);
      expect(rig.state.stackOf(MobileTab.notes), isEmpty);
    }, variant: _ios);
  });

  group('AC16 the delete confirm and error alert sizes and large text', () {
    testWidgets(
      'the delete confirm and the write error alert buttons are at least 44 pt with VoiceOver labels',
      (tester) async {
        final rig = await _wi263Delete(tester);
        final semantics = tester.ensureSemantics();
        for (final label in ['Cancel', 'Delete']) {
          final node = wi263Button(tester, label);
          expect(node.rect.height, greaterThanOrEqualTo(44), reason: label);
          expect(node.rect.width, greaterThanOrEqualTo(44), reason: label);
        }
        rig.server.bumpElsewhere(wi263Sourdough);
        await tapShown(tester, find.text('Delete'));

        final ok = wi263Button(tester, 'OK');
        expect(ok.rect.height, greaterThanOrEqualTo(44));
        expect(ok.rect.width, greaterThanOrEqualTo(44));
        semantics.dispose();
      },
      variant: _ios,
    );

    testWidgets(
      'the stacked delete confirm draws one hairline above Cancel and one between Cancel and Delete',
      (tester) async {
        await _wi263Delete(tester, textScale: 2);

        expect(_wi263Hairlines(tester), 2);
        final cancel = tester.getRect(shown(find.text('Cancel')));
        final delete = tester.getRect(shown(find.text('Delete')));
        expect(delete.top, greaterThan(cancel.bottom), reason: 'stacked');
      },
      variant: _ios,
    );

    testWidgets(
      'the delete confirm side by side draws one hairline above the buttons',
      (tester) async {
        await _wi263Delete(tester);

        expect(_wi263Hairlines(tester), 1);
        final cancel = tester.getRect(shown(find.text('Cancel')));
        final delete = tester.getRect(shown(find.text('Delete')));
        expect(delete.left, greaterThan(cancel.right), reason: 'side by side');
      },
      variant: _ios,
    );

    testWidgets(
      'the delete confirm and the write error alert at text scale 2 lay out without overflow',
      (tester) async {
        final rig = await _wi263Delete(tester, textScale: 2);
        expect(tester.takeException(), isNull);
        for (final text in [
          _confirmTitle,
          _confirmDetail,
          'Cancel',
          'Delete',
        ]) {
          final rect = tester.getRect(shown(find.text(text)));
          expect(rect.left, greaterThanOrEqualTo(0), reason: text);
          expect(rect.right, lessThanOrEqualTo(390), reason: text);
          expect(rect.bottom, lessThanOrEqualTo(844), reason: text);
        }

        rig.server.bumpElsewhere(wi263Sourdough);
        await tapShown(tester, find.text('Delete'));

        expect(tester.takeException(), isNull);
        final alert = shown(find.byKey(wi263WriteErrorKey));
        expect(alert, findsOneWidget);
        final rect = tester.getRect(alert);
        expect(rect.left, greaterThanOrEqualTo(0));
        expect(rect.right, lessThanOrEqualTo(390));
        expect(
          tester.getRect(shown(find.byKey(wi263WriteErrorOkKey))).bottom,
          lessThanOrEqualTo(844),
        );
      },
      variant: _ios,
    );
  });
}
