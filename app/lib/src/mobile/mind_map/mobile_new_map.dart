// New mind map on the phone (WI #373, Spec #349 R19-R22, R54, R55, TD7;
// board P6; rulings D5, D6, D10, D15, L-C3-1, L-C3-2): the new-map screen
// the Maps "+", the Maps empty state and the Notes "+" menu open.
//
// It opens at once on a map that does not exist yet (a virtual map id, as
// the desktop's new-map tab, #361): only the central node, in edit mode with
// the placeholder `Central idea` and the hint. Nothing is created until the
// first commit of a non-empty title (Return, `Done`, `Child`, or Back with a
// title): one `createMindMap` through A7's `commitNewMindMap` (its busy
// guard and the handoff of edits made meanwhile, D15). Once created, the
// created note's map is the screen, on the tab the person started from: the
// note becomes that tab's stack, and this screen goes without a transition.
import 'dart:async';

import 'package:flutter/scheduler.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:material_ui/material_ui.dart';

import '../../state/mind_map_controller.dart';
import '../../state/mind_map_support.dart';
import '../../state/mobile/mobile_selection.dart';
import '../../state/mobile/note_actions_state.dart';
import '../../state/new_mind_map.dart';
import '../../state/tabs_state.dart' show VirtualMindMapTab;
import '../../theme/colors.dart';
import '../note/note_actions.dart' show showMobileWriteError;
import '../note/note_screen.dart' show MobileBackButton, MobileNoteController;
import '../shell/mobile_chrome.dart';
import '../shell/mobile_tab_bar.dart' show mobileTabLabel;
import 'mobile_map_keys.dart';
import 'mobile_map_screen.dart' show MobileMapModeToggle;
import 'mobile_map_view.dart';

/// Opens the new-map screen over [context]'s app (the new-map slot of the
/// Maps list, and `New mind map` of the Notes "+" menu). On a server
/// without mind maps (D6) it shows `Update memex to use mind maps` instead
/// and opens nothing (R55); nothing while writes are blocked (the buttons
/// are disabled then).
void openMobileNewMindMap(BuildContext context) {
  final container = ProviderScope.containerOf(context, listen: false);
  if (container.read(mobileWritesBlockedProvider) != null) return;
  if (!container.read(mindMapSupportProvider)) {
    unawaited(showMobileWriteError(context, kUpdateMemexForMindMaps));
    return;
  }
  final navigator = Navigator.of(context, rootNavigator: true);
  final newMap = MobileNewMap._(
    container,
    navigator,
    virtualId: VirtualMindMapTab.next().id,
    tab: container.read(mobileSelectionProvider).tab,
  );
  unawaited(navigator.push(newMap._route));
}

/// One open new-map screen: its virtual map id, the tab it was opened
/// from, the refusal its last commit showed, and its commits.
class MobileNewMap extends ChangeNotifier {
  MobileNewMap._(
    this._container,
    this._navigator, {
    required this.virtualId,
    required this.tab,
  }) {
    _open[virtualId] = this;
  }

  static final _open = <String, MobileNewMap>{};

  /// The new map whose virtual id is [noteId], while its screen is open.
  static MobileNewMap? of(String noteId) => _open[noteId];

  final String virtualId;

  /// The tab the screen was opened from: the created map shows there.
  final MobileTab tab;
  final ProviderContainer _container;
  final NavigatorState _navigator;
  late final Route<void> _route = _MobileNewMapRoute(this);

  /// The screen went, or is going: a create landing later shows nothing.
  bool _left = false;
  bool _disposed = false;

  /// The refusal under the central card, or null.
  String? get error => _error;
  String? _error;

  /// A create is in flight.
  bool get busy => newMindMapDraft(_container, virtualId).busy;

  void _changed() {
    if (!_disposed) notifyListeners();
  }

  /// Creates the map titled [title] (R21): one `commitNewMindMap`. With
  /// [open] the created map then is the screen, on [tab]; else the screen
  /// shows nothing more, its central node selected when [selectCentral]
  /// (else the selection and an open edit carry over as they are, e.g. the
  /// first branch `Child` started). While writes are blocked it sends
  /// nothing and shows their hint (R54); a refusal shows under the central
  /// card.
  Future<NewMindMapOutcome> commit(
    String title, {
    required bool open,
    bool selectCentral = true,
  }) async {
    final blocked = _container.read(mobileWritesBlockedProvider);
    if (blocked != null) {
      _error = blocked;
      _changed();
      return NewMindMapOutcome.kept;
    }
    _error = null;
    _changed();
    final outcome = await commitNewMindMap(
      _container,
      virtualId,
      title,
      selectCentral: open && selectCentral,
      show: open ? _show : (_) => false,
    );
    switch (outcome) {
      case NewMindMapOutcome.refused:
        _error = newMindMapDraft(_container, virtualId).error;
      case NewMindMapOutcome.kept:
        _error = _container.read(mobileWritesBlockedProvider);
      case NewMindMapOutcome.created || NewMindMapOutcome.busy:
        break;
    }
    _changed();
    return outcome;
  }

