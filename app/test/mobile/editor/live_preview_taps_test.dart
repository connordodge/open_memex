// WI #307 (Spec #299 Req 13; rulings D4, D5, D11, D14, D17; ledger L5, L14,
// L15): taps on links in the live-preview editor.
//
// A single tap (not a long press, not a drag) on a followable token that is
// not revealed follows it: the editor first does what Done does (the save
// sent at once, the keyboard down, Edit back to its read view, Today staying
// in its editor), then the shared link action opens the note, the URL, the
// tag or the unresolved-title prompt. A tap that follows never moves the
// caret, focuses the field or raises the keyboard, and works while the field
// is read-only. Taps on revealed tokens and on tokens with nothing to follow
// place the caret like plain text. Presses owned by a widget stacked over
// the field (#305's checkbox target, #306's image block) are not taps of the
// field.
//
// Every test pumps through `mobile_live_preview_rig.dart` (D11) on iOS.
// Each "follows nothing" test ends with a control tap that does follow, so a
// tap that missed its token can't pass as "nothing followed".
//
// Invented note text only.
import 'package:flutter/gestures.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:open_memex_app/src/mobile/editor/live_preview_controller.dart';
import 'package:open_memex_app/src/mobile/editor/mobile_editor.dart'
    show mobileEditorReadOnlyProvider;
import 'package:open_memex_app/src/mobile/lists/tags_list.dart'
    show mobileSelectedTagProvider;
import 'package:open_memex_app/src/mobile/read/read_image.dart'
    show mobileReadImageRetryKey;
import 'package:open_memex_app/src/mobile/read/unresolved_link_alert.dart';
import 'package:open_memex_app/src/state/mobile/mobile_selection.dart';
import 'package:open_memex_app/src/state/mobile/note_actions_state.dart';
import 'package:open_memex_app/src/state/url_opener.dart';
import 'package:open_memex_app/src/vault_access/attachments_access.dart';

import '../../support/font_fetch_hold.dart';
import '../../support/mobile_live_preview_rig.dart';
import '../../support/mobile_shell_rig.dart' show readStandInKey, shown;
import '../../support/mobile_photos_rig.dart' show wi265Jpeg;
import '../../support/wi305_list_decorations.dart' show wi305TaskKey;
import '../../support/wi306_blocks.dart';

final _ios = TargetPlatformVariant.only(TargetPlatform.iOS);

/// A valid Attachment hash (64 lowercase hex characters starting `ab`).
final String _hash = 'ab${'d' * 62}';

String _obj(String name) => 'objects/ab/$_hash/$name';

/// The vault's titles: the rig's topic note resolves, so does a day note.
const _dayNote = '01M6B4DY2900000000000A0307';
const _day = '2026-11-29';
const _gardenNote = '01M6B4GRDN00000000000A0307';
const _garden = 'Garden plan';
const _createdNote = '01M6B4SEED00000000000A0307';

const Map<String, String> _titles = {
  wi261TopicNote: wi261TopicTitle,
  _dayNote: _day,
  _gardenNote: _garden,
};

/// Today's text for the wikilink journeys: the link on line 1, the caret
/// (at the end, as Today opens) on the blank last line, far from it.
const _wikiPerson =
    'Plan the week\n'
    'Feed the [[Sourdough starter]] at noon\n'
    '\n';

/// Records every URL the editor opens.
class _Opener implements UrlOpener {
  final List<String> opened = [];

  @override
  Future<void> open(String url) async => opened.add(url);
}

/// The offset of the first [needle] in [text].
int _at(String text, String needle, {int from = 0}) {
  final i = text.indexOf(needle, from);
  expect(i, isNonNegative, reason: '"$needle" is in the text');
  return i;
}

/// The global point at fraction [fx] across the drawn glyph of the code
/// unit at [offset], at its vertical middle.
Offset _point(
  WidgetTester tester,
  LivePreviewRig rig,
  int offset, {
  double fx = 0.5,
  double fy = 0.5,
}) {
  final boxes = rig.boxes(tester, offset, offset + 1);
  expect(boxes, isNotEmpty, reason: 'the code unit at $offset is laid out');
  final b = boxes.first;
  expect(b.right - b.left, greaterThan(1), reason: 'it is drawn, not hidden');
  final local = Offset(
    b.left + (b.right - b.left) * fx,
    b.top + (b.bottom - b.top) * fy,
  );
  return rig.renderEditable(tester).localToGlobal(local);
}

/// The point over the middle of the first [needle] in the field's text.
Offset _over(WidgetTester tester, LivePreviewRig rig, String needle) {
  final text = rig.text(tester);
  final at = _at(text, needle);
  return _point(tester, rig, at + needle.length ~/ 2);
}

/// One tap at [point], then the app settles (350 ms of fake time: less than
/// the save debounce, more than the double tap window).
Future<void> _tap(WidgetTester tester, Offset point) async {
  await tester.tapAt(point);
  await settleMobile(tester);
}

/// The note the selected tab shows on top of its root, or null at a root.
String? _top(LivePreviewRig rig) =>
    rig.editor.read(mobileSelectionProvider).top?.noteId;

/// What a tap did to the field: every selection the controller took and
/// whether the field ever had focus while it was watched.
class _Watch {
  _Watch(this.controller, this.node) {
    controller.addListener(_onValue);
    node.addListener(_onFocus);
  }

  final LivePreviewController controller;
  final FocusNode node;
  final List<TextSelection> selections = [];
  bool focusedEver = false;

  void _onValue() => selections.add(controller.selection);
  void _onFocus() {
    if (node.hasFocus) focusedEver = true;
  }

  void dispose() {
    controller.removeListener(_onValue);
    node.removeListener(_onFocus);
  }
}

/// Watches the field of [rig] from now on.
_Watch _watch(WidgetTester tester, LivePreviewRig rig) {
  final w = _Watch(
    rig.controller(tester),
    rig.editableWidget(tester).focusNode,
  );
  addTearDown(w.dispose);
  return w;
}

/// The platform text input methods called since [from].
List<String> _inputCalls(WidgetTester tester, {int from = 0}) => [
  for (final c in tester.testTextInput.log.skip(from)) c.method,
];

/// Types one character at the end of line 0 ("Plan the week" + "s") with
/// the keyboard up: a pending edit the debounce has not saved yet.
Future<String> _typePending(WidgetTester tester, LivePreviewRig rig) async {
  final line0 = _at(rig.text(tester), '\n');
  await rig.attachKeyboard(tester);
  await rig.typeAt(tester, line0, 's');
  final typed = rig.text(tester);
  expect(typed, startsWith('Plan the weeks\n'), reason: 'the edit landed');
  expect(
    rig.editor.patches(wi261TodayNote),
    isEmpty,
    reason: 'not saved yet: the debounce has not run',
  );
  return typed;
}

/// Puts the keyboard down without moving the clock (no debounce fires).
Future<void> _keyboardDownNow(WidgetTester tester, LivePreviewRig rig) async {
  tester.view.viewInsets = FakeViewPadding.zero;
  await tester.pump();
  await rig.unfocus(tester);
}

