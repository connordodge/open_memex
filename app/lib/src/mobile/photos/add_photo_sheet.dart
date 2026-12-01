// WI #265 (B8, Spec #248 Req 49, 51; rulings D18, D19, lead ruling Q1
// 2026-11-30; pack 265 "A1.2 Add photos at the caret"): "Add photo" opens
// the A1.2 action sheet; "Take photo" picks one camera image, "Choose from
// library" any number of library images, and the picked photos go on their
// own lines after the caret's line of the editor field (`PhotoInsert`).
// With the camera or photo access off, an alert offers Settings.
import 'dart:async';
import 'dart:math' show max;

import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:lucide_icons_flutter/lucide_icons.dart';
import 'package:material_ui/material_ui.dart';

import '../../state/ios_links_channel.dart';
import '../../state/mobile/photo_insert.dart';
import '../../state/mobile/photo_picker.dart';
import '../../theme/colors.dart';
import '../../theme/typography.dart';
import '../connect/connect_flow.dart' show mobileNavigatorKeyProvider;

/// Pack 265 Keys of the A1.2 sheet.
const mobilePhotoSheetKey = Key('mobile-photo-sheet');
const mobilePhotoCameraKey = Key('mobile-photo-camera');
const mobilePhotoLibraryKey = Key('mobile-photo-library');
const mobilePhotoCancelKey = Key('mobile-photo-cancel');

/// Keys of the access-off alert (lead ruling Q1).
const mobilePhotoDeniedKey = Key('mobile-photo-denied');
const mobilePhotoDeniedSettingsKey = Key('mobile-photo-denied-settings');
const mobilePhotoDeniedCancelKey = Key('mobile-photo-denied-cancel');

/// The scrim behind the sheet and the alert (common.md): black alpha 140.
const _scrim = Color(0x8C000000);

/// The alert separators and ring (common.md).
final _separator = const Color(0xFFFFFCF0).withAlpha(20);
final _alertRing = const Color(0xFFFFFCF0).withAlpha(36);

/// "Add photo" for one editor: the A1.2 sheet, the pick, then the insert
/// into the field's controller. One flow at a time: a second start while
/// one runs (two presses in one frame) does nothing.
class AddPhotoFlow {
  AddPhotoFlow(this._ref);

  final Ref _ref;
  bool _running = false;

  /// Opens the A1.2 sheet on the Mobile app's navigator for note [noteId],
  /// whose editor field is [controller]. Nothing with no navigator, or
  /// while a flow runs.
  void start(String noteId, TextEditingController controller) {
    if (_running) return;
    final navigator = _ref.read(mobileNavigatorKeyProvider).currentState;
    if (navigator == null) return;
    _running = true;
    unawaited(
      _run(navigator, noteId, controller).whenComplete(() => _running = false),
    );
  }

  Future<void> _run(
    NavigatorState navigator,
    String noteId,
    TextEditingController controller,
  ) async {
    final source = await navigator.push(_sheetRoute());
    if (source == null) return;
    final picked = await _ref.read(photoPickerProvider).pick(source);
    if (picked is PhotoAccessDenied) {
      if (!navigator.mounted) return;
      final settings = await navigator.push(_deniedRoute(picked.source));
      if (settings ?? false) {
        await _ref.read(iosLinksChannelProvider).openSettings();
      }
      return;
    }
    if (picked.isEmpty) return;
    try {
      await _ref
          .read(photoInsertProvider)
          .addPhotos(
            noteId: noteId,
            controller: controller,
            picked: picked,
            check: PhotoInsertCheck.editor(_ref, noteId),
          );
    } on Object {
      // Nothing is inserted; there is nothing more to show (no board).
    }
  }
}

/// The Mobile app's [AddPhotoFlow].
final addPhotoFlowProvider = Provider<AddPhotoFlow>(AddPhotoFlow.new);

/// The A1.2 sheet's route: the scrim, the sheet sliding up; the chosen
/// source, or null on Cancel or a tap on the scrim.
Route<PhotoSource> _sheetRoute() => RawDialogRoute<PhotoSource>(
  barrierDismissible: true,
  barrierLabel: 'Cancel',
  barrierColor: _scrim,
  transitionDuration: const Duration(milliseconds: 200),
  pageBuilder: (context, _, _) => const AddPhotoSheet(),
  transitionBuilder: (_, animation, _, child) => SlideTransition(
    position: Tween<Offset>(
      begin: const Offset(0, 1),
      end: Offset.zero,
    ).animate(CurvedAnimation(parent: animation, curve: Curves.easeOutCubic)),
    child: child,
  ),
);

