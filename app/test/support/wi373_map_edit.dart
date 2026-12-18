// WI #373 (C3, Spec #349): helpers for the phone node editing, accessory
// bar, central rename, New mind map and iPad key tests, on top of C2's
// frozen `mobile_map_pump.dart` (never edited here).
//
// Seams (Keys) the WI names: `mind-map-edit-field` (D14), the accessory bar
// keys `mobile-map-key-child|sibling|link|task|done`, the inline title chip
// `mobile-map-title-error`, the new-map hint `mobile-map-new-hint`, the
// Notes "+" menu `mobile-notes-new-menu` with `mobile-notes-new-note` and
// `mobile-notes-new-map`. Back on any phone screen is `mobile-nav-back`.
//
// [Wi373Server] wraps the pump's stateful note routes like the real server:
// a create or rename to a title another note has is the 409
// `title_conflict`, a title holding `|` is the 400 `invalid_argument` with
// the server's forbidden-character message, and [Wi373Server.holdPosts]
// keeps `POST /notes` unanswered until [Wi373Server.releasePosts].
// Invented note text only.
import 'dart:async';
import 'dart:convert';
import 'dart:ui' show Tristate;

import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:material_ui/material_ui.dart';
import 'package:open_memex_app/src/mind_map/mind_map_document.dart';
import 'package:open_memex_app/src/state/hosted_connection_state.dart';
import 'package:open_memex_app/src/state/mobile/mobile_selection.dart';
import 'package:open_memex_app/src/widgets/mind_map/mind_map_glyph.dart';

import 'fake_vault_server.dart';
import 'mobile_map_pump.dart';

/// The server's refusal of a title holding `|` (memex's title rules).
String wi373Forbidden(String title) =>
    'title invalid: title contains a forbidden character (|, ~, ], or '
    'newline): $title';

/// The inline duplicate-title text (L14).
String wi373Taken(String title) => 'A note called “$title” already exists';

/// The pump's other map's title in the New mind map tests, so `Trip to
/// Lisbon` is free to create.
const wi373OtherMapTitle = 'Porto weekend';

/// The stateful routes of [MobileMapServer] with the real server's title
/// refusals and a switchable hold on `POST /notes`.
class Wi373Server {
  Wi373Server(this.rig) {
    _inner = rig.notes.handle;
    rig.server.onRequest = _handle;
  }

  final MobileMapRig rig;
  late final Future<http.Response>? Function(http.Request) _inner;
  Completer<void>? _postGate;
  Completer<void>? _patchGate;

  /// Keeps every later `POST /notes` unanswered until [releasePosts].
  void holdPosts() => _postGate ??= Completer<void>();

  /// Answers the held `POST /notes`.
  void releasePosts() {
    _postGate?.complete();
    _postGate = null;
  }

  /// Keeps every later `PATCH /notes/<id>` unanswered until
  /// [releasePatches].
  void holdPatches() => _patchGate ??= Completer<void>();

  /// Answers the held `PATCH /notes/<id>`.
  void releasePatches() {
    _patchGate?.complete();
    _patchGate = null;
  }

  Future<http.Response>? _handle(http.Request r) {
    final path = r.url.path;
    final prefix = mobileMapPath('');
    if (!path.startsWith(prefix)) return _inner(r);
    final rest = path.substring(prefix.length);
    final segments = rest.split('/');
    final isPost = rest == '/notes' && r.method == 'POST';
    final isPatch =
        r.method == 'PATCH' && segments.length == 3 && segments[1] == 'notes';
    if (!isPost && !isPatch) return _inner(r);
    final body = jsonDecode(r.body) as Map<String, Object?>;
    final title = body['title'] as String?;
    final self = isPatch ? Uri.decodeComponent(segments[2]) : null;
    Future<http.Response>? answer() {
      if (title != null) {
        final other = rig.notes.notes.values
            .where((n) => n.id != self && n.title == title)
            .firstOrNull;
        if (other != null) {
          return Future.value(
            fakeJsonResponse(r, 409, {
              'error': {
                'code': 'title_conflict',
                'existing_id': other.id,
                'message':
                    'title conflicts with existing note ${other.id}: $title',
              },
            }),
          );
        }
        if (title.contains('|')) {
          return Future.value(
            fakeJsonResponse(r, 400, {
              'error': {
                'code': 'invalid_argument',
                'message': wi373Forbidden(title),
              },
            }),
          );
        }
      }
      return _inner(r);
    }

    final gate = _postGate;
    if (isPost && gate != null) {
      return gate.future.then((_) => answer()!);
    }
    final patchGate = _patchGate;
    if (isPatch && patchGate != null) {
      return patchGate.future.then((_) => answer()!);
    }
    return answer();
  }
}

/// Every key of the accessory bar, in the bar's order.
const wi373BarKeys = ['child', 'sibling', 'link', 'task', 'done'];

/// The Key of accessory bar key [name] (`child`, `sibling`, `link`, `task`,
/// `done`).
Key wi373BarKey(String name) => Key('mobile-map-key-$name');

extension Wi373Map on MobileMapRig {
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

  /// The edit field's text, caret and focus.
  String get fieldText => _editable.controller.text;
  TextSelection get fieldSelection => _editable.controller.selection;
  bool get fieldFocused => _editable.focusNode.hasFocus;

  /// Moves the edit field's caret to [offset].
  Future<void> caretAt(int offset) async {
    _editable.controller.selection = TextSelection.collapsed(offset: offset);
    await settle();
  }

  /// Whether the soft keyboard is up (the field's input connection shows).
  bool get keyboardUp => tester.testTextInput.isVisible;

