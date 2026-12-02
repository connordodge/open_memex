// WI #260 (B3): contracts the read view's doc comments promise, pinned one
// by one. The meta line ("updated just now" after a save; the 200% "N h
// ago" ages), the excerpt card's day, an unresolved footer topic, the file
// row and image taps that do nothing, and ruling Q2's backlink excerpts
// (a failed source read shows the title only; at most 20 source reads).
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:open_memex_app/src/mobile/note/note_screen.dart';
import 'package:open_memex_app/src/mobile/read/read_footer.dart';
import 'package:open_memex_app/src/mobile/read/read_view.dart';
import 'package:open_memex_app/src/state/mobile/mobile_selection.dart';
import 'package:open_memex_app/src/state/note_state.dart';

import '../../support/font_fetch_hold.dart';
import '../../support/mobile_pump.dart';
import '../../support/mobile_read_rig.dart';
import '../../support/mobile_shell_rig.dart';

final _ios = TargetPlatformVariant.only(TargetPlatform.iOS);

String _api(String rest) => '/vaults/$mobileVaultName/api/v1$rest';

/// Serves note [id] on [rig]'s fake server.
void _serveNote(
  ReadRig rig,
  String id,
  String title,
  String body, {
  String? role,
  int? updatedAt,
}) {
  rig.server.route(
    'GET',
    _api('/notes/$id'),
    json: readNoteJson(id, title, body, role: role, updatedAt: updatedAt),
  );
  rig.server.route('GET', _api('/notes/$id/links/in'), json: {'links': []});
}

