// WI #264 (B7) part 2, verify round: pins the conflict view's contracts the
// first tests left loose. The height cap share (45 percent of the editor
// above the keyboard), the stacked buttons when only one label does not fit
// its half, the marker and line colours of a hunk, the one confirm of two
// Reload presses in a frame, the pill staying when only another note has a
// queued save, and a no-data conflict whose merge finds no overlap.
//
// Every test pumps the Mobile app under the iOS variant with "Garden plan"
// behind the versioned store of `mobile_conflict_rig.dart`.
import 'package:flutter/rendering.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:open_memex_app/src/mobile/editor/conflict_view.dart';
import 'package:open_memex_app/src/mobile/editor/mobile_editor.dart';
import 'package:open_memex_app/src/state/editor_controller.dart';
import 'package:open_memex_app/src/state/pending_saves.dart';
import 'package:open_memex_app/src/theme/colors.dart';

import '../../support/fake_vault_server.dart' show fakeServerName;
import '../../support/font_fetch_hold.dart';
import '../../support/mobile_conflict_rig.dart';
import '../../support/mobile_editor_rig.dart';
import '../../support/mobile_pump.dart';
import '../../support/mobile_shell_rig.dart' show shown;

final _ios = TargetPlatformVariant.only(TargetPlatform.iOS);

const _mine40 =
    '## Spring\n'
    '- Move the rhubarb to the shady bed\n'
    '- Order bulbs: alliums and 40 tulips\n'
    '- Net the brassicas before March\n';
const _potatoes =
    '## Spring\n'
    '- Move the rhubarb to the shady bed\n'
    '- Order bulbs and seed potatoes\n'
    '- Net the brassicas before March\n';

Finder get _view => find.byType(ConflictView);

/// Pumps the app, opens Garden plan and lets a save meet the one-hunk
/// conflict.
Future<ConflictRig> _inConflict(
  WidgetTester tester, {
  MobileSize size = MobileSize.iPhone,
  List<Override> overrides = const [],
}) async {
  final rig = await pumpConflictApp(tester, size: size, overrides: overrides);
  await rig.openEditor(tester);
  await rig.conflict(tester, person: _mine40, serverPerson: _potatoes);
  expect(rig.state.status, SaveStatus.conflict);
  return rig;
}

/// Twelve beds, every odd one changed on both sides: six hunks.
Future<ConflictRig> _manyHunks(WidgetTester tester) async {
  final rig = await pumpConflictApp(
    tester,
    basePerson: [for (var i = 1; i <= 12; i++) '- Bed $i\n'].join(),
  );
  await rig.openEditor(tester);
  return rig;
}

Future<void> _makeManyHunks(WidgetTester tester, ConflictRig rig) async {
  await rig.conflict(
    tester,
    person: [
      for (var i = 1; i <= 12; i++) i.isOdd ? '- Bed $i leeks\n' : '- Bed $i\n',
    ].join(),
    serverPerson: [
      for (var i = 1; i <= 12; i++)
        i.isOdd ? '- Bed $i squash\n' : '- Bed $i\n',
    ].join(),
  );
  expect(rig.state.conflictHunks, hasLength(6));
}

/// The height of the editor column the view sits in: the nearest ancestor
/// of the view laid out with a bounded height.
double _columnHeight(WidgetTester tester) {
  final render = tester.renderObject(_view);
  for (var p = render.parent; p != null; p = p.parent) {
    if (p is RenderBox && p.constraints.hasBoundedHeight) {
      return p.constraints.maxHeight;
    }
  }
  fail('no ancestor with a bounded height');
}