  /// Accessory bar key [name].
  Finder barKey(String name) => find.byKey(wi373BarKey(name));

  Finder get titleError => byKey('mobile-map-title-error');
  Finder get newHint => byKey('mobile-map-new-hint');
  Finder get linkPanel => byKey('mobile-link-suggestions');
  Finder get writeError => byKey('mobile-write-error');

  /// Whether [text] is drawn under [under] (or anywhere).
  bool shows(String text, {Finder? under}) =>
      textsUnder(under ?? find.byType(MaterialApp)).contains(text);

  /// Whether the [icon] glyph (an Icon or a MindMapGlyph) is drawn under
  /// [under].
  bool hasGlyph(Finder under, IconData icon) => find
      .descendant(
        of: under,
        matching: find.byWidgetPredicate(
          (w) =>
              (w is Icon && w.icon == icon) ||
              (w is MindMapGlyph && w.icon == icon),
        ),
      )
      .evaluate()
      .isNotEmpty;

  // ------------------------------------------------------------ the model

  /// The node with index key [key] (`c` = central) in the map shown, or
  /// null.
  MindMapNode? nodeAt(String key, [String noteId = mobileMapId]) {
    final doc = ms(noteId).doc;
    if (key == 'c') return doc.central;
    for (final n in doc.nodes) {
      if (n.indexKey == key) return n;
    }
    return null;
  }

  /// The text of node [key]; fails when there is none.
  String textOf(String key, [String noteId = mobileMapId]) {
    final n = nodeAt(key, noteId);
    expect(n, isNotNull, reason: 'node $key exists');
    return n!.text;
  }

  /// Every node text of the map, in body order (the central node left out).
  List<String> nodeTexts([String noteId = mobileMapId]) => [
    for (final n in ms(noteId).doc.nodes) n.text,
  ];

  String? get selectedKey {
    final s = ms().selection;
    if (s == null) return null;
    return s.isEmpty ? 'c' : s.join('.');
  }

  String? editingKeyOf([String noteId = mobileMapId]) {
    final e = ms(noteId).editing;
    if (e == null) return null;
    return e.path.isEmpty ? 'c' : e.path.join('.');
  }

  String? get editingKey => editingKeyOf();

  /// The `POST /notes` bodies so far.
  List<Map<String, Object?>> get posts => [
    for (final r in requests)
      if (r.method == 'POST' && r.url.path == mobileMapPath('/notes'))
        jsonDecode(r.body) as Map<String, Object?>,
  ];

  /// The id of the stored note titled [title], or null.
  String? idOf(String title) => notes.notes.values
      .where((n) => n.title == title)
      .map((n) => n.id)
      .firstOrNull;

  // ------------------------------------------------------------ actions

  /// Selects node [path] at 100% and taps it again: its edit starts.
  Future<void> editNode(String path) async {
    await selectNode(path);
    expect(selectedKey, path);
    await tapMapNode(tester, path);
    expect(editField, findsOneWidget, reason: 'node $path is edited');
  }

  /// Types [text] into the edit field (it replaces the field's text, as
  /// typing over a selection or pasting does).
  Future<void> type(String text) async {
    expect(editField, findsOneWidget, reason: 'the edit field is shown');
    await tester.enterText(editText, text);
    await settle();
  }

  /// The soft keyboard's Return (its action key).
  Future<void> pressReturn() async {
    await tester.testTextInput.receiveAction(TextInputAction.done);
    await settle();
  }

  /// Taps accessory bar key [name].
  Future<void> tapBar(String name) => tapKey('mobile-map-key-$name');

  /// The enabled flag of accessory bar key [name]'s semantics node (needs
  /// `tester.ensureSemantics()`).
  Tristate barEnabled(String name) => semanticsEnabled(tester, barKey(name));

  /// Shows the soft keyboard's inset (the boards' 291 pt keyboard).
  void keyboardInset([double height = 291]) {
    tester.view.viewInsets = FakeViewPadding(bottom: height);
    addTearDown(tester.view.resetViewInsets);
  }

  /// The server stops answering and the app knows it (writes blocked).
  Future<void> goOffline() async {
    server.failure = FakeServerFailure.refused;
    container
            .read(hostedConnectionStatusProvider(fakeServerId).notifier)
            .state =
        HostedConnectionStatus.unreachable;
    await settle();
  }

  /// Shows tab [tab]'s root (its list).
  Future<void> showTab(MobileTab tab) async {
    unawaited(selection.selectTab(tab));
    await settle();
  }

  /// Opens the new-map screen from the Maps tab's "+".
  Future<void> newMapFromMaps() async {
    await showTab(MobileTab.maps);
    await tapKey('mobile-maps-new');
  }

  /// Opens the Notes "+" menu.
  Future<void> openNotesMenu() async {
    await showTab(MobileTab.notes);
    await tapKey('mobile-notes-new');
    expect(
      find.byKey(const Key('mobile-notes-new-menu')),
      findsOneWidget,
      reason: 'the Notes plus opens its menu',
    );
  }

  // ------------------------------------------------------------ keyboard

  /// Presses hardware key [key] once with [meta]/[alt] held.
  Future<void> press(
    LogicalKeyboardKey key, {
    bool meta = false,
    bool alt = false,
  }) async {
    if (meta) await tester.sendKeyDownEvent(LogicalKeyboardKey.metaLeft);
    if (alt) await tester.sendKeyDownEvent(LogicalKeyboardKey.altLeft);
    await tester.sendKeyEvent(key);
    if (alt) await tester.sendKeyUpEvent(LogicalKeyboardKey.altLeft);
    if (meta) await tester.sendKeyUpEvent(LogicalKeyboardKey.metaLeft);
    await settle();
  }
}
