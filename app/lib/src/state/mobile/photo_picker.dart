// WI #265 (B8, Spec #248 Req 49, TD "Photos", ruling D4): the photo picker
// seam. The Mobile app picks through `image_picker_platform_interface`
// (implemented on iOS by `image_picker_ios`, which registers on iOS only),
// never through the app-facing `image_picker` package.
import 'dart:collection' show UnmodifiableListView;
import 'dart:typed_data';

import 'package:flutter/services.dart' show PlatformException;
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:image_picker_platform_interface/image_picker_platform_interface.dart';

/// Where "Add photo" takes photos from (A1.2): "Take photo" or "Choose from
/// library".
enum PhotoSource { camera, library }

/// The longest edge, in pixels, the picker is asked for (Req 49): the
/// native step scales larger photos down (HEIC included) before Dart sees
/// them.
const double photoPickMaxEdge = 2048;

/// The JPEG quality the picker is asked for (Req 49).
const int photoPickQuality = 85;

/// Picks photos: the camera gives at most one, the library any number.
abstract interface class PhotoPicker {
  /// The picked photos' bytes, in pick order; empty when nothing was picked
  /// (cancelled, access off, or any other picker error). The empty pick of
  /// a source whose access is off for the app is a [PhotoAccessDenied].
  Future<List<Uint8List>> pick(PhotoSource source);
}

/// The empty pick of a [source] whose access is off for the app (lead
/// ruling Q1, 2026-11-30: "Add photo" then shows the access-off alert). It
/// is an empty list, so a caller that only inserts photos inserts nothing.
class PhotoAccessDenied extends UnmodifiableListView<Uint8List> {
  PhotoAccessDenied(this.source) : super(const []);

  /// The source whose access is off.
  final PhotoSource source;
}

/// A picker that never picks anything (the desktop app has none).
class NoPhotoPicker implements PhotoPicker {
  const NoPhotoPicker();

  @override
  Future<List<Uint8List>> pick(PhotoSource source) async => const [];
}

/// The Mobile app's picker over [ImagePickerPlatform] ([platform], or
/// `ImagePickerPlatform.instance` when null). "Take photo" asks for one
/// camera image, "Choose from library" for any number of library images,
/// both at most 2048x2048 at JPEG quality 85.
class PlatformPhotoPicker implements PhotoPicker {
  PlatformPhotoPicker({this.platform});

  /// The platform picker to ask; `ImagePickerPlatform.instance` when null.
  final ImagePickerPlatform? platform;

  /// The `PlatformException` codes `image_picker_ios` answers with when the
  /// app's camera or photo library access is off.
  static const _deniedCodes = {'camera_access_denied', 'photo_access_denied'};

  @override
  Future<List<Uint8List>> pick(PhotoSource source) async {
    final picker = platform ?? ImagePickerPlatform.instance;
    try {
      final List<XFile> files;
      switch (source) {
        case PhotoSource.camera:
          final file = await picker.getImageFromSource(
            source: ImageSource.camera,
            options: const ImagePickerOptions(
              maxWidth: photoPickMaxEdge,
              maxHeight: photoPickMaxEdge,
              imageQuality: photoPickQuality,
            ),
          );
          files = [?file];
        case PhotoSource.library:
          files = await picker.getMultiImageWithOptions(
            options: const MultiImagePickerOptions(
              imageOptions: ImageOptions(
                maxWidth: photoPickMaxEdge,
                maxHeight: photoPickMaxEdge,
                imageQuality: photoPickQuality,
              ),
            ),
          );
      }
      return [for (final f in files) await f.readAsBytes()];
    } on PlatformException catch (e) {
      if (_deniedCodes.contains(e.code)) return PhotoAccessDenied(source);
      return const [];
    } on Object {
      return const [];
    }
  }
}

/// The app's photo picker. The Mobile app root overrides it.
final photoPickerProvider = Provider<PhotoPicker>(
  (ref) => const NoPhotoPicker(),
);
