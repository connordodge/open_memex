// WI #360 (A6, Spec #349 R29, rulings D11, D13; review r1 finding 3): the
// `MindMapKeyMap` widget on its own, with a recording `MindMapKeyTarget`.
// Platform-neutral Shortcuts and Actions around a focus node: a key the
// target does not act on goes on up the focus tree; extra keys come in
// through `shortcuts` and `actions`; a target registers and unregisters
// through `MindMapKeyMap.register`. C3 (#373) and #362 build on these
// contracts.
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:open_memex_app/src/widgets/mind_map/mind_map_key_map.dart';

/// A target that records what the key map hands it. [acting] is the set of
/// actions it acts on (null: all of them); [types] whether it takes typing.
class _Wi360Target implements MindMapKeyTarget {
  Set<MindMapKeyAction>? acting;
  bool types = true;
  final acted = <MindMapKeyAction>[];
  final typed = <String>[];

  @override
  bool canAct(MindMapKeyAction action) => acting?.contains(action) ?? true;

  @override
  void act(MindMapKeyAction action) => acted.add(action);

  @override
  bool type(String character) {
    if (!types) return false;
    typed.add(character);
    return true;
  }
}

class _Wi360Registrar extends StatefulWidget {
  const _Wi360Registrar({super.key, required this.target, required this.child});

  final MindMapKeyTarget target;
  final Widget child;

  @override
  State<_Wi360Registrar> createState() => _Wi360RegistrarState();
}

class _Wi360RegistrarState extends State<_Wi360Registrar> {
  VoidCallback? unregister;
  bool registered = false;

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    unregister?.call();
    unregister = MindMapKeyMap.register(context, widget.target);
    registered = unregister != null;
  }

  @override
  void dispose() {
    unregister?.call();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) => widget.child;
}

class _Wi360Rig {
  _Wi360Rig(this.tester);

  final WidgetTester tester;
  final focus = FocusNode(debugLabel: 'wi360 map focus');

  /// The keys that reached a Focus above the key map.
  final above = <LogicalKeyboardKey>[];
  final registrar = GlobalKey<_Wi360RegistrarState>();

  Future<void> pump(
    _Wi360Target target, {
    Map<ShortcutActivator, Intent> shortcuts = const {},
    Map<Type, Action<Intent>> actions = const {},
  }) async {
    await tester.pumpWidget(
      MaterialApp(
        home: Focus(
          onKeyEvent: (node, event) {
            // Key downs and repeats of keys that are not modifiers.
            final modifier = {
              LogicalKeyboardKey.altLeft,
              LogicalKeyboardKey.metaLeft,
              LogicalKeyboardKey.controlLeft,
              LogicalKeyboardKey.shiftLeft,
            }.contains(event.logicalKey);
            if (event is! KeyUpEvent && !modifier) above.add(event.logicalKey);
            return KeyEventResult.ignored;
          },
          child: MindMapKeyMap(
            shortcuts: shortcuts,
            actions: actions,
            child: _Wi360Registrar(
              key: registrar,
              target: target,
              child: Focus(
                focusNode: focus,
                autofocus: true,
                child: const SizedBox(width: 10, height: 10),
              ),
            ),
          ),
        ),
      ),
    );
    await tester.pump();
    expect(focus.hasPrimaryFocus, isTrue);
  }
}

