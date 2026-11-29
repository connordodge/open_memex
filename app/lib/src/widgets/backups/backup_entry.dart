// WI #216 (U3, Spec #197 R49, R50; rulings D13, D18, D25, D29): the sidebar
// "backups" row under the vault pills (board A4 · 3, design pack 216). It
// reads the open vault's `VaultBackupsView` from `backupsControllerProvider`
// only, and its warning is A0's `backupWarningLine` (the view's
// `warningLine`). First built by WI #326 (#315 board B1).
import 'dart:async';

import 'package:material_ui/material_ui.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:lucide_icons_flutter/lucide_icons.dart';
import 'package:path/path.dart' as p;

import '../../state/backup_controller.dart';
import '../../state/backup_messages.dart';
import '../../state/backup_models.dart';
import '../../state/clock.dart';
import '../../state/hosted_identity.dart';
import '../../state/vault_state.dart';
import '../../theme/colors.dart';
import '../../theme/typography.dart';
import 'backup_keys.dart';
import 'backups_sheet.dart';

/// The warning row's border (board A4 · 3 #FFD27A45; no token).
final _warnLine = OmColors.warn.withAlpha(69);

/// The open vault's backups row. With a failed destination it is the amber
/// warning and reads the view's `warningLine` ("google drive backup failed",
/// "2 of 3 backups failed", "nas · /mnt/archive backup location missing").
/// On a server too old for destinations, a failed #315 server backup with no
/// such line reads "`<server>` backup failed". Waiting destinations never
/// warn: a vault whose destinations only wait reads "backups" and "waiting
/// for `<server>`". Otherwise it shows the
/// card's state: off, never, backing up… or the newest backup's age. A press
/// opens `showBackupsSheet`; a press while that sheet is still open from this
/// row opens no second one. While it shows an age, one `clockProvider` timer
/// redraws it when that text next turns. Renders nothing with no vault open.
class BackupEntry extends ConsumerStatefulWidget {
  const BackupEntry({super.key});

  @override
  ConsumerState<BackupEntry> createState() => _BackupEntryState();
}

class _BackupEntryState extends ConsumerState<BackupEntry> {
  Timer? _redraw;
  DateTime? _redrawAt;

  /// The sheet this row opened is still showing.
  bool _sheetOpen = false;

  @override
  void dispose() {
    _redraw?.cancel();
    super.dispose();
  }

  Future<void> _open(VaultRef vault) async {
    if (_sheetOpen) return;
    _sheetOpen = true;
    try {
      await showBackupsSheet(context, vault);
    } finally {
      _sheetOpen = false;
    }
  }

  @override
  Widget build(BuildContext context) {
    ref.watch(backupsControllerProvider);
    final vault = ref.watch(currentVaultProvider);
    final clock = ref.read(clockProvider);
    if (vault == null) {
      _scheduleRedraw(clock, null, null);
      return const SizedBox.shrink();
    }
    final view = ref.read(backupsControllerProvider.notifier).viewOf(vault);
    final now = clock.now();
    final (vaultName, serverName) = switch (vault) {
      LocalVaultRef(:final path) => (p.basename(path), null),
      HostedVaultRef(:final serverId, :final vaultName) => (
        vaultName,
        view.server?.serverName ??
            ref.watch(hostedServerNameProvider(serverId)),
      ),
    };
    final row = _rowOf(view, now, vaultName, serverName);
    _scheduleRedraw(clock, now, row.redrawAt);
    return Padding(
      padding: const EdgeInsets.fromLTRB(12, 0, 12, 10),
      child: KeyedSubtree(
        key: backupsEntryKey,
        child: _EntryBox(row: row, onPressed: () => _open(vault)),
      ),
    );
  }

  /// Keeps one timer, due at [at] (when the shown text next turns), or none
  /// when [at] is null.
  void _scheduleRedraw(AppClock clock, DateTime? now, DateTime? at) {
    if (at == _redrawAt && (at == null || _redraw != null)) return;
    _redraw?.cancel();
    _redraw = null;
    _redrawAt = at;
    if (now == null || at == null) return;
    _redraw = clock.after(at.difference(now), () {
      _redraw = null;
      _redrawAt = null;
      if (mounted) setState(() {});
    });
  }
}

