// WI #372 (C2, Spec #349 D14): the phone map pump, on top of the frozen
// `mobile_pump.dart`. #373-#377 use it from day one and add their own helpers
// in their own files (never edit this one without asking lead-348-c).
//
// It pumps the Mobile app (iPhone by default) with the saved server "nas" and
// its vault "notes" open, over a STATEFUL fake of the note routes the map
// uses ([MobileMapServer], answered through `FakeVaultServer.onRequest`
// before the fixture rows):
//
// - `GET` / `PATCH /notes/{note_id}` (`mind_map` stored in the frontmatter;
//   a stale `expected_version` is the 409 `version_conflict`);
// - `GET /notes?limit=&role=` (the Notes list and the Maps list), `POST
//   /notes`, `GET /titles` (wikilink and link-chip lookups) and `GET
//   /revision` (bumped by every write, the device's own included, so the
//   revision poller sees each one);
// - `/api/v1/info` `features` switchable ([pumpMobileMap]'s `features`).
//
// The real EditorController records every `loadNote` and
// `reloadFromServer` ([MobileMapPumpEditor]); the app clock is a FakeClock
// (the save debounce and the 2 s poll only move with [MobileMapRig.advance]);
// the map animates with `MindMapAnimationConfig.instant` and Reduce Motion on
// unless a test asks otherwise (D18). Every file that uses it runs under
// `TargetPlatformVariant.only(TargetPlatform.iOS)` and calls
// `holdFontFetches()` at the top of `main()` (golden files pass `realFonts:
// true` instead).
//
// The default map is boards D1/P2's "Trip to Lisbon" (Balanced, Miradouros
// folded). Index keys: Getting there 0, Flights booked 0.0 (done task), Metro
// from airport 0.1, Where to stay 1, Lisbon stays 1.0 (a link chip to
// [mobileMapStaysId]), Book by Friday 1.1 (open task), Eat & drink 2, Pastéis
// de nata 2.0, Manteigaria 2.0.0, Belém bakery 2.0.1, Time Out Market 2.1,
// See 3, Tram 28 3.0 (one note line), Belém Tower 3.1, Miradouros 3.2 (folded,
// 4 hidden), Day trips 4, Sintra 4.0, Pena Palace 4.0.0, Cascais 4.1.
// Invented note text only.
import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:math' as math;
import 'dart:typed_data';
import 'dart:ui' as ui;
import 'dart:ui' show Tristate;

import 'package:flutter/rendering.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:material_ui/material_ui.dart';
import 'package:open_memex_app/src/db.dart';
import 'package:open_memex_app/src/mind_map/mind_map_view_state.dart';
import 'package:open_memex_app/src/mobile/mind_map/mobile_map_slots.dart';
import 'package:open_memex_app/src/mobile/mobile_app.dart';
import 'package:open_memex_app/src/state/editor_controller.dart';
import 'package:open_memex_app/src/state/mind_map_animation_config.dart';
import 'package:open_memex_app/src/state/mind_map_controller.dart';
import 'package:open_memex_app/src/state/mind_map_view_providers.dart';
import 'package:open_memex_app/src/state/mobile/mobile_selection.dart';

import '../mind_map/mind_map_layout_fixtures.dart';
import 'fake_clock.dart';
import 'fake_vault_server.dart';
import 'font_fetch_hold.dart';
import 'mobile_pump.dart';

export '../mind_map/mind_map_layout_fixtures.dart'
    show lisbonTitle, lisbonBody, lisbonViewState;
export 'mobile_pump.dart' show MobileSize, settleMobile;

/// The map note the pump opens ("Trip to Lisbon", version 3).
const mobileMapId = '01M7C2MAP00000000000000372';

/// The note the map's `[[Lisbon stays]]` chip links to (version 1).
const mobileMapStaysId = '01M7C2STAYS000000000000372';
const mobileMapStaysTitle = 'Lisbon stays';
const mobileMapStaysBody =
    'Alfama guesthouse, or the flat near Príncipe Real.\n';

