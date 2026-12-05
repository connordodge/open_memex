// WI #262 (B5): the keyboard accessory bar rig, on top of B4's
// `mobile_editor_rig.dart` and A0's `mobile_pump.dart` (neither is edited).
// It pumps the Mobile app's editor with the bar in B4's keyboard-row slot,
// note titles and tags served through `noteTitlesAsyncProvider` and
// `tagsAsyncProvider`, and the keyboard up; or the bar alone over a field.
// Field texts are written with `|` for the caret.
import 'dart:io';

import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:open_memex_app/src/db.dart';
import 'package:open_memex_app/src/db/tags_reads.dart';
import 'package:open_memex_app/src/editor/table_edits.dart'
    show TableAction, applyTableAction;
import 'package:open_memex_app/src/mobile/editor/accessory_bar.dart';
import 'package:open_memex_app/src/mobile/editor/mobile_editor.dart'
    show mobileAccessoryBarSlotProvider;
import 'package:open_memex_app/src/state/tags_state.dart';
import 'package:open_memex_app/src/state/vault_state.dart';
import 'package:open_memex_app/src/vault_access/vault_scoped.dart';

import 'mobile_editor_rig.dart';
import 'mobile_pump.dart';
import 'mobile_shell_rig.dart' show shown;

/// Pack 262 "Keys", in the bar's left-to-right order.
const wi262LinkKey = Key('mobile-accessory-link');
const wi262WebLinkKey = Key('mobile-accessory-web-link'); // #298
const wi262TagKey = Key('mobile-accessory-tag');
const wi262ChecklistKey = Key('mobile-accessory-checklist');
const wi262BulletKey = Key('mobile-accessory-bullet');
const wi262IndentKey = Key('mobile-accessory-indent');
const wi262OutdentKey = Key('mobile-accessory-outdent');
const wi262PhotoKey = Key('mobile-accessory-photo');
const wi262LinkPanelKey = Key('mobile-link-suggestions');
const wi262TagPanelKey = Key('mobile-tag-suggestions');

/// The Key of row [index] of the "LINK TO NOTE" panel.
Key wi262LinkRowKey(int index) => Key('mobile-link-suggestion-$index');

/// The bar's buttons left to right with their VoiceOver labels (pack 262;
/// Spec #296 Req 9 adds Web link second).
const wi262Buttons = <(Key, String)>[
  (wi262LinkKey, 'Link to note'),
  (wi262WebLinkKey, 'Web link'),
  (wi262TagKey, 'Tag'),
  (wi262ChecklistKey, 'Checklist'),
  (wi262BulletKey, 'Bullet list'),
  (wi262IndentKey, 'Indent'),
  (wi262OutdentKey, 'Outdent'),
  (wi262PhotoKey, 'Add photo'),
];

/// The ten note titles the rig serves, in provider order.
const wi262TitleNames = [
  'Garden plan',
  'Sourdough bake log',
  'Library books',
  'Sourdough starter',
  'Our soup pot',
  'Seed outline',
  'Errands list',
  'Bread',
  'Feeding schedule',
  'Tomato seedlings',
];

/// [wi262TitleNames] as the titles provider gives them.
List<NoteTitle> wi262Titles() => [
  for (final (i, t) in wi262TitleNames.indexed)
    NoteTitle(id: 'wi262-note-$i', title: t, updatedAt: 1795000000000 + i),
];

/// The tags the rig serves.
const wi262Tags = [
  TagRow(tag: 'errands', noteCount: 5, system: false),
  TagRow(tag: 'baking', noteCount: 3, system: false),
  TagRow(tag: 'garden', noteCount: 2, system: false),
];

/// Serves [titles] and [tags] for the current vault.
List<Override> wi262Sources({
  List<NoteTitle>? titles,
  List<TagRow> tags = wi262Tags,
}) {
  final served = titles ?? wi262Titles();
  return [
    noteTitlesAsyncProvider.overrideWith(
      (ref) async => VaultScoped(ref.watch(currentVaultProvider), served),
    ),
    tagsAsyncProvider.overrideWith(
      (ref) async => VaultScoped(ref.watch(currentVaultProvider), tags),
    ),
  ];
}

