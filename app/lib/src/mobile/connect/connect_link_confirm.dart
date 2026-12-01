import 'dart:async';
import 'dart:math' as math;

import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:material_ui/material_ui.dart';

import '../../connect_code.dart';
import '../../state/mobile/incoming_links.dart';
import '../../state/server_connect.dart';
import '../../state/settings.dart';
import '../../state/vault_open_hosted.dart';
import '../../theme/colors.dart';
import '../../theme/typography.dart';
import '../../vault_access/hosted/hosted_client.dart';
import 'connect_flow.dart';
import 'connect_widgets.dart';
import 'manual_entry.dart' show agentTokenText, serverAuthority, urlRuleText;
import 'vault_list.dart';

/// The invalid-link alert's text (Q12). It shows no part of the link.
const invalidConnectLinkText =
    "This link isn't a valid Open Memex connect code.";

/// The iOS alert scrim (pack common.md: black at alpha 140).
const _scrim = Color(0x8C000000);

/// The alert's ring (alpha 36) and its button separators (alpha 20).
final _ring = const Color(0xFFFFFCF0).withAlpha(36);
final _separator = const Color(0xFFFFFCF0).withAlpha(20);

/// `MaterialApp.builder` for the Mobile app root: puts [ConnectLinkHost]
/// over the app's navigator.
Widget connectLinkHostBuilder(BuildContext context, Widget? child) =>
    ConnectLinkHost(child: child ?? const SizedBox.shrink());

/// Shows each incoming connect link (WI #253, Spec #248 Req 13, Q12) over
/// whatever screen is current: the Req 13 confirm ([ConnectLinkConfirm])
/// for a connect code, the invalid-link alert otherwise. A confirm whose
/// probe connected lands on the vault list (A3.4). Nothing is pushed by a
/// route name (D3).
///
/// A connect link arriving while a confirm is up replaces it (lead ruling):
/// the up confirm is removed, its code dropped and its running probe's
/// answer ignored, and the newest link's confirm shows. When the up
/// confirm's probe already answered and its save is running, the newest
/// link's confirm shows once that save's outcome is in (over the vault list
/// when it connected); a link superseded meanwhile is dropped.
class ConnectLinkHost extends ConsumerStatefulWidget {
  const ConnectLinkHost({super.key, required this.child});

  /// The app's navigator.
  final Widget child;

  @override
  ConsumerState<ConnectLinkHost> createState() => _ConnectLinkHostState();
}

class _ConnectLinkHostState extends ConsumerState<ConnectLinkHost> {
  /// The confirm that is up, or null.
  _ShownConfirm? _shown;

  /// The number of the newest connect link: an older one still waiting on
  /// a save is dropped.
  int _newest = 0;

  @override
  Widget build(BuildContext context) {
    ref.listen<IncomingLink?>(incomingLinksProvider, (_, next) {
      if (next == null) return;
      // Taken at once: from here only the confirm holds the code.
      switch (ref.read(incomingLinksProvider.notifier).take()) {
        case IncomingConnectLink(:final code):
          unawaited(_confirm(code));
        case IncomingInvalidLink():
          _navigator?.push(_invalidRoute());
        case null:
          break;
      }
    });
    return widget.child;
  }

  NavigatorState? get _navigator =>
      ref.read(mobileNavigatorKeyProvider).currentState;

  Future<void> _confirm(ConnectCode code) async {
    final link = ++_newest;
    final previous = _shown;
    if (previous != null) {
      final commit = previous.commit;
      if (commit != null) {
        // Its connected answer is being saved: the save's outcome comes
        // first.
        await commit;
        if (!mounted || link != _newest) return;
        // Still up after a failed save: replaced. Then the host acts on its
        // outcome (the vault list when it connected) before this shows.
        previous.remove();
        await previous.done.future;
        if (!mounted || link != _newest) return;
      } else {
        previous.remove();
      }
    }
    final navigator = _navigator;
    if (navigator == null) return;
    final shown = _ShownConfirm(code);
    _shown = shown;
    try {
      final saved = await navigator.push(shown.route);
      if (!mounted) return;
      if (saved == null) {
        // Cancelled, dismissed or replaced: the open note's save goes now
        // (Q12).
        ref.read(incomingLinksProvider.notifier).flushOpenNoteNow();
        return;
      }
      unawaited(
        navigator.push(connectRoute<void>(VaultListScreen(server: saved))),
      );
    } finally {
      if (identical(_shown, shown)) _shown = null;
      shown.done.complete();
    }
  }
}

