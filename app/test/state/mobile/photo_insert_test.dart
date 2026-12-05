// WI #265 (B8) AC4, AC5, AC6 (Spec #248 Req 51, 52; rulings D10, D11,
// D19): adding picked photos to a note.
//
// - AC4: names `IMG-<yyyyMMdd-HHmmss>[-<n>].jpg` from `clockProvider` in
//   local time; the next ones in the same second get `-2`, `-3`.
// - AC5: two picked photos go on their own lines after the caret's line, in
//   pick order, each `attachmentMarkdown(name, attachmentContentHash(bytes))`
//   of the prepared bytes, placed by `planAttachmentInsert` (R12), written
//   to the field's controller (text and selection, D19); the caret's line is
//   never split.
// - AC6: each photo's record and bytes file are in the durable store before
//   `uploadQueuedPhoto` is first called for it, and the lines are inserted
//   before the upload finishes.
//
// A mobile container with "nas" saved and "notes" open on it, the real
// file store under the container's temp app-support dir, FakeVaultServer
// behind mobile_pump's router. Invented images only.
import 'dart:async';
import 'dart:io';
import 'dart:typed_data';

import 'package:flutter/widgets.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:image/image.dart' as img;
import 'package:open_memex_app/src/db.dart' show Note;
import 'package:open_memex_app/src/editor/attachment_insert.dart';
import 'package:open_memex_app/src/editor/attachment_ref.dart';
import 'package:open_memex_app/src/state/app_support_dir.dart';
import 'package:open_memex_app/src/state/clock.dart';
import 'package:open_memex_app/src/state/editor_controller.dart';
import 'package:open_memex_app/src/state/mobile/photo_insert.dart';
import 'package:open_memex_app/src/state/mobile/prepare_photo.dart';
import 'package:open_memex_app/src/state/mobile/unsent_retry.dart';
import 'package:open_memex_app/src/state/mobile/unsent_store.dart';
import 'package:open_memex_app/src/state/pending_saves.dart';
import 'package:open_memex_app/src/state/tabs_state.dart';
import 'package:open_memex_app/src/state/today_state.dart';
import 'package:open_memex_app/src/state/vault_open_controller.dart';
import 'package:open_memex_app/src/state/vault_state.dart';
import 'package:open_memex_app/src/vault_access/attachments_access.dart';

import '../../support/fake_clock.dart';
import '../../support/fake_vault_server.dart';
import '../../support/hosted_harness.dart';
import '../../support/mobile_editor_rig.dart'
    show Wi261Routes, wi261Today, wi261CreatedNote;
import '../../support/mobile_photos_rig.dart';
import '../../support/mobile_pump.dart';

/// The note the photos go to (invented id).
const _note = '01M6B8PH0T0N0TE0000000B801';

/// A clock frozen at [at] (any time zone).
class _FixedClock implements AppClock {
  _FixedClock(this.at);

  final DateTime at;

  @override
  DateTime now() => at;

  @override
  Timer periodic(Duration interval, void Function(Timer timer) callback) =>
      throw UnimplementedError();

  @override
  Timer after(Duration delay, void Function() callback) =>
      throw UnimplementedError();
}

/// What the durable store held, on disk, when `uploadQueuedPhoto` was
/// called for photo [name].
typedef _UploadCall = ({String name, bool bytesOnDisk, bool recordOnDisk});

/// The retry driver with `uploadQueuedPhoto` recorded: each call checks the
/// store's folder on disk for the photo's bytes file and its record, then
/// uploads as usual.
class _RecordingRetry extends UnsentRetry {
  _RecordingRetry(super.ref, this.storeDir);

  final String storeDir;
  final List<_UploadCall> calls = [];

  @override
  Future<PhotoUploadResult> uploadQueuedPhoto(
    UnsentPhoto photo,
    AttachmentsAccess attachments,
  ) {
    final bytes = File(photo.bytesPath);
    var record = false;
    final dir = Directory(storeDir);
    if (dir.existsSync()) {
      for (final f in dir.listSync().whereType<File>()) {
        if (f.path.endsWith('.tmp')) continue;
        if (f.readAsStringSync().contains(photo.sha256)) record = true;
      }
    }
    calls.add((
      name: photo.name,
      bytesOnDisk: bytes.existsSync() && bytes.lengthSync() > 0,
      recordOnDisk: record,
    ));
    return super.uploadQueuedPhoto(photo, attachments);
  }
}

class _Rig {
  _Rig(this.mobile, this.nas, this.retry);

  final MobileRig mobile;
  final HostedServerFixture nas;
  final _RecordingRetry retry;

  ProviderContainer get c => mobile.container;
  FakeVaultServer get server => nas.server;
  PendingSaveQueue get queue => c.read(pendingSaveQueueProvider.notifier);
  UnsentStore get store => c.read(unsentStoreProvider);
  PhotoInsert get insert => c.read(photoInsertProvider);

  List<String> get uploads => [
    for (final r in server.requests)
      if (r.method == 'POST' && r.url.path.endsWith('/api/v1/attachments'))
        r.url.queryParameters['name'] ?? '',
  ];

  Future<void> settle() async {
    for (var i = 0; i < 8; i++) {
      await pumpEventQueue();
      await Future<void>.delayed(Duration.zero);
    }
  }

  /// Adds [picked] to [_note] through [controller]; completes once the
  /// lines are in (addPhotos never waits for an upload), then lets the
  /// uploads it started reach the server (an upload held there stays in
  /// flight; nothing reads the container after the test).
  Future<List<UnsentPhoto>> add(
    TextEditingController controller,
    List<Uint8List> picked, {
    PhotoInsertCheck? check,
    String noteId = _note,
  }) async {
    final before = uploads.length;
    final photos = await insert
        .addPhotos(
          noteId: noteId,
          controller: controller,
          picked: picked,
          check: check,
        )
        .timeout(const Duration(seconds: 30));
    for (var i = 0; i < 400; i++) {
      if (uploads.length - before >= photos.length) break;
      await Future<void>.delayed(const Duration(milliseconds: 5));
    }
    await settle();
    return photos;
  }
}