/// The access-off alert's route: true when "Open Settings" was pressed.
Route<bool> _deniedRoute(PhotoSource source) => RawDialogRoute<bool>(
  barrierDismissible: false,
  barrierColor: _scrim,
  transitionDuration: const Duration(milliseconds: 150),
  pageBuilder: (context, _, _) => PhotoAccessAlert(source: source),
  transitionBuilder: (_, animation, _, child) =>
      FadeTransition(opacity: animation, child: child),
);

/// Pops the route [context] is in with [result], once: a second press in
/// the same frame (the route is no longer current) does nothing.
void _popOnce<T>(BuildContext context, T result) {
  final route = ModalRoute.of(context);
  if (route == null || !route.isCurrent) return;
  Navigator.of(context).pop(result);
}

/// The A1.2 "Add photos at the caret" action sheet (pack 265): 8 from the
/// sides, its bottom on the safe area (or the keyboard), a 157-high group
/// (title, "Take photo", "Choose from library") and, 8 below, "Cancel".
class AddPhotoSheet extends StatelessWidget {
  const AddPhotoSheet({super.key});

  @override
  Widget build(BuildContext context) {
    // The safe area's bottom inset, or the keyboard while it is still up.
    final bottom = max(
      MediaQuery.paddingOf(context).bottom,
      max(
        MediaQuery.viewPaddingOf(context).bottom,
        MediaQuery.viewInsetsOf(context).bottom,
      ),
    );
    return Align(
      alignment: Alignment.bottomCenter,
      child: Padding(
        padding: EdgeInsets.fromLTRB(8, 0, 8, bottom),
        child: ConstrainedBox(
          constraints: const BoxConstraints(maxWidth: 480),
          child: Column(
            key: mobilePhotoSheetKey,
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              _Group(
                children: [
                  ConstrainedBox(
                    constraints: const BoxConstraints(minHeight: 44),
                    child: Padding(
                      padding: const EdgeInsets.fromLTRB(16, 14, 16, 12),
                      child: Center(
                        child: Text(
                          'Add photos at the caret',
                          textAlign: TextAlign.center,
                          style: OmType.sans(
                            size: 13,
                            height: 1.38,
                            color: OmColors.fg2,
                          ),
                        ),
                      ),
                    ),
                  ),
                  Container(height: 1, color: _separator),
                  _SheetRow(
                    key: mobilePhotoCameraKey,
                    icon: LucideIcons.camera,
                    label: 'Take photo',
                    onTap: (context) => _popOnce(context, PhotoSource.camera),
                  ),
                  _SheetRow(
                    key: mobilePhotoLibraryKey,
                    icon: LucideIcons.image,
                    label: 'Choose from library',
                    separatorAbove: true,
                    onTap: (context) => _popOnce(context, PhotoSource.library),
                  ),
                ],
              ),
              const SizedBox(height: 8),
              _Group(
                children: [
                  _SheetRow(
                    key: mobilePhotoCancelKey,
                    label: 'Cancel',
                    bold: true,
                    onTap: (context) => _popOnce<PhotoSource?>(context, null),
                  ),
                ],
              ),
            ],
          ),
        ),
      ),
    );
  }
}

/// One rounded `surface4` group of the sheet (r14).
class _Group extends StatelessWidget {
  const _Group({required this.children});

  final List<Widget> children;

  @override
  Widget build(BuildContext context) => Material(
    color: OmColors.surface4,
    shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(14)),
    clipBehavior: Clip.antiAlias,
    child: Column(
      mainAxisSize: MainAxisSize.min,
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: children,
    ),
  );
}

/// One sheet row: at least 56 high, [icon] (22) and [label] (Inter Tight
/// 19/1.2 `accent`, 600 when [bold]) centred 10 apart, a 1 px separator
/// drawn over its top when [separatorAbove].
class _SheetRow extends StatelessWidget {
  const _SheetRow({
    super.key,
    this.icon,
    required this.label,
    required this.onTap,
    this.bold = false,
    this.separatorAbove = false,
  });

  final IconData? icon;
  final String label;
  final void Function(BuildContext context) onTap;
  final bool bold;
  final bool separatorAbove;

