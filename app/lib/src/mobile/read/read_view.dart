// WI #260 (B3, Spec #248 Req 31-37): the read view of a note.
import 'dart:async';
import 'dart:math' show max;

import 'package:flutter/gestures.dart';
import 'package:flutter/rendering.dart'
    show RenderAbstractViewport, RenderParagraph;
import 'package:flutter/scheduler.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:lucide_icons_flutter/lucide_icons.dart';
import 'package:material_ui/material_ui.dart';

import '../../db.dart';
import '../../editor/excerpt_render.dart';
import '../../state/clock.dart';
import '../../state/editor_controller.dart';
import '../../state/mobile/mobile_selection.dart';
import '../../state/note_title_lookup.dart';
import '../../state/vault_access_state.dart';
import '../../state/vault_state.dart';
import '../../theme/colors.dart';
import '../../theme/typography.dart';
import '../../vault_access/vault_scoped.dart';
import '../lists/tags_list.dart' show mobileEditedAgo;
import '../markdown/link_actions.dart';
import '../markdown/markdown_styles.dart';
import '../note/note_screen.dart';
import 'read_blocks.dart';
import 'read_footer.dart';
import 'read_image.dart';

/// The read view's root Key (pack 260 "Keys").
const _readViewKey = Key('mobile-read-view');

/// The Key of the part of the read view a tap on enters Edit.
const _readBodyKey = Key('mobile-read-body');

/// The read view's space above its first line.
const double _topInset = 4;

/// The side margins of each part of the read view (pack 260).
const _sides = EdgeInsets.symmetric(horizontal: 20);

/// How far a task's 44 x 44 checkbox tap target reaches left of its 22 px
/// circle ([MarkdownCheckbox]), so the target is centred on the circle and
/// stays clear of the task text (lead ruling R5).
const double _taskOutset = (MobileMarkdownStyles.taskRowHeight - 22) / 2;

/// A task row's side margins: its tap target starts [_taskOutset] into the
/// left margin, and the row puts the circle back in its place.
const _taskSides = EdgeInsets.only(left: 20 - _taskOutset, right: 20);

/// The read view of note [noteId] (frozen constructor `ReadView(noteId:)`).
/// It renders `editorControllerProvider.contentMd` of the loaded, visible
/// note (D13). [onCreateFromUnresolved] is called with an unresolved
/// Wikilink's title when the person taps Create in its prompt (ruling Q1;
/// B6 wires it); null: Create only closes the prompt.
///
/// Above the body: the meta line (role, last update) and the title. Below
/// it: the Note footer's topics and tags, then the backlinks. Wikilinks,
/// footer topics and tags, backlinks and excerpt days open notes through
/// `MobileSelection` (D8); http, https and mailto links through
/// `urlOpenerProvider` (any other scheme does nothing, ruling Q4); a
/// task's checkbox toggles it through the editor controller's save
/// path (`onContentChanged`, then `flushPendingSave`). A tap on any other
/// part of the body enters Edit (Req 33a, 37), with the caret on the
/// tapped character (WI #309, Spec #299 Req 17).
class ReadView extends ConsumerStatefulWidget {
  const ReadView({
    super.key,
    required this.noteId,
    this.onCreateFromUnresolved,
    this.createEnabled = true,
    this.createDisabledHint,
  });

  final String noteId;
  final void Function(String title)? onCreateFromUnresolved;

  /// False: the unresolved Wikilink prompt's "Create" is disabled, showing
  /// [createDisabledHint] under "Create it?" (D22, Req 44a).
  final bool createEnabled;

  /// Why "Create" is disabled ("Needs a connection to nas"); null: none.
  final String? createDisabledHint;

  @override
  ConsumerState<ReadView> createState() => _ReadViewState();
}

class _ReadViewState extends ConsumerState<ReadView> {
  /// The link recognizers of the last build; replaced by each build.
  final List<TapGestureRecognizer> _recognizers = [];

  /// True from a task toggle to the end of its frame: a second tap in the
  /// same frame toggles nothing.
  bool _toggleBusy = false;

