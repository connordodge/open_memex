// WI #213 (U1a, Spec #197 R35-R37, R41, R42, R45-R47; rulings D13, D18, D26,
// D29, D29a, P7; design pack 213, option A): the Backups sheet host. It
// renders `backupsControllerProvider`'s view of one vault: the status card,
// the "on <server>" group (hosted vaults only, first) and the "on this
// computer" group, and shows U2's pages through `backupSheetRouteProvider`.
// It holds no schedule, CLI or polling logic; "back up now" is the
// controller's vault-wide action. Rows are U1b's `DestinationRow`.
import 'dart:math' as math;

import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:lucide_icons_flutter/lucide_icons.dart';
import 'package:material_ui/material_ui.dart' hide Radio, Switch;
import 'package:path/path.dart' as p;

import '../../state/backup_controller.dart';
import '../../state/backup_messages.dart';
import '../../state/backup_models.dart';
import '../../state/backup_schedule.dart' show BackupScheduleOff;
import '../../state/clock.dart';
import '../../state/settings.dart';
import '../../state/vault_open_hosted.dart' show hostedUnreachableMessage;
import '../../state/vault_ref.dart';
import '../../theme/colors.dart';
import '../../theme/typography.dart';
import 'add_destination_page.dart';
import 'backup_keys.dart';
import 'backup_sheet_primitives.dart';
import 'destination_row.dart';
import 'edit_destination_page.dart';

part 'backups_sheet_copy.dart';
part 'backups_sheet_widgets.dart';

// A local Key the design adds: the command palette test and the backups
// robot find the close button by it.
const _closeKey = Key('backups-close');

/// Opens the Backups sheet for [vault] (the setup-sheet pattern: a 620-wide
/// panel). Completes when the sheet closes (the close button, Escape or a
/// tap outside). Tells the destinations controller the sheet opened and
/// closed, which scopes a hosted vault's poll; until U5 (#220) the #315
/// controller is told too.
Future<void> showBackupsSheet(BuildContext context, VaultRef vault) async {
  // The dialog is built under the root navigator, outside the caller's
  // subtree: hand it the caller's container.
  final container = ProviderScope.containerOf(context, listen: false);
  final legacy = container.read(backupControllerProvider.notifier);
  final backups = container.read(backupsControllerProvider.notifier);
  legacy.openSheet(vault);
  backups.openSheet(vault);
  try {
    await showGeneralDialog<void>(
      context: context,
      barrierDismissible: true,
      barrierLabel: _close,
      barrierColor: OmColors.surface0.withAlpha(184),
      transitionDuration: const Duration(milliseconds: 150),
      pageBuilder: (context, _, _) => UncontrolledProviderScope(
        container: container,
        child: _BackupsSheet(vault: vault),
      ),
      transitionBuilder: (context, animation, _, child) =>
          FadeTransition(opacity: animation, child: child),
    );
  } finally {
    if (backups.mounted) backups.closeSheet(vault);
    if (legacy.mounted) legacy.closeSheet(vault);
  }
}

class _BackupsSheet extends ConsumerStatefulWidget {
  const _BackupsSheet({required this.vault});

  final VaultRef vault;

  @override
  ConsumerState<_BackupsSheet> createState() => _BackupsSheetState();
}

class _BackupsSheetState extends ConsumerState<_BackupsSheet> {
  /// This sheet's `backUpNow` call is still running: a second press is
  /// ignored until it ends.
  bool _pending = false;

  /// When this sheet's "back up now" started the run the card shows: the
  /// card's "started 14:20 · 1 of 3 done" when the view gives no start.
  /// Cleared once the card no longer backs up.
  DateTime? _runStartedAt;

  // ------------------------------------------------------------- actions

  Future<void> _runBackUp() async {
    if (_pending) return;
    setState(() {
      _pending = true;
      _runStartedAt = ref.read(clockProvider).now();
    });
    try {
      await ref
          .read(backupsControllerProvider.notifier)
          .backUpNow(widget.vault);
    } finally {
      if (mounted) setState(() => _pending = false);
    }
  }

