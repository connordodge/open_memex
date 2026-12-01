// WI #260 (B3, Spec #248 Req 31-37): the read view of a note.
import 'dart:async';
import 'dart:math' show min;

import 'package:flutter/gestures.dart';
import 'package:flutter/rendering.dart' show RenderAbstractViewport;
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
import '../../state/url_opener.dart';
import '../../state/vault_access_state.dart';
import '../../state/vault_state.dart';
import '../../theme/colors.dart';
import '../../theme/typography.dart';
import '../../vault_access/vault_scoped.dart';
import '../lists/tags_list.dart';
import '../note/note_screen.dart';
import '../shell/mobile_chrome.dart';
import 'read_blocks.dart';
import 'read_footer.dart';
import 'read_image.dart';
import 'unresolved_link_alert.dart';

/// The read view's root Key (pack 260 "Keys").
const _readViewKey = Key('mobile-read-view');

/// The Key of the part of the read view a tap on enters Edit.
const _readBodyKey = Key('mobile-read-body');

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
/// task's checkbox row toggles it through the editor controller's save
/// path (`onContentChanged`, then `flushPendingSave`). A tap on any other
/// part of the body enters Edit (Req 33a, 37).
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

  /// True while the unresolved Wikilink prompt is up.
  bool _prompting = false;

  List<NoteTitle>? _titlesFor;
  NoteTitleLookup _lookup = NoteTitleLookup.unloaded;

  /// The Newsreader title above the body.
  final _titleKey = GlobalKey(debugLabel: 'mobile-read-title');

  /// The title of the last build.
  String _title = '';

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

  /// Opens the note titled [title], or prompts to create it when no note
  /// has that title. While the titles are not known (not loaded, or at
  /// their cap) nothing happens.
  void _openTitle(String title) {
    final id = _lookup.ids?[title];
    if (id != null) {
      unawaited(_selection.open(id));
    } else if (!_lookup.resolves(title)) {
      unawaited(_promptCreate(title));
    }
  }

  Future<void> _promptCreate(String title) async {
    if (_prompting) return;
    _prompting = true;
    final create = await showUnresolvedLinkAlert(
      context,
      title: title,
      createEnabled: widget.createEnabled,
      disabledHint: widget.createDisabledHint,
    );
    _prompting = false;
    if (create && mounted) widget.onCreateFromUnresolved?.call(title);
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

  /// Opens [url] exactly as written through `urlOpenerProvider` when its
  /// scheme is http, https or mailto (lead ruling Q4); any other scheme does
  /// nothing, with no error UI. The tap is still the link's, so it never
  /// enters Edit.
  void _openUrl(String url) {
    if (!isOpenableUrl(url)) return;
    unawaited(ref.read(urlOpenerProvider).open(url));
  }

  /// Shows the Tags root's tag notes screen of [tag] (WI #259), whatever
  /// the Tags stack held.
  void _openTag(String tag) {
    ref.read(mobileSelectedTagProvider.notifier).state = tag;
    unawaited(_selection.showTabRoot(MobileTab.tags));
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
    final large = mobileLargeText(context);
    final wide = MediaQuery.sizeOf(context).width >= mobileTwoColumnMinWidth;
    // Sizes are the 100% boards'; the system text scale scales them. The
    // 200% layouts (A7.2) set the board's 200% sizes over a 2x scale:
    // title 52/1.12, meta 24/1.33, h2 40/1.2, body 34/1.35.
    final style = OmType.sans(
      size: 17,
      height: large
          ? 1.35
          : wide
          ? 1.59
          : 1.53,
    );

    final children = <Widget>[
      Text(_meta(note, shown, large: large), style: _metaStyle(large)),
      const SizedBox(height: 2),
      Text(
        shown.title,
        key: _titleKey,
        style: large
            ? OmType.serif(size: 26, height: 1.12, letterSpacing: -0.3)
            : wide
            ? OmType.serif(size: 40, height: 1.15, letterSpacing: -0.5)
            : OmType.serif(size: 32, height: 1.19, letterSpacing: -0.4),
      ),
      const SizedBox(height: 14),
    ];
    ReadBlock? previous;
    for (final block in blocks) {
      final gap = _gapBefore(previous, block);
      if (gap > 0) children.add(SizedBox(height: gap));
      children.add(_block(block, style, large: large));
      previous = block;
    }

    return KeyedSubtree(
      key: _readViewKey,
      child: NotificationListener<ScrollNotification>(
        onNotification: _onScroll,
        child: SingleChildScrollView(
          padding: const EdgeInsets.fromLTRB(20, 4, 20, 32),
          child: DefaultTextStyle.merge(
            style: style,
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                Semantics(
                  container: true,
                  explicitChildNodes: true,
                  onTap: _edit,
                  hint: 'Edit',
                  child: GestureDetector(
                    key: _readBodyKey,
                    behavior: HitTestBehavior.opaque,
                    excludeFromSemantics: true,
                    onTap: _edit,
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.stretch,
                      children: children,
                    ),
                  ),
                ),
                ReadFooterSection(
                  footer: readFooterOf(body, isDaily: isDaily),
                  onTopic: _openTitle,
                  onTag: _openTag,
                ),
                ReadBacklinks(
                  noteId: widget.noteId,
                  title: shown.title,
                  onOpen: (id) => unawaited(_selection.open(id)),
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

  Widget _block(ReadBlock block, TextStyle style, {required bool large}) {
    switch (block.kind) {
      case ReadBlockKind.heading:
        return _rich(block.spans, _headingStyle(block.level, large: large));
      case ReadBlockKind.paragraph:
        return _rich(block.spans, style);
      case ReadBlockKind.bullet || ReadBlockKind.numbered:
        final marker = block.kind == ReadBlockKind.bullet
            ? '•'
            : '${block.number}.';
        return Padding(
          padding: EdgeInsets.only(left: _indent(block)),
          child: Row(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              ConstrainedBox(
                constraints: const BoxConstraints(minWidth: 12),
                child: Text(
                  marker,
                  textAlign: TextAlign.center,
                  style: style.copyWith(color: OmColors.fg2),
                ),
              ),
              SizedBox(width: large ? 14 : 10),
              Expanded(child: _rich(block.spans, style)),
            ],
          ),
        );
      case ReadBlockKind.task:
        return _task(block, style);
      case ReadBlockKind.quote:
        return Container(
          padding: const EdgeInsets.only(left: 12),
          decoration: BoxDecoration(
            border: Border(left: BorderSide(color: OmColors.line3, width: 3)),
          ),
          child: _rich(block.spans, style.copyWith(color: OmColors.fg1)),
        );
      case ReadBlockKind.code:
        return Container(
          padding: const EdgeInsets.all(12),
          decoration: BoxDecoration(
            color: OmColors.surface3,
            borderRadius: BorderRadius.circular(8),
            border: Border.all(color: OmColors.line2),
          ),
          child: Text(
            block.text,
            style: OmType.mono(size: 14, height: 1.43, color: OmColors.fg1),
          ),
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

  /// An item's left inset: 22 per two columns of indentation, at most 4
  /// levels.
  double _indent(ReadBlock block) => min(block.indent ~/ 2, 4) * 22.0;

  /// A heading's style: h2 Inter Tight 600 21/1.24 (pack 260; 40/1.2 in
  /// the 200% layouts), h1 larger, h3 and below smaller.
  TextStyle _headingStyle(int level, {required bool large}) {
    final size = switch (level) {
      1 => 25.0,
      2 => large ? 20.0 : 21.0,
      3 => 19.0,
      _ => 17.0,
    };
    return OmType.sans(
      size: size,
      height: large ? 1.2 : 1.24,
      weight: FontWeight.w600,
    );
  }

  /// A task row (pack 260): the whole row, at least 44 high, toggles the
  /// task; a 22 px circle (checked: `accentSoft` with a check) and the
  /// text (`fg2` when checked). One VoiceOver checkbox labelled by its
  /// text.
  Widget _task(ReadBlock block, TextStyle style) {
    final row = block.sourceRow!;
    void toggle() => _toggleTask(row);
    return Padding(
      padding: EdgeInsets.only(left: _indent(block)),
      child: Semantics(
        container: true,
        checked: block.done,
        label: block.spans.map((s) => s.text).join(),
        excludeSemantics: true,
        onTap: toggle,
        child: GestureDetector(
          key: Key('mobile-task-$row'),
          behavior: HitTestBehavior.opaque,
          onTap: toggle,
          child: ConstrainedBox(
            constraints: const BoxConstraints(minHeight: 44),
            child: Row(
              children: [
                _Checkbox(done: block.done),
                const SizedBox(width: 12),
                Expanded(
                  child: _rich(
                    block.spans,
                    style.copyWith(
                      color: block.done ? OmColors.fg2 : OmColors.fg0,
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

  /// [spans] as one RichText in [style]: links tappable (TextSpan
  /// recognizers, so each is a VoiceOver link), code in mono.
  Widget _rich(List<ReadSpan> spans, TextStyle style) => Text.rich(
    TextSpan(children: [for (final s in spans) _span(s)]),
    style: style,
  );

  InlineSpan _span(ReadSpan span) {
    switch (span.kind) {
      case ReadSpanKind.wikilink:
        final target = span.target ?? span.text;
        final resolved = _lookup.resolves(target);
        return TextSpan(
          text: span.text,
          style: resolved
              ? const TextStyle(color: OmColors.accent)
              : const TextStyle(
                  color: OmColors.fg2,
                  decoration: TextDecoration.underline,
                  decorationColor: OmColors.fg2,
                ),
          recognizer: _tap(() => _openTitle(target)),
        );
      case ReadSpanKind.link:
        final url = span.target ?? span.text;
        return TextSpan(
          text: span.text,
          style: const TextStyle(
            color: OmColors.info,
            decoration: TextDecoration.underline,
            decorationColor: OmColors.info,
          ),
          recognizer: _tap(() => _openUrl(url)),
        );
      case ReadSpanKind.code:
        return TextSpan(
          text: span.text,
          style: OmType.mono(
            size: 15,
            color: OmColors.fg1,
          ).copyWith(backgroundColor: OmColors.surface3),
        );
      case ReadSpanKind.bold:
        return TextSpan(
          text: span.text,
          style: const TextStyle(fontWeight: FontWeight.w700),
        );
      case ReadSpanKind.italic:
        return TextSpan(
          text: span.text,
          style: const TextStyle(fontStyle: FontStyle.italic),
        );
      case ReadSpanKind.boldItalic:
        return TextSpan(
          text: span.text,
          style: const TextStyle(
            fontWeight: FontWeight.w700,
            fontStyle: FontStyle.italic,
          ),
        );
      case ReadSpanKind.strike:
        return TextSpan(
          text: span.text,
          style: const TextStyle(decoration: TextDecoration.lineThrough),
        );
      case ReadSpanKind.tag:
        return TextSpan(
          text: span.text,
          style: const TextStyle(color: OmColors.accent),
        );
      case ReadSpanKind.text:
        return TextSpan(text: span.text);
    }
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

/// A task's 22 px checkbox circle: unchecked a 1.75 `fg2` ring, checked
/// filled `accentSoft` with a 16 px `accentFg` check.
class _Checkbox extends StatelessWidget {
  const _Checkbox({required this.done});

  final bool done;

  @override
  Widget build(BuildContext context) => Container(
    width: 22,
    height: 22,
    decoration: BoxDecoration(
      shape: BoxShape.circle,
      color: done ? OmColors.accentSoft : null,
      border: done ? null : Border.all(color: OmColors.fg2, width: 1.75),
    ),
    child: done
        ? const Icon(LucideIcons.check, size: 16, color: OmColors.accentFg)
        : null,
  );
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
