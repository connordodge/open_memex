// WI #262 (B5; board A1.1; pack 262; rulings Q8, Q9, D18, D19): the keyboard
// accessory bar in B4's keyboard-row slot. Left to right: `[[` (the "LINK TO
// NOTE" panel over the desktop's own suggestion model, titles only), `#`
// (the "TAG" panel narrowed by `tagQueryAt`, none in fenced code), checklist
// and bullet (insert, remove or replace the line marker), indent and outdent
// (the desktop's Source-mode list rules) and add photo (once per frame).
// Every edit goes through the field's own controller, so the editor's
// debounced save sends it. The bar shows only with the keyboard up and
// scrolls sideways at 200% text.
import 'dart:math';

import 'package:flutter/rendering.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:lucide_icons_flutter/lucide_icons.dart';
import 'package:material_ui/material_ui.dart';
import 'package:open_memex_app/src/db.dart' show NoteTitle;
import 'package:open_memex_app/src/editor/editor_rows.dart';
import 'package:open_memex_app/src/editor/list_indent.dart';
import 'package:open_memex_app/src/mobile/editor/accessory_bar.dart';
import 'package:open_memex_app/src/mobile/editor/mobile_editor.dart';
import 'package:open_memex_app/src/theme/colors.dart';

import '../../support/font_fetch_hold.dart';
import '../../support/mobile_accessory_rig.dart';
import '../../support/mobile_editor_rig.dart';
import '../../support/mobile_pump.dart';
import '../../support/mobile_shell_rig.dart' show shown;

final _ios = TargetPlatformVariant.only(TargetPlatform.iOS);

/// The top of the keyboard row on the iPhone (A1.1): 844 - 291 - 44.
const _rowTop = 844.0 - wi261KeyboardHeight - 44;

/// Today's body saved with person text [person].
String _todaySaved(String person) =>
    '$person<!-- memex:topics -->\n[[Garden plan~about]]\n';

/// The shown keyboard-row Done.
Finder _done() => shown(find.byKey(mobileEditorDoneKey));

Finder _linkPanel() => find.byKey(wi262LinkPanelKey);
Finder _tagPanel() => find.byKey(wi262TagPanelKey);

/// The tag row showing [name] in the tag panel.
Finder _tagRow(String name) => find.descendant(
  of: _tagPanel(),
  matching: find.byWidgetPredicate(
    (w) => w is RichText && w.text.toPlainText() == name,
  ),
);

/// The tag names the tag panel lists.
Set<String> _tagNames(WidgetTester tester) => {
  for (final name in ['errands', 'baking', 'garden'])
    if (_tagRow(name).evaluate().isNotEmpty) name,
};

/// The widgets under [of] filled [color] (a Container's decoration or a
/// ColoredBox).
Finder _filled(Finder of, Color color) => find.descendant(
  of: of,
  matching: find.byWidgetPredicate((w) {
    if (w is ColoredBox) return w.color == color;
    if (w is! Container) return false;
    final decoration = w.decoration;
    return decoration is BoxDecoration && decoration.color == color;
  }),
);

/// A bare bar over [text] with the caret at [caret] (the end when null).
Future<TextEditingController> _bare(
  WidgetTester tester,
  String text, {
  int? caret,
  TextSelection? selection,
  MobileSize size = MobileSize.iPhone,
  double? barTop,
  double textScale = 1.0,
  VoidCallback? onAddPhoto,
}) async {
  final controller = TextEditingController(text: text);
  addTearDown(controller.dispose);
  controller.selection =
      selection ?? TextSelection.collapsed(offset: caret ?? text.length);
  await pumpBareBar(
    tester,
    controller: controller,
    onAddPhoto: onAddPhoto ?? () {},
    size: size,
    barTop: barTop,
    textScale: textScale,
  );
  return controller;
}

/// The tap handler the panel row [of] holds now, kept to run after the field
/// changes without a frame in between.
VoidCallback _rowOnTap(WidgetTester tester, Finder of) {
  final detectors = [
    ...tester.widgetList<GestureDetector>(
      find.ancestor(of: of, matching: find.byType(GestureDetector)),
    ),
    ...tester.widgetList<GestureDetector>(
      find.descendant(of: of, matching: find.byType(GestureDetector)),
    ),
  ];
  return detectors.firstWhere((g) => g.onTap != null).onTap!;
}

FontWeight _weight(TextStyle style) => style.fontWeight ?? FontWeight.w400;

