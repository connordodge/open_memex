import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../state/command_palette_state.dart';
import '../state/editor_controller.dart';
import '../state/hosted_identity.dart';
import '../state/mobile/inline_image_source.dart';
import '../state/mobile/mobile_selection.dart';
import '../state/mobile/photo_insert.dart';
import '../state/mobile/photo_picker.dart';
import '../state/mobile/unsent_retry.dart';
import '../state/mobile/unsent_store.dart';
import '../state/palette_passages.dart';
import '../state/palette_titles.dart';
import '../state/pending_saves.dart';
import '../state/revision_poller.dart';
import 'connect/connect_flow.dart';
import 'photos/local_photo_image.dart';
import 'shell/mobile_slots.dart';
import 'today/today_screen.dart';

/// The overrides the Mobile app root adds to its `ProviderScope` (D1): the
/// mobile arm of `main()`'s one `runApp`. Mobile WIs append one line each.
/// It never overrides what `main()` and the mobile test pump set themselves
/// (`appPlatformProvider`, `settingsProvider`, the app support dir, the app
/// version and build number, the token store, the clock and the app
/// lifecycle).
final List<Override> mobileRootOverrides = [
  hostedUpdateTokenProvider.overrideWith(mobileUpdateTokenSeam), // #252
  // B4 (#261): Today's root, its nav bar "Done", and the virtual Today seam
  // going to MobileSelection (D9).
  mobileTodayRootSlotProvider.overrideWithValue((_) => const TodayScreen()),
  mobileRootNavActionsSlotProvider(MobileTab.today)
      .overrideWithValue((_) => const TodayNavDone()),
  virtualTodayResolvedProvider.overrideWith(
    (ref) => ({required String date, required String noteId}) {
      mobileVirtualTodayResolved(ref.read, date: date, noteId: noteId);
      // B8 (#265): the virtual note's photos are the Daily note's.
      photosVirtualTodayResolved(ref.read, date: date, noteId: noteId);
    },
  ),
  // A5 (#254, D10): the queue writes through to the durable unsent store.
  pendingSaveQueueProvider.overrideWith(
    (ref) => mobileRootQueue(ref.watch(unsentStoreProvider)),
  ),
  // A6 (#255, D11): a successful poll tick runs a retry pass.
  revisionPollSucceededProvider.overrideWith(
    (ref) =>
        (vault) => ref.read(unsentRetryProvider).pollSucceeded(vault),
  ),
  // B2 (#259, D8): search's titles (notes only, no canvases) and passages
  // sources, without the desktop's choosers.
  paletteTitlesSourceProvider.overrideWith(paletteNoteTitlesSource),
  palettePassagesProvider.overrideWith(PalettePassagesRunner.new),
  // B8 (#265, D4): photos are picked through the image picker platform
  // interface; a queued photo's inline image reads its local bytes.
  photoPickerProvider.overrideWith((ref) => PlatformPhotoPicker()),
  inlineImageSourceProvider.overrideWith(localPhotoImageSource),
];
