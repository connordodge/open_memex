// WI #330 (Spec #327 TD10, R11, R13; ruling D2; design pack
// design/325-table-insert/packs/330.md, boards D3 and D7): the shared
// desktop editor context menu on its own. Its submenus (hover, Right and
// Return, two levels deep), checked, disabled and separator rows, its
// keyboard, where it opens and that it stays on screen, its Keys, styling
// and semantics.
//
// Every test shows an [EditorContextMenu] through a ContextMenuController
// (as the editor paths do) in an 800 x 600 window, and plays the opener:
// `onClose` is recorded, the menu removed and the chosen item's
// `onSelected` run. Item labels are invented; Keys are test-only (`m-…`),
// never #332's `editor-menu-table…` Keys.
//
// Highlight: the row of an item paints an `OmColors.surface5` fill while it
// is highlighted (pointer, keyboard or its submenu open), and nothing in
// surface5 otherwise. Helpers carry the `_m330` prefix.
import 'package:flutter/gestures.dart' show PointerDeviceKind;
import 'package:flutter/rendering.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:lucide_icons_flutter/lucide_icons.dart';
import 'package:material_ui/material_ui.dart';
import 'package:open_memex_app/src/theme/app_theme.dart';
import 'package:open_memex_app/src/theme/colors.dart';
import 'package:open_memex_app/src/theme/typography.dart';
import 'package:open_memex_app/src/widgets/editor/editor_context_menu.dart';

import '../support/font_fetch_hold.dart';
import '../support/mac_editing.dart';

const _m330Screen = Size(800, 600);

/// Where the menu opens unless a test says otherwise.
const _m330Anchor = Offset(200, 150);

/// One recorded `onClose` call.
typedef _M330Close = ({EditorMenuItem? chosen, bool restoreFocus});

class _M330Rig {
  _M330Rig(this.tester);

  final WidgetTester tester;

  /// Every `onClose` call, in order.
  final List<_M330Close> closes = [];

  /// The label of every `onSelected` the opener ran, in order.
  final List<String> ran = [];

  late ContextMenuController controller;
  late BuildContext context;
  Set<int> baseline = const {};

  EditorMenuItem item(
    String key,
    String label, {
    bool enabled = true,
    bool checked = false,
    List<EditorMenuItem> children = const [],
  }) => EditorMenuItem(
    key: Key(key),
    label: label,
    enabled: enabled,
    checked: checked,
    children: children,
    onSelected: children.isEmpty ? () => ran.add(label) : null,
  );

  /// The D7-shaped fixture: a plain item, a `Table` submenu (with a
  /// disabled item, a separator and a nested `Align Column` submenu whose
  /// `Center` is checked), a separator, a disabled item and two more items.
  List<EditorMenuItem> d7() => [
    item('m-insert', 'Insert Something…'),
    item(
      'm-table',
      'Table',
      children: [
        item('m-row-above', 'Add Row Above'),
        item('m-row-below', 'Add Row Below'),
        item('m-delete-row', 'Delete Row', enabled: false),
        const EditorMenuItem.separator(key: Key('m-sep-2')),
        item(
          'm-align',
          'Align Column',
          children: [
            item('m-left', 'Left'),
            item('m-center', 'Center', checked: true),
            item('m-right', 'Right'),
          ],
        ),
      ],
    ),
    const EditorMenuItem.separator(key: Key('m-sep-1')),
    item('m-copy', 'Copy', enabled: false),
    item('m-paste', 'Paste'),
    item('m-select-all', 'Select All'),
  ];
}

/// Pumps the window, then shows the menu of [build]'s items at [anchor] and
/// lets it take the focus.
Future<_M330Rig> _m330Show(
  WidgetTester tester,
  List<EditorMenuItem> Function(_M330Rig rig) build, {
  Offset anchor = _m330Anchor,
}) async {
  tester.view
    ..physicalSize = _m330Screen
    ..devicePixelRatio = 1;
  addTearDown(tester.view.reset);
  final rig = _M330Rig(tester);
  await tester.pumpWidget(
    MaterialApp(
      theme: buildOmTheme(),
      home: Scaffold(
        body: Builder(
          builder: (context) {
            rig.context = context;
            return const SizedBox.expand();
          },
        ),
      ),
    ),
  );
  rig.baseline = _m330Colors(tester);
  final controller = ContextMenuController();
  rig.controller = controller;
  addTearDown(controller.remove);
  final items = build(rig);
  controller.show(
    context: rig.context,
    contextMenuBuilder: (_) => EditorContextMenu(
      anchor: anchor,
      items: items,
      onClose: (chosen, {required restoreFocus}) {
        rig.closes.add((chosen: chosen, restoreFocus: restoreFocus));
        controller.remove();
        chosen?.onSelected?.call();
      },
    ),
  );
  await tester.pump();
  await tester.pump();
  await tester.pump(const Duration(milliseconds: 50));
  expect(
    find.byKey(items.first.key!),
    findsOneWidget,
    reason: 'the menu renders its first item under its Key',
  );
  return rig;
}

