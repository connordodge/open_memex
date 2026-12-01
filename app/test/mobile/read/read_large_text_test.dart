// WI #260 (B3) AC15 (board A7.2; lead ruling: the 200% layouts apply at
// text scale >= 1.75): at text scale 2.0 on 390x844 the read view lays out
// without overflow, the back button shows only its chevron and "Edit" is
// hidden; links, checkboxes and footer chips carry VoiceOver labels and
// are at least 44 pt.
import 'dart:ui' show CheckedState;

import 'package:flutter_test/flutter_test.dart';
import 'package:flutter/semantics.dart';
import 'package:material_ui/material_ui.dart';

import '../../support/font_fetch_hold.dart';
import '../../support/mobile_read_rig.dart';
import '../../support/mobile_shell_rig.dart';

final _ios = TargetPlatformVariant.only(TargetPlatform.iOS);

void _expectTarget(SemanticsNode node, String what) {
  expect(node.rect.width, greaterThanOrEqualTo(44), reason: '$what width');
  expect(node.rect.height, greaterThanOrEqualTo(44), reason: '$what height');
}

void main() {
  holdFontFetches();

  group('AC15 text scale 2.0', () {
    testWidgets(
      'at text scale 2.0 the read view lays out without overflow with only the back chevron and no Edit',
      (tester) async {
        final rig = await pumpMobileRead(tester, textScale: 2.0);
        await rig.openNote(tester, readNoteId);

        expect(shown(find.byKey(readViewKey)), findsOneWidget);
        // The 200% body is far taller than the screen in the test font: the
        // task sits below the first screenful.
        await rig.reveal(tester, find.byKey(readTaskKey(5)));
        expect(shownRichTextContaining('Order more rye flour'), findsOneWidget);
        expect(tester.takeException(), isNull, reason: 'no overflow');

        final back = shown(find.byKey(mobileNavBackKey));
        expect(back, findsOneWidget);
        expect(
          find.descendant(of: back, matching: find.text('Topics')),
          findsNothing,
          reason: 'chevron only',
        );
        expect(shown(find.text('Edit')), findsNothing);

        // Down to the end: table, image, excerpt, footer and backlinks all
        // lay out at 390 wide.
        await rig.reveal(
          tester,
          find.textContaining(readBacklinks.last.excerpt, findRichText: true),
        );
        expect(tester.takeException(), isNull, reason: 'no overflow below');
        expect(
          tester.getSize(find.byKey(readViewKey)).width,
          lessThanOrEqualTo(390),
        );
      },
      variant: _ios,
    );

    testWidgets(
      'at text scale 2.0 links and checkboxes have labels and 44 pt targets',
      (tester) async {
        final semantics = tester.ensureSemantics();
        final rig = await pumpMobileRead(tester, textScale: 2.0);
        await rig.openNote(tester, readNoteId);

        final link = tapTargetNode(tester, 'Rye ratios');
        expect(link.getSemanticsData().flagsCollection.isLink, isTrue);
        _expectTarget(link, 'wikilink');

        final box = tapTargetNode(tester, 'Order more rye flour');
        _expectTarget(box, 'checkbox');
        expect(
          box.getSemanticsData().flagsCollection.isChecked,
          CheckedState.isFalse,
        );
        final done = tapTargetNode(tester, 'Label the jar with the feed time');
        _expectTarget(done, 'done checkbox');
        expect(
          done.getSemanticsData().flagsCollection.isChecked,
          CheckedState.isTrue,
        );

        await rig.reveal(
          tester,
          find.textContaining('the rye guide', findRichText: true),
        );
        final external = tapTargetNode(tester, 'the rye guide');
        expect(external.getSemanticsData().flagsCollection.isLink, isTrue);
        _expectTarget(external, 'external link');
        semantics.dispose();
      },
      variant: _ios,
    );

    testWidgets(
      'at text scale 2.0 footer chips have labels and 44 pt targets',
      (tester) async {
        final semantics = tester.ensureSemantics();
        final rig = await pumpMobileRead(tester, textScale: 2.0);
        await rig.openNote(tester, readNoteId);
        await rig.reveal(
          tester,
          find.textContaining('#weekly', findRichText: true),
        );

        for (final chip in ['Baking', 'Kitchen', '#fermentation', '#weekly']) {
          _expectTarget(tapTargetNode(tester, chip), chip);
        }
        expect(tester.takeException(), isNull);
        semantics.dispose();
      },
      variant: _ios,
    );
  });
}
