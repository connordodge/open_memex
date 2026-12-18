// WI #377 (C7, Spec #349 R58, R59, TD11): the real export sinks, thinly.
//
// Desktop: `FilePicker.saveFile` (a fake answering with a path in a temp
// dir), then a dart:io write of exactly the bytes (file_picker 8 on macOS
// ignores `bytes`); a null path is a cancel and writes nothing.
// Phone: the bytes go to `<file name>` in a fresh subdirectory of the
// temporary directory (a test temp dir here), the injected share function
// gets that path and the caller's rect, and the file and its directory are
// gone afterwards, whether the share completed, was dismissed or failed.
// `mapExportSinkProvider` picks the sink by `appPlatformProvider`.
import 'dart:io';

import 'package:file_picker/file_picker.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:open_memex_app/src/state/app_platform.dart';
import 'package:open_memex_app/src/state/mind_map_export.dart';
import 'package:open_memex_app/src/state/mind_map_export_sink.dart';

import '../support/wi377_export_fakes.dart';

final _bytes = Uint8List.fromList([137, 80, 78, 71, 1, 2, 3, 4, 250, 0, 7]);

MapExportRequest _request({
  MapExportFormat format = MapExportFormat.png,
  Rect? origin,
}) => MapExportRequest(
  format: format,
  fileName: 'Trip to Lisbon.${format.extension}',
  dialogTitle: 'Export “Trip to Lisbon” as ${format.label}',
  bytes: _bytes,
  origin: origin,
);

/// One recorded share: the path, whether the file existed, its bytes, its
/// directory and the origin rect.
class _Share {
  _Share(this.path, this.existed, this.bytes, this.origin);

  final String path;
  final bool existed;
  final Uint8List? bytes;
  final Rect? origin;

  String get dir => File(path).parent.path;
}

