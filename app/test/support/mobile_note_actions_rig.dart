// WI #263 (B6): the note actions rig, on top of A0's `mobile_pump.dart`
// (never edited here). It pumps the real Mobile app (every slot at its
// default: B1's shell, B2's lists, B3's read view, B4's editor and Today)
// with the saved server "nas" and the vault [mobileVaultName] open, the
// FakeClock at 2026-11-30 09:00. Its FakeVaultServer keeps the vault's
// notes in memory ([Wi263Server]): a create (`POST /notes`), a save or
// rename (`PATCH /notes/<id>`, with the server's own rename of the
// Wikilinks to the note unless `no_rename_links` is sent) and a delete
// (`DELETE /notes/<id>`) change what later reads answer, versions are
// checked, and a test can refuse any write with a C1 error. Invented
// content only. It reads, never edits, the other mobile rigs.
import 'dart:async';
import 'dart:convert';

import 'package:flutter/rendering.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:material_ui/material_ui.dart';
import 'package:open_memex_app/src/state/editor_controller.dart';
import 'package:open_memex_app/src/state/hosted_connection_state.dart';
import 'package:open_memex_app/src/state/mobile/mobile_selection.dart';
import 'package:open_memex_app/src/state/mobile/unsent_store.dart';
import 'package:open_memex_app/src/state/pending_saves.dart';

import 'fake_clock.dart';
import 'fake_vault_server.dart';
import 'hosted_harness.dart';
import 'mobile_editor_rig.dart' show Wi261Routes;
import 'mobile_pump.dart';
import 'mobile_shell_rig.dart'
    show mobileNavMoreKey, mobileTabKey, shown, tapShown;

// ---------------------------------------------------------------- fixtures

/// The FakeClock's start: 2026-11-30 09:00 local, a Monday.
final DateTime wi263Now = DateTime(2026, 11, 30, 9);
const wi263Today = '2026-11-30';
const wi263Yesterday = '2026-11-29';

/// Today's Daily note.
const wi263TodayNote = '01M6B6TDAY00000000000000A1';
const wi263TodayBody =
    '- [x] Feed the [[Sourdough starter]]\n'
    '- [ ] Order rye flour\n';

/// Yesterday's Daily note (the Days tab's dated row), linking the topic.
const wi263YesterdayNote = '01M6B6DAY29000000000000A02';
const wi263YesterdayBody =
    'Moved the [[Sourdough starter]] to the warm shelf\n';

/// The topic note every action is tried on (boards A2.3, A2.4), with an
/// unresolved Wikilink ("Bakers percentages", A2.5) and no Note footer, so
/// the editor field holds its whole body.
const wi263Sourdough = '01M6B6SRDGH0000000000000A3';
const wi263SourdoughTitle = 'Sourdough starter';
const wi263SourdoughVersion = 7;
const wi263SourdoughBody =
    'Feed it at nine and at nine.\n'
    'See [[Bakers percentages]] for the ratios.\n';

/// A plain note linking to [wi263Sourdough]: the server renames its link.
const wi263Bread = '01M6B6BREAD0000000000000A4';
const wi263BreadTitle = 'Bread baking';
const wi263BreadBody = 'Use the [[Sourdough starter]] at its peak\n';

/// The unresolved Wikilink of [wi263SourdoughBody].
const wi263Unresolved = 'Bakers percentages';

/// The ids the server gives the notes it creates, in order.
const wi263CreatedIds = [
  '01M6B6NEW10000000000000AA5',
  '01M6B6NEW20000000000000AA6',
];

/// The new title the rename tests type.
const wi263NewTitle = 'Levain';

/// The title the New note tests type.
const wi263RyeTitle = 'Rye bread';

/// The server's message of a stale-version write (a C1 `version_conflict`).
const wi263StaleMessage = 'note changed since version 7';

/// The server's name, as the offline and deleted-elsewhere copy shows it.
const wi263ServerName = fakeServerName;

// -------------------------------------------------------------------- keys

/// Robot Keys of pack 263 (and the ones it reads from packs 259-261).
const wi263NoteMenuKey = Key('mobile-note-menu');
const wi263NewNoteTitleKey = Key('mobile-new-note-title');
const wi263RenameFieldKey = Key('mobile-rename-field');
const wi263WriteErrorKey = Key('mobile-write-error');
const wi263WriteErrorOkKey = Key('mobile-write-error-ok');
const wi263DeletedBannerKey = Key('mobile-deleted-banner');
const wi263DeletedCopyKey = Key('mobile-deleted-copy');
const wi263DeletedCloseKey = Key('mobile-deleted-close');
const wi263NotesNewKey = Key('mobile-notes-new');
const wi263EditorFieldKey = Key('mobile-editor-field');

