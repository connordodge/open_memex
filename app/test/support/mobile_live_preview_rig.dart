// WI #304 (Spec #299, ruling D11): the live-preview editor rig. Every
// live-preview widget test (#304, #305, #306, #307) pumps through it.
//
// Built over `pumpEditorApp` (mobile_editor_rig.dart): the Mobile app opens
// Today in the real MobileEditor with Today's person section set to the
// test's text, the note titles the test names served for wikilink
// resolution, and an EditorController that records every content change the
// editor reports (D17 echo guards). Geometry is read from the field's own
// RenderEditable (the pumped field, its strut and the theme's leading),
// never from bare TextPainter spans.
//
// Invented note text only.
import 'package:flutter/rendering.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:open_memex_app/src/mobile/editor/live_preview_controller.dart';
import 'package:open_memex_app/src/mobile/markdown/markdown_styles.dart';
import 'package:open_memex_app/src/state/editor_controller.dart';

import 'mobile_editor_rig.dart';
import 'mobile_pump.dart';

export 'mobile_editor_rig.dart';
export 'mobile_pump.dart' show MobileSize, settleMobile;

/// An EditorController that records the body of every `onContentChanged`
/// the editor reports.
class _Wi304RecordingEditor extends EditorController {
  _Wi304RecordingEditor(super.ref, this.changes);

  final List<String> changes;

  @override
  void onContentChanged(String value) {
    changes.add(value);
    super.onContentChanged(value);
  }
}

/// Today's stored body with person section [person] (no footer).
String livePreviewTodayBody(String person) => person;

/// The live-preview editor pumped on Today.
class LivePreviewRig {
  LivePreviewRig._(this.editor, this.contentChanges);

  /// The editor rig underneath (server routes, saves, keyboard).
  final EditorRig editor;

  /// The body of every content change the editor reported, in order.
  final List<String> contentChanges;

  Finder get field => editor.field;

  Finder get editable => find.descendant(
    of: editor.field,
    matching: find.byType(EditableText),
    matchRoot: true,
  );

  EditableText editableWidget(WidgetTester tester) =>
      tester.widget<EditableText>(editable);

  /// The field's controller, which must be the live-preview controller.
  LivePreviewController controller(WidgetTester tester) {
    final c = editableWidget(tester).controller;
    expect(
      c,
      isA<LivePreviewController>(),
      reason: 'the editor field uses LivePreviewController',
    );
    return c as LivePreviewController;
  }

  /// The field's RenderEditable (what the field lays out and paints).
  RenderEditable renderEditable(WidgetTester tester) =>
      tester.state<EditableTextState>(editable).renderEditable;

  /// The span the field draws now.
  InlineSpan drawnSpan(WidgetTester tester) => renderEditable(tester).text!;

  /// The drawn span's styled runs (ancestor styles merged in).
  List<StyledRun> drawnRuns(WidgetTester tester) =>
      styledRuns(drawnSpan(tester));

  /// The effective drawn style of the code unit at [offset].
  TextStyle drawnStyleAt(WidgetTester tester, int offset) =>
      styleAt(drawnRuns(tester), offset);

  /// The field's text.
  String text(WidgetTester tester) => editor.fieldText(tester);

  /// The read view's styles for the field's context.
  MobileMarkdownStyles styles(WidgetTester tester) =>
      MobileMarkdownStyles.of(tester.element(editable));

  /// The laid-out boxes of `[start, end)`.
  List<TextBox> boxes(WidgetTester tester, int start, int end) =>
      renderEditable(tester).getBoxesForSelection(
        TextSelection(baseOffset: start, extentOffset: end),
      );

  /// The drawn width of `[start, end)` (one line): the sum of its boxes'
  /// widths. About 0 for hidden markup.
  double widthOf(WidgetTester tester, int start, int end) {
    var width = 0.0;
    for (final b in boxes(tester, start, end)) {
      width += b.right - b.left;
    }
    return width;
  }

  /// The drawn width of the first [needle] at or after [from] in the text.
  double widthOfText(WidgetTester tester, String needle, {int from = 0}) {
    final at = text(tester).indexOf(needle, from);
    expect(at, isNonNegative, reason: '"$needle" is in the field');
    return widthOf(tester, at, at + needle.length);
  }

