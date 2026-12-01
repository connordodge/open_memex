import 'dart:async';
import 'dart:math' as math;

import 'package:flutter/rendering.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:lucide_icons_flutter/lucide_icons.dart';
import 'package:material_ui/material_ui.dart';

import '../../editor/conflict_merge.dart';
import '../../state/device_word.dart';
import '../../state/editor_controller.dart';
import '../../state/hosted_connection_state.dart';
import '../../state/pending_saves.dart';
import '../../state/vault_access_state.dart';
import '../../state/vault_state.dart';
import '../../theme/colors.dart';
import '../../theme/typography.dart';
import '../shell/mobile_chrome.dart';
import 'mobile_editor.dart' show mobilePersonText;

// Keys of pack 264.
const _copyKey = Key('mobile-conflict-copy');
const _reloadKey = Key('mobile-conflict-reload');
const _confirmKey = Key('mobile-conflict-discard-confirm');
const _discardKey = Key('mobile-conflict-discard');
const _cancelKey = Key('mobile-conflict-cancel');

/// The Key of hunk block [n] (from 0, in note order).
Key _hunkKey(int n) => Key('mobile-conflict-hunk-$n');

/// The share of the editor's height above the keyboard the view takes at
/// most (lead ruling L-264b-1): it scrolls inside beyond that, so the field
/// below stays usable.
const _heightShare = 0.45;

/// True while the open hosted vault's server answered the last request
/// (`HostedConnectionStatus.connected`).
final _serverConnectedProvider = Provider.autoDispose<bool>((ref) {
  final vault = ref.watch(currentVaultProvider);
  if (vault is! HostedVaultRef) return false;
  return ref.watch(hostedConnectionStatusProvider(vault.serverId)) ==
      HostedConnectionStatus.connected;
});

/// The Mobile app's version conflict view of note [noteId] (A4.5, Req 45),
/// shown in the editor's conflict slot (`mobileEditorConflictSlotProvider`)
/// between the header and the field (lead ruling L-264b-1).
///
/// While the open note is in a version conflict it shows, top to bottom:
/// the "Not saved to `<server>` yet" pill when the editor's own pill does
/// not (no queued save of the note; lead ruling Q1, part 2), the danger
/// banner, one block per conflicting place in note order (the local lines
/// under "THIS IPHONE"/"THIS IPAD", the server's under "ON `<SERVER>`"),
/// then "Copy my text" and "Reload from `<server>`" (the A4.9 discard
/// confirm). It is capped at [_heightShare] of the editor's height above
/// the keyboard and scrolls inside.
///
/// It keeps the last conflict's places while the text is dirty or saving
/// after it, takes a newer conflict's places, and is gone once the status
/// is clean or idle (a save went through, or [EditorController.reloadFromServer]
/// ran) (lead ruling Q1). A conflict with no merge data (a held conflict
/// restored from the queue, a server title rename, the Vault Guide) reads
/// the server body and merges against the editor's base text, or shows the
/// whole person section against the server's when no base is known (lead
/// ruling L-264b-2).
class ConflictView extends ConsumerStatefulWidget {
  const ConflictView({super.key, required this.noteId});

  final String noteId;

  @override
  ConsumerState<ConflictView> createState() => _ConflictViewState();
}

class _ConflictViewState extends ConsumerState<ConflictView> {
  /// True while the view shows: from a conflict until the status is clean
  /// or idle.
  bool _open = false;

  /// The conflicting places shown (the last known ones).
  List<ConflictHunk> _hunks = const [];

  /// The (text, base version) the last server read was started for.
  (String, int?)? _fetchedFor;

  /// Numbers server reads: a read lands only while it is the latest.
  int _fetchSeq = 0;

  /// True while the discard confirm is open.
  bool _confirming = false;

  /// True while a reload runs.
  bool _reloading = false;

  @override
  void initState() {
    super.initState();
    ref.listenManual(editorControllerProvider, (_, next) => _onState(next));
    // A no-data conflict's server read is retried when it could now
    // succeed: vault access appears, or the server answers again (a held
    // conflict opened while the server was unreachable). A vault revision
    // bump reads again even after a read that landed, so the places follow
    // a server note that changed again while the local text did not.
    ref.listenManual(vaultAccessProvider, (_, next) {
      if (next != null) _refetch();
    });
    ref.listenManual(_serverConnectedProvider, (previous, next) {
      if (next && previous != true) _refetch();
    });
    ref.listenManual(vaultRevisionProvider, (_, _) => _refetch(force: true));
    _onState(ref.read(editorControllerProvider), initial: true);
  }

