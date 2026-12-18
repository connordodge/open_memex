// WI #373 (C3, Spec #349 R26, R44): the edit field's host parameters the
// phone map uses. A host `controller` is the field's text (the host sets its
// selection and disposes it; the field reports every change of it, the first
// included, and never disposes it); `metrics` sizes the card text; `wikilinks`
// false drops the editor's own `[[` list (the phone shows LINK TO NOTE), true
// (the default) keeps it on a node and never on the central node. Invented
// note text only.
import 'package:material_ui/material_ui.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:open_memex_app/src/mind_map/mind_map_layout.dart';
import 'package:open_memex_app/src/widgets/mind_map/mind_map_edit_field.dart';
import 'package:open_memex_app/src/widgets/wikilink_autocomplete.dart';

import '../../support/font_fetch_hold.dart';

Future<void> _pump(
  WidgetTester tester, {
  TextEditingController? controller,
  MindMapRole role = MindMapRole.node,
  bool? wikilinks,
  MindMapMetrics? metrics,
  void Function(String)? onChanged,
  String text = 'Belém Tower',
}) async {
  await tester.pumpWidget(
    ProviderScope(
      child: MaterialApp(
        home: Scaffold(
          body: Align(
            alignment: Alignment.topLeft,
            child: SizedBox(
              width: 200,
              height: 34,
              child: MindMapEditField(
                key: const Key('field'),
                text: text,
                role: role,
                textInset: 13,
                size: const Size(200, 34),
                central: role == MindMapRole.central,
                controller: controller,
                wikilinks: wikilinks ?? true,
                metrics: metrics ?? MindMapMetrics.desktop,
                onChanged: onChanged ?? (_) {},
                onEnd: (_) {},
              ),
            ),
          ),
        ),
      ),
    ),
  );
  await tester.pump();
}

void main() {
  holdFontFetches();

  testWidgets(
    'with a host controller the field shows its text and reports each change of it from the first',
    (tester) async {
      final controller = TextEditingController(text: 'Belém Tower')
        ..selection = const TextSelection.collapsed(offset: 5);
      addTearDown(controller.dispose);
      final changes = <String>[];
      await _pump(tester, controller: controller, onChanged: changes.add);

      expect(find.byType(EditableText), findsOneWidget);
      expect(
        tester.widget<EditableText>(find.byType(EditableText)).controller,
        same(controller),
      );
      expect(controller.text, 'Belém Tower');
      expect(
        controller.selection,
        const TextSelection.collapsed(offset: 5),
        reason: 'the host chose the caret',
      );
      expect(changes, isEmpty, reason: 'nothing changed yet');

      controller.text = 'Belém Tower at dusk';
      await tester.pump();

      expect(changes, ['Belém Tower at dusk']);

      controller.text = 'Belém';
      await tester.pump();
      controller.text = 'Belém';
      await tester.pump();

      expect(changes, ['Belém Tower at dusk', 'Belém'], reason: 'once each');
    },
  );

  testWidgets('the field does not dispose a host controller', (tester) async {
    final controller = TextEditingController(text: 'Belém Tower');
    addTearDown(controller.dispose);
    await _pump(tester, controller: controller);

    await tester.pumpWidget(const SizedBox());

    controller.text = 'still usable';
    expect(controller.text, 'still usable');
  });

  testWidgets(
    'without a host controller the field holds the text with the caret at its end',
    (tester) async {
      await _pump(tester);

      final editable = tester.widget<EditableText>(find.byType(EditableText));
      expect(editable.controller.text, 'Belém Tower');
      expect(
        editable.controller.selection,
        const TextSelection.collapsed(offset: 11),
      );
    },
  );

  testWidgets(
    'on a node the editor own link list is mounted by default and not with wikilinks off',
    (tester) async {
      await _pump(tester);
      expect(find.byType(WikilinkAutocomplete), findsOneWidget);

      await _pump(tester, wikilinks: false);
      expect(find.byType(WikilinkAutocomplete), findsNothing);
    },
  );

  testWidgets('on the central node the link list is never mounted', (
    tester,
  ) async {
    await _pump(tester, role: MindMapRole.central, wikilinks: true);

    expect(find.byType(WikilinkAutocomplete), findsNothing);
  });

  testWidgets('the metrics the field gets set the central text inset', (
    tester,
  ) async {
    await _pump(tester, role: MindMapRole.central);
    final desktop = tester.getTopLeft(find.byType(EditableText)).dx;
    await _pump(
      tester,
      role: MindMapRole.central,
      metrics: MindMapMetrics.phone,
    );
    final phone = tester.getTopLeft(find.byType(EditableText)).dx;

    final narrower =
        MindMapMetrics.desktop.central.padX - MindMapMetrics.phone.central.padX;
    expect(narrower, greaterThan(0));
    expect(phone, closeTo(desktop - narrower, 0.01));
  });
}
