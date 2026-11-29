// WI #215 (U2, Spec #197 R3-R6, R34, R43; P6; ruling D13, D18, D29; board
// A3 · 1, A3 · 2, A3 · 6; flows F1.3-F1.5): the add page inside the Backups
// sheet. Step 1 picks the place (one page: "ON NAS" locations, then "ON THIS
// COMPUTER" cloud folders and "choose folder…"); step 2 sets the schedule,
// only-when-changed and keep, and "add destination" saves it once: a desktop
// destination through the controller's `addDesktopDestination` (A2's save),
// a server one through `saveServerDestinations` with the current revision.
// The page frame, header and inline lines here are shared with the edit page.
import 'dart:async';
import 'dart:math' as math;

import 'package:file_picker/file_picker.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:lucide_icons_flutter/lucide_icons.dart';
import 'package:material_ui/material_ui.dart' hide Radio, Switch;

import '../../state/backup_controller.dart';
import '../../state/backup_destinations.dart';
import '../../state/backup_messages.dart';
import '../../state/backup_models.dart';
import '../../state/backup_schedule.dart';
import '../../state/clock.dart';
import '../../state/vault_ref.dart';
import '../../theme/colors.dart';
import '../../theme/typography.dart';
import '../../vault_access/hosted/backup.dart';
import '../atoms.dart' show OmButtonKind;
import 'backup_keys.dart';
import 'backup_sheet_primitives.dart';
import 'destination_pages_copy.dart';
import 'schedule_editor.dart';

typedef _C = DestinationPagesCopy;

/// The page that adds a destination of [kind] to [vault] (R43). [kind] is
/// the group whose "add destination" opened it: the page scrolls to that
/// group's section and preselects nothing.
class AddDestinationPage extends ConsumerStatefulWidget {
  const AddDestinationPage({
    super.key,
    required this.vault,
    required this.kind,
  });

  final VaultRef vault;
  final DestinationKind kind;

  @override
  ConsumerState<AddDestinationPage> createState() => _AddDestinationPageState();
}

/// What step 1 picked.
sealed class _Pick {
  const _Pick();
}

/// A server location (hosted vaults).
final class _LocationPick extends _Pick {
  const _LocationPick(this.location);

  final HostedBackupLocation location;
}

/// A cloud folder found on this computer, not yet made.
final class _CloudPick extends _Pick {
  const _CloudPick(this.option);

  final BackupDestinationOption option;
}

/// A folder chosen with "choose folder…", symlinks resolved.
final class _FolderPick extends _Pick {
  const _FolderPick(this.path);

  final String path;
}

const _chooseFolderOption = BackupDestinationOption(label: _C.chooseFolder);

class _AddDestinationPageState extends ConsumerState<AddDestinationPage> {
  /// The cloud folders found, then "choose folder…"; null until found.
  List<BackupDestinationOption>? _options;

  _Pick? _pick;

  /// Why the folder "choose folder…" picked can't be used (shown in its row;
  /// "next" stays disabled).
  String? _chooseError;

  /// The folder picker is open.
  bool _choosing = false;

  bool _scheduleStep = false;
  BackupSchedule _schedule = const BackupScheduleDaily(BackupWallTime(3, 0));
  bool _onlyWhenChanged = true;

  /// Commits a time still being typed before a save.
  final _scheduleEditor = ScheduleEditorController();

  late final KeepDraft _keep = KeepDraft(
    backupKeepDefault,
    onChanged: _changed,
  );

  /// Why a save was refused (above the actions).
  String? _error;

  /// A save is running, or has landed: a second press does nothing.
  bool _busy = false;

  final _serverSection = GlobalKey(debugLabel: 'backups-add-on-server');
  final _desktopSection = GlobalKey(debugLabel: 'backups-add-on-computer');

  @override
  void initState() {
    super.initState();
    unawaited(_discover());
    if (widget.kind == DestinationKind.server) {
      WidgetsBinding.instance.addPostFrameCallback((_) => _scrollToGroup());
    }
  }

  @override
  void dispose() {
    _keep.dispose();
    super.dispose();
  }

  void _changed() {
    if (mounted) setState(() {});
  }

  BackupsController get _backups =>
      ref.read(backupsControllerProvider.notifier);

  VaultBackupsView get _view => _backups.viewOf(widget.vault);

