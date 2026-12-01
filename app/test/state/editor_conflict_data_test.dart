// WI #264 (Spec #248 Req 45, D12) part 1: the conflict data on the editor
// state. `EditorStateValue` carries `conflictServerText`,
// `conflictServerVersion` and `conflictHunks` while its status is conflict:
// a non-daily save that meets a line changed on both sides puts the
// refetched server body, its version and the merge's hunks there, and any
// `copyWith` whose resulting status is not conflict clears them. A daily
// note's conflict still merges the agent blocks in and leaves no conflict
// data (AC 11, unit part).
//
// The notes domain is the hosted double (`HostedNotesAccess`) over a
// FakeVaultDb / FakeMemexCli that writes like `memex update` (a
// version_conflict unless the expected version is the stored one), on a
// local or a hosted vault. Time is a FakeClock.
import 'dart:async';
import 'dart:io';

import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:open_memex_app/src/db.dart';
import 'package:open_memex_app/src/editor/conflict_merge.dart';
import 'package:open_memex_app/src/editor/segments.dart';
import 'package:open_memex_app/src/state/clock.dart';
import 'package:open_memex_app/src/state/editor_controller.dart';
import 'package:open_memex_app/src/state/hosted_connection_state.dart';
import 'package:open_memex_app/src/state/pending_saves.dart';
import 'package:open_memex_app/src/state/tabs_state.dart';
import 'package:open_memex_app/src/state/ui_state_store.dart';
import 'package:open_memex_app/src/state/vault_access_state.dart';
import 'package:open_memex_app/src/state/vault_state.dart';

import '../support/daily_seed.dart';
import '../support/fake_clock.dart';
import '../support/fake_memex_cli.dart';
import '../support/fake_vault_db.dart';
import '../support/hosted_notes_fakes.dart';
import '../support/today_cli_fakes.dart';

const _planId = '01J9PLAN0000000000000000264';
const _dailyId = '01J9DAILY000000000000000264';
const _today = '2026-11-30';

/// The body "Garden plan" is loaded with (the merge base).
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

/// A folder for a local vault; deleted after the UI state store's writes.
Future<Directory> _localVaultDir() async {
  final dir = await Directory.systemTemp.createTemp('om264_local');
  addTearDown(() async {
    await UiStateStore(vaultPath: dir.path).flush();
    if (dir.existsSync()) dir.deleteSync(recursive: true);
  });
  return dir;
}

