// WI #371 (C1, Spec #349 R60, R69, R76, TD8, TD14; pack 371 boards P1,
// P1b): the Maps tab rig, on top of B2's `mobile_lists_rig.dart` (and so of
// A0's `mobile_pump.dart`, which stays frozen). It pumps the lists shell
// (vault "notes" open on "nas", the FakeClock at 2026-11-30 09:00) and
// answers the Maps list's `GET /notes?limit=200&role=mind-map` with inline
// JSON (ruling D5: never re-blessed fixtures). The default maps are board
// P1's four, at the ages its meta lines read. Invented note text only.
import 'dart:convert';

import 'package:flutter/widgets.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:open_memex_app/src/mobile/lists/maps_list.dart';
import 'package:open_memex_app/src/mobile/lists/notes_list.dart'
    show MobileNewNote;
import 'package:open_memex_app/src/state/mobile/mobile_selection.dart';

import 'fake_vault_server.dart';
import 'mobile_lists_rig.dart';
import 'mobile_pump.dart';
import 'mobile_shell_rig.dart';

/// Board P1's maps (ids are invented 26-character ULID-likes).
const mapsLisbon = '01MC371MAP00000000000LISBN';
const mapsLaunch = '01MC371MAP00000000000LAUNC';
const mapsGarden = '01MC371MAP00000000000GARDN';
const mapsReading = '01MC371MAP00000000000READG';

/// Notes that are not maps, which an older server (one that ignores
/// `?role=`) answers the role list with.
const mapsTopicNote = '01MC371NTE00000000000TOPIC';
const mapsRolelessNote = '01MC371NTE00000000000NROLE';

/// Board P1's maps in the server's order (most recently edited first), with
/// their titles and ages against `listsNow` (Monday 2026-11-30 09:00):
/// `edited today`, `edited 2 days ago`, `edited last week`, `edited 3 weeks
/// ago`.
const mapsBoard = [
  (mapsLisbon, 'Trip to Lisbon', Duration(hours: 2)),
  (mapsLaunch, 'Q1 product launch', Duration(days: 2)),
  (mapsGarden, 'Garden plan', Duration(days: 9)),
  (mapsReading, 'Reading goals 2027', Duration(days: 21)),
];

/// The meta line each [mapsBoard] row reads, by id.
const mapsBoardMeta = {
  mapsLisbon: 'edited today',
  mapsLaunch: 'edited 2 days ago',
  mapsGarden: 'edited last week',
  mapsReading: 'edited 3 weeks ago',
};

/// The robot Keys (WI #371 body).
Key mapsRowKey(String id) => Key('mobile-maps-row-$id');
const mapsSortKey = Key('mobile-maps-sort');
const mapsEmptyKey = Key('mobile-maps-empty');
const mapsEmptyNewKey = Key('mobile-maps-empty-new');
const mapsNewKey = Key('mobile-maps-new');

/// The empty state's copy (P1b).
const mapsEmptyTitle = 'No mind maps yet';
const mapsEmptyBody =
    'A mind map is a note you shape as a map: one central idea, branches '
    'around it.';

/// The disabled hint (`mobileWritesBlockedProvider`, Req 44a).
const mapsOfflineHint = 'Needs a connection to nas';

/// The Maps list's request, path and query, under `listsApi`.
const mapsRoleListPath = '/notes?limit=200&role=mind-map';

/// One `GET /notes` row (D5): [role] is written as given; with [withRole]
/// false the row has no `role` key at all (an older server).
Map<String, Object?> mapsRow(
  String id,
  String title,
  DateTime updated, {
  String? role = 'mind-map',
  bool withRole = true,
}) => {
  'id': id,
  'title': title,
  'snippet': '',
  'version': 1,
  'updated_at': updated.millisecondsSinceEpoch,
  if (withRole) 'role': role,
};

/// Board P1's rows, timed against [now].
List<Map<String, Object?>> mapsBoardRows(DateTime now) => [
  for (final (id, title, age) in mapsBoard)
    mapsRow(id, title, now.subtract(age)),
];

/// Answers the Maps list's request with [rows].
void serveMaps(FakeVaultServer server, List<Map<String, Object?>> rows) =>
    server.route('GET', '$listsApi$mapsRoleListPath', json: {'notes': rows});

