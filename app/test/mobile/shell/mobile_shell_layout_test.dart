// WI #258 (B1, Spec #248 Req 24, 41, 56; boards A5.1, A5.2; pack 258
// "iPad"): the iPad layouts. Two columns at a window width of 700 or more
// (the tabs floating at the top, the list column 360 wide at the left, the
// note at the right), one column with the bottom tab bar below 700,
// switching live; a resize keeps the open note's editor alive with its
// unsaved text and caret, and loads nothing. The right column's note change
// flushes the save first. The sidebar toggle hides and shows the list.
import 'dart:async';

import 'package:flutter_test/flutter_test.dart';
import 'package:lucide_icons_flutter/lucide_icons.dart';
import 'package:material_ui/material_ui.dart';
import 'package:open_memex_app/src/mobile/shell/mobile_slots.dart';
import 'package:open_memex_app/src/mobile/shell/mobile_tab_bar.dart'
    show MobileTabPill, mobileTabIcon;
import 'package:open_memex_app/src/state/editor_controller.dart';
import 'package:open_memex_app/src/state/mobile/mobile_selection.dart';
import 'package:open_memex_app/src/state/vault_state.dart';
import 'package:open_memex_app/src/theme/colors.dart';

import '../../support/font_fetch_hold.dart';
import '../../support/mobile_pump.dart';
import '../../support/mobile_shell_rig.dart';

final _ios = TargetPlatformVariant.only(TargetPlatform.iOS);

/// Expects the two-column layout in a [width]×820 window: every tab in the
/// top bar, the list column 360 wide at the left under the 54 high top
/// bar, the note column filling the rest.
void _wi258ExpectTwoColumns(WidgetTester tester, double width) {
  final list = find.byKey(mobileListColumnKey);
  final note = find.byKey(mobileNoteColumnKey);
  expect(list, findsOneWidget, reason: 'two columns at $width');
  expect(note, findsOneWidget, reason: 'two columns at $width');
  final l = tester.getRect(list);
  final n = tester.getRect(note);
  expect(l.left, moreOrLessEquals(0, epsilon: 0.5));
  expect(l.width, moreOrLessEquals(360, epsilon: 0.5));
  expect(
    l.top,
    moreOrLessEquals(54, epsilon: 0.5),
    reason: 'under the top bar',
  );
  expect(n.left, moreOrLessEquals(360, epsilon: 0.5));
  expect(n.right, moreOrLessEquals(width, epsilon: 0.5));
  expect(n.top, moreOrLessEquals(54, epsilon: 0.5));
  for (final tab in MobileTab.values) {
    final item = shown(find.byKey(mobileTabKey(tab)));
    expect(item, findsOneWidget, reason: '${tab.name} in the top bar');
    expect(
      tester.getRect(item).bottom,
      lessThanOrEqualTo(54 + 0.5),
      reason: '${tab.name} floats at the top',
    );
  }
}

/// Expects the one-column layout in a [width]×820 window: no list or note
/// column, the six tabs in the bottom tab bar (Maps since WI #371).
void _wi258ExpectOneColumn(WidgetTester tester, double width) {
  expect(
    find.byKey(mobileListColumnKey),
    findsNothing,
    reason: 'one column at $width',
  );
  expect(find.byKey(mobileNoteColumnKey), findsNothing);
  for (final tab in MobileTab.values) {
    final item = shown(find.byKey(mobileTabKey(tab)));
    expect(item, findsOneWidget, reason: '${tab.name} in the tab bar');
    final rect = tester.getRect(item);
    expect(rect.center.dy, greaterThan(820 - 100), reason: 'at the bottom');
    expect(rect.right, lessThanOrEqualTo(width + 0.5));
  }
}

