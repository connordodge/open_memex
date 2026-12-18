// WI #374 (C4, Spec #349 R46, R54, R55; rulings D2, D6, D15): the phone node
// menu's `Turn into note`. It calls A8's `createNoteFromMindMapNode` (one
// `POST /notes`: the node text as the title, A2's `turnIntoNoteBody` as the
// body), then runs A2's `TurnIntoNote` through A4's controller: the node
// becomes `[[Title]]`, its children stay, one undo step, and undoing it
// leaves the created note. A refused create shows its text in the phone's
// write-error alert and changes nothing; it is disabled on a node holding a
// link and while writes are blocked; a second press while one is on its way
// does nothing.
//
// The map: "Where to stay" holds `Book by Friday` (0.0) with one
// continuation line and one child `Deposit`, then the link `[[Lisbon stays]]`
// (0.1); "Eat & drink" holds `Time Out Market` (1.0). Invented note text
// only.
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:open_memex_app/src/mind_map/mind_map_document.dart';
import 'package:open_memex_app/src/mind_map/mind_map_edits.dart';

import '../../support/fake_vault_server.dart' show FakeServerFailure;
import '../../support/font_fetch_hold.dart';
import '../../support/mobile_map_pump.dart';
import '../../support/mobile_note_actions_rig.dart' show wi263TextUnder;
import '../../support/wi374_map_menus.dart';

final _ios = TargetPlatformVariant.only(TargetPlatform.iOS);

const _body =
    '- Where to stay\n'
    '  - Book by Friday\n'
    '    Ask for the top floor.\n'
    '    - Deposit\n'
    '  - [[Lisbon stays]]\n'
    '- Eat & drink\n'
    '  - Time Out Market\n';

/// The shown write-error alert's text.
String _writeError(WidgetTester tester) {
  final alert = find.byKey(const Key('mobile-write-error'));
  expect(alert, findsOneWidget, reason: 'the write-error alert shows');
  return wi263TextUnder(tester, alert);
}

Future<(MobileMapRig, Wi374Routes)> _pump(
  WidgetTester tester, {
  List<String>? features = mobileMapFeatures,
}) async {
  final rig = await pumpMobileMap(tester, body: _body, features: features);
  return (rig, wi374Routes(rig));
}

String _nodeText(MobileMapRig rig, List<int> path) {
  var node = rig.ms().doc.central;
  for (final i in path) {
    node = node.children[i];
  }
  return node.text;
}

