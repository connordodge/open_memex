// The phone map screen (WI #372, Spec #349 R23, R50, R67, TD14; rulings D10,
// D11): the body `NoteScreen` shows for a note whose role is `mind-map`. It
// holds Map view ([MobileMapView]) or Text view (the editor slot, in place)
// by the stack entry's [MobileNoteController], and the nav bar's `Map | Text`
// toggle, the Text badge and the map `⋯`.
import 'package:flutter/scheduler.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:lucide_icons_flutter/lucide_icons.dart';
import 'package:material_ui/material_ui.dart';

import '../../state/mind_map_controller.dart';
import '../../theme/colors.dart';
import '../../theme/typography.dart';
import '../editor/mobile_editor.dart';
import '../note/note_screen.dart';
import '../shell/mobile_chrome.dart';
import 'mobile_map_keys.dart';
import 'mobile_map_slots.dart';
import 'mobile_map_view.dart';

/// The body of map note [noteId]'s screen: Map view, or Text view while
/// [controller] shows it. Switching never loads the note again (D10). The
/// stack entry holds the map controller's retain from the first show until
/// the entry is popped, so the undo history survives Text view, a tab
/// switch and a note pushed above it (R50, D11).
class MobileMapScreen extends ConsumerStatefulWidget {
  const MobileMapScreen({
    super.key,
    required this.noteId,
    required this.controller,
  });

  final String noteId;
  final MobileNoteController controller;

  @override
  ConsumerState<MobileMapScreen> createState() => _MobileMapScreenState();
}

class _MobileMapScreenState extends ConsumerState<MobileMapScreen> {
  @override
  void initState() {
    super.initState();
    // Outside the tree's work: a retain changes a provider.
    SchedulerBinding.instance.addPostFrameCallback((_) {
      if (!mounted) return;
      widget.controller.holdMap(
        () => ref
            .read(mindMapRetainsProvider.notifier)
            .retainMindMap(widget.noteId),
      );
    });
  }

  @override
  Widget build(BuildContext context) {
    final editor = ref.watch(mobileEditorSlotProvider);
    // #373: an iPad's keys (the map's key map, ⌘1 / ⌘2).
    return MobileMapKeys(
      controller: widget.controller,
      child: ListenableBuilder(
        listenable: widget.controller,
        builder: (context, _) {
          if (!widget.controller.mapText) {
            return MobileMapView(
              noteId: widget.noteId,
              onShowText: widget.controller.showMapText,
            );
          }
          // Text view: the editor slot on the same note; Done saves at once
          // and stays here (R67).
          return Align(
            alignment: Alignment.topCenter,
            child: ConstrainedBox(
              constraints: const BoxConstraints(maxWidth: 640),
              child: DefaultTextStyle(
                style: mobileBodyStyle(),
                child: editor(widget.noteId, () => mobileSaveNow(ref)),
              ),
            ),
          );
        },
      ),
    );
  }
}

/// The nav bar actions of map note [noteId] (P2, P8; the iPad's top bar
/// too): the Text badge, the `Map | Text` toggle and, once the menu slot is
/// filled, the map `⋯`. No search and no `Edit` (L28).
List<Widget> mobileMapNavActions(
  String noteId,
  MobileNoteController controller,
) => [
  MobileMapTextBadge(noteId: noteId, controller: controller),
  MobileMapModeToggle(controller: controller),
  MobileMapMoreButton(noteId: noteId),
];

/// The `Map | Text` toggle (pack 372: 94.92×32, `surface3`, r8; the active
/// segment `surface5` r6 in `fg0`, the other `fg2`), Keys
/// `mobile-map-mode-map` and `mobile-map-mode-text`, each a button
/// announced selected while active.
class MobileMapModeToggle extends StatelessWidget {
  const MobileMapModeToggle({super.key, required this.controller});

  final MobileNoteController controller;