  /// The server group when it lists its locations; null otherwise.
  static ServerGroupView? _listedServer(VaultBackupsView view) {
    final server = view.server;
    return server != null && server.state == ServerGroupState.listed
        ? server
        : null;
  }

  Future<void> _discover() async {
    final found = await discoverBackupDestinations(
      ref.read(cloudFolderProbeProvider),
    );
    if (!mounted) return;
    setState(() => _options = found);
    if (widget.kind == DestinationKind.desktop) {
      WidgetsBinding.instance.addPostFrameCallback((_) => _scrollToGroup());
    }
  }

  /// Shows the section of the group whose "add destination" opened the page.
  void _scrollToGroup() {
    if (!mounted || _scheduleStep) return;
    final section = widget.kind == DestinationKind.server
        ? _serverSection
        : _desktopSection;
    final context = section.currentContext;
    if (context != null) unawaited(Scrollable.ensureVisible(context));
  }

  void _toList() => ref.read(backupSheetRouteProvider.notifier).state =
      const BackupSheetList();

  // ------------------------------------------------------------ step 1

  void _select(_Pick pick) => setState(() {
    _pick = pick;
    _chooseError = null;
    _error = null;
  });

  /// "choose folder…": the folder picker at once; the pick is resolved
  /// (symlinks too) and refused inline when this vault already uses it.
  Future<void> _chooseFolder() async {
    if (_choosing) return;
    _choosing = true;
    try {
      final folder = await FilePicker.platform.getDirectoryPath(
        dialogTitle: _C.chooseFolderDialog,
      );
      if (folder == null || !mounted) return;
      final resolution = await ref
          .read(resolveBackupDestinationProvider)
          .resolve(_chooseFolderOption, pickedFolder: folder);
      if (!mounted) return;
      switch (resolution) {
        case BackupDestinationResolved(:final path):
          final used = isDuplicateDestination(FolderPlace(path), [
            for (final d in _view.desktop) d.place,
          ]);
          setState(() {
            _pick = _FolderPick(path);
            _chooseError = used ? _C.duplicate : null;
            _error = null;
          });
        case BackupDestinationUnavailable():
          setState(() {
            _pick = _FolderPick(folder);
            _chooseError = _unavailable(folder, null);
            _error = null;
          });
      }
    } finally {
      _choosing = false;
    }
  }

  void _next() {
    final pick = _pick;
    if (pick == null || _chooseError != null) return;
    final server = _listedServer(_view);
    setState(() {
      _scheduleStep = true;
      _schedule = const BackupScheduleDaily(BackupWallTime(3, 0));
      _onlyWhenChanged = true;
      _keep.set(
        pick is _LocationPick && server != null
            ? server.defaultKeep
            : backupKeepDefault,
      );
      _error = null;
    });
  }

  void _backToPicker() => setState(() {
    _scheduleStep = false;
    _error = null;
  });

  // ------------------------------------------------------------ step 2

  Future<void> _add() async {
    if (_busy) return;
    final pick = _pick;
    if (pick == null) return;
    _busy = true;
    _scheduleEditor.commit();
    _keep.commit();
    setState(() => _error = null);
    final String? refused;
    try {
      refused = switch (pick) {
        _LocationPick(:final location) => await _addServer(location),
        _CloudPick(:final option) => await _addCloud(option),
        _FolderPick(:final path) => await _addDesktop(
          DesktopDestinationKind.folder,
          path: path,
        ),
      };
    } on Exception {
      if (mounted) {
        setState(() {
          _busy = false;
          _error = _C.updateRefused;
        });
      }
      return;
    }
    if (!mounted) return;
    if (refused == null) {
      // Saved: back to the list, which shows the new row. The page stays
      // busy so a held key or a second press adds nothing more.
      _toList();
      return;
    }
    setState(() {
      _busy = false;
      _error = refused;
    });
  }