/// A plain text note whose body links to the map (version 2, no role).
const mobileMapPackingId = '01M7C2PACK0000000000000372';
const mobileMapPackingTitle = 'Packing list';
const mobileMapPackingBody = 'socks, charger and the [[Trip to Lisbon]] plan\n';

/// A second map "Shed" (version 2), small enough to fit the iPhone at 100%
/// even in the test font (every glyph 1 em wide): [mobileMapSmallBody].
const mobileMapSmallId = '01M7C2SHED0000000000000372';
const mobileMapSmallTitle = 'Shed';
const mobileMapSmallBody = '- Pots\n';

/// The features a current server lists (`/api/v1/info`, D6).
const mobileMapFeatures = ['mind_maps', 'canvas_edits'];

/// The Key of map node [path] (`c` is the central node, else the index
/// path, e.g. `2.0.1`): the padded card box (D14).
Key mapNodeKey(String path) => Key('mind-map-node-$path');

/// The map node [path]'s card box.
Finder mapNode(String path) => find.byKey(mapNodeKey(path));

/// Taps the centre of map node [path]'s card (a touch tap) and lets the app
/// settle.
Future<void> tapMapNode(WidgetTester tester, String path) async {
  final node = mapNode(path);
  expect(node, findsOneWidget, reason: 'map node $path is shown');
  await tester.tapAt(tester.getRect(node).center);
  await settleMobile(tester);
}

/// The vault-relative API path of [rest] in the pumped vault.
String mobileMapPath(String rest) => '/vaults/$mobileVaultName/api/v1$rest';

/// One note the fake stores.
class MobileMapNote {
  MobileMapNote({
    required this.id,
    required this.title,
    required this.body,
    required this.frontmatter,
    required this.version,
    required this.updatedAt,
  });

  final String id;
  String title;
  String body;

  /// The frontmatter object (`role`, `mind_map`, ...).
  Map<String, Object?> frontmatter;
  int version;
  int updatedAt;

  String? get role => frontmatter['role'] as String?;

  /// The stored `mind_map`, or null.
  Map<String, Object?>? get mindMap =>
      frontmatter['mind_map'] as Map<String, Object?>?;

  Map<String, Object?> toJson() => {
    'agent_read_only': false,
    'content_md': body,
    'created_at': 1794000000000,
    'footer_tags': const <String>[],
    'frontmatter': frontmatter,
    'note_id': id,
    'tags': const <String>[],
    'title': title,
    'updated_at': updatedAt,
    'version': version,
  };
}

/// The stateful note routes of the pumped vault (see the file comment).
class MobileMapServer {
  MobileMapServer(this.server, this.clock);

  final FakeVaultServer server;
  final FakeClock clock;

  /// The stored notes by id, oldest first.
  final Map<String, MobileMapNote> notes = {};

  /// The vault's revision counter (`GET /revision` answers `r<n>`).
  int revision = 1;

  int _created = 0;

  /// Stores note [id] (replacing any).
  void seed({
    required String id,
    required String title,
    required String body,
    String? role,
    MindMapViewState? viewState,
    int version = 1,
  }) {
    notes[id] = MobileMapNote(
      id: id,
      title: title,
      body: body,
      frontmatter: {'role': ?role, 'mind_map': ?viewState?.toJson()},
      version: version,
      updatedAt: clock.now().millisecondsSinceEpoch,
    );
  }

  /// Another device stores note [id] one version up with [body] (and
  /// [title], and [mindMap] when given: `(null,)` drops it). With
  /// [bumpRevision] false the revision poller does not see it (the next save
  /// of this device meets it as a `version_conflict`).
  void foreignWrite(
    String id, {
    String? body,
    String? title,
    (Map<String, Object?>?,)? mindMap,
    bool bumpRevision = true,
  }) {
    final note = notes[id]!;
    if (body != null) note.body = body;
    if (title != null) note.title = title;
    if (mindMap != null) {
      final fm = {...note.frontmatter}..remove('mind_map');
      note.frontmatter = {...fm, 'mind_map': ?mindMap.$1};
    }
    note.version++;
    note.updatedAt = clock.now().millisecondsSinceEpoch;
    if (bumpRevision) revision++;
  }

