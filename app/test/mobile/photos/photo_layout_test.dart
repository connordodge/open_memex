// WI #265 (B8) AC1, AC7, AC8 contracts (pack 265 "A1.2 Add photos at the
// caret", "Photo strip", pack 255 per-photo states, A4.4 pill): the sheet
// is at most 480 wide and centred on an iPad, its bottom follows the safe
// area or the keyboard, its rows read as buttons and wrap at large text;
// a strip item wraps its name to two lines at large text, shows the held
// mark with the alert icon, and the pill counts held photos too.
//
// Mobile app through mobile_pump (iOS variant), Today open in B4's editor,
// a recording picker, an in-memory durable store, FakeClock 2026-11-30
// 09:00. Invented images only.
import 'dart:typed_data';

import 'package:flutter/semantics.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:lucide_icons_flutter/lucide_icons.dart';
import 'package:material_ui/material_ui.dart';
import 'package:open_memex_app/src/mobile/editor/mobile_editor.dart';
import 'package:open_memex_app/src/mobile/photos/photo_strip.dart';
import 'package:open_memex_app/src/state/mobile/photo_picker.dart';
import 'package:open_memex_app/src/state/mobile/unsent_store.dart';
import 'package:open_memex_app/src/state/vault_ref.dart';
import 'package:open_memex_app/src/theme/colors.dart';

import '../../support/font_fetch_hold.dart';
import '../../support/mobile_editor_rig.dart';
import '../../support/mobile_photos_rig.dart';
import '../../support/mobile_pump.dart';
import '../../support/mobile_shell_rig.dart' show shown;

final _ios = TargetPlatformVariant.only(TargetPlatform.iOS);

/// A durable store that cannot take a photo while [failing].
class _Wi265FailingStore extends InMemoryUnsentStore {
  bool failing = true;

  @override
  Future<UnsentPhoto> addPhoto({
    required HostedVaultRef vault,
    required String name,
    required String sha256,
    required Uint8List bytes,
  }) {
    if (failing) throw StateError('disk full');
    return super.addPhoto(
      vault: vault,
      name: name,
      sha256: sha256,
      bytes: bytes,
    );
  }
}

/// The editor field's own controller.
TextEditingController _fieldController(WidgetTester tester, PhotoRig rig) =>
    tester
        .widget<EditableText>(
          find.descendant(
            of: rig.editor.field,
            matching: find.byType(EditableText),
          ),
        )
        .controller;

/// Opens the A1.2 sheet through the add photo slot (the accessory bar's
/// button is not what these tests are about).
Future<void> _openSheet(WidgetTester tester, PhotoRig rig) async {
  final addPhoto = rig.read(mobileAddPhotoProvider);
  expect(addPhoto, isNotNull, reason: 'B8 fills the add photo slot');
  addPhoto!(wi261TodayNote, _fieldController(tester, rig));
  await rig.settleUntil(
    tester,
    () => find.byKey(wi265SheetKey).evaluate().isNotEmpty,
  );
  expect(find.byKey(wi265SheetKey), findsOneWidget);
}

/// [text] inside the strip item of [name].
Finder _inItem(String name, String text) => find.descendant(
  of: find.byKey(wi265ItemKey(name)),
  matching: find.text(text),
);