  /// One PUT of the server's destinations with [location] added (R53).
  /// Null when saved, else why not.
  Future<String?> _addServer(HostedBackupLocation location) async {
    final vault = widget.vault;
    final server = _listedServer(_view);
    if (vault is! HostedVaultRef || server == null) {
      return _C.serverRefused(
        const DestinationsUnreachable(),
        _view.server?.serverName ?? _C.vaultName(vault),
      );
    }
    if (!canAddServerDestination(server.destinations.map(_hostedOf))) {
      return _C.limit;
    }
    final place = ServerPlace(
      serverName: server.serverName,
      locationId: location.id,
      locationPath: location.path,
    );
    if (isDuplicateDestination(place, [
      for (final d in server.destinations) d.place,
    ])) {
      return _C.duplicate;
    }
    final result = await _backups.saveServerDestinations(
      vault,
      revision: server.revision,
      entries: [
        for (final d in server.destinations) serverEntryOf(d),
        HostedDestinationEntry(
          locationId: location.id,
          schedule: _schedule,
          onlyWhenChanged: _onlyWhenChanged,
          keep: _keep.value,
        ),
      ],
    );
    if (result is DestinationsSaved) return null;
    return _C.serverRefused(result, server.serverName);
  }

  /// Makes and resolves [option]'s Open Memex Backups folder (R3), then
  /// adds it. Null when saved, else why not.
  Future<String?> _addCloud(BackupDestinationOption option) async {
    if (!canAddDesktopDestination(_view.desktop.map(desktopDestinationOf))) {
      return _C.limit;
    }
    final resolution = await ref
        .read(resolveBackupDestinationProvider)
        .resolve(option);
    switch (resolution) {
      case BackupDestinationResolved(:final path):
        return _addDesktop(
          DesktopDestinationKind.cloud,
          provider: option.provider,
          account: option.provider == BackupProvider.icloud
              ? null
              : option.label,
          path: path,
        );
      case BackupDestinationUnavailable():
        return _unavailable(option.path!, option.provider);
    }
  }

  /// Adds a desktop destination at the resolved [path] through the
  /// controller (A2's save). Null when saved, else why not.
  Future<String?> _addDesktop(
    DesktopDestinationKind kind, {
    BackupProvider? provider,
    String? account,
    required String path,
  }) async {
    final existing = [for (final d in _view.desktop) desktopDestinationOf(d)];
    if (!canAddDesktopDestination(existing)) return _C.limit;
    final candidate = DesktopDestination(
      id: _mintId({for (final d in existing) d.id}),
      kind: kind,
      provider: provider,
      account: account,
      path: path,
      schedule: _schedule,
      onlyWhenChanged: _onlyWhenChanged,
      keep: _keep.value,
    );
    if (isDuplicateDestination(candidate.place, [
      for (final d in existing) d.place,
    ])) {
      return _C.duplicate;
    }
    final added = await _backups.addDesktopDestination(widget.vault, candidate);
    if (added) return null;
    // Refused. Re-read the view: the limit or the duplicate rule (R5) when
    // the list changed meanwhile, else the settings write itself failed. A
    // failed write can leave the candidate itself listed (its id is freshly
    // minted, so only this add puts it there): it is never its own duplicate
    // and never counts towards the limit.
    final now = [
      for (final d in _view.desktop)
        if (d.id != candidate.id) desktopDestinationOf(d),
    ];
    if (isDuplicateDestination(candidate.place, [
      for (final d in now) d.place,
    ])) {
      return _C.duplicate;
    }
    if (!canAddDesktopDestination(now)) return _C.limit;
    return _C.updateRefused;
  }

  /// Why the folder [path] can't be used (#315's wording).
  String _unavailable(String path, BackupProvider? provider) {
    final now = ref.read(clockProvider).now();
    return backupFailureMessage(
      code: backupDestinationUnavailableCode,
      automatic: false,
      failedAt: now,
      now: now,
      destination: path,
      provider: provider,
    ).detail;
  }

  /// A new desktop destination id: random, not one of [taken].
  static String _mintId(Set<String> taken) {
    final rng = math.Random.secure();
    while (true) {
      final hex = [
        for (var i = 0; i < 8; i++)
          rng.nextInt(256).toRadixString(16).padLeft(2, '0'),
      ].join();
      final id = 'dst_$hex';
      if (!taken.contains(id)) return id;
    }
  }

  // ------------------------------------------------------------- build