  void _add(DestinationKind kind) =>
      ref.read(backupSheetRouteProvider.notifier).state = BackupSheetAdd(kind);

  // --------------------------------------------------------------- build

  @override
  Widget build(BuildContext context) {
    final views = ref.watch(backupsControllerProvider);
    final vault = widget.vault;
    final view =
        views[vault] ??
        ref.read(backupsControllerProvider.notifier).viewOf(vault);
    final route = ref.watch(backupSheetRouteProvider);
    final now = ref.watch(clockProvider).now();
    final app = ref.watch(settingsProvider);
    final drawn = _Drawn.of(view);
    if (drawn.card.state != BackupCardState.backingUp && !_pending) {
      _runStartedAt = null;
    }

    final Widget content;
    switch (route) {
      case BackupSheetAdd(:final kind):
        content = Flexible(
          child: AddDestinationPage(vault: vault, kind: kind),
        );
      case BackupSheetEdit(:final destinationId):
        content = Flexible(
          child: EditDestinationPage(
            vault: vault,
            destinationId: destinationId,
          ),
        );
      case BackupSheetList():
        final String eyebrowText;
        final String? server;
        switch (vault) {
          case LocalVaultRef(:final path):
            eyebrowText = _sheetEyebrow(p.basename(path));
            server = null;
          case HostedVaultRef(:final serverId, :final vaultName):
            server = view.server?.serverName ?? _serverName(app, serverId);
            eyebrowText = _hostedSheetEyebrow(vaultName, server);
        }
        content = Flexible(
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              ConstrainedBox(
                constraints: const BoxConstraints(minHeight: 24),
                child: Row(
                  children: [
                    Expanded(child: eyebrow(eyebrowText)),
                    const SizedBox(width: 8),
                    IconBtn(
                      key: _closeKey,
                      icon: LucideIcons.x,
                      iconSize: 16,
                      label: _close,
                      onTap: () => Navigator.of(context).pop(),
                    ),
                  ],
                ),
              ),
              const SizedBox(height: 18),
              Flexible(
                child: SingleChildScrollView(child: _list(drawn, now, server)),
              ),
            ],
          ),
        );
    }
    return _shell(context, content);
  }

  static String _serverName(AppSettings app, String serverId) {
    for (final server in app.savedServers) {
      if (server.id == serverId) return server.name;
    }
    return serverId;
  }

  Widget _shell(BuildContext context, Widget content) {
    final window = MediaQuery.sizeOf(context);
    final width = math.max(0.0, math.min(620.0, window.width - 32));
    return Material(
      type: MaterialType.transparency,
      child: Padding(
        // Board F1.2: the sheet floats 16 px under the window's top edge.
        padding: const EdgeInsets.symmetric(vertical: 16),
        child: Align(
          alignment: Alignment.topCenter,
          child: ConstrainedBox(
            constraints: BoxConstraints(
              maxHeight: math.max(0.0, window.height - 32),
            ),
            child: SizedBox(
              width: width,
              child: DecoratedBox(
                key: backupsSheetKey,
                decoration: BoxDecoration(
                  color: OmColors.surface2,
                  borderRadius: BorderRadius.circular(10),
                  border: Border.all(color: OmColors.line2),
                  boxShadow: const [
                    BoxShadow(
                      color: OmColors.dialogShadow,
                      offset: Offset(0, 24),
                      blurRadius: 60,
                    ),
                  ],
                ),
                child: Padding(
                  padding: const EdgeInsets.fromLTRB(24, 20, 24, 24),
                  child: Column(
                    mainAxisSize: MainAxisSize.min,
                    crossAxisAlignment: CrossAxisAlignment.stretch,
                    children: [content],
                  ),
                ),
              ),
            ),
          ),
        ),
      ),
    );
  }

  // ---------------------------------------------------------------- list

  /// The card, the groups and the footnote. [server] is the hosted vault's
  /// server name; null for a local vault.
  Widget _list(_Drawn drawn, DateTime now, String? server) {
    final group = drawn.view.server;
    final footnote = _footnote(drawn);
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        _StatusCard(spec: _cardSpec(drawn, now)),
        if (group != null) ...[
          const SizedBox(height: 22),
          _serverSection(drawn, group, now),
        ],
        const SizedBox(height: 22),
        _desktopSection(drawn, server),
        if (footnote != null) ...[const SizedBox(height: 14), footnote],
      ],
    );
  }

  Widget? _footnote(_Drawn drawn) {
    switch (widget.vault) {
      case LocalVaultRef():
        final empty =
            drawn.card.state == BackupCardState.empty &&
            drawn.view.desktop.isEmpty;
        return Text(
          empty ? _emptyFootnote : _localFootnote,
          style: _footnoteStyle,
        );
      case HostedVaultRef():
        if (drawn.mode != _ServerMode.listed) return null;
        return Text.rich(
          TextSpan(
            text: _hostedFootnoteLead,
            style: _footnoteStyle,
            children: [
              TextSpan(text: _docsPath, style: _linkStyle),
              const TextSpan(text: '.'),
            ],
          ),
        );
    }
  }

  /// The server group is away: the card waits for it (board A5 · 1 "nas
  /// away").
  static bool _waiting(_Drawn drawn) => switch (drawn.mode) {
    _ServerMode.offline || _ServerMode.nothingKnownYet => true,
    _ => false,
  };

  /// The card's "back up now": the vault-wide action (R37, P7), disabled
  /// with the view's reason beside it (R42), "backing up…" while a run goes.
  _CardButton _nowButton(BackupCardView card, {required bool disabled}) {
    if (card.state == BackupCardState.backingUp && !disabled) {
      return const _CardButton(
        key: backupsNowKey,
        label: _backingUpButton,
        look: _ButtonLook.busy,
        onPressed: null,
      );
    }
    return _CardButton(
      key: backupsNowKey,
      label: _backUpNow,
      look: disabled ? _ButtonLook.disabled : _ButtonLook.primary,
      onPressed: disabled ? null : _runBackUp,
    );
  }

  _CardSpec _cardSpec(_Drawn drawn, DateTime now) {
    final view = drawn.view;
    final card = drawn.card;
    final group = view.server;
    final disabledReason = view.backUpNowDisabledReason;
    if (group != null && _waiting(drawn)) {
      final name = group.serverName;
      final asOf = group.asOf;
      return _CardSpec(
        border: _warnLine69,
        badgeFill: OmColors.warnBg,
        icon: LucideIcons.hourglass,
        iconColor: OmColors.warn,
        title: _waitingTitle(name),
        sub: _waitingSub(
          name,
          view.desktop.length,
          asOf == null ? null : _failedAt(asOf, now),
        ),
        button: _nowButton(card, disabled: true),
        reason: disabledReason ?? _notAnswering(name),
      );
    }
    if (group != null &&
        drawn.mode == _ServerMode.checking &&
        card.state == BackupCardState.empty) {
      // The server's backups aren't known yet: claim nothing about them, and
      // send nothing until they are (#315's checking card).
      final name = group.serverName;
      return _CardSpec(
        border: OmColors.line2,
        badgeFill: OmColors.surface4,
        icon: LucideIcons.server,
        iconColor: OmColors.fg1,
        title: _checkingTitle(name),
        sub: _unreachableBody(name),
        button: _nowButton(card, disabled: true),
        reason: disabledReason,
      );
    }
    final disabled = disabledReason != null;
    final button = _nowButton(card, disabled: disabled);
    final reason = disabledReason;
    final all = drawn.all;
    switch (card.state) {
      case BackupCardState.empty:
        return _CardSpec(
          border: OmColors.line2,
          badgeFill: OmColors.surface4,
          icon: LucideIcons.archive,
          iconColor: OmColors.fg1,
          title: _emptyTitle,
          sub: _emptySub,
          button: _CardButton(
            label: _addDestinationEllipsis,
            look: _ButtonLook.primary,
            onPressed: () => _add(DestinationKind.desktop),
          ),
        );
      case BackupCardState.neverBackedUp:
        DateTime? first;
        for (final d in all) {
          final next = d.nextRunAt;
          if (next != null && (first == null || next.isBefore(first))) {
            first = next;
          }
        }
        return _CardSpec(
          border: OmColors.line2,
          badgeFill: OmColors.surface4,
          icon: LucideIcons.archive,
          iconColor: OmColors.fg1,
          title: _neverTitle,
          sub: _neverSub(card.total, first, now),
          button: button,
          reason: reason,
        );
      case BackupCardState.backingUp:
        final startedAt = card.startedAt ?? _runStartedAt;
        return _CardSpec(
          border: OmColors.line2,
          badgeFill: OmColors.infoBg,
          icon: LucideIcons.loaderCircle,
          iconColor: OmColors.info,
          spinning: true,
          title: backupRunningTitle(math.max(1, card.total)),
          sub: _runningSub(
            startedAt,
            startedAt == null ? null : _doneSince(all, startedAt),
            card.total,
          ),
          button: button,
          reason: reason,
        );
      case BackupCardState.success:
        final String title;
        final String? sub;
        if (card.total > 1 && card.backedUp < card.total) {
          // Board A3 · 3: some have not run yet. The same test as the card's
          // backed-up count: no failure and no success, and not waiting.
          final notRun = [
            for (final d in all)
              if (d.failure == null &&
                  d.waiting == null &&
                  d.status?.lastSuccessAt == null)
                d,
          ];
          title = _ofDestinations(card.backedUp, card.total);
          sub = switch (notRun) {
            [] => null,
            [final only] => _notRunYet(only.place),
            _ => _notRunYetMany(notRun.length),
          };
        } else {
          title = _backedUpTitle(card.newestSuccessAt, now);
          sub = _successSub(
            card.total,
            card.newestSuccessPlace,
            card.newestBytes,
          );
        }
        return _CardSpec(
          border: OmColors.line2,
          badgeFill: OmColors.successBg,
          icon: LucideIcons.check,
          iconColor: OmColors.accent,
          title: title,
          sub: sub,
          button: button,
          reason: reason,
        );
      case BackupCardState.failed:
        final newestAt = card.newestSuccessAt;
        final newestPlace = card.newestSuccessPlace;
        final newest = newestAt == null || newestPlace == null
            ? null
            : _newestLine(newestAt, newestPlace, now);
        final failure = _failureLine(card.failed, now);
        final String title;
        final String? sub;
        if (card.total <= 1) {
          // D29, D29a: one destination's failure is the whole summary,
          // never "0 of 1".
          title =
              backupLocationMissingSummary(all) ??
              failure ??
              _placeFailedOf(all);
          sub = newest;
        } else {
          title = _ofDestinations(card.backedUp, card.total);
          final parts = [?failure, ?newest];
          sub = parts.isEmpty ? null : parts.join(' · ');
        }
        return _CardSpec(
          border: OmColors.dangerLine,
          badgeFill: OmColors.dangerBg,
          icon: LucideIcons.triangleAlert,
          iconColor: OmColors.danger,
          title: title,
          sub: sub,
          button: button,
          reason: reason,
        );
    }
  }

  /// The destinations of [all] that finished since [start]: not running,
  /// and their last attempt, success or failure is at or after it (board
  /// A5 · 1 "1 of 3 done").
  static int _doneSince(List<DestinationView> all, DateTime start) => all
      .where(
        (d) =>
            !d.inProgress &&
            [
              d.status?.lastAttemptAt,
              d.status?.lastSuccessAt,
              d.failure?.at,
            ].any((at) => at != null && !at.isBefore(start)),
      )
      .length;

  /// "nas · /mnt/archive failed at 14:00", "nas · /x backup location
  /// missing" (D25: never "failed at"), or "2 destinations failed at 14:00".
  static String? _failureLine(List<DestinationView> failed, DateTime now) {
    if (failed.isEmpty) return null;
    if (failed.length == 1) {
      final only = failed.single;
      final missing = backupLocationMissingSummary([only]);
      if (missing != null) return missing;
      final at = only.failure?.at;
      if (at == null) return _placeFailed(only.place);
      // A too-old server's status has no location: "nas failed at 14:00".
      return _isLegacyPlace(only.place)
          ? _placeFailedAt(only.place, at, now)
          : destinationFailedAtLine(only.place, at, now);
    }
    DateTime? newest;
    for (final d in failed) {
      final at = d.failure?.at;
      if (at != null && (newest == null || at.isAfter(newest))) newest = at;
    }
    return _severalFailed(failed.length, newest, now);
  }

  /// The one destination's "<label> failed" when the view lists no failure.
  static String _placeFailedOf(List<DestinationView> all) =>
      all.isEmpty ? _placeFailedFallback : _placeFailed(all.first.place);

  // -------------------------------------------------------------- groups

  Widget _rows(List<DestinationView> destinations) => _GroupBox(
    children: [
      for (final d in destinations)
        DestinationRow(vault: widget.vault, destination: d),
    ],
  );

  /// "add destination", disabled at [maxDestinationsPerKind] of its kind
  /// with the limit label beside it (board A5 · 2).
  List<Widget> _addTrailing(Key key, DestinationKind kind, bool canAdd) => [
    const SizedBox(width: 8),
    if (!canAdd) ...[
      Flexible(
        child: Text(_limitLabel, textAlign: TextAlign.end, style: _hintStyle),
      ),
      const SizedBox(width: 8),
    ],
    _AddButton(key: key, onPressed: canAdd ? () => _add(kind) : null),
  ];

  Widget _serverSection(_Drawn drawn, ServerGroupView group, DateTime now) {
    final name = group.serverName;
    final label = _serverEyebrow(name);
    final vaultName = switch (widget.vault) {
      HostedVaultRef(:final vaultName) => vaultName,
      LocalVaultRef(:final path) => p.basename(path),
    };
    final destinations = group.destinations;
    switch (drawn.mode!) {
      case _ServerMode.listed:
        final canAdd = canAddServerDestination(
          destinations.map(_asServerDestination),
        );
        return _Section(
          key: backupsServerGroupKey,
          header: _GroupHeader(
            label: label,
            count: destinations.length,
            trailing: _addTrailing(
              backupsAddServerKey,
              DestinationKind.server,
              canAdd,
            ),
          ),
          note: _serverNote(name),
          body: destinations.isEmpty
              ? const _GroupBox(children: [_EmptyField()])
              : _rows(destinations),
        );
      case _ServerMode.offline:
        final asOf = group.asOf;
        return _Section(
          key: backupsServerGroupKey,
          header: _GroupHeader(
            label: label,
            count: destinations.length,
            trailing: [
              if (asOf != null) ...[
                const SizedBox(width: 8),
                Text(
                  _asOf(asOf, now),
                  key: backupsServerAsOfKey,
                  style: OmType.mono(size: 11.5, color: OmColors.fg2),
                ),
              ],
            ],
          ),
          note: _serverNote(name),
          body: destinations.isEmpty
              ? const _GroupBox(children: [_EmptyField()])
              : _rows(destinations),
        );
      case _ServerMode.notConfigured:
        return _Section(
          key: backupsServerGroupKey,
          header: _GroupHeader(label: label, count: 0),
          body: _NotConfigured(server: name, vault: vaultName),
        );
      case _ServerMode.tooOld:
        return _Section(
          key: backupsServerGroupKey,
          header: _GroupHeader(label: label, count: 1, tag: _readOnly),
          body: _TooOld(
            server: name,
            vault: vaultName,
            status: group.legacyStatus,
            failure: drawn.legacy?.failure,
            now: now,
          ),
        );
      case _ServerMode.checking:
        return _Section(
          key: backupsServerGroupKey,
          header: _GroupHeader(label: label),
          body: _Checking(server: name),
        );
      case _ServerMode.nothingKnownYet:
        return _Section(
          key: backupsServerGroupKey,
          header: _GroupHeader(label: label),
          body: _CantReach(server: name),
        );
    }
  }

  Widget _desktopSection(_Drawn drawn, String? server) {
    final destinations = drawn.view.desktop;
    // Board A1 · 3: with no destination at all the card has the add button
    // (not the waiting or the checking card).
    final cardAdds =
        drawn.card.state == BackupCardState.empty &&
        !_waiting(drawn) &&
        drawn.mode != _ServerMode.checking;
    final canAdd = canAddDesktopDestination(
      destinations.map(_asDesktopDestination),
    );
    return _Section(
      key: backupsDesktopGroupKey,
      header: _GroupHeader(
        label: _desktopEyebrow,
        count: destinations.length,
        trailing: cardAdds
            ? const []
            : _addTrailing(
                backupsAddDesktopKey,
                DestinationKind.desktop,
                canAdd,
              ),
      ),
      // Board A1 · 3: an empty group has no note.
      note: destinations.isEmpty
          ? null
          : server == null
          ? _localDesktopNote
          : _hostedDesktopNote(server),
      body: destinations.isEmpty
          ? const _GroupBox(children: [_EmptyField()])
          : _rows(destinations),
    );
  }
}

