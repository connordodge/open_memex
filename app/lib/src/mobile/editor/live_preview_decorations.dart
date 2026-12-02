// WI #305 (Spec #299 Reqs 6, 11, 12, 20; rulings D11, D16): the decoration
// layer of the live-preview editor, stacked over the field: list glyphs,
// task checkboxes and quote bars drawn at the geometry of their hidden
// markers, for the lines in view plus one screen above and below. #306 adds
// block painters to the same host.
//
// Skeleton (red mode): the layer's Key only.
import 'package:material_ui/material_ui.dart';

/// The Key of the decoration layer over the editor field (D11).
const mobileEditorDecorationsKey = Key('mobile-editor-decorations');
