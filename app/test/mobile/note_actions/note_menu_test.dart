// WI #263 (B6, Spec #248 Req 44, 44a; board A2.3; pack 263 "A2.3 Note
// menu"; rulings Q1, Q16): the note menu B6 wires into B1's "…" slot
// (`mobileNoteMenuProvider`). A note that is not a Daily note lists "Edit",
// "Rename" and "Delete…" in that order, in the read view and in the editor;
// Edit opens the editor. A Daily note, Today included, has no "…" and its
// editor title is not editable, while any other note's editor title is
// B6's editable title field. While the server is unreachable Rename and
// Delete… are disabled with "Needs a connection to nas"; Edit and text
// edits still work.
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:open_memex_app/src/state/mobile/mobile_selection.dart';
import 'package:open_memex_app/src/theme/colors.dart';

import '../../support/font_fetch_hold.dart';
import '../../support/mobile_note_actions_rig.dart';
import '../../support/mobile_pump.dart';
import '../../support/mobile_shell_rig.dart'
    show mobileNavMoreKey, shown, tapShown;

final _ios = TargetPlatformVariant.only(TargetPlatform.iOS);

const _items = ['Edit', 'Rename', 'Delete…'];

/// The shown menu rows' labels, top to bottom.
void _expectMenuInOrder(WidgetTester tester) {
  final tops = <double>[];
  for (final label in _items) {
    final row = shown(find.text(label));
    expect(row, findsOneWidget, reason: '"$label" is listed');
    tops.add(tester.getRect(row).top);
  }
  expect(tops[0], lessThan(tops[1]), reason: 'Edit above Rename');
  expect(tops[1], lessThan(tops[2]), reason: 'Rename above Delete…');
}

