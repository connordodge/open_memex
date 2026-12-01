// WI #264 (Spec #248 Req 45, D12) part 1: `EditorController.reloadFromServer()`
// (the conflict view's "Reload from <server>" after Discard). It reads the
// open note from the server and shows the server's text and title on the
// server's version, clean, with the conflict cleared; it removes the note's
// queued save (other notes' queued saves stay; the durable store follows
// from A5's write-through and is pinned in part 2); and it cancels a save
// debounce waiting, so no stale text is sent afterwards. The server body
// becomes the merge base of the next conflict.
//
// The notes domain is the hosted double (`HostedNotesAccess`) over a
// FakeVaultDb / FakeMemexCli that writes like `memex update`. Time is a
// FakeClock.
import 'dart:async';
import 'dart:io';

import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:open_memex_app/src/db.dart';
import 'package:open_memex_app/src/memex_cli.dart' show MemexException;
import 'package:open_memex_app/src/state/clock.dart';
import 'package:open_memex_app/src/state/editor_controller.dart';
import 'package:open_memex_app/src/state/hosted_connection_state.dart';
import 'package:open_memex_app/src/state/pending_saves.dart';
import 'package:open_memex_app/src/state/tabs_state.dart';
import 'package:open_memex_app/src/state/ui_state_store.dart';
import 'package:open_memex_app/src/state/vault_access_state.dart';
import 'package:open_memex_app/src/state/vault_state.dart';

import '../support/fake_clock.dart';
import '../support/fake_memex_cli.dart';
import '../support/fake_vault_db.dart';
import '../support/hosted_notes_fakes.dart';
import '../support/today_cli_fakes.dart';

const _planId = '01J9PLAN0000000000000000264';
const _otherId = '01J9OTHER000000000000000264';

const _base = 'Beds\nTomatoes\nBeans\n';
const _mine = 'Beds\nTomatoes and basil\nBeans\n';
const _theirs = 'Beds\nTomatoes in pots\nBeans\n';

class _H {
  _H(this.c, this.doubles, this.db, this.clock);
  final ProviderContainer c;
  final HostedVaultDoubles doubles;
  final FakeVaultDb db;
  final FakeClock clock;

  EditorController get ctrl => c.read(editorControllerProvider.notifier);
  EditorStateValue get state => c.read(editorControllerProvider);
  HostedNotesAccess get notes =>
      doubles.notesFor(c.read(currentVaultProvider)!);

  Note stored(String id) => db.getNote(id)!;

  QueuedSave? queued(String noteId) {
    for (final q in c.read(pendingSaveQueueProvider)) {
      if (q.save.noteId == noteId) return q;
    }
    return null;
  }

  Future<void> fireDebounce() async {
    clock.advance(saveDebounce);
    await pumpEventQueue();
  }

  Future<void> typeAndSave(String text) async {
    ctrl.onContentChanged(text);
    await fireDebounce();
  }

  void serverDown() => notes.writeError = nasUnreachable();

  Future<void> serverAnswers() async {
    notes
      ..writeError = null
      ..commitBeforeError = false;
    setHostedStatus(c, HostedConnectionStatus.connected);
    await pumpEventQueue();
  }
}

Future<Directory> _localVaultDir() async {
  final dir = await Directory.systemTemp.createTemp('om264_local');
  addTearDown(() async {
    await UiStateStore(vaultPath: dir.path).flush();
    if (dir.existsSync()) dir.deleteSync(recursive: true);
  });
  return dir;
}

Future<_H> _editor(FakeVaultDb db, {required VaultRef vault}) async {
  final dir = await Directory.systemTemp.createTemp('om264_reload');
  final cli = FakeMemexCli()..onUpdateWrites(db);
  final clock = FakeClock(DateTime(2026, 11, 30, 9));
  final doubles = HostedVaultDoubles(db: db, cli: cli, vaultPath: dir.path);
  final c = ProviderContainer(
    overrides: [
      currentVaultProvider.overrideWith((_) => vault),
      vaultDbProvider.overrideWithValue(null),
      memexCliProvider.overrideWithValue(cli),
      clockProvider.overrideWithValue(clock),
      hostedAccessOverride(doubles),
    ],
  );
  recordHostedOutcomes(doubles, c);
  addTearDown(() {
    c.dispose();
    db.close();
    if (dir.existsSync()) dir.deleteSync(recursive: true);
  });
  c.read(vaultAccessProvider);
  c.listen(tabsProvider, (_, _) {});
  c.listen(editorControllerProvider, (_, _) {});
  if (vault is HostedVaultRef) {
    setHostedStatus(c, HostedConnectionStatus.connected);
  }
  await pumpEventQueue();
  return _H(c, doubles, db, clock);
}

Future<_H> _hosted(FakeVaultDb db) => _editor(db, vault: hostedPlanVault);

Future<_H> _local(FakeVaultDb db) async =>
    _editor(db, vault: LocalVaultRef((await _localVaultDir()).path));

/// "Garden plan" (a topic note holding [_base] at version 3) and "Seed list"
/// (`Peas` at version 7).
FakeVaultDb _gardenVault() => FakeVaultDb.v5()
  ..seedNote(
    id: _planId,
    title: 'Garden plan',
    content: _base,
    role: 'topic',
    version: 3,
  )
  ..seedNote(
    id: _otherId,
    title: 'Seed list',
    content: 'Peas\n',
    role: 'topic',
    version: 7,
  );

