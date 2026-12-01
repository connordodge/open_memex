import 'dart:async';

import 'package:flutter/scheduler.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../connect_code.dart';
import '../editor_controller.dart';
import '../ios_links_channel.dart';
import '../pending_saves.dart';
import 'unsent_journal.dart';

/// A connect link opened from outside the app (WI #253, Spec #248 Req 13,
/// rulings D3, D3a, D7 (4), Q12), waiting for the Mobile UI to take it.
sealed class IncomingLink {
  const IncomingLink();
}

/// A link that parsed as a connect code: the UI shows the Req 13 confirm
/// for [code]. Its token lives only while that confirm is up (D7 (4)).
final class IncomingConnectLink extends IncomingLink {
  const IncomingConnectLink(this.code);

  final ConnectCode code;

  /// Never the code itself: [ConnectCode.toString] redacts the token, and
  /// this names nothing of the link.
  @override
  String toString() => 'IncomingConnectLink';
}

/// A link that does not parse as a connect code, or names another host
/// (Q12): the UI shows the invalid-link alert. It keeps no part of the
/// link.
final class IncomingInvalidLink extends IncomingLink {
  const IncomingInvalidLink();
}

/// Listens to the app's links channel (D3): the cold-start link, taken once
/// after the first frame, and every link that arrives while the app runs.
///
/// Ordering (D3a): each build subscribes to [IosLinksChannel.links] before
/// it asks for [IosLinksChannel.takeInitialLink], and a re-created channel
/// (the provider rebuilt, a handler reset) is subscribed to and asked
/// again. `takeInitialLink` runs after a frame, never during a build.
///
/// Each link is parsed, the open note's save is flushed and made durable
/// ([flushOpenNote]), and only then is the link put in [state] for the UI.
/// The UI takes it at once ([take]), which leaves [state] null: no provider
/// keeps a parsed code. Nothing here prints, logs or throws a link.
class IncomingLinks extends Notifier<IncomingLink?> {
  /// The number of the newest build: a take scheduled by an older build
  /// (whose channel is gone) asks nothing.
  int _build = 0;

  @override
  IncomingLink? build() {
    final channel = ref.watch(iosLinksChannelProvider);
    final build = ++_build;
    // Subscribe first (D3a): a link native forwards while takeInitialLink
    // is pending reaches this listener.
    final sub = channel.links.listen((link) => unawaited(_receive(link)));
    ref.onDispose(sub.cancel);
    final scheduler = SchedulerBinding.instance;
    scheduler.addPostFrameCallback(
      (_) => unawaited(_takeInitial(channel, build)),
    );
    scheduler.ensureVisualUpdate();
    return null;
  }

  Future<void> _takeInitial(IosLinksChannel channel, int build) async {
    if (build != _build) return;
    final link = await channel.takeInitialLink();
    if (link != null) await _receive(link);
  }

  /// Parses [raw], flushes the open note's save, then hands the link to the
  /// UI.
  Future<void> _receive(String raw) async {
    final link = switch (ConnectCode.parse(raw)) {
      ConnectCode code => IncomingConnectLink(code),
      ConnectCodeError() => const IncomingInvalidLink(),
    };
    await flushOpenNote();
    state = link;
  }

  /// The link waiting for the UI, or null; leaves none waiting.
  IncomingLink? take() {
    final link = state;
    if (link != null) state = null;
    return link;
  }

  /// Starts sending the open note's unsaved edit now and waits until the
  /// edit is durable on the device: the unsent journal's draft and the
  /// pending-save queue's store writes have landed, as on a lifecycle pause
  /// (D15). A link arriving mid-edit never shows its confirm or alert over
  /// an edit the device could lose (Req 13, Q12). Does nothing when no
  /// editor exists.
  Future<void> flushOpenNote() async {
    if (!ref.exists(editorControllerProvider)) return;
    ref.read(editorControllerProvider.notifier).flushPendingSave();
    final journal = ref.read(unsentJournalProvider);
    if (journal == null) return;
    await journal.flush();
    await ref.read(pendingSaveQueueProvider.notifier).flush();
  }

  /// Starts sending the open note's unsaved edit, without waiting: the
  /// confirm's Cancel flushes first, then closes at once (Q12).
  void flushOpenNoteNow() {
    if (!ref.exists(editorControllerProvider)) return;
    ref.read(editorControllerProvider.notifier).flushPendingSave();
  }
}

/// The app's incoming connect links (WI #253). The Mobile UI listens to it
/// and shows the confirm or the invalid-link alert.
final incomingLinksProvider = NotifierProvider<IncomingLinks, IncomingLink?>(
  IncomingLinks.new,
);
