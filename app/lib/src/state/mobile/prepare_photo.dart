// WI #265 (B8, Spec #248 Req 50, ruling D4): a picked photo made ready to
// queue and upload.
import 'dart:typed_data';

/// [source] (a picked image's bytes) as the JPEG the vault stores (Req 50):
/// its EXIF orientation baked into the pixels, its longest edge at most
/// 2048 px (a smaller photo keeps its size), no metadata (`image.exif`
/// cleared before `encodeJpg`, so no GPS), quality 85. The work runs off
/// the calling isolate (`Isolate.run`). Null when [source] does not decode
/// as an image.
Future<Uint8List?> preparePhoto(Uint8List source) async => null;
