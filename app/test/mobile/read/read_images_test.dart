// WI #260 (B3) AC11, AC12 (Spec #248 Req 36; D6; ruling Q1 image source;
// pack 260 image block, file row): an inline image Attachment loads
// through `inlineImageSourceProvider` (by default the hosted attachments
// route with the access token, as bytes, never a native loader), with the
// "objects/IMG_2041.jpg · photo" placeholder while loading and "Couldn't
// load" with "Retry" on failure; an overridden source is what shows, with
// its status label. Any other Attachment is a file row with name and size
// and no image fetch.
import 'dart:async';
import 'dart:convert';
import 'dart:math';
import 'dart:typed_data';

import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:open_memex_app/src/state/mobile/inline_image_source.dart';
import 'package:open_memex_app/src/vault_access/attachments_access.dart';

import '../../support/fake_vault_server.dart';
import '../../support/font_fetch_hold.dart';
import '../../support/mobile_pump.dart';
import '../../support/mobile_read_rig.dart';
import '../../support/mobile_shell_rig.dart';

final _ios = TargetPlatformVariant.only(TargetPlatform.iOS);

/// The `Image` the image block of [readImageName] shows.
Finder _image() => find.descendant(
  of: find.byKey(readImageKey(readImageName)),
  matching: find.byType(Image),
);