void main() {
  holdFontFetches();

  group('the height cap share (AC 14, lead ruling L-264b-1)', () {
    testWidgets(
      'the conflict view height is 45 percent of the editor with the keyboard down',
      (tester) async {
        final rig = await _manyHunks(tester);
        await _makeManyHunks(tester, rig);

        final column = _columnHeight(tester);
        expect(column, greaterThan(300));
        expect(tester.getSize(_view).height, closeTo(column * 0.45, 0.5));
        expect(tester.takeException(), isNull);
      },
      variant: _ios,
    );

    testWidgets(
      'the conflict view height is 45 percent of the editor above the keyboard with the keyboard up',
      (tester) async {
        final rig = await _manyHunks(tester);
        await rig.editor.keyboardUp(tester);
        await _makeManyHunks(tester, rig);

        final column = _columnHeight(tester);
        const keyboard = wi261KeyboardHeight;
        expect(
          tester.getSize(_view).height,
          closeTo((column - keyboard) * 0.45, 0.5),
        );
        expect(tester.takeException(), isNull);
      },
      variant: _ios,
    );

    testWidgets('a view shorter than its cap keeps its own height', (
      tester,
    ) async {
      await _inConflict(tester, size: MobileSize.iPad);

      final column = _columnHeight(tester);
      final height = tester.getSize(_view).height;
      expect(height, lessThan(column * 0.45 - 20));
      // The hunk, the banner and the buttons all fit: no scrolling.
      final scrollable = find.descendant(
        of: _view,
        matching: find.byType(Scrollable),
      );
      final position = tester.state<ScrollableState>(scrollable.first).position;
      expect(position.maxScrollExtent, 0);
    }, variant: _ios);
  });

  group('the action row layout (AC 14)', () {
    testWidgets(
      'a server name too long for its half stacks the two buttons while Copy my text would fit',
      (tester) async {
        await _inConflict(
          tester,
          size: MobileSize.iPad,
          overrides: [
            hostedServerNameProvider.overrideWith(
              (ref, id) =>
                  'the allotment shed server at the bottom of the long garden',
            ),
          ],
        );

        final copy = tester.getRect(
          find.byKey(wi264CopyKey, skipOffstage: false),
        );
        final reload = tester.getRect(
          find.byKey(wi264ReloadKey, skipOffstage: false),
        );
        expect(copy.bottom, lessThanOrEqualTo(reload.top + 0.5));
        expect(copy.left, closeTo(reload.left, 0.5));
        expect(copy.width, closeTo(reload.width, 0.5));
        expect(tester.takeException(), isNull);
      },
      variant: _ios,
    );

    testWidgets(
      'when both labels fit their halves the two buttons sit side by side with a 10 point gap',
      (tester) async {
        await _inConflict(tester, size: MobileSize.iPad);

        final copy = tester.getRect(
          find.byKey(wi264CopyKey, skipOffstage: false),
        );
        final reload = tester.getRect(
          find.byKey(wi264ReloadKey, skipOffstage: false),
        );
        expect(copy.top, closeTo(reload.top, 0.5));
        expect(reload.left - copy.right, closeTo(10, 0.5));
        expect(copy.width, closeTo(reload.width, 0.5));
      },
      variant: _ios,
    );
  });

  group('the hunk lines (AC 6)', () {
    testWidgets(
      'the list marker of a hunk line is fg2 and its text keeps the line colour',
      (tester) async {
        await _inConflict(tester);
        final hunk = find.byKey(wi264HunkKey(0), skipOffstage: false);
        expect(hunk, findsOneWidget);

        final runs = styledRunsUnder(tester, hunk);
        final mineMarker = runs.firstWhere(
          (r) => r.text == '- ',
          orElse: () => fail('no marker run in: $runs'),
        );
        expect(mineMarker.style.color, OmColors.fg2);

        final mine = runs.firstWhere(
          (r) => r.text == 'Order bulbs: alliums and 40 tulips',
        );
        expect(mine.style.color, OmColors.fg0, reason: 'local lines are fg0');
        final theirs = runs.firstWhere(
          (r) => r.text == 'Order bulbs and seed potatoes',
        );
        expect(
          theirs.style.color,
          OmColors.fg1,
          reason: 'server lines are fg1',
        );
        // The server line's marker is fg2 as well: two marker runs.
        expect(runs.where((r) => r.text == '- ').length, 2);
        expect(
          runs
              .where((r) => r.text == '- ')
              .every((r) => r.style.color == OmColors.fg2),
          isTrue,
        );
      },
      variant: _ios,
    );

    testWidgets('a hunk line without a marker is one run in its line colour', (
      tester,
    ) async {
      final rig = await pumpConflictApp(
        tester,
        basePerson: 'Rhubarb in the shady bed\n',
      );
      await rig.openEditor(tester);
      await rig.conflict(
        tester,
        person: 'Rhubarb in the sunny bed\n',
        serverPerson: 'Rhubarb in the cold frame\n',
      );
      final hunk = find.byKey(wi264HunkKey(0), skipOffstage: false);
      final runs = styledRunsUnder(tester, hunk);
      final mine = runs.where((r) => r.text == 'Rhubarb in the sunny bed');
      expect(mine, hasLength(1));
      expect(mine.single.style.color, OmColors.fg0);
      expect(
        runs.where((r) => r.style.color == OmColors.fg2).map((r) => r.text),
        ['ON NAS'],
        reason: 'only the server eyebrow is fg2: no marker was invented',
      );
    }, variant: _ios);
  });

  group('the Reload busy guard (AC 9)', () {
    testWidgets(
      'two Reload VoiceOver activations in the same frame open one confirm',
      (tester) async {
        final semantics = tester.ensureSemantics();
        await _inConflict(tester);
        final reload = find.byKey(wi264ReloadKey, skipOffstage: false);
        await tester.ensureVisible(reload);
        await settleMobile(tester);
        final node = tester.getSemantics(reload);

        // VoiceOver activates Reload twice before any frame is built.
        node.owner!.performAction(node.id, SemanticsAction.tap);
        node.owner!.performAction(node.id, SemanticsAction.tap);
        await tester.pump();
        await tester.pump(const Duration(milliseconds: 200));

        expect(find.byKey(wi264ConfirmKey), findsOneWidget);
        // One Cancel closes it: there was no second confirm under it.
        await tester.tap(find.byKey(wi264CancelKey));
        await settleMobile(tester);
        expect(find.byKey(wi264ConfirmKey), findsNothing);
        semantics.dispose();
      },
      variant: _ios,
    );

    testWidgets(
      'Reload opens the confirm again after Cancel closed the first',
      (tester) async {
        await _inConflict(tester);
        final reload = find.byKey(wi264ReloadKey, skipOffstage: false);
        await tester.ensureVisible(reload);
        await settleMobile(tester);

        await tester.tap(shown(find.byKey(wi264ReloadKey)));
        await settleMobile(tester);
        expect(find.byKey(wi264ConfirmKey), findsOneWidget);
        await tester.tap(find.byKey(wi264CancelKey));
        await settleMobile(tester);
        expect(find.byKey(wi264ConfirmKey), findsNothing);

        await tester.tap(shown(find.byKey(wi264ReloadKey)));
        await settleMobile(tester);
        expect(
          find.byKey(wi264ConfirmKey),
          findsOneWidget,
          reason: 'the busy guard is released by Cancel',
        );
      },
      variant: _ios,
    );
  });

  group('the pill (AC 6, lead ruling Q1 part 2)', () {
    testWidgets(
      'another notes queued save does not hide the conflict views own pill',
      (tester) async {
        final rig = await pumpConflictApp(tester);
        await rig.openEditor(tester);
        rig.editor
            .read(pendingSaveQueueProvider.notifier)
            .put(
              vault: mobileHomeRef,
              noteId: '01M6B7SEEDS00000000000A264',
              title: 'Seed list',
              text: 'Peas\n',
              baseVersion: 1,
              now: rig.editor.clock.now(),
              serverName: fakeServerName,
            );
        await rig.conflict(tester, person: _mine40, serverPerson: _potatoes);
        expect(rig.state.status, SaveStatus.conflict);

        expect(
          find.descendant(
            of: _view,
            matching: find.text('Not saved to nas yet'),
          ),
          findsOneWidget,
        );
      },
      variant: _ios,
    );
  });

  group('a conflict with no merge data and no overlap (L-264b-2)', () {
    testWidgets(
      'a server title rename with no line changed on both sides shows the banner and the buttons with no hunk',
      (tester) async {
        final rig = await pumpConflictApp(tester);
        await rig.openEditor(tester);
        // The person's line and the server's are different lines.
        await rig.conflict(
          tester,
          person: _mine40,
          serverPerson: wi264BasePerson,
          serverTitle: 'Garden plan 2027',
        );
        expect(rig.state.status, SaveStatus.conflict);
        expect(rig.state.conflictHunks, isEmpty);

        expect(
          find.descendant(
            of: _view,
            matching: find.text(
              'This line changed on nas too. Nothing was saved.',
            ),
          ),
          findsOneWidget,
        );
        expect(
          find.byKey(wi264HunkKey(0), skipOffstage: false),
          findsNothing,
          reason: 'no line changed on both sides: no hunk',
        );
        expect(find.byKey(wi264CopyKey, skipOffstage: false), findsOneWidget);
        expect(find.byKey(wi264ReloadKey, skipOffstage: false), findsOneWidget);
        expect(find.byType(MobileEditor), findsOneWidget);
        expect(tester.takeException(), isNull);
      },
      variant: _ios,
    );
  });
}