/// A confirm [ConnectLinkHost] pushed: its route, and its state through
/// [_key].
class _ShownConfirm {
  _ShownConfirm(ConnectCode code) {
    route = RawDialogRoute<SavedServer>(
      barrierColor: _scrim,
      barrierLabel: 'Dismiss',
      transitionDuration: const Duration(milliseconds: 150),
      pageBuilder: (_, _, _) => ConnectLinkConfirm(key: _key, code: code),
    );
  }

  final _key = GlobalKey<_ConnectLinkConfirmState>();
  late final Route<SavedServer> route;

  /// Completes once the confirm closed and the host acted on its outcome.
  final done = Completer<void>();

  /// While its probe answered and a connected answer is being saved: that
  /// save's outcome, handled. Null otherwise.
  Future<void>? get commit {
    final commit = _key.currentState?._commit;
    if (commit == null || commit.isCompleted) return null;
    return commit.future;
  }

  /// Takes the confirm off the navigator at once (its result is null): its
  /// code is dropped and a running probe's answer ignored.
  void remove() {
    if (route.isActive) route.navigator?.removeRoute(route);
  }
}

Route<void> _invalidRoute() => RawDialogRoute<void>(
  barrierColor: _scrim,
  barrierLabel: 'Dismiss',
  transitionDuration: const Duration(milliseconds: 150),
  pageBuilder: (_, _, _) => const InvalidConnectLinkAlert(),
);

/// The Req 13 confirm (pack 253): "Connect to `name` at `normalized url`?",
/// or, when the URL is a saved server's, "Replace the access token for
/// `saved name`?" with the saved URL under it, never the link's name
/// (D7 (4)). Cancel (left) and Connect (right). Connect probes through
/// [ServerConnect.probeAndSave] (D14) and pops with the saved server once
/// a probe connected; a failed probe saves nothing and shows its error
/// under the URL, Connect becoming Retry. Cancel, a tap outside or any
/// other dismissal (also during a probe, whose answer is then ignored)
/// drops the code. Once a probe answered and the confirm was still up,
/// [ServerConnect.probeAndSave] saves on a connected answer: from then
/// until its outcome, Cancel and a tap outside do nothing, so a Cancel
/// never closes the confirm while the server is being saved.
class ConnectLinkConfirm extends ConsumerStatefulWidget {
  const ConnectLinkConfirm({super.key, required this.code});

  final ConnectCode code;

  @override
  ConsumerState<ConnectLinkConfirm> createState() => _ConnectLinkConfirmState();
}

class _ConnectLinkConfirmState extends ConsumerState<ConnectLinkConfirm> {
  ModalRoute<Object?>? _route;

  /// A probe is running: Connect (or Retry) ignores taps.
  bool _probing = false;

  /// Cancelled or connected: nothing more happens.
  bool _closed = false;

  /// The probe answered while the confirm was up: a connected answer is
  /// being saved, so Cancel and a tap outside do nothing until the outcome.
  bool _committing = false;

  /// Created when [_committing] starts; completes once the save's outcome
  /// was handled (or the confirm went away).
  Completer<void>? _commit;

  /// The last probe's failure, shown under the URL.
  String? _error;

