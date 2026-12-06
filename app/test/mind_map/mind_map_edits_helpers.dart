// Shared fixture building for the WI #356 edit-command tests. Bodies are
// built in Dart strings so CRLF, tabs and a missing final newline stay
// byte-exact.

import 'package:flutter_test/flutter_test.dart';
import 'package:open_memex_app/src/mind_map/mind_map_document.dart';
import 'package:open_memex_app/src/mind_map/mind_map_edits.dart';
import 'package:open_memex_app/src/mind_map/mind_map_view_state.dart';

/// The title every fixture map has.
const mapTitle = 'Lisbon trip';

MindMapDocument parseMap(String body) => MindMapDocument.parse(mapTitle, body);

/// [body] with its line endings visible, for failure reasons.
String show(String body) => body
    .replaceAll('\r', r'\r')
    .replaceAll('\n', r'\n')
    .replaceAll('\t', r'\t');

/// Applies [command] to [body]. [view] is resolved against the document
/// first unless [raw].
MindMapEdit runEdit(
  String body,
  MindMapCommand command, {
  MindMapViewState view = const MindMapViewState(),
  bool raw = false,
}) {
  final doc = parseMap(body);
  return applyMindMapCommand(doc, raw ? view : view.forDocument(doc), command);
}

/// The view state [json] resolved against [body], as JSON.
Map<String, Object?> resolvedJson(String body, MindMapViewState view) =>
    view.forDocument(parseMap(body)).toJson();

/// One table row: [body] with [command] gives [expected] and selects
/// [selection].
typedef EditCase = ({
  String name,
  String body,
  MindMapCommand command,
  String expected,
  List<int> selection,
});

/// Checks a changing edit: its body, selection, and that its view state is
/// `forDocument` of the new body (R17, D4).
void expectChanged(
  MindMapEdit edit, {
  required String expected,
  List<int>? selection,
  String? reason,
}) {
  final why = reason ?? '';
  expect(show(edit.body), show(expected), reason: why);
  expect(edit.body, expected, reason: why);
  expect(edit.changed, isTrue, reason: why);
  expect(edit.refusal, isNull, reason: why);
  if (selection != null) expect(edit.selection, selection, reason: why);
  expect(
    edit.viewState.toJson(),
    resolvedJson(edit.body, edit.viewState),
    reason: '$why: view state is forDocument of the new body',
  );
}

/// Runs every case of [cases] and checks it with [expectChanged].
void expectCases(List<EditCase> cases, {MindMapViewState? view}) {
  for (final c in cases) {
    final edit = runEdit(
      c.body,
      c.command,
      view: view ?? const MindMapViewState(),
    );
    expectChanged(
      edit,
      expected: c.expected,
      selection: c.selection,
      reason: '${c.name}: ${show(c.body)}',
    );
  }
}

/// Checks that [command] on [body] does nothing: `changed: false`, the body
/// and the view state come back unchanged, with [refusal] when given.
void expectUnchanged(
  String body,
  MindMapCommand command, {
  MindMapViewState view = const MindMapViewState(),
  MindMapRefusal? refusal,
  String? reason,
}) {
  final why = reason ?? show(body);
  final doc = parseMap(body);
  final resolved = view.forDocument(doc);
  final edit = applyMindMapCommand(doc, resolved, command);
  expect(edit.changed, isFalse, reason: why);
  expect(edit.body, body, reason: why);
  expect(edit.viewState.toJson(), resolved.toJson(), reason: why);
  if (refusal != null) expect(edit.refusal, refusal, reason: why);
}
