// WI #298 (Spec #296 Req 11-16, L2, L3): the "Add web link" dialog the
// accessory bar's Web link button opens.
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:material_ui/material_ui.dart';

import '../../editor/editor_rows.dart';
import '../../state/editor_controller.dart';
import '../../state/tabs_state.dart' show VirtualTodayTab;
import '../../theme/colors.dart';
import '../../theme/typography.dart';
import '../note/note_actions.dart' show MobileAlert, MobileAlertAction;
import 'mobile_editor.dart' show mobileEditorReadOnlyProvider;
import 'web_link_edits.dart';

/// The dialog's robot Keys: the dialog (any widget holding its title, both
/// fields and both buttons; tests measure its surface as the nearest
/// Material around the title "Add web link"), the Text and URL fields (each
/// holds one EditableText) and the Cancel and Add buttons.
const mobileWebLinkDialogKey = Key('mobile-web-link-dialog');
const mobileWebLinkTextFieldKey = Key('mobile-web-link-text');
const mobileWebLinkUrlFieldKey = Key('mobile-web-link-url');
const mobileWebLinkCancelKey = Key('mobile-web-link-cancel');
const mobileWebLinkAddKey = Key('mobile-web-link-add');

/// The alert scrim (common.md: black alpha 140).
const _scrim = Color(0x8C000000);

/// What the dialog's Text and URL held on Add, as typed.
typedef WebLinkInput = ({String text, String url});

/// Adds a web link to [controller], the note field's controller, through
/// the "Add web link" dialog shown over [context] (Spec #296 Req 11-17).
///
/// Everything Add needs is captured now: [controller], its value, the
/// provider container and the open note, so Add still applies after
/// [context] leaves the tree. On Add the link replaces the selection
/// captured now, or the field's current selection when its text changed
/// while the dialog was open (a refill). Add changes nothing when the note
/// became read-only or is no longer the open note. The focus the tap found
/// is given back when the dialog closes, unless Add changed nothing for
/// either of those reasons. Nothing reads the clipboard.
Future<void> addWebLink(
  BuildContext context,
  TextEditingController controller,
) async {
  final container = ProviderScope.containerOf(context, listen: false);
  final editor = container.read(editorControllerProvider.notifier);
  final noteId = editor.activeNoteId;
  final focus = FocusManager.instance.primaryFocus;
  final captured = controller.value;
  final selection = _segmentSelection(captured);
  final input = await showGeneralDialog<WebLinkInput>(
    context: context,
    barrierDismissible: true,
    barrierLabel: 'Cancel',
    barrierColor: _scrim,
    transitionDuration: const Duration(milliseconds: 150),
    pageBuilder: (context, _, _) =>
        WebLinkDialog(prefill: webLinkPrefill(captured.text, selection)),
    transitionBuilder: (_, animation, _, child) =>
        FadeTransition(opacity: animation, child: child),
  );
  if (input != null) {
    final open = noteId == null ? null : stillOpenNoteId(container, noteId);
    if (open == null || container.read(mobileEditorReadOnlyProvider(open))) {
      return;
    }
    final now = controller.value;
    final at = now.text == captured.text ? selection : _segmentSelection(now);
    final edit = insertWebLink(
      now.text,
      at,
      linkText: input.text,
      url: input.url,
    );
    controller.value = TextEditingValue(
      text: edit.apply(now.text),
      selection: TextSelection.collapsed(
        offset: edit.selection?.extentOffset ?? edit.start,
      ),
    );
  }
  if (focus != null && focus.context?.mounted == true && !focus.hasFocus) {
    focus.requestFocus();
  }
}

/// [value]'s selection, a caret at the end when it has none.
SegmentSelection _segmentSelection(TextEditingValue value) {
  final selection = value.selection;
  if (!selection.isValid) return SegmentSelection.collapsed(value.text.length);
  return SegmentSelection(
    baseOffset: selection.baseOffset,
    extentOffset: selection.extentOffset,
  );
}

/// The id note [noteId] is open under now, or null when it is no longer
/// the open note: [noteId] while the editor holds it, or the Daily note a
/// virtual Today [noteId] became meanwhile (the same note going on, as the
/// editor treats it). The Insert table dialog applies the same rule.
String? stillOpenNoteId(ProviderContainer container, String noteId) {
  final active = container.read(editorControllerProvider.notifier).activeNoteId;
  if (active == noteId) return noteId;
  final date = VirtualTodayTab.dateOf(noteId);
  final resolved =
      date != null &&
      active != null &&
      VirtualTodayTab.dateOf(active) == null &&
      container.read(editorControllerProvider).title == date;
  return resolved ? active : null;
}

/// The "Add web link" alert (common.md iOS alert; no board): Text and URL
/// fields starting with [prefill], the [WebLinkPrefill.focus] field
/// focused, then Cancel and Add. Add, enabled while the trimmed URL is not
/// blank, closes it once with a [WebLinkInput]; Cancel closes it with null.
/// Return in Text moves the focus to URL; Return in URL is Add when Add is
/// enabled.
class WebLinkDialog extends StatefulWidget {
  const WebLinkDialog({super.key, required this.prefill});

  final WebLinkPrefill prefill;

