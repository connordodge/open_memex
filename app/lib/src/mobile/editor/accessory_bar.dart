import 'dart:async';
import 'dart:math';

import 'package:flutter/rendering.dart' show RenderFlex;
import 'package:flutter/scheduler.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:lucide_icons_flutter/lucide_icons.dart';
import 'package:material_ui/material_ui.dart';

import '../../db.dart' show NoteTitle;
import '../../db/tags_reads.dart' show TagRow;
import '../../editor/editor_rows.dart';
import '../../editor/wikilink_suggestions.dart' show wikilinkQueryAt;
import '../../state/note_state.dart';
import '../../state/tags_state.dart';
import '../../theme/colors.dart';
import '../../theme/typography.dart';
import 'accessory_edits.dart';
import 'insert_table_dialog.dart';
import 'link_suggestions.dart';
import 'table_action_sheet.dart';
import 'tag_suggestions.dart';
import 'web_link_dialog.dart';

/// The keyboard accessory bar (A1.1, pack 262; Spec #296 Req 8-10; Spec
/// #327 R21): `[[`, Web link, `#`, checklist, bullet, indent, outdent, add
/// photo and Table, editing the editor field through [controller]. Web
/// link opens the "Add web link" dialog ([addWebLink]); Add photo calls
/// [onAddPhoto]; Table (VoiceOver "Insert table") opens the "Insert table"
/// dialog ([addTable]), and while the caret is on a table line it shows
/// the pressed fill, reads "Table actions" (selected) and opens the Table
/// action sheet ([openTableActions]). Buttons are 39 wide at text scale
/// 1.0 or less and 44 wide above it, always 44 tall; the keyboard row
/// scrolls them under "Done" when they do not fit.
///
/// While the field's caret sits in an unclosed `[[`, the "LINK TO NOTE"
/// panel floats 10 above the bar; in a `#tag` outside fenced code, the "TAG"
/// panel. Neither shows when nothing matches. Every edit sets
/// [controller]'s value, so the editor sees it as typing.
class AccessoryBar extends ConsumerStatefulWidget {
  const AccessoryBar({
    super.key,
    required this.controller,
    required this.onAddPhoto,
  });

  final TextEditingController controller;
  final VoidCallback onAddPhoto;

  @override
  ConsumerState<AccessoryBar> createState() => _AccessoryBarState();
}

class _AccessoryBarState extends ConsumerState<AccessoryBar> {
  final _portal = OverlayPortalController();

  /// The field value a tag choice left: no tag panel while the field holds
  /// it (`#name` with the caret after it is still a tag query).
  TextEditingValue? _tagChosen;

  /// Whether add photo already ran this frame.
  var _photoThisFrame = false;

  /// Whether the "Add web link" dialog this bar opened is still up: a
  /// second tap (two landing in one frame) opens no second dialog.
  var _webLinkOpen = false;

  /// Whether the "Insert table" dialog or the Table action sheet this bar
  /// opened is still up: a second tap (two landing in one frame) opens no
  /// second one.
  var _tableOpen = false;

  /// The field value [_inTable] was last worked out for, and its result.
  TextEditingValue? _tableValue;
  var _tableAtCaret = false;

  @override
  void initState() {
    super.initState();
    widget.controller.addListener(_onField);
    _portal.show();
  }