  List<NoteTitle>? _titlesFor;
  NoteTitleLookup _lookup = NoteTitleLookup.unloaded;

  /// The Newsreader title above the body.
  final _titleKey = GlobalKey(debugLabel: 'mobile-read-title');

  /// The title of the last build.
  String _title = '';

  /// The blocks of the last build, and by index the Keys of their widgets
  /// and of their text (a body tap maps to a caret through them, WI #309).
  List<ReadBlock> _blocks = const [];
  final List<GlobalKey> _blockKeys = [];
  final List<GlobalKey> _textKeys = [];

  /// Follows the links tapped in the body and the footer.
  late final MobileLinkActions _links = MobileLinkActions(
    this,
    lookup: () => _lookup,
    create: () => (
      enabled: widget.createEnabled,
      disabledHint: widget.createDisabledHint,
      onCreate: widget.onCreateFromUnresolved,
    ),
  );

  @override
  void initState() {
    super.initState();
    // A read view rebuilt after a pop or a tab switch starts at the top,
    // while its note screen's controller may still hold the collapsed title
    // of the scrolled view it replaces: report the real state once laid out.
    SchedulerBinding.instance.addPostFrameCallback((_) {
      if (mounted) _syncTitle();
    });
  }

  @override
  void dispose() {
    _disposeRecognizers();
    super.dispose();
  }

  void _disposeRecognizers() {
    for (final r in _recognizers) {
      r.dispose();
    }
    _recognizers.clear();
  }

  TapGestureRecognizer _tap(VoidCallback onTap) {
    final recognizer = TapGestureRecognizer()..onTap = onTap;
    _recognizers.add(recognizer);
    return recognizer;
  }

  MobileSelection get _selection => ref.read(mobileSelectionProvider.notifier);

  /// Tells the note screen whether the title has scrolled out of view, so
  /// its nav bar shows the collapsed title (pack 258, A2.2; ruling Q3).
  bool _onScroll(ScrollNotification notification) {
    if (notification.depth == 0 && notification.metrics.axis == Axis.vertical) {
      _reportTitle(notification.metrics.pixels);
    }
    return false;
  }

  /// Reports the title's state at the view's current scroll offset (the
  /// top while nothing scrolls yet).
  void _syncTitle() {
    final scrollable = _titleKey.currentContext
        ?.findAncestorStateOfType<ScrollableState>();
    _reportTitle(scrollable?.position.pixels ?? 0);
  }

  /// Reports the title as scrolled out at offset [pixels], or as in view
  /// (null) when it is, or while the view shows no title.
  void _reportTitle(double pixels) {
    final controller = MobileNoteController.maybeOf(context);
    if (controller == null) return;
    final title = _titleKey.currentContext?.findRenderObject();
    final viewport = title is RenderBox && title.hasSize
        ? RenderAbstractViewport.maybeOf(title)
        : null;
    if (title is! RenderBox || viewport == null) {
      controller.showCollapsedTitle(null);
      return;
    }
    // The scroll offset at which the title's bottom edge leaves the top.
    final out = viewport.getOffsetToReveal(title, 0).offset + title.size.height;
    controller.showCollapsedTitle(pixels >= out ? _title : null);
  }

  void _edit() => MobileNoteController.maybeOf(context)?.edit();

