// WI #362 (A8, Spec #349 R46, D15): `state/mind_map_links.dart`'s Turn into
// note create, which the phone's map (C4,
// #374) calls too. The create sends `memex add` with the node text as the
// title, A2's `turnIntoNoteBody` as the body and no role; its refusals read
// as `A note called “X” already exists` (title_conflict) or the server's
// message without its `add failed: ` label. Invented note text only.
import 'package:flutter_test/flutter_test.dart';
import 'package:open_memex_app/src/memex_cli.dart';
import 'package:open_memex_app/src/mind_map/mind_map_document.dart';
import 'package:open_memex_app/src/mind_map/mind_map_edits.dart';
import 'package:open_memex_app/src/state/mind_map_links.dart';

import '../support/editor_access_doubles.dart';
import '../support/fake_memex_cli.dart';
import '../support/fake_vault_db.dart';
import '../support/footer_cli_fakes.dart';

const _vault = '/vaults/My Vault';

const _body =
    '- Eat & drink\n'
    '  - Ginjinha in Rossio\n'
    '    - By the square\n'
    '  - Tram 28\n'
    '    Ride it early, before the queue.\n'
    '\n'
    '    Bring coins for the ticket.\n'
    '  - Time Out Market\n';

MindMapDocument _doc() => MindMapDocument.parse('Trip to Lisbon', _body);

/// A notes domain over a fresh vault whose fake `memex add` creates notes
/// (title_conflict for a title already in the vault).
({EditorNotesAccess notes, FakeMemexCli cli, FakeVaultDb db}) _notes() {
  final db = FakeVaultDb.v5();
  addTearDown(db.close);
  final cli = FakeMemexCli()..onAddCreates(db);
  return (
    notes: EditorNotesAccess(vaultPath: _vault, db: db, cli: cli),
    cli: cli,
    db: db,
  );
}

void main() {
  group('AC12 AC13 the create (R46, D15)', () {
    test('the create of a node with no continuation lines sends its title, a heading body and no role', () async {
      final s = _notes();
      final id = await createNoteFromMindMapNode(s.notes, _doc(), [0, 0]);

      final adds = s.cli.callsFor('add');
      expect(adds, hasLength(1));
      expect(adds.single.flag('title'), 'Ginjinha in Rossio');
      expect(adds.single.stdinBody, '# Ginjinha in Rossio\n\n');
      expect(adds.single.args, isNot(contains('--role')));
      expect(s.notes.writes, ['addNote:Ginjinha in Rossio:null']);
      expect(id, createdPlainId, reason: 'the new note id');
      expect(s.db.getNote(createdPlainId)?.title, 'Ginjinha in Rossio');
    });

    test('the create of a node with continuation lines sends those lines without their indent', () async {
      final s = _notes();
      final doc = _doc();
      await createNoteFromMindMapNode(s.notes, doc, [0, 1]);

      expect(s.cli.callsFor('add'), hasLength(1));

      final add = s.cli.callsFor('add').single;
      expect(add.flag('title'), 'Tram 28');
      expect(
        add.stdinBody,
        'Ride it early, before the queue.\n\nBring coins for the ticket.',
      );
      expect(add.stdinBody, turnIntoNoteBody(doc, [0, 1]));
      expect(add.args, isNot(contains('--role')));
    });

    test(
      'the create builds its title and body from runtime node text',
      () async {
        final s = _notes();
        final name = ['Pastéis', 'de', 'nata'].join(' ');
        final doc = MindMapDocument.parse('Trip', '- Eat\n  - $name\n');
        await createNoteFromMindMapNode(s.notes, doc, [0, 0]);

        expect(s.cli.callsFor('add'), hasLength(1));

        final add = s.cli.callsFor('add').single;
        expect(add.flag('title'), name);
        expect(add.stdinBody, '# $name\n\n');
      },
    );

    test(
      'a refused create reaches the caller and writes nothing else',
      () async {
        final s = _notes();
        s.db.seedNote(id: '01J9TEXT0000000000000009362', title: 'Tram 28');

        await expectLater(
          createNoteFromMindMapNode(s.notes, _doc(), [0, 1]),
          throwsA(
            isA<MemexException>().having(
              (e) => e.code,
              'code',
              'title_conflict',
            ),
          ),
        );
        expect(s.notes.writes, ['addNote:Tram 28:null']);
      },
    );
  });

  group('AC16 the refusal text (R46)', () {
    test('a title conflict reads A note called X already exists', () {
      final e = MemexException(
        'add failed: a note titled "Ginjinha in Rossio" already exists',
        code: 'title_conflict',
      );
      expect(
        mindMapCreateErrorText(e, 'Ginjinha in Rossio'),
        'A note called “Ginjinha in Rossio” already exists',
      );
      expect(
        mindMapCreateErrorText(e, 'Tram 28'),
        'A note called “Tram 28” already exists',
        reason: 'the title given, not the server text',
      );
    });

    test('another title error reads the server message without its label', () {
      expect(
        mindMapCreateErrorText(
          MemexException(
            'add failed: title invalid: title is too long',
            code: 'internal',
          ),
          'Ginjinha in Rossio',
        ),
        'title invalid: title is too long',
      );
      // A legacy (non-JSON) failure has no code.
      expect(
        mindMapCreateErrorText(
          MemexException('add failed: disk full'),
          'Ginjinha in Rossio',
        ),
        'disk full',
      );
    });
  });

  group('AC12 which text can title a note its link reaches (R46)', () {
    test('mindMapLinkableTitle refuses blank text and text holding a bracket a bar a tilde or a newline', () {
      for (final ok in ['Ginjinha in Rossio', ' Tram 28 ', 'Cafe, bar & grill']) {
        expect(mindMapLinkableTitle(ok), isTrue, reason: '"$ok"');
      }
      for (final bad in [
        '',
        '   ',
        'Tea | coffee',
        'Tea ~ coffee',
        'Read [draft',
        'draft] read',
        'Room [2]',
        'two\nlines',
      ]) {
        expect(mindMapLinkableTitle(bad), isFalse, reason: '"$bad"');
      }
    });
  });
}
