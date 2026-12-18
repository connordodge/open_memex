// WI #374 (C4, Spec #349 R24, R36, R43, R44, R46-R49, R58, R63, R64, R66,
// R67, R89; design pack design/348-mind-maps/packs/374.md): helpers for the
// phone node and map ⋯ menus, Move…, the VoiceOver custom actions and the
// undo snackbar, on top of #372's frozen `mobile_map_pump.dart`.
//
// - [wi374Animation]: the pump's instant reflow with a real 5 s snackbar
//   (`MindMapAnimationConfig.instant` makes the snackbar Duration.zero).
// - [wi374Routes]: wraps the pump's stateful note routes with
//   `DELETE /notes/{id}` (the map menu's Delete…) and a `POST /notes`
//   that refuses a title another note has (`title_conflict`, 409) or a
//   title [Wi374Routes.rejectTitle] names (the server's title error).
// - Menu, row, snackbar and semantics readers by the WI's Keys.
//
// The default map is boards D1/P2's "Trip to Lisbon" (index keys in
// `mobile_map_pump.dart`). Invented note text only.
import 'dart:convert';
import 'dart:ui' show Tristate;

import 'package:flutter/rendering.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:open_memex_app/src/state/hosted_connection_state.dart';
import 'package:open_memex_app/src/state/mind_map_animation_config.dart';

import 'fake_vault_server.dart';
import 'mobile_map_pump.dart';
import 'mobile_pump.dart' show mobileVaultName;

/// Instant reflow, the shipped 5 s snackbar (R49).
const wi374Animation = MindMapAnimationConfig(
  reflowDuration: Duration.zero,
  snackbarDuration: Duration(seconds: 5),
);

/// The node menu's Key and its rows' Keys, in board P3's order.
const wi374NodeMenu = 'mobile-map-node-menu';
const wi374NodeRows = [
  'mobile-map-node-move',
  'mobile-map-node-task',
  'mobile-map-node-link',
  'mobile-map-node-turn',
  'mobile-map-node-undo',
  'mobile-map-node-redo',
  'mobile-map-node-delete',
];

/// The Move… rows' Keys, in board P3b's order.
const wi374MoveRows = [
  'mobile-map-move-up',
  'mobile-map-move-down',
  'mobile-map-move-indent',
  'mobile-map-move-outdent',
  'mobile-map-move-side',
];

/// The map menu's Key and its rows' Keys, in board P8's order.
const wi374MapMenu = 'mobile-map-menu';
const wi374MapRows = [
  'mobile-map-menu-undo',
  'mobile-map-menu-redo',
  'mobile-map-menu-find',
  'mobile-map-menu-text',
  'mobile-map-menu-fit',
  'mobile-map-menu-centre',
  'mobile-map-menu-png',
  'mobile-map-menu-pdf',
  'mobile-map-menu-delete',
];

const wi374Snackbar = 'mobile-map-snackbar';
const wi374SnackbarUndo = 'mobile-map-snackbar-undo';

/// The routes [wi374Routes] adds over the pump's.
class Wi374Routes {
  Wi374Routes(this.rig);

  final MobileMapRig rig;

  /// A `POST /notes` with this title answers the server's title error
  /// (400 `invalid_title`, [rejectMessage]).
  String? rejectTitle;
  String rejectMessage = 'title must not start with a hash';

  /// The decoded bodies of every `POST /notes`, refused ones included.
  List<Map<String, Object?>> get posts => [
    for (final r in rig.requests)
      if (r.method == 'POST' && r.url.path == mobileMapPath('/notes'))
        jsonDecode(r.body) as Map<String, Object?>,
  ];

  /// Every `DELETE /notes/<noteId>`.
  List<http.Request> deletes([String noteId = mobileMapId]) => [
    for (final r in rig.requests)
      if (r.method == 'DELETE' && r.url.path == mobileMapPath('/notes/$noteId'))
        r,
  ];