  /// Answers the routes above, or null (the fake's rows answer).
  Future<http.Response>? handle(http.Request r) {
    final path = r.url.path;
    final prefix = mobileMapPath('');
    if (!path.startsWith(prefix)) return null;
    final rest = path.substring(prefix.length);
    if (rest == '/revision' && r.method == 'GET') {
      return _json(r, 200, {'revision': 'r$revision'});
    }
    if (rest == '/titles' && r.method == 'GET') {
      return _json(r, 200, {
        'titles': [
          for (final n in _newestFirst())
            {
              'id': n.id,
              'title': n.title,
              'updated_at': n.updatedAt,
              'role': ?n.role,
            },
        ],
      });
    }
    if (rest == '/notes' && r.method == 'GET') {
      final role = r.url.queryParameters['role'];
      return _json(r, 200, {
        'notes': [
          for (final n in _newestFirst())
            if (role == null || n.role == role)
              {
                'id': n.id,
                'title': n.title,
                'snippet': n.body.split('\n').first,
                'version': n.version,
                'updated_at': n.updatedAt,
                'role': ?n.role,
              },
        ],
      });
    }
    if (rest == '/notes' && r.method == 'POST') {
      final body = jsonDecode(r.body) as Map<String, Object?>;
      _created++;
      final id = '01M7C2NEW${_created.toString().padLeft(14, '0')}372';
      final title = (body['title'] as String?) ?? 'Untitled';
      seed(
        id: id,
        title: title,
        body: (body['content_md'] as String?) ?? '',
        role: body['role'] as String?,
      );
      revision++;
      return _json(r, 200, {
        'adopted': false,
        'note_id': id,
        'tags': const <String>[],
        'title': title,
      });
    }
    final segments = rest.split('/');
    if (segments.length != 3 || segments[1] != 'notes') return null;
    final note = notes[Uri.decodeComponent(segments[2])];
    if (note == null) return null;
    if (r.method == 'GET') return _json(r, 200, note.toJson());
    if (r.method != 'PATCH') return null;
    final body = jsonDecode(r.body) as Map<String, Object?>;
    final expected = body['expected_version'];
    if (expected != note.version) {
      return _json(r, 409, {
        'error': {
          'code': 'version_conflict',
          'current': note.version,
          'expected': expected,
          'message':
              'version conflict: expected $expected, current ${note.version}',
        },
      });
    }
    note.body = body['content_md']! as String;
    final title = body['title'] as String?;
    if (title != null) note.title = title;
    if (body.containsKey('mind_map')) {
      note.frontmatter = {...note.frontmatter, 'mind_map': body['mind_map']};
    }
    note.version++;
    note.updatedAt = clock.now().millisecondsSinceEpoch;
    revision++;
    return _json(r, 200, {
      'note_id': note.id,
      'version': note.version,
      'updated_at': note.updatedAt,
    });
  }

  List<MobileMapNote> _newestFirst() =>
      notes.values.toList()..sort((a, b) => b.updatedAt.compareTo(a.updatedAt));

  static Future<http.Response> _json(
    http.Request r,
    int status,
    Object? json,
  ) => Future.value(fakeJsonResponse(r, status, json));
}

/// The real EditorController, recording every [loadNote] (the loaded note's
/// id, null for none) and [reloadFromServer].
class MobileMapPumpEditor extends EditorController {
  MobileMapPumpEditor(super.ref);

  final List<String?> loads = [];
  int reloads = 0;

  @override
  void loadNote(Note? note) {
    loads.add(note?.id);
    super.loadNote(note);
  }

  @override
  Future<void> reloadFromServer() {
    reloads++;
    return super.reloadFromServer();
  }
}

