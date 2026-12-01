// WI #260 (B3, ruling Q3, pack 258 "Collapsed title", board A2.2): once the
// read view's own Newsreader title has scrolled fully out of view the
// one-column note screen's nav bar shows the note title centred (Key
// `mobile-nav-title`, Inter Tight 600 17 `fg0`), clamped left of search,
// Edit and "..." when it is long; it is hidden again when the title is back
// in view, while editing, and in the iPad top bar.
import 'dart:async';

import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:open_memex_app/src/mobile/note/note_screen.dart';
import 'package:open_memex_app/src/state/mobile/mobile_selection.dart';
import 'package:open_memex_app/src/theme/colors.dart';

import '../../support/font_fetch_hold.dart';
import '../../support/mobile_pump.dart';
import '../../support/mobile_read_rig.dart';
import '../../support/mobile_shell_rig.dart';

final _ios = TargetPlatformVariant.only(TargetPlatform.iOS);

const _navTitleKey = Key('mobile-nav-title');

const _longNoteId = '01M5RDL0NGT1TLE00000000010';
const _longTitle =
    'Sourdough starter feeding schedule for the cold weeks of a long winter';

final _longBody = [for (var i = 0; i < 60; i++) 'Line $i of the schedule.']
    .join('\n\n');

const _shortNoteId = '01M5RDSH0RTT1TLE00000000011';
const _shortTitle = 'Rye';

/// Serves note [id] titled [title] with a body long enough to scroll.
void _serveLongNote(ReadRig rig, String id, String title) {
  rig.server.route(
    'GET',
    '/vaults/$mobileVaultName/api/v1/notes/$id',
    json: readNoteJson(id, title, _longBody),
  );
  rig.server.route(
    'GET',
    '/vaults/$mobileVaultName/api/v1/notes/$id/links/in',
    json: {'links': []},
  );
}

/// The scroll offset at which the title [title] has just scrolled out.
double _outOf(WidgetTester tester, String title) =>
    tester.getRect(find.text(title)).bottom -
    tester.getTopLeft(find.byKey(readViewKey)).dy;

/// The read view's scroll position.
ScrollPosition _position(WidgetTester tester, ReadRig rig) =>
    tester.state<ScrollableState>(rig.readScrollable).position;

/// The scroll offset at which the read view's title has just scrolled out
/// of view: its bottom edge, relative to the top of the read view.
double _titleOut(WidgetTester tester) =>
    tester.getRect(find.text(readNoteTitle)).bottom -
    tester.getTopLeft(find.byKey(readViewKey)).dy;

Future<void> _jump(WidgetTester tester, ReadRig rig, double pixels) async {
  _position(tester, rig).jumpTo(pixels);
  await tester.pump();
  await tester.pump();
}