/// Pumps the live-preview editor on Today with [person], the URL opener
/// recorded, and the day and garden notes served.
Future<(LivePreviewRig, _Opener)> _pump(
  WidgetTester tester,
  String person, {
  List<Override> overrides = const [],
}) async {
  final opener = _Opener();
  final rig = await pumpLivePreview(
    tester,
    person: person,
    titles: _titles,
    overrides: [urlOpenerProvider.overrideWithValue(opener), ...overrides],
  );
  rig.editor
    ..serveNote(_dayNote, title: _day, body: 'Day notes\n', role: 'daily')
    ..serveNote(_gardenNote, title: _garden, body: 'Beds\n', role: 'note');
  return (rig, opener);
}

/// Asserts the tap just made placed a collapsed caret inside `[start, end]`
/// of the field, which has focus, and followed nothing.
void _expectCaretPlaced(
  WidgetTester tester,
  LivePreviewRig rig,
  _Opener opener, {
  required int start,
  required int end,
  required String what,
}) {
  final sel = rig.editor.fieldSelection(tester);
  expect(sel.isCollapsed, isTrue, reason: '$what: a caret, not a range');
  expect(
    sel.baseOffset,
    inInclusiveRange(start, end),
    reason: '$what: the caret is where tapped',
  );
  expect(rig.focused(tester), isTrue, reason: '$what: the field has focus');
  expect(opener.opened, isEmpty, reason: '$what: no URL opened');
  expect(_top(rig), isNull, reason: '$what: no note opened');
  expect(find.byKey(mobileUnresolvedAlertKey), findsNothing, reason: what);
}

