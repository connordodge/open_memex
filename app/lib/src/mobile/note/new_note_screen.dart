// WI #263 (B6, Spec #248 Req 43, 44a; board A2.6; pack 263 "A2.6 New
// note"; ruling Q1): New note, which the Notes tab's "+" opens.
import 'dart:async';

import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:material_ui/material_ui.dart';

import '../../state/mobile/note_actions_state.dart';
import '../../theme/colors.dart';
import '../../theme/typography.dart';
import '../shell/mobile_chrome.dart';
import 'note_actions.dart';

const _titleKey = Key('mobile-new-note-title');

/// The Notes tab's `onNewNote` (B2's slot): pushes New note full screen
/// over [context]'s app. Nothing while the server is unreachable (the "+"
/// is disabled then).
void openMobileNewNote(BuildContext context) {
  final container = ProviderScope.containerOf(context, listen: false);
  if (container.read(mobileWritesBlockedProvider) != null) return;
  unawaited(
    Navigator.of(context, rootNavigator: true).push(
      // A full-screen sheet sliding up from the bottom.
      PageRouteBuilder<void>(
        fullscreenDialog: true,
        transitionDuration: const Duration(milliseconds: 200),
        reverseTransitionDuration: const Duration(milliseconds: 200),
        pageBuilder: (_, _, _) => const MobileNewNoteScreen(),
        transitionsBuilder: (_, animation, _, child) => SlideTransition(
          position: Tween(
            begin: const Offset(0, 1),
            end: Offset.zero,
          ).chain(CurveTween(curve: Curves.easeOutCubic)).animate(animation),
          child: child,
        ),
      ),
    ),
  );
}

/// New note (A2.6): "Cancel" | "New note" | "Create" over the eyebrow
/// "TITLE", the title field (focused, keyboard action "next") and the hint
/// "Start writing after you name it.". Create (or the keyboard action) with
/// a title that is not blank creates the note (one `addNote`) and opens it
/// in the editor; it is disabled (`fg2`) while the title is blank or the
/// server unreachable. A refused create shows "Could not create note:
/// `<message>`" and stays here with the title. Cancel sends nothing.
class MobileNewNoteScreen extends ConsumerStatefulWidget {
  const MobileNewNoteScreen({super.key});

  @override
  ConsumerState<MobileNewNoteScreen> createState() =>
      _MobileNewNoteScreenState();
}

class _MobileNewNoteScreenState extends ConsumerState<MobileNewNoteScreen> {
  final _text = TextEditingController();

  /// True from a Create until the server answered: a second one in the
  /// meantime sends nothing.
  bool _busy = false;

  @override
  void initState() {
    super.initState();
    _text.addListener(_changed);
  }

  @override
  void dispose() {
    _text.dispose();
    super.dispose();
  }

  void _changed() => setState(() {});

  String get _title => _text.text.trim();

  Future<void> _create() async {
    if (_busy || _title.isEmpty) return;
    if (ref.read(mobileWritesBlockedProvider) != null) return;
    _busy = true;
    final navigator = Navigator.of(context);
    try {
      final created = await mobileCreateNote(context, _title, fromList: true);
      if (created && mounted) navigator.pop();
    } finally {
      _busy = false;
    }
  }

