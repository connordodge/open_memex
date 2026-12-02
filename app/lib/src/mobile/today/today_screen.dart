import 'dart:async';

import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:material_ui/material_ui.dart';

import '../../dates.dart';
import '../../state/app_lifecycle.dart';
import '../../state/clock.dart';
import '../../state/daily_state.dart';
import '../../state/mobile/editor_focus.dart';
import '../../state/mobile/mobile_selection.dart';
import '../../state/tabs_state.dart' show VirtualTodayTab;
import '../../state/vault_state.dart';
import '../../vault_access/errors.dart';
import '../editor/mobile_editor.dart';
import '../shell/mobile_chrome.dart';

/// Reads a provider (a `Ref`'s or a `WidgetRef`'s `read`).
typedef MobileRead = T Function<T>(ProviderListenable<T> provider);

/// The virtual Today seam's mobile arm (D9): the virtual Today note of
/// [date] (`virtual-today:<date>`) became the Daily note [noteId]. While
/// [date] is still today, Today's note becomes [noteId]
/// (`MobileSelection.showToday`; the editor already holds it, so nothing
/// loads); a past day's note leaves Today on the day it shows.
void mobileVirtualTodayResolved(
  MobileRead read, {
  required String date,
  required String noteId,
}) {
  if (date != read(todayDateProvider)) return;
  unawaited(read(mobileSelectionProvider.notifier).showToday(noteId));
}

/// The Today tab's root (A1.1, Req 39; Key `mobile-today-screen`): the
/// editor of today's Daily note, or of the virtual Today note while the
/// day has none (its first edit creates it). It follows
/// `todayDateProvider`: on a new local day the old day's pending save is
/// flushed first (`MobileSelection.showToday`), then the new day shows
/// (Req 39a). On each return to the foreground the date is read again from
/// the clock: the midnight timer alone can fire late (the app was
/// suspended, the clock or time zone changed).
class TodayScreen extends ConsumerStatefulWidget {
  const TodayScreen({super.key});

  @override
  ConsumerState<TodayScreen> createState() => _TodayScreenState();
}

class _TodayScreenState extends ConsumerState<TodayScreen> {
  /// The note this screen last asked Today to show, in its vault.
  (VaultRef, String)? _asked;

  @override
  void initState() {
    super.initState();
    ref.listenManual(appLifecycleProvider, (previous, next) {
      if (next == AppLifecycleState.resumed &&
          previous != AppLifecycleState.resumed) {
        _readDateAgain();
      }
    });
  }

  /// Recomputes Today's date when the clock's local day is no longer the
  /// one `todayDateProvider` holds (which also arms its timer again).
  void _readDateAgain() {
    final now = isoDate(ref.read(clockProvider).now());
    if (now != ref.read(todayDateProvider)) ref.invalidate(todayDateProvider);
  }

  /// Today's note for [date] in [vault] from [todayNoteAsyncProvider], or
  /// null while it is not known. When the daily read could not reach the
  /// vault server and no read of [vault] says otherwise, Today is the virtual
  /// Today note, so it is typeable offline (Req 46a, D21); any other read
  /// error leaves it unknown.
  String? _todayNoteId(VaultRef? vault, String date) {
    final read = ref.watch(todayNoteAsyncProvider);
    if (vault == null || read.isLoading) return null;
    final scoped = read.valueOrNull;
    final row = scoped?.value;
    if (scoped != null && scoped.vault == vault) {
      if (row == null) return VirtualTodayTab(date).id;
      if (row.date == date) return row.noteId;
    }
    if (read.error is VaultUnreachableException) {
      return VirtualTodayTab(date).id;
    }
    return null;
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
        if (!mounted) return;
        unawaited(ref.read(mobileSelectionProvider.notifier).showToday(id));
      });
    }
    final noteId = ref.watch(
      mobileSelectionProvider.select((s) => s.todayNoteId),
    );
    return SizedBox.expand(
      key: const Key('mobile-today-screen'),
      child: noteId == null
          ? null
          : MobileEditor(noteId: noteId, onDone: () {}),
    );
  }
}

/// Today's nav bar "Done" (Key `mobile-editor-done`) while the keyboard row
/// is hidden (pack 261, A1.9): saves at once and leaves the field. While
/// the row shows ([mobileKeyboardRowShown]: the keyboard is up, or an
/// editor field has the focus with a hardware keyboard) "Done" is the
/// row's (ruling D9).
class TodayNavDone extends ConsumerWidget {
  const TodayNavDone({super.key});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    // The nav bar sits over Today's shown editor: the complement of its
    // keyboard row.
    if (mobileKeyboardRowShown(
      active: true,
      bottomInset: MediaQuery.viewInsetsOf(context).bottom,
      editorFocused: ref.watch(mobileFocusedEditorProvider) != null,
    )) {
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
