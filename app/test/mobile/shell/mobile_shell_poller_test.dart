// WI #258 (B1, D15, Spec #248 TD "Revision polling"): the mobile shell
// watches `revisionPollerProvider` only while the app is resumed. Paused
// or inactive, the open vault's revision is never read, however far the
// FakeClock moves; resumed, it is read again every 2 s while focused. The
// poller itself (revision_poller.dart) is unchanged.
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:open_memex_app/src/mobile/shell/mobile_slots.dart';
import 'package:open_memex_app/src/state/editor_controller.dart';
import 'package:open_memex_app/src/state/mobile/mobile_selection.dart';
import 'package:open_memex_app/src/state/vault_state.dart';

import '../../support/fake_vault_server.dart';
import '../../support/font_fetch_hold.dart';
import '../../support/mobile_pump.dart';
import '../../support/mobile_shell_rig.dart';

final _ios = TargetPlatformVariant.only(TargetPlatform.iOS);

/// Moves the FakeClock by [by] and lets the reads it started land.
Future<void> _wi258Advance(
  WidgetTester tester,
  ShellRig rig,
  Duration by,
) async {
  rig.mobile.clock.advance(by);
  await settleMobile(tester);
}

/// Expects one revision read per 2 s step, [steps] times.
Future<void> _wi258ExpectTicks(
  WidgetTester tester,
  ShellRig rig, {
  int steps = 2,
}) async {
  for (var i = 0; i < steps; i++) {
    final before = rig.revisionGets;
    await _wi258Advance(tester, rig, const Duration(seconds: 2));
    expect(
      rig.revisionGets,
      before + 1,
      reason: 'one revision read per 2 s while focused (step $i)',
    );
  }
}

/// The served body of note A, as the server stores it after an outside
/// edit.
Map<String, Object?> _wi258NoteJson(String contentMd, int version) => {
  'agent_read_only': false,
  'content_md': contentMd,
  'created_at': 1760000000000,
  'footer_tags': <String>[],
  'frontmatter': <String, Object?>{},
  'note_id': shellNoteA,
  'tags': <String>[],
  'title': shellNoteATitle,
  'updated_at': 1760000100000,
  'version': version,
};

