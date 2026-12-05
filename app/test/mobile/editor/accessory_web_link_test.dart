// WI #298 (Spec #296 Req 8-17, L1-L4, L6): the accessory bar's Web link
// button and its "Add web link" dialog, in the Mobile app's editor with the
// keyboard up (B4's rig, B5's accessory rig). The bar holds eight buttons,
// 39x44 at text scale 1.0 or less and 44x44 above it. Web link captures the
// field's selection and opens a dialog with Text and URL pre-filled from
// it; Add writes `[text](url)` through the field's controller in place of
// the captured selection (the current one after a refill), Cancel, a
// barrier tap and a system back change nothing, and a note that became read
// only or is no longer open takes no link. Nothing reads the clipboard.
// Field texts are written with `|` for the caret and `«`/`»` around a
// selection.
import 'dart:async' show unawaited;
import 'dart:ui' show Tristate;

import 'package:flutter/semantics.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:lucide_icons_flutter/lucide_icons.dart';
import 'package:material_ui/material_ui.dart';
import 'package:open_memex_app/src/db.dart' show Note;
import 'package:open_memex_app/src/mobile/editor/accessory_bar.dart';
import 'package:open_memex_app/src/mobile/editor/mobile_editor.dart';
import 'package:open_memex_app/src/mobile/editor/web_link_dialog.dart';
import 'package:open_memex_app/src/state/editor_controller.dart';
import 'package:open_memex_app/src/state/mobile/mobile_selection.dart'
    show MobileTab;
import 'package:open_memex_app/src/state/mobile/note_actions_state.dart';
import 'package:open_memex_app/src/state/tabs_state.dart' show VirtualTodayTab;
import 'package:open_memex_app/src/theme/colors.dart';

import '../../support/font_fetch_hold.dart';
import '../../support/mobile_accessory_rig.dart';
import '../../support/mobile_editor_rig.dart';
import '../../support/mobile_pump.dart';
import '../../support/mobile_shell_rig.dart' show shown;

final _ios = TargetPlatformVariant.only(TargetPlatform.iOS);

/// The top of the iOS keyboard on the iPhone (A1.1).
const _keyboardTop = 844.0 - wi261KeyboardHeight;

/// Today's body saved with person text [person].
String _todaySaved(String person) =>
    '$person<!-- memex:topics -->\n[[Garden plan~about]]\n';

/// [marked] without its markers, and its selection: `|` is a caret, `«`
/// the selection base and `»` its extent.
(String, TextSelection) _parse(String marked) {
  final caret = marked.indexOf('|');
  if (caret >= 0) {
    return (
      marked.replaceFirst('|', ''),
      TextSelection.collapsed(offset: caret),
    );
  }
  final base = marked.indexOf('«');
  final extent = marked.indexOf('»');
  expect(base, greaterThanOrEqualTo(0), reason: 'marked "$marked"');
  expect(extent, greaterThanOrEqualTo(0), reason: 'marked "$marked"');
  // Each offset counts the other marker only when that one comes first.
  return (
    marked.replaceFirst('«', '').replaceFirst('»', ''),
    TextSelection(
      baseOffset: extent < base ? base - 1 : base,
      extentOffset: base < extent ? extent - 1 : extent,
    ),
  );
}

/// The Mobile app's Today editor with the keyboard up, its field holding
/// [marked] (typed, then the selection moved).
Future<EditorRig> _editorWith(
  WidgetTester tester,
  String marked, {
  double? textScale,
  List<Override> overrides = const [],
}) async {
  final rig = await pumpAccessoryEditor(
    tester,
    textScale: textScale,
    overrides: overrides,
  );
  final (text, selection) = _parse(marked);
  await wi262Type(tester, rig, text);
  await wi262Select(tester, rig, selection);
  expect(wi262Field(tester, rig), wi262Mark(text, selection));
  return rig;
}

/// Types [marked] into the editor field and selects what it marks.
Future<void> _typeAndSelect(
  WidgetTester tester,
  EditorRig rig,
  String marked,
) async {
  final (text, selection) = _parse(marked);
  await wi262Type(tester, rig, text);
  await wi262Select(tester, rig, selection);
}

/// The dialog (Key `mobile-web-link-dialog`): it holds the title, both
/// fields and both buttons.
Finder _dialog() => find.byKey(mobileWebLinkDialogKey);

/// The dialog's visible surface: the nearest Material around its title.
Finder _surface() => find
    .ancestor(
      of: find.descendant(of: _dialog(), matching: find.text('Add web link')),
      matching: find.byType(Material),
    )
    .first;

/// The one EditableText of the dialog field [key].
Finder _editable(Key key) => find.descendant(
  of: find.byKey(key),
  matching: find.byType(EditableText),
  matchRoot: true,
);

EditableText _field(WidgetTester tester, Key key) {
  expect(_editable(key), findsOneWidget, reason: 'one field $key');
  return tester.widget<EditableText>(_editable(key));
}

String _textOf(WidgetTester tester, Key key) =>
    _field(tester, key).controller.text;

bool _focused(WidgetTester tester, Key key) =>
    _field(tester, key).focusNode.hasFocus;

/// Taps Web link and expects the dialog up.
Future<void> _open(WidgetTester tester) async {
  await wi262Tap(tester, wi262WebLinkKey);
  expect(_dialog(), findsOneWidget, reason: 'the dialog is up');
  expect(shown(_surface()), findsOneWidget, reason: 'its surface is shown');
}

