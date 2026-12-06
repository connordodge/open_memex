// WI #362 (A8, Spec #349 R8, R46, R54, D2, D15): the node menu's `Turn into
// note` creates a note with the node text as its title (`addNote`, no role,
// body = A2's `turnIntoNoteBody`: the continuation lines without their
// indent, else `# <Title>\n\n`), then runs A2's `TurnIntoNote`: the node
// becomes `[[Title]]`, its children and continuation lines stay byte for
// byte. One undo step; undoing it leaves the created note. Disabled on the
// central node and on a node holding a wikilink. A refused create shows an
// error snackbar over the map (`A note called “X” already exists`, or the
// server's message) and writes nothing; an unreachable vault shows
// `guardVaultWrite`'s snackbar. A busy guard makes a second activation in
// the same frame a no-op. Seams: `wi362_links_rig.dart`. Invented note text
// only.
import 'package:flutter/gestures.dart';
import 'package:flutter/rendering.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:open_memex_app/src/theme/colors.dart';

import '../../support/editor_access_doubles.dart';
import '../../support/fake_memex_cli.dart';
import '../../support/font_fetch_hold.dart';
import '../../support/footer_cli_fakes.dart';
import '../../support/mind_map_keyboard_rig.dart';
import '../../support/mind_map_pump.dart';
import '../../support/wi362_links_rig.dart';

const _z = LogicalKeyboardKey.keyZ;
const _turn = 'Turn into note';

/// The id the fake `memex add` gives a second created note.
const _secondNoteId = '01J9TEXT0000000000000004362';

/// Keys: c, 0 Eat & drink, 0.0 Ginjinha in Rossio (one child, 0.0.0 By the
/// square), 0.1 Tram 28 (continuation lines with a blank line between),
/// 0.2 Time Out Market, 1 Where to stay, 1.0 [[Lisbon stays]].
const _body =
    '- Eat & drink\n'
    '  - Ginjinha in Rossio\n'
    '    - By the square\n'
    '  - Tram 28\n'
    '    Ride it early, before the queue.\n'
    '\n'
    '    Bring coins for the ticket.\n'
    '    - Line 28E\n'
    '  - Time Out Market\n'
    '- Where to stay\n'
    '  - [[Lisbon stays]]\n';

String _with(String line, String replacement) {
  expect(_body, contains(line));
  return _body.replaceFirst(line, replacement);
}

/// The text of every snackbar shown.
String _snackText(MindMapHarness h) => h.textUnder(find.byType(SnackBar));

