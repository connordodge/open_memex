// WI #264 (B7) part 2, verify round: `EditorController.baseText`, the body
// at the editor's base version that the Mobile conflict view merges a
// no-data conflict against (lead ruling L-264b-2). It is the loaded body of
// the open note, follows the base after a save went through, stays the base
// while a conflict is open, is gone after `forgetMergeBase`, and is null
// with no note open.
//
// The notes domain is the hosted double over a FakeVaultDb / FakeMemexCli.
// Time is a FakeClock.
import 'dart:io';

import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:open_memex_app/src/db.dart';
import 'package:open_memex_app/src/state/clock.dart';
import 'package:open_memex_app/src/state/editor_controller.dart';
import 'package:open_memex_app/src/state/hosted_connection_state.dart';
import 'package:open_memex_app/src/state/pending_saves.dart';
import 'package:open_memex_app/src/state/tabs_state.dart';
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

Future<_H> _editor(FakeVaultDb db, {required VaultRef vault}) async {
  final dir = await Directory.systemTemp.createTemp('om264_basetext');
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

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  test('baseText is null while no note is open', () async {
    final h = await _hosted(_gardenVault());

    expect(h.ctrl.baseText, isNull);
  });

  test('baseText is the loaded body of the open note on its version', () async {
    final h = await _hosted(_gardenVault());

    h.ctrl.loadNote(h.stored(_planId));

    expect(h.state.lastSavedVersion, 3);
    expect(h.ctrl.baseText, _base);
  });

  test('baseText follows a save that went through to the saved body', () async {
    final h = await _hosted(_gardenVault());
    h.ctrl.loadNote(h.stored(_planId));

    await h.typeAndSave(_mine);

    expect(h.state.status, SaveStatus.clean);
    expect(h.state.lastSavedVersion, 4);
    expect(h.ctrl.baseText, _mine);
  });

  test('baseText stays the body the conflicting edit started from', () async {
    final h = await _hosted(_gardenVault());
    h.ctrl.loadNote(h.stored(_planId));
    _foreignWrite(h.db, _planId, _theirs, 4);

    await h.typeAndSave(_mine);

    expect(h.state.status, SaveStatus.conflict);
    expect(h.state.lastSavedVersion, 3);
    expect(h.ctrl.baseText, _base);
  });

  test('baseText is null once the merge base is forgotten', () async {
    final h = await _hosted(_gardenVault());
    h.ctrl.loadNote(h.stored(_planId));
    expect(h.ctrl.baseText, _base);

    h.ctrl.forgetMergeBase();

    expect(h.ctrl.baseText, isNull);
  });

  test('baseText is the other note after the editor moved to it', () async {
    final h = await _hosted(_gardenVault());
    h.ctrl.loadNote(h.stored(_planId));

    h.ctrl.loadNote(h.stored(_otherId));

    expect(h.state.lastSavedVersion, 7);
    expect(h.ctrl.baseText, 'Peas\n');
  });
}
