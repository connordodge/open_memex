// WI #259 (B2): the lists and search rig, on top of A0's `mobile_pump.dart`
// and B1's `mobile_shell_rig.dart`. It pumps the Mobile app with the saved
// server "nas" and its vault open, a FakeClock at 2026-11-30 09:00 (or a
// given time), invented list fixtures served by the fake server's `route()`
// hook (daily notes, notes, Smart Folders, tags, tag notes, titles,
// canvases and search answers), and the note screen's read view and editor
// slots and the Today root filled with stand-ins (B3 and B4 fill them for
// real). The search slot and the four list roots are left to the real
// fillers, so every test here drives B2's widgets. Mobile tests of the
// lists and search add this rig, never edit mobile_pump.dart.
import 'dart:convert';

import 'package:flutter/rendering.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:open_memex_app/src/mobile/note/note_screen.dart';
import 'package:open_memex_app/src/mobile/shell/mobile_slots.dart';
import 'package:open_memex_app/src/state/editor_controller.dart';
import 'package:open_memex_app/src/widgets/atoms.dart';

import 'fake_clock.dart';
import 'fake_vault_server.dart';
import 'mobile_pump.dart';
import 'mobile_shell_rig.dart';

/// The rig's default "now": Monday 2026-11-30, 09:00 local.
final listsNow = DateTime(2026, 11, 30, 9);

/// Daily note ids, by date.
const listsDayToday = '01MB259DAY000000000000N30A';
const listsDay1129 = '01MB259DAY000000000000N29A';
const listsDay1128 = '01MB259DAY000000000000N28A';
const listsDay1127 = '01MB259DAY000000000000N27A';
const listsDay1031 = '01MB259DAY000000000000T31A';

/// Plain note ids.
const listsSourdough = '01MB259NTE00000000000SRDGH';
const listsBreadBaking = '01MB259NTE00000000000BREAD';
const listsRyeBread = '01MB259NTE000000000000RYEB';
const listsVaultGuide = '01MB259NTE00000000000GVDE0';
const listsAppleCider = '01MB259NTE00000000000APPLE';
const listsPickledBeets = '01MB259NTE00000000000BEETS';
const listsFigJam = '01MB259NTE000000000000FJAM';
const listsGardenPlan = '01MB259NTE00000000000GPLAN';
const listsSeedList = '01MB259NTE00000000000SEEDS';
const listsTomato = '01MB259NTE00000000000TMATO';
const listsBook1 = '01MB259NTE00000000000BK001';
const listsBook2 = '01MB259NTE00000000000BK002';
const listsBook3 = '01MB259NTE00000000000BK003';
const listsBook4 = '01MB259NTE00000000000BK004';

/// The canvas the titles source would list (search must not).
const listsCanvas = '01MB259CNV00000000000RYEFB';
const listsCanvasTitle = 'Rye field board';

/// Smart Folder ids.
const listsKitchen = 'f259-kitchen';
const listsBaking = 'f259-baking';
const listsPreserves = 'f259-preserves';
const listsGarden = 'f259-garden';
const listsBooks = 'f259-books';

/// Every fixture note's title, by id.
const listsTitles = {
  listsDayToday: '2026-11-30',
  listsDay1129: '2026-11-29',
  listsDay1128: '2026-11-28',
  listsDay1127: '2026-11-27',
  listsDay1031: '2026-10-31',
  listsSourdough: 'Sourdough starter',
  listsBreadBaking: 'Bread baking',
  listsRyeBread: 'Rye bread',
  listsVaultGuide: 'Vault Guide',
  listsAppleCider: 'apple cider vinegar',
  listsPickledBeets: 'Pickled beets',
  listsFigJam: 'Fig jam',
  listsGardenPlan: 'Garden plan',
  listsSeedList: 'Seed list',
  listsTomato: 'Tomato varieties',
  listsBook1: 'Lantern Harbour',
  listsBook2: 'The Quiet Orchard',
  listsBook3: 'Salt and Cedar',
  listsBook4: 'Northern Weather',
};

/// The Days fixture: date, note id, preview and review state label, in no
/// particular order (the server answers newest first; the list must not
/// rely on it).
const listsDays = [
  (
    '2026-11-28',
    listsDay1128,
    'Starter doubled in 5 hours at 24°C',
    'Unreviewed',
  ),
  ('2026-11-30', listsDayToday, 'Feed the Sourdough starter', 'Reviewed'),
  ('2026-10-31', listsDay1031, 'Planted garlic along the fence', 'Unreviewed'),
  (
    '2026-11-29',
    listsDay1129,
    'Frost forecast, fleece over the leeks',
    'Reviewed',
  ),
  (
    '2026-11-27',
    listsDay1127,
    'Pressed the apple cider',
    'Changed since review',
  ),
];

