// WI #261 (B4; boards A1.1, A1.9, A2.7; pack 261): the mobile editor's
// chrome. While the keyboard is up the keyboard row sits on it: B5's
// accessory bar slot at the leading end, B4's "Done" at the trailing end;
// with the keyboard down "Done" moves to the nav bar. Done saves, drops the
// keyboard (the tab bar comes back) and, in a note stack, returns to the
// read view. The editor exposes B6's title slot, B7's conflict slot, B8's
// photo strip and pill suffix. A non-daily note shows its meta line and a
// Newsreader title above the field. At 200% text nothing overflows.
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:open_memex_app/src/mobile/editor/mobile_editor.dart';
import 'package:open_memex_app/src/state/mobile/mobile_selection.dart';
import 'package:open_memex_app/src/state/vault_state.dart';
import 'package:open_memex_app/src/theme/colors.dart';

import '../../support/fake_vault_server.dart';
import '../../support/font_fetch_hold.dart';
import '../../support/mobile_editor_rig.dart';
import '../../support/mobile_pump.dart';
import '../../support/mobile_shell_rig.dart'
    show mobileTabKey, readStandInKey, shown, shownNavBar;

final _ios = TargetPlatformVariant.only(TargetPlatform.iOS);

const _debounce = Duration(milliseconds: 500);

/// The top of the iPhone keyboard (A1.1): 844 - 291.
const _keyboardTop = 844.0 - wi261KeyboardHeight;

const _accessoryKey = ValueKey('wi261-accessory');
const _addPhotoKey = ValueKey('wi261-add-photo');
const _titleSlotKey = ValueKey('wi261-title-slot');
const _conflictSlotKey = ValueKey('wi261-conflict-slot');
const _stripKey = ValueKey('wi261-strip');

/// What the slot stand-ins were handed.
class _Wi261SlotLog {
  TextEditingController? barController;
  final List<(String, TextEditingController)> addPhoto = [];
  final List<(HostedVaultRef, String)> strips = [];
}

/// B5's accessory bar stand-in: 44 high, filling the row's leading part,
/// with an "add photo" button calling [onAddPhoto].
Widget _accessory(
  _Wi261SlotLog log,
  TextEditingController controller,
  VoidCallback onAddPhoto,
) {
  log.barController = controller;
  return SizedBox(
    key: _accessoryKey,
    height: 44,
    child: Align(
      alignment: Alignment.centerLeft,
      child: GestureDetector(
        key: _addPhotoKey,
        behavior: HitTestBehavior.opaque,
        onTap: onAddPhoto,
        child: const SizedBox(width: 44, height: 44),
      ),
    ),
  );
}

/// The shown Done (Key `mobile-editor-done`).
Finder _done() => shown(find.byKey(mobileEditorDoneKey));

/// Taps the one shown Done without letting the app settle.
Future<void> _tapDone(WidgetTester tester) async {
  expect(_done(), findsOneWidget, reason: "Done is shown");
  await tester.tap(_done());
}

/// Done inside the shown nav bar.
Finder _navDone() => find.descendant(
  of: shownNavBar(),
  matching: find.byKey(mobileEditorDoneKey),
);

