// WI #265 (B8) AC2 (Spec #248 Req 49, TD "Photos", ruling D4): the picker
// seam over `image_picker_platform_interface`. "Take photo" asks for one
// camera image, "Choose from library" for several library images, and both
// ask the platform for max width 2048, max height 2048 and image quality 85
// (the native JPEG step, HEIC included). A recording fake stands in for the
// platform (`ImagePickerPlatform`), so nothing native runs.
import 'dart:typed_data';

import 'package:flutter/services.dart' show PlatformException;
import 'package:flutter_test/flutter_test.dart';
import 'package:image_picker_platform_interface/image_picker_platform_interface.dart';
import 'package:open_memex_app/src/state/mobile/photo_picker.dart';

import '../../support/mobile_pump.dart';

/// One request the platform saw, whichever method carried it.
typedef _Ask = ({
  ImageSource source,
  bool multiple,
  double? maxWidth,
  double? maxHeight,
  int? imageQuality,
});

/// A recording [ImagePickerPlatform]: every image request is recorded in
/// [asks] and answered with [camera] (one file or null) or [library].
class _RecordingPlatform extends ImagePickerPlatform {
  final List<_Ask> asks = [];
  XFile? camera;
  List<XFile> library = const [];
  Object? error;

  Future<T> _answer<T>(_Ask ask, T value) async {
    asks.add(ask);
    final e = error;
    if (e != null) throw e;
    return value;
  }

  XFile? _single(ImageSource source) =>
      source == ImageSource.camera ? camera : library.firstOrNull;

  @override
  Future<XFile?> getImageFromSource({
    required ImageSource source,
    ImagePickerOptions options = const ImagePickerOptions(),
  }) => _answer((
    source: source,
    multiple: false,
    maxWidth: options.maxWidth,
    maxHeight: options.maxHeight,
    imageQuality: options.imageQuality,
  ), _single(source));

  @override
  Future<XFile?> getImage({
    required ImageSource source,
    double? maxWidth,
    double? maxHeight,
    int? imageQuality,
    CameraDevice preferredCameraDevice = CameraDevice.rear,
  }) => _answer((
    source: source,
    multiple: false,
    maxWidth: maxWidth,
    maxHeight: maxHeight,
    imageQuality: imageQuality,
  ), _single(source));

  @override
  Future<List<XFile>> getMultiImageWithOptions({
    MultiImagePickerOptions options = const MultiImagePickerOptions(),
  }) => _answer((
    source: ImageSource.gallery,
    multiple: true,
    maxWidth: options.imageOptions.maxWidth,
    maxHeight: options.imageOptions.maxHeight,
    imageQuality: options.imageOptions.imageQuality,
  ), library);

  @override
  Future<List<XFile>?> getMultiImage({
    double? maxWidth,
    double? maxHeight,
    int? imageQuality,
  }) => _answer((
    source: ImageSource.gallery,
    multiple: true,
    maxWidth: maxWidth,
    maxHeight: maxHeight,
    imageQuality: imageQuality,
  ), library);

  @override
  Future<List<XFile>> getMedia({required MediaOptions options}) => _answer((
    source: ImageSource.gallery,
    multiple: options.allowMultiple,
    maxWidth: options.imageOptions.maxWidth,
    maxHeight: options.imageOptions.maxHeight,
    imageQuality: options.imageOptions.imageQuality,
  ), library);
}

XFile _file(List<int> bytes, String name) =>
    XFile.fromData(Uint8List.fromList(bytes), name: name);

