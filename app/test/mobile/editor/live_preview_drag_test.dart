// WI #307 (Spec #299 Req 10; rulings D7, D11, D17; ledger L13): the reveal
// is frozen while a selection drag is active.
//
// From the first selection change a selection handle drag or a long press
// makes while a pointer is down, until no pointer is down, the revealed set
// (and so every line box) stays as it was when the drag started, so text
// never reflows under the finger; when the finger lifts, the reveal follows
// the final selection. Freeze and thaw change no content. Copy and cut take
// the raw markdown of the selection, hidden markup included.
//
// Every test pumps through `mobile_live_preview_rig.dart` (D11) on iOS and
// drags with `tester.startGesture`. Handles are dragged by their end handle
// (the endpoint plus one pixel, as Flutter's own handle tests do).
//
// Invented note text only.
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:open_memex_app/src/theme/colors.dart';

import '../../support/font_fetch_hold.dart';
import '../../support/mobile_live_preview_rig.dart';

final _ios = TargetPlatformVariant.only(TargetPlatform.iOS);

const _person =
    'Alpha beta gamma delta\n'
    'See [[Sourdough starter]] and **bold** here\n'
    'Last line of plain words\n';

final int _linkStart = _person.indexOf('[[');
final int _linkEnd = _person.indexOf(']]') + 2;
final int _boldStart = _person.indexOf('**');

/// The offset of the first [needle] in [text].
int _at(String text, String needle) {
  final i = text.indexOf(needle);
  expect(i, isNonNegative, reason: '"$needle" is in the text');
  return i;
}

/// The global point over the middle of the first [needle] in the field.
Offset _over(WidgetTester tester, LivePreviewRig rig, String needle) {
  final at = _at(rig.text(tester), needle) + needle.length ~/ 2;
  final boxes = rig.boxes(tester, at, at + 1);
  expect(boxes, isNotEmpty, reason: '"$needle" is laid out');
  return rig.renderEditable(tester).localToGlobal(boxes.first.toRect().center);
}

/// Where to put a finger dragging a selection handle so that the handle
/// lands on the middle of the first [needle]: one pixel under the glyph's
/// bottom (the handle's touch point sits under its line, as Flutter's own
/// handle tests place it).
Offset _handleTo(WidgetTester tester, LivePreviewRig rig, String needle) {
  final at = _at(rig.text(tester), needle) + needle.length ~/ 2;
  final boxes = rig.boxes(tester, at, at + 1);
  expect(boxes, isNotEmpty, reason: '"$needle" is laid out');
  final b = boxes.first;
  return rig
      .renderEditable(tester)
      .localToGlobal(Offset((b.left + b.right) / 2, b.bottom + 1));
}

/// Whether the markup code unit at [offset] is drawn hidden (zero width).
bool _hidden(WidgetTester tester, LivePreviewRig rig, int offset) =>
    rig.drawnStyleAt(tester, offset).fontSize == 0;

/// Asserts the wikilink's markup is drawn as [hidden] says: at zero width,
/// or revealed in `fg2` at its normal width.
void _expectLink(
  WidgetTester tester,
  LivePreviewRig rig, {
  required bool hidden,
  required String when,
}) {
  for (final at in [_linkStart, _linkEnd - 2]) {
    expect(
      _hidden(tester, rig, at),
      hidden,
      reason:
          '$when: the wikilink markup at $at is ${hidden ? '' : 'not '}'
          'hidden',
    );
  }
  if (hidden) {
    expect(rig.widthOf(tester, _linkStart, _linkStart + 2), closeTo(0, 0.5));
  } else {
    expect(rig.drawnStyleAt(tester, _linkStart).color, OmColors.fg2);
    expect(rig.widthOf(tester, _linkStart, _linkStart + 2), greaterThan(2));
  }
}

/// Asserts every laid-out box of the text is where it was in [before].
void _expectSameBoxes(
  WidgetTester tester,
  LivePreviewRig rig,
  List<TextBox> before,
  String when,
) {
  final now = rig.allBoxes(tester);
  expect(now.length, before.length, reason: '$when: the same boxes');
  for (var i = 0; i < now.length; i++) {
    for (final (name, a, b) in [
      ('left', now[i].left, before[i].left),
      ('right', now[i].right, before[i].right),
      ('top', now[i].top, before[i].top),
      ('bottom', now[i].bottom, before[i].bottom),
    ]) {
      expect(a, closeTo(b, 0.01), reason: '$when: box $i $name is unmoved');
    }
  }
}

