// WI #258 (B1, Spec #248 Req 46, 54-56; boards A4.1, A4.2; pack 258
// "Banners", common "Banner"): the hosted banners under the nav bar. The
// open server's connection status picks one: unreachable ("Can't reach
// <server>. Showing what's loaded." with Retry, which re-probes once) or a
// rejected token ("<server> rejected the access token" with "Update
// token", which hands the server id to `hostedUpdateTokenProvider`).
// Loaded content stays visible. Copy, type, 44 pt targets, VoiceOver
// labels and 4.5:1 contrast.
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:open_memex_app/src/state/editor_controller.dart';
import 'package:open_memex_app/src/state/hosted_connection_state.dart';
import 'package:open_memex_app/src/state/hosted_identity.dart';
import 'package:open_memex_app/src/state/mobile/mobile_selection.dart';
import 'package:open_memex_app/src/state/vault_state.dart';
import 'package:open_memex_app/src/theme/colors.dart';

import '../../support/fake_vault_server.dart';
import '../../support/font_fetch_hold.dart';
import '../../support/mobile_pump.dart';
import '../../support/mobile_shell_rig.dart';

final _ios = TargetPlatformVariant.only(TargetPlatform.iOS);

const _wi258Unreachable = "Can't reach nas. Showing what's loaded.";
const _wi258Rejected = 'nas rejected the access token';

/// Sets the open server's connection status to [status] and settles.
Future<void> _wi258Status(
  WidgetTester tester,
  ShellRig rig,
  HostedConnectionStatus status,
) async {
  rig.container
          .read(hostedConnectionStatusProvider(fakeServerId).notifier)
          .state =
      status;
  await settleMobile(tester);
}

/// A shell on iPhone with note A open in the Notes tab.
Future<ShellRig> _wi258WithNote(WidgetTester tester, {ShellRig? rig}) async {
  final r = rig ?? await pumpMobileShell(tester);
  await r.tapTab(tester, MobileTab.notes);
  await r.open(tester, shellNoteA);
  expect(shown(find.byKey(readStandInKey(shellNoteA))), findsOneWidget);
  return r;
}

