// WI #366 (B4, Spec #349 TD6, R52; D9): a save of a mind map that meets a
// `version_conflict`. The body still merges with `mergeNonDaily`; `mind_map`
// is last-writer-wins: a local change (mindMap != base) goes with the merged
// save, and with no local change the editor adopts the server's map as both
// mindMap and base. The "already saved" check also needs the server's
// `mind_map` to deep-equal the one being sent. A conflict merge that stores
// a body or map this device did not send bumps `externalRevision` once.
import 'package:flutter_test/flutter_test.dart';
import 'package:open_memex_app/src/state/editor_controller.dart';

import '../support/editor_mind_map_rig.dart';

/// [wi366MapBody] with its first line changed by another writer.
const _serverFirstLine =
    'Getting there by train\nWhere to stay\nWhat to pack\n';

void main() {
  group('merge with a local fold', () {
    test('a dirty local fold meeting a server body change saves merged once with the local mindMap', () async {
      final e = await wi366Editor();
      e.open(wi366MapId);
      final fold = wi366Fold('What to pack');
      e.ctrl.onViewStateChanged(fold);
      wi366ForeignWrite(e.db, wi366MapId, version: 4, body: _serverFirstLine);

      await e.fireDebounce();

      expect(e.notes.writes, [
        'updateNote:$wi366MapId@3',
        'updateNote:$wi366MapId@4',
      ]);
      expect(e.notes.updateBodies, [wi366MapBody, _serverFirstLine]);
      expect(e.notes.updateMindMaps, [fold, fold]);
      expect(e.stored(wi366MapId).contentMd, _serverFirstLine);
      expect(wi366StoredMindMap(e.db, wi366MapId), fold);
      expect(e.state.contentMd, _serverFirstLine);
      expect(e.state.status, SaveStatus.clean);
      expect(e.state.lastSavedVersion, 5);
      expect(e.state.mindMap, fold);
      expect(e.state.baseMindMap, fold);
      expect(e.state.externalRevision, 1);

      expect(await e.ctrl.serverChanged(wi366MapId), isFalse);
      expect(e.state.externalRevision, 1);
      expect(e.notes.writes, hasLength(2));
    });

    test('a local body edit and fold meeting a server change on another line save both merged', () async {
      final e = await wi366Editor();
      e.open(wi366MapId);
      final fold = wi366Fold('Getting there');
      e.ctrl.onContentChanged(
        'Getting there\nWhere to stay\nWhat to pack light\n',
      );
      e.ctrl.onViewStateChanged(fold);
      wi366ForeignWrite(e.db, wi366MapId, version: 4, body: _serverFirstLine);

      await e.fireDebounce();

      const merged =
          'Getting there by train\nWhere to stay\nWhat to pack light\n';
      expect(e.notes.writes, hasLength(2));
      expect(e.notes.updateBodies.last, merged);
      expect(e.notes.updateMindMaps, [fold, fold]);
      expect(e.stored(wi366MapId).contentMd, merged);
      expect(wi366StoredMindMap(e.db, wi366MapId), fold);
      expect(e.state.contentMd, merged);
      expect(e.state.status, SaveStatus.clean);
      expect(e.state.baseMindMap, fold);
      expect(e.state.externalRevision, 1);
    });

    test('a merged save that conflicts again sends the local mindMap with the next straight merge', () async {
      final e = await wi366Editor();
      e.open(wi366MapId);
      final fold = wi366Fold('Where to stay');
      e.ctrl.onViewStateChanged(fold);
      wi366ForeignWrite(e.db, wi366MapId, version: 4, body: _serverFirstLine);
      const later =
          'Getting there by train\nWhere to stay near the station\nWhat to pack\n';
      // The merged save's update meets one more foreign write first.
      e.beforeUpdates.addAll([
        null,
        () => wi366ForeignWrite(e.db, wi366MapId, version: 5, body: later),
      ]);

      await e.fireDebounce();
      expect(e.state.status, SaveStatus.conflict);
      expect(e.state.errorMessage, couldNotSaveMessage);
      expect(e.state.mindMap, fold);
      expect(e.state.externalRevision, 0);

      await e.fireDebounce();

      expect(e.notes.writes, [
        'updateNote:$wi366MapId@3',
        'updateNote:$wi366MapId@4',
        'updateNote:$wi366MapId@5',
      ]);
      expect(e.notes.updateMindMaps, [fold, fold, fold]);
      expect(e.stored(wi366MapId).contentMd, later);
      expect(wi366StoredMindMap(e.db, wi366MapId), fold);
      expect(e.state.contentMd, later);
      expect(e.state.status, SaveStatus.clean);
      expect(e.state.lastSavedVersion, 6);
      expect(e.state.baseMindMap, fold);
      expect(e.state.externalRevision, 1);
    });
  });

  group('last writer wins on mind_map', () {
    test('a local text-only change while the server changed mind_map adopts the server mind_map', () async {
      final e = await wi366Editor();
      e.open(wi366MapId);
      const local = 'Getting there\nWhere to stay\nWhat to pack light\n';
      e.ctrl.onContentChanged(local);
      wi366ForeignWrite(
        e.db,
        wi366MapId,
        version: 4,
        mindMapJson: '{"layout":"left","collapsed":[["Where to stay"]]}',
      );

      await e.fireDebounce();

      final server = <String, Object?>{
        'layout': 'left',
        'collapsed': [
          ['Where to stay'],
        ],
      };
      expect(e.notes.writes, [
        'updateNote:$wi366MapId@3',
        'updateNote:$wi366MapId@4',
      ]);
      expect(e.notes.updateMindMaps, [null, null]);
      expect(e.updateCalls.last.hasFlag('mind-map-json'), isFalse);
      expect(e.stored(wi366MapId).contentMd, local);
      expect(wi366StoredMindMap(e.db, wi366MapId), server);
      expect(e.state.contentMd, local);
      expect(e.state.status, SaveStatus.clean);
      expect(e.state.lastSavedVersion, 5);
      expect(e.state.mindMap, server);
      expect(e.state.baseMindMap, server);
      expect(e.state.externalRevision, 1);
    });

    test('a conflict whose server holds the same body title and mind_map counts as saved with no further update', () async {
      final e = await wi366Editor();
      e.open(wi366MapId);
      final fold = wi366Fold('Getting there');
      e.ctrl.onViewStateChanged(fold);
      // Another device saved the same fold, its keys in another order.
      wi366ForeignWrite(
        e.db,
        wi366MapId,
        version: 4,
        mindMapJson: '{"collapsed":[["Getting there"]],"layout":"right"}',
      );

      await e.fireDebounce();

      expect(e.notes.writes, ['updateNote:$wi366MapId@3']);
      expect(e.notes.updateMindMaps, [fold]);
      expect(e.state.status, SaveStatus.clean);
      expect(e.state.lastSavedVersion, 4);
      expect(e.state.mindMap, fold);
      expect(e.state.baseMindMap, fold);
      expect(e.state.externalRevision, 0);
    });

    test('a conflict whose server holds the same body and title but another mind_map sends the local mindMap once more', () async {
      final e = await wi366Editor();
      e.open(wi366MapId);
      final fold = wi366Fold('Getting there');
      e.ctrl.onViewStateChanged(fold);
      wi366ForeignWrite(
        e.db,
        wi366MapId,
        version: 4,
        mindMapJson: '{"layout":"left"}',
      );

      await e.fireDebounce();

      expect(e.notes.writes, [
        'updateNote:$wi366MapId@3',
        'updateNote:$wi366MapId@4',
      ]);
      expect(e.notes.updateMindMaps, [fold, fold]);
      expect(e.notes.updateBodies, [wi366MapBody, wi366MapBody]);
      expect(wi366StoredMindMap(e.db, wi366MapId), fold);
      expect(e.state.status, SaveStatus.clean);
      expect(e.state.lastSavedVersion, 5);
      expect(e.state.mindMap, fold);
      expect(e.state.baseMindMap, fold);
      // What landed is what this device sent.
      expect(e.state.externalRevision, 0);
    });

    test('a line changed on both sides with a local fold pending shows the conflict and keeps the mindMap', () async {
      final e = await wi366Editor();
      e.open(wi366MapId);
      final fold = wi366Fold('What to pack');
      const local = 'Getting there by bus\nWhere to stay\nWhat to pack\n';
      e.ctrl.onContentChanged(local);
      e.ctrl.onViewStateChanged(fold);
      wi366ForeignWrite(e.db, wi366MapId, version: 4, body: _serverFirstLine);

      await e.fireDebounce();

      expect(e.notes.writes, ['updateNote:$wi366MapId@3']);
      expect(e.state.status, SaveStatus.conflict);
      expect(e.state.conflictHunks, isNotEmpty);
      expect(e.state.contentMd, local);
      expect(e.state.mindMap, fold);
      expect(e.state.baseMindMap, {'layout': 'right'});
      expect(e.state.lastSavedVersion, 3);
      expect(e.state.externalRevision, 0);
      expect(wi366StoredMindMap(e.db, wi366MapId), {'layout': 'right'});
    });
  });

  group('typing while a conflicting save is in flight', () {
    test('a text typed while a save that finds its text already stored is in flight takes the server mind_map and the next save sends none', () async {
      final e = await wi366Editor();
      e.open(wi366MapId);
      const local = 'Getting there\nWhere to stay\nWhat to pack light\n';
      const typed = '${local}Budget\n';
      e.ctrl.onContentChanged(local);
      // Another writer stored this very text with another view state, and
      // the person types more while the save is in flight.
      e.beforeUpdates.add(() {
        wi366ForeignWrite(
          e.db,
          wi366MapId,
          version: 4,
          body: local,
          mindMapJson: '{"layout":"left"}',
        );
        e.ctrl.onContentChanged(typed);
      });

      await e.fireDebounce();

      expect(e.notes.writes, ['updateNote:$wi366MapId@3']);
      expect(e.state.status, SaveStatus.dirty);
      expect(e.state.contentMd, typed);
      expect(e.state.lastSavedVersion, 4);
      expect(e.state.mindMap, {'layout': 'left'});
      expect(e.state.baseMindMap, {'layout': 'left'});

      await e.fireDebounce();

      expect(e.notes.writes, [
        'updateNote:$wi366MapId@3',
        'updateNote:$wi366MapId@4',
      ]);
      expect(e.notes.updateMindMaps, [null, null]);
      expect(e.stored(wi366MapId).contentMd, typed);
      expect(wi366StoredMindMap(e.db, wi366MapId), {'layout': 'left'});
      expect(e.state.status, SaveStatus.clean);
    });
  });
}
