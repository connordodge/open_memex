// WI #298 (Spec #296 Req 11-16, L2, L3): the "Add web link" dialog the
// accessory bar's Web link button opens.
import 'package:material_ui/material_ui.dart';

/// The dialog's robot Keys: the dialog (any widget holding its title, both
/// fields and both buttons; tests measure its surface as the nearest
/// Material around the title "Add web link"), the Text and URL fields (each
/// holds one EditableText) and the Cancel and Add buttons.
const mobileWebLinkDialogKey = Key('mobile-web-link-dialog');
const mobileWebLinkTextFieldKey = Key('mobile-web-link-text');
const mobileWebLinkUrlFieldKey = Key('mobile-web-link-url');
const mobileWebLinkCancelKey = Key('mobile-web-link-cancel');
const mobileWebLinkAddKey = Key('mobile-web-link-add');