void main() {
  holdFontFetches();

  group('AC9 unreachable banner', () {
    testWidgets(
      'with the server unreachable a banner under the nav bar reads the copy with Retry and loaded content stays visible',
      (tester) async {
        final rig = await _wi258WithNote(tester);
        await _wi258Status(tester, rig, HostedConnectionStatus.connected);
        expect(find.byKey(mobileBannerUnreachableKey), findsNothing);
        expect(find.byKey(mobileBannerUnauthorizedKey), findsNothing);

        await _wi258Status(tester, rig, HostedConnectionStatus.unreachable);

        final banner = shown(find.byKey(mobileBannerUnreachableKey));
        expect(banner, findsOneWidget);
        expect(
          find.descendant(of: banner, matching: find.text(_wi258Unreachable)),
          findsOneWidget,
        );
        expect(
          find.descendant(
            of: find.byKey(mobileBannerRetryKey),
            matching: find.text('Retry'),
          ),
          findsOneWidget,
        );
        expect(find.byKey(mobileBannerUnauthorizedKey), findsNothing);

        final read = shown(find.byKey(readStandInKey(shellNoteA)));
        expect(read, findsOneWidget, reason: 'loaded content stays visible');
        final nav = shownNavBar();
        expect(nav, findsOneWidget);
        final b = tester.getRect(banner);
        expect(
          b.top,
          moreOrLessEquals(tester.getRect(nav).bottom, epsilon: 0.5),
          reason: 'directly under the nav bar',
        );
        expect(b.left, moreOrLessEquals(12, epsilon: 0.5));
        expect(b.width, moreOrLessEquals(366, epsilon: 0.5));
        expect(b.height, greaterThanOrEqualTo(56 - 0.5));
        expect(
          tester.getRect(read).top,
          greaterThanOrEqualTo(b.bottom - 0.5),
          reason: 'the banner pushes content down',
        );
        expect(tester.takeException(), isNull);
      },
      variant: _ios,
    );

    testWidgets(
      'the unreachable banner names the server from hostedServerNameProvider',
      (tester) async {
        final rig = await pumpMobileShell(
          tester,
          server: mobileServer(name: 'attic'),
        );
        await _wi258Status(tester, rig, HostedConnectionStatus.unreachable);

        expect(
          find.descendant(
            of: shown(find.byKey(mobileBannerUnreachableKey)),
            matching: find.text("Can't reach attic. Showing what's loaded."),
          ),
          findsOneWidget,
        );
        expect(find.text(_wi258Unreachable), findsNothing);
      },
      variant: _ios,
    );

    testWidgets('Retry re-probes the server once with one api v1 info', (
      tester,
    ) async {
      final rig = await _wi258WithNote(tester);
      await _wi258Status(tester, rig, HostedConnectionStatus.unreachable);
      final probes = rig.serverProbes;

      await tapShown(tester, find.byKey(mobileBannerRetryKey));

      expect(rig.serverProbes, probes + 1);
    }, variant: _ios);
  });

  group('AC9 unreachable banner details', () {
    testWidgets('two Retry presses in the same frame start one probe', (
      tester,
    ) async {
      final rig = await _wi258WithNote(tester);
      await _wi258Status(tester, rig, HostedConnectionStatus.unreachable);
      final probes = rig.serverProbes;
      final retry = shown(find.byKey(mobileBannerRetryKey));
      expect(retry, findsOneWidget);

      await tester.tap(retry);
      await tester.tap(retry);
      await settleMobile(tester);

      expect(rig.serverProbes, probes + 1);
    }, variant: _ios);

    testWidgets('Retry presses after the probe finished each start a probe', (
      tester,
    ) async {
      final rig = await _wi258WithNote(tester);
      await _wi258Status(tester, rig, HostedConnectionStatus.unreachable);
      final probes = rig.serverProbes;

      await tapShown(tester, find.byKey(mobileBannerRetryKey));
      await _wi258Status(tester, rig, HostedConnectionStatus.unreachable);
      await tapShown(tester, find.byKey(mobileBannerRetryKey));

      expect(rig.serverProbes, probes + 2);
    }, variant: _ios);

    testWidgets(
      'Retry presses while the server stays unreachable each start a probe',
      (tester) async {
        final rig = await _wi258WithNote(tester);
        await _wi258Status(tester, rig, HostedConnectionStatus.unreachable);
        // The probes fail, so the banner (and its Retry button) stays put
        // between presses.
        rig.server.failure = FakeServerFailure.refused;
        final retry = find.byKey(mobileBannerRetryKey);
        final probes = rig.serverProbes;

        await tapShown(tester, retry);
        expect(rig.serverProbes, probes + 1);
        expect(retry, findsOneWidget, reason: 'the same banner is still up');
        await tapShown(tester, retry);

        expect(rig.serverProbes, probes + 2);
      },
      variant: _ios,
    );

    testWidgets(
      'at 1180x820 one banner sits directly under the top bar with the note still shown',
      (tester) async {
        final rig = await pumpMobileShell(tester, size: MobileSize.iPad);
        await rig.tapTab(tester, MobileTab.notes);
        await rig.open(tester, shellNoteA);
        expect(find.byKey(mobileBannerUnreachableKey), findsNothing);

        await _wi258Status(tester, rig, HostedConnectionStatus.unreachable);

        final banner = find.byKey(mobileBannerUnreachableKey);
        expect(banner, findsOneWidget, reason: 'exactly one banner on iPad');
        expect(find.text(_wi258Unreachable), findsOneWidget);
        expect(find.byKey(mobileBannerRetryKey), findsOneWidget);
        final bar = tester.getRect(find.byKey(const Key('mobile-top-bar')));
        final b = tester.getRect(banner);
        expect(
          b.top,
          moreOrLessEquals(bar.bottom, epsilon: 0.5),
          reason: 'directly under the top bar',
        );
        expect(
          tester.getRect(find.byKey(mobileListColumnKey)).top,
          greaterThanOrEqualTo(b.bottom - 0.5),
          reason: 'the banner pushes both columns down',
        );
        expect(
          tester.getRect(find.byKey(mobileNoteColumnKey)).top,
          greaterThanOrEqualTo(b.bottom - 0.5),
        );
        expect(
          shown(find.byKey(readStandInKey(shellNoteA))),
          findsOneWidget,
          reason: 'loaded content stays visible',
        );
        expect(tester.takeException(), isNull);
      },
      variant: _ios,
    );

    testWidgets(
      'at 1180x820 a rejected token shows one banner with Update token',
      (tester) async {
        final rig = await pumpMobileShell(tester, size: MobileSize.iPad);
        await rig.tapTab(tester, MobileTab.notes);
        await rig.open(tester, shellNoteA);

        await _wi258Status(tester, rig, HostedConnectionStatus.tokenRejected);

        expect(find.byKey(mobileBannerUnauthorizedKey), findsOneWidget);
        expect(find.text(_wi258Rejected), findsOneWidget);
        expect(find.byKey(mobileBannerUpdateTokenKey), findsOneWidget);
        expect(find.byKey(mobileBannerUnreachableKey), findsNothing);
      },
      variant: _ios,
    );

    testWidgets(
      'the server coming back after unreachable bumps the vault revision once',
      (tester) async {
        final rig = await _wi258WithNote(tester);
        final start = rig.read(vaultRevisionProvider);

        await _wi258Status(tester, rig, HostedConnectionStatus.unreachable);
        expect(rig.read(vaultRevisionProvider), start, reason: 'a drop');

        await _wi258Status(tester, rig, HostedConnectionStatus.connected);
        expect(rig.read(vaultRevisionProvider), start + 1);

        await _wi258Status(tester, rig, HostedConnectionStatus.tokenRejected);
        await _wi258Status(tester, rig, HostedConnectionStatus.connected);
        expect(
          rig.read(vaultRevisionProvider),
          start + 1,
          reason: 'only unreachable then connected bumps',
        );
      },
      variant: _ios,
    );

    testWidgets(
      'the note shown while unreachable reads again once the server is back',
      (tester) async {
        final rig = await _wi258WithNote(tester);
        await rig.selectTab(tester, MobileTab.topics);
        rig.server.failure = FakeServerFailure.refused;
        await rig.selectTab(tester, MobileTab.notes);
        expect(
          shown(find.byKey(readStandInKey(shellNoteA))),
          findsOneWidget,
          reason: 'the note stays on screen while the server is down',
        );
        final gets = rig.noteGets(shellNoteA);

        rig.server.failure = null;
        await _wi258Status(tester, rig, HostedConnectionStatus.unreachable);
        await _wi258Status(tester, rig, HostedConnectionStatus.connected);

        expect(rig.noteGets(shellNoteA), gets + 1);
        expect(rig.read(editorControllerProvider).title, shellNoteATitle);
      },
      variant: _ios,
    );
  });

  group('AC10 token rejected banner', () {
    testWidgets(
      'with a 401 the banner reads nas rejected the access token with Update token',
      (tester) async {
        final rig = await _wi258WithNote(tester);
        await _wi258Status(tester, rig, HostedConnectionStatus.tokenRejected);

        final banner = shown(find.byKey(mobileBannerUnauthorizedKey));
        expect(banner, findsOneWidget);
        expect(
          find.descendant(of: banner, matching: find.text(_wi258Rejected)),
          findsOneWidget,
        );
        expect(
          find.descendant(
            of: find.byKey(mobileBannerUpdateTokenKey),
            matching: find.text('Update token'),
          ),
          findsOneWidget,
        );
        expect(find.byKey(mobileBannerUnreachableKey), findsNothing);
        expect(shown(find.byKey(readStandInKey(shellNoteA))), findsOneWidget);
      },
      variant: _ios,
    );

    testWidgets(
      'Update token calls hostedUpdateTokenProvider once with the server id',
      (tester) async {
        final asked = <String>[];
        final rig = await pumpMobileShell(
          tester,
          overrides: [hostedUpdateTokenProvider.overrideWithValue(asked.add)],
        );
        await _wi258Status(tester, rig, HostedConnectionStatus.tokenRejected);

        await tapShown(tester, find.byKey(mobileBannerUpdateTokenKey));

        expect(asked, [fakeServerId]);
      },
      variant: _ios,
    );
  });

  group('AC12 banner copy and type', () {
    testWidgets(
      'banner text is Inter Tight 15 in fg0 and its buttons Inter Tight 600 15',
      (tester) async {
        final rig = await pumpMobileShell(tester);
        for (final (status, text, button) in [
          (HostedConnectionStatus.unreachable, _wi258Unreachable, 'Retry'),
          (
            HostedConnectionStatus.tokenRejected,
            _wi258Rejected,
            'Update token',
          ),
        ]) {
          await _wi258Status(tester, rig, status);
          final body = textStyleOf(tester, shown(find.text(text)));
          expect(body.fontFamily, contains('InterTight'), reason: text);
          expect(body.fontSize, 15, reason: text);
          expect(body.color, OmColors.fg0, reason: text);
          final label = textStyleOf(tester, shown(find.text(button)));
          expect(label.fontFamily, contains('InterTight'), reason: button);
          expect(label.fontSize, 15, reason: button);
          expect(label.fontWeight, FontWeight.w600, reason: button);
        }
      },
      variant: _ios,
    );
  });

  group('AC14 banner targets labels and contrast', () {
    testWidgets(
      'the Retry and Update token buttons are at least 44 by 44 with VoiceOver labels',
      (tester) async {
        final rig = await pumpMobileShell(tester);
        final semantics = tester.ensureSemantics();
        for (final (status, key, label) in [
          (HostedConnectionStatus.unreachable, mobileBannerRetryKey, 'Retry'),
          (
            HostedConnectionStatus.tokenRejected,
            mobileBannerUpdateTokenKey,
            'Update token',
          ),
        ]) {
          await _wi258Status(tester, rig, status);
          final button = shown(find.byKey(key));
          expect(button, findsOneWidget, reason: label);
          final size = tester.getSize(button);
          expect(size.width, greaterThanOrEqualTo(44), reason: label);
          expect(size.height, greaterThanOrEqualTo(44), reason: label);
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
      'banner text and button labels reach 4.5 to 1 against their backgrounds',
      (tester) async {
        final rig = await pumpMobileShell(tester);
        for (final (status, texts) in [
          (HostedConnectionStatus.unreachable, [_wi258Unreachable, 'Retry']),
          (
            HostedConnectionStatus.tokenRejected,
            [_wi258Rejected, 'Update token'],
          ),
        ]) {
          await _wi258Status(tester, rig, status);
          for (final text in texts) {
            final found = shown(find.text(text));
            expect(found, findsOneWidget, reason: text);
            final ink = textStyleOf(tester, found).color!;
            final ratio = contrastRatio(ink, backgroundBehind(tester, found));
            expect(ratio, greaterThanOrEqualTo(4.5), reason: text);
          }
        }
      },
      variant: _ios,
    );
  });
}