/// The editor's title (pack 261): B4's Text, or B6's editable title field
/// in its place on a note that is not a Daily note.
const wi263EditorTitleKey = Key('mobile-editor-title');
const wi263TodayHeaderKey = Key('mobile-today-header');
const wi263DoneKey = Key('mobile-editor-done');
const wi263ReadViewKey = Key('mobile-read-view');
const wi263UnresolvedAlertKey = Key('mobile-unresolved-alert');
const wi263UnresolvedCreateKey = Key('mobile-unresolved-create');

Key wi263NotesRowKey(String id) => Key('mobile-notes-row-$id');
Key wi263DaysRowKey(String date) => Key('mobile-days-row-$date');

/// "Needs a connection to nas" (Req 44a).
const wi263Offline = 'Needs a connection to $wi263ServerName';

// ------------------------------------------------------------------ server

/// One note the server stores.
class Wi263Note {
  Wi263Note({
    required this.id,
    required this.title,
    required this.body,
    this.role,
    this.version = 1,
    required this.updatedAt,
  });

  final String id;
  String title;
  String body;
  final String? role;
  int version;
  int updatedAt;

  Map<String, Object?> toJson() => {
    'agent_read_only': false,
    'content_md': body,
    'created_at': updatedAt - 86400000,
    'footer_tags': const <String>[],
    'frontmatter': {'role': ?role},
    'note_id': id,
    'tags': const <String>[],
    'title': title,
    'updated_at': updatedAt,
    'version': version,
  };
}

/// A C1 error a write answers with.
typedef Wi263Refusal = ({int status, String code, String message});

/// A FakeVaultServer for "nas" whose vault [mobileVaultName] keeps its
/// notes in [notes]. Note reads, the notes list, titles, backlinks, creates,
/// saves, renames and deletes are answered from [notes]; every other route
/// (daily notes, revision, info, fixtures) is the base fake's. While
/// [failure] is set every request fails as the base fake fails it.
class Wi263Server extends FakeVaultServer {
  Wi263Server(this.clock) : super(url: mobileServerUrl);

  final FakeClock clock;

  /// The stored notes by id.
  final Map<String, Wi263Note> notes = {};

  /// The ids the next creates get, in order.
  final List<String> createIds = [...wi263CreatedIds];

  /// While set, every create, save or rename, or delete answers this
  /// error and changes nothing.
  Wi263Refusal? refuseCreate;
  Wi263Refusal? refuseUpdate;
  Wi263Refusal? refuseDelete;

  /// While set, a save or rename (`PATCH`) is applied but its answer waits
  /// for this to complete: the request is in flight meanwhile.
  Completer<void>? holdUpdates;

  /// While set, a delete is applied but its answer waits for this.
  Completer<void>? holdDeletes;

  /// While true, the connection drops once a delete went through: every
  /// later read of the deleted note fails as an unreachable server does
  /// (the read `flushThenWrite` does after the write).
  bool dropReadAfterDelete = false;

  /// The ids deleted while [dropReadAfterDelete] was true.
  final Set<String> _unreadable = {};

  late final http.Client _wi263Client = MockClient(_wi263Handle);

  @override
  http.Client get client => _wi263Client;

  static const _api = '/vaults/$mobileVaultName/api/v1';

  /// Stores [note].
  void put(Wi263Note note) => notes[note.id] = note;

  /// A note stored at [version] now, as written by another device.
  void bumpElsewhere(String id) {
    final n = notes[id]!;
    n.version++;
    n.updatedAt = clock.now().millisecondsSinceEpoch;
  }

  /// Deletes [id] as another device does.
  void deleteElsewhere(String id) => notes.remove(id);