  @override
  Widget build(BuildContext context) {
    ref.watch(backupsControllerProvider);
    final view = _view;
    final server = _listedServer(view);
    final vaultName = _C.vaultName(widget.vault);
    final pick = _pick;
    if (_scheduleStep && pick != null) {
      final place = _placeOf(pick, server);
      return DestinationPageFrame(
        key: backupsAddPageKey,
        eyebrow: _C.addScheduleEyebrow,
        onBack: _toList,
        body: [
          DestinationPlaceHeader(place: place, vault: widget.vault),
          const SizedBox(height: 22),
          DestinationSettingsFields(
            scheduleController: _scheduleEditor,
            vaultName: vaultName,
            schedule: _schedule,
            onScheduleChanged: (s) => setState(() => _schedule = s),
            onlyWhenChanged: _onlyWhenChanged,
            onOnlyWhenChangedChanged: (v) =>
                setState(() => _onlyWhenChanged = v),
            keep: _keep,
            zoneNote: _zoneNote(server, place),
          ),
          if (place is! ServerPlace) ...[
            const SizedBox(height: 14),
            Text(_C.scheduleNote, style: destinationNoteStyle),
          ],
          if (_error != null) ...[
            const SizedBox(height: 14),
            DestinationPageError(_error!),
          ],
        ],
        actions: Row(
          mainAxisAlignment: MainAxisAlignment.end,
          children: [
            SheetButton(
              kind: OmButtonKind.ghost,
              label: _C.back,
              onPressed: _busy ? null : _backToPicker,
            ),
            const SizedBox(width: 8),
            SheetButton(
              key: backupsPageSaveKey,
              label: _C.addDestination,
              onPressed: _busy ? null : _add,
            ),
          ],
        ),
      );
    }
    return DestinationPageFrame(
      key: backupsAddPageKey,
      eyebrow: _C.eyebrow(widget.vault, view.server?.serverName),
      onBack: _toList,
      body: [
        Text(_C.addTitle, style: OmType.h2()),
        if (widget.vault is HostedVaultRef) ...[
          const SizedBox(height: 4),
          Text(_C.addSub(vaultName), style: destinationSubStyle),
        ],
        const SizedBox(height: 22),
        if (server != null) ...[
          _sectionHeader(
            _serverSection,
            _C.onServer(server.serverName),
            _C.serverWritesAny(server.serverName, vaultName),
          ),
          const SizedBox(height: 8),
          _group([
            for (final location in server.locations)
              _locationRow(server, location, vaultName),
          ]),
          const SizedBox(height: 22),
        ],
        _sectionHeader(_desktopSection, _C.onThisComputer, _C.foundHere),
        const SizedBox(height: 8),
        _group(_desktopRows(view)),
        const SizedBox(height: 14),
        Text(_C.pickNote, style: destinationNoteStyle),
        if (_error != null) ...[
          const SizedBox(height: 14),
          DestinationPageError(_error!),
        ],
      ],
      actions: Row(
        mainAxisAlignment: MainAxisAlignment.end,
        children: [
          SheetButton(
            key: backupsPageCancelKey,
            kind: OmButtonKind.ghost,
            label: _C.cancel,
            onPressed: _toList,
          ),
          const SizedBox(width: 8),
          SheetButton(
            label: _C.next,
            onPressed: pick != null && _chooseError == null ? _next : null,
          ),
        ],
      ),
    );
  }

  static BackupPlace _placeOf(_Pick pick, ServerGroupView? server) =>
      switch (pick) {
        _LocationPick(:final location) => ServerPlace(
          serverName: server?.serverName ?? '',
          locationId: location.id,
          locationPath: location.path,
        ),
        _CloudPick(:final option) => CloudPlace(
          provider: option.provider!,
          account: option.provider == BackupProvider.icloud
              ? null
              : option.label,
          path: option.path!,
        ),
        _FolderPick(:final path) => FolderPlace(path),
      };

  /// "nas time (UTC)" when the server keeps time in a zone other than this
  /// computer's now.
  String? _zoneNote(ServerGroupView? server, BackupPlace place) {
    final zone = server?.timeZone;
    if (place is! ServerPlace || server == null || zone == null) return null;
    final now = ref.read(clockProvider).now();
    final here = ref.read(utcOffsetAtProvider)(now);
    if (zone.utcOffsetMinutes == here.inMinutes) return null;
    return _C.serverTime(server.serverName, zone);
  }

  Widget _sectionHeader(Key key, String title, String note) => Row(
    key: key,
    crossAxisAlignment: CrossAxisAlignment.end,
    children: [
      eyebrow(title),
      const SizedBox(width: 12),
      Expanded(
        child: Text(
          note,
          textAlign: TextAlign.right,
          style: OmType.mono(size: 11.5, color: OmColors.fg2),
        ),
      ),
    ],
  );

