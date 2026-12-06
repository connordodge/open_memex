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
import 'package:open_memex_app/src/state/today_state.dart';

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

  group('view-only guard', () {
    test(
      'a fold then a text edit then an unfold still saves the text',
      () async {
        final e = await wi366Editor();
        e.open(wi366MapId);
        const typed = 'Getting there\nWhere to stay\nWhat to pack light\n';

        e.ctrl.onViewStateChanged(wi366Fold('Where to stay'));
        e.ctrl.onContentChanged(typed);
        e.ctrl.onViewStateChanged(wi366LoadedMap());
        await e.fireDebounce();

        expect(e.notes.writes, ['updateNote:$wi366MapId@3']);
        expect(e.notes.updateBodies, [typed]);
        expect(e.notes.updateMindMaps, [null]);
        expect(e.stored(wi366MapId).contentMd, typed);
        expect(e.state.status, SaveStatus.clean);
        expect(e.state.lastSavedVersion, 4);
      },
    );

    test(
      'a fold then a title edit then an unfold still saves the title',
      () async {
        final e = await wi366Editor();
        e.open(wi366MapId);

        e.ctrl.onViewStateChanged(wi366Fold('Where to stay'));
        e.ctrl.onTitleChanged('Weekend trip');
        e.ctrl.onViewStateChanged(wi366LoadedMap());
        await e.fireDebounce();

        expect(e.notes.writes, ['updateNote:$wi366MapId@3']);
        expect(e.notes.updateMindMaps, [null]);
        expect(e.stored(wi366MapId).title, 'Weekend trip');
        expect(e.state.status, SaveStatus.clean);
      },
    );

    test('a text edit then a fold and an unfold saves the text once with no mindMap', () async {
      final e = await wi366Editor();
      e.open(wi366MapId);
      const typed = 'Getting there\nWhere to stay\nWhat to pack light\n';

      e.ctrl.onContentChanged(typed);
      e.ctrl.onViewStateChanged(wi366Fold('Getting there'));
      e.ctrl.onViewStateChanged(wi366LoadedMap());
      await e.fireDebounce();

      expect(e.notes.updateBodies, [typed]);
      expect(e.notes.updateMindMaps, [null]);
      expect(e.state.status, SaveStatus.clean);
    });

    test(
      'a view state change clears the error of an earlier failed save',
      () async {
        final e = await wi366Editor();
        e.open(wi366MapId);
        e.notes.writeError = MemexException('update failed: disk is full');
        e.ctrl.onViewStateChanged(wi366Fold('Getting there'));
        await e.fireDebounce();
        expect(e.state.status, SaveStatus.error);
        expect(e.state.errorMessage, isNotNull);

        e.ctrl.onViewStateChanged(wi366Fold('Where to stay'));

        expect(e.state.status, SaveStatus.dirty);
        expect(e.state.errorMessage, isNull);
      },
    );

    test(
      'onViewStateChanged on the virtual Today note changes nothing',
      () async {
        final e = await wi366Editor();
        e.ctrl.loadNote(virtualTodayNote('2026-12-05'));
        final before = e.state;

        e.ctrl.onViewStateChanged(wi366Fold('Getting there'));
        await e.fireDebounce();

        expect(e.state.mindMap, isNull);
        expect(e.state.status, before.status);
        expect(e.notes.writes, isEmpty);
      },
    );
  });

  group('view state changed while a save is in flight', () {
    test('a fold made while a fold save is in flight stays dirty on the version it stored and saves next', () async {
      final e = await wi366Editor();
      e.open(wi366MapId);
      final first = wi366Fold('Getting there');
      final second = wi366Fold('What to pack');
      e.beforeUpdates.add(() => e.ctrl.onViewStateChanged(second));

      e.ctrl.onViewStateChanged(first);
      await e.fireDebounce();

      expect(e.notes.updateMindMaps, [first]);
      expect(e.state.status, SaveStatus.dirty);
      expect(e.state.mindMap, second);
      expect(e.state.baseMindMap, first);
      expect(e.state.lastSavedVersion, 4);
      expect(e.state.externalRevision, 0);

      await e.fireDebounce();

      expect(e.notes.writes, [
        'updateNote:$wi366MapId@3',
        'updateNote:$wi366MapId@4',
      ]);
      expect(e.notes.updateMindMaps, [first, second]);
      expect(wi366StoredMindMap(e.db, wi366MapId), second);
      expect(e.state.status, SaveStatus.clean);
      expect(e.state.baseMindMap, second);
      expect(e.state.externalRevision, 0);
    });

    test(
      'a fold undone while its save is in flight sends the original map next',
      () async {
        final e = await wi366Editor();
        e.open(wi366MapId);
        final fold = wi366Fold('Getting there');
        e.beforeUpdates.add(() => e.ctrl.onViewStateChanged(wi366LoadedMap()));

        e.ctrl.onViewStateChanged(fold);
        await e.fireDebounce();

        expect(e.state.status, SaveStatus.dirty);
        expect(e.state.mindMap, {'layout': 'right'});
        expect(e.state.baseMindMap, fold);

        await e.fireDebounce();

        expect(e.notes.updateMindMaps, [
          fold,
          {'layout': 'right'},
        ]);
        expect(wi366StoredMindMap(e.db, wi366MapId), {'layout': 'right'});
        expect(e.state.status, SaveStatus.clean);
      },
    );

    test('a fold made while a merged save is in flight stays dirty on the merged body and saves next', () async {
      final e = await wi366Editor();
      e.open(wi366MapId);
      const local = 'Getting there\nWhere to stay\nWhat to pack light\n';
      const merged =
          'Getting there by train\nWhere to stay\nWhat to pack light\n';
      final fold = wi366Fold('Getting there');
      e.ctrl.onContentChanged(local);
      wi366ForeignWrite(
        e.db,
        wi366MapId,
        version: 4,
        body: 'Getting there by train\nWhere to stay\nWhat to pack\n',
      );
      e.beforeUpdates.addAll([null, () => e.ctrl.onViewStateChanged(fold)]);

      await e.fireDebounce();

      expect(e.notes.updateMindMaps, [null, null]);
      expect(e.state.status, SaveStatus.dirty);
      expect(e.state.contentMd, merged);
      expect(e.state.mindMap, fold);
      expect(e.state.baseMindMap, {'layout': 'right'});
      expect(e.state.lastSavedVersion, 5);
      expect(e.state.externalRevision, 1);

      await e.fireDebounce();

      expect(e.notes.updateMindMaps, [null, null, fold]);
      expect(e.notes.updateBodies.last, merged);
      expect(wi366StoredMindMap(e.db, wi366MapId), fold);
      expect(e.state.status, SaveStatus.clean);
      expect(e.state.baseMindMap, fold);
      expect(e.state.externalRevision, 1);
    });
  });

  group('loading the shown note again', () {
    test('loadNote of the shown note keeps a view state not yet saved on the stored map and saves it', () async {
      final e = await wi366Editor();
      e.open(wi366MapId);
      final fold = wi366Fold('Getting there');
      e.ctrl.onViewStateChanged(fold);

      e.open(wi366MapId);

      expect(e.state.mindMap, fold);
      expect(e.state.baseMindMap, {'layout': 'right'});
      expect(e.state.status, SaveStatus.dirty);
      expect(e.state.lastSavedVersion, 3);
      expect(e.state.externalRevision, 0);

      await e.fireDebounce();

      expect(e.notes.writes, ['updateNote:$wi366MapId@3']);
      expect(e.notes.updateMindMaps, [fold]);
      expect(e.notes.updateBodies, [wi366MapBody]);
      expect(wi366StoredMindMap(e.db, wi366MapId), fold);
      expect(e.state.status, SaveStatus.clean);
      expect(e.state.baseMindMap, fold);
    });

    test('a rebase that puts the stored text back on a reloaded note still saves the pending view state', () async {
      final e = await wi366Editor();
      e.open(wi366MapId);
      final fold = wi366Fold('Where to stay');
      e.ctrl.onViewStateChanged(fold);

      // What a rebase after a side write does: load the stored note, then
      // put the editor's own text on top.
      e.open(wi366MapId);
      e.ctrl.onContentChanged(wi366MapBody);
      expect(e.state.status, SaveStatus.dirty);
      expect(e.state.mindMap, fold);
      await e.fireDebounce();

      expect(e.notes.writes, ['updateNote:$wi366MapId@3']);
      expect(e.notes.updateMindMaps, [fold]);
      expect(wi366StoredMindMap(e.db, wi366MapId), fold);
      expect(e.state.status, SaveStatus.clean);
    });

    test('a kept view state taken back to its base before the debounce sends nothing', () async {
      final e = await wi366Editor();
      e.open(wi366MapId);
      e.ctrl.onViewStateChanged(wi366Fold('Getting there'));
      e.open(wi366MapId);
      expect(e.state.status, SaveStatus.dirty);

      e.ctrl.onViewStateChanged(wi366LoadedMap());
      await e.fireDebounce();

      expect(e.notes.writes, isEmpty);
      expect(e.state.status, SaveStatus.clean);
      expect(e.state.mindMap, {'layout': 'right'});
      expect(e.state.baseMindMap, {'layout': 'right'});
    });

    test('loadNote of the shown note with nothing pending writes nothing and ends clean', () async {
      final e = await wi366Editor();
      e.open(wi366MapId);

      e.open(wi366MapId);

      expect(e.state.status, SaveStatus.clean);
      expect(e.state.mindMap, {'layout': 'right'});
      expect(e.state.baseMindMap, {'layout': 'right'});
      await e.fireDebounce();
      expect(e.notes.writes, isEmpty);
      expect(e.state.status, SaveStatus.clean);
    });

    test('loadNote of the shown note whose stored mind_map equals the pending one keeps nothing and ends clean', () async {
      final e = await wi366Editor();
      e.open(wi366MapId);
      final fold = wi366Fold('What to pack');
      e.ctrl.onViewStateChanged(fold);
      // Another writer stored the very same view state.
      wi366ForeignWrite(
        e.db,
        wi366MapId,
        version: 4,
        mindMapJson: '{"collapsed":[["What to pack"]],"layout":"right"}',
      );

      e.open(wi366MapId);

      expect(e.state.status, SaveStatus.clean);
      expect(e.state.lastSavedVersion, 4);
      expect(e.state.mindMap, fold);
      expect(e.state.baseMindMap, fold);
      await e.fireDebounce();
      expect(e.notes.writes, isEmpty);
      expect(e.state.status, SaveStatus.clean);
    });

    test(
      'loadNote of another note does not carry a pending view state over',
      () async {
        final e = await wi366Editor();
        e.open(wi366MapId);
        e.ctrl.onViewStateChanged(wi366Fold('Getting there'));

        e.open(wi366TextId);

        expect(e.state.mindMap, isNull);
        expect(e.state.baseMindMap, isNull);
        expect(e.state.status, SaveStatus.clean);
        expect(e.state.contentMd, 'socks\nmap\n');
        await e.fireDebounce();
        expect(
          e.notes.writes.where((w) => w.contains(wi366TextId)),
          isEmpty,
          reason: 'the fold is never written to the other note',
        );
        expect(wi366StoredMindMap(e.db, wi366TextId), isNull);
      },
    );
  });
}
