// WI #301 (Spec #299 Req 13, D12-D14): the read view's link handlers, shared
// with the live-preview editor (#307). It holds no save logic.
import 'dart:async';

import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../state/mobile/mobile_selection.dart';
import '../../state/note_title_lookup.dart';
import '../../state/url_opener.dart';
import '../lists/tags_list.dart';
import '../read/read_blocks.dart' show isOpenableUrl;
import '../read/unresolved_link_alert.dart';

/// What the unresolved-title prompt's Create does: [enabled] false shows
/// "Create" disabled with [disabledHint]; Create calls [onCreate] (null:
/// it only closes the prompt).
typedef MobileLinkCreate = ({
  bool enabled,
  String? disabledHint,
  void Function(String title)? onCreate,
});

/// Follows a link tapped in a note: a title, a URL or a tag.
///
/// A title opens its note through `MobileSelection`, or asks to create it
/// when no note has that title; http, https and mailto URLs open through
/// `urlOpenerProvider`; a tag shows the Tags root's notes of that tag.
class MobileLinkActions {
  MobileLinkActions(this.host, {required this.lookup, required this.create});

  /// The state of the widget that follows the links: its `ref`, `context`
  /// and `mounted` are used when a link is followed.
  final ConsumerState<ConsumerStatefulWidget> host;

  /// The titles lookup, read at each tap.
  final NoteTitleLookup Function() lookup;

  /// The create arguments, read at each tap.
  final MobileLinkCreate Function() create;

  /// True while the unresolved-title prompt is up.
  bool _prompting = false;

  MobileSelection get _selection =>
      host.ref.read(mobileSelectionProvider.notifier);

  /// Opens the note titled [title], or prompts to create it when no note
  /// has that title. While the titles are not known (not loaded, or at
  /// their cap) nothing happens.
  void openTitle(String title) {
    final known = lookup();
    final id = known.ids?[title];
    if (id != null) {
      unawaited(_selection.open(id));
    } else if (!known.resolves(title)) {
      unawaited(_promptCreate(title));
    }
  }

  Future<void> _promptCreate(String title) async {
    if (_prompting) return;
    _prompting = true;
    final args = create();
    final confirmed = await showUnresolvedLinkAlert(
      host.context,
      title: title,
      createEnabled: args.enabled,
      disabledHint: args.disabledHint,
    );
    _prompting = false;
    if (confirmed && host.mounted) create().onCreate?.call(title);
  }

  /// Opens [url] exactly as written through `urlOpenerProvider` when its
  /// scheme is http, https or mailto; any other scheme does nothing, with no
  /// error UI.
  void openUrl(String url) {
    if (!isOpenableUrl(url)) return;
    unawaited(host.ref.read(urlOpenerProvider).open(url));
  }

  /// Shows the Tags root's tag notes screen of [tag], whatever the Tags
  /// stack held.
  void openTag(String tag) {
    host.ref.read(mobileSelectedTagProvider.notifier).state = tag;
    unawaited(_selection.showTabRoot(MobileTab.tags));
  }
}