  /// Starts the server read of an open no-data conflict again: always when
  /// [force], otherwise only when no read is in flight or landed for the
  /// current (text, base version) (the last one failed or never started).
  void _refetch({bool force = false}) {
    if (!mounted || !_open) return;
    final editor = ref.read(editorControllerProvider.notifier);
    if (editor.activeNoteId != widget.noteId) return;
    final state = ref.read(editorControllerProvider);
    if (state.status != SaveStatus.conflict) return;
    if (state.conflictHunks.isNotEmpty) return;
    final key = (state.contentMd, state.lastSavedVersion);
    if (!force && key == _fetchedFor) return;
    _fetchedFor = key;
    unawaited(_fetch(state.contentMd, ++_fetchSeq));
  }

  void _onState(EditorStateValue next, {bool initial = false}) {
    if (!mounted) return;
    final editor = ref.read(editorControllerProvider.notifier);
    var open = _open;
    var hunks = _hunks;
    if (editor.activeNoteId != widget.noteId) {
      open = false;
      hunks = const [];
      _fetchedFor = null;
      _fetchSeq++;
    } else {
      switch (next.status) {
        case SaveStatus.conflict:
          open = true;
          if (next.conflictHunks.isNotEmpty) {
            hunks = next.conflictHunks;
            _fetchedFor = null;
            _fetchSeq++;
          } else {
            final key = (next.contentMd, next.lastSavedVersion);
            if (key != _fetchedFor) {
              _fetchedFor = key;
              unawaited(_fetch(next.contentMd, ++_fetchSeq));
            }
          }
        case SaveStatus.clean || SaveStatus.idle:
          open = false;
          hunks = const [];
          _fetchedFor = null;
          _fetchSeq++;
        case SaveStatus.dirty || SaveStatus.saving || SaveStatus.error:
          break;
      }
    }
    if (open == _open && identical(hunks, _hunks)) return;
    if (initial) {
      _open = open;
      _hunks = hunks;
    } else {
      setState(() {
        _open = open;
        _hunks = hunks;
      });
    }
  }

  /// Reads the server body of the note and computes the conflicting places
  /// of local text [local] (lead ruling L-264b-2).
  ///
  /// When the read cannot start or fails, the banner and buttons stay and
  /// the read is marked not done, so [_refetch] starts it again once vault
  /// access appears, the server answers again or the vault revision moves.
  Future<void> _fetch(String local, int seq) async {
    final access = ref.read(vaultAccessProvider);
    if (access == null) {
      _fetchFailed(seq);
      return;
    }
    final base = ref.read(editorControllerProvider.notifier).baseText;
    final String server;
    try {
      final note = await access.notes.getNote(widget.noteId);
      if (note == null) {
        _fetchFailed(seq);
        return;
      }
      server = note.contentMd;
    } on Object {
      _fetchFailed(seq);
      return;
    }
    if (!mounted || seq != _fetchSeq) return;
    setState(() => _hunks = _hunksOf(base, local, server));
  }

  /// Marks read [seq] not done while it is the latest, so it is retried.
  void _fetchFailed(int seq) {
    if (mounted && seq == _fetchSeq) _fetchedFor = null;
  }

  void _copy() {
    final text = ref.read(editorControllerProvider).contentMd;
    unawaited(Clipboard.setData(ClipboardData(text: text)));
  }

  Future<void> _confirmReload(String server, String device) async {
    if (_confirming || _reloading) return;
    final editor = ref.read(editorControllerProvider.notifier);
    final title = ref.read(editorControllerProvider).title;
    _confirming = true;
    final bool? discard;
    try {
      discard = await showGeneralDialog<bool>(
        context: context,
        barrierDismissible: false,
        barrierColor: const Color(0x8C000000),
        transitionDuration: const Duration(milliseconds: 150),
        pageBuilder: (_, _, _) =>
            _DiscardConfirm(title: title, server: server, device: device),
        transitionBuilder: (_, animation, _, child) =>
            FadeTransition(opacity: animation, child: child),
      );
    } finally {
      _confirming = false;
    }
    if (discard != true || _reloading) return;
    if (editor.activeNoteId != widget.noteId) return;
    _reloading = true;
    try {
      await editor.reloadFromServer();
    } on Object {
      // The read failed: nothing was discarded and the view stays.
    } finally {
      _reloading = false;
    }
  }

