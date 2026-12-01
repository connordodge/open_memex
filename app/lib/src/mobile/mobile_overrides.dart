import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../state/command_palette_state.dart';
import '../state/hosted_identity.dart';
import '../state/mobile/unsent_store.dart';
import '../state/palette_passages.dart';
import '../state/palette_titles.dart';
import '../state/pending_saves.dart';
import 'connect/connect_flow.dart';

/// The overrides the Mobile app root adds to its `ProviderScope` (D1): the
/// mobile arm of `main()`'s one `runApp`. Mobile WIs append one line each.
/// It never overrides what `main()` and the mobile test pump set themselves
/// (`appPlatformProvider`, `settingsProvider`, the app support dir, the app
/// version and build number, the token store, the clock and the app
/// lifecycle).
final List<Override> mobileRootOverrides = [
  hostedUpdateTokenProvider.overrideWith(mobileUpdateTokenSeam), // #252
  // A5 (#254, D10): the queue writes through to the durable unsent store.
  pendingSaveQueueProvider.overrideWith(
    (ref) => mobileRootQueue(ref.watch(unsentStoreProvider)),
  ),
  // B2 (#259, D8): search's titles (notes only, no canvases) and passages
  // sources, without the desktop's choosers.
  paletteTitlesSourceProvider.overrideWith(paletteNoteTitlesSource),
  palettePassagesProvider.overrideWith(PalettePassagesRunner.new),
];
