// WI #264 (B7) part 2 (Spec #248 Req 45; boards A4.5, A4.9; pack 264): the
// Mobile app's conflict view in B4's editor conflict slot. On a non-daily
// note whose save met a line changed on both sides it shows the danger
// banner, every conflicting place in note order (the local lines under
// "THIS IPHONE" or "THIS IPAD", the server's under "ON <SERVER>"), "Copy my
// text" and "Reload from <server>" (the A4.9 discard confirm). The person
// keeps typing: the view keeps its last conflict while the text is dirty or
// saving, takes a newer conflict's data, and clears once a save goes
// through (lead ruling Q1). A conflict with no merge data (a held conflict
// restored from the queue, a server title rename) re-fetches the server
// body and computes the hunks itself (lead ruling L-264b-2). The view sits
// between the header and the field, capped in height, scrolling inside
// (lead ruling L-264b-1).
//
// Every test pumps the Mobile app under the iOS variant (A0's mobile_pump
// through B4's editor rig) with "Garden plan" behind a versioned store
// (`mobile_conflict_rig.dart`). Time is the rig's FakeClock.
import 'package:flutter/rendering.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:open_memex_app/src/mobile/editor/conflict_view.dart';
import 'package:open_memex_app/src/mobile/editor/mobile_editor.dart';
import 'package:open_memex_app/src/state/device_word.dart';
import 'package:open_memex_app/src/state/editor_controller.dart';
import 'package:open_memex_app/src/state/hosted_connection_state.dart';
import 'package:open_memex_app/src/state/hosted_identity.dart';
import 'package:open_memex_app/src/state/vault_state.dart';
import 'package:open_memex_app/src/theme/colors.dart';

import '../../support/font_fetch_hold.dart';
import '../../support/mobile_conflict_rig.dart';
import '../../support/mobile_editor_rig.dart';
import '../../support/mobile_pump.dart';
import '../../support/mobile_shell_rig.dart' show shown;

final _ios = TargetPlatformVariant.only(TargetPlatform.iOS);

// The one-hunk conflict: line 3 changed on both sides.
const _mine40 =
    '## Spring\n'
    '- Move the rhubarb to the shady bed\n'
    '- Order bulbs: alliums and 40 tulips\n'
    '- Net the brassicas before March\n';
const _potatoes =
    '## Spring\n'
    '- Move the rhubarb to the shady bed\n'
    '- Order bulbs and seed potatoes\n'
    '- Net the brassicas before March\n';

const _banner = 'This line changed on nas too. Nothing was saved.';
const _pill = 'Not saved to nas yet';

/// The conflict view's own tree.
Finder get _view => find.byType(ConflictView);

/// Hunk block [n], built (in or out of the view's scrolled area).
Finder _hunk(int n) => find.byKey(wi264HunkKey(n), skipOffstage: false);

/// The text of hunk block [n], in tree order.
String _hunkText(WidgetTester tester, int n) {
  expect(_hunk(n), findsOneWidget, reason: 'hunk $n is shown');
  return textUnder(tester, _hunk(n));
}

/// Every text of the open editor.
String _editorText(WidgetTester tester) =>
    textUnder(tester, find.byType(MobileEditor));

/// Expects [parts] to appear in [text] in this order.
void _inOrder(String text, List<String> parts) {
  var at = -1;
  for (final p in parts) {
    final i = text.indexOf(p, at + 1);
    expect(i, greaterThan(at), reason: '"$p" follows in: $text');
    at = i;
  }
}

/// Scrolls [key]'s control into view inside the conflict view, then taps it
/// and lets the app settle.
Future<void> _tapKey(WidgetTester tester, Key key) async {
  final target = find.byKey(key, skipOffstage: false);
  expect(target, findsOneWidget, reason: '$key is shown');
  await tester.ensureVisible(target);
  await settleMobile(tester);
  final hit = shown(find.byKey(key));
  expect(hit, findsOneWidget, reason: '$key can be tapped');
  await tester.tap(hit);
  await settleMobile(tester);
}

/// Pumps the app, opens Garden plan and lets a save meet the one-hunk
/// conflict.
Future<ConflictRig> _inConflict(
  WidgetTester tester, {
  List<Override> overrides = const [],
  double? textScale,
}) async {
  final rig = await pumpConflictApp(tester, overrides: overrides);
  await rig.openEditor(tester);
  if (textScale != null) {
    // Large text from here on ("Edit" is hidden in the 200% layouts).
    tester.platformDispatcher.textScaleFactorTestValue = textScale;
    addTearDown(tester.platformDispatcher.clearTextScaleFactorTestValue);
    await settleMobile(tester);
  }
  await rig.conflict(tester, person: _mine40, serverPerson: _potatoes);
  expect(rig.state.status, SaveStatus.conflict);
  return rig;
}

/// The real editor controller, counting [reloadFromServer] calls.
class _Wi264CountingEditor extends EditorController {
  _Wi264CountingEditor(super.ref);

  int reloads = 0;

  @override
  Future<void> reloadFromServer() {
    reloads++;
    return super.reloadFromServer();
  }
}

/// The saved server of the open vault.
String _serverId(ConflictRig rig) =>
    (rig.editor.read(currentVaultProvider) as HostedVaultRef).serverId;