  Future<http.Response>? handle(http.Request r) {
    final notes = rig.notes;
    if (r.method == 'POST' && r.url.path == mobileMapPath('/notes')) {
      final body = jsonDecode(r.body) as Map<String, Object?>;
      final title = (body['title'] as String?) ?? '';
      if (title == rejectTitle) {
        return Future.value(
          fakeJsonResponse(r, 400, {
            'error': {'code': 'invalid_title', 'message': rejectMessage},
          }),
        );
      }
      final taken = notes.notes.values.where(
        (n) => n.title.toLowerCase() == title.toLowerCase(),
      );
      if (title.isNotEmpty && taken.isNotEmpty) {
        return Future.value(
          fakeJsonResponse(r, 409, {
            'error': {
              'code': 'title_conflict',
              'message':
                  'add failed: title conflicts with existing note '
                  '${taken.first.id}: ${taken.first.title}',
            },
          }),
        );
      }
    }
    final prefix = mobileMapPath('/notes/');
    if (r.method == 'DELETE' && r.url.path.startsWith(prefix)) {
      final id = Uri.decodeComponent(r.url.path.substring(prefix.length));
      final note = notes.notes[id];
      if (note != null) {
        notes.notes.remove(id);
        notes.revision++;
        return Future.value(
          fakeJsonResponse(r, 200, {
            'vault_id': mobileVaultName,
            'note_id': id,
            'deleted': true,
          }),
        );
      }
    }
    return notes.handle(r);
  }
}

/// Installs [Wi374Routes] over [rig]'s server (after [pumpMobileMap]).
Wi374Routes wi374Routes(MobileMapRig rig) {
  final routes = Wi374Routes(rig);
  rig.server.onRequest = routes.handle;
  return routes;
}

/// The server stops answering and the app knows it (writes blocked:
/// `Needs a connection to nas`).
Future<void> wi374GoOffline(MobileMapRig rig) async {
  rig.server.failure = FakeServerFailure.refused;
  rig.container
          .read(hostedConnectionStatusProvider(fakeServerId).notifier)
          .state =
      HostedConnectionStatus.unreachable;
  await rig.settle();
}

/// Selects node [path] and opens its node menu from the sheet's `⋯`.
///
/// A tap on the already selected node starts editing since #373, so a node
/// that is selected with its sheet showing is not tapped again.
Future<void> wi374OpenNodeMenu(MobileMapRig rig, String path) async {
  final want = path == 'c'
      ? const <int>[]
      : [for (final s in path.split('.')) int.parse(s)];
  final have = rig.ms().selection;
  final selected =
      have != null &&
      have.length == want.length &&
      [for (var i = 0; i < have.length; i++) have[i] == want[i]]
          .every((e) => e);
  if (!(selected && rig.sheet.evaluate().isNotEmpty)) {
    await rig.selectNode(path);
  }
  await wi374ReopenNodeMenu(rig);
}

/// Opens the selected node's menu from the sheet's `⋯` unless it shows.
Future<void> wi374ReopenNodeMenu(MobileMapRig rig) async {
  if (rig.byKey(wi374NodeMenu).evaluate().isEmpty) {
    await rig.tapKey('mobile-map-sheet-more');
  }
  expect(
    rig.byKey(wi374NodeMenu),
    findsOneWidget,
    reason: 'the sheet ⋯ opens $wi374NodeMenu',
  );
}

/// Opens the map menu from the nav bar's `⋯` unless it shows.
Future<void> wi374OpenMapMenu(MobileMapRig rig) async {
  if (rig.byKey(wi374MapMenu).evaluate().isEmpty) {
    await rig.tapKey('mobile-map-more');
  }
  expect(
    rig.byKey(wi374MapMenu),
    findsOneWidget,
    reason: 'the nav bar ⋯ opens $wi374MapMenu',
  );
}

/// Opens node [path]'s Move… sheet.
Future<void> wi374OpenMove(MobileMapRig rig, String path) async {
  await wi374OpenNodeMenu(rig, path);
  await rig.tapKey('mobile-map-node-move');
  expect(
    rig.byKey('mobile-map-move-up'),
    findsOneWidget,
    reason: 'Move… shows its rows',
  );
}