  /// The saved server the confirm names, frozen while a probe runs and
  /// after it, so a save does not change the copy.
  SavedServer? _frozen;
  bool _isFrozen = false;

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    _route = ModalRoute.of(context);
  }

  @override
  void dispose() {
    _closed = true;
    _endCommit();
    super.dispose();
  }

  void _endCommit() {
    final commit = _commit;
    if (commit != null && !commit.isCompleted) commit.complete();
  }

  /// Whether this confirm is gone or going: a probe's answer is ignored.
  bool get _gone => _closed || !mounted || !(_route?.isActive ?? false);

  SavedServer? _match() => savedServerMatching(
    ref.read(settingsProvider).savedServers,
    widget.code.server,
  );

  String _name(SavedServer? saved) {
    if (saved != null) return saved.name;
    final name = widget.code.name.trim();
    if (name.isNotEmpty) return name;
    return httpServerHost(widget.code.server) ?? '';
  }

  Future<void> _connect() async {
    if (_probing || _gone) return;
    try {
      await _probeAndSave();
    } finally {
      _endCommit();
    }
  }

  Future<void> _probeAndSave() async {
    final code = widget.code;
    final saved = _match();
    setState(() {
      _probing = true;
      _frozen = saved;
      _isFrozen = true;
    });
    final ConnectOutcome outcome;
    try {
      outcome = await ref
          .read(serverConnectProvider)
          .probeAndSave(
            url: code.server,
            token: code.token,
            name: code.name,
            cancelled: _probeAnswered,
            // The link's token is not accepted until saved: a failed or
            // cancelled probe leaves the saved server's status alone.
            unacceptedToken: true,
          );
    } on Object {
      if (!_gone) {
        setState(() {
          _probing = false;
          _committing = false;
          _isFrozen = false;
        });
      }
      rethrow;
    }
    if (_gone) return;
    switch (outcome) {
      case ConnectSaved(:final server):
        _close(server);
      case ConnectProbeFailed(:final probe):
        setState(() {
          _probing = false;
          _committing = false;
          _isFrozen = false;
          _error = connectLinkErrorText(
            probe,
            url: code.server,
            name: _name(saved),
          );
        });
      case ConnectBadUrl():
        setState(() {
          _probing = false;
          _committing = false;
          _isFrozen = false;
          _error = urlRuleText;
        });
      case ConnectUrlTaken() || ConnectCancelled():
        setState(() {
          _probing = false;
          _committing = false;
          _isFrozen = false;
        });
    }
  }

  /// [ServerConnect.probeAndSave]'s `cancelled`, asked once the probe
  /// answered: true when the confirm is gone (nothing is saved). Otherwise
  /// a connected answer is saved from here on, so the confirm stops
  /// closing on Cancel or a tap outside until the outcome.
  bool _probeAnswered() {
    if (_gone) return true;
    _commit = Completer<void>();
    setState(() => _committing = true);
    return false;
  }

  void _cancel() {
    if (_gone || _committing) return;
    // The open note's save goes first (Q12), then the confirm closes.
    ref.read(incomingLinksProvider.notifier).flushOpenNoteNow();
    _close(null);
  }

  /// Pops this confirm with [result] (the saved server, or null).
  void _close(SavedServer? result) {
    _closed = true;
    final route = _route;
    if (route == null) return;
    final navigator = Navigator.of(context);
    if (route.isCurrent) {
      navigator.pop(result);
    } else {
      navigator.removeRoute(route, result);
    }
  }

  @override
  Widget build(BuildContext context) {
    final servers = ref.watch(settingsProvider.select((s) => s.savedServers));
    final saved = _isFrozen
        ? _frozen
        : savedServerMatching(servers, widget.code.server);
    final title = saved != null
        ? 'Replace the access token for ${saved.name}?'
        : 'Connect to ${_name(null)} at '
              '${normalizeServerUrl(widget.code.server)}?';
    final detail = saved?.url;
    final error = _error;
    return PopScope<Object?>(
      canPop: !_committing,
      child: _alert(title, detail, error),
    );
  }

  Widget _alert(String title, String? detail, String? error) {
    return _IosAlert(
      alertKey: const Key('mobile-link-confirm'),
      width: 300,
      top: 290,
      body: [
        _AlertTitle(title, last: detail == null && error == null),
        if (detail != null)
          Padding(
            padding: EdgeInsets.fromLTRB(16, 0, 16, error == null ? 18 : 4),
            child: Text(
              detail,
              textAlign: TextAlign.center,
              style: OmType.sans(size: 14, height: 1.36, color: OmColors.fg1),
            ),
          ),
        if (error != null)
          Padding(
            padding: const EdgeInsets.fromLTRB(16, 0, 16, 18),
            child: Semantics(
              liveRegion: true,
              child: Text(
                error,
                key: const Key('mobile-link-error'),
                textAlign: TextAlign.center,
                style: OmType.sans(
                  size: 14,
                  height: 1.36,
                  color: OmColors.danger,
                ),
              ),
            ),
          ),
      ],
      buttons: [
        _AlertButton(
          key: const Key('mobile-link-cancel'),
          label: 'Cancel',
          weight: FontWeight.w400,
          enabled: !_committing,
          onTap: _cancel,
        ),
        if (error == null)
          _AlertButton(
            key: const Key('mobile-link-connect'),
            label: 'Connect',
            busy: _probing,
            onTap: _connect,
          )
        else
          _AlertButton(
            key: const Key('mobile-link-retry'),
            label: 'Retry',
            busy: _probing,
            onTap: _connect,
          ),
      ],
    );
  }
}

