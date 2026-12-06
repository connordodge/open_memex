// WI #361 (A7, Spec #349 R21, D5, ruling D15): `createMindMap`, the one
// mind map create path (the desktop new-map tab and the phone, C3 #373):
// exactly one `addNote(title, contentMd: '', role: 'mind-map')` (`memex add
// --title T --role mind-map` with an empty body on stdin), one
// `vaultRevisionProvider` bump, the new id back. A refused create reaches
// the caller unchanged and bumps nothing.
//
// Seams: a LocalVaultAccess over a FakeVaultDb and a FakeMemexCli whose
// `add` stores the note; the notes domain records each `addNote`.
import 'dart:convert';

import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:open_memex_app/src/memex_cli.dart';
import 'package:open_memex_app/src/mind_map/mind_map_document.dart';
import 'package:open_memex_app/src/state/clock.dart';
import 'package:open_memex_app/src/state/mind_map_create.dart';
import 'package:open_memex_app/src/state/mind_map_support.dart';
import 'package:open_memex_app/src/state/ui_state_store.dart';
import 'package:open_memex_app/src/state/vault_access_state.dart';
import 'package:open_memex_app/src/state/vault_state.dart';

import '../support/editor_access_doubles.dart';
import '../support/fake_clock.dart';
import '../support/fake_memex_cli.dart';
import '../support/fake_vault_db.dart';

const _vaultPath = '/vaults/My Vault';
const _newId = '01J9NEWMAP0000000000000361';

const _roleRefusal =
    "error: invalid value 'mind-map' for '--role <ROLE>'\n"
    '  [possible values: daily, topic]\n';

class _Rig {
  _Rig() {
    db = FakeVaultDb.v5();
    addTearDown(db.close);
    cli = FakeMemexCli()
      ..on('add', (call) {
        if (refuseRole) return FakeMemexCli.failure(_roleRefusal, exitCode: 2);
        final title = call.flag('title') ?? '';
        if (db.db.select('SELECT 1 FROM notes WHERE title = ?', [
          title,
        ]).isNotEmpty) {
          return FakeMemexCli.error(
            'title_conflict',
            'title conflicts with existing note 01J9OLD: $title',
            {'attempted_title': title},
          );
        }
        db.seedNote(
          id: _newId,
          title: title,
          content: call.stdinBody ?? '',
          frontmatter: jsonEncode({'role': ?call.flag('role')}),
        );
        return FakeMemexCli.ok('Created note "$title"\nnote_id: $_newId\n');
      });
    doubles = EditorVaultDoubles(notesDb: db, dailyDb: db, cli: cli);
    container = ProviderContainer(
      overrides: [
        currentVaultProvider.overrideWith(
          (_) => const LocalVaultRef(_vaultPath),
        ),
        vaultDbProvider.overrideWithValue(db),
        memexCliProvider.overrideWithValue(cli),
        clockProvider.overrideWithValue(FakeClock()),
        uiStateStoreProvider.overrideWithValue(null),
        vaultAccessProvider.overrideWith((_) => doubles.build(_vaultPath)),
      ],
    );
    addTearDown(container.dispose);
    container.listen(vaultRevisionProvider, (_, next) => revisions.add(next));
  }

  late final FakeVaultDb db;
  late final FakeMemexCli cli;
  late final EditorVaultDoubles doubles;
  late final ProviderContainer container;
  bool refuseRole = false;

  /// Each new `vaultRevisionProvider` value.
  final revisions = <int>[];

  Future<String> create(String title) => createMindMap(
    container.read(vaultAccessProvider)!.notes,
    title,
    container: container,
  );
}

void main() {
  test('createMindMap makes exactly one addNote with role mind-map and an empty body and bumps the vault revision once', () async {
    final rig = _Rig();
    final before = rig.container.read(vaultRevisionProvider);

    final id = await rig.create('Trip to Lisbon');

    expect(id, _newId);
    expect(rig.doubles.notes.writes, ['addNote:Trip to Lisbon:mind-map']);
    final add = rig.cli.callsFor('add').single;
    expect(add.flag('title'), 'Trip to Lisbon');
    expect(add.flag('role'), mindMapRole);
    expect(add.stdinBody, '', reason: 'R21, D5: an empty body');
    expect(add.args, isNot(contains('--tags')));
    expect(rig.container.read(vaultRevisionProvider), before + 1);
    expect(rig.revisions, [before + 1], reason: 'one bump');
    final note = rig.db.getNote(_newId)!;
    expect(note.title, 'Trip to Lisbon');
    expect(note.contentMd, '');
    expect(note.role, mindMapRole);
  });

  test('createMindMap passes a title_conflict refusal to the caller and bumps nothing', () async {
    final rig = _Rig();
    rig.db.seedNote(id: '01J9OLD', title: 'Garden plan');
    final title = ['Garden', 'plan'].join(' ');

    await expectLater(
      rig.create(title),
      throwsA(
        isA<MemexException>().having((e) => e.code, 'code', 'title_conflict'),
      ),
    );

    expect(rig.cli.callsFor('add'), hasLength(1));
    expect(rig.revisions, isEmpty);
  });

  test('createMindMap passes an older CLI role refusal to the caller unchanged and bumps nothing', () async {
    final rig = _Rig()..refuseRole = true;

    Object? error;
    try {
      await rig.create('Trip to Lisbon');
    } catch (e) {
      error = e;
    }

    expect(error, isA<MemexException>());
    expect(isMindMapUnsupported(error! as MemexException), isTrue);
    expect(rig.cli.callsFor('add'), hasLength(1));
    expect(rig.revisions, isEmpty);
    expect(rig.db.getNote(_newId), isNull);
  });
}