/// The text colour of the shown Text [text].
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

  group('AC4 the note menu', () {
    testWidgets(
      'the read view More lists Edit Rename and Delete in that order and Edit opens the editor',
      (tester) async {
        final rig = await pumpNoteActions(tester);
        await rig.openFromNotes(tester, wi263Sourdough);
        expect(shown(find.byKey(wi263ReadViewKey)), findsOneWidget);

        await rig.openMenu(tester);

        _expectMenuInOrder(tester);
        expect(_colorOf(tester, 'Delete…'), OmColors.danger);
        expect(_colorOf(tester, 'Rename'), OmColors.fg0);
        expect(find.text(wi263Offline), findsNothing);

        await tapShown(tester, find.text('Edit'));

        expect(rig.field, findsOneWidget, reason: 'Edit opens the editor');
        expect(find.byKey(wi263ReadViewKey), findsNothing);
        expect(rig.noteWrites, 0);
      },
      variant: _ios,
    );

    testWidgets('the editor More lists Edit Rename and Delete in that order', (
      tester,
    ) async {
      final rig = await pumpNoteActions(tester);
      await rig.openFromNotes(tester, wi263Sourdough);
      await rig.tapEdit(tester);
      expect(rig.field, findsOneWidget);

      await rig.openMenu(tester);

      _expectMenuInOrder(tester);
      await tapShown(tester, find.text('Edit'));
      expect(rig.field, findsOneWidget, reason: 'still editing');
      expect(rig.noteWrites, 0);
    }, variant: _ios);
  });

  group('AC5 Daily notes', () {
    testWidgets(
      'Today has no More button and a title that is not editable while a topic note has both',
      (tester) async {
        final rig = await pumpNoteActions(tester);
        expect(rig.state.tab, MobileTab.today);
        expect(rig.activeNoteId, wi263TodayNote);
        expect(shown(find.byKey(wi263TodayHeaderKey)), findsOneWidget);

        expect(find.byKey(mobileNavMoreKey), findsNothing, reason: 'Today');
        expect(
          find.descendant(
            of: find.byKey(wi263TodayHeaderKey),
            matching: find.byType(EditableText),
          ),
          findsNothing,
          reason: 'the Daily header is not editable',
        );
        expect(rig.titleField, findsNothing);

        await rig.openFromNotes(tester, wi263Sourdough);
        expect(shown(find.byKey(mobileNavMoreKey)), findsOneWidget);
        await rig.tapEdit(tester);
        expect(shown(find.byKey(mobileNavMoreKey)), findsOneWidget);
        expect(rig.titleField, findsOneWidget, reason: 'editable title');
        expect(
          tester.widget<EditableText>(rig.titleField).controller.text,
          wi263SourdoughTitle,
        );
        expect(tester.widget<EditableText>(rig.titleField).readOnly, isFalse);
      },
      variant: _ios,
    );

    testWidgets(
      'a past Daily note has no More button in the read view or the editor and no editable title',
      (tester) async {
        final rig = await pumpNoteActions(tester);
        await rig.tapTab(tester, MobileTab.days);
        await tapShown(tester, find.byKey(wi263DaysRowKey(wi263Yesterday)));
        expect(rig.state.visibleNoteId, wi263YesterdayNote);
        expect(shown(find.byKey(wi263ReadViewKey)), findsOneWidget);
        expect(find.byKey(mobileNavMoreKey), findsNothing, reason: 'read');

        await rig.tapEdit(tester);
        expect(rig.field, findsOneWidget);
        expect(find.byKey(mobileNavMoreKey), findsNothing, reason: 'editor');
        expect(shown(find.byKey(wi263TodayHeaderKey)), findsOneWidget);
        expect(rig.titleField, findsNothing);

        // A note that is not a Daily note, in the same session, has it.
        await unfocusTextField(tester); // the keyboard row hides the tab bar
        await rig.openFromNotes(tester, wi263Bread);
        expect(shown(find.byKey(mobileNavMoreKey)), findsOneWidget);
      },
      variant: _ios,
    );
  });

  group('AC12 offline', () {
    testWidgets(
      'with the server unreachable Rename and Delete are disabled with Needs a connection to nas while Edit and text edits still work',
      (tester) async {
        final rig = await pumpNoteActions(tester);
        await rig.openFromNotes(tester, wi263Sourdough);
        await rig.goOffline(tester);

        await rig.openMenu(tester);
        _expectMenuInOrder(tester);
        expect(shown(find.text(wi263Offline)), findsNWidgets(2));
        expect(_colorOf(tester, 'Rename'), OmColors.fg2);
        expect(_colorOf(tester, 'Delete…'), OmColors.fg2);
        expect(_colorOf(tester, 'Edit'), OmColors.fg0);
        // The second lines sit under Rename and Delete….
        final lineTops = [
          for (var i = 0; i < 2; i++)
            tester.getRect(shown(find.text(wi263Offline)).at(i)).top,
        ]..sort();
        expect(
          lineTops.first,
          greaterThan(tester.getRect(shown(find.text('Rename'))).top),
        );
        expect(
          lineTops.last,
          greaterThan(tester.getRect(shown(find.text('Delete…'))).top),
        );

        await tester.tap(shown(find.text('Rename')));
        await settleMobile(tester);
        expect(find.text('Rename note'), findsNothing);
        if (shown(find.text('Delete…')).evaluate().isEmpty) {
          await rig.openMenu(tester);
        }
        await tester.tap(shown(find.text('Delete…')));
        await settleMobile(tester);
        expect(find.textContaining('Delete Sourdough starter?'), findsNothing);
        if (shown(find.text('Edit')).evaluate().isEmpty) {
          await rig.openMenu(tester);
        }
        await tapShown(tester, find.text('Edit'));
        expect(rig.field, findsOneWidget, reason: 'Edit stays enabled');

        await rig.type(tester, 'Feed it at ten.\n');
        await rig.advance(tester);

        expect(
          rig.queued(wi263Sourdough)?.save.text,
          'Feed it at ten.\n',
          reason: 'text edits still queue',
        );
        expect(rig.deletes(wi263Sourdough), isEmpty);
        expect(rig.creates, isEmpty);
        for (final p in rig.patches(wi263Sourdough)) {
          expect(
            p['title'],
            anyOf(isNull, wi263SourdoughTitle),
            reason: 'no rename was sent',
          );
        }
        expect(rig.server.notes[wi263Sourdough]!.title, wi263SourdoughTitle);
        expect(rig.server.notes.containsKey(wi263Sourdough), isTrue);
      },
      variant: _ios,
    );
  });

  group('AC16 menu rows', () {
    testWidgets('the menu rows are at least 44 pt with VoiceOver labels', (
      tester,
    ) async {
      final rig = await pumpNoteActions(tester);
      await rig.openFromNotes(tester, wi263Sourdough);
      final semantics = tester.ensureSemantics();
      await rig.openMenu(tester);

      for (final label in _items) {
        final node = wi263Button(tester, label);
        expect(node.rect.height, greaterThanOrEqualTo(44), reason: label);
        expect(node.rect.width, greaterThanOrEqualTo(44), reason: label);
      }
      semantics.dispose();
    }, variant: _ios);
  });
}
