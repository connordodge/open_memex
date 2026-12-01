// WI #265 (B8, Spec #248 Req 50, ruling D4): a picked photo made ready to
// queue and upload.
import 'dart:isolate';
import 'dart:math' show max;
import 'dart:typed_data';

import 'package:image/image.dart' as img;

/// The longest edge, in pixels, of a prepared photo (Req 50).
const int preparedPhotoMaxEdge = 2048;

/// The JPEG quality of a prepared photo (Req 50).
const int preparedPhotoQuality = 85;

/// [source] (a picked image's bytes) as the JPEG the vault stores (Req 50):
/// its EXIF orientation baked into the pixels, its longest edge at most
/// 2048 px (a smaller photo keeps its size), no metadata (`image.exif`
/// cleared before `encodeJpg`, so no GPS), quality 85. The work runs off
/// the calling isolate (`Isolate.run`). Null when [source] does not decode
/// as an image.
Future<Uint8List?> preparePhoto(Uint8List source) =>
    Isolate.run(() => _prepare(source));

Uint8List? _prepare(Uint8List source) {
  img.Image? decoded;
  try {
    decoded = img.decodeImage(source);
  } on Object {
    decoded = null;
  }
  if (decoded == null) return null;
  // A JPEG decode already applies its orientation; other formats may
  // still carry one.
  var image = img.bakeOrientation(decoded);
  final longest = max(image.width, image.height);
  if (longest > preparedPhotoMaxEdge) {
    image = image.width >= image.height
        ? img.copyResize(
            image,
            width: preparedPhotoMaxEdge,
            interpolation: img.Interpolation.average,
          )
        : img.copyResize(
            image,
            height: preparedPhotoMaxEdge,
            interpolation: img.Interpolation.average,
          );
  }
  // No metadata leaves the device: `encodeJpg` writes any non-empty EXIF
  // (GPS included), ICC profile or text.
  image.exif = img.ExifData();
  image.iccProfile = null;
  image.textData = null;
  return img.encodeJpg(image, quality: preparedPhotoQuality);
}
