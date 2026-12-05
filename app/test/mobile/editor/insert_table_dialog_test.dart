// WI #333 (Spec #327 R1-R3, R7, R8, R16, R17, R24, R26, TD7; pack 333 M4-M6;
// rulings L16, L18, L22, #328 Q1): the mobile "Insert table" dialog the
// accessory bar's Table button opens, in the Mobile app's editor with the
// keyboard up (B4's rig, B5's accessory rig). It opens with no field
// focused, renders #328's InsertTableForm (defaults, hints, Headers lock,
// errors, preview and caption) and on Insert writes #328's planTableInsert
// edit into the editor field as one value change, at the selection captured
// at open (the current one after a refill), the caret in the first header
// cell (first body cell with names). Insert changes nothing when the note
// became read only or is no longer the open note; Cancel and a scrim tap
// change nothing; Return in Headers inserts only while Insert is enabled.
// Field texts are written with `|` for the caret and `«`/`»` around a
// selection.
import 'dart:async' show unawaited;
import 'dart:ui' show Tristate;

import 'package:flutter_test/flutter_test.dart';
import 'package:lucide_icons_flutter/lucide_icons.dart';
import 'package:material_ui/material_ui.dart';
import 'package:open_memex_app/src/db.dart' show Note;
import 'package:open_memex_app/src/editor/table_edits.dart'
    show planTableInsert, tableTargetAt;
import 'package:open_memex_app/src/mobile/editor/insert_table_dialog.dart';
import 'package:open_memex_app/src/mobile/editor/mobile_editor.dart';
import 'package:open_memex_app/src/mobile/note/note_actions.dart'
    show MobileAlert;
import 'package:open_memex_app/src/state/editor_controller.dart';
import 'package:open_memex_app/src/state/mobile/note_actions_state.dart'
    show mobileDeletedNotesProvider;
import 'package:open_memex_app/src/state/mobile/mobile_selection.dart'
    show MobileTab;
import 'package:open_memex_app/src/state/tabs_state.dart' show VirtualTodayTab;
import 'package:open_memex_app/src/theme/colors.dart';

import '../../support/font_fetch_hold.dart';
import '../../support/mobile_accessory_rig.dart';
import '../../support/mobile_editor_rig.dart';
import '../../support/mobile_pump.dart';
import '../../support/mobile_shell_rig.dart' show shown;

final _ios = TargetPlatformVariant.only(TargetPlatform.iOS);

const _help = 'Comma-separated. Fills the header row and sets Columns.';
const _columnsError = 'Enter a whole number from 1 to 20.';
const _rowsError = 'Enter a whole number from 1 to 100.';

/// [marked] without its markers, and its selection: `|` is a caret, `«`
/// the selection base and `»` its extent.
(String, TextSelection) _parse(String marked) {
  final caret = marked.indexOf('|');
  if (caret >= 0) {
    return (
      marked.replaceFirst('|', ''),
      TextSelection.collapsed(offset: caret),
    );
  }
  final base = marked.indexOf('«');
  final extent = marked.indexOf('»');
  expect(base, greaterThanOrEqualTo(0), reason: 'marked "$marked"');
  expect(extent, greaterThanOrEqualTo(0), reason: 'marked "$marked"');
  return (
    marked.replaceFirst('«', '').replaceFirst('»', ''),
    TextSelection(
      baseOffset: extent < base ? base - 1 : base,
      extentOffset: base < extent ? extent - 1 : extent,
    ),
  );
}

/// The Mobile app's Today editor with the keyboard up, its field holding
/// [marked] (typed, then the selection moved).
Future<EditorRig> _editorWith(WidgetTester tester, String marked) async {
  final rig = await pumpAccessoryEditor(tester);
  final (text, selection) = _parse(marked);
  // Typed as the keyboard does (the whole text), without wi262Type's `|`
  // caret marker: table text holds pipes.
  await tester.showKeyboard(wi262Editable());
  tester.testTextInput.updateEditingValue(
    TextEditingValue(text: text, selection: selection),
  );
  await settleMobile(tester);
  expect(wi262Controller(tester).text, text);
  expect(wi262Controller(tester).selection, selection);
  return rig;
}

Finder _dialog() => find.byKey(mobileInsertTableDialogKey);

/// The dialog's visible surface: the nearest Material around its title.
Finder _surface() => find
    .ancestor(
      of: find.descendant(of: _dialog(), matching: find.text('Insert table')),
      matching: find.byType(Material),
    )
    .first;

Finder _inDialog(Finder finder) =>
    find.descendant(of: _dialog(), matching: finder);

/// Taps the Table button and expects the dialog up.
Future<void> _open(WidgetTester tester) async {
  await wi333TapTable(tester);
  expect(_dialog(), findsOneWidget, reason: 'the dialog is up');
  expect(shown(_surface()), findsOneWidget, reason: 'its surface is shown');
}

/// Taps the dialog control [key] (shown) and lets it land.
Future<void> _tap(WidgetTester tester, Key key) async {
  final target = shown(find.byKey(key));
  expect(target, findsOneWidget, reason: '$key is shown');
  await tester.tap(target);
  await settleMobile(tester);
}

/// The text under [key], or null when [key] is not built.
String? _line(WidgetTester tester, Key key) {
  if (find.byKey(key).evaluate().isEmpty) return null;
  return wi262TextUnder(tester, find.byKey(key));
}

/// The style of the one RichText under [key] (or at it).
TextStyle _styleAt(WidgetTester tester, Key key) {
  final rich = find.descendant(
    of: find.byKey(key),
    matching: find.byType(RichText),
    matchRoot: true,
  );
  expect(rich, findsWidgets, reason: 'text under $key');
  final span = tester.widget<RichText>(rich.first).text;
  final style = span.style;
  if (style != null && style.color != null) return style;
  final child = (span as TextSpan).children!.first as TextSpan;
  return style == null ? child.style! : style.merge(child.style);
}

/// The drawn glyph of the stepper [key]: its Icon and the color it paints.
(IconData?, Color?, double?) _glyph(WidgetTester tester, Key key) {
  final icon = find.descendant(
    of: find.byKey(key),
    matching: find.byType(Icon),
  );
  expect(icon, findsOneWidget, reason: 'one icon in $key');
  final style = tester
      .widget<RichText>(
        find.descendant(of: icon, matching: find.byType(RichText)),
      )
      .text
      .style!;
  return (tester.widget<Icon>(icon).icon, style.color, style.fontSize);
}