/// What one row shows.
class _Row {
  const _Row({
    required this.icon,
    required this.iconColor,
    required this.label,
    required this.status,
    required this.semantics,
    this.warning = false,
    this.spinning = false,
    this.redrawAt,
  });

  final IconData icon;
  final Color iconColor;
  final String label;

  /// The mono text on the right; empty for none.
  final String status;

  /// The full semantic label (`backups for <vault>: <state>. open backups`).
  final String semantics;

  /// The amber failure look and the `backups-entry-warning` badge.
  final bool warning;
  final bool spinning;

  /// When the shown text (or its semantic label) next turns; null when it
  /// shows no time.
  final DateTime? redrawAt;
}

String _semantic(String vaultName, String state) =>
    'backups for $vaultName: $state. open backups';

_Row _plain(
  String vaultName, {
  required String status,
  required String state,
  IconData icon = LucideIcons.archive,
  Color iconColor = OmColors.fg2,
  bool spinning = false,
  DateTime? redrawAt,
}) => _Row(
  icon: icon,
  iconColor: iconColor,
  label: 'backups',
  status: status,
  semantics: _semantic(vaultName, state),
  spinning: spinning,
  redrawAt: redrawAt,
);

/// The row for [view] at [now]. [serverName] is set for a hosted vault.
_Row _rowOf(
  VaultBackupsView view,
  DateTime now,
  String vaultName,
  String? serverName,
) {
  final rows = [...?view.server?.destinations, ...view.desktop];
  final line = view.warningLine;
  if (line != null) return _warningRow(vaultName, line, rows, now);

  final server = view.server;
  final legacy = server?.state == ServerGroupState.tooOld
      ? server?.legacyStatus
      : null;
  // A too-old server's own backup (#315 status) failed: the amber row, as
  // the #315 entry read it ("nas backup failed"). `enabled: false` (no
  // `--backup-dir`) never warns.
  if (legacy != null &&
      serverName != null &&
      legacy.enabled != false &&
      legacy.lastAttemptFailed) {
    return _failedRow(
      vaultName,
      '$serverName backup failed',
      legacy.lastAttemptAt,
      now,
    );
  }
  if (view.card.state == BackupCardState.backingUp ||
      (legacy?.inProgress ?? false)) {
    return _plain(
      vaultName,
      status: 'backing up…',
      state: 'backing up',
      icon: LucideIcons.loaderCircle,
      iconColor: OmColors.info,
      spinning: true,
    );
  }

  if (rows.isNotEmpty && rows.every((r) => r.waiting != null)) {
    final text =
        serverName != null &&
            rows.any((r) => r.waiting == DestinationWaiting.serverUnreachable)
        ? 'waiting for $serverName'
        : 'vault folder not found';
    return _plain(
      vaultName,
      status: text,
      state: text,
      icon: LucideIcons.hourglass,
    );
  }

  if (rows.isEmpty && serverName != null && server != null) {
    switch (server.state) {
      case ServerGroupState.notConfigured:
        return _plain(
          vaultName,
          status: 'set on $serverName',
          state: 'set on $serverName',
        );
      case ServerGroupState.nothingKnownYet:
        // Nothing read from the server yet: nothing to say beyond the label.
        return _plain(vaultName, status: '', state: 'backups');
      case ServerGroupState.tooOld:
        // The #315 hosted states: not read yet (label only), `enabled:
        // false` ("set on <server>"), the last backup's age, or never run.
        if (legacy == null) {
          return _plain(vaultName, status: '', state: 'backups');
        }
        if (legacy.enabled == false) {
          return _plain(
            vaultName,
            status: 'set on $serverName',
            state: 'set on $serverName',
          );
        }
        final at = legacy.lastFileCreatedAt ?? legacy.lastSuccessAt;
        if (at != null) return _ok(vaultName, at, now);
        return _plain(vaultName, status: 'never', state: 'never backed up');
      case ServerGroupState.listed:
      case ServerGroupState.offline:
        break;
    }
  }

  final newest = view.card.newestSuccessAt;
  if (newest != null) return _ok(vaultName, newest, now);
  if (rows.isEmpty) return _plain(vaultName, status: 'off', state: 'off');
  return _plain(vaultName, status: 'never', state: 'never backed up');
}