  Future<http.Response> _wi263Handle(http.Request request) async {
    final path = request.url.path;
    if (failure == null &&
        request.method == 'GET' &&
        _unreadable.any((id) => path == '$_api/notes/$id')) {
      requests.add(request);
      throw fakeTransportException(FakeServerFailure.refused, request.url)!;
    }
    if (failure == null && path.startsWith('$_api/')) {
      final answer = _answer(request, path.substring(_api.length));
      if (answer != null) {
        requests.add(request);
        if (request.method == 'PATCH') await holdUpdates?.future;
        if (request.method == 'DELETE') await holdDeletes?.future;
        return answer;
      }
    }
    final copy = http.Request(request.method, request.url)
      ..headers.addAll({
        for (final e in request.headers.entries)
          if (e.key.toLowerCase() != 'content-length') e.key: e.value,
      })
      ..bodyBytes = request.bodyBytes;
    return http.Response.fromStream(await super.client.send(copy));
  }

  static http.Response _json(Object body, {int status = 200}) => http.Response(
    jsonEncode(body),
    status,
    headers: {'content-type': 'application/json'},
  );

  static http.Response _error(Wi263Refusal r) => _json({
    'error': {'code': r.code, 'message': r.message},
  }, status: r.status);

  static http.Response _notFound(String id) =>
      _error((status: 404, code: 'not_found', message: 'note $id not found'));

  static http.Response _stale(int expected) => _error((
    status: 409,
    code: 'version_conflict',
    message: 'note changed since version $expected',
  ));

  List<Wi263Note> get _byRecent =>
      notes.values.toList()..sort((a, b) => b.updatedAt.compareTo(a.updatedAt));

  /// Whether [body] holds a Wikilink to [title].
  static bool _links(String body, String title) =>
      RegExp('\\[\\[${RegExp.escape(title)}(?=[\\]|~#^])').hasMatch(body);

  http.Response? _answer(http.Request request, String rest) {
    final method = request.method;
    final segments = rest.split('/').where((s) => s.isNotEmpty).toList();
    if (segments.isEmpty) return null;
    final head = segments.first;
    if (head == 'titles' && segments.length == 1 && method == 'GET') {
      return _json({
        'titles': [
          for (final n in _byRecent)
            {'id': n.id, 'title': n.title, 'updated_at': n.updatedAt},
        ],
      });
    }
    if (head == 'titles' && segments.length == 2 && method == 'POST') {
      final ids = ((jsonDecode(request.body) as Map)['ids'] as List)
          .cast<String>();
      return _json({
        'titles': {
          for (final id in ids)
            if (notes[id] != null) id: notes[id]!.title,
        },
      });
    }
    if (head != 'notes') return null;
    if (segments.length == 1) {
      if (method == 'GET') {
        return _json({
          'notes': [
            for (final n in _byRecent)
              {
                'id': n.id,
                'title': n.title,
                'snippet': '',
                'version': n.version,
                'updated_at': n.updatedAt,
              },
          ],
        });
      }
      if (method == 'POST') return _create(request);
      return null;
    }
    final id = segments[1];
    if (segments.length == 2) {
      return switch (method) {
        'GET' => notes[id] == null ? _notFound(id) : _json(notes[id]!.toJson()),
        'PATCH' => _update(request, id),
        'DELETE' => _delete(request, id),
        _ => null,
      };
    }
    if (segments.length == 4 && segments[2] == 'links' && method == 'GET') {
      final target = notes[id];
      if (segments[3] == 'out' || target == null) return _json({'links': []});
      if (segments[3] != 'in') return null;
      return _json({
        'links': [
          for (final (i, n) in notes.values.indexed)
            if (n.id != id && _links(n.body, target.title))
              {
                'id': '01M6B6L1NK00000000000000${i.toString().padLeft(2, '0')}',
                'from_note_id': n.id,
                'to_note_id': id,
                'link_text': target.title,
                'kind': 'references',
                'label': null,
                'position': 0,
                'source': 'wikilink',
              },
        ],
      });
    }
    return null;
  }

  http.Response _create(http.Request request) {
    final refusal = refuseCreate;
    if (refusal != null) return _error(refusal);
    final body = (jsonDecode(request.body) as Map).cast<String, Object?>();
    final id = createIds.removeAt(0);
    final title = body['title'] as String? ?? 'Untitled';
    put(
      Wi263Note(
        id: id,
        title: title,
        body: body['content_md'] as String? ?? '',
        role: body['role'] as String?,
        updatedAt: clock.now().millisecondsSinceEpoch,
      ),
    );
    return _json({
      'adopted': false,
      'note_id': id,
      'tags': const <String>[],
      'title': title,
    });
  }

