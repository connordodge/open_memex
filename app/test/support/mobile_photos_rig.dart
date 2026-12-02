// WI #265 (B8): the photos rig, on top of B4's `mobile_editor_rig.dart`
// (itself on A0's `mobile_pump.dart`). It pumps the Mobile app with "notes"
// open on "nas" at FakeClock 2026-11-30 09:00, Today's daily note served,
// the attachment routes served, a recording [Wi265Picker] behind
// `photoPickerProvider` and an in-memory durable unsent store, and drives
// "Add photo" through B5's accessory bar. It never edits other rigs,
// mobile_pump.dart or fake_vault_server.dart (it uses their hooks).
//
// Every image here is invented: small flat-colour JPEGs made with the
// `image` package.
import 'dart:typed_data';

import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:image/image.dart' as img;
import 'package:material_ui/material_ui.dart';
import 'package:open_memex_app/src/editor/attachment_ref.dart';
import 'package:open_memex_app/src/state/mobile/photo_picker.dart';
import 'package:open_memex_app/src/state/mobile/unsent_store.dart';
import 'package:open_memex_app/src/state/pending_saves.dart';

import 'fake_vault_server.dart';
import 'mobile_editor_rig.dart';
import 'mobile_pump.dart';
import 'mobile_shell_rig.dart' show shown;

// ------------------------------------------------------------------ keys

/// B5's add-photo button in the accessory bar.
const wi265AddPhotoKey = Key('mobile-accessory-photo');

/// Pack 265 Keys of the A1.2 sheet.
const wi265SheetKey = Key('mobile-photo-sheet');
const wi265CameraKey = Key('mobile-photo-camera');
const wi265LibraryKey = Key('mobile-photo-library');
const wi265CancelKey = Key('mobile-photo-cancel');

/// Pack 255 Keys: the strip item of photo [name], and its status mark.
Key wi265ItemKey(String name) => Key('mobile-photo-$name');
Key wi265MarkKey(String name) => Key('mobile-photo-mark-$name');

/// A4.4 / pack 255 copy for the server "nas".
const wi265Waiting = 'Waiting for nas';
const wi265Held = "Couldn't upload";

/// The A1.2 sheet's copy.
const wi265SheetTitle = 'Add photos at the caret';
const wi265TakePhoto = 'Take photo';
const wi265ChooseLibrary = 'Choose from library';
const wi265Cancel = 'Cancel';

/// The names the rig's FakeClock (2026-11-30 09:00:00) gives the first
/// three photos of one second.
const wi265Name1 = 'IMG-20261130-090000.jpg';
const wi265Name2 = 'IMG-20261130-090000-2.jpg';
const wi265Name3 = 'IMG-20261130-090000-3.jpg';

// ---------------------------------------------------------------- images

/// A small invented JPEG: [width]x[height], flat colour [shade] (each shade
/// a different picture, so a different content hash).
Uint8List wi265Jpeg({int width = 64, int height = 48, int shade = 0}) {
  final image = img.Image(width: width, height: height);
  img.fill(
    image,
    color: img.ColorRgb8(
      (40 + shade * 53) % 256,
      (90 + shade * 31) % 256,
      (160 + shade * 17) % 256,
    ),
  );
  return img.encodeJpg(image, quality: 90);
}

/// The JPEG markers of [jpeg] from SOI up to (and with) SOS, in order
/// (`0xFFD8`, `0xFFE0`, ...). Fails when [jpeg] is not a JPEG.
List<int> wi265JpegMarkers(Uint8List jpeg) {
  expect(jpeg.length, greaterThan(4));
  expect(jpeg[0], 0xFF, reason: 'SOI');
  expect(jpeg[1], 0xD8, reason: 'SOI');
  final markers = <int>[0xFFD8];
  var i = 2;
  while (i + 4 <= jpeg.length) {
    expect(jpeg[i], 0xFF, reason: 'a marker at $i');
    final marker = 0xFF00 | jpeg[i + 1];
    markers.add(marker);
    if (marker == 0xFFDA) break; // SOS: entropy-coded data follows.
    final length = (jpeg[i + 2] << 8) | jpeg[i + 3];
    i += 2 + length;
  }
  return markers;
}

/// The payload of every segment with [marker] in [jpeg] before SOS.
List<Uint8List> wi265JpegSegments(Uint8List jpeg, int marker) {
  final out = <Uint8List>[];
  var i = 2;
  while (i + 4 <= jpeg.length) {
    final m = 0xFF00 | jpeg[i + 1];
    if (m == 0xFFDA) break;
    final length = (jpeg[i + 2] << 8) | jpeg[i + 3];
    if (m == marker) {
      out.add(Uint8List.sublistView(jpeg, i + 4, i + 2 + length));
    }
    i += 2 + length;
  }
  return out;
}

// ----------------------------------------------------------------- picker

/// A recording [PhotoPicker]: each [pick] is recorded in [asked] and
/// answers the photos queued for its source in [answers] (empty when none:
/// a cancelled pick).
class Wi265Picker implements PhotoPicker {
  final List<PhotoSource> asked = [];
  final Map<PhotoSource, List<Uint8List>> answers = {};

  @override
  Future<List<Uint8List>> pick(PhotoSource source) async {
    asked.add(source);
    return answers[source] ?? const [];
  }
}