/// Types [text] into the dialog field [key], as the keyboard does.
Future<void> _fill(WidgetTester tester, Key key, String text) async {
  await tester.enterText(_editable(key), text);
  await settleMobile(tester);
}

/// Taps Add (shown) and lets the dialog close.
Future<void> _add(WidgetTester tester) async {
  final add = shown(find.byKey(mobileWebLinkAddKey));
  expect(add, findsOneWidget, reason: 'Add is shown');
  await tester.tap(add);
  await settleMobile(tester);
}

/// Return on the soft keyboard in the dialog field [key] (focused): the
/// field's own input action.
Future<void> _return(WidgetTester tester, Key key) async {
  expect(_focused(tester, key), isTrue, reason: '$key holds the focus');
  final action = _field(tester, key).textInputAction ?? TextInputAction.done;
  await tester.testTextInput.receiveAction(action);
  await settleMobile(tester);
}

/// The semantics nodes [test] matches.
List<SemanticsNode> _nodes(bool Function(SemanticsData data) test) => find
    .semantics
    .byPredicate((node) => test(node.getSemanticsData()))
    .evaluate()
    .toList();

/// The button semantics node labelled exactly [label] in the dialog.
SemanticsNode _button(String label) {
  final nodes = _nodes((d) => d.flagsCollection.isButton && d.label == label);
  expect(nodes, isNotEmpty, reason: 'a button labelled "$label"');
  return nodes.first;
}

/// The scrollable that scrolls the bar sideways.
ScrollPosition _barScroll(WidgetTester tester) => tester
    .state<ScrollableState>(
      find
          .ancestor(
            of: find.byType(AccessoryBar),
            matching: find.byType(Scrollable),
          )
          .first,
    )
    .position;

/// Records every platform-channel method call (the clipboard's included).
List<String> _recordPlatformCalls(WidgetTester tester) {
  final calls = <String>[];
  final messenger = tester.binding.defaultBinaryMessenger;
  messenger.setMockMethodCallHandler(SystemChannels.platform, (call) async {
    calls.add(call.method);
    if (call.method == 'Clipboard.hasStrings') return {'value': true};
    if (call.method == 'Clipboard.getData') {
      return {'text': 'https://example.com/pasted'};
    }
    return null;
  });
  addTearDown(
    () => messenger.setMockMethodCallHandler(SystemChannels.platform, null),
  );
  return calls;
}