  /// Enters Edit with the caret where the body tap at [details] landed
  /// (WI #309, Spec #299 Req 17): on a block's text, the tapped character's
  /// offset in the markdown, with that line's top; on a block with no text
  /// position (a table, a code block, an image, an excerpt card's text) or
  /// on the blank space below a block, the end of that block's last line;
  /// above the first block, the end of the text.
  void _editAt(TapUpDetails details) {
    final controller = MobileNoteController.maybeOf(context);
    if (controller == null) return;
    final tap = details.globalPosition;
    int? index;
    RenderBox? box;
    for (var i = 0; i < _blocks.length; i++) {
      final b = _blockKeys[i].currentContext?.findRenderObject();
      if (b is! RenderBox || !b.hasSize) continue;
      if (b.localToGlobal(Offset.zero).dy > tap.dy) break;
      index = i;
      box = b;
    }
    if (index == null || box == null) {
      controller.edit();
      return;
    }
    final block = _blocks[index];
    final text = _paragraphOf(_textKeys[index]);
    final top = box.localToGlobal(Offset.zero).dy;
    final bottom = top + box.size.height;
    if (text != null && tap.dy < bottom) {
      final position = text.getPositionForOffset(text.globalToLocal(tap));
      controller.edit(
        caret: readSourceOffset(block, position.offset),
        lineTop: _lineTop(text, position),
      );
      return;
    }
    final style = MobileMarkdownStyles.of(context).body;
    final lineHeight =
        MediaQuery.textScalerOf(context).scale(style.fontSize ?? 17) *
        (style.height ?? 1);
    controller.edit(
      caret: block.sourceEnd,
      lineTop: text != null
          ? _lineTop(text, TextPosition(offset: text.text.toPlainText().length))
          : max(top, bottom - lineHeight),
    );
  }

  /// Opens the daily note of [date], looked up through the daily domain as
  /// desktop's excerpt card does (so the title cap never hides it); nothing
  /// when there is none or the read fails. A late answer is dropped once
  /// another note became visible.
  Future<void> _openDay(String date) async {
    final access = ref.read(vaultAccessProvider);
    if (access == null) return;
    final visible = ref.read(mobileSelectionProvider).visibleNoteId;
    final String? noteId;
    try {
      noteId = (await access.daily.dailyNoteForDate(date))?.noteId;
    } on Object {
      return;
    }
    if (noteId == null || !mounted) return;
    if (ref.read(mobileSelectionProvider).visibleNoteId != visible) return;
    unawaited(_selection.open(noteId));
  }

  /// Toggles the task on body line [sourceRow] of the controller's current
  /// text (unsent edits included) and saves it at once (D13, Req 33).
  void _toggleTask(int sourceRow) {
    if (_toggleBusy) return;
    final editor = ref.read(editorControllerProvider.notifier);
    if (editor.activeNoteId != widget.noteId) return;
    final next = toggleTaskAt(
      ref.read(editorControllerProvider).contentMd,
      sourceRow,
    );
    if (next == null) return;
    _toggleBusy = true;
    SchedulerBinding.instance.addPostFrameCallback((_) => _toggleBusy = false);
    editor
      ..onContentChanged(next)
      ..flushPendingSave();
  }

