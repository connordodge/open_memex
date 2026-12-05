// WI #331 (Spec #327 R15-R17, TD7; design pack
// design/325-table-insert/packs/331.md, boards D4, D5, D6, D10, D11): the
// desktop Insert table dialog's states over the real app and note editor
// (`wi331_insert_table.dart`). #328's `InsertTableForm` owns every rule
// (parsing, validity, copy, preview shape, caption); these tests check that
// the dialog renders it and wires its keys, steppers, focus and buttons.
//
// Keyboard and pointer tests run under macOS (`macOnly`).
import 'package:material_ui/material_ui.dart';
import 'package:flutter/rendering.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:open_memex_app/src/theme/colors.dart';

import '../support/app_harness.dart' show pumpFrames;
import '../support/font_fetch_hold.dart';
import '../support/mac_editing.dart';
import '../support/wi146_attach_harness.dart';
import '../support/wi331_insert_table.dart';

/// The resolved style of the text [text] inside the dialog.
TextStyle _wi331StyleOf(WidgetTester tester, String text) {
  final paragraph = tester.renderObject<RenderParagraph>(
    wi331InDialog(text).first,
  );
  return paragraph.text.style!;
}

/// The semantics of the widget keyed [key].
SemanticsNode _wi331Semantics(WidgetTester tester, Key key) =>
    tester.getSemantics(find.byKey(key));

/// Expects the steppers' enabled states (columns minus, columns plus, rows
/// minus, rows plus) through their semantics.
void _wi331ExpectSteppers(
  WidgetTester tester, {
  required bool columnsMinus,
  required bool columnsPlus,
  required bool rowsMinus,
  required bool rowsPlus,
}) {
  for (final (key, enabled) in [
    (wi331ColumnsMinus, columnsMinus),
    (wi331ColumnsPlus, columnsPlus),
    (wi331RowsMinus, rowsMinus),
    (wi331RowsPlus, rowsPlus),
  ]) {
    expect(
      _wi331Semantics(tester, key),
      isSemantics(isButton: true, hasEnabledState: true, isEnabled: enabled),
      reason: '$key enabled: $enabled',
    );
  }
}

/// Expects Insert disabled: its semantics say so and a press neither
/// inserts nor closes the dialog.
Future<void> _wi331ExpectInsertDisabled(
  WidgetTester tester,
  Wi146Harness r,
  String body,
) async {
  expect(
    _wi331Semantics(tester, wi331Insert),
    isSemantics(isButton: true, hasEnabledState: true, isEnabled: false),
    reason: 'Insert is disabled',
  );
  await tester.tap(find.byKey(wi331Insert), warnIfMissed: false);
  await pumpFrames(tester);
  expect(find.byKey(wi331Dialog), findsOneWidget, reason: 'still open');
  expect(r.body, body, reason: 'nothing inserted');
}

/// The border colour of the box around the field keyed [key].
Color _wi331Border(WidgetTester tester, Key key) =>
    (_wi331Box(tester, key).border! as Border).top.color;

/// The fill of the box around the field keyed [key].
Color? _wi331Fill(WidgetTester tester, Key key) => _wi331Box(tester, key).color;

BoxDecoration _wi331Box(WidgetTester tester, Key key) {
  final container = find
      .ancestor(of: find.byKey(key), matching: find.byType(Container))
      .first;
  return tester.widget<Container>(container).decoration! as BoxDecoration;
}