/// [d] as the stored desktop destination [canAddDesktopDestination] counts.
DesktopDestination _asDesktopDestination(DestinationView d) {
  final place = d.place;
  return DesktopDestination(
    id: d.id,
    kind: place is CloudPlace
        ? DesktopDestinationKind.cloud
        : DesktopDestinationKind.folder,
    provider: place is CloudPlace ? place.provider : null,
    account: place is CloudPlace ? place.account : null,
    path: switch (place) {
      CloudPlace(:final path) || FolderPlace(:final path) => path,
      ServerPlace(:final locationPath) => locationPath,
    },
    schedule: d.schedule,
    onlyWhenChanged: d.onlyWhenChanged,
    keep: d.keep,
  );
}

/// [d] as the listed server destination [canAddServerDestination] counts.
HostedServerDestination _asServerDestination(DestinationView d) {
  final place = d.place;
  return HostedServerDestination(
    id: d.id,
    locationId: place is ServerPlace ? place.locationId : '',
    path: place is ServerPlace ? place.locationPath : '',
    schedule: d.schedule,
    onlyWhenChanged: d.onlyWhenChanged,
    keep: d.keep,
  );
}

// ------------------------------------------------------------- drawn view

/// The server group as the sheet draws it: the view's [ServerGroupState],
/// with the two cases the view folds into another state.
enum _ServerMode {
  listed,

