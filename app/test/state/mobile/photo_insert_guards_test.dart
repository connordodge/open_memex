// WI #265 (B8) AC5, AC6, AC7, AC8 contracts (Spec #248 Req 51, 52, 52a):
// `PhotoInsert.addPhotos` adds nothing without an open hosted vault or a
// durable store; `NotePhotos` keeps the open note's photos and every
// still queued photo, and forgets other notes' uploaded ones; the mark of a
// queued photo is "Waiting for <server>" or "Couldn't upload", none once
// uploaded.
//
// Plain provider containers with invented ids and images only.
import 'dart:typed_data';

import 'package:flutter/widgets.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:open_memex_app/src/state/clock.dart';
import 'package:open_memex_app/src/state/mobile/photo_insert.dart';
import 'package:open_memex_app/src/state/mobile/unsent_retry.dart';
import 'package:open_memex_app/src/state/mobile/unsent_store.dart';
import 'package:open_memex_app/src/state/pending_saves.dart';
import 'package:open_memex_app/src/state/vault_state.dart';

import '../../support/fake_clock.dart';
import '../../support/mobile_photos_rig.dart';

const _nas = HostedVaultRef('nas-id', 'notes');
const _other = HostedVaultRef('other-id', 'notes');

/// A queued photo of [vault] (invented name and paths).
UnsentPhoto _photo(String name, {HostedVaultRef vault = _nas}) => UnsentPhoto(
  vault: vault,
  name: name,
  sha256: 'sha-$name',
  bytesPath: 'memory/$name.jpg',
);

/// A photo of note [noteId] in [vault], queued as [photo].
NotePhoto _added(
  String noteId,
  UnsentPhoto photo, {
  HostedVaultRef vault = _nas,
}) => NotePhoto(
  vault: vault,
  noteId: noteId,
  photo: photo,
  bytes: Uint8List.fromList([1, 2, 3]),
);

List<String> _names(List<NotePhoto> photos) => [
  for (final p in photos) p.photo.name,
];

/// A container with [vault] open and [queue] behind the pending saves.
ProviderContainer _container({
  required VaultRef? vault,
  required PendingSaveQueue queue,
}) {
  final c = ProviderContainer(
    overrides: [
      clockProvider.overrideWithValue(FakeClock(DateTime(2026, 11, 30, 9))),
      pendingSaveQueueProvider.overrideWith((_) => queue),
      currentVaultProvider.overrideWith((_) => vault),
    ],
  );
  addTearDown(c.dispose);
  return c;
}