/// Double taps [word]: the word selected, with handles (iOS).
Future<TextSelection> _selectWord(
  WidgetTester tester,
  LivePreviewRig rig,
  String word,
) async {
  final at = _over(tester, rig, word);
  await tester.tapAt(at);
  await tester.pump(const Duration(milliseconds: 100));
  await tester.tapAt(at);
  await settleMobile(tester);
  final sel = rig.editor.fieldSelection(tester);
  final start = _at(rig.text(tester), word);
  expect(
    (sel.start, sel.end),
    (start, start + word.length),
    reason: 'the double tap selected "$word"',
  );
  return sel;
}

/// Starts dragging the end handle of the field's selection.
Future<(TestGesture, Offset)> _grabEndHandle(
  WidgetTester tester,
  LivePreviewRig rig,
) async {
  final r = rig.renderEditable(tester);
  final ends = r.getEndpointsForSelection(rig.editor.fieldSelection(tester));
  final handle = r.localToGlobal(ends.last.point) + const Offset(1, 1);
  final drag = await tester.startGesture(handle);
  await tester.pump();
  return (drag, handle);
}

Future<LivePreviewRig> _pump(WidgetTester tester) => pumpLivePreview(
  tester,
  person: _person,
  titles: const {wi261TopicNote: wi261TopicTitle},
);