/// A failed probe's title (A3's outcome copy, pack 252; Q12): "Can't reach
/// `host:port`", "`name` didn't accept this access token", or the desktop
/// copy in sentence case for the outcomes with no board.
String connectLinkErrorText(
  ServerProbe probe, {
  required String url,
  required String name,
}) => switch (probe.kind) {
  ServerProbeKind.unreachable ||
  ServerProbeKind.connected => "Can't reach ${serverAuthority(url)}",
  ServerProbeKind.unauthorized => "$name didn't accept this access token",
  ServerProbeKind.agentToken => agentTokenText,
  ServerProbeKind.notMemex => hostedNotMemexMessage(normalizeServerUrl(url)),
  ServerProbeKind.apiMismatch =>
    hostedApiMismatchMessage(name, probe.serverVersion ?? '').replaceAllMapped(
      RegExp(r'([.!?] )([a-z])'),
      (m) => '${m[1]}${m[2]!.toUpperCase()}',
    ),
};

/// The invalid-link alert (Q12, pack 253): 280 wide at y=300, the text and
/// one full-width OK. It shows no part of the link.
class InvalidConnectLinkAlert extends StatelessWidget {
  const InvalidConnectLinkAlert({super.key});

  @override
  Widget build(BuildContext context) => _IosAlert(
    alertKey: const Key('mobile-link-invalid'),
    width: 280,
    top: 300,
    body: const [_AlertTitle(invalidConnectLinkText, last: true)],
    buttons: [
      _AlertButton(
        key: const Key('mobile-link-invalid-ok'),
        label: 'OK',
        onTap: () => Navigator.of(context).pop(),
      ),
    ],
  );
}

/// The alert's title block (pack common.md): Inter Tight 600 17/1.29
/// `fg0`, centred, pad [20,16,4,16], or [20,16,18,16] when nothing follows.
class _AlertTitle extends StatelessWidget {
  const _AlertTitle(this.text, {required this.last});

  final String text;
  final bool last;

  @override
  Widget build(BuildContext context) => Padding(
    padding: EdgeInsets.fromLTRB(16, 20, 16, last ? 18 : 4),
    child: Text(
      text,
      textAlign: TextAlign.center,
      style: OmType.sans(size: 17, height: 1.29, weight: FontWeight.w600),
    ),
  );
}

/// An iOS alert (pack common.md "iOS alert"): [width] wide, centred, its
/// top at [top] of an 844-high screen (scaled to other heights, raised
/// when it would not fit); `surface4`, r16, ring alpha 36; [body] above a
/// row of equal [buttons] with 1 px separators.
class _IosAlert extends StatelessWidget {
  const _IosAlert({
    required this.alertKey,
    required this.width,
    required this.top,
    required this.body,
    required this.buttons,
  });

  /// The alert box's Key (its geometry is the alert's, not the screen's).
  final Key alertKey;
  final double width;
  final double top;
  final List<Widget> body;
  final List<Widget> buttons;