/// Pumps the Mobile app's Today editor (B4's rig) with the titles and tags
/// served and the keyboard up, the bar in B4's slot as the app wires it.
Future<EditorRig> pumpAccessoryEditor(
  WidgetTester tester, {
  double? textScale,
  List<Override> overrides = const [],
  bool keyboardUp = true,
  MobileSize size = MobileSize.iPhone,
}) async {
  final rig = await pumpEditorApp(
    tester,
    size: size,
    textScale: textScale,
    overrides: [...wi262Sources(), ...overrides],
  );
  if (keyboardUp) await rig.keyboardUp(tester);
  return rig;
}

/// [marked] without its `|`, and the caret it marks (the end when none).
(String, int) wi262Parse(String marked) {
  final caret = marked.indexOf('|');
  if (caret < 0) return (marked, marked.length);
  return (marked.replaceFirst('|', ''), caret);
}

/// [text] with a `|` at [selection]'s caret, or `«`/`»` around a range.
String wi262Mark(String text, TextSelection selection) {
  if (selection.isCollapsed) {
    return text.replaceRange(selection.baseOffset, selection.baseOffset, '|');
  }
  return text
      .replaceRange(selection.end, selection.end, '»')
      .replaceRange(selection.start, selection.start, '«');
}

/// Types [marked] into the editor field as the keyboard does (the whole
/// text, then the caret where `|` is), and lets the frame land.
Future<void> wi262Type(
  WidgetTester tester,
  EditorRig rig,
  String marked,
) async {
  final (text, caret) = wi262Parse(marked);
  await tester.showKeyboard(wi262Editable());
  tester.testTextInput.updateEditingValue(
    TextEditingValue(
      text: text,
      selection: TextSelection.collapsed(offset: caret),
    ),
  );
  await settleMobile(tester);
}

/// Moves the field's selection to [selection] without changing its text.
Future<void> wi262Select(
  WidgetTester tester,
  EditorRig rig,
  TextSelection selection,
) async {
  wi262Controller(tester).selection = selection;
  await settleMobile(tester);
}

/// The field's text with its selection marked.
String wi262Field(WidgetTester tester, EditorRig rig) =>
    wi262Mark(wi262Controller(tester).text, wi262Controller(tester).selection);

/// The editor field's EditableText, painted or covered: the suggestion
/// panels float over the field, so it need not be hit-testable.
Finder wi262Editable() => find.descendant(
  of: find.byKey(mobileEditorFieldKey),
  matching: find.byType(EditableText),
);

EditableText _wi262EditableWidget(WidgetTester tester) {
  expect(wi262Editable(), findsOneWidget, reason: 'one editor field');
  return tester.widget<EditableText>(wi262Editable());
}

/// The editor field's own controller.
TextEditingController wi262Controller(WidgetTester tester) =>
    _wi262EditableWidget(tester).controller;

/// Whether the editor field holds the keyboard focus.
bool wi262FieldFocused(WidgetTester tester) =>
    _wi262EditableWidget(tester).focusNode.hasFocus;

/// Taps the bar button [key] (shown and hit-testable) and lets it land.
Future<void> wi262Tap(WidgetTester tester, Key key) async {
  final button = shown(find.byKey(key));
  expect(button, findsOneWidget, reason: 'the bar button $key is shown');
  await tester.tap(button);
  await settleMobile(tester);
}

/// The text of every RichText under [finder] in tree order, icon glyphs
/// (one Private Use Area character) left out, joined by single spaces.
String wi262TextUnder(WidgetTester tester, Finder finder) {
  final out = <String>[];
  for (final rich in tester.widgetList<RichText>(
    find.descendant(of: finder, matching: find.byType(RichText)),
  )) {
    final text = rich.text.toPlainText();
    final glyph =
        text.runes.length == 1 &&
        text.runes.first >= 0xE000 &&
        text.runes.first <= 0xF8FF;
    if (!glyph) out.add(text);
  }
  return out.join(' ').replaceAll(RegExp(r'\s+'), ' ').trim();
}

