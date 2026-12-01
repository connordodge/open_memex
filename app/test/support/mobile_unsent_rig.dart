// WI #254 (A5, D10, D15): the durable unsent queue's test rig, on top of
// `mobile_pump.dart` (never edited here). It gives:
// - [RecordingUnsentStore], an [UnsentStore] that records every call and can
//   hold its writes behind a gate;
// - [UnsentTempDir], a temp dir for [FileUnsentStore]s that awaits every
//   store's flush before deleting the dir (UiStateStore "Directory not
//   empty" races);
// - [unsentEditorRig], the hosted editor over HostedVaultDoubles (a
//   FakeVaultDb "server") with a queue that writes through to a given store,
//   the journal alive and a FakeClock for the 500 ms debounce.
// Invented values only: server "nas", vaults "home" / "plan" / "recipes".
import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:open_memex_app/src/db.dart';
import 'package:open_memex_app/src/state/app_lifecycle.dart';
import 'package:open_memex_app/src/state/app_platform.dart';
import 'package:open_memex_app/src/state/clock.dart';
import 'package:open_memex_app/src/state/editor_controller.dart';
import 'package:open_memex_app/src/state/hosted_connection_state.dart';
import 'package:open_memex_app/src/state/mobile/unsent_journal.dart';
import 'package:open_memex_app/src/state/mobile/unsent_store.dart';
import 'package:open_memex_app/src/state/pending_saves.dart';
import 'package:open_memex_app/src/state/settings.dart';
import 'package:open_memex_app/src/state/tabs_state.dart';
import 'package:open_memex_app/src/state/vault_access_state.dart';
import 'package:open_memex_app/src/state/vault_state.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'app_lifecycle_fakes.dart';
import 'fake_clock.dart';
import 'fake_memex_cli.dart';
import 'fake_vault_db.dart';
import 'hosted_harness.dart';
import 'hosted_notes_fakes.dart';
import 'mobile_pump.dart';
import 'today_cli_fakes.dart';
import 'token_store_fakes.dart';

/// The date the A5 tests type Today on.
const wi254Today = '2026-11-30';

/// The FakeClock's start for A5 editor tests: [wi254Today] at 09:00 local.
final wi254Start = DateTime(2026, 11, 30, 9);

/// A second saved server's id ("studio") for removal and count tests.
const wi254StudioId = 'studio-id';

/// One call an [UnsentStore] saw: its [kind] (the method name) and a short
/// [detail] (`<serverId>`, `<serverId>/<vault>/<noteId>` or the photo name).
class UnsentStoreCall {
  const UnsentStoreCall(this.kind, this.detail, {this.entries, this.draft});

  final String kind;
  final String detail;

  /// The entries a `writeEntries` call carried.
  final List<QueuedSave>? entries;

  /// The draft a `writeDraft` call carried.
  final QueuedSave? draft;

  @override
  String toString() => '$kind $detail';
}

String _wi254Key(HostedVaultRef v, String noteId) =>
    '${v.serverId}/${v.vaultName}/$noteId';

/// An [UnsentStore] that records every call in [calls] and hands it to
/// [inner] (an [InMemoryUnsentStore] by default). While [gate] is set,
/// every write is recorded at once and reaches [inner] only after the gate
/// completes.
class RecordingUnsentStore implements UnsentStore {
  RecordingUnsentStore([UnsentStore? inner])
    : inner = inner ?? InMemoryUnsentStore();

  final UnsentStore inner;
  final List<UnsentStoreCall> calls = [];

  /// Holds every later write until completed.
  Completer<void>? gate;

  /// The calls that change what the store holds (not `load`, `flush` or
  /// `readPhotoBytes`).
  List<UnsentStoreCall> get writes => [
    for (final c in calls)
      if (c.kind != 'load' && c.kind != 'flush' && c.kind != 'readPhotoBytes')
        c,
  ];

  /// The calls of [kind].
  List<UnsentStoreCall> callsOf(String kind) => [
    for (final c in calls)
      if (c.kind == kind) c,
  ];

  /// The drafts `writeDraft` carried, oldest first.
  List<QueuedSave> get draftsWritten => [
    for (final c in callsOf('writeDraft')) c.draft!,
  ];

  Future<T> _gated<T>(Future<T> Function() write) async {
    final g = gate;
    if (g != null) await g.future;
    return write();
  }