Finder _m330Item(String key) => find.byKey(Key(key));

Finder _m330Label(String key, String label) => find.descendant(
  of: _m330Item(key),
  matching: find.text(label, findRichText: true),
);

Rect _m330Rect(WidgetTester tester, String key) =>
    tester.getRect(_m330Item(key));

/// The ARGB of every paint and colour [ro] and its subtree draw.
Set<int> _m330PaintColors(RenderObject ro) {
  final canvas = TestRecordingCanvas();
  ro.paint(TestRecordingPaintingContext(canvas), Offset.zero);
  final colors = <int>{};
  for (final call in canvas.invocations) {
    for (final a in call.invocation.positionalArguments) {
      if (a is Paint) colors.add(a.color.toARGB32());
      if (a is Color) colors.add(a.toARGB32());
    }
  }
  return colors;
}

/// What the whole window (the root overlay, menus included) paints.
Set<int> _m330Colors(WidgetTester tester) =>
    _m330PaintColors(tester.renderObject(find.byType(Overlay).first));

/// Whether item [key]'s row paints its highlight fill.
bool _m330Highlighted(WidgetTester tester, String key) =>
    _m330PaintColors(tester.renderObject(_m330Item(key)))
        .contains(OmColors.surface5.toARGB32());

/// The colour item [key]'s label text is painted in.
Color? _m330LabelColor(WidgetTester tester, String key, String label) => tester
    .renderObject<RenderParagraph>(_m330Label(key, label))
    .text
    .style
    ?.color;

/// The rendered colour of the [icon] glyph inside item [key].
Color? _m330IconColor(WidgetTester tester, String key, IconData icon) => tester
    .renderObject<RenderParagraph>(
      find.descendant(
        of: find.descendant(of: _m330Item(key), matching: find.byIcon(icon)),
        matching: find.byType(RichText),
      ),
    )
    .text
    .style
    ?.color;

Future<void> _m330Key(WidgetTester tester, LogicalKeyboardKey key) async {
  await tester.sendKeyEvent(key, platform: 'macos');
  await tester.pump();
  await tester.pump(const Duration(milliseconds: 50));
}

Future<void> _m330Keys(
  WidgetTester tester,
  List<LogicalKeyboardKey> keys,
) async {
  for (final k in keys) {
    await _m330Key(tester, k);
  }
}

const _m330Up = LogicalKeyboardKey.arrowUp;
const _m330Down = LogicalKeyboardKey.arrowDown;
const _m330Right = LogicalKeyboardKey.arrowRight;
const _m330Left = LogicalKeyboardKey.arrowLeft;
const _m330Return = LogicalKeyboardKey.enter;
const _m330Esc = LogicalKeyboardKey.escape;

/// A mouse added away from the menu, moved onto [at] and pumped past any
/// hover delay.
Future<TestGesture> _m330MouseIn(WidgetTester tester, Offset at) async {
  final mouse = await tester.createGesture(kind: PointerDeviceKind.mouse);
  await mouse.addPointer(location: const Offset(1, 1));
  addTearDown(mouse.removePointer);
  await tester.pump();
  await mouse.moveTo(at);
  await tester.pump();
  await tester.pump(const Duration(milliseconds: 400));
  return mouse;
}

Future<void> _m330MouseTo(
  WidgetTester tester,
  TestGesture mouse,
  Offset at,
) async {
  await mouse.moveTo(at);
  await tester.pump();
  await tester.pump(const Duration(milliseconds: 400));
}

/// Expects [inner] to lie inside the window.
void _m330ExpectOnScreen(Rect inner, String what) {
  const eps = 0.5;
  expect(inner.left, greaterThanOrEqualTo(-eps), reason: '$what left');
  expect(inner.top, greaterThanOrEqualTo(-eps), reason: '$what top');
  expect(
    inner.right,
    lessThanOrEqualTo(_m330Screen.width + eps),
    reason: '$what right',
  );
  expect(
    inner.bottom,
    lessThanOrEqualTo(_m330Screen.height + eps),
    reason: '$what bottom',
  );
}

/// The menu box around item rows [rects]: the rows sit 4 px inside its
/// left and right edges and 5 px (border 1 + padding 4) below and above it.
Rect _m330MenuAround(List<Rect> rects) {
  var box = rects.first;
  for (final r in rects.skip(1)) {
    box = box.expandToInclude(r);
  }
  return Rect.fromLTRB(
    box.left - 4,
    box.top - 5,
    box.right + 4,
    box.bottom + 5,
  );
}