void main() {
  holdFontFetches();

  wi298UseShippedFonts();

  group('AC6 the Web link button', () {
    testWidgets(
      'Web link sits second in the bar with its key label and the Lucide link icon',
      (tester) async {
        final semantics = tester.ensureSemantics();
        await pumpAccessoryEditor(tester);
        final button = shown(find.byKey(wi262WebLinkKey));
        expect(button, findsOneWidget);
        final link = tester.getRect(shown(find.byKey(wi262LinkKey)));
        final tag = tester.getRect(shown(find.byKey(wi262TagKey)));
        final box = tester.getRect(button);
        expect(box.left, closeTo(link.right, 0.5), reason: 'after [[');
        expect(tag.left, closeTo(box.right, 0.5), reason: 'before #');

        final node = tester.getSemantics(button);
        expect(
          node,
          isSemantics(label: 'Web link', isButton: true, hasTapAction: true),
        );
        expect(node.childrenCount, 0, reason: 'one VoiceOver leaf');

        final icon = find.descendant(of: button, matching: find.byType(Icon));
        expect(icon, findsOneWidget);
        expect(tester.widget<Icon>(icon).icon, LucideIcons.link);
        final glyph = tester
            .widget<RichText>(
              find.descendant(of: icon, matching: find.byType(RichText)),
            )
            .text
            .style!;
        expect(glyph.fontSize, 22);
        expect(glyph.color, OmColors.fg0);
        semantics.dispose();
      },
      variant: _ios,
    );

    testWidgets('the VoiceOver tap on Web link opens the dialog', (
      tester,
    ) async {
      final semantics = tester.ensureSemantics();
      await _editorWith(tester, 'Buy flour|');
      final node = tester.getSemantics(shown(find.byKey(wi262WebLinkKey)));
      node.owner!.performAction(node.id, SemanticsAction.tap);
      await settleMobile(tester);
      expect(shown(_surface()), findsOneWidget);
      semantics.dispose();
    }, variant: _ios);
  });

  group('AC7 39 point buttons at text scale 1', () {
    for (final (name, scale) in [
      (
        'at text scale 1 on a 390 point phone all eight buttons are 39 by 44 and fit beside Done',
        1.0,
      ),
      (
        'below text scale 1 all eight buttons stay 39 by 44 and fit beside Done',
        0.85,
      ),
    ]) {
      testWidgets(name, (tester) async {
        await pumpAccessoryEditor(tester, textScale: scale);
        expect(tester.takeException(), isNull);
        final done = tester.getRect(shown(find.byKey(mobileEditorDoneKey)));
        expect(done.right, closeTo(390, 1), reason: 'Done at the trailing end');
        expect(wi262Buttons, hasLength(8));
        Rect? previous;
        for (final (key, label) in wi262Buttons) {
          final button = shown(find.byKey(key));
          expect(button, findsOneWidget, reason: '$label is fully shown');
          final box = tester.getRect(button);
          expect(box.width, closeTo(39, 0.5), reason: label);
          expect(box.height, closeTo(44, 0.5), reason: label);
          expect(
            box.left,
            closeTo(previous?.right ?? 2, 0.5),
            reason: 'from x=2 with no gap: $label',
          );
          expect(box.left, greaterThanOrEqualTo(0), reason: label);
          expect(
            box.right,
            lessThanOrEqualTo(done.left + 0.5),
            reason: '$label is left of Done',
          );
          previous = box;
        }
        // Spec #327 R21, R22 (#333): the ninth button, Table, hangs 2 + 9 x
        // 39 + 2 = 355 wide past B5's eight, so the bar scrolls by exactly
        // what overhangs Done; B5's eight stay put and fit.
        expect(
          _barScroll(tester).maxScrollExtent,
          closeTo(355 - done.left, 0.5),
          reason: 'only the Table button overhangs Done',
        );
      }, variant: _ios);
    }
  });

  group('AC8 44 point buttons above text scale 1', () {
    for (final (name, scale) in [
      (
        'at text scale 1.3 every bar button is 44 by 44 and the bar scrolls beside a pinned Done',
        1.3,
      ),
      (
        'at text scale 2 every bar button is 44 by 44 and the bar scrolls beside a pinned Done',
        2.0,
      ),
      (
        'just above text scale 1 every bar button is 44 by 44 and the bar scrolls',
        1.05,
      ),
    ]) {
      testWidgets(name, (tester) async {
        await pumpAccessoryEditor(tester, textScale: scale);
        expect(tester.takeException(), isNull);
        final scroll = _barScroll(tester);
        expect(scroll.maxScrollExtent, greaterThan(0), reason: 'it scrolls');
        for (final (key, label) in wi262Buttons) {
          expect(find.byKey(key), findsOneWidget, reason: label);
          await tester.ensureVisible(find.byKey(key));
          await tester.pump();
          final button = shown(find.byKey(key));
          expect(button, findsOneWidget, reason: '$label can be reached');
          final size = tester.getSize(button);
          expect(size.width, closeTo(44, 0.5), reason: label);
          expect(size.height, closeTo(44, 0.5), reason: label);
          expect(
            tester.getRect(shown(find.byKey(mobileEditorDoneKey))).right,
            closeTo(390, 1),
            reason: 'Done stays pinned: $label',
          );
        }
        expect(scroll.pixels, greaterThan(0), reason: 'scrolled to the end');
        expect(tester.takeException(), isNull);
      }, variant: _ios);
    }
  });

  group('AC9 the dialog and its pre-fill', () {
    testWidgets(
      'tapping Web link with a caret opens Add web link with both fields empty and Text focused',
      (tester) async {
        await _editorWith(tester, 'Buy flour| today\n');
        await _open(tester);
        for (final label in ['Add web link', 'Text', 'URL', 'Cancel', 'Add']) {
          expect(
            find.descendant(of: _dialog(), matching: find.text(label)),
            findsWidgets,
            reason: '"$label" in the dialog',
          );
        }
        expect(
          find.descendant(
            of: find.byKey(mobileWebLinkCancelKey),
            matching: find.text('Cancel'),
          ),
          findsOneWidget,
        );
        expect(
          find.descendant(
            of: find.byKey(mobileWebLinkAddKey),
            matching: find.text('Add'),
          ),
          findsOneWidget,
        );
        expect(_textOf(tester, mobileWebLinkTextFieldKey), '');
        expect(_textOf(tester, mobileWebLinkUrlFieldKey), '');
        expect(_focused(tester, mobileWebLinkTextFieldKey), isTrue);
        expect(_focused(tester, mobileWebLinkUrlFieldKey), isFalse);
      },
      variant: _ios,
    );

    testWidgets(
      'tapping Web link over selected words pre-fills Text and focuses URL',
      (tester) async {
        await _editorWith(tester, '- Buy «sourdough\nflour» today\n');
        await _open(tester);
        expect(_textOf(tester, mobileWebLinkTextFieldKey), 'sourdough flour');
        expect(_textOf(tester, mobileWebLinkUrlFieldKey), '');
        expect(_focused(tester, mobileWebLinkUrlFieldKey), isTrue);
        expect(_focused(tester, mobileWebLinkTextFieldKey), isFalse);
      },
      variant: _ios,
    );

    testWidgets(
      'tapping Web link over a selected URL pre-fills URL and focuses URL',
      (tester) async {
        await _editorWith(tester, 'See « https://example.com/docs »today\n');
        await _open(tester);
        expect(_textOf(tester, mobileWebLinkTextFieldKey), '');
        expect(
          _textOf(tester, mobileWebLinkUrlFieldKey),
          'https://example.com/docs',
        );
        expect(_focused(tester, mobileWebLinkUrlFieldKey), isTrue);
        expect(_focused(tester, mobileWebLinkTextFieldKey), isFalse);
      },
      variant: _ios,
    );
  });

  group('AC10 Add, Return and the URL keyboard', () {
    testWidgets(
      'Add is disabled while the trimmed URL is blank and enabled once it holds a URL',
      (tester) async {
        final semantics = tester.ensureSemantics();
        final rig = await _editorWith(tester, 'Buy «flour» today\n');
        await _open(tester);

        var add = _button('Add').getSemanticsData();
        expect(
          add.flagsCollection.isEnabled,
          Tristate.isFalse,
          reason: 'no URL',
        );
        expect(add.hasAction(SemanticsAction.tap), isFalse);
        await tester.tap(find.byKey(mobileWebLinkAddKey), warnIfMissed: false);
        await settleMobile(tester);
        expect(shown(_surface()), findsOneWidget, reason: 'Add did nothing');

        await _fill(tester, mobileWebLinkUrlFieldKey, '   ');
        add = _button('Add').getSemanticsData();
        expect(
          add.flagsCollection.isEnabled,
          Tristate.isFalse,
          reason: 'blank',
        );
        await tester.tap(find.byKey(mobileWebLinkAddKey), warnIfMissed: false);
        await settleMobile(tester);
        expect(shown(_surface()), findsOneWidget, reason: 'Add did nothing');
        expect(wi262Field(tester, rig), 'Buy «flour» today\n');

        await _fill(tester, mobileWebLinkUrlFieldKey, ' example.com ');
        add = _button('Add').getSemanticsData();
        expect(add.flagsCollection.isEnabled, isNot(Tristate.isFalse));
        expect(add.hasAction(SemanticsAction.tap), isTrue, reason: 'enabled');

        await _add(tester);
        expect(_dialog(), findsNothing);
        expect(
          wi262Field(tester, rig),
          'Buy [flour](https://example.com)| today\n',
        );
        semantics.dispose();
      },
      variant: _ios,
    );

    testWidgets('Return in Text moves the focus to URL', (tester) async {
      final rig = await _editorWith(tester, 'Buy flour| today\n');
      await _open(tester);
      await _fill(tester, mobileWebLinkTextFieldKey, 'flour');

      await _return(tester, mobileWebLinkTextFieldKey);

      expect(shown(_surface()), findsOneWidget, reason: 'still open');
      expect(_focused(tester, mobileWebLinkUrlFieldKey), isTrue);
      expect(_focused(tester, mobileWebLinkTextFieldKey), isFalse);
      expect(_textOf(tester, mobileWebLinkTextFieldKey), 'flour');
      expect(wi262Field(tester, rig), 'Buy flour| today\n');
    }, variant: _ios);

    testWidgets('Return in URL adds the link when Add is enabled', (
      tester,
    ) async {
      final rig = await _editorWith(tester, 'Buy «flour» today\n');
      await _open(tester);
      await _fill(tester, mobileWebLinkUrlFieldKey, 'example.com/flour');

      await _return(tester, mobileWebLinkUrlFieldKey);

      expect(_dialog(), findsNothing);
      expect(
        wi262Field(tester, rig),
        'Buy [flour](https://example.com/flour)| today\n',
      );
      expect(wi262FieldFocused(tester), isTrue);
    }, variant: _ios);

    testWidgets(
      'Return in a blank URL adds nothing and keeps the dialog open',
      (tester) async {
        final rig = await _editorWith(tester, 'Buy «flour» today\n');
        await _open(tester);
        await _fill(tester, mobileWebLinkUrlFieldKey, '  ');

        await _return(tester, mobileWebLinkUrlFieldKey);

        expect(shown(_surface()), findsOneWidget);
        expect(wi262Field(tester, rig), 'Buy «flour» today\n');
      },
      variant: _ios,
    );

    testWidgets(
      'the URL field uses the URL keyboard with autocorrect and smart punctuation off',
      (tester) async {
        await _editorWith(tester, 'Buy flour|');
        await _open(tester);
        final url = _field(tester, mobileWebLinkUrlFieldKey);
        expect(url.keyboardType, TextInputType.url);
        expect(url.autocorrect, isFalse);
        expect(url.smartDashesType, SmartDashesType.disabled);
        expect(url.smartQuotesType, SmartQuotesType.disabled);
        final text = _field(tester, mobileWebLinkTextFieldKey);
        expect(text.keyboardType, TextInputType.text, reason: 'default');
      },
      variant: _ios,
    );
  });

  group('AC11 Add inserts the link', () {
    testWidgets(
      'Add replaces the selected words with the link and puts the caret after it',
      (tester) async {
        final rig = await _editorWith(tester, 'Buy «flour» today\n');
        await _open(tester);
        await _fill(tester, mobileWebLinkUrlFieldKey, 'example.com/flour');

        await _add(tester);

        expect(_dialog(), findsNothing);
        expect(
          wi262Field(tester, rig),
          'Buy [flour](https://example.com/flour)| today\n',
        );
        expect(wi262FieldFocused(tester), isTrue, reason: 'focus is back');
      },
      variant: _ios,
    );

    testWidgets(
      'Add at a caret inserts the link there and puts the caret after it',
      (tester) async {
        final rig = await _editorWith(tester, 'Buy | today\n');
        await _open(tester);
        await _fill(tester, mobileWebLinkTextFieldKey, 'Open Memex docs');
        await _fill(tester, mobileWebLinkUrlFieldKey, 'example.com/docs (v2)');

        await _add(tester);

        expect(
          wi262Field(tester, rig),
          'Buy [Open Memex docs](https://example.com/docs%20%28v2%29)| today\n',
        );
        expect(wi262FieldFocused(tester), isTrue, reason: 'focus is back');
      },
      variant: _ios,
    );

    testWidgets('Add with blank Text uses the URL as the link text', (
      tester,
    ) async {
      final rig = await _editorWith(tester, 'See | today\n');
      await _open(tester);
      await _fill(tester, mobileWebLinkTextFieldKey, '   ');
      await _fill(tester, mobileWebLinkUrlFieldKey, 'example.com');

      await _add(tester);

      expect(
        wi262Field(tester, rig),
        'See [https://example.com](https://example.com)| today\n',
      );
    }, variant: _ios);

    testWidgets('Add is one change of the field and one save of the note', (
      tester,
    ) async {
      final rig = await _editorWith(tester, 'Buy «flour» today\n');
      await rig.advance(tester, const Duration(seconds: 3));
      expect(rig.savedBodies(wi261TodayNote), [
        _todaySaved('Buy flour today\n'),
      ]);
      await _open(tester);
      await _fill(tester, mobileWebLinkUrlFieldKey, 'example.com/flour');

      final field = wi262Controller(tester);
      var last = field.text;
      final texts = <String>[];
      void listen() {
        if (field.text == last) return;
        last = field.text;
        texts.add(last);
      }

      field.addListener(listen);
      await _add(tester);
      field.removeListener(listen);

      const linked = 'Buy [flour](https://example.com/flour) today\n';
      expect(texts, [linked], reason: 'one change of the field text');
      await rig.advance(tester, const Duration(milliseconds: 499));
      expect(rig.patches(wi261TodayNote), hasLength(1), reason: '499 ms');
      await rig.advance(tester, const Duration(milliseconds: 1));
      expect(rig.savedBodies(wi261TodayNote), [
        _todaySaved('Buy flour today\n'),
        _todaySaved(linked),
      ]);
      await rig.advance(tester, const Duration(seconds: 3));
      expect(rig.patches(wi261TodayNote), hasLength(2), reason: 'once');
    }, variant: _ios);

    testWidgets('two taps on Add in the same frame add one link', (
      tester,
    ) async {
      final rig = await _editorWith(tester, 'Buy «flour» today\n');
      await _open(tester);
      await _fill(tester, mobileWebLinkUrlFieldKey, 'example.com/flour');

      // Both taps land at Add before a frame runs.
      final add = tester.getCenter(shown(find.byKey(mobileWebLinkAddKey)));
      await tester.tapAt(add);
      await tester.tapAt(add);
      await settleMobile(tester);

      expect(_dialog(), findsNothing);
      expect(
        shown(find.byKey(mobileEditorFieldKey)),
        findsOneWidget,
        reason: 'the editor is still open',
      );
      expect(
        wi262Field(tester, rig),
        'Buy [flour](https://example.com/flour)| today\n',
      );
    }, variant: _ios);

    testWidgets(
      'with the note text unchanged Add replaces the selection captured at the tap',
      (tester) async {
        final rig = await _editorWith(tester, 'Buy «flour» today\n');
        await _open(tester);
        // The field's selection moves while the dialog holds the focus; its
        // text does not change.
        wi262Controller(tester).selection = const TextSelection.collapsed(
          offset: 0,
        );
        await settleMobile(tester);
        await _fill(tester, mobileWebLinkUrlFieldKey, 'example.com/flour');

        await _add(tester);

        expect(
          wi262Field(tester, rig),
          'Buy [flour](https://example.com/flour)| today\n',
        );
      },
      variant: _ios,
    );

    testWidgets(
      'Add still inserts the link after the bar left the tree while the dialog was open',
      (tester) async {
        final rig = await _editorWith(tester, 'Buy «flour» today\n');
        await rig.advance(tester, const Duration(seconds: 3));
        await _open(tester);
        await rig.keyboardDown(tester);
        expect(find.byType(AccessoryBar), findsNothing, reason: 'bar gone');
        await _fill(tester, mobileWebLinkUrlFieldKey, 'example.com/flour');

        await _add(tester);

        const linked = 'Buy [flour](https://example.com/flour) today\n';
        expect(wi262Controller(tester).text, linked);
        await rig.advance(tester, const Duration(seconds: 3));
        expect(rig.savedBodies(wi261TodayNote).last, _todaySaved(linked));
      },
      variant: _ios,
    );
  });

  group('AC12 Cancel barrier and back change nothing', () {
    for (final (name, dismiss)
        in <(String, Future<void> Function(WidgetTester))>[
          (
            'Cancel closes the dialog with the note text and selection unchanged',
            (tester) async {
              await tester.tap(shown(find.byKey(mobileWebLinkCancelKey)));
            },
          ),
          (
            'a barrier tap closes the dialog with the note text and selection unchanged',
            (tester) async {
              final dialog = tester.getRect(_surface());
              expect(
                dialog.top,
                greaterThan(40),
                reason: 'room above the dialog',
              );
              await tester.tapAt(const Offset(4, 20));
            },
          ),
          (
            'a system back closes the dialog with the note text and selection unchanged',
            (tester) async {
              await tester.binding.handlePopRoute();
            },
          ),
        ]) {
      testWidgets(name, (tester) async {
        final rig = await _editorWith(tester, 'Buy «flour» today\n');
        await rig.advance(tester, const Duration(seconds: 3));
        final saves = rig.patches(wi261TodayNote).length;
        await _open(tester);
        await _fill(tester, mobileWebLinkTextFieldKey, 'Flour');
        await _fill(tester, mobileWebLinkUrlFieldKey, 'example.com/flour');

        await dismiss(tester);
        await settleMobile(tester);

        expect(_dialog(), findsNothing, reason: 'closed');
        expect(
          shown(find.byKey(mobileEditorFieldKey)),
          findsOneWidget,
          reason: 'the editor is still open',
        );
        expect(wi262Field(tester, rig), 'Buy «flour» today\n');
        expect(wi262FieldFocused(tester), isTrue, reason: 'focus is back');
        await rig.advance(tester, const Duration(seconds: 3));
        expect(rig.patches(wi261TodayNote), hasLength(saves), reason: 'none');
      }, variant: _ios);
    }
  });

  group('AC13 a refill while the dialog is open', () {
    testWidgets(
      'after a refill while the dialog is open Add inserts at the current selection',
      (tester) async {
        final rig = await _editorWith(tester, 'Buy «flour» today\n');
        await _open(tester);
        // A refill (the note changed elsewhere) while the dialog is open.
        wi262Controller(tester).value = const TextEditingValue(
          text: 'Feed the starter\nBuy flour today\n',
          selection: TextSelection.collapsed(offset: 9),
        );
        await settleMobile(tester);
        await _fill(tester, mobileWebLinkUrlFieldKey, 'example.com/flour');

        await _add(tester);

        expect(
          wi262Field(tester, rig),
          'Feed the [flour](https://example.com/flour)|starter\n'
          'Buy flour today\n',
        );
      },
      variant: _ios,
    );
  });

  group('AC14 a note that changed under the dialog takes no link', () {
    testWidgets(
      'when the note became read only while the dialog was open Add closes it and changes nothing',
      (tester) async {
        final rig = await _editorWith(tester, 'Buy «flour» today\n');
        await rig.advance(tester, const Duration(seconds: 3));
        final saves = rig.patches(wi261TodayNote).length;
        await _open(tester);
        await _fill(tester, mobileWebLinkUrlFieldKey, 'example.com/flour');
        rig.read(mobileDeletedNotesProvider.notifier).state = {wi261TodayNote};
        await settleMobile(tester);
        expect(rig.read(mobileEditorReadOnlyProvider(wi261TodayNote)), isTrue);

        await _add(tester);

        expect(_dialog(), findsNothing, reason: 'closed');
        expect(wi262Controller(tester).text, 'Buy flour today\n');
        await rig.advance(tester, const Duration(seconds: 3));
        expect(rig.patches(wi261TodayNote), hasLength(saves), reason: 'none');
      },
      variant: _ios,
    );

    testWidgets(
      'when another note opened while the dialog was open Add closes it and changes nothing',
      (tester) async {
        final rig = await _editorWith(tester, 'Buy «flour» today\n');
        await rig.advance(tester, const Duration(seconds: 3));
        final field = wi262Controller(tester);
        await _open(tester);
        await _fill(tester, mobileWebLinkUrlFieldKey, 'example.com/flour');
        rig
            .read(editorControllerProvider.notifier)
            .loadNote(
              Note(
                id: wi261TopicNote,
                title: wi261TopicTitle,
                contentMd: wi261TopicBody,
                frontmatter: '{"role":"topic"}',
                version: 1,
                createdAt: 1794000000000,
                updatedAt: 1795000000000,
                tags: const [],
              ),
            );
        await settleMobile(tester);

        await _add(tester);

        expect(_dialog(), findsNothing, reason: 'closed');
        expect(field.text, 'Buy flour today\n');
        await rig.advance(tester, const Duration(seconds: 3));
        for (final body in [
          ...rig.savedBodies(wi261TodayNote),
          ...rig.savedBodies(wi261TopicNote),
        ]) {
          expect(body, isNot(contains('example.com')), reason: 'no link sent');
        }
      },
      variant: _ios,
    );
  });

  group('AC15 the dialog above the keyboard and at 200 percent text', () {
    testWidgets('the dialog sits fully above the keyboard', (tester) async {
      await _editorWith(tester, 'Buy «flour» today\n');
      await _open(tester);
      final dialog = tester.getRect(_surface());
      expect(dialog.top, greaterThanOrEqualTo(0));
      expect(dialog.bottom, lessThanOrEqualTo(_keyboardTop + 0.5));
      for (final key in [
        mobileWebLinkTextFieldKey,
        mobileWebLinkUrlFieldKey,
        mobileWebLinkCancelKey,
        mobileWebLinkAddKey,
      ]) {
        expect(shown(find.byKey(key)), findsOneWidget, reason: '$key shown');
        expect(
          tester.getRect(find.byKey(key)).bottom,
          lessThanOrEqualTo(_keyboardTop + 0.5),
          reason: '$key above the keyboard',
        );
      }
    }, variant: _ios);

    testWidgets(
      'at 200 percent text the dialog content scrolls above the keyboard without overflow',
      (tester) async {
        final rig = await _editorWith(
          tester,
          'Buy «flour» today\n',
          textScale: 2.0,
        );
        await _open(tester);
        expect(tester.takeException(), isNull);
        final dialog = tester.getRect(_surface());
        expect(dialog.top, greaterThanOrEqualTo(0));
        expect(dialog.bottom, lessThanOrEqualTo(_keyboardTop + 0.5));
        expect(
          find.descendant(of: _dialog(), matching: find.byType(Scrollable)),
          findsWidgets,
          reason: 'its content scrolls',
        );

        await _fill(tester, mobileWebLinkUrlFieldKey, 'example.com/flour');
        await tester.ensureVisible(find.byKey(mobileWebLinkAddKey));
        await tester.pump();
        await _add(tester);
        expect(tester.takeException(), isNull);
        expect(
          wi262Field(tester, rig),
          'Buy [flour](https://example.com/flour)| today\n',
        );
      },
      variant: _ios,
    );

    testWidgets(
      'at 200 percent text over a tall keyboard the dialog scrolls instead of overflowing',
      (tester) async {
        // The bar alone over a field (the editor's own column has no room
        // for its header over a 520 keyboard at 200% text).
        final controller = TextEditingController(text: 'Buy flour today\n');
        addTearDown(controller.dispose);
        controller.selection = const TextSelection(
          baseOffset: 4,
          extentOffset: 9,
        );
        await pumpBareBar(
          tester,
          controller: controller,
          onAddPhoto: () {},
          textScale: 2.0,
        );
        tester.view.viewInsets = const FakeViewPadding(bottom: 520);
        await settleMobile(tester);
        expect(tester.takeException(), isNull, reason: 'the page fits');

        await _open(tester);

        expect(tester.takeException(), isNull, reason: 'no overflow');
        final dialog = tester.getRect(_surface());
        expect(dialog.top, greaterThanOrEqualTo(0));
        expect(dialog.bottom, lessThanOrEqualTo(844 - 520 + 0.5));
        final scroll = tester.state<ScrollableState>(
          find
              .descendant(of: _dialog(), matching: find.byType(Scrollable))
              .first,
        );
        expect(scroll.position.maxScrollExtent, greaterThan(0));
        for (final key in [
          mobileWebLinkTextFieldKey,
          mobileWebLinkUrlFieldKey,
          mobileWebLinkCancelKey,
          mobileWebLinkAddKey,
        ]) {
          await tester.ensureVisible(find.byKey(key));
          await tester.pump();
          expect(shown(find.byKey(key)), findsOneWidget, reason: '$key');
          expect(
            tester.getRect(find.byKey(key)).bottom,
            lessThanOrEqualTo(844 - 520 + 0.5),
            reason: '$key above the keyboard',
          );
        }
        expect(tester.takeException(), isNull);
      },
      variant: _ios,
    );
  });

  group('AC16 dialog semantics', () {
    testWidgets(
      'VoiceOver reads Add web link as a header and the fields as Text and URL',
      (tester) async {
        final semantics = tester.ensureSemantics();
        await _editorWith(tester, 'Buy «flour» today\n');
        await _open(tester);

        expect(
          _nodes(
            (d) => d.label == 'Add web link' && d.flagsCollection.isHeader,
          ),
          hasLength(1),
          reason: 'one header "Add web link"',
        );
        for (final (label, key) in [
          ('Text', mobileWebLinkTextFieldKey),
          ('URL', mobileWebLinkUrlFieldKey),
        ]) {
          final fields = _nodes(
            (d) => d.flagsCollection.isTextField && d.label == label,
          );
          expect(fields, hasLength(1), reason: 'one text field "$label"');
          expect(
            tester.getSemantics(_editable(key)).id,
            fields.single.id,
            reason: '"$label" is the $key field',
          );
        }
        expect(_button('Cancel').getSemanticsData().label, 'Cancel');
        semantics.dispose();
      },
      variant: _ios,
    );
  });

  group('AC9 one dialog at a time from Web link', () {
    testWidgets('two taps on Web link in the same frame open one dialog', (
      tester,
    ) async {
      await _editorWith(tester, 'Buy «flour» today\n');
      final webLink = tester.getCenter(shown(find.byKey(wi262WebLinkKey)));
      await tester.tapAt(webLink);
      await tester.tapAt(webLink);
      await settleMobile(tester);

      expect(_dialog(), findsOneWidget, reason: 'one dialog');
      await tester.tap(shown(find.byKey(mobileWebLinkCancelKey)));
      await settleMobile(tester);
      expect(_dialog(), findsNothing, reason: 'no second dialog below it');
    }, variant: _ios);

    testWidgets('Web link opens a dialog again after the last one closed', (
      tester,
    ) async {
      await _editorWith(tester, 'Buy «flour» today\n');
      await _open(tester);
      await tester.tap(shown(find.byKey(mobileWebLinkCancelKey)));
      await settleMobile(tester);
      expect(_dialog(), findsNothing);

      await _open(tester);
      expect(_textOf(tester, mobileWebLinkTextFieldKey), 'flour');
    }, variant: _ios);
  });

  group('AC14 a virtual Today note that became its Daily note', () {
    /// The Mobile app's Today editor before today's Daily note exists (a
    /// virtual Today note), holding [marked], with the create served.
    Future<EditorRig> virtualToday(WidgetTester tester, String marked) async {
      final (text, _) = _parse(marked);
      final rig = await pumpEditorApp(
        tester,
        todayNote: false,
        setup: (r) =>
            r.serveCreate(wi261CreatedNote, title: wi261Today, body: text),
        overrides: wi262Sources(),
      );
      await rig.keyboardUp(tester);
      await _typeAndSelect(tester, rig, marked);
      expect(
        VirtualTodayTab.dateOf(
          rig.read(editorControllerProvider.notifier).activeNoteId,
        ),
        wi261Today,
        reason: 'the editor holds the virtual Today note',
      );
      return rig;
    }

    testWidgets(
      'Add still inserts the link after Today became its Daily note while the dialog was open',
      (tester) async {
        final rig = await virtualToday(tester, 'Buy «flour» today');
        await _open(tester);
        await _fill(tester, mobileWebLinkUrlFieldKey, 'example.com/flour');
        // The first edit's create lands while the dialog is open.
        await rig.advance(tester, const Duration(milliseconds: 500));
        await rig.advance(tester, const Duration(seconds: 3));
        expect(
          rig.read(editorControllerProvider.notifier).activeNoteId,
          wi261CreatedNote,
          reason: 'Today is the Daily note now',
        );

        await _add(tester);

        expect(
          wi262Field(tester, rig),
          'Buy [flour](https://example.com/flour)| today',
        );
      },
      variant: _ios,
    );

    testWidgets(
      'when another note opened while the dialog was open over a virtual Today note Add closes it and changes nothing',
      (tester) async {
        final rig = await virtualToday(tester, 'Buy «flour» today');
        final field = wi262Controller(tester);
        final before = field.text;
        await _open(tester);
        await _fill(tester, mobileWebLinkUrlFieldKey, 'example.com/flour');
        // The person goes to the Topics tab and opens a topic note while
        // the dialog is up (the Today create is still unsent).
        unawaited(rig.selection.selectTab(MobileTab.topics));
        await settleMobile(tester);
        unawaited(rig.selection.openFromList(wi261TopicNote));
        await settleMobile(tester);
        expect(
          rig.read(editorControllerProvider.notifier).activeNoteId,
          wi261TopicNote,
          reason: 'the topic note is open',
        );

        await _add(tester);

        expect(_dialog(), findsNothing, reason: 'closed');
        expect(field.text, before, reason: 'the old field is unchanged');
        await rig.advance(tester, const Duration(seconds: 3));
        for (final body in [
          ...rig.savedBodies(wi261CreatedNote),
          ...rig.savedBodies(wi261TopicNote),
        ]) {
          expect(body, isNot(contains('example.com')), reason: 'no link sent');
        }
      },
      variant: _ios,
    );

    testWidgets(
      'when that Daily note became read only while the dialog was open Add closes it and changes nothing',
      (tester) async {
        final rig = await virtualToday(tester, 'Buy «flour» today');
        await _open(tester);
        await _fill(tester, mobileWebLinkUrlFieldKey, 'example.com/flour');
        await rig.advance(tester, const Duration(milliseconds: 500));
        await rig.advance(tester, const Duration(seconds: 3));
        rig.read(mobileDeletedNotesProvider.notifier).state = {
          wi261CreatedNote,
        };
        await settleMobile(tester);
        expect(
          rig.read(mobileEditorReadOnlyProvider(wi261CreatedNote)),
          isTrue,
        );

        await _add(tester);

        expect(_dialog(), findsNothing, reason: 'closed');
        expect(wi262Controller(tester).text, 'Buy flour today');
      },
      variant: _ios,
    );
  });

  group('AC11 the focus after the dialog closes', () {
    testWidgets('the field has the focus back after Cancel and after Add', (
      tester,
    ) async {
      await _editorWith(tester, 'Buy «flour» today\n');
      await _open(tester);
      expect(wi262FieldFocused(tester), isFalse, reason: 'the dialog has it');
      await tester.tap(shown(find.byKey(mobileWebLinkCancelKey)));
      await settleMobile(tester);
      expect(wi262FieldFocused(tester), isTrue, reason: 'after Cancel');

      await _open(tester);
      await _fill(tester, mobileWebLinkUrlFieldKey, 'example.com/flour');
      await _add(tester);
      expect(wi262FieldFocused(tester), isTrue, reason: 'after Add');
    }, variant: _ios);

    testWidgets(
      'a field that did not have the focus at the tap does not take it when the dialog closes',
      (tester) async {
        final controller = TextEditingController(text: 'Buy flour today');
        addTearDown(controller.dispose);
        await pumpBareBar(tester, controller: controller, onAddPhoto: () {});
        await tester.tap(shown(find.byKey(wi262WebLinkKey)));
        await settleMobile(tester);
        expect(_dialog(), findsOneWidget);

        await tester.tap(shown(find.byKey(mobileWebLinkCancelKey)));
        await settleMobile(tester);

        expect(_dialog(), findsNothing);
        expect(tester.takeException(), isNull);
        final field = tester.widget<EditableText>(find.byType(EditableText));
        expect(field.focusNode.hasFocus, isFalse, reason: 'not focused');
        expect(controller.text, 'Buy flour today');
      },
      variant: _ios,
    );
  });

  group('AC11 a field selection that is not valid', () {
    testWidgets(
      'a field with no valid selection counts as a caret at its end',
      (tester) async {
        final rig = await _editorWith(tester, 'Buy flour| today\n');
        // A field that holds the focus puts its own caret in place of an
        // invalid selection; the keyboard row stays while it has none.
        FocusManager.instance.primaryFocus!.unfocus();
        await settleMobile(tester);
        expect(wi262FieldFocused(tester), isFalse, reason: 'field unfocused');
        expect(find.byType(AccessoryBar), findsOneWidget, reason: 'bar stays');
        final field = wi262Controller(tester);
        field.value = TextEditingValue(text: field.text);
        expect(field.selection.isValid, isFalse, reason: 'no valid selection');

        await _open(tester);
        expect(_textOf(tester, mobileWebLinkTextFieldKey), '', reason: 'text');
        expect(_textOf(tester, mobileWebLinkUrlFieldKey), '', reason: 'url');
        expect(_focused(tester, mobileWebLinkTextFieldKey), isTrue);
        await _fill(tester, mobileWebLinkUrlFieldKey, 'example.com/flour');

        await _add(tester);

        expect(
          wi262Field(tester, rig),
          'Buy flour today\n'
          '[https://example.com/flour](https://example.com/flour)|',
        );
      },
      variant: _ios,
    );
  });

  group('AC17 no clipboard read', () {
    testWidgets(
      'opening the dialog and adding a link never reads the clipboard',
      (tester) async {
        final calls = _recordPlatformCalls(tester);
        final rig = await _editorWith(tester, 'Buy «flour» today\n');
        await _open(tester);
        expect(_textOf(tester, mobileWebLinkUrlFieldKey), '', reason: 'none');
        await _fill(tester, mobileWebLinkUrlFieldKey, 'example.com/flour');
        await _add(tester);

        expect(
          wi262Field(tester, rig),
          'Buy [flour](https://example.com/flour)| today\n',
        );
        expect(calls, isNot(contains('Clipboard.getData')));
      },
      variant: _ios,
    );
  });
}