/// Whether the control [key] reads as disabled to VoiceOver.
bool _disabled(WidgetTester tester, Key key) {
  final data = tester.getSemantics(find.byKey(key)).getSemanticsData();
  return data.flagsCollection.isEnabled == Tristate.isFalse;
}

/// Return on the soft keyboard in the dialog field [key] (focused).
Future<void> _return(WidgetTester tester, Key key) async {
  final field = wi333Field(tester, key);
  expect(field.focusNode.hasFocus, isTrue, reason: '$key holds the focus');
  await tester.testTextInput.receiveAction(
    field.textInputAction ?? TextInputAction.done,
  );
  await settleMobile(tester);
}

/// [text] after #328's insert plan at the line of [selection]'s end (the
/// field holds the person section: no footer), and the caret it puts.
(String, int) _planned(
  String text,
  TextSelection selection, {
  int columns = 3,
  int rows = 2,
  List<String>? headers,
}) {
  final end = selection.end;
  final anchor = '\n'.allMatches(text.substring(0, end)).length;
  final plan = planTableInsert(
    body: text,
    anchorLine: anchor,
    daily: false,
    columns: columns,
    rows: rows,
    headers: headers,
  );
  return (
    text.replaceRange(plan.start, plan.end, plan.replacement),
    plan.caret,
  );
}