  @override
  Widget build(BuildContext context) {
    if (!_open) return const SizedBox.shrink();
    final vault = ref.watch(currentVaultProvider);
    if (vault is! HostedVaultRef) return const SizedBox.shrink();
    final server = ref.watch(hostedServerNameProvider(vault.serverId));
    final device = ref.watch(deviceWordProvider);
    final queued = ref
        .watch(pendingSaveQueueProvider)
        .any((q) => q.vault == vault && q.save.noteId == widget.noteId);
    return _HeightCap(
      share: _heightShare,
      keyboard: MediaQuery.viewInsetsOf(context).bottom,
      window: MediaQuery.sizeOf(context).height,
      child: SingleChildScrollView(
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            if (!queued)
              Padding(
                padding: const EdgeInsets.fromLTRB(20, 8, 20, 4),
                child: Align(
                  alignment: Alignment.centerLeft,
                  child: _UnsentPill(server: server),
                ),
              ),
            Padding(
              padding: const EdgeInsets.fromLTRB(12, 4, 12, 0),
              child: _DangerBanner(
                text: 'This line changed on $server too. Nothing was saved.',
              ),
            ),
            for (final (i, hunk) in _hunks.indexed)
              Padding(
                padding: const EdgeInsets.fromLTRB(12, 8, 12, 0),
                child: _HunkBlock(
                  key: _hunkKey(i),
                  hunk: hunk,
                  local: 'THIS ${device.toUpperCase()}',
                  server: 'ON ${server.toUpperCase()}',
                ),
              ),
            Padding(
              padding: const EdgeInsets.fromLTRB(20, 14, 20, 8),
              child: _Actions(
                server: server,
                onCopy: _copy,
                onReload: () => unawaited(_confirmReload(server, device)),
              ),
            ),
          ],
        ),
      ),
    );
  }
}

/// The conflicting places of local body [local] against server body
/// [server]: [mergeNonDaily] against [base] when it is known (none when the
/// merge finds no line changed on both sides), else one place holding the
/// whole person section of each (lead ruling L-264b-2).
List<ConflictHunk> _hunksOf(String? base, String local, String server) {
  if (base != null) {
    return switch (mergeNonDaily(base: base, local: local, server: server)) {
      NonDailyOverlap(:final hunks) => hunks,
      NonDailyMerged() => const [],
    };
  }
  final mine = mobilePersonText(local, isDaily: false);
  final theirs = mobilePersonText(server, isDaily: false);
  return [
    ConflictHunk(
      localStart: 0,
      localEnd: _lines(mine).length,
      serverStart: 0,
      serverEnd: _lines(theirs).length,
      yours: mine,
      theirs: theirs,
    ),
  ];
}

/// The lines of [text], without their `\n`; a final `\n` ends the last.
List<String> _lines(String text) {
  if (text.isEmpty) return const [];
  final lines = text.split('\n');
  if (text.endsWith('\n')) lines.removeLast();
  return lines;
}

/// Caps its child's height at [share] of the editor's height above the
/// keyboard: the height of the nearest ancestor laid out with a bounded
/// height (the editor's column) less the [keyboard] inset. [keyboard] and
/// [window] (the window height) relayout it when they change.
class _HeightCap extends SingleChildRenderObjectWidget {
  const _HeightCap({
    required this.share,
    required this.keyboard,
    required this.window,
    required super.child,
  });

  final double share;
  final double keyboard;
  final double window;

  @override
  _RenderHeightCap createRenderObject(BuildContext context) =>
      _RenderHeightCap(share, keyboard, window);

  @override
  void updateRenderObject(BuildContext context, _RenderHeightCap render) {
    render
      ..share = share
      ..keyboard = keyboard
      ..window = window;
  }
}

class _RenderHeightCap extends RenderProxyBox {
  _RenderHeightCap(this._share, this._keyboard, this._window);

  double _share;
  set share(double v) {
    if (v == _share) return;
    _share = v;
    markNeedsLayout();
  }

  double _keyboard;
  set keyboard(double v) {
    if (v == _keyboard) return;
    _keyboard = v;
    markNeedsLayout();
  }

