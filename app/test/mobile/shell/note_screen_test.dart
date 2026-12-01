// WI #258 (B1, rulings Q1, Q16; pack 258 "Nav bar by screen"): the note
// screen. It shows the read view slot for its note, and the editor slot
// in edit ("Edit", then "Done" or the editor's own onDone back to read).
// Its nav bar's "…" note-menu slot shows a "More" button only when the
// slot has items for the note (none on a daily note). A list nav bar's
// vault chip slot shows the vault name until A7 fills it.
import 'package:flutter_test/flutter_test.dart';
import 'package:lucide_icons_flutter/lucide_icons.dart';
import 'package:material_ui/material_ui.dart';
import 'package:open_memex_app/src/mobile/note/note_screen.dart';
import 'package:open_memex_app/src/mobile/shell/mobile_slots.dart';
import 'package:open_memex_app/src/state/editor_controller.dart';
import 'package:open_memex_app/src/state/mobile/mobile_selection.dart';

import '../../support/font_fetch_hold.dart';
import '../../support/mobile_pump.dart';
import '../../support/mobile_shell_rig.dart';

final _ios = TargetPlatformVariant.only(TargetPlatform.iOS);

void main() {
  holdFontFetches();

  group('AC15 read view and editor slots', () {
    testWidgets(
      'the note screen shows the read view slot for the note and the editor slot in edit',
      (tester) async {
        final rig = await pumpMobileShell(tester);
        await rig.tapTab(tester, MobileTab.notes);
        await rig.open(tester, shellNoteA);

        expect(shown(find.byKey(readStandInKey(shellNoteA))), findsOneWidget);
        expect(find.byKey(editorStandInKey(shellNoteA)), findsNothing);

        await tapShown(tester, find.text('Edit'));
        expect(shown(find.byKey(editorStandInKey(shellNoteA))), findsOneWidget);
        expect(shown(find.byKey(readStandInKey(shellNoteA))), findsNothing);
        expect(shown(find.text('Done')), findsOneWidget, reason: 'nav bar');
        expect(shown(find.text('Edit')), findsNothing);

        rig.log.onDone[shellNoteA]!();
        await settleMobile(tester);
        expect(shown(find.byKey(readStandInKey(shellNoteA))), findsOneWidget);
        expect(find.byKey(editorStandInKey(shellNoteA)), findsNothing);
        expect(shown(find.text('Edit')), findsOneWidget);
      },
      variant: _ios,
    );

    testWidgets('the nav bar Done leaves edit for the read view', (
      tester,
    ) async {
      final rig = await pumpMobileShell(tester);
      await rig.tapTab(tester, MobileTab.notes);
      await rig.open(tester, shellNoteB);
      await tapShown(tester, find.text('Edit'));
      expect(shown(find.byKey(editorStandInKey(shellNoteB))), findsOneWidget);

      await tapShown(tester, find.text('Done'));

      expect(shown(find.byKey(readStandInKey(shellNoteB))), findsOneWidget);
      expect(find.byKey(editorStandInKey(shellNoteB)), findsNothing);
    }, variant: _ios);

    testWidgets(
      'the nav bar chip slot shows the vault name until A7 fills it',
      (tester) async {
        final rig = await pumpMobileShell(
          tester,
          overrides: [mobileVaultChipSlotProvider.overrideWithValue(null)],
        );
        await rig.tapTab(tester, MobileTab.days);

        final slot = shown(find.byKey(mobileVaultChipSlotKey));
        expect(slot, findsOneWidget);
        expect(
          find.descendant(of: slot, matching: find.text(mobileVaultName)),
          findsOneWidget,
        );
      },
      variant: _ios,
    );

    testWidgets('a filled chip slot shows its widget instead of the name', (
      tester,
    ) async {
      final rig = await pumpMobileShell(
        tester,
        overrides: [
          mobileVaultChipSlotProvider.overrideWithValue(
            (_) => const Text('Chip stand-in'),
          ),
        ],
      );
      await rig.tapTab(tester, MobileTab.days);

      final slot = shown(find.byKey(mobileVaultChipSlotKey));
      expect(slot, findsOneWidget);
      expect(
        find.descendant(of: slot, matching: find.text('Chip stand-in')),
        findsOneWidget,
      );
      expect(
        find.descendant(of: slot, matching: find.text(mobileVaultName)),
        findsNothing,
      );
    }, variant: _ios);
  });

  group('AC15 Done saves first (Req 41)', () {
    testWidgets(
      'the nav bar Done sends the pending save before it leaves edit',
      (tester) async {
        final rig = await pumpMobileShell(tester);
        await rig.tapTab(tester, MobileTab.notes);
        await rig.open(tester, shellNoteA);
        rig.serveSave(shellNoteA);
        await tapShown(tester, find.text('Edit'));
        await tester.enterText(
          find.byKey(editorFieldKey(shellNoteA)),
          'typed in the editor before Done',
        );
        await settleMobile(tester);
        expect(
          rig.saveIndex(shellNoteA),
          -1,
          reason: 'the debounce has not run',
        );
        expect(rig.read(editorControllerProvider).status, SaveStatus.dirty);

        await tapShown(tester, find.text('Done'));

        expect(rig.saveIndex(shellNoteA), isNot(-1), reason: 'Done saved');
        expect(
          rig.read(editorControllerProvider).status,
          isNot(SaveStatus.dirty),
        );
        expect(shown(find.byKey(readStandInKey(shellNoteA))), findsOneWidget);
      },
      variant: _ios,
    );

    testWidgets(
      'the editor slot onDone sends the pending save before it leaves edit',
      (tester) async {
        final rig = await pumpMobileShell(tester);
        await rig.tapTab(tester, MobileTab.notes);
        await rig.open(tester, shellNoteB);
        rig.serveSave(shellNoteB);
        await tapShown(tester, find.text('Edit'));
        await tester.enterText(
          find.byKey(editorFieldKey(shellNoteB)),
          'typed in the editor before its own Done',
        );
        await settleMobile(tester);
        expect(rig.saveIndex(shellNoteB), -1);

        rig.log.onDone[shellNoteB]!();
        await settleMobile(tester);

        expect(rig.saveIndex(shellNoteB), isNot(-1), reason: 'onDone saved');
        expect(
          rig.read(editorControllerProvider).status,
          isNot(SaveStatus.dirty),
        );
        expect(shown(find.byKey(readStandInKey(shellNoteB))), findsOneWidget);
        expect(find.byKey(editorStandInKey(shellNoteB)), findsNothing);
      },
      variant: _ios,
    );
  });

  group('AC15 MobileNoteController.maybeOf', () {
    testWidgets(
      'at text scale 1.75 Edit is hidden and a tap on the read view body enters edit through maybeOf',
      (tester) async {
        final rig = await pumpMobileShell(
          tester,
          textScale: 1.75,
          overrides: [
            mobileReadViewSlotProvider.overrideWithValue(
              (noteId) => Builder(
                builder: (context) => GestureDetector(
                  key: readStandInKey(noteId),
                  behavior: HitTestBehavior.opaque,
                  onTap: () => MobileNoteController.maybeOf(context)?.edit(),
                  child: const SizedBox.expand(),
                ),
              ),
            ),
          ],
        );
        await rig.tapTab(tester, MobileTab.notes);
        await rig.open(tester, shellNoteA);
        expect(shown(find.text('Edit')), findsNothing, reason: 'A7.2');
        expect(find.byKey(editorStandInKey(shellNoteA)), findsNothing);

        await tapShown(tester, find.byKey(readStandInKey(shellNoteA)));

        expect(shown(find.byKey(editorStandInKey(shellNoteA))), findsOneWidget);
        expect(shown(find.byKey(readStandInKey(shellNoteA))), findsNothing);
      },
      variant: _ios,
    );

    testWidgets(
      'maybeOf gives each note screen its own controller and none outside one',
      (tester) async {
        final seen = <String, MobileNoteController?>{};
        final rig = await pumpMobileShell(
          tester,
          overrides: [
            mobileReadViewSlotProvider.overrideWithValue(
              (noteId) => Builder(
                builder: (context) {
                  seen[noteId] = MobileNoteController.maybeOf(context);
                  return ReadViewStandIn(noteId: noteId);
                },
              ),
            ),
          ],
        );
        await rig.tapTab(tester, MobileTab.notes);
        await rig.open(tester, shellNoteA);
        await rig.open(tester, shellNoteB);

        expect(seen[shellNoteA], isNotNull);
        expect(seen[shellNoteB], isNotNull);
        expect(seen[shellNoteA], isNot(same(seen[shellNoteB])));
        expect(seen[shellNoteB]!.editing, isFalse);
        seen[shellNoteB]!.edit();
        await settleMobile(tester);
        expect(shown(find.byKey(editorStandInKey(shellNoteB))), findsOneWidget);

        MobileNoteController? outside = seen[shellNoteA];
        await tester.pumpWidget(
          Builder(
            builder: (context) {
              outside = MobileNoteController.maybeOf(context);
              return const SizedBox.shrink();
            },
          ),
        );
        expect(outside, isNull);
      },
      variant: _ios,
    );
  });

  group('AC16 note menu slot', () {
    testWidgets(
      'with a stand-in item wired the note nav bar shows More and tapping it lists the item',
      (tester) async {
        var selected = 0;
        final rig = await pumpMobileShell(
          tester,
          overrides: [
            mobileNoteMenuProvider.overrideWith(
              (ref, noteId) => [
                MobileNoteMenuItem(
                  label: 'Stand-in action',
                  icon: LucideIcons.pencil,
                  onSelected: () => selected++,
                ),
              ],
            ),
          ],
        );
        final semantics = tester.ensureSemantics();
        await rig.tapTab(tester, MobileTab.notes);
        await rig.open(tester, shellNoteA);

        final more = shown(find.byKey(mobileNavMoreKey));
        expect(more, findsOneWidget);
        expect(
          find.descendant(
            of: more,
            matching: find.byIcon(LucideIcons.ellipsis),
          ),
          findsOneWidget,
        );
        expect(
          tester.getSemantics(more),
          isSemantics(label: 'More', isButton: true, hasTapAction: true),
        );
        final size = tester.getSize(more);
        expect(size.width, greaterThanOrEqualTo(44));
        expect(size.height, greaterThanOrEqualTo(44));
        expect(find.text('Stand-in action'), findsNothing);

        await tapShown(tester, find.byKey(mobileNavMoreKey));
        expect(shown(find.text('Stand-in action')), findsOneWidget);

        await tapShown(tester, find.text('Stand-in action'));
        expect(selected, 1);
        semantics.dispose();
      },
      variant: _ios,
    );

    testWidgets(
      'with no menu item as on a daily note there is no More button',
      (tester) async {
        final rig = await pumpMobileShell(tester);
        expect(rig.state.tab, MobileTab.today);
        expect(find.byKey(mobileNavMoreKey), findsNothing, reason: 'Today');

        await rig.tapTab(tester, MobileTab.days);
        await rig.open(tester, shellDailyNote);

        expect(
          shown(find.byKey(readStandInKey(shellDailyNote))),
          findsOneWidget,
        );
        expect(shown(find.byKey(mobileSearchButtonKey)), findsOneWidget);
        expect(find.byKey(mobileNavMoreKey), findsNothing);
      },
      variant: _ios,
    );

    testWidgets(
      'the note menu slot is per note so a note without items has no More button',
      (tester) async {
        final rig = await pumpMobileShell(
          tester,
          overrides: [
            mobileNoteMenuProvider.overrideWith(
              (ref, noteId) => [
                if (noteId == shellNoteA)
                  MobileNoteMenuItem(
                    label: 'Stand-in action',
                    icon: LucideIcons.pencil,
                    onSelected: () {},
                  ),
              ],
            ),
          ],
        );
        await rig.tapTab(tester, MobileTab.notes);
        await rig.open(tester, shellNoteB);
        expect(shown(find.byKey(readStandInKey(shellNoteB))), findsOneWidget);
        expect(shown(find.byKey(mobileNavMoreKey)), findsNothing);

        await rig.open(tester, shellNoteA);
        expect(shown(find.byKey(readStandInKey(shellNoteA))), findsOneWidget);
        expect(shown(find.byKey(mobileNavMoreKey)), findsOneWidget);
      },
      variant: _ios,
    );
  });
}