  http.Response _update(http.Request request, String id) {
    final n = notes[id];
    if (n == null) return _notFound(id);
    final refusal = refuseUpdate;
    if (refusal != null) return _error(refusal);
    final body = (jsonDecode(request.body) as Map).cast<String, Object?>();
    final expected = body['expected_version'] as int;
    if (expected != n.version) return _stale(expected);
    final title = body['title'] as String?;
    if (title != null && title != n.title) {
      if (body['no_rename_links'] != true) {
        final old = RegExp('\\[\\[${RegExp.escape(n.title)}(?=[\\]|~#^])');
        for (final other in notes.values) {
          if (other.id == id || !old.hasMatch(other.body)) continue;
          other
            ..body = other.body.replaceAll(old, '[[$title')
            ..version += 1
            ..updatedAt = clock.now().millisecondsSinceEpoch;
        }
      }
      n.title = title;
    }
    n
      ..body = body['content_md'] as String
      ..version += 1
      ..updatedAt = clock.now().millisecondsSinceEpoch;
    return _json({
      'note_id': id,
      'version': n.version,
      'updated_at': n.updatedAt,
    });
  }

  http.Response _delete(http.Request request, String id) {
    final n = notes[id];
    if (n == null) return _notFound(id);
    final refusal = refuseDelete;
    if (refusal != null) return _error(refusal);
    final expected = int.parse(
      request.url.queryParameters['expected_version']!,
    );
    if (expected != n.version) return _stale(expected);
    notes.remove(id);
    if (dropReadAfterDelete) _unreadable.add(id);
    return _json({
      'vault_id': '01M5DK9Z8CWPQGFA893JX9VRZF',
      'note_id': id,
      'deleted': true,
    });
  }
}

/// The saved server "nas" at [mobileServerUrl] answered by a [Wi263Server].
class Wi263Fixture extends HostedServerFixture {
  Wi263Fixture(FakeClock clock)
    : _wi263Server = Wi263Server(clock),
      super(
        name: fakeServerName,
        url: mobileServerUrl,
        vaultName: mobileVaultName,
      );

  final Wi263Server _wi263Server;

  @override
  Wi263Server get server => _wi263Server;
}

// --------------------------------------------------------------------- rig

/// A pumped Mobile app over a [Wi263Server].
class NoteActionsRig {
  NoteActionsRig(this.mobile, this.fixture);

  final MobileRig mobile;
  final Wi263Fixture fixture;

  Wi263Server get server => fixture.server;
  FakeClock get clock => mobile.clock;
  ProviderContainer get container => mobile.container;
  T read<T>(ProviderListenable<T> provider) => mobile.read(provider);

  MobileSelection get selection => read(mobileSelectionProvider.notifier);
  MobileSelectionState get state => read(mobileSelectionProvider);
  EditorStateValue get editorState => read(editorControllerProvider);
  String? get activeNoteId =>
      read(editorControllerProvider.notifier).activeNoteId;

  static const _api = '/vaults/$mobileVaultName/api/v1';

  /// The note requests (creates, saves, deletes) so far, of [method].
  List<http.Request> _writes(String method) => [
    for (final r in server.requests)
      if (r.method == method && r.url.path.startsWith('$_api/notes')) r,
  ];

  /// The decoded bodies of every create (`POST /notes`), in order.
  List<Map<String, Object?>> get creates => [
    for (final r in _writes('POST'))
      if (r.url.path == '$_api/notes')
        (jsonDecode(r.body) as Map).cast<String, Object?>(),
  ];

  /// The decoded bodies of every save or rename (`PATCH`) of [id].
  List<Map<String, Object?>> patches(String id) => [
    for (final r in _writes('PATCH'))
      if (r.url.path == '$_api/notes/$id')
        (jsonDecode(r.body) as Map).cast<String, Object?>(),
  ];

  /// The `expected_version` of every delete of [id], in order.
  List<String?> deletes(String id) => [
    for (final r in _writes('DELETE'))
      if (r.url.path == '$_api/notes/$id')
        r.url.queryParameters['expected_version'],
  ];

  /// Every create, save, rename or delete request so far.
  int get noteWrites => server.requests
      .where(
        (r) =>
            r.method != 'GET' &&
            r.url.path.startsWith('$_api/notes') &&
            !r.url.path.endsWith('/lookup'),
      )
      .length;

  /// The index in the server's requests of the first [method] of [id].
  int indexOf(String method, String id) => server.requests.indexWhere(
    (r) => r.method == method && r.url.path == '$_api/notes/$id',
  );