  /// The top of the glyph box of the code unit at [offset].
  double glyphTop(WidgetTester tester, int offset) {
    final b = boxes(tester, offset, offset + 1);
    expect(b, isNotEmpty, reason: 'the code unit at $offset is laid out');
    return b.first.top;
  }

  /// Every box of the whole text, in order.
  List<TextBox> allBoxes(WidgetTester tester) =>
      boxes(tester, 0, text(tester).length);

  /// The caret rect the field paints for its current selection.
  Rect caretRect(WidgetTester tester) {
    final r = renderEditable(tester);
    return r.getLocalRectForCaret(
      TextPosition(offset: editor.fieldSelection(tester).extentOffset),
    );
  }

  bool focused(WidgetTester tester) => editor.fieldFocused(tester);

  /// Takes the focus away from the field (as Done or a tap elsewhere does).
  Future<void> unfocus(WidgetTester tester) async {
    editableWidget(tester).focusNode.unfocus();
    await tester.pump();
    await tester.pump();
  }

  /// Gives the field the focus.
  Future<void> focus(WidgetTester tester) async {
    editableWidget(tester).focusNode.requestFocus();
    await tester.pump();
    await tester.pump();
  }

  /// Sets the field's selection, as a tap or a handle drag does.
  Future<void> select(WidgetTester tester, TextSelection selection) async {
    editableWidget(tester).controller.selection = selection;
    await tester.pump();
  }

  /// A collapsed caret at [offset].
  Future<void> caret(WidgetTester tester, int offset) =>
      select(tester, TextSelection.collapsed(offset: offset));

  /// The focused field with a collapsed caret at [offset].
  Future<void> focusAt(WidgetTester tester, int offset) async {
    await caret(tester, offset);
    if (!focused(tester)) await focus(tester);
    await caret(tester, offset);
  }

  /// Opens the platform text input on the field (keyboard up).
  Future<void> attachKeyboard(WidgetTester tester) async {
    await editor.keyboardUp(tester);
    await tester.showKeyboard(editable);
    await tester.pump();
  }

  /// Types [char] at [offset] as the platform does (one text update through
  /// the field's input formatters), the caret after it.
  Future<void> typeAt(WidgetTester tester, int offset, String char) async {
    final before = text(tester);
    tester.testTextInput.updateEditingValue(
      TextEditingValue(
        text: before.replaceRange(offset, offset, char),
        selection: TextSelection.collapsed(offset: offset + char.length),
      ),
    );
    await tester.pump();
  }
}

/// Serves the vault's note-titles list ([titles] is note id to title) for a
/// pump's setup: a wikilink resolves when its title is one of them.
void serveNoteTitles(Wi261Routes r, Map<String, String> titles) {
  final json = {
    'titles': [
      for (final e in titles.entries)
        {'id': e.key, 'title': e.value, 'updated_at': 1795000000000},
    ],
  };
  for (final limit in ['1000', '1073741824']) {
    r.server.route('GET', wi261Path('/titles?limit=$limit'), json: json);
  }
}

/// Pumps the Mobile app on Today with person section [person] in the
/// live-preview editor (focused, the caret at the end, as Today opens).
/// [titles] (note id to title) is the vault's note-titles list: a wikilink
/// resolves when its title is one of them. [overrides] come after the
/// rig's.
Future<LivePreviewRig> pumpLivePreview(
  WidgetTester tester, {
  required String person,
  Map<String, String> titles = const {},
  MobileSize size = MobileSize.iPhone,
  double? textScale,
  List<Override> overrides = const [],
}) async {
  final changes = <String>[];
  final rig = await pumpEditorApp(
    tester,
    size: size,
    textScale: textScale,
    setup: (r) {
      r.serveNote(
        wi261TodayNote,
        title: wi261Today,
        body: livePreviewTodayBody(person),
        role: 'daily',
      );
      serveNoteTitles(r, titles);
    },
    overrides: [
      editorControllerProvider.overrideWith(
        (ref) => _Wi304RecordingEditor(ref, changes),
      ),
      ...overrides,
    ],
  );
  await settleMobile(tester);
  final live = LivePreviewRig._(rig, changes);
  expect(live.text(tester), person, reason: 'Today shows the test text');
  changes.clear();
  return live;
}