  @override
  Widget build(BuildContext context) => ListenableBuilder(
    listenable: controller,
    builder: (context, _) => Container(
      height: 32,
      padding: const EdgeInsets.all(2),
      decoration: BoxDecoration(
        color: OmColors.surface3,
        borderRadius: BorderRadius.circular(8),
      ),
      child: Row(
        mainAxisSize: MainAxisSize.min,
        children: [
          _ModeSegment(
            key: const Key('mobile-map-mode-map'),
            label: 'Map',
            active: !controller.mapText,
            onTap: controller.showMap,
          ),
          _ModeSegment(
            key: const Key('mobile-map-mode-text'),
            label: 'Text',
            active: controller.mapText,
            onTap: controller.showMapText,
          ),
        ],
      ),
    ),
  );
}

class _ModeSegment extends StatelessWidget {
  const _ModeSegment({
    super.key,
    required this.label,
    required this.active,
    required this.onTap,
  });

  final String label;
  final bool active;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) => Semantics(
    container: true,
    button: true,
    selected: active,
    label: label,
    excludeSemantics: true,
    onTap: onTap,
    child: GestureDetector(
      behavior: HitTestBehavior.opaque,
      onTap: onTap,
      child: Container(
        constraints: const BoxConstraints(minWidth: 45),
        padding: const EdgeInsets.symmetric(horizontal: 9),
        decoration: BoxDecoration(
          color: active ? OmColors.surface5 : null,
          borderRadius: BorderRadius.circular(6),
        ),
        alignment: Alignment.center,
        child: Text(
          label,
          maxLines: 1,
          style: OmType.sans(
            size: 13,
            height: 1.2,
            color: active ? OmColors.fg0 : OmColors.fg2,
          ),
        ),
      ),
    ),
  );
}

/// The map `⋯` (Key `mobile-map-more`, a 44×44 target): opens the map menu
/// through the menu slot (#374). Absent while the slot is unwired.
class MobileMapMoreButton extends ConsumerWidget {
  const MobileMapMoreButton({super.key, required this.noteId});

  final String noteId;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final slot = ref.watch(mobileMapMenuSlotProvider);
    if (slot == null) return const SizedBox(width: 4);
    return Padding(
      padding: const EdgeInsets.only(left: 10, right: 4),
      child: MobileIconButton(
        key: const Key('mobile-map-more'),
        icon: LucideIcons.ellipsis,
        label: 'More',
        onTap: () => slot(context, noteId, null),
      ),
    );
  }
}

/// The Text badge (pack 372, derived from D3-14): shown in Map view while
/// the map's body has text outside its lists (R10). A tap shows Text view.
/// Key `mobile-map-text-badge`.
class MobileMapTextBadge extends ConsumerWidget {
  const MobileMapTextBadge({
    super.key,
    required this.noteId,
    required this.controller,
  });

  final String noteId;
  final MobileNoteController controller;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final offMap = ref.watch(
      mindMapControllerProvider(noteId).select((s) => !s.doc.offMap.isEmpty),
    );
    if (!offMap) return const SizedBox.shrink();
    return ListenableBuilder(
      listenable: controller,
      builder: (context, _) {
        if (controller.mapText) return const SizedBox.shrink();
        return Semantics(
          key: const Key('mobile-map-text-badge'),
          container: true,
          button: true,
          label: 'Note has text outside the list. Show in Text view',
          excludeSemantics: true,
          onTap: controller.showMapText,
          child: GestureDetector(
            behavior: HitTestBehavior.opaque,
            onTap: controller.showMapText,
            child: SizedBox(
              width: 64,
              height: 44,
              child: Center(
                child: Container(
                  height: 22,
                  padding: const EdgeInsets.symmetric(horizontal: 7),
                  decoration: BoxDecoration(
                    color: OmColors.surface4,
                    borderRadius: BorderRadius.circular(4),
                    border: Border.all(color: OmColors.accentSoft),
                  ),
                  child: Row(
                    mainAxisSize: MainAxisSize.min,
                    children: [
                      const Icon(
                        LucideIcons.alignLeft,
                        size: 11,
                        color: OmColors.fg1,
                      ),
                      const SizedBox(width: 5),
                      Text(
                        'Text',
                        style: OmType.mono(
                          size: 11,
                          height: 1.2,
                          color: OmColors.fg1,
                        ),
                      ),
                    ],
                  ),
                ),
              ),
            ),
          ),
        );
      },
    );
  }
}
