// WI #264 (B7) part 2: the conflict view rig, on top of B4's
// `mobile_editor_rig.dart` (never edited here). It adds a versioned note
// store in front of the rig's FakeVaultServer: `GET` and `PATCH` of the
// notes it holds answer like the vault server does (a `PATCH` whose
// `expected_version` is not the stored version is the C1 409
// `version_conflict`; otherwise it stores the body and bumps the version),
// and every other request goes on to the rig's server. A test edits a note
// "on the server" ([Wi264Store.editElsewhere]) to make the next save
// conflict, can hold the store's answers, and reads the requests sent.
//
// Invented content only: the note "Garden plan".
import 'dart:async';
import 'dart:convert';

import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:material_ui/material_ui.dart';
import 'package:open_memex_app/src/state/editor_controller.dart';
import 'package:open_memex_app/src/state/mobile/mobile_selection.dart';
import 'package:open_memex_app/src/state/pending_saves.dart';

import 'fake_vault_server.dart';
import 'mobile_editor_rig.dart';
import 'mobile_pump.dart';
import 'mobile_shell_rig.dart' show readStandInKey, shown;

/// The note the conflict tests edit.
const wi264NoteId = '01M6B7GARDEN0000000000A264';
const wi264Title = 'Garden plan';

/// The Note footer of every Garden plan body (never shown in the field).
const wi264Footer =
    '<!-- memex:topics -->\n'
    '[[Vegetables~about]]\n';

/// The person section Garden plan is opened with (version 1, the base).
const wi264BasePerson =
    '## Spring\n'
    '- Move the rhubarb to the shady bed\n'
    '- Order bulbs\n'
    '- Net the brassicas before March\n';

/// [person] with the Garden plan footer.
String wi264Body(String person) => '$person$wi264Footer';

/// Keys of pack 264.
const wi264CopyKey = Key('mobile-conflict-copy');
const wi264ReloadKey = Key('mobile-conflict-reload');
const wi264ConfirmKey = Key('mobile-conflict-discard-confirm');
const wi264DiscardKey = Key('mobile-conflict-discard');
const wi264CancelKey = Key('mobile-conflict-cancel');

/// The Key of hunk block [n] (from 0, in note order).
Key wi264HunkKey(int n) => Key('mobile-conflict-hunk-$n');

/// One note as the store holds it.
class Wi264StoredNote {
  Wi264StoredNote({
    required this.title,
    required this.body,
    required this.role,
    required this.version,
  });

  String title;
  String body;
  final String role;
  int version;
}

/// The versioned note store in front of the rig's FakeVaultServer.
class Wi264Store extends FakeVaultServer {
  Wi264Store(this.inner, this.nowMs) : super(url: inner.url.toString());

  /// The rig's server: every request the store does not answer goes there.
  final FakeVaultServer inner;

  /// The time the store stamps `updated_at` with, in ms since the epoch.
  final int Function() nowMs;

  final Map<String, Wi264StoredNote> notes = {};

  /// Every request the store answered itself, in order.
  final List<http.Request> answered = [];

  /// While true every `GET` of a stored note fails as if the server could
  /// not be reached (the request is still counted in [reads]).
  bool failReads = false;

  Completer<void>? _gate;

  @override
  http.Client get client => _client;
  late final http.Client _client = MockClient(_answer);

  /// Puts note [id] on the server.
  void put(
    String id, {
    required String title,
    required String body,
    String role = 'note',
    int version = 1,
  }) => notes[id] = Wi264StoredNote(
    title: title,
    body: body,
    role: role,
    version: version,
  );

  /// Another device saved [body] (and [title]) to note [id]: a new version.
  void editElsewhere(String id, String body, {String? title}) {
    final n = notes[id]!;
    n
      ..body = body
      ..title = title ?? n.title
      ..version += 1;
  }

  /// Holds the store's answers until [releaseAnswers].
  void holdAnswers() => _gate ??= Completer<void>();

  void releaseAnswers() {
    _gate?.complete();
    _gate = null;
  }

  /// The `PATCH`es of note [id] the store answered, decoded, in order.
  List<Map<String, Object?>> patches(String id) => [
    for (final r in answered)
      if (r.method == 'PATCH' && r.url.path == wi261Path('/notes/$id'))
        jsonDecode(r.body) as Map<String, Object?>,
  ];

  /// The number of `GET`s of note [id] the store answered.
  int reads(String id) => answered
      .where((r) => r.method == 'GET' && r.url.path == wi261Path('/notes/$id'))
      .length;

  Future<http.Response> _answer(http.Request request) async {
    final id = _noteId(request.url.path);
    final note = id == null ? null : notes[id];
    if (note == null) {
      return _pass(request);
    }
    answered.add(request);
    final gate = _gate;
    if (gate != null) await gate.future;
    if (request.method == 'GET') {
      if (failReads) throw http.ClientException('server unreachable');
      return _json(
        200,
        wi261NoteJson(
          id: id!,
          title: note.title,
          body: note.body,
          role: note.role,
          version: note.version,
          updatedAt: nowMs(),
        ),
      );
    }
    if (request.method == 'PATCH') {
      final body = jsonDecode(request.body) as Map<String, Object?>;
      final expected = body['expected_version'] as int;
      if (expected != note.version) {
        return _json(409, {
          'error': {
            'code': 'version_conflict',
            'current': note.version,
            'expected': expected,
            'message':
                'version conflict: expected $expected, current ${note.version}',
          },
        });
      }
      note
        ..body = body['content_md']! as String
        ..title = (body['title'] as String?) ?? note.title
        ..version += 1;
      return _json(200, {
        'note_id': id,
        'version': note.version,
        'updated_at': nowMs(),
      });
    }
    return _pass(request);
  }