  @override
  Widget build(BuildContext context) {
    final blocked = ref.watch(mobileWritesBlockedProvider);
    final canCreate = _title.isNotEmpty && blocked == null;
    final large = mobileLargeText(context);
    final padding = MediaQuery.paddingOf(context);
    return Material(
      color: OmColors.surface1,
      child: Padding(
        padding: EdgeInsets.only(
          top: padding.top,
          left: padding.left,
          right: padding.right,
        ),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            ConstrainedBox(
              constraints: BoxConstraints(
                minHeight: mobileNavBarHeight(context),
              ),
              child: Row(
                children: [
                  Flexible(
                    child: _NavButton(
                      label: 'Cancel',
                      onTap: () => Navigator.of(context).pop(),
                    ),
                  ),
                  Expanded(
                    child: large
                        ? const SizedBox.shrink()
                        : Semantics(
                            header: true,
                            child: Text(
                              'New note',
                              maxLines: 1,
                              overflow: TextOverflow.ellipsis,
                              textAlign: TextAlign.center,
                              style: OmType.sans(
                                size: 17,
                                height: 1.2,
                                weight: FontWeight.w600,
                              ),
                            ),
                          ),
                  ),
                  Flexible(
                    child: _NavButton(
                      label: 'Create',
                      bold: true,
                      hint: blocked,
                      onTap: canCreate ? () => unawaited(_create()) : null,
                    ),
                  ),
                ],
              ),
            ),
            Expanded(
              child: SingleChildScrollView(
                padding: const EdgeInsets.fromLTRB(20, 25, 20, 20),
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.stretch,
                  children: [
                    Text(
                      'TITLE',
                      style: OmType.mono(
                        size: 12,
                        height: 1.33,
                        weight: FontWeight.w500,
                        letterSpacing: 1,
                        color: OmColors.fg2,
                      ),
                    ),
                    const SizedBox(height: 10),
                    TextSelectionTheme(
                      data: TextSelectionThemeData(
                        cursorColor: OmColors.accent,
                        selectionColor: OmColors.selection,
                      ),
                      child: TextField(
                        key: _titleKey,
                        controller: _text,
                        autofocus: true,
                        maxLines: null,
                        keyboardType: TextInputType.text,
                        // Pack 263: "next" with no field after it acts as
                        // Create while the title is not blank.
                        textInputAction: TextInputAction.next,
                        onEditingComplete: () {},
                        onSubmitted: (_) => unawaited(_create()),
                        style: OmType.serif(
                          size: 32,
                          height: 1.19,
                          letterSpacing: -0.4,
                        ),
                        cursorColor: OmColors.accent,
                        cursorWidth: 2,
                        cursorHeight: 30,
                        decoration: const InputDecoration.collapsed(
                          hintText: null,
                        ),
                      ),
                    ),
                    const SizedBox(height: 10),
                    Container(
                      height: 1,
                      color: const Color(0xFFFFFCF0).withAlpha(36),
                    ),
                    const SizedBox(height: 14),
                    Text(
                      'Start writing after you name it.',
                      style: OmType.sans(
                        size: 17,
                        height: 1.53,
                        color: OmColors.fg2,
                      ),
                    ),
                  ],
                ),
              ),
            ),
            SizedBox(height: MediaQuery.viewInsetsOf(context).bottom),
          ],
        ),
      ),
    );
  }
}

/// A text button of New note's nav bar: Inter Tight 17, "Cancel" 400
/// `accent`, "Create" 600 `accent` ([bold]), `fg2` while disabled (null
/// [onTap]); at least 44x44, padded h10. A label wider than the bar allows
/// (200% text) scales down to fit.
class _NavButton extends StatelessWidget {
  const _NavButton({
    required this.label,
    required this.onTap,
    this.bold = false,
    this.hint,
  });

  final String label;
  final VoidCallback? onTap;
  final bool bold;

  /// The VoiceOver hint while disabled; null: none.
  final String? hint;

  @override
  Widget build(BuildContext context) {
    final onTap = this.onTap;
    return Semantics(
      container: true,
      button: true,
      enabled: onTap == null ? false : null,
      label: label,
      hint: onTap == null ? hint : null,
      excludeSemantics: true,
      onTap: onTap,
      child: GestureDetector(
        behavior: HitTestBehavior.opaque,
        onTap: onTap,
        child: ConstrainedBox(
          constraints: BoxConstraints(
            minWidth: 44,
            minHeight: mobileNavBarHeight(context),
          ),
          child: Padding(
            padding: const EdgeInsets.symmetric(horizontal: 10),
            child: Center(
              widthFactor: 1,
              child: FittedBox(
                fit: BoxFit.scaleDown,
                child: Text(
                  label,
                  maxLines: 1,
                  style: OmType.sans(
                    size: 17,
                    height: 1.2,
                    weight: bold ? FontWeight.w600 : FontWeight.w400,
                    color: onTap == null ? OmColors.fg2 : OmColors.accent,
                  ),
                ),
              ),
            ),
          ),
        ),
      ),
    );
  }
}