/// Everything a phone map test needs after [pumpMobileMap].
class MobileMapRig {
  MobileMapRig({
    required this.tester,
    required this.mobile,
    required this.notes,
  });

  final WidgetTester tester;
  final MobileRig mobile;

  /// The stateful note routes.
  final MobileMapServer notes;

  FakeVaultServer get server => notes.server;
  FakeClock get clock => mobile.clock;
  ProviderContainer get container => mobile.container;
  T read<T>(ProviderListenable<T> provider) => container.read(provider);

  // ------------------------------------------------------------ the state

  MobileMapPumpEditor get editor =>
      read(editorControllerProvider.notifier) as MobileMapPumpEditor;
  EditorStateValue get editorState => read(editorControllerProvider);

  /// The `loadNote` calls for [id] so far.
  int loadsOf(String id) => editor.loads.where((l) => l == id).length;

  MobileSelection get selection => read(mobileSelectionProvider.notifier);
  MobileSelectionState get state => read(mobileSelectionProvider);

  /// The selected tab's stack length.
  int get stackLength => state.stackOf(state.tab).length;

  /// The map [noteId]'s controller (A4) and its state.
  MindMapController map([String noteId = mobileMapId]) =>
      read(mindMapControllerProvider(noteId).notifier);
  MindMapControllerState ms([String noteId = mobileMapId]) =>
      read(mindMapControllerProvider(noteId));

  /// The map [noteId]'s viewport (A5's provider, D17).
  MindMapViewport? viewport([String noteId = mobileMapId]) =>
      read(mindMapViewportProvider(noteId));
  MindMapViewportController viewportApi([String noteId = mobileMapId]) =>
      read(mindMapViewportProvider(noteId).notifier);

  // ------------------------------------------------------------ requests

  List<http.Request> get requests => server.requests;

  /// The decoded bodies of every `PATCH /notes/<noteId>` so far, failed
  /// ones included.
  List<Map<String, Object?>> patches([String noteId = mobileMapId]) => [
    for (final r in requests)
      if (r.method == 'PATCH' && r.url.path == mobileMapPath('/notes/$noteId'))
        jsonDecode(r.body) as Map<String, Object?>,
  ];

  /// The `GET /notes/<noteId>` requests so far.
  int gets([String noteId = mobileMapId]) => requests
      .where(
        (r) =>
            r.method == 'GET' && r.url.path == mobileMapPath('/notes/$noteId'),
      )
      .length;

  // ------------------------------------------------------------ the view

  Finder get view => find.byKey(const Key('mind-map-view'));
  Finder get sheet => find.byKey(const Key('mobile-map-sheet'));
  Finder byKey(String key) => find.byKey(Key(key));

  /// The global rect of node [path]'s card box.
  Rect rectOf(String path) => tester.getRect(mapNode(path));

  /// The global rect of the map host.
  Rect get viewRect => tester.getRect(view);

  /// The part of the map host the person sees: the host's rect above the
  /// selection sheet's top while the sheet shows.
  Rect get visibleMapRect {
    final area = viewRect;
    if (sheet.evaluate().isEmpty) return area;
    final top = tester.getRect(sheet).top;
    return Rect.fromLTRB(
      area.left,
      area.top,
      area.right,
      math.min(area.bottom, top),
    );
  }

  /// The paths of every node card shown, sorted.
  List<String> get nodeKeys {
    final keys = <String>[];
    for (final e
        in find
            .byWidgetPredicate(
              (w) =>
                  w.key is ValueKey<String> &&
                  (w.key! as ValueKey<String>).value.startsWith(
                    'mind-map-node-',
                  ),
            )
            .evaluate()) {
      keys.add(
        (e.widget.key! as ValueKey<String>).value.substring(
          'mind-map-node-'.length,
        ),
      );
    }
    return keys..sort();
  }

  /// The distance from [p] to the card rect of [path].
  double distanceTo(String path, Offset p) => rectDistance(rectOf(path), p);

