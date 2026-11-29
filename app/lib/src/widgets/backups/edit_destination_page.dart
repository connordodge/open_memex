// WI #215 (U2, Spec #197 R6, R7, R44, R53; P6; L-214-1; ruling D13, D18;
// board A3 · 4, A6 · 5; flows F2.1-F2.2, F3.1): the edit page inside the
// Backups sheet. The folder or location is fixed text; "save" saves the
// schedule, only-when-changed and keep once: a desktop destination through
// the controller's `updateDesktopDestination` (A2's save), a server one
// through `saveServerDestinations` with the current revision. A settings
// conflict keeps the page open on the re-read values with the P6 notice.
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:material_ui/material_ui.dart' hide Radio, Switch;

import '../../state/backup_controller.dart';
import '../../state/backup_models.dart';
import '../../state/backup_schedule.dart';
import '../../state/vault_ref.dart';
import '../../theme/colors.dart';
import '../../theme/typography.dart';
import '../../vault_access/hosted/backup.dart';
import '../atoms.dart' show OmButtonKind;
import 'add_destination_page.dart';
import 'backup_keys.dart';
import 'backup_sheet_primitives.dart';
import 'destination_pages_copy.dart';
import 'remove_destination_dialog.dart';
import 'schedule_editor.dart';

typedef _C = DestinationPagesCopy;

/// The page that edits [vault]'s destination [destinationId] (R6, R44).
class EditDestinationPage extends ConsumerStatefulWidget {
  const EditDestinationPage({
    super.key,
    required this.vault,
    required this.destinationId,
  });

  final VaultRef vault;
  final String destinationId;

  @override
  ConsumerState<EditDestinationPage> createState() =>
      _EditDestinationPageState();
}

class _EditDestinationPageState extends ConsumerState<EditDestinationPage> {
  /// The destination as last loaded (on open, and after a conflict).
  DestinationView? _destination;

  /// The server revision the fields were loaded from (on open, and after a
  /// conflict). A save sends it, so a draft older than the server's list
  /// meets a conflict (P6) instead of overwriting another computer's change.
  int? _revision;

  late BackupSchedule _schedule;
  late bool _onlyWhenChanged;

  /// Commits a time still being typed before a save.
  final _scheduleEditor = ScheduleEditorController();

  late final KeepDraft _keep;

  /// Why a save was refused (above the actions).
  String? _error;

  /// A save met a settings conflict (P6): the fields show the re-read values.
  bool _conflict = false;

  /// A save is running, or has landed: a second press does nothing.
  bool _busy = false;

  /// The remove dialog is open.
  bool _removing = false;