void main() {
  holdFontFetches();

  // ------------------------------------------------------------ AC2 submenus

  group('submenus (AC2)', () {
    testWidgets(
      'a submenu item shows a chevron and its children stay hidden until it opens',
      (tester) async {
        await _m330Show(tester, (r) => r.d7());
        expect(_m330Item('m-table'), findsOneWidget);
        final chevron = find.descendant(
          of: _m330Item('m-table'),
          matching: find.byIcon(LucideIcons.chevronRight),
        );
        expect(chevron, findsOneWidget, reason: 'the submenu chevron');
        final size = tester.getSize(chevron);
        expect(size.width, moreOrLessEquals(12, epsilon: 0.5));
        expect(
          find.descendant(
            of: _m330Item('m-paste'),
            matching: find.byIcon(LucideIcons.chevronRight),
          ),
          findsNothing,
          reason: 'a plain item has no chevron',
        );
        expect(_m330Item('m-row-above'), findsNothing, reason: 'closed');
      },
      variant: macOnly,
    );

    testWidgets(
      'hovering a submenu item opens its submenu and highlights the trigger',
      (tester) async {
        await _m330Show(tester, (r) => r.d7());
        await _m330MouseIn(tester, tester.getCenter(_m330Item('m-table')));
        expect(_m330Item('m-row-above'), findsOneWidget, reason: 'open');
        expect(_m330Item('m-align'), findsOneWidget);
        expect(_m330Highlighted(tester, 'm-table'), isTrue);
        expect(
          _m330IconColor(tester, 'm-table', LucideIcons.chevronRight),
          OmColors.fg0,
          reason: 'the open row chevron is fg0',
        );
      },
      variant: macOnly,
    );

    testWidgets('an idle submenu chevron is drawn in fg2', (tester) async {
      await _m330Show(tester, (r) => r.d7());
      expect(_m330Highlighted(tester, 'm-table'), isFalse);
      expect(
        _m330IconColor(tester, 'm-table', LucideIcons.chevronRight),
        OmColors.fg2,
      );
    }, variant: macOnly);

    testWidgets(
      'hovering a nested submenu item opens the second level with its checked item',
      (tester) async {
        await _m330Show(tester, (r) => r.d7());
        final mouse = await _m330MouseIn(
          tester,
          tester.getCenter(_m330Item('m-table')),
        );
        await _m330MouseTo(
          tester,
          mouse,
          tester.getCenter(_m330Item('m-align')),
        );
        expect(_m330Item('m-left'), findsOneWidget, reason: 'level two open');
        expect(_m330Item('m-center'), findsOneWidget);
        expect(_m330Item('m-right'), findsOneWidget);
        expect(_m330Item('m-row-above'), findsOneWidget, reason: 'level one');
        expect(_m330Highlighted(tester, 'm-align'), isTrue);
      },
      variant: macOnly,
    );

    testWidgets(
      'Right on a highlighted submenu item opens it with its first enabled child highlighted',
      (tester) async {
        await _m330Show(tester, (r) => r.d7());
        await _m330Keys(tester, [_m330Down, _m330Down]);
        expect(_m330Highlighted(tester, 'm-table'), isTrue);
        expect(_m330Item('m-row-above'), findsNothing);
        await _m330Key(tester, _m330Right);
        expect(_m330Item('m-row-above'), findsOneWidget, reason: 'open');
        expect(_m330Highlighted(tester, 'm-row-above'), isTrue);
      },
      variant: macOnly,
    );

    testWidgets('Return on a highlighted submenu item opens it', (
      tester,
    ) async {
      final r = await _m330Show(tester, (r) => r.d7());
      await _m330Keys(tester, [_m330Down, _m330Down, _m330Return]);
      expect(_m330Item('m-row-above'), findsOneWidget, reason: 'open');
      expect(r.closes, isEmpty, reason: 'opening a submenu chooses nothing');
      expect(r.ran, isEmpty);
    }, variant: macOnly);

    testWidgets(
      'the keyboard opens the nested submenu two levels deep and Return chooses in it',
      (tester) async {
        final r = await _m330Show(tester, (r) => r.d7());
        // Insert, Table; Right opens it on Add Row Above; Down x2 skips the
        // disabled Delete Row and the separator to Align Column.
        await _m330Keys(tester, [
          _m330Down,
          _m330Down,
          _m330Right,
          _m330Down,
          _m330Down,
        ]);
        expect(_m330Highlighted(tester, 'm-align'), isTrue);
        await _m330Key(tester, _m330Right);
        expect(_m330Item('m-center'), findsOneWidget, reason: 'level two');
        expect(_m330Highlighted(tester, 'm-left'), isTrue);
        await _m330Keys(tester, [_m330Down, _m330Return]);
        expect(r.ran, ['Center']);
        expect(r.closes, hasLength(1));
        expect(r.closes.single.chosen?.label, 'Center');
        expect(r.closes.single.restoreFocus, isTrue);
        expect(find.byType(EditorContextMenu), findsNothing);
      },
      variant: macOnly,
    );

    testWidgets(
      'a submenu opens to the right of its parent with its first item level with the trigger',
      (tester) async {
        await _m330Show(tester, (r) => r.d7());
        await _m330MouseIn(tester, tester.getCenter(_m330Item('m-table')));
        final trigger = _m330Rect(tester, 'm-table');
        final first = _m330Rect(tester, 'm-row-above');
        // Submenu left = parent right - 4; its rows sit 4 px inside it, and
        // the parent rows 4 px inside the parent: first.left = trigger.right
        // + 4.
        expect(first.left, moreOrLessEquals(trigger.right + 4, epsilon: 1.5));
        expect(first.top, moreOrLessEquals(trigger.top, epsilon: 1.5));
      },
      variant: macOnly,
    );

    testWidgets('a click on a submenu item opens it and chooses nothing', (
      tester,
    ) async {
      final r = await _m330Show(tester, (r) => r.d7());
      await tester.tapAt(tester.getCenter(_m330Item('m-table')));
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 400));
      expect(_m330Item('m-row-above'), findsOneWidget);
      expect(r.closes, isEmpty);
      expect(find.byType(EditorContextMenu), findsOneWidget);
    }, variant: macOnly);
  });

  // -------------------------------------- AC3 checked, disabled, separators

  group('checked disabled and separator rows (AC3)', () {
    testWidgets('a checked item shows an accent check mark at its right edge', (
      tester,
    ) async {
      await _m330Show(
        tester,
        (r) => [
          r.item('m-left', 'Left'),
          r.item('m-center', 'Center', checked: true),
          r.item('m-right', 'Right'),
        ],
      );
      final check = find.descendant(
        of: _m330Item('m-center'),
        matching: find.byIcon(LucideIcons.check),
      );
      expect(check, findsOneWidget);
      final row = _m330Rect(tester, 'm-center');
      final icon = tester.getRect(check);
      final label = tester.getRect(_m330Label('m-center', 'Center'));
      expect(icon.width, moreOrLessEquals(12, epsilon: 0.5));
      expect(icon.right, moreOrLessEquals(row.right - 10, epsilon: 1.5));
      expect(icon.left, greaterThan(label.right), reason: 'right of label');
      expect(
        _m330IconColor(tester, 'm-center', LucideIcons.check),
        OmColors.accent,
      );
    }, variant: macOnly);

    testWidgets(
      'an unchecked item shows no check mark and its label starts at the left padding',
      (tester) async {
        await _m330Show(
          tester,
          (r) => [
            r.item('m-left', 'Left'),
            r.item('m-center', 'Center', checked: true),
          ],
        );
        expect(
          find.descendant(
            of: _m330Item('m-left'),
            matching: find.byIcon(LucideIcons.check),
          ),
          findsNothing,
        );
        final row = _m330Rect(tester, 'm-left');
        final label = tester.getRect(_m330Label('m-left', 'Left'));
        expect(label.left, moreOrLessEquals(row.left + 10, epsilon: 1));
        final checked = tester.getRect(_m330Label('m-center', 'Center'));
        expect(
          checked.left,
          moreOrLessEquals(label.left, epsilon: 0.5),
          reason: 'a check reserves nothing on the left',
        );
      },
      variant: macOnly,
    );

    testWidgets(
      'a disabled item is drawn in fg3 and a click on it chooses nothing',
      (tester) async {
        final r = await _m330Show(tester, (r) => r.d7());
        expect(_m330LabelColor(tester, 'm-copy', 'Copy'), OmColors.fg3);
        expect(_m330LabelColor(tester, 'm-paste', 'Paste'), OmColors.fg0);
        await tester.tapAt(tester.getCenter(_m330Item('m-copy')));
        await tester.pump();
        await tester.pump(const Duration(milliseconds: 50));
        expect(r.closes, isEmpty, reason: 'the menu stays open');
        expect(r.ran, isEmpty);
        expect(find.byType(EditorContextMenu), findsOneWidget);
        expect(_m330Item('m-paste'), findsOneWidget);
      },
      variant: macOnly,
    );

    testWidgets('hovering a disabled item never highlights it', (tester) async {
      await _m330Show(tester, (r) => r.d7());
      expect(_m330Item('m-copy'), findsOneWidget);
      await _m330MouseIn(tester, tester.getCenter(_m330Item('m-copy')));
      expect(_m330Highlighted(tester, 'm-copy'), isFalse);
    }, variant: macOnly);

    testWidgets(
      'a separator is a 9 px row with a line2 rule across the inner width',
      (tester) async {
        await _m330Show(tester, (r) => r.d7());
        final sep = _m330Rect(tester, 'm-sep-1');
        final row = _m330Rect(tester, 'm-paste');
        expect(sep.height, moreOrLessEquals(9, epsilon: 0.5));
        // Edge to edge inside the 1 px border; rows are inset 4 px.
        expect(sep.width, moreOrLessEquals(row.width + 6, epsilon: 1.5));
        expect(
          _m330PaintColors(tester.renderObject(_m330Item('m-sep-1'))),
          contains(OmColors.line2.toARGB32()),
        );
        final above = _m330Rect(tester, 'm-table');
        final below = _m330Rect(tester, 'm-copy');
        expect(sep.top, moreOrLessEquals(above.bottom, epsilon: 0.5));
        expect(sep.bottom, moreOrLessEquals(below.top, epsilon: 0.5));
      },
      variant: macOnly,
    );

    testWidgets(
      'every item row is 24 px tall with its label in OmType sans 13 fg0',
      (tester) async {
        await _m330Show(tester, (r) => r.d7());
        final sans = OmType.sans(size: 13);
        for (final (key, label) in const [
          ('m-insert', 'Insert Something…'),
          ('m-table', 'Table'),
          ('m-copy', 'Copy'),
          ('m-paste', 'Paste'),
          ('m-select-all', 'Select All'),
        ]) {
          expect(
            _m330Rect(tester, key).height,
            moreOrLessEquals(24, epsilon: 0.5),
            reason: key,
          );
          final style = tester
              .renderObject<RenderParagraph>(_m330Label(key, label))
              .text
              .style;
          expect(style?.fontSize, 13, reason: key);
          expect(style?.fontFamily, sans.fontFamily, reason: key);
        }
        expect(
          _m330LabelColor(tester, 'm-select-all', 'Select All'),
          OmColors.fg0,
        );
        // Rows stack with no gap.
        expect(
          _m330Rect(tester, 'm-table').top,
          moreOrLessEquals(_m330Rect(tester, 'm-insert').bottom, epsilon: 0.5),
        );
      },
      variant: macOnly,
    );

    testWidgets(
      'the menu paints a surface3 fill a line3 border and the menu shadow',
      (tester) async {
        final r = await _m330Show(tester, (r) => r.d7());
        final added = _m330Colors(tester).difference(r.baseline);
        expect(added, contains(OmColors.surface3.toARGB32()), reason: 'fill');
        expect(added, contains(OmColors.line3.toARGB32()), reason: 'border');
        expect(
          added,
          contains(OmColors.menuShadow.toARGB32()),
          reason: 'shadow',
        );
      },
      variant: macOnly,
    );

    testWidgets(
      'each item is one button node with its label and enabled state and the checked item reports checked',
      (tester) async {
        // TEST-CHANGE (WI #330): the handle is disposed in the body; a
        // tear-down runs after the end-of-test semantics check and failed it.
        final semantics = tester.ensureSemantics();
        await _m330Show(
          tester,
          (r) => [
            r.item('m-paste', 'Paste'),
            r.item('m-copy', 'Copy', enabled: false),
            r.item('m-center', 'Center', checked: true),
          ],
        );
        expect(
          tester.getSemantics(_m330Label('m-paste', 'Paste')),
          isSemantics(
            label: 'Paste',
            isButton: true,
            hasEnabledState: true,
            isEnabled: true,
            hasTapAction: true,
          ),
        );
        expect(
          tester.getSemantics(_m330Label('m-copy', 'Copy')),
          isSemantics(
            label: 'Copy',
            isButton: true,
            hasEnabledState: true,
            isEnabled: false,
            hasTapAction: false,
          ),
        );
        expect(
          tester.getSemantics(_m330Label('m-center', 'Center')),
          isSemantics(label: 'Center', hasCheckedState: true, isChecked: true),
        );
        semantics.dispose();
      },
      variant: macOnly,
    );
  });

  // ----------------------------------------------------------- AC4 keyboard

  group('keyboard (AC4)', () {
    testWidgets(
      'Down from the open menu highlights the first enabled item skipping a disabled one',
      (tester) async {
        await _m330Show(
          tester,
          (r) => [
            r.item('m-none', 'No Guesses Found', enabled: false),
            r.item('m-alpha', 'Alpha'),
            r.item('m-beta', 'Beta'),
          ],
        );
        expect(_m330Highlighted(tester, 'm-alpha'), isFalse, reason: 'idle');
        await _m330Key(tester, _m330Down);
        expect(_m330Highlighted(tester, 'm-alpha'), isTrue);
        expect(_m330Highlighted(tester, 'm-none'), isFalse);
      },
      variant: macOnly,
    );

    testWidgets(
      'Down and Up move one enabled item at a time skipping disabled items and separators',
      (tester) async {
        await _m330Show(tester, (r) => r.d7());
        // Insert, Table, (separator, disabled Copy skipped), Paste.
        await _m330Keys(tester, [_m330Down, _m330Down, _m330Down]);
        expect(_m330Highlighted(tester, 'm-paste'), isTrue);
        expect(_m330Highlighted(tester, 'm-table'), isFalse);
        expect(_m330Highlighted(tester, 'm-copy'), isFalse);
        expect(_m330Item('m-row-above'), findsNothing, reason: 'not opened');
        await _m330Key(tester, _m330Up);
        expect(_m330Highlighted(tester, 'm-table'), isTrue);
        expect(_m330Highlighted(tester, 'm-paste'), isFalse);
      },
      variant: macOnly,
    );

    testWidgets(
      'Return chooses the highlighted item once and closes the menu',
      (tester) async {
        final r = await _m330Show(tester, (r) => r.d7());
        await _m330Keys(tester, [_m330Down, _m330Down, _m330Down]);
        await _m330Key(tester, _m330Return);
        expect(r.ran, ['Paste']);
        expect(r.closes, hasLength(1));
        expect(r.closes.single.chosen?.label, 'Paste');
        expect(r.closes.single.restoreFocus, isTrue);
        expect(find.byType(EditorContextMenu), findsNothing);
      },
      variant: macOnly,
    );

    testWidgets('two Return presses in the same frame choose the item once', (
      tester,
    ) async {
      final r = await _m330Show(tester, (r) => r.d7());
      await _m330Keys(tester, [_m330Down]);
      await tester.sendKeyEvent(_m330Return, platform: 'macos');
      await tester.sendKeyEvent(_m330Return, platform: 'macos');
      await tester.pump();
      expect(r.closes, hasLength(1));
      expect(r.ran, ['Insert Something…']);
    }, variant: macOnly);

    testWidgets(
      'a Return held from before the menu opened never chooses an item',
      (tester) async {
        await tester.sendKeyDownEvent(_m330Return, platform: 'macos');
        final r = await _m330Show(tester, (r) => r.d7());
        await _m330Key(tester, _m330Down);
        expect(_m330Highlighted(tester, 'm-insert'), isTrue);
        await tester.sendKeyRepeatEvent(_m330Return, platform: 'macos');
        await tester.pump();
        await tester.sendKeyUpEvent(_m330Return, platform: 'macos');
        await tester.pump();
        expect(r.closes, isEmpty);
        expect(r.ran, isEmpty);
        expect(find.byType(EditorContextMenu), findsOneWidget);
      },
      variant: macOnly,
    );

    testWidgets(
      'Escape with no submenu open closes the menu and chooses nothing',
      (tester) async {
        final r = await _m330Show(tester, (r) => r.d7());
        expect(_m330Item('m-paste'), findsOneWidget, reason: 'fixture');
        await _m330Key(tester, _m330Esc);
        expect(r.closes, hasLength(1));
        expect(r.closes.single.chosen, isNull);
        expect(r.closes.single.restoreFocus, isTrue);
        expect(r.ran, isEmpty);
      },
      variant: macOnly,
    );

    testWidgets(
      'Left closes an open submenu and keeps the menu open on its trigger',
      (tester) async {
        final r = await _m330Show(tester, (r) => r.d7());
        await _m330Keys(tester, [_m330Down, _m330Down, _m330Right]);
        expect(_m330Item('m-row-above'), findsOneWidget, reason: 'fixture');
        await _m330Key(tester, _m330Left);
        expect(_m330Item('m-row-above'), findsNothing, reason: 'closed');
        expect(_m330Item('m-table'), findsOneWidget, reason: 'menu open');
        expect(_m330Highlighted(tester, 'm-table'), isTrue);
        expect(r.closes, isEmpty);
      },
      variant: macOnly,
    );

    testWidgets(
      'Escape closes the open submenu first and a second Escape closes the menu',
      (tester) async {
        final r = await _m330Show(tester, (r) => r.d7());
        await _m330Keys(tester, [_m330Down, _m330Down, _m330Right]);
        expect(_m330Item('m-row-above'), findsOneWidget, reason: 'fixture');
        await _m330Key(tester, _m330Esc);
        expect(_m330Item('m-row-above'), findsNothing, reason: 'sub closed');
        expect(_m330Item('m-table'), findsOneWidget, reason: 'menu open');
        expect(r.closes, isEmpty);
        await _m330Key(tester, _m330Esc);
        expect(r.closes, hasLength(1));
        expect(r.closes.single.chosen, isNull);
      },
      variant: macOnly,
    );

    testWidgets('Left in the second level closes only the second level', (
      tester,
    ) async {
      await _m330Show(tester, (r) => r.d7());
      await _m330Keys(tester, [
        _m330Down,
        _m330Down,
        _m330Right,
        _m330Down,
        _m330Down,
        _m330Right,
      ]);
      expect(_m330Item('m-center'), findsOneWidget, reason: 'fixture');
      await _m330Key(tester, _m330Left);
      expect(_m330Item('m-center'), findsNothing, reason: 'level two shut');
      expect(_m330Item('m-row-above'), findsOneWidget, reason: 'level one');
      expect(_m330Highlighted(tester, 'm-align'), isTrue);
    }, variant: macOnly);

    testWidgets(
      'Up and Down inside an open submenu move within it skipping its disabled item',
      (tester) async {
        await _m330Show(tester, (r) => r.d7());
        await _m330Keys(tester, [_m330Down, _m330Down, _m330Right, _m330Down]);
        expect(_m330Highlighted(tester, 'm-row-below'), isTrue);
        expect(_m330Highlighted(tester, 'm-table'), isTrue, reason: 'open');
        await _m330Key(tester, _m330Down);
        expect(_m330Highlighted(tester, 'm-align'), isTrue);
        expect(_m330Highlighted(tester, 'm-delete-row'), isFalse);
        await _m330Key(tester, _m330Up);
        expect(_m330Highlighted(tester, 'm-row-below'), isTrue);
        expect(_m330Highlighted(tester, 'm-align'), isFalse);
      },
      variant: macOnly,
    );

    testWidgets('a click on an enabled item chooses it once', (tester) async {
      final r = await _m330Show(tester, (r) => r.d7());
      await tester.tapAt(tester.getCenter(_m330Item('m-select-all')));
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 50));
      expect(r.ran, ['Select All']);
      expect(r.closes, hasLength(1));
      expect(r.closes.single.restoreFocus, isTrue);
      expect(find.byType(EditorContextMenu), findsNothing);
    }, variant: macOnly);

    testWidgets(
      'a click outside the menu closes it without choosing or restoring focus',
      (tester) async {
        final r = await _m330Show(tester, (r) => r.d7());
        expect(_m330Item('m-paste'), findsOneWidget, reason: 'fixture');
        await tester.tapAt(const Offset(700, 550));
        await tester.pump();
        expect(r.closes, hasLength(1));
        expect(r.closes.single.chosen, isNull);
        expect(r.closes.single.restoreFocus, isFalse);
      },
      variant: macOnly,
    );

    testWidgets(
      'the pointer highlights an enabled item while over it and clears it when it leaves',
      (tester) async {
        await _m330Show(tester, (r) => r.d7());
        final mouse = await _m330MouseIn(
          tester,
          tester.getCenter(_m330Item('m-paste')),
        );
        expect(_m330Highlighted(tester, 'm-paste'), isTrue, reason: 'in');
        await _m330MouseTo(tester, mouse, const Offset(700, 550));
        expect(_m330Highlighted(tester, 'm-paste'), isFalse, reason: 'out');
      },
      variant: macOnly,
    );
  });

  // -------------------------------------------------- AC5 position and size

  group('position and size (AC5)', () {
    testWidgets('the menu opens with its top left corner at the pointer', (
      tester,
    ) async {
      await _m330Show(tester, (r) => r.d7());
      final first = _m330Rect(tester, 'm-insert');
      // Rows sit 4 px inside the left edge, 5 px below the top edge.
      expect(first.left, moreOrLessEquals(_m330Anchor.dx + 4, epsilon: 1.5));
      expect(first.top, moreOrLessEquals(_m330Anchor.dy + 5, epsilon: 1.5));
    }, variant: macOnly);

    testWidgets(
      'near the bottom right window corner the whole menu stays on screen',
      (tester) async {
        await _m330Show(tester, (r) => r.d7(), anchor: const Offset(790, 590));
        final menu = _m330MenuAround([
          for (final k in const ['m-insert', 'm-table', 'm-select-all'])
            _m330Rect(tester, k),
        ]);
        _m330ExpectOnScreen(menu, 'menu');
        expect(
          _m330Rect(tester, 'm-select-all').bottom,
          lessThanOrEqualTo(_m330Screen.height),
        );
      },
      variant: macOnly,
    );

    testWidgets(
      'near the top left window corner the menu still opens at the pointer',
      (tester) async {
        await _m330Show(tester, (r) => r.d7(), anchor: const Offset(2, 2));
        final menu = _m330MenuAround([
          for (final k in const ['m-insert', 'm-select-all'])
            _m330Rect(tester, k),
        ]);
        _m330ExpectOnScreen(menu, 'menu');
        expect(menu.left, moreOrLessEquals(2, epsilon: 1.5));
        expect(menu.top, moreOrLessEquals(2, epsilon: 1.5));
      },
      variant: macOnly,
    );

    testWidgets(
      'near the right window edge a submenu opens to the left of its parent and stays on screen',
      (tester) async {
        await _m330Show(tester, (r) => r.d7(), anchor: const Offset(640, 100));
        final mouse = await _m330MouseIn(
          tester,
          tester.getCenter(_m330Item('m-table')),
        );
        final trigger = _m330Rect(tester, 'm-table');
        final sub = [
          for (final k in const ['m-row-above', 'm-align'])
            _m330Rect(tester, k),
        ];
        expect(
          sub.first.right,
          lessThanOrEqualTo(trigger.left + 4),
          reason: 'the submenu flipped to the left',
        );
        _m330ExpectOnScreen(_m330MenuAround(sub), 'submenu');
        await _m330MouseTo(
          tester,
          mouse,
          tester.getCenter(_m330Item('m-align')),
        );
        final level2 = _m330MenuAround([
          for (final k in const ['m-left', 'm-right']) _m330Rect(tester, k),
        ]);
        _m330ExpectOnScreen(level2, 'second level');
      },
      variant: macOnly,
    );

    testWidgets(
      'the menu is at least 130 wide and grows to its widest label on one line',
      (tester) async {
        await _m330Show(
          tester,
          (r) => [r.item('m-a', 'A'), r.item('m-b', 'B')],
        );
        // Rows are the menu width less 4 px on each side.
        expect(
          _m330Rect(tester, 'm-a').width,
          greaterThanOrEqualTo(130 - 8 - 0.5),
        );
        expect(
          _m330Rect(tester, 'm-b').width,
          moreOrLessEquals(_m330Rect(tester, 'm-a').width, epsilon: 0.5),
        );
        ContextMenuController.removeAny();
        await tester.pump();

        const long = 'Add Column Right Of The Current Cell';
        await _m330Show(
          tester,
          (r) => [r.item('m-short', 'Cut'), r.item('m-long', long)],
        );
        final label = tester.renderObject<RenderParagraph>(
          _m330Label('m-long', long),
        );
        expect(label.didExceedMaxLines, isFalse, reason: 'not clipped');
        final row = _m330Rect(tester, 'm-long');
        expect(
          row.width,
          greaterThanOrEqualTo(label.size.width + 20 - 0.5),
          reason: 'padding 10 on each side around the whole label',
        );
        expect(
          row.height,
          moreOrLessEquals(24, epsilon: 0.5),
          reason: '1 line',
        );
        expect(
          _m330Rect(tester, 'm-short').width,
          moreOrLessEquals(row.width, epsilon: 0.5),
        );
      },
      variant: macOnly,
    );
  });

  // ------------------------------------------------------------- Keys (AC2)

  group('stable Keys (AC2)', () {
    testWidgets(
      'every item renders under its own Key including nested submenu children',
      (tester) async {
        await _m330Show(tester, (r) => r.d7());
        await _m330Keys(tester, [
          _m330Down,
          _m330Down,
          _m330Right,
          _m330Down,
          _m330Down,
          _m330Right,
        ]);
        for (final k in const [
          'm-insert',
          'm-table',
          'm-sep-1',
          'm-copy',
          'm-paste',
          'm-select-all',
          'm-row-above',
          'm-row-below',
          'm-delete-row',
          'm-sep-2',
          'm-align',
          'm-left',
          'm-center',
          'm-right',
        ]) {
          expect(_m330Item(k), findsOneWidget, reason: k);
        }
      },
      variant: macOnly,
    );
  });

  // Built from run-time values (not const) so the item constructors run.
  test('an item built at run time keeps every field it was given', () {
    final label = ['Ali', 'gn'].join();
    var ran = 0;
    final child = EditorMenuItem(
      key: Key('k-$label'),
      label: label,
      checked: label.isNotEmpty,
      onSelected: () => ran++,
    );
    final parent = EditorMenuItem(
      key: ValueKey(label.length),
      label: '$label Column',
      enabled: label.isEmpty,
      children: [child],
    );
    final sep = EditorMenuItem.separator(key: ValueKey(label));
    expect(child.checked, isTrue);
    expect(child.enabled, isTrue);
    expect(child.hasSubmenu, isFalse);
    expect(child.isSeparator, isFalse);
    child.onSelected!();
    expect(ran, 1);
    expect(parent.hasSubmenu, isTrue);
    expect(parent.enabled, isFalse);
    expect(parent.children.single.label, 'Align');
    expect(sep.isSeparator, isTrue);
    expect(sep.enabled, isFalse);
    expect(sep.hasSubmenu, isFalse);
    expect(sep.key, ValueKey(label));
  });
}
