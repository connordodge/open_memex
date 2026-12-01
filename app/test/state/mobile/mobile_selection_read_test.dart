// WI #260 (B3, rulings Q1): the two `MobileSelection` calls the read view
// added. `showTabRoot(tab)` clears one tab's stack and selects the tab
// through the same flush-then-show path as the other navigation (a footer
// tag opening the Tags root's tag notes screen); `lastRead(noteId)` is the
// copy of a note this selection last read (the read view's meta line, no
// second read). Driven through the public API over a bare mobile container
// with the vault `mobileVaultName` open on the fake server "nas".
import 'package:flutter_test/flutter_test.dart';
import 'package:open_memex_app/src/state/editor_controller.dart';
import 'package:open_memex_app/src/state/mobile/mobile_selection.dart';
import 'package:open_memex_app/src/state/vault_open_controller.dart';
import 'package:open_memex_app/src/state/vault_state.dart';

import '../../support/mobile_pump.dart';
import '../../support/mobile_shell_rig.dart';

class _Wi260Unit {
  _Wi260Unit(this.mobile, this.log);

  final MobileRig mobile;
  final ShellSlotLog log;

  ShellRig get rig => ShellRig(mobile, log);
  MobileSelection get selection =>
      mobile.read(mobileSelectionProvider.notifier);
  MobileSelectionState get state => mobile.read(mobileSelectionProvider);
  String? get selected => mobile.read(selectedNoteIdProvider);
  List<String> stack(MobileTab tab) => [
    for (final e in state.stackOf(tab)) e.noteId,
  ];
}

Future<_Wi260Unit> _wi260Open() async {
  final log = ShellSlotLog();
  final mobile = await mobileContainer(
    servers: [mobileServer()],
    recents: const [mobileHomeRef],
    lastVault: mobileHomeRef,
    overrides: [
      editorControllerProvider.overrideWith(
        (ref) => CountingEditorController(ref, log),
      ),
    ],
  );
  await mobile.read(vaultOpenControllerProvider).openVault(mobileHomeRef);
  return _Wi260Unit(mobile, log);
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  group('showTabRoot', () {
    test('showTabRoot clears that tab stack and selects the tab and keeps the other stacks', () async {
      final u = await _wi260Open();
      await u.selection.selectTab(MobileTab.days);
      await u.selection.open(shellNoteA);
      await u.selection.open(shellNoteB);
      await u.selection.selectTab(MobileTab.notes);
      await u.selection.open(shellNoteC);
      expect(u.state.visibleNoteId, shellNoteC);

      await u.selection.showTabRoot(MobileTab.days);

      expect(u.state.tab, MobileTab.days);
      expect(u.stack(MobileTab.days), isEmpty);
      expect(u.stack(MobileTab.notes), [shellNoteC], reason: 'kept');
      expect(u.state.visibleNoteId, isNull, reason: 'a list root shows');
      expect(u.selected, isNull);
    });

    test('showTabRoot of the selected tab empties its stack', () async {
      final u = await _wi260Open();
      await u.selection.selectTab(MobileTab.tags);
      await u.selection.open(shellNoteA);
      await u.selection.open(shellNoteB);

      await u.selection.showTabRoot(MobileTab.tags);

      expect(u.state.tab, MobileTab.tags);
      expect(u.stack(MobileTab.tags), isEmpty);
      expect(u.selected, isNull);
      expect(u.state.visibleNoteId, isNull);
    });

    test(
      'showTabRoot flushes the pending save before the note is hidden',
      () async {
        final u = await _wi260Open();
        await u.selection.selectTab(MobileTab.topics);
        await u.selection.openFromList(shellNoteB);
        u.rig.serveSave(shellNoteB);
        u.rig.typeUnsaved('typed in economy design, not saved yet');
        final mark = u.rig.requests.length;

        await u.selection.showTabRoot(MobileTab.tags);
        await pumpEventQueue();

        expect(
          u.rig.saveIndex(shellNoteB, from: mark),
          isNot(-1),
          reason: 'the pending save went out',
        );
        expect(u.state.tab, MobileTab.tags);
        expect(u.stack(MobileTab.topics), [shellNoteB], reason: 'kept');
      },
    );
  });

  group('lastRead', () {
    test(
      'lastRead is null before a note was read and its copy after',
      () async {
        final u = await _wi260Open();
        expect(u.selection.lastRead(shellNoteA), isNull);

        await u.selection.selectTab(MobileTab.notes);
        await u.selection.open(shellNoteA);

        final note = u.selection.lastRead(shellNoteA);
        expect(note, isNotNull);
        expect(note!.id, shellNoteA);
        expect(note.title, shellNoteATitle);
        expect(u.selection.lastRead(shellNoteB), isNull, reason: 'not read');
      },
    );
  });
}