  Widget _group(List<Widget> rows) => DecoratedBox(
    decoration: BoxDecoration(
      color: OmColors.surface3,
      border: Border.all(color: OmColors.line2),
      borderRadius: BorderRadius.circular(8),
    ),
    child: Padding(
      padding: const EdgeInsets.all(1),
      child: Column(
        mainAxisSize: MainAxisSize.min,
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          for (var i = 0; i < rows.length; i++) ...[
            if (i > 0) Container(height: 1, color: OmColors.line1),
            rows[i],
          ],
        ],
      ),
    ),
  );

  Widget _locationRow(
    ServerGroupView server,
    HostedBackupLocation location,
    String vaultName,
  ) {
    final used = isDuplicateDestination(
      ServerPlace(
        serverName: server.serverName,
        locationId: location.id,
        locationPath: location.path,
      ),
      [for (final d in server.destinations) d.place],
    );
    final pick = _pick;
    return _OptionRow(
      key: backupLocationOptionKey(location.id),
      name: location.path,
      line: _C.serverWrites(server.serverName, location.path, vaultName),
      used: used,
      selected: pick is _LocationPick && pick.location.id == location.id,
      onPressed: () => _select(_LocationPick(location)),
    );
  }

  List<Widget> _desktopRows(VaultBackupsView view) {
    final options = _options;
    if (options == null) return const [];
    final existing = [for (final d in view.desktop) d.place];
    final pick = _pick;
    final counts = <BackupProvider, int>{};
    final rows = <Widget>[];
    for (final option in options) {
      final provider = option.provider;
      if (provider == null) {
        final picked = pick is _FolderPick ? pick : null;
        rows.add(
          _OptionRow(
            key: backupsDestinationChooseKey,
            icon: LucideIcons.folder,
            name: _C.chooseFolder,
            line: picked?.path ?? _C.chooseFolderLine,
            used: false,
            selected: picked != null,
            error: picked != null ? _chooseError : null,
            onPressed: _chooseFolder,
          ),
        );
        continue;
      }
      final index = counts[provider] ?? 0;
      counts[provider] = index + 1;
      final place = CloudPlace(
        provider: provider,
        account: provider == BackupProvider.icloud ? null : option.label,
        path: option.path!,
      );
      rows.add(
        _OptionRow(
          key: backupDestinationKey(provider, index),
          icon: LucideIcons.cloud,
          name: destinationTitle(place),
          line: _C.pathLine(place, widget.vault),
          used: isDuplicateDestination(place, existing),
          selected: pick is _CloudPick && pick.option == option,
          onPressed: () => _select(_CloudPick(option)),
        ),
      );
    }
    return rows;
  }
}

/// One row of the kind picker (board A3 · 1): radio, optional icon box,
/// name and its mono line. A place this vault already uses is disabled and
/// says so instead of its line; [error] shows under the line (A3 · 6).
class _OptionRow extends StatelessWidget {
  const _OptionRow({
    super.key,
    this.icon,
    required this.name,
    required this.line,
    required this.used,
    required this.selected,
    required this.onPressed,
    this.error,
  });

  final IconData? icon;
  final String name;
  final String line;
  final bool used;
  final bool selected;
  final VoidCallback onPressed;
  final String? error;

  @override
  Widget build(BuildContext context) {
    final label = [name, if (used) _C.duplicate, ?error].join(', ');
    return Pressable(
      label: label,
      checked: selected,
      onPressed: used ? null : onPressed,
      radius: 5,
      child: Container(
        padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 11),
        decoration: selected
            ? BoxDecoration(
                color: OmColors.surface4,
                border: Border.all(color: OmColors.line3),
                borderRadius: BorderRadius.circular(5),
              )
            : null,
        child: Row(
          children: [
            Radio(selected: selected),
            const SizedBox(width: 12),
            if (icon != null) ...[
              DestinationIconBox(icon: icon!),
              const SizedBox(width: 12),
            ],
            Expanded(
              child: Column(
                mainAxisSize: MainAxisSize.min,
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(
                    name,
                    style: OmType.sans(
                      size: 14,
                      height: 1.4,
                      color: used ? OmColors.fg2 : OmColors.fg0,
                    ),
                  ),
                  const SizedBox(height: 2),
                  if (used)
                    Text(_C.duplicate, style: destinationSubStyle)
                  else
                    Text(
                      line,
                      style: OmType.mono(size: 11, color: OmColors.fg2),
                    ),
                  if (error != null) ...[
                    const SizedBox(height: 6),
                    DestinationPageError(error!),
                  ],
                ],
              ),
            ),
          ],
        ),
      ),
    );
  }
}