void main() {
  holdFontFetches();
  // #298: eight 39-wide buttons fit beside "Done" only in the shipped font.
  wi298UseShippedFonts();

  group('AC1 eight buttons', () {
    // TEST-CHANGE (#298, Spec #296 Req 9-10, L4): Web link is the eighth
    // button, second, and at text scale 1.0 every button is 39 wide (was
    // seven buttons, each 44 points square).
    testWidgets(
      'the bar shows eight buttons in the board order each 39 by 44 points',
      (tester) async {
        await pumpAccessoryEditor(tester);
        expect(wi262Buttons, hasLength(8));
        Rect? previous;
        for (final (key, label) in wi262Buttons) {
          final button = shown(find.byKey(key));
          expect(button, findsOneWidget, reason: label);
          final box = tester.getRect(button);
          expect(box.width, closeTo(39, 0.5), reason: label);
          expect(box.height, closeTo(44, 0.5), reason: label);
          if (previous == null) {
            expect(box.left, closeTo(2, 0.5), reason: 'pad h2: $label');
          } else {
            expect(
              box.left,
              closeTo(previous.right, 0.5),
              reason: 'no gap: $label',
            );
            expect(
              box.center.dy,
              closeTo(previous.center.dy, 0.5),
              reason: label,
            );
          }
          previous = box;
        }
      },
      variant: _ios,
    );

    testWidgets('each bar button is one VoiceOver button leaf with its label', (
      tester,
    ) async {
      final semantics = tester.ensureSemantics();
      await pumpAccessoryEditor(tester);
      for (final (key, label) in wi262Buttons) {
        final button = shown(find.byKey(key));
        expect(button, findsOneWidget, reason: label);
        final node = tester.getSemantics(button);
        expect(
          node,
          isSemantics(label: label, isButton: true, hasTapAction: true),
          reason: label,
        );
        expect(node.childrenCount, 0, reason: '$label is a leaf');
      }
      semantics.dispose();
    }, variant: _ios);

    testWidgets('the bar draws the board glyphs and icons in fg0', (
      tester,
    ) async {
      await pumpAccessoryEditor(tester);
      for (final (key, glyph) in [(wi262LinkKey, '[['), (wi262TagKey, '#')]) {
        final style = styleOfText(tester, find.byKey(key), glyph);
        expect(style.fontFamily, contains('JetBrainsMono'), reason: glyph);
        expect(style.fontWeight, FontWeight.w700, reason: glyph);
        expect(style.fontSize, 16, reason: glyph);
        expect(style.color, OmColors.fg0, reason: glyph);
      }
      for (final (key, icon) in [
        (wi262ChecklistKey, LucideIcons.squareCheck),
        (wi262BulletKey, LucideIcons.list),
        (wi262IndentKey, LucideIcons.listIndentIncrease),
        (wi262OutdentKey, LucideIcons.listIndentDecrease),
        (wi262PhotoKey, LucideIcons.image),
      ]) {
        final drawn = find.descendant(
          of: find.byKey(key),
          matching: find.byType(Icon),
        );
        expect(drawn, findsOneWidget, reason: '$key');
        expect(tester.widget<Icon>(drawn).icon, icon, reason: '$key');
        final glyph = tester
            .widget<RichText>(
              find.descendant(of: drawn, matching: find.byType(RichText)),
            )
            .text
            .style!;
        expect(glyph.fontSize, 22, reason: '$key');
        expect(glyph.color, OmColors.fg0, reason: '$key');
      }
    }, variant: _ios);
  });

  group('AC2 link button and panel', () {
    testWidgets(
      'tapping the link button inserts two open brackets at the caret and keeps the field focused',
      (tester) async {
        final rig = await pumpAccessoryEditor(tester);
        await wi262Type(tester, rig, 'Feed the |starter');

        await wi262Tap(tester, wi262LinkKey);

        expect(wi262Field(tester, rig), 'Feed the [[|starter');
        expect(wi262FieldFocused(tester), isTrue, reason: 'keep typing');
      },
      variant: _ios,
    );

    testWidgets(
      'the link button opens the LINK TO NOTE panel with the first 8 titles',
      (tester) async {
        final rig = await pumpAccessoryEditor(tester);
        await wi262Type(tester, rig, 'Feed the |');

        await wi262Tap(tester, wi262LinkKey);

        expect(shown(_linkPanel()), findsOneWidget);
        expect(
          find.descendant(
            of: _linkPanel(),
            matching: find.text('LINK TO NOTE'),
          ),
          findsOneWidget,
        );
        expect(wi262LinkRows(tester), wi262TitleNames.take(8).toList());
      },
      variant: _ios,
    );

    testWidgets(
      'the link panel floats 10 points above the keyboard row at the board size',
      (tester) async {
        final rig = await pumpAccessoryEditor(tester);
        await wi262Type(tester, rig, 'Feed the [[Sou');

        final panel = tester.getRect(_linkPanel());
        expect(panel.left, closeTo(12, 0.5));
        expect(panel.width, closeTo(366, 0.5));
        expect(panel.bottom, closeTo(_rowTop - 10, 0.5));
        final row = tester.getRect(find.byKey(wi262LinkRowKey(0)));
        expect(row.height, closeTo(44, 0.5), reason: 'pack row 44');
      },
      variant: _ios,
    );
  });

  group('AC3 the desktop matches, titles only', () {
    testWidgets(
      'typing Sou lists the fuzzy matches with Sourdough starter first and its matched letters bold',
      (tester) async {
        final rig = await pumpAccessoryEditor(tester);
        await wi262Type(tester, rig, 'Feed the [[Sou');

        expect(wi262LinkRows(tester), [
          'Sourdough starter',
          'Sourdough bake log',
          'Our soup pot',
          'Seed outline',
        ]);

        final first = wi262RunsOf(
          tester,
          find.byKey(wi262LinkRowKey(0)),
          'Sourdough starter',
        );
        for (var i = 0; i < 3; i++) {
          expect(
            _weight(styleAt(first, i)),
            FontWeight.w600,
            reason: 'Sou[$i]',
          );
        }
        for (final i in [3, 10, 16]) {
          expect(_weight(styleAt(first, i)), FontWeight.w400, reason: 'at $i');
        }
        expect(styleAt(first, 5).fontSize, 16);
        expect(styleAt(first, 5).color, OmColors.fg0);

        final substring = wi262RunsOf(
          tester,
          find.byKey(wi262LinkRowKey(2)),
          'Our soup pot',
        );
        for (final i in [4, 5, 6]) {
          expect(_weight(styleAt(substring, i)), FontWeight.w600, reason: '$i');
        }
        for (final i in [0, 3, 7]) {
          expect(_weight(styleAt(substring, i)), FontWeight.w400, reason: '$i');
        }
      },
      variant: _ios,
    );

    testWidgets(
      'a query matching no title hides the panel and shows no create row',
      (tester) async {
        final rig = await pumpAccessoryEditor(tester);
        await wi262Type(tester, rig, 'Feed the [[Sou');
        expect(shown(_linkPanel()), findsOneWidget, reason: 'Sou matches');

        await wi262Type(tester, rig, 'Feed the [[Bakers percentages');

        expect(_linkPanel(), findsNothing);
        expect(find.byKey(wi262LinkRowKey(0)), findsNothing);
        expect(find.textContaining('Create'), findsNothing);
      },
      variant: _ios,
    );

    testWidgets(
      'the link rows show titles only with no kind label body match or create row',
      (tester) async {
        final rig = await pumpAccessoryEditor(tester);
        await wi262Type(tester, rig, 'Feed the [[Sou');

        expect(wi262LinkRows(tester), hasLength(4));
        final panel = wi262TextUnder(tester, _linkPanel());
        expect(
          panel,
          'LINK TO NOTE Sourdough starter Sourdough bake log Our soup pot Seed outline',
        );
        expect(panel, isNot(contains('topic')));
        expect(panel, isNot(contains('in body')));
        expect(panel, isNot(contains('Create')));
      },
      variant: _ios,
    );
  });

  group('AC4 choosing a title', () {
    testWidgets(
      'choosing Sourdough starter completes the wikilink with the caret after the closing brackets',
      (tester) async {
        final rig = await pumpAccessoryEditor(tester);
        await wi262Type(tester, rig, 'Feed the [[Sou|\nOrder bulbs');
        expect(wi262LinkRows(tester).take(1), ['Sourdough starter']);

        await wi262Tap(tester, wi262LinkRowKey(0));

        expect(
          wi262Field(tester, rig),
          'Feed the [[Sourdough starter]]|\nOrder bulbs',
        );
        expect(_linkPanel(), findsNothing, reason: 'the panel closes');
        expect(wi262FieldFocused(tester), isTrue);
      },
      variant: _ios,
    );

    testWidgets(
      'a title choice reads the field at the tap not the last build',
      (tester) async {
        final rig = await pumpAccessoryEditor(tester);
        await wi262Type(tester, rig, 'Feed the [[Sou');
        final row = shown(find.byKey(wi262LinkRowKey(0)));
        expect(row, findsOneWidget);
        final stale = _rowOnTap(tester, row);

        // The field changes after the last build and before the tap lands.
        wi262Controller(tester).value = const TextEditingValue(
          text: 'Hi [[Sou',
          selection: TextSelection.collapsed(offset: 8),
        );
        stale();
        await settleMobile(tester);

        expect(wi262Field(tester, rig), 'Hi [[Sourdough starter]]|');
        expect(tester.takeException(), isNull);
      },
      variant: _ios,
    );
  });

  group('AC5 typed trigger', () {
    testWidgets('typing two open brackets by hand opens the link panel', (
      tester,
    ) async {
      final rig = await pumpAccessoryEditor(tester);
      await wi262Type(tester, rig, 'Feed the ');
      expect(_linkPanel(), findsNothing);

      await wi262Type(tester, rig, 'Feed the [[');

      expect(shown(_linkPanel()), findsOneWidget);
      expect(wi262LinkRows(tester), wi262TitleNames.take(8).toList());
    }, variant: _ios);

    testWidgets(
      'open brackets more than 64 characters before the caret open no panel',
      (tester) async {
        final rig = await pumpAccessoryEditor(tester);
        // A blank query lists the first 8 titles, so spaces keep it open.
        await wi262Type(tester, rig, 'Feed [[${' ' * 62}');
        expect(shown(_linkPanel()), findsOneWidget, reason: '64 back');

        await wi262Type(tester, rig, 'Feed [[${' ' * 63}');

        expect(_linkPanel(), findsNothing, reason: '65 back');
      },
      variant: _ios,
    );

    for (final (name, closed) in [
      ('typing a closing bracket closes the link panel', 'Feed the [[Sou]'),
      ('typing an opening bracket closes the link panel', 'Feed the [[Sou['),
      ('typing a newline closes the link panel', 'Feed the [[Sou\n'),
      ('deleting the open brackets closes the link panel', 'Feed the Sou'),
    ]) {
      testWidgets(name, (tester) async {
        final rig = await pumpAccessoryEditor(tester);
        await wi262Type(tester, rig, 'Feed the [[Sou');
        expect(shown(_linkPanel()), findsOneWidget, reason: 'open first');

        await wi262Type(tester, rig, closed);

        expect(_linkPanel(), findsNothing);
      }, variant: _ios);
    }
  });

  group('AC7 tag button and panel', () {
    testWidgets(
      'tapping the tag button inserts a hash and shows the TAG panel',
      (tester) async {
        final rig = await pumpAccessoryEditor(tester);
        await wi262Type(tester, rig, 'Buy flour |and rye');

        await wi262Tap(tester, wi262TagKey);

        expect(wi262Field(tester, rig), 'Buy flour #|and rye');
        expect(shown(_tagPanel()), findsOneWidget);
        expect(
          find.descendant(of: _tagPanel(), matching: find.text('TAG')),
          findsOneWidget,
        );
        expect(_tagNames(tester), {'errands', 'baking', 'garden'});
        expect(wi262FieldFocused(tester), isTrue);
      },
      variant: _ios,
    );

    testWidgets('the tag query narrows the tag suggestions', (tester) async {
      final rig = await pumpAccessoryEditor(tester);
      await wi262Type(tester, rig, 'Buy flour #err');

      expect(shown(_tagPanel()), findsOneWidget);
      expect(_tagNames(tester), {'errands'});

      await wi262Type(tester, rig, 'Buy flour #zzz');
      expect(_tagPanel(), findsNothing, reason: 'nothing matches');
    }, variant: _ios);

    testWidgets('choosing errands leaves the tag with the caret after it', (
      tester,
    ) async {
      final rig = await pumpAccessoryEditor(tester);
      await wi262Type(tester, rig, 'Buy flour #err');

      expect(shown(_tagRow('errands')), findsOneWidget);
      await tester.tap(shown(_tagRow('errands')));
      await settleMobile(tester);

      expect(wi262Field(tester, rig), 'Buy flour #errands|');
      expect(_tagPanel(), findsNothing, reason: 'the panel closes');
    }, variant: _ios);

    testWidgets('a tag choice reads the field at the tap not the last build', (
      tester,
    ) async {
      final rig = await pumpAccessoryEditor(tester);
      await wi262Type(tester, rig, 'Buy flour #err');
      final row = shown(_tagRow('errands'));
      expect(row, findsOneWidget);
      final stale = _rowOnTap(tester, row);

      // The field changes after the last build and before the tap lands.
      wi262Controller(tester).value = const TextEditingValue(
        text: 'Hi #err',
        selection: TextSelection.collapsed(offset: 7),
      );
      stale();
      await settleMobile(tester);

      expect(wi262Field(tester, rig), 'Hi #errands|');
      expect(tester.takeException(), isNull);
    }, variant: _ios);

    testWidgets('no tag suggestion shows inside a fenced code block', (
      tester,
    ) async {
      final rig = await pumpAccessoryEditor(tester);
      await wi262Type(tester, rig, 'Notes\nBuy flour #err');
      expect(shown(_tagPanel()), findsOneWidget, reason: 'outside a fence');

      await wi262Type(tester, rig, '```\nBuy flour #err');
      expect(_tagPanel(), findsNothing, reason: 'inside a fence');

      await wi262Type(tester, rig, '```\nBuy flour |\n```\n');
      await wi262Tap(tester, wi262TagKey);
      expect(wi262Field(tester, rig), '```\nBuy flour #|\n```\n');
      expect(_tagPanel(), findsNothing, reason: 'the button in a fence');
    }, variant: _ios);
  });

  group('AC8 checklist button', () {
    testWidgets(
      'the checklist button toggles the task marker on the caret line',
      (tester) async {
        final rig = await pumpAccessoryEditor(tester);
        await wi262Type(
          tester,
          rig,
          'Feed the starter\n  Buy| flour\nOrder bulbs',
        );

        await wi262Tap(tester, wi262ChecklistKey);
        expect(
          wi262Field(tester, rig),
          'Feed the starter\n  - [ ] Buy| flour\nOrder bulbs',
        );

        await wi262Tap(tester, wi262ChecklistKey);
        expect(
          wi262Field(tester, rig),
          'Feed the starter\n  Buy| flour\nOrder bulbs',
        );
      },
      variant: _ios,
    );

    testWidgets(
      'the checklist button replaces a numbered marker and starts an empty line',
      (tester) async {
        final rig = await pumpAccessoryEditor(tester);
        await wi262Type(tester, rig, '1. Buy| flour');
        await wi262Tap(tester, wi262ChecklistKey);
        expect(wi262Field(tester, rig), '- [ ] Buy| flour');

        await wi262Type(tester, rig, 'Feed the starter\n|');
        await wi262Tap(tester, wi262ChecklistKey);
        expect(wi262Field(tester, rig), 'Feed the starter\n- [ ] |');
      },
      variant: _ios,
    );
  });

  group('AC9 bullet button', () {
    testWidgets(
      'the bullet button toggles the bullet marker on the caret line',
      (tester) async {
        final rig = await pumpAccessoryEditor(tester);
        await wi262Type(tester, rig, '- [ ] Buy| flour');

        await wi262Tap(tester, wi262BulletKey);
        expect(wi262Field(tester, rig), '- Buy| flour');

        await wi262Tap(tester, wi262BulletKey);
        expect(wi262Field(tester, rig), 'Buy| flour');
      },
      variant: _ios,
    );

    testWidgets('the bullet button changes both lines of a selection', (
      tester,
    ) async {
      final rig = await pumpAccessoryEditor(tester);
      await wi262Type(tester, rig, 'Buy flour\nFeed starter\nOrder bulbs');
      await wi262Select(
        tester,
        rig,
        const TextSelection(baseOffset: 0, extentOffset: 22),
      );

      await wi262Tap(tester, wi262BulletKey);

      expect(
        wi262Controller(tester).text,
        '- Buy flour\n- Feed starter\nOrder bulbs',
      );
    }, variant: _ios);
  });

  group('AC10 indent and outdent buttons', () {
    for (final (name, marked, outdent) in [
      (
        'the indent button applies the desktop source mode edit',
        '- Buy flour\n- Feed| starter\n',
        false,
      ),
      (
        'the outdent button applies the desktop source mode edit',
        '- Buy flour\n  - Feed| starter\n',
        true,
      ),
    ]) {
      testWidgets(name, (tester) async {
        final rig = await pumpAccessoryEditor(tester);
        final (text, caret) = wi262Parse(marked);
        final edit = indentListItems(
          text,
          SegmentSelection.collapsed(caret),
          outdent: outdent,
          source: true,
        );
        expect(edit, isNotNull, reason: 'the desktop moves it');
        await wi262Type(tester, rig, marked);

        await wi262Tap(tester, outdent ? wi262OutdentKey : wi262IndentKey);

        expect(wi262Controller(tester).text, edit!.apply(text));
        expect(
          wi262Controller(tester).selection.baseOffset,
          edit.selection!.baseOffset,
        );
        expect(
          wi262Controller(tester).selection.extentOffset,
          edit.selection!.extentOffset,
        );
      }, variant: _ios);
    }

    testWidgets('the indent button moves both items of a selection', (
      tester,
    ) async {
      final rig = await pumpAccessoryEditor(tester);
      const text = '- Buy flour\n- Feed starter\n- Order bulbs\n';
      await wi262Type(tester, rig, text);
      // The extent sits inside the third line marker: Source mode moves it.
      await wi262Select(
        tester,
        rig,
        TextSelection(
          baseOffset: text.indexOf('Feed'),
          extentOffset: text.indexOf('- Order') + 1,
        ),
      );

      await wi262Tap(tester, wi262IndentKey);

      expect(
        wi262Controller(tester).text,
        '- Buy flour\n  - Feed starter\n  - Order bulbs\n',
      );
    }, variant: _ios);

    testWidgets(
      'the indent and outdent buttons change nothing on a prose line',
      (tester) async {
        final rig = await pumpAccessoryEditor(tester);
        const marked = '- Buy flour\nFeed the |starter\n';
        await wi262Type(tester, rig, marked);

        await wi262Tap(tester, wi262IndentKey);
        expect(wi262Field(tester, rig), marked);
        await wi262Tap(tester, wi262OutdentKey);
        expect(wi262Field(tester, rig), marked);
      },
      variant: _ios,
    );
  });

  group('AC11 add photo', () {
    testWidgets(
      'add photo calls onAddPhoto once and two taps in one frame call it once',
      (tester) async {
        final controller = TextEditingController(text: 'Buy flour');
        addTearDown(controller.dispose);
        var calls = 0;
        await pumpBareBar(
          tester,
          controller: controller,
          onAddPhoto: () => calls++,
        );
        final photo = shown(find.byKey(wi262PhotoKey));
        expect(photo, findsOneWidget);

        await tester.tap(photo);
        await tester.tap(photo);
        await tester.pump();
        expect(calls, 1, reason: 'two taps in one frame');

        await tester.pump();
        await tester.tap(photo);
        await tester.pump();
        expect(calls, 2, reason: 'a tap in a later frame is a new action');
        expect(controller.text, 'Buy flour', reason: 'the bar adds no text');
      },
      variant: _ios,
    );

    testWidgets('the VoiceOver tap on add photo calls onAddPhoto once', (
      tester,
    ) async {
      final semantics = tester.ensureSemantics();
      final controller = TextEditingController();
      addTearDown(controller.dispose);
      var calls = 0;
      await pumpBareBar(
        tester,
        controller: controller,
        onAddPhoto: () => calls++,
      );
      expect(find.byKey(wi262PhotoKey), findsOneWidget);
      final node = tester.getSemantics(find.byKey(wi262PhotoKey));
      expect(node.label, 'Add photo');

      node.owner!.performAction(node.id, SemanticsAction.tap);
      node.owner!.performAction(node.id, SemanticsAction.tap);
      await tester.pump();

      expect(calls, 1);
      semantics.dispose();
    }, variant: _ios);

    testWidgets(
      'add photo in the editor runs the add photo slot for the open note once',
      (tester) async {
        final calls = <(String, TextEditingController)>[];
        await pumpAccessoryEditor(
          tester,
          overrides: [
            mobileAddPhotoProvider.overrideWithValue(
              (noteId, controller) => calls.add((noteId, controller)),
            ),
          ],
        );

        await wi262Tap(tester, wi262PhotoKey);

        expect(calls, hasLength(1));
        expect(calls.single.$1, wi261TodayNote);
        expect(identical(calls.single.$2, wi262Controller(tester)), isTrue);
      },
      variant: _ios,
    );
  });

  group('AC12 edits save through the field controller', () {
    for (final (name, typed, edited) in [
      (
        'a checklist edit through the bar saves once after 500 ms',
        'Buy| flour\n',
        '- [ ] Buy flour\n',
      ),
      (
        'a bullet edit through the bar saves once after 500 ms',
        'Buy| flour\n',
        '- Buy flour\n',
      ),
      (
        'an indent edit through the bar saves once after 500 ms',
        '- Buy flour\n- Feed| starter\n',
        '- Buy flour\n  - Feed starter\n',
      ),
      (
        'an outdent edit through the bar saves once after 500 ms',
        '- Buy flour\n  - Feed| starter\n',
        '- Buy flour\n- Feed starter\n',
      ),
      (
        'a chosen title through the bar saves once after 500 ms',
        'Feed the |\n',
        'Feed the [[Garden plan]]\n',
      ),
      (
        'a chosen tag through the bar saves once after 500 ms',
        'Buy flour |\n',
        'Buy flour #errands\n',
      ),
    ]) {
      testWidgets(name, (tester) async {
        final rig = await pumpAccessoryEditor(tester);
        await wi262Type(tester, rig, typed);
        await rig.advance(tester, const Duration(seconds: 3));
        final (plain, _) = wi262Parse(typed);
        expect(rig.savedBodies(wi261TodayNote), [_todaySaved(plain)]);

        if (edited.contains('[[')) {
          await wi262Tap(tester, wi262LinkKey);
          await wi262Tap(tester, wi262LinkRowKey(0));
        } else if (edited.contains('#')) {
          await wi262Tap(tester, wi262TagKey);
          expect(shown(_tagRow('errands')), findsOneWidget);
          await tester.tap(shown(_tagRow('errands')));
          await settleMobile(tester);
        } else if (edited.contains('[ ]')) {
          await wi262Tap(tester, wi262ChecklistKey);
        } else if (typed.contains('  - ')) {
          await wi262Tap(tester, wi262OutdentKey);
        } else if (typed.startsWith('- ')) {
          await wi262Tap(tester, wi262IndentKey);
        } else {
          await wi262Tap(tester, wi262BulletKey);
        }
        expect(wi262Controller(tester).text, edited);

        await rig.advance(tester, const Duration(milliseconds: 499));
        expect(rig.patches(wi261TodayNote), hasLength(1), reason: '499 ms');
        await rig.advance(tester, const Duration(milliseconds: 1));
        expect(rig.savedBodies(wi261TodayNote), [
          _todaySaved(plain),
          _todaySaved(edited),
        ]);
        await rig.advance(tester, const Duration(seconds: 3));
        expect(rig.patches(wi261TodayNote), hasLength(2), reason: 'once');
      }, variant: _ios);
    }
  });

  group('AC13 wired into the keyboard row', () {
    for (final (name, topic) in [
      ('the bar sits left of Done in the Today keyboard row', false),
      ('the bar sits left of Done in a note editor keyboard row', true),
    ]) {
      testWidgets(name, (tester) async {
        final rig = await pumpAccessoryEditor(tester, keyboardUp: !topic);
        if (topic) {
          await rig.editTopic(tester);
          await rig.keyboardUp(tester);
        }
        expect(shown(find.byType(AccessoryBar)), findsOneWidget);
        final done = tester.getRect(_done());
        // The bar scrolls sideways in the row part left of Done (B4).
        final viewport = tester.getRect(
          find
              .ancestor(
                of: find.byType(AccessoryBar),
                matching: find.byType(Scrollable),
              )
              .first,
        );
        expect(viewport.left, closeTo(0, 0.5));
        expect(viewport.right, lessThanOrEqualTo(done.left + 0.5));
        for (final (key, label) in wi262Buttons) {
          final button = shown(find.byKey(key));
          expect(button, findsOneWidget, reason: label);
          final box = tester.getRect(button);
          expect(box.left, lessThan(done.left), reason: label);
          expect(box.center.dy, closeTo(done.center.dy, 1), reason: label);
          expect(box.top, closeTo(_rowTop, 0.5), reason: 'in the row: $label');
        }
        expect(
          identical(
            tester.widget<AccessoryBar>(find.byType(AccessoryBar)).controller,
            wi262Controller(tester),
          ),
          isTrue,
          reason: 'the bar edits the field controller',
        );
      }, variant: _ios);
    }

    testWidgets('with the keyboard down the bar is hidden', (tester) async {
      final rig = await pumpAccessoryEditor(tester);
      expect(shown(find.byKey(wi262LinkKey)), findsOneWidget);

      await rig.keyboardDown(tester);

      expect(find.byType(AccessoryBar), findsNothing);
      for (final (key, label) in wi262Buttons) {
        expect(find.byKey(key), findsNothing, reason: label);
      }
    }, variant: _ios);
  });

  group('AC14 large text', () {
    testWidgets(
      'at text scale 2 every bar button stays tappable and nothing overflows',
      (tester) async {
        final calls = <String>[];
        await pumpAccessoryEditor(
          tester,
          textScale: 2.0,
          overrides: [
            mobileAddPhotoProvider.overrideWithValue(
              (noteId, _) => calls.add(noteId),
            ),
          ],
        );
        expect(tester.takeException(), isNull);
        for (final (key, label) in wi262Buttons) {
          expect(find.byKey(key), findsOneWidget, reason: label);
          await tester.ensureVisible(find.byKey(key));
          await tester.pump();
          final button = shown(find.byKey(key));
          expect(button, findsOneWidget, reason: '$label can be reached');
          final size = tester.getSize(button);
          expect(size.width, greaterThanOrEqualTo(44), reason: label);
          expect(size.height, greaterThanOrEqualTo(44), reason: label);
        }
        expect(
          tester.getRect(_done()).right,
          closeTo(390, 1),
          reason: 'pinned',
        );

        await wi262Tap(tester, wi262PhotoKey);
        expect(calls, [wi261TodayNote]);
        expect(tester.takeException(), isNull);
      },
      variant: _ios,
    );

    testWidgets('at text scale 2 the link panel opens without overflow', (
      tester,
    ) async {
      final rig = await pumpAccessoryEditor(tester, textScale: 2.0);
      await wi262Type(tester, rig, 'Feed the [[');

      expect(_linkPanel(), findsOneWidget);
      final panel = tester.getRect(_linkPanel());
      expect(panel.top, greaterThanOrEqualTo(0));
      expect(panel.bottom, lessThanOrEqualTo(_rowTop));
      expect(tester.takeException(), isNull);
    }, variant: _ios);
  });

  group('AC1 AC2 AC7 pins of the bar and its panels', () {
    testWidgets('each link row is one VoiceOver button with its title', (
      tester,
    ) async {
      final semantics = tester.ensureSemantics();
      await _bare(tester, 'Feed [[Sou');
      for (final (i, title) in [
        'Sourdough starter',
        'Sourdough bake log',
      ].indexed) {
        final node = tester.getSemantics(find.byKey(wi262LinkRowKey(i)));
        expect(
          node,
          isSemantics(label: title, isButton: true, hasTapAction: true),
          reason: title,
        );
      }
      semantics.dispose();
    }, variant: _ios);

    testWidgets('each tag row is one VoiceOver button with its name', (
      tester,
    ) async {
      final semantics = tester.ensureSemantics();
      await _bare(tester, 'Buy #');
      final row = find.ancestor(
        of: _tagRow('errands'),
        matching: find.byType(GestureDetector),
      );
      final node = tester.getSemantics(row.first);
      expect(
        node,
        isSemantics(label: 'errands', isButton: true, hasTapAction: true),
      );
      semantics.dispose();
    }, variant: _ios);

    testWidgets(
      'a pressed bar button is filled surface5 until it is released',
      (tester) async {
        await _bare(tester, 'Buy flour');
        final button = find.byKey(wi262PhotoKey);
        expect(_filled(button, OmColors.surface5), findsNothing);

        final down = await tester.startGesture(tester.getCenter(button));
        await tester.pump();
        expect(_filled(button, OmColors.surface5), findsOneWidget);
        final fill = tester.getRect(_filled(button, OmColors.surface5));
        expect(fill.width, closeTo(36, 0.5));
        expect(fill.height, closeTo(36, 0.5));
        await down.up();
        await tester.pump();
        expect(_filled(button, OmColors.surface5), findsNothing, reason: 'up');

        final away = await tester.startGesture(tester.getCenter(button));
        await tester.pump();
        expect(_filled(button, OmColors.surface5), findsOneWidget);
        await away.moveBy(const Offset(0, -300));
        await away.up();
        await tester.pump();
        expect(
          _filled(button, OmColors.surface5),
          findsNothing,
          reason: 'cancel',
        );
      },
      variant: _ios,
    );

    testWidgets(
      'the first link row and a pressed link row are filled surface5',
      (tester) async {
        final controller = await _bare(tester, 'Feed [[Sou');
        final first = find.byKey(wi262LinkRowKey(0));
        final second = find.byKey(wi262LinkRowKey(1));
        expect(_filled(first, OmColors.surface5), findsOneWidget);
        expect(_filled(second, OmColors.surface5), findsNothing);

        final down = await tester.startGesture(tester.getCenter(second));
        await tester.pump();
        expect(_filled(second, OmColors.surface5), findsOneWidget);
        expect(_filled(first, OmColors.surface5), findsOneWidget);
        await down.moveBy(const Offset(0, -400));
        await down.up();
        await tester.pump();
        expect(
          _filled(second, OmColors.surface5),
          findsNothing,
          reason: 'cancel',
        );
        expect(
          controller.text,
          'Feed [[Sou',
          reason: 'a cancelled press chooses nothing',
        );
      },
      variant: _ios,
    );

    testWidgets('the link and tag glyphs do not grow with the text scale', (
      tester,
    ) async {
      await _bare(tester, 'Feed', textScale: 2.0);
      for (final key in [wi262LinkKey, wi262TagKey]) {
        final rich = tester.widget<RichText>(
          find.descendant(of: find.byKey(key), matching: find.byType(RichText)),
        );
        expect(rich.textScaler.scale(16), closeTo(16, 0.01), reason: '$key');
      }
      expect(tester.takeException(), isNull);
    }, variant: _ios);

    testWidgets('the link panel is 366 wide on the iPad and 12 from the left', (
      tester,
    ) async {
      await _bare(tester, 'Feed [[Sou', size: MobileSize.iPad);
      final panel = tester.getRect(_linkPanel());
      expect(panel.left, closeTo(12, 0.5));
      expect(panel.width, closeTo(366, 0.5));
    }, variant: _ios);

    for (final (name, size, topic, inColumn) in [
      (
        'the link panel sits in the Today column on the iPad',
        MobileSize.iPad,
        false,
        true,
      ),
      (
        'the link panel sits in the note column on the iPad',
        MobileSize.iPad,
        true,
        true,
      ),
      (
        'the link panel sits in the editor row on the iPhone',
        MobileSize.iPhone,
        false,
        false,
      ),
    ]) {
      testWidgets(name, (tester) async {
        final rig = await pumpAccessoryEditor(
          tester,
          size: size,
          keyboardUp: !topic,
        );
        if (topic) {
          await rig.editTopic(tester);
          await rig.keyboardUp(tester);
        }
        await wi262Type(tester, rig, 'Feed [[Sou');

        // The keyboard row: the bar's scroll view starts it, Done ends it.
        final viewport = tester.getRect(
          find
              .ancestor(
                of: find.byType(AccessoryBar),
                matching: find.byType(Scrollable),
              )
              .first,
        );
        final rowLeft = viewport.left;
        final rowRight = tester.getRect(_done()).right;
        if (inColumn) {
          expect(
            rowLeft,
            greaterThan(100),
            reason: 'the editor is in a column, not at the window edge',
          );
        } else {
          expect(rowLeft, closeTo(0, 0.5));
        }
        final panel = tester.getRect(shown(_linkPanel()));
        expect(panel.left, closeTo(rowLeft + 12, 0.5), reason: 'row left + 12');
        expect(
          panel.width,
          closeTo(min(366, rowRight - rowLeft - 24), 0.5),
          reason: 'at most the row width less 12 each side',
        );
        expect(panel.right, lessThanOrEqualTo(rowRight - 12 + 0.5));
        expect(panel.bottom, closeTo(viewport.top - 10, 0.5), reason: 'above');
      }, variant: _ios);
    }

    testWidgets('a field change made while a frame builds shows the panel', (
      tester,
    ) async {
      final controller = TextEditingController(text: 'Feed');
      addTearDown(controller.dispose);
      late StateSetter rebuild;
      var armed = false;
      await pumpMobileApp(
        tester,
        overrides: wi262Sources(),
        child: MaterialApp(
          home: Scaffold(
            body: Column(
              children: [
                Expanded(
                  child: StatefulBuilder(
                    builder: (context, setState) {
                      rebuild = setState;
                      if (armed) {
                        armed = false;
                        // The field changes during this frame's build.
                        controller.value = const TextEditingValue(
                          text: 'Feed [[Sou',
                          selection: TextSelection.collapsed(offset: 10),
                        );
                      }
                      return const SizedBox.expand();
                    },
                  ),
                ),
                AccessoryBar(controller: controller, onAddPhoto: () {}),
              ],
            ),
          ),
        ),
      );
      expect(_linkPanel(), findsNothing);

      armed = true;
      rebuild(() {});
      await tester.pump();
      await tester.pump();

      expect(tester.takeException(), isNull);
      expect(shown(_linkPanel()), findsOneWidget);
      expect(wi262LinkRows(tester).first, 'Sourdough starter');
    }, variant: _ios);

    testWidgets('the link panel stays between the top safe area and the bar', (
      tester,
    ) async {
      await _bare(tester, 'Feed [[', barTop: 200);
      tester.view.padding = const FakeViewPadding(top: 47);
      addTearDown(tester.view.resetPadding);
      await tester.pump();
      await tester.pump();

      final panel = tester.getRect(_linkPanel());
      expect(panel.bottom, closeTo(190, 0.5), reason: '10 above the bar');
      expect(panel.top, closeTo(47, 0.5), reason: 'under the safe area');
      expect(tester.takeException(), isNull, reason: 'its rows scroll');
    }, variant: _ios);

    testWidgets(
      'the link panel has no room to show when the bar is at the top',
      (tester) async {
        await _bare(tester, 'Feed [[', barTop: 4);
        expect(tester.takeException(), isNull);
        final panel = find.byKey(wi262LinkPanelKey);
        if (panel.evaluate().isNotEmpty) {
          expect(tester.getSize(panel).height, closeTo(0, 0.5));
        }
      },
      variant: _ios,
    );

    testWidgets('a hash inside an open bracket opens no tag panel', (
      tester,
    ) async {
      final rig = await pumpAccessoryEditor(tester);
      await wi262Type(tester, rig, 'Feed [[ #err');

      expect(_linkPanel(), findsNothing, reason: 'no title matches');
      expect(_tagPanel(), findsNothing, reason: 'a hash in an open link');

      await wi262Type(tester, rig, 'Feed [[x]] #err');
      expect(shown(_tagPanel()), findsOneWidget, reason: 'a closed link');
    }, variant: _ios);

    testWidgets('the link panel wins when the text also reads as a tag', (
      tester,
    ) async {
      final rig = await pumpAccessoryEditor(
        tester,
        overrides: wi262Sources(
          titles: [
            NoteTitle(id: 'wi262-hash', title: '#errands plan', updatedAt: 1),
          ],
        ),
      );
      await wi262Type(tester, rig, 'Feed [[ #err');

      expect(shown(_linkPanel()), findsOneWidget);
      expect(_tagPanel(), findsNothing);
    }, variant: _ios);

    testWidgets(
      'a range selection shows neither the link panel nor the tag panel',
      (tester) async {
        final rig = await pumpAccessoryEditor(tester);
        await wi262Type(tester, rig, 'Feed [[Sou');
        expect(shown(_linkPanel()), findsOneWidget);
        await wi262Select(
          tester,
          rig,
          const TextSelection(baseOffset: 5, extentOffset: 10),
        );
        expect(_linkPanel(), findsNothing, reason: 'range');
        await wi262Select(
          tester,
          rig,
          const TextSelection.collapsed(offset: 10),
        );
        expect(shown(_linkPanel()), findsOneWidget, reason: 'caret back');

        await wi262Type(tester, rig, 'Buy flour #err');
        expect(shown(_tagPanel()), findsOneWidget);
        await wi262Select(
          tester,
          rig,
          const TextSelection(baseOffset: 10, extentOffset: 14),
        );
        expect(_tagPanel(), findsNothing, reason: 'range');
      },
      variant: _ios,
    );

    testWidgets('the tag panel returns once the field changes after a choice', (
      tester,
    ) async {
      final rig = await pumpAccessoryEditor(tester);
      await wi262Type(tester, rig, 'Buy flour #err');
      await tester.tap(shown(_tagRow('errands')));
      await settleMobile(tester);
      expect(wi262Field(tester, rig), 'Buy flour #errands|');
      expect(_tagPanel(), findsNothing, reason: 'closed by the choice');

      await wi262Select(tester, rig, const TextSelection.collapsed(offset: 17));
      expect(shown(_tagPanel()), findsOneWidget, reason: 'the caret moved');
      expect(_tagNames(tester), {'errands'});

      await wi262Type(tester, rig, 'Buy flour #errand');
      expect(shown(_tagPanel()), findsOneWidget, reason: 'the text changed');
    }, variant: _ios);

    testWidgets('a bar insert replaces a selected range', (tester) async {
      final ranged = await _bare(
        tester,
        'Buy flour',
        selection: const TextSelection(baseOffset: 4, extentOffset: 9),
      );
      await wi262Tap(tester, wi262LinkKey);
      expect(ranged.text, 'Buy [[');
      expect(ranged.selection, const TextSelection.collapsed(offset: 6));
      expect(shown(_linkPanel()), findsOneWidget);
    }, variant: _ios);

    testWidgets('a bar insert with no selection appends at the end', (
      tester,
    ) async {
      final controller = TextEditingController(text: 'Buy flour');
      addTearDown(controller.dispose);
      await pumpBareBar(tester, controller: controller, onAddPhoto: () {});
      expect(controller.selection.isValid, isFalse, reason: 'no selection yet');

      await wi262Tap(tester, wi262TagKey);

      expect(controller.text, 'Buy flour#');
      expect(controller.selection, const TextSelection.collapsed(offset: 10));
    }, variant: _ios);

    testWidgets('a list button with no selection changes nothing', (
      tester,
    ) async {
      final controller = TextEditingController(text: '- Buy flour');
      addTearDown(controller.dispose);
      await pumpBareBar(tester, controller: controller, onAddPhoto: () {});
      expect(controller.selection.isValid, isFalse);

      for (final key in [
        wi262ChecklistKey,
        wi262BulletKey,
        wi262IndentKey,
        wi262OutdentKey,
      ]) {
        await wi262Tap(tester, key);
        expect(controller.text, '- Buy flour', reason: '$key');
        expect(controller.selection.isValid, isFalse, reason: '$key');
      }
    }, variant: _ios);

    testWidgets('the bar follows a new controller after the field is swapped', (
      tester,
    ) async {
      final first = TextEditingController(text: 'Buy flour');
      final second = TextEditingController(text: 'Feed');
      addTearDown(first.dispose);
      addTearDown(second.dispose);
      final current = ValueNotifier(first);
      addTearDown(current.dispose);
      await pumpMobileApp(
        tester,
        overrides: wi262Sources(),
        child: MaterialApp(
          home: Scaffold(
            body: ValueListenableBuilder(
              valueListenable: current,
              builder: (context, controller, _) => Column(
                children: [
                  Expanded(child: TextField(controller: controller)),
                  AccessoryBar(controller: controller, onAddPhoto: () {}),
                ],
              ),
            ),
          ),
        ),
      );
      current.value = second;
      await tester.pump();
      expect(_linkPanel(), findsNothing);

      second.value = const TextEditingValue(
        text: 'Feed [[Sou',
        selection: TextSelection.collapsed(offset: 10),
      );
      await tester.pump();
      expect(shown(_linkPanel()), findsOneWidget, reason: 'the new controller');

      await wi262Tap(tester, wi262BulletKey);
      expect(second.text, '- Feed [[Sou', reason: 'edits go to the new one');
      expect(first.text, 'Buy flour');
    }, variant: _ios);
  });
}