/// The texts of the link panel's rows, top row first.
List<String> wi262LinkRows(WidgetTester tester) => [
  for (var i = 0; find.byKey(wi262LinkRowKey(i)).evaluate().isNotEmpty; i++)
    wi262TextUnder(tester, find.byKey(wi262LinkRowKey(i))),
];

/// The styled runs of the one RichText under [row] showing exactly [text].
List<StyledRun> wi262RunsOf(WidgetTester tester, Finder row, String text) {
  final rich = find.descendant(
    of: row,
    matching: find.byWidgetPredicate(
      (w) => w is RichText && w.text.toPlainText() == text,
    ),
  );
  expect(rich, findsOneWidget, reason: 'one text "$text" in the row');
  return styledRuns(tester.widget<RichText>(rich).text);
}

/// Pumps the bar alone at the bottom of a page over a field on
/// [controller], under the mobile pump with the titles and tags served. With
/// [barTop] the bar sits that far down the page instead, the field under it.
Future<MobileRig> pumpBareBar(
  WidgetTester tester, {
  required TextEditingController controller,
  required VoidCallback onAddPhoto,
  MobileSize size = MobileSize.iPhone,
  double? barTop,
  double textScale = 1.0,
}) {
  final field = Expanded(
    child: TextField(controller: controller, maxLines: null),
  );
  final bar = SingleChildScrollView(
    scrollDirection: Axis.horizontal,
    child: AccessoryBar(controller: controller, onAddPhoto: onAddPhoto),
  );
  return pumpMobileApp(
    tester,
    size: size,
    textScale: textScale == 1.0 ? null : textScale,
    overrides: wi262Sources(),
    child: MaterialApp(
      home: Scaffold(
        body: Column(
          children: barTop == null
              ? [field, bar]
              : [SizedBox(height: barTop), bar, field],
        ),
      ),
    ),
  );
}

/// google_fonts' file-name weight words, by weight (#298).
const _wi298Weights = {
  400: 'Regular',
  500: 'Medium',
  600: 'SemiBold',
  700: 'Bold',
};

/// Registers the bundled weights of [family] under the names google_fonts
/// gives its TextStyles (`<family>_regular`, `<family>_500`, ...).
Future<void> _wi298LoadFamily(String family) async {
  for (final MapEntry(key: weight, value: word) in _wi298Weights.entries) {
    final file = File('assets/google_fonts/$family-$word.ttf');
    if (!file.existsSync()) continue;
    final name = weight == 400 ? '${family}_regular' : '${family}_$weight';
    final loader = FontLoader(name)
      ..addFont(Future.value(ByteData.sublistView(file.readAsBytesSync())));
    await loader.load();
  }
}

/// WI #298: lays the file's text out in the shipped Inter Tight and
/// JetBrains Mono (as `widgets/version_label_fit_test.dart` does), so the
/// keyboard row's "Done" is its real 68.5 wide and the eight 39-wide bar
/// buttons fit beside it on a 390 phone (Spec #296 Req 10: 2 + 8 x 39 +
/// 68.5 = 382.5). The fallback test font draws every glyph a full em wide,
/// which makes "Done" 96 wide and puts Add photo under it. Call once at the
/// top of `main()`, after `holdFontFetches()`.
void wi298UseShippedFonts() {
  setUpAll(() async {
    await _wi298LoadFamily('InterTight');
    await _wi298LoadFamily('JetBrainsMono');
  });
}

// ---------------------------------------------------------------------------
// WI #333 (Spec #327 R21-R24, R26; pack 333): the Table button, the keyboard
// row's scroll affordances and nudge, and the mobile Insert table dialog.
// #334 builds on these (the in-table state and the action sheet).

/// The Table button (TD7), ninth, after Add photo.
const wi333TableKey = Key('mobile-accessory-table');

/// The bar's nine buttons left to right with their VoiceOver labels outside
/// a table (Spec #327 R21). [wi262Buttons] stays B5's eight.
const wi333Buttons = <(Key, String)>[
  ...wi262Buttons,
  (wi333TableKey, 'Insert table'),
];