  @override
  Future<UnsentContents> load() {
    calls.add(const UnsentStoreCall('load', ''));
    return inner.load();
  }

  @override
  Future<void> writeEntries(String serverId, List<QueuedSave> entries) {
    calls.add(
      UnsentStoreCall('writeEntries', serverId, entries: List.of(entries)),
    );
    return _gated(() => inner.writeEntries(serverId, entries));
  }

  @override
  Future<void> writeDraft(QueuedSave draft) {
    calls.add(
      UnsentStoreCall(
        'writeDraft',
        _wi254Key(draft.vault, draft.save.noteId),
        draft: draft,
      ),
    );
    return _gated(() => inner.writeDraft(draft));
  }

  @override
  Future<void> removeDraft(HostedVaultRef vault, String noteId) {
    calls.add(UnsentStoreCall('removeDraft', _wi254Key(vault, noteId)));
    return _gated(() => inner.removeDraft(vault, noteId));
  }

  @override
  Future<UnsentPhoto> addPhoto({
    required HostedVaultRef vault,
    required String name,
    required String sha256,
    required Uint8List bytes,
  }) {
    calls.add(UnsentStoreCall('addPhoto', name));
    return _gated(
      () => inner.addPhoto(
        vault: vault,
        name: name,
        sha256: sha256,
        bytes: bytes,
      ),
    );
  }

  @override
  Future<Uint8List?> readPhotoBytes(UnsentPhoto photo) {
    calls.add(UnsentStoreCall('readPhotoBytes', photo.name));
    return inner.readPhotoBytes(photo);
  }

  @override
  Future<void> removePhoto(UnsentPhoto photo) {
    calls.add(UnsentStoreCall('removePhoto', photo.name));
    return _gated(() => inner.removePhoto(photo));
  }

  @override
  Future<void> removeServer(String serverId) {
    calls.add(UnsentStoreCall('removeServer', serverId));
    return _gated(() => inner.removeServer(serverId));
  }

  @override
  Future<void> flush() {
    calls.add(const UnsentStoreCall('flush', ''));
    return inner.flush();
  }
}

/// A temp dir for [FileUnsentStore]s. Its teardown awaits every store
/// opened on it ([open]) before deleting the dir.
class UnsentTempDir {
  UnsentTempDir._(this.dir);

  final Directory dir;
  final List<UnsentStore> _stores = [];

  /// A fresh [UnsentTempDir], deleted after the test.
  static UnsentTempDir create() {
    final d = UnsentTempDir._(Directory.systemTemp.createTempSync('om254_q_'));
    addTearDown(d._dispose);
    return d;
  }

  /// A new [FileUnsentStore] over [dir] (a relaunch opens a new one over
  /// the same dir).
  FileUnsentStore open({
    FutureOr<void> Function(String tempPath)? beforeRename,
  }) {
    final s = FileUnsentStore(dir.path, beforeRename: beforeRename);
    _stores.add(s);
    return s;
  }

  /// Registers [store] (writing under [dir]) so teardown awaits it.
  void track(UnsentStore store) => _stores.add(store);

  Future<void> _dispose() async {
    for (final s in _stores) {
      try {
        await s.flush().timeout(const Duration(seconds: 5));
      } on Object {
        // A write that failed (an interrupted rename) has nothing to wait on.
      }
    }
    wi254DeleteQuietly(dir);
  }
}

/// Deletes [dir], retrying when a late write raced the delete.
void wi254DeleteQuietly(Directory dir) {
  for (var attempt = 0; attempt < 3; attempt++) {
    try {
      if (dir.existsSync()) dir.deleteSync(recursive: true);
      return;
    } on FileSystemException {
      // A queued write raced the delete; try again.
    }
  }
}

/// Every file under [dir], recursively.
List<File> wi254FilesUnder(Directory dir) => [
  if (dir.existsSync())
    for (final e in dir.listSync(recursive: true))
      if (e is File) e,
];

/// The files under [dir] whose bytes contain [needle] (UTF-8).
List<File> wi254FilesContaining(Directory dir, String needle) {
  final pattern = utf8.encode(needle);
  return [
    for (final f in wi254FilesUnder(dir))
      if (_wi254Contains(f.readAsBytesSync(), pattern)) f,
  ];
}