void main() {
  holdFontFetches();

  group('AC14 Turn into note', () {
    testWidgets(
      'Turn into note on Book by Friday posts one note with its continuation line and links the node in one undo step',
      (tester) async {
        final (rig, routes) = await _pump(tester);
        await wi374OpenNodeMenu(rig, '0.0');
        await rig.tapKey('mobile-map-node-turn');
        await rig.fireDebounce();

        expect(routes.posts, hasLength(1));
        final post = routes.posts.single;
        expect(post['title'], 'Book by Friday');
        expect(
          post['content_md'],
          turnIntoNoteBody(MindMapDocument.parse(lisbonTitle, _body), [0, 0]),
        );
        expect(post['content_md'], contains('Ask for the top floor.'));
        expect(post['content_md'], isNot(contains('#')));

        expect(_nodeText(rig, [0, 0]), '[[Book by Friday]]');
        expect(
          rig.ms().doc.central.children[0].children[0].children.map(
            (n) => n.text,
          ),
          ['Deposit'],
          reason: 'its child stays',
        );
        final patch = rig.patches().single;
        expect(patch['content_md'], contains('  - [[Book by Friday]]\n'));
        expect(patch['content_md'], contains('    - Deposit\n'));
        expect(rig.ms().undoLabel, 'Turn “Book by Friday” into a note');

        rig.map().undo();
        await rig.settle();
        await rig.fireDebounce();
        expect(_nodeText(rig, [0, 0]), 'Book by Friday');
        expect(rig.ms().canUndo, isFalse, reason: 'one undo step');
        expect(
          rig.notes.notes.values.where((n) => n.title == 'Book by Friday'),
          hasLength(1),
          reason: 'the created note still exists',
        );
        expect(routes.posts, hasLength(1), reason: 'undo creates nothing');
      },
      variant: _ios,
    );
  });

  group('AC15 Turn into note body and guards', () {
    testWidgets(
      'Turn into note on a node without continuation lines posts a heading body',
      (tester) async {
        final (rig, routes) = await _pump(tester);
        await wi374OpenNodeMenu(rig, '1.0');
        await rig.tapKey('mobile-map-node-turn');
        await rig.fireDebounce();

        expect(routes.posts, hasLength(1));
        expect(routes.posts.single['title'], 'Time Out Market');
        expect(routes.posts.single['content_md'], '# Time Out Market\n\n');
        expect(_nodeText(rig, [1, 0]), '[[Time Out Market]]');
      },
      variant: _ios,
    );

    testWidgets(
      'Turn into note is disabled on a node that already holds a link',
      (tester) async {
        final semantics = tester.ensureSemantics();
        final (rig, routes) = await _pump(tester);
        // A tap on the link chip opens the linked note (D14): select it
        // through the controller.
        await rig.actualSizeOn('0.1');
        rig.map().select(const [0, 1]);
        await rig.settle();
        await wi374ReopenNodeMenu(rig);
        expect(wi374Enabled(tester, 'mobile-map-node-turn'), isFalse);
        expect(wi374Enabled(tester, 'mobile-map-node-task'), isTrue);
        await wi374TapAnyway(tester, 'mobile-map-node-turn');
        await rig.fireDebounce();
        expect(routes.posts, isEmpty);
        expect(rig.patches(), isEmpty);
        semantics.dispose();
      },
      variant: _ios,
    );

    testWidgets(
      'two semantics taps on Turn into note in one frame send exactly one POST',
      (tester) async {
        final semantics = tester.ensureSemantics();
        final (rig, routes) = await _pump(tester);
        await wi374OpenNodeMenu(rig, '1.0');
        expect(wi374Enabled(tester, 'mobile-map-node-turn'), isTrue);

        wi374DoubleSemanticsTap(tester, 'mobile-map-node-turn');
        await rig.settle();
        await rig.fireDebounce();

        expect(routes.posts, hasLength(1));
        expect(rig.ms().undoLabel, 'Turn “Time Out Market” into a note');
        rig.map().undo();
        await rig.settle();
        expect(rig.ms().canUndo, isFalse, reason: 'one TurnIntoNote step');
        semantics.dispose();
      },
      variant: _ios,
    );
  });

  group('AC15 Turn into note on sibling twins and a busy create', () {
    testWidgets(
      'Turn into note on the second of two siblings with the same text turns that sibling',
      (tester) async {
        final rig = await pumpMobileMap(
          tester,
          body:
              '- Where to stay\n'
              '  - Book by Friday\n'
              '  - Book by Friday\n'
              '    Ask for the top floor.\n',
        );
        final routes = wi374Routes(rig);
        await wi374OpenNodeMenu(rig, '0.1');
        await rig.tapKey('mobile-map-node-turn');
        await rig.fireDebounce();

        expect(routes.posts, hasLength(1));
        expect(
          routes.posts.single['content_md'],
          contains('Ask for the top floor.'),
          reason: 'the note holds the second sibling continuation line',
        );
        expect(_nodeText(rig, [0, 1]), '[[Book by Friday]]');
        expect(_nodeText(rig, [0, 0]), 'Book by Friday', reason: 'the first');
      },
      variant: _ios,
    );

    testWidgets(
      'a second Turn into note while the first create is on its way sends no second POST',
      (tester) async {
        final (rig, routes) = await _pump(tester);
        await wi374OpenNodeMenu(rig, '1.0');
        rig.server.hold();
        await rig.tapKey('mobile-map-node-turn');
        expect(routes.posts, hasLength(1), reason: 'the first POST is out');

        // The create has not answered: the menu opens again and its Turn
        // into note row takes a tap.
        await wi374ReopenNodeMenu(rig);
        await rig.tapKey('mobile-map-node-turn');
        rig.server.release();
        await rig.settle();
        await rig.fireDebounce();

        expect(routes.posts, hasLength(1), reason: 'the busy guard');
        expect(
          find.byKey(const Key('mobile-write-error')),
          findsNothing,
          reason: 'no 409 for a second create',
        );
        expect(_nodeText(rig, [1, 0]), '[[Time Out Market]]');
        expect(rig.ms().undoLabel, 'Turn “Time Out Market” into a note');
        rig.map().undo();
        await rig.settle();
        expect(rig.ms().canUndo, isFalse, reason: 'one TurnIntoNote step');
      },
      variant: _ios,
    );
  });

  group('AC16 Turn into note refusals', () {
    testWidgets(
      'Turn into note on a title that exists shows the duplicate error and changes nothing',
      (tester) async {
        final (rig, routes) = await _pump(tester);
        rig.notes.seed(
          id: '01M7C4TOM00000000000000374',
          title: 'Time Out Market',
          body: 'Stalls by the river.\n',
        );
        await wi374OpenNodeMenu(rig, '1.0');
        await rig.tapKey('mobile-map-node-turn');
        await rig.fireDebounce();

        expect(routes.posts, hasLength(1), reason: 'the refused create');
        expect(
          _writeError(tester),
          'A note called “Time Out Market” already exists',
        );
        expect(rig.patches(), isEmpty, reason: '0 PATCH');
        expect(_nodeText(rig, [1, 0]), 'Time Out Market');
        expect(rig.ms().canUndo, isFalse);
      },
      variant: _ios,
    );

    testWidgets(
      'Turn into note on a title the server rejects shows the server title error',
      (tester) async {
        final (rig, routes) = await _pump(tester);
        routes
          ..rejectTitle = 'Time Out Market'
          ..rejectMessage = 'title must not end with Market';
        await wi374OpenNodeMenu(rig, '1.0');
        await rig.tapKey('mobile-map-node-turn');
        await rig.fireDebounce();

        expect(_writeError(tester), 'title must not end with Market');
        expect(rig.patches(), isEmpty);
        expect(_nodeText(rig, [1, 0]), 'Time Out Market');
      },
      variant: _ios,
    );

    testWidgets(
      'while writes are blocked Turn into note is disabled with Needs a connection to nas',
      (tester) async {
        final semantics = tester.ensureSemantics();
        final (rig, routes) = await _pump(tester);
        await rig.selectNode('1.0');
        await wi374GoOffline(rig);
        await wi374ReopenNodeMenu(rig);

        expect(wi374Texts(rig, 'mobile-map-node-turn'), [
          'Turn into note',
          'Needs a connection to nas',
        ]);
        expect(wi374Enabled(tester, 'mobile-map-node-turn'), isFalse);
        await wi374TapAnyway(tester, 'mobile-map-node-turn');
        expect(routes.posts, isEmpty);
        semantics.dispose();
      },
      variant: _ios,
    );

    testWidgets(
      'a server unreachable at call time shows the unreachable message in the write error alert',
      (tester) async {
        final (rig, routes) = await _pump(tester);
        await wi374OpenNodeMenu(rig, '1.0');
        rig.server.failure = FakeServerFailure.refused;
        await rig.tapKey('mobile-map-node-turn');
        await rig.fireDebounce();

        expect(
          _writeError(tester),
          matches(RegExp(r'couldn.t (reach|confirm with) nas')),
        );
        expect(_nodeText(rig, [1, 0]), 'Time Out Market');
        expect(rig.ms().canUndo, isFalse);
      },
      variant: _ios,
    );

    testWidgets(
      'on a server without mind maps Turn into note shows Update memex to use mind maps and sends nothing',
      (tester) async {
        final (rig, routes) = await _pump(tester, features: null);
        await wi374OpenNodeMenu(rig, '1.0');
        await rig.tapKey('mobile-map-node-turn');
        await rig.fireDebounce();

        expect(_writeError(tester), 'Update memex to use mind maps');
        expect(routes.posts, isEmpty);
        expect(rig.patches(), isEmpty);
      },
      variant: _ios,
    );
  });
}