void main() {
  holdFontFetches();

  group('AC4 iPad columns', () {
    testWidgets(
      'at 1180x820 the layout has two columns with the tabs floating at the top the list at the left and the note at the right',
      (tester) async {
        final rig = await pumpMobileShell(tester, size: MobileSize.iPad);
        await rig.tapTab(tester, MobileTab.notes);
        await rig.open(tester, shellNoteA);

        _wi258ExpectTwoColumns(tester, 1180);
        final read = shown(find.byKey(readStandInKey(shellNoteA)));
        expect(read, findsOneWidget);
        expect(
          find.descendant(
            of: find.byKey(mobileNoteColumnKey),
            matching: find.byKey(readStandInKey(shellNoteA)),
          ),
          findsOneWidget,
          reason: 'the open note is in the right column',
        );
        expect(tester.takeException(), isNull);
      },
      variant: _ios,
    );

    testWidgets(
      'at 590x820 in Split View the layout is one column with the bottom tab bar',
      (tester) async {
        final rig = await pumpMobileShell(tester, size: MobileSize.iPadSplit);
        await rig.tapTab(tester, MobileTab.notes);

        _wi258ExpectOneColumn(tester, 590);
        expect(tester.takeException(), isNull);
      },
      variant: _ios,
    );

    testWidgets('width 699 is one column and 700 is two switching live', (
      tester,
    ) async {
      final rig = await pumpMobileShell(tester, size: MobileSize.iPad);
      await rig.tapTab(tester, MobileTab.notes);
      _wi258ExpectTwoColumns(tester, 1180);

      await rig.resize(tester, const Size(700, 820));
      _wi258ExpectTwoColumns(tester, 700);

      await rig.resize(tester, const Size(699, 820));
      _wi258ExpectOneColumn(tester, 699);

      await rig.resize(tester, const Size(700, 820));
      _wi258ExpectTwoColumns(tester, 700);
      expect(tester.takeException(), isNull);
    }, variant: _ios);

    testWidgets(
      'the sidebar toggle hides and shows the list column with Hide list and Show list labels',
      (tester) async {
        final rig = await pumpMobileShell(tester, size: MobileSize.iPad);
        final semantics = tester.ensureSemantics();
        await rig.tapTab(tester, MobileTab.notes);
        await rig.open(tester, shellNoteA);

        final toggle = shown(find.byKey(mobileSidebarToggleKey));
        expect(toggle, findsOneWidget);
        expect(
          tester.getSemantics(toggle),
          isSemantics(label: 'Hide list', isButton: true, hasTapAction: true),
        );
        final size = tester.getSize(toggle);
        expect(size.width, greaterThanOrEqualTo(44));
        expect(size.height, greaterThanOrEqualTo(44));

        await tapShown(tester, find.byKey(mobileSidebarToggleKey));
        expect(find.byKey(mobileListColumnKey), findsNothing);
        expect(shown(find.byKey(readStandInKey(shellNoteA))), findsOneWidget);
        expect(
          tester.getSemantics(shown(find.byKey(mobileSidebarToggleKey))),
          isSemantics(label: 'Show list', isButton: true, hasTapAction: true),
        );

        await tapShown(tester, find.byKey(mobileSidebarToggleKey));
        expect(find.byKey(mobileListColumnKey), findsOneWidget);
        expect(
          tester.getSemantics(shown(find.byKey(mobileSidebarToggleKey))),
          isSemantics(label: 'Hide list', isButton: true, hasTapAction: true),
        );
        semantics.dispose();
      },
      variant: _ios,
    );
  });

  group('AC4 Q1 Today root on the iPad and Q2 back chevron', () {
    const todayRoot = ValueKey('wi258-today-root');
    final todayOverride = mobileTodayRootSlotProvider.overrideWithValue(
      (_) => const ColoredBox(
        key: todayRoot,
        color: Color(0x00000000),
        child: SizedBox.expand(),
      ),
    );

    testWidgets(
      'on the iPad the Today root is centred at 640 wide in the note column',
      (tester) async {
        await pumpMobileShell(
          tester,
          size: MobileSize.iPad,
          overrides: [todayOverride],
        );

        final root = shown(find.byKey(todayRoot));
        expect(root, findsOneWidget);
        final r = tester.getRect(root);
        final note = tester.getRect(find.byKey(mobileNoteColumnKey));
        expect(r.width, moreOrLessEquals(640, epsilon: 0.5));
        expect(
          r.center.dx,
          moreOrLessEquals(note.center.dx, epsilon: 0.5),
          reason: 'centred in the note column',
        );
        expect(r.top, moreOrLessEquals(note.top, epsilon: 0.5));
        expect(r.height, moreOrLessEquals(note.height, epsilon: 0.5));
      },
      variant: _ios,
    );

    testWidgets('on the iPhone the Today root fills the one column width', (
      tester,
    ) async {
      await pumpMobileShell(tester, overrides: [todayOverride]);

      final r = tester.getRect(shown(find.byKey(todayRoot)));
      expect(r.width, moreOrLessEquals(390, epsilon: 0.5));
    }, variant: _ios);

    testWidgets(
      'on the iPad Today with a note open shows the back chevron right after the vault chip and it pops',
      (tester) async {
        final rig = await pumpMobileShell(
          tester,
          size: MobileSize.iPad,
          overrides: [todayOverride],
        );
        final semantics = tester.ensureSemantics();
        expect(
          find.byKey(mobileNavBackKey),
          findsNothing,
          reason: 'Today at its root has nothing to pop',
        );

        await rig.open(tester, shellNoteA);
        final back = shown(find.byKey(mobileNavBackKey));
        expect(back, findsOneWidget);
        final box = tester.getRect(back);
        expect(box.width, moreOrLessEquals(44, epsilon: 0.5));
        expect(box.height, moreOrLessEquals(44, epsilon: 0.5));
        final chip = tester.getRect(find.byKey(mobileVaultChipSlotKey));
        expect(
          box.left,
          greaterThanOrEqualTo(chip.right - 0.5),
          reason: 'after the vault chip',
        );
        expect(
          box.left - chip.right,
          lessThan(16),
          reason: 'right after it, nothing between',
        );
        final icon = tester.widget<Icon>(
          find.descendant(of: back, matching: find.byType(Icon)),
        );
        expect(icon.icon, LucideIcons.chevronLeft);
        expect(icon.size, 22);
        expect(icon.color, OmColors.accent);
        expect(
          tester.getSemantics(back),
          isSemantics(label: 'Back', isButton: true, hasTapAction: true),
        );

        await tapShown(tester, find.byKey(mobileNavBackKey));
        expect(rig.state.visibleNoteId, isNull);
        expect(find.byKey(mobileNavBackKey), findsNothing);
        expect(shown(find.byKey(todayRoot)), findsOneWidget);
        semantics.dispose();
      },
      variant: _ios,
    );

    testWidgets(
      'on the iPad a list tab with one note open has no back chevron and a second note adds it',
      (tester) async {
        final rig = await pumpMobileShell(tester, size: MobileSize.iPad);
        await rig.tapTab(tester, MobileTab.notes);
        await rig.open(tester, shellNoteA);
        expect(find.byKey(mobileNavBackKey), findsNothing);

        await rig.open(tester, shellNoteB);
        expect(shown(find.byKey(mobileNavBackKey)), findsOneWidget);
        await tapShown(tester, find.byKey(mobileNavBackKey));
        expect(rig.state.visibleNoteId, shellNoteA);
        expect(find.byKey(mobileNavBackKey), findsNothing);
      },
      variant: _ios,
    );
  });

  group('AC5 a resize keeps the open note', () {
    testWidgets(
      'resizing 1180 to 590 and back keeps the unsaved text the caret and the editor alive with no loadNote',
      (tester) async {
        final rig = await pumpMobileShell(tester, size: MobileSize.iPad);
        await rig.tapTab(tester, MobileTab.notes);
        await rig.open(tester, shellNoteA);
        await tapShown(tester, find.text('Edit'));

        final field = find.byKey(editorFieldKey(shellNoteA));
        expect(shown(field), findsOneWidget);
        await tester.enterText(field, 'unsaved words');
        tester.widget<TextField>(field).controller!.selection =
            const TextSelection.collapsed(offset: 3);
        await tester.pump();
        expect(rig.read(editorControllerProvider).contentMd, 'unsaved words');
        final loads = rig.log.loads.length;
        expect(rig.log.editorInits, 1);

        for (final window in const [Size(590, 820), Size(1180, 820)]) {
          await rig.resize(tester, window);
          final shownField = shown(find.byKey(editorFieldKey(shellNoteA)));
          expect(shownField, findsOneWidget, reason: 'editor shown at $window');
          final controller = tester.widget<TextField>(shownField).controller!;
          expect(controller.text, 'unsaved words', reason: 'at $window');
          expect(
            controller.selection,
            const TextSelection.collapsed(offset: 3),
            reason: 'the caret at $window',
          );
        }

        expect(rig.log.loads.length, loads, reason: 'loadNote called 0 times');
        expect(rig.log.editorInits, 1, reason: 'the editor was never rebuilt');
        expect(rig.log.editorDisposes, 0, reason: 'nor disposed');
        expect(rig.log.controllerDisposes, 0);
        final editor = rig.read(editorControllerProvider);
        expect(editor.contentMd, 'unsaved words');
        expect(editor.status, SaveStatus.dirty);
        expect(rig.state.visibleNoteId, shellNoteA);
        expect(tester.takeException(), isNull);
      },
      variant: _ios,
    );

    testWidgets(
      'crossing the 700 boundary in read mode keeps the read view and loads nothing',
      (tester) async {
        final rig = await pumpMobileShell(tester, size: MobileSize.iPad);
        await rig.tapTab(tester, MobileTab.days);
        await rig.open(tester, shellNoteB);
        expect(shown(find.byKey(readStandInKey(shellNoteB))), findsOneWidget);
        final loads = rig.log.loads.length;
        final gets = rig.noteGets(shellNoteB);

        await rig.resize(tester, const Size(699, 820));
        expect(shown(find.byKey(readStandInKey(shellNoteB))), findsOneWidget);
        await rig.resize(tester, const Size(700, 820));
        expect(shown(find.byKey(readStandInKey(shellNoteB))), findsOneWidget);

        expect(rig.log.loads.length, loads);
        expect(rig.noteGets(shellNoteB), gets);
      },
      variant: _ios,
    );
  });

  group('AC7 the right column note change flushes first', () {
    testWidgets(
      'changing the iPad right column note flushes the pending save before the next note GET',
      (tester) async {
        final rig = await pumpMobileShell(tester, size: MobileSize.iPad);
        await rig.tapTab(tester, MobileTab.notes);
        await rig.open(tester, shellNoteA);
        rig.serveSave(shellNoteA);
        rig.typeUnsaved('typed in player loop, not saved yet');
        final mark = rig.requests.length;

        await rig.open(tester, shellNoteB);

        final save = rig.saveIndex(shellNoteA, from: mark);
        final get = rig.getIndex(shellNoteB, from: mark);
        expect(save, isNot(-1), reason: 'the change sent the save');
        expect(get, isNot(-1), reason: 'the next note loaded');
        expect(save, lessThan(get));
        expect(
          find.descendant(
            of: find.byKey(mobileNoteColumnKey),
            matching: shown(find.byKey(readStandInKey(shellNoteB))),
          ),
          findsOneWidget,
        );
        expect(rig.read(selectedNoteIdProvider), shellNoteB);
      },
      variant: _ios,
    );
  });

  group('AC7 a list row replaces the right column note', () {
    testWidgets(
      'openFromList replaces the right column note flushing the save before the next GET with no back chevron',
      (tester) async {
        final rig = await pumpMobileShell(tester, size: MobileSize.iPad);
        await rig.tapTab(tester, MobileTab.notes);
        unawaited(rig.selection.openFromList(shellNoteA));
        await settleMobile(tester);
        rig.serveSave(shellNoteA);
        rig.typeUnsaved('typed in player loop, not saved yet');
        final mark = rig.requests.length;

        unawaited(rig.selection.openFromList(shellNoteB));
        await settleMobile(tester);

        final save = rig.saveIndex(shellNoteA, from: mark);
        final get = rig.getIndex(shellNoteB, from: mark);
        expect(save, isNot(-1), reason: 'the row tap sent the save');
        expect(get, isNot(-1), reason: 'the picked note loaded');
        expect(save, lessThan(get), reason: 'the save went before the GET');
        expect(
          find.descendant(
            of: find.byKey(mobileNoteColumnKey),
            matching: shown(find.byKey(readStandInKey(shellNoteB))),
          ),
          findsOneWidget,
        );
        expect(rig.read(selectedNoteIdProvider), shellNoteB);
        expect(rig.state.stackOf(MobileTab.notes), hasLength(1));
        expect(
          find.byKey(mobileNavBackKey),
          findsNothing,
          reason: 'a list row never grows a back stack',
        );
      },
      variant: _ios,
    );

    testWidgets(
      'pushing a link on the iPad grows the stack and shows the back chevron',
      (tester) async {
        final rig = await pumpMobileShell(tester, size: MobileSize.iPad);
        await rig.tapTab(tester, MobileTab.notes);
        unawaited(rig.selection.openFromList(shellNoteA));
        await settleMobile(tester);
        expect(find.byKey(mobileNavBackKey), findsNothing);

        await rig.open(tester, shellNoteB);

        expect(rig.state.stackOf(MobileTab.notes), hasLength(2));
        expect(shown(find.byKey(mobileNavBackKey)), findsOneWidget);
      },
      variant: _ios,
    );
  });

  group('AC14 the iPad tab pill hit areas', () {
    testWidgets(
      'every pill tab is a 44 high tap target around a 36 high drawn tab',
      (tester) async {
        await pumpMobileShell(tester, size: MobileSize.iPad);

        for (final tab in MobileTab.values) {
          final key = shown(find.byKey(mobileTabKey(tab)));
          expect(key, findsOneWidget, reason: tab.name);
          final hit = tester.getRect(key);
          expect(
            hit.height,
            moreOrLessEquals(44, epsilon: 0.5),
            reason: tab.name,
          );
          expect(hit.width, greaterThanOrEqualTo(46 - 0.5), reason: tab.name);
          final drawn = find
              .ancestor(
                of: find.descendant(
                  of: key,
                  matching: find.byIcon(mobileTabIcon(tab)),
                ),
                matching: find.byType(Container),
              )
              .first;
          expect(
            tester.getSize(drawn).height,
            moreOrLessEquals(36, epsilon: 0.5),
            reason: '${tab.name} is drawn 36 high',
          );
        }
        final pill = tester.getRect(find.byType(MobileTabPill));
        expect(pill.height, moreOrLessEquals(44, epsilon: 0.5));
      },
      variant: _ios,
    );

    testWidgets(
      'icon-only pill tabs at 200 percent text are 46 wide and 44 high',
      (tester) async {
        await pumpMobileShell(tester, size: MobileSize.iPad, textScale: 2.0);

        for (final tab in MobileTab.values) {
          final hit = tester.getRect(shown(find.byKey(mobileTabKey(tab))));
          expect(hit.width, greaterThanOrEqualTo(46 - 0.5), reason: tab.name);
          expect(
            hit.height,
            moreOrLessEquals(44, epsilon: 0.5),
            reason: tab.name,
          );
          expect(
            find.descendant(
              of: find.byKey(mobileTabKey(tab)),
              matching: find.text(mobileTabLabels[tab]!),
            ),
            findsNothing,
            reason: 'icon only',
          );
        }
      },
      variant: _ios,
    );

    testWidgets(
      'a tap in the pill padding above or beside a drawn tab selects that tab',
      (tester) async {
        final rig = await pumpMobileShell(tester, size: MobileSize.iPad);
        final hit = tester.getRect(
          shown(find.byKey(mobileTabKey(MobileTab.notes))),
        );

        await tester.tapAt(hit.topCenter + const Offset(0, 1.5));
        await settleMobile(tester);
        expect(rig.state.tab, MobileTab.notes, reason: 'above the drawn tab');

        final days = tester.getRect(
          shown(find.byKey(mobileTabKey(MobileTab.days))),
        );
        await tester.tapAt(days.bottomCenter - const Offset(0, 1.5));
        await settleMobile(tester);
        expect(rig.state.tab, MobileTab.days, reason: 'below the drawn tab');

        final tags = tester.getRect(
          shown(find.byKey(mobileTabKey(MobileTab.tags))),
        );
        await tester.tapAt(tags.centerRight - const Offset(1.5, 0));
        await settleMobile(tester);
        expect(rig.state.tab, MobileTab.tags, reason: 'beside the drawn tab');
      },
      variant: _ios,
    );
  });
}
