// WI #358 (A4, Spec #349 R25, R54, R55, TD16; D6): refusals. A vault that
// can't be written (`VaultAccess.canWrite` false) refuses every command and
// edit and writes nothing, while selection still works. On a hosted vault
// whose server does not list `mind_maps` (`mindMapSupportProvider` false)
// every command is refused with `Update memex to use mind maps` and nothing
// is written; a server that lists it saves map edits as usual.
import 'package:flutter_test/flutter_test.dart';
import 'package:open_memex_app/src/db.dart';
import 'package:open_memex_app/src/mind_map/mind_map_edits.dart';
import 'package:open_memex_app/src/mind_map/mind_map_view_state.dart';
import 'package:open_memex_app/src/state/editor_controller.dart';
import 'package:open_memex_app/src/state/mind_map_controller.dart';
import 'package:open_memex_app/src/state/mind_map_support.dart';
import 'package:open_memex_app/src/state/tabs_state.dart';
import 'package:open_memex_app/src/state/ui_state_store.dart';
import 'package:open_memex_app/src/state/vault_access_state.dart';
import 'package:open_memex_app/src/state/vault_open_hosted.dart';
import 'package:open_memex_app/src/state/vault_open_controller.dart';

import '../support/api_fixtures.dart';
import '../support/hosted_harness.dart';
import '../support/mind_map_controller_rig.dart';

/// The fixture note the seeded hosted vault answers `PATCH` for.
const _wi358HostedNote = '01M5DQAYZ4RYSGA8T0YEEF8QRS';

/// Every command kind a map runs, on [wi358Body].
List<MindMapCommand> _wi358EveryCommand() => const [
  ToggleFold([0]),
  FoldSiblings([0]),
  SetText([2], 'Hostel'),
  AddChild([0]),
  AddSiblingBelow([1]),
  AddSiblingAbove([1]),
  AddMainBranch(),
  AddParent([1, 0]),
  Delete([1]),
  DeleteKeepChildren([1]),
  MoveUp([1]),
  MoveDown([0]),
  Indent([1]),
  Outdent([1, 0]),
  SetSide([1], MindMapSide.left),
  MoveInto([2], [0]),
  MoveTo([1, 0], [0], 2),
  SetLayout(MindMapLayoutStyle.right),
  ToggleTask([2]),
  ToggleDone([2]),
  Link([2], 'Hotel list'),
  TurnIntoNote([2], 'Stay'),
];

/// A hosted container on the seeded fake server whose `/api/v1/info`
/// lists [features] (null: no `features` key, an older server), with the
/// seed vault open, the map note loaded into the editor and its tab active.
Future<HostedHarness> _wi358Hosted(List<String>? features) async {
  final h = await hostedContainer(
    servers: [HostedServerFixture()..server.features = features],
    overrides: [
      tabsProvider.overrideWith(
        (ref) => TabsNotifier(
          store: UiStateStore(vaultPath: '/dev/null'),
          onPersistedSelection: (_) {},
        ),
      ),
    ],
  );
  expect(await h.controller.openVault(seedHostedRef), isA<VaultOpened>());
  h.first.serveSave(seedVaultName, _wi358HostedNote);
  h.read(tabsProvider.notifier).openOrFocus(const NoteTab(_wi358HostedNote));
  h
      .read(editorControllerProvider.notifier)
      .loadNote(
        Note(
          id: _wi358HostedNote,
          title: wi358Title,
          contentMd: wi358Body,
          frontmatter: '{"role":"mind-map"}',
          version: 1,
          createdAt: 1759500000000,
          updatedAt: 1759500000000,
          tags: const [],
        ),
      );
  await pumpEventQueue();
  return h;
}

/// The `PATCH` requests [h]'s server received.
List<String> _wi358Patches(HostedHarness h) => [
  for (final r in h.first.server.requests)
    if (r.method == 'PATCH') r.body,
];

MindMapController _wi358HostedMap(HostedHarness h) =>
    h.read(mindMapControllerProvider(_wi358HostedNote).notifier);

MindMapControllerState _wi358HostedState(HostedHarness h) =>
    h.read(mindMapControllerProvider(_wi358HostedNote));