/// A mobile container with "nas" saved and "notes" open on it, the
/// attachment routes served, the clock at [clock] (2026-11-30 09:00:00 by
/// default) and [_RecordingRetry] behind `unsentRetryProvider`.
Future<_Rig> _rig({
  FakeClock? clock,
  List<Override> overrides = const [],
}) async {
  final nas = mobileServer();
  nas.server.serveAttachments(mobileVaultName);
  late _RecordingRetry retry;
  final mobile = await mobileContainer(
    servers: [nas],
    recents: const [mobileHomeRef],
    lastVault: mobileHomeRef,
    clock: clock ?? FakeClock(DateTime(2026, 11, 30, 9)),
    overrides: [
      unsentRetryProvider.overrideWith((ref) {
        final dir = unsentStoreDirIn(ref.read(appSupportDirProvider));
        return retry = _RecordingRetry(ref, dir);
      }),
      ...overrides,
    ],
  );
  final c = mobile.container;
  c.listen(tabsProvider, (_, _) {});
  c.listen(editorControllerProvider, (_, _) {});
  final outcome = await c
      .read(vaultOpenControllerProvider)
      .openVault(mobileHomeRef);
  expect(outcome, isA<VaultOpened>());
  c.read(unsentRetryProvider);
  final rig = _Rig(mobile, nas, retry);
  // Registered after the container's own teardown, so it runs first: every
  // store write lands before the temp dir goes.
  addTearDown(() async {
    try {
      await rig.queue.flush().timeout(const Duration(seconds: 5));
    } on Object {
      // Nothing to wait on.
    }
  });
  return rig;
}

/// The real file store with its photo writes watched (review r1 F4-F6): the
/// 1-based [failOn]th `addPhoto` throws (the store cannot take it), [onAdd]
/// runs inside each call before it writes, [removed] lists the names of
/// the photos taken out again.
class _ProbeStore extends FileUnsentStore {
  _ProbeStore(super.directory, {this.failOn, this.onAdd});

  final int? failOn;
  final void Function()? onAdd;
  int addCalls = 0;
  final List<String> removed = [];

  @override
  Future<UnsentPhoto> addPhoto({
    required HostedVaultRef vault,
    required String name,
    required String sha256,
    required Uint8List bytes,
  }) {
    addCalls++;
    onAdd?.call();
    if (addCalls == failOn) throw StateError('disk full');
    return super.addPhoto(
      vault: vault,
      name: name,
      sha256: sha256,
      bytes: bytes,
    );
  }

  @override
  Future<void> removePhoto(UnsentPhoto photo) {
    removed.add(photo.name);
    return super.removePhoto(photo);
  }
}

/// Puts a [_ProbeStore] behind `unsentStoreProvider`, handed to [got].
Override _probeStore(
  void Function(_ProbeStore store) got, {
  int? failOn,
  void Function()? onAdd,
}) => unsentStoreProvider.overrideWith((ref) {
  final store = _ProbeStore(
    unsentStoreDirIn(ref.watch(appSupportDirProvider)),
    failOn: failOn,
    onAdd: onAdd,
  );
  got(store);
  return store;
});

/// The editor check of [_note] (as the Add photo flow builds it).
final _editorCheckProvider = Provider<PhotoInsertCheck>(
  (ref) => PhotoInsertCheck.editor(ref, _note),
);

/// A check whose `holds` answers [answers] one call at a time (the last
/// answer from then on), and whose `took` answers [tookAnswer] and records
/// the lines it is asked about in [tookLines].
// ignore: must_be_immutable
class _ScriptedCheck implements PhotoInsertCheck {
  _ScriptedCheck(this.answers, {this.tookAnswer = true});

  final List<bool> answers;
  final bool tookAnswer;
  int holdsCalls = 0;
  final List<List<String>> tookLines = [];

  @override
  bool Function() get holds => () {
    final i = holdsCalls < answers.length ? holdsCalls : answers.length - 1;
    holdsCalls++;
    return answers[i];
  };

  @override
  bool Function(List<String> lines) get took => (lines) {
    tookLines.add(lines);
    return tookAnswer;
  };
}

/// The text before and the text after the caret's [marker] `|`.
TextEditingController _field(String marked) {
  final caret = marked.indexOf('|');
  final text = marked.replaceFirst('|', '');
  return TextEditingController.fromValue(
    TextEditingValue(
      text: text,
      selection: TextSelection.collapsed(offset: caret),
    ),
  );
}

/// The virtual Today note of the rig's day, as Today opens it before the
/// first edit.
final _virtualToday = virtualTodayNote(wi261Today).id;

/// A real note of the vault titled [title] (invented id).
Note _realNote(String id, String title) => Note(
  id: id,
  title: title,
  contentMd: '',
  frontmatter: '{"role":"daily"}',
  version: 1,
  createdAt: 0,
  updatedAt: 0,
  tags: const [],
);

/// The editor check built as the Add photo flow builds it at the press on
/// virtual Today (its id captured before the pick).
PhotoInsertCheck _pressOnVirtualToday(_Rig rig) =>
    rig.c.read(Provider((ref) => PhotoInsertCheck.editor(ref, _virtualToday)));

/// Types into the virtual Today note the editor holds and sends the first
/// edit's create (answered with [wi261CreatedNote]); completes once the
/// editor holds that Daily note.
Future<void> _resolveVirtualToday(_Rig rig, String typed) async {
  Wi261Routes(rig.nas, FakeClock(DateTime(2026, 11, 30, 9)))
    ..serveCreate(wi261CreatedNote, title: wi261Today, body: typed)
    ..serveSave(wi261CreatedNote);
  final editor = rig.c.read(editorControllerProvider.notifier);
  editor.loadNote(virtualTodayNote(wi261Today));
  editor.onContentChanged(typed);
  editor.flushPendingSave();
  for (var i = 0; i < 400; i++) {
    if (editor.activeNoteId == wi261CreatedNote) break;
    await Future<void>.delayed(const Duration(milliseconds: 5));
  }
  expect(editor.activeNoteId, wi261CreatedNote, reason: 'the create landed');
}

