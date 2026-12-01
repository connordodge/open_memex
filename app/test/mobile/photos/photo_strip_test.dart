// WI #265 (B8) AC7, AC8 (Spec #248 Req 52a, L24; pack 265 "Photo strip",
// pack 255 per-photo states, A4.4 pill): while a photo is queued,
// `PhotoStrip(vault:, noteId:)` above the accessory bar shows its
// thumbnail (from the local bytes, no server request) marked "Waiting for
// nas"; after the upload succeeds the mark clears; only the open note's
// photos show. With unsent text and queued photos the pill under the title
// reads "Not saved to nas yet · 1 photo" (" · 2 photos" for two).
//
// Mobile app through mobile_pump (iOS variant), Today open in B4's editor,
// a recording picker, an in-memory durable store, FakeVaultServer (the
// attachment routes served), FakeClock 2026-11-30 09:00, FakeAppLifecycle.
// Invented images only.
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:open_memex_app/src/mobile/editor/accessory_bar.dart';
import 'package:open_memex_app/src/mobile/editor/mobile_editor.dart';
import 'package:open_memex_app/src/mobile/photos/photo_strip.dart';
import 'package:open_memex_app/src/state/mobile/mobile_selection.dart';
import 'package:open_memex_app/src/state/mobile/photo_picker.dart';
import 'package:open_memex_app/src/state/pending_saves.dart';
import 'package:open_memex_app/src/theme/colors.dart';

import '../../support/font_fetch_hold.dart';
import '../../support/mobile_editor_rig.dart';
import '../../support/mobile_photos_rig.dart';
import '../../support/mobile_pump.dart';
import '../../support/mobile_shell_rig.dart' show shown, textStyleOf;

final _ios = TargetPlatformVariant.only(TargetPlatform.iOS);

/// The strip item of [name], checked to be shown once.
Finder _item(String name) {
  final item = find.byKey(wi265ItemKey(name));
  expect(item, findsOneWidget, reason: 'the strip shows $name');
  return item;
}

/// [text] inside the strip item of [name].
Finder _inItem(String name, String text) => find.descendant(
  of: find.byKey(wi265ItemKey(name)),
  matching: find.text(text),
);

/// The app goes to the background and comes back (a resume re-probes the
/// server and runs a retry pass, D15).
Future<void> _pauseAndResume(WidgetTester tester, PhotoRig rig) async {
  rig.editor.mobile.lifecycle.pause();
  await settleMobile(tester);
  rig.editor.mobile.lifecycle.resume();
  await settleMobile(tester);
}

/// The text of the save pill, checked to be shown.
String _pill(WidgetTester tester) {
  final pill = find.byKey(mobileSavePillKey);
  expect(pill, findsOneWidget, reason: 'the save pill is shown');
  return textUnder(tester, pill);
}

