// WI #358 (A4, Spec #349 R50, R53, L22; D9): live changes. B4 raises
// `EditorStateValue.externalRevision` by one only for a change this device
// did not send. On each rise the controller re-parses (title, body and
// `mind_map`), keeps the selection by node-text path where that node still
// exists, and clears its undo history; a rise during an edit session
// applies once, when the edit ends. The device's own save landing changes
// nothing.
import 'package:flutter_test/flutter_test.dart';
import 'package:open_memex_app/src/mind_map/mind_map_edits.dart';
import 'package:open_memex_app/src/mind_map/mind_map_view_state.dart';
import 'package:open_memex_app/src/state/mind_map_controller.dart';

import '../support/mind_map_controller_rig.dart';

/// Every controller state of [e]'s map from now on.
List<MindMapControllerState> _record(Wi358Map e) {
  final states = <MindMapControllerState>[];
  e.c.listen<MindMapControllerState>(
    mindMapControllerProvider(wi358MapId),
    (_, next) => states.add(next),
  );
  return states;
}

/// How often [states] go from a state where [test] is false to one where
/// it holds, starting from [first].
int _rises(
  MindMapControllerState first,
  List<MindMapControllerState> states,
  bool Function(MindMapControllerState s) test,
) {
  var count = 0;
  var was = test(first);
  for (final s in states) {
    final now = test(s);
    if (now && !was) count++;
    was = now;
  }
  return count;
}