void main() {
  late _RecordingPlatform platform;

  setUp(() => platform = _RecordingPlatform());

  group('AC2 picker requests', () {
    test(
      'Take photo asks the picker for one camera image at 2048 and quality 85',
      () async {
        platform.camera = _file([1, 2, 3], 'camera.jpg');
        final picker = PlatformPhotoPicker(platform: platform);

        final picked = await picker.pick(PhotoSource.camera);

        expect(platform.asks, hasLength(1));
        final ask = platform.asks.single;
        expect(ask.source, ImageSource.camera);
        expect(ask.multiple, isFalse);
        expect(ask.maxWidth, 2048);
        expect(ask.maxHeight, 2048);
        expect(ask.imageQuality, 85);
        expect(picked, [
          [1, 2, 3],
        ]);
      },
    );

    test('Choose from library asks the picker for multiple images at 2048 and quality 85', () async {
      platform.library = [
        _file([1], 'a.jpg'),
        _file([2], 'b.jpg'),
        _file([3], 'c.jpg'),
      ];
      final picker = PlatformPhotoPicker(platform: platform);

      final picked = await picker.pick(PhotoSource.library);

      expect(platform.asks, hasLength(1));
      final ask = platform.asks.single;
      expect(ask.source, ImageSource.gallery);
      expect(ask.multiple, isTrue);
      expect(ask.maxWidth, 2048);
      expect(ask.maxHeight, 2048);
      expect(ask.imageQuality, 85);
      expect(picked, [
        [1],
        [2],
        [3],
      ], reason: 'in pick order');
    });

    test('a cancelled camera or library pick gives no photos', () async {
      final picker = PlatformPhotoPicker(platform: platform);

      expect(await picker.pick(PhotoSource.camera), isEmpty);
      expect(await picker.pick(PhotoSource.library), isEmpty);
      expect(platform.asks, hasLength(2), reason: 'both were asked');
    });

    test(
      'a denied camera or library access gives no photos and no error',
      () async {
        platform
          ..camera = _file([1], 'x.jpg')
          ..library = [
            _file([2], 'y.jpg'),
          ]
          ..error = PlatformException(
            code: 'camera_access_denied',
            message: 'The user did not allow camera access.',
          );
        final picker = PlatformPhotoPicker(platform: platform);

        expect(await picker.pick(PhotoSource.camera), isEmpty);
        platform.error = PlatformException(code: 'photo_access_denied');
        expect(await picker.pick(PhotoSource.library), isEmpty);
        expect(platform.asks, hasLength(2));
      },
    );

    test(
      'a denied access names its source so Add photo can offer Settings',
      () async {
        final picker = PlatformPhotoPicker(platform: platform);
        platform.error = PlatformException(code: 'camera_access_denied');

        final camera = await picker.pick(PhotoSource.camera);
        expect(camera, isA<PhotoAccessDenied>());
        expect((camera as PhotoAccessDenied).source, PhotoSource.camera);
        expect(camera, isEmpty);

        platform.error = PlatformException(code: 'photo_access_denied');
        final library = await picker.pick(PhotoSource.library);
        expect(library, isA<PhotoAccessDenied>());
        expect((library as PhotoAccessDenied).source, PhotoSource.library);
      },
    );

    test(
      'any other picker error is an empty pick that is not a denial',
      () async {
        final picker = PlatformPhotoPicker(platform: platform);
        for (final error in <Object>[
          PlatformException(code: 'invalid_image'),
          PlatformException(code: 'already_active'),
          StateError('the picker broke'),
        ]) {
          platform.error = error;
          for (final source in PhotoSource.values) {
            final picked = await picker.pick(source);
            expect(picked, isEmpty, reason: '$error $source');
            expect(picked, isNot(isA<PhotoAccessDenied>()), reason: '$error');
          }
        }
      },
    );

    test(
      'a pick that works is not a denial and keeps its bytes in order',
      () async {
        final picker = PlatformPhotoPicker(platform: platform);
        platform
          ..camera = _file([1, 2], 'a.jpg')
          ..library = [
            _file([3], 'b.jpg'),
            _file([4, 5], 'c.jpg'),
          ];

        final camera = await picker.pick(PhotoSource.camera);
        final library = await picker.pick(PhotoSource.library);

        expect(camera, isNot(isA<PhotoAccessDenied>()));
        expect(camera, [
          [1, 2],
        ]);
        expect(library, [
          [3],
          [4, 5],
        ]);
      },
    );

    test(
      'the Mobile app root picks through the image picker platform interface',
      () async {
        final before = ImagePickerPlatform.instance;
        addTearDown(() => ImagePickerPlatform.instance = before);
        platform.camera = _file([9, 9], 'camera.jpg');
        ImagePickerPlatform.instance = platform;
        final mobile = await mobileContainer();

        final picked = await mobile
            .read(photoPickerProvider)
            .pick(PhotoSource.camera);

        expect(platform.asks, hasLength(1));
        expect(platform.asks.single.source, ImageSource.camera);
        expect(picked, [
          [9, 9],
        ]);
      },
    );
  });
}