void main() {
  holdFontFetches();

  group('AC11 Done drops the keyboard', () {
    testWidgets(
      'Today Done saves at once dismisses the keyboard and the tab bar shows again',
      (tester) async {
        final rig = await pumpEditorApp(tester);
        await rig.keyboardUp(tester);
        expect(
          find.byKey(mobileTabKey(MobileTab.today)),
          findsNothing,
          reason: 'the tab bar hides under the keyboard',
        );
        final typed = '${wi261TodayPerson}Planted garlic\n';
        await rig.type(tester, typed);
        expect(tester.testTextInput.isVisible, isTrue);

        await _tapDone(tester);
        await settleMobile(tester);

        expect(rig.patches(wi261TodayNote), hasLength(1), reason: 'at once');
        expect(tester.testTextInput.isVisible, isFalse, reason: 'keyboard');
        expect(rig.fieldFocused(tester), isFalse);
        expect(rig.fieldText(tester), typed, reason: 'Today stays in edit');

        await rig.keyboardDown(tester);
        expect(
          shown(find.byKey(mobileTabKey(MobileTab.today))),
          findsOneWidget,
        );
      },
      variant: _ios,
    );

    testWidgets('in the note stack Done returns to the read view', (
      tester,
    ) async {
      final rig = await pumpEditorApp(tester);
      await rig.editTopic(tester);
      await rig.keyboardUp(tester);
      final typed = '${wi261TopicPerson}More rye\n';
      await rig.type(tester, typed);

      await _tapDone(tester);
      await settleMobile(tester);

      expect(find.byKey(readStandInKey(wi261TopicNote)), findsOneWidget);
      expect(find.byKey(mobileEditorFieldKey), findsNothing);
      expect(rig.savedBodies(wi261TopicNote), ['$typed$wi261TopicFooter']);
    }, variant: _ios);
  });

  group('AC12 keyboard row and slots', () {
    testWidgets(
      'the keyboard row has Done at its trailing end and the accessory bar slot at its leading end',
      (tester) async {
        final log = _Wi261SlotLog();
        final rig = await pumpEditorApp(
          tester,
          overrides: [
            mobileAccessoryBarSlotProvider.overrideWithValue(
              (controller, onAddPhoto) =>
                  _accessory(log, controller, onAddPhoto),
            ),
          ],
        );
        await rig.keyboardUp(tester);

        final done = _done();
        expect(done, findsOneWidget);
        final doneBox = tester.getRect(done);
        expect(doneBox.right, closeTo(390, 1), reason: 'trailing end');
        expect(doneBox.bottom, closeTo(_keyboardTop, 1), reason: 'on it');
        expect(doneBox.height, greaterThanOrEqualTo(44));
        expect(_navDone(), findsNothing, reason: 'not in the nav bar too');
        final label = styleOfText(tester, done, 'Done');
        expect(label.color, OmColors.accent);
        expect(label.fontFamily, contains('InterTight'));
        expect(label.fontSize, 17);
        expect(label.fontWeight, FontWeight.w600);

        final bar = shown(find.byKey(_accessoryKey));
        expect(bar, findsOneWidget);
        final barBox = tester.getRect(bar);
        expect(barBox.left, lessThan(doneBox.left));
        expect(barBox.right, lessThanOrEqualTo(doneBox.left + 0.5));
        expect(barBox.center.dy, closeTo(doneBox.center.dy, 1));
        expect(
          identical(log.barController, rig.fieldWidget(tester).controller),
          isTrue,
          reason: 'the bar edits the field through its own controller',
        );
      },
      variant: _ios,
    );

    testWidgets(
      'with the keyboard down Done moves to the Today nav bar and the keyboard row is gone',
      (tester) async {
        final log = _Wi261SlotLog();
        final rig = await pumpEditorApp(
          tester,
          overrides: [
            mobileAccessoryBarSlotProvider.overrideWithValue(
              (controller, onAddPhoto) =>
                  _accessory(log, controller, onAddPhoto),
            ),
          ],
        );
        await rig.keyboardUp(tester);
        expect(shown(find.byKey(_accessoryKey)), findsOneWidget);

        await rig.keyboardDown(tester);

        expect(find.byKey(_accessoryKey), findsNothing);
        expect(_navDone(), findsOneWidget);
        expect(_done(), findsOneWidget, reason: 'one Done only');
        expect(rig.field, findsOneWidget);
      },
      variant: _ios,
    );

    testWidgets(
      'the accessory bar add photo runs the add photo slot for the open note',
      (tester) async {
        final log = _Wi261SlotLog();
        final rig = await pumpEditorApp(
          tester,
          overrides: [
            mobileAccessoryBarSlotProvider.overrideWithValue(
              (controller, onAddPhoto) =>
                  _accessory(log, controller, onAddPhoto),
            ),
            mobileAddPhotoProvider.overrideWithValue(
              (noteId, controller) => log.addPhoto.add((noteId, controller)),
            ),
          ],
        );
        await rig.keyboardUp(tester);

        final addPhoto = shown(find.byKey(_addPhotoKey));
        expect(addPhoto, findsOneWidget, reason: "the accessory bar is shown");
        await tester.tap(addPhoto);
        await settleMobile(tester);

        expect(log.addPhoto, hasLength(1));
        expect(log.addPhoto.single.$1, wi261TodayNote);
        expect(
          identical(log.addPhoto.single.$2, rig.fieldWidget(tester).controller),
          isTrue,
        );
      },
      variant: _ios,
    );

    testWidgets(
      'the title slot shows its stand-in above the field in the note editor',
      (tester) async {
        final seen = <String>[];
        final rig = await pumpEditorApp(
          tester,
          overrides: [
            mobileEditorTitleSlotProvider.overrideWithValue((noteId) {
              seen.add(noteId);
              return const SizedBox(
                key: _titleSlotKey,
                height: 40,
                child: Text('Title stand-in'),
              );
            }),
          ],
        );
        await rig.editTopic(tester);

        final slot = find.byKey(_titleSlotKey);
        expect(slot, findsOneWidget);
        expect(seen, everyElement(wi261TopicNote));
        expect(
          tester.getRect(slot).bottom,
          lessThanOrEqualTo(tester.getRect(rig.field).top + 0.5),
        );
      },
      variant: _ios,
    );

    testWidgets(
      'the conflict slot shows its stand-in below the title in the note editor',
      (tester) async {
        final seen = <String>[];
        final rig = await pumpEditorApp(
          tester,
          overrides: [
            mobileEditorConflictSlotProvider.overrideWithValue((noteId) {
              seen.add(noteId);
              return const SizedBox(
                key: _conflictSlotKey,
                height: 40,
                child: Text('Conflict stand-in'),
              );
            }),
          ],
        );
        await rig.editTopic(tester);

        final slot = find.byKey(_conflictSlotKey);
        expect(slot, findsOneWidget);
        expect(seen, everyElement(wi261TopicNote));
        final title = tester.getRect(
          find.text(wi261TopicTitle, findRichText: true).first,
        );
        final box = tester.getRect(slot);
        expect(box.top, greaterThanOrEqualTo(title.bottom - 0.5));
        expect(
          box.bottom,
          lessThanOrEqualTo(tester.getRect(rig.field).top + 0.5),
        );
      },
      variant: _ios,
    );

    testWidgets(
      'the photo strip slot shows its stand-in above the keyboard row for the open note',
      (tester) async {
        final log = _Wi261SlotLog();
        final rig = await pumpEditorApp(
          tester,
          overrides: [
            mobilePhotoStripSlotProvider.overrideWithValue((vault, noteId) {
              log.strips.add((vault, noteId));
              return const ColoredBox(
                key: _stripKey,
                color: Color(0xFF123456),
                child: SizedBox(height: 72, width: double.infinity),
              );
            }),
          ],
        );
        await rig.keyboardUp(tester);

        final strip = shown(find.byKey(_stripKey));
        expect(strip, findsOneWidget);
        expect(log.strips.last, (mobileHomeRef, wi261TodayNote));
        expect(
          tester.getRect(strip).bottom,
          lessThanOrEqualTo(tester.getRect(_done()).top + 0.5),
        );
        expect(rig.field, findsOneWidget);
      },
      variant: _ios,
    );

    testWidgets('the pill suffix slot adds its text to the Not saved pill', (
      tester,
    ) async {
      final rig = await pumpEditorApp(
        tester,
        overrides: [
          mobileSavePillSuffixProvider.overrideWith(
            (ref, noteId) => noteId == wi261TodayNote ? ' · 1 photo' : '',
          ),
        ],
      );
      rig.server.failure = FakeServerFailure.refused;
      await rig.type(tester, '${wi261TodayPerson}Planted garlic\n');
      await rig.advance(tester, _debounce);

      final pill = find.byKey(mobileSavePillKey);
      expect(pill, findsOneWidget);
      expect(textUnder(tester, pill), 'Not saved to nas yet · 1 photo');
    }, variant: _ios);
  });

  group('AC13 non-daily header', () {
    testWidgets(
      'editing a non-daily note shows the meta line and the Newsreader title above the field',
      (tester) async {
        final rig = await pumpEditorApp(tester);
        await rig.editTopic(tester);

        final app = find.byType(MaterialApp);
        final meta = find.text(
          'topic note · updated just now',
          findRichText: true,
        );
        expect(meta, findsWidgets);
        final metaStyle = styleOfText(
          tester,
          app,
          'topic note · updated just now',
        );
        expect(metaStyle.fontFamily, contains('JetBrainsMono'));
        expect(metaStyle.fontSize, 13);
        expect(metaStyle.color, OmColors.fg2);

        final title = find.text(wi261TopicTitle, findRichText: true);
        expect(title, findsWidgets);
        final titleStyle = styleOfText(tester, app, wi261TopicTitle);
        expect(titleStyle.fontFamily, contains('Newsreader'));
        expect(titleStyle.fontSize, 30);
        expect(titleStyle.color, OmColors.fg0);

        final metaBox = tester.getRect(meta.first);
        final titleBox = tester.getRect(title.first);
        final fieldBox = tester.getRect(rig.field);
        expect(metaBox.bottom, lessThanOrEqualTo(titleBox.top + 0.5));
        expect(titleBox.bottom, lessThanOrEqualTo(fieldBox.top + 0.5));
      },
      variant: _ios,
    );
  });

  group('AC14 large text and Done target', () {
    testWidgets(
      'at text scale 2 the Today editor and header lay out without overflow with the keyboard up and down',
      (tester) async {
        final rig = await pumpEditorApp(tester, textScale: 2.0);
        expect(shown(find.byKey(mobileTodayHeaderKey)), findsOneWidget);
        expect(rig.field, findsOneWidget);
        expect(tester.takeException(), isNull, reason: 'keyboard down');

        await rig.keyboardUp(tester);
        expect(_done(), findsOneWidget);
        expect(tester.takeException(), isNull, reason: 'keyboard up');

        await rig.keyboardDown(tester);
        expect(tester.takeException(), isNull, reason: 'keyboard down again');
      },
      variant: _ios,
    );

    testWidgets('at text scale 2 the note editor lays out without overflow', (
      tester,
    ) async {
      final rig = await pumpEditorApp(tester, textScale: 2.0);
      await rig.editTopic(tester);
      expect(rig.field, findsOneWidget);
      expect(tester.takeException(), isNull, reason: 'keyboard down');

      await rig.keyboardUp(tester);
      expect(_done(), findsOneWidget);
      expect(tester.takeException(), isNull, reason: 'keyboard up');
    }, variant: _ios);

    // WI #308 (Spec #299 Req 19): the keyboard row at inset 0.
    for (final (name, size, topic) in [
      (
        'at text scale 2 the Today editor on iPhone lays out without overflow with a hardware keyboard and the keyboard row at the bottom',
        MobileSize.iPhone,
        false,
      ),
      (
        'at text scale 2 the note editor on iPad lays out without overflow with a hardware keyboard and the keyboard row at the bottom',
        MobileSize.iPad,
        true,
      ),
    ]) {
      testWidgets(name, (tester) async {
        tester.view.padding = const FakeViewPadding(bottom: 20);
        final rig = await pumpEditorApp(tester, size: size, textScale: 2.0);
        if (topic) await rig.editTopic(tester);

        await rig.hardwareKeyboard(tester);

        expect(tester.takeException(), isNull, reason: 'hardware keyboard');
        expect(_done(), findsOneWidget, reason: 'one Done');
        expect(_navDone(), findsNothing, reason: 'the keyboard row has it');
        expect(
          find.descendant(
            of: find.byType(MobileEditor),
            matching: find.byKey(mobileEditorDoneKey),
          ),
          findsOneWidget,
          reason: 'the keyboard row is built at inset 0',
        );
        final done = tester.getRect(_done());
        expect(done.bottom, closeTo(size.window.height - 20, 1));
        expect(done.height, greaterThanOrEqualTo(44));
        expect(rig.fieldFocused(tester), isTrue);
      }, variant: _ios);
    }

    testWidgets(
      'Done is at least 44 points with a VoiceOver label in the keyboard row and the nav bar at text scale 2',
      (tester) async {
        final semantics = tester.ensureSemantics();
        final rig = await pumpEditorApp(tester, textScale: 2.0);

        await rig.keyboardUp(tester);
        for (final where in ['keyboard row', 'nav bar']) {
          if (where == 'nav bar') await rig.keyboardDown(tester);
          final done = _done();
          expect(done, findsOneWidget, reason: where);
          final size = tester.getSize(done);
          expect(size.width, greaterThanOrEqualTo(44), reason: where);
          expect(size.height, greaterThanOrEqualTo(44), reason: where);
          expect(
            tester.getSemantics(done),
            isSemantics(label: 'Done', isButton: true, hasTapAction: true),
            reason: where,
          );
        }
        expect(_navDone(), findsOneWidget);
        expect(rig.field, findsOneWidget);
        semantics.dispose();
      },
      variant: _ios,
    );
  });
}