  /// The controller has no answer from the server yet (or only a 401 or an
  /// error) and reports it listed with no listing: a server that answered
  /// always lists a location or a destination, or is not configured.
  checking,
  offline,

  /// Also a too-old server whose legacy status says it has no
  /// `--backup-dir` (`enabled: false`, R45).
  notConfigured,
  tooOld,
  nothingKnownYet,
}

/// A too-old server's one read-only destination has no location.
const _legacyLocationId = '';

/// [place] is a too-old server's legacy destination ([_Drawn.legacy]).
bool _isLegacyPlace(BackupPlace place) =>
    place is ServerPlace && place.locationId == _legacyLocationId;

/// `backup_in_progress` (another `memex backup` holds the vault) is not a
/// failure (R23).
const _vaultLockedCode = 'backup_in_progress';

/// The vault's view as the sheet draws it: the server group's mode, and the
/// card counting a too-old server's legacy status as one destination (board
/// A2 · 4 "1 of 2 destinations backed up"; P7 backs it up).
class _Drawn {
  const _Drawn._(this.view, this.mode, this.legacy, this.card, this.all);

  factory _Drawn.of(VaultBackupsView view) {
    final group = view.server;
    final mode = group == null ? null : _modeOf(group);
    final legacy = group != null && mode == _ServerMode.tooOld
        ? _legacyRow(group)
        : null;
    return _Drawn._(
      view,
      mode,
      legacy,
      legacy == null ? view.card : _withLegacy(view.card, legacy),
      [?legacy, ...?group?.destinations, ...view.desktop],
    );
  }