  /// A point of the visible map area at least [min] (and less than [max])
  /// from every card shown, at least [inset] from the area's edges.
  Offset emptyPoint({
    double min = 24,
    double max = double.infinity,
    double inset = 16,
  }) {
    final area = visibleMapRect.deflate(inset);
    final cards = [for (final k in nodeKeys) rectOf(k)];
    for (var y = area.top; y < area.bottom; y += 4) {
      for (var x = area.left; x < area.right; x += 4) {
        final p = Offset(x, y);
        final d = cards.isEmpty
            ? double.infinity
            : cards.map((c) => rectDistance(c, p)).reduce(math.min);
        if (d >= min && d < max) return p;
      }
    }
    throw TestFailure('the map area has no point $min..$max from every card');
  }

  /// Shows the map at 100% with node [path] centred.
  Future<void> actualSizeOn(String path) async {
    final api = viewportApi();
    final now = viewport() ?? const MindMapViewport();
    api.set(MindMapViewport(offset: now.offset, zoom: 1));
    await settle();
    api.centreOn(
      path == 'c' ? const [] : [for (final s in path.split('.')) int.parse(s)],
    );
    await settle();
  }

  /// The semantics label of node [path] (needs `tester.ensureSemantics()`).
  String labelOf(String path) => tester.getSemantics(mapNode(path)).label;

  /// Every text drawn under [under], in tree order.
  List<String> textsUnder(Finder under) => [
    for (final e
        in find
            .descendant(of: under, matching: find.byType(RichText))
            .evaluate())
      (e.widget as RichText).text.toPlainText(),
  ];

  /// The colour of the text [text] drawn under [under] (its RichText's root
  /// style).
  Color? inkOf(Finder under, String text) {
    final rich = find
        .descendant(of: under, matching: find.byType(RichText))
        .evaluate()
        .map((e) => e.widget as RichText)
        .where((r) => r.text.toPlainText() == text)
        .toList();
    expect(rich, isNotEmpty, reason: '"$text" is drawn');
    return rich.first.text.style?.color;
  }

  /// Shows node [path] at 100% and taps it (selects it).
  Future<void> selectNode(String path) async {
    await actualSizeOn(path);
    await tapMapNode(tester, path);
  }

  /// Taps the selection sheet's Fold.
  Future<void> tapFold() => tapKey('mobile-map-sheet-fold');

  // ------------------------------------------------------------ actions

  Future<void> settle() => settleMobile(tester);

  /// Moves the FakeClock by [by] and lets what it started land.
  Future<void> advance(Duration by) async {
    clock.advance(by);
    await settleMobile(tester);
  }

  /// Fires the save debounce and lets the save land.
  Future<void> fireDebounce() => advance(saveDebounce);

  /// One revision poll tick (2 s while focused) and what it starts.
  Future<void> poll() => advance(const Duration(seconds: 2));

  /// Taps the shown widget with Key [key] and settles.
  Future<void> tapKey(String key) async {
    final target = find.byKey(Key(key)).hitTestable();
    expect(target, findsOneWidget, reason: '$key is shown');
    await tester.tap(target);
    await settleMobile(tester);
  }

  /// Opens the map [noteId] from the Notes tab's list (`openFromList`).
  Future<void> openMap([String noteId = mobileMapId]) async {
    unawaited(selection.selectTab(MobileTab.notes));
    await settleMobile(tester);
    unawaited(selection.openFromList(noteId));
    await settleMobile(tester);
  }

  /// The rendered pixels of global [rect] (RGBA, row major).
  Future<Uint8List> pixels(Rect rect) async {
    final layer = tester.binding.renderViews.first.debugLayer! as OffsetLayer;
    final bytes = await tester.runAsync(() async {
      final image = await layer.toImage(rect);
      final data = await image.toByteData(format: ui.ImageByteFormat.rawRgba);
      image.dispose();
      return data!.buffer.asUint8List();
    });
    return bytes!;
  }

