// WI #258 (B1, D8, Spec #248 Req 22, 25, 41, TD "Editor on mobile"):
// `MobileSelection` keeps one push stack per tab, is the mobile writer of
// `selectedNoteIdProvider`, flushes the editor's pending save before the
// visible note changes (a tab switch, a push, a pop) and loads only the
// note that becomes visible. A vault open resets the stacks and selects
// Today. Driven through its public API over a bare mobile container with
// the vault "home" open on the fake server "nas".
import 'package:flutter_test/flutter_test.dart';
import 'package:open_memex_app/src/state/editor_controller.dart';
import 'package:open_memex_app/src/state/mobile/mobile_selection.dart';
import 'package:open_memex_app/src/state/vault_open_controller.dart';
import 'package:open_memex_app/src/state/vault_state.dart';

import '../../support/fake_vault_server.dart';
import '../../support/mobile_pump.dart';
import '../../support/mobile_shell_rig.dart';

/// A bare mobile container with "home" open, the one editor controller
/// counting into a [ShellSlotLog].
class _Wi258Unit {
  _Wi258Unit(this.mobile, this.log);

  final MobileRig mobile;
  final ShellSlotLog log;

  ShellRig get rig => ShellRig(mobile, log);
  MobileSelection get selection =>
      mobile.read(mobileSelectionProvider.notifier);
  MobileSelectionState get state => mobile.read(mobileSelectionProvider);
  String? get selected => mobile.read(selectedNoteIdProvider);
  String get editorTitle => mobile.read(editorControllerProvider).title;
}