  @override
  void didUpdateWidget(AccessoryBar oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.controller != widget.controller) {
      oldWidget.controller.removeListener(_onField);
      widget.controller.addListener(_onField);
    }
  }

  @override
  void dispose() {
    widget.controller.removeListener(_onField);
    super.dispose();
  }

  void _onField() {
    if (!mounted) return;
    final binding = SchedulerBinding.instance;
    if (binding.schedulerPhase == SchedulerPhase.persistentCallbacks) {
      binding.addPostFrameCallback((_) {
        if (mounted) setState(() {});
      });
    } else {
      setState(() {});
    }
  }

  TextEditingValue get _value => widget.controller.value;

  void _set(TextEditingValue value) => widget.controller.value = value;

  /// [inserted] in place of the field's selection (at its end when it has
  /// none), the caret after it: as typed.
  void _insert(String inserted) {
    final value = _value;
    final selection = value.selection;
    final start = selection.isValid ? selection.start : value.text.length;
    final end = selection.isValid ? selection.end : value.text.length;
    _set(
      TextEditingValue(
        text: value.text.replaceRange(start, end, inserted),
        selection: TextSelection.collapsed(offset: start + inserted.length),
      ),
    );
  }

  /// [edit] of the field's text and selection, applied when it changes
  /// anything.
  void _edit(SegmentEdit? Function(String, SegmentSelection) edit) {
    final value = _value;
    final selection = value.selection;
    if (!selection.isValid) return;
    final result = edit(
      value.text,
      SegmentSelection(
        baseOffset: selection.baseOffset,
        extentOffset: selection.extentOffset,
      ),
    );
    if (result == null) return;
    final after = result.selection;
    _set(
      TextEditingValue(
        text: result.apply(value.text),
        selection: after == null
            ? TextSelection.collapsed(offset: result.start)
            : TextSelection(
                baseOffset: after.baseOffset,
                extentOffset: after.extentOffset,
              ),
      ),
    );
  }

  /// Add photo, at most once a frame (two taps landing in one frame are
  /// one action).
  void _addPhoto() {
    if (_photoThisFrame) return;
    _photoThisFrame = true;
    final binding = SchedulerBinding.instance;
    binding.addPostFrameCallback((_) => _photoThisFrame = false);
    binding.ensureVisualUpdate();
    widget.onAddPhoto();
  }

  /// Opens the "Add web link" dialog for the field (once at a time).
  Future<void> _webLink() async {
    if (_webLinkOpen) return;
    _webLinkOpen = true;
    try {
      await addWebLink(context, widget.controller);
    } finally {
      _webLinkOpen = false;
    }
  }

  /// Whether the field's caret is on a table line (header, delimiter or
  /// body; #328's mapping), worked out once per field value.
  bool get _inTable {
    final value = _value;
    if (value != _tableValue) {
      _tableValue = value;
      _tableAtCaret = tableAtCaret(value) != null;
    }
    return _tableAtCaret;
  }

  /// The Table button (Spec #327 R21): in a table, opens the Table action
  /// sheet for the field; outside one, the "Insert table" dialog (once at
  /// a time; none on a read-only note).
  Future<void> _table() async {
    if (_tableOpen) return;
    _tableOpen = true;
    try {
      if (_inTable) {
        await openTableActions(context, widget.controller);
      } else {
        await addTable(context, widget.controller);
      }
    } finally {
      _tableOpen = false;
    }
  }

  /// The horizontal span, in the overlay, of the keyboard row the bar sits
  /// in: the nearest horizontal [RenderFlex] above the bar (B4's row of the
  /// bar and "Done", which on an iPad sits in the note column), or the whole
  /// overlay when there is none. Read in the panel's layout callback, after
  /// the row's layout.
  ({double left, double width}) _rowSpan(OverlayChildLayoutInfo info) {
    final bar = context.findRenderObject();
    for (var node = bar?.parent; node != null; node = node.parent) {
      if (node is! RenderFlex || node.direction != Axis.horizontal) continue;
      final rowToBar = Matrix4.tryInvert(bar!.getTransformTo(node));
      if (rowToBar == null) break;
      final left = MatrixUtils.transformPoint(
        info.childPaintTransform.multiplied(rowToBar),
        Offset.zero,
      ).dx;
      return (left: left, width: node.size.width);
    }
    return (left: 0, width: info.overlaySize.width);
  }

  /// The panel the field's value calls for, or null.
  Widget? _panel(List<NoteTitle> titles, List<TagRow> tags) {
    final value = _value;
    if (_tagChosen != null && _tagChosen != value) _tagChosen = null;
    final link = linkSuggestionsFor(value, titles);
    if (link != null) {
      return LinkSuggestions(
        matches: link.matches,
        query: link.query.query,
        onChoose: (note) {
          // The field as it is at the tap, not as it was at the last build.
          final now = _value;
          final query = linkSuggestionsFor(now, titles)?.query;
          if (query != null) _set(chooseLink(now, query, note));
        },
      );
    }
    final selection = value.selection;
    // An unclosed `[[` holds the caret: a `#` in it is no tag.
    if (selection.isValid &&
        wikilinkQueryAt(value.text, selection.baseOffset) != null) {
      return null;
    }
    if (_tagChosen != null) return null;
    final tag = tagSuggestionsFor(value, tags);
    if (tag == null) return null;
    return TagSuggestions(
      matches: tag.matches,
      query: tag.query.query,
      onChoose: (row) {
        // The field as it is at the tap, not as it was at the last build.
        final now = _value;
        final query = tagSuggestionsFor(now, tags)?.query;
        if (query == null) return;
        final chosen = chooseTag(now, query, row);
        _tagChosen = chosen;
        _set(chosen);
      },
    );
  }

  @override
  Widget build(BuildContext context) {
    // 44 above text scale 1.0 (L6), else 39 (Req 10).
    final width = MediaQuery.textScalerOf(context).scale(1) > 1 ? 44.0 : 39.0;
    final inTable = _inTable;
    final panel = _panel(
      watchVaultValue(ref, noteTitlesAsyncProvider, const <NoteTitle>[]),
      watchVaultValue(ref, tagsAsyncProvider, const <TagRow>[]),
    );
    return OverlayPortal.overlayChildLayoutBuilder(
      controller: _portal,
      overlayLocation: OverlayChildLocation.rootOverlay,
      overlayChildBuilder: (overlayContext, info) {
        if (panel == null) return const SizedBox.shrink();
        final barTop = MatrixUtils.transformPoint(
          info.childPaintTransform,
          Offset.zero,
        ).dy;
        final above = barTop - 10;
        final room = above - MediaQuery.paddingOf(overlayContext).top;
        final row = _rowSpan(info);
        return Positioned(
          left: row.left + 12,
          width: max(0, min(366, row.width - 24)),
          bottom: info.overlaySize.height - above,
          child: ConstrainedBox(
            constraints: BoxConstraints(maxHeight: max(0, room)),
            child: TextFieldTapRegion(child: panel),
          ),
        );
      },
      child: TextFieldTapRegion(
        child: Padding(
          padding: const EdgeInsets.symmetric(horizontal: 2),
          child: Row(
            mainAxisSize: MainAxisSize.min,
            children: [
              _BarButton(
                key: const Key('mobile-accessory-link'),
                label: 'Link to note',
                glyph: '[[',
                width: width,
                onTap: () => _insert('[['),
              ),
              _BarButton(
                key: const Key('mobile-accessory-web-link'),
                label: 'Web link',
                icon: LucideIcons.link,
                width: width,
                onTap: () => unawaited(_webLink()),
              ),
              _BarButton(
                key: const Key('mobile-accessory-tag'),
                label: 'Tag',
                glyph: '#',
                width: width,
                onTap: () => _insert('#'),
              ),
              _BarButton(
                key: const Key('mobile-accessory-checklist'),
                label: 'Checklist',
                icon: LucideIcons.squareCheck,
                width: width,
                onTap: () => _edit(toggleChecklist),
              ),
              _BarButton(
                key: const Key('mobile-accessory-bullet'),
                label: 'Bullet list',
                icon: LucideIcons.list,
                width: width,
                onTap: () => _edit(toggleBullet),
              ),
              _BarButton(
                key: const Key('mobile-accessory-indent'),
                label: 'Indent',
                icon: LucideIcons.listIndentIncrease,
                width: width,
                onTap: () => _edit(indentLines),
              ),
              _BarButton(
                key: const Key('mobile-accessory-outdent'),
                label: 'Outdent',
                icon: LucideIcons.listIndentDecrease,
                width: width,
                onTap: () =>
                    _edit((text, sel) => indentLines(text, sel, outdent: true)),
              ),
              _BarButton(
                key: const Key('mobile-accessory-photo'),
                label: 'Add photo',
                icon: LucideIcons.image,
                width: width,
                onTap: _addPhoto,
              ),
              _BarButton(
                key: const Key('mobile-accessory-table'),
                label: inTable ? 'Table actions' : 'Insert table',
                icon: LucideIcons.table2,
                width: width,
                selected: inTable,
                onTap: () => unawaited(_table()),
              ),
            ],
          ),
        ),
      ),
    );
  }
}