/// How long the tests give the one-time nudge (Spec #327 R23) to play out
/// after an overflowing bar appears. Its timing is the implementer's choice
/// within this.
const wi333NudgeWindow = Duration(seconds: 3);

const _wi333Frame = Duration(milliseconds: 16);

/// Pumps frames over [wi333NudgeWindow], so any nudge has played out.
Future<void> wi333SettleNudge(WidgetTester tester) async {
  for (var t = Duration.zero; t < wi333NudgeWindow; t += _wi333Frame) {
    await tester.pump(_wi333Frame);
  }
}

/// The Scrollable that scrolls the bar sideways under "Done".
Finder wi333BarScrollable() => find
    .ancestor(of: find.byType(AccessoryBar), matching: find.byType(Scrollable))
    .first;

/// The bar's horizontal scroll position.
ScrollPosition wi333BarScroll(WidgetTester tester) =>
    tester.state<ScrollableState>(wi333BarScrollable()).position;

/// Brings the Table button into view (any nudge played out first) and taps
/// it, then lets it land.
Future<void> wi333TapTable(WidgetTester tester) async {
  await wi333SettleNudge(tester);
  expect(find.byKey(wi333TableKey), findsOneWidget, reason: 'Table button');
  await tester.ensureVisible(find.byKey(wi333TableKey));
  await tester.pump();
  await wi262Tap(tester, wi333TableKey);
}

/// The first [BoxDecoration] on [finder]'s widget or under it.
BoxDecoration? wi333Decoration(WidgetTester tester, Finder finder) {
  BoxDecoration? found;
  void visit(Element e) {
    if (found != null) return;
    final w = e.widget;
    final d = switch (w) {
      DecoratedBox(:final decoration) => decoration,
      Container(:final decoration) => decoration,
      _ => null,
    };
    if (d is BoxDecoration) {
      found = d;
      return;
    }
    e.visitChildren(visit);
  }

  visit(finder.evaluate().single);
  return found;
}

/// The keyboard row's accessory slot, gated: the bar is built only while
/// [gate] holds true (an empty slot otherwise), so a test controls when an
/// overflowing bar first appears.
Override wi333GatedBar(ValueNotifier<bool> gate) =>
    mobileAccessoryBarSlotProvider.overrideWithValue(
      (controller, onAddPhoto) => ValueListenableBuilder<bool>(
        valueListenable: gate,
        builder: (_, on, _) => on
            ? AccessoryBar(controller: controller, onAddPhoto: onAddPhoto)
            : const SizedBox.shrink(),
      ),
    );

/// The Mobile app's Today editor with the bar gated off ([wi333GatedBar])
/// until the keyboard went down: no bar has appeared yet on this install.
/// The gate is then open; show the bar with [wi333BarUp].
Future<EditorRig> wi333PumpBarless(
  WidgetTester tester, {
  MobileSize size = MobileSize.iPhone,
}) async {
  final gate = ValueNotifier(false);
  addTearDown(gate.dispose);
  final rig = await pumpAccessoryEditor(
    tester,
    size: size,
    overrides: [wi333GatedBar(gate)],
  );
  await rig.keyboardDown(tester);
  gate.value = true;
  await tester.pump();
  expect(find.byType(AccessoryBar), findsNothing, reason: 'no bar yet');
  return rig;
}

/// The iOS keyboard comes up (the bar appears) and every frame of
/// [wi333NudgeWindow] is pumped; returns the Table button's left edge at
/// each frame (none while it is not built).
Future<List<double>> wi333BarUp(WidgetTester tester) async {
  tester.view.viewInsets = const FakeViewPadding(bottom: wi261KeyboardHeight);
  final xs = <double>[];
  for (var t = Duration.zero; t < wi333NudgeWindow; t += _wi333Frame) {
    await tester.pump(_wi333Frame);
    final table = find.byKey(wi333TableKey);
    if (table.evaluate().isNotEmpty) xs.add(tester.getTopLeft(table).dx);
  }
  return xs;
}