void main() {
  holdFontFetches();

  group('AC12 AC13 AC14 turning a node into a note (R8, R46)', () {
    testWidgets(
      'Turn into note on Ginjinha in Rossio adds one note with a heading body then writes the link once',
      (tester) async {
        final h = await wi362Pump(tester, body: _body);
        final saved = h.updates.length;

        await h.menuAction('0.0', _turn);
        await h.settle();

        expect(h.adds, hasLength(1));
        final add = h.adds.single;
        expect(add.flag('title'), 'Ginjinha in Rossio');
        expect(add.stdinBody, '# Ginjinha in Rossio\n\n');
        expect(add.args, isNot(contains('--role')));
        expect(h.addWrites, ['addNote:Ginjinha in Rossio:null']);

        expect(h.textOf('0.0'), '[[Ginjinha in Rossio]]');
        expect(h.nodeAt('0.0.0')?.text, 'By the square');
        expect(
          h.body,
          _with('  - Ginjinha in Rossio\n', '  - [[Ginjinha in Rossio]]\n'),
        );
        expect(h.ms.undoLabel, 'Turn “Ginjinha in Rossio” into a note');
        await h.fireDebounce();
        expect(h.updates.length - saved, 1);
        expect(h.notes.updateBodies.last, h.body);
        expect(
          h.notes.writes.indexWhere((w) => w.startsWith('addNote:')),
          lessThan(
            h.notes.writes.indexWhere((w) => w.startsWith('updateNote:')),
          ),
          reason: 'the note first, then the map',
        );
        // The node now draws as a link chip.
        expect(h.linkChip('0.0'), findsOneWidget);
        expect(h.db.getNote(createdPlainId)?.title, 'Ginjinha in Rossio');
      },
    );

    testWidgets(
      'Turn into note on a node with continuation lines sends them without their indent and keeps them in the map',
      (tester) async {
        final h = await wi362Pump(tester, body: _body);

        await h.menuAction('0.1', _turn);
        await h.settle();

        expect(h.adds, hasLength(1));
        final add = h.adds.single;
        expect(add.flag('title'), 'Tram 28');
        expect(
          add.stdinBody,
          'Ride it early, before the queue.\n\nBring coins for the ticket.',
        );
        expect(add.args, isNot(contains('--role')));
        expect(h.body, _with('  - Tram 28\n', '  - [[Tram 28]]\n'));
        expect(
          h.body,
          contains(
            '    Ride it early, before the queue.\n'
            '\n'
            '    Bring coins for the ticket.\n'
            '    - Line 28E\n',
          ),
          reason: 'the continuation lines stay byte for byte',
        );
      },
    );

    testWidgets(
      'Command Z after Turn into note restores the node text with one write and deletes no note',
      (tester) async {
        final h = await wi362Pump(tester, body: _body);
        final saved = h.updates.length;
        await h.menuAction('0.0', _turn);
        await h.settle();
        await h.fireDebounce();
        expect(h.updates.length - saved, 1);

        await h.press(_z, wi360Meta);

        expect(h.textOf('0.0'), 'Ginjinha in Rossio');
        expect(h.body, _body);
        await h.fireDebounce();
        expect(h.updates.length - saved, 2, reason: 'the undo saves once');
        expect(h.notes.updateBodies.last, _body);
        expect(h.deleteWrites, isEmpty);
        expect(h.cli.callsFor('rm'), isEmpty);
        expect(
          h.db.getNote(createdPlainId)?.title,
          'Ginjinha in Rossio',
          reason: 'the created note stays',
        );
        expect(h.ms.canUndo, isFalse, reason: 'it was one step');
      },
    );
  });

  group('AC15 when Turn into note is disabled (R46)', () {
    testWidgets(
      'Turn into note is enabled on a plain node and disabled on a linked node and the central node',
      (tester) async {
        final h = await wi362Pump(tester, body: _body);

        await h.rightClick('0.2');
        expect(h.menuRowColor(_turn), OmColors.fg0, reason: 'plain: enabled');
        await h.press(LogicalKeyboardKey.escape);

        for (final key in ['1.0', 'c']) {
          await h.rightClick(key);
          expect(h.menuRowColor(_turn), OmColors.fg3, reason: '$key disabled');
          await tester.tap(h.menuRow(_turn), kind: PointerDeviceKind.mouse);
          await h.settle();
          if (h.nodeMenu.evaluate().isNotEmpty) {
            await h.press(LogicalKeyboardKey.escape);
          }
        }
        expect(h.adds, isEmpty);
        expect(h.addWrites, isEmpty);
        expect(h.body, _body);
        expect(h.ms.canUndo, isFalse);
      },
    );
  });

  group('AC15 text a link would not reach (R46)', () {
    const body =
        '- Eat & drink\n'
        '  - Tea | coffee\n'
        '  - Tea ~ coffee\n'
        '  - Read [draft]\n'
        '  - Time Out Market\n';

    testWidgets(
      'Turn into note is disabled on text holding a bar a tilde or a bracket and makes no note',
      (tester) async {
        final h = await wi362Pump(tester, body: body);

        for (final key in ['0.0', '0.1', '0.2']) {
          await h.rightClick(key);
          expect(h.menuRowColor(_turn), OmColors.fg3, reason: '$key disabled');
          await tester.tap(h.menuRow(_turn), kind: PointerDeviceKind.mouse);
          await h.settle();
          if (h.nodeMenu.evaluate().isNotEmpty) {
            await h.press(LogicalKeyboardKey.escape);
          }
        }
        expect(h.adds, isEmpty);
        expect(h.addWrites, isEmpty);
        expect(h.body, body);
        expect(h.ms.canUndo, isFalse);

        // Plain text still turns into a note.
        await h.menuAction('0.3', _turn);
        expect(h.adds, hasLength(1));
        expect(h.textOf('0.3'), '[[Time Out Market]]');
      },
    );
  });

  group('AC16 AC18 refused creates (R46, R54)', () {
    testWidgets(
      'a title conflict shows A note called Ginjinha in Rossio already exists and writes nothing',
      (tester) async {
        final h = await wi362Pump(tester, body: _body, ginjinhaTaken: true);
        final saved = h.updates.length;

        await h.menuAction('0.0', _turn);
        await h.settle();

        expect(h.adds, hasLength(1), reason: 'the create was tried');
        expect(find.byType(SnackBar), findsOneWidget);
        expect(
          find.descendant(
            of: find.byType(SnackBar),
            matching: find.text(
              'A note called “Ginjinha in Rossio” already exists',
              findRichText: true,
            ),
          ),
          findsOneWidget,
        );
        expect(h.view, findsOneWidget, reason: 'over the map');
        expect(h.textOf('0.0'), 'Ginjinha in Rossio');
        expect(h.body, _body);
        expect(h.ms.canUndo, isFalse);
        await h.fireDebounce();
        expect(h.updates.length - saved, 0);

        // The refusal released the busy flag: another node still turns.
        await h.menuAction('0.2', _turn);
        expect(h.adds, hasLength(2));
        expect(h.textOf('0.2'), '[[Time Out Market]]');
      },
    );

    testWidgets('a server title error shows its message and writes nothing', (
      tester,
    ) async {
      final h = await wi362Pump(tester, body: _body);
      h.cli.on(
        'add',
        (_) =>
            FakeMemexCli.error('internal', 'title invalid: title is too long'),
      );
      final saved = h.updates.length;

      await h.menuAction('0.0', _turn);
      await h.settle();

      expect(h.adds, hasLength(1));
      expect(find.byType(SnackBar), findsOneWidget);
      final text = _snackText(h);
      expect(text, contains('titleinvalid:titleistoolong'));
      expect(text, isNot(contains('addfailed')), reason: 'mobileServerText');
      expect(text, isNot(contains('alreadyexists')));
      expect(h.body, _body);
      await h.fireDebounce();
      expect(h.updates.length - saved, 0);
    });

    testWidgets(
      'on an unreachable vault Turn into note shows the reach snackbar and leaves the body',
      (tester) async {
        final h = await wi362Pump(tester, body: _body);
        h.notes.writeError = unreachableNas;
        final saved = h.updates.length;

        await h.menuAction('0.0', _turn);
        await h.settle();

        expect(h.addWrites, hasLength(1), reason: 'the create was tried');
        expect(
          find.descendant(
            of: find.byType(SnackBar),
            matching: find.text(unreachableNasSnack, findRichText: true),
          ),
          findsOneWidget,
        );
        expect(h.textOf('0.0'), 'Ginjinha in Rossio');
        expect(h.body, _body);
        expect(h.ms.canUndo, isFalse);
        await h.fireDebounce();
        expect(h.updates.length - saved, 0);
      },
    );
  });

  group('AC17 the busy guard', () {
    testWidgets(
      'two semantics taps on Turn into note with no pump between add one note',
      (tester) async {
        final semantics = tester.ensureSemantics();
        final h = await wi362Pump(tester, body: _body);
        await h.rightClick('0.0');
        expect(h.nodeMenu, findsOneWidget);

        final node = tester.getSemantics(h.menuRow(_turn));
        expect(node.getSemanticsData().hasAction(SemanticsAction.tap), isTrue);
        node.owner!.performAction(node.id, SemanticsAction.tap);
        node.owner!.performAction(node.id, SemanticsAction.tap);
        await h.settle();
        await h.fireDebounce();

        expect(h.adds, hasLength(1));
        expect(h.addWrites, hasLength(1));
        expect(find.byType(SnackBar), findsNothing, reason: 'no refusal');
        expect(h.textOf('0.0'), '[[Ginjinha in Rossio]]');

        // The create finished: the guard is open again.
        h.cli.onAddCreates(h.db, plainId: _secondNoteId);
        await h.menuAction('0.2', _turn);
        expect(h.adds, hasLength(2));
        expect(h.textOf('0.2'), '[[Time Out Market]]');
        semantics.dispose();
      },
    );
  });
}