// -------------------------------------------------------------------- rig

/// A pumped Mobile app with the photos seams in place.
class PhotoRig {
  PhotoRig(this.editor, this.picker, this.store);

  final EditorRig editor;
  final Wi265Picker picker;
  final InMemoryUnsentStore store;

  FakeVaultServer get server => editor.server;
  T read<T>(ProviderListenable<T> provider) => editor.read(provider);

  /// The queued photos.
  List<UnsentPhoto> get queuedPhotos =>
      read(pendingSaveQueueProvider.notifier).photos;

  /// Every upload (`POST /attachments`) the server saw.
  List<http.Request> get uploads => [
    for (final r in server.requests)
      if (r.method == 'POST' && r.url.path.endsWith('/api/v1/attachments')) r,
  ];

  /// Every attachment read (`GET|HEAD /attachments/...`) the server saw.
  List<http.Request> get attachmentReads => [
    for (final r in server.requests)
      if (r.method != 'POST' && r.url.path.contains('/api/v1/attachments/')) r,
  ];

  /// Lets real-async work (isolates, store writes, requests) land, up to
  /// [rounds] times, until [done] holds (or once more when null).
  Future<void> settleUntil(
    WidgetTester tester, [
    bool Function()? done,
    int rounds = 60,
  ]) async {
    for (var i = 0; i < rounds; i++) {
      await settleMobile(tester);
      if (done == null || done()) return;
    }
  }

  /// Taps B5's add-photo button (the keyboard must be up) and lets the
  /// sheet open.
  Future<void> tapAddPhoto(WidgetTester tester) async {
    // TEST-CHANGE (#298): eight bar buttons now; with the fallback test font
    // "Done" is 96 wide and the scrolled bar puts Add photo under it (with
    // the shipped fonts all eight fit, #298 AC7). Scroll it into view.
    await tester.ensureVisible(find.byKey(wi265AddPhotoKey));
    await tester.pump();
    final button = shown(find.byKey(wi265AddPhotoKey));
    expect(button, findsOneWidget, reason: 'the add photo button is shown');
    await tester.tap(button);
    await settleMobile(tester);
  }

  /// Taps B5's add-photo button and checks that the A1.2 sheet opened.
  Future<void> openSheet(WidgetTester tester) async {
    await tapAddPhoto(tester);
    expect(
      find.byKey(wi265SheetKey),
      findsOneWidget,
      reason: 'Add photo opens the sheet',
    );
  }

  /// Adds the photos [photos] from [source] through the sheet: opens it,
  /// taps the source's action and waits until they are queued.
  Future<void> addPhotos(
    WidgetTester tester,
    List<Uint8List> photos, {
    PhotoSource source = PhotoSource.library,
  }) async {
    picker.answers[source] = photos;
    final before = queuedPhotos.length;
    final uploadsBefore = uploads.length;
    await tapAddPhoto(tester);
    expect(
      find.byKey(wi265SheetKey),
      findsOneWidget,
      reason: 'the sheet is open',
    );
    final action = shown(
      find.byKey(
        source == PhotoSource.camera ? wi265CameraKey : wi265LibraryKey,
      ),
    );
    expect(action, findsOneWidget, reason: 'the sheet action is shown');
    await tester.tap(action);
    await settleUntil(
      tester,
      () =>
          queuedPhotos.length + (uploads.length - uploadsBefore) >=
              before + photos.length &&
          find.byKey(wi265SheetKey).evaluate().isEmpty,
    );
    await settleMobile(tester);
  }

  /// The markdown line of queued or uploaded photo [name] with content
  /// [bytes].
  String markdownOf(String name, Uint8List bytes) =>
      attachmentMarkdown(name, attachmentContentHash(bytes));

  /// The stored bytes of queued photo [photo].
  Future<Uint8List?> bytesOf(WidgetTester tester, UnsentPhoto photo) async =>
      tester.runAsync<Uint8List?>(() => store.readPhotoBytes(photo));
}

/// Pumps the Mobile app with Today open in the editor (the keyboard up
/// unless [keyboardUp] is false), the attachment routes served, a
/// [Wi265Picker] and an [InMemoryUnsentStore]. [offline]: the server then
/// refuses every request (as unreachable). [todayNote] false: no daily note
/// exists yet, so Today is the virtual note. [overrides] come last.
Future<PhotoRig> pumpPhotoEditor(
  WidgetTester tester, {
  bool keyboardUp = true,
  bool offline = false,
  bool todayNote = true,
  MobileSize size = MobileSize.iPhone,
  double? textScale,
  Wi261Setup? setup,
  List<Override> overrides = const [],
}) async {
  final picker = Wi265Picker();
  final store = InMemoryUnsentStore();
  final rig = await pumpEditorApp(
    tester,
    todayNote: todayNote,
    size: size,
    textScale: textScale,
    setup: (routes) {
      routes.server.serveAttachments(mobileVaultName);
      setup?.call(routes);
    },
    overrides: [
      photoPickerProvider.overrideWithValue(picker),
      unsentStoreProvider.overrideWithValue(store),
      ...overrides,
    ],
  );
  if (offline) rig.server.failure = FakeServerFailure.refused;
  if (keyboardUp) await rig.keyboardUp(tester);
  return PhotoRig(rig, picker, store);
}
