// WI #265 (B8) AC5, AC6, AC7, AC8 contracts after review r1 (F3-F6; Spec
// #248 Req 52, 52a): a queued photo restored after a relaunch shows in the
// strip and the pill of the note whose text names it (and of no other
// note) until it uploads; photos added while the editor moves to another
// note are never inserted there; a store that fails on a later photo of a
// multi-photo pick keeps the earlier photos with their lines.
//
// Mobile app through mobile_pump (iOS variant), Today open in B4's editor,
// a recording picker, an in-memory durable store, FakeClock 2026-11-30
// 09:00. Invented images only.
import 'dart:async';
import 'dart:typed_data';

import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:open_memex_app/src/editor/attachment_ref.dart';
import 'package:open_memex_app/src/mobile/editor/mobile_editor.dart';
import 'package:open_memex_app/src/state/mobile/mobile_selection.dart';
import 'package:open_memex_app/src/state/mobile/photo_insert.dart';
import 'package:open_memex_app/src/state/mobile/photo_picker.dart';
import 'package:open_memex_app/src/state/mobile/unsent_store.dart';
import 'package:open_memex_app/src/state/pending_saves.dart';
import 'package:open_memex_app/src/state/vault_ref.dart';

import '../../support/font_fetch_hold.dart';
import '../../support/mobile_editor_rig.dart';
import '../../support/mobile_photos_rig.dart';
import '../../support/mobile_pump.dart';
import '../../support/mobile_shell_rig.dart' show shown;

final _ios = TargetPlatformVariant.only(TargetPlatform.iOS);

/// A store whose `addPhoto` waits on [gate] once [gated]; [entered] says a
/// call is waiting. The 1-based [failOn]th call throws instead.
class _Wi265GatedStore extends InMemoryUnsentStore {
  _Wi265GatedStore({this.gated = false, this.failOn});

  bool gated;
  final int? failOn;
  final Completer<void> gate = Completer<void>();
  bool entered = false;
  int calls = 0;

  @override
  Future<UnsentPhoto> addPhoto({
    required HostedVaultRef vault,
    required String name,
    required String sha256,
    required Uint8List bytes,
  }) async {
    calls++;
    if (calls == failOn) throw StateError('disk full');
    if (gated) {
      entered = true;
      await gate.future;
    }
    return super.addPhoto(
      vault: vault,
      name: name,
      sha256: sha256,
      bytes: bytes,
    );
  }
}

/// The app goes to the background and comes back (a resume runs a retry
/// pass, D15).
Future<void> _pauseAndResume(WidgetTester tester, PhotoRig rig) async {
  rig.editor.mobile.lifecycle.pause();
  await settleMobile(tester);
  rig.editor.mobile.lifecycle.resume();
  await settleMobile(tester);
}

/// [text] inside the strip item of [name].
Finder _inItem(String name, String text) => find.descendant(
  of: find.byKey(wi265ItemKey(name)),
  matching: find.text(text),
);

/// The save pill's text.
String _pill(WidgetTester tester) {
  final pill = find.byKey(mobileSavePillKey);
  expect(pill, findsOneWidget, reason: 'the save pill is shown');
  return textUnder(tester, pill);
}

/// Today's body with [line] at the end of the person section.
String _todayWith(String line) =>
    '$wi261TodayPerson$line\n'
    '<!-- memex:topics -->\n'
    '[[Garden plan~about]]\n';