/// Records [status] as the server's connection status.
Future<void> _status(
  WidgetTester tester,
  ConflictRig rig,
  HostedConnectionStatus status,
) async {
  rig.editor
          .read(hostedConnectionStatusProvider(_serverId(rig)).notifier)
          .state =
      status;
  await settleMobile(tester);
}

/// Bumps the vault revision (what the shell does when the server's note
/// set moved).
Future<void> _bumpRevision(WidgetTester tester, ConflictRig rig) async {
  rig.editor.read(vaultRevisionProvider.notifier).state++;
  await settleMobile(tester);
}

/// A held conflict (known base) opened with the server unreachable: the
/// note is read first (the Notes list), then the server goes away before
/// "Edit" opens the editor on the held text.
Future<ConflictRig> _heldWhileUnreachable(WidgetTester tester) async {
  final rig = await pumpConflictApp(tester);
  rig.store.editElsewhere(wi264NoteId, wi264Body(_potatoes));
  rig.holdConflict(_mine40, basePerson: wi264BasePerson);
  await rig.openEditor(tester, beforeEdit: () => rig.store.failReads = true);
  expect(rig.state.status, SaveStatus.conflict);
  return rig;
}

/// Expects the banner shown and no hunk block.
void _bannerWithoutHunk(WidgetTester tester) {
  expect(
    find.descendant(of: _view, matching: find.text(_banner)),
    findsOneWidget,
  );
  expect(_hunk(0), findsNothing, reason: 'no place is known yet');
  expect(tester.takeException(), isNull);
}

/// Expects hunk 0 to show the local line and the server line [server].
void _expectOneHunk(WidgetTester tester, {required String server}) {
  _inOrder(_hunkText(tester, 0), [
    'THIS IPHONE',
    '- Order bulbs: alliums and 40 tulips',
    'ON NAS',
    server,
  ]);
  expect(_hunk(1), findsNothing);
}