  @override
  State<WebLinkDialog> createState() => _WebLinkDialogState();
}

class _WebLinkDialogState extends State<WebLinkDialog> {
  late final _text = TextEditingController(text: widget.prefill.text);
  late final _url = TextEditingController(text: widget.prefill.url);
  final _urlFocus = FocusNode(debugLabel: 'web-link-url');

  /// Set by the first Add or Cancel: the dialog closes once.
  var _closed = false;

  @override
  void initState() {
    super.initState();
    _url.addListener(_changed);
  }

  @override
  void dispose() {
    _text.dispose();
    _url.dispose();
    _urlFocus.dispose();
    super.dispose();
  }

  void _changed() => setState(() {});

  bool get _canAdd => _url.text.trim().isNotEmpty;

  void _close(WebLinkInput? input) {
    if (_closed) return;
    _closed = true;
    Navigator.of(context).pop(input);
  }

  void _add() {
    if (_canAdd) _close((text: _text.text, url: _url.text));
  }

  @override
  Widget build(BuildContext context) {
    final focusUrl = widget.prefill.focus == WebLinkField.url;
    return KeyedSubtree(
      key: mobileWebLinkDialogKey,
      child: MobileAlert(
        title: 'Add web link',
        body: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            _WebLinkField(
              label: 'Text',
              fieldKey: mobileWebLinkTextFieldKey,
              controller: _text,
              autofocus: !focusUrl,
              textInputAction: TextInputAction.next,
              onSubmitted: (_) => _urlFocus.requestFocus(),
              style: OmType.sans(size: 16, height: 1.2, color: OmColors.fg0),
            ),
            const SizedBox(height: 12),
            _WebLinkField(
              label: 'URL',
              fieldKey: mobileWebLinkUrlFieldKey,
              controller: _url,
              focusNode: _urlFocus,
              autofocus: focusUrl,
              url: true,
              textInputAction: TextInputAction.done,
              onSubmitted: (_) => _add(),
              style: OmType.mono(size: 16, height: 1.2, color: OmColors.fg0),
            ),
          ],
        ),
        actions: [
          MobileAlertAction(
            key: mobileWebLinkCancelKey,
            label: 'Cancel',
            onTap: () => _close(null),
          ),
          MobileAlertAction(
            key: mobileWebLinkAddKey,
            label: 'Add',
            bold: true,
            onTap: _canAdd ? _add : null,
          ),
        ],
      ),
    );
  }
}

/// A labelled dialog field (common.md Field): the label (15/1.2 `fg1`)
/// above a 50 high `surface3` r10 box with an alpha 31 ring. Its own
/// semantics node reads [label]. A [url] field takes the URL keyboard with
/// autocorrect, suggestions and smart punctuation off. Return runs
/// [onSubmitted] and keeps the focus where it is.
class _WebLinkField extends StatelessWidget {
  const _WebLinkField({
    required this.label,
    required this.fieldKey,
    required this.controller,
    required this.autofocus,
    required this.textInputAction,
    required this.onSubmitted,
    required this.style,
    this.focusNode,
    this.url = false,
  });

  final String label;
  final Key fieldKey;
  final TextEditingController controller;
  final FocusNode? focusNode;
  final bool autofocus;
  final bool url;
  final TextInputAction textInputAction;
  final ValueChanged<String> onSubmitted;
  final TextStyle style;

  @override
  Widget build(BuildContext context) => Column(
    crossAxisAlignment: CrossAxisAlignment.stretch,
    children: [
      ExcludeSemantics(
        child: Text(
          label,
          style: OmType.sans(size: 15, height: 1.2, color: OmColors.fg1),
        ),
      ),
      const SizedBox(height: 8),
      Container(
        constraints: const BoxConstraints(minHeight: 50),
        padding: const EdgeInsets.symmetric(horizontal: 14),
        decoration: BoxDecoration(
          color: OmColors.surface3,
          borderRadius: BorderRadius.circular(10),
          border: Border.all(color: const Color(0xFFFFFCF0).withAlpha(31)),
        ),
        alignment: Alignment.centerLeft,
        child: Semantics(
          label: label,
          child: TextSelectionTheme(
            data: TextSelectionThemeData(
              cursorColor: OmColors.accent,
              selectionColor: OmColors.selection,
            ),
            child: TextField(
              key: fieldKey,
              controller: controller,
              focusNode: focusNode,
              autofocus: autofocus,
              maxLines: 1,
              keyboardType: url ? TextInputType.url : TextInputType.text,
              autocorrect: !url,
              enableSuggestions: !url,
              smartDashesType: url ? SmartDashesType.disabled : null,
              smartQuotesType: url ? SmartQuotesType.disabled : null,
              textInputAction: textInputAction,
              onSubmitted: onSubmitted,
              onEditingComplete: () {},
              cursorColor: OmColors.accent,
              style: style,
              decoration: const InputDecoration(
                isCollapsed: true,
                border: InputBorder.none,
                enabledBorder: InputBorder.none,
                focusedBorder: InputBorder.none,
                filled: false,
                contentPadding: EdgeInsets.symmetric(vertical: 14),
              ),
            ),
          ),
        ),
      ),
    ],
  );
}