  double _window;
  set window(double v) {
    if (v == _window) return;
    _window = v;
    markNeedsLayout();
  }

  /// The height of the nearest ancestor laid out with a bounded height,
  /// else the window's.
  double _editorHeight() {
    for (var p = parent; p != null; p = p.parent) {
      if (p is RenderBox && p.constraints.hasBoundedHeight) {
        return p.constraints.maxHeight;
      }
    }
    return _window;
  }

  @override
  void performLayout() {
    final child = this.child;
    final cap = math.max(0.0, (_editorHeight() - _keyboard) * _share);
    final inner = constraints.copyWith(
      maxHeight: math.min(constraints.maxHeight, cap),
      minHeight: math.min(constraints.minHeight, cap),
    );
    if (child == null) {
      size = inner.smallest;
      return;
    }
    child.layout(inner, parentUsesSize: true);
    size = constraints.constrain(child.size);
  }
}

/// The "Not saved to `<server>` yet" pill (A4.3, pack 261 warn pill): 26
/// high, r13, `warnBg`, a 7 pt `warn` dot and mono 500 13 `warn` text.
class _UnsentPill extends StatelessWidget {
  const _UnsentPill({required this.server});

  final String server;

  @override
  Widget build(BuildContext context) => ConstrainedBox(
    constraints: const BoxConstraints(minHeight: 26, maxWidth: 350),
    child: DecoratedBox(
      decoration: BoxDecoration(
        color: OmColors.warnBg,
        borderRadius: BorderRadius.circular(13),
      ),
      child: Padding(
        padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 4),
        child: Row(
          mainAxisSize: MainAxisSize.min,
          children: [
            const DecoratedBox(
              decoration: BoxDecoration(
                color: OmColors.warn,
                shape: BoxShape.circle,
              ),
              child: SizedBox(width: 7, height: 7),
            ),
            const SizedBox(width: 7),
            Flexible(
              child: Text(
                'Not saved to $server yet',
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
                style: OmType.mono(
                  size: 13,
                  height: 1.2,
                  weight: FontWeight.w500,
                  color: OmColors.warn,
                ),
              ),
            ),
          ],
        ),
      ),
    ),
  );
}

/// The danger banner (A4.5): at least 56 high, r12, `dangerBg` ringed by
/// `dangerLine`, padded [8, 6, 8, 12]: triangleAlert 22 `danger`, 10 gap,
/// [text] in Inter Tight 15/1.33 `fg0`. No button.
class _DangerBanner extends StatelessWidget {
  const _DangerBanner({required this.text});

  final String text;

  @override
  Widget build(BuildContext context) => ConstrainedBox(
    constraints: const BoxConstraints(minHeight: 56),
    child: DecoratedBox(
      decoration: BoxDecoration(
        color: OmColors.dangerBg,
        borderRadius: BorderRadius.circular(12),
        border: Border.all(color: OmColors.dangerLine),
      ),
      child: Padding(
        padding: const EdgeInsets.fromLTRB(12, 8, 6, 8),
        child: Row(
          children: [
            const Icon(
              LucideIcons.triangleAlert,
              size: 22,
              color: OmColors.danger,
            ),
            const SizedBox(width: 10),
            Expanded(
              child: Text(
                text,
                style: OmType.sans(size: 15, height: 1.33, color: OmColors.fg0),
              ),
            ),
          ],
        ),
      ),
    ),
  );
}

/// Markers (list, task, heading, quote) at a line's start, drawn in `fg2`.
final _marker = RegExp(
  r'^(?:#{1,6}(?= |$) ?|[ \t]*(?:[-*+] \[[ xX]\] |[-*+] |\d{1,9}[.)] |> ))',
);

/// One conflicting place (A4.5 hunk block): r8, `dangerBg` ringed by
/// `dangerLine`, padded 8: the [local] eyebrow (`danger`), the local lines
/// in full (`fg0`), 5 pt, the [server] eyebrow (`fg2`), the server lines
/// in full (`fg1`). Lines wrap; markers are `fg2`.
class _HunkBlock extends StatelessWidget {
  const _HunkBlock({
    super.key,
    required this.hunk,
    required this.local,
    required this.server,
  });

  final ConflictHunk hunk;
  final String local;
  final String server;