  @override
  void initState() {
    super.initState();
    final destination = _find(_view);
    _keep = KeepDraft(
      destination?.keep ?? backupKeepDefault,
      onChanged: _changed,
    );
    if (destination == null) {
      _schedule = const BackupScheduleOff();
      _onlyWhenChanged = true;
      // Removed meanwhile: nothing to edit.
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (mounted) _toList();
      });
    } else {
      _load(destination, _view.server?.revision);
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

  DestinationView? _find(VaultBackupsView view) {
    for (final d in [...?view.server?.destinations, ...view.desktop]) {
      if (d.id == widget.destinationId) return d;
    }
    return null;
  }

  void _load(DestinationView d, int? revision) {
    _destination = d;
    _revision = revision;
    _schedule = d.schedule;
    _onlyWhenChanged = d.onlyWhenChanged;
    _keep.set(d.keep);
  }

  void _toList() => ref.read(backupSheetRouteProvider.notifier).state =
      const BackupSheetList();

  Future<void> _save() async {
    if (_busy) return;
    _busy = true;
    _scheduleEditor.commit();
    _keep.commit();
    setState(() => _error = null);
    final view = _view;
    final current = _find(view);
    if (current == null) {
      _toList();
      return;
    }
    final vault = widget.vault;
    final place = current.place;
    if (place is ServerPlace) {
      final server = view.server;
      if (vault is! HostedVaultRef || server == null) {
        _toList();
        return;
      }
      final result = await _backups.saveServerDestinations(
        vault,
        revision: _revision ?? server.revision,
        entries: [
          for (final d in server.destinations)
            d.id == current.id
                ? HostedDestinationEntry(
                    id: d.id,
                    locationId: place.locationId,
                    schedule: _schedule,
                    onlyWhenChanged: _onlyWhenChanged,
                    keep: _keep.value,
                  )
                : serverEntryOf(d),
        ],
      );
      if (!mounted) return;
      switch (result) {
        case DestinationsSaved():
          setState(() => _conflict = false);
          _toList();
        case DestinationsConflict():
          // P6: the controller re-read the list; show what it holds now.
          final rereadView = _view;
          final reread = _find(rereadView);
          setState(() {
            if (reread != null) _load(reread, rereadView.server?.revision);
            _conflict = true;
            _busy = false;
          });
        default:
          setState(() {
            _error = _C.serverRefused(result, server.serverName);
            _busy = false;
          });
      }
      return;
    }
    final destination = desktopDestinationOf(current);
    final bool saved;
    try {
      saved = await _backups.updateDesktopDestination(
        vault,
        DesktopDestination(
          id: destination.id,
          kind: destination.kind,
          provider: destination.provider,
          account: destination.account,
          path: destination.path,
          schedule: _schedule,
          onlyWhenChanged: _onlyWhenChanged,
          keep: _keep.value,
        ),
      );
    } on Exception {
      if (mounted) {
        setState(() {
          _error = _C.updateRefused;
          _busy = false;
        });
      }
      return;
    }
    if (!mounted) return;
    if (saved) {
      _toList();
      return;
    }
    setState(() {
      _error = _C.updateRefused;
      _busy = false;
    });
  }

  /// "remove destination…": the dialog saves the removal itself (L-214-1);
  /// once it has, back to the list.
  Future<void> _remove() async {
    if (_removing || _busy) return;
    final destination = _find(_view) ?? _destination;
    if (destination == null) return;
    _removing = true;
    try {
      final removed = await showRemoveDestinationDialog(
        context,
        vault: widget.vault,
        destination: destination,
      );
      if (removed && mounted) _toList();
    } finally {
      _removing = false;
    }
  }

  @override
  Widget build(BuildContext context) {
    ref.watch(backupsControllerProvider);
    final view = _view;
    final destination = _destination;
    final eyebrowText = _C.eyebrow(widget.vault, view.server?.serverName);
    if (destination == null) {
      return DestinationPageFrame(
        key: backupsEditPageKey,
        eyebrow: eyebrowText,
        onBack: _toList,
        body: const [],
        actions: const SizedBox.shrink(),
      );
    }
    final place = destination.place;
    final zone = destination.serverTimeZone;
    return DestinationPageFrame(
      key: backupsEditPageKey,
      eyebrow: eyebrowText,
      onBack: _toList,
      body: [
        DestinationPlaceHeader(place: place, vault: widget.vault),
        const SizedBox(height: 12),
        Text(_C.editSub, style: destinationSubStyle),
        const SizedBox(height: 22),
        DestinationSettingsFields(
          scheduleController: _scheduleEditor,
          vaultName: _C.vaultName(widget.vault),
          schedule: _schedule,
          onScheduleChanged: (s) => setState(() => _schedule = s),
          onlyWhenChanged: _onlyWhenChanged,
          onOnlyWhenChangedChanged: (v) => setState(() => _onlyWhenChanged = v),
          keep: _keep,
          everyNote: _C.countedFrom(server: place is ServerPlace),
          zoneNote: place is ServerPlace && zone != null
              ? _C.serverTime(place.serverName, zone)
              : null,
        ),
        if (_conflict) ...[
          const SizedBox(height: 14),
          const DestinationConflictNotice(key: backupsConflictKey),
        ],
        if (_error != null) ...[
          const SizedBox(height: 14),
          DestinationPageError(_error!),
        ],
      ],
      actions: Row(
        children: [
          Flexible(
            child: _DangerLink(
              label: _C.removeDestination,
              onPressed: _busy ? null : _remove,
            ),
          ),
          const Spacer(),
          SheetButton(
            key: backupsPageCancelKey,
            kind: OmButtonKind.ghost,
            label: _C.cancel,
            onPressed: _toList,
          ),
          const SizedBox(width: 8),
          SheetButton(
            key: backupsPageSaveKey,
            label: _C.save,
            onPressed: _busy ? null : _save,
          ),
        ],
      ),
    );
  }
}

/// A quiet button in `danger` (board A6 · 5's "remove destination…").
class _DangerLink extends StatelessWidget {
  const _DangerLink({required this.label, required this.onPressed});

  final String label;
  final VoidCallback? onPressed;

  @override
  Widget build(BuildContext context) => Pressable(
    label: label,
    onPressed: onPressed,
    radius: 5,
    child: Opacity(
      opacity: onPressed == null ? 0.4 : 1,
      child: Padding(
        padding: const EdgeInsets.symmetric(horizontal: 9, vertical: 6),
        child: Text(
          label,
          style: OmType.sans(
            size: 13,
            weight: FontWeight.w500,
            color: OmColors.danger,
          ),
        ),
      ),
    ),
  );
}