/// Taps the widget with Key [key] whether or not it takes the tap (a
/// disabled row), then settles.
Future<void> wi374TapAnyway(WidgetTester tester, String key) async {
  final target = find.byKey(Key(key));
  expect(target, findsOneWidget, reason: '$key is shown');
  await tester.tap(target, warnIfMissed: false);
  await settleMobile(tester);
}

/// The texts drawn under the widget with Key [key], in tree order.
List<String> wi374Texts(MobileMapRig rig, String key) {
  final at = rig.byKey(key);
  expect(at, findsOneWidget, reason: '$key is shown');
  return rig.textsUnder(at);
}

/// The snackbar's texts, or empty when none shows.
List<String> wi374SnackbarTexts(MobileMapRig rig) {
  final at = rig.byKey(wi374Snackbar);
  if (at.evaluate().isEmpty) return const [];
  return rig.textsUnder(at);
}

/// The snackbar's message: its first text.
String? wi374SnackbarMessage(MobileMapRig rig) {
  final texts = wi374SnackbarTexts(rig);
  return texts.isEmpty ? null : texts.first;
}

/// The semantics data of the widget with Key [key] (needs
/// `tester.ensureSemantics()`).
SemanticsData wi374Data(WidgetTester tester, String key) =>
    tester.getSemantics(find.byKey(Key(key))).getSemanticsData();

/// Whether the semantics node of [key] is announced enabled.
bool wi374Enabled(WidgetTester tester, String key) =>
    wi374Data(tester, key).flagsCollection.isEnabled == Tristate.isTrue;

/// Fails unless the widget with Key [key] is one VoiceOver button whose
/// label starts with [label] and that has no child semantics nodes.
void wi374ExpectLeafButton(WidgetTester tester, String key, String label) {
  final node = tester.getSemantics(find.byKey(Key(key)));
  final data = node.getSemanticsData();
  expect(
    data.flagsCollection.isButton,
    isTrue,
    reason: '$key is announced as a button',
  );
  expect(data.label, startsWith(label), reason: '$key label');
  expect(node.childrenCount, 0, reason: '$key is a leaf (excludeSemantics)');
}

/// The labels of the custom semantics actions of node [path]'s box.
List<String> wi374CustomActions(WidgetTester tester, String path) {
  final data = tester.getSemantics(mapNode(path)).getSemanticsData();
  return [
    for (final id in data.customSemanticsActionIds ?? const <int>[])
      CustomSemanticsAction.getAction(id)!.label!,
  ];
}

/// Performs node [path]'s custom action whose label starts with [label]
/// through the semantics owner, as VoiceOver does.
void wi374PerformCustom(WidgetTester tester, String path, String label) {
  final node = tester.getSemantics(mapNode(path));
  final ids = node.getSemanticsData().customSemanticsActionIds ?? const <int>[];
  final matching = [
    for (final id in ids)
      if (CustomSemanticsAction.getAction(id)!.label!.startsWith(label)) id,
  ];
  expect(
    matching,
    hasLength(1),
    reason: 'node $path offers one custom action $label',
  );
  final id = ids.singleWhere(
    (id) => CustomSemanticsAction.getAction(id)!.label!.startsWith(label),
  );
  node.owner!.performAction(node.id, SemanticsAction.customAction, id);
}

/// Two semantics taps on [key]'s node in one frame, no pump between.
void wi374DoubleSemanticsTap(WidgetTester tester, String key) {
  final node = tester.getSemantics(find.byKey(Key(key)));
  node.owner!.performAction(node.id, SemanticsAction.tap);
  node.owner!.performAction(node.id, SemanticsAction.tap);
}

/// The vertical position of [key]'s rect.
double wi374Top(WidgetTester tester, String key) =>
    tester.getRect(find.byKey(Key(key))).top;
