// WI #259 (B2, Spec #248 Req 30, 54-56; board A1.8; pack 259 "Search";
// rulings D8, Q7): the search route the nav bars' search button opens.
import 'dart:async';

import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:lucide_icons_flutter/lucide_icons.dart';
import 'package:material_ui/material_ui.dart';

import '../../db.dart' show NoteTitle;
import '../../state/command_palette_state.dart';
import '../../state/hosted_connection_state.dart';
import '../../state/hosted_identity.dart';
import '../../state/mobile/mobile_selection.dart';
import '../../state/palette_passages.dart' show passagesMinQuery;
import '../../state/vault_state.dart';
import '../../theme/colors.dart';
import '../../theme/typography.dart';
import '../lists/list_parts.dart';
import '../shell/mobile_chrome.dart';

/// Search (A1.8): the field (Key `mobile-search-field`) with "Cancel" (Key
/// `mobile-search-cancel`), then the results under the Command palette's
/// query rules (D8):
///
/// - an empty query shows nothing; any query lists TITLES
///   (`paletteTitlesSourceProvider` over `paletteNoteTitlesSource`, which
///   leaves canvases out before ranking); from
///   [passagesMinQuery] characters PASSAGES (`palettePassagesProvider`)
///   follow, debounced and run by that source. Titles show whatever
///   passages answer (unavailable included);
/// - no titles and no passages: `No results for “<query>”` (Q7), also
///   when passages are unavailable or failed;
/// - while the open vault's server is unreachable:
///   `Search needs a connection to <server>.` and no search request; when
///   it answers again
///   the query runs again.
///
/// App commands never show (the commands source is never read). Tapping a
/// title or a passage closes search and opens that note through
/// `MobileSelection.open`; nothing goes through the palette's choosers.
class MobileSearchScreen extends ConsumerStatefulWidget {
  const MobileSearchScreen({super.key});

  @override
  ConsumerState<MobileSearchScreen> createState() => _MobileSearchScreenState();
}

class _MobileSearchScreenState extends ConsumerState<MobileSearchScreen> {
  final _controller = TextEditingController();

  /// The trimmed query.
  String _query = '';

  @override
  void dispose() {
    _controller.dispose();
    super.dispose();
  }

  /// Whether the open hosted vault's server is unreachable.
  bool _offline() {
    final vault = ref.read(currentVaultProvider);
    return vault is HostedVaultRef &&
        ref.read(hostedConnectionStatusProvider(vault.serverId)) ==
            HostedConnectionStatus.unreachable;
  }

  void _onChanged(String text) {
    final query = text.trim();
    if (query == _query) return;
    setState(() => _query = query);
    if (!_offline()) {
      ref.read(palettePassagesProvider.notifier).setQuery(query);
    }
  }

  void _clear() {
    _controller.clear();
    _onChanged('');
  }

  /// Closes search, then opens [noteId].
  void _open(String noteId) {
    final selection = ref.read(mobileSelectionProvider.notifier);
    Navigator.of(context).pop();
    unawaited(selection.open(noteId));
  }

  @override
  Widget build(BuildContext context) {
    final vault = ref.watch(currentVaultProvider);
    final serverId = vault is HostedVaultRef ? vault.serverId : null;
    final status = serverId == null
        ? null
        : ref.watch(hostedConnectionStatusProvider(serverId));
    if (serverId != null) {
      ref.listen(hostedConnectionStatusProvider(serverId), (previous, next) {
        final passages = ref.read(palettePassagesProvider.notifier);
        if (next == HostedConnectionStatus.unreachable) {
          passages.close();
        } else if (previous == HostedConnectionStatus.unreachable) {
          passages.setQuery(_query);
        }
      });
    }
    final passages = ref.watch(palettePassagesProvider);
    final titles = ref.watch(paletteTitlesSourceProvider);
    final Widget body;
    if (status == HostedConnectionStatus.unreachable) {
      final server = ref.watch(hostedServerNameProvider(serverId!));
      body = MobileCentredMessage('Search needs a connection to $server.');
    } else if (_query.isEmpty) {
      body = const SizedBox.shrink();
    } else {
      // A title row's role (R76): the note titles' `role` (#365).
      final roles = {
        for (final t in watchVaultValue(
          ref,
          noteTitlesAsyncProvider,
          const <NoteTitle>[],
        ))
          t.id: t.role,
      };
      body = _Results(
        query: _query,
        titles: titles(_query),
        roles: roles,
        passages: passages,
        onOpen: _open,
      );
    }
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        ConstrainedBox(
          constraints: BoxConstraints(minHeight: mobileNavBarHeight(context)),
          child: Padding(
            padding: const EdgeInsets.fromLTRB(20, 0, 4, 0),
            child: Row(
              children: [
                Expanded(
                  child: _SearchField(
                    controller: _controller,
                    onChanged: _onChanged,
                    onClear: _clear,
                  ),
                ),
                MobileNavTextButton(
                  key: const Key('mobile-search-cancel'),
                  label: 'Cancel',
                  onTap: () => unawaited(Navigator.of(context).maybePop()),
                ),
              ],
            ),
          ),
        ),
        Expanded(child: body),
      ],
    );
  }
}

