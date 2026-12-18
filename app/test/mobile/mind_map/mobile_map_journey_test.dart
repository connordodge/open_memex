// WI #374 AC23 (Spec #349 Testing Strategy, R19-R22, R28, R49, R64, R66):
// the phone robot journey, Keys only, over #372's stateful fake server.
//
// Maps tab → New mind map (#373's new-map screen) → type a title → Return
// (one POST) → `+ Child` → type → Return → `+ Sibling` → type → Return →
// Move… → Indent (the sibling goes under the first child) → Delete the
// first child (its branch) → the snackbar's Undo. It ends with the deleted
// branch back in the map and in the server's body.
//
// Needs #373 (C3: the new-map screen and the node edit field) on the
// branch; the lead sequences this WI's verify after C3 merges. Invented
// note text only.
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';

import '../../support/font_fetch_hold.dart';
import '../../support/mobile_map_pump.dart';
import '../../support/wi374_map_menus.dart';

final _ios = TargetPlatformVariant.only(TargetPlatform.iOS);

// Skip reason: pending #373 (C3 new-map slot and edit flow), lead ruling
// L-C4-Q2. testWidgets takes a bool, so the reason lives in this comment.
const _pending373 = true;

/// The node edit field's EditableText (D14 Key `mind-map-edit-field`).
Finder get _editField => find.descendant(
  of: find.byKey(const Key('mind-map-edit-field')),
  matching: find.byType(EditableText),
  matchRoot: true,
);

/// Types [text] into the node edit field and presses Return.
Future<void> _typeAndReturn(MobileMapRig rig, String text) async {
  final tester = rig.tester;
  expect(_editField, findsOneWidget, reason: 'a node is in edit mode');
  await tester.enterText(_editField, text);
  await tester.pump();
  await tester.testTextInput.receiveAction(TextInputAction.done);
  await rig.settle();
  expect(_editField, findsNothing, reason: 'Return ends editing');
}

void main() {
  holdFontFetches();

  // Pending #373 (C3: mobileNewMindMapSlotProvider, mind-map-edit-field and
  // the child/sibling edit flow). The lead's tests-only round after #398 and
  // #373 merge removes this skip.
  testWidgets('phone mind map journey from Maps tab to undo after delete', (
    tester,
  ) async {
    final rig = await pumpMobileMap(
      tester,
      open: false,
      animation: wi374Animation,
    );
    final routes = wi374Routes(rig);

    await rig.tapKey('mobile-tab-maps');
    await rig.tapKey('mobile-maps-new');
    await _typeAndReturn(rig, 'Weekend in Porto');

    expect(routes.posts, hasLength(1), reason: 'the map is created');
    expect(routes.posts.single['role'], 'mind-map');
    final id = rig.notes.notes.values
        .singleWhere((n) => n.title == 'Weekend in Porto')
        .id;
    expect(mapNode('c'), findsOneWidget, reason: 'the new map shows');

    if (rig.sheet.evaluate().isEmpty) await tapMapNode(tester, 'c');
    await rig.tapKey('mobile-map-sheet-child');
    await _typeAndReturn(rig, 'Ribeira');
    await rig.tapKey('mobile-map-sheet-sibling');
    await _typeAndReturn(rig, 'Livraria Lello');
    expect(rig.ms(id).selection, [1], reason: 'the sibling stays selected');

    await rig.tapKey('mobile-map-sheet-more');
    await rig.tapKey('mobile-map-node-move');
    await rig.tapKey('mobile-map-move-indent');
    expect(rig.ms(id).doc.central.children.single.text, 'Ribeira');
    expect(
      rig.ms(id).doc.central.children.single.children.single.text,
      'Livraria Lello',
    );

    await tapMapNode(tester, '0');
    await rig.tapKey('mobile-map-sheet-more');
    await rig.tapKey('mobile-map-node-delete');
    expect(rig.ms(id).doc.central.children, isEmpty);
    expect(wi374SnackbarMessage(rig), 'Deleted “Ribeira” and 1 node');

    await rig.tapKey(wi374SnackbarUndo);
    await rig.fireDebounce();

    expect(rig.ms(id).doc.central.children.single.text, 'Ribeira');
    expect(mapNode('0'), findsOneWidget);
    expect(mapNode('0.0'), findsOneWidget);
    expect(
      rig.notes.notes[id]!.body,
      contains('- Ribeira\n  - Livraria Lello\n'),
      reason: 'the server body holds the restored branch',
    );
  }, variant: _ios, skip: _pending373);
}