void main() {
  holdFontFetches();

  group('meta line', () {
    testWidgets(
      'the meta line reads updated just now once a save of the note landed',
      (tester) async {
        final rig = await pumpMobileRead(tester);
        await rig.openNote(tester, readNoteId);
        expect(
          shown(find.text('topic note · updated 2 hours ago')),
          findsOneWidget,
        );

        await tapShown(tester, find.byKey(readTaskKey(5)));

        expect(rig.saves(readNoteId), hasLength(1));
        expect(
          shown(find.text('topic note · updated just now')),
          findsOneWidget,
        );
        expect(find.text('topic note · updated 2 hours ago'), findsNothing);
      },
      variant: _ios,
    );

    testWidgets(
      'the meta line ages from the time of the save and not from each rebuild',
      (tester) async {
        final rig = await pumpMobileRead(tester);
        await rig.openNote(tester, readNoteId);
        await tapShown(tester, find.byKey(readTaskKey(5)));
        expect(
          shown(find.text('topic note · updated just now')),
          findsOneWidget,
        );

        rig.shell.mobile.clock.advance(const Duration(hours: 2));
        await rig.shell.resize(tester, const Size(391, 844));

        expect(
          shown(find.text('topic note · updated 2 hours ago')),
          findsOneWidget,
          reason: 'two hours after the save',
        );
        expect(find.text('topic note · updated just now'), findsNothing);

        // A later save (version 9) is a new save time.
        rig.server.route(
          'PATCH',
          _api('/notes/$readNoteId'),
          json: {
            'note_id': readNoteId,
            'version': 9,
            'updated_at': readNow.millisecondsSinceEpoch,
          },
        );
        await tapShown(tester, find.byKey(readTaskKey(5)));
        expect(rig.saves(readNoteId), hasLength(2));
        expect(
          shown(find.text('topic note · updated just now')),
          findsOneWidget,
          reason: 'the second save landed now',
        );
      },
      variant: _ios,
    );

    testWidgets('a note with no update time shows only its kind', (
      tester,
    ) async {
      final rig = await pumpMobileRead(tester);
      _serveNote(rig, ryeNoteId, ryeNoteTitle, 'Rye body.\n', updatedAt: 0);
      await rig.openNote(tester, ryeNoteId);

      expect(shown(find.text('note')), findsOneWidget);
      expect(find.textContaining('updated'), findsNothing);
    }, variant: _ios);

    testWidgets('at text scale 2.0 the meta line gives the short age', (
      tester,
    ) async {
      final rig = await pumpMobileRead(tester, textScale: 2.0);
      await rig.openNote(tester, readNoteId);

      expect(shown(find.text('topic note · 2 h ago')), findsOneWidget);
      expect(find.textContaining('updated'), findsNothing);
    }, variant: _ios);

    testWidgets('at text scale 2.0 each age band reads its unit', (
      tester,
    ) async {
      final rig = await pumpMobileRead(tester, textScale: 2.0);
      const cases = <(Duration, String)>[
        (Duration(seconds: 59), 'note · just now'),
        (Duration(seconds: 60), 'note · 1 min ago'),
        (Duration(minutes: 59), 'note · 59 min ago'),
        (Duration(minutes: 60), 'note · 1 h ago'),
        (Duration(hours: 23), 'note · 23 h ago'),
        (Duration(hours: 24), 'note · 1 d ago'),
        (Duration(days: 6), 'note · 6 d ago'),
        (Duration(days: 7), 'note · 1 w ago'),
        (Duration(days: 15), 'note · 2 w ago'),
      ];
      for (final (i, (age, text)) in cases.indexed) {
        final id = '01M5RDAGE${i.toString().padLeft(17, '0')}';
        _serveNote(
          rig,
          id,
          'Aged note $i',
          'Body $i.\n',
          updatedAt: readNow.subtract(age).millisecondsSinceEpoch,
        );
        await rig.openNote(tester, id);
        expect(shown(find.text(text)), findsOneWidget, reason: '$age');
      }
    }, variant: _ios);
  });

  group('excerpt day', () {
    testWidgets(
      'tapping an excerpt day opens that day note and does not enter edit',
      (tester) async {
        final rig = await pumpMobileRead(tester);
        await rig.openNote(tester, readNoteId);
        final day = find.text('2026-11-28', findRichText: true);
        await rig.reveal(tester, day);

        await tapText(tester, '2026-11-28');

        expect(rig.state.stackOf(MobileTab.topics).map((e) => e.noteId), [
          readNoteId,
          day28NoteId,
        ], reason: 'opened through MobileSelection');
        expect(find.byKey(editorStandInKey(readNoteId)), findsNothing);
      },
      variant: _ios,
    );

    testWidgets(
      'tapping the day of an excerpt whose note is unknown opens nothing',
      (tester) async {
        final rig = await pumpMobileRead(tester);
        _serveNote(
          rig,
          ryeNoteId,
          ryeNoteTitle,
          'Before.\n\n![[2031-01-02#^b1]]\n',
        );
        await rig.openNote(tester, ryeNoteId);
        final day = find.text('2031-01-02', findRichText: true);
        await rig.reveal(tester, day);
        final stack = rig.state.stackOf(MobileTab.topics);

        await tapText(tester, '2031-01-02');

        expect(rig.state.stackOf(MobileTab.topics), stack);
        expect(find.byKey(editorStandInKey(ryeNoteId)), findsNothing);
      },
      variant: _ios,
    );
  });

  group('title cap', () {
    /// Serves `GET /titles` with [count] titles: the fixture's and filler.
    /// Today's field has the focus on launch and its keyboard row (the
    /// accessory bar's suggestions) already loaded the titles (WI #308), so
    /// the list is read again once [count] are served.
    Future<void> serveTitles(
      WidgetTester tester,
      ReadRig rig,
      int count,
    ) async {
      final titles = <Map<String, Object?>>[
        {'id': ryeNoteId, 'title': ryeNoteTitle, 'updated_at': readUpdatedAt},
        {'id': day28NoteId, 'title': '2026-11-28', 'updated_at': readUpdatedAt},
        for (var i = 0; i < count - 2; i++)
          {
            'id': '01M5RDF1LLER${i.toString().padLeft(14, '0')}',
            'title': 'Filler note $i',
            'updated_at': readUpdatedAt,
          },
      ];
      rig.server.route(
        'GET',
        _api('/titles?limit=1000'),
        json: {'titles': titles},
      );
      rig.container.invalidate(noteTitlesAsyncProvider);
      await tester.runAsync(
        () => rig.container.read(noteTitlesAsyncProvider.future),
      );
    }

    testWidgets(
      'with 1000 titles tapping an excerpt day still opens that day note',
      (tester) async {
        final rig = await pumpMobileRead(tester);
        await serveTitles(tester, rig, 1000);
        await rig.openNote(tester, readNoteId);
        final day = find.text('2026-11-28', findRichText: true);
        await rig.reveal(tester, day);
        expect(
          rig.read(noteTitlesAsyncProvider).value?.value,
          hasLength(1000),
          reason: 'the titles list is at its cap',
        );

        await tapText(tester, '2026-11-28');

        expect(rig.state.stackOf(MobileTab.topics).map((e) => e.noteId), [
          readNoteId,
          day28NoteId,
        ], reason: 'found through the daily domain, not the titles');
        expect(find.byKey(editorStandInKey(readNoteId)), findsNothing);
      },
      variant: _ios,
    );

    testWidgets(
      'with 1000 titles tapping a wikilink opens nothing and shows no prompt',
      (tester) async {
        final rig = await pumpMobileRead(tester);
        await serveTitles(tester, rig, 1000);
        await rig.openNote(tester, readNoteId);
        expect(rig.read(noteTitlesAsyncProvider).value?.value, hasLength(1000));
        final stack = rig.state.stackOf(MobileTab.topics);

        await tapText(tester, 'Rye ratios');
        await tapText(tester, 'Bakers percentages');

        expect(rig.state.stackOf(MobileTab.topics), stack);
        expect(find.textContaining('No note called'), findsNothing);
        expect(find.byKey(editorStandInKey(readNoteId)), findsNothing);
      },
      variant: _ios,
    );
  });

  group('daily note footer', () {
    const dailyId = '01M5RDDAY27N0TE00000000012';
    const fenced =
        'Before the fence\n'
        '```\n'
        '<!-- memex:topics -->\n'
        'inside the fence\n'
        '```\n'
        'After the fence\n';

    testWidgets(
      'a daily note ends at its first footer marker even inside fenced code',
      (tester) async {
        final rig = await pumpMobileRead(tester);
        _serveNote(rig, dailyId, '2026-11-27', fenced, role: 'daily');
        await rig.openNote(tester, dailyId);

        expect(shownRichTextContaining('Before the fence'), findsOneWidget);
        expect(find.textContaining('inside the fence'), findsNothing);
        expect(find.textContaining('After the fence'), findsNothing);
      },
      variant: _ios,
    );

    testWidgets(
      'any other note keeps text after a footer marker inside fenced code',
      (tester) async {
        final rig = await pumpMobileRead(tester);
        _serveNote(rig, ryeNoteId, ryeNoteTitle, fenced);
        await rig.openNote(tester, ryeNoteId);

        expect(shownRichTextContaining('Before the fence'), findsOneWidget);
        expect(shownRichTextContaining('inside the fence'), findsOneWidget);
        expect(shownRichTextContaining('After the fence'), findsOneWidget);
      },
      variant: _ios,
    );
  });

  group('footer topic', () {
    testWidgets('tapping a footer topic with no note asks to create it', (
      tester,
    ) async {
      final created = <String>[];
      final rig = await pumpMobileRead(
        tester,
        overrides: [
          mobileReadViewSlotProvider.overrideWithValue(
            (noteId) =>
                ReadView(noteId: noteId, onCreateFromUnresolved: created.add),
          ),
        ],
      );
      _serveNote(
        rig,
        ryeNoteId,
        ryeNoteTitle,
        'Body.\n<!-- memex:topics -->\n[[Nowhere~about]]\n',
      );
      await rig.openNote(tester, ryeNoteId);
      await rig.reveal(
        tester,
        find.textContaining('Nowhere', findRichText: true),
      );
      final stack = rig.state.stackOf(MobileTab.topics);

      await tapText(tester, 'Nowhere');

      expect(find.text('No note called Nowhere.'), findsOneWidget);
      expect(rig.state.stackOf(MobileTab.topics), stack);
      await tapShown(tester, find.text('Create'));
      expect(created, ['Nowhere']);
    }, variant: _ios);
  });

  group('taps that do nothing', () {
    testWidgets('a tap on a file row does nothing', (tester) async {
      final rig = await pumpMobileRead(tester);
      await rig.openNote(tester, photoNoteId);
      final row = shown(find.text(readFileName));
      expect(row, findsOneWidget);
      final requests = rig.requests.length;

      await tester.tap(row);
      await settleMobile(tester);

      expect(find.byKey(editorStandInKey(photoNoteId)), findsNothing);
      expect(shown(find.byKey(readViewKey)), findsOneWidget);
      expect(rig.opener.opened, isEmpty);
      expect(rig.requests.length, requests, reason: 'no request');
    }, variant: _ios);

    testWidgets('a tap on an inline image makes no request and opens nothing', (
      tester,
    ) async {
      final rig = await pumpMobileRead(tester);
      await rig.openNote(tester, photoNoteId);
      final requests = rig.requests.length;

      await tester.tap(shown(find.byKey(readImageKey(readImageName))));
      await settleMobile(tester);

      expect(rig.opener.opened, isEmpty);
      expect(rig.requests.length, requests);
      expect(rig.state.visibleNoteId, photoNoteId);
    }, variant: _ios);
  });

  group('backlink excerpts (ruling Q2)', () {
    testWidgets('a backlink whose source read fails shows its title only', (
      tester,
    ) async {
      final semantics = tester.ensureSemantics();
      final rig = await pumpMobileRead(tester);
      rig.server.route(
        'GET',
        _api('/notes/$day30NoteId'),
        status: 500,
        json: {'error': 'boom'},
      );
      rig.server.route(
        'GET',
        _api('/notes/$day29NoteId'),
        status: 404,
        json: {'error': 'missing'},
      );
      _serveNote(rig, breadNoteId, 'Bread baking', 'Nothing about it.\n');
      await rig.openNote(tester, readNoteId);
      await rig.reveal(tester, find.text('BACKLINKS · 3', findRichText: true));
      await rig.reveal(tester, find.text('Bread baking', findRichText: true));

      for (final b in readBacklinks) {
        expect(
          shownRichTextContaining(b.title),
          findsOneWidget,
          reason: b.title,
        );
        expect(
          find.textContaining(b.excerpt, findRichText: true),
          findsNothing,
          reason: 'no excerpt of ${b.title}',
        );
        expect(
          tapTargetNode(tester, b.title).label,
          b.title,
          reason: 'VoiceOver reads the title only',
        );
      }
      expect(tester.takeException(), isNull);
      semantics.dispose();
    }, variant: _ios);

    testWidgets(
      'a backlink with an excerpt reads its title then its excerpt aloud',
      (tester) async {
        final semantics = tester.ensureSemantics();
        final rig = await pumpMobileRead(tester);
        await rig.openNote(tester, readNoteId);
        await rig.reveal(
          tester,
          find.textContaining(readBacklinks.last.excerpt, findRichText: true),
        );

        final b = readBacklinks.last;
        expect(
          tapTargetNode(tester, b.title).label,
          '${b.title}, ${b.excerpt}',
        );
        semantics.dispose();
      },
      variant: _ios,
    );

    testWidgets('more than 20 backlinks read exactly 20 source notes', (
      tester,
    ) async {
      final rig = await pumpMobileRead(tester);
      const total = 25;
      String id(int i) => '01M5RDBLK${i.toString().padLeft(17, '0')}';
      String title(int i) => 'Source ${i.toString().padLeft(2, '0')}';
      for (var i = 0; i < total; i++) {
        _serveNote(
          rig,
          id(i),
          title(i),
          'See [[$readNoteTitle]] in source $i\n',
        );
      }
      rig.server.route(
        'GET',
        _api('/notes/$readNoteId/links/in'),
        json: {
          'links': [
            for (var i = 0; i < total; i++)
              {
                'id': '01M5RDL1NK${i.toString().padLeft(16, '0')}',
                'from_note_id': id(i),
                'to_note_id': readNoteId,
                'link_text': readNoteTitle,
                'kind': 'references',
                'label': null,
                'position': 0,
                'source': 'wikilink',
              },
          ],
        },
      );
      rig.server.route(
        'POST',
        _api('/titles/lookup'),
        json: {
          'titles': {
            readNoteId: readNoteTitle,
            for (var i = 0; i < total; i++) id(i): title(i),
          },
        },
      );
      expect(readBacklinkExcerptCap, 20);

      await rig.openNote(tester, readNoteId);
      await rig.reveal(
        tester,
        find.text('BACKLINKS · $total', findRichText: true),
      );
      await settleMobile(tester);

      var reads = 0;
      for (var i = 0; i < total; i++) {
        final gets = rig.shell.noteGets(id(i));
        reads += gets;
        expect(
          gets,
          i < readBacklinkExcerptCap ? 1 : 0,
          reason: 'source reads of ${title(i)}',
        );
        expect(
          find.text(title(i), findRichText: true),
          findsOneWidget,
          reason: 'every row shows its title',
        );
        expect(
          find.text('See $readNoteTitle in source $i', findRichText: true),
          i < readBacklinkExcerptCap ? findsOneWidget : findsNothing,
          reason: 'excerpt of ${title(i)}',
        );
      }
      expect(reads, 20);
    }, variant: _ios);
  });
}
