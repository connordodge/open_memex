// WI #265 (B8) AC2 (Spec #248 Req 49; lead ruling Q1, 2026-11-30): with
// camera or photo access off for the app, the pick comes back as a
// `PhotoAccessDenied(source)` and "Add photo" shows the access-off alert:
// "Camera access is off for Open Memex." (or "Photo access ..."), "Turn it
// on in Settings to add photos.", Cancel | Open Settings. Cancel makes no
// call; Open Settings makes one call to the links channel's openSettings,
// also on a double tap in one frame. Nothing is inserted or queued.
//
// Mobile app through mobile_pump (iOS variant), Today open in B4's editor,
// a recording picker (answering PhotoAccessDenied), an in-memory durable
// store, FakeClock 2026-11-30 09:00. Invented images only.
import 'dart:async';

import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:open_memex_app/src/mobile/editor/mobile_editor.dart';
import 'package:open_memex_app/src/state/ios_links_channel.dart';
import 'package:open_memex_app/src/state/mobile/photo_picker.dart';
import 'package:open_memex_app/src/theme/colors.dart';

import '../../support/font_fetch_hold.dart';
import '../../support/mobile_photos_rig.dart';
import '../../support/mobile_shell_rig.dart' show shown, textStyleOf;

final _ios = TargetPlatformVariant.only(TargetPlatform.iOS);

const _alertKey = Key('mobile-photo-denied');
const _settingsKey = Key('mobile-photo-denied-settings');
const _cancelKey = Key('mobile-photo-denied-cancel');

const _cameraTitle = 'Camera access is off for Open Memex.';
const _libraryTitle = 'Photo access is off for Open Memex.';
const _hint = 'Turn it on in Settings to add photos.';

/// A links channel whose openSettings calls wait in [pending] until the
/// test answers them (no native side).
class _Wi265SettingsChannel extends IosLinksChannel {
  final List<Completer<bool>> pending = [];

  int get asked => pending.length;

  @override
  Future<bool> openSettings() {
    final call = Completer<bool>();
    pending.add(call);
    return call.future;
  }
}

/// The one [text] inside the alert.
Finder _inAlert(String text) =>
    find.descendant(of: find.byKey(_alertKey), matching: find.text(text));

/// Opens the sheet and taps [action]; the picker answers [source]'s access
/// as off.
Future<void> _denied(
  WidgetTester tester,
  PhotoRig rig,
  PhotoSource source,
) async {
  rig.picker.answers[source] = PhotoAccessDenied(source);
  await rig.openSheet(tester);
  await tester.tap(
    shown(
      find.byKey(
        source == PhotoSource.camera ? wi265CameraKey : wi265LibraryKey,
      ),
    ),
  );
  await rig.settleUntil(
    tester,
    () => find.byKey(_alertKey).evaluate().isNotEmpty,
  );
}

