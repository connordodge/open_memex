// WI #265 (B8) AC1, AC2 (sheet side), AC5 (widget side), AC10 (Spec #248
// Req 49, 51; rulings D18, D19; pack 265 "A1.2 Add photos at the caret"):
// B5's Add photo button opens the A1.2 sheet ("Add photos at the caret",
// "Take photo", "Choose from library", "Cancel"); Cancel inserts nothing;
// Take photo asks the picker for the camera, Choose from library for the
// library; the picked photos go on their own lines after the caret's line
// of the editor field and reach the editor controller; two presses in one
// frame open one sheet.
//
// Mobile app through mobile_pump (iOS variant), Today open in B4's editor
// with the keyboard up, a recording picker, an in-memory durable store,
// FakeVaultServer serving the attachment routes, FakeClock 2026-11-30
// 09:00. Invented images only.
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:open_memex_app/src/mobile/editor/mobile_editor.dart';
import 'package:open_memex_app/src/state/editor_controller.dart';
import 'package:open_memex_app/src/state/mobile/photo_picker.dart';
import 'package:open_memex_app/src/theme/colors.dart';

import '../../support/font_fetch_hold.dart';
import '../../support/mobile_editor_rig.dart';
import '../../support/mobile_photos_rig.dart';
import '../../support/mobile_shell_rig.dart' show shown, textStyleOf;

final _ios = TargetPlatformVariant.only(TargetPlatform.iOS);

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

/// Types [text] into the field and puts the caret at [caret].
Future<void> _typeWithCaret(
  WidgetTester tester,
  PhotoRig rig,
  String text,
  int caret,
) async {
  await rig.editor.type(tester, text);
  _fieldController(tester, rig).selection = TextSelection.collapsed(
    offset: caret,
  );
  await tester.pump();
}

/// The one [text] inside the sheet.
Finder _inSheet(String text) =>
    find.descendant(of: find.byKey(wi265SheetKey), matching: find.text(text));