void main() {
  holdFontFetches();

  group('AC7 AC8 photos restored after a relaunch', () {
    /// Today's note names the queued photo [name] (content [bytes]); the
    /// store also holds an unreferenced one. The app pumps offline with
    /// the queue restored from the store.
    Future<
      ({
        PhotoRig rig,
        UnsentPhoto photo,
        Uint8List bytes,
        int readsBeforeRestore,
      })
    >
    restored(
      WidgetTester tester, {
      String name = 'IMG-20261129-101500.jpg',
    }) async {
      final bytes = wi265Jpeg(shade: 7);
      final store = InMemoryUnsentStore();
      final photo = await store.addPhoto(
        vault: mobileHomeRef,
        name: name,
        sha256: attachmentContentHash(bytes),
        bytes: bytes,
      );
      final other = wi265Jpeg(shade: 8);
      await store.addPhoto(
        vault: mobileHomeRef,
        name: 'IMG-20261129-101600.jpg',
        sha256: attachmentContentHash(other),
        bytes: other,
      );
      final rig = await pumpPhotoEditor(
        tester,
        offline: true,
        setup: (r) => r.serveNote(
          wi261TodayNote,
          title: wi261Today,
          body: _todayWith(attachmentMarkdown(name, photo.sha256)),
          role: 'daily',
        ),
        overrides: [unsentStoreProvider.overrideWithValue(store)],
      );
      final readsBeforeRestore = rig.attachmentReads.length;
      await tester.runAsync(
        () => rig.read(pendingSaveQueueProvider.notifier).restore(),
      );
      await rig.settleUntil(tester);
      return (
        rig: rig,
        photo: photo,
        bytes: bytes,
        readsBeforeRestore: readsBeforeRestore,
      );
    }

    testWidgets(
      'a restored queued photo that the note text names shows in its strip marked Waiting for nas',
      (tester) async {
        final r = await restored(tester);
        final rig = r.rig;
        expect(rig.queuedPhotos, hasLength(2), reason: 'both restored');

        final item = find.byKey(wi265ItemKey(r.photo.name));
        expect(shown(item), findsOneWidget);
        expect(_inItem(r.photo.name, r.photo.name), findsOneWidget);
        expect(_inItem(r.photo.name, wi265Waiting), findsOneWidget);
        // Its thumbnail is the stored bytes.
        final thumb = find.descendant(of: item, matching: find.byType(Image));
        expect(thumb, findsOneWidget);
        final image = tester.widget<Image>(thumb).image;
        expect(image, isA<MemoryImage>());
        expect((image as MemoryImage).bytes, r.bytes);
        // The queued photo the text does not name is not in this strip.
        expect(
          find.byKey(wi265ItemKey('IMG-20261129-101600.jpg')),
          findsNothing,
        );
        // The editor's image block for the note's own photo line reads the
        // server before the late restore() below (in the app the queue is
        // restored before runApp, so the first frame already has it). Only
        // reads after the restore count: the strip adds none.
        expect(
          rig.attachmentReads.length,
          r.readsBeforeRestore,
          reason: 'no server request once the photo is restored',
        );
      },
      variant: _ios,
    );

    testWidgets(
      'with unsent text the pill of the note of a restored queued photo reads Not saved to nas yet with 1 photo',
      (tester) async {
        final r = await restored(tester);
        final rig = r.rig;

        expect(
          rig.read(mobileSavePillSuffixProvider(wi261TodayNote)),
          ' · 1 photo',
        );
        await rig.editor.type(
          tester,
          '${rig.editor.fieldText(tester)}\nmore words',
        );
        await rig.editor.advance(tester, const Duration(milliseconds: 600));
        expect(_pill(tester), 'Not saved to nas yet · 1 photo');
      },
      variant: _ios,
    );

    testWidgets(
      'a restored queued photo is not in the strip or the pill of another note',
      (tester) async {
        final r = await restored(tester);
        final rig = r.rig;
        expect(shown(find.byKey(wi265ItemKey(r.photo.name))), findsOneWidget);

        expect(rig.read(mobileSavePillSuffixProvider(wi261TopicNote)), '');
        await rig.editor.editTopic(tester);
        await rig.settleUntil(tester);

        expect(rig.editor.field, findsOneWidget, reason: 'the topic editor');
        expect(shown(find.byKey(wi265ItemKey(r.photo.name))), findsNothing);
        expect(shown(find.text(wi265Waiting)), findsNothing);
        expect(rig.read(mobileSavePillSuffixProvider(wi261TopicNote)), '');
        expect(rig.queuedPhotos, hasLength(2), reason: 'still queued');

        // Back on Today the photo shows again.
        await rig.editor.selection.selectTab(MobileTab.today);
        await rig.settleUntil(tester);
        expect(shown(find.byKey(wi265ItemKey(r.photo.name))), findsOneWidget);
      },
      variant: _ios,
    );

    testWidgets(
      'a restored queued photo leaves the strip and the pill once it uploaded',
      (tester) async {
        final r = await restored(tester);
        final rig = r.rig;
        expect(shown(find.byKey(wi265ItemKey(r.photo.name))), findsOneWidget);

        rig.server.failure = null;
        await _pauseAndResume(tester, rig);
        await rig.settleUntil(tester, () => rig.queuedPhotos.isEmpty);

        expect(rig.queuedPhotos, isEmpty, reason: 'uploaded');
        expect(find.byKey(wi265ItemKey(r.photo.name)), findsNothing);
        expect(find.text(wi265Waiting), findsNothing);
        expect(rig.read(mobileSavePillSuffixProvider(wi261TodayNote)), '');
      },
      variant: _ios,
    );
  });

  group('AC5 AC6 photos added while the editor moves on', () {
    testWidgets(
      'the editor moving to another note while a photo is queued inserts nothing and takes the photo out of the queue',
      (tester) async {
        final store = _Wi265GatedStore(gated: true);
        final rig = await pumpPhotoEditor(
          tester,
          overrides: [unsentStoreProvider.overrideWithValue(store)],
        );
        final todayBefore = rig.editor.fieldText(tester);
        rig.picker.answers[PhotoSource.library] = [wi265Jpeg(shade: 1)];

        await rig.tapAddPhoto(tester);
        await tester.tap(shown(find.byKey(wi265LibraryKey)));
        await rig.settleUntil(tester, () => store.entered);
        expect(store.entered, isTrue, reason: 'the photo is being queued');

        // The person opens the topic note meanwhile.
        await rig.editor.editTopic(tester);
        final topicText = rig.editor.fieldText(tester);
        store.gate.complete();
        await rig.settleUntil(tester, null, 20);
        await rig.settleUntil(tester, null, 20);

        expect(rig.queuedPhotos, isEmpty, reason: 'the photo left the queue');
        expect((await store.load()).photos, isEmpty);
        expect(rig.uploads, isEmpty, reason: 'nothing uploads');
        expect(rig.editor.fieldText(tester), topicText);
        expect(rig.editor.fieldText(tester), isNot(contains('![IMG-')));
        expect(rig.read(notePhotosProvider), isEmpty);
        expect(rig.editor.savedBodies(wi261TodayNote), isEmpty);
        expect(rig.editor.savedBodies(wi261TopicNote), isEmpty);
        expect(rig.read(mobileSavePillSuffixProvider(wi261TodayNote)), '');

        // Back on Today the field is as it was.
        await rig.editor.selection.selectTab(MobileTab.today);
        await rig.settleUntil(tester);
        expect(rig.editor.fieldText(tester), todayBefore);
      },
      variant: _ios,
    );

    testWidgets(
      'the open note staying put while a photo is queued still takes the line',
      (tester) async {
        final store = _Wi265GatedStore(gated: true);
        final rig = await pumpPhotoEditor(
          tester,
          offline: true,
          overrides: [unsentStoreProvider.overrideWithValue(store)],
        );
        rig.picker.answers[PhotoSource.library] = [wi265Jpeg(shade: 1)];

        await rig.tapAddPhoto(tester);
        await tester.tap(shown(find.byKey(wi265LibraryKey)));
        await rig.settleUntil(tester, () => store.entered);
        store.gate.complete();
        await rig.settleUntil(tester, () => rig.queuedPhotos.isNotEmpty);
        await rig.settleUntil(tester, null, 10);

        expect(rig.queuedPhotos.single.name, wi265Name1);
        expect(rig.editor.fieldText(tester), contains('![$wi265Name1]('));
        expect(shown(find.byKey(wi265ItemKey(wi265Name1))), findsOneWidget);
      },
      variant: _ios,
    );
  });

  group('AC5 AC6 a store that fails on a later photo', () {
    testWidgets(
      'a store that fails on the second photo keeps the first in the field the strip and the queue',
      (tester) async {
        final store = _Wi265GatedStore(failOn: 2);
        final rig = await pumpPhotoEditor(
          tester,
          offline: true,
          overrides: [unsentStoreProvider.overrideWithValue(store)],
        );
        final first = wi265Jpeg(shade: 1);
        rig.picker.answers[PhotoSource.library] = [first, wi265Jpeg(shade: 2)];

        await rig.tapAddPhoto(tester);
        await tester.tap(shown(find.byKey(wi265LibraryKey)));
        await rig.settleUntil(tester, () => rig.queuedPhotos.isNotEmpty);
        await rig.settleUntil(tester, null, 10);

        expect([for (final p in rig.queuedPhotos) p.name], [wi265Name1]);
        final text = rig.editor.fieldText(tester);
        expect(text.split('![IMG-'), hasLength(2), reason: 'one line');
        expect(text, contains('![$wi265Name1]('));
        expect(shown(find.byKey(wi265ItemKey(wi265Name1))), findsOneWidget);
        expect(_inItem(wi265Name1, wi265Waiting), findsOneWidget);
        expect(find.byKey(wi265ItemKey(wi265Name2)), findsNothing);
        expect(
          rig.read(mobileSavePillSuffixProvider(wi261TodayNote)),
          ' · 1 photo',
        );
        expect(find.byKey(wi265SheetKey), findsNothing);
      },
      variant: _ios,
    );
  });
  group(
    'AC5 AC6 AC7 AC8 virtual Today becomes its Daily note during the add',
    () {
      testWidgets(
        'typing on virtual Today and adding a photo whose pick lands after the create keeps the line in the Daily note and shows the photo in its strip and pill',
        (tester) async {
          final store = _Wi265GatedStore(gated: true);
          final typed = 'Starter at 9am:';
          final rig = await pumpPhotoEditor(
            tester,
            todayNote: false,
            overrides: [unsentStoreProvider.overrideWithValue(store)],
            setup: (r) => r
              ..serveCreate(wi261CreatedNote, title: wi261Today, body: typed)
              ..serveSave(wi261CreatedNote),
          );
          await rig.editor.type(tester, typed);
          expect(
            rig.editor.selection.state.todayNoteId,
            isNot(wi261CreatedNote),
            reason: 'the create is not sent yet',
          );
          rig.picker.answers[PhotoSource.library] = [wi265Jpeg(shade: 1)];
          rig.server.holdAttachmentUploads = true;

          // The press is on virtual Today; the photo waits in the store.
          await rig.tapAddPhoto(tester);
          await tester.tap(shown(find.byKey(wi265LibraryKey)));
          await rig.settleUntil(tester, () => store.entered);
          expect(store.entered, isTrue, reason: 'the photo is being queued');

          // The first edit's create lands meanwhile.
          await rig.editor.advance(tester, const Duration(milliseconds: 600));
          await rig.settleUntil(
            tester,
            () => rig.editor.selection.state.todayNoteId == wi261CreatedNote,
          );
          expect(rig.editor.selection.state.todayNoteId, wi261CreatedNote);
          store.gate.complete();
          await rig.settleUntil(tester, () => rig.uploads.isNotEmpty);
          await rig.settleUntil(tester, null, 10);

          expect(rig.uploads.single.url.queryParameters['name'], wi265Name1);
          final line = '![$wi265Name1](';
          expect(rig.editor.fieldText(tester), contains(typed));
          expect(rig.editor.fieldText(tester), contains(line));
          expect(shown(find.byKey(wi265ItemKey(wi265Name1))), findsOneWidget);
          expect(_inItem(wi265Name1, wi265Name1), findsOneWidget);
          expect(
            rig.read(mobileSavePillSuffixProvider(wi261CreatedNote)),
            ' · 1 photo',
          );
          expect(
            [for (final p in rig.read(notePhotosProvider)) p.noteId],
            [wi261CreatedNote],
          );
          // The line is saved to the Daily note.
          await rig.editor.advance(tester, const Duration(milliseconds: 600));
          await rig.settleUntil(
            tester,
            () => rig.editor.savedBodies(wi261CreatedNote).isNotEmpty,
          );
          expect(rig.editor.savedBodies(wi261CreatedNote).last, contains(line));
        },
        variant: _ios,
      );
    },
  );
}