void main() {
  holdFontFetches();

  group('AC7 photo strip', () {
    testWidgets(
      'a queued photo shows in the strip above the accessory bar marked Waiting for nas',
      (tester) async {
        final rig = await pumpPhotoEditor(tester, offline: true);

        await rig.addPhotos(tester, [
          wi265Jpeg(shade: 1),
        ], source: PhotoSource.camera);

        final photo = rig.queuedPhotos.single;
        expect(photo.name, wi265Name1);
        final item = _item(wi265Name1);
        expect(shown(item), findsOneWidget);
        expect(_inItem(wi265Name1, wi265Name1), findsOneWidget);
        expect(_inItem(wi265Name1, wi265Waiting), findsOneWidget);
        expect(
          find.descendant(
            of: find.byKey(wi265MarkKey(wi265Name1)),
            matching: find.text(wi265Waiting),
            matchRoot: true,
          ),
          findsOneWidget,
        );

        // The thumbnail is the queued bytes, decoded in Dart (D6).
        final thumb = find.descendant(of: item, matching: find.byType(Image));
        expect(thumb, findsOneWidget);
        final image = tester.widget<Image>(thumb).image;
        expect(image, isA<MemoryImage>());
        expect((image as MemoryImage).bytes, await rig.bytesOf(tester, photo));
        expect(rig.attachmentReads, isEmpty, reason: 'no server request');

        // Docked on the accessory bar.
        final strip = tester.getRect(find.byType(PhotoStrip));
        final bar = tester.getRect(find.byType(AccessoryBar));
        expect(strip.bottom, closeTo(bar.top, 1.5));
        expect(strip.height, closeTo(72, 0.5));
        expect(strip.width, closeTo(390, 0.5));
      },
      variant: _ios,
    );

    testWidgets(
      'after the upload succeeds the mark clears and the photo stays in the strip',
      (tester) async {
        final rig = await pumpPhotoEditor(tester, offline: true);
        await rig.addPhotos(tester, [wi265Jpeg(shade: 2)]);
        expect(_inItem(wi265Name1, wi265Waiting), findsOneWidget);

        rig.server.failure = null;
        await _pauseAndResume(tester, rig);
        await rig.settleUntil(tester, () => rig.queuedPhotos.isEmpty);

        expect(rig.queuedPhotos, isEmpty, reason: 'uploaded');
        expect(
          rig.uploads.where((r) => r.url.queryParameters['name'] == wi265Name1),
          isNotEmpty,
        );
        _item(wi265Name1);
        expect(find.text(wi265Waiting), findsNothing);
        expect(find.byKey(wi265MarkKey(wi265Name1)), findsNothing);
      },
      variant: _ios,
    );

    testWidgets(
      'a photo whose upload is held shows Couldnt upload in the strip',
      (tester) async {
        final rig = await pumpPhotoEditor(tester);
        // An older server with no attachment routes: the upload is held.
        rig.server.attachmentRoutesMissing = true;

        await rig.addPhotos(tester, [wi265Jpeg(shade: 3)]);
        await rig.settleUntil(
          tester,
          () => find.text(wi265Held).evaluate().isNotEmpty,
        );

        expect(rig.queuedPhotos, hasLength(1), reason: 'kept, never dropped');
        expect(_inItem(wi265Name1, wi265Held), findsOneWidget);
        expect(_inItem(wi265Name1, wi265Waiting), findsNothing);
        final style = textStyleOf(tester, _inItem(wi265Name1, wi265Held));
        expect(style.color, OmColors.danger);
      },
      variant: _ios,
    );

    testWidgets('only the open note photos show in the strip', (tester) async {
      final rig = await pumpPhotoEditor(tester);
      // The upload stays in flight: the photo stays queued throughout.
      rig.server.holdAttachmentUploads = true;
      await rig.addPhotos(tester, [wi265Jpeg(shade: 4)]);
      expect(shown(_item(wi265Name1)), findsOneWidget);

      // The topic note's editor: Today's photo is not its photo.
      await rig.editor.editTopic(tester);
      await rig.settleUntil(tester);
      expect(rig.editor.field, findsOneWidget, reason: 'the topic editor');
      expect(shown(find.byKey(wi265ItemKey(wi265Name1))), findsNothing);
      expect(shown(find.text(wi265Waiting)), findsNothing);
      expect(rig.queuedPhotos, hasLength(1));

      // Back on Today the photo shows again.
      await rig.editor.selection.selectTab(MobileTab.today);
      await rig.settleUntil(tester);
      expect(shown(find.byKey(wi265ItemKey(wi265Name1))), findsOneWidget);
    }, variant: _ios);

    testWidgets('the strip is hidden when the note has no photos', (
      tester,
    ) async {
      await pumpPhotoEditor(tester);

      final strips = find.byType(PhotoStrip);
      for (final e in strips.evaluate()) {
        expect(tester.getSize(find.byWidget(e.widget)).height, 0);
      }
      expect(find.text(wi265Waiting), findsNothing);
    }, variant: _ios);

    testWidgets(
      'a strip item is 208 by 56 with a 56 thumbnail its name and the waiting mark in warn',
      (tester) async {
        final rig = await pumpPhotoEditor(tester, offline: true);
        await rig.addPhotos(tester, [wi265Jpeg(shade: 5, width: 120)]);

        final item = _item(wi265Name1);
        final rect = tester.getRect(item);
        expect(rect.width, closeTo(208, 0.5));
        expect(rect.height, closeTo(56, 0.5));
        final thumb = find.descendant(of: item, matching: find.byType(Image));
        final thumbRect = tester.getRect(thumb);
        expect(thumbRect.width, closeTo(56, 0.5));
        expect(thumbRect.height, closeTo(56, 0.5));
        expect(thumbRect.left, closeTo(rect.left, 0.5));
        expect(tester.widget<Image>(thumb).fit, BoxFit.cover);
        final strip = tester.getRect(find.byType(PhotoStrip));
        expect(rect.left, closeTo(strip.left + 20, 0.5), reason: 'pad 20');

        final name = textStyleOf(tester, _inItem(wi265Name1, wi265Name1));
        expect(name.fontSize, 12);
        expect(name.color, OmColors.fg1);
        final mark = textStyleOf(tester, _inItem(wi265Name1, wi265Waiting));
        expect(mark.fontSize, 12);
        expect(mark.fontWeight, FontWeight.w500);
        expect(mark.color, OmColors.warn);
      },
      variant: _ios,
    );

    testWidgets('a strip item reads its name and Waiting for nas', (
      tester,
    ) async {
      final handle = tester.ensureSemantics();
      final rig = await pumpPhotoEditor(tester, offline: true);
      await rig.addPhotos(tester, [wi265Jpeg(shade: 6)]);

      final node = tester.getSemantics(_item(wi265Name1));
      expect(node.label, '$wi265Name1, $wi265Waiting');
      handle.dispose();
    }, variant: _ios);
  });

  group('AC8 pill suffix', () {
    testWidgets(
      'with unsent text and one queued photo the pill reads Not saved to nas yet with 1 photo',
      (tester) async {
        final rig = await pumpPhotoEditor(tester, offline: true);
        await rig.addPhotos(tester, [
          wi265Jpeg(shade: 1),
        ], source: PhotoSource.camera);
        await rig.editor.advance(tester, const Duration(milliseconds: 600));

        expect(rig.read(pendingSaveQueueProvider), isNotEmpty);
        expect(_pill(tester), 'Not saved to nas yet · 1 photo');
        expect(
          rig.read(mobileSavePillSuffixProvider(wi261TodayNote)),
          ' · 1 photo',
        );
      },
      variant: _ios,
    );

    testWidgets('two queued photos read 2 photos in the pill', (tester) async {
      final rig = await pumpPhotoEditor(tester, offline: true);
      await rig.addPhotos(tester, [wi265Jpeg(shade: 1), wi265Jpeg(shade: 2)]);
      await rig.editor.advance(tester, const Duration(milliseconds: 600));

      expect(_pill(tester), 'Not saved to nas yet · 2 photos');
      expect(
        rig.read(mobileSavePillSuffixProvider(wi261TodayNote)),
        ' · 2 photos',
      );
    }, variant: _ios);

    testWidgets(
      'the pill suffix counts only the open note photos and none once uploaded',
      (tester) async {
        final rig = await pumpPhotoEditor(tester, offline: true);
        expect(rig.read(mobileSavePillSuffixProvider(wi261TodayNote)), '');
        await rig.addPhotos(tester, [wi265Jpeg(shade: 3)]);

        expect(
          rig.read(mobileSavePillSuffixProvider(wi261TodayNote)),
          ' · 1 photo',
        );
        expect(rig.read(mobileSavePillSuffixProvider(wi261TopicNote)), '');

        rig.server.failure = null;
        await _pauseAndResume(tester, rig);
        await rig.settleUntil(tester, () => rig.queuedPhotos.isEmpty);
        expect(rig.queuedPhotos, isEmpty);
        expect(rig.read(mobileSavePillSuffixProvider(wi261TodayNote)), '');
      },
      variant: _ios,
    );
  });
}
