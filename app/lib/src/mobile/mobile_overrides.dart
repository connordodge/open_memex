import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../state/hosted_identity.dart';
import 'connect/connect_flow.dart';

/// The overrides the Mobile app root adds to its `ProviderScope` (D1): the
/// mobile arm of `main()`'s one `runApp`. Mobile WIs append one line each.
/// It never overrides what `main()` and the mobile test pump set themselves
/// (`appPlatformProvider`, `settingsProvider`, the app support dir, the app
/// version and build number, the token store, the clock and the app
/// lifecycle).
final List<Override> mobileRootOverrides = [
  hostedUpdateTokenProvider.overrideWith(mobileUpdateTokenSeam), // #252
];