  static TextStyle _eyebrow(Color color) => OmType.mono(
    size: 11,
    height: 1.45,
    weight: FontWeight.w500,
    letterSpacing: 1,
    color: color,
  );

  static Widget _line(String line, Color color) {
    final marker = _marker.firstMatch(line);
    final at = marker?.end ?? 0;
    return Text.rich(
      TextSpan(
        children: [
          if (at > 0)
            TextSpan(
              text: line.substring(0, at),
              style: const TextStyle(color: OmColors.fg2),
            ),
          TextSpan(text: line.substring(at)),
        ],
      ),
      style: mobileBodyStyle().copyWith(color: color),
    );
  }

  @override
  Widget build(BuildContext context) => DecoratedBox(
    decoration: BoxDecoration(
      color: OmColors.dangerBg,
      borderRadius: BorderRadius.circular(8),
      border: Border.all(color: OmColors.dangerLine),
    ),
    child: Padding(
      padding: const EdgeInsets.all(8),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Text(local, style: _eyebrow(OmColors.danger)),
          for (final l in _lines(hunk.yours)) _line(l, OmColors.fg0),
          const SizedBox(height: 5),
          Text(server, style: _eyebrow(OmColors.fg2)),
          for (final l in _lines(hunk.theirs)) _line(l, OmColors.fg1),
        ],
      ),
    ),
  );
}

/// "Copy my text" and "Reload from `<server>`" side by side (gap 10), or
/// stacked at full width when a label does not fit its half (large text).
class _Actions extends StatelessWidget {
  const _Actions({
    required this.server,
    required this.onCopy,
    required this.onReload,
  });

  final String server;
  final VoidCallback onCopy;
  final VoidCallback onReload;

  @override
  Widget build(BuildContext context) {
    final reload = 'Reload from $server';
    return LayoutBuilder(
      builder: (context, constraints) {
        final half = (constraints.maxWidth - 10) / 2;
        final style = _ActionButton.labelStyle();
        // Padding 12 each side, the 16 pt icon and its 8 pt gap.
        bool fits(String label) =>
            mobileTextWidth(context, label, style) + 24 + 16 + 8 <= half;
        final copy = _ActionButton(
          key: _copyKey,
          icon: LucideIcons.copy,
          label: 'Copy my text',
          onTap: onCopy,
        );
        final reloadButton = _ActionButton(
          key: _reloadKey,
          icon: LucideIcons.rotateCw,
          label: reload,
          onTap: onReload,
        );
        if (fits('Copy my text') && fits(reload)) {
          return Row(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Expanded(child: copy),
              const SizedBox(width: 10),
              Expanded(child: reloadButton),
            ],
          );
        }
        return Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [copy, const SizedBox(height: 10), reloadButton],
        );
      },
    );
  }
}

/// A conflict view button: at least 46 high, r10, `surface3` ringed at
/// alpha 31, its [icon] (16) and [label] (Inter Tight 500 16/1.2 `fg0`)
/// centred 8 apart; one VoiceOver button labelled [label].
class _ActionButton extends StatelessWidget {
  const _ActionButton({
    super.key,
    required this.icon,
    required this.label,
    required this.onTap,
  });

  final IconData icon;
  final String label;
  final VoidCallback onTap;

  static TextStyle labelStyle() => OmType.sans(
    size: 16,
    height: 1.2,
    weight: FontWeight.w500,
    color: OmColors.fg0,
  );

  @override
  Widget build(BuildContext context) => Semantics(
    container: true,
    button: true,
    label: label,
    excludeSemantics: true,
    onTap: onTap,
    child: GestureDetector(
      behavior: HitTestBehavior.opaque,
      onTap: onTap,
      child: Container(
        constraints: const BoxConstraints(minHeight: 46),
        padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 6),
        decoration: BoxDecoration(
          color: OmColors.surface3,
          borderRadius: BorderRadius.circular(10),
          border: Border.all(color: const Color(0xFFFFFCF0).withAlpha(31)),
        ),
        child: Row(
          mainAxisAlignment: MainAxisAlignment.center,
          children: [
            Icon(icon, size: 16, color: OmColors.fg0),
            const SizedBox(width: 8),
            Flexible(
              child: Text(
                label,
                textAlign: TextAlign.center,
                style: labelStyle(),
              ),
            ),
          ],
        ),
      ),
    ),
  );
}

