// WI #360 (A6, Spec #349 R26-R32, D13, D14): keyboard, pointer and edit
// field helpers over A5's Map view pump (`mind_map_pump.dart`). #362 (A8)
// and C3 (#373) may use them for the same map.
//
// Seams (Keys) A6 adds besides D14's `mind-map-edit-field`:
// `mind-map-node-menu` (the right-click menu's popover), `mind-map-add-handle`
// (the "+" handle), `mind-map-key-hints` (the key-hint strip) and
// `mind-map-rename-error` (the refusal chip under the central node, D3-02).
// Keys are sent as hardware key events, the way a desktop keyboard reaches
// the map; text reaches the edit field through the text input, as typing
// and pasting do. Invented note text only.
import 'package:flutter/gestures.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:open_memex_app/src/mind_map/mind_map_document.dart';
import 'package:open_memex_app/src/state/mind_map_view_providers.dart';

import 'mind_map_pump.dart';

/// The modifiers of one key press.
class Wi360Mods {
  const Wi360Mods({
    this.meta = false,
    this.alt = false,
    this.shift = false,
    this.control = false,
  });

  final bool meta;
  final bool alt;
  final bool shift;
  final bool control;

  List<LogicalKeyboardKey> get keys => [
    if (meta) LogicalKeyboardKey.metaLeft,
    if (alt) LogicalKeyboardKey.altLeft,
    if (shift) LogicalKeyboardKey.shiftLeft,
    if (control) LogicalKeyboardKey.controlLeft,
  ];
}

const wi360None = Wi360Mods();
const wi360Meta = Wi360Mods(meta: true);
const wi360Alt = Wi360Mods(alt: true);
const wi360Shift = Wi360Mods(shift: true);
const wi360MetaShift = Wi360Mods(meta: true, shift: true);
const wi360MetaAlt = Wi360Mods(meta: true, alt: true);
const wi360MetaControl = Wi360Mods(meta: true, control: true);

extension Wi360Keys on MindMapHarness {
  // ------------------------------------------------------------ the seams

  Finder get editField => byKey('mind-map-edit-field');

  /// The edit field's EditableText.
  Finder get editText => find.descendant(
    of: editField,
    matching: find.byType(EditableText),
    matchRoot: true,
  );

  EditableText get _editable {
    expect(editText, findsOneWidget, reason: 'the edit field is shown');
    return tester.widget<EditableText>(editText);
  }

  /// The edit field's text.
  String get fieldText => _editable.controller.text;

  /// The edit field's caret / selection.
  TextSelection get fieldSelection => _editable.controller.selection;

  /// Whether the edit field holds keyboard focus.
  bool get fieldFocused => _editable.focusNode.hasFocus;

  Finder get nodeMenu => byKey('mind-map-node-menu');
  Finder get addHandle => byKey('mind-map-add-handle');
  Finder get keyHints => byKey('mind-map-key-hints');
  Finder get renameError => byKey('mind-map-rename-error');
  Finder get statusBar => byKey('mind-map-status-bar');

  // ------------------------------------------------------------ the model

  /// The node with index key [key] (`c` = central) in the map shown, or
  /// null.
  MindMapNode? nodeAt(String key) {
    final doc = ms.doc;
    if (key == 'c') return doc.central;
    for (final n in doc.nodes) {
      if (n.indexKey == key) return n;
    }
    return null;
  }

  /// The text of node [key]; fails when there is none.
  String textOf(String key) {
    final n = nodeAt(key);
    expect(n, isNotNull, reason: 'node $key exists');
    return n!.text;
  }

  /// The index key of the selection (`c` for the central node), or null.
  String? get selectedKey {
    final s = ms.selection;
    if (s == null) return null;
    return s.isEmpty ? 'c' : s.join('.');
  }

  /// The index key of the node being edited, or null.
  String? get editingKey {
    final e = ms.editing;
    if (e == null) return null;
    return e.path.isEmpty ? 'c' : e.path.join('.');
  }

  /// The editor's body (what the next save sends).
  String get body => editorState.contentMd;

