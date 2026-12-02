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
import 'package:open_memex_app/src/mobile/editor/accessory_bar.dart';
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
