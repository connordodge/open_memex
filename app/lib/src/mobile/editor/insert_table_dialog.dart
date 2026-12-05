// WI #333 (Spec #327 R24, R26, TD7; pack 333 M4-M6): the mobile "Insert
// table" dialog the accessory bar's Table button opens. It renders #328's
// `InsertTableForm` and applies #328's `planTableInsert` to the editor
// field. WI #333 skeleton: Keys and the entry point only.
import 'package:material_ui/material_ui.dart';

/// The dialog's robot Keys (TD7). [mobileInsertTableDialogKey] holds the
/// whole alert; [mobileInsertTableColumnsKey], [mobileInsertTableRowsKey]
/// and [mobileInsertTableHeadersKey] each hold one EditableText; each
/// stepper Key sits on its >= 44x44 target (one VoiceOver button); the
/// error, caption and no-preview Keys each hold that line's text.
const mobileInsertTableDialogKey = Key('mobile-insert-table-dialog');
const mobileInsertTableColumnsKey = Key('mobile-insert-table-columns');
const mobileInsertTableColumnsMinusKey = Key(
  'mobile-insert-table-columns-minus',
);
const mobileInsertTableColumnsPlusKey = Key('mobile-insert-table-columns-plus');
const mobileInsertTableRowsKey = Key('mobile-insert-table-rows');
const mobileInsertTableRowsMinusKey = Key('mobile-insert-table-rows-minus');
const mobileInsertTableRowsPlusKey = Key('mobile-insert-table-rows-plus');
const mobileInsertTableHeadersKey = Key('mobile-insert-table-headers');
const mobileInsertTablePreviewKey = Key('mobile-insert-table-preview');
const mobileInsertTableCaptionKey = Key('mobile-insert-table-caption');
const mobileInsertTableColumnsErrorKey = Key(
  'mobile-insert-table-columns-error',
);
const mobileInsertTableRowsErrorKey = Key('mobile-insert-table-rows-error');
const mobileInsertTableNoPreviewKey = Key('mobile-insert-table-no-preview');
const mobileInsertTableCancelKey = Key('mobile-insert-table-cancel');
const mobileInsertTableInsertKey = Key('mobile-insert-table-insert');

/// Inserts a table into [controller], the note field's controller, through
/// the "Insert table" dialog shown over [context] (Spec #327 R24, R26).
/// WI #333 skeleton: not implemented yet.
Future<void> addTable(BuildContext context, TextEditingController controller) =>
    Future.value();