void main() {
  group('an external body change (AC15, AC16)', () {
    test('an external body change re-parses keeps the selection by text path and clears history', () async {
      final e = await wi358Map();
      e.map.run(const ToggleFold([0]));
      await e.fireDebounce();
      e.map.select([1]);
      expect(e.ms.canUndo, isTrue);
      final walked = wi358BodyWith('- Eat\n', '- Walk\n- Eat\n');

      expect(await e.external(body: walked), isTrue);

      expect(e.state.externalRevision, 1);
      expect(e.ms.doc.toBody(), walked);
      expect(wi358MainTexts(e.ms.doc), ['See', 'Walk', 'Eat', 'Stay']);
      expect(e.ms.selection, [2], reason: 'Eat, by its text path');
      expect(e.ms.viewState.collapsed, [
        ['See'],
      ]);
      expect(e.ms.canUndo, isFalse);
      expect(e.ms.canRedo, isFalse);
      expect(e.ms.undoLabel, isNull);
      expect(e.calls, ['view'], reason: 'applying it writes nothing');

      e.map.undo();
      expect(e.ms.doc.toBody(), walked);
      expect(e.ms.viewState.collapsed, [
        ['See'],
      ]);
    });

    test(
      'an external change keeps a nested selection by its text path',
      () async {
        final e = await wi358Map();
        e.map.selectTextPath(['See', 'Tram 28']);
        expect(e.ms.selection, [0, 1]);

        await e.external(
          body: wi358BodyWith('  - Castle\n', '  - Castle\n  - Tiles museum\n'),
        );

        expect(e.ms.selection, [0, 2]);
        expect(wi358NodeAt(e.ms.doc, [0, 2]).text, 'Tram 28');
      },
    );

    test('an external change clears redo as well as undo', () async {
      final e = await wi358Map();
      e.map.run(const ToggleTask([2]));
      await e.fireDebounce();
      e.map.undo();
      await e.fireDebounce();
      expect(e.ms.canRedo, isTrue);

      await e.external(body: '$wi358Body- Walk\n');

      expect(e.ms.canRedo, isFalse);
      expect(e.ms.redoLabel, isNull);
      e.map.redo();
      expect(e.ms.doc.toBody(), '$wi358Body- Walk\n');
    });

    test(
      'an external change that removes the selected node clears the selection',
      () async {
        final e = await wi358Map();
        e.map.select([2]);

        await e.external(body: wi358BodyWith('- Stay\n', ''));

        expect(wi358MainTexts(e.ms.doc), ['See', 'Eat']);
        expect(e.ms.selection, isNull);
      },
    );

    test(
      'an external change that renames the selected node clears the selection',
      () async {
        final e = await wi358Map();
        e.map.select([1, 0]);
        expect(e.ms.selection, [1, 0]);

        await e.external(
          body: wi358BodyWith('  - Market\n', '  - Food hall\n'),
        );

        expect(wi358NodeAt(e.ms.doc, [1, 0]).text, 'Food hall');

        expect(e.ms.selection, isNull);
      },
    );
  });

  group('the own save landing (AC17)', () {
    test('the own save landing changes externalRevision zero times and clears history zero times', () async {
      final e = await wi358Map();
      e.map.run(const ToggleFold([0]));
      e.map.run(const SetText([2], 'Hostel'));
      e.map.select([2]);
      final first = e.ms;
      final states = _record(e);
      await e.fireDebounce();
      expect(e.updates, hasLength(1));

      // The revision poller hears of the device's own save.
      expect(await e.editor.serverChanged(wi358MapId), isFalse);
      await pumpEventQueue();

      expect(e.state.externalRevision, 0);
      expect(e.ms.canUndo, isTrue);
      expect(e.ms.undoLabel, 'Edit “Hostel”');
      expect(e.ms.selection, [2]);
      expect(
        _rises(first, states, (s) => !s.canUndo),
        0,
        reason: 'history never cleared',
      );
      e.map.undo();
      e.map.undo();
      expect(e.ms.doc.toBody(), wi358Body);
      expect(e.ms.viewState.collapsed, isEmpty);
    });
  });

  group('a change during an edit (AC18)', () {
    test('an external change during an edit leaves doc unchanged until endEdit then applies once and clears history once', () async {
      final e = await wi358Map();
      e.map.run(const ToggleFold([0]));
      e.map.select([2]);
      e.map.startEdit();
      e.map.updateEditText('Hotel');
      await e.fireDebounce();
      final typed = wi358BodyWith('- Stay\n', '- Hotel\n');
      expect(e.stored(wi358MapId).contentMd, typed);
      final first = e.ms;
      final states = _record(e);
      final budget = '$typed- Budget\n';

      expect(await e.external(body: budget), isTrue);

      expect(e.state.externalRevision, 1);
      expect(e.ms.doc.toBody(), typed);
      expect(e.ms.editing, isNotNull);
      expect(e.ms.editing!.path, [2]);
      expect(e.ms.canUndo, isTrue);

      e.map.endEdit();

      expect(e.ms.editing, isNull);
      expect(e.ms.doc.toBody(), budget);
      expect(wi358MainTexts(e.ms.doc), ['See', 'Eat', 'Hotel', 'Budget']);
      expect(e.ms.selection, [2]);
      expect(e.ms.canUndo, isFalse);
      expect(_rises(first, states, (s) => s.doc.toBody() == budget), 1);
      expect(_rises(first, states, (s) => !s.canUndo), 1);
      await e.fireDebounce();
      expect(e.updates, hasLength(1), reason: 'applying it writes nothing');
    });

    test(
      'typing after an external change mid edit keeps the external change',
      () async {
        final e = await wi358Map();
        e.map.select([2]);
        e.map.startEdit();
        e.map.updateEditText('Hotel');
        await e.fireDebounce();
        final typed = wi358BodyWith('- Stay\n', '- Hotel\n');
        await e.external(body: '$typed- Budget\n');

        e.map.updateEditText('Hotels');
        e.map.endEdit();
        await e.fireDebounce();

        final both = wi358BodyWith('- Stay\n', '- Hotels\n- Budget\n');
        expect(e.ms.doc.toBody(), both);
        expect(e.state.contentMd, both);
        expect(e.stored(wi358MapId).contentMd, both);
        expect(e.ms.canUndo, isFalse);
      },
    );

    test(
      'two external changes during one edit apply once when it ends',
      () async {
        final e = await wi358Map();
        e.map.select([0]);
        e.map.startEdit();
        final first = e.ms;
        final states = _record(e);

        await e.external(body: '$wi358Body- Walk\n');
        await e.external(body: '$wi358Body- Walk\n- Budget\n');
        expect(e.state.externalRevision, 2);
        expect(e.ms.doc.toBody(), wi358Body);

        e.map.endEdit();

        expect(e.ms.doc.toBody(), '$wi358Body- Walk\n- Budget\n');
        expect(_rises(first, states, (s) => s.doc.toBody() != wi358Body), 1);
      },
    );
  });

  group('external title and mind_map changes (AC19)', () {
    test(
      'an external title change updates the central node text live',
      () async {
        final e = await wi358Map();
        e.map.run(const ToggleFold([0]));
        await e.fireDebounce();

        expect(await e.external(title: 'Long weekend'), isTrue);

        expect(e.ms.doc.central.text, 'Long weekend');
        expect(e.ms.doc.title, 'Long weekend');
        expect(e.ms.doc.toBody(), wi358Body);
        expect(e.ms.canUndo, isFalse);

        // The mind_map half: a change to the view state from elsewhere
        // shows live and clears the history the same way.
        e.map.run(const SetText([2], 'Hostel'));
        await e.fireDebounce();
        expect(e.ms.canUndo, isTrue);
        expect(
          await e.external(mindMapJson: '{"collapsed":[["Eat"]]}'),
          isTrue,
        );
        expect(e.ms.viewState.collapsed, [
          ['Eat'],
        ]);
        expect(e.ms.canUndo, isFalse);
        expect(e.ms.canRedo, isFalse);
      },
    );

    test('an external mind_map change updates viewState live', () async {
      final e = await wi358Map();
      e.map.run(const SetText([2], 'Hostel'));
      e.map.select([0]);
      await e.fireDebounce();
      expect(e.ms.canUndo, isTrue);

      expect(
        await e.external(
          mindMapJson: '{"layout":"right","collapsed":[["Eat"]]}',
        ),
        isTrue,
      );

      expect(e.ms.viewState.layout, MindMapLayoutStyle.right);
      expect(e.ms.viewState.collapsed, [
        ['Eat'],
      ]);
      expect(e.ms.doc.toBody(), wi358BodyWith('- Stay\n', '- Hostel\n'));
      expect(e.ms.selection, [0]);
      expect(e.ms.canUndo, isFalse);
      expect(e.ms.canRedo, isFalse);
    });
  });
}
