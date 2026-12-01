import 'dart:async';

import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:material_ui/material_ui.dart';

import '../../state/daily_state.dart';
import '../../state/mobile/mobile_selection.dart';
import '../../state/tabs_state.dart' show VirtualTodayTab;
import '../../state/vault_state.dart';
import '../editor/mobile_editor.dart';
import '../shell/mobile_chrome.dart';

/// The note the Today root shows, with the vault it belongs to
/// ([showMobileToday]); null before Today named one.
final mobileTodayNoteProvider = StateProvider<(VaultRef, String)?>(
  (ref) => null,
);

/// Reads a provider (a `Ref`'s or a `WidgetRef`'s `read`).
typedef MobileRead = T Function<T>(ProviderListenable<T> provider);

/// Makes note [noteId] the one the Today root shows: the day's Daily note,
/// or `virtual-today:<date>` while the day has none (D9). Its editor edits
/// it, and `MobileSelection` loads it once Today is visible (after
/// flushing the pending save). Completes once it is loaded.
Future<void> showMobileToday(MobileRead read, String noteId) {
  final vault = read(currentVaultProvider);
  if (vault != null) {
    read(mobileTodayNoteProvider.notifier).state = (vault, noteId);
  }
  return read(mobileSelectionProvider.notifier).showToday(noteId);
}

/// The virtual Today seam's mobile arm (D9): the virtual Today note of
/// [date] became the Daily note [noteId]. While [date] is still today,
/// Today shows that note ([showMobileToday], the same `virtual-today:<date>`
/// id resolving); a past day's note leaves Today as it is.
void mobileVirtualTodayResolved(
  MobileRead read, {
  required String date,
  required String noteId,
}) {
  if (date != read(todayDateProvider)) return;
  unawaited(showMobileToday(read, noteId));
}

/// The Today tab's root (A1.1, Req 39; Key `mobile-today-screen`): the
/// editor of today's Daily note, or of the virtual Today note while the
/// day has none (its first edit creates it). It follows
/// `todayDateProvider`: on a new local day the old day's pending save is
/// flushed first (`MobileSelection.showToday`), then the new day shows
/// (Req 39a).
class TodayScreen extends ConsumerStatefulWidget {
  const TodayScreen({super.key});

  @override
  ConsumerState<TodayScreen> createState() => _TodayScreenState();
}

class _TodayScreenState extends ConsumerState<TodayScreen> {
  /// The note this screen last asked Today to show, in its vault.
  (VaultRef, String)? _asked;

  /// Today's note for [date] in [vault] from [todayNoteAsyncProvider], or
  /// null while it is not known.
  String? _todayNoteId(VaultRef? vault, String date) {
    final read = ref.watch(todayNoteAsyncProvider);
    final scoped = read.valueOrNull;
    if (vault == null || read.isLoading || scoped == null) return null;
    if (scoped.vault != vault) return null;
    final row = scoped.value;
    if (row == null) return VirtualTodayTab(date).id;
    return row.date == date ? row.noteId : null;
  }

  @override
  Widget build(BuildContext context) {
    ref.listen<VaultRef?>(currentVaultProvider, (_, _) => _asked = null);
    final vault = ref.watch(currentVaultProvider);
    final date = ref.watch(todayDateProvider);
    final id = _todayNoteId(vault, date);
    if (vault != null && id != null && _asked != (vault, id)) {
      _asked = (vault, id);
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (mounted) unawaited(showMobileToday(ref.read, id));
      });
    }
    final shown = ref.watch(mobileTodayNoteProvider);
    final noteId = shown != null && shown.$1 == vault ? shown.$2 : null;
    return SizedBox.expand(
      key: const Key('mobile-today-screen'),
      child: noteId == null
          ? null
          : MobileEditor(noteId: noteId, onDone: () {}),
    );
  }
}

/// Today's nav bar "Done" (Key `mobile-editor-done`) while the keyboard is
/// down (pack 261, A1.9): saves at once and leaves the field. While the
/// keyboard is up "Done" is the keyboard row's.
class TodayNavDone extends ConsumerWidget {
  const TodayNavDone({super.key});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    if (MediaQuery.viewInsetsOf(context).bottom > 0) {
      return const SizedBox.shrink();
    }
    return MobileNavTextButton(
      key: mobileDoneKey,
      label: 'Done',
      bold: true,
      onTap: () {
        mobileSaveNow(ref);
        FocusManager.instance.primaryFocus?.unfocus();
      },
    );
  }
}
