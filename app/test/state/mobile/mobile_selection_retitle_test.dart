// WI #373 (C3, Spec #349 R14; AC10): `MobileSelection.retitle`, the phone
// map's central rename telling the stacks: every stack entry of the renamed
// note takes the new title (the back label of the screen above it), other
// notes' entries and every entry id stay, an empty title changes nothing, and
// nothing is rebuilt when no entry holds an older title. Driven through the
// public API over a bare mobile container, as `mobile_selection_test.dart`.
import 'package:flutter_test/flutter_test.dart';
import 'package:open_memex_app/src/state/mobile/mobile_selection.dart';
import 'package:open_memex_app/src/state/vault_open_controller.dart';

import '../../support/mobile_pump.dart';
import '../../support/mobile_shell_rig.dart';

Future<MobileRig> _open() async {
  final mobile = await mobileContainer(
    servers: [mobileServer()],
    recents: const [mobileHomeRef],
    lastVault: mobileHomeRef,
  );
  await mobile.read(vaultOpenControllerProvider).openVault(mobileHomeRef);
  return mobile;
}

List<MobileStackEntry> _stack(MobileRig m, MobileTab tab) =>
    m.read(mobileSelectionProvider).stacks[tab] ?? const [];

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  test('retitle gives every stack entry of the note the new title and leaves the others', () async {
    final m = await _open();
    final selection = m.read(mobileSelectionProvider.notifier);
    await selection.selectTab(MobileTab.notes);
    await selection.open(shellNoteA);
    await selection.open(shellNoteB);
    await selection.selectTab(MobileTab.maps);
    await selection.open(shellNoteA);
    final ids = [
      for (final t in [MobileTab.notes, MobileTab.maps])
        for (final x in _stack(m, t)) x.id,
    ];

    selection.retitle(shellNoteA, 'Player Loop renamed');

    for (final t in [MobileTab.notes, MobileTab.maps]) {
      for (final x in _stack(m, t)) {
        if (x.noteId == shellNoteA) {
          expect(x.title, 'Player Loop renamed', reason: '$t');
        } else {
          expect(x.title, isNot('Player Loop renamed'), reason: '$t other');
        }
      }
    }
    expect(_stack(m, MobileTab.notes).map((x) => x.noteId), [
      shellNoteA,
      shellNoteB,
    ]);
    expect(
      [
        for (final t in [MobileTab.notes, MobileTab.maps])
          for (final x in _stack(m, t)) x.id,
      ],
      ids,
      reason: 'entry ids stay',
    );
  });

  test('retitle with an empty title changes nothing', () async {
    final m = await _open();
    final selection = m.read(mobileSelectionProvider.notifier);
    await selection.selectTab(MobileTab.notes);
    await selection.open(shellNoteA);
    selection.retitle(shellNoteA, 'Player Loop renamed');
    final before = m.read(mobileSelectionProvider);

    selection.retitle(shellNoteA, '');

    expect(_stack(m, MobileTab.notes).single.title, 'Player Loop renamed');
    expect(m.read(mobileSelectionProvider), same(before));
  });

  test(
    'retitle to the title the entries already have rebuilds nothing',
    () async {
      final m = await _open();
      final selection = m.read(mobileSelectionProvider.notifier);
      await selection.selectTab(MobileTab.notes);
      await selection.open(shellNoteA);
      selection.retitle(shellNoteA, 'Player Loop renamed');
      final before = m.read(mobileSelectionProvider);

      selection.retitle(shellNoteA, 'Player Loop renamed');
      selection.retitle(shellNoteB, 'Economy renamed');

      expect(
        m.read(mobileSelectionProvider),
        same(before),
        reason: 'no entry held an older title',
      );
    },
  );
}