void main() {
  holdFontFetches();
  wi298UseShippedFonts();

  group('AC5 the dialog at its defaults', () {
    testWidgets(
      'the dialog opens with no field focused and the keyboard down',
      (tester) async {
        await _editorWith(tester, 'Buy flour|\n');
        expect(wi262FieldFocused(tester), isTrue, reason: 'typing before');

        await _open(tester);

        for (final key in [
          mobileInsertTableColumnsKey,
          mobileInsertTableRowsKey,
          mobileInsertTableHeadersKey,
        ]) {
          expect(wi333Field(tester, key).focusNode.hasFocus, isFalse);
        }
        expect(wi333AnyFieldFocused(tester), isFalse, reason: 'keyboard down');
      },
      variant: _ios,
    );

    testWidgets('the dialog is a 280 wide surface4 alert titled Insert table', (
      tester,
    ) async {
      await _editorWith(tester, 'Buy flour|\n');
      await _open(tester);
      final surface = tester.getRect(_surface());
      expect(surface.width, closeTo(280, 0.5));
      expect(surface.center.dx, closeTo(195, 0.5), reason: 'centred');
      expect(tester.widget<Material>(_surface()).color, OmColors.surface4);
    }, variant: _ios);

    testWidgets(
      'the dialog shows Columns 3 and Rows 2 with the hints 1 to 20 and Plus a header row',
      (tester) async {
        await _editorWith(tester, 'Buy flour|\n');
        await _open(tester);
        expect(_inDialog(find.text('Columns')), findsOneWidget);
        expect(_inDialog(find.text('Rows')), findsOneWidget);
        expect(wi333TextOf(tester, mobileInsertTableColumnsKey), '3');
        expect(wi333TextOf(tester, mobileInsertTableRowsKey), '2');
        expect(_inDialog(find.text('1 to 20')), findsOneWidget);
        expect(_inDialog(find.text('Plus a header row')), findsOneWidget);
        expect(find.byKey(mobileInsertTableColumnsErrorKey), findsNothing);
        expect(find.byKey(mobileInsertTableRowsErrorKey), findsNothing);
        for (final key in [
          mobileInsertTableColumnsKey,
          mobileInsertTableRowsKey,
        ]) {
          expect(
            wi333Field(tester, key).keyboardType,
            TextInputType.number,
            reason: '$key takes the number pad',
          );
        }
      },
      variant: _ios,
    );

    testWidgets(
      'the Columns and Rows fields turn autocorrect and suggestions off',
      (tester) async {
        await _editorWith(tester, 'Buy flour|\n');
        await _open(tester);
        for (final key in [
          mobileInsertTableColumnsKey,
          mobileInsertTableRowsKey,
        ]) {
          final field = wi333Field(tester, key);
          expect(field.autocorrect, isFalse, reason: '$key autocorrect');
          expect(field.enableSuggestions, isFalse, reason: '$key suggestions');
        }
      },
      variant: _ios,
    );

    testWidgets(
      'the dialog shows Headers optional with its placeholder and help line',
      (tester) async {
        await _editorWith(tester, 'Buy flour|\n');
        await _open(tester);
        expect(
          wi262TextUnder(tester, _dialog()),
          contains('Headers · optional'),
        );
        expect(wi333TextOf(tester, mobileInsertTableHeadersKey), '');
        expect(_inDialog(find.text('Name, Date, Notes')), findsOneWidget);
        expect(_inDialog(find.text(_help)), findsOneWidget);
        expect(shown(find.byKey(mobileInsertTableCancelKey)), findsOneWidget);
        expect(shown(find.byKey(mobileInsertTableInsertKey)), findsOneWidget);
        expect(_disabled(tester, mobileInsertTableInsertKey), isFalse);
      },
      variant: _ios,
    );

    testWidgets(
      'the dialog shows the 248 by 67 preview grid and its caption at the defaults',
      (tester) async {
        await _editorWith(tester, 'Buy flour|\n');
        await _open(tester);
        expect(find.byKey(mobileInsertTableNoPreviewKey), findsNothing);
        expect(find.byKey(mobileInsertTablePreviewKey), findsOneWidget);
        final preview = tester.getRect(find.byKey(mobileInsertTablePreviewKey));
        expect(preview.width, closeTo(248, 0.5));
        expect(preview.height, closeTo(67, 1));
        expect(
          _line(tester, mobileInsertTableCaptionKey),
          '3 columns × 2 rows, plus a header row',
        );
        final caption = _styleAt(tester, mobileInsertTableCaptionKey);
        expect(caption.fontFamily, contains('JetBrainsMono'));
        expect(caption.fontSize, 11);
        expect(caption.color, OmColors.fg2);
        expect(
          _line(tester, mobileInsertTablePreviewKey),
          '',
          reason: 'an empty header band',
        );
      },
      variant: _ios,
    );

    testWidgets('each time the dialog opens it starts at the defaults', (
      tester,
    ) async {
      await _editorWith(tester, 'Buy flour|\n');
      await _open(tester);
      await wi333Fill(tester, mobileInsertTableRowsKey, '7');
      await wi333Fill(tester, mobileInsertTableHeadersKey, 'Name, Date');
      await _tap(tester, mobileInsertTableCancelKey);
      expect(_dialog(), findsNothing);

      await _open(tester);

      expect(wi333TextOf(tester, mobileInsertTableColumnsKey), '3');
      expect(wi333TextOf(tester, mobileInsertTableRowsKey), '2');
      expect(wi333TextOf(tester, mobileInsertTableHeadersKey), '');
      expect(
        _line(tester, mobileInsertTableCaptionKey),
        '3 columns × 2 rows, plus a header row',
      );
    }, variant: _ios);
  });

  group('AC6 Headers lock and invalid values', () {
    testWidgets(
      'Headers names lock Columns to their count with the hint Set by Headers',
      (tester) async {
        await _editorWith(tester, 'Buy flour|\n');
        await _open(tester);

        await wi333Fill(
          tester,
          mobileInsertTableHeadersKey,
          'Title, Author, Status, Owner',
        );

        expect(wi333TextOf(tester, mobileInsertTableColumnsKey), '4');
        expect(_inDialog(find.text('Set by Headers')), findsOneWidget);
        expect(_inDialog(find.text('1 to 20')), findsNothing);
        final columns = wi333Field(tester, mobileInsertTableColumnsKey);
        expect(columns.readOnly, isTrue, reason: 'not editable');
        expect(columns.style.color, OmColors.fg2, reason: 'locked value');
        for (final key in [
          mobileInsertTableColumnsMinusKey,
          mobileInsertTableColumnsPlusKey,
        ]) {
          expect(_disabled(tester, key), isTrue, reason: '$key disabled');
          expect(_glyph(tester, key).$2, OmColors.fg3, reason: '$key fg3');
        }
        await _tap(tester, mobileInsertTableColumnsPlusKey);
        expect(wi333TextOf(tester, mobileInsertTableColumnsKey), '4');
        expect(_disabled(tester, mobileInsertTableInsertKey), isFalse);
      },
      variant: _ios,
    );

    testWidgets(
      'Headers names fill the preview header band and the caption counts them',
      (tester) async {
        await _editorWith(tester, 'Buy flour|\n');
        await _open(tester);

        await wi333Fill(
          tester,
          mobileInsertTableHeadersKey,
          'Title, Author, Status',
        );

        expect(
          _line(tester, mobileInsertTablePreviewKey),
          'Title Author Status',
        );
        expect(
          _line(tester, mobileInsertTableCaptionKey),
          '3 columns × 2 rows, plus a header row',
        );
      },
      variant: _ios,
    );

    testWidgets(
      'past 8 columns and 6 rows the preview draws 8 names and an ellipsis',
      (tester) async {
        await _editorWith(tester, 'Buy flour|\n');
        await _open(tester);

        await wi333Fill(
          tester,
          mobileInsertTableHeadersKey,
          'a1, b2, c3, d4, e5, f6, g7, h8, i9, j10',
        );
        await wi333Fill(tester, mobileInsertTableRowsKey, '9');

        final band = _line(tester, mobileInsertTablePreviewKey)!;
        expect(band, startsWith('a1 b2 c3 d4 e5 f6 g7 h8'));
        expect(band, contains('…'));
        expect(band, isNot(contains('i9')));
        expect(band, isNot(contains('j10')));
        expect(
          _line(tester, mobileInsertTableCaptionKey),
          '10 columns × 9 rows, plus a header row',
        );
      },
      variant: _ios,
    );

    testWidgets('clearing Headers unlocks Columns at its last typed value', (
      tester,
    ) async {
      await _editorWith(tester, 'Buy flour|\n');
      await _open(tester);
      await wi333Fill(tester, mobileInsertTableColumnsKey, '5');
      await wi333Fill(tester, mobileInsertTableHeadersKey, 'Name, Date');
      expect(wi333TextOf(tester, mobileInsertTableColumnsKey), '2');

      await wi333Fill(tester, mobileInsertTableHeadersKey, '');

      expect(wi333TextOf(tester, mobileInsertTableColumnsKey), '5');
      expect(wi333Field(tester, mobileInsertTableColumnsKey).readOnly, isFalse);
      expect(_inDialog(find.text('1 to 20')), findsOneWidget);
      expect(_disabled(tester, mobileInsertTableColumnsPlusKey), isFalse);
    }, variant: _ios);

    testWidgets(
      'Columns out of range shows the range error disables Insert and shows the no preview text',
      (tester) async {
        final rig = await _editorWith(tester, 'Buy flour|\n');
        await _open(tester);

        await wi333Fill(tester, mobileInsertTableColumnsKey, '24');

        expect(_line(tester, mobileInsertTableColumnsErrorKey), _columnsError);
        final error = _styleAt(tester, mobileInsertTableColumnsErrorKey);
        expect(error.color, OmColors.danger);
        expect(error.fontSize, 13);
        expect(_inDialog(find.text('1 to 20')), findsNothing, reason: 'hint');
        expect(_disabled(tester, mobileInsertTableInsertKey), isTrue);
        expect(
          _line(tester, mobileInsertTableNoPreviewKey),
          'No preview until Columns is 1 to 20',
        );
        expect(find.byKey(mobileInsertTablePreviewKey), findsNothing);
        expect(find.byKey(mobileInsertTableCaptionKey), findsNothing);

        await _tap(tester, mobileInsertTableInsertKey);
        expect(_dialog(), findsOneWidget, reason: 'Insert does nothing');
        expect(wi262Field(tester, rig), 'Buy flour|\n');
      },
      variant: _ios,
    );

    testWidgets(
      'Rows out of range shows its error and the Rows no preview text',
      (tester) async {
        await _editorWith(tester, 'Buy flour|\n');
        await _open(tester);

        await wi333Fill(tester, mobileInsertTableRowsKey, '101');

        expect(_line(tester, mobileInsertTableRowsErrorKey), _rowsError);
        expect(
          _styleAt(tester, mobileInsertTableRowsErrorKey).color,
          OmColors.danger,
        );
        expect(_inDialog(find.text('Plus a header row')), findsNothing);
        expect(find.byKey(mobileInsertTableColumnsErrorKey), findsNothing);
        expect(_disabled(tester, mobileInsertTableInsertKey), isTrue);
        expect(
          _line(tester, mobileInsertTableNoPreviewKey),
          'No preview until Rows is 1 to 100',
        );
        expect(find.byKey(mobileInsertTableCaptionKey), findsNothing);
      },
      variant: _ios,
    );

    testWidgets('with both fields invalid the no preview text names Columns', (
      tester,
    ) async {
      await _editorWith(tester, 'Buy flour|\n');
      await _open(tester);

      await wi333Fill(tester, mobileInsertTableRowsKey, '0');
      await wi333Fill(tester, mobileInsertTableColumnsKey, '0');

      expect(_line(tester, mobileInsertTableColumnsErrorKey), _columnsError);
      expect(_line(tester, mobileInsertTableRowsErrorKey), _rowsError);
      expect(
        _line(tester, mobileInsertTableNoPreviewKey),
        'No preview until Columns is 1 to 20',
      );
    }, variant: _ios);

    testWidgets(
      'more than 20 Headers names show the Columns range error and disable Insert',
      (tester) async {
        await _editorWith(tester, 'Buy flour|\n');
        await _open(tester);

        await wi333Fill(
          tester,
          mobileInsertTableHeadersKey,
          [for (var i = 1; i <= 21; i++) 'c$i'].join(', '),
        );

        expect(wi333TextOf(tester, mobileInsertTableColumnsKey), '21');
        expect(_line(tester, mobileInsertTableColumnsErrorKey), _columnsError);
        expect(_disabled(tester, mobileInsertTableInsertKey), isTrue);
        expect(
          _line(tester, mobileInsertTableNoPreviewKey),
          'No preview until Columns is 1 to 20',
        );
      },
      variant: _ios,
    );

    testWidgets(
      'an empty Columns field shows its error only after it loses focus',
      (tester) async {
        await _editorWith(tester, 'Buy flour|\n');
        await _open(tester);

        await wi333Fill(tester, mobileInsertTableColumnsKey, '');

        expect(find.byKey(mobileInsertTableColumnsErrorKey), findsNothing);
        expect(_disabled(tester, mobileInsertTableInsertKey), isTrue);
        expect(
          _line(tester, mobileInsertTableNoPreviewKey),
          'No preview until Columns is 1 to 20',
        );

        await tester.tap(wi333Editable(mobileInsertTableRowsKey));
        await settleMobile(tester);

        expect(_line(tester, mobileInsertTableColumnsErrorKey), _columnsError);
      },
      variant: _ios,
    );

    testWidgets('the Columns and Rows fields drop typed non digits', (
      tester,
    ) async {
      await _editorWith(tester, 'Buy flour|\n');
      await _open(tester);

      await wi333Fill(tester, mobileInsertTableColumnsKey, '1x2');
      await wi333Fill(tester, mobileInsertTableRowsKey, '-4');

      expect(wi333TextOf(tester, mobileInsertTableColumnsKey), '12');
      expect(wi333TextOf(tester, mobileInsertTableRowsKey), '4');
      expect(
        _line(tester, mobileInsertTableCaptionKey),
        '12 columns × 4 rows, plus a header row',
      );
    }, variant: _ios);
  });

  group('AC10 steppers', () {
    testWidgets(
      'the stepper targets are at least 44 by 44 with their VoiceOver labels',
      (tester) async {
        final semantics = tester.ensureSemantics();
        await _editorWith(tester, 'Buy flour|\n');
        await _open(tester);
        for (final (key, label, icon) in [
          (
            mobileInsertTableColumnsMinusKey,
            'Fewer columns',
            LucideIcons.minus,
          ),
          (mobileInsertTableColumnsPlusKey, 'More columns', LucideIcons.plus),
          (mobileInsertTableRowsMinusKey, 'Fewer rows', LucideIcons.minus),
          (mobileInsertTableRowsPlusKey, 'More rows', LucideIcons.plus),
        ]) {
          expect(shown(find.byKey(key)), findsOneWidget, reason: label);
          final size = tester.getSize(find.byKey(key));
          expect(size.width, greaterThanOrEqualTo(44), reason: label);
          expect(size.height, greaterThanOrEqualTo(44), reason: label);
          final node = tester.getSemantics(find.byKey(key));
          expect(
            node,
            isSemantics(label: label, isButton: true, hasTapAction: true),
            reason: label,
          );
          expect(node.childrenCount, 0, reason: '$label is a leaf');
          final (drawn, color, glyphSize) = _glyph(tester, key);
          expect(drawn, icon, reason: label);
          expect(color, OmColors.accent, reason: '$label enabled');
          expect(glyphSize, 20, reason: label);
        }
        semantics.dispose();
      },
      variant: _ios,
    );

    testWidgets(
      'plus and minus step Columns and Rows and the caption follows',
      (tester) async {
        await _editorWith(tester, 'Buy flour|\n');
        await _open(tester);
        final before = tester.getSize(find.byKey(mobileInsertTablePreviewKey));

        await _tap(tester, mobileInsertTableColumnsPlusKey);
        expect(wi333TextOf(tester, mobileInsertTableColumnsKey), '4');
        await _tap(tester, mobileInsertTableRowsPlusKey);
        expect(wi333TextOf(tester, mobileInsertTableRowsKey), '3');
        expect(
          _line(tester, mobileInsertTableCaptionKey),
          '4 columns × 3 rows, plus a header row',
        );
        expect(
          tester.getSize(find.byKey(mobileInsertTablePreviewKey)).height,
          greaterThan(before.height),
          reason: 'one more body row drawn',
        );

        await _tap(tester, mobileInsertTableRowsMinusKey);
        await _tap(tester, mobileInsertTableRowsMinusKey);
        await _tap(tester, mobileInsertTableColumnsMinusKey);
        expect(
          _line(tester, mobileInsertTableCaptionKey),
          '3 columns × 1 row, plus a header row',
        );
      },
      variant: _ios,
    );

    testWidgets('each stepper is disabled at its limit', (tester) async {
      await _editorWith(tester, 'Buy flour|\n');
      await _open(tester);
      await wi333Fill(tester, mobileInsertTableColumnsKey, '1');
      await wi333Fill(tester, mobileInsertTableRowsKey, '1');
      for (final key in [
        mobileInsertTableColumnsMinusKey,
        mobileInsertTableRowsMinusKey,
      ]) {
        expect(_disabled(tester, key), isTrue, reason: '$key at 1');
        expect(_glyph(tester, key).$2, OmColors.fg3, reason: '$key fg3');
      }
      expect(_disabled(tester, mobileInsertTableColumnsPlusKey), isFalse);
      expect(_disabled(tester, mobileInsertTableRowsPlusKey), isFalse);
      await _tap(tester, mobileInsertTableColumnsMinusKey);
      expect(wi333TextOf(tester, mobileInsertTableColumnsKey), '1');
      expect(
        _line(tester, mobileInsertTableCaptionKey),
        '1 column × 1 row, plus a header row',
      );

      await wi333Fill(tester, mobileInsertTableColumnsKey, '20');
      await wi333Fill(tester, mobileInsertTableRowsKey, '100');
      expect(_disabled(tester, mobileInsertTableColumnsPlusKey), isTrue);
      expect(_disabled(tester, mobileInsertTableRowsPlusKey), isTrue);
      expect(_disabled(tester, mobileInsertTableColumnsMinusKey), isFalse);
      expect(_disabled(tester, mobileInsertTableRowsMinusKey), isFalse);
      await _tap(tester, mobileInsertTableRowsPlusKey);
      expect(wi333TextOf(tester, mobileInsertTableRowsKey), '100');
    }, variant: _ios);

    testWidgets(
      'while a field holds an invalid value both of its steppers are disabled',
      (tester) async {
        await _editorWith(tester, 'Buy flour|\n');
        await _open(tester);

        for (final value in ['0', '24', '']) {
          await wi333Fill(tester, mobileInsertTableColumnsKey, value);
          for (final key in [
            mobileInsertTableColumnsMinusKey,
            mobileInsertTableColumnsPlusKey,
          ]) {
            expect(_disabled(tester, key), isTrue, reason: '$key at "$value"');
          }
          await _tap(tester, mobileInsertTableColumnsPlusKey);
          expect(wi333TextOf(tester, mobileInsertTableColumnsKey), value);
        }
        await wi333Fill(tester, mobileInsertTableColumnsKey, '3');

        await wi333Fill(tester, mobileInsertTableRowsKey, '101');
        for (final key in [
          mobileInsertTableRowsMinusKey,
          mobileInsertTableRowsPlusKey,
        ]) {
          expect(_disabled(tester, key), isTrue, reason: '$key at 101');
        }
        await _tap(tester, mobileInsertTableRowsMinusKey);
        expect(wi333TextOf(tester, mobileInsertTableRowsKey), '101');
        expect(
          _disabled(tester, mobileInsertTableColumnsPlusKey),
          isFalse,
          reason: 'Columns is valid again',
        );
      },
      variant: _ios,
    );
  });

  group('AC7 Insert writes the table', () {
    testWidgets(
      'Insert writes the table after the caret line as one change and puts the caret in the first header cell',
      (tester) async {
        final rig = await _editorWith(
          tester,
          'Groceries\nBuy fl|our\nCall Sam\n',
        );
        await _open(tester);
        final field = wi262Controller(tester);
        final values = <TextEditingValue>[];
        // Distinct values only: the field may notify again, unchanged, as
        // the focus returns.
        var last = field.value;
        void listen() {
          if (field.value == last) return;
          last = field.value;
          values.add(last);
        }

        field.addListener(listen);
        await _tap(tester, mobileInsertTableInsertKey);
        field.removeListener(listen);

        expect(_dialog(), findsNothing);
        const table =
            '|     |     |     |\n'
            '| --- | --- | --- |\n'
            '|     |     |     |\n'
            '|     |     |     |\n';
        const inserted = 'Groceries\nBuy flour\n\n$table\nCall Sam\n';
        expect(field.text, inserted);
        expect(
          field.selection,
          const TextSelection.collapsed(
            offset: 'Groceries\nBuy flour\n\n| '.length,
          ),
          reason: 'the caret at the first header cell',
        );
        // Every notification of the field, text or selection: the table and
        // the caret land together, not as a text write then a caret write.
        expect(values, hasLength(1), reason: 'one controller value change');
        expect(values.single.text, inserted);
        expect(
          values.single.selection,
          const TextSelection.collapsed(
            offset: 'Groceries\nBuy flour\n\n| '.length,
          ),
          reason: 'the first value already holds the caret',
        );
        expect(rig.read(mobileEditorReadOnlyProvider(wi261TodayNote)), isFalse);
        expect(wi262FieldFocused(tester), isTrue, reason: 'focus is back');
      },
      variant: _ios,
    );

    testWidgets(
      'with Headers names Insert writes them and puts the caret in the first body cell',
      (tester) async {
        final rig = await _editorWith(tester, 'Groceries\nBuy fl|our\n');
        await _open(tester);
        await wi333Fill(tester, mobileInsertTableHeadersKey, 'Item, Qty');
        await wi333Fill(tester, mobileInsertTableRowsKey, '1');

        await _tap(tester, mobileInsertTableInsertKey);

        const typed = 'Groceries\nBuy flour\n';
        final (text, caret) = _planned(
          typed,
          const TextSelection.collapsed(offset: 16),
          rows: 1,
          headers: const ['Item', 'Qty'],
        );
        expect(text, contains('| Item | Qty |'), reason: 'the names');
        expect(
          wi262Field(tester, rig),
          wi262Mark(text, TextSelection.collapsed(offset: caret)),
        );
        expect(text.substring(caret - 2, caret), '| ', reason: 'a cell start');
        expect(
          text.substring(0, caret),
          contains('| Item | Qty |'),
          reason: 'past the header row',
        );
        expect(wi262FieldFocused(tester), isTrue, reason: 'focus is back');
      },
      variant: _ios,
    );

    for (final (name, marked) in [
      (
        'Insert on an empty line replaces that line with the table',
        'Groceries\n|\nCall Sam\n',
      ),
      (
        'Insert with words selected keeps them and goes after the line the selection ends on',
        'Gro«ceries\nBuy» flour\nCall Sam\n',
      ),
      (
        'Insert at the end of the person section puts the table last',
        'Groceries\nBuy flour|',
      ),
      (
        'Insert with the caret in a table puts the new table after that table',
        'Plan\n| a   | b   |\n| --- | --- |\n| 1«» | 2   |\nAfter\n',
      ),
    ]) {
      testWidgets(name, (tester) async {
        final rig = await _editorWith(tester, marked);
        final (typed, selection) = _parse(marked);
        if (selection.isCollapsed &&
            tableTargetAt(typed, selection.baseOffset) != null) {
          // In a table the Table button opens the Table action sheet
          // (Spec #327 R21, WI #334); its Insert table… opens the dialog.
          await wi334OpenSheet(tester);
          await wi334Tap(tester, wi334InsertTableKey);
          expect(_dialog(), findsOneWidget, reason: 'the dialog is up');
        } else {
          await _open(tester);
        }

        await _tap(tester, mobileInsertTableInsertKey);

        final (text, caret) = _planned(typed, selection);
        expect(
          wi262Field(tester, rig),
          wi262Mark(text, TextSelection.collapsed(offset: caret)),
        );
        expect(wi262FieldFocused(tester), isTrue, reason: 'focus is back');
      }, variant: _ios);
    }
  });

  group('AC8 capture at open', () {
    testWidgets(
      'with the note text unchanged Insert applies at the selection captured at open',
      (tester) async {
        final rig = await _editorWith(
          tester,
          'Groceries\nBuy fl|our\nCall Sam\n',
        );
        await _open(tester);
        // The field's selection moves while the dialog is up; its text does
        // not change.
        wi262Controller(tester).selection = const TextSelection.collapsed(
          offset: 0,
        );
        await settleMobile(tester);

        await _tap(tester, mobileInsertTableInsertKey);

        const typed = 'Groceries\nBuy flour\nCall Sam\n';
        final (text, caret) = _planned(
          typed,
          const TextSelection.collapsed(offset: 16),
        );
        expect(
          wi262Field(tester, rig),
          wi262Mark(text, TextSelection.collapsed(offset: caret)),
        );
      },
      variant: _ios,
    );

    testWidgets(
      'after a refill while the dialog is open Insert applies at the current selection',
      (tester) async {
        // The captured caret (offset 16) is on line 1 of the refill; the
        // current one (offset 3) is on line 0.
        final rig = await _editorWith(tester, 'Groceries\nBuy fl|our\n');
        await _open(tester);
        const refilled = 'Feed\nthe starter\nBuy flour\nCall Sam\n';
        wi262Controller(tester).value = const TextEditingValue(
          text: refilled,
          selection: TextSelection.collapsed(offset: 3),
        );
        await settleMobile(tester);

        await _tap(tester, mobileInsertTableInsertKey);

        final (text, caret) = _planned(
          refilled,
          const TextSelection.collapsed(offset: 3),
        );
        expect(
          text,
          startsWith('Feed\n\n| '),
          reason: 'the table follows line 0, not the captured line 1',
        );
        expect(
          wi262Field(tester, rig),
          wi262Mark(text, TextSelection.collapsed(offset: caret)),
        );
      },
      variant: _ios,
    );

    testWidgets(
      'when the note became read only while the dialog was open Insert closes it and changes nothing',
      (tester) async {
        final rig = await _editorWith(tester, 'Buy flour|\n');
        await rig.advance(tester, const Duration(seconds: 3));
        final saves = rig.patches(wi261TodayNote).length;
        await _open(tester);
        rig.read(mobileDeletedNotesProvider.notifier).state = {wi261TodayNote};
        await settleMobile(tester);
        expect(rig.read(mobileEditorReadOnlyProvider(wi261TodayNote)), isTrue);

        await _tap(tester, mobileInsertTableInsertKey);

        expect(_dialog(), findsNothing, reason: 'closed');
        expect(wi262Controller(tester).text, 'Buy flour\n');
        await rig.advance(tester, const Duration(seconds: 3));
        expect(rig.patches(wi261TodayNote), hasLength(saves), reason: 'none');
      },
      variant: _ios,
    );

    testWidgets(
      'when another note opened while the dialog was open Insert closes it and changes nothing',
      (tester) async {
        final rig = await _editorWith(tester, 'Buy flour|\n');
        await rig.advance(tester, const Duration(seconds: 3));
        final field = wi262Controller(tester);
        await _open(tester);
        rig
            .read(editorControllerProvider.notifier)
            .loadNote(
              Note(
                id: wi261TopicNote,
                title: wi261TopicTitle,
                contentMd: wi261TopicBody,
                frontmatter: '{"role":"topic"}',
                version: 1,
                createdAt: 1794000000000,
                updatedAt: 1795000000000,
                tags: const [],
              ),
            );
        await settleMobile(tester);

        await _tap(tester, mobileInsertTableInsertKey);

        expect(_dialog(), findsNothing, reason: 'closed');
        expect(field.text, 'Buy flour\n');
        await rig.advance(tester, const Duration(seconds: 3));
        for (final body in [
          ...rig.savedBodies(wi261TodayNote),
          ...rig.savedBodies(wi261TopicNote),
        ]) {
          expect(body, isNot(contains('| --- |')), reason: 'no table sent');
        }
      },
      variant: _ios,
    );
  });

  group('AC8 a virtual Today note that became its Daily note', () {
    /// The Mobile app's Today editor before today's Daily note exists (a
    /// virtual Today note), holding [marked], with the create served.
    Future<EditorRig> virtualToday(WidgetTester tester, String marked) async {
      final (text, selection) = _parse(marked);
      final rig = await pumpEditorApp(
        tester,
        todayNote: false,
        setup: (r) =>
            r.serveCreate(wi261CreatedNote, title: wi261Today, body: text),
        overrides: wi262Sources(),
      );
      await rig.keyboardUp(tester);
      await wi262Type(tester, rig, text);
      await wi262Select(tester, rig, selection);
      expect(
        VirtualTodayTab.dateOf(
          rig.read(editorControllerProvider.notifier).activeNoteId,
        ),
        wi261Today,
        reason: 'the editor holds the virtual Today note',
      );
      return rig;
    }

    testWidgets(
      'Insert still writes the table after Today became its Daily note while the dialog was open',
      (tester) async {
        final rig = await virtualToday(tester, 'Groceries\nBuy fl|our\n');
        await _open(tester);
        // The first edit's create lands while the dialog is open.
        await rig.advance(tester, const Duration(milliseconds: 500));
        await rig.advance(tester, const Duration(seconds: 3));
        expect(
          rig.read(editorControllerProvider.notifier).activeNoteId,
          wi261CreatedNote,
          reason: 'Today is the Daily note now',
        );

        await _tap(tester, mobileInsertTableInsertKey);

        final (text, caret) = _planned(
          'Groceries\nBuy flour\n',
          const TextSelection.collapsed(offset: 16),
        );
        expect(
          wi262Field(tester, rig),
          wi262Mark(text, TextSelection.collapsed(offset: caret)),
        );
      },
      variant: _ios,
    );

    testWidgets(
      'when another note opened while the dialog was open over a virtual Today note Insert closes it and changes nothing',
      (tester) async {
        final rig = await virtualToday(tester, 'Buy flour|\n');
        final field = wi262Controller(tester);
        final before = field.text;
        await _open(tester);
        unawaited(rig.selection.selectTab(MobileTab.topics));
        await settleMobile(tester);
        unawaited(rig.selection.openFromList(wi261TopicNote));
        await settleMobile(tester);
        expect(
          rig.read(editorControllerProvider.notifier).activeNoteId,
          wi261TopicNote,
          reason: 'the topic note is open',
        );

        await _tap(tester, mobileInsertTableInsertKey);

        expect(_dialog(), findsNothing, reason: 'closed');
        expect(field.text, before, reason: 'the old field is unchanged');
        await rig.advance(tester, const Duration(seconds: 3));
        for (final body in [
          ...rig.savedBodies(wi261CreatedNote),
          ...rig.savedBodies(wi261TopicNote),
        ]) {
          expect(body, isNot(contains('| --- |')), reason: 'no table sent');
        }
      },
      variant: _ios,
    );
  });

  group('AC9 Return Cancel and the scrim', () {
    testWidgets('Return in Headers inserts the table when Insert is enabled', (
      tester,
    ) async {
      final rig = await _editorWith(tester, 'Groceries\nBuy fl|our\n');
      await _open(tester);
      await wi333Fill(tester, mobileInsertTableHeadersKey, 'Item, Qty');

      await _return(tester, mobileInsertTableHeadersKey);

      expect(_dialog(), findsNothing, reason: 'closed');
      final (text, caret) = _planned(
        'Groceries\nBuy flour\n',
        const TextSelection.collapsed(offset: 16),
        headers: const ['Item', 'Qty'],
      );
      expect(
        wi262Field(tester, rig),
        wi262Mark(text, TextSelection.collapsed(offset: caret)),
      );
      expect(wi262FieldFocused(tester), isTrue, reason: 'focus is back');
    }, variant: _ios);

    testWidgets(
      'Return in Headers with Insert disabled only dismisses the keyboard',
      (tester) async {
        final rig = await _editorWith(tester, 'Buy flour|\n');
        await _open(tester);
        await wi333Fill(tester, mobileInsertTableRowsKey, '101');
        await wi333Fill(tester, mobileInsertTableHeadersKey, 'Item, Qty');
        expect(_disabled(tester, mobileInsertTableInsertKey), isTrue);

        await _return(tester, mobileInsertTableHeadersKey);

        expect(_dialog(), findsOneWidget, reason: 'still open');
        expect(
          wi333Field(tester, mobileInsertTableHeadersKey).focusNode.hasFocus,
          isFalse,
          reason: 'the keyboard went down',
        );
        expect(wi333AnyFieldFocused(tester), isFalse);
        expect(wi333TextOf(tester, mobileInsertTableHeadersKey), 'Item, Qty');
        expect(wi262Controller(tester).text, 'Buy flour\n');
        expect(wi262Field(tester, rig), 'Buy flour|\n');
      },
      variant: _ios,
    );

    for (final (name, dismiss)
        in <(String, Future<void> Function(WidgetTester))>[
          (
            'Cancel closes the dialog with the note text and selection unchanged and the focus back',
            (tester) async {
              await tester.tap(shown(find.byKey(mobileInsertTableCancelKey)));
            },
          ),
          (
            'a scrim tap closes the dialog with the note text and selection unchanged and the focus back',
            (tester) async {
              final dialog = tester.getRect(_surface());
              expect(dialog.left, greaterThan(8), reason: 'scrim beside it');
              await tester.tapAt(Offset(4, dialog.center.dy));
            },
          ),
        ]) {
      testWidgets(name, (tester) async {
        final rig = await _editorWith(tester, 'Buy «flour» today\n');
        await rig.advance(tester, const Duration(seconds: 3));
        final saves = rig.patches(wi261TodayNote).length;
        await _open(tester);
        await wi333Fill(tester, mobileInsertTableHeadersKey, 'Item, Qty');

        await dismiss(tester);
        await settleMobile(tester);

        expect(_dialog(), findsNothing, reason: 'closed');
        expect(wi262Field(tester, rig), 'Buy «flour» today\n');
        expect(wi262FieldFocused(tester), isTrue, reason: 'focus is back');
        await rig.advance(tester, const Duration(seconds: 3));
        expect(rig.patches(wi261TodayNote), hasLength(saves), reason: 'none');
      }, variant: _ios);
    }
  });

  group('AC5 AC6 AC9 verify pins', () {
    testWidgets(
      'a tall preview scrolls the body and keeps Cancel and Insert shown above the keyboard',
      (tester) async {
        await _editorWith(tester, 'Buy flour|\n');
        await _open(tester);
        await wi333Fill(
          tester,
          mobileInsertTableHeadersKey,
          'a1, b2, c3, d4, e5, f6, g7, h8, i9',
        );
        await wi333Fill(tester, mobileInsertTableRowsKey, '9');

        final scroller = _inDialog(find.byType(SingleChildScrollView)).first;
        final scrolls = tester.state<ScrollableState>(
          find
              .descendant(of: scroller, matching: find.byType(Scrollable))
              .first,
        );
        expect(
          scrolls.position.maxScrollExtent,
          greaterThan(0),
          reason: 'the body does not fit above the keyboard',
        );
        final area = tester.getRect(scroller);
        final screen = tester.view.physicalSize / tester.view.devicePixelRatio;
        for (final key in [
          mobileInsertTableCancelKey,
          mobileInsertTableInsertKey,
        ]) {
          expect(shown(find.byKey(key)), findsOneWidget, reason: '$key shown');
          final rect = tester.getRect(find.byKey(key));
          expect(
            rect.top,
            greaterThanOrEqualTo(area.bottom - 0.5),
            reason: '$key sits below the scrolling body, not in it',
          );
          expect(
            rect.bottom,
            lessThanOrEqualTo(screen.height - wi261KeyboardHeight + 0.5),
            reason: '$key is above the keyboard',
          );
        }
      },
      variant: _ios,
    );

    testWidgets(
      'past 8 columns and 6 rows the ellipsis column is 24 wide and the ellipsis row 20 high',
      (tester) async {
        await _editorWith(tester, 'Buy flour|\n');
        await _open(tester);
        await wi333Fill(
          tester,
          mobileInsertTableHeadersKey,
          'a1, b2, c3, d4, e5, f6, g7, h8, i9, j10',
        );
        await wi333Fill(tester, mobileInsertTableRowsKey, '9');

        final preview = tester.getRect(find.byKey(mobileInsertTablePreviewKey));
        expect(preview.width, closeTo(248, 0.5));
        // 1 border + 24 band + 6 rows x 20 + 5 rules + 1 rule + 20 ellipsis
        // row + 1 border.
        expect(preview.height, closeTo(172, 1), reason: '6 rows and a row');
        final ellipses = find.descendant(
          of: find.byKey(mobileInsertTablePreviewKey),
          matching: find.text('…'),
        );
        Size cell(Finder ellipsis) => tester.getSize(
          find.ancestor(of: ellipsis, matching: find.byType(SizedBox)).first,
        );
        final first = cell(ellipses.first);
        expect(first.width, closeTo(24, 0.5), reason: 'the ellipsis column');
        expect(first.height, closeTo(24, 0.5), reason: 'in the header band');
        final last = cell(ellipses.last);
        expect(last.width, closeTo(24, 0.5));
        expect(last.height, closeTo(20, 0.5), reason: 'the ellipsis row');
        expect(
          tester.getRect(ellipses.last).right,
          lessThan(preview.right),
          reason: 'inside the border',
        );
      },
      variant: _ios,
    );

    testWidgets(
      'the no preview box is 248 wide and 67 high so the dialog does not jump',
      (tester) async {
        await _editorWith(tester, 'Buy flour|\n');
        await _open(tester);
        final preview = tester.getSize(find.byKey(mobileInsertTablePreviewKey));

        await wi333Fill(tester, mobileInsertTableColumnsKey, '24');

        final box = tester.getSize(
          find
              .ancestor(
                of: find.byKey(mobileInsertTableNoPreviewKey),
                matching: find.byType(CustomPaint),
              )
              .first,
        );
        expect(box.width, closeTo(248, 0.5));
        expect(box.height, closeTo(67, 0.5));
        expect(box.height, closeTo(preview.height, 1), reason: 'same height');
      },
      variant: _ios,
    );

    testWidgets('the stepper targets are drawn 44 wide and 48 high', (
      tester,
    ) async {
      await _editorWith(tester, 'Buy flour|\n');
      await _open(tester);
      for (final key in [
        mobileInsertTableColumnsMinusKey,
        mobileInsertTableColumnsPlusKey,
        mobileInsertTableRowsMinusKey,
        mobileInsertTableRowsPlusKey,
      ]) {
        final size = tester.getSize(find.byKey(key));
        expect(size.width, closeTo(44, 0.5), reason: '$key');
        expect(size.height, closeTo(48, 0.5), reason: '$key');
      }
    }, variant: _ios);

    testWidgets(
      'an empty Rows field shows its error only after it loses focus',
      (tester) async {
        await _editorWith(tester, 'Buy flour|\n');
        await _open(tester);

        await wi333Fill(tester, mobileInsertTableRowsKey, '');

        expect(find.byKey(mobileInsertTableRowsErrorKey), findsNothing);
        expect(_disabled(tester, mobileInsertTableInsertKey), isTrue);
        expect(
          _line(tester, mobileInsertTableNoPreviewKey),
          'No preview until Rows is 1 to 100',
        );

        await tester.tap(wi333Editable(mobileInsertTableColumnsKey));
        await settleMobile(tester);

        expect(_line(tester, mobileInsertTableRowsErrorKey), _rowsError);
      },
      variant: _ios,
    );

    testWidgets('two activations of Insert in one frame insert one table', (
      tester,
    ) async {
      final rig = await _editorWith(tester, 'Groceries\nBuy flour|\n');
      await _open(tester);
      await wi333Fill(tester, mobileInsertTableHeadersKey, 'Item, Qty');
      // Two VoiceOver activations land before the dialog's route is gone.
      final insert = tester
          .widget<MobileAlert>(find.byType(MobileAlert))
          .actions
          .last
          .onTap!;

      insert();
      insert();
      await settleMobile(tester);

      expect(tester.takeException(), isNull);
      expect(find.byType(MobileEditor), findsOneWidget, reason: 'still here');
      final (text, caret) = _planned(
        'Groceries\nBuy flour\n',
        const TextSelection.collapsed(offset: 19),
        columns: 2,
        headers: const ['Item', 'Qty'],
      );
      expect(
        wi262Field(tester, rig),
        wi262Mark(text, TextSelection.collapsed(offset: caret)),
        reason: 'one table',
      );
    }, variant: _ios);
  });
}
