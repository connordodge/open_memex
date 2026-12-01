// WI #265 (B8) AC12, journey J7 (Spec #248 Req 51, 52, 52a; rulings D10,
// D11): with the server unreachable, add a photo to Today through the
// accessory bar and the A1.2 sheet, and type a line; bring the server back
// (a resume re-probes it and runs a retry pass). FakeVaultServer records
// the attachment upload before the note update that references it, and the
// saved body holds the photo's SHA-256 path.
//
// A robot through the Mobile app (mobile_pump, iOS variant): Today in B4's
// editor with the keyboard up, B5's add-photo button, the sheet's "Take
// photo", a recording picker, an in-memory durable store, FakeClock
// 2026-11-30 09:00, FakeAppLifecycle. Invented values only: server "nas",
// vault "notes", a generated photo.
import 'dart:convert';

import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:material_ui/material_ui.dart';
import 'package:open_memex_app/src/editor/attachment_ref.dart';
import 'package:open_memex_app/src/state/mobile/photo_picker.dart';
import 'package:open_memex_app/src/state/pending_saves.dart';

import '../support/fake_vault_server.dart';
import '../support/font_fetch_hold.dart';
import '../support/mobile_editor_rig.dart';
import '../support/mobile_photos_rig.dart';
import '../support/mobile_pump.dart';

final _ios = TargetPlatformVariant.only(TargetPlatform.iOS);

const _debounce = Duration(milliseconds: 600);

bool _isUpload(http.Request r) =>
    r.method == 'POST' && r.url.path.endsWith('/api/v1/attachments');

bool _isTodaySave(http.Request r) =>
    r.method == 'PATCH' && r.url.path == wi261Path('/notes/$wi261TodayNote');

String _bodyOf(http.Request r) =>
    (jsonDecode(r.body) as Map<String, Object?>)['content_md']! as String;

void main() {
  holdFontFetches();

  group('AC12 J7 photo uploads before the text that references it', () {
    testWidgets(
      'J7 a photo added to Today offline uploads before the note update that references it once nas is back',
      (tester) async {
        final rig = await pumpPhotoEditor(tester);
        expect(rig.editor.fieldText(tester), wi261TodayPerson);

        // nas goes away.
        rig.server.failure = FakeServerFailure.refused;
        await rig.addPhotos(tester, [
          wi265Jpeg(shade: 1, width: 96, height: 72),
        ], source: PhotoSource.camera);
        expect(rig.queuedPhotos, hasLength(1));
        final photo = rig.queuedPhotos.single;
        expect(photo.name, wi265Name1);
        final bytes = (await rig.bytesOf(tester, photo))!;
        expect(photo.sha256, attachmentContentHash(bytes));
        final path =
            'objects/${photo.sha256.substring(0, 2)}/${photo.sha256}/'
            '${photo.name}';

        final withPhoto = rig.editor.fieldText(tester);
        expect(
          withPhoto,
          contains(attachmentMarkdown(photo.name, photo.sha256)),
        );
        await rig.editor.type(tester, '${withPhoto}Planted garlic\n');
        await rig.editor.advance(tester, _debounce);
        expect(find.byKey(mobileSavePillKey), findsOneWidget);
        expect(rig.read(pendingSaveQueueProvider), hasLength(1));

        // nas comes back; the app is backgrounded and resumed.
        rig.server.failure = null;
        final from = rig.server.requests.length;
        rig.editor.mobile.lifecycle.pause();
        await settleMobile(tester);
        rig.editor.mobile.lifecycle.resume();
        await rig.settleUntil(
          tester,
          () =>
              rig.queuedPhotos.isEmpty &&
              rig.read(pendingSaveQueueProvider).isEmpty,
        );

        final after = rig.server.requests.skip(from).toList();
        final upload = after.indexWhere(
          (r) => _isUpload(r) && r.url.queryParameters['name'] == photo.name,
        );
        final save = after.indexWhere(
          (r) => _isTodaySave(r) && _bodyOf(r).contains(path),
        );
        expect(upload, greaterThanOrEqualTo(0), reason: 'the photo uploaded');
        expect(save, greaterThanOrEqualTo(0), reason: 'the text was saved');
        expect(upload, lessThan(save), reason: 'upload before the update');
        expect(
          after.take(upload).where(_isTodaySave),
          isEmpty,
          reason: 'no save of the referencing text before the upload',
        );

        final saved = _bodyOf(after[save]);
        expect(saved, contains(attachmentMarkdown(photo.name, photo.sha256)));
        expect(saved, contains('Planted garlic'));
        expect(rig.server.storedAttachment(mobileVaultName, path), bytes);
        expect(rig.queuedPhotos, isEmpty);
        expect(rig.read(pendingSaveQueueProvider), isEmpty);
        expect(find.byKey(mobileSavePillKey), findsNothing);
        expect(find.text(wi265Waiting), findsNothing);
      },
      variant: _ios,
    );
  });
}