void main() {
  late Directory temp;
  setUp(() => temp = Directory.systemTemp.createTempSync('wi377_sink'));
  tearDown(() {
    if (temp.existsSync()) temp.deleteSync(recursive: true);
  });

  group('desktop sink (AC 15)', () {
    test(
      'the desktop sink writes exactly the bytes to the chosen path',
      () async {
        final picker = installWi377SaveFilePicker();
        final path = '${temp.path}/Trip to Lisbon.png';
        picker.savePaths.add(path);
        final outcome = await DesktopMapExportSink().save(_request());

        expect(picker.saveCalls, hasLength(1));
        final call = picker.saveCalls.single;
        expect(call.dialogTitle, 'Export “Trip to Lisbon” as PNG');
        expect(call.fileName, 'Trip to Lisbon.png');
        expect(call.type, FileType.custom);
        expect(call.allowedExtensions, ['png']);
        expect(File(path).existsSync(), isTrue, reason: 'written with dart:io');
        expect(File(path).readAsBytesSync(), _bytes);
        expect(outcome, isA<MapExportExported>());
        expect((outcome as MapExportExported).path, path);
      },
    );

    test('the desktop sink offers pdf for a pdf export', () async {
      final picker = installWi377SaveFilePicker();
      final path = '${temp.path}/Trip to Lisbon.pdf';
      picker.savePaths.add(path);
      final outcome = await DesktopMapExportSink().save(
        _request(format: MapExportFormat.pdf),
      );
      final call = picker.saveCalls.single;
      expect(call.dialogTitle, 'Export “Trip to Lisbon” as PDF');
      expect(call.fileName, 'Trip to Lisbon.pdf');
      expect(call.type, FileType.custom);
      expect(call.allowedExtensions, ['pdf']);
      expect(File(path).readAsBytesSync(), _bytes);
      expect((outcome as MapExportExported).path, path);
    });

    test('a cancelled save dialog writes nothing and is cancelled', () async {
      final picker = installWi377SaveFilePicker(); // answers null
      final outcome = await DesktopMapExportSink().save(_request());
      expect(picker.saveCalls, hasLength(1), reason: 'the dialog was shown');
      expect(outcome, isA<MapExportCancelled>());
      expect(temp.listSync(), isEmpty, reason: 'no file written');
    });

    test('a failed write throws out of the desktop sink', () async {
      final picker = installWi377SaveFilePicker();
      // A directory that does not exist: the write fails.
      picker.savePaths.add('${temp.path}/missing/Trip to Lisbon.png');
      await expectLater(
        DesktopMapExportSink().save(_request()),
        throwsA(isA<FileSystemException>()),
      );
    });
  });

  group('phone sink (AC 16)', () {
    late List<_Share> shares;
    MapShareFunction share(MapShareResult result, {Object? error}) =>
        (path, {origin}) async {
          final f = File(path);
          shares.add(
            _Share(
              path,
              f.existsSync(),
              f.existsSync() ? f.readAsBytesSync() : null,
              origin,
            ),
          );
          if (error != null) throw error;
          return result;
        };

    setUp(() => shares = []);

    test(
      'the phone sink shares the bytes as the file name and cleans up',
      () async {
        const origin = Rect.fromLTWH(340, 52, 44, 44);
        final sink = PhoneMapExportSink(
          share: share(MapShareResult.shared),
          temporaryDirectory: () async => temp,
        );
        final outcome = await sink.save(_request(origin: origin));

        expect(shares, hasLength(1));
        final s = shares.single;
        expect(s.path.split('/').last, 'Trip to Lisbon.png');
        expect(s.existed, isTrue, reason: 'written before the share');
        expect(s.bytes, _bytes);
        expect(s.origin, origin, reason: "the caller's rect, unchanged");
        expect(
          Directory(s.dir).parent.path,
          temp.path,
          reason: 'a fresh subdirectory of the temporary directory',
        );
        expect(s.dir, isNot(temp.path));
        expect(outcome, isA<MapExportExported>());
        expect(File(s.path).existsSync(), isFalse, reason: 'file deleted');
        expect(Directory(s.dir).existsSync(), isFalse, reason: 'dir deleted');
        expect(temp.existsSync(), isTrue, reason: 'the temp root is kept');
        expect(temp.listSync(), isEmpty);
      },
    );

    test('a dismissed share is cancelled and still deletes the file', () async {
      final sink = PhoneMapExportSink(
        share: share(MapShareResult.dismissed),
        temporaryDirectory: () async => temp,
      );
      final outcome = await sink.save(_request(format: MapExportFormat.pdf));
      expect(shares, hasLength(1));
      expect(shares.single.path.split('/').last, 'Trip to Lisbon.pdf');
      expect(outcome, isA<MapExportCancelled>());
      expect(File(shares.single.path).existsSync(), isFalse);
      expect(Directory(shares.single.dir).existsSync(), isFalse);
      expect(temp.listSync(), isEmpty);
    });

    test('a failed share throws and still deletes the file', () async {
      final sink = PhoneMapExportSink(
        share: share(
          MapShareResult.shared,
          error: PlatformException(code: 'share', message: 'No activity'),
        ),
        temporaryDirectory: () async => temp,
      );
      await expectLater(
        sink.save(_request()),
        throwsA(isA<PlatformException>()),
      );
      expect(shares, hasLength(1));
      expect(File(shares.single.path).existsSync(), isFalse);
      expect(Directory(shares.single.dir).existsSync(), isFalse);
      expect(temp.listSync(), isEmpty);
    });

    test('each phone export uses its own temporary directory', () async {
      final sink = PhoneMapExportSink(
        share: share(MapShareResult.shared),
        temporaryDirectory: () async => temp,
      );
      // A leftover file of the same name from an earlier export does not
      // collide: each export writes into a fresh subdirectory.
      final leftover = Directory('${temp.path}/leftover')..createSync();
      File('${leftover.path}/Trip to Lisbon.png').writeAsBytesSync([1]);
      await sink.save(_request());
      await sink.save(_request());
      expect(shares, hasLength(2));
      expect(shares[0].dir, isNot(shares[1].dir));
      expect(shares[0].dir, isNot(leftover.path));
      expect(shares[1].bytes, _bytes);
      expect(File('${leftover.path}/Trip to Lisbon.png').readAsBytesSync(), [
        1,
      ], reason: 'other files in the temporary directory are untouched');
    });
  });

  group('phone sink cleanup is best effort (AC 16)', () {
    /// Makes the temporary directory unwritable, so deleting the export's
    /// subdirectory fails.
    void lockTemp() {
      expect(Process.runSync('chmod', ['555', temp.path]).exitCode, 0);
    }

    void unlockTemp() => Process.runSync('chmod', ['755', temp.path]);

    test(
      'a directory that cannot be deleted does not fail the export',
      () async {
        addTearDown(unlockTemp);
        final sink = PhoneMapExportSink(
          share: (path, {origin}) async {
            lockTemp();
            return MapShareResult.shared;
          },
          temporaryDirectory: () async => temp,
        );
        final outcome = await sink.save(_request());
        unlockTemp();
        expect(outcome, isA<MapExportExported>());
        // The leftover is real: the delete did fail, and nothing threw.
        expect(temp.listSync(), hasLength(1));
      },
    );

    test('a failed delete does not hide a failed share', () async {
      addTearDown(unlockTemp);
      final sink = PhoneMapExportSink(
        share: (path, {origin}) async {
          lockTemp();
          throw PlatformException(code: 'share', message: 'No activity');
        },
        temporaryDirectory: () async => temp,
      );
      await expectLater(
        sink.save(_request()),
        throwsA(
          isA<PlatformException>().having(
            (e) => e.message,
            'message',
            'No activity',
          ),
        ),
      );
    });
  });

  group('share sheet mapping (AC 16)', () {
    const channel = MethodChannel('dev.fluttercommunity.plus/share');
    late List<MethodCall> calls;
    Object? reply;

    setUp(() {
      TestWidgetsFlutterBinding.ensureInitialized();
      calls = [];
      reply = null;
      TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
          .setMockMethodCallHandler(channel, (call) async {
            calls.add(call);
            if (reply is Exception) throw reply!;
            return reply;
          });
      addTearDown(
        () => TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
            .setMockMethodCallHandler(channel, null),
      );
    });

    test('a dismissed share sheet is dismissed', () async {
      File('${temp.path}/Trip to Lisbon.png').writeAsBytesSync([1]);
      reply = '';
      final result = await shareMapFile('${temp.path}/Trip to Lisbon.png');
      expect(result, MapShareResult.dismissed);
    });

    test('a completed share and an unavailable result are shared', () async {
      final path = '${temp.path}/Trip to Lisbon.png';
      File(path).writeAsBytesSync([1]);
      reply = 'com.apple.UIKit.activity.SaveToCameraRoll';
      expect(await shareMapFile(path), MapShareResult.shared);
      // The platform cannot tell (null): not a cancel, so not silently lost.
      reply = null;
      expect(await shareMapFile(path), MapShareResult.shared);
    });

    test(
      'the share sheet gets the file, its type and the caller rect',
      () async {
        final png = '${temp.path}/Trip to Lisbon.png';
        final pdf = '${temp.path}/Trip to Lisbon.pdf';
        File(png).writeAsBytesSync([1]);
        File(pdf).writeAsBytesSync([1]);
        reply = 'x';
        await shareMapFile(png, origin: const Rect.fromLTWH(340, 52, 44, 36));
        await shareMapFile(pdf);
        expect(calls, hasLength(2));
        final first = calls[0].arguments as Map;
        expect(first['paths'], [png]);
        expect(first['mimeTypes'], ['image/png']);
        expect(first['originX'], 340);
        expect(first['originY'], 52);
        expect(first['originWidth'], 44);
        expect(first['originHeight'], 36);
        final second = calls[1].arguments as Map;
        expect(second['paths'], [pdf]);
        expect(second['mimeTypes'], ['application/pdf']);
        expect(
          second.containsKey('originX'),
          isFalse,
          reason: 'no rect, no origin',
        );
      },
    );

    test('a failing share sheet throws out of shareMapFile', () async {
      final path = '${temp.path}/Trip to Lisbon.png';
      File(path).writeAsBytesSync([1]);
      await expectLater(() async {
        TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
            .setMockMethodCallHandler(channel, (call) async {
              throw PlatformException(code: 'share', message: 'No activity');
            });
        await shareMapFile(path);
      }(), throwsA(isA<PlatformException>()));
    });
  });

  group('sink by platform (AC 18)', () {
    test('the sink provider gives the phone sink on ios and the desktop sink on macos', () {
      final ios = ProviderContainer(
        overrides: [appPlatformProvider.overrideWithValue(AppPlatform.ios)],
      );
      addTearDown(ios.dispose);
      final desktop = ProviderContainer(
        overrides: [appPlatformProvider.overrideWithValue(AppPlatform.desktop)],
      );
      addTearDown(desktop.dispose);
      expect(ios.read(mapExportSinkProvider), isA<PhoneMapExportSink>());
      expect(desktop.read(mapExportSinkProvider), isA<DesktopMapExportSink>());
    });
  });
}