/// The search field (Key `mobile-search-field`): at least 36 high, r10,
/// `surface3`, padded h10: `search` 16 `fg2`, the input (Inter Tight
/// 17/1.2 `fg0`, `accent` caret) and, with text, the `x` 16 `fg2` clear
/// button (Key `mobile-search-clear`). The field sits centred in a band at
/// least 44 high; the clear button's target is [_clearWidth] x 44 (Req 56),
/// laid over the field's right end and reaching past its 36 high box.
class _SearchField extends StatelessWidget {
  const _SearchField({
    required this.controller,
    required this.onChanged,
    required this.onClear,
  });

  final TextEditingController controller;
  final ValueChanged<String> onChanged;
  final VoidCallback onClear;

  /// The clear target's width: it keeps the `x` glyph's centre 24 from the
  /// field's right edge, where the board draws it (pad 10, gap 8, slot 28).
  static const _clearWidth = 48.0;

  /// The field's right padding.
  static const _padding = 10.0;

  @override
  Widget build(BuildContext context) => Stack(
    children: [
      ConstrainedBox(
        constraints: const BoxConstraints(minHeight: 44),
        child: Align(
          widthFactor: 1,
          heightFactor: 1,
          child: Container(
            key: const Key('mobile-search-field'),
            constraints: const BoxConstraints(minHeight: 36),
            padding: const EdgeInsets.symmetric(horizontal: _padding),
            decoration: BoxDecoration(
              color: OmColors.surface3,
              borderRadius: BorderRadius.circular(10),
            ),
            child: Row(
              children: [
                const Icon(LucideIcons.search, size: 16, color: OmColors.fg2),
                const SizedBox(width: 8),
                Expanded(
                  child: TextField(
                    controller: controller,
                    autofocus: true,
                    onChanged: onChanged,
                    textInputAction: TextInputAction.search,
                    cursorColor: OmColors.accent,
                    cursorWidth: 2,
                    style: OmType.sans(
                      size: 17,
                      height: 1.2,
                      color: OmColors.fg0,
                    ),
                    decoration: InputDecoration.collapsed(
                      hintText: 'Search',
                      hintStyle: OmType.sans(
                        size: 17,
                        height: 1.2,
                        color: OmColors.fg2,
                      ),
                    ),
                  ),
                ),
                // Room for the clear target laid over the field's end.
                ListenableBuilder(
                  listenable: controller,
                  builder: (context, _) => SizedBox(
                    width: controller.text.isEmpty ? 0 : _clearWidth - _padding,
                  ),
                ),
              ],
            ),
          ),
        ),
      ),
      Positioned(
        top: 0,
        bottom: 0,
        right: 0,
        child: ListenableBuilder(
          listenable: controller,
          builder: (context, _) => controller.text.isEmpty
              ? const SizedBox.shrink()
              : Center(
                  child: Semantics(
                    container: true,
                    button: true,
                    label: 'Clear',
                    excludeSemantics: true,
                    onTap: onClear,
                    child: GestureDetector(
                      key: const Key('mobile-search-clear'),
                      behavior: HitTestBehavior.opaque,
                      onTap: onClear,
                      child: const SizedBox(
                        width: _clearWidth,
                        height: 44,
                        child: Icon(
                          LucideIcons.x,
                          size: 16,
                          color: OmColors.fg2,
                        ),
                      ),
                    ),
                  ),
                ),
        ),
      ),
    ],
  );
}

/// The results of [query]: TITLES, then PASSAGES (from [passagesMinQuery]
/// characters), or `No results for “<query>”` once passages are not
/// pending (searching or dimmed) and neither lists a row.
class _Results extends StatelessWidget {
  const _Results({
    required this.query,
    required this.titles,
    required this.roles,
    required this.passages,
    required this.onOpen,
  });

  final String query;
  final List<NoteItem> titles;

  /// Each listed note's `role` by id (a mind map's title row shows the map
  /// icon).
  final Map<String, String?> roles;
  final PassagesView passages;
  final ValueChanged<String> onOpen;

