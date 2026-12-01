// WI #265 (B8) AC9 (Spec #248 Req 36 local copy, Req 52a; ruling Q1 image
// source, D6; pack 265 "Read view", pack 255 per-photo states): in the read
// view a queued photo renders from its local bytes marked "Waiting for
// nas", with no server request, through `inlineImageSourceProvider`'s
// local-copy source (B8 overrides or extends B3's provider; B3's read view
// widget files are not edited). After the upload the same reference falls
// through to the default hosted source and loads from the server. A held
// photo reads "Couldn't upload".
//
// Mobile app through mobile_pump (iOS variant) with B3's read view and the
// read rig's note set, an in-memory durable store, FakeVaultServer (its
// `onRequest` hook holds the upload until the test lets it through),
// FakeClock 2026-10-19 09:00. Invented images and ids only.
import 'dart:async';
import 'dart:io';
import 'dart:typed_data';

import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:material_ui/material_ui.dart';
import 'package:open_memex_app/src/editor/attachment_ref.dart';
import 'package:open_memex_app/src/state/hosted_identity.dart';
import 'package:open_memex_app/src/state/mobile/inline_image_source.dart';
import 'package:open_memex_app/src/state/mobile/mobile_selection.dart';
import 'package:open_memex_app/src/state/mobile/unsent_retry.dart';
import 'package:open_memex_app/src/state/mobile/unsent_store.dart';
import 'package:open_memex_app/src/state/pending_saves.dart';
import 'package:open_memex_app/src/vault_access/attachments_access.dart';
import 'package:open_memex_app/src/vault_access/hosted/hosted_vault_access.dart';

import '../../support/fake_vault_server.dart';
import '../../support/font_fetch_hold.dart';
import '../../support/mobile_photos_rig.dart';
import '../../support/mobile_pump.dart';
import '../../support/mobile_read_rig.dart';
import '../../support/mobile_shell_rig.dart' show shown;

final _ios = TargetPlatformVariant.only(TargetPlatform.iOS);

/// The note showing the queued photo (invented id).
const _note = '01M6B8READL0CA1PH0T000B802';
const _name = 'IMG-20261019-091500.jpg';

final Uint8List _bytes = wi265Jpeg(shade: 7);
final String _sha = attachmentContentHash(_bytes);
final String _path = 'objects/${_sha.substring(0, 2)}/$_sha/$_name';

/// A held upload: the request waits until [release], then the server
/// stores the bytes at their content address and answers as it does.
class _HeldUpload {
  _HeldUpload(this.server);

  final FakeVaultServer server;
  final Completer<void> _gate = Completer<void>();
  int calls = 0;

  Future<http.Response>? hook(http.Request request) {
    if (request.method != 'POST' ||
        !request.url.path.endsWith('/api/v1/attachments')) {
      return null;
    }
    calls++;
    return _gate.future.then((_) {
      server.putAttachment(mobileVaultName, _path, _bytes);
      return fakeJsonResponse(request, 200, {
        'markdown': attachmentMarkdown(_name, _sha),
        'path': _path,
        'name': _name,
        'size': _bytes.length,
        'type': 'image/jpeg',
      });
    });
  }

  void release() {
    if (!_gate.isCompleted) _gate.complete();
  }
}

/// The read view rig with [_note] served (its body references the queued
/// photo) and an in-memory durable store.
Future<(ReadRig, InMemoryUnsentStore)> _pump(WidgetTester tester) async {
  final store = InMemoryUnsentStore();
  final rig = await pumpMobileRead(
    tester,
    overrides: [unsentStoreProvider.overrideWithValue(store)],
  );
  final api = '/vaults/$mobileVaultName/api/v1';
  rig.server
    ..route(
      'GET',
      '$api/notes/$_note',
      json: readNoteJson(
        _note,
        'Proof shots',
        'Crumb after the bake.\n\n${attachmentMarkdown(_name, _sha)}\n',
      ),
    )
    ..route('GET', '$api/notes/$_note/links/in', json: {'links': []});
  return (rig, store);
}

/// Queues the photo as B8 does (A5's queue) and starts its upload.
Future<UnsentPhoto> _queue(WidgetTester tester, ReadRig rig) async {
  final photo = (await tester.runAsync(
    () => rig
        .read(pendingSaveQueueProvider.notifier)
        .putPhoto(
          vault: mobileHomeRef,
          name: _name,
          sha256: _sha,
          bytes: _bytes,
        ),
  ))!;
  // The upload goes through a vault access of its own (as a retry pass
  // over the server's client does), so the open vault's attachment cache
  // never holds the bytes: a later read of the open vault asks the server.
  final client = rig.read(hostedClientForServerProvider(fakeServerId));
  expect(client, isNotNull, reason: 'the open vault is hosted on nas');
  final attachments = HostedVaultAccess(
    client: client!,
    vaultName: mobileVaultName,
  ).attachments;
  unawaited(
    rig.read(unsentRetryProvider).uploadQueuedPhoto(photo, attachments),
  );
  await settleMobile(tester);
  return photo;
}

/// The image block of [_name].
Finder get _block => find.byKey(readImageKey(_name));

Finder get _blockImage =>
    find.descendant(of: _block, matching: find.byType(Image));