/// The Notes fixture, most recently edited first (the order the server
/// answers `GET /notes?limit=200` in), with each note's age.
const listsNotesRecent = [
  (listsDayToday, Duration(minutes: 10)),
  (listsSourdough, Duration(hours: 2)),
  (listsDay1129, Duration(days: 1)),
  (listsVaultGuide, Duration(days: 3)),
  (listsAppleCider, Duration(days: 4)),
  (listsBreadBaking, Duration(days: 5)),
];

/// The same notes A–Z (case-insensitive, as the desktop Notes pane).
const listsNotesAz = [
  listsDay1129,
  listsDayToday,
  listsAppleCider,
  listsBreadBaking,
  listsSourdough,
  listsVaultGuide,
];

/// The tags fixture: tag (no "#") and note count, alphabetical.
const listsTags = [('errands', 4), ('fermentation', 3), ('garden', 2)];

/// The B2 robot Keys (WI body and pack 259 "Keys").
Key listsDaysRowKey(String date) => Key('mobile-days-row-$date');
Key listsDaysMonthKey(String month) => Key('mobile-days-month-$month');
Key listsDaysDotKey(String date) => Key('mobile-days-dot-$date');
Key listsTopicsRowKey(String id) => Key('mobile-topics-row-$id');
Key listsTopicsToggleKey(String id) => Key('mobile-topics-toggle-$id');
Key listsNotesRowKey(String id) => Key('mobile-notes-row-$id');
Key listsTagsRowKey(String tag) => Key('mobile-tags-row-$tag');
Key listsTagNoteKey(String id) => Key('mobile-tag-note-$id');
Key listsSearchTitleKey(String id) => Key('mobile-search-title-$id');
const listsNotesSortKey = Key('mobile-notes-sort');
const listsNotesNewKey = Key('mobile-notes-new');
const listsSearchFieldKey = Key('mobile-search-field');
const listsSearchCancelKey = Key('mobile-search-cancel');
const listsEmptyKey = Key('mobile-list-empty');
const listsNotLoadedKey = Key('mobile-list-not-loaded');
const listsRetryKey = Key('mobile-list-retry');

/// The Today root's stand-in (B4 fills the Today root with the editor).
const listsTodayStandInKey = ValueKey('wi259-today');

/// "Not loaded — nas isn't reachable" (Req 46a).
const listsNotLoadedCopy = "Not loaded — nas isn't reachable";

/// Search's offline copy (Req 30).
const listsSearchOfflineCopy = 'Search needs a connection to nas.';

/// The `/vaults/<vault>/api/v1` prefix of the rig's vault.
const listsApi = '/vaults/$mobileVaultName/api/v1';

int _ms(DateTime now, Duration ago) => now.subtract(ago).millisecondsSinceEpoch;