  @override
  Widget build(BuildContext context) => CustomSingleChildLayout(
    delegate: _AlertPlacement(width: width, top: top),
    child: Material(
      key: alertKey,
      type: MaterialType.transparency,
      child: ClipRRect(
        borderRadius: BorderRadius.circular(16),
        child: DecoratedBox(
          decoration: BoxDecoration(
            color: OmColors.surface4,
            borderRadius: BorderRadius.circular(16),
            border: Border.all(color: _ring),
          ),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              Flexible(
                child: SingleChildScrollView(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.stretch,
                    children: body,
                  ),
                ),
              ),
              DecoratedBox(
                decoration: BoxDecoration(
                  border: Border(top: BorderSide(color: _separator)),
                ),
                child: IntrinsicHeight(
                  child: Row(
                    crossAxisAlignment: CrossAxisAlignment.stretch,
                    children: [
                      for (final (i, button) in buttons.indexed)
                        Expanded(
                          child: i == 0
                              ? button
                              : DecoratedBox(
                                  decoration: BoxDecoration(
                                    border: Border(
                                      left: BorderSide(color: _separator),
                                    ),
                                  ),
                                  child: button,
                                ),
                        ),
                    ],
                  ),
                ),
              ),
            ],
          ),
        ),
      ),
    ),
  );
}

/// Places the alert [width] wide (at most the screen less 16 a side),
/// centred, its top at [top] of 844 scaled to the screen's height, raised
/// so it ends at least 16 above the bottom.
class _AlertPlacement extends SingleChildLayoutDelegate {
  const _AlertPlacement({required this.width, required this.top});

  final double width;
  final double top;

  static const _margin = 16.0;

  @override
  BoxConstraints getConstraintsForChild(BoxConstraints constraints) {
    final w = math.min(
      width,
      math.max(0.0, constraints.maxWidth - 2 * _margin),
    );
    return BoxConstraints(
      minWidth: w,
      maxWidth: w,
      maxHeight: math.max(0.0, constraints.maxHeight - 2 * _margin),
    );
  }

  @override
  Offset getPositionForChild(Size size, Size childSize) {
    final wanted = top * size.height / 844;
    final lowest = size.height - _margin - childSize.height;
    final y = math.max(_margin, math.min(wanted, lowest));
    return Offset((size.width - childSize.width) / 2, y);
  }

  @override
  bool shouldRelayout(_AlertPlacement old) =>
      old.width != width || old.top != top;
}

/// One alert button (pack common.md): at least 46 high, [label] Inter
/// Tight 17 `accent` at [weight], one VoiceOver button. While [busy] it
/// shows a 16 px spinner and ignores taps; while not [enabled] it keeps
/// its label and ignores taps.
class _AlertButton extends StatelessWidget {
  const _AlertButton({
    super.key,
    required this.label,
    required this.onTap,
    this.weight = FontWeight.w600,
    this.busy = false,
    this.enabled = true,
  });

  final String label;
  final VoidCallback onTap;
  final FontWeight weight;
  final bool busy;
  final bool enabled;

  @override
  Widget build(BuildContext context) {
    final active = enabled && !busy;
    final onTap = active ? this.onTap : null;
    return Semantics(
      button: true,
      enabled: active,
      label: label,
      onTap: onTap,
      excludeSemantics: true,
      child: GestureDetector(
        behavior: HitTestBehavior.opaque,
        onTap: onTap,
        child: ConstrainedBox(
          constraints: const BoxConstraints(minHeight: 46),
          child: Padding(
            padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 4),
            child: Center(
              child: busy
                  ? const SizedBox.square(
                      dimension: 16,
                      child: CircularProgressIndicator(
                        strokeWidth: 2,
                        color: OmColors.accent,
                      ),
                    )
                  : Text(
                      label,
                      textAlign: TextAlign.center,
                      style: OmType.sans(
                        size: 17,
                        height: 1.2,
                        weight: weight,
                        color: OmColors.accent,
                      ),
                    ),
            ),
          ),
        ),
      ),
    );
  }
}
