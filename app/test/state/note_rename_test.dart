// WI #360 (A6, Spec #349 R14, ruling D15): `renameOpenNote`, the one rename
// save path (the desktop map's central node, the phone's Rename alert and
// title field, C3). Over B4's local-vault editor rig: a FakeMemexCli whose
// `update` stores the body, the title and the version as `memex update`
// does, and a FakeClock for the save debounce. Invented note text only.
import 'dart:async';
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:open_memex_app/src/mobile/note/note_actions.dart'
    show mobileRenameNote;
import 'package:open_memex_app/src/memex_cli.dart' show MemexResult;
import 'package:open_memex_app/src/state/note_rename.dart';

import '../support/editor_mind_map_rig.dart';
import '../support/fake_memex_cli.dart';

const _bodyTyped = 'Getting there\nWhere to stay\nWhat to pack\nSnacks\n';

/// Routes `update` through [e]'s store, refusing a rename to a title
/// [refuse] answers for, and holding renames (calls with `--title` other
/// than the stored one) until [hold] completes.
void _wi360Update(
  Wi366Editor e, {
  MemexResult? Function(String title)? refuse,
  Completer<void>? hold,
}) {
  final inner = FakeMemexCli()..onWi366UpdateWrites(e.db);
  e.cli.on('update', (call) async {
    final title = call.flag('title');
    final renaming = title != null && title != e.db.getNote(wi366MapId)!.title;
    if (renaming) {
      final refused = refuse?.call(title);
      if (refused != null) return refused;
      if (hold != null) await hold.future;
    }
    return inner.run(call.args, stdinBody: call.stdinBody);
  });
}

/// The `update` calls that renamed (their `--title` differs from [from]).
List<FakeCliCall> _renames(Wi366Editor e, String from) => [
  for (final c in e.updateCalls)
    if (c.flag('title') != null && c.flag('title') != from) c,
];

