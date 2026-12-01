// WI #263 (B6, Spec #248 Req 44, 44a; L26; pack 263; review r1 F2, F3): the
// editor's title field renames the note the way the Rename alert does, with
// one direct `updateNote` (never the debounced text save, so a rename is
// never queued to be sent later) once typing pauses for the save debounce,
// on the keyboard's Done, when the field loses focus and when the editor
// closes. A refused rename (the server's, or no connection) shows "Could not
// rename note: <message>" and the field shows the note's title again. While
// the server is unreachable the field says why it takes no typing.
import 'dart:async';

import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:open_memex_app/src/state/editor_controller.dart'
    show saveDebounce;
import 'package:open_memex_app/src/theme/colors.dart';

import '../../support/fake_vault_server.dart';
import '../../support/font_fetch_hold.dart';
import '../../support/mobile_note_actions_rig.dart';
import '../../support/mobile_pump.dart';
import '../../support/mobile_shell_rig.dart' show shown, tapShown;

final _ios = TargetPlatformVariant.only(TargetPlatform.iOS);

const _offlineKey = Key('mobile-editor-title-offline');
const _typedBody = 'Feed it at ten.\nKeep the jar warm.\n';

/// "Sourdough starter" open in the editor from the Notes list.
Future<NoteActionsRig> _wi263Editing(WidgetTester tester) async {
  final rig = await pumpNoteActions(tester);
  await rig.openFromNotes(tester, wi263Sourdough);
  await rig.tapEdit(tester);
  expect(rig.titleField, findsOneWidget);
  return rig;
}

/// The title field's text.
String _title(WidgetTester tester, NoteActionsRig rig) =>
    tester.widget<EditableText>(rig.titleField).controller.text;

/// Types [title] into the editor's title field.
Future<void> _typeTitle(
  WidgetTester tester,
  NoteActionsRig rig,
  String title,
) async {
  await tester.enterText(rig.titleField, title);
  await tester.pump();
}