  @override
  Widget build(BuildContext context) {
    _disposeRecognizers();
    final shown = ref.watch(editorControllerProvider);
    final editor = ref.read(editorControllerProvider.notifier);
    final titles = currentVaultData(
      ref.watch(noteTitlesAsyncProvider),
      ref.watch(currentVaultProvider),
    )?.value;
    if (!identical(titles, _titlesFor)) {
      _titlesFor = titles;
      _lookup = titles == null
          ? NoteTitleLookup.unloaded
          : NoteTitleLookup.of(titles);
    }
    if (editor.activeNoteId != widget.noteId) {
      // Another note (or none) is loaded: never show its text here.
      return const SizedBox.expand(key: _readViewKey);
    }
    final note = _selection.lastRead(widget.noteId);
    final isDaily = note?.role == 'daily';
    final body = shown.contentMd;
    _title = shown.title;
    final blocks = buildReadBlocks(body, isDaily: isDaily);
    final styles = MobileMarkdownStyles.of(context);
    final large = styles.large;
    final wide = styles.wide;
    // Sizes are the 100% boards'; the system text scale scales them. The
    // 200% layouts (A7.2) set the board's 200% sizes over a 2x scale:
    // title 52/1.12, meta 24/1.33, h2 40/1.2, body 34/1.35.
    final style = styles.body;

    final children = <Widget>[
      Padding(
        padding: _sides,
        child: Text(_meta(note, shown, large: large), style: _metaStyle(large)),
      ),
      const SizedBox(height: 2),
      Padding(
        padding: _sides,
        child: Text(
          shown.title,
          key: _titleKey,
          style: large
              ? OmType.serif(size: 26, height: 1.12, letterSpacing: -0.3)
              : wide
              ? OmType.serif(size: 40, height: 1.15, letterSpacing: -0.5)
              : OmType.serif(size: 32, height: 1.19, letterSpacing: -0.4),
        ),
      ),
      const SizedBox(height: 14),
    ];
    _blocks = blocks;
    while (_blockKeys.length < blocks.length) {
      _blockKeys.add(GlobalKey());
      _textKeys.add(GlobalKey());
    }
    ReadBlock? previous;
    for (final (i, block) in blocks.indexed) {
      final gap = _gapBefore(previous, block);
      if (gap > 0) children.add(SizedBox(height: gap));
      children.add(
        KeyedSubtree(
          key: _blockKeys[i],
          child: Padding(
            // A task row starts its checkbox's tap target in the margin, so
            // the target is centred on the circle (lead ruling R5).
            padding: block.kind == ReadBlockKind.task ? _taskSides : _sides,
            child: _block(block, styles, _textKeys[i]),
          ),
        ),
      );
      previous = block;
    }

    final content = DefaultTextStyle.merge(
      style: style,
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Semantics(
            container: true,
            explicitChildNodes: true,
            onTap: _edit,
            hint: 'Edit',
            // The body spans the margins, so a tap beside a line maps to it.
            child: GestureDetector(
              key: _readBodyKey,
              behavior: HitTestBehavior.opaque,
              excludeFromSemantics: true,
              onTapUp: _editAt,
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: children,
              ),
            ),
          ),
          Padding(
            padding: _sides,
            child: ReadFooterSection(
              footer: readFooterOf(body, isDaily: isDaily),
              onTopic: _links.openTitle,
              onTag: _links.openTag,
            ),
          ),
          Padding(
            padding: _sides,
            child: ReadBacklinks(
              noteId: widget.noteId,
              title: shown.title,
              onOpen: (id) => unawaited(_selection.open(id)),
            ),
          ),
          const SizedBox(height: 32),
        ],
      ),
    );

    return KeyedSubtree(
      key: _readViewKey,
      child: NotificationListener<ScrollNotification>(
        onNotification: _onScroll,
        child: LayoutBuilder(
          builder: (context, viewport) => SingleChildScrollView(
            padding: const EdgeInsets.only(top: _topInset),
            child: Stack(
              fit: StackFit.passthrough,
              children: [
                // The blank space no part of the note takes (below the last
                // block, under the backlinks, the empty screen below a short
                // note): a tap there enters Edit with the caret at the end
                // of the text (WI #309, Spec #299 Req 17).
                Positioned.fill(
                  child: GestureDetector(
                    behavior: HitTestBehavior.opaque,
                    excludeFromSemantics: true,
                    onTap: _edit,
                  ),
                ),
                ConstrainedBox(
                  constraints: BoxConstraints(
                    minHeight: viewport.hasBoundedHeight
                        ? max(0, viewport.maxHeight - _topInset)
                        : 0,
                  ),
                  child: content,
                ),
              ],
            ),
          ),
        ),
      ),
    );
  }

  /// "topic note · updated 2 hours ago" (A2.1; "topic note · 2 h ago" in
  /// the 200% layouts): the note's role and how long ago it was updated;
  /// once a save of it landed here, how long ago that save landed.
  String _meta(Note? note, EditorStateValue shown, {required bool large}) {
    final role = note?.role;
    final kind = role == null || role.isEmpty ? 'note' : '$role note';
    if (note == null || note.updatedAt <= 0) return kind;
    final saved = shown.lastSavedVersion;
    final now = ref.watch(clockProvider).now();
    var updatedAt = note.updatedAt;
    if (saved != null && saved > note.version) {
      // The first build that sees a save of this note records when it
      // landed; later builds age from that time.
      final times = ref.read(_readSaveTimesProvider);
      final known = times[widget.noteId];
      if (known == null || known.version != saved) {
        times[widget.noteId] = (version: saved, at: now.millisecondsSinceEpoch);
      }
      updatedAt = times[widget.noteId]!.at;
    }
    if (large) return '$kind · ${_shortAgo(updatedAt, now)}';
    return '$kind · updated ${mobileEditedAgo(updatedAt, now)}';
  }

  TextStyle _metaStyle(bool large) => large
      ? OmType.mono(size: 12, height: 1.33, color: OmColors.fg2)
      : OmType.mono(size: 13, height: 1.38, color: OmColors.fg2);

  /// The space above [block] after [previous] (pack 260 vertical rhythm).
  double _gapBefore(ReadBlock? previous, ReadBlock block) {
    if (previous == null) return 0;
    if (block.kind == ReadBlockKind.heading) return 22;
    if (previous.kind == ReadBlockKind.heading) return 6;
    if (block.kind == ReadBlockKind.task &&
        previous.kind == ReadBlockKind.task) {
      return 0;
    }
    if (_listKinds.contains(block.kind) && _listKinds.contains(previous.kind)) {
      return 4;
    }
    return 10;
  }

  Widget _block(ReadBlock block, MobileMarkdownStyles styles, Key textKey) {
    final style = styles.body;
    switch (block.kind) {
      case ReadBlockKind.heading:
        return _rich(block.spans, styles.heading(block.level), textKey);
      case ReadBlockKind.paragraph:
        return _rich(block.spans, style, textKey);
      case ReadBlockKind.bullet || ReadBlockKind.numbered:
        final marker = block.kind == ReadBlockKind.bullet
            ? MobileMarkdownStyles.bulletGlyph
            : MobileMarkdownStyles.numberedMarker(block.number!);
        return Padding(
          padding: EdgeInsets.only(
            left: MobileMarkdownStyles.listInset(block.indent),
          ),
          child: Row(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              ConstrainedBox(
                constraints: const BoxConstraints(
                  minWidth: MobileMarkdownStyles.markerBoxWidth,
                ),
                child: Text(
                  marker,
                  textAlign: TextAlign.center,
                  style: styles.marker,
                ),
              ),
              SizedBox(width: styles.markerGap),
              Expanded(child: _rich(block.spans, style, textKey)),
            ],
          ),
        );
      case ReadBlockKind.task:
        return _task(block, styles, textKey);
      case ReadBlockKind.quote:
        return Container(
          padding: const EdgeInsets.only(left: MobileMarkdownStyles.quoteInset),
          decoration: MobileMarkdownStyles.quoteDecoration,
          child: _rich(block.spans, styles.quoteText, textKey),
        );
      case ReadBlockKind.code:
        return Container(
          padding: const EdgeInsets.all(MobileMarkdownStyles.codeBlockPadding),
          decoration: MobileMarkdownStyles.codeBlockDecoration,
          child: Text(block.text, style: styles.codeBlockText),
        );
      case ReadBlockKind.rule:
        return Divider(height: 1, thickness: 1, color: OmColors.line2);
      case ReadBlockKind.table:
        return _table(block.cells);
      case ReadBlockKind.transclusion:
        return _ExcerptCard(
          date: block.date!,
          from: block.from!,
          to: block.to,
          onOpenDay: (date) => unawaited(_openDay(date)),
        );
      case ReadBlockKind.image:
        return ReadImage(
          noteId: widget.noteId,
          path: block.path!,
          name: block.name!,
        );
      case ReadBlockKind.file:
        return ReadFileRow(path: block.path!, name: block.name!);
    }
  }

  /// A task row (pack 260), at least 44 high: a 22 px circle (checked:
  /// `accentSoft` with a check) and the text (`fg2` when checked). A 44 x
  /// 44 box centred on the circle toggles the task; a tap on the text
  /// enters Edit like any body text (lead ruling R5). One VoiceOver
  /// checkbox labelled by its text.
  Widget _task(ReadBlock block, MobileMarkdownStyles styles, Key textKey) {
    final row = block.sourceRow!;
    void toggle() => _toggleTask(row);
    const target = MobileMarkdownStyles.taskRowHeight;
    return Padding(
      padding: EdgeInsets.only(
        left: MobileMarkdownStyles.listInset(block.indent),
      ),
      child: Semantics(
        container: true,
        checked: block.done,
        label: block.spans.map((s) => s.text).join(),
        excludeSemantics: true,
        onTap: toggle,
        child: ConstrainedBox(
          constraints: const BoxConstraints(minHeight: target),
          child: Stack(
            fit: StackFit.passthrough,
            children: [
              Row(
                children: [
                  // The margin the tap target reaches into ([_taskSides]),
                  // then the checkbox's place; it is drawn in its target.
                  const SizedBox(width: _taskOutset),
                  Visibility.maintain(
                    visible: false,
                    child: MarkdownCheckbox(done: block.done),
                  ),
                  const SizedBox(width: MobileMarkdownStyles.taskGap),
                  Expanded(
                    child: _rich(
                      block.spans,
                      styles.taskText(done: block.done),
                      textKey,
                    ),
                  ),
                ],
              ),
              // The checkbox in its 44 x 44 tap target, centred on it:
              // it ends before the text starts.
              Positioned(
                left: 0,
                top: 0,
                bottom: 0,
                width: target,
                child: Center(
                  child: GestureDetector(
                    key: Key('mobile-task-$row'),
                    behavior: HitTestBehavior.opaque,
                    onTap: toggle,
                    child: SizedBox.square(
                      dimension: target,
                      child: Center(child: MarkdownCheckbox(done: block.done)),
                    ),
                  ),
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }

  /// [spans] as one RichText in [style] under [key]: links tappable
  /// (TextSpan recognizers, so each is a VoiceOver link), code in mono.
  Widget _rich(List<ReadSpan> spans, TextStyle style, Key key) => Text.rich(
    TextSpan(children: [for (final s in spans) _span(s)]),
    key: key,
    style: style,
  );

  InlineSpan _span(ReadSpan span) {
    final target = span.target ?? span.text;
    final resolved =
        span.kind == ReadSpanKind.wikilink && _lookup.resolves(target);
    return TextSpan(
      text: span.text,
      style: MobileMarkdownStyles.span(span.kind, resolved: resolved),
      recognizer: switch (span.kind) {
        ReadSpanKind.wikilink => _tap(() => _links.openTitle(target)),
        ReadSpanKind.link => _tap(() => _links.openUrl(target)),
        _ => null,
      },
    );
  }

  /// A table (A2.2): a sideways-scrolling grid, r8, ring `line2`; header
  /// cells mono 700 on `surface3`, body cells mono 400 `fg1`, columns
  /// hugging their content.
  Widget _table(List<List<String>> cells) {
    final columns = cells.first.length;
    String plain(String cell) => readSpans(cell).map((s) => s.text).join();
    TableRow row(List<String> texts, {required bool header}) => TableRow(
      decoration: header
          ? BoxDecoration(
              color: OmColors.surface3,
              border: Border(bottom: BorderSide(color: OmColors.line2)),
            )
          : null,
      children: [
        for (var c = 0; c < columns; c++)
          Padding(
            padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 9),
            child: Text(
              plain(c < texts.length ? texts[c] : ''),
              style: OmType.mono(
                size: 14,
                height: 1.43,
                weight: header ? FontWeight.w700 : FontWeight.w400,
                color: header ? OmColors.fg0 : OmColors.fg1,
              ),
            ),
          ),
      ],
    );
    return Container(
      foregroundDecoration: BoxDecoration(
        borderRadius: BorderRadius.circular(8),
        border: Border.all(color: OmColors.line2),
      ),
      child: ClipRRect(
        borderRadius: BorderRadius.circular(8),
        child: SingleChildScrollView(
          scrollDirection: Axis.horizontal,
          child: Table(
            defaultColumnWidth: const IntrinsicColumnWidth(),
            border: TableBorder(
              horizontalInside: BorderSide(color: OmColors.line1),
            ),
            children: [
              row(cells.first, header: true),
              for (final r in cells.skip(1)) row(r, header: false),
            ],
          ),
        ),
      ),
    );
  }
}

/// When this app first saw each note's latest save land, by note id, for
/// the open vault: the meta line's update time until the note is read
/// again (a fresh map per vault).
final _readSaveTimesProvider = Provider<Map<String, ({int version, int at})>>((
  ref,
) {
  ref.watch(currentVaultProvider);
  return {};
});

/// The text laid out under [key]'s widget, or null when it shows none.
RenderParagraph? _paragraphOf(GlobalKey key) {
  RenderObject? node = key.currentContext?.findRenderObject();
  while (node != null && node is! RenderParagraph) {
    RenderObject? child;
    node.visitChildren((c) => child ??= c);
    node = child;
  }
  return node is RenderParagraph && node.hasSize ? node : null;
}

/// The global y of the top of [text]'s line at [position].
double _lineTop(RenderParagraph text, TextPosition position) =>
    text.localToGlobal(text.getOffsetForCaret(position, Rect.zero)).dy;

const _listKinds = {
  ReadBlockKind.bullet,
  ReadBlockKind.numbered,
  ReadBlockKind.task,
};

/// "just now", "5 min ago", "2 h ago", "3 d ago" or "2 w ago" (the 200%
/// meta line, A7.2).
String _shortAgo(int updatedAt, DateTime now) {
  final ago = Duration(milliseconds: now.millisecondsSinceEpoch - updatedAt);
  if (ago.inMinutes < 1) return 'just now';
  if (ago.inHours < 1) return '${ago.inMinutes} min ago';
  if (ago.inDays < 1) return '${ago.inHours} h ago';
  if (ago.inDays < 7) return '${ago.inDays} d ago';
  return '${ago.inDays ~/ 7} w ago';
}

/// A transclusion's rendered text and whether its blocks are gone.
final _excerptProvider = FutureProvider.autoDispose
    .family<RenderedExcerpt?, ({String date, String from, String? to})>((
      ref,
      key,
    ) async {
      ref.watch(vaultRevisionProvider);
      final access = ref.watch(vaultAccessProvider);
      if (access == null) return null;
      return renderExcerpt(
        access.daily,
        date: key.date,
        from: key.from,
        to: key.to,
      );
    });

/// An excerpt card (pack 260): `surface3`, r10, ring `line2`; headed by
/// its source day (mono 13 `accent` and a chevron; a tap opens that day)
/// over its read-only text.
class _ExcerptCard extends ConsumerWidget {
  const _ExcerptCard({
    required this.date,
    required this.from,
    required this.to,
    required this.onOpenDay,
  });

  final String date;
  final String from;
  final String? to;
  final void Function(String date) onOpenDay;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final excerpt = ref.watch(
      _excerptProvider((date: date, from: from, to: to)),
    );
    final rendered = excerpt.valueOrNull;
    final text = switch (excerpt) {
      AsyncError() => "Couldn't load this excerpt",
      _ => rendered?.text ?? '',
    };
    final dim = excerpt.hasError || (rendered?.removed ?? false);
    void open() => onOpenDay(date);
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 12),
      decoration: BoxDecoration(
        color: OmColors.surface3,
        borderRadius: BorderRadius.circular(10),
        border: Border.all(color: OmColors.line2),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Semantics(
            container: true,
            link: true,
            label: date,
            excludeSemantics: true,
            onTap: open,
            child: GestureDetector(
              behavior: HitTestBehavior.opaque,
              onTap: open,
              child: ConstrainedBox(
                constraints: const BoxConstraints(minHeight: 26),
                child: Row(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    Flexible(
                      child: Text(
                        date,
                        style: OmType.mono(
                          size: 13,
                          height: 2,
                          color: OmColors.accent,
                        ),
                      ),
                    ),
                    const Icon(
                      LucideIcons.chevronRight,
                      size: 16,
                      color: OmColors.accent,
                    ),
                  ],
                ),
              ),
            ),
          ),
          const SizedBox(height: 4),
          if (text.isNotEmpty)
            Text(
              text,
              style: OmType.sans(
                size: 17,
                height: 1.53,
                color: dim ? OmColors.fg2 : OmColors.fg0,
              ),
            ),
        ],
      ),
    );
  }
}
