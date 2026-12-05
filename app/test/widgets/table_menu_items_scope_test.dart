// #325 mutation follow-up: building the table menu items reads the provider
// scope for the vault's write access once, from the menu's callback. That
// read must not subscribe the right clicked field to the scope
// (`listen: false`): the field then rebuilds for no scope change of its own.
import 'package:flutter/widgets.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:open_memex_app/src/state/vault_access_state.dart';
import 'package:open_memex_app/src/widgets/editor/table_menu_items.dart';

/// A field stand in that counts its builds and builds the table menu items
/// of its own context on demand, as a right click does.
class _W325Field extends StatefulWidget {
  const _W325Field(this.builds, this.controller);

  final List<int> builds;
  final TextEditingController controller;

  @override
  State<_W325Field> createState() => _W325FieldState();
}

class _W325FieldState extends State<_W325Field> {
  void openMenu() => sourceTableMenuItems(context, widget.controller);

  @override
  Widget build(BuildContext context) {
    widget.builds.add(widget.builds.length);
    return const SizedBox();
  }
}

ProviderContainer _w325Container() =>
    ProviderContainer(overrides: [vaultAccessProvider.overrideWithValue(null)]);

void main() {
  testWidgets(
    'building the table menu items does not subscribe the field to the provider scope',
    (tester) async {
      final first = _w325Container();
      final second = _w325Container();
      addTearDown(first.dispose);
      addTearDown(second.dispose);
      final controller = TextEditingController(text: '| a |\n| - |\n| b |');
      addTearDown(controller.dispose);
      final builds = <int>[];
      final field = _W325Field(builds, controller);
      Widget tree(ProviderContainer c) => Directionality(
        textDirection: TextDirection.ltr,
        child: UncontrolledProviderScope(container: c, child: field),
      );

      await tester.pumpWidget(tree(first));
      expect(builds, hasLength(1), reason: 'fixture: built once');

      tester.state<_W325FieldState>(find.byType(_W325Field)).openMenu();

      // A new container under the scope notifies its dependents only.
      await tester.pumpWidget(tree(second));
      expect(
        builds,
        hasLength(1),
        reason: 'the menu read is not a dependency of the field',
      );
    },
  );
}