Future<_H> _editor(FakeVaultDb db, {required VaultRef vault}) async {
  final dir = await Directory.systemTemp.createTemp('om264_conflict');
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

Future<_H> _local(FakeVaultDb db) async =>
    _editor(db, vault: LocalVaultRef((await _localVaultDir()).path));

Future<_H> _hosted(FakeVaultDb db) => _editor(db, vault: hostedPlanVault);

/// "Garden plan", a topic note holding [_base] at version 3.
FakeVaultDb _gardenVault() => FakeVaultDb.v5()
  ..seedNote(
    id: _planId,
    title: 'Garden plan',
    content: _base,
    role: 'topic',
    version: 3,
  );

/// Another writer changes [id] on the server to [body] at [version].
void _foreignWrite(FakeVaultDb db, String id, String body, int version) {
  db.db.execute('UPDATE notes SET content_md = ?, version = ? WHERE id = ?', [
    body,
    version,
    id,
  ]);
}

typedef _HunkView = ({
  int localStart,
  int localEnd,
  int serverStart,
  int serverEnd,
  String yours,
  String theirs,
});

_HunkView _view(ConflictHunk h) => (
  localStart: h.localStart,
  localEnd: h.localEnd,
  serverStart: h.serverStart,
  serverEnd: h.serverEnd,
  yours: h.yours,
  theirs: h.theirs,
);

/// The one hunk of [_mine] against [_theirs] (or [theirsLine]).
_HunkView _tomatoHunk([String theirsLine = 'Tomatoes in pots\n']) => (
  localStart: 1,
  localEnd: 2,
  serverStart: 1,
  serverEnd: 2,
  yours: 'Tomatoes and basil\n',
  theirs: theirsLine,
);

/// A conflict state built from run-time values.
EditorStateValue _inConflict() {
  final serverText = ['Beds', 'Tomatoes in pots', 'Beans', ''].join('\n');
  final version = serverText.split('\n').length + 1;
  return EditorStateValue(
    title: 'Garden plan',
    contentMd: _mine,
    status: SaveStatus.conflict,
    errorMessage: 'update failed: version conflict',
    lastSavedVersion: 3,
    conflictServerText: serverText,
    conflictServerVersion: version,
    conflictHunks: [
      ConflictHunk(
        localStart: 1,
        localEnd: 2,
        serverStart: 1,
        serverEnd: 2,
        yours: 'Tomatoes and basil\n',
        theirs: 'Tomatoes in pots\n',
      ),
    ],
  );
}

/// Holds the next write that follows a failed (version conflict) write: the
/// merged save of a conflict, so the person can type while it is in flight.
/// Returns the completer that lets it go.
Completer<void> _holdMergedSave(_H h) {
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
  return gate;
}

const _foreignLast = 'Beds\nTomatoes\nBeans later\n';
const _mineFirst = 'Beds and basil\nTomatoes\nBeans\n';
const _mergedBody = 'Beds and basil\nTomatoes\nBeans later\n';

void _expectNoConflictData(EditorStateValue s) {
  expect(s.conflictServerText, isNull);
  expect(s.conflictServerVersion, isNull);
  expect(s.conflictHunks, isEmpty);
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  group('EditorStateValue conflict data (AC 3)', () {
    test('a new editor state has no conflict data', () {
      _expectNoConflictData(
        const EditorStateValue(
          title: 'Garden plan',
          contentMd: _base,
          status: SaveStatus.clean,
        ),
      );
    });

    for (final (name, status) in [
      (
        'a copyWith that moves the status from conflict to idle clears the conflict data',
        SaveStatus.idle,
      ),
      (
        'a copyWith that moves the status from conflict to dirty clears the conflict data',
        SaveStatus.dirty,
      ),
      (
        'a copyWith that moves the status from conflict to saving clears the conflict data',
        SaveStatus.saving,
      ),
      (
        'a copyWith that moves the status from conflict to clean clears the conflict data',
        SaveStatus.clean,
      ),
      (
        'a copyWith that moves the status from conflict to error clears the conflict data',
        SaveStatus.error,
      ),
    ]) {
      test(name, () {
        final conflict = _inConflict();
        // Staying in conflict keeps the data (both arms of the rule).
        final stays = conflict.copyWith(errorMessage: 'still');
        expect(stays.conflictServerText, _theirs);
        expect(stays.conflictServerVersion, 5);
        expect(stays.conflictHunks.map(_view), [_tomatoHunk()]);

        final left = conflict.copyWith(status: status);
        expect(left.status, status);
        _expectNoConflictData(left);

        // Conflict data given along with a status that is not conflict is
        // not kept either.
        final given = conflict.copyWith(
          status: status,
          conflictServerText: 'Beds\n',
          conflictServerVersion: 11,
          conflictHunks: conflict.conflictHunks,
        );
        _expectNoConflictData(given);
      });
    }

    test('a copyWith that stays in conflict keeps the conflict data unless replaced', () {
      final conflict = _inConflict();
      final same = conflict.copyWith(status: SaveStatus.conflict);
      expect(same.conflictServerText, _theirs);
      expect(same.conflictServerVersion, 5);
      expect(same.conflictHunks.map(_view), [_tomatoHunk()]);

      final typed = conflict.copyWith(contentMd: '${_mine}Peas\n');
      expect(typed.conflictServerText, _theirs);
      expect(typed.conflictServerVersion, 5);

      final replaced = conflict.copyWith(
        conflictServerText: 'Beds\nTomatoes gone\nBeans\n',
        conflictServerVersion: 6,
        conflictHunks: const [],
      );
      expect(replaced.conflictServerText, 'Beds\nTomatoes gone\nBeans\n');
      expect(replaced.conflictServerVersion, 6);
      expect(replaced.conflictHunks, isEmpty);
      // The other fields are untouched.
      expect(replaced.contentMd, _mine);
      expect(replaced.lastSavedVersion, 3);
      expect(replaced.errorMessage, 'update failed: version conflict');
    });

    test('a copyWith with clearConflict clears the conflict data while the status stays conflict', () {
      final conflict = _inConflict();

      final cleared = conflict.copyWith(
        errorMessage: 'update failed: version conflict',
        clearConflict: true,
      );
      expect(cleared.status, SaveStatus.conflict);
      expect(cleared.errorMessage, 'update failed: version conflict');
      expect(cleared.contentMd, _mine);
      _expectNoConflictData(cleared);

      // Data given along with the flag is not kept either, and leaving the
      // flag off (its default) keeps the data.
      final given = conflict.copyWith(
        conflictServerText: 'Beds\n',
        conflictServerVersion: 11,
        clearConflict: true,
      );
      _expectNoConflictData(given);
      final kept = conflict.copyWith(clearConflict: false);
      expect(kept.conflictServerText, _theirs);
      expect(kept.conflictServerVersion, 5);
      expect(kept.conflictHunks.map(_view), [_tomatoHunk()]);
    });

    test(
      'a copyWith that enters conflict takes the conflict data it is given',
      () {
        const dirty = EditorStateValue(
          title: 'Garden plan',
          contentMd: _mine,
          status: SaveStatus.dirty,
          lastSavedVersion: 3,
        );
        final hunks = _inConflict().conflictHunks;
        final entered = dirty.copyWith(
          status: SaveStatus.conflict,
          conflictServerText: _theirs,
          conflictServerVersion: 4,
          conflictHunks: hunks,
        );
        expect(entered.status, SaveStatus.conflict);
        expect(entered.conflictServerText, _theirs);
        expect(entered.conflictServerVersion, 4);
        expect(entered.conflictHunks.map(_view), [_tomatoHunk()]);
      },
    );
  });

  group('a non-daily overlap carries the conflict data (AC 3)', () {
    test('a non daily overlap on a local vault puts the server text version and hunks on the conflict state', () async {
      final h = await _local(_gardenVault());
      h.ctrl.loadNote(h.stored(_planId));
      _foreignWrite(h.db, _planId, _theirs, 4);

      await h.typeAndSave(_mine);

      expect(h.state.status, SaveStatus.conflict);
      expect(h.state.contentMd, _mine);
      expect(h.state.lastSavedVersion, 3);
      expect(h.state.conflictServerText, _theirs);
      expect(h.state.conflictServerVersion, 4);
      expect(h.state.conflictHunks.map(_view), [_tomatoHunk()]);
      // Nothing saved.
      expect(h.stored(_planId).contentMd, _theirs);
    });

    test('a non daily overlap on a hosted vault puts the server text version and hunks on the conflict state', () async {
      final h = await _hosted(_gardenVault());
      h.ctrl.loadNote(h.stored(_planId));
      _foreignWrite(h.db, _planId, _theirs, 4);

      await h.typeAndSave(_mine);

      expect(h.state.status, SaveStatus.conflict);
      expect(h.state.contentMd, _mine);
      expect(h.state.conflictServerText, _theirs);
      expect(h.state.conflictServerVersion, 4);
      expect(h.state.conflictHunks.map(_view), [_tomatoHunk()]);
      expect(h.notes.updatesOf(_planId), ['updateNote:$_planId@3']);
      expect(h.stored(_planId).contentMd, _theirs);
    });

    test('typing on in a conflict that still overlaps refreshes the conflict data from the newest server text on the next save', () async {
      final h = await _local(_gardenVault());
      h.ctrl.loadNote(h.stored(_planId));
      _foreignWrite(h.db, _planId, _theirs, 4);
      await h.typeAndSave(_mine);
      expect(h.state.conflictServerVersion, 4);

      const newer = 'Beds\nTomatoes in pots by the shed\nBeans\n';
      _foreignWrite(h.db, _planId, newer, 5);
      await h.typeAndSave('Beds\nTomatoes and basil\nBeans\nPeas\n');

      expect(h.state.status, SaveStatus.conflict);
      expect(h.state.conflictServerText, newer);
      expect(h.state.conflictServerVersion, 5);
      expect(h.state.conflictHunks.map(_view), [
        _tomatoHunk('Tomatoes in pots by the shed\n'),
      ]);
      expect(h.stored(_planId).contentMd, newer);
    });

    test('a conflict where no merge is tried carries no data from the conflict before it', () async {
      final h = await _hosted(_gardenVault());
      h.ctrl.loadNote(h.stored(_planId));
      _foreignWrite(h.db, _planId, _theirs, 4);
      await h.typeAndSave(_mine);
      expect(h.state.status, SaveStatus.conflict);
      expect(h.state.conflictServerText, _theirs);

      // The person renames the note while another writer renamed it too:
      // the conflict stands without a merge.
      h.ctrl.onTitleChanged('Garden plans');
      _foreignWrite(h.db, _planId, _theirs, 5);
      h.db.db.execute('UPDATE notes SET title = ? WHERE id = ?', [
        'Garden plan 2027',
        _planId,
      ]);
      await h.fireDebounce();

      expect(h.state.status, SaveStatus.conflict);
      _expectNoConflictData(h.state);
    });

    test(
      'a save that merges after a conflict clears the conflict data',
      () async {
        final h = await _local(_gardenVault());
        h.ctrl.loadNote(h.stored(_planId));
        _foreignWrite(h.db, _planId, _theirs, 4);
        await h.typeAndSave(_mine);
        expect(h.state.conflictServerText, _theirs);

        // The person moves their change off the line the server changed.
        await h.typeAndSave('Beds and basil\nTomatoes\nBeans\n');

        expect(h.state.status, SaveStatus.clean);
        expect(
          h.stored(_planId).contentMd,
          'Beds and basil\nTomatoes in pots\nBeans\n',
        );
        _expectNoConflictData(h.state);
      },
    );

    test('a queued retry that meets a line changed on both sides puts the server text and version on the open conflict state', () async {
      final h = await _hosted(_gardenVault());
      h.ctrl.loadNote(h.stored(_planId));
      h.serverDown();
      await h.typeAndSave(_mine);
      expect(
        h.c
            .read(pendingSaveQueueProvider)
            .where((q) => q.save.noteId == _planId),
        hasLength(1),
      );
      _foreignWrite(h.db, _planId, _theirs, 4);

      await h.serverAnswers();

      expect(h.state.status, SaveStatus.conflict);
      expect(h.state.contentMd, _mine);
      expect(h.state.conflictServerText, _theirs);
      expect(h.state.conflictServerVersion, 4);
      expect(h.state.conflictHunks.map(_view), [_tomatoHunk()]);
      expect(h.stored(_planId).contentMd, _theirs);
    });
    test('text typed during a non daily merged save on a line the server changed puts the merged body and its version on the conflict state', () async {
      final h = await _hosted(_gardenVault());
      h.ctrl.loadNote(h.stored(_planId));
      _foreignWrite(h.db, _planId, _foreignLast, 4);
      final gate = _holdMergedSave(h);
      h.ctrl.onContentChanged(_mineFirst);
      await h.fireDebounce();
      // The merged save is in flight; the person types over the line the
      // server changed.
      const typed = 'Beds and basil\nTomatoes\nBeans mine\n';
      h.ctrl.onContentChanged(typed);

      gate.complete();
      await pumpEventQueue();

      expect(h.stored(_planId).contentMd, _mergedBody);
      expect(h.state.status, SaveStatus.conflict);
      expect(h.state.contentMd, typed);
      expect(h.state.conflictServerText, _mergedBody);
      expect(h.state.conflictServerVersion, 5);
      expect(h.state.conflictHunks.map(_view), [
        (
          localStart: 2,
          localEnd: 3,
          serverStart: 2,
          serverEnd: 3,
          yours: 'Beans mine\n',
          theirs: 'Beans later\n',
        ),
      ]);
    });

    test('a save that goes straight to the merge and meets a line changed on both sides puts the newest server text version and hunks on the conflict state', () async {
      final h = await _hosted(_gardenVault());
      h.ctrl.loadNote(h.stored(_planId));
      _foreignWrite(h.db, _planId, _foreignLast, 4);
      final gate = _holdMergedSave(h);
      h.ctrl.onContentChanged(_mineFirst);
      await h.fireDebounce();
      // While the merged save is in flight another writer changes the line
      // the person changed: the merged save conflicts and the next save goes
      // straight to a merge.
      const newest = 'Beds in pots\nTomatoes\nBeans later\n';
      _foreignWrite(h.db, _planId, newest, 5);
      gate.complete();
      await pumpEventQueue();
      expect(h.state.status, SaveStatus.conflict);
      expect(h.state.conflictServerText, isNull);

      await h.fireDebounce();

      expect(h.state.status, SaveStatus.conflict);
      expect(h.state.contentMd, _mineFirst);
      expect(h.state.conflictServerText, newest);
      expect(h.state.conflictServerVersion, 5);
      expect(h.state.conflictHunks.map(_view), [
        (
          localStart: 0,
          localEnd: 1,
          serverStart: 0,
          serverEnd: 1,
          yours: 'Beds and basil\n',
          theirs: 'Beds in pots\n',
        ),
      ]);
      expect(h.stored(_planId).contentMd, newest);
    });

    test('a queued retry whose merged save meets text typed on a line the server changed puts the merged body and its version on the open conflict state', () async {
      final h = await _hosted(_gardenVault());
      h.ctrl.loadNote(h.stored(_planId));
      h.serverDown();
      await h.typeAndSave(_mineFirst);
      _foreignWrite(h.db, _planId, _foreignLast, 4);
      final gate = _holdMergedSave(h);
      h.notes
        ..writeError = null
        ..commitBeforeError = false;
      setHostedStatus(h.c, HostedConnectionStatus.connected);
      await pumpEventQueue();
      // The retry's merged save is in flight; the person types over the line
      // the server changed.
      const typed = 'Beds and basil\nTomatoes\nBeans mine\n';
      h.ctrl.onContentChanged(typed);

      gate.complete();
      await pumpEventQueue();

      expect(h.stored(_planId).contentMd, _mergedBody);
      expect(h.state.status, SaveStatus.conflict);
      expect(h.state.contentMd, typed);
      expect(h.state.conflictServerText, _mergedBody);
      expect(h.state.conflictServerVersion, 5);
      expect(h.state.conflictHunks.map(_view), [
        (
          localStart: 2,
          localEnd: 3,
          serverStart: 2,
          serverEnd: 3,
          yours: 'Beans mine\n',
          theirs: 'Beans later\n',
        ),
      ]);
    });

    test('a queued retry that fails to reach the server again keeps no conflict data', () async {
      final h = await _hosted(_gardenVault());
      h.ctrl.loadNote(h.stored(_planId));
      h.serverDown();
      await h.typeAndSave(_mine);
      expect(h.state.status, isNot(SaveStatus.conflict));

      setHostedStatus(h.c, HostedConnectionStatus.connected);
      await pumpEventQueue();

      expect(h.state.status, isNot(SaveStatus.conflict));
      _expectNoConflictData(h.state);
    });
  });

  group('a daily note conflict merges with no conflict data (AC 11)', () {
    test('a daily note conflict merges the agent blocks in and leaves no conflict data', () async {
      final db = FakeVaultDb.v5()
        ..seedDailyNote(_today, id: _dailyId, version: 3);
      db.db.execute('UPDATE notes SET content_md = ? WHERE id = ?', [
        assembleDailyBody('Seed order\n', const []),
        _dailyId,
      ]);
      db.seedBlock(_dailyId, 'p-seed', ord: 0, text: 'Seed order');
      final h = await _local(db);
      h.ctrl.loadNote(h.stored(_dailyId));
      // The agent appends a block behind the editor's back.
      db.db.execute(
        'UPDATE notes SET content_md = ?, version = 4 WHERE id = ?',
        [
          assembleDailyBody('Seed order\nAgent watered the beds.\n', const []),
          _dailyId,
        ],
      );
      db.seedBlock(
        _dailyId,
        'a-water',
        ord: 1,
        text: 'Agent watered the beds.',
        source: 'agent',
        createdVersion: 4,
      );

      await h.typeAndSave(
        assembleDailyBody('Seed order\nBuy compost.\n', const []),
      );

      final stored = h.stored(_dailyId).contentMd;
      expect(stored, contains('Buy compost.'));
      expect(stored, contains('Agent watered the beds.'));
      expect(h.state.status, SaveStatus.clean);
      expect(h.state.errorMessage, isNull);
      _expectNoConflictData(h.state);
    });
  });
}