/// Another writer changes [id] on the server to [body] (and [title]) at
/// [version].
void _foreignWrite(
  FakeVaultDb db,
  String id,
  String body,
  int version, {
  String? title,
}) {
  db.db.execute('UPDATE notes SET content_md = ?, version = ? WHERE id = ?', [
    body,
    version,
    id,
  ]);
  if (title != null) {
    db.db.execute('UPDATE notes SET title = ? WHERE id = ?', [title, id]);
  }
}

/// "Garden plan" open in a non-daily conflict: the person typed [_mine]
/// while the server moved to [_theirs] at version 4.
Future<void> _plainConflict(_H h) async {
  h.ctrl.loadNote(h.stored(_planId));
  _foreignWrite(h.db, _planId, _theirs, 4);
  await h.typeAndSave(_mine);
  expect(h.state.status, SaveStatus.conflict);
}

/// "Garden plan" open with a held conflict in the queue: its save could not
/// reach the server, the server moved to [_theirs] at version 4, and the
/// retry met a line changed on both sides.
Future<void> _queuedConflict(_H h) async {
  h.ctrl.loadNote(h.stored(_planId));
  h.serverDown();
  await h.typeAndSave(_mine);
  expect(h.queued(_planId), isNotNull);
  _foreignWrite(h.db, _planId, _theirs, 4);
  await h.serverAnswers();
  expect(h.state.status, SaveStatus.conflict);
  expect(h.queued(_planId)!.heldStatus, SaveStatus.conflict);
}

