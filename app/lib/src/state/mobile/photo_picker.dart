// WI #265 (B8, Spec #248 Req 49, TD "Photos", ruling D4): the photo picker
// seam. The Mobile app picks through `image_picker_platform_interface`
// (implemented on iOS by `image_picker_ios`, which registers on iOS only),
// never through the app-facing `image_picker` package.
import 'dart:typed_data';

import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:image_picker_platform_interface/image_picker_platform_interface.dart';

/// Where "Add photo" takes photos from (A1.2): "Take photo" or "Choose from
/// library".
enum PhotoSource { camera, library }

/// Picks photos: the camera gives at most one, the library any number.
abstract interface class PhotoPicker {
  /// The picked photos' bytes, in pick order; empty when nothing was picked
  /// (cancelled, or access denied).
  Future<List<Uint8List>> pick(PhotoSource source);
}

/// A picker that never picks anything (the desktop app has none).
class NoPhotoPicker implements PhotoPicker {
  const NoPhotoPicker();

  @override
  Future<List<Uint8List>> pick(PhotoSource source) async => const [];
}

/// The Mobile app's picker over [ImagePickerPlatform] ([platform], or
/// `ImagePickerPlatform.instance` when null).
class PlatformPhotoPicker implements PhotoPicker {
  PlatformPhotoPicker({this.platform});

  /// The platform picker to ask; `ImagePickerPlatform.instance` when null.
  final ImagePickerPlatform? platform;

  @override
  Future<List<Uint8List>> pick(PhotoSource source) async => const [];
}

/// The app's photo picker. The Mobile app root overrides it.
final photoPickerProvider = Provider<PhotoPicker>(
  (ref) => const NoPhotoPicker(),
);