  /// The queued save of [noteId] in the open vault, or null.
  QueuedSave? queued(String noteId) =>
      read(pendingSaveQueueProvider.notifier).entryFor(mobileHomeRef, noteId);

  /// What the durable unsent store holds on disk now, as a relaunch would
  /// load it (every queued write landed first).
  Future<UnsentContents> stored(WidgetTester tester) async {
    // The queue's writes were started in the test's fake-async zone: real
    // time passes for the file IO and a pump runs what it resumed.
    var landed = false;
    unawaited(
      read(pendingSaveQueueProvider.notifier)
          .flush()
          .then((_) => read(unsentStoreProvider).flush())
          .then((_) => landed = true),
    );
    for (var i = 0; i < 200 && !landed; i++) {
      await tester.runAsync(
        () => Future<void>.delayed(const Duration(milliseconds: 5)),
      );
      await tester.pump();
    }
    expect(landed, isTrue, reason: 'the queue writes landed');
    final contents = await tester.runAsync(
      () => FileUnsentStore(unsentStoreDirIn(mobile.appSupport.path)).load(),
    );
    return contents!;
  }

  /// Taps [tab]'s tab bar item.
  Future<void> tapTab(WidgetTester tester, MobileTab tab) =>
      tapShown(tester, find.byKey(mobileTabKey(tab)));

  /// Opens [noteId] from the Notes tab's list (its row).
  Future<void> openFromNotes(WidgetTester tester, String noteId) async {
    if (state.tab != MobileTab.notes) await tapTab(tester, MobileTab.notes);
    if (state.stackOf(MobileTab.notes).isNotEmpty) {
      unawaited(selection.showTabRoot(MobileTab.notes));
      await settleMobile(tester);
    }
    await tapShown(tester, find.byKey(wi263NotesRowKey(noteId)));
  }

  /// Taps the note nav bar's "Edit".
  Future<void> tapEdit(WidgetTester tester) =>
      tapShown(tester, find.text('Edit'));

  /// Opens the note menu ("…").
  Future<void> openMenu(WidgetTester tester) =>
      tapShown(tester, find.byKey(mobileNavMoreKey));

  /// Opens the note menu and taps its item [label].
  Future<void> menu(WidgetTester tester, String label) async {
    await openMenu(tester);
    await tapShown(tester, find.text(label));
  }

  /// The one shown editor field.
  Finder get field => find.descendant(
    of: shown(find.byKey(wi263EditorFieldKey)),
    matching: find.byType(TextField),
    matchRoot: true,
  );

  /// The shown editor field's EditableText.
  EditableText editable(WidgetTester tester) {
    expect(field, findsOneWidget, reason: 'the editor field is shown');
    return tester.widget<EditableText>(
      find.descendant(
        of: field,
        matching: find.byType(EditableText),
        matchRoot: true,
      ),
    );
  }

  /// The editable title of the shown editor (B6's title field).
  Finder get titleField => find.descendant(
    of: find.byKey(wi263EditorTitleKey),
    matching: find.byType(EditableText),
    matchRoot: true,
  );

  /// Types [text] into the editor field (replacing its text) without
  /// moving the clock: the save debounce has not fired yet.
  Future<void> type(WidgetTester tester, String text) async {
    expect(field, findsOneWidget, reason: 'the editor field is shown');
    await tester.enterText(field, text);
    await tester.pump();
  }

  /// Moves the FakeClock by [by] (past the save debounce by default) and
  /// lets the requests it started land.
  Future<void> advance(
    WidgetTester tester, [
    Duration by = const Duration(seconds: 1),
  ]) async {
    clock.advance(by);
    await settleMobile(tester);
  }

  /// The server stops answering (refused connections) and the app knows
  /// it: `hostedConnectionStatusProvider` reads unreachable, as after a
  /// failed request.
  Future<void> goOffline(WidgetTester tester) async {
    server.failure = FakeServerFailure.refused;
    container
            .read(hostedConnectionStatusProvider(fakeServerId).notifier)
            .state =
        HostedConnectionStatus.unreachable;
    await settleMobile(tester);
  }

  /// The server answers again and the app knows it (a probe answered).
  Future<void> goOnline(WidgetTester tester) async {
    server.failure = null;
    container
            .read(hostedConnectionStatusProvider(fakeServerId).notifier)
            .state =
        HostedConnectionStatus.connected;
    await settleMobile(tester);
  }