/// One [width]x44 bar button: a VoiceOver button leaf named [label], drawing
/// [glyph] (JetBrains Mono 700 16, not scaled with text, like the icons) or
/// [icon] (22) in `fg0`, over a `surface5` r8 fill while pressed or
/// [selected] (reported selected to VoiceOver).
class _BarButton extends StatefulWidget {
  const _BarButton({
    super.key,
    required this.label,
    required this.width,
    required this.onTap,
    this.glyph,
    this.icon,
    this.selected = false,
  });

  final String label;
  final double width;
  final String? glyph;
  final IconData? icon;
  final VoidCallback onTap;
  final bool selected;

  @override
  State<_BarButton> createState() => _BarButtonState();
}

class _BarButtonState extends State<_BarButton> {
  var _pressed = false;

  void _press(bool pressed) {
    if (_pressed != pressed) setState(() => _pressed = pressed);
  }

  @override
  Widget build(BuildContext context) {
    final glyph = widget.glyph;
    return Semantics(
      container: true,
      button: true,
      selected: widget.selected ? true : null,
      label: widget.label,
      excludeSemantics: true,
      onTap: widget.onTap,
      child: GestureDetector(
        behavior: HitTestBehavior.opaque,
        onTapDown: (_) => _press(true),
        onTapUp: (_) => _press(false),
        onTapCancel: () => _press(false),
        onTap: widget.onTap,
        child: SizedBox(
          width: widget.width,
          height: 44,
          child: Center(
            child: Container(
              width: 36,
              height: 36,
              alignment: Alignment.center,
              decoration: BoxDecoration(
                color: _pressed || widget.selected ? OmColors.surface5 : null,
                borderRadius: BorderRadius.circular(8),
              ),
              child: glyph != null
                  ? Text(
                      glyph,
                      maxLines: 1,
                      softWrap: false,
                      textScaler: TextScaler.noScaling,
                      style: OmType.mono(
                        size: 16,
                        weight: FontWeight.w700,
                        height: 1.2,
                        color: OmColors.fg0,
                      ),
                    )
                  : Icon(widget.icon, size: 22, color: OmColors.fg0),
            ),
          ),
        ),
      ),
    );
  }
}