  @override
  Widget build(BuildContext context) {
    final icon = this.icon;
    final scaled = MediaQuery.textScalerOf(context).scale(19) > 19;
    return Semantics(
      container: true,
      button: true,
      label: label,
      excludeSemantics: true,
      onTap: () => onTap(context),
      child: GestureDetector(
        behavior: HitTestBehavior.opaque,
        onTap: () => onTap(context),
        child: Container(
          constraints: const BoxConstraints(minHeight: 56),
          foregroundDecoration: separatorAbove
              ? BoxDecoration(
                  border: Border(top: BorderSide(color: _separator)),
                )
              : null,
          padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 8),
          alignment: Alignment.center,
          child: Row(
            mainAxisSize: MainAxisSize.min,
            children: [
              if (icon != null) ...[
                Icon(icon, size: 22, color: OmColors.accent),
                const SizedBox(width: 10),
              ],
              Flexible(
                child: Text(
                  label,
                  textAlign: TextAlign.center,
                  // One line as A1.2 draws it; larger text wraps.
                  maxLines: scaled ? null : 1,
                  overflow: scaled ? null : TextOverflow.ellipsis,
                  style: OmType.sans(
                    size: 19,
                    height: 1.2,
                    weight: bold ? FontWeight.w600 : FontWeight.w400,
                    color: OmColors.accent,
                  ),
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }
}

/// The camera or photo access-off alert (lead ruling Q1, common.md alert):
/// "Camera access is off for Open Memex." (or "Photo access ..."), "Turn it
/// on in Settings to add photos.", Cancel | Open Settings. Pops true for
/// Open Settings.
class PhotoAccessAlert extends StatelessWidget {
  const PhotoAccessAlert({super.key, required this.source});

  /// The source whose access is off.
  final PhotoSource source;

  @override
  Widget build(BuildContext context) {
    final title = switch (source) {
      PhotoSource.camera => 'Camera access is off for Open Memex.',
      PhotoSource.library => 'Photo access is off for Open Memex.',
    };
    return Center(
      child: Padding(
        padding: const EdgeInsets.all(16),
        child: ConstrainedBox(
          constraints: const BoxConstraints(maxWidth: 280),
          child: Material(
            key: mobilePhotoDeniedKey,
            color: OmColors.surface4,
            shape: RoundedRectangleBorder(
              borderRadius: BorderRadius.circular(16),
              side: BorderSide(color: _alertRing),
            ),
            clipBehavior: Clip.antiAlias,
            child: SingleChildScrollView(
              child: Column(
                mainAxisSize: MainAxisSize.min,
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  Padding(
                    padding: const EdgeInsets.fromLTRB(16, 20, 16, 4),
                    child: Semantics(
                      header: true,
                      child: Text(
                        title,
                        textAlign: TextAlign.center,
                        style: OmType.sans(
                          size: 17,
                          height: 1.29,
                          weight: FontWeight.w600,
                        ),
                      ),
                    ),
                  ),
                  Padding(
                    padding: const EdgeInsets.fromLTRB(16, 0, 16, 18),
                    child: Text(
                      'Turn it on in Settings to add photos.',
                      textAlign: TextAlign.center,
                      style: OmType.sans(
                        size: 14,
                        height: 1.36,
                        color: OmColors.fg1,
                      ),
                    ),
                  ),
                  Container(height: 1, color: _separator),
                  IntrinsicHeight(
                    child: Row(
                      crossAxisAlignment: CrossAxisAlignment.stretch,
                      children: [
                        Expanded(
                          child: _AlertButton(
                            key: mobilePhotoDeniedCancelKey,
                            label: 'Cancel',
                            onTap: () => _popOnce(context, false),
                          ),
                        ),
                        Container(width: 1, color: _separator),
                        Expanded(
                          child: _AlertButton(
                            key: mobilePhotoDeniedSettingsKey,
                            label: 'Open Settings',
                            bold: true,
                            onTap: () => _popOnce(context, true),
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

/// One button of the alert's row: at least 46 high, Inter 17 `accent`,
/// 600 when [bold].
class _AlertButton extends StatelessWidget {
  const _AlertButton({
    super.key,
    required this.label,
    required this.onTap,
    this.bold = false,
  });

  final String label;
  final VoidCallback onTap;
  final bool bold;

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
            padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 6),
            child: Text(
              label,
              textAlign: TextAlign.center,
              style: OmType.sans(
                size: 17,
                height: 1.2,
                weight: bold ? FontWeight.w600 : FontWeight.w400,
                color: OmColors.accent,
              ),
            ),
          ),
        ),
      ),
    ),
  );
}
