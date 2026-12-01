// WI #259 (B2): the documented contracts of the Mobile lists the AC tests
// leave open: the VoiceOver structure of each row (one leaf button with an
// exact label; expanded state on folders; headers on month headers), the
// edited-age units, tag note subtitles, the Notes A-Z order, the Topics
// count and indentation, Retry on a server that answers, Retry on a vault
// that is not hosted, and the per-vault state of the Notes sort and the
// selected tag.
import 'dart:ui' show Tristate;

import 'package:flutter/rendering.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:lucide_icons_flutter/lucide_icons.dart';
import 'package:material_ui/material_ui.dart';
import 'package:open_memex_app/src/db.dart' show NoteListItem;
import 'package:open_memex_app/src/db/tags_reads.dart';
import 'package:open_memex_app/src/mobile/lists/list_parts.dart';
import 'package:open_memex_app/src/mobile/lists/notes_list.dart';
import 'package:open_memex_app/src/mobile/lists/tags_list.dart';
import 'package:open_memex_app/src/mobile/lists/topics_list.dart';
import 'package:open_memex_app/src/state/hosted_identity.dart'
    show hostedClientForServerProvider, hostedServerNameProvider;
import 'package:open_memex_app/src/state/mobile/mobile_selection.dart';
import 'package:open_memex_app/src/state/topics_tree.dart';
import 'package:open_memex_app/src/state/vault_state.dart';

import '../../support/font_fetch_hold.dart';
import '../../support/mobile_lists_rig.dart';
import '../../support/mobile_pump.dart';
import '../../support/mobile_shell_rig.dart';

final _ios = TargetPlatformVariant.only(TargetPlatform.iOS);

/// The one VoiceOver node labelled exactly [label]: a leaf button that
/// runs a tap (no merged children, no merged siblings).
SemanticsNode _wi259Leaf(String label) {
  final nodes = find.semantics.byLabel(label).evaluate().toList();
  expect(nodes, hasLength(1), reason: 'one node labelled "$label"');
  final node = nodes.single;
  final data = node.getSemanticsData();
  expect(data.label, label, reason: 'the label is exactly "$label"');
  expect(data.flagsCollection.isButton, isTrue, reason: '$label is a button');
  expect(data.hasAction(SemanticsAction.tap), isTrue, reason: '$label taps');
  expect(node.childrenCount, 0, reason: '$label is a leaf');
  expect(node.isMergedIntoParent, isFalse, reason: '$label is its own node');
  return node;
}

NoteListItem _wi259Note(String id, String title) =>
    NoteListItem(id: id, title: title, snippet: '', version: 1, updatedAt: 0);

FolderNode _wi259Folder(
  String id, {
  List<FolderNode> children = const [],
  List<String> topics = const [],
}) => FolderNode(
  id: id,
  name: id,
  pinned: false,
  depth: 0,
  children: children,
  topics: [
    for (final t in topics) TopicNode(noteId: t, title: t, pinned: false),
  ],
);