  final VaultBackupsView view;

  /// Null for a local vault.
  final _ServerMode? mode;

  /// A too-old server's legacy status as one read-only destination; null
  /// otherwise.
  final DestinationView? legacy;

  /// The card, counting [legacy].
  final BackupCardView card;

  /// Every destination the card counts, in list order.
  final List<DestinationView> all;

  static _ServerMode _modeOf(ServerGroupView group) => switch (group.state) {
    ServerGroupState.listed
        when group.destinations.isEmpty && group.locations.isEmpty =>
      _ServerMode.checking,
    ServerGroupState.listed => _ServerMode.listed,
    ServerGroupState.offline => _ServerMode.offline,
    ServerGroupState.notConfigured => _ServerMode.notConfigured,
    ServerGroupState.tooOld when group.legacyStatus?.enabled == false =>
      _ServerMode.notConfigured,
    ServerGroupState.tooOld => _ServerMode.tooOld,
    ServerGroupState.nothingKnownYet => _ServerMode.nothingKnownYet,
  };

  /// The legacy status as a destination. Its last good backup is the
  /// file's time when known, as the read-only row shows it.
  static DestinationView _legacyRow(ServerGroupView group) {
    final status = group.legacyStatus;
    return DestinationView(
      id: _legacyLocationId,
      place: ServerPlace(
        serverName: group.serverName,
        locationId: _legacyLocationId,
        locationPath: '',
      ),
      // Unused: the card reads no schedule.
      schedule: const BackupScheduleOff(),
      onlyWhenChanged: true,
      keep: status?.keep ?? backupKeepDefault,
      status: status == null
          ? null
          : BackupStatus(
              lastAttemptAt: status.lastAttemptAt,
              lastSuccessAt: status.lastFileCreatedAt ?? status.lastSuccessAt,
              lastResult: status.lastResult,
              lastError: status.lastError,
              lastFile: status.lastFile,
              lastFileCreatedAt: status.lastFileCreatedAt,
              lastBytes: status.lastBytes,
              enabled: status.enabled,
              keep: status.keep,
              inProgress: status.inProgress,
            ),
      failure: _legacyFailure(status),
      inProgress: status?.inProgress ?? false,
    );
  }