/// Serves the list fixtures on [server] for the rig's vault, timed against
/// [now]. With [empty] every list answers empty (an empty vault).
void serveListsFixtures(
  FakeVaultServer server, {
  required DateTime now,
  bool empty = false,
}) {
  void json(String path, Object body) =>
      server.route('GET', '$listsApi$path', json: body);

  json('/daily-notes', {
    'daily_notes': [
      if (!empty)
        for (final (date, id, preview, review) in listsDays)
          {
            'date': date,
            'note_id': id,
            'preview': preview,
            'review_state': review,
          },
    ],
  });
  final ages = {for (final (id, age) in listsNotesRecent) id: age};
  json('/notes?limit=200', {
    'notes': [
      if (!empty)
        for (final (id, age) in listsNotesRecent)
          {
            'id': id,
            'title': listsTitles[id],
            'snippet': '',
            'version': 1,
            'updated_at': _ms(now, age),
          },
    ],
  });
  // WI #371 (lesson #304): the Maps tab's list (`GET /notes?limit=200&
  // role=mind-map`); these fixtures hold no mind maps.
  json('/notes?limit=200&role=mind-map', {'notes': <Object>[]});
  final titles = [
    if (!empty)
      for (final e in listsTitles.entries)
        {
          'id': e.key,
          'title': e.value,
          'updated_at': _ms(now, ages[e.key] ?? const Duration(days: 9)),
        },
  ];
  json('/titles?limit=1073741824', {'titles': titles});
  json('/titles?limit=1000', {'titles': titles});
  json('/canvases', {
    'canvases': [
      if (!empty)
        {
          'canvas_id': listsCanvas,
          'title': listsCanvasTitle,
          'created_at': _ms(now, const Duration(days: 20)),
          'updated_at': _ms(now, const Duration(hours: 1)),
          'version': 1,
          'node_count': 3,
        },
    ],
  });
  Map<String, Object?> folder(String id, String name, String? parent) => {
    'id': id,
    'name': name,
    'parent_id': parent,
    'pinned': false,
  };
  Map<String, Object?> member(String folder, String note) => {
    'folder_id': folder,
    'note_id': note,
    'title': listsTitles[note],
    'pinned': false,
  };
  json('/smart-folders', {
    'folders': [
      if (!empty) ...[
        folder(listsKitchen, 'Kitchen', null),
        folder(listsBaking, 'Baking', listsKitchen),
        folder(listsPreserves, 'Preserves', listsKitchen),
        folder(listsGarden, 'Garden', null),
        folder(listsBooks, 'Books', null),
      ],
    ],
    'members': [
      if (!empty) ...[
        for (final n in [listsSourdough, listsBreadBaking, listsRyeBread])
          member(listsBaking, n),
        for (final n in [listsPickledBeets, listsFigJam])
          member(listsPreserves, n),
        for (final n in [listsGardenPlan, listsSeedList, listsTomato])
          member(listsGarden, n),
        for (final n in [listsBook1, listsBook2, listsBook3, listsBook4])
          member(listsBooks, n),
      ],
    ],
  });
  json('/unsorted', {'notes': <Object>[]});
  json('/tags', {
    'tags': [
      if (!empty)
        for (final (tag, count) in listsTags)
          {'tag': tag, 'note_count': count, 'system': false},
    ],
  });
  json('/tags/fermentation/notes', {
    'notes': [
      {
        'note_id': listsSourdough,
        'title': 'Sourdough starter',
        'role': 'topic',
        'first_line': 'Feed it twice a day #fermentation',
        'updated_at': _ms(now, const Duration(hours: 2)),
      },
      {
        'note_id': listsRyeBread,
        'title': 'Rye bread',
        'role': null,
        'first_line': null,
        'updated_at': _ms(now, const Duration(days: 5)),
      },
      {
        'note_id': listsDay1128,
        'title': '2026-11-28',
        'role': 'daily',
        'first_line': 'Starter doubled in 5 hours',
        'updated_at': _ms(now, const Duration(days: 2)),
      },
    ],
  });
  json('/tags/errands/notes', {'notes': <Object>[]});
  for (final e in listsTitles.entries) {
    final daily = listsDays.any((d) => d.$2 == e.key);
    json('/notes/${e.key}', {
      'note_id': e.key,
      'title': e.value,
      'content_md': 'Body of ${e.value}',
      'frontmatter': daily ? {'role': 'daily'} : <String, Object?>{},
      'version': 1,
      'created_at': _ms(now, const Duration(days: 30)),
      'updated_at': _ms(now, ages[e.key] ?? const Duration(days: 9)),
      'tags': <String>[],
    });
  }
  serveSearch(server, 'ry', listsRyeHits(now));
  serveSearch(server, 'rye', listsRyeHits(now));
  serveSearch(server, 'zzz', const []);
  serveSearch(server, 'days', const []);
  serveSearch(server, 'new', const []);
}

/// The passages `rye` and `ry` find: one in "Rye bread" and one in the
/// daily note of 2026-11-28.
List<Map<String, Object?>> listsRyeHits(DateTime now) => [
  {
    'note_id': listsRyeBread,
    'note_title': 'Rye bread',
    'note_role': null,
    'day': null,
    'chunk_id': 'c259-rye-1',
    'snippet': 'Switch to rye for the winter loaves',
    'start_byte': 12,
    'via': null,
    'note_updated_at': _ms(now, const Duration(days: 5)),
  },
  {
    'note_id': listsDay1128,
    'note_title': '2026-11-28',
    'note_role': 'daily',
    'day': '2026-11-28',
    'chunk_id': 'c259-rye-2',
    'snippet': 'Fed the rye starter at noon',
    'start_byte': 40,
    'via': null,
    'note_updated_at': _ms(now, const Duration(days: 2)),
  },
];

/// Answers `GET /search?q=<query>&limit=8` with [hits].
void serveSearch(
  FakeVaultServer server,
  String query,
  List<Map<String, Object?>> hits,
) => server.route(
  'GET',
  '$listsApi/search?q=${Uri.encodeQueryComponent(query)}&limit=8',
  json: {'semantic': 'on', 'hits': hits, 'truncated': false},
);

/// Answers `GET /search?q=<query>&limit=8` the way a server without the
/// search route does: passages unavailable (`ServerOutdated`).
void serveSearchUnavailable(FakeVaultServer server, String query) =>
    server.route(
      'GET',
      '$listsApi/search?q=${Uri.encodeQueryComponent(query)}&limit=8',
      status: 404,
      body: jsonEncode({
        'error': {
          'code': 'not_found',
          'message': 'not found: no route for this path',
        },
      }),
    );

/// A pumped Mobile app with the lists fixtures served.
class ListsRig extends ShellRig {
  ListsRig(super.mobile, super.log);

  FakeClock get clock => mobile.clock;