/// The ok row: the check and the age of the newest backup [at].
_Row _ok(String vaultName, DateTime at, DateTime now) => _plain(
  vaultName,
  status: _age(at, now),
  state: 'last backup ${backupWhen(at, now)}',
  icon: LucideIcons.check,
  iconColor: OmColors.accent,
  redrawAt: _earlier(_ageTurn(at, now), _nextMidnight(now)),
);

/// The amber row reading [line]. With exactly one failed destination whose
/// failure has a time, the semantic label adds it ("… backup failed at
/// 14:00"); a missing server location never reads "failed at" (D25).
_Row _warningRow(
  String vaultName,
  String line,
  List<DestinationView> rows,
  DateTime now,
) {
  final failed = [
    for (final r in rows)
      if (backupWarningLine([r]) != null) r,
  ];
  final only = failed.length == 1 ? failed.single : null;
  final at = only != null && backupLocationMissingSummary([only]) == null
      ? only.failure?.at
      : null;
  return _failedRow(vaultName, line, at, now);
}

/// The amber row reading [line]; with a failure time [at] the semantic label
/// adds it ("… backup failed at 14:00").
_Row _failedRow(String vaultName, String line, DateTime? at, DateTime now) =>
    _Row(
      icon: LucideIcons.triangleAlert,
      iconColor: OmColors.warn,
      label: line,
      status: '',
      semantics: _semantic(
        vaultName,
        at == null ? line : '$line ${_failedAtText(at, now)}',
      ),
      warning: true,
      redrawAt: at == null ? null : _nextMidnight(now),
    );

/// [backupWhen] without its leading "today ": "at 14:00" today, "yesterday
/// at 09:00", "9 nov at 09:00".
String _failedAtText(DateTime at, DateTime now) {
  final when = backupWhen(at, now);
  const today = 'today ';
  return when.startsWith(today) ? when.substring(today.length) : when;
}

/// When [_age] of [at] next reads differently: the next whole minute, hour
/// or day since [at]. A time after [now] reads "just now" until a minute
/// after it.
DateTime _ageTurn(DateTime at, DateTime now) {
  final ago = now.difference(at);
  if (ago.inMinutes < 1) return at.add(const Duration(minutes: 1));
  if (ago.inHours < 1) return at.add(Duration(minutes: ago.inMinutes + 1));
  if (ago.inDays < 1) return at.add(Duration(hours: ago.inHours + 1));
  return at.add(Duration(days: ago.inDays + 1));
}

/// The next local midnight after [now], when "today" turns into "yesterday".
DateTime _nextMidnight(DateTime now) {
  final local = now.toLocal();
  return DateTime(local.year, local.month, local.day + 1);
}

DateTime _earlier(DateTime a, DateTime b) => a.isBefore(b) ? a : b;

/// "just now" (under a minute, or a time after [now]), "N min ago",
/// "N h ago", "N d ago".
String _age(DateTime at, DateTime now) {
  final ago = now.difference(at);
  if (ago.inMinutes < 1) return 'just now';
  if (ago.inHours < 1) return '${ago.inMinutes} min ago';
  if (ago.inDays < 1) return '${ago.inHours} h ago';
  return '${ago.inDays} d ago';
}

/// The tappable bordered box (board A4 · 3: pad [8,10], gap 8, radius 6,
/// icon 14, sans 13 / 1.3, the mono 11 status on the right): hover fill,
/// keyboard-focus border and ring, Enter / Space activation.
class _EntryBox extends StatefulWidget {
  const _EntryBox({required this.row, required this.onPressed});

  final _Row row;
  final VoidCallback onPressed;

  @override
  State<_EntryBox> createState() => _EntryBoxState();
}

class _EntryBoxState extends State<_EntryBox> {
  static const _shortcuts = <ShortcutActivator, Intent>{
    SingleActivator(LogicalKeyboardKey.enter): ActivateIntent(),
    SingleActivator(LogicalKeyboardKey.numpadEnter): ActivateIntent(),
    SingleActivator(LogicalKeyboardKey.space): ActivateIntent(),
  };