void main() {
  group('AC17 the key map widget (D13)', () {
    testWidgets(
      'a key map registers its target and a key reaches act only while canAct allows it',
      (tester) async {
        final rig = _Wi360Rig(tester);
        addTearDown(rig.focus.dispose);
        final target = _Wi360Target();
        await rig.pump(target);
        expect(rig.registrar.currentState!.registered, isTrue);

        await tester.sendKeyEvent(LogicalKeyboardKey.tab);
        expect(target.acted, [MindMapKeyAction.addChild]);
        expect(rig.above, isEmpty, reason: 'a key that acts stops here');

        target.acting = {MindMapKeyAction.addSiblingBelow};
        await tester.sendKeyEvent(LogicalKeyboardKey.tab);
        expect(target.acted, [MindMapKeyAction.addChild], reason: 'disabled');
        expect(
          rig.above,
          contains(LogicalKeyboardKey.tab),
          reason: 'a disabled action lets its key go on',
        );

        // The app moved the focus on with that Tab: back to the map.
        rig.focus.requestFocus();
        await tester.pump();
        await tester.sendKeyEvent(LogicalKeyboardKey.enter);
        expect(target.acted.last, MindMapKeyAction.addSiblingBelow);
      },
    );

    testWidgets(
      'register gives null without a key map above and a stop call that only unregisters its own target',
      (tester) async {
        VoidCallback? none = () {};
        await tester.pumpWidget(
          MaterialApp(
            home: Builder(
              builder: (context) {
                none = MindMapKeyMap.register(context, _Wi360Target());
                return const SizedBox();
              },
            ),
          ),
        );
        expect(none, isNull, reason: 'no key map above');

        final rig = _Wi360Rig(tester);
        addTearDown(rig.focus.dispose);
        final first = _Wi360Target();
        await rig.pump(first);
        late VoidCallback stopSecond;
        final second = _Wi360Target();
        final context = tester.element(find.byType(SizedBox).last);
        stopSecond = MindMapKeyMap.register(context, second)!;

        await tester.sendKeyEvent(LogicalKeyboardKey.tab);
        expect(first.acted, isEmpty, reason: 'the newest target has the keys');
        expect(second.acted, [MindMapKeyAction.addChild]);

        // The old target stopping does not take the keys from the new one.
        rig.registrar.currentState!.unregister!();
        await tester.sendKeyEvent(LogicalKeyboardKey.tab);
        expect(second.acted, hasLength(2));

        stopSecond();
        await tester.sendKeyEvent(LogicalKeyboardKey.tab);
        expect(second.acted, hasLength(2), reason: 'no target: keys go on');
        expect(rig.above, contains(LogicalKeyboardKey.tab));
      },
    );

    testWidgets(
      'a held create delete or fold key acts once and its repeats are swallowed while arrows act on every repeat',
      (tester) async {
        final rig = _Wi360Rig(tester);
        addTearDown(rig.focus.dispose);
        final target = _Wi360Target();
        await rig.pump(target);

        Future<void> hold(
          LogicalKeyboardKey key, [
          List<LogicalKeyboardKey> mods = const [],
        ]) async {
          for (final m in mods) {
            await tester.sendKeyDownEvent(m);
          }
          await tester.sendKeyDownEvent(key);
          for (var i = 0; i < 3; i++) {
            await tester.sendKeyRepeatEvent(key);
          }
          await tester.sendKeyUpEvent(key);
          for (final m in mods.reversed) {
            await tester.sendKeyUpEvent(m);
          }
        }

        await hold(LogicalKeyboardKey.tab);
        await hold(LogicalKeyboardKey.enter);
        await hold(LogicalKeyboardKey.backspace);
        await hold(LogicalKeyboardKey.delete);
        await hold(LogicalKeyboardKey.period, [LogicalKeyboardKey.altLeft]);
        expect(target.acted, [
          MindMapKeyAction.addChild,
          MindMapKeyAction.addSiblingBelow,
          MindMapKeyAction.delete,
          MindMapKeyAction.delete,
          MindMapKeyAction.fold,
        ]);
        expect(rig.above, isEmpty, reason: 'every repeat was swallowed');

        target.acted.clear();
        await hold(LogicalKeyboardKey.arrowDown);
        expect(target.acted, List.filled(4, MindMapKeyAction.down));

        // A repeat of a key the target does not act on goes on.
        target.acting = const {};
        await tester.sendKeyDownEvent(LogicalKeyboardKey.tab);
        rig.above.clear();
        await tester.sendKeyRepeatEvent(LogicalKeyboardKey.tab);
        expect(rig.above, [LogicalKeyboardKey.tab]);
        await tester.sendKeyUpEvent(LogicalKeyboardKey.tab);
      },
    );

    testWidgets(
      'a printable key types on the target and a chord or a refused key goes on',
      (tester) async {
        final rig = _Wi360Rig(tester);
        addTearDown(rig.focus.dispose);
        final target = _Wi360Target();
        await rig.pump(target);

        await tester.sendKeyEvent(LogicalKeyboardKey.keyQ);
        expect(target.typed, ['q']);
        expect(rig.above, isEmpty);

        await tester.sendKeyDownEvent(LogicalKeyboardKey.controlLeft);
        await tester.sendKeyEvent(LogicalKeyboardKey.keyQ);
        await tester.sendKeyUpEvent(LogicalKeyboardKey.controlLeft);
        await tester.sendKeyDownEvent(LogicalKeyboardKey.metaLeft);
        await tester.sendKeyEvent(LogicalKeyboardKey.keyQ);
        await tester.sendKeyUpEvent(LogicalKeyboardKey.metaLeft);
        expect(target.typed, ['q'], reason: 'a chord is not typing');
        expect(rig.above, contains(LogicalKeyboardKey.keyQ));

        rig.above.clear();
        target.types = false;
        await tester.sendKeyEvent(LogicalKeyboardKey.keyQ);
        expect(target.typed, ['q'], reason: 'the target refused');
        expect(rig.above, [LogicalKeyboardKey.keyQ]);
      },
    );

    testWidgets(
      'extra shortcuts and actions merge over the table and Command L is unbound until given',
      (tester) async {
        final rig = _Wi360Rig(tester);
        addTearDown(rig.focus.dispose);
        final target = _Wi360Target();
        await rig.pump(target);

        Future<void> commandL() async {
          await tester.sendKeyDownEvent(LogicalKeyboardKey.metaLeft);
          await tester.sendKeyEvent(LogicalKeyboardKey.keyL);
          await tester.sendKeyUpEvent(LogicalKeyboardKey.metaLeft);
        }

        await commandL();
        expect(target.acted, isEmpty, reason: 'Command L is #362s to bind');
        expect(rig.above, contains(LogicalKeyboardKey.keyL));

        final extra = <String>[];
        await rig.pump(
          target,
          shortcuts: {
            mindMapLinkActivator: const MindMapKeyIntent(MindMapKeyAction.link),
            const SingleActivator(LogicalKeyboardKey.keyJ):
                const _Wi360Intent(),
          },
          actions: {
            _Wi360Intent: CallbackAction<_Wi360Intent>(
              onInvoke: (_) {
                extra.add('j');
                return null;
              },
            ),
          },
        );
        await commandL();
        expect(target.acted, [MindMapKeyAction.link]);

        await tester.sendKeyEvent(LogicalKeyboardKey.keyJ);
        expect(extra, ['j'], reason: 'an extra action runs');

        await tester.sendKeyEvent(LogicalKeyboardKey.tab);
        expect(
          target.acted.last,
          MindMapKeyAction.addChild,
          reason: 'the table still works',
        );
      },
    );
  });

  group('AC17 the key table (D13)', () {
    test(
      'create delete fold and toggle keys ignore repeats and arrows repeat',
      () {
        const once = {
          MindMapKeyAction.addSiblingBelow,
          MindMapKeyAction.addSiblingAbove,
          MindMapKeyAction.addMainBranch,
          MindMapKeyAction.addChild,
          MindMapKeyAction.addParent,
          MindMapKeyAction.delete,
          MindMapKeyAction.deleteKeepChildren,
          MindMapKeyAction.fold,
          MindMapKeyAction.foldSiblings,
          MindMapKeyAction.toggleTask,
          MindMapKeyAction.toggleDone,
          MindMapKeyAction.toggleHints,
          MindMapKeyAction.edit,
        };
        const arrows = {
          MindMapKeyAction.up,
          MindMapKeyAction.down,
          MindMapKeyAction.left,
          MindMapKeyAction.right,
        };
        final seen = <MindMapKeyAction>{};
        for (final b in mindMapKeyBindings) {
          seen.add(b.action);
          final reason = '${b.action.name} on ${b.key.keyLabel}';
          if (once.contains(b.action)) {
            expect(b.repeats, isFalse, reason: reason);
          }
          if (arrows.contains(b.action)) {
            expect(b.repeats, isTrue, reason: reason);
          }
          expect(b.activator.includeRepeats, b.repeats, reason: reason);
          expect(b.anyPress.includeRepeats, isTrue, reason: reason);
          expect(b.activator.control, b.control, reason: reason);
          expect(b.activator.shift, b.shift, reason: reason);
          expect(b.activator.alt, b.alt, reason: reason);
          expect(b.activator.meta, b.meta, reason: reason);
        }
        expect(
          seen.containsAll(once),
          isTrue,
          reason: 'every once key is bound',
        );
        expect(seen.containsAll(arrows), isTrue);
        expect(
          seen,
          isNot(contains(MindMapKeyAction.link)),
          reason: 'Command L is #362s to bind',
        );
      },
    );
  });
}

class _Wi360Intent extends Intent {
  const _Wi360Intent();
}