  @override
  Widget build(BuildContext context) {
    final rows = query.length >= passagesMinQuery
        ? passages.rows
        : const <PassageItem>[];
    if (titles.isEmpty &&
        rows.isEmpty &&
        passages is! PassagesSearching &&
        passages is! PassagesDimmed) {
      return MobileCentredMessage('No results for “$query”');
    }
    return ListView(
      padding: EdgeInsets.zero,
      children: [
        if (titles.isNotEmpty) ...[
          const _Eyebrow('TITLES', top: 12),
          for (final item in titles)
            _TitleRow(
              item: item,
              role: roles[item.noteId],
              onTap: () => onOpen(item.noteId),
            ),
        ],
        if (rows.isNotEmpty) ...[
          const _Eyebrow('PASSAGES', top: 20),
          for (final item in rows)
            _PassageRow(item: item, onTap: () => onOpen(item.hit.noteId)),
        ],
      ],
    );
  }
}

/// A section eyebrow: JetBrains Mono 500 12, letter spacing 1, `fg2`,
/// padded [top, 20, 8, 20].
class _Eyebrow extends StatelessWidget {
  const _Eyebrow(this.label, {required this.top});

  final String label;
  final double top;

  @override
  Widget build(BuildContext context) => Padding(
    padding: EdgeInsets.fromLTRB(20, top, 20, 8),
    child: Semantics(
      header: true,
      child: Text(
        label,
        style: OmType.mono(
          size: 12,
          height: 1.33,
          weight: FontWeight.w500,
          letterSpacing: 1,
          color: OmColors.fg2,
        ),
      ),
    ),
  );
}

/// A title row (Key `mobile-search-title-<noteId>`): `fileText` 22 (or
/// `calendar` for a daily note, the map icon for a mind map) and the title;
/// 52 high, no divider.
class _TitleRow extends StatelessWidget {
  const _TitleRow({
    required this.item,
    required this.role,
    required this.onTap,
  });

  final NoteItem item;

  /// The note's `role`, if known.
  final String? role;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) => MobileListRow(
    key: Key('mobile-search-title-${item.noteId}'),
    semanticsLabel: item.title,
    onTap: onTap,
    divider: false,
    child: Row(
      children: [
        Icon(
          mobileNoteIcon(role, daily: item.kind == PaletteNoteKind.daily),
          size: 22,
          color: OmColors.fg2,
        ),
        const SizedBox(width: 12),
        Expanded(
          child: Text(
            item.title,
            maxLines: 2,
            overflow: TextOverflow.ellipsis,
            style: mobileRowTitleStyle(),
          ),
        ),
      ],
    ),
  );
}

/// A passage row (Key `mobile-search-passage-<chunkId>`): the note's icon
/// (`calendar` for a daily note, the map icon for a mind map, else
/// `fileText`), its title over the snippet (Inter Tight 15/1.4 `fg1`, up to
/// 2 lines) with each matched word in `fg0` at the same weight.
class _PassageRow extends StatelessWidget {
  const _PassageRow({required this.item, required this.onTap});

  final PassageItem item;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final hit = item.hit;
    return MobileListRow(
      key: Key('mobile-search-passage-${hit.chunkId}'),
      semanticsLabel: '${hit.noteTitle}, ${hit.snippet}',
      onTap: onTap,
      padding: const EdgeInsets.symmetric(horizontal: 20, vertical: 10),
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Padding(
            padding: const EdgeInsets.only(top: 1),
            child: Icon(
              mobileNoteIcon(hit.noteRole, daily: hit.noteRole == 'daily'),
              size: 22,
              color: OmColors.fg2,
            ),
          ),
          const SizedBox(width: 12),
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(
                  hit.noteTitle,
                  maxLines: 2,
                  overflow: TextOverflow.ellipsis,
                  style: mobileRowTitleStyle(),
                ),
                Text.rich(
                  mobileSnippetSpan(hit.snippet, item.marks),
                  maxLines: 2,
                  overflow: TextOverflow.ellipsis,
                ),
              ],
            ),
          ),
        ],
      ),
    );
  }
}

/// [snippet] as a span in Inter Tight 15/1.4 `fg1`, each of [marks] its own
/// child in `fg0` at the same weight (pack ruling: not bold).
TextSpan mobileSnippetSpan(String snippet, List<TextRange> marks) {
  final spans = <TextSpan>[];
  var at = 0;
  for (final mark in marks) {
    if (mark.start < at || mark.end > snippet.length) continue;
    if (mark.start > at) {
      spans.add(TextSpan(text: snippet.substring(at, mark.start)));
    }
    spans.add(
      TextSpan(
        text: snippet.substring(mark.start, mark.end),
        style: const TextStyle(color: OmColors.fg0),
      ),
    );
    at = mark.end;
  }
  if (at < snippet.length) spans.add(TextSpan(text: snippet.substring(at)));
  return TextSpan(
    style: OmType.sans(size: 15, height: 1.4, color: OmColors.fg1),
    children: spans,
  );
}