/// The A4.9 discard confirm (iOS alert, 300 wide, Key
/// `mobile-conflict-discard-confirm`): "Discard your changes to `<title>`
/// and load the version on `<server>`?", "The note on this `<device>` is
/// replaced by the one on `<server>`.", then "Cancel" and "Discard". It closes with
/// true for Discard, false for Cancel; only the first press counts.
class _DiscardConfirm extends StatefulWidget {
  const _DiscardConfirm({
    required this.title,
    required this.server,
    required this.device,
  });

  final String title;
  final String server;
  final String device;

  @override
  State<_DiscardConfirm> createState() => _DiscardConfirmState();
}

class _DiscardConfirmState extends State<_DiscardConfirm> {
  bool _closed = false;

  void _close(bool discard) {
    if (_closed) return;
    _closed = true;
    Navigator.of(context).pop(discard);
  }

  @override
  Widget build(BuildContext context) {
    final separator = const Color(0xFFFFFCF0).withAlpha(20);
    final width = math.min(300.0, MediaQuery.sizeOf(context).width - 32);
    return DefaultTextStyle(
      style: OmType.sans(size: 17, height: 1.29, color: OmColors.fg0),
      child: Center(
        child: SafeArea(
          child: SingleChildScrollView(
            child: Container(
              key: _confirmKey,
              width: width,
              decoration: BoxDecoration(
                color: OmColors.surface4,
                borderRadius: BorderRadius.circular(16),
                border: Border.all(
                  color: const Color(0xFFFFFCF0).withAlpha(36),
                ),
              ),
              child: Column(
                mainAxisSize: MainAxisSize.min,
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  Padding(
                    padding: const EdgeInsets.fromLTRB(16, 20, 16, 4),
                    child: Text(
                      'Discard your changes to ${widget.title} and load '
                      'the version on ${widget.server}?',
                      textAlign: TextAlign.center,
                      style: OmType.sans(
                        size: 17,
                        height: 1.29,
                        weight: FontWeight.w600,
                        color: OmColors.fg0,
                      ),
                    ),
                  ),
                  Padding(
                    padding: const EdgeInsets.fromLTRB(16, 0, 16, 18),
                    child: Text(
                      'The note on this ${widget.device} is replaced by the '
                      'one on ${widget.server}.',
                      textAlign: TextAlign.center,
                      style: OmType.sans(
                        size: 14,
                        height: 1.36,
                        color: OmColors.fg1,
                      ),
                    ),
                  ),
                  ColoredBox(
                    color: separator,
                    child: const SizedBox(height: 1),
                  ),
                  IntrinsicHeight(
                    child: Row(
                      crossAxisAlignment: CrossAxisAlignment.stretch,
                      children: [
                        Expanded(
                          child: _AlertButton(
                            key: _cancelKey,
                            label: 'Cancel',
                            color: OmColors.accent,
                            weight: FontWeight.w400,
                            onTap: () => _close(false),
                          ),
                        ),
                        ColoredBox(
                          color: separator,
                          child: const SizedBox(width: 1),
                        ),
                        Expanded(
                          child: _AlertButton(
                            key: _discardKey,
                            label: 'Discard',
                            color: OmColors.danger,
                            weight: FontWeight.w600,
                            onTap: () => _close(true),
                          ),
                        ),
                      ],
                    ),
                  ),
                ],
              ),
            ),
          ),
        ),
      ),
    );
  }
}

/// An alert button: at least 46 high, [label] in Inter Tight 17 [weight]
/// [color], centred; one VoiceOver button labelled [label].
class _AlertButton extends StatelessWidget {
  const _AlertButton({
    super.key,
    required this.label,
    required this.color,
    required this.weight,
    required this.onTap,
  });

  final String label;
  final Color color;
  final FontWeight weight;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) => Semantics(
    container: true,
    button: true,
    label: label,
    excludeSemantics: true,
    onTap: onTap,
    child: GestureDetector(
      behavior: HitTestBehavior.opaque,
      onTap: onTap,
      child: ConstrainedBox(
        constraints: const BoxConstraints(minHeight: 46),
        child: Center(
          child: Padding(
            padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 4),
            child: Text(
              label,
              textAlign: TextAlign.center,
              style: OmType.sans(
                size: 17,
                height: 1.2,
                weight: weight,
                color: color,
              ),
            ),
          ),
        ),
      ),
    ),
  );
}