Future<_Wi258Unit> _wi258Open() async {
  final log = ShellSlotLog();
  final server = mobileServer();
  final mobile = await mobileContainer(
    servers: [server],
    recents: const [mobileHomeRef],
    lastVault: mobileHomeRef,
    overrides: [
      editorControllerProvider.overrideWith(
        (ref) => CountingEditorController(ref, log),
      ),
    ],
  );
  await mobile.read(vaultOpenControllerProvider).openVault(mobileHomeRef);
  expect(mobile.read(currentVaultProvider), mobileHomeRef);
  return _Wi258Unit(mobile, log);
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  group('AC2 one push stack per tab', () {
    test('open pushes the note on the selected tab and makes it the visible and selected note', () async {
      final u = await _wi258Open();

      await u.selection.selectTab(MobileTab.notes);
      await u.selection.open(shellNoteA);

      expect(u.state.tab, MobileTab.notes);
      expect(u.state.visibleNoteId, shellNoteA);
      expect(u.selected, shellNoteA);
      expect(u.editorTitle, shellNoteATitle);
      expect(u.log.loads.last, shellNoteA);
    });

    test('each tab keeps its own stack when switching tabs and back', () async {
      final u = await _wi258Open();

      await u.selection.selectTab(MobileTab.days);
      await u.selection.open(shellNoteA);
      await u.selection.open(shellNoteB);
      await u.selection.selectTab(MobileTab.notes);
      await u.selection.open(shellNoteC);

      await u.selection.selectTab(MobileTab.days);
      expect(u.state.tab, MobileTab.days);
      expect(u.state.visibleNoteId, shellNoteB);
      expect(u.selected, shellNoteB);
      expect(u.editorTitle, shellNoteBTitle);

      await u.selection.selectTab(MobileTab.topics);
      expect(u.state.tab, MobileTab.topics);
      expect(u.state.visibleNoteId, isNull, reason: 'Topics shows its root');

      await u.selection.selectTab(MobileTab.notes);
      expect(u.state.visibleNoteId, shellNoteC);
      expect(u.selected, shellNoteC);
      expect(u.editorTitle, shellNoteCTitle);
    });

    test('pop removes only the top of the selected tab stack and reveals the note below', () async {
      final u = await _wi258Open();
      await u.selection.selectTab(MobileTab.days);
      await u.selection.open(shellNoteA);
      await u.selection.open(shellNoteB);
      await u.selection.selectTab(MobileTab.notes);
      await u.selection.open(shellNoteC);
      await u.selection.selectTab(MobileTab.days);

      await u.selection.pop();
      expect(u.state.tab, MobileTab.days);
      expect(u.state.visibleNoteId, shellNoteA);
      expect(u.selected, shellNoteA);
      expect(u.editorTitle, shellNoteATitle);

      await u.selection.selectTab(MobileTab.notes);
      expect(
        u.state.visibleNoteId,
        shellNoteC,
        reason: 'the pop in Days left the Notes stack alone',
      );

      await u.selection.selectTab(MobileTab.days);
      await u.selection.pop();
      expect(u.state.visibleNoteId, isNull, reason: 'Days is at its root');

      // A pop at the root changes nothing.
      await u.selection.pop();
      expect(u.state.tab, MobileTab.days);
      expect(u.state.visibleNoteId, isNull);
      await u.selection.selectTab(MobileTab.notes);
      expect(u.state.visibleNoteId, shellNoteC);
    });
  });

  group('AC7 flush before the next note loads', () {
    test(
      'switching tab flushes the pending save before the next note GET',
      () async {
        final u = await _wi258Open();
        await u.selection.selectTab(MobileTab.days);
        await u.selection.open(shellNoteA);
        await u.selection.selectTab(MobileTab.notes);
        await u.selection.open(shellNoteB);
        u.rig.serveSave(shellNoteB);
        u.rig.typeUnsaved('typed in economy design, not saved yet');
        final mark = u.rig.requests.length;

        await u.selection.selectTab(MobileTab.days);

        final save = u.rig.saveIndex(shellNoteB, from: mark);
        final get = u.rig.getIndex(shellNoteA, from: mark);
        expect(save, isNot(-1), reason: 'the switch sent the pending save');
        expect(get, isNot(-1), reason: 'the revealed note loaded');
        expect(save, lessThan(get), reason: 'the save went before the GET');
        expect(u.editorTitle, shellNoteATitle);
      },
    );

    test(
      'pushing a note flushes the pending save before the pushed note GET',
      () async {
        final u = await _wi258Open();
        await u.selection.selectTab(MobileTab.notes);
        await u.selection.open(shellNoteA);
        u.rig.serveSave(shellNoteA);
        u.rig.typeUnsaved('typed in player loop, not saved yet');
        final mark = u.rig.requests.length;

        await u.selection.open(shellNoteB);

        final save = u.rig.saveIndex(shellNoteA, from: mark);
        final get = u.rig.getIndex(shellNoteB, from: mark);
        expect(save, isNot(-1), reason: 'the push sent the pending save');
        expect(get, isNot(-1), reason: 'the pushed note loaded');
        expect(save, lessThan(get), reason: 'the save went before the GET');
        expect(u.editorTitle, shellNoteBTitle);
      },
    );

    test(
      'popping flushes the pending save before the revealed note GET',
      () async {
        final u = await _wi258Open();
        await u.selection.selectTab(MobileTab.notes);
        await u.selection.open(shellNoteA);
        await u.selection.open(shellNoteB);
        u.rig.serveSave(shellNoteB);
        u.rig.typeUnsaved('typed in economy design, not saved yet');
        final mark = u.rig.requests.length;

        await u.selection.pop();

        final save = u.rig.saveIndex(shellNoteB, from: mark);
        final get = u.rig.getIndex(shellNoteA, from: mark);
        expect(save, isNot(-1), reason: 'the pop sent the pending save');
        expect(get, isNot(-1), reason: 'the revealed note loaded');
        expect(save, lessThan(get), reason: 'the save went before the GET');
        expect(u.editorTitle, shellNoteATitle);
      },
    );

    test('a switch with nothing typed sends no save', () async {
      final u = await _wi258Open();
      await u.selection.selectTab(MobileTab.notes);
      await u.selection.open(shellNoteA);
      final mark = u.rig.requests.length;

      await u.selection.open(shellNoteB);
      await u.selection.selectTab(MobileTab.days);

      expect(
        u.rig.requests.skip(mark).where((r) => r.method == 'PATCH'),
        isEmpty,
      );
      expect(u.rig.getIndex(shellNoteB, from: mark), isNot(-1));
    });
  });

  group('AC8 only the visible note loads', () {
    test('notes lower in a stack make no GET when another tab is switched to and back', () async {
      final u = await _wi258Open();
      await u.selection.selectTab(MobileTab.days);
      await u.selection.open(shellNoteA);
      await u.selection.open(shellNoteB);
      await u.selection.selectTab(MobileTab.notes);
      await u.selection.open(shellNoteC);
      await u.selection.selectTab(MobileTab.topics);
      await u.selection.selectTab(MobileTab.days);

      expect(u.state.visibleNoteId, shellNoteB);
      expect(u.editorTitle, shellNoteBTitle);
      expect(
        u.rig.noteGets(shellNoteA),
        1,
        reason: 'A loaded once, when it was the top of Days',
      );
      expect(
        u.log.loads.where((id) => id == shellNoteA),
        hasLength(1),
        reason: 'A never loaded again while B covered it',
      );
    });

    test(
      'selecting a tab at its root or a hidden stack makes no note GET',
      () async {
        final u = await _wi258Open();
        await u.selection.selectTab(MobileTab.days);
        await u.selection.open(shellNoteA);
        await u.selection.selectTab(MobileTab.notes);
        await u.selection.open(shellNoteB);
        final gets = u.rig.noteGets(shellNoteA) + u.rig.noteGets(shellNoteB);
        expect(gets, 2, reason: 'A and B each loaded when opened');

        await u.selection.selectTab(MobileTab.topics);
        await u.selection.selectTab(MobileTab.tags);

        expect(
          u.rig.noteGets(shellNoteA) + u.rig.noteGets(shellNoteB),
          gets,
          reason: 'neither A in Days nor B in Notes is visible',
        );
        expect(u.state.visibleNoteId, isNull);
      },
    );
  });

  group('AC1 Today after a vault opens', () {
    test('a vault open resets every stack and selects Today', () async {
      final u = await _wi258Open();
      u.rig.fixture
        ..serveVault('work')
        ..serveFixturesAs('work');
      await u.selection.selectTab(MobileTab.days);
      await u.selection.open(shellNoteA);
      expect(u.state.tab, MobileTab.days);

      await u.mobile
          .read(vaultOpenControllerProvider)
          .openVault(const HostedVaultRef(fakeServerId, 'work'));
      expect(
        u.mobile.read(currentVaultProvider),
        const HostedVaultRef(fakeServerId, 'work'),
      );

      expect(u.state.tab, MobileTab.today);
      await u.selection.selectTab(MobileTab.days);
      expect(
        u.state.visibleNoteId,
        isNull,
        reason: 'the Days stack of the old vault is gone',
      );
    });
  });
}