void main() {
  holdFontFetches();

  group('AC2 access off', () {
    testWidgets(
      'Take photo with camera access off shows the Camera access is off alert',
      (tester) async {
        final channel = _Wi265SettingsChannel();
        final rig = await pumpPhotoEditor(
          tester,
          overrides: [iosLinksChannelProvider.overrideWithValue(channel)],
        );

        await _denied(tester, rig, PhotoSource.camera);

        expect(rig.picker.asked, [PhotoSource.camera]);
        expect(find.byKey(wi265SheetKey), findsNothing, reason: 'sheet closed');
        expect(find.byKey(_alertKey), findsOneWidget);
        expect(_inAlert(_cameraTitle), findsOneWidget);
        expect(_inAlert(_hint), findsOneWidget);
        expect(_inAlert('Cancel'), findsOneWidget);
        expect(_inAlert('Open Settings'), findsOneWidget);
        expect(channel.asked, 0, reason: 'nothing opened yet');
      },
      variant: _ios,
    );

    testWidgets(
      'Choose from library with photo access off shows the Photo access is off alert',
      (tester) async {
        final channel = _Wi265SettingsChannel();
        final rig = await pumpPhotoEditor(
          tester,
          overrides: [iosLinksChannelProvider.overrideWithValue(channel)],
        );

        await _denied(tester, rig, PhotoSource.library);

        expect(rig.picker.asked, [PhotoSource.library]);
        expect(_inAlert(_libraryTitle), findsOneWidget);
        expect(_inAlert(_cameraTitle), findsNothing);
        expect(_inAlert(_hint), findsOneWidget);
      },
      variant: _ios,
    );

    testWidgets(
      'Cancel on the access off alert makes no settings call and inserts nothing',
      (tester) async {
        final channel = _Wi265SettingsChannel();
        final rig = await pumpPhotoEditor(
          tester,
          overrides: [iosLinksChannelProvider.overrideWithValue(channel)],
        );
        final before = rig.editor.fieldText(tester);
        final requestsBefore = rig.server.requests.length;
        await _denied(tester, rig, PhotoSource.camera);

        await tester.tap(shown(find.byKey(_cancelKey)));
        await rig.settleUntil(tester);

        expect(find.byKey(_alertKey), findsNothing);
        expect(channel.asked, 0);
        expect(rig.editor.fieldText(tester), before);
        expect(rig.queuedPhotos, isEmpty);
        expect(rig.uploads, isEmpty);
        expect(rig.server.requests.length, requestsBefore);
      },
      variant: _ios,
    );

    testWidgets(
      'Open Settings on the access off alert makes one settings call also on a double tap',
      (tester) async {
        final channel = _Wi265SettingsChannel();
        final rig = await pumpPhotoEditor(
          tester,
          overrides: [iosLinksChannelProvider.overrideWithValue(channel)],
        );
        final before = rig.editor.fieldText(tester);
        await _denied(tester, rig, PhotoSource.library);
        final at = tester.getCenter(shown(find.byKey(_settingsKey)));

        // Both presses land before the next frame.
        await tester.tapAt(at);
        await tester.tapAt(at);
        await tester.pump();
        await rig.settleUntil(tester);

        expect(channel.asked, 1);
        expect(find.byKey(_alertKey), findsNothing);
        expect(
          rig.editor.field,
          findsOneWidget,
          reason: 'the second press popped nothing below the alert',
        );
        expect(rig.editor.fieldText(tester), before);
        expect(rig.queuedPhotos, isEmpty);
        expect(rig.uploads, isEmpty);
        channel.pending.single.complete(true);
        await rig.settleUntil(tester);
      },
      variant: _ios,
    );

    testWidgets('after an access off alert Add photo opens the sheet again', (
      tester,
    ) async {
      final channel = _Wi265SettingsChannel();
      final rig = await pumpPhotoEditor(
        tester,
        overrides: [iosLinksChannelProvider.overrideWithValue(channel)],
      );
      await _denied(tester, rig, PhotoSource.camera);
      await tester.tap(shown(find.byKey(_cancelKey)));
      await rig.settleUntil(tester);
      await rig.editor.keyboardUp(tester);

      await rig.tapAddPhoto(tester);

      expect(find.byKey(wi265SheetKey), findsOneWidget);
    }, variant: _ios);

    testWidgets(
      'while the access off alert is open a second Add photo opens no sheet',
      (tester) async {
        final rig = await pumpPhotoEditor(tester);
        final controller = tester
            .widget<EditableText>(
              find.descendant(
                of: rig.editor.field,
                matching: find.byType(EditableText),
              ),
            )
            .controller;
        await _denied(tester, rig, PhotoSource.camera);

        // The alert is the open flow: a second start does nothing.
        final addPhoto = rig.read(mobileAddPhotoProvider)!;
        addPhoto('any-note', controller);
        await rig.settleUntil(tester);

        expect(find.byKey(wi265SheetKey), findsNothing);
        expect(find.byKey(_alertKey), findsOneWidget);
      },
      variant: _ios,
    );

    testWidgets('the access off alert reads as a header and two buttons', (
      tester,
    ) async {
      final handle = tester.ensureSemantics();
      final rig = await pumpPhotoEditor(tester);
      await _denied(tester, rig, PhotoSource.camera);

      final title = tester.getSemantics(_inAlert(_cameraTitle));
      expect(title.getSemanticsData().flagsCollection.isHeader, isTrue);
      for (final (key, label) in [
        (_cancelKey, 'Cancel'),
        (_settingsKey, 'Open Settings'),
      ]) {
        final node = tester.getSemantics(find.byKey(key));
        expect(node.label, label);
        expect(
          node.getSemanticsData().flagsCollection.isButton,
          isTrue,
          reason: label,
        );
        expect(node.childrenCount, 0, reason: '$label is a leaf');
      }
      handle.dispose();
    }, variant: _ios);

    testWidgets(
      'the access off alert is 280 wide with 17 point text and accent buttons',
      (tester) async {
        final rig = await pumpPhotoEditor(tester);
        await _denied(tester, rig, PhotoSource.camera);

        final alert = tester.getRect(find.byKey(_alertKey));
        expect(alert.width, closeTo(280, 0.5));
        expect(alert.center.dx, closeTo(195, 0.5), reason: 'centred');
        final cancel = tester.getRect(find.byKey(_cancelKey));
        final settings = tester.getRect(find.byKey(_settingsKey));
        expect(cancel.height, greaterThanOrEqualTo(46));
        expect(settings.height, closeTo(cancel.height, 0.5));
        expect(settings.left, greaterThan(cancel.left));
        expect(cancel.width, closeTo(settings.width, 1.5));
        final title = textStyleOf(tester, _inAlert(_cameraTitle));
        expect(title.fontSize, 17);
        expect(title.fontWeight, FontWeight.w600);
        final hint = textStyleOf(tester, _inAlert(_hint));
        expect(hint.fontSize, 14);
        expect(hint.color, OmColors.fg1);
        final cancelText = textStyleOf(tester, _inAlert('Cancel'));
        expect(cancelText.fontSize, 17);
        expect(cancelText.fontWeight, FontWeight.w400);
        expect(cancelText.color, OmColors.accent);
        final settingsText = textStyleOf(tester, _inAlert('Open Settings'));
        expect(settingsText.fontWeight, FontWeight.w600);
        expect(settingsText.color, OmColors.accent);
      },
      variant: _ios,
    );
  });
}