void main() {
  group(
    'AC22 renameOpenNote flushes then sends one title update (R14, D15)',
    () {
      test('renameOpenNote sends the pending body save first then one title update with the stored body and link renaming on', () async {
        final e = await wi366Editor();
        _wi360Update(e);
        e.open(wi366MapId);
        e.ctrl.onContentChanged(_bodyTyped);

        final result = await renameOpenNote(e.c, wi366MapId, 'Trip plan 2026');

        expect(result, isNull);
        final calls = e.updateCalls;
        expect(calls, hasLength(2), reason: 'the save, then the rename');
        expect(calls.first.stdinBody, _bodyTyped, reason: 'the save first');
        expect(calls.first.flag('expected-version'), '3');
        expect(calls.first.flag('title'), isNot('Trip plan 2026'));
        final rename = calls.last;
        expect(rename.flag('title'), 'Trip plan 2026');
        expect(rename.stdinBody, _bodyTyped, reason: 'the stored body');
        expect(rename.flag('expected-version'), '4');
        expect(rename.hasFlag('no-rename-links'), isFalse);
        expect(e.stored(wi366MapId).title, 'Trip plan 2026');
        expect(e.stored(wi366MapId).contentMd, _bodyTyped);
        expect(e.stored(wi366MapId).version, 5);
        // The editor holds the renamed version: the next save is on 5.
        expect(e.state.title, 'Trip plan 2026');
        expect(e.state.lastSavedVersion, 5);
        await e.fireDebounce();
        expect(e.updateCalls, hasLength(2), reason: 'nothing left to save');
      });

      test(
        'with nothing pending renameOpenNote sends exactly one update',
        () async {
          final e = await wi366Editor();
          _wi360Update(e);
          e.open(wi366MapId);

          final result = await renameOpenNote(
            e.c,
            wi366MapId,
            'Trip plan 2026',
          );

          expect(result, isNull);
          expect(e.updateCalls, hasLength(1));
          expect(e.updateCalls.single.flag('title'), 'Trip plan 2026');
          expect(e.updateCalls.single.stdinBody, wi366MapBody);
          expect(e.updateCalls.single.flag('expected-version'), '3');
        },
      );

      test('text typed while the rename is in flight stays on top of the renamed version', () async {
        final e = await wi366Editor();
        final hold = Completer<void>();
        _wi360Update(e, hold: hold);
        e.open(wi366MapId);

        final pending = renameOpenNote(e.c, wi366MapId, 'Trip plan 2026');
        await pumpEventQueue();
        expect(_renames(e, 'Trip plan'), hasLength(1), reason: 'in flight');
        e.ctrl.onContentChanged(_bodyTyped);
        hold.complete();

        expect(await pending, isNull);
        expect(e.state.title, 'Trip plan 2026');
        expect(e.state.contentMd, _bodyTyped, reason: 'the typed text stays');
        expect(e.state.lastSavedVersion, 4);
        await e.fireDebounce();
        final last = e.updateCalls.last;
        expect(last.stdinBody, _bodyTyped);
        expect(last.flag('expected-version'), '4');
        expect(e.stored(wi366MapId).title, 'Trip plan 2026');
      });

      test(
        'renameOpenNote keeps the view state of the map in the editor',
        () async {
          final db = wi366Vault(mindMap: wi366Fold('Where to stay'));
          final e = await wi366Editor(db);
          _wi360Update(e);
          e.open(wi366MapId);
          expect(e.state.mindMap, wi366Fold('Where to stay'));

          expect(await renameOpenNote(e.c, wi366MapId, 'Trip plan 2026'), null);

          expect(e.state.title, 'Trip plan 2026');
          expect(
            e.state.mindMap,
            wi366Fold('Where to stay'),
            reason: 'the folds and layout stay after the reload',
          );
          expect(
            e.state.baseMindMap,
            wi366Fold('Where to stay'),
            reason: 'the base is the stored map, so nothing is resent',
          );
          expect(
            wi366StoredMindMap(db, wi366MapId),
            wi366Fold('Where to stay'),
          );
          await e.fireDebounce();
          expect(e.updateCalls, hasLength(1), reason: 'no view-state save');
        },
      );

      test(
        'a second rename of the same note while one is in flight sends nothing',
        () async {
          final e = await wi366Editor();
          final hold = Completer<void>();
          _wi360Update(e, hold: hold);
          e.open(wi366MapId);

          final first = renameOpenNote(e.c, wi366MapId, 'Trip plan 2026');
          await pumpEventQueue();
          final secondCall = renameOpenNote(e.c, wi366MapId, 'Trip plan 2027');
          await pumpEventQueue();
          hold.complete();
          final second = await secondCall;
          await first;

          expect(second, isNull);
          expect(_renames(e, 'Trip plan'), hasLength(1));
          expect(e.stored(wi366MapId).title, 'Trip plan 2026');
        },
      );
    },
  );

  group('AC23 refusals come back as text (R14, D3-02)', () {
    test('a title_conflict refusal reads A note called X already exists and changes nothing', () async {
      final e = await wi366Editor();
      _wi360Update(
        e,
        refuse: (title) => title == 'Packing list'
            ? FakeMemexCli.error(
                'title_conflict',
                'title conflicts with existing note $wi366TextId: '
                    'Packing list',
                {'existing_id': wi366TextId, 'attempted_title': title},
              )
            : null,
      );
      e.open(wi366MapId);

      final result = await renameOpenNote(e.c, wi366MapId, 'Packing list');

      expect(result, 'A note called “Packing list” already exists');
      expect(e.stored(wi366MapId).title, 'Trip plan');
      expect(e.stored(wi366MapId).version, 3);
      expect(e.state.title, 'Trip plan');
      expect(e.state.lastSavedVersion, 3);
    });

    test(
      'another refusal reads the server message without its operation label',
      () async {
        final e = await wi366Editor();
        const message =
            'title invalid: title contains a forbidden character '
            '(|, ~, ], or newline): Trip | plan';
        _wi360Update(
          e,
          refuse: (title) => title.contains('|')
              ? FakeMemexCli.error('internal', message)
              : null,
        );
        e.open(wi366MapId);

        final result = await renameOpenNote(e.c, wi366MapId, 'Trip | plan');

        expect(result, message);
        expect(e.stored(wi366MapId).title, 'Trip plan');
        expect(e.state.title, 'Trip plan');
      },
    );
  });

  group('AC25 the phone delegates to renameOpenNote (D15)', () {
    test(
      'mobileRenameNote shares the in-flight guard of renameOpenNote',
      () async {
        final e = await wi366Editor();
        final hold = Completer<void>();
        _wi360Update(e, hold: hold);
        e.open(wi366MapId);

        final map = renameOpenNote(e.c, wi366MapId, 'Trip plan 2026');
        await pumpEventQueue();
        final phoneCall = mobileRenameNote(e.c, wi366MapId, 'Trip plan 2027');
        await pumpEventQueue();
        hold.complete();
        final phone = await phoneCall;
        await map;

        expect(phone, isNull);
        expect(
          _renames(e, 'Trip plan'),
          hasLength(1),
          reason: 'one guard: the phone sends nothing while the map renames',
        );
        expect(e.stored(wi366MapId).title, 'Trip plan 2026');
      },
    );

    test('the phone note actions keep no rename of their own and call renameOpenNote', () {
      final phone = File('lib/src/mobile/note/note_actions.dart')
          .readAsStringSync();
      expect(phone, contains('renameOpenNote('));
      expect(
        phone,
        isNot(contains('updateNote(')),
        reason: 'never two copies of the rename write (D15)',
      );
      final shared = File('lib/src/state/note_rename.dart').readAsStringSync();
      expect(
        RegExp(r'''import\s+['"][^'"]*mobile/''').hasMatch(shared),
        isFalse,
        reason: 'state/ imports nothing from mobile/',
      );
    });
  });
}
