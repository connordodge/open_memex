// WI #301 (Spec #299 Req 13, D12-D14; AC6-AC9): the shared link helper opens
// a title, a URL or a tag the way the read view does. The read view's own
// tests (read_links_test.dart and friends) stay as they were; these pump the
// helper alone in a host widget with a recording selection and URL opener.
import 'dart:io';

import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:open_memex_app/src/db.dart';
import 'package:open_memex_app/src/mobile/lists/tags_list.dart';
import 'package:open_memex_app/src/mobile/markdown/link_actions.dart';
import 'package:open_memex_app/src/mobile/read/unresolved_link_alert.dart';
import 'package:open_memex_app/src/state/mobile/mobile_selection.dart';
import 'package:open_memex_app/src/state/note_title_lookup.dart';
import 'package:open_memex_app/src/state/url_opener.dart';
import 'package:path/path.dart' as p;

import '../../support/font_fetch_hold.dart';

const _ryeId = '01L5LNKRYE00000000000000A1';
const _bakingId = '01L5LNKBAK00000000000000B2';

const _alertTitle = 'No note called Bakers percentages.';

/// A selection that records the notes opened and the tab roots shown.
class _Selection extends MobileSelection {
  final List<String> opened = [];
  final List<MobileTab> roots = [];

  @override
  MobileSelectionState build() => const MobileSelectionState();

  @override
  Future<void> open(String noteId) async => opened.add(noteId);

  @override
  Future<void> showTabRoot(MobileTab tab) async => roots.add(tab);
}

class _Opener implements UrlOpener {
  final List<String> opened = [];

  @override
  Future<void> open(String url) async => opened.add(url);
}

/// The values the host's actions read at each tap.
class _Probe {
  NoteTitleLookup lookup = NoteTitleLookup.of([
    NoteTitle(id: _ryeId, title: 'Rye ratios', updatedAt: 1),
    NoteTitle(id: _bakingId, title: 'Baking', updatedAt: 2),
  ]);
  MobileLinkCreate create = (enabled: true, disabledHint: null, onCreate: null);
  late MobileLinkActions actions;
}

class _Host extends ConsumerStatefulWidget {
  const _Host(this.probe);

  final _Probe probe;

  @override
  ConsumerState<_Host> createState() => _HostState();
}

class _HostState extends ConsumerState<_Host> {
  @override
  void initState() {
    super.initState();
    final probe = widget.probe;
    probe.actions = MobileLinkActions(
      this,
      lookup: () => probe.lookup,
      create: () => probe.create,
    );
  }

  @override
  Widget build(BuildContext context) => const SizedBox(key: Key('host'));
}

class _Rig {
  _Rig(this.tester, this.probe, this.selection, this.opener, this.showHost);

  final WidgetTester tester;
  final _Probe probe;
  final _Selection selection;
  final _Opener opener;
  final ValueNotifier<bool> showHost;

  MobileLinkActions get actions => probe.actions;

  ProviderContainer get container =>
      ProviderScope.containerOf(tester.element(find.byKey(const Key('host'))));

  Future<void> settle() => tester.pumpAndSettle();

  Future<void> tapShown(String label) async {
    await tester.tap(find.text(label));
    await settle();
  }
}

Future<_Rig> _pump(WidgetTester tester) async {
  final probe = _Probe();
  final selection = _Selection();
  final opener = _Opener();
  final showHost = ValueNotifier<bool>(true);
  await tester.pumpWidget(
    ProviderScope(
      overrides: [
        mobileSelectionProvider.overrideWith(() => selection),
        urlOpenerProvider.overrideWithValue(opener),
      ],
      child: MaterialApp(
        home: ValueListenableBuilder<bool>(
          valueListenable: showHost,
          builder: (_, show, _) => show ? _Host(probe) : const SizedBox(),
        ),
      ),
    ),
  );
  return _Rig(tester, probe, selection, opener, showHost);
}