// ---------------------------------------------------------------------------
// Shared with the edit page.
// ---------------------------------------------------------------------------

/// Sub lines (sans 12.5 `fg2`).
TextStyle get destinationSubStyle =>
    OmType.sans(size: 12.5, height: 1.45, color: OmColors.fg2);

/// The notes above the actions (sans 12 lh 1.55 `fg2`).
TextStyle get destinationNoteStyle =>
    OmType.sans(size: 12, height: 1.55, color: OmColors.fg2);

/// A server destination as one entry of the R53 PUT, unchanged.
HostedDestinationEntry serverEntryOf(DestinationView d) {
  final place = d.place;
  return HostedDestinationEntry(
    id: d.id,
    locationId: place is ServerPlace ? place.locationId : '',
    schedule: d.schedule,
    onlyWhenChanged: d.onlyWhenChanged,
    keep: d.keep,
  );
}

/// A desktop destination row as the stored destination (D14). A server row
/// is an [ArgumentError].
DesktopDestination desktopDestinationOf(DestinationView d) {
  final place = d.place;
  return switch (place) {
    CloudPlace(:final provider, :final account, :final path) =>
      DesktopDestination(
        id: d.id,
        kind: DesktopDestinationKind.cloud,
        provider: provider,
        account: account,
        path: path,
        schedule: d.schedule,
        onlyWhenChanged: d.onlyWhenChanged,
        keep: d.keep,
      ),
    FolderPlace(:final path) => DesktopDestination(
      id: d.id,
      kind: DesktopDestinationKind.folder,
      path: path,
      schedule: d.schedule,
      onlyWhenChanged: d.onlyWhenChanged,
      keep: d.keep,
    ),
    ServerPlace() => throw ArgumentError.value(d.id, 'd', 'a server row'),
  };
}

/// A server destination row as the listed destination, for A0's limit rule.
HostedServerDestination _hostedOf(DestinationView d) {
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

/// A page of the Backups sheet (add, edit): the header (back arrow and
/// eyebrow, close), the scrolling [body] and the [actions]. The back arrow
/// and Escape call [onBack]; a held Enter or Space presses a button once
/// (its repeats are dropped).
class DestinationPageFrame extends StatefulWidget {
  const DestinationPageFrame({
    super.key,
    required this.eyebrow,
    required this.onBack,
    required this.body,
    required this.actions,
  });

  final String eyebrow;
  final VoidCallback onBack;
  final List<Widget> body;
  final Widget actions;

  @override
  State<DestinationPageFrame> createState() => _DestinationPageFrameState();
}

class _DestinationPageFrameState extends State<DestinationPageFrame> {
  final _focus = FocusNode(debugLabel: 'backups-page', skipTraversal: true);

  @override
  void initState() {
    super.initState();
    // Escape reaches the page only while focus is inside it.
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (mounted && !_focus.hasFocus) _focus.requestFocus();
    });
  }

  @override
  void dispose() {
    _focus.dispose();
    super.dispose();
  }

  static final _pressKeys = {
    LogicalKeyboardKey.enter,
    LogicalKeyboardKey.numpadEnter,
    LogicalKeyboardKey.space,
  };

  KeyEventResult _onKey(FocusNode _, KeyEvent event) {
    if (event.logicalKey == LogicalKeyboardKey.escape) {
      if (event is KeyDownEvent) widget.onBack();
      return KeyEventResult.handled;
    }
    if (event is KeyRepeatEvent && _pressKeys.contains(event.logicalKey)) {
      // A held key presses a button once. Text fields keep their repeats.
      final inText =
          FocusManager.instance.primaryFocus?.context
              ?.findAncestorWidgetOfExactType<EditableText>() !=
          null;
      if (!inText) return KeyEventResult.handled;
    }
    return KeyEventResult.ignored;
  }

  @override
  Widget build(BuildContext context) {
    return Focus(
      focusNode: _focus,
      autofocus: true,
      onKeyEvent: _onKey,
      child: Column(
        mainAxisSize: MainAxisSize.min,
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          ConstrainedBox(
            constraints: const BoxConstraints(minHeight: 24),
            child: Row(
              children: [
                Expanded(
                  child: Align(
                    alignment: Alignment.centerLeft,
                    child: Pressable(
                      key: backupsPageBackKey,
                      label: _C.backToList,
                      onPressed: widget.onBack,
                      radius: 5,
                      child: Row(
                        mainAxisSize: MainAxisSize.min,
                        children: [
                          const Icon(
                            LucideIcons.chevronLeft,
                            size: 14,
                            color: OmColors.fg1,
                          ),
                          const SizedBox(width: 6),
                          Flexible(child: eyebrow(widget.eyebrow)),
                        ],
                      ),
                    ),
                  ),
                ),
                const SizedBox(width: 8),
                IconBtn(
                  icon: LucideIcons.x,
                  iconSize: 16,
                  label: _C.close,
                  onTap: () => Navigator.of(context).maybePop(),
                ),
              ],
            ),
          ),
          const SizedBox(height: 18),
          Flexible(
            child: SingleChildScrollView(
              child: Column(
                mainAxisSize: MainAxisSize.min,
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: widget.body,
              ),
            ),
          ),
          const SizedBox(height: 18),
          widget.actions,
        ],
      ),
    );
  }
}