void main() {
  holdFontFetches();

  group('AC11 polling only while resumed', () {
    testWidgets(
      'with the app paused advancing the clock 60 s makes 0 revision requests and on resume polling ticks every 2 s',
      (tester) async {
        final rig = await pumpMobileShell(tester);
        await _wi258ExpectTicks(tester, rig);

        rig.mobile.lifecycle.pause();
        await settleMobile(tester);
        final paused = rig.revisionGets;
        await _wi258Advance(tester, rig, const Duration(seconds: 60));
        expect(rig.revisionGets, paused, reason: 'no read while paused');

        rig.mobile.lifecycle.resume();
        await settleMobile(tester);
        expect(
          rig.revisionGets,
          greaterThanOrEqualTo(paused),
          reason: 'resuming may read the baseline at once',
        );
        await _wi258ExpectTicks(tester, rig);
      },
      variant: _ios,
    );

    testWidgets(
      'launched paused the shell reads no revision until the app resumes',
      (tester) async {
        final rig = await pumpMobileShell(
          tester,
          lifecycle: AppLifecycleState.paused,
        );
        await _wi258Advance(tester, rig, const Duration(seconds: 60));
        expect(rig.revisionGets, 0);

        rig.mobile.lifecycle.resume();
        await settleMobile(tester);
        await _wi258ExpectTicks(tester, rig);
      },
      variant: _ios,
    );

    testWidgets(
      'with the app inactive the revision poller makes no requests until resumed',
      (tester) async {
        final rig = await pumpMobileShell(tester);
        await _wi258ExpectTicks(tester, rig, steps: 1);

        rig.mobile.lifecycle.inactive();
        await settleMobile(tester);
        final inactive = rig.revisionGets;
        await _wi258Advance(tester, rig, const Duration(seconds: 10));
        expect(rig.revisionGets, inactive, reason: 'no read while inactive');

        rig.mobile.lifecycle.resume();
        await settleMobile(tester);
        await _wi258ExpectTicks(tester, rig, steps: 1);
      },
      variant: _ios,
    );
  });

  group('AC11 a return to resumed reloads the visible screen', () {
    testWidgets(
      'each return to resumed bumps the vault revision once and reads the selected note',
      (tester) async {
        final rig = await pumpMobileShell(tester);
        await rig.tapTab(tester, MobileTab.notes);
        await rig.open(tester, shellNoteA);
        final launch = rig.read(vaultRevisionProvider);
        final gets = rig.noteGets(shellNoteA);

        rig.mobile.lifecycle.pause();
        await settleMobile(tester);
        expect(rig.read(vaultRevisionProvider), launch, reason: 'a pause');
        expect(rig.noteGets(shellNoteA), gets);

        rig.mobile.lifecycle.resume();
        await settleMobile(tester);
        expect(rig.read(vaultRevisionProvider), launch + 1);
        expect(
          rig.noteGets(shellNoteA),
          gets + 1,
          reason: 'the selected note was handed to serverChanged',
        );

        rig.mobile.lifecycle.inactive();
        await settleMobile(tester);
        expect(rig.read(vaultRevisionProvider), launch + 1, reason: 'inactive');
        rig.mobile.lifecycle.resume();
        await settleMobile(tester);
        expect(rig.read(vaultRevisionProvider), launch + 2);
        expect(rig.noteGets(shellNoteA), gets + 2);
      },
      variant: _ios,
    );

    testWidgets(
      'a pause through inactive to resumed bumps the vault revision once',
      (tester) async {
        final rig = await pumpMobileShell(tester);
        final launch = rig.read(vaultRevisionProvider);

        rig.mobile.lifecycle.inactive();
        await settleMobile(tester);
        rig.mobile.lifecycle.pause();
        await settleMobile(tester);
        rig.mobile.lifecycle.inactive();
        await settleMobile(tester);
        expect(rig.read(vaultRevisionProvider), launch);
        rig.mobile.lifecycle.resume();
        await settleMobile(tester);

        expect(rig.read(vaultRevisionProvider), launch + 1);
      },
      variant: _ios,
    );

    testWidgets('launching resumed bumps the vault revision never', (
      tester,
    ) async {
      final rig = await pumpMobileShell(tester);
      await settleMobile(tester);

      expect(rig.read(vaultRevisionProvider), 0);
    }, variant: _ios);

    testWidgets(
      'launching paused bumps the vault revision once when it resumes',
      (tester) async {
        final rig = await pumpMobileShell(
          tester,
          lifecycle: AppLifecycleState.paused,
        );
        await settleMobile(tester);
        expect(rig.read(vaultRevisionProvider), 0);

        rig.mobile.lifecycle.resume();
        await settleMobile(tester);

        expect(rig.read(vaultRevisionProvider), 1);
      },
      variant: _ios,
    );

    testWidgets(
      'a change made on the server while the app was away reaches the clean open note on resume',
      (tester) async {
        final rig = await pumpMobileShell(tester);
        await rig.tapTab(tester, MobileTab.notes);
        await rig.open(tester, shellNoteA);
        final before = rig.read(editorControllerProvider);
        expect(before.status, isNot(SaveStatus.dirty));
        rig.mobile.lifecycle.pause();
        await settleMobile(tester);
        rig.fixture.server.route(
          'GET',
          '/vaults/$mobileVaultName/api/v1/notes/$shellNoteA',
          json: _wi258NoteJson(
            'Appended on the desktop while the phone slept',
            (before.lastSavedVersion ?? 1) + 5,
          ),
        );

        rig.mobile.lifecycle.resume();
        await settleMobile(tester);

        expect(
          rig.read(editorControllerProvider).contentMd,
          'Appended on the desktop while the phone slept',
        );
      },
      variant: _ios,
    );

    testWidgets(
      'resuming while the server is unreachable raises no error and keeps the note',
      (tester) async {
        final rig = await pumpMobileShell(tester);
        await rig.tapTab(tester, MobileTab.notes);
        await rig.open(tester, shellNoteA);
        final text = rig.read(editorControllerProvider).contentMd;
        rig.mobile.lifecycle.pause();
        await settleMobile(tester);
        rig.server.failure = FakeServerFailure.refused;

        rig.mobile.lifecycle.resume();
        await settleMobile(tester);

        expect(tester.takeException(), isNull);
        expect(rig.read(editorControllerProvider).contentMd, text);
        expect(shown(find.byKey(readStandInKey(shellNoteA))), findsOneWidget);
      },
      variant: _ios,
    );

    testWidgets(
      'resuming while the server answers the reread with an error raises no error and keeps the note',
      (tester) async {
        final rig = await pumpMobileShell(tester);
        await rig.tapTab(tester, MobileTab.notes);
        await rig.open(tester, shellNoteA);
        final text = rig.read(editorControllerProvider).contentMd;
        final launch = rig.read(vaultRevisionProvider);
        rig.mobile.lifecycle.pause();
        await settleMobile(tester);
        rig.fixture.server.route(
          'GET',
          '/vaults/$mobileVaultName/api/v1/notes/$shellNoteA',
          status: 500,
          json: {'error': 'boom'},
        );

        rig.mobile.lifecycle.resume();
        await settleMobile(tester);

        expect(tester.takeException(), isNull);
        expect(rig.read(editorControllerProvider).contentMd, text);
        expect(rig.read(vaultRevisionProvider), launch + 1);
      },
      variant: _ios,
    );

    testWidgets(
      'resuming with no note selected bumps the vault revision once and reads no note',
      (tester) async {
        // The real Today root (B4) selects today's note on mount; a stand-in
        // keeps this test to the shell's own resume reload with no selection.
        final rig = await pumpMobileShell(
          tester,
          overrides: [
            mobileTodayRootSlotProvider.overrideWithValue(
              (_) => const SizedBox.shrink(),
            ),
          ],
        );
        expect(rig.read(selectedNoteIdProvider), isNull);
        final launch = rig.read(vaultRevisionProvider);
        final before = rig.requests.length;
        rig.mobile.lifecycle.pause();
        await settleMobile(tester);

        rig.mobile.lifecycle.resume();
        await settleMobile(tester);

        expect(tester.takeException(), isNull);
        expect(rig.read(vaultRevisionProvider), launch + 1);
        expect(
          rig.requests
              .skip(before)
              .where((r) => r.url.path.contains('/api/v1/notes/')),
          isEmpty,
          reason: 'with no selected note nothing is handed to serverChanged',
        );
      },
      variant: _ios,
    );

    testWidgets(
      'resuming on a virtual Today note bumps the vault revision once and never reads it',
      (tester) async {
        final rig = await pumpMobileShell(tester);
        await rig.selection.showToday('virtual-today:2026-10-18');
        await settleMobile(tester);
        expect(rig.read(selectedNoteIdProvider), 'virtual-today:2026-10-18');
        final launch = rig.read(vaultRevisionProvider);
        final before = rig.requests.length;
        rig.mobile.lifecycle.pause();
        await settleMobile(tester);

        rig.mobile.lifecycle.resume();
        await settleMobile(tester);

        expect(tester.takeException(), isNull);
        expect(rig.read(vaultRevisionProvider), launch + 1);
        expect(
          rig.requests
              .skip(before)
              .where((r) => r.url.path.contains('virtual')),
          isEmpty,
          reason: 'a virtual Today note has no stored copy to reread',
        );
        expect(rig.read(selectedNoteIdProvider), 'virtual-today:2026-10-18');
      },
      variant: _ios,
    );
  });
}
