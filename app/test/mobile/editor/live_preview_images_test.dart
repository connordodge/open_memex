// WI #306 (Spec #299 Reqs 8, 14, 15, 20; rulings D11, D13, D18): image
// lines in the live-preview editor.
//
// - AC4: an image line (png, jpg, jpeg, gif, webp) shows the read view's
//   image block (`ReadImage`) at the field's width with the aspect kept;
//   the line is as tall as the block (236 while loading, the picture's
//   height once loaded), and a picture load moves no caret.
// - AC5: a failed load shows "Couldn't load" and Retry; Retry loads again
//   without moving the caret or changing the text.
// - AC6: an unsent photo's line shows the picture from the local copy.
// - AC7: with the caret or a selection touching the line, the picture is
//   gone and the raw markdown shows in the body style; off the line it
//   comes back.
// - AC8: a tap on a picture puts the caret at the end of its line and
//   focuses the field, with no content change.
// - AC9: Key `mobile-editor-image-<line>` on the full-width block;
//   VoiceOver sees the read view's image node (a leaf).
// - AC12: a photo added with the caret at the end of the note lands as
//   its line plus a line break, the caret on the new empty line, and its
//   picture shows at once (D18).
// - AC13: on a long note of image and code blocks scrolled to its middle,
//   the block decorations laid out cover only lines within one screen
//   above and below the view (Req 20).
//
// The live-preview tests pump the real editor on Today through the
// live-preview rig (D11) with a recording image source behind the read
// view's `inlineImageSourceProvider`; the photo tests through the photos
// rig (B8's local-copy source). Invented note text and images only.
import 'dart:math' as math;

import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:open_memex_app/src/mobile/editor/mobile_editor.dart'
    show mobileEditorReadOnlyProvider;
import 'package:open_memex_app/src/mobile/read/read_image.dart'
    show mobileReadImageRetryKey;
import 'package:open_memex_app/src/state/mobile/note_actions_state.dart';
import 'package:open_memex_app/src/theme/colors.dart';
import 'package:open_memex_app/src/vault_access/attachments_access.dart';

import '../../support/font_fetch_hold.dart';
import '../../support/mobile_live_preview_rig.dart';
import '../../support/mobile_photos_rig.dart';
import '../../support/wi305_list_decorations.dart';
import '../../support/wi306_blocks.dart';

final _ios = TargetPlatformVariant.only(TargetPlatform.iOS);

/// The picture the loaded tests show: 80 x 40 (aspect 2:1).
final _picture = wi265Jpeg(width: 80, height: 40, shade: 9);

/// A note with image [name] on line 3 between plain lines.
String _note(String name) =>
    'Alpha words here\n'
    'Bravo words here\n'
    'Delta words here\n'
    '${wi306ImageLine(name)}\n'
    'Charlie words here\n';

/// The image line of [_note].
const _line = 3;

/// The pitch of [_note]'s plain lines.
double _pitch(WidgetTester tester, LivePreviewRig rig) =>
    wi306Pitch(tester, rig, 1);

/// Expects the image block of [line] to sit in its line at the field's
/// width, its line as tall as it; returns its global rect.
Rect _expectBlockInLine(
  WidgetTester tester,
  LivePreviewRig rig,
  int line, {
  required double pitch,
  required String what,
}) {
  final block = wi306Block(line);
  expect(block, findsOneWidget, reason: 'the image block of $what');
  final rect = tester.getRect(block);
  final field = wi306EditableRect(tester, rig);
  expect(rect.left, closeTo(field.left, 2), reason: '$what at the text left');
  expect(rect.width, closeTo(field.width, 4), reason: '$what field wide');
  expect(
    wi306LineHeight(tester, rig, line, pitch),
    closeTo(rect.height, wi306Eps),
    reason: 'the line of $what is as tall as its block',
  );
  final text = rig.text(tester);
  final above = wi305GlyphRect(tester, rig, wi306LineStart(text, line - 1));
  final below = wi305GlyphRect(tester, rig, wi306LineStart(text, line + 1));
  expect(
    rect.top,
    greaterThanOrEqualTo(above.bottom - wi306Eps),
    reason: '$what starts below the line above',
  );
  expect(
    rect.bottom,
    lessThanOrEqualTo(below.top + wi306Eps),
    reason: '$what ends above the line below',
  );
  return rect;
}

