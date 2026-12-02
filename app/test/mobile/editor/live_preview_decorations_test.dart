// WI #305 (Spec #299 Reqs 20, 21; ledger L8; rulings D11, D16): the
// decoration layer over the live-preview field lays out its decorations
// only for the lines in view plus one screen height above and below, and
// follows the field's scroll offset.
//
// Pumped on #120's bullets long note (`longNote(n2Bullets120k)`, ~3k lines)
// through the live-preview rig (D11). "Laid out" means present in the
// widget tree under the layer (offstage included); a glyph's line is read
// from the pumped field's own boxes. The screen height is the view's
// logical height.
//
// Invented note text only.
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:open_memex_app/src/mobile/editor/list_markers.dart';
import 'package:open_memex_app/src/mobile/markdown/markdown_styles.dart';

import '../../support/font_fetch_hold.dart';
import '../../support/long_note_fixtures.dart';
import '../../support/mobile_live_preview_rig.dart';
import '../../support/wi305_list_decorations.dart';

final _ios = TargetPlatformVariant.only(TargetPlatform.iOS);

/// The index of the first of [markers] whose text start box ends at or
/// below global [y] (binary search; boxes go down the field in line order).
int _firstBelow(
  WidgetTester tester,
  LivePreviewRig rig,
  List<ListMarker> markers,
  double y,
) {
  var lo = 0;
  var hi = markers.length;
  while (lo < hi) {
    final mid = (lo + hi) >> 1;
    if (wi305GlyphRect(tester, rig, markers[mid].textStart).bottom < y) {
      lo = mid + 1;
    } else {
      hi = mid;
    }
  }
  return lo;
}

void main() {
  holdFontFetches();

  group('AC14 decorations only for lines near the view', () {
    testWidgets(
      'with the long bullets note scrolled to its top middle and end the decorations laid out cover only lines within one screen height of the view',
      (tester) async {
        final note = longNote(LongNoteKind.n2Bullets120k);
        final markers = listMarkers(note.text);
        expect(markers.length, greaterThan(2500), reason: 'a bullets note');
        final rig = await pumpLivePreview(tester, person: note.text);
        await rig.unfocus(tester);
        final scrollable = tester.state<ScrollableState>(
          find.descendant(of: rig.field, matching: find.byType(Scrollable)),
        );
        final screen =
            tester.view.physicalSize.height / tester.view.devicePixelRatio;
        final max = scrollable.position.maxScrollExtent;
        expect(max, greaterThan(screen * 10), reason: 'a long field');

        for (final (where, offset) in [
          ('top', 0.0),
          ('middle', max / 2),
          ('end', max),
        ]) {
          scrollable.position.jumpTo(offset);
          await tester.pump();
          await tester.pump();
          final view = tester.getRect(rig.field);
          final pitch = wi305GlyphRect(
            tester,
            rig,
            markers[1].textStart,
          ).height;

          // Every item whose first line is fully in view has its bullet
          // drawn on that line.
          final glyphs = wi305Rects(
            tester,
            wi305Glyphs(MobileMarkdownStyles.bulletGlyph),
          );
          final firstIn = _firstBelow(tester, rig, markers, view.top + pitch);
          var shown = 0;
          for (var i = firstIn; i < markers.length; i++) {
            final line = wi305GlyphRect(tester, rig, markers[i].textStart);
            if (line.bottom > view.bottom) break;
            if (line.top < view.top) continue;
            wi305OnLine(glyphs, line, 'bullet of item $i at the $where');
            shown++;
          }
          expect(shown, greaterThan(5), reason: 'items in view at the $where');

          // Nothing is laid out farther than one screen above or below.
          final bandTop = view.top - screen - pitch;
          final bandBottom = view.bottom + screen + pitch;
          for (final g in glyphs) {
            expect(
              g.center.dy,
              inInclusiveRange(bandTop, bandBottom),
              reason:
                  'a bullet laid out at ${g.center.dy} at the $where '
                  '(view ${view.top}-${view.bottom}, screen $screen)',
            );
          }
          final inBand =
              _firstBelow(tester, rig, markers, bandBottom) -
              _firstBelow(tester, rig, markers, bandTop);
          expect(
            glyphs.length,
            lessThanOrEqualTo(inBand + 2),
            reason:
                'at most one bullet per item within one screen at the '
                '$where',
          );
          expect(
            wi305AnyGlyph().evaluate().length,
            lessThanOrEqualTo(inBand + 2),
            reason: 'no other glyph is laid out for far lines at the $where',
          );
        }
      },
      variant: _ios,
    );
  });
}
