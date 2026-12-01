// WI #265 (B8, Spec #248 Req 50; Testing Strategy "preparePhoto"): the
// invented photos `preparePhoto` is tested on, built with the `image`
// package. Nothing here comes from a camera: flat grey frames with coloured
// corner markers, an EXIF orientation and an invented GPS position.
//
// The committed JPEGs next to this file are its output. Regenerate them
// from `app/` with:
//
//   dart run test/fixtures/photos/photo_fixtures.dart
//
// - `rotated_3000x2000_o6_gps.jpg`: stored 3000x2000 (landscape), EXIF
//   orientation 6 ("rotate 90 clockwise to display"), a GPS IFD. A red
//   300x300 marker in the stored top-left corner and a blue one in the
//   stored top-right corner: upright (2000x3000 shown) the red marker is
//   top-right and the blue one bottom-right.
// - `landscape_1200x900_gps.jpg`: 1200x900, EXIF orientation 1, a GPS IFD,
//   a red marker top-left and a blue one top-right.
import 'dart:io';
import 'dart:typed_data';

import 'package:image/image.dart' as img;

/// The fixtures' folder, relative to `app/` (where `flutter test` runs).
const photoFixtureDir = 'test/fixtures/photos';

const rotatedFixtureName = 'rotated_3000x2000_o6_gps.jpg';
const landscapeFixtureName = 'landscape_1200x900_gps.jpg';

/// The invented GPS position written into every fixture.
const fixtureLatitude = 12.3456;
const fixtureLongitude = 65.4321;

/// The side of each square corner marker, in stored pixels.
const fixtureMarker = 300;

/// The frame's grey and the markers' colours.
const fixtureGrey = (r: 128, g: 128, b: 128);
const fixtureRed = (r: 230, g: 20, b: 20);
const fixtureBlue = (r: 20, g: 20, b: 230);

/// A flat grey [width]x[height] frame with a red [marker]-square in its
/// top-left corner and a blue one in its top-right corner, as stored (before
/// any orientation), carrying EXIF [orientation] (none when null) and, when
/// [gps], the invented GPS position. Encoded as a JPEG at [quality].
Uint8List buildPhotoFixture({
  required int width,
  required int height,
  int? orientation,
  bool gps = true,
  int marker = fixtureMarker,
  int quality = 92,
}) {
  final image = img.Image(width: width, height: height);
  img.fill(
    image,
    color: img.ColorRgb8(fixtureGrey.r, fixtureGrey.g, fixtureGrey.b),
  );
  img.fillRect(
    image,
    x1: 0,
    y1: 0,
    x2: marker - 1,
    y2: marker - 1,
    color: img.ColorRgb8(fixtureRed.r, fixtureRed.g, fixtureRed.b),
  );
  img.fillRect(
    image,
    x1: width - marker,
    y1: 0,
    x2: width - 1,
    y2: marker - 1,
    color: img.ColorRgb8(fixtureBlue.r, fixtureBlue.g, fixtureBlue.b),
  );
  if (orientation != null) image.exif.imageIfd.orientation = orientation;
  if (gps) {
    image.exif.gpsIfd.setGpsLocation(
      latitude: fixtureLatitude,
      longitude: fixtureLongitude,
    );
  }
  return img.encodeJpg(image, quality: quality);
}

/// The 3000x2000 orientation-6 fixture.
Uint8List buildRotatedFixture() =>
    buildPhotoFixture(width: 3000, height: 2000, orientation: 6);

/// The 1200x900 orientation-1 fixture.
Uint8List buildLandscapeFixture() =>
    buildPhotoFixture(width: 1200, height: 900, orientation: 1);

/// Writes both fixtures into [photoFixtureDir].
void main() {
  File('$photoFixtureDir/$rotatedFixtureName')
      .writeAsBytesSync(buildRotatedFixture());
  File('$photoFixtureDir/$landscapeFixtureName')
      .writeAsBytesSync(buildLandscapeFixture());
}
