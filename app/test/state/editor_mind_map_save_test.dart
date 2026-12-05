// WI #366 (B4, Spec #349 TD6, R16, R51, R55; D9): the mind map's view state
// rides the one global EditorController's save path. `loadNote` sets
// `mindMap` and `baseMindMap`; `onViewStateChanged` marks the editor dirty;
// a save sends `mind_map` (`--mind-map-json`) only when `mindMap` is not
// deep-equal to `baseMindMap`, and a landed save makes the sent map the base
// (write-through). `externalRevision` never moves for this device's own
// edits or saves. Local vault; the counts are B3's recording doubles.
import 'dart:convert';

import 'package:flutter_test/flutter_test.dart';
import 'package:open_memex_app/src/memex_cli.dart';
import 'package:open_memex_app/src/state/editor_controller.dart';
import 'package:open_memex_app/src/state/mind_map_support.dart';

import '../support/editor_mind_map_rig.dart';

void main() {
  group('loadNote', () {
    test('loadNote of a map note sets mindMap and baseMindMap and a note without mind_map gives both null', () async {
      final e = await wi366Editor();

      e.open(wi366MapId);
      expect(e.state.mindMap, {'layout': 'right'});
      expect(e.state.baseMindMap, {'layout': 'right'});
      expect(e.state.externalRevision, 0);

      e.open(wi366TextId);
      expect(e.state.mindMap, isNull);
      expect(e.state.baseMindMap, isNull);
      expect(e.state.externalRevision, 0);

      e.open(wi366MapId);
      expect(e.state.mindMap, {'layout': 'right'});
      expect(e.state.baseMindMap, {'layout': 'right'});
      expect(e.state.externalRevision, 0);
      expect(e.notes.writes, isEmpty);
    });

    test('onViewStateChanged without an open note changes nothing', () async {
      final e = await wi366Editor();
      e.ctrl.loadNote(null);

      e.ctrl.onViewStateChanged(wi366Fold('Getting there'));
      await e.fireDebounce();

      expect(e.state.mindMap, isNull);
      expect(e.state.status, SaveStatus.idle);
      expect(e.notes.writes, isEmpty);
    });
  });

  group('fold-only save', () {
    test('a fold-only change saves once with the mindMap the loaded body and the loaded version', () async {
      final e = await wi366Editor();
      e.open(wi366MapId);
      final fold = wi366Fold('Getting there');

      e.ctrl.onViewStateChanged(fold);
      expect(e.state.mindMap, fold);
      expect(e.state.baseMindMap, {'layout': 'right'});
      expect(e.state.status, SaveStatus.dirty);
      await e.fireDebounce();

      expect(e.notes.writes, ['updateNote:$wi366MapId@3']);
      expect(e.notes.updateMindMaps, [fold]);
      expect(e.notes.updateBodies, [wi366MapBody]);
      final argv = e.updateCalls.single;
      expect(jsonDecode(argv.flag('mind-map-json')!), fold);
      expect(e.state.status, SaveStatus.clean);
      expect(e.state.lastSavedVersion, 4);
      expect(e.state.mindMap, fold);
      expect(e.state.baseMindMap, fold);
      expect(e.stored(wi366MapId).contentMd, wi366MapBody);
      expect(wi366StoredMindMap(e.db, wi366MapId), fold);
    });

    test(
      'the own echo of a fold-only save returns false and bumps nothing',
      () async {
        final e = await wi366Editor();
        e.open(wi366MapId);
        final fold = wi366Fold('Getting there');
        e.ctrl.onViewStateChanged(fold);
        await e.fireDebounce();
        expect(e.state.lastSavedVersion, 4);
        expect(e.state.baseMindMap, fold);

        final changed = await e.ctrl.serverChanged(wi366MapId);

        expect(changed, isFalse);
        expect(e.state.mindMap, fold);
        expect(e.state.baseMindMap, fold);
        expect(e.state.contentMd, wi366MapBody);
        expect(e.state.lastSavedVersion, 4);
        expect(e.state.status, SaveStatus.clean);
        expect(e.state.externalRevision, 0);
      },
    );

    test(
      'a fold then an unfold within one debounce sends nothing and ends clean',
      () async {
        final e = await wi366Editor();
        e.open(wi366MapId);

        e.ctrl.onViewStateChanged(wi366Fold('Where to stay'));
        expect(e.state.status, SaveStatus.dirty);
        e.clock.advance(const Duration(milliseconds: 200));
        e.ctrl.onViewStateChanged(wi366LoadedMap());
        await e.fireDebounce();

        expect(e.notes.writes, isEmpty);
        expect(e.state.status, SaveStatus.clean);
        expect(e.state.mindMap, {'layout': 'right'});
        expect(e.state.baseMindMap, {'layout': 'right'});
        expect(e.state.lastSavedVersion, 3);
      },
    );

    test('a view state deep-equal to the current one with keys in another order changes nothing', () async {
      final db = wi366Vault(
        mindMap: {
          'layout': 'balanced',
          'collapsed': [
            ['Getting there'],
          ],
          'sides': {'Where to stay': 'left', 'What to pack': 'right'},
        },
      );
      final e = await wi366Editor(db);
      e.open(wi366MapId);
      final before = e.notified.length;

      final sameValues = <String, Object?>{
        'sides': {'What to pack': 'right', 'Where to stay': 'left'},
        'collapsed': [
          ['Getting there'],
        ],
        'layout': 'balanced',
      };
      e.ctrl.onViewStateChanged(sameValues);

      expect(e.notified.length, before);
      expect(e.state.status, SaveStatus.clean);
      expect(e.state.mindMap, sameValues);
      expect(e.state.baseMindMap, sameValues);
      await e.fireDebounce();
      expect(e.notes.writes, isEmpty);
      expect(e.state.status, SaveStatus.clean);
      expect(e.notified.length, before);
    });

    test(
      'a view state that differs only deep inside a nested value saves once',
      () async {
        final db = wi366Vault(
          mindMap: {
            'layout': 'balanced',
            'collapsed': [
              ['Getting there'],
              ['What to pack'],
            ],
            'sides': {'Where to stay': 'left'},
          },
        );
        final e = await wi366Editor(db);
        e.open(wi366MapId);

        // The collapsed paths in another order: a list's order counts.
        final reordered = <String, Object?>{
          'layout': 'balanced',
          'collapsed': [
            ['What to pack'],
            ['Getting there'],
          ],
          'sides': {'Where to stay': 'left'},
        };
        e.ctrl.onViewStateChanged(reordered);
        expect(e.state.status, SaveStatus.dirty);
        await e.fireDebounce();
        expect(e.notes.updateMindMaps, [reordered]);

        // One nested value changed: a change.
        final moved = <String, Object?>{
          'layout': 'balanced',
          'collapsed': [
            ['What to pack'],
            ['Getting there'],
          ],
          'sides': {'Where to stay': 'right'},
        };
        e.ctrl.onViewStateChanged(moved);
        expect(e.state.status, SaveStatus.dirty);
        await e.fireDebounce();
        expect(e.notes.updateMindMaps, [reordered, moved]);
        expect(e.state.baseMindMap, moved);
        expect(e.state.status, SaveStatus.clean);
      },
    );
  });

  group('text and view state together', () {
    test(
      'a text-only save sends no mind_map flag and keeps the view state',
      () async {
        final e = await wi366Editor();
        e.open(wi366MapId);

        e.ctrl.onContentChanged(
          'Getting there\nWhere to stay\nWhat to pack\nBudget\n',
        );
        await e.fireDebounce();

        expect(e.notes.writes, ['updateNote:$wi366MapId@3']);
        expect(e.notes.updateMindMaps, [null]);
        expect(e.updateCalls.single.hasFlag('mind-map-json'), isFalse);
        expect(e.state.status, SaveStatus.clean);
        expect(e.state.mindMap, {'layout': 'right'});
        expect(e.state.baseMindMap, {'layout': 'right'});
        expect(wi366StoredMindMap(e.db, wi366MapId), {'layout': 'right'});
      },
    );

    test('a body change and a view state change in one debounce window save once with both', () async {
      final e = await wi366Editor();
      e.open(wi366MapId);
      const body = 'Getting there\nWhere to stay\nWhat to pack\nBudget\n';
      final fold = wi366Fold('What to pack');

      e.ctrl.onContentChanged(body);
      e.clock.advance(const Duration(milliseconds: 300));
      e.ctrl.onViewStateChanged(fold);
      await e.fireDebounce();

      expect(e.notes.writes, ['updateNote:$wi366MapId@3']);
      expect(e.notes.updateBodies, [body]);
      expect(e.notes.updateMindMaps, [fold]);
      expect(e.stored(wi366MapId).contentMd, body);
      expect(wi366StoredMindMap(e.db, wi366MapId), fold);
      expect(e.state.status, SaveStatus.clean);
      expect(e.state.baseMindMap, fold);
    });

    test(
      'after a view state save lands a text-only edit sends no mindMap',
      () async {
        final e = await wi366Editor();
        e.open(wi366MapId);
        final fold = wi366Fold('Getting there');
        e.ctrl.onViewStateChanged(fold);
        await e.fireDebounce();

        e.ctrl.onContentChanged('Getting there\nWhere to stay\n');
        await e.fireDebounce();

        expect(e.notes.writes, [
          'updateNote:$wi366MapId@3',
          'updateNote:$wi366MapId@4',
        ]);
        expect(e.notes.updateMindMaps, [fold, null]);
        expect(e.updateCalls.last.hasFlag('mind-map-json'), isFalse);
        expect(e.state.mindMap, fold);
        expect(e.state.baseMindMap, fold);
        expect(wi366StoredMindMap(e.db, wi366MapId), fold);
      },
    );

    test('a fold of a note without mind_map sends the new map once', () async {
      final e = await wi366Editor();
      e.open(wi366TextId);
      final fold = <String, Object?>{
        'collapsed': [
          ['socks'],
        ],
      };

      e.ctrl.onViewStateChanged(fold);
      await e.fireDebounce();

      expect(e.notes.updateMindMaps, [fold]);
      expect(e.state.baseMindMap, fold);
      expect(wi366StoredMindMap(e.db, wi366TextId), fold);
    });
  });

  group('held local save', () {
    test('a local fold save failing after the note was left shows the held mindMap on reopen and the next save sends it', () async {
      final e = await wi366Editor();
      e.open(wi366MapId);
      final fold = wi366Fold('Where to stay');
      e.notes.writeError = MemexException('update failed: disk is full');
      e.ctrl.onViewStateChanged(fold);
      e.ctrl.flushPendingSave();
      e.open(wi366TextId);
      await pumpEventQueue();
      expect(e.notes.updateMindMaps, [fold]);

      e.open(wi366MapId);
      expect(e.state.status, SaveStatus.error);
      expect(e.state.mindMap, fold);
      expect(e.state.baseMindMap, {'layout': 'right'});
      expect(e.state.lastSavedVersion, 3);

      e.notes.writeError = null;
      e.ctrl.onContentChanged(
        'Getting there\nWhere to stay\nWhat to pack\nBudget\n',
      );
      await e.fireDebounce();

      expect(e.notes.updateMindMaps, [fold, fold]);
      expect(wi366StoredMindMap(e.db, wi366MapId), fold);
      expect(e.state.status, SaveStatus.clean);
      expect(e.state.baseMindMap, fold);
    });
  });

  group('older local CLI', () {
    test('a local save refused by an older CLI shows Update memex to use mind maps and keeps the mindMap', () async {
      final e = await wi366Editor();
      e.oldCli = true;
      e.open(wi366MapId);
      final fold = wi366Fold('Getting there');

      e.ctrl.onViewStateChanged(fold);
      await e.fireDebounce();

      expect(e.notes.updateMindMaps, [fold]);
      expect(e.state.status, SaveStatus.error);
      expect(e.state.errorMessage, kUpdateMemexForMindMaps);
      expect(e.state.errorMessage, 'Update memex to use mind maps');
      expect(e.state.mindMap, fold);
      expect(e.state.baseMindMap, {'layout': 'right'});
      expect(e.state.lastSavedVersion, 3);
      expect(wi366StoredMindMap(e.db, wi366MapId), {'layout': 'right'});
    });
  });

  group('externalRevision', () {
    test('externalRevision stays put through loads edits view state changes and own saves', () async {
      final e = await wi366Editor();
      e.open(wi366MapId);
      // A foreign change first, so the count starts above zero.
      wi366ForeignWrite(e.db, wi366MapId, version: 4, title: 'Trip plan 2027');
      expect(await e.ctrl.serverChanged(wi366MapId), isTrue);
      expect(e.state.externalRevision, 1);

      final steps = <(String, Future<void> Function())>[
        ('loadNote of another note', () async => e.open(wi366TextId)),
        ('loadNote of the map again', () async => e.open(wi366MapId)),
        (
          'onContentChanged',
          () async => e.ctrl.onContentChanged('Getting there\n'),
        ),
        ('own text save', e.fireDebounce),
        ('onTitleChanged', () async => e.ctrl.onTitleChanged('Weekend trip')),
        ('own title save', e.fireDebounce),
        (
          'onViewStateChanged',
          () async => e.ctrl.onViewStateChanged(wi366Fold('Getting there')),
        ),
        ('own view state save', e.fireDebounce),
        (
          'onViewStateChanged back',
          () async => e.ctrl.onViewStateChanged(wi366LoadedMap()),
        ),
        ('own view state save back', e.fireDebounce),
        ('own echo', () async => e.ctrl.serverChanged(wi366MapId)),
      ];
      for (final (name, step) in steps) {
        await step();
        expect(e.state.externalRevision, 1, reason: name);
      }
      expect(e.notes.updateMindMaps, [
        null,
        null,
        wi366Fold('Getting there'),
        {'layout': 'right'},
      ]);
      expect(e.state.status, SaveStatus.clean);
    });
  });
}