bool _wi254Contains(List<int> hay, List<int> needle) {
  if (needle.isEmpty) return true;
  outer:
  for (var i = 0; i + needle.length <= hay.length; i++) {
    for (var j = 0; j < needle.length; j++) {
      if (hay[i + j] != needle[j]) continue outer;
    }
    return true;
  }
  return false;
}

/// A queued text entry built from run-time values (not const).
QueuedSave wi254Entry({
  HostedVaultRef vault = hostedPlanVault,
  required String noteId,
  String title = 'Plan',
  required String text,
  int? baseVersion = 3,
  DateTime? since,
  String serverName = hostedServerName,
  String? sendTitle,
  SaveStatus? heldStatus,
  String? heldMessage,
  String? baseText,
  String? baseTitle,
}) => QueuedSave(
  vault: vault,
  save: PendingSave(
    noteId: noteId,
    title: title,
    text: text,
    baseVersion: baseVersion,
    since: since ?? wi254Start,
    serverName: serverName,
  ),
  sendTitle: sendTitle,
  heldStatus: heldStatus,
  heldMessage: heldMessage,
  baseText: baseText,
  baseTitle: baseTitle,
);

final _wi254RefProvider = Provider<Ref>((ref) => ref);

/// A [Ref] of [c], for functions that take one (`openHostedVaultOffline`).
Ref wi254RefOf(ProviderContainer c) => c.read(_wi254RefProvider);

/// The journal of [c]'s queue, checked to exist.
UnsentJournal wi254JournalOf(ProviderContainer c) {
  final j = c.read(unsentJournalProvider);
  expect(j, isNotNull, reason: 'a queue with a store has a journal (D10)');
  return j!;
}

/// When the editor rig restores its queue from the store.
enum Wi254Restore {
  /// Not at all (the test calls `restore()` itself, or nothing to restore).
  none,

  /// Before the editor controller is built (main's load order).
  beforeEditor,

  /// After the editor controller is built.
  afterEditor,
}

/// The hosted editor over HostedVaultDoubles, with a store-backed queue.
class UnsentEditorRig {
  UnsentEditorRig(
    this.c,
    this.doubles,
    this.db,
    this.cli,
    this.clock,
    this.store,
  );

  final ProviderContainer c;
  final HostedVaultDoubles doubles;
  final FakeVaultDb db;
  final FakeMemexCli cli;
  final FakeClock clock;
  final UnsentStore store;

  EditorController get ctrl => c.read(editorControllerProvider.notifier);
  EditorStateValue get state => c.read(editorControllerProvider);
  PendingSaveQueue get queue => c.read(pendingSaveQueueProvider.notifier);
  List<QueuedSave> get entries => c.read(pendingSaveQueueProvider);
  HostedNotesAccess get notes =>
      doubles.notesFor(c.read(currentVaultProvider)!);
  FakeAppLifecycle get lifecycle =>
      c.read(appLifecycleProvider.notifier) as FakeAppLifecycle;
  UnsentJournal get journal => wi254JournalOf(c);

  Note stored(String id) => db.getNote(id)!;

  /// Opens [vault] (the rig's own by default) after the editor was built,
  /// as the Mobile app's launch does, and reads its server as connected.
  Future<void> openVault([VaultRef vault = hostedPlanVault]) async {
    c.read(currentVaultProvider.notifier).state = vault;
    if (vault is HostedVaultRef) {
      setHostedStatus(c, HostedConnectionStatus.connected);
    }
    await pumpEventQueue();
  }

  QueuedSave? entry(String noteId) {
    for (final q in entries) {
      if (q.save.noteId == noteId) return q;
    }
    return null;
  }

  /// Fires the 500 ms save debounce and lets every write and read finish.
  Future<void> fireDebounce() async {
    clock.advance(saveDebounce);
    await pumpEventQueue();
  }

  /// Every write fails: the server can't be reached.
  void serverDown([Object? error]) {
    notes.writeError = error ?? nasUnreachable();
  }

  /// The server answers again and the next outcome records connected.
  Future<void> serverAnswers() async {
    notes
      ..writeError = null
      ..commitBeforeError = false;
    setHostedStatus(c, HostedConnectionStatus.unreachable);
    setHostedStatus(c, HostedConnectionStatus.connected);
    await pumpEventQueue();
  }

