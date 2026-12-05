// WI #328 (Spec #327 R2, R3, R15-R17, L18, L22): the Insert table dialog's
// form model, shared by the desktop and mobile dialogs. Copy is asserted
// verbatim from the Spec.
import 'package:flutter_test/flutter_test.dart';
import 'package:open_memex_app/src/editor/insert_table_form.dart';
import 'package:open_memex_app/src/editor/table_edits.dart';

const _columnsError = 'Enter a whole number from 1 to 20.';
const _rowsError = 'Enter a whole number from 1 to 100.';

/// [count] header names `h0, h1, …` as typed in the Headers field.
String _names(int count) => [for (var i = 0; i < count; i++) 'h$i'].join(', ');

void main() {
  group('defaults and fields (AC4, R15, R17)', () {
    test(
      'the form opens with Columns 3, Rows 2, empty Headers and Insert enabled',
      () {
        const form = InsertTableForm();
        expect(form.columnsText, '3');
        expect(form.rowsText, '2');
        expect(form.headersText, '');
        expect(form.columns, 3);
        expect(form.rows, 2);
        expect(form.headerNames, isNull);
        expect(form.columnsLocked, isFalse);
        expect(form.columnsError, isNull);
        expect(form.rowsError, isNull);
        expect(form.canInsert, isTrue);
      },
    );

    test(
      'the hints read 1 to 20 under Columns and Plus a header row under Rows',
      () {
        const form = InsertTableForm();
        expect(form.columnsHint, '1 to 20');
        expect(form.rowsHint, 'Plus a header row');
      },
    );

    test('the fields keep digits only', () {
      final form = const InsertTableForm()
          .withColumnsText('1a2')
          .withRowsText('-5');
      expect(form.columnsText, '12');
      expect(form.columns, 12);
      expect(form.rowsText, '5');
      expect(form.rows, 5);
      expect(const InsertTableForm().withColumnsText(' 7x').columnsText, '7');
      expect(const InsertTableForm().withRowsText('abc').rowsText, '');
    });

    test(
      'Columns is valid from 1 to 20 and gives the range error outside it',
      () {
        for (final valid in [1, 2, 19, 20]) {
          final form = const InsertTableForm().withColumnsText('$valid');
          expect(form.columns, valid);
          expect(form.columnsError, isNull, reason: '$valid');
          expect(form.canInsert, isTrue, reason: '$valid');
        }
        for (final invalid in [
          '0',
          '21',
          '24',
          '00',
          '99999999999999999999999',
        ]) {
          final form = const InsertTableForm().withColumnsText(invalid);
          expect(form.columns, isNull, reason: invalid);
          expect(form.columnsError, _columnsError, reason: invalid);
          expect(form.canInsert, isFalse, reason: invalid);
          expect(form.rowsError, isNull, reason: invalid);
        }
      },
    );

    test(
      'Rows is valid from 1 to 100 and gives the range error outside it',
      () {
        for (final valid in [1, 2, 99, 100]) {
          final form = const InsertTableForm().withRowsText('$valid');
          expect(form.rows, valid);
          expect(form.rowsError, isNull, reason: '$valid');
          expect(form.canInsert, isTrue, reason: '$valid');
        }
        for (final invalid in ['0', '101', '1000', '99999999999999999999999']) {
          final form = const InsertTableForm().withRowsText(invalid);
          expect(form.rows, isNull, reason: invalid);
          expect(form.rowsError, _rowsError, reason: invalid);
          expect(form.canInsert, isFalse, reason: invalid);
          expect(form.columnsError, isNull, reason: invalid);
        }
      },
    );

    test('an empty field is invalid with no error until it loses focus', () {
      final columns = const InsertTableForm().withColumnsText('');
      expect(columns.columnsText, '');
      expect(columns.columns, isNull);
      expect(columns.columnsError, isNull);
      expect(columns.canInsert, isFalse);
      expect(columns.blurColumns().columnsError, _columnsError);
      expect(columns.blurColumns().canInsert, isFalse);
      expect(
        columns.blurRows().columnsError,
        isNull,
        reason: 'Rows lost focus',
      );

      final rows = const InsertTableForm().withRowsText('');
      expect(rows.rows, isNull);
      expect(rows.rowsError, isNull);
      expect(rows.canInsert, isFalse);
      expect(rows.blurRows().rowsError, _rowsError);
      expect(
        rows.blurColumns().rowsError,
        isNull,
        reason: 'Columns lost focus',
      );
    });

    test('a valid field that loses focus shows no error and typing a value clears the error', () {
      const form = InsertTableForm();
      expect(form.blurColumns().columnsError, isNull);
      expect(form.blurRows().rowsError, isNull);
      expect(form.blurColumns().canInsert, isTrue);
      final fixed = form.withColumnsText('').blurColumns().withColumnsText('4');
      expect(fixed.columnsError, isNull);
      expect(fixed.columns, 4);
      expect(fixed.canInsert, isTrue);
    });

    test('Insert is enabled only when every field is valid', () {
      const form = InsertTableForm();
      expect(form.withColumnsText('5').withRowsText('7').canInsert, isTrue);
      expect(form.withColumnsText('21').withRowsText('7').canInsert, isFalse);
      expect(form.withColumnsText('5').withRowsText('101').canInsert, isFalse);
      expect(form.withColumnsText('0').withRowsText('0').canInsert, isFalse);
      expect(form.withHeadersText('a, b').withRowsText('').canInsert, isFalse);
      expect(form.withHeadersText('a, b').withRowsText('4').canInsert, isTrue);
    });

    test('the steppers move by one and are disabled at the range ends', () {
      const form = InsertTableForm();
      expect(form.canDecrementColumns, isTrue);
      expect(form.canIncrementColumns, isTrue);
      expect(form.canDecrementRows, isTrue);
      expect(form.canIncrementRows, isTrue);
      expect(form.stepColumns(1).columnsText, '4');
      expect(form.stepColumns(-1).columnsText, '2');
      expect(form.stepRows(1).rowsText, '3');
      expect(form.stepRows(-1).rowsText, '1');

      final low = form.withColumnsText('1').withRowsText('1');
      expect(low.canDecrementColumns, isFalse);
      expect(low.canIncrementColumns, isTrue);
      expect(low.canDecrementRows, isFalse);
      expect(low.canIncrementRows, isTrue);
      final high = form.withColumnsText('20').withRowsText('100');
      expect(high.canDecrementColumns, isTrue);
      expect(high.canIncrementColumns, isFalse);
      expect(high.canDecrementRows, isTrue);
      expect(high.canIncrementRows, isFalse);
      expect(form.stepColumns(1).stepColumns(1).columns, 5);
    });
  });

  group('stepper guards (AC4, Q1)', () {
    test('steppers stay disabled and do nothing while a field is empty or out of range', () {
      const form = InsertTableForm();
      for (final text in ['', '0', '21', '999']) {
        final c = form.withColumnsText(text);
        expect(c.canDecrementColumns, isFalse, reason: 'columns "$text"');
        expect(c.canIncrementColumns, isFalse, reason: 'columns "$text"');
        expect(c.stepColumns(1).columnsText, c.columnsText, reason: text);
        expect(c.stepColumns(-1).columnsText, c.columnsText, reason: text);
        expect(c.canIncrementRows, isTrue, reason: 'rows unaffected');
      }
      for (final text in ['', '0', '101', '5000']) {
        final r = form.withRowsText(text);
        expect(r.canDecrementRows, isFalse, reason: 'rows "$text"');
        expect(r.canIncrementRows, isFalse, reason: 'rows "$text"');
        expect(r.stepRows(1).rowsText, r.rowsText, reason: text);
        expect(r.stepRows(-1).rowsText, r.rowsText, reason: text);
        expect(r.canIncrementColumns, isTrue, reason: 'columns unaffected');
      }
    });

    test('stepping past a range end or on a locked field changes nothing', () {
      const form = InsertTableForm();
      expect(form.withColumnsText('20').stepColumns(1).columnsText, '20');
      expect(form.withColumnsText('1').stepColumns(-1).columnsText, '1');
      expect(form.withRowsText('100').stepRows(1).rowsText, '100');
      expect(form.withRowsText('1').stepRows(-1).rowsText, '1');
      expect(form.withColumnsText('19').stepColumns(1).columnsText, '20');
      expect(form.withColumnsText('2').stepColumns(-1).columnsText, '1');
      expect(form.withRowsText('99').stepRows(1).rowsText, '100');
      expect(form.withRowsText('2').stepRows(-1).rowsText, '1');
      final locked = form.withHeadersText('a, b, c');
      expect(locked.stepColumns(1).columnsText, '3');
      expect(locked.stepColumns(-1).columnsText, '3');
      expect(locked.stepColumns(1).headersText, 'a, b, c');
      final typed = form.withColumnsText('7').withHeadersText('a, b');
      expect(typed.stepColumns(1).withHeadersText('').columnsText, '7');
    });
  });

  group('Columns locked by Headers (AC5, R3, R16, L18)', () {
    test('header names set Columns to their count and lock it with the Set by Headers hint', () {
      final form = const InsertTableForm().withHeadersText(
        'Title, Author, Status, Year',
      );
      expect(form.headersText, 'Title, Author, Status, Year');
      expect(form.headerNames, ['Title', 'Author', 'Status', 'Year']);
      expect(form.columnsLocked, isTrue);
      expect(form.columnsText, '4');
      expect(form.columns, 4);
      expect(form.columnsHint, 'Set by Headers');
      expect(form.columnsError, isNull);
      expect(form.canInsert, isTrue);
    });

    test('locked Columns disables both Columns steppers', () {
      final form = const InsertTableForm().withHeadersText('a, b, c');
      expect(form.canDecrementColumns, isFalse);
      expect(form.canIncrementColumns, isFalse);
      expect(form.canDecrementRows, isTrue);
      expect(form.canIncrementRows, isTrue);
    });

    test('blank items count toward the locked Columns', () {
      expect(const InsertTableForm().withHeadersText('a, , c').columns, 3);
      expect(const InsertTableForm().withHeadersText('a, b,').columns, 3);
      expect(const InsertTableForm().withHeadersText(',').columns, 2);
      expect(const InsertTableForm().withHeadersText(',').headerNames, [
        '',
        '',
      ]);
    });

    test('whitespace only Headers leaves Columns unlocked', () {
      final form = const InsertTableForm()
          .withColumnsText('6')
          .withHeadersText(' \t ');
      expect(form.columnsLocked, isFalse);
      expect(form.headerNames, isNull);
      expect(form.columnsText, '6');
      expect(form.columns, 6);
      expect(form.columnsHint, '1 to 20');
    });

    test(
      'more than 20 header items gives the Columns error and disables Insert',
      () {
        final form = const InsertTableForm().withHeadersText(_names(21));
        expect(form.columnsLocked, isTrue);
        expect(form.columnsText, '21');
        expect(form.columns, isNull);
        expect(form.columnsError, _columnsError);
        expect(form.canInsert, isFalse);
        final twenty = const InsertTableForm().withHeadersText(_names(20));
        expect(twenty.columns, 20);
        expect(twenty.columnsError, isNull);
        expect(twenty.canInsert, isTrue);
      },
    );

    test('clearing Headers restores the last typed Columns', () {
      final typed = const InsertTableForm().withColumnsText('5');
      final locked = typed.withHeadersText('a, b');
      expect(locked.columnsText, '2');
      final cleared = locked.withHeadersText('');
      expect(cleared.columnsLocked, isFalse);
      expect(cleared.columnsText, '5');
      expect(cleared.columns, 5);
      expect(cleared.columnsHint, '1 to 20');
      final overflow = typed.withHeadersText(_names(25)).withHeadersText('');
      expect(overflow.columnsText, '5');
      expect(overflow.columnsError, isNull);
      expect(overflow.canInsert, isTrue);
    });

    test(
      'header names make a blank typed Columns valid while they lock it',
      () {
        final form = const InsertTableForm()
            .withColumnsText('')
            .blurColumns()
            .withHeadersText('Only');
        expect(form.columns, 1);
        expect(form.columnsError, isNull);
        expect(form.canInsert, isTrue);
      },
    );
  });

  group('preview and caption (AC6, R15, R17, L22)', () {
    test('the default preview is 3 columns by 2 rows with blank names and the full caption', () {
      const form = InsertTableForm();
      final preview = form.preview;
      expect(preview, isNotNull);
      expect(preview!.columns, 3);
      expect(preview.rows, 2);
      expect(preview.moreColumns, isFalse);
      expect(preview.moreRows, isFalse);
      expect(preview.headers, ['', '', '']);
      expect(form.caption, '3 columns × 2 rows, plus a header row');
      expect(form.noPreviewText, isNull);
    });

    test('the preview is capped at 8 columns and 6 body rows with a trailing more flag beyond either', () {
      final cases = <(String, String, int, int, bool, bool)>[
        ('8', '6', 8, 6, false, false),
        ('9', '6', 8, 6, true, false),
        ('8', '7', 8, 6, false, true),
        ('20', '100', 8, 6, true, true),
        ('1', '1', 1, 1, false, false),
      ];
      for (final (columns, rows, wantColumns, wantRows, moreColumns, moreRows)
          in cases) {
        final preview = const InsertTableForm()
            .withColumnsText(columns)
            .withRowsText(rows)
            .preview;
        expect(preview, isNotNull, reason: '$columns x $rows');
        expect(preview!.columns, wantColumns, reason: '$columns x $rows');
        expect(preview.rows, wantRows, reason: '$columns x $rows');
        expect(preview.moreColumns, moreColumns, reason: '$columns x $rows');
        expect(preview.moreRows, moreRows, reason: '$columns x $rows');
        expect(preview.headers.length, wantColumns, reason: '$columns x $rows');
      }
    });

    test('the caption gives the full size with singular column and row', () {
      String? caption(String columns, String rows) => const InsertTableForm()
          .withColumnsText(columns)
          .withRowsText(rows)
          .caption;
      expect(caption('20', '100'), '20 columns × 100 rows, plus a header row');
      expect(caption('1', '1'), '1 column × 1 row, plus a header row');
      expect(caption('1', '2'), '1 column × 2 rows, plus a header row');
      expect(caption('2', '1'), '2 columns × 1 row, plus a header row');
    });

    test('header names fill the preview band up to the 8th', () {
      final three = const InsertTableForm().withHeadersText('Title, , Status');
      expect(three.preview, isNotNull);
      expect(three.preview!.headers, ['Title', '', 'Status']);
      expect(three.caption, '3 columns × 2 rows, plus a header row');
      final ten = const InsertTableForm().withHeadersText(_names(10));
      expect(ten.preview, isNotNull);
      expect(ten.preview!.headers, [for (var i = 0; i < 8; i++) 'h$i']);
      expect(ten.preview!.moreColumns, isTrue);
      expect(ten.caption, '10 columns × 2 rows, plus a header row');
    });

    test(
      'an invalid field shows the no preview text and no shape or caption',
      () {
        final columns = const InsertTableForm().withColumnsText('24');
        expect(columns.preview, isNull);
        expect(columns.caption, isNull);
        expect(columns.noPreviewText, 'No preview until Columns is 1 to 20');
        final rows = const InsertTableForm().withRowsText('101');
        expect(rows.preview, isNull);
        expect(rows.caption, isNull);
        expect(rows.noPreviewText, 'No preview until Rows is 1 to 100');
        final empty = const InsertTableForm().withRowsText('');
        expect(empty.preview, isNull);
        expect(empty.noPreviewText, 'No preview until Rows is 1 to 100');
        final names = const InsertTableForm().withHeadersText(_names(21));
        expect(names.preview, isNull);
        expect(names.noPreviewText, 'No preview until Columns is 1 to 20');
      },
    );

    test('Columns wins the no preview text when both fields are invalid', () {
      final form = const InsertTableForm()
          .withColumnsText('0')
          .withRowsText('500');
      expect(form.noPreviewText, 'No preview until Columns is 1 to 20');
      final empty = const InsertTableForm()
          .withColumnsText('')
          .withRowsText('');
      expect(empty.noPreviewText, 'No preview until Columns is 1 to 20');
    });
  });

  group('form insert plan (AC15, R7, R8)', () {
    test('the form plan is the table insert plan of its values and none while Insert is disabled', () {
      const body = 'One\nTwo';
      final form = const InsertTableForm()
          .withColumnsText('4')
          .withRowsText('3');
      final plan = form.plan(body: body, anchorLine: 0, daily: false);
      final want = planTableInsert(
        body: body,
        anchorLine: 0,
        daily: false,
        columns: 4,
        rows: 3,
      );
      expect(plan, isNotNull);
      expect(
        (plan!.start, plan.end, plan.replacement, plan.caret),
        (want.start, want.end, want.replacement, want.caret),
      );
      expect(plan.replacement, contains('|     |     |     |     |'));

      final named = const InsertTableForm()
          .withHeadersText('Name, Qty')
          .withRowsText('1');
      final namedPlan = named.plan(body: body, anchorLine: null, daily: false)!;
      final namedWant = planTableInsert(
        body: body,
        anchorLine: null,
        daily: false,
        columns: 2,
        rows: 1,
        headers: ['Name', 'Qty'],
      );
      expect(
        (
          namedPlan.start,
          namedPlan.end,
          namedPlan.replacement,
          namedPlan.caret,
        ),
        (
          namedWant.start,
          namedWant.end,
          namedWant.replacement,
          namedWant.caret,
        ),
      );
      expect(namedPlan.replacement, contains('| Name | Qty |'));

      expect(
        const InsertTableForm()
            .withColumnsText('21')
            .plan(body: body, anchorLine: 0, daily: false),
        isNull,
      );
    });
  });
}