/// Expects the collapsed caret of the field at [offset].
void _expectCaret(WidgetTester tester, LivePreviewRig rig, int offset) {
  final s = rig.editor.fieldSelection(tester);
  expect(s.isCollapsed, isTrue, reason: 'a collapsed caret');
  expect(s.extentOffset, offset, reason: 'the caret offset');
}

/// The editor field's own controller (photos rig).
TextEditingController _photoController(WidgetTester tester, PhotoRig rig) =>
    tester
        .widget<EditableText>(
          find.descendant(
            of: rig.editor.field,
            matching: find.byType(EditableText),
          ),
        )
        .controller;

void main() {
  holdFontFetches();

  group('AC4 image blocks in place', () {
    testWidgets(
      'an image line of each image extension shows the loading image block at the field width with its line as tall as the block',
      (tester) async {
        final names = [
          'IMG_one.png',
          'IMG_two.jpg',
          'IMG_three.jpeg',
          'IMG_four.gif',
          'IMG_five.webp',
        ];
        final person = [
          'Top line words',
          'Second line words',
          'Third line words',
          for (final (i, n) in names.indexed) ...[
            wi306ImageLine(n),
            'Gap $i words',
          ],
          '',
        ].join('\n');
        final images = Wi306Images();
        final rig = await pumpLivePreview(
          tester,
          person: person,
          overrides: [images.override],
        );
        await rig.unfocus(tester);
        final pitch = _pitch(tester, rig);

        for (final (i, name) in names.indexed) {
          final line = 3 + 2 * i;
          final rect = _expectBlockInLine(
            tester,
            rig,
            line,
            pitch: pitch,
            what: name,
          );
          expect(
            rect.height,
            closeTo(wi306LoadingHeight, 0.5),
            reason: '$name loading is 236 high',
          );
          expect(images.loadsOf(name), 1, reason: '$name loads once');
        }
        expect(rig.text(tester), person);
        expect(rig.contentChanges, isEmpty);
      },
      variant: _ios,
    );

    testWidgets(
      'a loaded picture shows at the field width with its aspect kept and its line takes the picture height without moving the caret',
      (tester) async {
        const name = 'IMG_loaded.jpg';
        final person = _note(name);
        final images = Wi306Images();
        final rig = await pumpLivePreview(
          tester,
          person: person,
          overrides: [images.override],
        );
        await rig.focusAt(tester, 2);
        final pitch = _pitch(tester, rig);

        final loading = _expectBlockInLine(
          tester,
          rig,
          _line,
          pitch: pitch,
          what: 'the loading block',
        );
        expect(loading.height, closeTo(wi306LoadingHeight, 0.5));

        images.complete(name, AttachmentBytes(_picture));
        await tester.pump();
        await wi306Decode(tester, wi306Block(_line));

        final loaded = _expectBlockInLine(
          tester,
          rig,
          _line,
          pitch: pitch,
          what: 'the loaded picture',
        );
        expect(
          loaded.height,
          closeTo(loaded.width / 2, wi306Eps),
          reason: 'the 2:1 picture keeps its aspect at the field width',
        );
        expect(
          loaded.height,
          isNot(closeTo(wi306LoadingHeight, 2)),
          reason: 'the line took the picture height',
        );
        _expectCaret(tester, rig, 2);
        expect(rig.focused(tester), isTrue);
        expect(rig.text(tester), person);
        expect(rig.contentChanges, isEmpty);
      },
      variant: _ios,
    );
  });

  group('AC4 two image lines in a row', () {
    testWidgets(
      'two image lines in a row each show their own block with its line as tall as the block',
      (tester) async {
        const names = ['IMG_first.jpg', 'IMG_second.png'];
        final person = [
          'Alpha words here',
          'Bravo words here',
          'Delta words here',
          for (final n in names) wi306ImageLine(n),
          'Charlie words here',
          '',
        ].join('\n');
        final images = Wi306Images();
        final rig = await pumpLivePreview(
          tester,
          person: person,
          overrides: [images.override],
        );
        await rig.unfocus(tester);
        final text = rig.text(tester);
        final above = wi305GlyphRect(tester, rig, wi306LineStart(text, 2));
        final below = wi305GlyphRect(tester, rig, wi306LineStart(text, 5));

        final first = tester.getRect(wi306Block(3));
        final second = tester.getRect(wi306Block(4));
        expect(first.height, closeTo(wi306LoadingHeight, 0.5));
        expect(second.height, closeTo(wi306LoadingHeight, 0.5));
        expect(
          second.top,
          closeTo(first.bottom, wi306Eps),
          reason: 'the second block starts where the first ends',
        );
        expect(first.top, greaterThanOrEqualTo(above.bottom - wi306Eps));
        expect(second.bottom, lessThanOrEqualTo(below.top + wi306Eps));
        expect(
          below.top - above.bottom,
          closeTo(2 * wi306LoadingHeight, 2 * wi306Eps),
          reason: 'the two lines take exactly their blocks height',
        );
        expect(images.loadsOf(names[0]), 1);
        expect(images.loadsOf(names[1]), 1);
      },
      variant: _ios,
    );
  });

  group('AC4 image blocks at 200 percent text', () {
    testWidgets(
      'an image line at 200 percent text is as tall as its block while loading and once loaded',
      (tester) async {
        const name = 'IMG_scaled.jpg';
        final person = _note(name);
        final images = Wi306Images();
        final rig = await pumpLivePreview(
          tester,
          person: person,
          textScale: 2,
          overrides: [images.override],
        );
        await rig.focusAt(tester, 2);
        final pitch = _pitch(tester, rig);
        final plain = wi306Pitch(tester, rig, 1);
        expect(
          plain,
          greaterThan(30),
          reason: 'the body lines are scaled to 200 percent',
        );

        final loading = _expectBlockInLine(
          tester,
          rig,
          _line,
          pitch: pitch,
          what: 'the loading block at 200 percent',
        );
        expect(
          loading.height,
          closeTo(wi306LoadingHeight, 0.5),
          reason: 'the loading block is 236 high whatever the text scale',
        );

        images.complete(name, AttachmentBytes(_picture));
        await tester.pump();
        await wi306Decode(tester, wi306Block(_line));

        final loaded = _expectBlockInLine(
          tester,
          rig,
          _line,
          pitch: pitch,
          what: 'the loaded picture at 200 percent',
        );
        expect(
          loaded.height,
          closeTo(loaded.width / 2, wi306Eps),
          reason: 'the 2:1 picture keeps its aspect',
        );
        _expectCaret(tester, rig, 2);
        expect(rig.text(tester), person);
        expect(rig.contentChanges, isEmpty);
      },
      variant: _ios,
    );
  });

  group('AC4 pictures loading above the view', () {
    testWidgets(
      'scrolling up past unloaded pictures keeps the text in view where it is when they load',
      (tester) async {
        final buffer = StringBuffer();
        for (var i = 0; i < 40; i++) {
          buffer.writeln(wi306ImageLine('IMG_up_$i.jpg'));
          for (var k = 0; k < 4; k++) {
            buffer.writeln('Row $i $k words');
          }
        }
        final person = buffer.toString();
        final images = Wi306Images()..answer = (_) => AttachmentBytes(_picture);
        final rig = await pumpLivePreview(
          tester,
          person: person,
          overrides: [images.override],
        );
        await rig.unfocus(tester);
        final scrollable = tester.state<ScrollableState>(
          find.descendant(of: rig.field, matching: find.byType(Scrollable)),
        );
        final view = tester.getRect(rig.field);
        final text = rig.text(tester);

        // Lets every picture laid out decode and the heights apply.
        Future<void> settle() async {
          for (var i = 0; i < 60; i++) {
            await tester.runAsync(
              () => Future<void>.delayed(const Duration(milliseconds: 10)),
            );
            await tester.pump();
          }
          for (var i = 0; i < 4; i++) {
            await tester.pump();
          }
        }

        /// The first plain row fully inside the view whose picture starts
        /// above the view: its offset and top. Only pictures above it move
        /// it, and those are the ones the field has to absorb.
        (int, double)? marker() {
          for (var line = 0; line < 200; line++) {
            if (line % 5 == 0) continue;
            final at = wi306LineStart(text, line);
            final rect = wi305GlyphRect(tester, rig, at);
            final image = wi305GlyphRect(
              tester,
              rig,
              wi306LineStart(text, line - line % 5),
            );
            if (rect.top >= view.top + 4 &&
                rect.bottom <= view.bottom - 4 &&
                image.top < view.top) {
              return (at, rect.top);
            }
          }
          return null;
        }

        await settle();
        var corrected = 0.0;
        var checked = 0;
        for (var step = 0; step < 8; step++) {
          final target = math.max(0.0, scrollable.position.pixels - 330);
          scrollable.position.jumpTo(target);
          // One frame: the pictures now near are built, still at their
          // reserved height.
          await tester.pump();
          final found = marker();
          await settle();
          corrected += (scrollable.position.pixels - target).abs();
          if (found == null) continue;
          checked++;
          final (at, top) = found;
          expect(
            wi305GlyphRect(tester, rig, at).top,
            closeTo(top, wi306Eps),
            reason: 'the row in view stays put when pictures above it load',
          );
        }
        expect(checked, greaterThanOrEqualTo(4), reason: 'steps checked');
        expect(
          corrected,
          greaterThan(wi306Eps),
          reason: 'pictures above the view changed height and were absorbed',
        );
        expect(rig.text(tester), person);
        expect(rig.contentChanges, isEmpty);
      },
      variant: _ios,
    );

    testWidgets(
      'a fling up past unloaded pictures keeps the rows in view moving one way when they load',
      (tester) async {
        final buffer = StringBuffer();
        for (var i = 0; i < 40; i++) {
          buffer.writeln(wi306ImageLine('IMG_up_$i.jpg'));
          for (var k = 0; k < 4; k++) {
            buffer.writeln('Row $i $k words');
          }
        }
        final person = buffer.toString();
        final images = Wi306Images()..answer = (_) => AttachmentBytes(_picture);
        final rig = await pumpLivePreview(
          tester,
          person: person,
          overrides: [images.override],
        );
        await rig.unfocus(tester);
        final scrollable = tester.state<ScrollableState>(
          find.descendant(of: rig.field, matching: find.byType(Scrollable)),
        );
        final text = rig.text(tester);
        for (var i = 0; i < 60; i++) {
          await tester.runAsync(
            () => Future<void>.delayed(const Duration(milliseconds: 10)),
          );
          await tester.pump();
        }
        final start = scrollable.position.pixels;
        final view = tester.getRect(rig.field);

        // A ballistic scroll: its ticks set absolute positions, so a
        // correction applied outside layout would be overwritten.
        await tester.flingFrom(view.center, const Offset(0, 300), 3000);
        var previous = <int, double>{};
        var jumps = 0;
        var fell = 0;
        for (var frame = 0; frame < 120; frame++) {
          await tester.runAsync(
            () => Future<void>.delayed(const Duration(milliseconds: 5)),
          );
          await tester.pump(const Duration(milliseconds: 16));
          final now = <int, double>{};
          for (var line = 1; line < 200; line++) {
            if (line % 5 == 0) continue;
            final rect = wi305GlyphRect(
              tester,
              rig,
              wi306LineStart(text, line),
            );
            if (rect.top > view.top && rect.bottom < view.bottom) {
              now[line] = rect.top;
            }
          }
          for (final MapEntry(key: line, value: top) in now.entries) {
            final before = previous[line];
            if (before == null) continue;
            // The fling carries the text down: a row never moves up.
            if (top < before - 0.5) jumps++;
            if (top > before + 0.5) fell++;
          }
          previous = now;
        }
        expect(
          scrollable.position.pixels,
          lessThan(start - 100),
          reason: 'the fling scrolled up through unloaded pictures',
        );
        expect(fell, greaterThan(0), reason: 'rows were seen moving');
        expect(jumps, 0, reason: 'no row jumps up when pictures load');
        expect(rig.text(tester), person);
        expect(rig.contentChanges, isEmpty);
      },
      variant: _ios,
    );
  });

  group('AC5 a failed image and Retry', () {
    testWidgets(
      'an image that fails to load shows Couldnt load and Retry and a tap on Retry loads it again without moving the caret or changing the text',
      (tester) async {
        const name = 'IMG_failed.jpg';
        final person = _note(name);
        final images = Wi306Images();
        var fail = true;
        images.answer = (_) => fail ? wi306Failed : AttachmentBytes(_picture);
        final rig = await pumpLivePreview(
          tester,
          person: person,
          overrides: [images.override],
        );
        await rig.attachKeyboard(tester);
        await rig.focusAt(tester, 2);
        final pitch = _pitch(tester, rig);

        final block = wi306Block(_line);
        expect(block, findsOneWidget);
        expect(
          find.descendant(of: block, matching: find.text("Couldn't load")),
          findsOneWidget,
        );
        final retry = find.descendant(
          of: block,
          matching: find.byKey(mobileReadImageRetryKey),
        );
        expect(retry, findsOneWidget);
        _expectBlockInLine(
          tester,
          rig,
          _line,
          pitch: pitch,
          what: 'the failed block',
        );
        expect(images.loadsOf(name), 1);

        fail = false;
        expect(
          wi306Hits(tester, retry, tester.getCenter(retry)),
          isTrue,
          reason: 'Retry takes the press',
        );
        await tester.tap(retry);
        await tester.pump();
        await tester.pump();

        expect(images.loadsOf(name), 2, reason: 'Retry loaded once more');
        await wi306Decode(tester, wi306Block(_line));
        expect(find.text("Couldn't load"), findsNothing);
        _expectBlockInLine(
          tester,
          rig,
          _line,
          pitch: pitch,
          what: 'the picture after Retry',
        );
        _expectCaret(tester, rig, 2);
        expect(rig.focused(tester), isTrue);
        expect(rig.text(tester), person);
        expect(rig.contentChanges, isEmpty);
      },
      variant: _ios,
    );
  });

  group('AC7 the caret on an image line reveals its markdown', () {
    testWidgets(
      'with the caret or a selection touching an image line the picture gives way to its raw markdown in the body style and comes back when the caret leaves',
      (tester) async {
        const name = 'IMG_reveal.jpg';
        final person = _note(name);
        final images = Wi306Images();
        final rig = await pumpLivePreview(
          tester,
          person: person,
          overrides: [images.override],
        );
        await rig.focusAt(tester, 2);
        final pitch = _pitch(tester, rig);
        _expectBlockInLine(tester, rig, _line, pitch: pitch, what: 'shown');

        final start = wi306LineStart(person, _line);
        final end = wi306LineEnd(person, _line);
        final delta = wi306LineStart(person, 2);
        final charlie = wi306LineStart(person, 4);
        final body = rig.drawnStyleAt(tester, wi306LineStart(person, 1));
        final unit = rig.widthOf(tester, 0, 1);

        for (final (where, selection) in [
          ('a caret at the line start', TextSelection.collapsed(offset: start)),
          ('a caret at the line end', TextSelection.collapsed(offset: end)),
          (
            'a caret inside the line',
            TextSelection.collapsed(offset: start + 5),
          ),
          (
            'a selection ending at the line start',
            TextSelection(baseOffset: delta + 2, extentOffset: start),
          ),
          (
            'a selection starting at the line end',
            TextSelection(baseOffset: end, extentOffset: charlie + 2),
          ),
        ]) {
          await rig.select(tester, selection);
          await tester.pump();
          expect(
            wi306Block(_line),
            findsNothing,
            reason: 'the picture is gone with $where',
          );
          expect(
            rig.widthOf(tester, start, end),
            greaterThan(unit * (end - start) * 0.9),
            reason: 'the raw markdown is drawn at full width with $where',
          );
          for (var i = start; i < end; i++) {
            final s = rig.drawnStyleAt(tester, i);
            expect(s.color, body.color, reason: 'body colour at $i, $where');
            expect(s.fontSize, body.fontSize, reason: 'body size at $i');
            expect(s.fontFamily, body.fontFamily, reason: 'body font at $i');
            expect(s.fontWeight, body.fontWeight, reason: 'body weight at $i');
            expect(s.decoration, body.decoration, reason: 'no underline at $i');
          }
          // The reserved height went with the picture.
          final boxes = rig.boxes(tester, start, end);
          expect(boxes, isNotEmpty);
          final lastBottom = boxes.map((b) => b.bottom).reduce(math.max);
          final below = rig.boxes(tester, charlie, charlie + 1).first;
          expect(
            below.top - lastBottom,
            lessThan(pitch),
            reason: 'no picture height is reserved with $where',
          );
        }

        // Off the line, the picture comes back.
        await rig.caret(tester, charlie + 2);
        _expectBlockInLine(tester, rig, _line, pitch: pitch, what: 'back');

        // Without focus nothing reveals, wherever the caret is.
        await rig.caret(tester, start + 5);
        expect(wi306Block(_line), findsNothing);
        await rig.unfocus(tester);
        _expectBlockInLine(tester, rig, _line, pitch: pitch, what: 'unfocused');

        expect(rig.text(tester), person);
        expect(rig.contentChanges, isEmpty);
      },
      variant: _ios,
    );
  });

  group('AC8 a tap on a picture', () {
    testWidgets('a tap on a picture does nothing while the note is read only', (
      tester,
    ) async {
      const name = 'IMG_readonly.jpg';
      final person = _note(name);
      final images = Wi306Images()..answer = (_) => AttachmentBytes(_picture);
      final rig = await pumpLivePreview(
        tester,
        person: person,
        overrides: [images.override],
      );
      await rig.focusAt(tester, 2);
      await wi306Decode(tester, wi306Block(_line));
      rig.editor.read(mobileDeletedNotesProvider.notifier).state = {
        wi261TodayNote,
      };
      await settleMobile(tester);
      expect(
        rig.editor.read(mobileEditorReadOnlyProvider(wi261TodayNote)),
        isTrue,
      );
      final before = rig.editor.fieldSelection(tester);
      rig.contentChanges.clear();

      await tester.tap(wi306Block(_line));
      await tester.pump();
      await tester.pump();

      expect(
        rig.editor.fieldSelection(tester),
        before,
        reason: 'the caret stays where it was',
      );
      expect(rig.text(tester), person);
      expect(rig.contentChanges, isEmpty);
    }, variant: _ios);

    testWidgets(
      'a tap on a picture puts the caret at the end of its line and focuses the field with no content change',
      (tester) async {
        const name = 'IMG_tap.jpg';
        final person = _note(name);
        final images = Wi306Images()..answer = (_) => AttachmentBytes(_picture);
        final rig = await pumpLivePreview(
          tester,
          person: person,
          overrides: [images.override],
        );
        await rig.unfocus(tester);
        await wi306Decode(tester, wi306Block(_line));
        expect(rig.focused(tester), isFalse);

        final block = wi306Block(_line);
        await tester.tap(block);
        await tester.pump();
        await tester.pump();

        expect(rig.focused(tester), isTrue, reason: 'the field has focus');
        _expectCaret(tester, rig, wi306LineEnd(person, _line));
        expect(
          wi306Block(_line),
          findsNothing,
          reason: 'the caret on the line reveals it',
        );
        expect(rig.text(tester), person);
        expect(rig.contentChanges, isEmpty);
      },
      variant: _ios,
    );

    testWidgets(
      'a tap near either edge of a picture puts the caret at the end of its line',
      (tester) async {
        const name = 'IMG_edges.jpg';
        final person = _note(name);
        final images = Wi306Images()..answer = (_) => AttachmentBytes(_picture);
        final rig = await pumpLivePreview(
          tester,
          person: person,
          overrides: [images.override],
        );
        await rig.focusAt(tester, 2);
        await wi306Decode(tester, wi306Block(_line));
        final end = wi306LineEnd(person, _line);

        final rect = tester.getRect(wi306Block(_line));
        for (final point in [
          rect.topLeft + const Offset(3, 3),
          rect.bottomRight - const Offset(3, 3),
          Offset(rect.right - 3, rect.top + 3),
          Offset(rect.left + 3, rect.bottom - 3),
        ]) {
          await rig.caret(tester, 2);
          expect(wi306Block(_line), findsOneWidget);
          await tester.tapAt(point);
          await tester.pump();
          await tester.pump();
          _expectCaret(tester, rig, end);
        }
        expect(rig.text(tester), person);
        expect(rig.contentChanges, isEmpty);
      },
      variant: _ios,
    );
  });

  group('AC9 the image block Key and VoiceOver node', () {
    testWidgets(
      'the image block has its line Key at the field width and VoiceOver sees the read view image node',
      (tester) async {
        final handle = tester.ensureSemantics();
        const name = 'IMG_voice.jpg';
        final person = _note(name);
        final images = Wi306Images()..answer = (_) => AttachmentBytes(_picture);
        final rig = await pumpLivePreview(
          tester,
          person: person,
          overrides: [images.override],
        );
        await rig.unfocus(tester);
        await wi306Decode(tester, wi306Block(_line));

        final block = wi306Block(_line);
        expect(block, findsOneWidget);
        expect(
          tester.getSize(block).width,
          closeTo(wi306EditableRect(tester, rig).width, 4),
          reason: 'the Key is on the full-width block',
        );
        final node = find.descendant(
          of: block,
          matching: find.bySemanticsLabel(RegExp('^${RegExp.escape(name)}\$')),
        );
        expect(node, findsOneWidget, reason: 'the image node is in the block');
        final semantics = tester.getSemantics(node);
        expect(semantics, isSemantics(label: name, isImage: true));
        expect(semantics.childrenCount, 0, reason: 'a leaf node');
        handle.dispose();
      },
      variant: _ios,
    );
  });

  group('AC6 unsent photos', () {
    testWidgets(
      'an unsent photo image line shows the picture from the local copy with its Waiting mark and no server read',
      (tester) async {
        final rig = await pumpPhotoEditor(tester, offline: true);
        await rig.editor.type(tester, 'Starter at 9am:\nBake at noon\n');
        _photoController(tester, rig).selection = const TextSelection.collapsed(
          offset: 3,
        );
        await tester.pump();

        await rig.addPhotos(tester, [_picture]);
        final photo = rig.queuedPhotos.single;
        final bytes = await rig.bytesOf(tester, photo);
        expect(bytes, isNotNull, reason: 'the local copy is on disk');
        final text = rig.editor.fieldText(tester);
        final line = rig.markdownOf(photo.name, bytes!);
        expect(text.split('\n')[2], line, reason: 'the image line is line 2');

        // The caret off the image line.
        _photoController(tester, rig).selection = const TextSelection.collapsed(
          offset: 0,
        );
        await tester.pump();
        final image = find.descendant(
          of: wi306Block(2),
          matching: find.byType(Image),
        );
        await rig.settleUntil(tester, () => image.evaluate().isNotEmpty);

        expect(wi306Block(2), findsOneWidget, reason: 'the image block');
        expect(image, findsOneWidget, reason: 'the picture is shown');
        final shown = tester.widget<Image>(image).image;
        expect(shown, isA<MemoryImage>());
        expect((shown as MemoryImage).bytes, bytes, reason: 'the local copy');
        expect(
          find.descendant(of: wi306Block(2), matching: find.text(wi265Waiting)),
          findsOneWidget,
          reason: 'the Waiting mark',
        );
        expect(
          find.descendant(
            of: wi306Block(2),
            matching: find.text("Couldn't load"),
          ),
          findsNothing,
        );
        expect(rig.attachmentReads, isEmpty, reason: 'no server read');
      },
      variant: _ios,
    );
  });

  group('AC12 a photo at the end of the note', () {
    testWidgets(
      'a photo added with the caret at the end of the note goes on its own line followed by a line break with the caret on the new empty line and its picture shows at once',
      (tester) async {
        final rig = await pumpPhotoEditor(tester, offline: true);
        await rig.editor.type(tester, 'Starter at 9am:');
        expect(
          rig.editor.fieldSelection(tester).extentOffset,
          'Starter at 9am:'.length,
          reason: 'the caret at the end of the note',
        );

        await rig.addPhotos(tester, [_picture]);
        final photo = rig.queuedPhotos.single;
        final bytes = await rig.bytesOf(tester, photo);
        final line = rig.markdownOf(photo.name, bytes!);
        final text = 'Starter at 9am:\n\n$line\n';

        expect(rig.editor.fieldText(tester), text);
        final s = rig.editor.fieldSelection(tester);
        expect(s.isCollapsed, isTrue);
        expect(s.extentOffset, text.length, reason: 'on the new empty line');
        expect(
          wi306Block(2),
          findsOneWidget,
          reason: 'the picture shows at once',
        );
      },
      variant: _ios,
    );
  });

  group('AC13 block decorations only near the view', () {
    testWidgets(
      'with a long note of images and code blocks scrolled to its middle the block decorations laid out cover only lines within one screen of the view',
      (tester) async {
        final buffer = StringBuffer();
        for (var i = 0; i < 120; i++) {
          buffer
            ..writeln('Para $i words')
            ..writeln(wi306ImageLine('IMG_$i.jpg'))
            ..writeln('After $i words')
            ..writeln('```')
            ..writeln('code line $i')
            ..writeln('```');
        }
        final person = buffer.toString();
        final images = Wi306Images();
        final rig = await pumpLivePreview(
          tester,
          person: person,
          overrides: [images.override],
        );
        await rig.unfocus(tester);
        final scrollable = tester.state<ScrollableState>(
          find.descendant(of: rig.field, matching: find.byType(Scrollable)),
        );
        final screen =
            tester.view.physicalSize.height / tester.view.devicePixelRatio;
        final max = scrollable.position.maxScrollExtent;
        expect(
          max,
          greaterThan(120 * wi306LoadingHeight * 0.9),
          reason: 'every image line reserves its block height',
        );

        scrollable.position.jumpTo(max / 2);
        await tester.pump();
        await tester.pump();
        await tester.pump();

        final view = tester.getRect(rig.field);
        final editable = wi306EditableRect(tester, rig);
        final bandTop = view.top - screen - wi306Eps;
        final bandBottom = view.bottom + screen + wi306Eps;
        bool inBand(Rect r) => r.bottom >= bandTop && r.top <= bandBottom;
        // At most one block per image line in the band (each line is at
        // least the block's 236 high), plus the two it cuts.
        final most = ((bandBottom - bandTop) / wi306LoadingHeight).ceil() + 2;

        final blocks = wi305Rects(tester, wi306AnyBlock());
        expect(
          blocks.where((r) => r.overlaps(view)),
          isNotEmpty,
          reason: 'image blocks in view',
        );
        for (final r in blocks) {
          expect(inBand(r), isTrue, reason: 'an image block laid out at $r');
        }
        expect(blocks.length, lessThanOrEqualTo(most));
        expect(
          images.calls.length,
          lessThanOrEqualTo(most * 2),
          reason:
              'only the images near the top and the middle were ever loaded',
        );

        final boxes = [
          for (final op in wi306Paint(tester))
            if (!op.stroke &&
                !op.isParagraph &&
                op.colored(OmColors.surface3) &&
                op.rect.width >= editable.width * 0.8)
              op.rect,
        ];
        expect(
          boxes.where((r) => r.overlaps(view)),
          isNotEmpty,
          reason: 'code boxes in view',
        );
        for (final r in boxes) {
          expect(inBand(r), isTrue, reason: 'a code box drawn at $r');
        }
        expect(boxes.length, lessThanOrEqualTo(most));
        expect(rig.contentChanges, isEmpty);
      },
      variant: _ios,
    );
  });
}