/// The code of lib/src/[path], its comment lines left out.
String _read(String path) =>
    File(p.join('lib', 'src', path))
        .readAsLinesSync()
        .where((line) => !line.trimLeft().startsWith('//'))
        .join('\n');

/// Fails with [needle] named, without printing the whole file.
void _has(String text, String needle) =>
    expect(text.contains(needle), isTrue, reason: 'contains "$needle"');

/// Fails with [needle] named, without printing the whole file.
void _lacks(String text, String needle) =>
    expect(text.contains(needle), isFalse, reason: 'lacks "$needle"');

void main() {
  holdFontFetches();

  group('AC6 titles', () {
    testWidgets(
      'a resolved title opens its note through the mobile selection',
      (tester) async {
        final rig = await _pump(tester);

        rig.actions.openTitle('Rye ratios');
        await rig.settle();
        rig.actions.openTitle('Baking');
        await rig.settle();

        expect(rig.selection.opened, [_ryeId, _bakingId]);
        expect(
          find.byKey(mobileUnresolvedAlertKey),
          findsNothing,
          reason: 'no prompt',
        );
        expect(find.text('Create it?'), findsNothing);
      },
    );

    testWidgets(
      'an unresolved title asks to create it and Cancel does nothing',
      (tester) async {
        final rig = await _pump(tester);
        final created = <String>[];
        rig.probe.create = (
          enabled: true,
          disabledHint: null,
          onCreate: created.add,
        );

        rig.actions.openTitle('Bakers percentages');
        await rig.settle();

        expect(find.text(_alertTitle), findsOneWidget);
        expect(find.text('Create it?'), findsOneWidget);
        expect(find.text('Cancel'), findsOneWidget);
        expect(find.text('Create'), findsOneWidget);

        await rig.tapShown('Cancel');

        expect(find.text(_alertTitle), findsNothing, reason: 'closed');
        expect(created, isEmpty);
        expect(rig.selection.opened, isEmpty);
        expect(rig.selection.roots, isEmpty);
      },
    );

    testWidgets('Create calls the create callback once with the title', (
      tester,
    ) async {
      final rig = await _pump(tester);
      final created = <String>[];
      rig.probe.create = (
        enabled: true,
        disabledHint: null,
        onCreate: created.add,
      );

      rig.actions.openTitle('Bakers percentages');
      await rig.settle();
      await rig.tapShown('Create');

      expect(created, ['Bakers percentages']);
      expect(find.text(_alertTitle), findsNothing, reason: 'closed');
      expect(rig.selection.opened, isEmpty);
    });

    testWidgets('with no create callback Create only closes the prompt', (
      tester,
    ) async {
      final rig = await _pump(tester);

      rig.actions.openTitle('Bakers percentages');
      await rig.settle();
      expect(find.text(_alertTitle), findsOneWidget);
      await rig.tapShown('Create');

      expect(find.text(_alertTitle), findsNothing, reason: 'closed');
      expect(rig.selection.opened, isEmpty);
    });

    testWidgets(
      'a disabled Create shows its hint and a tap on it does nothing',
      (tester) async {
        final rig = await _pump(tester);
        final created = <String>[];
        rig.probe.create = (
          enabled: false,
          disabledHint: 'Needs a connection to nas',
          onCreate: created.add,
        );

        rig.actions.openTitle('Bakers percentages');
        await rig.settle();

        expect(find.text(_alertTitle), findsOneWidget);
        expect(find.text('Needs a connection to nas'), findsOneWidget);

        await tester.tap(find.text('Create'));
        await rig.settle();

        expect(created, isEmpty);
        expect(find.text(_alertTitle), findsOneWidget, reason: 'still up');
        await rig.tapShown('Cancel');
        expect(find.text(_alertTitle), findsNothing);
      },
    );

    testWidgets('the create arguments are read at each tap', (tester) async {
      final rig = await _pump(tester);
      final created = <String>[];
      rig.probe.create = (
        enabled: false,
        disabledHint: 'Needs a connection to nas',
        onCreate: created.add,
      );
      rig.actions.openTitle('Bakers percentages');
      await rig.settle();
      expect(find.text('Needs a connection to nas'), findsOneWidget);
      await rig.tapShown('Cancel');

      rig.probe.create = (
        enabled: true,
        disabledHint: 'Needs a connection to nas',
        onCreate: created.add,
      );
      rig.actions.openTitle('Bakers percentages');
      await rig.settle();

      expect(find.text(_alertTitle), findsOneWidget);
      expect(
        find.text('Needs a connection to nas'),
        findsNothing,
        reason: 'enabled: no hint',
      );
      await rig.tapShown('Create');
      expect(created, ['Bakers percentages']);
    });

    testWidgets('while the titles are not loaded a title opens nothing', (
      tester,
    ) async {
      final rig = await _pump(tester);
      final created = <String>[];
      rig.probe.create = (
        enabled: true,
        disabledHint: null,
        onCreate: created.add,
      );
      rig.probe.lookup = NoteTitleLookup.unloaded;

      rig.actions.openTitle('Rye ratios');
      rig.actions.openTitle('Bakers percentages');
      await rig.settle();

      expect(rig.selection.opened, isEmpty);
      expect(find.byKey(mobileUnresolvedAlertKey), findsNothing);
      expect(find.text('Create it?'), findsNothing);

      // The same helper follows the link once the titles are known (the
      // lookup is read at each tap).
      rig.probe.lookup = NoteTitleLookup.of([
        NoteTitle(id: _ryeId, title: 'Rye ratios', updatedAt: 1),
      ]);
      rig.actions.openTitle('Rye ratios');
      await rig.settle();
      expect(rig.selection.opened, [_ryeId]);
    });

    testWidgets('with the title list at its cap a title opens nothing', (
      tester,
    ) async {
      final rig = await _pump(tester);
      rig.probe.lookup = NoteTitleLookup.of([
        for (var i = 0; i < noteTitlesCap; i++)
          NoteTitle(id: 'id$i', title: 'Note $i', updatedAt: i),
      ]);

      rig.actions.openTitle('Note 3');
      rig.actions.openTitle('Missing note');
      await rig.settle();

      expect(rig.selection.opened, isEmpty, reason: 'ids are unknown');
      expect(
        find.byKey(mobileUnresolvedAlertKey),
        findsNothing,
        reason: 'it may resolve',
      );

      rig.probe.lookup = NoteTitleLookup.of([
        NoteTitle(id: _bakingId, title: 'Baking', updatedAt: 2),
      ]);
      rig.actions.openTitle('Baking');
      await rig.settle();
      expect(rig.selection.opened, [_bakingId]);
    });

    testWidgets('a second tap while the prompt is up shows one prompt', (
      tester,
    ) async {
      final rig = await _pump(tester);

      rig.actions.openTitle('Bakers percentages');
      rig.actions.openTitle('Bakers percentages');
      await rig.settle();
      rig.actions.openTitle('Another missing title');
      await rig.settle();

      expect(find.text(_alertTitle), findsOneWidget);
      expect(find.text('Create it?'), findsOneWidget);
      expect(find.text('No note called Another missing title.'), findsNothing);

      await rig.tapShown('Cancel');
      expect(
        find.text('Create it?'),
        findsNothing,
        reason: 'one Cancel closes',
      );

      // After it closed, the next tap prompts again.
      rig.actions.openTitle('Another missing title');
      await rig.settle();
      expect(
        find.text('No note called Another missing title.'),
        findsOneWidget,
      );
    });

    testWidgets('Create after the host left the tree does not call back', (
      tester,
    ) async {
      final rig = await _pump(tester);
      final created = <String>[];
      rig.probe.create = (
        enabled: true,
        disabledHint: null,
        onCreate: created.add,
      );
      rig.actions.openTitle('Bakers percentages');
      await rig.settle();
      expect(find.text(_alertTitle), findsOneWidget);

      rig.showHost.value = false;
      await tester.pump();
      await rig.tapShown('Create');

      expect(find.text(_alertTitle), findsNothing, reason: 'closed');
      expect(created, isEmpty, reason: 'the host is gone');
    });
  });

  group('AC7 urls', () {
    testWidgets('an http https or mailto url opens exactly as written', (
      tester,
    ) async {
      final rig = await _pump(tester);
      const urls = [
        'https://example.com/rye?x=1&y=A#frag',
        'http://example.com/Upper/Case',
        'mailto:baker@example.com?subject=Rye%20ratios',
        'HTTPS://Example.COM/Mixed',
        'Mailto:baker@example.com',
      ];

      for (final url in urls) {
        rig.actions.openUrl(url);
      }
      await rig.settle();

      expect(rig.opener.opened, urls);
    });

    testWidgets('any other scheme opens nothing and shows no error UI', (
      tester,
    ) async {
      final rig = await _pump(tester);
      const urls = [
        'openmemex://connect?code=abc',
        'javascript:alert(1)',
        'tel:+15555550100',
        'ftp://example.com/file',
        'file:///vaults/My Vault/note.md',
        'example.com/no-scheme',
        '//example.com/protocol-relative',
        ':https://example.com',
        '',
      ];

      for (final url in urls) {
        rig.actions.openUrl(url);
      }
      await rig.settle();

      expect(rig.opener.opened, isEmpty);
      expect(find.byKey(mobileUnresolvedAlertKey), findsNothing);
      expect(find.byType(SnackBar), findsNothing);
      expect(rig.selection.opened, isEmpty);

      rig.actions.openUrl('https://example.com/after');
      await rig.settle();
      expect(rig.opener.opened, ['https://example.com/after']);
    });
  });

  group('AC8 tags', () {
    testWidgets('a tag sets the selected tag and shows the Tags root', (
      tester,
    ) async {
      final rig = await _pump(tester);
      expect(rig.container.read(mobileSelectedTagProvider), isNull);

      rig.actions.openTag('fermentation');
      await rig.settle();

      expect(rig.container.read(mobileSelectedTagProvider), 'fermentation');
      expect(rig.selection.roots, [MobileTab.tags]);
      expect(rig.selection.opened, isEmpty);

      rig.actions.openTag('weekly');
      await rig.settle();
      expect(rig.container.read(mobileSelectedTagProvider), 'weekly');
      expect(rig.selection.roots, [MobileTab.tags, MobileTab.tags]);
    });
  });

  group('AC9 no save logic', () {
    testWidgets(
      'link_actions.dart reuses isOpenableUrl and holds no save code',
      (tester) async {
        final src = _read(p.join('mobile', 'markdown', 'link_actions.dart'));

        _has(src, 'isOpenableUrl');
        _has(src, 'read/read_blocks.dart');
        _lacks(src, 'bool isOpenableUrl');
        _has(src, 'showUnresolvedLinkAlert');
        _has(src, 'urlOpenerProvider');
        _has(src, 'mobileSelectedTagProvider');
        _has(src, 'MobileTab.tags');
        _lacks(src, 'pending_saves');
        _lacks(src, 'unsent');
        _lacks(src, 'photos');
        _lacks(src, 'editorControllerProvider');
        _lacks(src, 'onContentChanged');
        _lacks(src, 'flushPendingSave');
      },
    );

    testWidgets('read_view.dart follows its links through the shared helper', (
      tester,
    ) async {
      final src = _read(p.join('mobile', 'read', 'read_view.dart'));

      _has(src, 'markdown/link_actions.dart');
      _has(src, 'MobileLinkActions(');
      _lacks(src, '_openUrl');
      _lacks(src, '_openTag');
      _lacks(src, '_promptCreate');
      _lacks(src, '_prompting');
      _lacks(src, 'showUnresolvedLinkAlert');
      _lacks(src, 'urlOpenerProvider');
      _lacks(src, 'mobileSelectedTagProvider');
    });
  });
}