void main() {
  holdFontFetches();

  group('AC1 Today keyboard down hidden resolved wikilink', () {
    testWidgets(
      'in Today with the keyboard down a tap on a hidden resolved wikilink opens its note with no focus no caret no keyboard no edit and one save',
      (tester) async {
        final (rig, _) = await _pump(tester, _wikiPerson);
        final typed = await _typePending(tester, rig);
        await _keyboardDownNow(tester, rig);
        expect(rig.focused(tester), isFalse, reason: 'keyboard down');
        final before = rig.editor.fieldSelection(tester);
        expect(
          rig.drawnStyleAt(tester, _at(typed, '[[')).fontSize,
          0,
          reason: 'the wikilink markup is hidden',
        );
        rig.contentChanges.clear();
        final watch = _watch(tester, rig);
        final input = tester.testTextInput.log.length;

        await tester.tapAt(_over(tester, rig, 'Sourdough'));
        await tester.pump();

        expect(watch.focusedEver, isFalse, reason: 'the field got no focus');
        expect(
          watch.selections.where((s) => s != before),
          isEmpty,
          reason: 'the caret never moved',
        );
        expect(
          _inputCalls(tester, from: input),
          isNot(contains('TextInput.show')),
          reason: 'the keyboard was never raised',
        );
        expect(tester.testTextInput.isVisible, isFalse, reason: 'still down');

        await settleMobile(tester);
        expect(_top(rig), wi261TopicNote, reason: 'the target note opened');
        expect(
          shown(find.byKey(readStandInKey(wi261TopicNote))),
          findsOneWidget,
          reason: 'its read view shows',
        );
        expect(rig.contentChanges, isEmpty, reason: 'D17: 0 content edits');
        expect(rig.editor.savedBodies(wi261TodayNote), [
          typed,
        ], reason: 'the pending save was sent once, as typed');
        await rig.editor.advance(tester, const Duration(seconds: 2));
        expect(
          rig.editor.savedBodies(wi261TodayNote),
          hasLength(1),
          reason: 'D17: exactly one save flush',
        );
        expect(tester.testTextInput.isVisible, isFalse);
      },
      variant: _ios,
    );
  });

  group('AC2 note Edit keyboard up hidden wikilink', () {
    testWidgets(
      'in a note Edit with the keyboard up a tap on a hidden wikilink saves puts the keyboard down returns to the read view and opens the target and Back shows that read view',
      (tester) async {
        const person =
            '## Feeding\n'
            'Mix for the [[Garden plan]] beds\n'
            'Then rest\n';
        final rig = await pumpEditorApp(
          tester,
          setup: (r) {
            r.serveNote(
              wi261TopicNote,
              title: wi261TopicTitle,
              body: '$person$wi261TopicFooter',
              role: 'topic',
            );
            r.serveNote(
              _gardenNote,
              title: _garden,
              body: 'Beds\n',
              role: 'note',
            );
            final json = {
              'titles': [
                for (final e in _titles.entries)
                  {'id': e.key, 'title': e.value, 'updated_at': 1795000000000},
              ],
            };
            for (final limit in ['1000', '1073741824']) {
              r.server.route(
                'GET',
                wi261Path('/titles?limit=$limit'),
                json: json,
              );
            }
          },
        );
        await settleMobile(tester);
        await rig.editTopic(tester);
        expect(rig.field, findsOneWidget, reason: 'the topic is in Edit');
        final editable = find.descendant(
          of: rig.field,
          matching: find.byType(EditableText),
        );
        final state = tester.state<EditableTextState>(editable);
        expect(rig.fieldText(tester), person);

        // Keyboard up, one character typed at the end of "Then rest".
        await rig.keyboardUp(tester);
        await tester.showKeyboard(editable);
        await tester.pump();
        final rest = _at(person, 'Then rest') + 'Then rest'.length;
        tester.testTextInput.updateEditingValue(
          TextEditingValue(
            text: person.replaceRange(rest, rest, 's'),
            selection: TextSelection.collapsed(offset: rest + 1),
          ),
        );
        await tester.pump();
        final typed = rig.fieldText(tester);
        expect(rig.patches(wi261TopicNote), isEmpty, reason: 'not saved yet');
        final node = tester.widget<EditableText>(editable).focusNode;
        expect(node.hasFocus, isTrue);

        // The tap on "Garden" (the link is hidden: the caret is elsewhere).
        final link = _at(typed, 'Garden');
        final b = state.renderEditable
            .getBoxesForSelection(
              TextSelection(baseOffset: link + 2, extentOffset: link + 3),
            )
            .first;
        await tester.tapAt(
          state.renderEditable.localToGlobal(b.toRect().center),
        );
        await settleMobile(tester);

        expect(rig.savedBodies(wi261TopicNote), [
          '$typed$wi261TopicFooter',
        ], reason: 'the save was sent at once');
        expect(node.hasFocus, isFalse, reason: 'the keyboard went down');
        expect(tester.testTextInput.isVisible, isFalse);
        expect(
          rig.read(mobileSelectionProvider).top?.noteId,
          _gardenNote,
          reason: 'the target opened',
        );
        expect(shown(find.byKey(readStandInKey(_gardenNote))), findsOneWidget);

        // Back: the topic in its read view, not the editor.
        await rig.selection.pop();
        await settleMobile(tester);
        expect(
          shown(find.byKey(readStandInKey(wi261TopicNote))),
          findsOneWidget,
          reason: 'Back shows the read view Done left',
        );
        expect(rig.field, findsNothing, reason: 'not the editor');
        await rig.advance(tester, const Duration(seconds: 2));
        expect(rig.patches(wi261TopicNote), hasLength(1), reason: 'one save');
      },
      variant: _ios,
    );
  });

  group('AC3 Today keyboard up hidden wikilink', () {
    testWidgets(
      'in Today with the keyboard up a tap on a hidden wikilink saves puts the keyboard down and opens the target and Back shows Today editor with the keyboard down',
      (tester) async {
        final (rig, _) = await _pump(tester, _wikiPerson);
        final typed = await _typePending(tester, rig);
        expect(rig.focused(tester), isTrue, reason: 'keyboard up');
        expect(tester.testTextInput.isVisible, isTrue);
        final before = rig.editor.fieldSelection(tester);
        rig.contentChanges.clear();
        final watch = _watch(tester, rig);

        await tester.tapAt(_over(tester, rig, 'Sourdough'));
        await tester.pump();
        expect(
          watch.selections.where((s) => s != before),
          isEmpty,
          reason: 'the caret never moved',
        );
        await settleMobile(tester);

        expect(rig.editor.savedBodies(wi261TodayNote), [
          typed,
        ], reason: 'the save was sent at once');
        expect(watch.node.hasFocus, isFalse, reason: 'the keyboard went down');
        expect(tester.testTextInput.isVisible, isFalse);
        expect(_top(rig), wi261TopicNote, reason: 'the target opened');
        expect(rig.contentChanges, isEmpty, reason: 'D17: 0 content edits');

        // Back: Today stays in its editor with the keyboard down. The server
        // now answers with the body the save stored.
        rig.editor.serveNote(
          wi261TodayNote,
          title: wi261Today,
          body: typed,
          role: 'daily',
          version: 2,
        );
        await rig.editor.selection.pop();
        await settleMobile(tester);
        expect(_top(rig), isNull, reason: 'back at Today');
        expect(rig.field, findsOneWidget, reason: 'Today shows its editor');
        expect(rig.text(tester), typed, reason: 'with the text as left');
        expect(rig.focused(tester), isFalse, reason: 'the keyboard is down');
        expect(tester.testTextInput.isVisible, isFalse);
        await rig.editor.advance(tester, const Duration(seconds: 2));
        expect(rig.editor.savedBodies(wi261TodayNote), hasLength(1));
      },
      variant: _ios,
    );
  });

  group('AC4 hidden unresolved wikilink', () {
    const person =
        'Order from the [[Seed catalogue]] soon\n'
        '\n';

    testWidgets(
      'a tap on a hidden unresolved wikilink shows the create prompt and Cancel does nothing',
      (tester) async {
        final (rig, opener) = await _pump(tester, person);
        await rig.unfocus(tester);
        rig.contentChanges.clear();

        await _tap(tester, _over(tester, rig, 'Seed'));

        expect(find.byKey(mobileUnresolvedAlertKey), findsOneWidget);
        expect(find.text('No note called Seed catalogue.'), findsOneWidget);
        expect(find.text('Create it?'), findsOneWidget);
        expect(
          tester
              .widget<EditableText>(find.byType(EditableText).first)
              .focusNode
              .hasFocus,
          isFalse,
          reason: 'no focus, no keyboard',
        );

        await tester.tap(find.text('Cancel'));
        await settleMobile(tester);
        expect(rig.focused(tester), isFalse, reason: 'still no focus');

        expect(find.byKey(mobileUnresolvedAlertKey), findsNothing);
        expect(rig.editor.creates, isEmpty, reason: 'nothing created');
        expect(_top(rig), isNull, reason: 'nothing opened');
        expect(opener.opened, isEmpty);
        expect(rig.text(tester), person, reason: 'the text is unchanged');
        expect(rig.contentChanges, isEmpty);
      },
      variant: _ios,
    );

    testWidgets(
      'Create on the prompt of a hidden unresolved wikilink makes the note and opens it',
      (tester) async {
        final (rig, _) = await _pump(tester, person);
        rig.editor.server.route(
          'POST',
          wi261Path('/notes'),
          json: {
            'adopted': false,
            'note_id': _createdNote,
            'tags': const <String>[],
            'title': 'Seed catalogue',
          },
        );
        rig.editor.serveNote(
          _createdNote,
          title: 'Seed catalogue',
          body: '',
          role: 'note',
        );
        await rig.unfocus(tester);

        await _tap(tester, _over(tester, rig, 'catalogue'));
        expect(find.byKey(mobileUnresolvedAlertKey), findsOneWidget);
        await tester.tap(find.byKey(mobileUnresolvedCreateKey));
        await settleMobile(tester);
        await settleMobile(tester);

        expect(rig.editor.creates, hasLength(1), reason: 'one create');
        expect(rig.editor.creates.single['title'], 'Seed catalogue');
        expect(_top(rig), _createdNote, reason: 'the new note opened');
      },
      variant: _ios,
    );

    testWidgets(
      'Create on the prompt of a hidden unresolved wikilink is disabled while writes are blocked',
      (tester) async {
        const hint = 'Needs a connection to nas';
        final (rig, _) = await _pump(
          tester,
          person,
          overrides: [mobileWritesBlockedProvider.overrideWithValue(hint)],
        );
        await rig.unfocus(tester);

        await _tap(tester, _over(tester, rig, 'Seed'));
        expect(find.byKey(mobileUnresolvedAlertKey), findsOneWidget);
        expect(find.text(hint), findsOneWidget, reason: 'the hint shows');
        await tester.tap(find.byKey(mobileUnresolvedCreateKey));
        await settleMobile(tester);

        expect(
          find.byKey(mobileUnresolvedAlertKey),
          findsOneWidget,
          reason: 'a disabled Create does nothing',
        );
        expect(rig.editor.creates, isEmpty, reason: 'nothing created');
        expect(_top(rig), isNull);
      },
      variant: _ios,
    );
  });

  group('AC1 the follow itself sends the save', () {
    testWidgets(
      'a tap on a hidden wikilink sends the pending save before any note opens',
      (tester) async {
        const person =
            'Plan the week\n'
            'Order from the [[Seed catalogue]] soon\n'
            '\n';
        final (rig, _) = await _pump(tester, person);
        final typed = await _typePending(tester, rig);
        rig.contentChanges.clear();

        // The unresolved title opens no note, so a navigation flush cannot
        // stand in for the follow's own (Done first, D14).
        await _tap(tester, _over(tester, rig, 'Seed'));

        expect(find.byKey(mobileUnresolvedAlertKey), findsOneWidget);
        expect(_top(rig), isNull, reason: 'no note opened');
        expect(rig.editor.savedBodies(wi261TodayNote), [
          typed,
        ], reason: 'the save went out at the tap, before any debounce');
        expect(
          tester
              .widget<EditableText>(find.byType(EditableText).first)
              .focusNode
              .hasFocus,
          isFalse,
          reason: 'the keyboard went down',
        );
        expect(rig.contentChanges, isEmpty, reason: 'D17: 0 content edits');
        await tester.tap(find.text('Cancel'));
        await settleMobile(tester);
        await rig.editor.advance(tester, const Duration(seconds: 2));
        expect(rig.editor.savedBodies(wi261TodayNote), hasLength(1));
      },
      variant: _ios,
    );
  });

  group('AC4 note Edit unresolved wikilink', () {
    testWidgets(
      'in a note Edit Create on the prompt of a hidden unresolved wikilink makes the note and opens it',
      (tester) async {
        const person =
            '## Seeds\n'
            'Order from the [[Seed catalogue]] soon\n'
            'Then rest\n';
        final rig = await pumpEditorApp(
          tester,
          setup: (r) {
            r.serveNote(
              wi261TopicNote,
              title: wi261TopicTitle,
              body: '$person$wi261TopicFooter',
              role: 'topic',
            );
            r.serveNote(
              _createdNote,
              title: 'Seed catalogue',
              body: '',
              role: 'note',
            );
            r.server.route(
              'POST',
              wi261Path('/notes'),
              json: {
                'adopted': false,
                'note_id': _createdNote,
                'tags': const <String>[],
                'title': 'Seed catalogue',
              },
            );
            final json = {
              'titles': [
                for (final e in _titles.entries)
                  {'id': e.key, 'title': e.value, 'updated_at': 1795000000000},
              ],
            };
            for (final limit in ['1000', '1073741824']) {
              r.server.route(
                'GET',
                wi261Path('/titles?limit=$limit'),
                json: json,
              );
            }
          },
        );
        await settleMobile(tester);
        await rig.editTopic(tester);
        expect(rig.field, findsOneWidget, reason: 'the topic is in Edit');
        final editable = find.descendant(
          of: rig.field,
          matching: find.byType(EditableText),
        );
        final state = tester.state<EditableTextState>(editable);
        final link = _at(rig.fieldText(tester), 'catalogue');
        final b = state.renderEditable
            .getBoxesForSelection(
              TextSelection(baseOffset: link + 2, extentOffset: link + 3),
            )
            .first;

        await tester.tapAt(
          state.renderEditable.localToGlobal(b.toRect().center),
        );
        await settleMobile(tester);
        expect(find.byKey(mobileUnresolvedAlertKey), findsOneWidget);
        await tester.tap(find.byKey(mobileUnresolvedCreateKey));
        await settleMobile(tester);
        await settleMobile(tester);

        expect(rig.creates, hasLength(1), reason: 'one create');
        expect(rig.creates.single['title'], 'Seed catalogue');
        expect(
          rig.read(mobileSelectionProvider).top?.noteId,
          _createdNote,
          reason: 'the new note opened',
        );
      },
      variant: _ios,
    );
  });

  group('AC5 hidden URLs tags and transclusions', () {
    testWidgets(
      'a tap on a hidden http https or mailto link or bare URL opens it exactly as written through the URL opener',
      (tester) async {
        const guide = 'https://example.com/guide?a=1&b=Two#Top';
        const page = 'http://example.org/Old_Page';
        const mail = 'mailto:ada@example.com';
        const bare = 'https://example.net/x_y?z=1';
        const person =
            'Read [the guide]($guide) first\n'
            'Old [page]($page) too\n'
            'Mail [Ada]($mail) later\n'
            'Bare $bare here\n'
            '\n';
        final (rig, opener) = await _pump(tester, person);
        await rig.unfocus(tester);
        rig.contentChanges.clear();

        for (final (i, (needle, url)) in [
          ('guide', guide),
          ('page', page),
          ('Ada', mail),
          ('example.net', bare),
        ].indexed) {
          await _tap(tester, _over(tester, rig, needle));
          expect(opener.opened, hasLength(i + 1), reason: '$url followed');
          expect(opener.opened.last, url, reason: 'opens $url as written');
          expect(rig.focused(tester), isFalse, reason: '$url: no focus');
        }
        expect(opener.opened, [guide, page, mail, bare]);
        expect(rig.text(tester), person);
        expect(rig.contentChanges, isEmpty, reason: 'D17: 0 content edits');
        expect(_top(rig), isNull, reason: 'Today stays in its editor');
        expect(rig.field, findsOneWidget);
      },
      variant: _ios,
    );

    testWidgets(
      'a tap on a hidden URL sends the pending save at once with no content edit and one save',
      (tester) async {
        const url = 'https://example.com/plan';
        const person =
            'Plan the week\n'
            'See [the plan]($url) today\n'
            '\n';
        final (rig, opener) = await _pump(tester, person);
        final typed = await _typePending(tester, rig);
        rig.contentChanges.clear();
        final input = tester.testTextInput.log.length;

        await _tap(tester, _over(tester, rig, 'plan'));

        expect(opener.opened, [url]);
        expect(rig.editor.savedBodies(wi261TodayNote), [
          typed,
        ], reason: 'Done first: the save went before the debounce');
        expect(rig.focused(tester), isFalse, reason: 'the keyboard went down');
        expect(
          _inputCalls(tester, from: input),
          isNot(contains('TextInput.show')),
        );
        expect(rig.contentChanges, isEmpty, reason: 'D17: 0 content edits');
        await rig.editor.advance(tester, const Duration(seconds: 2));
        expect(rig.editor.savedBodies(wi261TodayNote), hasLength(1));
      },
      variant: _ios,
    );

    testWidgets('a tap on a tag opens its tag notes', (tester) async {
      const person =
          'Return the books #errands today\n'
          '\n';
      final (rig, opener) = await _pump(tester, person);
      await rig.unfocus(tester);

      await _tap(tester, _over(tester, rig, '#errands'));

      expect(rig.editor.read(mobileSelectedTagProvider), 'errands');
      expect(
        rig.editor.read(mobileSelectionProvider).tab,
        MobileTab.tags,
        reason: 'the Tags root shows the tag notes',
      );
      expect(opener.opened, isEmpty);
    }, variant: _ios);

    testWidgets('a tap on a transclusion line opens its note', (tester) async {
      const person =
          'From yesterday\n'
          '![[$_day#^q1w2e3]]\n'
          '\n';
      final (rig, opener) = await _pump(tester, person);
      await rig.unfocus(tester);

      await _tap(tester, _over(tester, rig, _day));

      expect(_top(rig), _dayNote, reason: 'the excerpt note opened');
      expect(opener.opened, isEmpty);
    }, variant: _ios);
  });

  group('AC6 hidden tokens with nothing to follow', () {
    testWidgets(
      'a tap on a hidden objects link an inline attachment reference or an ftp link places the caret where tapped and follows nothing',
      (tester) async {
        const guide = 'https://example.com/guide';
        final person =
            'Open [report.pdf](${_obj('report.pdf')}) now\n'
            'See ![chart.png](${_obj('chart.png')}) inline\n'
            'Get [the file](ftp://files.example.com/a.txt) there\n'
            'Read [the guide]($guide) first\n'
            '\n';
        final (rig, opener) = await _pump(tester, person);

        for (final (token, needle) in [
          ('[report.pdf](', 'report'),
          ('![chart.png](', 'chart'),
          ('[the file](', 'file'),
        ]) {
          await rig.unfocus(tester);
          final start = _at(person, token);
          final end = person.indexOf(')', start) + 1;
          expect(
            rig.drawnStyleAt(tester, start + token.length).fontSize,
            0,
            reason: '$token: the url is hidden before the tap',
          );
          rig.contentChanges.clear();

          await _tap(tester, _over(tester, rig, needle));

          _expectCaretPlaced(
            tester,
            rig,
            opener,
            start: start,
            end: end,
            what: token,
          );
          expect(rig.contentChanges, isEmpty, reason: '$token: no edit');
        }
        expect(rig.text(tester), person);

        // Control: the same kind of tap on a hidden https link follows.
        await rig.unfocus(tester);
        await _tap(tester, _over(tester, rig, 'guide'));
        expect(opener.opened, [guide], reason: 'the control follows');
      },
      variant: _ios,
    );
  });

  group('AC7 revealed tokens place the caret', () {
    const url = 'https://example.com/guide';
    const person =
        'Read [the guide]($url) first\n'
        '\n';
    final start = person.indexOf('[');
    final end = person.indexOf(')') + 1;

    testWidgets(
      'a tap on a token the caret is in or touching places the caret and follows nothing',
      (tester) async {
        final (rig, opener) = await _pump(tester, person);

        for (final (caret, what) in [
          (start + 5, 'inside'),
          (start, 'at its start'),
          (end, 'at its end'),
        ]) {
          await rig.focusAt(tester, caret);
          expect(
            rig.drawnStyleAt(tester, start).fontSize,
            isNot(0),
            reason: 'caret $what: the link is revealed',
          );
          await _tap(tester, _over(tester, rig, 'guide'));
          _expectCaretPlaced(
            tester,
            rig,
            opener,
            start: start,
            end: end,
            what: 'caret $what',
          );
        }
        expect(rig.contentChanges, isEmpty);

        // Control: once the caret is off the token, the tap follows.
        await rig.focusAt(tester, end + 2);
        await _tap(tester, _over(tester, rig, 'guide'));
        expect(opener.opened, [url], reason: 'the control follows');
      },
      variant: _ios,
    );

    testWidgets(
      'a caret one code unit outside either end of a token leaves it hidden so a tap on it follows',
      (tester) async {
        final (rig, opener) = await _pump(tester, person);

        for (final caret in [start - 1, end + 1]) {
          await rig.focusAt(tester, caret);
          expect(
            rig.drawnStyleAt(tester, start).fontSize,
            0,
            reason: 'caret at $caret: the link is hidden',
          );
          final before = rig.editor.fieldSelection(tester);
          await _tap(tester, _over(tester, rig, 'guide'));
          expect(opener.opened, isNotEmpty, reason: 'caret at $caret: follows');
          expect(opener.opened.last, url, reason: 'caret at $caret: follows');
          expect(rig.editor.fieldSelection(tester), before, reason: 'caret');
        }
        expect(opener.opened, [url, url]);
      },
      variant: _ios,
    );

    testWidgets(
      'taps on the first and last shown characters of a hidden link follow and taps on the words around it do not',
      (tester) async {
        final (rig, opener) = await _pump(tester, person);
        final first = _at(person, 'the guide');
        final last = first + 'the guide'.length - 1;

        for (final (offset, fx) in [(first, 0.2), (last, 0.8)]) {
          await rig.unfocus(tester);
          await _tap(tester, _point(tester, rig, offset, fx: fx));
          expect(opener.opened, isNotEmpty, reason: 'code unit $offset');
          expect(opener.opened.last, url, reason: 'code unit $offset');
        }
        expect(opener.opened, hasLength(2));

        for (final word in ['Read', 'first']) {
          await rig.unfocus(tester);
          final at = _at(person, word);
          await _tap(tester, _over(tester, rig, word));
          _expectCaretPlaced(
            tester,
            rig,
            _Opener(),
            start: at,
            end: at + word.length,
            what: word,
          );
          expect(opener.opened, hasLength(2), reason: '$word follows nothing');
        }
      },
      variant: _ios,
    );
  });

  group('AC8 long presses and drags never follow', () {
    const url = 'https://example.com/guide';
    const person =
        'Read [the guide]($url) first\n'
        'More plain words below\n'
        '\n';

    testWidgets(
      'a long press on a hidden link selects as the platform does and follows nothing',
      (tester) async {
        final (rig, opener) = await _pump(tester, person);
        await rig.unfocus(tester);
        final guide = _at(person, 'guide');

        final press = await tester.startGesture(_over(tester, rig, 'guide'));
        await tester.pump(const Duration(milliseconds: 700));
        await press.up();
        await settleMobile(tester);

        final sel = rig.editor.fieldSelection(tester);
        expect(sel.isCollapsed, isFalse, reason: 'the word is selected');
        expect(sel.start, lessThanOrEqualTo(guide + 2));
        expect(sel.end, greaterThan(guide + 2));
        expect(
          opener.opened,
          isEmpty,
          reason: 'the long press follows nothing',
        );
        expect(_top(rig), isNull);

        // Control: a tap on the hidden link follows.
        await rig.unfocus(tester);
        await _tap(tester, _over(tester, rig, 'guide'));
        expect(opener.opened, [url], reason: 'the control follows');
      },
      variant: _ios,
    );

    testWidgets(
      'a press held shorter than a long press on a hidden link is a tap and follows',
      (tester) async {
        final (rig, opener) = await _pump(tester, person);
        await rig.unfocus(tester);

        final press = await tester.startGesture(_over(tester, rig, 'guide'));
        await tester.pump(const Duration(milliseconds: 250));
        await press.up();
        await settleMobile(tester);

        expect(opener.opened, [url]);
      },
      variant: _ios,
    );

    testWidgets('a finger drag that starts on a hidden link follows nothing', (
      tester,
    ) async {
      final (rig, opener) = await _pump(tester, person);
      await rig.unfocus(tester);

      final from = _over(tester, rig, 'guide');
      final drag = await tester.startGesture(from);
      await tester.pump();
      for (var i = 1; i <= 4; i++) {
        await drag.moveTo(from + Offset(0, 15.0 * i));
        await tester.pump();
      }
      await drag.up();
      await settleMobile(tester);
      expect(opener.opened, isEmpty, reason: 'a drag is not a tap');

      // Control.
      await rig.unfocus(tester);
      await _tap(tester, _over(tester, rig, 'guide'));
      expect(opener.opened, [url], reason: 'the control follows');
    }, variant: _ios);

    testWidgets(
      'dragging a selection handle across a hidden link and lifting on it follows nothing',
      (tester) async {
        final (rig, opener) = await _pump(tester, person);
        final more = _at(person, 'More');

        // Double tap "More" on line 1: the word selected with handles.
        final word = _over(tester, rig, 'More');
        await tester.tapAt(word);
        await tester.pump(const Duration(milliseconds: 100));
        await tester.tapAt(word);
        await settleMobile(tester);
        final sel = rig.editor.fieldSelection(tester);
        expect((sel.start, sel.end), (more, more + 4), reason: 'More selected');

        // Its end handle dragged up across the hidden link, lifted on it.
        final r = rig.renderEditable(tester);
        final ends = r.getEndpointsForSelection(sel);
        final handle = r.localToGlobal(ends.last.point) + const Offset(1, 1);
        final target = _over(tester, rig, 'guide');
        final drag = await tester.startGesture(handle);
        await tester.pump();
        await drag.moveTo(Offset.lerp(handle, target, 0.5)!);
        await tester.pump();
        await drag.moveTo(target);
        await tester.pump();
        await drag.up();
        await settleMobile(tester);

        final after = rig.editor.fieldSelection(tester);
        expect(
          after.extentOffset,
          lessThan(more),
          reason: 'the handle drag moved the selection onto line 0',
        );
        expect(opener.opened, isEmpty, reason: 'a handle drag follows nothing');
        expect(_top(rig), isNull);

        // Control.
        await rig.unfocus(tester);
        await _tap(tester, _over(tester, rig, 'guide'));
        expect(opener.opened, [url], reason: 'the control follows');
      },
      variant: _ios,
    );
  });

  group('AC9 read only', () {
    testWidgets('a tap on a hidden link follows while the field is read only', (
      tester,
    ) async {
      final (rig, _) = await _pump(tester, _wikiPerson);
      rig.editor.read(mobileDeletedNotesProvider.notifier).state = {
        wi261TodayNote,
      };
      await settleMobile(tester);
      expect(
        rig.editor.read(mobileEditorReadOnlyProvider(wi261TodayNote)),
        isTrue,
      );
      expect(rig.editor.fieldWidget(tester).readOnly, isTrue);
      await rig.unfocus(tester);
      rig.contentChanges.clear();

      await _tap(tester, _over(tester, rig, 'Sourdough'));

      expect(_top(rig), wi261TopicNote, reason: 'the link followed');
      expect(rig.contentChanges, isEmpty);
    }, variant: _ios);
  });

  group('AC13 presses owned by widgets over the field', () {
    testWidgets(
      'a tap on a task checkbox target over the field does its own action not a follow or a caret move',
      (tester) async {
        const person =
            '- [ ] [[Sourdough starter]] feed\n'
            'Tail\n'
            '\n';
        final (rig, opener) = await _pump(tester, person);
        await rig.unfocus(tester);
        final before = rig.editor.fieldSelection(tester);

        // A stand-in for #305's checkbox target, stacked over the field in
        // the root overlay: its 44x44 target reaches over the first shown
        // character of the hidden wikilink. It absorbs the press before it
        // reaches the editor, so this proves the stand-in's own tap and the
        // control tap (the same press follows once it is gone). The real
        // composition (the targets sit outside LivePreviewGestures, which
        // wraps the field only) is the two tests below, with the real
        // mobile-editor-task and mobile-editor-image widgets.
        final link = _at(person, 'Sourdough');
        final linkPoint = _point(tester, rig, link, fx: 0.3);
        final taps = <String>[];
        final entry = OverlayEntry(
          builder: (_) => Stack(
            children: [
              Positioned(
                left: linkPoint.dx - 30,
                top: linkPoint.dy - 22,
                width: 44,
                height: 44,
                child: GestureDetector(
                  key: const Key('mobile-editor-task-0'),
                  behavior: HitTestBehavior.opaque,
                  onTap: () => taps.add('task'),
                ),
              ),
            ],
          ),
        );
        Overlay.of(tester.element(rig.field), rootOverlay: true).insert(entry);
        await tester.pump();

        await _tap(tester, linkPoint);

        expect(taps, ['task'], reason: 'it did its own action');
        expect(opener.opened, isEmpty);
        expect(_top(rig), isNull, reason: 'no follow');
        expect(rig.editor.fieldSelection(tester), before, reason: 'no caret');
        expect(rig.focused(tester), isFalse, reason: 'no focus');

        // Control: without the target over it, the same tap follows.
        entry.remove();
        await tester.pump();
        await _tap(tester, linkPoint);
        expect(_top(rig), wi261TopicNote, reason: 'the control follows');
        entry.dispose();
      },
      variant: _ios,
    );

    testWidgets(
      "a tap on #305's real task checkbox target beside a hidden link toggles the task and does not follow or move the caret",
      (tester) async {
        // D11 later-lander check: #305's checkbox target sits in the
        // decoration layer, outside LivePreviewGestures (which wraps the
        // field only), so it owns its press. The tap lands on the target's
        // point nearest the hidden wikilink, at the link's height.
        const person = '- [ ] [[Sourdough starter]] feed\nTail\n';
        final (rig, opener) = await _pump(tester, person);
        await rig.unfocus(tester);
        final before = rig.editor.fieldSelection(tester);
        final link = _at(person, 'Sourdough');
        final linkPoint = _point(tester, rig, link, fx: 0.3);
        final task = find.byKey(wi305TaskKey(0));
        expect(task, findsOneWidget, reason: "#305's checkbox target");
        final box = tester.getRect(task);
        final taskPoint = Offset(
          box.right - 1,
          linkPoint.dy.clamp(box.top + 1, box.bottom - 1),
        );
        expect(
          tester.getRect(rig.field).contains(taskPoint),
          isTrue,
          reason: 'the checkbox target lies over the field',
        );
        rig.contentChanges.clear();

        await _tap(tester, taskPoint);

        const toggled = '- [x] [[Sourdough starter]] feed\nTail\n';
        expect(rig.text(tester), toggled, reason: 'the task toggled');
        expect(rig.contentChanges, [toggled], reason: 'one content change');
        expect(opener.opened, isEmpty);
        expect(_top(rig), isNull, reason: 'no follow');
        expect(rig.editor.fieldSelection(tester), before, reason: 'no caret');
        expect(rig.focused(tester), isFalse, reason: 'no focus');

        // Control: a tap on the link itself, beside the target, follows.
        await _tap(tester, linkPoint);
        expect(_top(rig), wi261TopicNote, reason: 'the control follows');
      },
      variant: _ios,
    );

    testWidgets(
      'a tap on the real image block or its Retry beside a hidden link does their own action and does not follow',
      (tester) async {
        // D11 later-lander check for #306: the image block sits in the
        // decoration layer, outside LivePreviewGestures, so it owns its
        // press; the hidden wikilink above it still follows.
        const name = 'IMG_pond.jpg';
        final person =
            'Feed the [[Sourdough starter]] at noon\n'
            '${wi306ImageLine(name)}\n'
            'Tail\n';
        final images = Wi306Images()..answer = (_) => wi306Failed;
        final (rig, opener) = await _pump(
          tester,
          person,
          overrides: [images.override],
        );
        await rig.unfocus(tester);
        final before = rig.editor.fieldSelection(tester);
        final linkPoint = _point(
          tester,
          rig,
          _at(person, 'Sourdough'),
          fx: 0.3,
        );
        final block = wi306Block(1);
        expect(block, findsOneWidget, reason: "#306's image block");
        final retry = find.descendant(
          of: block,
          matching: find.byKey(mobileReadImageRetryKey),
        );
        expect(retry, findsOneWidget, reason: 'the failed block has Retry');
        expect(images.loadsOf(name), 1);
        rig.contentChanges.clear();

        // Retry owns its press: a load again, no follow, no caret, no focus.
        images.answer = (_) =>
            AttachmentBytes(wi265Jpeg(width: 80, height: 40));
        final retryPoint = tester.getCenter(retry);
        expect(wi306Hits(tester, retry, retryPoint), isTrue);
        await _tap(tester, retryPoint);
        expect(images.loadsOf(name), 2, reason: 'Retry loaded again');
        expect(opener.opened, isEmpty, reason: 'no URL opened');
        expect(_top(rig), isNull, reason: 'no follow');
        expect(rig.editor.fieldSelection(tester), before, reason: 'no caret');
        expect(rig.focused(tester), isFalse, reason: 'no focus');

        // The picture owns its press: the caret goes to the end of its
        // line, the field takes focus, nothing follows.
        await wi306Decode(tester, wi306Block(1));
        final rect = tester.getRect(wi306Block(1));
        await _tap(tester, Offset(rect.left + 4, rect.center.dy));
        final end = wi306LineEnd(person, 1);
        _expectCaretPlaced(
          tester,
          rig,
          opener,
          start: end,
          end: end,
          what: 'image',
        );
        expect(rig.contentChanges, isEmpty, reason: 'no content change');

        // Control: a tap on the link itself, beside the block, follows.
        await rig.unfocus(tester);
        await _tap(tester, linkPoint);
        expect(_top(rig), wi261TopicNote, reason: 'the control follows');
      },
      variant: _ios,
    );
  });

  group('AC13 elsewhere presses', () {
    testWidgets(
      'a press on a widget over the focused field freezes the reveal until it lifts and changes no content',
      (tester) async {
        const person =
            'Plan the week\n'
            'Feed the [[Sourdough starter]] at noon\n'
            '\n';
        final (rig, opener) = await _pump(tester, person);
        final link = _at(person, '[[');
        await rig.focusAt(tester, person.length);
        expect(rig.drawnStyleAt(tester, link).fontSize, 0, reason: 'hidden');
        rig.contentChanges.clear();

        // A stand-in for #305's checkbox target, over the first line.
        final target = _over(tester, rig, 'Plan');
        final taps = <String>[];
        final entry = OverlayEntry(
          builder: (_) => Positioned(
            left: target.dx - 22,
            top: target.dy - 22,
            width: 44,
            height: 44,
            child: GestureDetector(
              key: const Key('mobile-editor-task-0'),
              behavior: HitTestBehavior.opaque,
              onTap: () => taps.add('task'),
            ),
          ),
        );
        Overlay.of(tester.element(rig.field), rootOverlay: true).insert(entry);
        await tester.pump();

        final press = await tester.startGesture(target);
        await tester.pump();
        await rig.caret(tester, link + 5);
        expect(
          rig.drawnStyleAt(tester, link).fontSize,
          0,
          reason: 'frozen while the press is down: the link stays hidden',
        );

        await press.up();
        await settleMobile(tester);
        expect(taps, ['task'], reason: 'the stand-in did its own action');
        expect(
          rig.drawnStyleAt(tester, link).fontSize,
          isNot(0),
          reason: 'after the lift the reveal follows the caret',
        );
        expect(rig.contentChanges, isEmpty, reason: 'D17: 0 content edits');
        expect(opener.opened, isEmpty);
        expect(_top(rig), isNull, reason: 'nothing followed');
        entry.remove();
        entry.dispose();
      },
      variant: _ios,
    );
  });

  group('tap contracts', () {
    testWidgets(
      'whole text updates and programmatic selections follow nothing',
      (tester) async {
        const url = 'https://example.com/guide';
        final (rig, opener) = await _pump(tester, 'Plan\n');
        const typed = 'Plan\nRead [the guide]($url) first\n';

        // The editor rig's type: one update of the whole text (a paste or
        // dictation of whole lines), the caret at its end.
        await rig.editor.type(tester, typed);
        await settleMobile(tester);
        await rig.caret(tester, typed.indexOf('guide'));
        await settleMobile(tester);

        expect(rig.text(tester), typed);
        expect(opener.opened, isEmpty, reason: 'no tap: nothing followed');
        expect(_top(rig), isNull);
        expect(rig.focused(tester), isTrue, reason: 'the field keeps focus');
        expect(
          rig.drawnStyleAt(tester, typed.indexOf('[')).fontSize,
          isNot(0),
          reason: 'nothing froze: the caret reveals the link at once',
        );
      },
      variant: _ios,
    );
  });

  group('tap pins', () {
    const url = 'https://example.com/guide';
    const person =
        'Read [the guide]($url) first\n'
        'More plain words below\n'
        '\n';

    testWidgets(
      'a press that moves exactly the touch slop before the lift is still a tap and follows and one that moves further follows nothing',
      (tester) async {
        final (rig, opener) = await _pump(tester, person);
        await rig.unfocus(tester);

        final within = await tester.startGesture(_over(tester, rig, 'guide'));
        await within.moveBy(const Offset(0, kTouchSlop));
        await within.up();
        await settleMobile(tester);
        expect(opener.opened, [url], reason: 'exactly the slop is a tap');

        await rig.unfocus(tester);
        final beyond = await tester.startGesture(_over(tester, rig, 'guide'));
        await beyond.moveBy(const Offset(0, kTouchSlop + 3));
        await beyond.up();
        await settleMobile(tester);
        expect(opener.opened, [url], reason: 'past the slop is no tap');
      },
      variant: _ios,
    );

    testWidgets(
      'taps on the upper and lower parts of a hidden link glyph box follow',
      (tester) async {
        final (rig, opener) = await _pump(tester, person);
        final guide = _at(person, 'guide');

        for (final fy in [0.1, 0.9]) {
          await rig.unfocus(tester);
          final before = opener.opened.length;
          await _tap(tester, _point(tester, rig, guide + 1, fy: fy));
          expect(opener.opened, hasLength(before + 1), reason: 'fy $fy');
          expect(opener.opened.last, url, reason: 'fy $fy');
        }
      },
      variant: _ios,
    );

    testWidgets(
      'a press with the secondary mouse button on a hidden link follows nothing and a primary click follows',
      (tester) async {
        final (rig, opener) = await _pump(tester, person);
        await rig.unfocus(tester);

        final right = await tester.startGesture(
          _over(tester, rig, 'guide'),
          kind: PointerDeviceKind.mouse,
          buttons: kSecondaryMouseButton,
        );
        await right.up();
        await settleMobile(tester);
        expect(opener.opened, isEmpty, reason: 'a right click is no tap');

        await rig.unfocus(tester);
        final left = await tester.startGesture(
          _over(tester, rig, 'guide'),
          kind: PointerDeviceKind.mouse,
        );
        await left.up();
        await settleMobile(tester);
        expect(opener.opened, [url], reason: 'the control follows');
      },
      variant: _ios,
    );

    testWidgets(
      'a second finger tapping a hidden link while another finger rests on the field follows nothing',
      (tester) async {
        final (rig, opener) = await _pump(tester, person);
        await rig.unfocus(tester);

        final rest = await tester.startGesture(_over(tester, rig, 'plain'));
        await tester.pump();
        final second = await tester.startGesture(_over(tester, rig, 'guide'));
        await second.up();
        await tester.pump();
        await rest.up();
        await settleMobile(tester);

        expect(opener.opened, isEmpty, reason: 'one finger follows nothing');
        expect(_top(rig), isNull);

        await rig.unfocus(tester);
        await _tap(tester, _over(tester, rig, 'guide'));
        expect(opener.opened, [url], reason: 'the control follows');
      },
      variant: _ios,
    );

    testWidgets(
      'a tap on a transclusion line the caret is on places the caret and follows nothing',
      (tester) async {
        const trans =
            '![[$_day#^q1w2e3]]\n'
            'Plain words\n'
            '![[$_garden]]\n'
            '\n';
        final (rig, _) = await _pump(tester, trans);
        final first = _at(trans, _day);
        final second = _at(trans, _garden);

        for (final (at, what) in [(first, 'line 0'), (second, 'line 2')]) {
          await rig.focusAt(tester, at);
          rig.contentChanges.clear();
          await _tap(
            tester,
            _over(tester, rig, what == 'line 0' ? _day : _garden),
          );
          expect(_top(rig), isNull, reason: '$what: the caret is on the line');
          expect(rig.focused(tester), isTrue, reason: '$what: focus stays');
          expect(rig.contentChanges, isEmpty, reason: what);
        }

        // Control: with the caret on another line the tap follows.
        await rig.focusAt(tester, _at(trans, 'Plain'));
        await _tap(tester, _over(tester, rig, _garden));
        expect(_top(rig), _gardenNote, reason: 'the control follows');
      },
      variant: _ios,
    );

    testWidgets(
      'a tap on a transclusion line with the caret in its trailing spaces places the caret and follows nothing',
      (tester) async {
        // The caret sits on the line but outside the token (the token ends
        // at the trimmed end): only the line reveal keeps the tap from
        // following.
        const trans =
            'Plain words\n'
            '![[$_day#^q1w2e3]]   \n'
            '\n';
        final (rig, _) = await _pump(tester, trans);
        final lineEnd = _at(trans, '   \n') + 3;

        await rig.focusAt(tester, lineEnd);
        rig.contentChanges.clear();
        await _tap(tester, _over(tester, rig, _day));
        expect(_top(rig), isNull, reason: 'the caret is on the line');
        expect(rig.focused(tester), isTrue, reason: 'focus stays');
        expect(rig.contentChanges, isEmpty);

        // Control: with the caret on another line the tap follows.
        await rig.focusAt(tester, _at(trans, 'Plain'));
        await _tap(tester, _over(tester, rig, _day));
        expect(_top(rig), _dayNote, reason: 'the control follows');
      },
      variant: _ios,
    );

    testWidgets(
      'a press on the chrome while the field has no focus does not freeze the reveal',
      (tester) async {
        final (rig, _) = await _pump(tester, person);
        await rig.unfocus(tester);
        final start = person.indexOf('[');

        final chrome = await tester.startGesture(const Offset(1, 1));
        await tester.pump();
        await rig.focusAt(tester, start + 5);
        expect(
          rig.drawnStyleAt(tester, start).fontSize,
          isNot(0),
          reason: 'the caret in the link reveals it at once',
        );
        await chrome.up();
        await tester.pump();
      },
      variant: _ios,
    );
  });

  group('heading links', () {
    const url = 'https://example.com/guide';
    const person =
        '## Read [[$_garden]] and [the guide]($url) first\n'
        '\n';
    final wiki = person.indexOf('[[');
    final wikiEnd = person.indexOf(']]') + 2;
    final link = person.indexOf('[the');
    final linkEnd = person.indexOf(')') + 1;

    testWidgets(
      'a tap on a hidden link in a heading follows while the caret is elsewhere on the heading line',
      (tester) async {
        final (rig, opener) = await _pump(tester, person);
        final caret = _at(person, 'first') + 2;

        await rig.focusAt(tester, caret);
        for (final at in [wiki, link]) {
          expect(
            rig.drawnStyleAt(tester, at).fontSize,
            0,
            reason: 'the heading line is revealed, its links still hide',
          );
        }
        final before = rig.editor.fieldSelection(tester);
        await _tap(tester, _over(tester, rig, 'guide'));
        expect(opener.opened, [url], reason: 'the URL followed');
        expect(rig.editor.fieldSelection(tester), before, reason: 'no caret');
        expect(_top(rig), isNull);

        await rig.focusAt(tester, caret);
        await _tap(tester, _over(tester, rig, 'Garden'));
        expect(_top(rig), _gardenNote, reason: 'the wikilink followed');
        expect(rig.contentChanges, isEmpty, reason: 'D17: 0 content edits');
      },
      variant: _ios,
    );

    testWidgets(
      'a tap on a link in a heading with the caret in it places the caret and follows nothing',
      (tester) async {
        final (rig, opener) = await _pump(tester, person);

        for (final (caret, needle, start, end) in [
          (link + 5, 'guide', link, linkEnd),
          (wiki + 4, 'Garden', wiki, wikiEnd),
        ]) {
          await rig.focusAt(tester, caret);
          expect(
            rig.drawnStyleAt(tester, start).fontSize,
            isNot(0),
            reason: '$needle: the caret reveals its link',
          );
          await _tap(tester, _over(tester, rig, needle));
          _expectCaretPlaced(
            tester,
            rig,
            opener,
            start: start,
            end: end,
            what: needle,
          );
        }
        expect(rig.contentChanges, isEmpty);
      },
      variant: _ios,
    );
  });

  group('follow state', () {
    const person =
        'Plan the week\n'
        'See [[Sourdough starter]] and [the plan](https://example.com/plan)\n'
        '\n';

    /// Opens the garden note over Today and goes Back.
    Future<void> openGardenAndBack(
      WidgetTester tester,
      LivePreviewRig rig,
    ) async {
      await rig.editor.selection.open(_gardenNote);
      await settleMobile(tester);
      expect(_top(rig), _gardenNote, reason: 'the garden note is on top');
      await rig.editor.selection.pop();
      await settleMobile(tester);
      expect(_top(rig), isNull, reason: 'back at Today');
    }

    testWidgets(
      'after a followed link Back shows Today with the keyboard down once and the next return to Today focuses the field',
      (tester) async {
        final (rig, _) = await _pump(tester, person);
        await rig.unfocus(tester);

        await _tap(tester, _over(tester, rig, 'Sourdough'));
        expect(_top(rig), wi261TopicNote, reason: 'the link opened');
        await rig.editor.selection.pop();
        await settleMobile(tester);
        expect(rig.field, findsOneWidget, reason: 'Today shows its editor');
        expect(rig.focused(tester), isFalse, reason: 'Back: keyboard down');
        expect(tester.testTextInput.isVisible, isFalse);

        await openGardenAndBack(tester, rig);
        expect(rig.focused(tester), isTrue, reason: 'next return: focused');
        expect(tester.testTextInput.isVisible, isTrue, reason: 'keyboard up');
      },
      variant: _ios,
    );

    testWidgets(
      'a link followed in Today does not keep a later return to Today from focusing the field once the field took the focus',
      (tester) async {
        final (rig, opener) = await _pump(tester, person);
        await rig.unfocus(tester);

        await _tap(tester, _over(tester, rig, 'plan'));
        expect(opener.opened, ['https://example.com/plan']);
        expect(rig.focused(tester), isFalse, reason: 'Done: keyboard down');

        await rig.focusAt(tester, 3);
        expect(rig.focused(tester), isTrue, reason: 'the user took the focus');
        await rig.unfocus(tester);

        await openGardenAndBack(tester, rig);
        expect(rig.focused(tester), isTrue, reason: 'return: focused');
      },
      variant: _ios,
    );
  });
}