  /// Types [text] into the open note and lets its debounced save run.
  Future<void> typeAndSave(String text) async {
    ctrl.onContentChanged(text);
    await fireDebounce();
  }
}

/// Builds an [UnsentEditorRig]: [vault] open (the hosted `plan` on `srv-1`
/// by default; its server is saved as "nas"), `appPlatformProvider` ios, a
/// queue writing through to [store], the journal alive, a FakeClock at
/// [start] (default [wi254Start]) and a FakeAppLifecycle. The server status
/// reads connected unless [connected] is false. [restore] says when the
/// queue restores from [store]. Teardown closes [db] only when [closeDb].
/// With [openVault] false no vault is open yet (the Mobile app builds the
/// editor before its launch opens the vault): the test opens [vault] later
/// with [UnsentEditorRig.openVault].
Future<UnsentEditorRig> unsentEditorRig({
  required FakeVaultDb db,
  required UnsentStore store,
  FakeMemexCli? cli,
  VaultRef vault = hostedPlanVault,
  DateTime? start,
  bool connected = true,
  bool closeDb = true,
  Wi254Restore restore = Wi254Restore.none,
  bool openVault = true,
}) async {
  SharedPreferences.setMockInitialValues(
    hostedPrefs(
      servers: const [
        SavedServer(
          id: hostedServerId,
          name: hostedServerName,
          url: mobileServerUrl,
        ),
      ],
    ),
  );
  final tokens = FakeTokenStore({hostedServerId: 'om254-editor-token'});
  final settings = await loadSettingsKeepingPickedBinary(tokenStore: tokens);
  final dir = await Directory.systemTemp.createTemp('om254_vault');
  final fakeCli = cli ?? (FakeMemexCli()..onUpdateWrites(db));
  final clock = FakeClock(start ?? wi254Start);
  final doubles = HostedVaultDoubles(db: db, cli: fakeCli, vaultPath: dir.path);
  final c = ProviderContainer(
    overrides: [
      appPlatformProvider.overrideWithValue(AppPlatform.ios),
      settingsProvider.overrideWith((_) => settings),
      currentVaultProvider.overrideWith((_) => openVault ? vault : null),
      vaultDbProvider.overrideWithValue(null),
      memexCliProvider.overrideWithValue(fakeCli),
      clockProvider.overrideWithValue(clock),
      appLifecycleProvider.overrideWith(() => FakeAppLifecycle()),
      pendingSaveQueueProvider.overrideWith(
        (_) => PendingSaveQueue(store: store),
      ),
      hostedAccessOverride(doubles),
    ],
  );
  recordHostedOutcomes(doubles, c);
  addTearDown(() async {
    try {
      await store.flush().timeout(const Duration(seconds: 5));
    } on Object {
      // Nothing to wait on.
    }
    c.dispose();
    if (closeDb) db.close();
    if (dir.existsSync()) dir.deleteSync(recursive: true);
  });
  if (restore == Wi254Restore.beforeEditor) {
    await c.read(pendingSaveQueueProvider.notifier).restore();
  }
  c.read(vaultAccessProvider);
  c.listen(tabsProvider, (_, _) {});
  c.listen(editorControllerProvider, (_, _) {});
  c.listen(unsentJournalProvider, (_, _) {});
  if (restore == Wi254Restore.afterEditor) {
    await c.read(pendingSaveQueueProvider.notifier).restore();
  }
  if (openVault && vault is HostedVaultRef) {
    setHostedStatus(
      c,
      connected
          ? HostedConnectionStatus.connected
          : HostedConnectionStatus.unreachable,
    );
  }
  await pumpEventQueue();
  return UnsentEditorRig(c, doubles, db, fakeCli, clock, store);
}

/// A plain vault: "Plan" (`old`, version 3) and "Other" (`other body`, 7).
const wi254PlanId = '01J9PLAN0000000000000000254';
const wi254OtherId = '01J9OTHER000000000000000254';

FakeVaultDb wi254PlainVault() => FakeVaultDb.v5()
  ..seedNote(id: wi254PlanId, title: 'Plan', content: 'old', version: 3)
  ..seedNote(
    id: wi254OtherId,
    title: 'Other',
    content: 'other body',
    version: 7,
  );