  /// The note [noteId] was created (TD7): it becomes [tab]'s stack, loaded
  /// once; once the editor holds it, its controller takes over what this
  /// map held (its edit goes on) and this screen goes, with no transition.
  /// False (nothing will show the note) once the screen went.
  bool _show(String noteId) {
    if (_left) return false;
    final container = _container;
    // The note's controller lives through the load and the takeover, until
    // its map screen holds it.
    final release = container
        .read(mindMapRetainsProvider.notifier)
        .retainMindMap(noteId);
    final selection = container.read(mobileSelectionProvider.notifier);
    unawaited(
      selection.openFromList(noteId).whenComplete(() {
        final handoff = container.read(mindMapHandoffsProvider).remove(noteId);
        if (handoff != null) {
          container
              .read(mindMapControllerProvider(noteId).notifier)
              .takeOver(handoff);
        }
        _leave(animate: false);
        // After the map screen's own retain, taken after its first frame.
        SchedulerBinding.instance.addPostFrameCallback(
          (_) =>
              SchedulerBinding.instance.addPostFrameCallback((_) => release()),
        );
        SchedulerBinding.instance.ensureVisualUpdate();
      }),
    );
    return true;
  }

  /// Back (R21, R22): with a typed title, and no refusal showing, creates
  /// the map and then shows the list it was opened from; with no title, a
  /// refusal showing or a create in flight, leaves at once and creates
  /// nothing more.
  Future<void> back(String typed) async {
    if (_left) return;
    final title = typed.trim();
    if (_error != null || busy || title.isEmpty) {
      _leave();
      return;
    }
    final outcome = await commit(title, open: false);
    if (outcome == NewMindMapOutcome.created) _leave();
  }

  /// Esc after a refused first title (R22): the map is discarded.
  void discard() => _leave();

  void _leave({bool animate = true}) {
    if (_left) return;
    _left = true;
    final route = _route;
    if (!route.isActive) return;
    if (animate && route.isCurrent) {
      _navigator.pop();
    } else {
      _navigator.removeRoute(route);
    }
  }

  void _close() {
    _left = true;
    if (identical(_open[virtualId], this)) _open.remove(virtualId);
    _disposed = true;
    dispose();
  }
}

/// The new-map screen's route: it slides in over the whole app (the tab
/// bar included, as a pushed note's keyboard would cover it).
class _MobileNewMapRoute extends PageRoute<void> {
  _MobileNewMapRoute(this.newMap);

  final MobileNewMap newMap;

  @override
  Color? get barrierColor => null;

  @override
  String? get barrierLabel => null;

  @override
  bool get maintainState => true;

  @override
  Duration get transitionDuration => const Duration(milliseconds: 250);

  @override
  Widget buildPage(
    BuildContext context,
    Animation<double> animation,
    Animation<double> secondaryAnimation,
  ) => MobileNewMapScreen(newMap: newMap);

  @override
  Widget buildTransitions(
    BuildContext context,
    Animation<double> animation,
    Animation<double> secondaryAnimation,
    Widget child,
  ) => SlideTransition(
    position: Tween(
      begin: const Offset(1, 0),
      end: Offset.zero,
    ).chain(CurveTween(curve: Curves.easeOutCubic)).animate(animation),
    child: child,
  );
}

/// The `Map | Text` toggle of a map not created yet: Map shows; Text has
/// no note to show until the title creates it.
class _NewMapModes extends MobileNoteController {
  @override
  void showMapText() {}
}

/// The new-map screen (P6): the nav bar (back to the tab's list, the
/// `Map | Text` toggle), then the map of [newMap]'s virtual id, its central
/// node in edit mode.
class MobileNewMapScreen extends ConsumerStatefulWidget {
  const MobileNewMapScreen({super.key, required this.newMap});

  final MobileNewMap newMap;

  @override
  ConsumerState<MobileNewMapScreen> createState() => _MobileNewMapScreenState();
}

class _MobileNewMapScreenState extends ConsumerState<MobileNewMapScreen> {
  final _modes = _NewMapModes();
  void Function()? _release;

  String get _id => widget.newMap.virtualId;

  @override
  void initState() {
    super.initState();
    // Outside the tree's work: a retain and an edit change providers.
    SchedulerBinding.instance.addPostFrameCallback((_) {
      if (!mounted) return;
      _release = ref.read(mindMapRetainsProvider.notifier).retainMindMap(_id);
      // R20: the central node opens in edit mode.
      ref.read(mindMapControllerProvider(_id).notifier).startTitleEdit();
    });
  }

  @override
  void dispose() {
    final release = _release;
    if (release != null) scheduleMicrotask(release);
    _modes.dispose();
    widget.newMap._close();
    super.dispose();
  }

  void _back() {
    final editing = ref.read(mindMapControllerProvider(_id)).editing;
    final typed = editing != null && editing.path.isEmpty ? editing.text : '';
    unawaited(widget.newMap.back(typed));
  }

  @override
  Widget build(BuildContext context) {
    final padding = MediaQuery.paddingOf(context);
    return Material(
      color: OmColors.surface1,
      child: Padding(
        padding: EdgeInsets.only(
          top: padding.top,
          left: padding.left,
          right: padding.right,
        ),
        child: MediaQuery.removePadding(
          context: context,
          removeTop: true,
          removeLeft: true,
          removeRight: true,
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              MobileNavBar(
                children: [
                  Expanded(
                    child: Align(
                      alignment: Alignment.centerLeft,
                      child: MobileBackButton(
                        label: mobileTabLabel(widget.newMap.tab),
                        onTap: _back,
                      ),
                    ),
                  ),
                  MobileMapModeToggle(controller: _modes),
                  const SizedBox(width: 4),
                ],
              ),
              Expanded(
                child: MobileMapKeys(
                  child: MobileMapView(noteId: _id, onShowText: () {}),
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }
}