  /// The app goes to the background and comes back (B1 reads the visible
  /// note again on resume).
  Future<void> backgroundAndResume(WidgetTester tester) async {
    mobile.lifecycle.pause();
    await settleMobile(tester);
    mobile.lifecycle.resume();
    await settleMobile(tester);
  }

  /// The text of the shown write error alert's title.
  String writeError(WidgetTester tester) {
    final alert = shown(find.byKey(wi263WriteErrorKey));
    expect(alert, findsOneWidget, reason: 'the write error alert is shown');
    return wi263TextUnder(tester, alert);
  }
}

/// Every piece of text under [finder] (RichText, EditableText), in tree
/// order, joined by single spaces.
String wi263TextUnder(WidgetTester tester, Finder finder) {
  final out = <String>[];
  void visit(Element el) {
    final w = el.widget;
    if (w is RichText) {
      out.add(w.text.toPlainText());
    } else if (w is EditableText) {
      out.add(w.controller.text);
      return;
    }
    el.visitChildren(visit);
  }

  for (final e in finder.evaluate()) {
    visit(e);
  }
  return out.join(' ').replaceAll(RegExp(r'\s+'), ' ').trim();
}

/// What `Clipboard.setData` received during the test, in order.
List<String> wi263RecordClipboard(WidgetTester tester) {
  final copied = <String>[];
  final messenger = tester.binding.defaultBinaryMessenger;
  messenger.setMockMethodCallHandler(SystemChannels.platform, (call) async {
    if (call.method == 'Clipboard.setData') {
      copied.add((call.arguments as Map)['text'] as String);
    }
    return null;
  });
  addTearDown(
    () => messenger.setMockMethodCallHandler(SystemChannels.platform, null),
  );
  return copied;
}

/// The smallest tappable button semantics node labelled exactly [label].
SemanticsNode wi263Button(WidgetTester tester, String label) {
  final nodes = find.semantics
      .byPredicate((node) {
        final data = node.getSemanticsData();
        return data.flagsCollection.isButton &&
            data.hasAction(SemanticsAction.tap) &&
            data.label == label;
      })
      .evaluate()
      .toList();
  expect(nodes, isNotEmpty, reason: 'a button labelled "$label"');
  return nodes.first;
}

/// Pumps the real Mobile app at [size] (text scale [textScale]) with
/// "notes" open on "nas" over a [Wi263Server] holding Today's and
/// yesterday's Daily notes, "Sourdough starter" (version 7) and "Bread
/// baking". [setup] changes the server before the pump.
Future<NoteActionsRig> pumpNoteActions(
  WidgetTester tester, {
  MobileSize size = MobileSize.iPhone,
  double? textScale,
  void Function(Wi263Server server)? setup,
  List<Override> overrides = const [],
}) async {
  final clock = FakeClock(wi263Now);
  final fixture = Wi263Fixture(clock);
  final server = fixture.server;
  final at = wi263Now.millisecondsSinceEpoch;
  server
    ..put(
      Wi263Note(
        id: wi263TodayNote,
        title: wi263Today,
        body: wi263TodayBody,
        role: 'daily',
        version: 2,
        updatedAt: at - 60000,
      ),
    )
    ..put(
      Wi263Note(
        id: wi263YesterdayNote,
        title: wi263Yesterday,
        body: wi263YesterdayBody,
        role: 'daily',
        version: 4,
        updatedAt: at - 86400000,
      ),
    )
    ..put(
      Wi263Note(
        id: wi263Sourdough,
        title: wi263SourdoughTitle,
        body: wi263SourdoughBody,
        role: 'topic',
        version: wi263SourdoughVersion,
        updatedAt: at - 2 * 3600000,
      ),
    )
    ..put(
      Wi263Note(
        id: wi263Bread,
        title: wi263BreadTitle,
        body: wi263BreadBody,
        version: 3,
        updatedAt: at - 3 * 3600000,
      ),
    );
  Wi261Routes(
    fixture,
    clock,
  ).serveDays({wi263Today: wi263TodayNote, wi263Yesterday: wi263YesterdayNote});
  setup?.call(server);
  final mobile = await pumpMobileApp(
    tester,
    size: size,
    servers: [fixture],
    recents: const [mobileHomeRef],
    lastVault: mobileHomeRef,
    clock: clock,
    textScale: textScale,
    dismissKeyboard: true,
    overrides: overrides,
  );
  return NoteActionsRig(mobile, fixture);
}