/// The iOS keyboard goes down: the bar leaves.
Future<void> wi333BarDown(WidgetTester tester, EditorRig rig) async {
  await rig.keyboardDown(tester);
  expect(find.byType(AccessoryBar), findsNothing, reason: 'bar gone');
}

/// How many times the row left its rest position in [xs] (a nudge is one),
/// rest being where it ends.
int wi333Departures(List<double> xs) {
  var departures = 0;
  var away = false;
  for (final x in xs) {
    final now = (x - xs.last).abs() > 0.5;
    if (now && !away) departures++;
    away = now;
  }
  return departures;
}

/// The one EditableText under the dialog field [key].
Finder wi333Editable(Key key) => find.descendant(
  of: find.byKey(key),
  matching: find.byType(EditableText),
  matchRoot: true,
);

EditableText wi333Field(WidgetTester tester, Key key) {
  expect(wi333Editable(key), findsOneWidget, reason: 'one field $key');
  return tester.widget<EditableText>(wi333Editable(key));
}

/// The text the dialog field [key] shows.
String wi333TextOf(WidgetTester tester, Key key) =>
    wi333Field(tester, key).controller.text;

/// Types [text] into the dialog field [key] as the keyboard does (the
/// whole field), and lets it land.
Future<void> wi333Fill(WidgetTester tester, Key key, String text) async {
  await tester.enterText(wi333Editable(key), text);
  await settleMobile(tester);
}

/// Whether any EditableText in the app holds the focus.
bool wi333AnyFieldFocused(WidgetTester tester) => tester
    .widgetList<EditableText>(find.byType(EditableText))
    .any((e) => e.focusNode.hasFocus);

// ---------------------------------------------------------------------------
// WI #334 (Spec #327 R4, R5, R9, R21 inside a table, R25, R26, TD7; pack
// 334 M2, M7, M8): the Table button's in-table state and the Table action
// sheet. Field texts holding tables mark the caret with `‸` (a table's own
// `|` would read as wi262's caret).

/// The Table action sheet and its items (TD7).
const wi334SheetKey = Key('mobile-table-sheet');
const wi334AddRowAboveKey = Key('mobile-table-action-add-row-above');
const wi334AddRowBelowKey = Key('mobile-table-action-add-row-below');
const wi334DeleteRowKey = Key('mobile-table-action-delete-row');
const wi334AddColumnLeftKey = Key('mobile-table-action-add-column-left');
const wi334AddColumnRightKey = Key('mobile-table-action-add-column-right');
const wi334DeleteColumnKey = Key('mobile-table-action-delete-column');
const wi334AlignLeftKey = Key('mobile-table-action-align-left');
const wi334AlignCenterKey = Key('mobile-table-action-align-center');
const wi334AlignRightKey = Key('mobile-table-action-align-right');
const wi334InsertTableKey = Key('mobile-table-action-insert-table');
const wi334CancelKey = Key('mobile-table-action-cancel');

/// The sheet's table actions top to bottom, then the Align segments left
/// to right: each item's Key, its label (Spec #327 R25, pack 334) and the
/// #328 action it applies.
const wi334Actions = <(Key, String, TableAction)>[
  (wi334AddRowAboveKey, 'Add Row Above', TableAction.addRowAbove),
  (wi334AddRowBelowKey, 'Add Row Below', TableAction.addRowBelow),
  (wi334DeleteRowKey, 'Delete Row', TableAction.deleteRow),
  (wi334AddColumnLeftKey, 'Add Column Left', TableAction.addColumnLeft),
  (wi334AddColumnRightKey, 'Add Column Right', TableAction.addColumnRight),
  (wi334DeleteColumnKey, 'Delete Column', TableAction.deleteColumn),
  (wi334AlignLeftKey, 'Left', TableAction.alignLeft),
  (wi334AlignCenterKey, 'Center', TableAction.alignCenter),
  (wi334AlignRightKey, 'Right', TableAction.alignRight),
];

/// The caret marker of #334's field texts.
const wi334Caret = '‸';