  /// The unsent store's records of note [noteId] across every queue file:
  /// its queued saves (`entries`) and its open note's draft (`drafts`).
  List<Map<String, Object?>> unsentRecords([String noteId = mobileMapId]) => [
    for (final file in unsentQueueFiles())
      for (final list in [file['entries'], file['drafts']])
        for (final e in (list as List?) ?? const [])
          if ((e as Map<String, Object?>)['noteId'] == noteId) e,
  ];

  /// The decoded unsent-store queue files under the app support dir.
  List<Map<String, Object?>> unsentQueueFiles() => [
    for (final f in mobile.appSupport.listSync(recursive: true))
      if (f is File && RegExp(r'queue-[0-9a-f]+\.json$').hasMatch(f.path))
        jsonDecode(f.readAsStringSync()) as Map<String, Object?>,
  ];
}

/// Whether the semantics node of [finder] carries the selected flag (true,
/// not merely selectable).
bool semanticsSelected(WidgetTester tester, Finder finder) =>
    tester.getSemantics(finder).getSemanticsData().flagsCollection.isSelected ==
    Tristate.isTrue;

/// The enabled state of the semantics node of [finder] (`Tristate.none`:
/// it has none).
Tristate semanticsEnabled(WidgetTester tester, Finder finder) =>
    tester.getSemantics(finder).getSemanticsData().flagsCollection.isEnabled;

/// The distance from [p] to [r] (0 inside it).
double rectDistance(Rect r, Offset p) {
  final dx = math.max(math.max(r.left - p.dx, 0.0), p.dx - r.right);
  final dy = math.max(math.max(r.top - p.dy, 0.0), p.dy - r.bottom);
  return math.sqrt(dx * dx + dy * dy);
}

/// Pumps the Mobile app at [size] with "notes" open on "nas", the map note
/// [mobileMapId] ([title], [body], [viewState]; by default boards D1/P2's
/// "Trip to Lisbon", Balanced, Miradouros folded) stored next to
/// [mobileMapStaysId], [mobileMapPackingId] and [mobileMapSmallId], and
/// opens the map from the Notes tab unless [open] is false.
///
/// [features]: the server's `/api/v1/info` features (null: none listed).
/// [reduceMotion] fakes iOS Reduce Motion and [disableAnimations] the
/// platform's animations-off flag (D18). [animation] defaults to
/// `MindMapAnimationConfig.instant`. [realFonts] (goldens): the bundled
/// fonts instead of held font fetches, and the board's safe area (54 top,
/// 34 bottom). [overrides] come after the pump's own.
Future<MobileMapRig> pumpMobileMap(
  WidgetTester tester, {
  MobileSize size = MobileSize.iPhone,
  String title = lisbonTitle,
  String? body,
  MindMapViewState? viewState,
  List<String>? features = mobileMapFeatures,
  double? textScale,
  bool reduceMotion = true,
  bool disableAnimations = false,
  MindMapAnimationConfig animation = MindMapAnimationConfig.instant,
  bool open = true,
  bool realFonts = false,
  List<Override> overrides = const [],
}) async {
  final clock = FakeClock(DateTime(2026, 12, 5, 9));
  final fixture = mobileServer();
  fixture.server.features = features == null ? null : [...features];
  final notes = MobileMapServer(fixture.server, clock)
    ..seed(
      id: mobileMapStaysId,
      title: mobileMapStaysTitle,
      body: mobileMapStaysBody,
      role: 'topic',
    )
    ..seed(
      id: mobileMapPackingId,
      title: mobileMapPackingTitle,
      body: mobileMapPackingBody,
      version: 2,
    )
    ..seed(
      id: mobileMapSmallId,
      title: mobileMapSmallTitle,
      body: mobileMapSmallBody,
      role: 'mind-map',
      version: 2,
    )
    ..seed(
      id: mobileMapId,
      title: title,
      body: body ?? lisbonBody(ginjinha: false),
      role: 'mind-map',
      viewState:
          viewState ??
          (body == null ? lisbonViewState(MindMapLayoutStyle.balanced) : null),
      version: 3,
    );
  fixture.server.onRequest = notes.handle;
  if (reduceMotion || disableAnimations) {
    tester.platformDispatcher.accessibilityFeaturesTestValue =
        FakeAccessibilityFeatures(
          reduceMotion: reduceMotion,
          disableAnimations: disableAnimations,
        );
    addTearDown(tester.platformDispatcher.clearAccessibilityFeaturesTestValue);
  }
  final allOverrides = <Override>[
    editorControllerProvider.overrideWith(MobileMapPumpEditor.new),
    mindMapAnimationConfigProvider.overrideWithValue(animation),
    ...overrides,
  ];
  final MobileRig mobile;
  if (realFonts) {
    mobile = (await tester.runAsync(
      () => mobileContainer(
        servers: [fixture],
        recents: const [mobileHomeRef],
        lastVault: mobileHomeRef,
        clock: clock,
        overrides: allOverrides,
      ),
    ))!;
    tester.view.display.devicePixelRatio = 1.0;
    tester.view.display.size = size.display;
    tester.view.devicePixelRatio = 1.0;
    tester.view.physicalSize = size.window;
    tester.view.padding = const FakeViewPadding(top: 54, bottom: 34);
    tester.view.viewPadding = const FakeViewPadding(top: 54, bottom: 34);
    addTearDown(tester.view.reset);
    addTearDown(tester.view.display.reset);
    await tester.pumpWidget(
      UncontrolledProviderScope(
        container: mobile.container,
        child: const MobileApp(),
      ),
    );
    await settleMobile(tester);
    await unfocusTextField(tester);
  } else {
    expect(
      fontFetchesHeld,
      isTrue,
      reason: 'call holdFontFetches() at the top of main()',
    );
    mobile = await pumpMobileApp(
      tester,
      size: size,
      servers: [fixture],
      recents: const [mobileHomeRef],
      lastVault: mobileHomeRef,
      clock: clock,
      textScale: textScale,
      dismissKeyboard: true,
      overrides: allOverrides,
    );
  }
  final rig = MobileMapRig(tester: tester, mobile: mobile, notes: notes);
  if (open) await rig.openMap();
  return rig;
}