void main() {
  holdFontFetches();

  group('A4.5 on a non daily overlap (AC 6)', () {
    testWidgets(
      'the editor conflict slot builds the conflict view for the open note',
      (tester) async {
        final rig = await pumpConflictApp(tester);
        final slot = rig.editor.read(mobileEditorConflictSlotProvider);
        expect(slot, isNotNull, reason: 'B7 fills the conflict slot');
        expect(
          slot!(wi264NoteId),
          isA<ConflictView>().having((v) => v.noteId, 'noteId', wi264NoteId),
        );
      },
      variant: _ios,
    );

    testWidgets(
      'a non daily overlap shows the danger banner and the not saved pill',
      (tester) async {
        await _inConflict(tester);

        expect(
          find.descendant(of: _view, matching: find.text(_banner)),
          findsOneWidget,
        );
        expect(
          find.text(_pill),
          findsOneWidget,
          reason: 'one "Not saved to nas yet" pill, never two',
        );
        expect(_hunk(0), findsOneWidget);
        expect(tester.takeException(), isNull);
      },
      variant: _ios,
    );

    testWidgets(
      'each hunk shows the local lines under THIS IPHONE and the server lines under ON NAS in note order',
      (tester) async {
        final rig = await pumpConflictApp(tester);
        await rig.openEditor(tester);
        await rig.conflict(
          tester,
          person:
              '## Spring\n'
              '- Move the rhubarb to the sunny bed\n'
              '- Order bulbs\n'
              '- Net the brassicas before February\n',
          serverPerson:
              '## Spring\n'
              '- Move the rhubarb to the cold frame\n'
              '- Order bulbs\n'
              '- Net the brassicas and the kale\n',
        );

        expect(_hunk(2), findsNothing, reason: 'two conflicting places');
        _inOrder(_hunkText(tester, 0), [
          'THIS IPHONE',
          '- Move the rhubarb to the sunny bed',
          'ON NAS',
          '- Move the rhubarb to the cold frame',
        ]);
        _inOrder(_hunkText(tester, 1), [
          'THIS IPHONE',
          '- Net the brassicas before February',
          'ON NAS',
          '- Net the brassicas and the kale',
        ]);
        // A hunk holds only its own conflicting place.
        expect(_hunkText(tester, 0), isNot(contains('February')));
        expect(_hunkText(tester, 1), isNot(contains('sunny')));
        expect(
          tester.getRect(_hunk(0)).top,
          lessThan(tester.getRect(_hunk(1)).top),
          reason: 'hunks in note order',
        );
        // The labels follow A4.5 (ruling C3), never Req 45's "Yours".
        final all = _editorText(tester);
        expect(all, isNot(contains('Yours')));
        expect(all, isNot(contains('YOURS')));
      },
      variant: _ios,
    );

    testWidgets('a three line hunk shows every local and server line in full', (
      tester,
    ) async {
      final rig = await pumpConflictApp(tester);
      await rig.openEditor(tester);
      await rig.conflict(
        tester,
        person:
            '## Spring\n'
            '- Move the rhubarb to the sunny bed\n'
            '- Order bulbs: alliums and 40 tulips\n'
            '- Net the brassicas before February\n',
        serverPerson:
            '## Spring\n'
            '- Move the rhubarb to the cold frame\n'
            '- Order bulbs and seed potatoes\n'
            '- Net the brassicas and the kale\n',
      );

      expect(_hunk(1), findsNothing, reason: 'one conflicting place');
      _inOrder(_hunkText(tester, 0), [
        'THIS IPHONE',
        '- Move the rhubarb to the sunny bed',
        '- Order bulbs: alliums and 40 tulips',
        '- Net the brassicas before February',
        'ON NAS',
        '- Move the rhubarb to the cold frame',
        '- Order bulbs and seed potatoes',
        '- Net the brassicas and the kale',
      ]);
      expect(_hunkText(tester, 0), isNot(contains('## Spring')));
    }, variant: _ios);

    testWidgets(
      'with deviceWordProvider set to iPad the local eyebrow reads THIS IPAD',
      (tester) async {
        await _inConflict(
          tester,
          overrides: [deviceWordProvider.overrideWithValue('iPad')],
        );

        final text = _hunkText(tester, 0);
        _inOrder(text, [
          'THIS IPAD',
          '- Order bulbs: alliums and 40 tulips',
          'ON NAS',
          '- Order bulbs and seed potatoes',
        ]);
        expect(text, isNot(contains('IPHONE')));
      },
      variant: _ios,
    );

    testWidgets(
      'the banner eyebrow and reload label use the saved server name',
      (tester) async {
        await _inConflict(
          tester,
          overrides: [
            hostedServerNameProvider.overrideWith((ref, id) => 'attic'),
          ],
        );

        expect(
          find.descendant(
            of: _view,
            matching: find.text(
              'This line changed on attic too. Nothing was saved.',
            ),
          ),
          findsOneWidget,
        );
        _inOrder(_hunkText(tester, 0), ['THIS IPHONE', 'ON ATTIC']);
        expect(
          textUnder(tester, find.byKey(wi264ReloadKey, skipOffstage: false)),
          contains('Reload from attic'),
        );
        expect(textUnder(tester, _view), isNot(contains('nas')));
      },
      variant: _ios,
    );

    testWidgets('the hunk eyebrows use the A4.5 colours', (tester) async {
      await _inConflict(tester);

      final hunk = _hunk(0);
      expect(hunk, findsOneWidget);
      expect(styleOfText(tester, hunk, 'THIS IPHONE').color, OmColors.danger);
      expect(styleOfText(tester, hunk, 'ON NAS').color, OmColors.fg2);
    }, variant: _ios);
  });

  group('Copy my text (AC 7)', () {
    testWidgets(
      'Copy my text puts the whole local note text on the clipboard and sends no request',
      (tester) async {
        final rig = await _inConflict(tester);
        final before = rig.sent.length;

        await _tapKey(tester, wi264CopyKey);

        expect(rig.clipboard, [
          wi264Body(_mine40),
        ], reason: 'the whole local note text, footer included');
        expect(rig.sent.length, before, reason: 'no server write or read');
        expect(rig.state.status, SaveStatus.conflict);
        expect(rig.editor.fieldText(tester), _mine40);
      },
      variant: _ios,
    );
  });

  group('Reload from the server and the discard confirm (AC 8)', () {
    testWidgets(
      'Reload from nas opens the discard confirm naming the note and the server',
      (tester) async {
        final rig = await _inConflict(tester);
        final before = rig.sent.length;

        await _tapKey(tester, wi264ReloadKey);

        final confirm = find.byKey(wi264ConfirmKey);
        expect(confirm, findsOneWidget);
        expect(
          find.descendant(
            of: confirm,
            matching: find.text(
              'Discard your changes to Garden plan and load the version on nas?',
            ),
          ),
          findsOneWidget,
        );
        expect(
          find.descendant(
            of: confirm,
            matching: find.text(
              'The note on this iPhone is replaced by the one on nas.',
            ),
          ),
          findsOneWidget,
        );
        expect(textUnder(tester, find.byKey(wi264CancelKey)), 'Cancel');
        expect(textUnder(tester, find.byKey(wi264DiscardKey)), 'Discard');
        expect(rig.sent.length, before, reason: 'the confirm sends nothing');
      },
      variant: _ios,
    );

    testWidgets(
      'with deviceWordProvider set to iPad the discard confirm says this iPad',
      (tester) async {
        await _inConflict(
          tester,
          overrides: [deviceWordProvider.overrideWithValue('iPad')],
        );

        await _tapKey(tester, wi264ReloadKey);

        expect(
          find.descendant(
            of: find.byKey(wi264ConfirmKey),
            matching: find.text(
              'The note on this iPad is replaced by the one on nas.',
            ),
          ),
          findsOneWidget,
        );
      },
      variant: _ios,
    );

    testWidgets('Cancel closes the confirm and changes nothing', (
      tester,
    ) async {
      final counting = <_Wi264CountingEditor>[];
      final rig = await _inConflict(
        tester,
        overrides: [
          editorControllerProvider.overrideWith((ref) {
            final c = _Wi264CountingEditor(ref);
            counting.add(c);
            return c;
          }),
        ],
      );
      await _tapKey(tester, wi264ReloadKey);
      expect(find.byKey(wi264ConfirmKey), findsOneWidget);
      final before = rig.sent.length;

      await tester.tap(find.byKey(wi264CancelKey));
      await settleMobile(tester);

      expect(find.byKey(wi264ConfirmKey), findsNothing);
      expect(counting.single.reloads, 0);
      expect(rig.sent.length, before);
      expect(rig.state.status, SaveStatus.conflict);
      expect(rig.editor.fieldText(tester), _mine40);
      expect(_hunk(0), findsOneWidget, reason: 'the conflict view stays');
      expect(
        find.descendant(of: _view, matching: find.text(_banner)),
        findsOneWidget,
      );
    }, variant: _ios);

    testWidgets(
      'Discard reloads once and the editor shows the server text with the view gone',
      (tester) async {
        final counting = <_Wi264CountingEditor>[];
        final rig = await _inConflict(
          tester,
          overrides: [
            editorControllerProvider.overrideWith((ref) {
              final c = _Wi264CountingEditor(ref);
              counting.add(c);
              return c;
            }),
          ],
        );
        await _tapKey(tester, wi264ReloadKey);
        final reads = rig.store.reads(wi264NoteId);
        final patches = rig.store.patches(wi264NoteId).length;

        await tester.tap(find.byKey(wi264DiscardKey));
        await settleMobile(tester);

        expect(counting.single.reloads, 1);
        expect(find.byKey(wi264ConfirmKey), findsNothing);
        expect(
          rig.store.reads(wi264NoteId),
          reads + 1,
          reason: 'one read of the server copy',
        );
        expect(
          rig.store.patches(wi264NoteId),
          hasLength(patches),
          reason: 'nothing is written',
        );
        expect(rig.editor.fieldText(tester), _potatoes);
        expect(rig.state.status, SaveStatus.clean);
        expect(rig.state.lastSavedVersion, 2);
        expect(_hunk(0), findsNothing);
        expect(find.text(_banner), findsNothing);
        expect(find.byKey(wi264CopyKey, skipOffstage: false), findsNothing);
        expect(find.text(_pill), findsNothing);
      },
      variant: _ios,
    );
  });

  group('the Discard busy guard (AC 9)', () {
    testWidgets('two Discard presses in the same frame reload once', (
      tester,
    ) async {
      final counting = <_Wi264CountingEditor>[];
      final rig = await _inConflict(
        tester,
        overrides: [
          editorControllerProvider.overrideWith((ref) {
            final c = _Wi264CountingEditor(ref);
            counting.add(c);
            return c;
          }),
        ],
      );
      await _tapKey(tester, wi264ReloadKey);
      final reads = rig.store.reads(wi264NoteId);
      final discard = find.byKey(wi264DiscardKey);
      expect(discard, findsOneWidget);

      // Two presses before any frame is built.
      await tester.tap(discard);
      await tester.tap(discard, warnIfMissed: false);
      await tester.pump();
      await settleMobile(tester);

      expect(counting.single.reloads, 1);
      expect(rig.store.reads(wi264NoteId), reads + 1);
      expect(
        rig.editor.fieldText(tester),
        _potatoes,
        reason: 'the editor still shows Garden plan, reloaded',
      );
      expect(find.byKey(wi264ConfirmKey), findsNothing);
    }, variant: _ios);
    testWidgets(
      'two Discard VoiceOver activations in the same frame reload once',
      (tester) async {
        final semantics = tester.ensureSemantics();
        final counting = <_Wi264CountingEditor>[];
        final rig = await _inConflict(
          tester,
          overrides: [
            editorControllerProvider.overrideWith((ref) {
              final c = _Wi264CountingEditor(ref);
              counting.add(c);
              return c;
            }),
          ],
        );
        await _tapKey(tester, wi264ReloadKey);
        final reads = rig.store.reads(wi264NoteId);
        final discard = find.byKey(wi264DiscardKey);
        expect(discard, findsOneWidget);
        final node = tester.getSemantics(discard);

        // VoiceOver activates Discard twice before any frame is built.
        node.owner!.performAction(node.id, SemanticsAction.tap);
        node.owner!.performAction(node.id, SemanticsAction.tap);
        await tester.pump();
        await settleMobile(tester);

        expect(counting.single.reloads, 1);
        expect(rig.store.reads(wi264NoteId), reads + 1);
        expect(
          rig.editor.fieldText(tester),
          _potatoes,
          reason: 'the editor still shows Garden plan, reloaded',
        );
        expect(find.byKey(wi264ConfirmKey), findsNothing);
        semantics.dispose();
      },
      variant: _ios,
    );
  });

  group('typing while in conflict (AC 10, lead ruling Q1)', () {
    testWidgets(
      'typing in a conflict keeps the view while the text is dirty and saving',
      (tester) async {
        final rig = await _inConflict(tester);
        const mine60 =
            '## Spring\n'
            '- Move the rhubarb to the shady bed\n'
            '- Order bulbs: alliums and 60 tulips\n'
            '- Net the brassicas before March\n';

        await rig.type(tester, mine60);
        expect(rig.state.status, SaveStatus.dirty);
        _inOrder(_hunkText(tester, 0), [
          'THIS IPHONE',
          '40 tulips',
          'ON NAS',
          '- Order bulbs and seed potatoes',
        ]);
        expect(
          find.descendant(of: _view, matching: find.text(_banner)),
          findsOneWidget,
        );

        rig.store.holdAnswers();
        final reads = rig.store.reads(wi264NoteId);
        await rig.saveTick(tester);
        expect(rig.state.status, SaveStatus.saving);
        expect(
          _hunkText(tester, 0),
          contains('seed potatoes'),
          reason: 'the view stays while the save is in flight',
        );
        expect(find.byKey(wi264ReloadKey, skipOffstage: false), findsOneWidget);

        rig.store.releaseAnswers();
        await settleMobile(tester);
        // The tick re-fetched the server copy and merged again: the line
        // still meets the server's, so the conflict stands with this text.
        expect(rig.store.reads(wi264NoteId), greaterThan(reads));
        expect(rig.state.status, SaveStatus.conflict);
        final text = _hunkText(tester, 0);
        expect(text, contains('60 tulips'));
        expect(text, isNot(contains('40 tulips')));
        expect(text, contains('seed potatoes'));
      },
      variant: _ios,
    );

    testWidgets(
      'when the edits no longer touch a line the server changed the save goes through and the view clears by itself',
      (tester) async {
        final rig = await _inConflict(tester);
        expect(_hunk(0), findsOneWidget);
        const jobs =
            '## Spring jobs\n'
            '- Move the rhubarb to the shady bed\n'
            '- Order bulbs\n'
            '- Net the brassicas before March\n';
        const merged =
            '## Spring jobs\n'
            '- Move the rhubarb to the shady bed\n'
            '- Order bulbs and seed potatoes\n'
            '- Net the brassicas before March\n';

        await rig.type(tester, jobs);
        expect(_hunk(0), findsOneWidget, reason: 'still dirty');
        await rig.saveTick(tester);

        expect(rig.store.notes[wi264NoteId]!.body, wi264Body(merged));
        expect(rig.state.status, SaveStatus.clean);
        expect(rig.editor.fieldText(tester), merged);
        expect(_hunk(0), findsNothing);
        expect(find.text(_banner), findsNothing);
        expect(find.byKey(wi264CopyKey, skipOffstage: false), findsNothing);
        expect(find.byKey(wi264ReloadKey, skipOffstage: false), findsNothing);
        expect(find.text(_pill), findsNothing);
      },
      variant: _ios,
    );

    testWidgets(
      'a new conflict on the next save tick replaces the hunks with the fresh server lines',
      (tester) async {
        final rig = await _inConflict(tester);
        expect(_hunkText(tester, 0), contains('seed potatoes'));

        rig.store.editElsewhere(
          wi264NoteId,
          wi264Body(
            '## Spring\n'
            '- Move the rhubarb to the shady bed\n'
            '- Order bulbs and onion sets\n'
            '- Net the brassicas before March\n',
          ),
        );
        await rig.type(
          tester,
          '## Spring\n'
          '- Move the rhubarb to the shady bed\n'
          '- Order bulbs: alliums and 60 tulips\n'
          '- Net the brassicas before March\n',
        );
        await rig.saveTick(tester);

        expect(rig.state.status, SaveStatus.conflict);
        final text = _hunkText(tester, 0);
        _inOrder(text, ['60 tulips', 'ON NAS', 'onion sets']);
        expect(text, isNot(contains('40 tulips')));
        expect(text, isNot(contains('seed potatoes')));
        expect(_hunk(1), findsNothing);
      },
      variant: _ios,
    );
  });

  group('a Daily note conflict (AC 11)', () {
    testWidgets('a daily note conflict merges and shows no conflict view', (
      tester,
    ) async {
      final rig = await pumpConflictApp(tester);
      // Today's daily note, open at launch, behind the store too.
      rig.store.put(
        wi261TodayNote,
        title: wi261Today,
        body: wi261TodayBody,
        role: 'daily',
      );
      rig.editor.server.route(
        'GET',
        wi261Path('/notes/$wi261TodayNote/blocks'),
        json: {
          'blocks': [
            {
              'block_id': 'a-water',
              'ord': 3,
              'text': 'Agent watered the beds.',
              'source': 'agent',
              'created_version': 2,
              'created_at': 1795000000000,
              'start_byte': 0,
              'end_byte': 0,
            },
          ],
        },
      );
      expect(
        rig.editor.read(editorControllerProvider.notifier).activeNoteId,
        wi261TodayNote,
      );

      await rig.type(tester, '$wi261TodayPerson- [ ] Buy compost\n');
      rig.store.editElsewhere(
        wi261TodayNote,
        '$wi261TodayPerson\nAgent watered the beds.\n'
        '<!-- memex:topics -->\n'
        '[[Garden plan~about]]\n',
      );
      await rig.saveTick(tester);

      final stored = rig.store.notes[wi261TodayNote]!.body;
      expect(stored, contains('Buy compost'));
      expect(stored, contains('Agent watered the beds.'));
      expect(rig.state.status, SaveStatus.clean);
      expect(_view, findsNothing);
      expect(_hunk(0), findsNothing);
      expect(find.textContaining('Nothing was saved.'), findsNothing);
    }, variant: _ios);
  });

  group('conflicts with no merge data re fetch the server body (AC 12, lead ruling L-264b-2)', () {
    testWidgets(
      'a queued save held as a conflict shows the conflict view when its note is opened by fetching the server body',
      (tester) async {
        final rig = await pumpConflictApp(tester);
        rig.store.editElsewhere(wi264NoteId, wi264Body(_potatoes));
        rig.holdConflict(_mine40, basePerson: wi264BasePerson);

        await rig.openEditor(tester);

        expect(rig.state.status, SaveStatus.conflict);
        expect(rig.editor.fieldText(tester), _mine40);
        expect(
          find.descendant(of: _view, matching: find.text(_banner)),
          findsOneWidget,
        );
        final text = _hunkText(tester, 0);
        _inOrder(text, [
          'THIS IPHONE',
          '- Order bulbs: alliums and 40 tulips',
          'ON NAS',
          '- Order bulbs and seed potatoes',
        ]);
        expect(
          text,
          isNot(contains('rhubarb')),
          reason: 'merged against the known base: only the place',
        );
        expect(_hunk(1), findsNothing);
        expect(find.text(_pill), findsOneWidget);
        expect(find.byKey(wi264CopyKey, skipOffstage: false), findsOneWidget);
        expect(find.byKey(wi264ReloadKey, skipOffstage: false), findsOneWidget);
        expect(
          rig.store.patches(wi264NoteId),
          isEmpty,
          reason: 'a held conflict is never sent by opening it',
        );
      },
      variant: _ios,
    );

    testWidgets(
      'a held conflict with no known base shows one hunk of the whole local text against the server text',
      (tester) async {
        final rig = await pumpConflictApp(tester);
        rig.store.editElsewhere(wi264NoteId, wi264Body(_potatoes));
        rig.holdConflict(_mine40);

        await rig.openEditor(tester);

        final text = _hunkText(tester, 0);
        _inOrder(text, [
          'THIS IPHONE',
          '## Spring',
          '- Move the rhubarb to the shady bed',
          '- Order bulbs: alliums and 40 tulips',
          '- Net the brassicas before March',
          'ON NAS',
          '## Spring',
          '- Move the rhubarb to the shady bed',
          '- Order bulbs and seed potatoes',
          '- Net the brassicas before March',
        ]);
        expect(
          text,
          isNot(contains('memex:topics')),
          reason: 'the person section only',
        );
        expect(_hunk(1), findsNothing);
        expect(
          find.descendant(of: _view, matching: find.text(_banner)),
          findsOneWidget,
        );
      },
      variant: _ios,
    );

    testWidgets(
      'a conflict from a server title rename fetches the server body and shows the lines changed on both sides',
      (tester) async {
        final rig = await pumpConflictApp(tester);
        await rig.openEditor(tester);
        await rig.conflict(
          tester,
          person: _mine40,
          serverPerson: _potatoes,
          serverTitle: 'Garden plan 2027',
        );
        // No merge ran (the title was renamed elsewhere): no conflict data.
        expect(rig.state.status, SaveStatus.conflict);
        expect(rig.state.conflictHunks, isEmpty);

        final text = _hunkText(tester, 0);
        _inOrder(text, [
          'THIS IPHONE',
          '- Order bulbs: alliums and 40 tulips',
          'ON NAS',
          '- Order bulbs and seed potatoes',
        ]);
        expect(text, isNot(contains('rhubarb')));
        expect(
          find.descendant(of: _view, matching: find.text(_banner)),
          findsOneWidget,
        );
      },
      variant: _ios,
    );
  });

  group('a no data conflict reads the server body again when it can (AC 12, lead ruling L-264b-2)', () {
    testWidgets(
      'a held conflict whose first server read fails shows the hunk once the server answers again',
      (tester) async {
        final rig = await _heldWhileUnreachable(tester);
        _bannerWithoutHunk(tester);
        expect(find.byKey(wi264CopyKey, skipOffstage: false), findsOneWidget);
        expect(find.byKey(wi264ReloadKey, skipOffstage: false), findsOneWidget);
        final reads = rig.store.reads(wi264NoteId);
        expect(reads, greaterThan(0), reason: 'the read was tried');

        // Time alone does not read again: no loop against a dead server.
        await settleMobile(tester);
        await rig.editor.advance(tester, const Duration(seconds: 30));
        expect(rig.store.reads(wi264NoteId), reads);
        _bannerWithoutHunk(tester);

        // The server answers again: its status goes back to connected.
        rig.store.failReads = false;
        await _status(tester, rig, HostedConnectionStatus.unreachable);
        await _status(tester, rig, HostedConnectionStatus.connected);

        expect(rig.store.reads(wi264NoteId), greaterThan(reads));
        _expectOneHunk(tester, server: '- Order bulbs and seed potatoes');
        expect(rig.state.status, SaveStatus.conflict);
        expect(rig.editor.fieldText(tester), _mine40);
      },
      variant: _ios,
    );

    testWidgets(
      'a held conflict whose first server read fails shows the hunk once the vault revision moves',
      (tester) async {
        final rig = await _heldWhileUnreachable(tester);
        _bannerWithoutHunk(tester);
        final reads = rig.store.reads(wi264NoteId);

        rig.store.failReads = false;
        await _bumpRevision(tester, rig);

        expect(rig.store.reads(wi264NoteId), greaterThan(reads));
        _expectOneHunk(tester, server: '- Order bulbs and seed potatoes');
      },
      variant: _ios,
    );

    testWidgets(
      'a revision bump while the server still fails keeps the banner and a later bump finds the hunk',
      (tester) async {
        final rig = await _heldWhileUnreachable(tester);
        final reads = rig.store.reads(wi264NoteId);

        await _bumpRevision(tester, rig);
        expect(
          rig.store.reads(wi264NoteId),
          greaterThan(reads),
          reason: 'tried again',
        );
        _bannerWithoutHunk(tester);

        rig.store.failReads = false;
        await _bumpRevision(tester, rig);
        _expectOneHunk(tester, server: '- Order bulbs and seed potatoes');
      },
      variant: _ios,
    );

    testWidgets(
      'a held conflict whose note is missing on the server shows the banner and reads again when the revision moves',
      (tester) async {
        final rig = await pumpConflictApp(tester);
        rig.holdConflict(_mine40, basePerson: wi264BasePerson);
        await rig.openEditor(
          tester,
          beforeEdit: () => rig.store.notes.remove(wi264NoteId),
        );
        _bannerWithoutHunk(tester);

        rig.store.put(
          wi264NoteId,
          title: wi264Title,
          body: wi264Body(_potatoes),
          version: 2,
        );
        await _bumpRevision(tester, rig);

        _expectOneHunk(tester, server: '- Order bulbs and seed potatoes');
      },
      variant: _ios,
    );

    testWidgets(
      'a vault revision bump reads the server body again and the hunk follows a note that changed again',
      (tester) async {
        final rig = await pumpConflictApp(tester);
        rig.store.editElsewhere(wi264NoteId, wi264Body(_potatoes));
        rig.holdConflict(_mine40, basePerson: wi264BasePerson);
        await rig.openEditor(tester);
        _expectOneHunk(tester, server: '- Order bulbs and seed potatoes');
        final reads = rig.store.reads(wi264NoteId);

        // The server note changed again while the local text did not.
        rig.store.editElsewhere(
          wi264NoteId,
          wi264Body(_potatoes.replaceFirst('seed potatoes', 'seed garlic')),
        );
        await _bumpRevision(tester, rig);

        expect(rig.store.reads(wi264NoteId), greaterThan(reads));
        _expectOneHunk(tester, server: '- Order bulbs and seed garlic');
        expect(_hunkText(tester, 0), isNot(contains('seed potatoes')));
      },
      variant: _ios,
    );
  });

  group('a Discard whose server read fails (AC 8, AC 9)', () {
    testWidgets(
      'a failed reload keeps the text the view and the conflict and the next Discard loads the server text',
      (tester) async {
        final counting = <_Wi264CountingEditor>[];
        final rig = await _inConflict(
          tester,
          overrides: [
            editorControllerProvider.overrideWith((ref) {
              final c = _Wi264CountingEditor(ref);
              counting.add(c);
              return c;
            }),
          ],
        );
        final hunkBefore = _hunkText(tester, 0);
        await _tapKey(tester, wi264ReloadKey);
        rig.store.failReads = true;
        final reads = rig.store.reads(wi264NoteId);

        await tester.tap(find.byKey(wi264DiscardKey));
        await settleMobile(tester);

        expect(counting.single.reloads, 1);
        expect(rig.store.reads(wi264NoteId), reads + 1, reason: 'it tried');
        expect(
          tester.takeException(),
          isNull,
          reason: 'the failure is not an uncaught error',
        );
        expect(find.byKey(wi264ConfirmKey), findsNothing);
        expect(rig.editor.fieldText(tester), _mine40);
        expect(rig.state.status, SaveStatus.conflict);
        expect(
          find.descendant(of: _view, matching: find.text(_banner)),
          findsOneWidget,
        );
        expect(_hunkText(tester, 0), hunkBefore);
        expect(find.byKey(wi264CopyKey, skipOffstage: false), findsOneWidget);

        // The server answers again: Reload works once more.
        rig.store.failReads = false;
        await _tapKey(tester, wi264ReloadKey);
        expect(find.byKey(wi264ConfirmKey), findsOneWidget);
        await tester.tap(find.byKey(wi264DiscardKey));
        await settleMobile(tester);

        expect(counting.single.reloads, 2);
        expect(rig.editor.fieldText(tester), _potatoes);
        expect(rig.state.status, SaveStatus.clean);
        expect(_hunk(0), findsNothing);
        expect(find.text(_banner), findsNothing);
      },
      variant: _ios,
    );
  });

  group('touch targets, VoiceOver and large text (AC 14)', () {
    testWidgets(
      'the conflict buttons are at least 44 points with VoiceOver labels',
      (tester) async {
        final semantics = tester.ensureSemantics();
        await _inConflict(tester);

        for (final (key, label) in [
          (wi264CopyKey, 'Copy my text'),
          (wi264ReloadKey, 'Reload from nas'),
        ]) {
          final button = find.byKey(key, skipOffstage: false);
          expect(button, findsOneWidget, reason: label);
          await tester.ensureVisible(button);
          await settleMobile(tester);
          final size = tester.getSize(button);
          expect(size.height, greaterThanOrEqualTo(44), reason: label);
          expect(size.width, greaterThanOrEqualTo(44), reason: label);
          final node = tester.getSemantics(button);
          expect(
            node,
            isSemantics(label: label, isButton: true, hasTapAction: true),
          );
          expect(
            node.childrenCount,
            0,
            reason: '$label is one VoiceOver element',
          );
        }
        semantics.dispose();
      },
      variant: _ios,
    );

    testWidgets(
      'Copy my text through its VoiceOver tap action copies the local note text',
      (tester) async {
        final semantics = tester.ensureSemantics();
        final rig = await _inConflict(tester);
        final button = find.byKey(wi264CopyKey, skipOffstage: false);
        expect(button, findsOneWidget);
        await tester.ensureVisible(button);
        await settleMobile(tester);

        final node = tester.getSemantics(button);
        node.owner!.performAction(node.id, SemanticsAction.tap);
        await settleMobile(tester);

        expect(rig.clipboard, [wi264Body(_mine40)]);
        semantics.dispose();
      },
      variant: _ios,
    );

    testWidgets(
      'the discard confirm buttons are at least 44 points with VoiceOver labels',
      (tester) async {
        final semantics = tester.ensureSemantics();
        await _inConflict(tester);
        await _tapKey(tester, wi264ReloadKey);

        for (final (key, label) in [
          (wi264CancelKey, 'Cancel'),
          (wi264DiscardKey, 'Discard'),
        ]) {
          final button = find.byKey(key);
          expect(button, findsOneWidget, reason: label);
          final size = tester.getSize(button);
          expect(size.height, greaterThanOrEqualTo(44), reason: label);
          expect(size.width, greaterThanOrEqualTo(44), reason: label);
          expect(
            tester.getSemantics(button),
            isSemantics(label: label, isButton: true, hasTapAction: true),
          );
        }
        semantics.dispose();
      },
      variant: _ios,
    );

    testWidgets(
      'at text scale 2 the hunks wrap and the two buttons stack full width without overflow',
      (tester) async {
        await _inConflict(tester, textScale: 2.0);
        expect(tester.takeException(), isNull);

        final hunk = _hunk(0);
        expect(hunk, findsOneWidget);
        // The local line wraps instead of being cut.
        final line = find
            .descendant(
              of: hunk,
              matching: find.textContaining(
                'alliums and 40 tulips',
                findRichText: true,
              ),
            )
            .last;
        final para = tester.renderObject<RenderParagraph>(line);
        final tops = {
          for (final b in para.getBoxesForSelection(
            TextSelection(
              baseOffset: 0,
              extentOffset: para.text.toPlainText().length,
            ),
          ))
            b.top.round(),
        };
        expect(tops.length, greaterThan(1), reason: 'the line wraps');
        expect(
          tester.getRect(hunk).right,
          lessThanOrEqualTo(MobileSize.iPhone.window.width + 0.5),
        );

        final copy = find.byKey(wi264CopyKey, skipOffstage: false);
        final reload = find.byKey(wi264ReloadKey, skipOffstage: false);
        expect(copy, findsOneWidget);
        expect(reload, findsOneWidget);
        final c = tester.getRect(copy);
        final r = tester.getRect(reload);
        expect(
          c.bottom,
          lessThanOrEqualTo(r.top + 0.5),
          reason: 'the buttons stack',
        );
        expect(c.width, closeTo(r.width, 0.5), reason: 'both full width');
        expect(c.left, closeTo(r.left, 0.5));
        expect(c.width, greaterThanOrEqualTo(300));
        expect(c.height, greaterThanOrEqualTo(44));
        expect(r.height, greaterThanOrEqualTo(44));
        expect(tester.takeException(), isNull);
      },
      variant: _ios,
    );

    testWidgets(
      'with many hunks the view stays within its height cap and scrolls while the field stays usable',
      (tester) async {
        final rig = await pumpConflictApp(
          tester,
          basePerson: [for (var i = 1; i <= 12; i++) '- Bed $i\n'].join(),
        );
        await rig.openEditor(tester);
        await rig.editor.keyboardUp(tester);
        await rig.conflict(
          tester,
          person: [
            for (var i = 1; i <= 12; i++)
              i.isOdd ? '- Bed $i leeks\n' : '- Bed $i\n',
          ].join(),
          serverPerson: [
            for (var i = 1; i <= 12; i++)
              i.isOdd ? '- Bed $i squash\n' : '- Bed $i\n',
          ].join(),
        );
        expect(rig.state.conflictHunks, hasLength(6));
        expect(_hunk(0), findsOneWidget);
        expect(tester.takeException(), isNull);

        final editor = find.ancestor(
          of: _view,
          matching: find.byType(MobileEditor),
        );
        final viewHeight = tester.getSize(_view).height;
        expect(
          viewHeight,
          lessThanOrEqualTo(tester.getSize(editor).height * 0.5),
          reason: 'the view is capped',
        );
        expect(viewHeight, greaterThan(0));
        expect(
          tester.getSize(rig.editor.field).height,
          greaterThanOrEqualTo(52),
          reason: 'two lines of the field stay in view',
        );
        expect(shown(rig.editor.field), findsOneWidget);

        final scrollable = find.descendant(
          of: _view,
          matching: find.byType(Scrollable),
        );
        expect(scrollable, findsWidgets, reason: 'the view scrolls inside');
        await tester.scrollUntilVisible(
          find.byKey(wi264HunkKey(5)),
          80,
          scrollable: scrollable.first,
        );
        await settleMobile(tester);
        expect(shown(find.byKey(wi264HunkKey(5))), findsOneWidget);
        expect(
          textUnder(tester, find.byKey(wi264HunkKey(5))),
          contains('- Bed 11 leeks'),
        );
        await tester.scrollUntilVisible(
          find.byKey(wi264ReloadKey),
          80,
          scrollable: scrollable.first,
        );
        await settleMobile(tester);
        expect(shown(find.byKey(wi264ReloadKey)), findsOneWidget);
        expect(tester.takeException(), isNull);
      },
      variant: _ios,
    );
  });
}