/// [marked] without its `‸`, and the caret it marks (the end when none).
(String, int) wi334Parse(String marked) {
  final caret = marked.indexOf(wi334Caret);
  if (caret < 0) return (marked, marked.length);
  return (marked.replaceFirst(wi334Caret, ''), caret);
}

/// [text] with a `‸` at [selection]'s caret, or `«`/`»` around a range.
String wi334Mark(String text, TextSelection selection) {
  if (selection.isCollapsed) {
    return text.replaceRange(
      selection.baseOffset,
      selection.baseOffset,
      wi334Caret,
    );
  }
  return text
      .replaceRange(selection.end, selection.end, '»')
      .replaceRange(selection.start, selection.start, '«');
}

/// The editor field's text with its selection marked (`‸` for a caret).
String wi334Field(WidgetTester tester) =>
    wi334Mark(wi262Controller(tester).text, wi262Controller(tester).selection);

/// Types [marked] into the editor field as the keyboard does (the whole
/// text, then the caret where `‸` is), and lets the frame land.
Future<void> wi334Type(WidgetTester tester, String marked) async {
  final (text, caret) = wi334Parse(marked);
  await tester.showKeyboard(wi262Editable());
  tester.testTextInput.updateEditingValue(
    TextEditingValue(
      text: text,
      selection: TextSelection.collapsed(offset: caret),
    ),
  );
  await settleMobile(tester);
  expect(wi262Controller(tester).text, text, reason: 'typed');
  expect(
    wi262Controller(tester).selection,
    TextSelection.collapsed(offset: caret),
    reason: 'the caret where it was typed',
  );
}

/// The Mobile app's Today editor with the keyboard up (B5's rig), its field
/// holding [marked].
Future<EditorRig> wi334EditorWith(
  WidgetTester tester,
  String marked, {
  MobileSize size = MobileSize.iPhone,
}) async {
  final rig = await pumpAccessoryEditor(tester, size: size);
  await wi334Type(tester, marked);
  return rig;
}

/// Taps the Table button and expects the Table action sheet up. Then, as
/// iOS does when the field gives up the focus to the sheet, the keyboard
/// goes down (the bottom inset is 0), unless [keyboardDrops] is false; the
/// keyboard row, and the bar in it, leave the tree.
Future<void> wi334OpenSheet(
  WidgetTester tester, {
  bool keyboardDrops = true,
}) async {
  await wi333TapTable(tester);
  expect(find.byKey(wi334SheetKey), findsOneWidget, reason: 'the sheet is up');
  if (keyboardDrops) await wi334KeyboardDrops(tester);
}

/// The iOS keyboard goes down under the sheet: the bottom inset is 0 (the
/// field already gave up the focus).
Future<void> wi334KeyboardDrops(WidgetTester tester) async {
  tester.view.viewInsets = FakeViewPadding.zero;
  await settleMobile(tester);
}

/// Taps the sheet item [key] (shown) and lets it land.
Future<void> wi334Tap(WidgetTester tester, Key key) async {
  final target = shown(find.byKey(key));
  expect(target, findsOneWidget, reason: '$key is shown');
  await tester.tap(target);
  await settleMobile(tester);
}

/// [marked] (a caret `‸` in a table) after #328's [action] at that caret,
/// marked with the caret #328 places; null when #328 makes no edit.
String? wi334Applied(String marked, TableAction action) {
  final (text, caret) = wi334Parse(marked);
  final edit = applyTableAction(text, target: caret, action: action);
  if (edit == null) return null;
  return wi334Mark(
    text.replaceRange(edit.start, edit.end, edit.replacement),
    TextSelection.collapsed(offset: edit.caret),
  );
}

/// Starts recording every distinct value [controller] takes; the returned
/// function stops recording and returns them in order.
List<TextEditingValue> Function() wi334RecordValues(
  TextEditingController controller,
) {
  final values = <TextEditingValue>[];
  var last = controller.value;
  void listen() {
    // Distinct values only: the field may notify again, unchanged, as the
    // focus returns.
    if (controller.value == last) return;
    last = controller.value;
    values.add(last);
  }

  controller.addListener(listen);
  return () {
    controller.removeListener(listen);
    return values;
  };
}
