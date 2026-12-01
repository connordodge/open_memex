// WI #258 (B1, D15, Spec #248 TD "Revision polling"): the mobile shell
// watches `revisionPollerProvider` only while the app is resumed. Paused
// or inactive, the open vault's revision is never read, however far the
// FakeClock moves; resumed, it is read again every 2 s while focused. The
// poller itself (revision_poller.dart) is unchanged.
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';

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
}