/// Answers the Maps list's request with a server error (the server answers,
/// so it stays reachable).
void serveMapsError(FakeVaultServer server) => server.route(
  'GET',
  '$listsApi$mapsRoleListPath',
  status: 500,
  body: jsonEncode({
    'error': {'code': 'internal', 'message': 'the list failed'},
  }),
);

/// Answers `GET /notes/<id>` for each of board P1's maps: a `mind-map`
/// note (its read view is a stand-in here; #372 draws Map view).
void serveMapNotes(FakeVaultServer server, DateTime now) {
  for (final (id, title, age) in mapsBoard) {
    server.route(
      'GET',
      '$listsApi/notes/$id',
      json: {
        'note_id': id,
        'title': title,
        'content_md': '- Central idea\n  - A branch\n',
        'frontmatter': {'role': 'mind-map'},
        'version': 1,
        'created_at': now
            .subtract(const Duration(days: 30))
            .millisecondsSinceEpoch,
        'updated_at': now.subtract(age).millisecondsSinceEpoch,
        'tags': <String>[],
      },
    );
  }
}

/// A pumped lists shell with the Maps list's answers.
class MapsRig extends ListsRig {
  MapsRig(ListsRig rig) : super(rig.mobile, rig.log);

  /// The Maps list's requests so far: `GET /notes` with `role=mind-map`.
  List<Uri> get mapReadUris => [
    for (final r in requests)
      if (r.method == 'GET' &&
          r.url.path == '$listsApi/notes' &&
          r.url.queryParameters['role'] == 'mind-map')
        r.url,
  ];

  int get mapReads => mapReadUris.length;

  /// Every `GET /notes` so far, with or without a role.
  int get notesReads => gets('/notes');
}

/// Pumps the lists shell at [size] with the clock at [now] (`listsNow` by
/// default) and the Maps list answering [maps] (board P1's rows by default;
/// [error] answers with a server error instead), then, with [open], taps
/// the Maps tab. [onNewMindMap] overrides the new-map slot
/// (`mobileNewMindMapSlotProvider`); [overrides] come after the rig's own.
/// With [offline] the server refuses every connection from before launch
/// (the offline cold launch).
Future<MapsRig> pumpMapsShell(
  WidgetTester tester, {
  MobileSize size = MobileSize.iPhone,
  DateTime? now,
  List<Map<String, Object?>>? maps,
  bool error = false,
  bool open = true,
  bool offline = false,
  double? textScale,
  MobileNewNote? onNewMindMap,
  List<Override> overrides = const [],
  List<ProviderObserver> observers = const [],
}) async {
  final at = now ?? listsNow;
  final lists = await pumpListsShell(
    tester,
    size: size,
    now: at,
    offline: offline,
    textScale: textScale,
    overrides: [
      if (onNewMindMap != null)
        mobileNewMindMapSlotProvider.overrideWithValue(onNewMindMap),
      ...overrides,
    ],
    observers: observers,
  );
  final rig = MapsRig(lists);
  if (error) {
    serveMapsError(rig.server);
  } else {
    serveMaps(rig.server, maps ?? mapsBoardRows(at));
  }
  serveMapNotes(rig.server, at);
  if (open) await rig.tapTab(tester, MobileTab.maps);
  return rig;
}

/// The shown Maps row of [id].
Finder mapsShownRow(String id) => shown(find.byKey(mapsRowKey(id)));

/// The ids among [ids] whose Maps rows are built (shown or not), top to
/// bottom.
List<String> mapsOrder(WidgetTester tester, Iterable<String> ids) {
  final rows = [
    for (final id in ids)
      if (find.byKey(mapsRowKey(id)).evaluate().isNotEmpty)
        (id, tester.getRect(find.byKey(mapsRowKey(id))).top),
  ]..sort((a, b) => a.$2.compareTo(b.$2));
  return [for (final (id, _) in rows) id];
}

/// The icons drawn under [finder], in tree order.
List<IconData?> mapsIconsUnder(WidgetTester tester, Finder finder) => [
  for (final icon in tester.widgetList<Icon>(
    find.descendant(of: finder, matching: find.byType(Icon)),
  ))
    icon.icon,
];