void main() {
  holdFontFetches();

  group('the dialog opens with the D4 defaults (AC3)', () {
    testWidgets(
      'the dialog opens titled Insert table with Columns 3 and Rows 2 and the D4 copy',
      (tester) async {
        final r = await wi331Pump(tester);
        await wi331ShowDialog(r);

        expect(wi331InDialog('Insert table'), findsOneWidget);
        expect(wi331Value(tester, wi331Columns), '3');
        expect(wi331Value(tester, wi331Rows), '2');
        expect(wi331Value(tester, wi331Headers), '');
        expect(wi331InDialog('Columns'), findsOneWidget);
        expect(wi331InDialog('Rows'), findsOneWidget);
        expect(wi331InDialog('1 to 20'), findsOneWidget);
        expect(wi331InDialog('Plus a header row'), findsOneWidget);
        expect(wi331InDialog('Headers · optional'), findsOneWidget);
        expect(wi331InDialog('Name, Date, Notes'), findsOneWidget);
        expect(
          wi331InDialog(
            'Comma-separated. Fills the header row and sets Columns.',
          ),
          findsOneWidget,
        );
        expect(wi331InDialog('PREVIEW'), findsOneWidget);
        expect(find.byKey(wi331Cancel), findsOneWidget);
        expect(find.byKey(wi331Insert), findsOneWidget);
        expect(
          find.descendant(
            of: find.byKey(wi331Cancel),
            matching: find.text('Cancel', findRichText: true),
          ),
          findsOneWidget,
        );
        expect(
          find.descendant(
            of: find.byKey(wi331Insert),
            matching: find.text('Insert', findRichText: true),
          ),
          findsOneWidget,
        );
        expect(find.byKey(wi331ColumnsError), findsNothing);
        expect(find.byKey(wi331RowsError), findsNothing);
        expect(find.byKey(wi331NoPreview), findsNothing);
        expect(r.body, wi146Example, reason: 'opening changes nothing');
      },
    );

    testWidgets(
      'the dialog opens with Columns focused and its text selected so typing replaces it',
      (tester) async {
        final r = await wi331Pump(tester);
        await wi331ShowDialog(r);

        expect(wi331FocusIn(wi331Columns), isTrue, reason: 'Columns focused');
        expect(wi331FocusOnField(), isTrue);
        final columns = wi331Editable(tester, wi331Columns)!;
        expect(
          columns.controller.selection,
          const TextSelection(baseOffset: 0, extentOffset: 1),
          reason: 'the whole value is selected',
        );
      },
      variant: macOnly,
    );

    testWidgets(
      'the dialog opens with the defaults again after a change and Cancel',
      (tester) async {
        final r = await wi331Pump(tester);
        await wi331ShowDialog(r);
        await wi331Type(tester, wi331Columns, '7');
        await wi331Type(tester, wi331Rows, '9');
        await wi331Type(tester, wi331Headers, 'Name, Qty');
        await wi331Tap(tester, wi331Cancel);
        expect(find.byKey(wi331Dialog), findsNothing);

        await wi331ShowDialog(r);
        expect(wi331Value(tester, wi331Columns), '3');
        expect(wi331Value(tester, wi331Rows), '2');
        expect(wi331Value(tester, wi331Headers), '');
        expect(wi331IsEditable(tester, wi331Columns), isTrue);
        expect(wi331FocusIn(wi331Columns), isTrue, reason: 'focused again');
      },
      variant: macOnly,
    );
  });

  group('steppers and digits (AC4)', () {
    testWidgets('the Columns plus and minus steppers change the value by one', (
      tester,
    ) async {
      final r = await wi331Pump(tester);
      await wi331ShowDialog(r);

      await wi331Tap(tester, wi331ColumnsPlus);
      expect(wi331Value(tester, wi331Columns), '4');
      expect(
        wi331InDialog('4 columns × 2 rows, plus a header row'),
        findsOneWidget,
      );
      await wi331Tap(tester, wi331ColumnsMinus);
      await wi331Tap(tester, wi331ColumnsMinus);
      expect(wi331Value(tester, wi331Columns), '2');
      expect(wi331Value(tester, wi331Rows), '2', reason: 'Rows unchanged');
    });

    testWidgets('the Rows plus and minus steppers change the value by one', (
      tester,
    ) async {
      final r = await wi331Pump(tester);
      await wi331ShowDialog(r);

      await wi331Tap(tester, wi331RowsPlus);
      await wi331Tap(tester, wi331RowsPlus);
      expect(wi331Value(tester, wi331Rows), '4');
      await wi331Tap(tester, wi331RowsMinus);
      expect(wi331Value(tester, wi331Rows), '3');
      expect(
        wi331Value(tester, wi331Columns),
        '3',
        reason: 'Columns unchanged',
      );
      expect(
        wi331InDialog('3 columns × 3 rows, plus a header row'),
        findsOneWidget,
      );
    });

    testWidgets('Columns minus is disabled at 1 and plus at 20', (
      tester,
    ) async {
      final handle = tester.ensureSemantics();
      final r = await wi331Pump(tester);
      await wi331ShowDialog(r);
      _wi331ExpectSteppers(
        tester,
        columnsMinus: true,
        columnsPlus: true,
        rowsMinus: true,
        rowsPlus: true,
      );

      await wi331Type(tester, wi331Columns, '1');
      _wi331ExpectSteppers(
        tester,
        columnsMinus: false,
        columnsPlus: true,
        rowsMinus: true,
        rowsPlus: true,
      );
      await wi331Tap(tester, wi331ColumnsMinus);
      expect(wi331Value(tester, wi331Columns), '1', reason: 'no change at 1');

      await wi331Type(tester, wi331Columns, '20');
      _wi331ExpectSteppers(
        tester,
        columnsMinus: true,
        columnsPlus: false,
        rowsMinus: true,
        rowsPlus: true,
      );
      await wi331Tap(tester, wi331ColumnsPlus);
      expect(wi331Value(tester, wi331Columns), '20', reason: 'no change at 20');
      await wi331Tap(tester, wi331ColumnsMinus);
      expect(wi331Value(tester, wi331Columns), '19');
      handle.dispose();
    });

    testWidgets('Rows minus is disabled at 1 and plus at 100', (tester) async {
      final handle = tester.ensureSemantics();
      final r = await wi331Pump(tester);
      await wi331ShowDialog(r);

      await wi331Type(tester, wi331Rows, '1');
      _wi331ExpectSteppers(
        tester,
        columnsMinus: true,
        columnsPlus: true,
        rowsMinus: false,
        rowsPlus: true,
      );
      await wi331Tap(tester, wi331RowsMinus);
      expect(wi331Value(tester, wi331Rows), '1', reason: 'no change at 1');
      await wi331Tap(tester, wi331RowsPlus);
      expect(wi331Value(tester, wi331Rows), '2');

      await wi331Type(tester, wi331Rows, '100');
      _wi331ExpectSteppers(
        tester,
        columnsMinus: true,
        columnsPlus: true,
        rowsMinus: true,
        rowsPlus: false,
      );
      await wi331Tap(tester, wi331RowsPlus);
      expect(wi331Value(tester, wi331Rows), '100', reason: 'no change at 100');
      handle.dispose();
    });

    testWidgets(
      'the Columns and Rows fields drop every character that is not a digit',
      (tester) async {
        final r = await wi331Pump(tester);
        await wi331ShowDialog(r);

        await wi331Type(tester, wi331Columns, '1a2');
        expect(wi331Value(tester, wi331Columns), '12');
        await wi331Type(tester, wi331Columns, '-4');
        expect(wi331Value(tester, wi331Columns), '4');
        await wi331Type(tester, wi331Rows, '5 x');
        expect(wi331Value(tester, wi331Rows), '5');
        await wi331Type(tester, wi331Rows, '7.5');
        expect(wi331Value(tester, wi331Rows), '75');
        expect(
          wi331InDialog('4 columns × 75 rows, plus a header row'),
          findsOneWidget,
        );
      },
    );

    testWidgets(
      'while Columns or Rows holds an invalid value both of its steppers are disabled',
      (tester) async {
        final handle = tester.ensureSemantics();
        final r = await wi331Pump(tester);
        await wi331ShowDialog(r);

        for (final bad in ['0', '21', '']) {
          await wi331Type(tester, wi331Columns, bad);
          _wi331ExpectSteppers(
            tester,
            columnsMinus: false,
            columnsPlus: false,
            rowsMinus: true,
            rowsPlus: true,
          );
          await wi331Tap(tester, wi331ColumnsPlus);
          expect(wi331Value(tester, wi331Columns), bad, reason: 'Columns $bad');
        }
        await wi331Type(tester, wi331Columns, '3');
        for (final bad in ['0', '101', '']) {
          await wi331Type(tester, wi331Rows, bad);
          _wi331ExpectSteppers(
            tester,
            columnsMinus: true,
            columnsPlus: true,
            rowsMinus: false,
            rowsPlus: false,
          );
          await wi331Tap(tester, wi331RowsMinus);
          expect(wi331Value(tester, wi331Rows), bad, reason: 'Rows $bad');
        }
        handle.dispose();
      },
    );
  });

  group('Columns locked by Headers (AC5)', () {
    testWidgets(
      'with Headers names Columns shows their count and is locked with Set by Headers and disabled steppers',
      (tester) async {
        final handle = tester.ensureSemantics();
        final r = await wi331Pump(tester);
        await wi331ShowDialog(r);
        expect(
          wi331IsEditable(tester, wi331Columns),
          isTrue,
          reason: 'control',
        );

        await wi331Type(tester, wi331Headers, 'Title, Author, Status, Due');
        expect(wi331Value(tester, wi331Columns), '4');
        expect(wi331IsEditable(tester, wi331Columns), isFalse);
        expect(wi331InDialog('Set by Headers'), findsOneWidget);
        expect(wi331InDialog('1 to 20'), findsNothing);
        _wi331ExpectSteppers(
          tester,
          columnsMinus: false,
          columnsPlus: false,
          rowsMinus: true,
          rowsPlus: true,
        );
        await wi331Tap(tester, wi331ColumnsPlus);
        await wi331Tap(tester, wi331ColumnsMinus);
        expect(
          wi331Value(tester, wi331Columns),
          '4',
          reason: 'steppers do nothing',
        );
        expect(
          wi331InDialog('4 columns × 2 rows, plus a header row'),
          findsOneWidget,
        );
        handle.dispose();
      },
    );

    testWidgets('the preview header band shows the Headers names', (
      tester,
    ) async {
      final r = await wi331Pump(tester);
      await wi331ShowDialog(r);

      await wi331Type(tester, wi331Headers, 'Title, Author, Status');
      for (final name in ['Title', 'Author', 'Status']) {
        expect(
          find.descendant(
            of: find.byKey(wi331Preview),
            matching: find.text(name, findRichText: true),
          ),
          findsOneWidget,
          reason: name,
        );
      }
      final title = tester.getRect(
        find.descendant(
          of: find.byKey(wi331Preview),
          matching: find.text('Title', findRichText: true),
        ),
      );
      final author = tester.getRect(
        find.descendant(
          of: find.byKey(wi331Preview),
          matching: find.text('Author', findRichText: true),
        ),
      );
      expect(author.left, greaterThan(title.left), reason: 'left to right');
      expect(author.top, moreOrLessEquals(title.top), reason: 'one band');
    });

    testWidgets(
      'the preview header band shows names raw without the pipe escape',
      (tester) async {
        final r = await wi331Pump(tester);
        await wi331ShowDialog(r);

        await wi331Type(tester, wi331Headers, 'a|b, c');
        expect(wi331Value(tester, wi331Columns), '2');
        expect(
          find.descendant(
            of: find.byKey(wi331Preview),
            matching: find.text('a|b', findRichText: true),
          ),
          findsOneWidget,
        );
        expect(
          find.descendant(
            of: find.byKey(wi331Preview),
            matching: find.text(r'a\|b', findRichText: true),
          ),
          findsNothing,
        );
      },
    );

    testWidgets('clearing Headers restores the last typed Columns', (
      tester,
    ) async {
      final r = await wi331Pump(tester);
      await wi331ShowDialog(r);

      await wi331Type(tester, wi331Columns, '5');
      await wi331Type(tester, wi331Headers, 'Name, Qty');
      expect(wi331Value(tester, wi331Columns), '2');
      await wi331Type(tester, wi331Headers, '');
      expect(wi331Value(tester, wi331Columns), '5');
      expect(wi331IsEditable(tester, wi331Columns), isTrue);
      expect(wi331InDialog('1 to 20'), findsOneWidget);
      expect(wi331InDialog('Set by Headers'), findsNothing);
      expect(
        wi331InDialog('5 columns × 2 rows, plus a header row'),
        findsOneWidget,
      );
    });
  });

  group('invalid input (AC6)', () {
    testWidgets(
      'Columns 24 shows the Columns error in place of the hint and disables Insert with the Columns no preview box',
      (tester) async {
        final handle = tester.ensureSemantics();
        final r = await wi331Pump(tester);
        await wi331ShowDialog(r);

        await wi331Type(tester, wi331Columns, '24');
        expect(
          find.descendant(
            of: find.byKey(wi331ColumnsError),
            matching: find.text(wi331ColumnsRangeError, findRichText: true),
          ),
          findsOneWidget,
        );
        expect(wi331InDialog('1 to 20'), findsNothing, reason: 'replaced');
        expect(wi331InDialog('Plus a header row'), findsOneWidget);
        expect(find.byKey(wi331RowsError), findsNothing);
        expect(
          find.descendant(
            of: find.byKey(wi331NoPreview),
            matching: find.text(wi331NoColumnsPreview, findRichText: true),
          ),
          findsOneWidget,
        );
        expect(find.byKey(wi331Preview), findsNothing, reason: 'no grid');
        expect(find.byKey(wi331Caption), findsNothing, reason: 'no caption');
        await _wi331ExpectInsertDisabled(tester, r, wi146Example);
        handle.dispose();
      },
    );

    testWidgets(
      'Rows 101 shows the Rows error in place of the hint and disables Insert with the Rows no preview box',
      (tester) async {
        final handle = tester.ensureSemantics();
        final r = await wi331Pump(tester);
        await wi331ShowDialog(r);

        await wi331Type(tester, wi331Rows, '101');
        expect(
          find.descendant(
            of: find.byKey(wi331RowsError),
            matching: find.text(wi331RowsRangeError, findRichText: true),
          ),
          findsOneWidget,
        );
        expect(wi331InDialog('Plus a header row'), findsNothing);
        expect(wi331InDialog('1 to 20'), findsOneWidget);
        expect(find.byKey(wi331ColumnsError), findsNothing);
        expect(
          find.descendant(
            of: find.byKey(wi331NoPreview),
            matching: find.text(wi331NoRowsPreview, findRichText: true),
          ),
          findsOneWidget,
        );
        expect(find.byKey(wi331Preview), findsNothing);
        expect(find.byKey(wi331Caption), findsNothing);
        await _wi331ExpectInsertDisabled(tester, r, wi146Example);
        handle.dispose();
      },
    );

    testWidgets('Rows 0 shows the Rows error', (tester) async {
      final r = await wi331Pump(tester);
      await wi331ShowDialog(r);

      await wi331Type(tester, wi331Rows, '0');
      expect(
        find.descendant(
          of: find.byKey(wi331RowsError),
          matching: find.text(wi331RowsRangeError, findRichText: true),
        ),
        findsOneWidget,
      );
      expect(find.byKey(wi331NoPreview), findsOneWidget);
    });

    testWidgets(
      'with Columns and Rows both invalid the no preview box names Columns',
      (tester) async {
        final r = await wi331Pump(tester);
        await wi331ShowDialog(r);

        await wi331Type(tester, wi331Columns, '0');
        await wi331Type(tester, wi331Rows, '500');
        expect(find.byKey(wi331ColumnsError), findsOneWidget);
        expect(find.byKey(wi331RowsError), findsOneWidget);
        expect(
          find.descendant(
            of: find.byKey(wi331NoPreview),
            matching: find.text(wi331NoColumnsPreview, findRichText: true),
          ),
          findsOneWidget,
        );
        expect(wi331InDialog(wi331NoRowsPreview), findsNothing);
      },
    );

    testWidgets(
      'an empty Columns shows no error until it loses focus but disables Insert and shows no preview',
      (tester) async {
        final handle = tester.ensureSemantics();
        final r = await wi331Pump(tester);
        await wi331ShowDialog(r);

        await wi331Type(tester, wi331Columns, '');
        expect(find.byKey(wi331ColumnsError), findsNothing, reason: 'focused');
        expect(wi331InDialog('1 to 20'), findsOneWidget, reason: 'hint stays');
        expect(
          find.descendant(
            of: find.byKey(wi331NoPreview),
            matching: find.text(wi331NoColumnsPreview, findRichText: true),
          ),
          findsOneWidget,
        );
        expect(find.byKey(wi331Caption), findsNothing);
        await _wi331ExpectInsertDisabled(tester, r, wi146Example);

        await tester.sendKeyEvent(LogicalKeyboardKey.tab);
        await pumpFrames(tester);
        expect(wi331FocusIn(wi331Columns), isFalse, reason: 'blurred');
        expect(
          find.descendant(
            of: find.byKey(wi331ColumnsError),
            matching: find.text(wi331ColumnsRangeError, findRichText: true),
          ),
          findsOneWidget,
        );
        expect(wi331InDialog('1 to 20'), findsNothing);
        handle.dispose();
      },
      variant: macOnly,
    );

    testWidgets(
      'an empty Rows shows no error until it loses focus but disables Insert and shows no preview',
      (tester) async {
        final handle = tester.ensureSemantics();
        final r = await wi331Pump(tester);
        await wi331ShowDialog(r);

        await wi331Type(tester, wi331Rows, '');
        expect(find.byKey(wi331RowsError), findsNothing, reason: 'focused');
        expect(
          find.descendant(
            of: find.byKey(wi331NoPreview),
            matching: find.text(wi331NoRowsPreview, findRichText: true),
          ),
          findsOneWidget,
        );
        await _wi331ExpectInsertDisabled(tester, r, wi146Example);

        await tester.sendKeyEvent(LogicalKeyboardKey.tab);
        await pumpFrames(tester);
        expect(
          find.descendant(
            of: find.byKey(wi331RowsError),
            matching: find.text(wi331RowsRangeError, findRichText: true),
          ),
          findsOneWidget,
        );
        expect(wi331InDialog('Plus a header row'), findsNothing);
        handle.dispose();
      },
      variant: macOnly,
    );

    testWidgets('more than 20 Headers names gives the Columns error', (
      tester,
    ) async {
      final handle = tester.ensureSemantics();
      final r = await wi331Pump(tester);
      await wi331ShowDialog(r);

      final names = [for (var i = 1; i <= 21; i++) 'c$i'].join(', ');
      await wi331Type(tester, wi331Headers, names);
      expect(wi331Value(tester, wi331Columns), '21');
      expect(
        find.descendant(
          of: find.byKey(wi331ColumnsError),
          matching: find.text(wi331ColumnsRangeError, findRichText: true),
        ),
        findsOneWidget,
      );
      expect(
        find.descendant(
          of: find.byKey(wi331NoPreview),
          matching: find.text(wi331NoColumnsPreview, findRichText: true),
        ),
        findsOneWidget,
      );
      await _wi331ExpectInsertDisabled(tester, r, wi146Example);
      handle.dispose();
    });

    testWidgets(
      'correcting an invalid Columns brings back the hint, the preview, the caption and Insert',
      (tester) async {
        final handle = tester.ensureSemantics();
        final r = await wi331Pump(tester);
        await wi331ShowDialog(r);

        await wi331Type(tester, wi331Columns, '24');
        expect(find.byKey(wi331ColumnsError), findsOneWidget);
        await wi331Type(tester, wi331Columns, '4');
        expect(find.byKey(wi331ColumnsError), findsNothing);
        expect(wi331InDialog('1 to 20'), findsOneWidget);
        expect(find.byKey(wi331NoPreview), findsNothing);
        expect(find.byKey(wi331Preview), findsOneWidget);
        expect(
          find.descendant(
            of: find.byKey(wi331Caption),
            matching: find.text(
              '4 columns × 2 rows, plus a header row',
              findRichText: true,
            ),
          ),
          findsOneWidget,
        );
        expect(
          _wi331Semantics(tester, wi331Insert),
          isSemantics(isButton: true, hasEnabledState: true, isEnabled: true),
        );
        handle.dispose();
      },
    );
  });

  group('the preview (AC7)', () {
    testWidgets(
      'the preview draws the default 3 by 2 grid at the D4 size with its caption',
      (tester) async {
        final r = await wi331Pump(tester);
        await wi331ShowDialog(r);

        final grid = tester.getRect(find.byKey(wi331Preview));
        // D4: 1 border + 22 header band + 18 + 1 rule + 18 + 1 border.
        expect(grid.width, moreOrLessEquals(372, epsilon: 0.5));
        expect(grid.height, moreOrLessEquals(61, epsilon: 0.5));
        expect(wi331Ellipses, findsNothing);
        expect(
          find.descendant(
            of: find.byKey(wi331Caption),
            matching: find.text(
              '3 columns × 2 rows, plus a header row',
              findRichText: true,
            ),
          ),
          findsOneWidget,
        );
        final caption = tester.getRect(find.byKey(wi331Caption));
        expect(caption.top, greaterThanOrEqualTo(grid.bottom - 0.5));
      },
    );

    testWidgets('the caption uses singular forms for 1 column and 1 row', (
      tester,
    ) async {
      final r = await wi331Pump(tester);
      await wi331ShowDialog(r);

      await wi331Type(tester, wi331Columns, '1');
      await wi331Type(tester, wi331Rows, '1');
      expect(
        find.descendant(
          of: find.byKey(wi331Caption),
          matching: find.text(
            '1 column × 1 row, plus a header row',
            findRichText: true,
          ),
        ),
        findsOneWidget,
      );
      // 1 border + 22 header band + 18 + 1 border.
      expect(
        tester.getSize(find.byKey(wi331Preview)).height,
        moreOrLessEquals(42, epsilon: 0.5),
      );
    });

    testWidgets(
      'with 10 Headers names the preview shows the first 8 names and a final ellipsis column',
      (tester) async {
        final r = await wi331Pump(tester);
        await wi331ShowDialog(r);

        await wi331Type(
          tester,
          wi331Headers,
          'Ant, Bee, Cat, Dog, Eel, Fox, Gnu, Hen, Ibis, Jay',
        );
        for (final name in [
          'Ant',
          'Bee',
          'Cat',
          'Dog',
          'Eel',
          'Fox',
          'Gnu',
          'Hen',
        ]) {
          expect(
            find.descendant(
              of: find.byKey(wi331Preview),
              matching: find.text(name, findRichText: true),
            ),
            findsOneWidget,
            reason: name,
          );
        }
        for (final name in ['Ibis', 'Jay']) {
          expect(
            find.descendant(
              of: find.byKey(wi331Preview),
              matching: find.text(name, findRichText: true),
            ),
            findsNothing,
            reason: '$name is past the 8th',
          );
        }
        // The `…` column: its header cell and one cell per body row.
        expect(wi331Ellipses, findsNWidgets(3));
        final hen = tester.getRect(
          find.descendant(
            of: find.byKey(wi331Preview),
            matching: find.text('Hen', findRichText: true),
          ),
        );
        final more = tester.getRect(wi331Ellipses.first);
        expect(more.left, greaterThan(hen.left), reason: 'the last column');
        expect(
          find.descendant(
            of: find.byKey(wi331Caption),
            matching: find.text(
              '10 columns × 2 rows, plus a header row',
              findRichText: true,
            ),
          ),
          findsOneWidget,
        );
        expect(
          tester.getSize(find.byKey(wi331Preview)).height,
          moreOrLessEquals(61, epsilon: 0.5),
          reason: 'no extra row',
        );
      },
    );

    testWidgets(
      'with Rows 7 the preview draws 6 body rows and a final ellipsis row',
      (tester) async {
        final r = await wi331Pump(tester);
        await wi331ShowDialog(r);

        await wi331Type(tester, wi331Rows, '7');
        // 1 + 22 + 7 rows of 18 (6 real, the `…` row) + 6 rules + 1.
        expect(
          tester.getSize(find.byKey(wi331Preview)).height,
          moreOrLessEquals(156, epsilon: 0.5),
        );
        // The `…` row: one cell per column.
        expect(wi331Ellipses, findsNWidgets(3));
        expect(
          find.descendant(
            of: find.byKey(wi331Caption),
            matching: find.text(
              '3 columns × 7 rows, plus a header row',
              findRichText: true,
            ),
          ),
          findsOneWidget,
        );
      },
    );

    testWidgets(
      'with Rows 6 and 8 Headers names the preview draws every row and column and no ellipsis',
      (tester) async {
        final r = await wi331Pump(tester);
        await wi331ShowDialog(r);

        await wi331Type(tester, wi331Rows, '6');
        await wi331Type(tester, wi331Headers, 'a, b, c, d, e, f, g, h');
        // 1 + 22 + 6 rows of 18 + 5 rules + 1.
        expect(
          tester.getSize(find.byKey(wi331Preview)).height,
          moreOrLessEquals(137, epsilon: 0.5),
        );
        expect(wi331Ellipses, findsNothing);
        expect(
          find.descendant(
            of: find.byKey(wi331Preview),
            matching: find.text('h', findRichText: true),
          ),
          findsOneWidget,
        );
      },
    );

    testWidgets(
      'with 20 columns and 100 rows the preview draws 8 by 6 plus the ellipsis column and row and the caption gives the full size',
      (tester) async {
        final r = await wi331Pump(tester);
        await wi331ShowDialog(r);

        await wi331Type(tester, wi331Columns, '20');
        await wi331Type(tester, wi331Rows, '100');
        expect(
          tester.getSize(find.byKey(wi331Preview)).height,
          moreOrLessEquals(156, epsilon: 0.5),
        );
        expect(
          tester.getSize(find.byKey(wi331Preview)).width,
          moreOrLessEquals(372, epsilon: 0.5),
        );
        // The `…` column (header + 6 body rows), the `…` row (8 cells) and
        // their corner.
        expect(wi331Ellipses, findsNWidgets(16));
        expect(
          find.descendant(
            of: find.byKey(wi331Caption),
            matching: find.text(
              '20 columns × 100 rows, plus a header row',
              findRichText: true,
            ),
          ),
          findsOneWidget,
        );
      },
    );
  });

  group('Return, Escape and Cancel (AC8)', () {
    for (final (name, key) in [
      (
        'Return in the Columns field inserts the table when Insert is enabled',
        wi331Columns,
      ),
      (
        'Return in the Rows field inserts the table when Insert is enabled',
        wi331Rows,
      ),
      (
        'Return in the Headers field inserts the table when Insert is enabled',
        wi331Headers,
      ),
    ]) {
      testWidgets(name, (tester) async {
        final r = await wi331Pump(tester);
        await wi331ShowDialog(r);
        if (key == wi331Rows) await wi331Type(tester, wi331Rows, '4');
        if (key == wi331Headers) {
          await wi331Type(tester, wi331Headers, 'Name, Qty');
        }
        if (key == wi331Columns) await wi331Type(tester, wi331Columns, '2');
        expect(wi331FocusIn(key), isTrue, reason: 'typing focused $key');
        r.bodyChanges.clear();

        await tester.sendKeyEvent(LogicalKeyboardKey.enter);
        await pumpFrames(tester);

        final want = switch (key) {
          wi331Rows => wi331Expected(wi146Example, null, rows: 4),
          wi331Headers => wi331Expected(
            wi146Example,
            null,
            columns: 2,
            headers: ['Name', 'Qty'],
          ),
          _ => wi331Expected(wi146Example, null, columns: 2),
        };
        expect(find.byKey(wi331Dialog), findsNothing, reason: 'closed');
        expect(r.body, want.body);
        expect(r.bodyChanges, [want.body], reason: 'one edit');
      }, variant: macOnly);
    }

    testWidgets('Return does nothing while Insert is disabled', (tester) async {
      final r = await wi331Pump(tester);
      await wi331ShowDialog(r);
      await wi331Type(tester, wi331Columns, '0');
      r.bodyChanges.clear();

      await tester.sendKeyEvent(LogicalKeyboardKey.enter);
      await pumpFrames(tester);
      expect(find.byKey(wi331Dialog), findsOneWidget, reason: 'still open');
      expect(r.body, wi146Example);
      expect(r.bodyChanges, isEmpty);

      await wi331Type(tester, wi331Headers, 'a, b');
      await wi331Type(tester, wi331Rows, '');
      await tester.sendKeyEvent(LogicalKeyboardKey.enter);
      await pumpFrames(tester);
      expect(find.byKey(wi331Dialog), findsOneWidget, reason: 'empty Rows');
      expect(r.bodyChanges, isEmpty);
    }, variant: macOnly);

    testWidgets('a Return key repeat does not insert', (tester) async {
      final r = await wi331Pump(tester);
      await wi331ShowDialog(r);
      await wi331Type(tester, wi331Rows, '0');
      r.bodyChanges.clear();

      // Return goes down while Insert is disabled, then Rows becomes valid
      // while it is held: only the repeats arrive with Insert enabled.
      await tester.sendKeyDownEvent(LogicalKeyboardKey.enter);
      await tester.pump();
      await wi331Type(tester, wi331Rows, '3');
      await tester.sendKeyRepeatEvent(LogicalKeyboardKey.enter);
      await tester.pump();
      await tester.sendKeyRepeatEvent(LogicalKeyboardKey.enter);
      await tester.sendKeyUpEvent(LogicalKeyboardKey.enter);
      await pumpFrames(tester);

      expect(find.byKey(wi331Dialog), findsOneWidget, reason: 'still open');
      expect(r.body, wi146Example);
      expect(r.bodyChanges, isEmpty);

      await tester.sendKeyEvent(LogicalKeyboardKey.enter);
      await pumpFrames(tester);
      expect(
        r.body,
        wi331Expected(wi146Example, null, rows: 3).body,
        reason: 'a fresh press inserts',
      );
    }, variant: macOnly);

    testWidgets('two Returns in the same frame insert one table', (
      tester,
    ) async {
      final r = await wi331Pump(tester);
      await wi331ShowDialog(r);
      r.bodyChanges.clear();

      await tester.sendKeyEvent(LogicalKeyboardKey.enter);
      await tester.sendKeyEvent(LogicalKeyboardKey.enter);
      await pumpFrames(tester);

      final want = wi331Expected(wi146Example, null);
      expect(r.body, want.body);
      expect(r.bodyChanges, [want.body], reason: 'one insert');
      expect(find.byKey(wi331Dialog), findsNothing);
      expect(
        find.byKey(wi146MenuButtonKey),
        findsOneWidget,
        reason: 'the workspace route is still there',
      );
    }, variant: macOnly);

    testWidgets('two Insert presses in the same frame insert one table', (
      tester,
    ) async {
      final r = await wi331Pump(tester);
      await wi331ShowDialog(r);
      r.bodyChanges.clear();

      await tester.tap(find.byKey(wi331Insert));
      await tester.tap(find.byKey(wi331Insert), warnIfMissed: false);
      await pumpFrames(tester);

      final want = wi331Expected(wi146Example, null);
      expect(r.body, want.body);
      expect(r.bodyChanges, [want.body], reason: 'one insert');
      expect(find.byKey(wi331Dialog), findsNothing);
      expect(
        find.byKey(wi146MenuButtonKey),
        findsOneWidget,
        reason: 'the workspace route is still there',
      );
    });

    testWidgets('Escape closes the dialog and changes nothing', (tester) async {
      final r = await wi331Pump(tester);
      await wi331ShowDialog(r);
      await wi331Type(tester, wi331Headers, 'Name, Qty');
      r.bodyChanges.clear();

      await tester.sendKeyEvent(LogicalKeyboardKey.escape);
      await pumpFrames(tester);
      expect(find.byKey(wi331Dialog), findsNothing);
      expect(r.body, wi146Example);
      expect(r.bodyChanges, isEmpty);
    }, variant: macOnly);

    testWidgets('Cancel closes the dialog and changes nothing', (tester) async {
      final r = await wi331Pump(tester);
      await r.caretAfter('Review the draft');
      await wi331ShowDialog(r);
      await wi331Type(tester, wi331Rows, '5');
      r.bodyChanges.clear();

      await wi331Tap(tester, wi331Cancel);
      expect(find.byKey(wi331Dialog), findsNothing);
      expect(r.body, wi146Example);
      expect(r.bodyChanges, isEmpty);
    });
  });

  group('focus order and VoiceOver (AC9)', () {
    testWidgets(
      'Tab moves Columns Rows Headers Cancel Insert and skips the steppers',
      (tester) async {
        final r = await wi331Pump(tester);
        await wi331ShowDialog(r);
        expect(wi331FocusIn(wi331Columns), isTrue);

        for (final (key, field) in [
          (wi331Rows, true),
          (wi331Headers, true),
          (wi331Cancel, false),
          (wi331Insert, false),
          (wi331Columns, true),
        ]) {
          await tester.sendKeyEvent(LogicalKeyboardKey.tab);
          await pumpFrames(tester);
          expect(wi331FocusIn(key), isTrue, reason: 'Tab reaches $key');
          if (field) {
            expect(wi331FocusOnField(), isTrue, reason: '$key field');
          }
          for (final stepper in [
            wi331ColumnsMinus,
            wi331ColumnsPlus,
            wi331RowsMinus,
            wi331RowsPlus,
          ]) {
            expect(wi331FocusIn(stepper), isFalse, reason: '$stepper');
          }
        }

        await tester.sendKeyDownEvent(LogicalKeyboardKey.shiftLeft);
        await tester.sendKeyEvent(LogicalKeyboardKey.tab);
        await tester.sendKeyUpEvent(LogicalKeyboardKey.shiftLeft);
        await pumpFrames(tester);
        expect(wi331FocusIn(wi331Insert), isTrue, reason: 'Shift+Tab back');
      },
      variant: macOnly,
    );

    testWidgets('a locked Columns is skipped in the Tab order', (tester) async {
      final r = await wi331Pump(tester);
      await wi331ShowDialog(r);
      await wi331Type(tester, wi331Headers, 'Name, Qty');
      expect(wi331FocusIn(wi331Headers), isTrue);

      for (final key in [wi331Cancel, wi331Insert, wi331Rows, wi331Headers]) {
        await tester.sendKeyEvent(LogicalKeyboardKey.tab);
        await pumpFrames(tester);
        expect(wi331FocusIn(key), isTrue, reason: 'Tab reaches $key');
        expect(wi331FocusIn(wi331Columns), isFalse);
      }
    }, variant: macOnly);

    testWidgets(
      'the steppers carry the VoiceOver labels Fewer columns More columns Fewer rows More rows',
      (tester) async {
        final handle = tester.ensureSemantics();
        final r = await wi331Pump(tester);
        await wi331ShowDialog(r);

        for (final (key, label) in [
          (wi331ColumnsMinus, 'Fewer columns'),
          (wi331ColumnsPlus, 'More columns'),
          (wi331RowsMinus, 'Fewer rows'),
          (wi331RowsPlus, 'More rows'),
        ]) {
          expect(
            _wi331Semantics(tester, key),
            isSemantics(label: label, isButton: true),
            reason: '$key',
          );
        }
        handle.dispose();
      },
    );
  });

  group('the D4 style (AC15)', () {
    testWidgets(
      'the dialog title hints help and error use the D4 type and colours',
      (tester) async {
        final r = await wi331Pump(tester);
        await wi331ShowDialog(r);

        final title = _wi331StyleOf(tester, 'Insert table');
        expect(title.fontSize, 16);
        expect(title.fontWeight, FontWeight.w600);
        expect(title.color, OmColors.fg0);
        final hint = _wi331StyleOf(tester, '1 to 20');
        expect(hint.fontSize, 12);
        expect(hint.color, OmColors.fg2);
        final help = _wi331StyleOf(
          tester,
          'Comma-separated. Fills the header row and sets Columns.',
        );
        expect(help.fontSize, 12);
        expect(help.color, OmColors.fg2);

        await wi331Type(tester, wi331Columns, '24');
        final error = _wi331StyleOf(tester, wi331ColumnsRangeError);
        expect(error.fontSize, 12);
        expect(error.color, OmColors.danger);
        final none = _wi331StyleOf(tester, wi331NoColumnsPreview);
        expect(none.color, OmColors.fg2);
      },
    );
  });

  group('pinned contracts (AC4, AC8, AC9, AC15)', () {
    testWidgets(
      'each stepper is one leaf semantics node with its label and a tap action only while enabled',
      (tester) async {
        final handle = tester.ensureSemantics();
        final r = await wi331Pump(tester);
        await wi331ShowDialog(r);
        await wi331Type(tester, wi331Rows, '0');

        for (final (key, label, enabled) in [
          (wi331ColumnsMinus, 'Fewer columns', true),
          (wi331ColumnsPlus, 'More columns', true),
          (wi331RowsMinus, 'Fewer rows', false),
          (wi331RowsPlus, 'More rows', false),
        ]) {
          final node = _wi331Semantics(tester, key);
          expect(node.childrenCount, 0, reason: '$key is a leaf');
          expect(
            node,
            isSemantics(
              label: label,
              isButton: true,
              hasEnabledState: true,
              isEnabled: enabled,
            ),
            reason: '$key',
          );
          expect(
            node.getSemanticsData().hasAction(SemanticsAction.tap),
            enabled,
            reason: '$key tap action',
          );
        }
        handle.dispose();
      },
    );

    testWidgets(
      'a stepper shows the click cursor while enabled and not while disabled',
      (tester) async {
        final r = await wi331Pump(tester);
        await wi331ShowDialog(r);
        await wi331Type(tester, wi331Rows, '0');

        final enabled = await tester.macCursorAt(
          tester.getCenter(find.byKey(wi331ColumnsPlus)),
        );
        expect(enabled, SystemMouseCursors.click, reason: 'enabled stepper');
        final disabled = await tester.macCursorAt(
          tester.getCenter(find.byKey(wi331RowsPlus)),
        );
        expect(disabled, isNot(SystemMouseCursors.click), reason: 'disabled');
        final away = await tester.macCursorAt(
          tester.getTopLeft(find.byKey(wi331Dialog)) + const Offset(40, 14),
        );
        expect(away, isNot(SystemMouseCursors.click), reason: 'mouse out');
      },
      variant: macOnly,
    );

    testWidgets('a stepper is drawn in its enabled and its disabled colours', (
      tester,
    ) async {
      final r = await wi331Pump(tester);
      await wi331ShowDialog(r);
      await wi331Type(tester, wi331Rows, '0');

      for (final (key, enabled) in [
        (wi331ColumnsPlus, true),
        (wi331RowsPlus, false),
      ]) {
        final container = find
            .descendant(of: find.byKey(key), matching: find.byType(Container))
            .first;
        final box =
            tester.widget<Container>(container).decoration! as BoxDecoration;
        expect(
          box.color,
          enabled ? OmColors.surface3 : OmColors.surface2,
          reason: '$key fill',
        );
        expect(
          (box.border! as Border).top.color,
          enabled ? OmColors.line2 : OmColors.line1,
          reason: '$key border',
        );
        final icon = tester.widget<Icon>(
          find.descendant(of: find.byKey(key), matching: find.byType(Icon)),
        );
        expect(
          icon.color,
          enabled ? OmColors.fg1 : OmColors.fg3,
          reason: '$key icon',
        );
      }
    });

    testWidgets(
      'the Columns and Rows fields draw the focused invalid and locked borders and fills',
      (tester) async {
        final r = await wi331Pump(tester);
        await wi331ShowDialog(r);

        // Columns has focus, Rows has none.
        expect(_wi331Border(tester, wi331Columns), OmColors.accent);
        expect(_wi331Border(tester, wi331Rows), OmColors.line3);
        expect(_wi331Fill(tester, wi331Columns), OmColors.surface1);

        await wi331Type(tester, wi331Columns, '24');
        expect(_wi331Border(tester, wi331Columns), OmColors.danger);
        await wi331Type(tester, wi331Rows, '101');
        expect(_wi331Border(tester, wi331Rows), OmColors.danger);

        await wi331Type(tester, wi331Columns, '3');
        await wi331Type(tester, wi331Rows, '2');
        await wi331Type(tester, wi331Headers, 'Name, Qty');
        expect(_wi331Border(tester, wi331Columns), OmColors.line1);
        expect(_wi331Fill(tester, wi331Columns), OmColors.surface2);
        expect(_wi331Border(tester, wi331Rows), OmColors.line3);
      },
    );

    testWidgets(
      'the Headers field border is the accent while focused or filled and line3 otherwise',
      (tester) async {
        final r = await wi331Pump(tester);
        await wi331ShowDialog(r);
        expect(wi331FocusIn(wi331Columns), isTrue);
        expect(_wi331Border(tester, wi331Headers), OmColors.line3);

        await wi331Type(tester, wi331Headers, 'Name');
        expect(_wi331Border(tester, wi331Headers), OmColors.accent);
        await wi331Type(tester, wi331Headers, '');
        await tester.pump();
        expect(_wi331Border(tester, wi331Headers), OmColors.accent);

        await wi331Tap(tester, wi331Rows);
        expect(wi331FocusIn(wi331Headers), isFalse);
        expect(_wi331Border(tester, wi331Headers), OmColors.line3);

        await wi331Type(tester, wi331Headers, 'Name');
        await wi331Tap(tester, wi331Rows);
        expect(wi331FocusIn(wi331Headers), isFalse);
        expect(_wi331Border(tester, wi331Headers), OmColors.accent);
      },
      variant: macOnly,
    );

    testWidgets(
      'clicking a stepper keeps the focus in the field and does not blur it',
      (tester) async {
        final r = await wi331Pump(tester);
        await wi331ShowDialog(r);
        await wi331Type(tester, wi331Columns, '');
        expect(wi331FocusIn(wi331Columns), isTrue);

        await tester.tap(find.byKey(wi331RowsPlus));
        await pumpFrames(tester);
        expect(wi331FocusIn(wi331Columns), isTrue, reason: 'still focused');
        expect(
          find.byKey(wi331ColumnsError),
          findsNothing,
          reason: 'an empty Columns shows its error only after a blur',
        );

        await tester.tap(find.byKey(wi331Insert), warnIfMissed: false);
        await pumpFrames(tester);
        expect(wi331FocusIn(wi331Columns), isTrue, reason: 'disabled Insert');
      },
      variant: macOnly,
    );

    testWidgets('the numpad Enter key inserts like Return', (tester) async {
      final r = await wi331Pump(tester);
      await wi331ShowDialog(r);
      r.bodyChanges.clear();

      await tester.sendKeyEvent(LogicalKeyboardKey.numpadEnter);
      await pumpFrames(tester);

      final want = wi331Expected(wi146Example, null);
      expect(find.byKey(wi331Dialog), findsNothing);
      expect(r.bodyChanges, [want.body]);
    }, variant: macOnly);

    testWidgets('a key other than Return in a field does not insert', (
      tester,
    ) async {
      final r = await wi331Pump(tester);
      await wi331ShowDialog(r);
      r.bodyChanges.clear();

      await tester.sendKeyEvent(LogicalKeyboardKey.keyA);
      await tester.sendKeyEvent(LogicalKeyboardKey.space);
      await pumpFrames(tester);
      expect(find.byKey(wi331Dialog), findsOneWidget);
      expect(r.bodyChanges, isEmpty);
    }, variant: macOnly);

    testWidgets(
      'Return on the focused Cancel button cancels and inserts nothing',
      (tester) async {
        final r = await wi331Pump(tester);
        await wi331ShowDialog(r);
        for (var i = 0; i < 3; i++) {
          await tester.sendKeyEvent(LogicalKeyboardKey.tab);
          await pumpFrames(tester);
        }
        expect(wi331FocusIn(wi331Cancel), isTrue);
        r.bodyChanges.clear();

        await tester.sendKeyEvent(LogicalKeyboardKey.enter);
        await pumpFrames(tester);

        expect(find.byKey(wi331Dialog), findsNothing);
        expect(r.body, wi146Example);
        expect(r.bodyChanges, isEmpty);
      },
      variant: macOnly,
    );

    testWidgets(
      'an empty Headers name draws no text in the preview header band',
      (tester) async {
        final r = await wi331Pump(tester);
        await wi331ShowDialog(r);
        await wi331Type(tester, wi331Headers, 'Ant, , Cat');

        final band = find.descendant(
          of: find.byKey(wi331Preview),
          matching: find.byType(Text),
        );
        final texts = [for (final e in band.evaluate()) (e.widget as Text).data]
            .whereType<String>()
            .where((t) => t != '…')
            .toList();
        expect(texts, ['Ant', 'Cat']);
      },
    );

    testWidgets(
      'one error line may use the room the other group leaves and two share it',
      (tester) async {
        final r = await wi331Pump(tester);
        await wi331ShowDialog(r);
        // 420 less padding 48 less the times column and two gaps, halved.
        const shared = (372 - 9.19 - 28) / 2;

        await wi331Type(tester, wi331Columns, '24');
        final alone = tester.getSize(find.byKey(wi331ColumnsError)).width;
        expect(alone, greaterThan(shared + 1), reason: 'room of its own');

        await wi331Type(tester, wi331Rows, '101');
        final columns = tester.getSize(find.byKey(wi331ColumnsError)).width;
        final rows = tester.getSize(find.byKey(wi331RowsError)).width;
        expect(columns, lessThanOrEqualTo(shared + 0.5), reason: 'shared');
        expect(rows, lessThanOrEqualTo(shared + 0.5), reason: 'shared');
        expect(
          tester.getTopLeft(find.byKey(wi331RowsError)).dx,
          greaterThan(tester.getTopRight(find.byKey(wi331ColumnsError)).dx),
          reason: 'side by side',
        );
      },
    );
  });

  group('field names and error announcements (AC9)', () {
    testWidgets(
      'the Columns Rows and Headers fields are each one text field node named by their label',
      (tester) async {
        final handle = tester.ensureSemantics();
        final r = await wi331Pump(tester);
        await wi331ShowDialog(r);

        for (final (key, label, value) in [
          (wi331Columns, 'Columns', '3'),
          (wi331Rows, 'Rows', '2'),
        ]) {
          final node = _wi331Semantics(tester, key);
          expect(
            node,
            isSemantics(label: label, value: value, isTextField: true),
            reason: '$key is one named text field',
          );
          expect(node.childrenCount, 0, reason: '$key is a leaf');
        }

        final headers = _wi331Semantics(tester, wi331Headers);
        expect(headers.getSemanticsData().flagsCollection.isTextField, isTrue);
        expect(
          headers.label.split('\n').first,
          'Headers',
          reason: 'named Headers (the placeholder follows)',
        );
        expect(headers.childrenCount, 0, reason: 'Headers is a leaf');
        handle.dispose();
      },
    );

    testWidgets(
      'the Columns and Rows error lines are live regions that read as their own node',
      (tester) async {
        final handle = tester.ensureSemantics();
        final r = await wi331Pump(tester);
        await wi331ShowDialog(r);

        await wi331Type(tester, wi331Columns, '24');
        await wi331Type(tester, wi331Rows, '101');
        expect(
          _wi331Semantics(tester, wi331ColumnsError),
          isSemantics(label: wi331ColumnsRangeError, isLiveRegion: true),
        );
        expect(
          _wi331Semantics(tester, wi331RowsError),
          isSemantics(label: wi331RowsRangeError, isLiveRegion: true),
        );
        handle.dispose();
      },
    );
  });
}