void main() {
  holdFontFetches();

  group('AC10 handle drags freeze the reveal', () {
    testWidgets(
      'while a selection handle is dragged across tokens the revealed set and every line box stay as at the drag start and after the lift the reveal follows the final selection',
      (tester) async {
        final rig = await _pump(tester);
        await _selectWord(tester, rig, 'beta');
        _expectLink(tester, rig, hidden: true, when: 'at the drag start');
        expect(_hidden(tester, rig, _boldStart), isTrue);
        final before = rig.allBoxes(tester);
        rig.contentChanges.clear();

        final (drag, handle) = await _grabEndHandle(tester, rig);
        final target = _handleTo(tester, rig, 'Sourdough');
        await drag.moveTo(Offset.lerp(handle, target, 0.5)!);
        await tester.pump();
        await drag.moveTo(target);
        await tester.pump();

        final mid = rig.editor.fieldSelection(tester);
        expect(
          mid.end,
          inExclusiveRange(_linkStart + 2, _linkEnd - 2),
          reason: 'the selection now ends inside the wikilink',
        );
        _expectLink(tester, rig, hidden: true, when: 'mid drag');
        _expectSameBoxes(tester, rig, before, 'mid drag');

        await drag.up();
        await settleMobile(tester);

        expect(rig.editor.fieldSelection(tester), mid, reason: 'kept');
        _expectLink(tester, rig, hidden: false, when: 'after the lift');
        expect(rig.text(tester), _person);
        expect(rig.contentChanges, isEmpty, reason: 'D17: freeze/thaw 0');
      },
      variant: _ios,
    );
  });

  group('AC11 long press drags freeze the reveal', () {
    testWidgets(
      'a long press selection drag freezes the reveal and line boxes until the lift with 0 content changes',
      (tester) async {
        final rig = await _pump(tester);
        await rig.focusAt(tester, _person.length);
        _expectLink(tester, rig, hidden: true, when: 'before the press');
        final before = rig.allBoxes(tester);
        rig.contentChanges.clear();

        final press = await tester.startGesture(_over(tester, rig, 'Last'));
        await tester.pump(const Duration(milliseconds: 700));
        final last = _at(_person, 'Last');
        expect(
          rig.editor.fieldSelection(tester).baseOffset,
          inInclusiveRange(last, last + 4),
          reason: 'the long press moved the caret to "Last"',
        );
        await press.moveTo(_over(tester, rig, 'Sourdough'));
        await tester.pump();

        final mid = rig.editor.fieldSelection(tester);
        expect(
          mid.baseOffset,
          inExclusiveRange(_linkStart + 2, _linkEnd - 2),
          reason: 'the caret is now inside the wikilink',
        );
        _expectLink(tester, rig, hidden: true, when: 'mid drag');
        _expectSameBoxes(tester, rig, before, 'mid drag');

        await press.up();
        await settleMobile(tester);

        _expectLink(tester, rig, hidden: false, when: 'after the lift');
        expect(rig.text(tester), _person);
        expect(rig.contentChanges, isEmpty, reason: 'D17: freeze/thaw 0');
      },
      variant: _ios,
    );

    testWidgets(
      'a token revealed when a long press drag starts stays revealed while the caret leaves it and hides after the lift',
      (tester) async {
        final rig = await _pump(tester);
        await rig.focusAt(tester, _at(_person, 'starter'));
        _expectLink(tester, rig, hidden: false, when: 'before the press');
        final before = rig.allBoxes(tester);
        rig.contentChanges.clear();

        final press = await tester.startGesture(_over(tester, rig, 'Last'));
        await tester.pump(const Duration(milliseconds: 700));
        await press.moveTo(_over(tester, rig, 'plain'));
        await tester.pump();

        final plain = _at(_person, 'plain');
        expect(
          rig.editor.fieldSelection(tester).baseOffset,
          inInclusiveRange(plain, plain + 5),
          reason: 'the caret left the wikilink',
        );
        _expectLink(tester, rig, hidden: false, when: 'mid drag');
        _expectSameBoxes(tester, rig, before, 'mid drag');

        await press.up();
        await settleMobile(tester);

        _expectLink(tester, rig, hidden: true, when: 'after the lift');
        expect(rig.text(tester), _person);
        expect(rig.contentChanges, isEmpty, reason: 'D17: freeze/thaw 0');
      },
      variant: _ios,
    );

    testWidgets(
      'a second finger lifting elsewhere while a long press drag continues leaves the reveal frozen until the drag lifts',
      (tester) async {
        final rig = await _pump(tester);
        await rig.focusAt(tester, _person.length);
        final before = rig.allBoxes(tester);
        rig.contentChanges.clear();

        final press = await tester.startGesture(_over(tester, rig, 'Last'));
        await tester.pump(const Duration(milliseconds: 700));
        await press.moveTo(_over(tester, rig, 'Sourdough'));
        await tester.pump();
        _expectLink(tester, rig, hidden: true, when: 'mid drag');

        final second = await tester.startGesture(const Offset(1, 1));
        await tester.pump();
        await second.up();
        await tester.pump();

        _expectLink(tester, rig, hidden: true, when: 'after the second lift');
        _expectSameBoxes(tester, rig, before, 'after the second lift');

        await press.up();
        await settleMobile(tester);
        _expectLink(tester, rig, hidden: false, when: 'after the last lift');
        expect(rig.contentChanges, isEmpty, reason: 'D17: freeze/thaw 0');
      },
      variant: _ios,
    );
  });

  group('AC12 copy and cut take the raw markdown', () {
    testWidgets(
      'copy and cut of a selection over hidden markup take the raw markdown with the hidden markup included',
      (tester) async {
        final copied = <String>[];
        final messenger = tester.binding.defaultBinaryMessenger;
        messenger.setMockMethodCallHandler(SystemChannels.platform, (
          call,
        ) async {
          if (call.method == 'Clipboard.setData') {
            final args = call.arguments as Map<Object?, Object?>;
            copied.add(args['text']! as String);
          }
          return null;
        });
        addTearDown(
          () =>
              messenger.setMockMethodCallHandler(SystemChannels.platform, null),
        );
        final rig = await _pump(tester);
        await _selectWord(tester, rig, 'beta');
        final (drag, handle) = await _grabEndHandle(tester, rig);
        final target = _handleTo(tester, rig, 'bold');
        await drag.moveTo(Offset.lerp(handle, target, 0.5)!);
        await tester.pump();
        await drag.moveTo(target);
        await tester.pump();
        await drag.up();
        await settleMobile(tester);

        final sel = rig.editor.fieldSelection(tester);
        final raw = _person.substring(sel.start, sel.end);
        expect(raw, contains('[[Sourdough starter]]'), reason: 'over the link');
        expect(raw, contains('**b'), reason: 'and the bold markup');

        expect(find.text('Copy'), findsOneWidget, reason: 'the toolbar shows');
        await tester.tap(find.text('Copy'));
        await settleMobile(tester);
        expect(copied, [raw], reason: 'copy takes the raw markdown');

        await _selectWord(tester, rig, 'beta');
        final (drag2, handle2) = await _grabEndHandle(tester, rig);
        final target2 = _handleTo(tester, rig, 'bold');
        await drag2.moveTo(Offset.lerp(handle2, target2, 0.5)!);
        await tester.pump();
        await drag2.moveTo(target2);
        await tester.pump();
        await drag2.up();
        await settleMobile(tester);
        final cutSel = rig.editor.fieldSelection(tester);
        final cutRaw = _person.substring(cutSel.start, cutSel.end);
        rig.contentChanges.clear();

        expect(find.text('Cut'), findsOneWidget, reason: 'the toolbar shows');
        await tester.tap(find.text('Cut'));
        await settleMobile(tester);
        expect(copied.last, cutRaw, reason: 'cut takes the raw markdown');
        expect(
          rig.text(tester),
          _person.replaceRange(cutSel.start, cutSel.end, ''),
          reason: 'cut removes exactly that markdown',
        );
        expect(rig.contentChanges, hasLength(1), reason: 'one edit');
      },
      variant: _ios,
    );
  });

  group('freeze contracts', () {
    testWidgets(
      'a cancelled handle drag ends the freeze and the reveal follows the final selection',
      (tester) async {
        final rig = await _pump(tester);
        await _selectWord(tester, rig, 'beta');
        final (drag, handle) = await _grabEndHandle(tester, rig);
        final target = _handleTo(tester, rig, 'Sourdough');
        await drag.moveTo(Offset.lerp(handle, target, 0.5)!);
        await tester.pump();
        await drag.moveTo(target);
        await tester.pump();
        final mid = rig.editor.fieldSelection(tester);
        expect(mid.end, inExclusiveRange(_linkStart + 2, _linkEnd - 2));

        await drag.cancel();
        await settleMobile(tester);

        expect(rig.editor.fieldSelection(tester), mid);
        _expectLink(tester, rig, hidden: false, when: 'after the cancel');
      },
      variant: _ios,
    );

    testWidgets(
      'a selection change while a finger rests on the field without a drag or long press reveals at once',
      (tester) async {
        final rig = await _pump(tester);
        await rig.focusAt(tester, _person.length);
        _expectLink(tester, rig, hidden: true, when: 'before');

        final rest = await tester.startGesture(_over(tester, rig, 'Last'));
        await tester.pump();
        await rig.caret(tester, _at(_person, 'starter'));

        _expectLink(tester, rig, hidden: false, when: 'with a finger resting');
        await rest.cancel();
        await tester.pump();
      },
      variant: _ios,
    );

    testWidgets(
      'a handle drag that ends off any token after crossing one thaws to the final selection',
      (tester) async {
        final rig = await _pump(tester);
        await _selectWord(tester, rig, 'beta');
        final (drag, handle) = await _grabEndHandle(tester, rig);
        final target = _handleTo(tester, rig, 'Sourdough');
        await drag.moveTo(target);
        await tester.pump();
        _expectLink(tester, rig, hidden: true, when: 'over the link');
        final back = _handleTo(tester, rig, 'gamma');
        await drag.moveTo(back);
        await tester.pump();
        await drag.up();
        await settleMobile(tester);

        final sel = rig.editor.fieldSelection(tester);
        expect(sel.end, lessThan(_person.indexOf('\n')), reason: 'line 0');
        _expectLink(tester, rig, hidden: true, when: 'after the lift');
        expect(rig.contentChanges, isEmpty);

        // The thaw is done: a caret placed in the link reveals it at once,
        // which a reveal still frozen at the drag start would not.
        await rig.caret(tester, _linkStart + 5);
        _expectLink(tester, rig, hidden: false, when: 'caret in the link');
      },
      variant: _ios,
    );

    testWidgets(
      'a long press that focuses the field keeps the link at the old caret hidden until the lift and the reveal then follows the focus',
      (tester) async {
        // The caret sits at the end of the text, touching the wikilink.
        final tail = _person.substring(0, _linkEnd);
        final rig = await pumpLivePreview(
          tester,
          person: tail,
          titles: const {wi261TopicNote: wi261TopicTitle},
        );
        await rig.focusAt(tester, tail.length);
        _expectLink(tester, rig, hidden: false, when: 'focused at the end');
        await rig.unfocus(tester);
        expect(rig.focused(tester), isFalse);
        _expectLink(tester, rig, hidden: true, when: 'unfocused');
        final before = rig.allBoxes(tester);
        rig.contentChanges.clear();

        final press = await tester.startGesture(_over(tester, rig, 'beta'));
        await tester.pump(const Duration(milliseconds: 700));
        expect(rig.focused(tester), isTrue, reason: 'the long press focused');
        _expectLink(tester, rig, hidden: true, when: 'focused, finger down');
        _expectSameBoxes(tester, rig, before, 'focused, finger down');

        await press.moveTo(_over(tester, rig, 'gamma'));
        await tester.pump();
        _expectLink(tester, rig, hidden: true, when: 'mid drag');
        _expectSameBoxes(tester, rig, before, 'mid drag');

        await press.up();
        await settleMobile(tester);
        expect(rig.focused(tester), isTrue);
        _expectLink(tester, rig, hidden: true, when: 'after the lift');

        // Thawed with the field's focus: a caret in the link reveals it.
        await rig.caret(tester, _linkStart + 5);
        _expectLink(tester, rig, hidden: false, when: 'caret in the link');
        expect(rig.text(tester), tail);
        expect(rig.contentChanges, isEmpty, reason: 'D17: freeze/thaw 0');
      },
      variant: _ios,
    );
  });
}