/// Recording stand-ins for the map's edit slot (#373 fills the real one)
/// and menu slot (#374's): each call as `<action>:<note id>:<index path>`
/// (`menu:<note id>:map` for the map menu).
class MobileMapSlotLog {
  final List<String> edits = [];
  final List<String> menus = [];

  /// Overrides filling the edit slot (unless [edit] is false) and the menu
  /// slot (unless [menu] is false) with recorders. A slot left out is
  /// pinned null: #373 and #374 fill the edit and menu slots by default.
  List<Override> overrides({bool edit = true, bool menu = true}) => [
    if (!edit) mobileMapEditSlotProvider.overrideWithValue(null),
    if (!menu) mobileMapMenuSlotProvider.overrideWithValue(null),
    if (edit)
      mobileMapEditSlotProvider.overrideWithValue(
        (context, noteId, path, action) =>
            edits.add('${action.name}:$noteId:${path.join('.')}'),
      ),
    if (menu)
      mobileMapMenuSlotProvider.overrideWithValue(
        (context, noteId, path) =>
            menus.add('menu:$noteId:${path == null ? 'map' : path.join('.')}'),
      ),
  ];
}

/// Fails unless [node] lies inside [area] (to [slack] px).
void expectInsideRect(
  Rect area,
  Rect node, {
  String? reason,
  double slack = 0.5,
}) {
  expect(node.left, greaterThanOrEqualTo(area.left - slack), reason: reason);
  expect(node.top, greaterThanOrEqualTo(area.top - slack), reason: reason);
  expect(node.right, lessThanOrEqualTo(area.right + slack), reason: reason);
  expect(node.bottom, lessThanOrEqualTo(area.bottom + slack), reason: reason);
}
