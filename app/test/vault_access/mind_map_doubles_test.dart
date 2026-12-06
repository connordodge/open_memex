// WI #365 (B3, ruling D8): the shared notes doubles record the `mindMap` of
// every `updateNote` (`updateMindMaps`, beside `updateBodies`): null for a
// text-only save, the map for a save that sent one. Later WIs (B4) count
// calls on them.
import 'package:flutter_test/flutter_test.dart';

import '../support/editor_access_doubles.dart';
import '../support/fake_vault_db.dart';
import '../support/hosted_notes_fakes.dart' as hosted;
import '../support/vault_access_writes.dart';

const _wi365Vault = '/vaults/My Vault';

FakeVaultDb _wi365Db() {
  final db = FakeVaultDb.v5();
  addTearDown(db.close);
  return db;
}

void main() {
  test('EditorNotesAccess updateMindMaps records null for a text-only save and the map for a map save', () async {
    final cli = vaultAccessSampleCli();
    final notes = EditorNotesAccess(
      vaultPath: _wi365Vault,
      db: _wi365Db(),
      cli: cli,
    );

    await notes.updateNote(
      noteId: 'n-70',
      expectedVersion: 1,
      contentMd: 'plain text save',
    );
    await notes.updateNote(
      noteId: 'n-70',
      expectedVersion: 2,
      contentMd: '- Central\n',
      mindMap: {'layout': 'right'},
    );

    expect(notes.updateBodies, ['plain text save', '- Central\n']);
    expect(notes.updateMindMaps, [
      null,
      {'layout': 'right'},
    ]);
    // The double still writes through the CLI, mind map included.
    final [text, map] = cli.callsFor('update');
    expect(text.hasFlag('mind-map-json'), isFalse);
    expect(map.flag('mind-map-json'), '{"layout":"right"}');
  });

  test('EditorNotesAccess records the mind map of a save that fails', () async {
    final notes = EditorNotesAccess(
      vaultPath: _wi365Vault,
      db: _wi365Db(),
      cli: vaultAccessSampleCli(),
    )..writeError = unreachableNas;

    await expectLater(
      notes.updateNote(
        noteId: 'n-70',
        expectedVersion: 1,
        contentMd: '- Central\n',
        mindMap: {
          'collapsed': [<int>[]],
        },
      ),
      throwsA(unreachableNas),
    );

    expect(notes.updateMindMaps, [
      {
        'collapsed': [<int>[]],
      },
    ]);
  });

  test('hosted HostedNotesAccess fake updateMindMaps records null for a text-only save and the map for a map save', () async {
    final cli = vaultAccessSampleCli();
    final notes = hosted.HostedNotesAccess(
      vaultPath: _wi365Vault,
      vault: _wi365Db(),
      cli: cli,
    );

    await notes.updateNote(
      noteId: 'n-70',
      expectedVersion: 1,
      contentMd: '- Central\n',
      mindMap: {'layout': 'balanced'},
    );
    await notes.updateNote(
      noteId: 'n-70',
      expectedVersion: 2,
      title: 'Trip ideas',
      contentMd: 'plain text save',
    );

    expect(notes.updateBodies, ['- Central\n', 'plain text save']);
    expect(notes.updateTitles, [null, 'Trip ideas']);
    expect(notes.updateMindMaps, [
      {'layout': 'balanced'},
      null,
    ]);
    final [map, text] = cli.callsFor('update');
    expect(map.flag('mind-map-json'), '{"layout":"balanced"}');
    expect(text.hasFlag('mind-map-json'), isFalse);
  });
}