void main() {
  group('a vault that cannot write (AC23)', () {
    test('a vault that cannot write gives zero writes for every command and select still sets the selection', () async {
      final e = await wi358Map(canWrite: false);
      expect(e.c.read(vaultAccessProvider)!.canWrite, isFalse);
      expect(e.ms.doc.toBody(), wi358Body);

      for (final command in _wi358EveryCommand()) {
        e.map.run(command);
        expect(e.calls, isEmpty, reason: '$command');
      }
      e.map.select([2]);
      e.map.startEdit(replaceWith: 'x');
      e.map.updateEditText('xy');
      e.map.endEdit();
      e.map.undo();
      e.map.redo();
      await e.fireDebounce();

      expect(e.calls, isEmpty);
      expect(e.updates, isEmpty);
      expect(e.state.contentMd, wi358Body);
      expect(e.state.mindMap, isNull);
      expect(e.state.status, SaveStatus.clean);
      expect(e.ms.doc.toBody(), wi358Body);
      expect(e.ms.viewState.toJson(), isEmpty);
      expect(e.ms.canUndo, isFalse);
      expect(e.ms.selection, [2]);

      e.map.select([1, 0]);
      expect(e.ms.selection, [1, 0]);
      e.map.selectTextPath(['See', 'Castle']);
      expect(e.ms.selection, [0, 0]);
      e.map.select([]);
      expect(e.ms.selection, isEmpty);
      e.map.clearSelection();
      expect(e.ms.selection, isNull);
    });

    test(
      'select selectTextPath and clearSelection keep a single selection',
      () async {
        final e = await wi358Map();

        e.map.select([0, 1]);
        expect(e.ms.selection, [0, 1]);
        e.map.select([2]);
        expect(e.ms.selection, [2]);
        e.map.selectTextPath(['Eat', 'Market']);
        expect(e.ms.selection, [1, 0]);
        e.map.selectTextPath([]);
        expect(e.ms.selection, isEmpty, reason: 'the central node');
        e.map.clearSelection();
        expect(e.ms.selection, isNull);

        expect(e.calls, isEmpty, reason: 'selection writes nothing');
        expect(e.ms.canUndo, isFalse, reason: 'selection is no undo step');
      },
    );

    test('a vault that cannot write refuses without a message', () async {
      final e = await wi358Map(canWrite: false);

      e.map.run(const ToggleFold([0]));
      e.map.select([2]);
      e.map.startEdit();

      expect(e.ms.refusal, isNull);
      expect(
        e.ms.editing,
        isNull,
        reason: 'no edit session on a read only map',
      );
    });

    test(
      'a writable vault runs the same fold the read only vault refuses',
      () async {
        final e = await wi358Map();
        expect(e.c.read(vaultAccessProvider)!.canWrite, isTrue);

        e.map.run(const ToggleFold([0]));

        expect(e.calls, ['view']);
        expect(e.ms.refusal, isNull);
      },
    );
  });

  group('a hosted server without mind_maps (AC24)', () {
    test('with mindMapSupportProvider false a fold gives zero updateNote and the refusal is Update memex to use mind maps', () async {
      final h = await _wi358Hosted(null);
      expect(h.read(mindMapSupportProvider), isFalse);
      final map = _wi358HostedMap(h);
      expect(_wi358HostedState(h).doc.toBody(), wi358Body);

      map.run(const ToggleFold([0]));

      expect(_wi358HostedState(h).refusal, kUpdateMemexForMindMaps);
      expect(_wi358HostedState(h).refusal, 'Update memex to use mind maps');
      expect(h.read(editorControllerProvider).mindMap, isNull);
      expect(_wi358HostedState(h).canUndo, isFalse);
      h.clock.advance(saveDebounce);
      await pumpEventQueue();
      expect(_wi358Patches(h), isEmpty);
    });

    test(
      'with mindMapSupportProvider false every command and edit writes nothing',
      () async {
        final h = await _wi358Hosted(['canvas_edits']);
        expect(h.read(mindMapSupportProvider), isFalse);
        final map = _wi358HostedMap(h);

        for (final command in _wi358EveryCommand()) {
          map.run(command);
          expect(
            _wi358HostedState(h).refusal,
            kUpdateMemexForMindMaps,
            reason: '$command',
          );
        }
        map.select([2]);
        map.startEdit(replaceWith: 'x');
        map.updateEditText('xy');
        map.endEdit();
        h.clock.advance(saveDebounce);
        await pumpEventQueue();

        final editor = h.read(editorControllerProvider);
        expect(editor.contentMd, wi358Body);
        expect(editor.mindMap, isNull);
        expect(editor.status, SaveStatus.clean);
        expect(_wi358Patches(h), isEmpty);
        expect(_wi358HostedState(h).selection, [2]);
      },
    );

    test('the refusal is cleared by the next command that runs', () async {
      final h = await _wi358Hosted(['canvas_edits']);
      final map = _wi358HostedMap(h);
      map.run(const ToggleFold([0]));
      expect(_wi358HostedState(h).refusal, kUpdateMemexForMindMaps);

      h.read(hostedSessionFeaturesProvider.notifier).state = ['mind_maps'];
      expect(h.read(mindMapSupportProvider), isTrue);
      map.run(const Indent([0]));
      expect(
        _wi358HostedState(h).refusal,
        isNull,
        reason: 'a command A2 refuses still clears the message',
      );
      expect(_wi358HostedState(h).canUndo, isFalse);

      h.read(hostedSessionFeaturesProvider.notifier).state = ['canvas_edits'];
      map.run(const ToggleFold([0]));
      expect(_wi358HostedState(h).refusal, kUpdateMemexForMindMaps);

      h.read(hostedSessionFeaturesProvider.notifier).state = ['mind_maps'];
      map.run(const ToggleFold([0]));
      expect(_wi358HostedState(h).refusal, isNull);
      expect(_wi358HostedState(h).canUndo, isTrue);
    });

    test('a hosted server that lists mind_maps saves a fold in one updateNote with no refusal', () async {
      final h = await _wi358Hosted(['mind_maps', 'canvas_edits']);
      expect(h.read(mindMapSupportProvider), isTrue);

      _wi358HostedMap(h).run(const ToggleFold([0]));
      h.clock.advance(saveDebounce);
      await pumpEventQueue();

      expect(_wi358HostedState(h).refusal, isNull);
      final patches = _wi358Patches(h);
      expect(patches, hasLength(1));
      expect(patches.single, contains('"mind_map":{"collapsed":[["See"]]}'));
    });
  });
  group('every refused attempt is observable in refusalSeq (AC23, AC24)', () {
    test('refusalSeq starts at zero', () async {
      final h = await _wi358Hosted(['canvas_edits']);
      expect(_wi358HostedState(h).refusalSeq, 0);
      final e = await wi358Map();
      expect(e.ms.refusalSeq, 0);
    });

    test('two refused folds with mindMapSupportProvider false give refusalSeq 1 then 2 and zero updateNote', () async {
      final h = await _wi358Hosted(null);
      expect(h.read(mindMapSupportProvider), isFalse);
      final map = _wi358HostedMap(h);

      map.run(const ToggleFold([0]));
      expect(_wi358HostedState(h).refusalSeq, 1);
      expect(_wi358HostedState(h).refusal, kUpdateMemexForMindMaps);

      map.run(const ToggleFold([0]));
      expect(_wi358HostedState(h).refusalSeq, 2);
      expect(_wi358HostedState(h).refusal, kUpdateMemexForMindMaps);

      map.run(const Indent([0]));
      expect(_wi358HostedState(h).refusalSeq, 3);

      h.clock.advance(saveDebounce);
      await pumpEventQueue();
      expect(_wi358Patches(h), isEmpty);
    });

    test('every command refused for a missing mind_maps feature raises refusalSeq by exactly 1', () async {
      final h = await _wi358Hosted(['canvas_edits']);
      final map = _wi358HostedMap(h);
      var expected = 0;

      for (final command in _wi358EveryCommand()) {
        map.run(command);
        expected++;
        expect(_wi358HostedState(h).refusalSeq, expected, reason: '$command');
      }
    });

    test(
      'a refused undo and a refused redo each raise refusalSeq by 1',
      () async {
        final h = await _wi358Hosted(['mind_maps']);
        final map = _wi358HostedMap(h);
        map.run(const ToggleFold([0]));
        map.undo();
        expect(_wi358HostedState(h).canUndo, isFalse);
        expect(_wi358HostedState(h).canRedo, isTrue);
        map.redo();
        expect(_wi358HostedState(h).canUndo, isTrue);
        expect(_wi358HostedState(h).refusalSeq, 0);

        h.read(hostedSessionFeaturesProvider.notifier).state = ['canvas_edits'];
        map.undo();
        expect(_wi358HostedState(h).refusalSeq, 1);
        expect(_wi358HostedState(h).refusal, kUpdateMemexForMindMaps);
        expect(_wi358HostedState(h).canUndo, isTrue, reason: 'nothing undone');

        h.read(hostedSessionFeaturesProvider.notifier).state = ['mind_maps'];
        map.undo();
        expect(_wi358HostedState(h).canRedo, isTrue);
        expect(_wi358HostedState(h).refusalSeq, 1, reason: 'a real undo');

        h.read(hostedSessionFeaturesProvider.notifier).state = ['canvas_edits'];
        map.redo();
        expect(_wi358HostedState(h).refusalSeq, 2);
        expect(_wi358HostedState(h).canRedo, isTrue, reason: 'nothing redone');
      },
    );

    test(
      'an undo or redo with nothing to undo or redo does not raise refusalSeq',
      () async {
        final h = await _wi358Hosted(['canvas_edits']);
        final map = _wi358HostedMap(h);

        map.undo();
        map.redo();

        expect(_wi358HostedState(h).refusalSeq, 0);
        expect(_wi358HostedState(h).refusal, isNull);
      },
    );

    test('selection and edit session calls leave refusalSeq unchanged on an unsupported server', () async {
      final h = await _wi358Hosted(['canvas_edits']);
      final map = _wi358HostedMap(h);
      map.run(const ToggleFold([0]));
      expect(_wi358HostedState(h).refusalSeq, 1);

      map.select([2]);
      map.selectTextPath(['Eat', 'Market']);
      map.clearSelection();
      map.select([2]);
      map.startEdit(replaceWith: 'x');
      map.updateEditText('xy');
      map.endEdit();

      expect(_wi358HostedState(h).refusalSeq, 1);
    });

    test('a successful command leaves refusalSeq unchanged and an A2 refusal or no-op does too', () async {
      final h = await _wi358Hosted(['canvas_edits']);
      final map = _wi358HostedMap(h);
      map.run(const ToggleFold([0]));
      map.run(const ToggleFold([0]));
      expect(_wi358HostedState(h).refusalSeq, 2);

      h.read(hostedSessionFeaturesProvider.notifier).state = ['mind_maps'];
      map.run(const ToggleFold([0]));
      expect(_wi358HostedState(h).canUndo, isTrue, reason: 'it ran');
      map.run(const AddSiblingBelow([]));
      expect(_wi358HostedState(h).refusalSeq, 2, reason: 'central refuses');
      map.run(const Link([2], 'a[b'));
      expect(_wi358HostedState(h).refusalSeq, 2, reason: 'a silent no-op');
      map.undo();
      map.redo();
      expect(_wi358HostedState(h).refusalSeq, 2);
    });

    test('a vault that cannot write raises refusalSeq on every refused run with refusal null', () async {
      final e = await wi358Map(canWrite: false);
      expect(e.ms.refusalSeq, 0);

      e.map.run(const ToggleFold([0]));
      expect(e.ms.refusalSeq, 1);
      expect(e.ms.refusal, isNull);

      e.map.run(const SetText([2], 'Hostel'));
      expect(e.ms.refusalSeq, 2);
      expect(e.ms.refusal, isNull);

      for (final command in _wi358EveryCommand()) {
        e.map.run(command);
      }
      expect(e.ms.refusalSeq, 2 + _wi358EveryCommand().length);
      expect(e.calls, isEmpty);
      expect(e.updates, isEmpty);
    });

    test('a read only vault does not raise refusalSeq on selection or edit session calls', () async {
      final e = await wi358Map(canWrite: false);

      e.map.select([2]);
      e.map.selectTextPath(['Eat']);
      e.map.clearSelection();
      e.map.startEdit(replaceWith: 'x');
      e.map.updateEditText('xy');
      e.map.endEdit();
      e.map.undo();
      e.map.redo();

      expect(e.ms.refusalSeq, 0);
    });

    test(
      'a successful command on a supported vault leaves refusalSeq at zero',
      () async {
        final e = await wi358Map();

        e.map.run(const ToggleFold([0]));
        e.map.run(const AddSiblingBelow([]));
        e.map.select([1]);
        e.map.undo();
        e.map.redo();

        expect(e.ms.refusalSeq, 0);
        expect(e.ms.canUndo, isTrue);
      },
    );
  });
}
