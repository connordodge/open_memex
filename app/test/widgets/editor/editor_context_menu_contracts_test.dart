// WI #330 (Spec #327 TD10, R11, R13; ruling D2; design pack
// design/325-table-insert/packs/330.md): the contracts of the shared
// desktop editor context menu that the AC tests of
// editor_context_menu_test.dart and editor_context_menu_paths_test.dart
// leave open: Up and Down wrap and start from nothing, key repeats, Return
// over nothing, the pointer leaving or moving between submenu triggers, a
// disabled submenu item, the focus the menu takes or leaves, clicks inside
// and outside it, panel width and line limits, new items shown in place,
// leaf semantics, and the keyboard on the real editor paths whose menu
// leaves the focus in the field.
//
// The first groups mount an [EditorContextMenu] directly in an 800 x 600
// window and play the opener: `onClose` is recorded and the menu removed.
// Text is invented (public repo); Keys are test-only (`c-...`); helpers
// carry the `_c330` prefix.
import 'dart:math' as math;

import 'package:flutter/gestures.dart'
    show PointerDeviceKind, kSecondaryMouseButton;
import 'package:flutter/rendering.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:lucide_icons_flutter/lucide_icons.dart';
import 'package:material_ui/material_ui.dart' hide TableCell;
import 'package:open_memex_app/src/theme/app_theme.dart';
import 'package:open_memex_app/src/theme/colors.dart';
import 'package:open_memex_app/src/widgets/editor/editor_context_menu.dart';
import 'package:open_memex_app/src/widgets/editor/spelling_menu.dart'
    show spellingAwareContextMenu;

import '../../support/app_harness.dart' show pumpFrames;
import '../../support/font_fetch_hold.dart';
import '../../support/mac_editing.dart';
import '../../support/table_harness.dart';
import '../../support/wi438_spelling_menu.dart';

const _c330Screen = Size(800, 600);
const _c330Anchor = Offset(200, 150);

typedef _C330Close = ({EditorMenuItem? chosen, bool restoreFocus});

class _C330Rig {
  final List<_C330Close> closes = [];
  final List<String> ran = [];
  final shown = ValueNotifier<bool>(true);

  /// Bumped to rebuild the menu with the very same item list.
  final rebuild = ValueNotifier<int>(0);
  late final ValueNotifier<List<EditorMenuItem>> items;
  final text = TextEditingController(text: 'hello world');
  final fieldFocus = FocusNode();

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

  /// Insert, Table (Add Above, Add Below), a separator, a disabled Copy and
  /// Paste.
  List<EditorMenuItem> tableMenu() => [
    item('c-insert', 'Insert Something'),
    item(
      'c-table',
      'Table',
      children: [
        item('c-above', 'Add Row Above'),
        item('c-below', 'Add Row Below'),
      ],
    ),
    const EditorMenuItem.separator(key: Key('c-sep')),
    item('c-copy', 'Copy', enabled: false),
    item('c-paste', 'Paste'),
  ];
}

Future<_C330Rig> _c330Show(
  WidgetTester tester,
  List<EditorMenuItem> Function(_C330Rig rig) build, {
  bool takesFocus = true,
  bool withField = false,
  double maxWidth = double.infinity,
  int disabledMaxLines = 1,
}) async {
  tester.view
    ..physicalSize = _c330Screen
    ..devicePixelRatio = 1;
  addTearDown(tester.view.reset);
  final rig = _C330Rig();
  rig.items = ValueNotifier(build(rig));
  addTearDown(rig.text.dispose);
  addTearDown(rig.fieldFocus.dispose);
  addTearDown(rig.shown.dispose);
  addTearDown(rig.rebuild.dispose);
  addTearDown(rig.items.dispose);
  await tester.pumpWidget(
    MaterialApp(
      theme: buildOmTheme(),
      home: Scaffold(
        body: Stack(
          children: [
            if (withField)
              Positioned(
                left: 20,
                top: 20,
                width: 300,
                height: 80,
                child: TextField(
                  key: const Key('c-field'),
                  controller: rig.text,
                  focusNode: rig.fieldFocus,
                  maxLines: null,
                ),
              ),
            Positioned.fill(
              child: ValueListenableBuilder<bool>(
                valueListenable: rig.shown,
                builder: (context, shown, _) => !shown
                    ? const SizedBox.shrink()
                    : ValueListenableBuilder<List<EditorMenuItem>>(
                        valueListenable: rig.items,
                        builder: (context, items, _) =>
                            ValueListenableBuilder<int>(
                              valueListenable: rig.rebuild,
                              builder: (context, _, _) => EditorContextMenu(
                                anchor: _c330Anchor,
                                items: items,
                                takesFocus: takesFocus,
                                maxWidth: maxWidth,
                                disabledMaxLines: disabledMaxLines,
                                onClose: (chosen, {required restoreFocus}) {
                                  rig.closes.add((
                                    chosen: chosen,
                                    restoreFocus: restoreFocus,
                                  ));
                                  rig.shown.value = false;
                                  chosen?.onSelected?.call();
                                },
                              ),
                            ),
                      ),
              ),
            ),
          ],
        ),
      ),
    ),
  );
  await tester.pump();
  await tester.pump();
  await tester.pump(const Duration(milliseconds: 50));
  return rig;
}