  static DestinationFailure? _legacyFailure(BackupStatus? status) {
    if (status == null || !status.lastAttemptFailed) return null;
    final code = status.lastResult!;
    if (code == _vaultLockedCode) return null;
    return DestinationFailure(
      code: code,
      message: status.lastError,
      at: status.lastAttemptAt,
    );
  }

  /// [card] (the view's rows) with [legacy] counted first.
  static BackupCardView _withLegacy(
    BackupCardView card,
    DestinationView legacy,
  ) {
    final at = legacy.status?.lastSuccessAt;
    final before = card.newestSuccessAt;
    final newer = at != null && (before == null || at.isAfter(before));
    final failed = [if (legacy.failure != null) legacy, ...card.failed];
    final newestAt = newer ? at : before;
    final BackupCardState state;
    if (card.state == BackupCardState.backingUp || legacy.inProgress) {
      state = BackupCardState.backingUp;
    } else if (failed.isNotEmpty) {
      state = BackupCardState.failed;
    } else if (newestAt != null) {
      state = BackupCardState.success;
    } else {
      state = BackupCardState.neverBackedUp;
    }
    return BackupCardView(
      state: state,
      newestSuccessAt: newestAt,
      newestSuccessPlace: newer ? legacy.place : card.newestSuccessPlace,
      newestBytes: newer ? legacy.status?.lastBytes : card.newestBytes,
      backedUp: card.backedUp + (legacy.failure == null && at != null ? 1 : 0),
      total: card.total + 1,
      failed: failed,
      startedAt: card.startedAt,
    );
  }
}