  late final Map<Type, Action<Intent>> _actions = {
    ActivateIntent: CallbackAction<ActivateIntent>(
      onInvoke: (_) {
        widget.onPressed();
        return null;
      },
    ),
  };

  bool _hover = false;
  bool _focus = false;

  @override
  Widget build(BuildContext context) {
    final row = widget.row;
    final warn = row.warning;
    final Color border = switch ((warn, _focus)) {
      (true, true) => OmColors.warn,
      (true, false) => _warnLine,
      (false, true) => OmColors.lineStrong,
      (false, false) => OmColors.line2,
    };
    final Color? fill = warn
        ? OmColors.warnBg
        : (_hover ? OmColors.surface3 : null);

    final Widget icon = warn
        ? IgnorePointer(
            child: KeyedSubtree(
              key: backupsEntryWarningKey,
              child: Icon(row.icon, size: 14, color: row.iconColor),
            ),
          )
        : row.spinning
        ? _Spinner(icon: row.icon, color: row.iconColor)
        : Icon(row.icon, size: 14, color: row.iconColor);

    final label = Text(
      row.label,
      style: OmType.sans(
        size: 13,
        height: 1.3,
        color: warn ? OmColors.warn : OmColors.fg0,
      ),
    );

    final box = Container(
      padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 8),
      decoration: BoxDecoration(
        color: fill,
        border: Border.all(color: border, width: 1),
        borderRadius: BorderRadius.circular(6),
      ),
      child: ExcludeSemantics(
        child: Row(
          children: [
            icon,
            const SizedBox(width: 8),
            if (row.status.isEmpty)
              Expanded(child: label)
            else ...[
              label,
              const SizedBox(width: 8),
              Expanded(
                child: Text(
                  row.status,
                  textAlign: TextAlign.end,
                  style: OmType.mono(
                    size: 11,
                    height: 1.2,
                    color: OmColors.fg2,
                  ),
                ),
              ),
            ],
          ],
        ),
      ),
    );

    return Semantics(
      container: true,
      button: true,
      label: row.semantics,
      onTap: widget.onPressed,
      child: FocusableActionDetector(
        shortcuts: _shortcuts,
        actions: _actions,
        mouseCursor: SystemMouseCursors.click,
        onShowFocusHighlight: (v) => setState(() => _focus = v),
        child: MouseRegion(
          onEnter: (_) => setState(() => _hover = true),
          onExit: (_) => setState(() => _hover = false),
          child: GestureDetector(
            behavior: HitTestBehavior.opaque,
            excludeFromSemantics: true,
            onTap: widget.onPressed,
            child: Stack(
              clipBehavior: Clip.none,
              children: [
                box,
                // Keyboard focus: a 2 px ring just outside the border, drawn
                // over nothing else and never hit.
                if (_focus)
                  Positioned(
                    left: -2,
                    top: -2,
                    right: -2,
                    bottom: -2,
                    child: IgnorePointer(
                      child: DecoratedBox(
                        decoration: BoxDecoration(
                          border: Border.all(
                            color: warn ? _warnLine : OmColors.accentGlow,
                            width: 2,
                          ),
                          borderRadius: BorderRadius.circular(8),
                        ),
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
}

/// The backing-up icon, turning while it is shown.
class _Spinner extends StatefulWidget {
  const _Spinner({required this.icon, required this.color});

  final IconData icon;
  final Color color;

  @override
  State<_Spinner> createState() => _SpinnerState();
}

class _SpinnerState extends State<_Spinner>
    with SingleTickerProviderStateMixin {
  late final AnimationController _turns = AnimationController(
    vsync: this,
    duration: const Duration(seconds: 1),
  );

  /// Turns unless the platform asks for reduced motion.
  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    if (MediaQuery.disableAnimationsOf(context)) {
      _turns.stop();
    } else if (!_turns.isAnimating) {
      _turns.repeat();
    }
  }

  @override
  void dispose() {
    _turns.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) => RotationTransition(
    turns: _turns,
    child: Icon(widget.icon, size: 14, color: widget.color),
  );
}