void main() {
  holdFontFetches();

  group('AC1 Add photo sheet', () {
    testWidgets(
      'Add photo opens the sheet with Add photos at the caret Take photo Choose from library and Cancel',
      (tester) async {
        final rig = await pumpPhotoEditor(tester);

        await rig.tapAddPhoto(tester);

        expect(find.byKey(wi265SheetKey), findsOneWidget);
        expect(_inSheet(wi265SheetTitle), findsOneWidget);
        expect(_inSheet(wi265TakePhoto), findsOneWidget);
        expect(_inSheet(wi265ChooseLibrary), findsOneWidget);
        expect(_inSheet(wi265Cancel), findsOneWidget);
        for (final key in [wi265CameraKey, wi265LibraryKey, wi265CancelKey]) {
          expect(shown(find.byKey(key)), findsOneWidget, reason: '$key');
        }
        expect(rig.picker.asked, isEmpty, reason: 'nothing picked yet');
      },
      variant: _ios,
    );

    testWidgets('Cancel closes the sheet and inserts nothing', (tester) async {
      final rig = await pumpPhotoEditor(tester);
      final before = rig.editor.fieldText(tester);
      final contentBefore = rig.read(editorControllerProvider).contentMd;
      final requestsBefore = rig.server.requests.length;

      await rig.openSheet(tester);
      await tester.tap(shown(find.byKey(wi265CancelKey)));
      await rig.settleUntil(tester);

      expect(find.byKey(wi265SheetKey), findsNothing);
      expect(rig.editor.fieldText(tester), before);
      expect(rig.read(editorControllerProvider).contentMd, contentBefore);
      expect(rig.picker.asked, isEmpty);
      expect(rig.queuedPhotos, isEmpty);
      expect(rig.uploads, isEmpty);
      await rig.editor.advance(tester, const Duration(seconds: 1));
      expect(
        rig.server.requests
            .skip(requestsBefore)
            .where((r) => r.method == 'PATCH' || r.method == 'POST'),
        isEmpty,
        reason: 'no save and no upload',
      );
    }, variant: _ios);

    testWidgets(
      'the sheet sits 8 from the sides above the safe area with two groups as A1.2 draws',
      (tester) async {
        tester.view.padding = const FakeViewPadding(bottom: 34);
        final rig = await pumpPhotoEditor(tester);

        await rig.openSheet(tester);
        await rig.editor.keyboardDown(tester);

        final sheet = tester.getRect(find.byKey(wi265SheetKey));
        expect(sheet.left, closeTo(8, 0.5));
        expect(sheet.width, closeTo(374, 0.5));
        expect(sheet.bottom, closeTo(810, 0.5));
        expect(sheet.height, closeTo(157 + 8 + 56, 0.5));
        final camera = tester.getRect(find.byKey(wi265CameraKey));
        final library = tester.getRect(find.byKey(wi265LibraryKey));
        final cancel = tester.getRect(find.byKey(wi265CancelKey));
        for (final (name, row) in [
          ('camera', camera),
          ('library', library),
          ('cancel', cancel),
        ]) {
          expect(row.width, closeTo(374, 0.5), reason: name);
          expect(row.height, closeTo(56, 1), reason: name);
          expect(row.left, closeTo(8, 0.5), reason: name);
        }
        expect(camera.top, lessThan(library.top));
        expect(library.bottom, closeTo(sheet.top + 157, 1));
        expect(cancel.top, closeTo(library.bottom + 8, 1));
        expect(cancel.bottom, closeTo(810, 0.5));

        final title = textStyleOf(tester, _inSheet(wi265SheetTitle));
        expect(title.fontSize, 13);
        expect(title.color, OmColors.fg2);
        final take = textStyleOf(tester, _inSheet(wi265TakePhoto));
        expect(take.fontSize, 19);
        expect(take.color, OmColors.accent);
        final choose = textStyleOf(tester, _inSheet(wi265ChooseLibrary));
        expect(choose.fontSize, 19);
        expect(choose.color, OmColors.accent);
        final cancelText = textStyleOf(tester, _inSheet(wi265Cancel));
        expect(cancelText.fontSize, 19);
        expect(cancelText.fontWeight, FontWeight.w600);
        expect(cancelText.color, OmColors.accent);
      },
      variant: _ios,
    );
  });

  group('AC2 sheet actions', () {
    testWidgets('Take photo asks the picker for the camera once', (
      tester,
    ) async {
      final rig = await pumpPhotoEditor(tester);

      await rig.addPhotos(tester, [
        wi265Jpeg(shade: 1),
      ], source: PhotoSource.camera);

      expect(rig.picker.asked, [PhotoSource.camera]);
      expect(find.byKey(wi265SheetKey), findsNothing);
      expect(rig.editor.fieldText(tester), contains(wi265Name1));
    }, variant: _ios);

    testWidgets('Choose from library asks the picker for the library once', (
      tester,
    ) async {
      final rig = await pumpPhotoEditor(tester);

      await rig.addPhotos(tester, [wi265Jpeg(shade: 1), wi265Jpeg(shade: 2)]);

      expect(rig.picker.asked, [PhotoSource.library]);
      expect(find.byKey(wi265SheetKey), findsNothing);
      final text = rig.editor.fieldText(tester);
      expect(text, contains(wi265Name1));
      expect(text, contains(wi265Name2));
    }, variant: _ios);

    testWidgets('a pick that comes back empty inserts nothing', (tester) async {
      final rig = await pumpPhotoEditor(tester);
      final before = rig.editor.fieldText(tester);

      await rig.openSheet(tester);
      await tester.tap(shown(find.byKey(wi265CameraKey)));
      await rig.settleUntil(tester);

      expect(rig.picker.asked, [PhotoSource.camera]);
      expect(find.byKey(wi265SheetKey), findsNothing);
      expect(rig.editor.fieldText(tester), before);
      expect(rig.queuedPhotos, isEmpty);
      expect(rig.uploads, isEmpty);
    }, variant: _ios);
  });

  group('AC5 insertion in the editor', () {
    testWidgets(
      'two photos picked with the caret on Starter at 9am go on two lines after it and reach onContentChanged',
      (tester) async {
        // Offline: the photos stay queued with their bytes on the device.
        final rig = await pumpPhotoEditor(tester, offline: true);
        const typed = 'Starter at 9am:\nBake at noon\n';
        // The caret inside "Starter": the line is never split.
        await _typeWithCaret(tester, rig, typed, 'Starter'.length);
        final a = wi265Jpeg(shade: 1);
        final b = wi265Jpeg(shade: 2, width: 80, height: 60);

        await rig.addPhotos(tester, [a, b]);

        final photos = rig.queuedPhotos;
        expect([for (final p in photos) p.name], [wi265Name1, wi265Name2]);
        final lines = <String>[];
        for (final photo in photos) {
          final bytes = await rig.bytesOf(tester, photo);
          expect(bytes, isNotNull, reason: '${photo.name} bytes on disk');
          lines.add(rig.markdownOf(photo.name, bytes!));
        }
        final text = rig.editor.fieldText(tester);
        expect(
          text,
          'Starter at 9am:\n\n${lines[0]}\n${lines[1]}\n\nBake at noon\n',
        );
        expect(text.split('\n').first, 'Starter at 9am:', reason: 'not split');
        // The insert reached the editor controller (onContentChanged).
        final content = rig.read(editorControllerProvider).contentMd;
        expect(content, contains('${lines[0]}\n${lines[1]}'));
      },
      variant: _ios,
    );

    testWidgets('the inserted lines are saved to the note after the debounce', (
      tester,
    ) async {
      final rig = await pumpPhotoEditor(tester);
      await _typeWithCaret(tester, rig, 'Starter at 9am:\n', 3);

      await rig.addPhotos(tester, [wi265Jpeg(shade: 3)]);
      await rig.editor.advance(tester, const Duration(milliseconds: 600));
      await rig.settleUntil(
        tester,
        () => rig.editor.savedBodies(wi261TodayNote).isNotEmpty,
      );

      final upload = rig.uploads.single;
      final line = rig.markdownOf(wi265Name1, upload.bodyBytes);
      expect(rig.editor.savedBodies(wi261TodayNote).last, contains(line));
    }, variant: _ios);
  });

  group('AC10 one sheet per frame', () {
    testWidgets('two Add photo presses in the same frame open one sheet', (
      tester,
    ) async {
      final rig = await pumpPhotoEditor(tester);
      // TEST-CHANGE (#298): with the fallback test font "Done" is 96 wide
      // and the scrolled eight-button bar puts Add photo under it; scroll
      // it into view (the shipped fonts fit all eight, #298 AC7).
      await tester.ensureVisible(find.byKey(wi265AddPhotoKey));
      await tester.pump();
      final button = shown(find.byKey(wi265AddPhotoKey));
      expect(button, findsOneWidget);
      // Both presses land before the next frame, on the button as laid out.
      final at = tester.getCenter(button);

      await tester.tapAt(at);
      await tester.tapAt(at);
      await tester.pump();
      await rig.settleUntil(tester);

      expect(find.byKey(wi265SheetKey), findsOneWidget);
    }, variant: _ios);

    testWidgets('two add photo calls in the same frame open one sheet', (
      tester,
    ) async {
      final rig = await pumpPhotoEditor(tester);
      final addPhoto = rig.read(mobileAddPhotoProvider);
      expect(addPhoto, isNotNull, reason: 'B8 fills the add photo slot');
      final controller = _fieldController(tester, rig);

      addPhoto!(wi261TodayNote, controller);
      addPhoto(wi261TodayNote, controller);
      await tester.pump();
      await rig.settleUntil(tester);

      expect(find.byKey(wi265SheetKey), findsOneWidget);
    }, variant: _ios);

    testWidgets('after Cancel Add photo opens the sheet again', (tester) async {
      final rig = await pumpPhotoEditor(tester);

      await rig.tapAddPhoto(tester);
      expect(find.byKey(wi265SheetKey), findsOneWidget);
      await tester.tap(shown(find.byKey(wi265CancelKey)));
      await rig.settleUntil(tester);
      expect(find.byKey(wi265SheetKey), findsNothing);
      await rig.editor.keyboardUp(tester);

      await rig.tapAddPhoto(tester);
      expect(find.byKey(wi265SheetKey), findsOneWidget);
    }, variant: _ios);
  });

  group('AC1 sheet semantics (mutation kill)', () {
    testWidgets(
      'each sheet row is a Semantics container button that names only its label',
      (tester) async {
        final semantics = tester.ensureSemantics();
        final rig = await pumpPhotoEditor(tester);

        await rig.openSheet(tester);

        for (final (key, label) in [
          (wi265CameraKey, wi265TakePhoto),
          (wi265LibraryKey, wi265ChooseLibrary),
          (wi265CancelKey, wi265Cancel),
        ]) {
          // The row's own Semantics is a container, so it is a node of its
          // own whatever sits around it (today a sibling conflict forms the
          // node anyway; the flag keeps it so when a row stands alone).
          final row = tester.widget<Semantics>(
            find.descendant(
              of: find.byKey(key),
              matching: find.byWidgetPredicate(
                (w) => w is Semantics && w.properties.label == label,
              ),
            ),
          );
          expect(row.container, isTrue, reason: label);
          expect(row.excludeSemantics, isTrue, reason: label);
          expect(row.properties.button, isTrue, reason: label);
          expect(
            tester.getSemantics(find.byKey(key)),
            isSemantics(label: label, isButton: true, hasTapAction: true),
            reason: label,
          );
        }
        semantics.dispose();
      },
      variant: _ios,
    );
  });
}