void main() {
  holdFontFetches();

  group('AC9 local copy in the read view', () {
    testWidgets(
      'a queued photo renders from its local bytes marked Waiting for nas with no server request',
      (tester) async {
        final (rig, _) = await _pump(tester);
        final held = _HeldUpload(rig.server);
        rig.server.onRequest = held.hook;
        final photo = await _queue(tester, rig);
        expect(
          rig.read(unsentPhotoStateProvider(photo.bytesPath)),
          UnsentPhotoState.waiting,
        );

        await rig.openNote(tester, _note);
        await rig.reveal(tester, _block);

        expect(shown(_block), findsOneWidget);
        expect(_blockImage, findsOneWidget, reason: 'the picture shows');
        final image = tester.widget<Image>(_blockImage);
        expect(image.image, isA<MemoryImage>());
        expect((image.image as MemoryImage).bytes, _bytes);
        expect(find.text(wi265Waiting), findsOneWidget);
        expect(
          rig.attachmentRequests(_path),
          isEmpty,
          reason: 'no server request',
        );
        expect(find.text("Couldn't load"), findsNothing);

        // Through the image source provider: the local copy and its label.
        final source = rig.read(
          inlineImageSourceProvider((noteId: _note, path: _path)),
        );
        expect(source.statusLabel, wi265Waiting);
        final loaded = await tester.runAsync(source.load);
        expect(loaded, isA<AttachmentBytes>());
        expect((loaded! as AttachmentBytes).bytes, _bytes);
        expect(rig.attachmentRequests(_path), isEmpty);
        held.release();
        await settleMobile(tester);
      },
      variant: _ios,
    );

    testWidgets(
      'after the upload the same reference loads from the server with no mark',
      (tester) async {
        final (rig, _) = await _pump(tester);
        final held = _HeldUpload(rig.server);
        rig.server.onRequest = held.hook;
        await _queue(tester, rig);
        await rig.openNote(tester, _note);
        await rig.reveal(tester, _block);
        expect(find.text(wi265Waiting), findsOneWidget);
        expect(rig.attachmentGets(_path), isEmpty);

        held.release();
        await settleMobile(tester);
        await settleMobile(tester);
        expect(
          rig.read(pendingSaveQueueProvider.notifier).photos,
          isEmpty,
          reason: 'uploaded',
        );
        expect(find.text(wi265Waiting), findsNothing, reason: 'mark cleared');
        final source = rig.read(
          inlineImageSourceProvider((noteId: _note, path: _path)),
        );
        expect(source.statusLabel, isNull);

        // Shown again: the default hosted source reads it from the server.
        await rig.openNote(tester, readNoteId);
        await rig.openNote(tester, _note);
        await rig.reveal(tester, _block);
        expect(rig.attachmentGets(_path), hasLength(1));
        expect(_blockImage, findsOneWidget, reason: 'the picture shows');
        final image = tester.widget<Image>(_blockImage);
        expect((image.image as MemoryImage).bytes, _bytes);
        expect(find.text(wi265Waiting), findsNothing);
      },
      variant: _ios,
    );

    testWidgets(
      'a source taken while the photo was queued reads the server once its bytes file is gone',
      (tester) async {
        final (rig, _) = await _pump(tester);
        final held = _HeldUpload(rig.server);
        rig.server.onRequest = held.hook;
        await _queue(tester, rig);
        final source = rig.read(
          inlineImageSourceProvider((noteId: _note, path: _path)),
        );
        expect(source.statusLabel, wi265Waiting);

        held.release();
        await settleMobile(tester);
        await settleMobile(tester);
        expect(rig.read(pendingSaveQueueProvider.notifier).photos, isEmpty);

        // The bytes file went with the upload: the old source falls back to
        // the server, which has the photo.
        final loaded = await tester.runAsync(source.load);
        expect(loaded, isA<AttachmentBytes>());
        expect((loaded! as AttachmentBytes).bytes, _bytes);
        expect(rig.attachmentGets(_path), hasLength(1));
      },
      variant: _ios,
    );

    testWidgets('a held photo reads Couldnt upload in the read view', (
      tester,
    ) async {
      final (rig, _) = await _pump(tester);
      // An older server with no attachment routes: the upload is held.
      rig.server.attachmentRoutesMissing = true;
      final photo = await _queue(tester, rig);
      await settleMobile(tester);
      expect(
        rig.read(unsentPhotoStateProvider(photo.bytesPath)),
        UnsentPhotoState.held,
      );
      rig.server.attachmentRoutesMissing = false;

      await rig.openNote(tester, _note, tab: MobileTab.topics);
      await rig.reveal(tester, _block);

      expect(find.text(wi265Held), findsOneWidget);
      expect(find.text(wi265Waiting), findsNothing);
      expect(_blockImage, findsOneWidget, reason: 'the picture shows');
      final image = tester.widget<Image>(_blockImage);
      expect((image.image as MemoryImage).bytes, _bytes);
      expect(rig.attachmentGets(_path), isEmpty);
    }, variant: _ios);

    test('the read view widget files never name the photos code', () {
      // Ruling Q1: B8 reaches the read view through the image source
      // provider only, never by editing B3's widgets.
      final dir = Directory('lib/src/mobile/read');
      expect(dir.existsSync(), isTrue);
      for (final f in dir.listSync().whereType<File>()) {
        final src = f.readAsStringSync();
        for (final banned in [
          'mobile/photos/',
          'photo_insert',
          'unsent_store',
          'unsent_retry',
          'pending_saves',
        ]) {
          expect(src, isNot(contains(banned)), reason: '${f.path}: $banned');
        }
      }
    });
  });
}