void main() {
  holdFontFetches();

  group('AC6 edited age and subtitles', () {
    test('the edited age reads just now minutes hours days and weeks with singular units at one', () {
      final now = DateTime(2026, 11, 30, 9);
      String ago(Duration d) =>
          mobileEditedAgo(now.subtract(d).millisecondsSinceEpoch, now);
      const cases = [
        (Duration.zero, 'just now'),
        (Duration(seconds: 59, milliseconds: 999), 'just now'),
        (Duration(minutes: 1), '1 minute ago'),
        (Duration(minutes: 2), '2 minutes ago'),
        (Duration(minutes: 59, seconds: 59), '59 minutes ago'),
        (Duration(hours: 1), '1 hour ago'),
        (Duration(hours: 2), '2 hours ago'),
        (Duration(hours: 23, minutes: 59), '23 hours ago'),
        (Duration(days: 1), '1 day ago'),
        (Duration(days: 5), '5 days ago'),
        (Duration(days: 6, hours: 23), '6 days ago'),
        (Duration(days: 7), '1 week ago'),
        (Duration(days: 13), '1 week ago'),
        (Duration(days: 14), '2 weeks ago'),
        (Duration(days: 45), '6 weeks ago'),
      ];
      for (final (d, text) in cases) {
        expect(ago(d), text, reason: '$d');
      }
      expect(
        mobileEditedAgo(now.millisecondsSinceEpoch + 3600000, now),
        'just now',
        reason: 'a stamp after the clock is never a negative age',
      );
    });

    test('a tag note subtitle reads the daily first line trimmed or falls back to the role and the age', () {
      final now = DateTime(2026, 11, 30, 9);
      final stamp = now
          .subtract(const Duration(hours: 3))
          .millisecondsSinceEpoch;
      String sub(String? role, String? firstLine) => mobileTagNoteSubtitle(
        TagNoteRow(
          noteId: 'n',
          title: 't',
          role: role,
          firstLine: firstLine,
          updatedAt: stamp,
        ),
        now,
      );

      expect(
        sub('daily', '  Feed the starter  '),
        'daily note · Feed the starter',
      );
      expect(sub('daily', null), 'daily note · edited 3 hours ago');
      expect(sub('daily', '   '), 'daily note · edited 3 hours ago');
      expect(sub('topic', 'ignored'), 'topic note · edited 3 hours ago');
      expect(sub(null, 'ignored'), 'note · edited 3 hours ago');
      expect(sub('', 'ignored'), 'note · edited 3 hours ago');
    });
  });

  group('AC4 Notes order and Topics count', () {
    test('the Notes A-Z order ignores case breaks ties by id and leaves the input untouched', () {
      final notes = [
        _wi259Note('c', 'beta'),
        _wi259Note('b', 'Alpha'),
        _wi259Note('a', 'alpha'),
        _wi259Note('d', 'Zed'),
      ];

      final az = mobileSortNotes(notes, MobileNotesSort.az);

      expect(az.map((n) => n.id).toList(), ['a', 'b', 'c', 'd']);
      expect(notes.map((n) => n.id).toList(), [
        'c',
        'b',
        'a',
        'd',
      ], reason: 'the server order is untouched');
      final recent = mobileSortNotes(notes, MobileNotesSort.recentlyEdited);
      expect(recent.map((n) => n.id).toList(), ['c', 'b', 'a', 'd']);
    });

    test('the Topics count counts each Topic note once across the subtree', () {
      final tree = _wi259Folder(
        'root',
        topics: ['n1', 'n2'],
        children: [
          _wi259Folder('a', topics: ['n2', 'n3']),
          _wi259Folder(
            'b',
            topics: ['n3'],
            children: [
              _wi259Folder('c', topics: ['n4']),
            ],
          ),
        ],
      );

      expect(mobileTopicCount(tree), 4);
      expect(mobileTopicCount(_wi259Folder('empty')), 0);
      expect(mobileTopicCount(tree.children[1]), 2);
    });
  });

  group('AC14 VoiceOver structure of rows', () {
    testWidgets(
      'Days rows are single leaf buttons with exact labels and month headers are headers',
      (tester) async {
        final semantics = tester.ensureSemantics();
        final rig = await pumpListsShell(tester);
        await rig.tapTab(tester, MobileTab.days);

        _wi259Leaf('Today, 2026-11-30, Feed the Sourdough starter, Reviewed');
        _wi259Leaf(
          'Sunday, 2026-11-29, Frost forecast, fleece over the leeks, Reviewed',
        );
        _wi259Leaf(
          'Saturday, 2026-11-28, Starter doubled in 5 hours at 24°C, Unreviewed',
        );
        final header = find.semantics.byLabel('November 2026').evaluate();
        expect(header, hasLength(1));
        expect(
          header.single.getSemanticsData().flagsCollection.isHeader,
          isTrue,
          reason: 'the month header is a header',
        );
        semantics.dispose();
      },
      variant: _ios,
    );

    testWidgets(
      'Days rows at text scale 2.0 read weekday and date only for VoiceOver',
      (tester) async {
        final semantics = tester.ensureSemantics();
        final rig = await pumpListsShell(tester, textScale: 2.0);
        await rig.tapTab(tester, MobileTab.days);

        _wi259Leaf('Sunday, 2026-11-29, Reviewed');
        _wi259Leaf('Today, 2026-11-30, Reviewed');
        semantics.dispose();
      },
      variant: _ios,
    );

    testWidgets(
      'Topics folders report expanded or collapsed to VoiceOver and leaves report neither',
      (tester) async {
        final semantics = tester.ensureSemantics();
        final rig = await pumpListsShell(tester);
        await rig.tapTab(tester, MobileTab.topics);

        var garden = _wi259Leaf('Garden, 3 topics');
        expect(
          garden.getSemanticsData().flagsCollection.isExpanded,
          Tristate.isFalse,
        );
        await tapShown(tester, find.byKey(listsTopicsRowKey(listsGarden)));

        garden = _wi259Leaf('Garden, 3 topics');
        expect(
          garden.getSemanticsData().flagsCollection.isExpanded,
          Tristate.isTrue,
        );
        final leaf = _wi259Leaf('Garden plan');
        expect(
          leaf.getSemanticsData().flagsCollection.isExpanded,
          Tristate.none,
          reason: 'a Topic note is not expandable',
        );
        semantics.dispose();
      },
      variant: _ios,
    );

    testWidgets('a folder with one Topic note reads 1 topic singular', (
      tester,
    ) async {
      final semantics = tester.ensureSemantics();
      final rig = await pumpListsShell(tester);
      rig.server.route(
        'GET',
        '$listsApi/smart-folders',
        json: {
          'folders': [
            {
              'id': listsGarden,
              'name': 'Garden',
              'parent_id': null,
              'pinned': false,
            },
          ],
          'members': [
            {
              'folder_id': listsGarden,
              'note_id': listsGardenPlan,
              'title': 'Garden plan',
              'pinned': false,
            },
          ],
        },
      );
      await rig.tapTab(tester, MobileTab.topics);

      _wi259Leaf('Garden, 1 topic');
      semantics.dispose();
    }, variant: _ios);

    testWidgets(
      'expanded Topics rows indent subfolders 24 and Topic notes 52 under the folder',
      (tester) async {
        final rig = await pumpListsShell(tester);
        await rig.tapTab(tester, MobileTab.topics);
        await tapShown(tester, find.byKey(listsTopicsToggleKey(listsKitchen)));
        await tapShown(tester, find.byKey(listsTopicsToggleKey(listsBaking)));

        double chevronLeft(String id) =>
            tester.getRect(find.byKey(listsTopicsToggleKey(id))).left + 14;
        expect(
          chevronLeft(listsBaking) - chevronLeft(listsKitchen),
          moreOrLessEquals(24),
          reason: 'a subfolder indents 24',
        );
        final leafRow = find.byKey(
          Key('mobile-topics-leaf-$listsBaking-$listsSourdough'),
        );
        final leafIcon = find.descendant(
          of: leafRow,
          matching: find.byIcon(LucideIcons.fileText),
        );
        expect(leafIcon, findsOneWidget);
        expect(
          tester.getRect(leafIcon).left - chevronLeft(listsBaking),
          moreOrLessEquals(52),
          reason: 'a Topic note indents 52 under its folder',
        );
        expect(
          chevronLeft(listsKitchen),
          moreOrLessEquals(20),
          reason: 'a root folder starts at 20',
        );
      },
      variant: _ios,
    );

    testWidgets('Tags rows read the count with singular note at one', (
      tester,
    ) async {
      final semantics = tester.ensureSemantics();
      final rig = await pumpListsShell(tester);
      rig.server.route(
        'GET',
        '$listsApi/tags',
        json: {
          'tags': [
            {'tag': 'solo', 'note_count': 1, 'system': false},
            {'tag': 'errands', 'note_count': 4, 'system': false},
          ],
        },
      );
      await rig.tapTab(tester, MobileTab.tags);

      _wi259Leaf('#solo, 1 note');
      _wi259Leaf('#errands, 4 notes');
      semantics.dispose();
    }, variant: _ios);

    testWidgets(
      'Notes rows and tag note rows are single leaf buttons and the sort segments are buttons',
      (tester) async {
        final semantics = tester.ensureSemantics();
        final rig = await pumpListsShell(tester);
        await rig.tapTab(tester, MobileTab.notes);

        _wi259Leaf('Vault Guide');
        _wi259Leaf('Recently edited');
        _wi259Leaf('A–Z');
        await rig.tapTab(tester, MobileTab.tags);
        await tapShown(tester, find.byKey(listsTagsRowKey('fermentation')));

        _wi259Leaf('Rye bread, note · edited 5 days ago');
        semantics.dispose();
      },
      variant: _ios,
    );

    testWidgets('the Retry button is a leaf button labelled Retry', (
      tester,
    ) async {
      final semantics = tester.ensureSemantics();
      final rig = await pumpListsShell(tester);
      rig.goOffline();
      await rig.tapTab(tester, MobileTab.days);

      // The unreachable banner has its own "Retry": take the list's.
      final node = tester.getSemantics(find.byKey(listsRetryKey));
      final data = node.getSemanticsData();
      expect(data.label, 'Retry');
      expect(data.flagsCollection.isButton, isTrue);
      expect(data.hasAction(SemanticsAction.tap), isTrue);
      expect(node.childrenCount, 0);
      semantics.dispose();
    }, variant: _ios);
  });

  group('AC10 Retry', () {
    testWidgets(
      'Retry on a server that answers reads the list again when the first read failed',
      (tester) async {
        final rig = await pumpListsShell(tester);
        rig.server.route(
          'GET',
          '$listsApi/daily-notes',
          status: 500,
          json: {
            'error': {'code': 'internal', 'message': 'boom'},
          },
        );
        await rig.tapTab(tester, MobileTab.days);
        expect(shown(find.byKey(listsNotLoadedKey)), findsOneWidget);
        expect(rig.gets('/daily-notes'), 1);
        serveListsFixtures(rig.server, now: listsNow);

        await tapShown(tester, find.byKey(listsRetryKey));

        expect(rig.gets('/daily-notes'), 2, reason: 'one more read');
        expect(
          shown(find.byKey(listsDaysRowKey('2026-11-29'))),
          findsOneWidget,
        );
        expect(find.byKey(listsNotLoadedKey), findsNothing);
      },
      variant: _ios,
    );

    testWidgets(
      'Retry from an unreachable server reads each list once more through the revision bump',
      (tester) async {
        final rig = await pumpListsShell(tester);
        rig.goOffline();
        await rig.tapTab(tester, MobileTab.days);
        expect(shown(find.byKey(listsNotLoadedKey)), findsOneWidget);
        final reads = rig.gets('/daily-notes');
        rig.goOnline();

        await tapShown(tester, find.byKey(listsRetryKey));

        expect(rig.gets('/daily-notes'), reads + 1);
        expect(
          shown(find.byKey(listsDaysRowKey('2026-11-29'))),
          findsOneWidget,
        );
      },
      variant: _ios,
    );

    testWidgets(
      'Retry with no hosted client for the server calls onReload once',
      (tester) async {
        var reloads = 0;
        await tester.pumpWidget(
          ProviderScope(
            overrides: [
              currentVaultProvider.overrideWith(
                (_) => const HostedVaultRef('wi259-gone', 'notes'),
              ),
              hostedClientForServerProvider.overrideWith((ref, id) => null),
              hostedServerNameProvider.overrideWith((ref, id) => 'gone'),
            ],
            child: MaterialApp(
              home: Material(
                child: MobileListNotLoaded(onReload: () => reloads++),
              ),
            ),
          ),
        );
        expect(reloads, 0);

        await tester.tap(find.byKey(listsRetryKey));
        await tester.pump();

        expect(reloads, 1, reason: 'the list reads again');
      },
      variant: _ios,
    );

    testWidgets(
      'Retry on a vault that is not hosted calls onReload once without a probe',
      (tester) async {
        var reloads = 0;
        await tester.pumpWidget(
          ProviderScope(
            overrides: [
              currentVaultProvider.overrideWith(
                (_) => const LocalVaultRef('/local'),
              ),
            ],
            child: MaterialApp(
              home: Material(
                child: MobileListNotLoaded(onReload: () => reloads++),
              ),
            ),
          ),
        );

        expect(
          find.text("Not loaded — the server isn't reachable"),
          findsOneWidget,
        );
        expect(reloads, 0);

        await tester.tap(find.byKey(listsRetryKey));
        await tester.pump();

        expect(reloads, 1);
      },
      variant: _ios,
    );
  });

  group('AC4 per vault state', () {
    test(
      'the Notes sort and the selected tag reset when the vault changes',
      () {
        final c = ProviderContainer();
        addTearDown(c.dispose);
        c.read(currentVaultProvider.notifier).state = const LocalVaultRef('/a');
        c.read(mobileNotesSortProvider.notifier).state = MobileNotesSort.az;
        c.read(mobileSelectedTagProvider.notifier).state = 'errands';
        expect(c.read(mobileNotesSortProvider), MobileNotesSort.az);
        expect(c.read(mobileSelectedTagProvider), 'errands');

        c.read(currentVaultProvider.notifier).state = const LocalVaultRef('/b');

        expect(c.read(mobileNotesSortProvider), MobileNotesSort.recentlyEdited);
        expect(c.read(mobileSelectedTagProvider), isNull);
      },
    );

    test('a new vault starts on Recently edited and no tag', () {
      final c = ProviderContainer();
      addTearDown(c.dispose);

      expect(c.read(mobileNotesSortProvider), MobileNotesSort.recentlyEdited);
      expect(c.read(mobileSelectedTagProvider), isNull);
      // WI #263 (B6) fills the new-note slot, so the Notes nav bar has a plus.
      expect(c.read(mobileNewNoteSlotProvider), isNotNull);
    });
  });

  group('AC5 Tags root sub-page', () {
    testWidgets(
      'the Tags list keeps its scroll while the tag notes show and returns to it on back',
      (tester) async {
        final rig = await pumpListsShell(tester);
        rig.server.route(
          'GET',
          '$listsApi/tags',
          json: {
            'tags': [
              for (var i = 0; i < 30; i++)
                {
                  'tag': 't${i.toString().padLeft(2, '0')}',
                  'note_count': 2,
                  'system': false,
                },
            ],
          },
        );
        rig.server.route(
          'GET',
          '$listsApi/tags/t12/notes',
          json: {'notes': <Object>[]},
        );
        await rig.tapTab(tester, MobileTab.tags);
        await tester.drag(
          find.byType(ListView).hitTestable().first,
          const Offset(0, -420),
        );
        await settleMobile(tester);
        final row = find.byKey(listsTagsRowKey('t12'));
        expect(shown(row), findsOneWidget);
        final top = tester.getRect(row).top;

        await tapShown(tester, row);
        expect(find.byKey(listsTagsRowKey('t12')).hitTestable(), findsNothing);
        await tapShown(tester, find.byKey(mobileNavBackKey));

        expect(shown(find.byKey(listsTagsRowKey('t12'))), findsOneWidget);
        expect(
          tester.getRect(find.byKey(listsTagsRowKey('t12'))).top,
          moreOrLessEquals(top, epsilon: 0.5),
          reason: 'the list kept its scroll offset',
        );
      },
      variant: _ios,
    );
  });
}