void main() {
  holdFontFetches();

  group('collapsed nav title', () {
    testWidgets(
      'the nav title is hidden at the top shown after scrolling past the title and hidden after scrolling back',
      (tester) async {
        final rig = await pumpMobileRead(tester);
        await rig.openNote(tester, readNoteId);
        expect(find.byKey(_navTitleKey), findsNothing, reason: 'at the top');
        final out = _titleOut(tester);
        expect(out, greaterThan(40), reason: 'the title is below the top');

        await _jump(tester, rig, out - 3);
        expect(
          find.byKey(_navTitleKey),
          findsNothing,
          reason: 'the title is still partly in view',
        );

        await _jump(tester, rig, out + 3);
        final navTitle = find.byKey(_navTitleKey);
        expect(shown(navTitle), findsOneWidget);
        final text = find.descendant(
          of: navTitle,
          matching: find.text(readNoteTitle),
        );
        final style = textStyleOf(tester, text);
        expect(style.fontFamily, contains('InterTight'));
        expect(style.fontSize, moreOrLessEquals(17));
        expect(style.fontWeight, FontWeight.w600);
        expect(style.color, OmColors.fg0);
        expect(
          tester.getRect(navTitle).bottom,
          lessThanOrEqualTo(tester.getRect(shownNavBar()).bottom),
          reason: 'drawn in the nav bar',
        );

        await _jump(tester, rig, 120);
        expect(shown(find.byKey(_navTitleKey)), findsOneWidget);

        await _jump(tester, rig, out - 3);
        expect(find.byKey(_navTitleKey), findsNothing, reason: 'back in view');
        await _jump(tester, rig, 0);
        expect(find.byKey(_navTitleKey), findsNothing);
      },
      variant: _ios,
    );

    testWidgets(
      'the nav title is a VoiceOver header labelled with the note title',
      (tester) async {
        final semantics = tester.ensureSemantics();
        final rig = await pumpMobileRead(tester);
        await rig.openNote(tester, readNoteId);
        await _jump(tester, rig, _titleOut(tester) + 3);

        final node = tester.getSemantics(find.byKey(_navTitleKey));
        expect(node.label, contains(readNoteTitle));
        expect(node.getSemanticsData().flagsCollection.isHeader, isTrue);
        semantics.dispose();
      },
      variant: _ios,
    );

    testWidgets(
      'at text scale 2.0 the nav title shows once the title has scrolled out',
      (tester) async {
        final rig = await pumpMobileRead(tester, textScale: 2.0);
        await rig.openNote(tester, readNoteId);
        expect(find.byKey(_navTitleKey), findsNothing);
        final out = _titleOut(tester);

        await _jump(tester, rig, out - 3);
        expect(find.byKey(_navTitleKey), findsNothing);
        await _jump(tester, rig, out + 3);
        expect(shown(find.byKey(_navTitleKey)), findsOneWidget);
        expect(tester.takeException(), isNull, reason: 'no overflow');
      },
      variant: _ios,
    );

    testWidgets('a short nav title is centred in the nav bar', (tester) async {
      // WI #263 (B6) gives a topic note a More button, which moves the title
      // off centre; this test keeps the note menu empty (no More button).
      final rig = await pumpMobileRead(
        tester,
        overrides: [
          mobileNoteMenuProvider.overrideWith((ref, noteId) => const []),
        ],
      );
      _serveLongNote(rig, _shortNoteId, _shortTitle);
      await rig.openNote(tester, _shortNoteId);
      await _jump(tester, rig, _outOf(tester, _shortTitle) + 3);

      final title = tester.getRect(shown(find.byKey(_navTitleKey)));
      final bar = tester.getRect(shownNavBar());
      expect(title.center.dx, moreOrLessEquals(bar.center.dx, epsilon: 1));
      expect(
        title.right,
        lessThanOrEqualTo(
          tester.getRect(shown(find.byKey(mobileSearchButtonKey))).left,
        ),
      );
    }, variant: _ios);

    testWidgets(
      'a long nav title stays between the back button and the controls',
      (tester) async {
        final rig = await pumpMobileRead(tester);
        _serveLongNote(rig, _longNoteId, _longTitle);
        await rig.openNote(tester, _longNoteId);
        final out = _outOf(tester, _longTitle);

        await _jump(tester, rig, out + 3);

        final title = tester.getRect(shown(find.byKey(_navTitleKey)));
        final search = tester.getRect(shown(find.byKey(mobileSearchButtonKey)));
        final back = tester.getRect(shown(find.byKey(mobileNavBackKey)));
        expect(title.right, lessThanOrEqualTo(search.left));
        expect(title.left, greaterThanOrEqualTo(back.right));
        expect(title.width, greaterThan(100), reason: 'room is used');
        expect(tester.takeException(), isNull, reason: 'no overflow');
      },
      variant: _ios,
    );

    testWidgets(
      'editing clears the nav title and reading again reports it anew',
      (tester) async {
        final rig = await pumpMobileRead(tester);
        await rig.openNote(tester, readNoteId);
        final out = _titleOut(tester);
        await _jump(tester, rig, out + 3);
        expect(shown(find.byKey(_navTitleKey)), findsOneWidget);

        await tapShown(tester, find.text('Edit'));
        expect(
          shown(find.byKey(editorStandInKey(readNoteId))),
          findsOneWidget,
          reason: 'editing',
        );
        expect(find.byKey(_navTitleKey), findsNothing);

        await tapShown(tester, find.text('Done'));
        expect(shown(find.byKey(readViewKey)), findsOneWidget);
        expect(find.byKey(_navTitleKey), findsNothing, reason: 'not stale');

        await _jump(
          tester,
          rig,
          _titleOut(tester) + _position(tester, rig).pixels + 3,
        );
        expect(shown(find.byKey(_navTitleKey)), findsOneWidget);
      },
      variant: _ios,
    );

    testWidgets(
      'after a link and back the read view is at the top with no nav title',
      (tester) async {
        final rig = await pumpMobileRead(tester);
        await rig.openNote(tester, readNoteId);
        await _jump(tester, rig, _titleOut(tester) + 3);
        expect(shown(find.byKey(_navTitleKey)), findsOneWidget);

        unawaited(rig.selection.open(ryeNoteId));
        await settleMobile(tester);
        expect(rig.state.visibleNoteId, ryeNoteId);
        await tapShown(tester, find.byKey(mobileNavBackKey));

        expect(rig.state.visibleNoteId, readNoteId);
        expect(shown(find.byKey(readViewKey)), findsOneWidget);
        expect(_position(tester, rig).pixels, 0, reason: 'back at the top');
        expect(
          shown(find.text(readNoteTitle)),
          findsOneWidget,
          reason: 'the heading is in view',
        );
        expect(find.byKey(_navTitleKey), findsNothing, reason: 'not stale');

        await _jump(tester, rig, _titleOut(tester) + 3);
        expect(
          shown(find.byKey(_navTitleKey)),
          findsOneWidget,
          reason: 'reported anew once scrolled',
        );
      },
      variant: _ios,
    );

    testWidgets(
      'after a tab switch and back the read view is at the top with no nav title',
      (tester) async {
        final rig = await pumpMobileRead(tester);
        await rig.openNote(tester, readNoteId);
        await _jump(tester, rig, _titleOut(tester) + 3);
        expect(shown(find.byKey(_navTitleKey)), findsOneWidget);

        await rig.shell.selectTab(tester, MobileTab.days);
        expect(find.byKey(readViewKey), findsNothing, reason: 'left the note');
        await rig.shell.selectTab(tester, MobileTab.topics);

        expect(rig.state.visibleNoteId, readNoteId);
        expect(shown(find.byKey(readViewKey)), findsOneWidget);
        expect(_position(tester, rig).pixels, 0, reason: 'back at the top');
        expect(find.byKey(_navTitleKey), findsNothing, reason: 'not stale');
      },
      variant: _ios,
    );

    testWidgets('the iPad top bar never shows a collapsed title', (
      tester,
    ) async {
      final rig = await pumpMobileRead(tester, size: MobileSize.iPad);
      await rig.openNote(tester, readNoteId);
      expect(shown(find.byKey(readViewKey)), findsOneWidget);

      await _jump(tester, rig, _titleOut(tester) + 3);

      expect(find.byKey(_navTitleKey), findsNothing);
      expect(
        find.text(readNoteTitle),
        findsOneWidget,
        reason: 'only the read view heading',
      );
    }, variant: _ios);
  });

  group('MobileNoteController collapsed title', () {
    test('the title is ignored while editing and edit clears it', () {
      final controller = MobileNoteController();
      addTearDown(controller.dispose);
      expect(controller.collapsedTitle.value, isNull);

      controller.showCollapsedTitle('Sourdough starter');
      expect(controller.collapsedTitle.value, 'Sourdough starter');

      controller.edit();
      expect(controller.collapsedTitle.value, isNull, reason: 'edit clears');

      controller.showCollapsedTitle('Sourdough starter');
      expect(
        controller.collapsedTitle.value,
        isNull,
        reason: 'ignored while editing',
      );

      controller.done();
      controller.showCollapsedTitle('Sourdough starter');
      expect(controller.collapsedTitle.value, 'Sourdough starter');

      controller.showCollapsedTitle(null);
      expect(controller.collapsedTitle.value, isNull);
    });

    test('a second edit while editing keeps the cleared title', () {
      final controller = MobileNoteController();
      addTearDown(controller.dispose);
      controller.edit();
      var notified = 0;
      controller.addListener(() => notified++);

      controller.edit();

      expect(notified, 0, reason: 'already editing');
      expect(controller.editing, isTrue);
    });
  });
}