  /// The `GET <listsApi><path>` requests so far (path without query).
  int gets(String path) => requests
      .where((r) => r.method == 'GET' && r.url.path == '$listsApi$path')
      .length;

  /// The search requests (`GET /search`) so far.
  int get searchRequests => gets('/search');

  /// Every request so far that is not a GET.
  int get writes => requests.where((r) => r.method != 'GET').length;

  /// Every later request fails as a refused connection: the server is
  /// unreachable.
  void goOffline() => server.failure = FakeServerFailure.refused;

  /// The server answers again.
  void goOnline() => server.failure = null;
}

/// Pumps the Mobile app at [size] with the vault open on "nas", the lists
/// fixtures served (empty lists with [empty]), the clock at [now]
/// ([listsNow] by default), the read view, editor and Today root filled
/// with stand-ins, and B2's real lists and search. With [offline] the server
/// refuses every connection from before launch, so the app takes its real
/// offline cold launch (`openHostedVaultOffline`) and no list ever loaded.
/// [overrides] come after the rig's own.
Future<ListsRig> pumpListsShell(
  WidgetTester tester, {
  MobileSize size = MobileSize.iPhone,
  DateTime? now,
  bool empty = false,
  bool offline = false,
  double? textScale,
  List<Override> overrides = const [],
  List<ProviderObserver> observers = const [],
}) async {
  final at = now ?? listsNow;
  final fixture = mobileServer();
  serveListsFixtures(fixture.server, now: at, empty: empty);
  if (offline) fixture.server.failure = FakeServerFailure.refused;
  final log = ShellSlotLog();
  final rig = await pumpMobileApp(
    tester,
    size: size,
    servers: [fixture],
    recents: const [mobileHomeRef],
    lastVault: mobileHomeRef,
    clock: FakeClock(at),
    textScale: textScale,
    overrides: [
      editorControllerProvider.overrideWith(
        (ref) => CountingEditorController(ref, log),
      ),
      mobileReadViewSlotProvider.overrideWithValue(
        (noteId) => ReadViewStandIn(noteId: noteId),
      ),
      mobileEditorSlotProvider.overrideWithValue(
        (noteId, onDone) =>
            EditorStandIn(noteId: noteId, onDone: onDone, log: log),
      ),
      mobileTodayRootSlotProvider.overrideWithValue(
        (_) => const SizedBox.expand(
          key: listsTodayStandInKey,
          child: ColoredBox(color: Color(0x00000000)),
        ),
      ),
      ...overrides,
    ],
    observers: observers,
  );
  return ListsRig(rig, log);
}

/// The plain text of every RichText under [finder] (itself included), in
/// tree order, joined by single spaces.
String listsTextOf(WidgetTester tester, Finder finder) => tester
    .widgetList<RichText>(
      find.descendant(
        of: finder,
        matching: find.byType(RichText),
        matchRoot: true,
      ),
    )
    .map((r) => r.text.toPlainText())
    .join(' ');

/// The fill colour of the review dot [finder] finds: an [OmDot]'s colour,
/// else the first box decoration or ColoredBox colour under it.
Color? listsDotColor(WidgetTester tester, Finder finder) {
  final dots = find.descendant(
    of: finder,
    matching: find.byType(OmDot),
    matchRoot: true,
  );
  if (dots.evaluate().isNotEmpty) return tester.widget<OmDot>(dots.first).color;
  for (final e
      in find
          .descendant(
            of: finder,
            matching: find.byWidgetPredicate((_) => true),
            matchRoot: true,
          )
          .evaluate()) {
    final w = e.widget;
    final color = switch (w) {
      DecoratedBox(decoration: BoxDecoration(:final color?)) => color,
      Container(decoration: BoxDecoration(:final color?)) => color,
      Container(:final color?) => color,
      ColoredBox(:final color) => color,
      _ => null,
    };
    if (color != null) return color;
  }
  return null;
}

/// Every text leaf of [span] with its effective style (each ancestor's
/// style merged down into it).
List<(String, TextStyle)> listsSpanStyles(InlineSpan span) {
  final out = <(String, TextStyle)>[];
  void walk(InlineSpan s, TextStyle inherited) {
    final style = inherited.merge(s.style);
    if (s is TextSpan) {
      final text = s.text;
      if (text != null && text.isNotEmpty) out.add((text, style));
      for (final c in s.children ?? const <InlineSpan>[]) {
        walk(c, style);
      }
    }
  }

  walk(span, const TextStyle());
  return out;
}

/// The one shown SemanticsNode whose label matches [label] (semantics must
/// be on).
SemanticsNode listsSemanticsNode(Pattern label) {
  final nodes = find.semantics.byLabel(label).evaluate().toList();
  expect(nodes, isNotEmpty, reason: 'a semantics node labelled $label');
  return nodes.first;
}