void main() {
  group('AC5 adding photos needs a hosted vault and a store', () {
    test('with a local vault open no photo is queued or inserted', () async {
      final store = InMemoryUnsentStore();
      final c = _container(
        vault: const LocalVaultRef('/invented/vault'),
        queue: PendingSaveQueue(store: store),
      );
      final controller = TextEditingController(text: 'Starter at 9am:\n');

      final photos = await c
          .read(photoInsertProvider)
          .addPhotos(
            noteId: 'note-1',
            controller: controller,
            picked: [wi265Jpeg(shade: 1)],
          );

      expect(photos, isEmpty);
      expect(controller.text, 'Starter at 9am:\n');
      expect(c.read(pendingSaveQueueProvider.notifier).photos, isEmpty);
      expect((await store.load()).photos, isEmpty);
      expect(c.read(notePhotosProvider), isEmpty);
    });

    test('with no vault open no photo is queued or inserted', () async {
      final store = InMemoryUnsentStore();
      final c = _container(vault: null, queue: PendingSaveQueue(store: store));
      final controller = TextEditingController(text: 'Starter at 9am:\n');

      final photos = await c
          .read(photoInsertProvider)
          .addPhotos(
            noteId: 'note-1',
            controller: controller,
            picked: [wi265Jpeg(shade: 1)],
          );

      expect(photos, isEmpty);
      expect(controller.text, 'Starter at 9am:\n');
      expect((await store.load()).photos, isEmpty);
    });

    test(
      'a queue with no durable store takes no photo and inserts no line',
      () async {
        final c = _container(vault: _nas, queue: PendingSaveQueue());
        final controller = TextEditingController(text: 'Starter at 9am:\n');

        final photos = await c
            .read(photoInsertProvider)
            .addPhotos(
              noteId: 'note-1',
              controller: controller,
              picked: [wi265Jpeg(shade: 1)],
            );

        expect(photos, isEmpty);
        expect(controller.text, 'Starter at 9am:\n');
        expect(c.read(notePhotosProvider), isEmpty);
      },
    );
  });

  group('AC7 the note to photo association', () {
    test(
      'the open note photos are those of its vault and note in add order',
      () {
        final c = _container(vault: _nas, queue: PendingSaveQueue());
        final notifier = c.read(notePhotosProvider.notifier);
        final a1 = _added('note-a', _photo('a1.jpg'));
        final b1 = _added('note-b', _photo('b1.jpg'));
        final a2 = _added('note-a', _photo('a2.jpg'));
        final elsewhere = _added(
          'note-a',
          _photo('x1.jpg', vault: _other),
          vault: _other,
        );
        notifier.add([a1], queued: {});
        notifier.add([b1], queued: {a1.photo.bytesPath, b1.photo.bytesPath});
        notifier.add([a2], queued: {a1.photo.bytesPath, b1.photo.bytesPath});
        notifier.add(
          [elsewhere],
          queued: {a1.photo.bytesPath, a2.photo.bytesPath, b1.photo.bytesPath},
        );

        expect(_names(c.read(openNotePhotosProvider('note-a'))), [
          'a1.jpg',
          'a2.jpg',
        ]);
        expect(_names(c.read(openNotePhotosProvider('note-b'))), ['b1.jpg']);
        expect(c.read(openNotePhotosProvider('note-c')), isEmpty);
      },
    );

    test('with no hosted vault open a note has no photos', () {
      final c = _container(
        vault: const LocalVaultRef('/invented/vault'),
        queue: PendingSaveQueue(),
      );
      c.read(notePhotosProvider.notifier).add([
        _added('note-a', _photo('a1.jpg')),
      ], queued: {});

      expect(c.read(openNotePhotosProvider('note-a')), isEmpty);
    });

    test('adding to a note keeps the queued photos of other notes and forgets their uploaded ones', () {
      final notifier = NotePhotos();
      final queuedB = _added('note-b', _photo('b-queued.jpg'));
      final uploadedB = _added('note-b', _photo('b-uploaded.jpg'));
      final uploadedA = _added('note-a', _photo('a-uploaded.jpg'));
      notifier.add([queuedB, uploadedB, uploadedA], queued: {});
      expect(notifier.state, hasLength(3), reason: 'one note at a time');

      final addedA = _added('note-a', _photo('a-new.jpg'));
      notifier.add([addedA], queued: {queuedB.photo.bytesPath});

      // note-a keeps its own (even uploaded) photos; note-b keeps only the
      // one still queued.
      expect(_names(notifier.state), [
        'b-queued.jpg',
        'a-uploaded.jpg',
        'a-new.jpg',
      ]);
    });

    test('adding nothing changes nothing', () {
      final notifier = NotePhotos();
      notifier.add([_added('note-a', _photo('a1.jpg'))], queued: {});
      final before = notifier.state;

      notifier.add(const [], queued: {});

      expect(identical(notifier.state, before), isTrue);
    });

    test('the photos of the same vault and note are told from other notes', () {
      final p = _added('note-a', _photo('a1.jpg'));

      expect(p.of(_nas, 'note-a'), isTrue);
      expect(p.of(_nas, 'note-b'), isFalse);
      expect(p.of(_other, 'note-a'), isFalse);
    });
  });

  group('AC7 the mark of a queued photo', () {
    test('waiting reads Waiting for the server name', () {
      expect(
        photoStatusLabel(UnsentPhotoState.waiting, 'nas'),
        'Waiting for nas',
      );
      expect(
        photoStatusLabel(UnsentPhotoState.waiting, 'Home server'),
        'Waiting for Home server',
      );
    });

    test('held reads Couldnt upload whatever the server', () {
      expect(photoStatusLabel(UnsentPhotoState.held, 'nas'), photoHeldLabel);
      expect(photoHeldLabel, "Couldn't upload");
    });

    test('an uploaded photo has no mark', () {
      expect(photoStatusLabel(null, 'nas'), isNull);
    });
  });
}