void main() {
  holdFontFetches();

  group('AC7 the title field renames with one direct update', () {
    testWidgets(
      'the title field renames once typing pauses for the save debounce and not before',
      (tester) async {
        final rig = await _wi263Editing(tester);

        await _typeTitle(tester, rig, wi263NewTitle);
        await rig.advance(
          tester,
          saveDebounce - const Duration(milliseconds: 1),
        );
        expect(rig.patches(wi263Sourdough), isEmpty, reason: 'still typing');

        await rig.advance(tester, const Duration(milliseconds: 1));

        final patches = rig.patches(wi263Sourdough);
        expect(patches, hasLength(1));
        expect(patches.single['title'], wi263NewTitle);
        expect(patches.single['expected_version'], wi263SourdoughVersion);
        expect(rig.server.notes[wi263Sourdough]!.title, wi263NewTitle);
        expect(rig.editorState.title, wi263NewTitle);
        expect(_title(tester, rig), wi263NewTitle);
        expect(find.byKey(wi263WriteErrorKey), findsNothing);
        expect(rig.queued(wi263Sourdough), isNull, reason: 'never queued');
      },
      variant: _ios,
    );

    testWidgets(
      'the title field renames to the trimmed title and an unchanged title sends nothing',
      (tester) async {
        final rig = await _wi263Editing(tester);

        await _typeTitle(tester, rig, '$wi263SourdoughTitle  ');
        await rig.advance(tester);
        expect(rig.patches(wi263Sourdough), isEmpty, reason: 'unchanged');

        await _typeTitle(tester, rig, '  $wi263NewTitle  ');
        await rig.advance(tester);

        expect(rig.patches(wi263Sourdough), hasLength(1));
        expect(rig.patches(wi263Sourdough).single['title'], wi263NewTitle);
        expect(rig.server.notes[wi263Sourdough]!.title, wi263NewTitle);
      },
      variant: _ios,
    );

    testWidgets('the title field renames at once on the keyboard Done', (
      tester,
    ) async {
      final rig = await _wi263Editing(tester);
      await _typeTitle(tester, rig, wi263NewTitle);
      expect(rig.patches(wi263Sourdough), isEmpty);

      await tester.testTextInput.receiveAction(TextInputAction.done);
      await settleMobile(tester);

      expect(rig.patches(wi263Sourdough), hasLength(1));
      expect(rig.patches(wi263Sourdough).single['title'], wi263NewTitle);
      expect(rig.server.notes[wi263Sourdough]!.title, wi263NewTitle);
    }, variant: _ios);

    testWidgets(
      'the title field renames when it loses focus before the debounce runs out',
      (tester) async {
        final rig = await _wi263Editing(tester);
        await _typeTitle(tester, rig, wi263NewTitle);
        expect(rig.patches(wi263Sourdough), isEmpty);

        FocusManager.instance.primaryFocus!.unfocus();
        await settleMobile(tester);

        expect(rig.patches(wi263Sourdough), hasLength(1));
        expect(rig.server.notes[wi263Sourdough]!.title, wi263NewTitle);
      },
      variant: _ios,
    );

    testWidgets(
      'closing the editor with a title typed and not renamed to yet renames the note',
      (tester) async {
        final rig = await _wi263Editing(tester);
        await _typeTitle(tester, rig, wi263NewTitle);
        expect(rig.patches(wi263Sourdough), isEmpty);

        await tapShown(tester, find.byKey(wi263DoneKey));
        await rig.advance(tester);

        expect(rig.server.notes[wi263Sourdough]!.title, wi263NewTitle);
        expect(rig.patches(wi263Sourdough), hasLength(1));
        expect(find.byKey(wi263WriteErrorKey), findsNothing);
      },
      variant: _ios,
    );

    testWidgets(
      'an empty title waits while typing renames nothing and shows the old title again on Done',
      (tester) async {
        final rig = await _wi263Editing(tester);

        await _typeTitle(tester, rig, '');
        await rig.advance(tester);
        expect(rig.patches(wi263Sourdough), isEmpty);
        expect(_title(tester, rig), '', reason: 'the person is still typing');

        await tester.testTextInput.receiveAction(TextInputAction.done);
        await settleMobile(tester);

        expect(rig.patches(wi263Sourdough), isEmpty);
        expect(_title(tester, rig), wi263SourdoughTitle);
        expect(rig.server.notes[wi263Sourdough]!.title, wi263SourdoughTitle);
        expect(find.byKey(wi263WriteErrorKey), findsNothing);
      },
      variant: _ios,
    );

    testWidgets(
      'a title typed while a rename is in flight renames after it on the renamed version',
      (tester) async {
        final rig = await _wi263Editing(tester);
        final gate = rig.server.holdUpdates = Completer<void>();
        await _typeTitle(tester, rig, wi263NewTitle);
        await rig.advance(tester);
        expect(rig.patches(wi263Sourdough), hasLength(1), reason: 'in flight');

        await _typeTitle(tester, rig, '$wi263NewTitle two');
        await rig.advance(tester);
        expect(
          rig.patches(wi263Sourdough),
          hasLength(1),
          reason: 'one at a time',
        );

        gate.complete();
        rig.server.holdUpdates = null;
        await settleMobile(tester);
        await rig.advance(tester);

        final patches = rig.patches(wi263Sourdough);
        expect(patches, hasLength(2));
        expect(patches[1]['title'], '$wi263NewTitle two');
        expect(patches[1]['expected_version'], wi263SourdoughVersion + 1);
        expect(rig.server.notes[wi263Sourdough]!.title, '$wi263NewTitle two');
        expect(_title(tester, rig), '$wi263NewTitle two');
      },
      variant: _ios,
    );
  });

  group('AC10 a refused title rename', () {
    testWidgets(
      'a title rename the server refuses shows Could not rename note and the old title again',
      (tester) async {
        final rig = await _wi263Editing(tester);
        rig.server.bumpElsewhere(wi263Sourdough);

        await _typeTitle(tester, rig, wi263NewTitle);
        await rig.advance(tester);

        expect(
          rig.writeError(tester),
          'Could not rename note: $wi263StaleMessage',
        );
        expect(_title(tester, rig), wi263SourdoughTitle);
        expect(rig.server.notes[wi263Sourdough]!.title, wi263SourdoughTitle);
        expect(
          rig.patches(wi263Sourdough),
          hasLength(1),
          reason: 'not retried',
        );
        await tapShown(tester, find.byKey(wi263WriteErrorOkKey));
        expect(find.byKey(wi263WriteErrorKey), findsNothing);
      },
      variant: _ios,
    );

    testWidgets(
      'a title rename answered not found shows the deleted notice and recreates nothing',
      (tester) async {
        final rig = await _wi263Editing(tester);
        rig.server.deleteElsewhere(wi263Sourdough);

        await _typeTitle(tester, rig, wi263NewTitle);
        await rig.advance(tester);

        expect(find.byKey(wi263WriteErrorKey), findsOneWidget);
        await tapShown(tester, find.byKey(wi263WriteErrorOkKey));
        expect(
          shown(find.byKey(wi263DeletedBannerKey)),
          findsOneWidget,
          reason: 'the check after the refusal found the note gone',
        );
        expect(rig.server.notes.containsKey(wi263Sourdough), isFalse);
        expect(rig.creates, isEmpty, reason: 'nothing recreates the note');
      },
      variant: _ios,
    );

    testWidgets(
      'while the deleted notice shows a title typed renames nothing',
      (tester) async {
        final rig = await _wi263Editing(tester);
        rig.server.deleteElsewhere(wi263Sourdough);
        await rig.type(tester, _typedBody);
        await rig.advance(tester);
        expect(shown(find.byKey(wi263DeletedBannerKey)), findsOneWidget);
        final before = rig.patches(wi263Sourdough).length;

        await _typeTitle(tester, rig, wi263NewTitle);
        await rig.advance(tester, const Duration(seconds: 5));
        await tester.testTextInput.receiveAction(TextInputAction.done);
        await settleMobile(tester);

        expect(rig.patches(wi263Sourdough), hasLength(before));
        expect(find.byKey(wi263WriteErrorKey), findsNothing);
        expect(_title(tester, rig), isNot(wi263NewTitle));
      },
      variant: _ios,
    );
  });

  group('AC12 a title rename is never queued', () {
    testWidgets(
      'a title typed while the status still reads connected but the server is gone is not queued and shows Needs a connection',
      (tester) async {
        final rig = await _wi263Editing(tester);
        // The connection dropped and no request has failed yet.
        rig.server.failure = FakeServerFailure.refused;

        await _typeTitle(tester, rig, wi263NewTitle);
        await rig.advance(tester);

        expect(rig.writeError(tester), 'Could not rename note: $wi263Offline');
        expect(rig.queued(wi263Sourdough), isNull, reason: 'not queued');
        final stored = await rig.stored(tester);
        expect(
          [
            ...stored.entries,
            ...stored.drafts,
          ].where((q) => q.sendTitle != null || q.save.title == wi263NewTitle),
          isEmpty,
          reason: 'nothing durable would rename the note later',
        );
        expect(_title(tester, rig), wi263SourdoughTitle);
        expect(rig.editorState.title, wi263SourdoughTitle);

        await rig.goOnline(tester);
        await rig.advance(tester, const Duration(seconds: 30));
        expect(rig.server.notes[wi263Sourdough]!.title, wi263SourdoughTitle);
        expect(rig.patches(wi263Sourdough), hasLength(1), reason: 'no replay');
      },
      variant: _ios,
    );

    testWidgets(
      'a title typed online and committed after the server became unreachable sends nothing and shows Needs a connection',
      (tester) async {
        final rig = await _wi263Editing(tester);
        await _typeTitle(tester, rig, wi263NewTitle);

        await rig.goOffline(tester);
        await rig.advance(tester);

        expect(rig.patches(wi263Sourdough), isEmpty);
        expect(rig.writeError(tester), 'Could not rename note: $wi263Offline');
        expect(_title(tester, rig), wi263SourdoughTitle);
        expect(rig.queued(wi263Sourdough), isNull);
      },
      variant: _ios,
    );

    testWidgets(
      'the title field says Needs a connection under it while the server is unreachable and not once it answers',
      (tester) async {
        final rig = await _wi263Editing(tester);
        expect(find.byKey(_offlineKey), findsNothing, reason: 'online');

        await rig.goOffline(tester);

        final hint = shown(find.byKey(_offlineKey));
        expect(hint, findsOneWidget);
        final text = tester.widget<Text>(hint);
        expect(text.data, wi263Offline);
        expect(text.style?.fontSize, 13);
        expect(text.style?.height, closeTo(1.38, 0.001));
        expect(text.style?.color, OmColors.fg2);
        expect(
          tester.getRect(hint).top,
          greaterThanOrEqualTo(tester.getRect(rig.titleField).bottom - 0.5),
          reason: 'under the field',
        );

        await rig.goOnline(tester);
        expect(find.byKey(_offlineKey), findsNothing);
      },
      variant: _ios,
    );
  });
}