void main() {
  holdFontFetches();

  group('AC11 inline images', () {
    testWidgets(
      'an inline image loads through the attachments route with the access token',
      (tester) async {
        final rig = await pumpMobileRead(tester);
        await rig.openNote(tester, photoNoteId);

        final gets = rig.attachmentGets(readImagePath);
        expect(gets, hasLength(1));
        expect(gets.single.headers['authorization'], 'Bearer $fakeServerToken');
        expect(gets.single.url.path, contains('/vaults/$mobileVaultName/'));

        expect(shown(find.byKey(readImageKey(readImageName))), findsOneWidget);
        final image = tester.widget<Image>(_image());
        expect(image.image, isA<MemoryImage>(), reason: 'bytes, D6');
        expect((image.image as MemoryImage).bytes, readImageBytes);
        expect(find.text(readImagePlaceholder), findsNothing);
        expect(find.text("Couldn't load"), findsNothing);
      },
      variant: _ios,
    );

    testWidgets(
      'while loading the image block shows the placeholder with the file path',
      (tester) async {
        final rig = await pumpMobileRead(tester);
        rig.server.holdAttachmentDownloads = true;
        await rig.openNote(tester, photoNoteId);

        expect(rig.attachmentGets(readImagePath), hasLength(1));
        final placeholder = shown(find.text(readImagePlaceholder));
        expect(placeholder, findsOneWidget);
        expect(
          find.descendant(
            of: find.byKey(readImageKey(readImageName)),
            matching: find.text(readImagePlaceholder),
          ),
          findsOneWidget,
        );
        expect(_image(), findsNothing);
        expect(find.text("Couldn't load"), findsNothing);
        expect(
          tester.getSize(find.byKey(readImageKey(readImageName))).height,
          moreOrLessEquals(236),
        );
      },
      variant: _ios,
    );

    testWidgets(
      'a failed image shows Couldnt load with Retry and Retry refetches once',
      (tester) async {
        final rig = await pumpMobileRead(tester, image: false);
        await rig.openNote(tester, photoNoteId);

        expect(rig.attachmentGets(readImagePath), hasLength(1));
        expect(shown(find.text("Couldn't load")), findsOneWidget);
        expect(shown(find.text('Retry')), findsOneWidget);
        expect(shown(find.byKey(readImageRetryKey)), findsOneWidget);
        expect(_image(), findsNothing);

        rig.server.putAttachment(
          mobileVaultName,
          readImagePath,
          readImageBytes,
        );
        await tapShown(tester, find.byKey(readImageRetryKey));

        expect(rig.attachmentGets(readImagePath), hasLength(2));
        expect(find.text("Couldn't load"), findsNothing);
        final image = tester.widget<Image>(_image());
        expect((image.image as MemoryImage).bytes, readImageBytes);
        expect(find.byKey(editorStandInKey(photoNoteId)), findsNothing);
      },
      variant: _ios,
    );

    testWidgets('two taps on Retry in one frame refetch once', (tester) async {
      final rig = await pumpMobileRead(tester, image: false);
      await rig.openNote(tester, photoNoteId);
      final retry = shown(find.byKey(readImageRetryKey));
      expect(retry, findsOneWidget);

      await tester.tap(retry);
      await tester.tap(retry);
      await tester.pump();
      await settleMobile(tester);

      expect(rig.attachmentGets(readImagePath), hasLength(2));
      expect(shown(find.byKey(readImageRetryKey)), findsOneWidget);
    }, variant: _ios);

    testWidgets(
      'bytes that are no picture show Couldnt load and Retry loads again',
      (tester) async {
        final loads = <Uint8List>[
          Uint8List.fromList(utf8.encode('this is not an image')),
          Uint8List.fromList(readImageBytes.toList()),
        ];
        var calls = 0;
        final rig = await pumpMobileRead(
          tester,
          overrides: [
            inlineImageSourceProvider.overrideWith(
              (ref, key) => InlineImageSource(
                load: () async => AttachmentBytes(loads[min(calls++, 1)]),
              ),
            ),
          ],
        );
        await rig.openNote(tester, photoNoteId);
        await settleMobile(tester);

        expect(calls, 1);
        expect(shown(find.text("Couldn't load")), findsOneWidget);
        expect(shown(find.byKey(readImageRetryKey)), findsOneWidget);
        expect(tester.takeException(), isNull, reason: 'reported nowhere else');

        await tapShown(tester, find.byKey(readImageRetryKey));
        await settleMobile(tester);

        expect(calls, 2, reason: 'Retry loaded once more');
        expect(find.text("Couldn't load"), findsNothing);
        expect(find.byKey(readImageRetryKey), findsNothing);
        final image = tester.widget<Image>(_image());
        expect((image.image as MemoryImage).bytes, loads[1]);
      },
      variant: _ios,
    );

    testWidgets(
      'two taps on Retry of an undecodable image in one frame load once',
      (tester) async {
        final loads = <Completer<AttachmentReadResult>>[];
        final rig = await pumpMobileRead(
          tester,
          overrides: [
            inlineImageSourceProvider.overrideWith(
              (ref, key) => InlineImageSource(
                load: () {
                  final load = Completer<AttachmentReadResult>();
                  loads.add(load);
                  return load.future;
                },
              ),
            ),
          ],
        );
        await rig.openNote(tester, photoNoteId);
        loads.single.complete(
          AttachmentBytes(Uint8List.fromList(utf8.encode('not an image'))),
        );
        await settleMobile(tester);
        final retry = shown(find.byKey(readImageRetryKey));
        expect(retry, findsOneWidget);

        await tester.tap(retry);
        await tester.tap(retry);
        await tester.pump();
        await settleMobile(tester);

        expect(loads, hasLength(2), reason: 'one more load, not two');
        expect(shown(find.text(readImagePlaceholder)), findsOneWidget);
      },
      variant: _ios,
    );

    testWidgets(
      'a path change while the first load is in flight loads the new path',
      (tester) async {
        const otherHash =
            'ef90120000000000000000000000000000000000000000000000000000000000';
        const otherPath = 'objects/ef/$otherHash/$readImageName';
        final pending = <String, Completer<AttachmentReadResult>>{};
        final calls = <String>[];
        final first = Uint8List.fromList(readImageBytes.toList());
        final second = Uint8List.fromList(readImageBytes.toList());
        final rig = await pumpMobileRead(
          tester,
          overrides: [
            inlineImageSourceProvider.overrideWith(
              (ref, key) => InlineImageSource(
                load: () {
                  calls.add(key.path);
                  return (pending[key.path] ??= Completer()).future;
                },
              ),
            ),
          ],
        );
        await rig.openNote(tester, photoNoteId);
        expect(calls, [readImagePath]);
        expect(shown(find.text(readImagePlaceholder)), findsOneWidget);

        rig.shell.typeUnsaved(
          photoNoteBody.replaceFirst(readImagePath, otherPath),
        );
        await settleMobile(tester);
        expect(calls, [readImagePath], reason: 'the first load is in flight');

        pending[readImagePath]!.complete(AttachmentBytes(first));
        await settleMobile(tester);

        expect(calls, [readImagePath, otherPath], reason: 'the new path loads');
        expect(
          shown(find.text(readImagePlaceholder)),
          findsOneWidget,
          reason: 'still loading the new path, no stale picture',
        );
        expect(_image(), findsNothing);

        pending[otherPath]!.complete(AttachmentBytes(second));
        await settleMobile(tester);

        expect(find.text(readImagePlaceholder), findsNothing);
        final image = tester.widget<Image>(_image());
        expect((image.image as MemoryImage).bytes, same(second));
        expect(calls, [readImagePath, otherPath]);
      },
      variant: _ios,
    );

    testWidgets(
      'an overridden image source is what the view shows with its status label and no hosted request',
      (tester) async {
        final keys = <InlineImageRef>[];
        final local = Uint8List.fromList(readImageBytes.toList());
        final rig = await pumpMobileRead(
          tester,
          overrides: [
            inlineImageSourceProvider.overrideWith((ref, key) {
              keys.add(key);
              return InlineImageSource(
                load: () async => AttachmentBytes(local),
                statusLabel: 'Waiting for nas',
              );
            }),
          ],
        );
        await rig.openNote(tester, photoNoteId);

        expect(keys, contains((noteId: photoNoteId, path: readImagePath)));
        expect(shown(find.text('Waiting for nas')), findsOneWidget);
        final image = tester.widget<Image>(_image());
        expect((image.image as MemoryImage).bytes, local);
        expect(rig.attachmentRequests(readImagePath), isEmpty);
      },
      variant: _ios,
    );

    testWidgets('each inline image extension loads as an image', (
      tester,
    ) async {
      final rig = await pumpMobileRead(tester);
      await rig.openNote(tester, photoNoteId);
      const names = ['a.png', 'b.jpg', 'c.jpeg', 'd.gif', 'e.webp'];
      for (final name in names) {
        rig.server.putAttachment(
          mobileVaultName,
          'objects/ab/$readImageHash/$name',
          readImageBytes,
        );
      }
      rig.shell.typeUnsaved(
        [for (final n in names) '![]($_dir/$n)'].join('\n\n'),
      );
      await settleMobile(tester);

      for (final name in names) {
        await rig.reveal(tester, find.byKey(readImageKey(name)));
        expect(
          rig.attachmentGets('objects/ab/$readImageHash/$name'),
          hasLength(1),
          reason: name,
        );
        expect(
          find.descendant(
            of: find.byKey(readImageKey(name)),
            matching: find.byType(Image),
          ),
          findsOneWidget,
          reason: name,
        );
      }
    }, variant: _ios);
  });

  group('AC12 file rows', () {
    testWidgets(
      'a non-image attachment shows a file row with its name and size and no image fetch',
      (tester) async {
        final rig = await pumpMobileRead(tester);
        await rig.openNote(tester, photoNoteId);

        expect(shown(find.text(readFileName)), findsOneWidget);
        expect(shown(find.text('PDF · 12 KB')), findsOneWidget);
        expect(rig.attachmentGets(readFilePath), isEmpty, reason: 'no fetch');
        expect(find.byKey(readImageKey(readFileName)), findsNothing);
        expect(
          tester.getTopLeft(shown(find.text(readFileName))).dy,
          greaterThan(
            tester.getTopLeft(find.byKey(readImageKey(readImageName))).dy,
          ),
          reason: 'body order',
        );
      },
      variant: _ios,
    );
  });
}

const _dir = 'objects/ab/$readImageHash';