void main() {
  holdFontFetches();

  group('AC1 sheet layout contracts', () {
    testWidgets('on an iPad the sheet is 480 wide and centred', (tester) async {
      final rig = await pumpPhotoEditor(
        tester,
        size: MobileSize.iPad,
        keyboardUp: false,
      );

      await _openSheet(tester, rig);

      final sheet = tester.getRect(find.byKey(wi265SheetKey));
      expect(sheet.width, closeTo(480, 0.5));
      expect(sheet.center.dx, closeTo(1180 / 2, 0.5));
      expect(sheet.bottom, closeTo(820, 0.5));
      for (final key in [wi265CameraKey, wi265LibraryKey, wi265CancelKey]) {
        expect(tester.getSize(find.byKey(key)).width, closeTo(480, 0.5));
      }
    }, variant: _ios);

    testWidgets('the sheet bottom sits on the safe area when there is one', (
      tester,
    ) async {
      tester.view.padding = const FakeViewPadding(bottom: 34);
      final rig = await pumpPhotoEditor(tester, keyboardUp: false);

      await _openSheet(tester, rig);

      expect(
        tester.getRect(find.byKey(wi265SheetKey)).bottom,
        closeTo(844 - 34, 0.5),
      );
    }, variant: _ios);

    testWidgets(
      'the sheet bottom sits on the view padding when the safe area is cleared',
      (tester) async {
        tester.view.viewPadding = const FakeViewPadding(bottom: 34);
        final rig = await pumpPhotoEditor(tester, keyboardUp: false);

        await _openSheet(tester, rig);

        expect(
          tester.getRect(find.byKey(wi265SheetKey)).bottom,
          closeTo(844 - 34, 0.5),
        );
      },
      variant: _ios,
    );

    testWidgets('with the keyboard up the sheet bottom sits on the keyboard', (
      tester,
    ) async {
      final rig = await pumpPhotoEditor(tester);

      await _openSheet(tester, rig);

      expect(
        tester.getRect(find.byKey(wi265SheetKey)).bottom,
        closeTo(844 - wi261KeyboardHeight, 0.5),
      );
    }, variant: _ios);

    testWidgets('the sheet rows read as buttons with their labels', (
      tester,
    ) async {
      final handle = tester.ensureSemantics();
      final rig = await pumpPhotoEditor(tester);
      await _openSheet(tester, rig);

      for (final (key, label) in [
        (wi265CameraKey, wi265TakePhoto),
        (wi265LibraryKey, wi265ChooseLibrary),
        (wi265CancelKey, wi265Cancel),
      ]) {
        final node = tester.getSemantics(find.byKey(key));
        final data = node.getSemanticsData();
        expect(node.label, label);
        expect(data.flagsCollection.isButton, isTrue, reason: label);
        expect(data.hasAction(SemanticsAction.tap), isTrue, reason: label);
        expect(node.childrenCount, 0, reason: '$label is a leaf');
      }
      handle.dispose();
    }, variant: _ios);

    testWidgets('a screen reader tap on a sheet row picks its source', (
      tester,
    ) async {
      final handle = tester.ensureSemantics();
      final rig = await pumpPhotoEditor(tester);
      await _openSheet(tester, rig);

      tester.semantics.tap(find.semantics.byLabel(wi265TakePhoto));
      await rig.settleUntil(tester);

      expect(rig.picker.asked, [PhotoSource.camera]);
      expect(find.byKey(wi265SheetKey), findsNothing);
      handle.dispose();
    }, variant: _ios);

    testWidgets(
      'two presses of a sheet row in one frame pick once and leave the editor in place',
      (tester) async {
        final rig = await pumpPhotoEditor(tester);
        await _openSheet(tester, rig);
        final at = tester.getCenter(shown(find.byKey(wi265CameraKey)));

        // Both presses land before the next frame, on the row as laid out.
        await tester.tapAt(at);
        await tester.tapAt(at);
        await tester.pump();
        await rig.settleUntil(tester);

        expect(rig.picker.asked, [PhotoSource.camera]);
        expect(find.byKey(wi265SheetKey), findsNothing);
        expect(
          rig.editor.field,
          findsOneWidget,
          reason: 'the second press popped nothing below the sheet',
        );
      },
      variant: _ios,
    );

    testWidgets(
      'two Cancel presses in one frame close the sheet and leave the editor in place',
      (tester) async {
        final rig = await pumpPhotoEditor(tester);
        await _openSheet(tester, rig);
        final at = tester.getCenter(shown(find.byKey(wi265CancelKey)));

        await tester.tapAt(at);
        await tester.tapAt(at);
        await tester.pump();
        await rig.settleUntil(tester);

        expect(rig.picker.asked, isEmpty);
        expect(find.byKey(wi265SheetKey), findsNothing);
        expect(rig.editor.field, findsOneWidget);
      },
      variant: _ios,
    );

    testWidgets('at 200 percent text the sheet rows wrap instead of cutting', (
      tester,
    ) async {
      final rig = await pumpPhotoEditor(tester, textScale: 2);

      await _openSheet(tester, rig);

      final library = find.byKey(wi265LibraryKey);
      expect(tester.getSize(library).height, greaterThan(100));
      final label = find.descendant(
        of: library,
        matching: find.text(wi265ChooseLibrary),
      );
      // Two lines of 38 point text at 1.2.
      expect(tester.getSize(label).height, greaterThan(38 * 1.2 * 1.5));
      expect(tester.widget<Text>(label).maxLines, isNull);
      expect(
        tester.widget<Text>(label).overflow,
        isNot(TextOverflow.ellipsis),
        reason: 'nothing is cut',
      );
    }, variant: _ios);

    testWidgets('at 100 percent text each sheet row is one line', (
      tester,
    ) async {
      final rig = await pumpPhotoEditor(tester);

      await _openSheet(tester, rig);

      for (final text in [wi265TakePhoto, wi265ChooseLibrary, wi265Cancel]) {
        final label = find.descendant(
          of: find.byKey(wi265SheetKey),
          matching: find.text(text),
        );
        final widget = tester.widget<Text>(label);
        expect(widget.maxLines, 1, reason: text);
        expect(widget.overflow, TextOverflow.ellipsis, reason: text);
      }
    }, variant: _ios);
  });

  group('AC6 the flow survives a store error', () {
    testWidgets(
      'a store that cannot take the photo inserts nothing and Add photo works again',
      (tester) async {
        final store = _Wi265FailingStore();
        final rig = await pumpPhotoEditor(
          tester,
          overrides: [unsentStoreProvider.overrideWithValue(store)],
        );
        final before = rig.editor.fieldText(tester);

        await rig.addPhotos(tester, [wi265Jpeg(shade: 1)]);

        expect(rig.picker.asked, [PhotoSource.library]);
        expect(rig.editor.fieldText(tester), before);
        expect(rig.queuedPhotos, isEmpty);
        expect(rig.uploads, isEmpty);
        expect(find.byKey(wi265SheetKey), findsNothing);

        // The flow ended: a later Add photo opens the sheet and works.
        store.failing = false;
        await rig.addPhotos(tester, [wi265Jpeg(shade: 2)]);
        expect(rig.uploads, hasLength(1));
        expect(rig.editor.fieldText(tester), contains('![IMG-'));
        expect(rig.editor.fieldText(tester), isNot(before));
      },
      variant: _ios,
    );
  });

  group('AC7 strip item contracts', () {
    testWidgets(
      'a waiting item shows the clock icon and a held item the alert icon in danger',
      (tester) async {
        final rig = await pumpPhotoEditor(tester, offline: true);
        await rig.addPhotos(tester, [wi265Jpeg(shade: 1)]);

        Finder icon(IconData data) => find.descendant(
          of: find.byKey(wi265MarkKey(wi265Name1)),
          matching: find.byWidgetPredicate((w) => w is Icon && w.icon == data),
        );
        expect(icon(LucideIcons.clock), findsOneWidget);
        expect(icon(LucideIcons.triangleAlert), findsNothing);
        final waiting = tester.widget<Icon>(icon(LucideIcons.clock));
        expect(waiting.color, OmColors.warn);
        expect(waiting.size, 14);

        // An older server with no attachment routes: the upload is held.
        rig.server.failure = null;
        rig.server.attachmentRoutesMissing = true;
        rig.editor.mobile.lifecycle.pause();
        await settleMobile(tester);
        rig.editor.mobile.lifecycle.resume();
        await rig.settleUntil(
          tester,
          () => find.text(wi265Held).evaluate().isNotEmpty,
        );

        expect(icon(LucideIcons.triangleAlert), findsOneWidget);
        expect(icon(LucideIcons.clock), findsNothing);
        final held = tester.widget<Icon>(icon(LucideIcons.triangleAlert));
        expect(held.color, OmColors.danger);
        expect(held.size, 14);
      },
      variant: _ios,
    );

    testWidgets(
      'a held item reads its name and Couldnt upload to a screen reader',
      (tester) async {
        final handle = tester.ensureSemantics();
        final rig = await pumpPhotoEditor(tester);
        rig.server.attachmentRoutesMissing = true;
        await rig.addPhotos(tester, [wi265Jpeg(shade: 2)]);
        await rig.settleUntil(
          tester,
          () => find.text(wi265Held).evaluate().isNotEmpty,
        );

        final node = tester.getSemantics(find.byKey(wi265ItemKey(wi265Name1)));
        expect(node.label, '$wi265Name1, $wi265Held');
        expect(node.childrenCount, 0, reason: 'a leaf');
        handle.dispose();
      },
      variant: _ios,
    );

    testWidgets('an uploaded item reads its name alone and holds no mark', (
      tester,
    ) async {
      final handle = tester.ensureSemantics();
      final rig = await pumpPhotoEditor(tester);
      await rig.addPhotos(tester, [wi265Jpeg(shade: 3)]);
      await rig.settleUntil(tester, () => rig.queuedPhotos.isEmpty);
      expect(rig.queuedPhotos, isEmpty, reason: 'uploaded');

      final node = tester.getSemantics(find.byKey(wi265ItemKey(wi265Name1)));
      expect(node.label, wi265Name1);
      expect(node.childrenCount, 0, reason: 'a leaf');
      expect(find.byKey(wi265MarkKey(wi265Name1)), findsNothing);
      handle.dispose();
    }, variant: _ios);

    testWidgets('the thumbnail keeps its picture while the bytes reload', (
      tester,
    ) async {
      final rig = await pumpPhotoEditor(tester, offline: true);
      await rig.addPhotos(tester, [wi265Jpeg(shade: 4)]);

      final thumb = find.descendant(
        of: find.byKey(wi265ItemKey(wi265Name1)),
        matching: find.byType(Image),
      );
      expect(tester.widget<Image>(thumb).gaplessPlayback, isTrue);
    }, variant: _ios);

    testWidgets(
      'at 200 percent text the item name wraps to two lines and the card grows',
      (tester) async {
        final rig = await pumpPhotoEditor(tester, textScale: 2);
        // The upload stays in flight, so the waiting mark stays.
        rig.server.holdAttachmentUploads = true;
        // A tall window: the editor column does not scroll, and at 200
        // percent text its header, strip and keyboard row alone fill an
        // iPhone screen.
        tester.view.physicalSize =
            Size(390, 1800) * tester.view.devicePixelRatio;
        await tester.pump();
        // The accessory bar's button is out of reach at 200 percent text:
        // the add photo slot opens the sheet.
        rig.picker.answers[PhotoSource.library] = [wi265Jpeg(shade: 5)];
        await _openSheet(tester, rig);
        await tester.tap(shown(find.byKey(wi265LibraryKey)));
        await rig.settleUntil(tester, () => rig.queuedPhotos.isNotEmpty);
        await rig.settleUntil(tester);

        final name = _inItem(wi265Name1, wi265Name1);
        expect(tester.widget<Text>(name).maxLines, 2);
        final item = find.byKey(wi265ItemKey(wi265Name1));
        final rect = tester.getRect(item);
        expect(rect.width, closeTo(208, 0.5));
        expect(rect.height, greaterThan(56));
        // 24 point mono at 1.2: two lines.
        expect(tester.getSize(name).height, closeTo(2 * 24 * 1.2, 4));
        final thumb = tester.getRect(
          find.descendant(of: item, matching: find.byType(Image)),
        );
        expect(thumb.width, closeTo(56, 0.5));
        expect(thumb.height, closeTo(rect.height, 0.5));
        final mark = _inItem(wi265Name1, wi265Waiting);
        expect(tester.widget<Text>(mark).maxLines, 1);
      },
      variant: _ios,
    );

    testWidgets('at 100 percent text the item name is one line', (
      tester,
    ) async {
      final rig = await pumpPhotoEditor(tester, offline: true);
      await rig.addPhotos(tester, [wi265Jpeg(shade: 6)]);

      final name = _inItem(wi265Name1, wi265Name1);
      expect(tester.widget<Text>(name).maxLines, 1);
      expect(tester.widget<Text>(name).overflow, TextOverflow.ellipsis);
      expect(tester.getSize(name).height, closeTo(12 * 1.2, 1));
    }, variant: _ios);

    testWidgets('the strip scrolls sideways past the screen width', (
      tester,
    ) async {
      final rig = await pumpPhotoEditor(tester, offline: true);
      await rig.addPhotos(tester, [
        wi265Jpeg(shade: 1),
        wi265Jpeg(shade: 2),
        wi265Jpeg(shade: 3),
      ]);

      final third = find.byKey(wi265ItemKey(wi265Name3));
      expect(third, findsOneWidget);
      // 20 + 3 * 208 + 2 * 8 + 20 is wider than 390: the third is past the
      // right edge, 8 after the second.
      final first = tester.getRect(find.byKey(wi265ItemKey(wi265Name1)));
      final second = tester.getRect(find.byKey(wi265ItemKey(wi265Name2)));
      expect(second.left, closeTo(first.right + 8, 0.5));
      expect(tester.getRect(third).right, greaterThan(390));
      await tester.drag(find.byType(PhotoStrip), const Offset(-400, 0));
      // iOS physics overscroll, then settle back at the end.
      await tester.pumpAndSettle();
      expect(tester.getRect(third).right, closeTo(390 - 20, 0.5));
    }, variant: _ios);
  });

  group('AC8 pill contracts', () {
    testWidgets('a held photo still counts in the pill suffix', (tester) async {
      final rig = await pumpPhotoEditor(tester);
      // An older server with no attachment routes: the upload is held.
      rig.server.attachmentRoutesMissing = true;
      await rig.addPhotos(tester, [wi265Jpeg(shade: 7)]);
      await rig.settleUntil(
        tester,
        () => find.text(wi265Held).evaluate().isNotEmpty,
      );

      expect(rig.queuedPhotos, hasLength(1));
      expect(
        rig.read(mobileSavePillSuffixProvider(wi261TodayNote)),
        ' · 1 photo',
      );
      expect(shown(_inItem(wi265Name1, wi265Held)), findsOneWidget);
    }, variant: _ios);
  });
}
