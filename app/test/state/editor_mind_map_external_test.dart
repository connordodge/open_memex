// WI #366 (B4, Spec #349 TD6, R53; D9, L22): changes this device did not
// send. `serverChanged` on a clean editor applies the server's body, title
// and `mind_map` (bases too) and bumps `externalRevision` once when any of
// the three differs from what the editor showed; a version-only change moves
// `lastSavedVersion` alone; a dirty editor applies nothing. `reloadFromServer`
// replaces `mindMap` and `baseMindMap` with the server's and bumps once when
// body, title or `mind_map` differ from what the editor showed.
import 'package:flutter_test/flutter_test.dart';
import 'package:open_memex_app/src/state/editor_controller.dart';

import '../support/editor_mind_map_rig.dart';
import '../support/fake_vault_db.dart';

/// One external change of [wi366MapId] at version 4: what it stores and
/// what the editor shows after applying it.
typedef _Change = ({
  String name,
  void Function(FakeVaultDb db) write,
  String body,
  String title,
  Map<String, Object?>? mindMap,
});

final List<_Change> _serverChangedCases = [
  (
    name: 'serverChanged on a clean editor applies a body-only change and bumps externalRevision once',
    write: (db) => wi366ForeignWrite(
      db,
      wi366MapId,
      version: 4,
      body: 'Getting there\nWhere to stay\nWhat to pack\nBudget\n',
    ),
    body: 'Getting there\nWhere to stay\nWhat to pack\nBudget\n',
    title: 'Trip plan',
    mindMap: {'layout': 'right'},
  ),
  (
    name: 'serverChanged on a clean editor applies a title-only change and bumps externalRevision once',
    write: (db) =>
        wi366ForeignWrite(db, wi366MapId, version: 4, title: 'Road trip'),
    body: wi366MapBody,
    title: 'Road trip',
    mindMap: {'layout': 'right'},
  ),
  (
    name: 'serverChanged on a clean editor applies a mind_map-only change and bumps externalRevision once',
    write: (db) => wi366ForeignWrite(
      db,
      wi366MapId,
      version: 4,
      mindMapJson: '{"layout":"balanced"}',
    ),
    body: wi366MapBody,
    title: 'Trip plan',
    mindMap: {'layout': 'balanced'},
  ),
  (
    name: 'serverChanged on a clean editor applies a dropped mind_map and bumps externalRevision once',
    write: (db) =>
        wi366ForeignWrite(db, wi366MapId, version: 4, dropMindMap: true),
    body: wi366MapBody,
    title: 'Trip plan',
    mindMap: null,
  ),
];

final List<_Change> _reloadCases = [
  (
    name: 'reloadFromServer after a server body change takes the server mind_map and bumps externalRevision once',
    write: (db) => wi366ForeignWrite(
      db,
      wi366MapId,
      version: 4,
      body: 'Getting there\nWhat to pack\n',
    ),
    body: 'Getting there\nWhat to pack\n',
    title: 'Trip plan',
    mindMap: {'layout': 'right'},
  ),
  (
    name: 'reloadFromServer after a server title change takes the server mind_map and bumps externalRevision once',
    write: (db) =>
        wi366ForeignWrite(db, wi366MapId, version: 4, title: 'Road trip'),
    body: wi366MapBody,
    title: 'Road trip',
    mindMap: {'layout': 'right'},
  ),
  (
    name: 'reloadFromServer after a server mind_map change takes the server mind_map and bumps externalRevision once',
    write: (db) => wi366ForeignWrite(
      db,
      wi366MapId,
      version: 4,
      mindMapJson: '{"layout":"left"}',
    ),
    body: wi366MapBody,
    title: 'Trip plan',
    mindMap: {'layout': 'left'},
  ),
  (
    name: 'reloadFromServer after the server dropped mind_map clears mindMap and bumps externalRevision once',
    write: (db) =>
        wi366ForeignWrite(db, wi366MapId, version: 4, dropMindMap: true),
    body: wi366MapBody,
    title: 'Trip plan',
    mindMap: null,
  ),
];

