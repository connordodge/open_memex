// WI #306 (Spec #299 Req 15, ruling D11): which presses on a picture in the
// live-preview editor put the caret at the end of its line.
//
// - A tap does (AC8, in live_preview_images_test.dart).
// - A press held as long as a long press (kLongPressTimeout) or longer does
//   not, and one held a hair under it does.
// - A press that moves past the touch slop (a drag) does not, and a drag on
//   a picture still scrolls the field (the picture passes hits on to it).
// - A press that wobbles within the touch slop still does.
//
// Invented note text and images only.
import 'package:flutter/gestures.dart' show kLongPressTimeout, kTouchSlop;
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:open_memex_app/src/vault_access/attachments_access.dart';

import '../../support/font_fetch_hold.dart';
import '../../support/mobile_live_preview_rig.dart';
import '../../support/mobile_photos_rig.dart' show wi265Jpeg;
import '../../support/wi306_blocks.dart';

final _ios = TargetPlatformVariant.only(TargetPlatform.iOS);

/// The picture the tests show: 80 x 40 (aspect 2:1).
final _picture = wi265Jpeg(width: 80, height: 40, shade: 4);

/// The image line of the notes below.
const _line = 3;

/// A note with the image [name] on line 3, then [after] plain lines.
String _note(String name, {int after = 1}) {
  final buffer = StringBuffer()
    ..writeln('Alpha words here')
    ..writeln('Bravo words here')
    ..writeln('Delta words here')
    ..writeln(wi306ImageLine(name));
  for (var i = 0; i < after; i++) {
    buffer.writeln('Plain line $i words');
  }
  return buffer.toString();
}

void _expectCaret(WidgetTester tester, LivePreviewRig rig, int offset) {
  final s = rig.editor.fieldSelection(tester);
  expect(s.isCollapsed, isTrue, reason: 'a collapsed caret');
  expect(s.extentOffset, offset, reason: 'the caret offset');
}

Future<LivePreviewRig> _pump(WidgetTester tester, String person) async {
  final images = Wi306Images()..answer = (_) => AttachmentBytes(_picture);
  final rig = await pumpLivePreview(
    tester,
    person: person,
    overrides: [images.override],
  );
  await rig.focusAt(tester, 2);
  // A long note opens scrolled to its end; the picture is at the top.
  tester
      .state<ScrollableState>(
        find.descendant(of: rig.field, matching: find.byType(Scrollable)),
      )
      .position
      .jumpTo(0);
  await tester.pump();
  await tester.pump();
  await wi306Decode(tester, wi306Block(_line));
  _expectCaret(tester, rig, 2);
  return rig;
}

void main() {
  holdFontFetches();

  group('AC8 which presses on a picture are a tap', () {
    testWidgets(
      'a press on a picture held as long as a long press leaves the caret where it was',
      (tester) async {
        final person = _note('IMG_hold.jpg');
        final rig = await _pump(tester, person);

        final gesture = await tester.startGesture(
          tester.getCenter(wi306Block(_line)),
        );
        // Let the clock run, so the field's own long press recognizer fires
        // when nothing on the picture stops it.
        await tester.pump(kLongPressTimeout + const Duration(milliseconds: 50));
        await gesture.up();
        await tester.pump();
        await tester.pump();

        _expectCaret(tester, rig, 2);
        expect(
          wi306Block(_line),
          findsOneWidget,
          reason: 'the picture is still shown',
        );
        expect(rig.text(tester), person);
        expect(rig.contentChanges, isEmpty);
      },
      variant: _ios,
    );

    testWidgets(
      'a press on a picture released just before a long press counts as a tap',
      (tester) async {
        final person = _note('IMG_short.jpg');
        final rig = await _pump(tester, person);

        final gesture = await tester.startGesture(
          tester.getCenter(wi306Block(_line)),
        );
        await gesture.up(
          timeStamp: kLongPressTimeout - const Duration(milliseconds: 1),
        );
        await tester.pump();
        await tester.pump();

        _expectCaret(tester, rig, wi306LineEnd(person, _line));
        expect(rig.text(tester), person);
        expect(rig.contentChanges, isEmpty);
      },
      variant: _ios,
    );

    testWidgets(
      'a press on a picture that wobbles within the touch slop counts as a tap',
      (tester) async {
        final person = _note('IMG_wobble.jpg');
        final rig = await _pump(tester, person);

        final gesture = await tester.startGesture(
          tester.getCenter(wi306Block(_line)),
        );
        await gesture.moveBy(const Offset(0, kTouchSlop / 4));
        await gesture.moveBy(const Offset(kTouchSlop / 4, 0));
        await gesture.up();
        await tester.pump();
        await tester.pump();

        _expectCaret(tester, rig, wi306LineEnd(person, _line));
        expect(rig.text(tester), person);
        expect(rig.contentChanges, isEmpty);
      },
      variant: _ios,
    );

    testWidgets(
      'a drag that starts on a picture scrolls the field and never moves the caret',
      (tester) async {
        final person = _note('IMG_drag.jpg', after: 60);
        final rig = await _pump(tester, person);
        final scrollable = tester.state<ScrollableState>(
          find.descendant(of: rig.field, matching: find.byType(Scrollable)),
        );
        expect(scrollable.position.pixels, 0);

        final gesture = await tester.startGesture(
          tester.getCenter(wi306Block(_line)),
        );
        for (var i = 0; i < 6; i++) {
          await gesture.moveBy(const Offset(0, -kTouchSlop));
        }
        await gesture.up();
        await tester.pump();
        await tester.pump();

        expect(
          scrollable.position.pixels,
          greaterThan(kTouchSlop),
          reason: 'the drag on the picture scrolled the field',
        );
        _expectCaret(tester, rig, 2);
        expect(rig.text(tester), person);
        expect(rig.contentChanges, isEmpty);
      },
      variant: _ios,
    );

    testWidgets(
      'a drag on a picture that returns to where it started is not a tap',
      (tester) async {
        final person = _note('IMG_return.jpg');
        final rig = await _pump(tester, person);

        final start = tester.getCenter(wi306Block(_line));
        final gesture = await tester.startGesture(start);
        await gesture.moveBy(const Offset(0, kTouchSlop * 3));
        await gesture.moveTo(start);
        await gesture.up();
        await tester.pump();
        await tester.pump();

        _expectCaret(tester, rig, 2);
        expect(rig.text(tester), person);
        expect(rig.contentChanges, isEmpty);
      },
      variant: _ios,
    );
  });
}