void _expectServerCopy(_H h, {String title = 'Garden plan'}) {
  expect(h.state.contentMd, _theirs);
  expect(h.state.title, title);
  expect(h.state.lastSavedVersion, 4);
  expect(h.state.status, SaveStatus.clean);
  expect(h.state.errorMessage, isNull);
  expect(h.state.conflictServerText, isNull);
  expect(h.state.conflictServerVersion, isNull);
  expect(h.state.conflictHunks, isEmpty);
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  group('reloadFromServer replaces the local text (AC 4)', () {
    test('reloadFromServer after a non daily conflict shows the server text title and version clean with the conflict cleared', () async {
      final h = await _hosted(_gardenVault());
      h.ctrl.loadNote(h.stored(_planId));
      h.ctrl.onTitleChanged('Garden plans');
      _foreignWrite(h.db, _planId, _theirs, 4, title: 'Garden plan 2027');
      await h.typeAndSave(_mine);
      expect(h.state.status, SaveStatus.conflict);
      final writes = h.notes.writes.length;

      await h.ctrl.reloadFromServer();

      _expectServerCopy(h, title: 'Garden plan 2027');
      // Reloading writes nothing, and nothing is sent afterwards.
      h.clock.advance(const Duration(seconds: 5));
      await pumpEventQueue();
      expect(h.notes.writes, hasLength(writes));
      expect(h.stored(_planId).contentMd, _theirs);
      expect(h.stored(_planId).version, 4);
    });

    test('reloadFromServer on a local vault replaces the conflicted text with the stored note', () async {
      final h = await _local(_gardenVault());
      await _plainConflict(h);

      await h.ctrl.reloadFromServer();

      _expectServerCopy(h);
      expect(
        h.notes.reads.where((r) => r == 'getNote:$_planId').length,
        greaterThanOrEqualTo(2),
      );
    });

    test('reloadFromServer removes the queued save of the note and keeps the queued saves of other notes', () async {
      final h = await _hosted(_gardenVault());
      await _queuedConflict(h);
      h.c
          .read(pendingSaveQueueProvider.notifier)
          .put(
            vault: hostedPlanVault,
            noteId: _otherId,
            title: 'Seed list',
            text: 'Peas\nCarrots\n',
            baseVersion: 7,
            now: h.clock.now(),
            serverName: hostedServerName,
          );

      await h.ctrl.reloadFromServer();

      _expectServerCopy(h);
      expect(h.queued(_planId), isNull);
      expect(h.c.read(notePendingSaveProvider(_planId)), isFalse);
      final other = h.queued(_otherId);
      expect(other, isNotNull);
      expect(other!.save.text, 'Peas\nCarrots\n');
      expect(other.save.baseVersion, 7);
      // Opening the note again shows the server copy, not the queued text.
      h.ctrl.loadNote(h.stored(_otherId));
      h.ctrl.loadNote(h.stored(_planId));
      expect(h.state.contentMd, _theirs);
      expect(h.state.status, SaveStatus.clean);
    });

    test('reloadFromServer cancels a pending save debounce so no stale save is sent', () async {
      final h = await _hosted(_gardenVault());
      await _plainConflict(h);
      final writes = h.notes.writes.length;
      // The person keeps typing: a save debounce is armed.
      h.ctrl.onContentChanged('${_mine}Peas\n');

      await h.ctrl.reloadFromServer();
      h.clock.advance(const Duration(seconds: 5));
      await pumpEventQueue();

      expect(h.notes.writes, hasLength(writes));
      _expectServerCopy(h);
      expect(h.stored(_planId).contentMd, _theirs);
    });

    test('after reloadFromServer the server body is the merge base of the next conflict', () async {
      final h = await _hosted(_gardenVault());
      await _plainConflict(h);
      await h.ctrl.reloadFromServer();
      final writes = h.notes.writes.length;
      // Another writer changes the last line; the person the first.
      _foreignWrite(h.db, _planId, 'Beds\nTomatoes in pots\nBeans later\n', 5);

      await h.typeAndSave('Beds and basil\nTomatoes in pots\nBeans\n');

      expect(h.notes.writes.sublist(writes), [
        'updateNote:$_planId@4',
        'updateNote:$_planId@5',
      ]);
      expect(
        h.stored(_planId).contentMd,
        'Beds and basil\nTomatoes in pots\nBeans later\n',
      );
      expect(h.state.status, SaveStatus.clean);
      expect(h.state.lastSavedVersion, 6);
    });

    test('a reload whose server read fails keeps the local text and the queued save and a later reload replaces them', () async {
      final h = await _hosted(_gardenVault());
      await _queuedConflict(h);
      h.notes.readError = nasUnreachable();

      try {
        await h.ctrl.reloadFromServer();
      } on Object catch (_) {
        // How the failure surfaces is the caller's concern; nothing is
        // discarded.
      }

      expect(h.state.contentMd, _mine);
      expect(h.state.status, SaveStatus.conflict);
      expect(h.queued(_planId), isNotNull);
      expect(h.queued(_planId)!.save.text, _mine);

      h.notes.readError = null;
      await h.ctrl.reloadFromServer();

      _expectServerCopy(h);
      expect(h.queued(_planId), isNull);
    });

    test('a reload that lands after the editor switched notes leaves the other note untouched', () async {
      final h = await _hosted(_gardenVault());
      await _queuedConflict(h);

      final reload = h.ctrl.reloadFromServer();
      h.ctrl.loadNote(h.stored(_otherId));
      await reload;

      expect(h.ctrl.activeNoteId, _otherId);
      expect(h.state.contentMd, 'Peas\n');
      expect(h.state.title, 'Seed list');
      expect(h.state.lastSavedVersion, 7);
      expect(h.state.status, SaveStatus.clean);

      // Back on the note, a reload there replaces its text.
      h.ctrl.loadNote(h.stored(_planId));
      await h.ctrl.reloadFromServer();
      _expectServerCopy(h);
      expect(h.queued(_planId), isNull);
    });
  });
  group('reloadFromServer keeps what it does not discard (AC 4)', () {
    test(
      'a reload whose server read fails re-arms the save debounce it cancelled',
      () async {
        final h = await _hosted(_gardenVault());
        await _plainConflict(h);
        final writes = h.notes.writes.length;
        // The person keeps typing: a save debounce is armed.
        const typed = '${_mine}Peas\n';
        h.ctrl.onContentChanged(typed);
        h.notes.readError = nasUnreachable();

        await expectLater(h.ctrl.reloadFromServer(), throwsA(isA<Object>()));
        h.notes.readError = null;
        expect(h.state.contentMd, typed);
        await h.fireDebounce();

        // The save the debounce held goes after all.
        expect(h.notes.writes.sublist(writes), ['updateNote:$_planId@3']);
      },
    );

    test(
      'a reload whose server read fails arms no save when none was waiting',
      () async {
        final h = await _hosted(_gardenVault());
        await _plainConflict(h);
        final writes = h.notes.writes.length;
        h.notes.readError = nasUnreachable();

        await expectLater(h.ctrl.reloadFromServer(), throwsA(isA<Object>()));
        h.notes.readError = null;
        await h.fireDebounce();
        h.clock.advance(const Duration(seconds: 5));
        await pumpEventQueue();

        expect(h.notes.writes, hasLength(writes));
        expect(h.state.status, SaveStatus.conflict);
        expect(h.state.contentMd, _mine);
      },
    );

    test('a reload that finds no note on the server throws and keeps the text and the conflict', () async {
      final h = await _hosted(_gardenVault());
      await _plainConflict(h);
      h.db.db.execute('DELETE FROM notes WHERE id = ?', [_planId]);

      await expectLater(
        h.ctrl.reloadFromServer(),
        throwsA(isA<MemexException>()),
      );

      expect(h.state.status, SaveStatus.conflict);
      expect(h.state.contentMd, _mine);
      expect(h.state.title, 'Garden plan');
      expect(h.state.conflictServerText, _theirs);
      expect(h.ctrl.activeNoteId, _planId);
    });

    test(
      'a reload with no note open reads nothing and changes nothing',
      () async {
        final h = await _hosted(_gardenVault());
        final before = h.state;

        await h.ctrl.reloadFromServer();

        expect(h.notes.reads, isEmpty);
        expect(h.state, same(before));
        expect(h.ctrl.activeNoteId, isNull);
      },
    );

    test(
      'a reload on the virtual Today note reads nothing and keeps its text',
      () async {
        final h = await _hosted(_gardenVault());
        h.ctrl.loadNote(
          Note(
            id: const VirtualTodayTab('2026-11-30').id,
            title: 'Today',
            contentMd: '',
            frontmatter: '',
            version: 0,
            createdAt: 0,
            updatedAt: 0,
            tags: const [],
          ),
        );
        h.ctrl.onContentChanged('Water the beds.\n');
        final reads = h.notes.reads.length;

        await h.ctrl.reloadFromServer();

        expect(h.notes.reads, hasLength(reads));
        expect(h.state.contentMd, 'Water the beds.\n');
        expect(h.state.status, SaveStatus.dirty);
      },
    );
    test(
      'a reload after a non daily merged save drops the merged text mark',
      () async {
        final h = await _hosted(_gardenVault());
        h.ctrl.loadNote(h.stored(_planId));
        const merged = 'Beds and basil\nTomatoes\nBeans later\n';
        _foreignWrite(h.db, _planId, 'Beds\nTomatoes\nBeans later\n', 4);
        await h.typeAndSave('Beds and basil\nTomatoes\nBeans\n');
        expect(h.ctrl.mergedText, merged);

        await h.ctrl.reloadFromServer();

        expect(h.ctrl.mergedText, isNull);
        expect(h.state.contentMd, merged);
        expect(h.state.status, SaveStatus.clean);
      },
    );

    test('a reload after a merged save that conflicted again sends the next save plain on the server version', () async {
      final h = await _hosted(_gardenVault());
      h.ctrl.loadNote(h.stored(_planId));
      _foreignWrite(h.db, _planId, 'Beds\nTomatoes\nBeans later\n', 4);
      final gate = Completer<void>();
      final recorded = h.notes.onOutcome;
      var armed = true;
      h.notes.onOutcome = (status) {
        recorded?.call(status);
        if (armed) {
          armed = false;
          h.notes.writeGate = gate;
        }
      };
      h.ctrl.onContentChanged('Beds and basil\nTomatoes\nBeans\n');
      await h.fireDebounce();
      // Another writer saves while the merged save is in flight: it
      // conflicts, and the next save would go straight to a merge.
      const newest = 'Beds in pots\nTomatoes\nBeans later\n';
      _foreignWrite(h.db, _planId, newest, 5);
      gate.complete();
      await pumpEventQueue();
      expect(h.state.status, SaveStatus.conflict);

      await h.ctrl.reloadFromServer();
      expect(h.state.contentMd, newest);
      final reads = h.notes.reads.length;
      await h.typeAndSave('Beds in pots\nTomatoes and basil\nBeans later\n');

      expect(h.notes.writes.last, 'updateNote:$_planId@5');
      expect(h.notes.reads, hasLength(reads), reason: 'no merge refetch');
      expect(h.state.status, SaveStatus.clean);
      expect(
        h.stored(_planId).contentMd,
        'Beds in pots\nTomatoes and basil\nBeans later\n',
      );
    });
  });

  group('reloadFromServer supersedes writes of the discarded text (AC 4)', () {
    test('a save still in flight that then fails to reach the server queues nothing and leaves the server copy', () async {
      final h = await _hosted(_gardenVault());
      h.ctrl.loadNote(h.stored(_planId));
      final gate = Completer<void>();
      h.notes.writeGate = gate;
      h.ctrl.onContentChanged(_mine);
      await h.fireDebounce();
      expect(h.notes.writes, ['updateNote:$_planId@3']);

      await h.ctrl.reloadFromServer();
      expect(h.state.contentMd, _base);
      expect(h.state.status, SaveStatus.clean);
      h.serverDown();
      gate.complete();
      await pumpEventQueue();

      expect(h.queued(_planId), isNull);
      expect(h.state.contentMd, _base);
      expect(h.state.status, SaveStatus.clean);
      expect(h.state.errorMessage, isNull);
      expect(h.notes.writes, ['updateNote:$_planId@3']);
    });

    test('a save held back behind one in flight is dropped by the reload and not sent afterwards', () async {
      final h = await _hosted(_gardenVault());
      h.ctrl.loadNote(h.stored(_planId));
      final gate = Completer<void>();
      h.notes.writeGate = gate;
      h.ctrl.onContentChanged(_mine);
      await h.fireDebounce();
      // More typing: that save waits for the first one to land.
      h.ctrl.onContentChanged('${_mine}Peas\n');
      await h.fireDebounce();
      expect(h.notes.writes, ['updateNote:$_planId@3']);

      await h.ctrl.reloadFromServer();
      gate.complete();
      await pumpEventQueue();
      h.clock.advance(const Duration(seconds: 5));
      await pumpEventQueue();

      expect(h.notes.writes, ['updateNote:$_planId@3']);
      expect(h.notes.updateBodies, [_mine]);
    });

    test('a local vault save that failed after the person left the note is not shown again after the reload', () async {
      final h = await _local(_gardenVault());
      h.ctrl.loadNote(h.stored(_planId));
      _foreignWrite(h.db, _planId, _theirs, 4);
      h.ctrl.onContentChanged(_mine);
      h.ctrl.flushPendingSave();
      h.ctrl.loadNote(h.stored(_otherId));
      await pumpEventQueue();
      // Opening the note shows the held text and its conflict.
      h.ctrl.loadNote(h.stored(_planId));
      expect(h.state.contentMd, _mine);
      expect(h.state.status, SaveStatus.conflict);

      await h.ctrl.reloadFromServer();
      _expectServerCopy(h);
      h.ctrl.loadNote(h.stored(_otherId));
      h.ctrl.loadNote(h.stored(_planId));

      expect(h.state.contentMd, _theirs);
      expect(h.state.status, SaveStatus.clean);
      expect(h.state.lastSavedVersion, 4);
    });
  });

  group('reloadFromServer discards writes still in flight (AC 4)', () {
    const foreignLast = 'Beds\nTomatoes\nBeans later\n';

    test('a save in flight that meets a version conflict after the reload sends no merged write and shows the server copy', () async {
      final h = await _hosted(_gardenVault());
      h.ctrl.loadNote(h.stored(_planId));
      final gate = Completer<void>();
      h.notes.writeGate = gate;
      h.ctrl.onContentChanged(_mine);
      await h.fireDebounce();
      expect(h.notes.writes, ['updateNote:$_planId@3']);
      // Another writer changed a line the person did not: a merge would go.
      _foreignWrite(h.db, _planId, foreignLast, 4);

      await h.ctrl.reloadFromServer();
      expect(h.state.contentMd, foreignLast);
      gate.complete();
      await pumpEventQueue();
      h.clock.advance(const Duration(seconds: 5));
      await pumpEventQueue();

      expect(h.notes.writes, ['updateNote:$_planId@3']);
      expect(h.stored(_planId).contentMd, foreignLast);
      expect(h.stored(_planId).version, 4);
      expect(h.state.contentMd, foreignLast);
      expect(h.state.status, SaveStatus.clean);
      expect(h.state.lastSavedVersion, 4);
      expect(h.state.errorMessage, isNull);
      expect(h.state.conflictServerText, isNull);
      expect(h.state.conflictHunks, isEmpty);
      expect(h.queued(_planId), isNull);
    });

    test('a save in flight that meets a version conflict while the reload is still reading sends no merged write', () async {
      final h = await _hosted(_gardenVault());
      h.ctrl.loadNote(h.stored(_planId));
      final write = Completer<void>();
      h.notes.writeGate = write;
      h.ctrl.onContentChanged(_mine);
      await h.fireDebounce();
      _foreignWrite(h.db, _planId, foreignLast, 4);
      // The write conflicts and its refetch waits at the gate; the reload
      // starts reading behind it.
      final read = Completer<void>();
      h.notes.readGate = read;
      write.complete();
      await pumpEventQueue();
      final reload = h.ctrl.reloadFromServer();
      await pumpEventQueue();
      read.complete();
      await reload;
      await pumpEventQueue();
      h.clock.advance(const Duration(seconds: 5));
      await pumpEventQueue();

      expect(h.notes.writes, ['updateNote:$_planId@3']);
      expect(h.stored(_planId).contentMd, foreignLast);
      expect(h.state.contentMd, foreignLast);
      expect(h.state.status, SaveStatus.clean);
      expect(h.state.lastSavedVersion, 4);
      expect(h.state.conflictServerText, isNull);
      expect(h.queued(_planId), isNull);
    });

    test('a save that goes straight to a merge while the reload is still reading sends no merged write and leaves the server body', () async {
      final h = await _hosted(_gardenVault());
      h.ctrl.loadNote(h.stored(_planId));
      _foreignWrite(h.db, _planId, foreignLast, 4);
      final gate = Completer<void>();
      final recorded = h.notes.onOutcome;
      var armed = true;
      h.notes.onOutcome = (status) {
        recorded?.call(status);
        if (armed) {
          armed = false;
          h.notes.writeGate = gate;
        }
      };
      h.ctrl.onContentChanged('Beds and basil\nTomatoes\nBeans\n');
      await h.fireDebounce();
      // Another writer saves while the merged save is in flight: it
      // conflicts, and the next save goes straight to a merge.
      const newest = 'Beds in pots\nTomatoes\nBeans later\n';
      _foreignWrite(h.db, _planId, newest, 5);
      gate.complete();
      await pumpEventQueue();
      expect(h.state.status, SaveStatus.conflict);
      final writes = h.notes.writes.length;
      // Typed on, the save would merge cleanly onto the newest server text:
      // the person changed a line the other writers left alone.
      h.ctrl.onContentChanged('Beds\nTomatoes and basil\nBeans\n');
      final read = Completer<void>();
      h.notes.readGate = read;
      await h.fireDebounce();
      final reload = h.ctrl.reloadFromServer();
      await pumpEventQueue();
      expect(h.notes.writes, hasLength(writes), reason: 'waits for the read');
      read.complete();
      await reload;
      await pumpEventQueue();
      h.notes.readGate = null;
      h.clock.advance(const Duration(seconds: 5));
      await pumpEventQueue();

      expect(h.notes.writes, hasLength(writes));
      expect(h.stored(_planId).contentMd, newest);
      expect(h.stored(_planId).version, 5);
      expect(h.state.contentMd, newest);
      expect(h.state.status, SaveStatus.clean);
      expect(h.state.lastSavedVersion, 5);
      expect(h.state.conflictServerText, isNull);
      expect(h.queued(_planId), isNull);
    });

    test('a queued retry that meets a version conflict while the reload is still reading sends no merged write and leaves the server body', () async {
      final h = await _hosted(_gardenVault());
      h.ctrl.loadNote(h.stored(_planId));
      h.serverDown();
      await h.typeAndSave(_mine);
      _foreignWrite(h.db, _planId, foreignLast, 4);
      final gate = await _gateRetry(h);
      final writes = h.notes.writes.length;
      expect(h.notes.writes.last, 'updateNote:$_planId@3');
      // The retry conflicts and its refetch waits at the read gate; the
      // reload starts reading behind it.
      final read = Completer<void>();
      h.notes.readGate = read;
      gate.complete();
      await pumpEventQueue();
      final reload = h.ctrl.reloadFromServer();
      await pumpEventQueue();
      expect(h.notes.writes, hasLength(writes), reason: 'waits for the read');
      read.complete();
      await reload;
      await pumpEventQueue();
      h.notes.readGate = null;
      h.clock.advance(const Duration(seconds: 5));
      await pumpEventQueue();

      expect(h.notes.writes, hasLength(writes));
      expect(h.stored(_planId).contentMd, foreignLast);
      expect(h.stored(_planId).version, 4);
      expect(h.state.contentMd, foreignLast);
      expect(h.state.status, SaveStatus.clean);
      expect(h.state.lastSavedVersion, 4);
      expect(h.state.errorMessage, isNull);
      expect(h.state.conflictServerText, isNull);
      expect(h.queued(_planId), isNull);
    });

    test('a save in flight that the server took after the reload shows the text the server holds', () async {
      final h = await _hosted(_gardenVault());
      h.ctrl.loadNote(h.stored(_planId));
      final gate = Completer<void>();
      h.notes.writeGate = gate;
      h.ctrl.onContentChanged(_mine);
      await h.fireDebounce();

      await h.ctrl.reloadFromServer();
      expect(h.state.contentMd, _base);
      expect(h.state.lastSavedVersion, 3);
      gate.complete();
      await pumpEventQueue();

      expect(h.stored(_planId).contentMd, _mine);
      expect(h.stored(_planId).version, 4);
      expect(h.state.contentMd, _mine);
      expect(h.state.title, 'Garden plan');
      expect(h.state.status, SaveStatus.clean);
      expect(h.state.lastSavedVersion, 4);
      expect(h.queued(_planId), isNull);
      // The next save goes on the version the server holds.
      await h.typeAndSave('${_mine}Peas\n');
      expect(h.notes.writes.last, 'updateNote:$_planId@4');
      expect(h.state.status, SaveStatus.clean);
    });

    test('a save in flight that the server took after the reload leaves text typed since the reload alone', () async {
      final h = await _hosted(_gardenVault());
      h.ctrl.loadNote(h.stored(_planId));
      final gate = Completer<void>();
      h.notes.writeGate = gate;
      h.ctrl.onContentChanged(_mine);
      await h.fireDebounce();
      await h.ctrl.reloadFromServer();
      const typed = 'Beds\nTomatoes\nBeans\nPeas\n';
      h.ctrl.onContentChanged(typed);

      gate.complete();
      await pumpEventQueue();

      expect(h.state.contentMd, typed);
      expect(h.state.status, SaveStatus.dirty);
      expect(h.state.lastSavedVersion, 3);
    });

    test('a save in flight that fails with a server error after the reload shows no error and holds nothing', () async {
      final h = await _hosted(_gardenVault());
      h.ctrl.loadNote(h.stored(_planId));
      final gate = Completer<void>();
      h.notes.writeGate = gate;
      h.ctrl.onContentChanged(_mine);
      await h.fireDebounce();

      await h.ctrl.reloadFromServer();
      h.notes.writeError = MemexException('Garden plan could not be saved');
      gate.complete();
      await pumpEventQueue();

      expect(h.queued(_planId), isNull);
      expect(h.state.contentMd, _base);
      expect(h.state.status, SaveStatus.clean);
      expect(h.state.errorMessage, isNull);
    });

    test('a save in flight on a local vault that fails after the reload shows no error', () async {
      final h = await _local(_gardenVault());
      h.ctrl.loadNote(h.stored(_planId));
      final gate = Completer<void>();
      h.notes.writeGate = gate;
      h.ctrl.onContentChanged(_mine);
      await h.fireDebounce();

      await h.ctrl.reloadFromServer();
      h.notes.writeError = MemexException('Garden plan could not be saved');
      gate.complete();
      await pumpEventQueue();

      expect(h.state.contentMd, _base);
      expect(h.state.status, SaveStatus.clean);
      expect(h.state.errorMessage, isNull);
    });

    test('a save in flight that fails with an unexpected error after the reload shows no error and holds nothing', () async {
      final h = await _hosted(_gardenVault());
      h.ctrl.loadNote(h.stored(_planId));
      final gate = Completer<void>();
      h.notes.writeGate = gate;
      h.ctrl.onContentChanged(_mine);
      await h.fireDebounce();

      await h.ctrl.reloadFromServer();
      h.notes.writeError = StateError('garden write broke');
      gate.complete();
      await pumpEventQueue();

      expect(h.queued(_planId), isNull);
      expect(h.state.contentMd, _base);
      expect(h.state.status, SaveStatus.clean);
      expect(h.state.errorMessage, isNull);
    });

    test('a queued retry that meets a version conflict after the reload sends no merged write and holds nothing', () async {
      final h = await _hosted(_gardenVault());
      h.ctrl.loadNote(h.stored(_planId));
      h.serverDown();
      await h.typeAndSave(_mine);
      _foreignWrite(h.db, _planId, foreignLast, 4);
      final gate = await _gateRetry(h);
      final writes = h.notes.writes.length;
      expect(h.notes.writes.last, 'updateNote:$_planId@3');

      await h.ctrl.reloadFromServer();
      expect(h.state.contentMd, foreignLast);
      gate.complete();
      await pumpEventQueue();

      expect(h.notes.writes, hasLength(writes));
      expect(h.stored(_planId).contentMd, foreignLast);
      expect(h.state.contentMd, foreignLast);
      expect(h.state.status, SaveStatus.clean);
      expect(h.state.lastSavedVersion, 4);
      expect(h.state.errorMessage, isNull);
      expect(h.state.conflictServerText, isNull);
      expect(h.state.conflictHunks, isEmpty);
      expect(h.queued(_planId), isNull);
    });

    test('a queued retry that meets a line changed on both sides after the reload brings back no conflict data or queued save', () async {
      final h = await _hosted(_gardenVault());
      h.ctrl.loadNote(h.stored(_planId));
      h.serverDown();
      await h.typeAndSave(_mine);
      _foreignWrite(h.db, _planId, _theirs, 4);
      final gate = await _gateRetry(h);

      await h.ctrl.reloadFromServer();
      gate.complete();
      await pumpEventQueue();

      _expectServerCopy(h);
      expect(h.queued(_planId), isNull);
      expect(h.c.read(notePendingSaveProvider(_planId)), isFalse);
    });

    test('a queued retry that the server took after the reload shows the text the server holds and leaves no queued save', () async {
      final h = await _hosted(_gardenVault());
      h.ctrl.loadNote(h.stored(_planId));
      h.serverDown();
      await h.typeAndSave(_mine);
      final gate = await _gateRetry(h);

      await h.ctrl.reloadFromServer();
      expect(h.state.contentMd, _base);
      gate.complete();
      await pumpEventQueue();

      expect(h.stored(_planId).contentMd, _mine);
      expect(h.state.contentMd, _mine);
      expect(h.state.status, SaveStatus.clean);
      expect(h.state.lastSavedVersion, 4);
      expect(h.queued(_planId), isNull);
    });

    test('a queued retry that fails after the reload holds nothing and shows no error', () async {
      final h = await _hosted(_gardenVault());
      h.ctrl.loadNote(h.stored(_planId));
      h.serverDown();
      await h.typeAndSave(_mine);
      final gate = await _gateRetry(h);

      await h.ctrl.reloadFromServer();
      h.notes.writeError = MemexException('Garden plan could not be saved');
      gate.complete();
      await pumpEventQueue();

      expect(h.queued(_planId), isNull);
      expect(h.state.contentMd, _base);
      expect(h.state.status, SaveStatus.clean);
      expect(h.state.errorMessage, isNull);
    });
  });

  group('reloadFromServer waits and goes stale cleanly (AC 4)', () {
    test('a save debounce that comes due while the reload reads waits and is dropped when the reload replaces the text', () async {
      final h = await _hosted(_gardenVault());
      await _plainConflict(h);
      final writes = h.notes.writes.length;
      h.ctrl.onContentChanged('${_mine}Peas\n');
      final read = Completer<void>();
      h.notes.readGate = read;

      final reload = h.ctrl.reloadFromServer();
      await h.fireDebounce();
      expect(h.notes.writes, hasLength(writes), reason: 'held while reading');
      read.complete();
      await reload;
      h.clock.advance(const Duration(seconds: 5));
      await pumpEventQueue();

      expect(h.notes.writes, hasLength(writes));
      _expectServerCopy(h);
    });

    test('a save debounce that comes due while the reload reads goes again when the read fails', () async {
      final h = await _hosted(_gardenVault());
      await _plainConflict(h);
      final writes = h.notes.writes.length;
      const typed = '${_mine}Peas\n';
      h.ctrl.onContentChanged(typed);
      final read = Completer<void>();
      h.notes.readGate = read;

      final reload = expectLater(
        h.ctrl.reloadFromServer(),
        throwsA(isA<Object>()),
      );
      await h.fireDebounce();
      expect(h.notes.writes, hasLength(writes), reason: 'held while reading');
      h.notes.readError = nasUnreachable();
      read.complete();
      await reload;
      h.notes.readGate = null;
      h.notes.readError = null;
      await h.fireDebounce();

      expect(h.notes.writes.sublist(writes), ['updateNote:$_planId@3']);
      expect(h.state.contentMd, typed);
    });

    test('a save held back behind one in flight waits while the reload reads and is dropped when the reload replaces the text', () async {
      final h = await _hosted(_gardenVault());
      h.ctrl.loadNote(h.stored(_planId));
      final write = Completer<void>();
      h.notes.writeGate = write;
      h.ctrl.onContentChanged(_mine);
      await h.fireDebounce();
      h.ctrl.onContentChanged('${_mine}Peas\n');
      await h.fireDebounce();
      expect(h.notes.writes, ['updateNote:$_planId@3']);
      final read = Completer<void>();
      h.notes.readGate = read;

      final reload = h.ctrl.reloadFromServer();
      write.complete();
      await pumpEventQueue();
      expect(h.notes.writes, ['updateNote:$_planId@3'], reason: 'waits');
      read.complete();
      await reload;
      h.clock.advance(const Duration(seconds: 5));
      await pumpEventQueue();

      expect(h.notes.writes, ['updateNote:$_planId@3']);
      expect(h.state.contentMd, _mine);
      expect(h.state.status, SaveStatus.clean);
      expect(h.state.lastSavedVersion, 4);
    });

    test('savesSettled called while a reload read waits on a held back save completes once the reload replaces the text', () async {
      final h = await _hosted(_gardenVault());
      h.ctrl.loadNote(h.stored(_planId));
      final write = Completer<void>();
      h.notes.writeGate = write;
      h.ctrl.onContentChanged(_mine);
      await h.fireDebounce();
      h.ctrl.onContentChanged('${_mine}Peas\n');
      await h.fireDebounce();
      final read = Completer<void>();
      h.notes.readGate = read;
      final reload = h.ctrl.reloadFromServer();
      var settled = false;
      unawaited(
        h.ctrl.savesSettled(hostedPlanVault).then((_) => settled = true),
      );
      await pumpEventQueue();
      expect(settled, isFalse, reason: 'a save is in flight');

      write.complete();
      await pumpEventQueue();
      expect(settled, isFalse, reason: 'the held back save still waits');
      read.complete();
      await reload;
      await pumpEventQueue();

      expect(settled, isTrue);
      expect(h.notes.writes, ['updateNote:$_planId@3']);
    });

    test(
      'a save held back behind one in flight goes when the reload read fails',
      () async {
        final h = await _hosted(_gardenVault());
        h.ctrl.loadNote(h.stored(_planId));
        final write = Completer<void>();
        h.notes.writeGate = write;
        h.ctrl.onContentChanged(_mine);
        await h.fireDebounce();
        const typed = '${_mine}Peas\n';
        h.ctrl.onContentChanged(typed);
        await h.fireDebounce();
        final read = Completer<void>();
        h.notes.readGate = read;

        final reload = expectLater(
          h.ctrl.reloadFromServer(),
          throwsA(isA<Object>()),
        );
        write.complete();
        await pumpEventQueue();
        expect(h.notes.writes, ['updateNote:$_planId@3'], reason: 'waits');
        h.notes.readError = nasUnreachable();
        read.complete();
        await reload;
        h.notes.readGate = null;
        h.notes.readError = null;
        await pumpEventQueue();
        h.clock.advance(const Duration(seconds: 5));
        await pumpEventQueue();

        expect(h.notes.writes, [
          'updateNote:$_planId@3',
          'updateNote:$_planId@4',
        ]);
        expect(h.stored(_planId).contentMd, typed);
      },
    );

    test('a queued retry due while the reload reads waits and is dropped when the reload replaces the text', () async {
      final h = await _hosted(_gardenVault());
      h.ctrl.loadNote(h.stored(_planId));
      h.serverDown();
      await h.typeAndSave(_mine);
      expect(h.queued(_planId), isNotNull);
      final writes = h.notes.writes.length;
      final read = Completer<void>();
      h.notes.readGate = read;

      final reload = h.ctrl.reloadFromServer();
      await h.serverAnswers();
      expect(h.notes.writes, hasLength(writes), reason: 'waits');
      read.complete();
      await reload;
      await pumpEventQueue();

      expect(h.notes.writes, hasLength(writes));
      expect(h.stored(_planId).contentMd, _base);
      expect(h.queued(_planId), isNull);
      expect(h.state.contentMd, _base);
      expect(h.state.status, SaveStatus.clean);
    });

    test('a queued retry due while the reload reads goes when the reload read fails', () async {
      final h = await _hosted(_gardenVault());
      h.ctrl.loadNote(h.stored(_planId));
      h.serverDown();
      await h.typeAndSave(_mine);
      final writes = h.notes.writes.length;
      final read = Completer<void>();
      h.notes.readGate = read;

      final reload = expectLater(
        h.ctrl.reloadFromServer(),
        throwsA(isA<Object>()),
      );
      await h.serverAnswers();
      expect(h.notes.writes, hasLength(writes), reason: 'waits');
      h.notes.readError = MemexException('Garden plan could not be read');
      read.complete();
      await reload;
      h.notes.readGate = null;
      h.notes.readError = null;
      await pumpEventQueue();

      expect(h.notes.writes.sublist(writes), ['updateNote:$_planId@3']);
      expect(h.stored(_planId).contentMd, _mine);
      expect(h.queued(_planId), isNull);
    });

    test('a reload that lands after the editor switched notes keeps the queued save of the note', () async {
      final h = await _hosted(_gardenVault());
      await _queuedConflict(h);
      final read = Completer<void>();
      h.notes.readGate = read;

      final reload = h.ctrl.reloadFromServer();
      h.ctrl.loadNote(h.stored(_otherId));
      read.complete();
      await reload;

      final kept = h.queued(_planId);
      expect(kept, isNotNull);
      expect(kept!.save.text, _mine);
      expect(kept.save.baseVersion, 3);
      expect(kept.heldStatus, SaveStatus.conflict);
      expect(h.c.read(notePendingSaveProvider(_planId)), isTrue);
      expect(h.state.contentMd, 'Peas\n');
      expect(h.ctrl.activeNoteId, _otherId);
    });

    test('a reload that lands after the vault changed keeps the queued save and the editor text', () async {
      final h = await _hosted(_gardenVault());
      await _queuedConflict(h);
      final read = Completer<void>();
      h.notes.readGate = read;
      final elsewhere = LocalVaultRef((await _localVaultDir()).path);

      final reload = h.ctrl.reloadFromServer();
      h.c.read(currentVaultProvider.notifier).state = elsewhere;
      await pumpEventQueue();
      read.complete();
      await reload;

      final kept = h.c
          .read(pendingSaveQueueProvider)
          .where((q) => q.save.noteId == _planId)
          .toList();
      expect(kept, hasLength(1));
      expect(kept.single.save.text, _mine);
      expect(h.state.contentMd, isNot(_theirs));
      expect(h.state.lastSavedVersion, isNot(4));
    });
  });
}

/// The queued retry of the open note goes out and waits at the write gate:
/// the server answers again, its write not yet done. Returns the gate.
Future<Completer<void>> _gateRetry(_H h) async {
  final gate = Completer<void>();
  h.notes.writeGate = gate;
  await h.serverAnswers();
  return gate;
}