void _expectShows(EditorStateValue s, _Change c, {required int version}) {
  expect(s.contentMd, c.body);
  expect(s.title, c.title);
  expect(s.mindMap, c.mindMap);
  expect(s.baseMindMap, c.mindMap);
  expect(s.lastSavedVersion, version);
  expect(s.status, SaveStatus.clean);
}

void main() {
  group('serverChanged', () {
    for (final c in _serverChangedCases) {
      test(c.name, () async {
        final e = await wi366Editor();
        e.open(wi366MapId);
        c.write(e.db);

        expect(await e.ctrl.serverChanged(wi366MapId), isTrue);

        _expectShows(e.state, c, version: 4);
        expect(e.state.externalRevision, 1);
        expect(e.ctrl.baseText, c.body);
        expect(e.notes.writes, isEmpty);

        // The base moved: a text-only edit now sends no mind_map.
        e.ctrl.onContentChanged('${c.body}More\n');
        await e.fireDebounce();
        expect(e.notes.updateMindMaps, [null]);
        expect(e.notes.writes, ['updateNote:$wi366MapId@4']);
        expect(e.state.externalRevision, 1);
      });
    }

    test('serverChanged for a version-only change keeps a title typed with trailing space and bumps nothing', () async {
      final e = await wi366Editor();
      e.open(wi366MapId);
      e.ctrl.onTitleChanged('Trip plan 2027 ');
      await e.fireDebounce();
      expect(e.state.status, SaveStatus.clean);
      expect(e.stored(wi366MapId).title, 'Trip plan 2027');
      final saved = e.state.lastSavedVersion!;

      // Another writer stores nothing visible: only the version moves.
      wi366ForeignWrite(e.db, wi366MapId, version: saved + 1);
      expect(await e.ctrl.serverChanged(wi366MapId), isTrue);

      expect(e.state.lastSavedVersion, saved + 1);
      expect(e.state.title, 'Trip plan 2027 ');
      expect(e.state.externalRevision, 0);
      expect(e.state.status, SaveStatus.clean);

      // A title that differs by more than the trim is applied.
      wi366ForeignWrite(
        e.db,
        wi366MapId,
        version: saved + 2,
        title: 'Trip plan 2028',
      );
      expect(await e.ctrl.serverChanged(wi366MapId), isTrue);
      expect(e.state.title, 'Trip plan 2028');
      expect(e.state.externalRevision, 1);
    });

    test('serverChanged for a version-only change moves lastSavedVersion and bumps nothing', () async {
      final db = wi366Vault(
        mindMap: {
          'layout': 'right',
          'collapsed': [
            ['Where to stay'],
          ],
        },
      );
      final e = await wi366Editor(db);
      e.open(wi366MapId);
      // The same values, the stored object's keys in another order.
      wi366ForeignWrite(
        e.db,
        wi366MapId,
        version: 4,
        mindMapJson: '{"collapsed":[["Where to stay"]],"layout":"right"}',
      );

      expect(await e.ctrl.serverChanged(wi366MapId), isTrue);

      expect(e.state.lastSavedVersion, 4);
      expect(e.state.externalRevision, 0);
      expect(e.state.contentMd, wi366MapBody);
      expect(e.state.title, 'Trip plan');
      expect(e.state.mindMap, {
        'layout': 'right',
        'collapsed': [
          ['Where to stay'],
        ],
      });
      expect(e.state.status, SaveStatus.clean);
    });

    test('serverChanged while the editor is dirty applies nothing and returns true', () async {
      final e = await wi366Editor();
      e.open(wi366MapId);
      final fold = wi366Fold('Where to stay');
      e.ctrl.onViewStateChanged(fold);
      expect(e.state.status, SaveStatus.dirty);
      wi366ForeignWrite(
        e.db,
        wi366MapId,
        version: 4,
        body: 'Getting there\nWhat to pack\n',
        title: 'Road trip',
        mindMapJson: '{"layout":"left"}',
      );

      expect(await e.ctrl.serverChanged(wi366MapId), isTrue);

      expect(e.state.contentMd, wi366MapBody);
      expect(e.state.title, 'Trip plan');
      expect(e.state.mindMap, fold);
      expect(e.state.baseMindMap, {'layout': 'right'});
      expect(e.state.lastSavedVersion, 3);
      expect(e.state.status, SaveStatus.dirty);
      expect(e.state.externalRevision, 0);
    });

    test('serverChanged while a text edit is dirty keeps the title and mindMap too', () async {
      final e = await wi366Editor();
      e.open(wi366MapId);
      e.ctrl.onContentChanged('Getting there\n');
      wi366ForeignWrite(
        e.db,
        wi366MapId,
        version: 4,
        title: 'Road trip',
        mindMapJson: '{"layout":"left"}',
      );

      expect(await e.ctrl.serverChanged(wi366MapId), isTrue);

      expect(e.state.title, 'Trip plan');
      expect(e.state.mindMap, {'layout': 'right'});
      expect(e.state.baseMindMap, {'layout': 'right'});
      expect(e.state.externalRevision, 0);
    });
  });

  group('serverChanged keeps the instance', () {
    test('serverChanged with a deep-equal mind_map in another key order keeps the editor map instance and bumps once for the body', () async {
      final db = wi366Vault(
        mindMap: {
          'layout': 'balanced',
          'sides': {'Where to stay': 'left', 'What to pack': 'right'},
        },
      );
      final e = await wi366Editor(db);
      e.open(wi366MapId);
      final shown = e.state.mindMap;
      wi366ForeignWrite(
        e.db,
        wi366MapId,
        version: 4,
        body: 'Getting there\nWhere to stay\n',
        mindMapJson:
            '{"sides":{"What to pack":"right","Where to stay":"left"},'
            '"layout":"balanced"}',
      );

      expect(await e.ctrl.serverChanged(wi366MapId), isTrue);

      expect(e.state.contentMd, 'Getting there\nWhere to stay\n');
      expect(identical(e.state.mindMap, shown), isTrue);
      expect(identical(e.state.baseMindMap, shown), isTrue);
      expect(e.state.externalRevision, 1);
    });

    test('serverChanged for a deep-equal mind_map in another key order bumps nothing', () async {
      final db = wi366Vault(
        mindMap: {
          'layout': 'balanced',
          'sides': {'Where to stay': 'left', 'What to pack': 'right'},
        },
      );
      final e = await wi366Editor(db);
      e.open(wi366MapId);
      wi366ForeignWrite(
        e.db,
        wi366MapId,
        version: 4,
        mindMapJson:
            '{"sides":{"What to pack":"right","Where to stay":"left"},'
            '"layout":"balanced"}',
      );

      expect(await e.ctrl.serverChanged(wi366MapId), isTrue);

      expect(e.state.lastSavedVersion, 4);
      expect(e.state.externalRevision, 0);
    });
  });

  group('reloadFromServer', () {
    for (final c in _reloadCases) {
      test(c.name, () async {
        final e = await wi366Editor();
        e.open(wi366MapId);
        c.write(e.db);

        await e.ctrl.reloadFromServer();

        _expectShows(e.state, c, version: 4);
        expect(e.state.externalRevision, 1);
        expect(e.notes.writes, isEmpty);
      });
    }

    test('reloadFromServer with body title and mind_map all equal keeps externalRevision', () async {
      final e = await wi366Editor();
      e.open(wi366MapId);
      wi366ForeignWrite(
        e.db,
        wi366MapId,
        version: 4,
        mindMapJson: '{"layout":"right"}',
      );

      await e.ctrl.reloadFromServer();

      expect(e.state.mindMap, {'layout': 'right'});
      expect(e.state.baseMindMap, {'layout': 'right'});
      expect(e.state.lastSavedVersion, 4);
      expect(e.state.externalRevision, 0);
    });

    test('reloadFromServer discarding a local fold restores the server mind_map and bumps externalRevision once', () async {
      final e = await wi366Editor();
      e.open(wi366MapId);
      e.ctrl.onViewStateChanged(wi366Fold('Getting there'));
      expect(e.state.status, SaveStatus.dirty);

      await e.ctrl.reloadFromServer();
      await e.fireDebounce();

      expect(e.state.mindMap, {'layout': 'right'});
      expect(e.state.baseMindMap, {'layout': 'right'});
      expect(e.state.status, SaveStatus.clean);
      expect(e.state.lastSavedVersion, 3);
      expect(e.state.externalRevision, 1);
      expect(e.notes.writes, isEmpty);
    });
  });
}
