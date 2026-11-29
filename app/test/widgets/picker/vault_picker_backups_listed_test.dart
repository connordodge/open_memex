// WI #216 (U3, Spec #197 P5, D16; lead ruling L-216-1): the picker tells the
// backups controller which vaults its RECENT list shows, so each row can read
// its backup warning line. `pickerOpened(<RECENT vaults>)` is called after the
// frame (never while the list builds), once when the list first builds with at
// least one vault, then again only when the SET of vaults changes: a reorder
// or an unrelated rebuild sends nothing.
//
// Seams: pumpVaultPicker (full picker, mock prefs, fake servers) with a
// recording FakeBackupsController as `backupsControllerProvider`.
import 'package:flutter/scheduler.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:open_memex_app/src/state/backup_controller.dart';
import 'package:open_memex_app/src/state/settings.dart';
import 'package:open_memex_app/src/state/vault_ref.dart';

import '../../support/app_harness.dart';
import '../../support/backup_fakes.dart';
import '../../support/fake_vault_server.dart';
import '../../support/font_fetch_hold.dart';
import '../../support/vault_picker_harness.dart';

const _one = HostedVaultRef(fakeServerId, 'one');
const _two = HostedVaultRef(fakeServerId, 'two');
const _three = HostedVaultRef(fakeServerId, 'three');

/// A FakeBackupsController that also notes the scheduler phase of each
/// `pickerOpened` call.
class _Wi216PhaseFake extends FakeBackupsController {
  final List<SchedulerPhase> phases = [];

  @override
  void pickerOpened(List<VaultRef> vaults) {
    phases.add(SchedulerBinding.instance.schedulerPhase);
    super.pickerOpened(vaults);
  }
}

List<List<VaultRef>> _listed(FakeBackupsController fake) => [
  for (final c in fake.callsTo('pickerOpened')) c.argument! as List<VaultRef>,
];

Future<(_Wi216PhaseFake, Wi97Picker)> _pump(
  WidgetTester tester, {
  List<VaultRef> recents = const [],
}) async {
  final fake = _Wi216PhaseFake();
  final picker = await pumpVaultPicker(
    tester,
    recents: recents,
    extraOverrides: [backupsControllerProvider.overrideWith((_) => fake)],
  );
  return (fake, picker);
}

Future<void> _remember(
  WidgetTester tester,
  Wi97Picker picker,
  VaultRef ref,
) async {
  await tester.runAsync(
    () => picker.container.read(settingsProvider.notifier).rememberRef(ref),
  );
  await wi97Settle(tester);
}

void main() {
  holdFontFetches();

  testWidgets(
    'the picker lists its RECENT vaults to the backups controller once after the first frame',
    (tester) async {
      final (fake, _) = await _pump(tester, recents: const [_one, _two]);
      expect(_listed(fake), [
        [_one, _two],
      ]);
    },
  );

  testWidgets(
    'the picker hands the RECENT vaults over after the frame and never while it builds',
    (tester) async {
      final (fake, _) = await _pump(tester, recents: const [_one, _two]);
      expect(fake.phases, hasLength(1));
      expect(fake.phases.single, SchedulerPhase.postFrameCallbacks);
    },
  );

  testWidgets(
    'a picker with no RECENT vaults lists nothing to the backups controller',
    (tester) async {
      final (fake, _) = await _pump(tester);
      expect(fake.callsTo('pickerOpened'), isEmpty);
    },
  );

  testWidgets(
    'more frames and a reorder of the RECENT vaults send nothing more',
    (tester) async {
      final (fake, picker) = await _pump(tester, recents: const [_one, _two]);
      await pumpFrames(tester, frames: 3);
      expect(fake.callsTo('pickerOpened'), hasLength(1));
      // _two moves to the front: the same set of vaults.
      await _remember(tester, picker, _two);
      await pumpFrames(tester, frames: 3);
      expect(fake.callsTo('pickerOpened'), hasLength(1));
    },
  );

  testWidgets('a vault joining the RECENT list lists the new set once', (
    tester,
  ) async {
    final (fake, picker) = await _pump(tester, recents: const [_one, _two]);
    await _remember(tester, picker, _three);
    await pumpFrames(tester, frames: 3);
    final listed = _listed(fake);
    expect(listed, hasLength(2));
    expect(listed.last.toSet(), {_one, _two, _three});
    expect(listed.last, hasLength(3));
  });

  testWidgets('a vault leaving the RECENT list lists the smaller set', (
    tester,
  ) async {
    final (fake, picker) = await _pump(tester, recents: const [_one, _two]);
    await tester.runAsync(
      () => picker.container.read(settingsProvider.notifier).forgetRef(_two),
    );
    await wi97Settle(tester);
    final listed = _listed(fake);
    expect(listed, hasLength(2));
    expect(listed.last, [_one]);
  });
}