Finder _c330Item(String key) => find.byKey(Key(key));

Finder _c330Label(String key, String label) => find.descendant(
  of: _c330Item(key),
  matching: find.text(label, findRichText: true),
);

Set<int> _c330PaintColors(RenderObject ro) {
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

bool _c330Highlighted(WidgetTester tester, String key) =>
    _c330PaintColors(tester.renderObject(_c330Item(key)))
        .contains(OmColors.surface5.toARGB32());

Color? _c330Chevron(WidgetTester tester, String key) => tester
    .renderObject<RenderParagraph>(
      find.descendant(
        of: find.descendant(
          of: _c330Item(key),
          matching: find.byIcon(LucideIcons.chevronRight),
        ),
        matching: find.byType(RichText),
      ),
    )
    .text
    .style
    ?.color;

/// How many lines [p] lays out (labels are 13 px on a 1.2 line height).
int _c330Lines(RenderParagraph p) => (p.size.height / (13 * 1.2)).round();

Future<void> _c330Key(WidgetTester tester, LogicalKeyboardKey key) async {
  await tester.sendKeyEvent(key, platform: 'macos');
  await tester.pump();
  await tester.pump(const Duration(milliseconds: 50));
}

Future<void> _c330Keys(
  WidgetTester tester,
  List<LogicalKeyboardKey> keys,
) async {
  for (final k in keys) {
    await _c330Key(tester, k);
  }
}

const _c330Up = LogicalKeyboardKey.arrowUp;
const _c330Down = LogicalKeyboardKey.arrowDown;
const _c330Right = LogicalKeyboardKey.arrowRight;
const _c330Left = LogicalKeyboardKey.arrowLeft;
const _c330Return = LogicalKeyboardKey.enter;
const _c330Esc = LogicalKeyboardKey.escape;

Future<TestGesture> _c330MouseIn(WidgetTester tester, Offset at) async {
  final mouse = await tester.createGesture(kind: PointerDeviceKind.mouse);
  await mouse.addPointer(location: const Offset(1, 1));
  addTearDown(mouse.removePointer);
  await tester.pump();
  await mouse.moveTo(at);
  await tester.pump();
  await tester.pump(const Duration(milliseconds: 400));
  return mouse;
}

Future<void> _c330MouseTo(
  WidgetTester tester,
  TestGesture mouse,
  Offset at,
) async {
  await mouse.moveTo(at);
  await tester.pump();
  await tester.pump(const Duration(milliseconds: 400));
}

void main() {
  holdFontFetches();

  // ------------------------------------------------ keyboard: wrap, repeat

  group('keyboard contracts', () {
    testWidgets(
      'Down past the last enabled item wraps to the first and Up past the first wraps to the last',
      (tester) async {
        await _c330Show(
          tester,
          (r) => [
            r.item('c-a', 'Alpha'),
            r.item('c-b', 'Beta'),
            r.item('c-c', 'Gamma', enabled: false),
          ],
        );
        await _c330Keys(tester, [_c330Down, _c330Down]);
        expect(_c330Highlighted(tester, 'c-b'), isTrue, reason: 'second');
        await _c330Key(tester, _c330Down);
        expect(_c330Highlighted(tester, 'c-a'), isTrue, reason: 'wrapped');
        expect(_c330Highlighted(tester, 'c-b'), isFalse);
        await _c330Key(tester, _c330Up);
        expect(_c330Highlighted(tester, 'c-b'), isTrue, reason: 'wrapped up');
        expect(_c330Highlighted(tester, 'c-a'), isFalse);
        expect(_c330Highlighted(tester, 'c-c'), isFalse, reason: 'disabled');
      },
      variant: macOnly,
    );

    testWidgets(
      'Up with nothing highlighted highlights the last enabled item',
      (tester) async {
        await _c330Show(
          tester,
          (r) => [
            r.item('c-a', 'Alpha'),
            r.item('c-b', 'Beta'),
            r.item('c-c', 'Gamma', enabled: false),
          ],
        );
        expect(_c330Highlighted(tester, 'c-b'), isFalse, reason: 'idle');
        await _c330Key(tester, _c330Up);
        expect(_c330Highlighted(tester, 'c-b'), isTrue);
        expect(_c330Highlighted(tester, 'c-a'), isFalse);
      },
      variant: macOnly,
    );

    testWidgets(
      'Down in a menu of only disabled items highlights nothing and Return closes it',
      (tester) async {
        final r = await _c330Show(
          tester,
          (r) => [
            r.item('c-a', 'Alpha', enabled: false),
            r.item('c-b', 'Beta', enabled: false),
          ],
        );
        await _c330Key(tester, _c330Down);
        await _c330Key(tester, _c330Up);
        expect(_c330Highlighted(tester, 'c-a'), isFalse);
        expect(_c330Highlighted(tester, 'c-b'), isFalse);
        expect(r.closes, isEmpty);
        await _c330Key(tester, _c330Return);
        expect(r.closes, hasLength(1));
      },
      variant: macOnly,
    );

    testWidgets(
      'Return with nothing highlighted closes the menu and chooses nothing',
      (tester) async {
        final r = await _c330Show(tester, (r) => r.tableMenu());
        await _c330Key(tester, _c330Return);
        expect(r.closes, hasLength(1));
        expect(r.closes.single.chosen, isNull);
        expect(r.closes.single.restoreFocus, isTrue);
        expect(r.ran, isEmpty);
      },
      variant: macOnly,
    );

    testWidgets('a held Down key moves the highlight on every repeat', (
      tester,
    ) async {
      await _c330Show(
        tester,
        (r) => [
          r.item('c-a', 'Alpha'),
          r.item('c-b', 'Beta'),
          r.item('c-c', 'Gamma'),
        ],
      );
      await tester.sendKeyDownEvent(_c330Down, platform: 'macos');
      await tester.pump();
      expect(_c330Highlighted(tester, 'c-a'), isTrue, reason: 'down');
      await tester.sendKeyRepeatEvent(_c330Down, platform: 'macos');
      await tester.pump();
      expect(_c330Highlighted(tester, 'c-b'), isTrue, reason: 'repeat 1');
      await tester.sendKeyRepeatEvent(_c330Down, platform: 'macos');
      await tester.pump();
      expect(_c330Highlighted(tester, 'c-c'), isTrue, reason: 'repeat 2');
      await tester.sendKeyUpEvent(_c330Down, platform: 'macos');
      await tester.pump();
      expect(_c330Highlighted(tester, 'c-c'), isTrue, reason: 'key up');
    }, variant: macOnly);

    testWidgets(
      'repeats of Right Left and Escape held from before the menu opened never open or close anything',
      (tester) async {
        for (final k in [_c330Right, _c330Left, _c330Esc]) {
          await tester.sendKeyDownEvent(k, platform: 'macos');
        }
        final r = await _c330Show(tester, (r) => r.tableMenu());
        // Hover opens the Table submenu without a key.
        await _c330MouseIn(tester, tester.getCenter(_c330Item('c-table')));
        expect(_c330Item('c-above'), findsOneWidget, reason: 'fixture');
        for (final k in [_c330Right, _c330Left, _c330Esc]) {
          await tester.sendKeyRepeatEvent(k, platform: 'macos');
          await tester.pump();
        }
        expect(_c330Item('c-above'), findsOneWidget, reason: 'still open');
        expect(r.closes, isEmpty, reason: 'the menu is still open');
        for (final k in [_c330Esc, _c330Left, _c330Right]) {
          await tester.sendKeyUpEvent(k, platform: 'macos');
        }
        await tester.pump();
        expect(r.closes, isEmpty);
        expect(_c330Item('c-above'), findsOneWidget);
      },
      variant: macOnly,
    );

    testWidgets(
      'Right on an item without a submenu or with nothing highlighted and Left on the root menu do nothing',
      (tester) async {
        final r = await _c330Show(tester, (r) => r.tableMenu());
        await _c330Key(tester, _c330Right);
        expect(_c330Item('c-above'), findsNothing, reason: 'nothing to open');
        await _c330Key(tester, _c330Down);
        expect(_c330Highlighted(tester, 'c-insert'), isTrue);
        await _c330Key(tester, _c330Right);
        expect(_c330Highlighted(tester, 'c-insert'), isTrue);
        expect(_c330Item('c-above'), findsNothing);
        await _c330Key(tester, _c330Left);
        expect(_c330Highlighted(tester, 'c-insert'), isTrue);
        expect(r.closes, isEmpty, reason: 'the menu is still open');
        expect(r.ran, isEmpty);
      },
      variant: macOnly,
    );

    testWidgets('numpad Enter chooses the highlighted item once', (
      tester,
    ) async {
      final r = await _c330Show(tester, (r) => r.tableMenu());
      await _c330Keys(tester, [_c330Down, LogicalKeyboardKey.numpadEnter]);
      expect(r.ran, ['Insert Something']);
      expect(r.closes, hasLength(1));
    }, variant: macOnly);
  });

  // ----------------------------------------------------- pointer contracts

  Future<void> clickInSubmenus(
    WidgetTester tester, {
    required bool takes,
  }) async {
    for (final nested in [false, true]) {
      final r = await _c330Show(
        tester,
        (r) => [
          r.item('c-top', 'Top Item'),
          r.item(
            'c-table',
            'Table',
            children: [
              r.item('c-above', 'Add Row Above'),
              r.item(
                'c-align',
                'Align Column',
                children: [
                  r.item('c-left', 'Left'),
                  r.item('c-center', 'Center'),
                ],
              ),
            ],
          ),
        ],
        takesFocus: takes,
        withField: true,
      );
      if (!takes) {
        r.fieldFocus.requestFocus();
        await tester.pump();
      }
      final mouse = await _c330MouseIn(
        tester,
        tester.getCenter(_c330Item('c-table')),
      );
      expect(_c330Item('c-above'), findsOneWidget, reason: 'fixture');
      if (nested) {
        await _c330MouseTo(
          tester,
          mouse,
          tester.getCenter(_c330Item('c-align')),
        );
        expect(_c330Item('c-center'), findsOneWidget, reason: 'level 2');
      }
      final target = nested ? 'c-center' : 'c-above';
      final at = tester.getCenter(_c330Item(target));
      await _c330MouseTo(tester, mouse, at);
      await mouse.down(at);
      await tester.pump();
      await mouse.up();
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 50));
      final label = nested ? 'Center' : 'Add Row Above';
      expect(r.ran, [label], reason: 'nested $nested: chosen once');
      expect(r.closes, hasLength(1));
      expect(r.closes.single.chosen?.label, label);
      expect(_c330Item('c-top'), findsNothing, reason: 'menu closed');
      await mouse.removePointer();
      await tester.pumpWidget(const SizedBox.shrink());
    }
  }

  group('pointer contracts', () {
    testWidgets(
      'a submenu stays open and its trigger highlighted while the pointer leaves the trigger',
      (tester) async {
        await _c330Show(tester, (r) => r.tableMenu());
        final mouse = await _c330MouseIn(
          tester,
          tester.getCenter(_c330Item('c-table')),
        );
        expect(_c330Item('c-above'), findsOneWidget, reason: 'fixture');
        expect(_c330Highlighted(tester, 'c-table'), isTrue);
        await _c330MouseTo(tester, mouse, const Offset(700, 550));
        expect(_c330Item('c-above'), findsOneWidget, reason: 'stays open');
        expect(_c330Highlighted(tester, 'c-table'), isTrue, reason: 'trigger');
      },
      variant: macOnly,
    );

    testWidgets(
      'hovering another item closes the open submenu and highlights that item',
      (tester) async {
        await _c330Show(tester, (r) => r.tableMenu());
        final mouse = await _c330MouseIn(
          tester,
          tester.getCenter(_c330Item('c-table')),
        );
        expect(_c330Item('c-above'), findsOneWidget, reason: 'fixture');
        await _c330MouseTo(
          tester,
          mouse,
          tester.getCenter(_c330Item('c-paste')),
        );
        expect(_c330Item('c-above'), findsNothing, reason: 'closed');
        expect(_c330Highlighted(tester, 'c-paste'), isTrue);
        expect(_c330Highlighted(tester, 'c-table'), isFalse);
      },
      variant: macOnly,
    );

    testWidgets(
      'hovering a disabled item closes the open submenu and highlights nothing',
      (tester) async {
        await _c330Show(tester, (r) => r.tableMenu());
        final mouse = await _c330MouseIn(
          tester,
          tester.getCenter(_c330Item('c-table')),
        );
        expect(_c330Item('c-above'), findsOneWidget, reason: 'fixture');
        await _c330MouseTo(
          tester,
          mouse,
          tester.getCenter(_c330Item('c-copy')),
        );
        expect(_c330Item('c-above'), findsNothing, reason: 'closed');
        expect(_c330Highlighted(tester, 'c-copy'), isFalse);
        expect(_c330Highlighted(tester, 'c-table'), isFalse);
      },
      variant: macOnly,
    );

    testWidgets(
      'a highlighted submenu chevron is drawn in fg0 and a disabled submenu item draws it in fg3 and never opens',
      (tester) async {
        final r = await _c330Show(
          tester,
          (r) => [
            r.item(
              'c-on',
              'Enabled Menu',
              children: [r.item('c-on-child', 'Child')],
            ),
            r.item(
              'c-off',
              'Disabled Menu',
              enabled: false,
              children: [r.item('c-off-child', 'Hidden Child')],
            ),
          ],
        );
        expect(_c330Chevron(tester, 'c-on'), OmColors.fg2, reason: 'idle');
        expect(_c330Chevron(tester, 'c-off'), OmColors.fg3, reason: 'off');
        final mouse = await _c330MouseIn(
          tester,
          tester.getCenter(_c330Item('c-on')),
        );
        expect(_c330Chevron(tester, 'c-on'), OmColors.fg0, reason: 'lit');
        await _c330MouseTo(tester, mouse, tester.getCenter(_c330Item('c-off')));
        expect(_c330Item('c-off-child'), findsNothing, reason: 'no hover open');
        expect(_c330Item('c-on-child'), findsNothing, reason: 'first closed');
        await tester.tapAt(tester.getCenter(_c330Item('c-off')));
        await tester.pump();
        expect(_c330Item('c-off-child'), findsNothing, reason: 'no click open');
        expect(r.closes, isEmpty);
        expect(r.ran, isEmpty);
      },
      variant: macOnly,
    );
    testWidgets(
      'a mouse click on a submenu item and on a nested submenu item chooses each once when the menu took the focus',
      (tester) => clickInSubmenus(tester, takes: true),
      variant: macOnly,
    );

    testWidgets(
      'a mouse click on a submenu item and on a nested submenu item chooses each once when the menu left the focus in a field',
      (tester) => clickInSubmenus(tester, takes: false),
      variant: macOnly,
    );
  });

  // ------------------------------------------------------- focus contracts

  group('focus contracts', () {
    testWidgets(
      'a menu that leaves the focus keeps it in the field and takes its keys before the field',
      (tester) async {
        final r = await _c330Show(
          tester,
          (r) => [r.item('c-a', 'Alpha'), r.item('c-b', 'Beta')],
          takesFocus: false,
          withField: true,
        );
        // Shown after the field has the focus and a caret in its text.
        r.fieldFocus.requestFocus();
        r.text.selection = const TextSelection.collapsed(offset: 5);
        await tester.pump();
        await tester.pump();
        expect(r.fieldFocus.hasPrimaryFocus, isTrue, reason: 'field focused');
        await _c330Keys(tester, [
          _c330Down,
          _c330Right,
          _c330Left,
          _c330Down,
          _c330Up,
        ]);
        expect(r.fieldFocus.hasPrimaryFocus, isTrue, reason: 'still focused');
        expect(
          r.text.selection,
          const TextSelection.collapsed(offset: 5),
          reason: 'the arrows went to the menu, not the caret',
        );
        expect(_c330Highlighted(tester, 'c-a'), isTrue);
        await _c330Key(tester, _c330Return);
        expect(r.ran, ['Alpha']);
        expect(r.text.text, 'hello world', reason: 'Return went to the menu');
        expect(r.fieldFocus.hasPrimaryFocus, isTrue);
      },
      variant: macOnly,
    );

    testWidgets(
      'a menu that takes the focus holds the primary focus and closes without restoring it when the focus moves elsewhere',
      (tester) async {
        final r = await _c330Show(
          tester,
          (r) => [r.item('c-a', 'Alpha'), r.item('c-b', 'Beta')],
          withField: true,
        );
        expect(
          FocusManager.instance.primaryFocus?.debugLabel,
          'editor-context-menu',
          reason: 'the menu took the focus',
        );
        expect(r.closes, isEmpty);
        r.fieldFocus.requestFocus();
        await tester.pump();
        await tester.pump();
        expect(r.closes, hasLength(1));
        expect(r.closes.single.chosen, isNull);
        expect(r.closes.single.restoreFocus, isFalse);
      },
      variant: macOnly,
    );

    testWidgets(
      'a menu that leaves the focus stays open for a click on the field and a click elsewhere closes it without restoring focus',
      (tester) async {
        final r = await _c330Show(
          tester,
          (r) => [r.item('c-a', 'Alpha'), r.item('c-b', 'Beta')],
          takesFocus: false,
          withField: true,
        );
        await tester.tapAt(tester.getCenter(find.byKey(const Key('c-field'))));
        await tester.pump();
        expect(r.closes, isEmpty, reason: 'a click on a field is inside');
        await tester.tapAt(const Offset(700, 550));
        await tester.pump();
        expect(r.closes, hasLength(1));
        expect(r.closes.single.chosen, isNull);
        expect(r.closes.single.restoreFocus, isFalse);
      },
      variant: macOnly,
    );

    testWidgets('a menu that took the focus closes for a click on the field', (
      tester,
    ) async {
      final r = await _c330Show(
        tester,
        (r) => [r.item('c-a', 'Alpha'), r.item('c-b', 'Beta')],
        withField: true,
      );
      await tester.tapAt(tester.getCenter(find.byKey(const Key('c-field'))));
      await tester.pump();
      expect(r.closes, hasLength(1));
      expect(r.closes.single.chosen, isNull);
      expect(r.closes.single.restoreFocus, isFalse);
    }, variant: macOnly);

    testWidgets(
      'a click on a disabled row leaves a menu open whether it took the focus or not and keeps a focused field focused',
      (tester) async {
        for (final takes in [true, false]) {
          final r = await _c330Show(
            tester,
            (r) => [
              r.item('c-off', 'Disabled', enabled: false),
              r.item('c-a', 'Alpha'),
            ],
            takesFocus: takes,
            withField: true,
          );
          if (!takes) {
            r.fieldFocus.requestFocus();
            await tester.pump();
          }
          await tester.tapAt(tester.getCenter(_c330Item('c-off')));
          await tester.pump();
          expect(r.closes, isEmpty, reason: 'takesFocus $takes stays open');
          if (!takes) {
            expect(
              r.fieldFocus.hasPrimaryFocus,
              isTrue,
              reason: 'the field keeps its focus',
            );
          }
          await tester.pumpWidget(const SizedBox.shrink());
        }
      },
      variant: macOnly,
    );
  });

  // ------------------------------------------------------ panel contracts

  group('panel contracts', () {
    const long =
        'A very long label that cannot fit within the one hundred and fifty '
        'pixel panel at all';

    testWidgets(
      'maxWidth caps a panel and cuts an enabled label with an ellipsis while a disabled label wraps to disabledMaxLines',
      (tester) async {
        await _c330Show(
          tester,
          (r) => [r.item('c-on', long), r.item('c-off', long, enabled: false)],
          maxWidth: 150,
          disabledMaxLines: 3,
        );
        final on = tester.renderObject<RenderParagraph>(
          _c330Label('c-on', long),
        );
        final off = tester.renderObject<RenderParagraph>(
          _c330Label('c-off', long),
        );
        expect(on.didExceedMaxLines, isTrue, reason: 'cut on one line');
        expect(_c330Lines(on), 1);
        expect(off.didExceedMaxLines, isTrue, reason: 'cut at 3 lines');
        expect(_c330Lines(off), 3);
        final panel = math.max(
          tester.getRect(_c330Item('c-on')).width,
          tester.getRect(_c330Item('c-off')).width,
        );
        expect(panel, lessThanOrEqualTo(150 + 0.5), reason: 'row <= panel');
        expect(panel, greaterThan(150 - 8 - 0.5), reason: 'fills the panel');
        expect(
          tester.getRect(_c330Item('c-off')).height,
          greaterThan(24 + 10),
          reason: 'the disabled row grows to its three lines',
        );
        expect(
          tester.getRect(_c330Item('c-on')).height,
          moreOrLessEquals(24, epsilon: 0.5),
        );
      },
      variant: macOnly,
    );

    testWidgets('a disabled label stays on one line by default', (
      tester,
    ) async {
      await _c330Show(
        tester,
        (r) => [r.item('c-off', long, enabled: false)],
        maxWidth: 150,
      );
      final off = tester.renderObject<RenderParagraph>(
        _c330Label('c-off', long),
      );
      expect(_c330Lines(off), 1);
      expect(
        tester.getRect(_c330Item('c-off')).height,
        moreOrLessEquals(24, epsilon: 0.5),
      );
    }, variant: macOnly);
  });

  // -------------------------------------------------- new items in place

  group('showing new items in place', () {
    testWidgets(
      'new items keep the root highlight on the same Key and close an open submenu',
      (tester) async {
        final r = await _c330Show(tester, (r) => r.tableMenu());
        await _c330Keys(tester, [_c330Down, _c330Down, _c330Right]);
        expect(_c330Item('c-above'), findsOneWidget, reason: 'fixture');
        r.items.value = [r.item('c-new', 'Brand New'), ...r.tableMenu()];
        await tester.pump();
        await tester.pump();
        expect(_c330Item('c-above'), findsNothing, reason: 'submenu closed');
        expect(_c330Highlighted(tester, 'c-table'), isTrue, reason: 'by Key');
        expect(_c330Highlighted(tester, 'c-new'), isFalse);
        expect(_c330Highlighted(tester, 'c-insert'), isFalse);
        expect(r.closes, isEmpty);
      },
      variant: macOnly,
    );

    testWidgets(
      'new items without the highlighted item or with it disabled clear the highlight',
      (tester) async {
        final r = await _c330Show(tester, (r) => r.tableMenu());
        await _c330Keys(tester, [_c330Down, _c330Down, _c330Down]);
        expect(_c330Highlighted(tester, 'c-paste'), isTrue, reason: 'fixture');
        r.items.value = [r.item('c-new', 'Brand New'), r.item('c-x', 'Other')];
        await tester.pump();
        expect(_c330Highlighted(tester, 'c-new'), isFalse);
        expect(_c330Highlighted(tester, 'c-x'), isFalse);
        r.items.value = [r.item('c-x', 'Other'), r.item('c-y', 'More')];
        await tester.pump();
        await _c330Keys(tester, [_c330Down, _c330Down]);
        expect(_c330Highlighted(tester, 'c-y'), isTrue, reason: 'fixture 2');
        r.items.value = [
          r.item('c-x', 'Other'),
          r.item('c-y', 'More', enabled: false),
        ];
        await tester.pump();
        expect(_c330Highlighted(tester, 'c-y'), isFalse, reason: 'disabled');
        expect(_c330Highlighted(tester, 'c-x'), isFalse);
      },
      variant: macOnly,
    );

    testWidgets('rebuilding with the same items keeps an open submenu open', (
      tester,
    ) async {
      final r = await _c330Show(tester, (r) => r.tableMenu());
      await _c330Keys(tester, [_c330Down, _c330Down, _c330Right]);
      expect(_c330Item('c-above'), findsOneWidget, reason: 'fixture');
      r.rebuild.value++;
      await tester.pump();
      expect(_c330Item('c-above'), findsOneWidget, reason: 'still open');
      expect(_c330Highlighted(tester, 'c-above'), isTrue, reason: 'child');
    }, variant: macOnly);
  });

  // --------------------------------------------------------------- semantics

  group('semantics', () {
    testWidgets(
      'each item button is a leaf node and only the checked item has a checked state',
      (tester) async {
        final semantics = tester.ensureSemantics();
        try {
          await _c330Show(
            tester,
            (r) => [
              r.item('c-a', 'Alpha'),
              r.item('c-b', 'Beta', checked: true),
              r.item('c-c', 'Gamma', enabled: false),
              r.item('c-d', 'Delta', children: [r.item('c-e', 'Epsilon')]),
            ],
          );
          for (final (key, label) in [
            ('c-a', 'Alpha'),
            ('c-b', 'Beta'),
            ('c-c', 'Gamma'),
            ('c-d', 'Delta'),
          ]) {
            final node = tester.getSemantics(_c330Item(key));
            expect(node.label, label);
            expect(node.childrenCount, 0, reason: '$label is one leaf node');
          }
          expect(
            tester.getSemantics(_c330Item('c-a')),
            isSemantics(
              label: 'Alpha',
              isButton: true,
              hasCheckedState: false,
              hasEnabledState: true,
              isEnabled: true,
            ),
          );
          expect(
            tester.getSemantics(_c330Item('c-b')),
            isSemantics(
              label: 'Beta',
              isButton: true,
              hasCheckedState: true,
              isChecked: true,
            ),
          );
          expect(
            tester.getSemantics(_c330Item('c-c')),
            isSemantics(
              label: 'Gamma',
              isButton: true,
              hasEnabledState: true,
              isEnabled: false,
            ),
          );
        } finally {
          semantics.dispose();
        }
      },
      variant: macOnly,
    );
  });

  // ------------------------------------- the keyboard on the editor paths

  group('keyboard on the editor paths', () {
    const plain = 'Plain words here.';

    testWidgets(
      'in live preview Down Down Return on the field menu copies the word and the field keeps its focus and selection',
      (tester) async {
        final m = await wi438Pump(tester, body: plain);
        await m.focus(plain);
        await m.rightClickWord(plain, 'words');
        expect(find.byType(EditorContextMenu), findsOneWidget);
        final selection = m.segmentSelection;
        // TEST-CHANGE (WI #332, R11): Insert Table... now leads the menu, so
        // Copy is the third item; the test name keeps its AC-map spelling.
        await wi438Keys(tester, [wi438Down, wi438Down, wi438Down]);
        await wi438Key(tester, wi438Enter);
        await pumpFrames(tester);
        expect(m.clip.text, 'words', reason: 'Down x3 is Copy');
        expect(find.byType(EditorContextMenu), findsNothing);
        expect(m.body, plain, reason: 'Return did not reach the field');
        expect(m.focusNode(plain).hasPrimaryFocus, isTrue);
        expect(m.segmentSelection, selection);
      },
      variant: macOnly,
    );

    testWidgets('in Source mode Down Return on the field menu cuts the word', (
      tester,
    ) async {
      final m = await wi438Pump(tester, body: plain, source: true);
      await m.focus(plain);
      await m.rightClickWord(plain, 'words');
      expect(find.byType(EditorContextMenu), findsOneWidget);
      // TEST-CHANGE (WI #332, R11): Insert Table... now leads the menu, so
      // Cut is the second item; the test name keeps its AC-map spelling.
      await wi438Keys(tester, [wi438Down, wi438Down]);
      await wi438Key(tester, wi438Enter);
      await pumpFrames(tester);
      expect(m.clip.text, 'words', reason: 'Down x2 is Cut');
      expect(m.body, 'Plain  here.');
      expect(find.byType(EditorContextMenu), findsNothing);
    }, variant: macOnly);

    testWidgets(
      'Escape closes the field menu and leaves the text and selection alone',
      (tester) async {
        final m = await wi438Pump(tester, body: plain);
        await m.focus(plain);
        await m.rightClickWord(plain, 'words');
        final selection = m.segmentSelection;
        expect(find.byType(EditorContextMenu), findsOneWidget);
        await wi438Key(tester, wi438Esc);
        await pumpFrames(tester);
        expect(find.byType(EditorContextMenu), findsNothing);
        expect(m.body, plain);
        expect(m.segmentSelection, selection);
        expect(m.focusNode(plain).hasPrimaryFocus, isTrue);
      },
      variant: macOnly,
    );

    testWidgets(
      'the arrow keys move the highlight of the field menu and not the caret',
      (tester) async {
        final m = await wi438Pump(tester, body: plain);
        await m.focus(plain);
        await m.rightClickWord(plain, 'words');
        final selection = m.segmentSelection;
        await wi438Keys(tester, [
          wi438Down,
          LogicalKeyboardKey.arrowRight,
          LogicalKeyboardKey.arrowLeft,
          wi438Up,
        ]);
        expect(find.byType(EditorContextMenu), findsOneWidget);
        expect(m.segmentSelection, selection, reason: 'the caret stayed');
        expect(m.body, plain);
      },
      variant: macOnly,
    );

    testWidgets('the rendered grid menu takes Down Down Return to Select All', (
      tester,
    ) async {
      const intro = 'Intro line';
      const header = '| Step | Notes |';
      const delim = '| --- | --- |';
      const row1 = '| Marker parser | done |';
      const body = '$intro\n$header\n$delim\n$row1\nBelow line';
      MacClipboard.install(tester, initial: 'clip');
      final b = await pumpTable(tester, body);
      await tester.pump();
      final boxes = b.segmentBoxes();
      final at = body.indexOf('parser') + 2;
      final rect = boxes.boxesFor(TextRange(start: at, end: at + 1)).first;
      final point = boxes.box.localToGlobal(
        Offset(rect.left + math.min(2.0, rect.width / 4), rect.center.dy),
      );
      final mouse = await tester.startGesture(
        point,
        kind: PointerDeviceKind.mouse,
        buttons: kSecondaryMouseButton,
      );
      await tester.pump();
      await mouse.up();
      await tester.pump();
      await mouse.removePointer();
      await tester.pumpAndSettle();
      expect(find.byType(EditorContextMenu), findsOneWidget);
      await wi438Keys(tester, [wi438Down, wi438Down]);
      await wi438Key(tester, wi438Enter);
      await pumpFrames(tester);
      expect(find.byType(EditorContextMenu), findsNothing);
      expect(
        b.selection(),
        TextSelection(baseOffset: 0, extentOffset: body.length),
      );
    }, variant: macOnly);
  });

  // ----------------------------- a menu left open when the focus leaves

  group('focus leaving a menu that keeps the focus in its row', () {
    testWidgets(
      'a row menu closes when the focus leaves its row and the keys then cut nothing',
      (tester) async {
        final m = await wi438Pump(
          tester,
          body: '- alpha plain words\n- beta field row',
        );
        final host = m.rowOf('alpha plain words')!;
        expect(host.$1.rowField(host.$2), isNull, reason: 'fixture: no field');
        await m.focus('beta field row');
        await m.rightClickWord('alpha plain words', 'plain');
        expect(find.byType(EditorContextMenu), findsOneWidget, reason: 'open');
        final focused = FocusManager.instance.primaryFocus;
        expect(focused, isNotNull, reason: 'a row holds the focus');

        focused!.unfocus();
        await tester.pump();
        await tester.pump();
        await tester.pump();
        expect(find.byType(EditorContextMenu), findsNothing, reason: 'closed');

        final before = m.body;
        await wi438Key(tester, wi438Down);
        await wi438Key(tester, wi438Enter);
        await pumpFrames(tester);
        expect(m.clip.text, wi438Clip, reason: 'no Cut or Copy ran');
        expect(m.body, before, reason: 'the stale menu cut nothing');
      },
      variant: macOnly,
    );

    testWidgets(
      'a long press on a field on Android shows the platform toolbar and not the shared menu',
      (tester) async {
        final text = TextEditingController(text: 'hello world');
        addTearDown(text.dispose);
        await tester.pumpWidget(
          MaterialApp(
            theme: buildOmTheme(),
            home: Scaffold(
              body: Center(
                child: TextField(
                  key: const Key('a-field'),
                  controller: text,
                  contextMenuBuilder: spellingAwareContextMenu,
                ),
              ),
            ),
          ),
        );
        await tester.longPress(find.byKey(const Key('a-field')));
        await tester.pump();
        await tester.pump(const Duration(milliseconds: 50));
        expect(
          find.byType(AdaptiveTextSelectionToolbar),
          findsOneWidget,
          reason: 'the platform toolbar',
        );
        expect(find.byType(EditorContextMenu), findsNothing);
      },
      variant: TargetPlatformVariant.only(TargetPlatform.android),
    );

    testWidgets(
      'a right click on a field on macOS shows the shared menu and not the platform toolbar',
      (tester) async {
        final m = await wi438Pump(tester, body: 'Plain words here.');
        await m.focus('Plain words here.');
        await m.rightClickWord('Plain words here.', 'words');
        expect(find.byType(EditorContextMenu), findsOneWidget);
        expect(find.byType(AdaptiveTextSelectionToolbar), findsNothing);
      },
      variant: macOnly,
    );
  });
}
