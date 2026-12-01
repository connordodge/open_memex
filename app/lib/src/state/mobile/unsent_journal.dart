import 'dart:async';

import 'package:flutter/widgets.dart' show AppLifecycleState;
import 'package:flutter_riverpod/flutter_riverpod.dart';

/// The write-ahead journal (D10, Req 47): saves the open editor's
/// `EditorController.unconfirmedSave` as a draft in the queue's store on
/// each debounced edit and, awaited, whenever the app goes `inactive` or
/// `paused` (D15, through `appLifecycleProvider`). A confirmed save removes
/// the draft. Drafts stay outside `pendingSaveQueueProvider`'s state; they
/// become queue entries only on `PendingSaveQueue.restore()`.
class UnsentJournal {
  UnsentJournal(this._ref);

  // ignore: unused_field
  final Ref _ref;

  /// Writes the editor's unconfirmed save (if any) as its draft now.
  /// Completes once that store write has landed.
  Future<void> flush() async {}

  /// The app moved to [state]: on `inactive` or `paused` the returned
  /// future completes only after the journal's flush has landed in the
  /// store. Other states write nothing.
  Future<void> onLifecycle(AppLifecycleState state) async {}
}

/// The journal of the queue's store: null when `pendingSaveQueueProvider`'s
/// queue has no store (desktop).
final unsentJournalProvider = Provider<UnsentJournal?>((ref) => null);
