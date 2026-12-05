// WI #334 AC9 (Spec #327 Testing Strategy "Robot journeys", TD7): the
// mobile table journey, driven by Keys only. In the Mobile app's Today
// editor with the keyboard up: Table button -> Insert table dialog ->
// Insert -> Table button (now in the table) -> Table action sheet -> Add
// Column Right. The note ends with a four-column table, the caret in the
// new column's header cell, and the edit saved as typing is.
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';

import '../../support/font_fetch_hold.dart';
import '../../support/mobile_accessory_rig.dart';
import '../../support/mobile_editor_rig.dart';
import '../../support/mobile_pump.dart';
import '../../support/mobile_shell_rig.dart' show shown;

final _ios = TargetPlatformVariant.only(TargetPlatform.iOS);

/// The journey's Keys (TD7).
const _dialogKey = Key('mobile-insert-table-dialog');
const _dialogInsertKey = Key('mobile-insert-table-insert');

/// Drives the table journey through the app's Keys.
class _TableRobot {
  _TableRobot(this.tester, this.rig);

  final WidgetTester tester;
  final EditorRig rig;

  /// Types [marked] into the editor field, the caret at `‸`.
  Future<void> type(String marked) => wi334Type(tester, marked);

  /// Taps the keyboard bar's Table button.
  Future<void> tapTableButton() async {
    await wi333TapTable(tester);
  }

  /// Taps Insert in the Insert table dialog (its defaults: 3 columns, 2
  /// rows, no header names).
  Future<void> insertTable() async {
    expect(find.byKey(_dialogKey), findsOneWidget, reason: 'the dialog');
    await _tapKey(_dialogInsertKey);
    expect(find.byKey(_dialogKey), findsNothing, reason: 'dialog closed');
  }

  /// The iOS keyboard comes back up as the field takes the focus again.
  Future<void> keyboardUp() => rig.keyboardUp(tester);

  /// The keyboard goes down under the open sheet.
  Future<void> sheetIsUp() async {
    expect(find.byKey(wi334SheetKey), findsOneWidget, reason: 'the sheet');
    await wi334KeyboardDrops(tester);
  }

  /// Taps the sheet's Add Column Right.
  Future<void> addColumnRight() async {
    await _tapKey(wi334AddColumnRightKey);
    expect(find.byKey(wi334SheetKey), findsNothing, reason: 'sheet closed');
  }

  Future<void> _tapKey(Key key) async {
    final target = shown(find.byKey(key));
    expect(target, findsOneWidget, reason: '$key is shown');
    await tester.tap(target);
    await settleMobile(tester);
  }

  /// The field's text, the caret marked `‸`.
  String get field => wi334Field(tester);

  bool get fieldFocused => wi262FieldFocused(tester);
}

void main() {
  holdFontFetches();
  wi298UseShippedFonts();

  testWidgets(
    'mobile table journey Table button dialog Insert Table button sheet Add Column Right by Keys',
    (tester) async {
      final rig = await pumpAccessoryEditor(tester);
      final robot = _TableRobot(tester, rig);
      await robot.type('Groceries‸');

      await robot.tapTableButton();
      await robot.insertTable();

      expect(
        robot.field,
        'Groceries\n'
        '\n'
        '| ‸    |     |     |\n'
        '| --- | --- | --- |\n'
        '|     |     |     |\n'
        '|     |     |     |',
        reason: 'the table goes in, the caret in its first header cell',
      );
      expect(robot.fieldFocused, isTrue, reason: 'focus is back');
      await robot.keyboardUp();

      await robot.tapTableButton();
      await robot.sheetIsUp();
      await robot.addColumnRight();

      const done =
          'Groceries\n'
          '\n'
          '|     | ‸    |     |     |\n'
          '| --- | --- | --- | --- |\n'
          '|     |     |     |     |\n'
          '|     |     |     |     |';
      expect(robot.field, done, reason: 'a column right of the first');
      expect(robot.fieldFocused, isTrue, reason: 'focus is back');
      await rig.advance(tester, const Duration(seconds: 3));
      expect(
        rig.savedBodies(wi261TodayNote).last,
        contains(wi334Parse(done).$1),
        reason: 'saved as typing is',
      );
    },
    variant: _ios,
  );
}