  /// Sends [request] on to [inner] (a copy: MockClient hands over a
  /// finalized request).
  Future<http.Response> _pass(http.Request request) async {
    final copy = http.Request(request.method, request.url)
      ..headers.addAll(request.headers)
      ..bodyBytes = request.bodyBytes;
    return http.Response.fromStream(await inner.client.send(copy));
  }

  String? _noteId(String path) {
    final prefix = wi261Path('/notes/');
    if (!path.startsWith(prefix)) return null;
    final rest = path.substring(prefix.length);
    return rest.isEmpty || rest.contains('/') ? null : rest;
  }

  static http.Response _json(int status, Object json) => http.Response(
    jsonEncode(json),
    status,
    headers: {'content-type': 'application/json'},
  );
}

/// The B4 editor rig with the Garden plan store in front of its server.
class ConflictRig {
  ConflictRig(this.editor, this.store);

  final EditorRig editor;
  final Wi264Store store;

  /// Every `Clipboard.setData` text, in order.
  final List<String> clipboard = [];

  /// Every request the app sent (through the router), in order.
  List<http.BaseRequest> get sent => editor.mobile.router.sent;

  EditorStateValue get state => editor.read(editorControllerProvider);

  /// Opens Garden plan from the Notes list and taps "Edit". [beforeEdit]
  /// runs after the note is read and before "Edit" is tapped.
  Future<void> openEditor(
    WidgetTester tester, {
    void Function()? beforeEdit,
  }) async {
    final selection = editor.read(mobileSelectionProvider.notifier);
    final tab = selection.selectTab(MobileTab.notes);
    await settleMobile(tester);
    await tab;
    final opened = selection.openFromList(wi264NoteId);
    await settleMobile(tester);
    await opened;
    expect(find.byKey(readStandInKey(wi264NoteId)), findsOneWidget);
    beforeEdit?.call();
    final edit = shown(find.text('Edit'));
    expect(edit, findsOneWidget, reason: 'the note nav bar shows Edit');
    await tester.tap(edit);
    await settleMobile(tester);
    expect(
      editor.read(editorControllerProvider.notifier).activeNoteId,
      wi264NoteId,
      reason: 'the editor holds Garden plan',
    );
  }

  /// Types [person] as the field's whole text (no debounce fires).
  Future<void> type(WidgetTester tester, String person) =>
      editor.type(tester, person);

  /// Lets the save debounce fire and the requests it started land.
  Future<void> saveTick(WidgetTester tester) =>
      editor.advance(tester, saveDebounce);

  /// Types [person] over a version the server changed to [serverPerson],
  /// then lets the save tick run: the save meets a version conflict.
  Future<void> conflict(
    WidgetTester tester, {
    required String person,
    required String serverPerson,
    String? serverTitle,
  }) async {
    await type(tester, person);
    store.editElsewhere(
      wi264NoteId,
      wi264Body(serverPerson),
      title: serverTitle,
    );
    await saveTick(tester);
  }

  /// Queues Garden plan's [person] text as a save held as a conflict
  /// (`QueuedSave.heldStatus` conflict, what A5 restores after a relaunch)
  /// on base version 1 with base text [basePerson] (null: not known).
  void holdConflict(String person, {String? basePerson}) {
    final queue = editor.read(pendingSaveQueueProvider.notifier);
    queue
      ..put(
        vault: mobileHomeRef,
        noteId: wi264NoteId,
        title: wi264Title,
        text: wi264Body(person),
        baseVersion: 1,
        now: editor.clock.now(),
        serverName: fakeServerName,
        baseText: basePerson == null ? null : wi264Body(basePerson),
        baseTitle: basePerson == null ? null : wi264Title,
      )
      ..hold(
        mobileHomeRef,
        wi264NoteId,
        SaveStatus.conflict,
        'update failed: version conflict',
      );
  }
}

/// Pumps the Mobile app (B4's editor rig) with Garden plan stored at
/// version 1 ([wi264BasePerson] and its footer) behind the store, and the
/// clipboard recorded. [overrides] and the other arguments go to
/// [pumpEditorApp].
Future<ConflictRig> pumpConflictApp(
  WidgetTester tester, {
  MobileSize size = MobileSize.iPhone,
  double? textScale,
  List<Override> overrides = const [],
  String basePerson = wi264BasePerson,
}) async {
  final editor = await pumpEditorApp(
    tester,
    size: size,
    textScale: textScale,
    overrides: overrides,
  );
  final store = Wi264Store(
    editor.server,
    () => editor.clock.now().millisecondsSinceEpoch,
  )..put(wi264NoteId, title: wi264Title, body: wi264Body(basePerson));
  editor.mobile.router.servers.insert(0, store);
  final rig = ConflictRig(editor, store);
  final messenger = tester.binding.defaultBinaryMessenger;
  messenger.setMockMethodCallHandler(SystemChannels.platform, (call) async {
    if (call.method == 'Clipboard.setData') {
      final args = call.arguments as Map<Object?, Object?>;
      rig.clipboard.add(args['text']! as String);
    }
    return null;
  });
  addTearDown(
    () => messenger.setMockMethodCallHandler(SystemChannels.platform, null),
  );
  return rig;
}
