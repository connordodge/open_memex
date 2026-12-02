// WI #301 (Spec #299 Req 13, D12-D14): the read view's link handlers, shared
// with the live-preview editor (#307). It holds no save logic.
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../state/note_title_lookup.dart';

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
/// SKELETON (red mode): every method does nothing.
class MobileLinkActions {
  MobileLinkActions(this.host, {required this.lookup, required this.create});

  /// The state of the widget that follows the links: its `ref`, `context`
  /// and `mounted` are used when a link is followed.
  final ConsumerState<ConsumerStatefulWidget> host;

  /// The titles lookup, read at each tap.
  final NoteTitleLookup Function() lookup;

  /// The create arguments, read at each tap.
  final MobileLinkCreate Function() create;

  /// Opens the note titled [title], or prompts to create it.
  void openTitle(String title) {}

  /// Opens [url] when its scheme is http, https or mailto.
  void openUrl(String url) {}

  /// Shows the Tags root's notes of [tag].
  void openTag(String tag) {}
}