/// The 28 px icon box of a place (radius 6, `surface4`, glyph 16 `fg1`).
class DestinationIconBox extends StatelessWidget {
  const DestinationIconBox({super.key, required this.icon});

  final IconData icon;

  @override
  Widget build(BuildContext context) => Container(
    width: 28,
    height: 28,
    alignment: Alignment.center,
    decoration: BoxDecoration(
      color: OmColors.surface4,
      borderRadius: BorderRadius.circular(6),
    ),
    child: Icon(icon, size: 16, color: OmColors.fg1),
  );
}

/// The chosen place as a page header (board A3 · 2): its icon, its title
/// ("iCloud Drive", "nas · /mnt/archive"; long titles wrap) and where it
/// writes ("iCloud Drive/Open Memex Backups · on this computer").
class DestinationPlaceHeader extends StatelessWidget {
  const DestinationPlaceHeader({
    super.key,
    required this.place,
    required this.vault,
  });

  final BackupPlace place;
  final VaultRef vault;

  @override
  Widget build(BuildContext context) => Row(
    children: [
      DestinationIconBox(
        icon: switch (place) {
          ServerPlace() => LucideIcons.server,
          CloudPlace() => LucideIcons.cloud,
          FolderPlace() => LucideIcons.folder,
        },
      ),
      const SizedBox(width: 12),
      Expanded(
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Text(destinationTitle(place), style: OmType.h2()),
            Text(
              _C.placeLine(place, vault),
              style: OmType.mono(size: 11, color: OmColors.fg2),
            ),
          ],
        ),
      ),
    ],
  );
}

/// A page's inline refusal (`backups-page-error`): the limit, a duplicate,
/// a folder that can't be made, a refused save.
class DestinationPageError extends StatelessWidget {
  const DestinationPageError(this.text, {super.key});

  final String text;

  @override
  Widget build(BuildContext context) => Row(
    key: backupsPageErrorKey,
    crossAxisAlignment: CrossAxisAlignment.start,
    children: [
      const Padding(
        padding: EdgeInsets.only(top: 2),
        child: Icon(
          LucideIcons.triangleAlert,
          size: 14,
          color: OmColors.danger,
        ),
      ),
      const SizedBox(width: 6),
      Expanded(
        child: Text(
          text,
          style: OmType.sans(size: 12.5, height: 1.45, color: OmColors.danger),
        ),
      ),
    ],
  );
}

/// The warn-tinted notice of a settings conflict (P6, board A6 · 5).
class DestinationConflictNotice extends StatelessWidget {
  const DestinationConflictNotice({super.key});

  @override
  Widget build(BuildContext context) => DecoratedBox(
    decoration: BoxDecoration(
      color: OmColors.warnBg,
      borderRadius: BorderRadius.circular(6),
    ),
    child: Padding(
      padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 8),
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          const Padding(
            padding: EdgeInsets.only(top: 2),
            child: Icon(
              LucideIcons.triangleAlert,
              size: 14,
              color: OmColors.warn,
            ),
          ),
          const SizedBox(width: 8),
          Expanded(
            child: Text(
              _C.conflict,
              style: OmType.sans(size: 12.5, height: 1.45, color: OmColors.fg1),
            ),
          ),
        ],
      ),
    ),
  );
}