  /// Every node besides the central one, in body order.
  int get nodeCount => ms.doc.nodes.length;

  /// The `update` calls the fake CLI received, in order.
  List<FakeCliCallView> get cliUpdates => [
    for (final c in cli.callsFor('update'))
      FakeCliCallView(c.args, c.stdinBody),
  ];

  // ------------------------------------------------------------- keyboard

  Future<void> _down(Wi360Mods mods) async {
    for (final k in mods.keys) {
      await tester.sendKeyDownEvent(k);
    }
  }

  Future<void> _up(Wi360Mods mods) async {
    for (final k in mods.keys.reversed) {
      await tester.sendKeyUpEvent(k);
    }
  }

  /// Presses [key] once with [mods] held, then pumps frames.
  Future<void> press(
    LogicalKeyboardKey key, [
    Wi360Mods mods = wi360None,
  ]) async {
    await _down(mods);
    await tester.sendKeyEvent(key);
    await _up(mods);
    await settle();
  }

  /// Holds [key] with [mods]: a KeyDownEvent, [repeats] KeyRepeatEvents (a
  /// frame after each), then the KeyUpEvent.
  Future<void> hold(
    LogicalKeyboardKey key, {
    Wi360Mods mods = wi360None,
    int repeats = 3,
  }) async {
    await _down(mods);
    await tester.sendKeyDownEvent(key);
    await settle(2);
    for (var i = 0; i < repeats; i++) {
      await tester.sendKeyRepeatEvent(key);
      await settle(2);
    }
    await tester.sendKeyUpEvent(key);
    await _up(mods);
    await settle();
  }

  /// Types [text] into the edit field (it replaces the field's text, as
  /// typing over a selection or pasting does).
  Future<void> type(String text) async {
    expect(editField, findsOneWidget, reason: 'the edit field is shown');
    await tester.enterText(editText, text);
    await settle();
  }

  // -------------------------------------------------------------- pointer

  /// Right-clicks node [key] (at [at], global; its centre by default).
  Future<void> rightClick(String key, {Offset? at}) async {
    await tester.tapAt(
      at ?? tester.getCenter(node(key)),
      buttons: kSecondaryButton,
      kind: PointerDeviceKind.mouse,
    );
    await settle();
  }

  /// A hovering mouse on its own device (9), so it never collides with the
  /// device 1 that [WidgetTester.tapAt] leaves tracked after a click.
  Future<TestGesture> hoverMouse(Offset at) async {
    final mouse = TestGesture(
      dispatcher: tester.sendEventToBinding,
      kind: PointerDeviceKind.mouse,
      pointer: 99,
      device: 9,
    );
    addTearDown(mouse.removePointer);
    await mouse.addPointer(location: at);
    await settle();
    return mouse;
  }

  /// Double-clicks node [key].
  Future<void> doubleClick(String key) async {
    final at = tester.getCenter(node(key));
    await tester.tapAt(at, kind: PointerDeviceKind.mouse);
    await tester.pump(const Duration(milliseconds: 40));
    await tester.tapAt(at, kind: PointerDeviceKind.mouse);
    await settle();
  }

  /// Selects node [key] with a click.
  Future<void> select(String key) => tapNode(key);

  /// Shows the map at 100% about the canvas centre.
  Future<void> actualSize() async {
    viewportApi.actualSize();
    await settle();
  }

  /// Pans the map so the global point [from] lands on [to].
  Future<void> panSoThat(Offset from, Offset to) async {
    final vp = viewport!;
    viewportApi.set(
      MindMapViewport(offset: vp.offset + (to - from), zoom: vp.zoom),
    );
    await settle();
  }
}

/// One `memex update` call: its flags and the body sent on stdin.
class FakeCliCallView {
  FakeCliCallView(this.args, this.body);

  final List<String> args;
  final String? body;

  String? flag(String name) {
    final i = args.indexOf('--$name');
    return i < 0 || i + 1 >= args.length ? null : args[i + 1];
  }

  bool has(String name) => args.contains('--$name');

  String? get title => flag('title');
}