/// [plan] applied to [body].
String _applied(String body, AttachmentInsertPlan plan) =>
    body.replaceRange(plan.start, plan.end, plan.replacement);

void main() {
  // WI #306 (ruling D18, Spec #299 Req 14): a photo added with the caret at
  // the end of the note ends its group with a line break and leaves the
  // caret on the new empty line, so the live-preview editor draws the
  // picture at once (the caret no longer touches the image line). Other
  // insert positions keep #265's plan (pinned in AC5 below).
  group('WI306 D18 a photo at the end of the note', () {
    test('a photo added with the caret at the end of the note ends with a line break and leaves the caret on the new empty line', () async {
      final rig = await _rig();
      rig.server.holdAttachmentUploads = true;
      final controller = _field('Starter at 9am:|');
      final seen = <String>[];
      controller.addListener(() {
        if (seen.isEmpty || seen.last != controller.text) {
          seen.add(controller.text);
        }
      });

      final photos = await rig.add(controller, [wi265Jpeg(shade: 1)]);
      expect(photos, hasLength(1), reason: 'one photo queued');

      final line = attachmentMarkdown(photos.single.name, photos.single.sha256);
      final text = 'Starter at 9am:\n\n$line\n';
      expect(controller.text, text);
      expect(controller.selection.isCollapsed, isTrue);
      expect(
        controller.selection.extentOffset,
        text.length,
        reason: 'the caret is on the new empty line',
      );
      expect(seen, hasLength(1), reason: 'one text change');
    });

    test('a photo added with the caret on an empty last line ends with a line break and leaves the caret on the new empty line', () async {
      final rig = await _rig();
      rig.server.holdAttachmentUploads = true;
      final controller = _field('Starter at 9am:\n|');

      final photos = await rig.add(controller, [wi265Jpeg(shade: 2)]);
      expect(photos, hasLength(1), reason: 'one photo queued');

      final line = attachmentMarkdown(photos.single.name, photos.single.sha256);
      final text = 'Starter at 9am:\n\n$line\n';
      expect(controller.text, text);
      expect(controller.selection.isCollapsed, isTrue);
      expect(controller.selection.extentOffset, text.length);
    });

    test('two photos added at the end of the note go on their own lines followed by one line break with the caret after it', () async {
      final rig = await _rig();
      rig.server.holdAttachmentUploads = true;
      final controller = _field('Feed the starter\nBake at noon|');
      final seen = <String>[];
      controller.addListener(() {
        if (seen.isEmpty || seen.last != controller.text) {
          seen.add(controller.text);
        }
      });

      final photos = await rig.add(controller, [
        wi265Jpeg(shade: 3),
        wi265Jpeg(shade: 4),
      ]);
      expect(photos, hasLength(2), reason: 'two photos queued');

      final a = attachmentMarkdown(photos[0].name, photos[0].sha256);
      final b = attachmentMarkdown(photos[1].name, photos[1].sha256);
      final text = 'Feed the starter\nBake at noon\n\n$a\n$b\n';
      expect(controller.text, text);
      expect(controller.selection.isCollapsed, isTrue);
      expect(controller.selection.extentOffset, text.length);
      expect(seen, hasLength(1), reason: 'one text change');
    });

    test('a photo added to an empty note is its line and a line break with the caret after it', () async {
      final rig = await _rig();
      rig.server.holdAttachmentUploads = true;
      final controller = _field('|');

      final photos = await rig.add(controller, [wi265Jpeg(shade: 5)]);
      expect(photos, hasLength(1), reason: 'one photo queued');

      final line = attachmentMarkdown(photos.single.name, photos.single.sha256);
      expect(controller.text, '$line\n');
      expect(controller.selection.isCollapsed, isTrue);
      expect(controller.selection.extentOffset, line.length + 1);
    });
  });

  group('AC4 photo names', () {
    test('names come from the clock in local time with -2 and -3 for the same second', () {
      final clock = FakeClock(DateTime(2026, 11, 30, 9, 15));
      final namer = PhotoNamer(clock);

      expect(namer.next(), 'IMG-20261130-091500.jpg');
      expect(namer.next(), 'IMG-20261130-091500-2.jpg');
      expect(namer.next(), 'IMG-20261130-091500-3.jpg');

      clock.advance(const Duration(seconds: 1));
      expect(namer.next(), 'IMG-20261130-091501.jpg', reason: 'a new second');
      expect(namer.next(), 'IMG-20261130-091501-2.jpg');
    });

    test('every date and time field is zero padded', () {
      final namer = PhotoNamer(FakeClock(DateTime(2026, 1, 5, 7, 8, 9)));
      expect(namer.next(), 'IMG-20260105-070809.jpg');
    });

    test('a UTC clock reading is named in local time', () {
      final utc = DateTime.utc(2026, 11, 30, 23, 45, 6);
      final local = utc.toLocal();
      String two(int n) => n.toString().padLeft(2, '0');
      final expected =
          'IMG-${local.year}${two(local.month)}${two(local.day)}-'
          '${two(local.hour)}${two(local.minute)}${two(local.second)}.jpg';

      expect(PhotoNamer(_FixedClock(utc)).next(), expected);
    });

    test('a clock that steps back names the photo by the earlier second', () {
      final clock = FakeClock(DateTime(2026, 11, 30, 9, 15));
      final namer = PhotoNamer(clock);
      expect(namer.next(), 'IMG-20261130-091500.jpg');
      expect(namer.next(), 'IMG-20261130-091500-2.jpg');

      clock.advance(const Duration(seconds: -1));
      expect(namer.next(), 'IMG-20261130-091459.jpg');
    });

    test('three photos picked at once are named in pick order and a later action in the same second goes on counting', () async {
      final rig = await _rig(clock: FakeClock(DateTime(2026, 11, 30, 9, 15)));
      rig.server.holdAttachmentUploads = true;
      final controller = _field('Starter at 9am:|\n');

      final first = await rig.add(controller, [
        wi265Jpeg(shade: 1),
        wi265Jpeg(shade: 2),
        wi265Jpeg(shade: 3),
      ]);
      final second = await rig.add(controller, [wi265Jpeg(shade: 4)]);

      expect(
        [for (final p in first) p.name],
        [
          'IMG-20261130-091500.jpg',
          'IMG-20261130-091500-2.jpg',
          'IMG-20261130-091500-3.jpg',
        ],
      );
      expect([for (final p in second) p.name], ['IMG-20261130-091500-4.jpg']);
    });
  });

  group('AC5 insertion', () {
    test('two photos picked with the caret on Starter at 9am go on two lines after it in pick order', () async {
      final rig = await _rig();
      rig.server.holdAttachmentUploads = true;
      const before = 'Feed the starter\nStarter at 9am:\nBake at noon\n';
      // The caret in the middle of the line: the line is never split.
      final controller = _field(
        'Feed the starter\nStarter| at 9am:\nBake at noon\n',
      );
      final a = wi265Jpeg(shade: 1);
      final b = wi265Jpeg(shade: 2, width: 80, height: 60);

      final photos = await rig.add(controller, [a, b]);

      expect([for (final p in photos) p.name], [wi265Name1, wi265Name2]);
      final preparedA = (await preparePhoto(a))!;
      final preparedB = (await preparePhoto(b))!;
      final lineA = attachmentMarkdown(
        wi265Name1,
        attachmentContentHash(preparedA),
      );
      final lineB = attachmentMarkdown(
        wi265Name2,
        attachmentContentHash(preparedB),
      );
      final plan = planAttachmentInsert(
        body: before,
        anchorLine: 1,
        lines: [lineA, lineB],
        daily: false,
      );
      expect(controller.text, _applied(before, plan));
      expect(
        controller.text,
        'Feed the starter\nStarter at 9am:\n\n$lineA\n$lineB\n\nBake at noon\n',
      );
      expect(controller.selection, TextSelection.collapsed(offset: plan.caret));
      expect(controller.text.split('\n'), contains('Starter at 9am:'));

      // The lines name what was queued: the prepared bytes' content hash.
      expect(photos[0].sha256, attachmentContentHash(preparedA));
      expect(photos[1].sha256, attachmentContentHash(preparedB));
      expect(await rig.store.readPhotoBytes(photos[0]), preparedA);
      expect(await rig.store.readPhotoBytes(photos[1]), preparedB);
      expect(photos.every((p) => p.vault == mobileHomeRef), isTrue);
    });

    test(
      'the lines go after the caret line and never into the middle of a word',
      () async {
        final rig = await _rig();
        rig.server.holdAttachmentUploads = true;
        final controller = _field('Sta|rter at 9am:');

        final photos = await rig.add(controller, [wi265Jpeg(shade: 5)]);
        expect(photos, hasLength(1), reason: 'one photo queued');

        final line = attachmentMarkdown(
          photos.single.name,
          photos.single.sha256,
        );
        final plan = planAttachmentInsert(
          body: 'Starter at 9am:',
          anchorLine: 0,
          lines: [line],
          daily: false,
        );
        // D18a: the group ends the person section, so a line break follows
        // it; the photo still goes after the caret line, not into the word.
        expect(controller.text, '${_applied('Starter at 9am:', plan)}\n');
        expect(controller.text, startsWith('Starter at 9am:\n'));
        expect(controller.text, endsWith('$line\n'));
        expect(
          controller.selection.extentOffset,
          controller.text.length,
          reason: 'the caret goes on the new empty line, from mid-word too',
        );
      },
    );

    test(
      'with no caret the lines go at the end of the person section',
      () async {
        final rig = await _rig();
        rig.server.holdAttachmentUploads = true;
        const text = 'Starter at 9am:\nBake at noon\n';
        final controller = TextEditingController(text: text)
          ..selection = const TextSelection.collapsed(offset: -1);

        final photos = await rig.add(controller, [wi265Jpeg(shade: 6)]);
        expect(photos, hasLength(1), reason: 'one photo queued');

        final line = attachmentMarkdown(
          photos.single.name,
          photos.single.sha256,
        );
        final plan = planAttachmentInsert(
          body: text,
          anchorLine: null,
          lines: [line],
          daily: false,
        );
        // D18a: the group ends the person section, so a line break follows.
        expect(controller.text, '${_applied(text, plan)}\n');
        expect(controller.text, startsWith(text));
        expect(controller.text, endsWith('$line\n'));
        expect(
          controller.selection.extentOffset,
          controller.text.length,
          reason: 'with no caret the caret still lands on the new empty line',
        );
      },
    );

    test('the insert is one write of the controller value', () async {
      final rig = await _rig();
      rig.server.holdAttachmentUploads = true;
      final controller = _field('Starter at 9am:|\n');
      final seen = <String>[];
      controller.addListener(() {
        if (seen.isEmpty || seen.last != controller.text) {
          seen.add(controller.text);
        }
      });

      final photos = await rig.add(controller, [
        wi265Jpeg(shade: 1),
        wi265Jpeg(shade: 2),
      ]);

      expect(seen, hasLength(1), reason: 'both lines land in one text change');
      for (final p in photos) {
        expect(seen.single, contains(attachmentMarkdown(p.name, p.sha256)));
      }
    });

    test('picking nothing inserts nothing and queues nothing', () async {
      final rig = await _rig();
      final controller = _field('Starter at 9am:|\n');

      final photos = await rig.add(controller, const []);

      expect(photos, isEmpty);
      expect(controller.text, 'Starter at 9am:\n');
      expect(rig.queue.photos, isEmpty);
      expect(rig.retry.calls, isEmpty);
      expect(rig.uploads, isEmpty);
    });

    test('a picked file that is not an image is skipped and the others are inserted', () async {
      final rig = await _rig();
      rig.server.holdAttachmentUploads = true;
      final controller = _field('Starter at 9am:|\n');

      final photos = await rig.add(controller, [
        Uint8List.fromList([1, 2, 3, 4]),
        wi265Jpeg(shade: 7),
      ]);

      expect(photos, hasLength(1));
      expect(rig.queue.photos, hasLength(1));
      final line = attachmentMarkdown(photos.single.name, photos.single.sha256);
      final plan = planAttachmentInsert(
        body: 'Starter at 9am:\n',
        anchorLine: 0,
        lines: [line],
        daily: false,
      );
      expect(controller.text, _applied('Starter at 9am:\n', plan));
      expect(photos.single.name, wi265Name1, reason: 'named after the skip');
    });

    test('the queued bytes are the prepared JPEG with no EXIF', () async {
      final rig = await _rig();
      rig.server.holdAttachmentUploads = true;
      // A picked photo carrying EXIF (orientation 6 and GPS).
      final source = img.Image(width: 120, height: 80);
      source.exif.imageIfd.orientation = 6;
      source.exif.gpsIfd.setGpsLocation(latitude: 12.5, longitude: 65.5);
      final picked = img.encodeJpg(source);
      final controller = _field('Starter at 9am:|\n');

      final photos = await rig.add(controller, [picked]);
      expect(photos, hasLength(1), reason: 'one photo queued');

      final bytes = (await rig.store.readPhotoBytes(photos.single))!;
      expect(wi265JpegMarkers(bytes), isNot(contains(0xFFE1)));
      final decoded = img.decodeJpg(bytes)!;
      expect((decoded.width, decoded.height), (80, 120), reason: 'upright');
      expect(decoded.exif.gpsIfd.isEmpty, isTrue);
    });
  });

  group('AC6 durable before upload', () {
    test('each photo record and bytes file are on disk before uploadQueuedPhoto is first called for it', () async {
      final rig = await _rig();
      final controller = _field('Starter at 9am:|\n');

      final photos = await rig.add(controller, [
        wi265Jpeg(shade: 1),
        wi265Jpeg(shade: 2),
      ]);
      await rig.settle();

      expect(
        [for (final c in rig.retry.calls) c.name],
        [wi265Name1, wi265Name2],
        reason: 'one upload per photo, in pick order',
      );
      for (final call in rig.retry.calls) {
        expect(call.bytesOnDisk, isTrue, reason: '${call.name} bytes file');
        expect(call.recordOnDisk, isTrue, reason: '${call.name} record');
      }
      expect(photos, hasLength(2));
      // Online: both uploaded, so both left the queue.
      // Uploads finish in any order; the pick order is pinned by retry.calls.
      expect(rig.uploads, unorderedEquals([wi265Name1, wi265Name2]));
      expect(rig.queue.photos, isEmpty);
    });

    test('the markdown is inserted before the upload finishes', () async {
      final rig = await _rig();
      rig.server.holdAttachmentUploads = true;
      final controller = _field('Starter at 9am:|\n');

      final photos = await rig.add(controller, [wi265Jpeg(shade: 3)]);
      expect(photos, hasLength(1), reason: 'one photo queued');
      await rig.settle();

      final photo = photos.single;
      expect(
        controller.text,
        contains(attachmentMarkdown(photo.name, photo.sha256)),
      );
      expect(rig.uploads, [photo.name], reason: 'its upload is in flight');
      expect(rig.retry.calls, hasLength(1));
      expect(rig.queue.photos.single.bytesPath, photo.bytesPath);
      expect(
        rig.c.read(unsentPhotoStateProvider(photo.bytesPath)),
        UnsentPhotoState.waiting,
      );
    });

    test('with the server unreachable the photo stays queued with its line inserted', () async {
      final rig = await _rig();
      rig.server.failure = FakeServerFailure.refused;
      final controller = _field('Starter at 9am:|\n');

      final photos = await rig.add(controller, [wi265Jpeg(shade: 4)]);
      expect(photos, hasLength(1), reason: 'one photo queued');
      await rig.settle();

      final photo = photos.single;
      expect(
        controller.text,
        contains(attachmentMarkdown(photo.name, photo.sha256)),
      );
      expect(rig.retry.calls, hasLength(1));
      expect(rig.queue.photos.single.name, photo.name);
      final stored = await rig.store.load();
      expect([for (final p in stored.photos) p.name], [photo.name]);
      expect(
        rig.c.read(unsentPhotoStateProvider(photo.bytesPath)),
        UnsentPhotoState.waiting,
      );
    });
  });

  group('review r1 insert guards', () {
    /// Lets the removals the rollback started, and any upload that should
    /// not have started, land.
    Future<void> settled(_Rig rig) async {
      await rig.queue.flush();
      await rig.settle();
      await rig.queue.flush();
    }

    /// Nothing of the add is left: no queued photo (in the queue or the
    /// store), no upload asked for or seen, no strip photo.
    Future<void> expectNothingKept(_Rig rig) async {
      expect(rig.queue.photos, isEmpty, reason: 'the queue holds no photo');
      expect((await rig.store.load()).photos, isEmpty, reason: 'nor the store');
      expect(rig.retry.calls, isEmpty, reason: 'no upload was asked for');
      expect(rig.uploads, isEmpty, reason: 'no upload reached the server');
      expect(rig.c.read(notePhotosProvider), isEmpty, reason: 'no strip photo');
    }

    test('a check that does not hold after the photos are prepared queues nothing and inserts nothing', () async {
      late _ProbeStore probe;
      final rig = await _rig(overrides: [_probeStore((s) => probe = s)]);
      final controller = _field('Starter at 9am:|\n');
      final before = controller.text;
      final check = _ScriptedCheck([false]);

      final photos = await rig.add(controller, [
        wi265Jpeg(shade: 1),
      ], check: check);
      await settled(rig);

      expect(photos, isEmpty);
      expect(controller.text, before);
      expect(probe.addCalls, 0, reason: 'nothing was put in the store');
      expect(check.tookLines, isEmpty, reason: 'nothing was written');
      await expectNothingKept(rig);
    });

    test('a note switch while the photos are queued inserts nothing and takes the queued photos out again', () async {
      late _ProbeStore probe;
      final rig = await _rig(overrides: [_probeStore((s) => probe = s)]);
      final controller = _field('Starter at 9am:|\n');
      final before = controller.text;
      // The editor holds the note when the photos are prepared, and has
      // moved on by the time they are queued.
      final check = _ScriptedCheck([true, false]);

      final photos = await rig.add(controller, [
        wi265Jpeg(shade: 1),
        wi265Jpeg(shade: 2),
      ], check: check);
      await settled(rig);

      expect(photos, isEmpty);
      expect(controller.text, before, reason: 'the other note is untouched');
      expect(probe.addCalls, 2);
      expect(probe.removed, [wi265Name1, wi265Name2]);
      expect(check.tookLines, isEmpty, reason: 'nothing was written');
      await expectNothingKept(rig);
    });

    test('the open vault changing while the photos are queued inserts nothing and takes the queued photos out again', () async {
      late _ProbeStore probe;
      late _Rig rig;
      rig = await _rig(
        overrides: [
          _probeStore(
            (s) => probe = s,
            onAdd: () => rig.c.read(currentVaultProvider.notifier).state =
                const HostedVaultRef('invented-other-server', 'elsewhere'),
          ),
        ],
      );
      final controller = _field('Starter at 9am:|\n');
      final before = controller.text;

      final photos = await rig.add(controller, [wi265Jpeg(shade: 1)]);
      await settled(rig);

      expect(photos, isEmpty);
      expect(controller.text, before);
      expect(probe.removed, [wi265Name1]);
      await expectNothingKept(rig);
    });

    test(
      'the editor check does not hold when the editor shows no note',
      () async {
        late _ProbeStore probe;
        final rig = await _rig(overrides: [_probeStore((s) => probe = s)]);
        final controller = _field('Starter at 9am:|\n');
        final before = controller.text;
        expect(
          rig.c.read(editorControllerProvider.notifier).activeNoteId,
          isNull,
        );

        final photos = await rig.add(controller, [
          wi265Jpeg(shade: 1),
        ], check: rig.c.read(_editorCheckProvider));
        await settled(rig);

        expect(photos, isEmpty);
        expect(controller.text, before);
        expect(probe.addCalls, 0);
        await expectNothingKept(rig);
      },
    );

    test('a field that went before the write takes no line and the photos leave the queue', () async {
      late _ProbeStore probe;
      final rig = await _rig(overrides: [_probeStore((s) => probe = s)]);
      final controller = _field('Starter at 9am:|\n');
      // Done or Back disposed the editor and its field while the photos
      // were prepared; the note check itself still answers yes.
      controller.dispose();
      final check = _ScriptedCheck([true]);

      final photos = await rig.add(controller, [
        wi265Jpeg(shade: 1),
        wi265Jpeg(shade: 2),
      ], check: check);
      await settled(rig);

      expect(photos, isEmpty);
      expect(probe.addCalls, 2);
      expect(probe.removed, [wi265Name1, wi265Name2]);
      expect(check.tookLines, isEmpty, reason: 'the write was refused');
      await expectNothingKept(rig);
    });

    test('a note that did not take the written lines gets no photos and the queued ones leave the queue', () async {
      late _ProbeStore probe;
      final rig = await _rig(overrides: [_probeStore((s) => probe = s)]);
      final controller = _field('Starter at 9am:|\n');
      final check = _ScriptedCheck([true], tookAnswer: false);
      final a = wi265Jpeg(shade: 1);
      final b = wi265Jpeg(shade: 2);

      final photos = await rig.add(controller, [a, b], check: check);
      await settled(rig);

      expect(photos, isEmpty);
      final lineA = attachmentMarkdown(
        wi265Name1,
        attachmentContentHash((await preparePhoto(a))!),
      );
      final lineB = attachmentMarkdown(
        wi265Name2,
        attachmentContentHash((await preparePhoto(b))!),
      );
      expect(check.tookLines, [
        [lineA, lineB],
      ], reason: 'the note is asked about both lines in pick order');
      expect(probe.removed, [wi265Name1, wi265Name2]);
      await expectNothingKept(rig);
    });

    test('the editor check rolls the photos back when the note text does not name the written lines', () async {
      late _ProbeStore probe;
      final rig = await _rig(overrides: [_probeStore((s) => probe = s)]);
      final editor = rig.c.read(editorControllerProvider.notifier);
      editor.loadNote(virtualTodayNote('2026-11-30'));
      final check = rig.c.read(
        Provider((ref) => PhotoInsertCheck.editor(ref, editor.activeNoteId!)),
      );
      // No listener hands the field's text to the editor (a field that
      // went): the note never gets the lines.
      final controller = _field('Starter at 9am:|\n');

      final photos = await rig.add(controller, [
        wi265Jpeg(shade: 1),
      ], check: check);
      await settled(rig);

      expect(photos, isEmpty);
      expect(probe.addCalls, 1, reason: 'the editor held the note');
      expect(probe.removed, [wi265Name1]);
      expect(rig.c.read(editorControllerProvider).contentMd, isEmpty);
      await expectNothingKept(rig);
    });

    test('the editor check keeps the photos when the note text names the written lines', () async {
      final rig = await _rig();
      final editor = rig.c.read(editorControllerProvider.notifier);
      editor.loadNote(virtualTodayNote('2026-11-30'));
      final check = rig.c.read(
        Provider((ref) => PhotoInsertCheck.editor(ref, editor.activeNoteId!)),
      );
      final controller = _field('Starter at 9am:|\n');
      // The editor's field listener (D19) hands every write to the note.
      controller.addListener(() => editor.onContentChanged(controller.text));

      final photos = await rig.add(controller, [
        wi265Jpeg(shade: 1),
      ], check: check);
      await settled(rig);

      expect(photos, hasLength(1));
      expect(
        rig.c.read(editorControllerProvider).contentMd,
        contains(attachmentMarkdown(photos.single.name, photos.single.sha256)),
      );
      expect(rig.uploads, [wi265Name1]);
      expect(rig.c.read(notePhotosProvider), hasLength(1));
    });

    test(
      'a note that took the lines keeps its photos queued and uploads them',
      () async {
        final rig = await _rig();
        final controller = _field('Starter at 9am:|\n');
        final check = _ScriptedCheck([true]);

        final photos = await rig.add(controller, [
          wi265Jpeg(shade: 1),
          wi265Jpeg(shade: 2),
        ], check: check);
        await settled(rig);

        expect(photos, hasLength(2));
        expect(check.tookLines.single, hasLength(2));
        expect(rig.uploads, unorderedEquals([wi265Name1, wi265Name2]));
        expect(
          [for (final p in rig.c.read(notePhotosProvider)) p.noteId],
          [_note, _note],
        );
      },
    );

    test('a store that fails on the second photo keeps the first queued with its line in the field and uploaded', () async {
      late _ProbeStore probe;
      final rig = await _rig(
        overrides: [_probeStore((s) => probe = s, failOn: 2)],
      );
      rig.server.holdAttachmentUploads = true;
      final controller = _field('Starter at 9am:|\n');
      final a = wi265Jpeg(shade: 1);

      final photos = await rig.add(controller, [
        a,
        wi265Jpeg(shade: 2),
        wi265Jpeg(shade: 3),
      ]);
      await settled(rig);

      expect(
        [for (final p in photos) p.name],
        [wi265Name1],
        reason: 'only the photo queued before the failure is added',
      );
      expect(probe.addCalls, 2, reason: 'the third photo is never tried');
      final lineA = attachmentMarkdown(
        wi265Name1,
        attachmentContentHash((await preparePhoto(a))!),
      );
      expect(controller.text, contains(lineA));
      expect(
        controller.text.split('![IMG-'),
        hasLength(2),
        reason: 'one reference line, for the one queued photo',
      );
      // Queued, in the strip and sent.
      expect([for (final p in rig.queue.photos) p.name], [wi265Name1]);
      final strip = rig.c.read(notePhotosProvider);
      expect([for (final p in strip) p.photo.name], [wi265Name1]);
      expect(strip.single.noteId, _note);
      expect(rig.uploads, [wi265Name1]);
      expect([for (final c in rig.retry.calls) c.name], [wi265Name1]);
      expect(probe.removed, isEmpty, reason: 'nothing is rolled back');
    });

    test('a store that fails on the first photo inserts nothing and tries no other', () async {
      late _ProbeStore probe;
      final rig = await _rig(
        overrides: [_probeStore((s) => probe = s, failOn: 1)],
      );
      final controller = _field('Starter at 9am:|\n');
      final before = controller.text;

      final photos = await rig.add(controller, [
        wi265Jpeg(shade: 1),
        wi265Jpeg(shade: 2),
      ]);
      await settled(rig);

      expect(photos, isEmpty);
      expect(controller.text, before);
      expect(probe.addCalls, 1);
      await expectNothingKept(rig);
    });

    group('review r2 F3 virtual Today becomes its Daily note during the add', () {
      test('a press on virtual Today whose Daily note the editor holds by the insert keeps the photos and records them under the Daily note', () async {
        final rig = await _rig();
        final check = _pressOnVirtualToday(rig);
        expect(check.holds(), isFalse, reason: 'the editor shows no note yet');
        await _resolveVirtualToday(rig, 'Starter at 9am:\n');
        final editor = rig.c.read(editorControllerProvider.notifier);
        final controller = _field('Starter at 9am:|\n');
        controller.addListener(() => editor.onContentChanged(controller.text));

        final photos = await rig.add(
          controller,
          [wi265Jpeg(shade: 1)],
          check: check,
          noteId: _virtualToday,
        );
        await settled(rig);

        expect(photos, hasLength(1));
        final line = attachmentMarkdown(
          photos.single.name,
          photos.single.sha256,
        );
        expect(controller.text, contains(line));
        expect(rig.c.read(editorControllerProvider).contentMd, contains(line));
        expect(rig.uploads, [wi265Name1]);
        expect(
          [for (final p in rig.c.read(notePhotosProvider)) p.noteId],
          [wi261CreatedNote],
          reason: 'the photos are the Daily note, not the virtual one',
        );
        expect(
          rig.c.read(openNotePhotosProvider(wi261CreatedNote)),
          hasLength(1),
        );
        expect(rig.c.read(openNotePhotosProvider(_virtualToday)), isEmpty);
      });

      test('once the check holds the Daily note it keeps holding it', () async {
        final rig = await _rig();
        final check = _pressOnVirtualToday(rig);
        await _resolveVirtualToday(rig, 'typed');

        expect(check.holds(), isTrue);
        expect(check.holds(), isTrue);
      });

      test(
        'the virtual Today note still open is held as the press had it',
        () async {
          final rig = await _rig();
          final editor = rig.c.read(editorControllerProvider.notifier);
          editor.loadNote(virtualTodayNote(wi261Today));

          expect(_pressOnVirtualToday(rig).holds(), isTrue);
        },
      );

      test('a real note titled another date is not the Daily note virtual Today became', () async {
        final rig = await _rig();
        final editor = rig.c.read(editorControllerProvider.notifier);
        editor.loadNote(_realNote('01M6B8PH0T0N0TE0000000B802', '2026-11-29'));

        expect(_pressOnVirtualToday(rig).holds(), isFalse);
      });

      test('a real note whose title is not a date is not the Daily note virtual Today became', () async {
        final rig = await _rig();
        final editor = rig.c.read(editorControllerProvider.notifier);
        editor.loadNote(_realNote('01M6B8PH0T0N0TE0000000B802', 'Garden plan'));

        expect(_pressOnVirtualToday(rig).holds(), isFalse);
      });

      test(
        'the virtual Today note of another day is not the one the press was on',
        () async {
          final rig = await _rig();
          final editor = rig.c.read(editorControllerProvider.notifier);
          editor.loadNote(virtualTodayNote('2026-12-01'));

          expect(_pressOnVirtualToday(rig).holds(), isFalse);
        },
      );

      test('a virtual Today note of another day whose title reads the pressed day is still not the Daily note', () async {
        final rig = await _rig();
        final editor = rig.c.read(editorControllerProvider.notifier);
        editor.loadNote(virtualTodayNote('2026-12-01'));
        editor.onTitleChanged(wi261Today);
        expect(rig.c.read(editorControllerProvider).title, wi261Today);

        expect(_pressOnVirtualToday(rig).holds(), isFalse);
      });

      test('a press on a real note is not moved onto a Daily note titled the same day', () async {
        final rig = await _rig();
        final editor = rig.c.read(editorControllerProvider.notifier);
        editor.loadNote(_realNote(wi261CreatedNote, wi261Today));

        expect(rig.c.read(_editorCheckProvider).holds(), isFalse);
      });

      test('review r3 F4 photos added on virtual Today follow it onto the Daily note when the create resolves after the add returned', () async {
        final rig = await _rig();
        Wi261Routes(rig.nas, FakeClock(DateTime(2026, 11, 30, 9)))
          ..serveCreate(
            wi261CreatedNote,
            title: wi261Today,
            body: 'Starter at 9am:\n',
          )
          ..serveSave(wi261CreatedNote);
        final editor = rig.c.read(editorControllerProvider.notifier);
        editor.loadNote(virtualTodayNote(wi261Today));
        final controller = _field('Starter at 9am:|\n');
        controller.addListener(() => editor.onContentChanged(controller.text));

        final photos = await rig.add(
          controller,
          [wi265Jpeg(shade: 1)],
          check: _pressOnVirtualToday(rig),
          noteId: _virtualToday,
        );

        expect(photos, hasLength(1));
        expect(
          editor.activeNoteId,
          _virtualToday,
          reason: 'the create has not resolved yet',
        );
        expect(
          [for (final p in rig.c.read(notePhotosProvider)) p.noteId],
          [_virtualToday],
        );

        editor.flushPendingSave();
        for (var i = 0; i < 400; i++) {
          if (editor.activeNoteId == wi261CreatedNote) break;
          await Future<void>.delayed(const Duration(milliseconds: 5));
        }
        await rig.settle();

        expect(editor.activeNoteId, wi261CreatedNote);
        expect(
          [for (final p in rig.c.read(notePhotosProvider)) p.noteId],
          [wi261CreatedNote],
          reason: 'the strip photo is the Daily note now',
        );
        expect(
          rig.c.read(openNotePhotosProvider(wi261CreatedNote)),
          hasLength(1),
        );
        expect(rig.c.read(openNotePhotosProvider(_virtualToday)), isEmpty);
      });

      test('review r3 F4 photos added on virtual Today follow it onto the Daily note when the person left the note before the create landed', () async {
        final rig = await _rig();
        Wi261Routes(rig.nas, FakeClock(DateTime(2026, 11, 30, 9)))
          ..serveCreate(
            wi261CreatedNote,
            title: wi261Today,
            body: 'Starter at 9am:\n',
          )
          ..serveSave(wi261CreatedNote);
        final editor = rig.c.read(editorControllerProvider.notifier);
        editor.loadNote(virtualTodayNote(wi261Today));
        final controller = _field('Starter at 9am:|\n');
        controller.addListener(() => editor.onContentChanged(controller.text));
        await rig.add(
          controller,
          [wi265Jpeg(shade: 1)],
          check: _pressOnVirtualToday(rig),
          noteId: _virtualToday,
        );

        // Done before the create lands: the editor shows another note.
        editor.flushPendingSave();
        editor.loadNote(_realNote('01M6B8PH0T0N0TE0000000B802', '2026-11-29'));
        for (var i = 0; i < 400; i++) {
          final noteIds = [
            for (final p in rig.c.read(notePhotosProvider)) p.noteId,
          ];
          if (!noteIds.contains(_virtualToday)) break;
          await Future<void>.delayed(const Duration(milliseconds: 5));
        }
        await rig.settle();

        expect(
          [for (final p in rig.c.read(notePhotosProvider)) p.noteId],
          [wi261CreatedNote],
        );
        expect(
          rig.c.read(openNotePhotosProvider(wi261CreatedNote)),
          hasLength(1),
        );
      });

      test('a real note that is not the Daily note leaves the photos unqueued and the line out', () async {
        late _ProbeStore probe;
        final rig = await _rig(overrides: [_probeStore((s) => probe = s)]);
        final editor = rig.c.read(editorControllerProvider.notifier);
        editor.loadNote(_realNote('01M6B8PH0T0N0TE0000000B802', '2026-11-29'));
        final controller = _field('Starter at 9am:|\n');
        final before = controller.text;

        final photos = await rig.add(
          controller,
          [wi265Jpeg(shade: 1)],
          check: _pressOnVirtualToday(rig),
          noteId: _virtualToday,
        );
        await settled(rig);

        expect(photos, isEmpty);
        expect(controller.text, before);
        expect(probe.addCalls, 0);
        await expectNothingKept(rig);
      });
    });
  });
}
