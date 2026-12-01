// WI #264 (B7) part 2: robot journey J6 (Spec #248 Req 45, Testing
// Strategy; boards A4.5, A4.9). On the iPhone a person edits "Garden plan"
// while another device changed the same line: the save meets a version
// conflict and the conflict view shows. They keep typing (the view stays,
// the next save tick merges again and the conflict stands), press "Reload
// from nas", see the discard confirm, press Discard, and the server's text
// loads with the view gone; their next edit saves on the server's version.
//
// The Mobile app runs under the iOS variant through A0's mobile_pump and
// B4's editor rig, with Garden plan behind the conflict rig's versioned
// store. Time is the rig's FakeClock.
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:open_memex_app/src/state/editor_controller.dart';

import '../support/font_fetch_hold.dart';
import '../support/mobile_conflict_rig.dart';
import '../support/mobile_editor_rig.dart';
import '../support/mobile_pump.dart';
import '../support/mobile_shell_rig.dart' show shown;

const _banner = 'This line changed on nas too. Nothing was saved.';

const _mine40 =
    '## Spring\n'
    '- Move the rhubarb to the shady bed\n'
    '- Order bulbs: alliums and 40 tulips\n'
    '- Net the brassicas before March\n';
const _mine60 =
    '## Spring\n'
    '- Move the rhubarb to the shady bed\n'
    '- Order bulbs: alliums and 60 tulips\n'
    '- Net the brassicas before March\n';
const _potatoes =
    '## Spring\n'
    '- Move the rhubarb to the shady bed\n'
    '- Order bulbs and seed potatoes\n'
    '- Net the brassicas before March\n';

/// Drives the conflict journey the way a person does: through the editor
/// field, the conflict view's buttons and the discard confirm, by Key.
class MobileConflictRobot {
  MobileConflictRobot(this.tester, this.rig);

  final WidgetTester tester;
  final ConflictRig rig;

  static Future<MobileConflictRobot> launch(WidgetTester tester) async =>
      MobileConflictRobot(tester, await pumpConflictApp(tester));

  Future<void> openGardenPlan() async {
    await rig.openEditor(tester);
    await rig.editor.keyboardUp(tester);
  }

  /// Types [person] while another device saved [serverPerson]; the save
  /// tick runs.
  Future<void> typeOverAnotherDevice(String person, String serverPerson) =>
      rig.conflict(tester, person: person, serverPerson: serverPerson);

  Future<void> keepTyping(String person) => rig.type(tester, person);

  Future<void> waitForSaveTick() => rig.saveTick(tester);

  Future<void> pressReload() => _press(wi264ReloadKey);

  Future<void> pressDiscard() async {
    final discard = find.byKey(wi264DiscardKey);
    expect(discard, findsOneWidget, reason: 'Discard is shown');
    await tester.tap(discard);
    await settleMobile(tester);
  }

  Future<void> _press(Key key) async {
    final target = find.byKey(key, skipOffstage: false);
    expect(target, findsOneWidget, reason: '$key is shown');
    await tester.ensureVisible(target);
    await settleMobile(tester);
    final hit = shown(find.byKey(key));
    expect(hit, findsOneWidget, reason: '$key can be pressed');
    await tester.tap(hit);
    await settleMobile(tester);
  }

  // ------------------------------------------------------------ checks

  void expectConflictView({required String mine, required String theirs}) {
    expect(find.text(_banner), findsOneWidget, reason: 'the danger banner');
    final hunk = find.byKey(wi264HunkKey(0), skipOffstage: false);
    expect(hunk, findsOneWidget, reason: 'the conflicting place');
    final text = textUnder(tester, hunk);
    final at = [
      text.indexOf('THIS IPHONE'),
      text.indexOf(mine),
      text.indexOf('ON NAS'),
      text.indexOf(theirs),
    ];
    expect(at, everyElement(greaterThanOrEqualTo(0)), reason: text);
    expect(at, orderedEquals([...at]..sort()), reason: text);
    expect(find.byKey(wi264CopyKey, skipOffstage: false), findsOneWidget);
    expect(find.byKey(wi264ReloadKey, skipOffstage: false), findsOneWidget);
  }

  void expectNoConflictView() {
    expect(find.text(_banner), findsNothing);
    expect(find.byKey(wi264HunkKey(0), skipOffstage: false), findsNothing);
    expect(find.byKey(wi264ReloadKey, skipOffstage: false), findsNothing);
  }

  void expectConfirm() {
    final confirm = find.byKey(wi264ConfirmKey);
    expect(confirm, findsOneWidget, reason: 'the discard confirm');
    expect(
      find.descendant(
        of: confirm,
        matching: find.text(
          'Discard your changes to Garden plan and load the version on nas?',
        ),
      ),
      findsOneWidget,
    );
  }

  String get fieldText => rig.editor.fieldText(tester);
}

void main() {
  holdFontFetches();

  testWidgets(
    'J6 conflict then keep typing then Reload from nas then Discard loads the server text',
    (tester) async {
      final r = await MobileConflictRobot.launch(tester);
      final rig = r.rig;
      await r.openGardenPlan();

      // The save meets a line the other device changed: nothing is saved.
      await r.typeOverAnotherDevice(_mine40, _potatoes);
      expect(rig.state.status, SaveStatus.conflict);
      r.expectConflictView(
        mine: '- Order bulbs: alliums and 40 tulips',
        theirs: '- Order bulbs and seed potatoes',
      );
      expect(rig.store.notes[wi264NoteId]!.body, wi264Body(_potatoes));

      // Keep typing: the view stays, the next tick merges again and the
      // conflict stands with the newer text.
      await r.keepTyping(_mine60);
      r.expectConflictView(
        mine: '- Order bulbs: alliums and 40 tulips',
        theirs: '- Order bulbs and seed potatoes',
      );
      await r.waitForSaveTick();
      expect(rig.state.status, SaveStatus.conflict);
      r.expectConflictView(
        mine: '- Order bulbs: alliums and 60 tulips',
        theirs: '- Order bulbs and seed potatoes',
      );
      expect(r.fieldText, _mine60);

      // Reload from nas asks first.
      await r.pressReload();
      r.expectConfirm();

      // Discard: the server's text loads and the view is gone.
      await r.pressDiscard();
      expect(find.byKey(wi264ConfirmKey), findsNothing);
      expect(r.fieldText, _potatoes);
      expect(rig.state.status, SaveStatus.clean);
      r.expectNoConflictView();
      expect(find.text('Not saved to nas yet'), findsNothing);

      // The next edit saves on the server's version.
      const after =
          '## Spring\n'
          '- Move the rhubarb to the shady bed\n'
          '- Order bulbs and seed potatoes\n'
          '- Net the brassicas before March\n'
          '- Lift the dahlias\n';
      await r.keepTyping(after);
      await r.waitForSaveTick();
      expect(rig.store.patches(wi264NoteId).last['expected_version'], 2);
      expect(rig.store.notes[wi264NoteId]!.body, wi264Body(after));
      expect(rig.state.status, SaveStatus.clean);
      r.expectNoConflictView();
    },
    variant: TargetPlatformVariant.only(TargetPlatform.iOS),
  );
}
