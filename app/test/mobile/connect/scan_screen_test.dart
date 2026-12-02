// WI #252 (A3, Spec #248 Req 8-10, boards A3.2, A3.5, A3.6, ruling Q11):
// the scan screen over the qrScannerProvider seam. A valid connect code
// probes its server and, connected, saves it under the code's name and shows
// the vault list; a failed probe opens Enter manually filled in with the
// error shown; a QR that is not a connect code shows a notice and keeps the
// camera running; denied camera access offers Settings and Enter manually.
import 'dart:async';

import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:open_memex_app/src/state/ios_links_channel.dart';
import 'package:open_memex_app/src/state/mobile/qr_scanner.dart';
import 'package:open_memex_app/src/state/vault_state.dart';
import 'package:open_memex_app/src/theme/colors.dart';

import '../../support/fake_vault_server.dart';
import '../../support/font_fetch_hold.dart';
import '../../support/mobile_connect_rig.dart';
import '../../support/mobile_pump.dart';
import '../../support/token_store_fakes.dart';

const _notCode = "This isn't an Open Memex connect code.";

/// The native calls minus the launch take of the cold-start link, which the
/// app makes once after its first frame (#253, D3a): these tests count the
/// Open Settings calls.
List<String> _withoutLaunchTake(List<String> methods) => [
  for (final m in methods)
    if (m != 'takeInitialLink') m,
];

/// A links channel whose openSettings calls wait in [pending].
class _Wi252HeldSettingsChannel extends IosLinksChannel {
  final List<Completer<bool>> pending = [];

  int get asked => pending.length;

  @override
  Future<bool> openSettings() {
    final call = Completer<bool>();
    pending.add(call);
    return call.future;
  }
}

/// A scanner whose stop() waits on [gate] once it is set.
class _Wi248HeldStopScanner extends FakeQrScanner {
  Completer<void>? gate;

  @override
  Future<void> stop() async {
    await gate?.future;
    await super.stop();
  }
}

void main() {
  holdFontFetches();

  group('AC2 scan screen', () {
    testWidgets(
      'scan screen shows Cancel, the title, the prompt and Enter manually',
      (tester) async {
        final rig = await pumpWi252App(tester);
        await wi252OpenScan(tester);

        expect(find.byKey(const Key('mobile-scan-screen')), findsOneWidget);
        expect(
          find.descendant(
            of: find.byKey(const Key('mobile-scan-cancel')),
            matching: find.text('Cancel'),
          ),
          findsOneWidget,
        );
        expect(find.text('Scan connect code'), findsOneWidget);
        expect(
          find.text('Point the camera at the connect code on your Mac.'),
          findsOneWidget,
        );
        expect(
          find.descendant(
            of: find.byKey(const Key('mobile-scan-manual')),
            matching: find.text('Enter manually'),
          ),
          findsOneWidget,
        );
        expect(rig.scanner.made, 1);
        expect(rig.scanner.starts, 1);
        expect(rig.scanner.active, isTrue);
        expect(find.byKey(const Key('wi252-fake-preview')), findsOneWidget);
        expect(find.text(_notCode), findsNothing);
      },
      variant: wi252Ios,
    );

    testWidgets(
      'scan screen Enter manually opens Enter manually and stops the camera',
      (tester) async {
        final rig = await pumpWi252App(tester);
        await wi252OpenScan(tester);

        await wi252Tap(tester, find.byKey(const Key('mobile-scan-manual')));

        expect(find.byKey(const Key('mobile-manual-url')), findsOneWidget);
        expect(rig.scanner.active, isFalse);
      },
      variant: wi252Ios,
    );

    testWidgets(
      'scan screen controls are at least 44 points with VoiceOver button labels',
      (tester) async {
        final semantics = tester.ensureSemantics();
        await pumpWi252App(tester);
        await wi252OpenScan(tester);

        for (final (key, label) in [
          ('mobile-scan-cancel', 'Cancel'),
          ('mobile-scan-manual', 'Enter manually'),
        ]) {
          final finder = find.byKey(Key(key));
          final size = tester.getSize(finder);
          expect(size.width, greaterThanOrEqualTo(44), reason: key);
          expect(size.height, greaterThanOrEqualTo(44), reason: key);
          expect(
            tester.getSemantics(finder),
            isSemantics(label: label, isButton: true, hasTapAction: true),
            reason: key,
          );
        }
        semantics.dispose();
      },
      variant: wi252Ios,
    );
  });

  group('AC3 valid code', () {
    testWidgets(
      'scanning a valid code probes and saves the server under the code name with its token and shows the vault list',
      (tester) async {
        final rig = await pumpWi252App(tester);
        await wi252OpenScan(tester);

        await wi252Scan(tester, rig, wi252Code());

        expect(rig.infoProbes, 1);
        final servers = rig.mobile.settings.savedServers;
        expect(servers, hasLength(1));
        expect(servers.single.name, 'nas');
        expect(servers.single.url, mobileServerUrl);
        expect(rig.mobile.tokens.tokens[servers.single.id], wi252Token);
        expect(find.byKey(const Key('mobile-vault-list')), findsOneWidget);
        expect(rig.read(currentVaultProvider), isNull);
        expect(await prefsEntriesContaining(wi252Token), isEmpty);
      },
      variant: wi252Ios,
    );

    testWidgets('two detections of a valid code in one frame start one probe', (
      tester,
    ) async {
      final rig = await pumpWi252App(tester);
      await wi252OpenScan(tester);

      rig.scanner
        ..detect(wi252Code())
        ..detect(wi252Code());
      await settleMobile(tester);

      expect(rig.infoProbes, 1);
      expect(rig.mobile.settings.savedServers, hasLength(1));
      expect(find.byKey(const Key('mobile-vault-list')), findsOneWidget);
    }, variant: wi252Ios);

    testWidgets(
      'Cancel during the probe of a scanned code cancels it and saves nothing',
      (tester) async {
        final rig = await pumpWi252App(tester);
        await wi252OpenScan(tester);
        rig.server.hold();

        await wi252Scan(tester, rig, wi252Code());
        expect(rig.infoProbes, 1);
        await wi252Tap(tester, find.byKey(const Key('mobile-scan-cancel')));
        rig.server.release();
        await settleMobile(tester);

        expect(rig.mobile.settings.savedServers, isEmpty);
        expect(rig.mobile.tokens.tokens, isEmpty);
        expect(find.byKey(const Key('mobile-vault-list')), findsNothing);
        expect(find.byKey(const Key('mobile-first-launch')), findsOneWidget);
        expect(find.text('Open Memex'), findsOneWidget);
      },
      variant: wi252Ios,
    );
  });

  group('AC4 valid code whose probe fails', () {
    testWidgets(
      'a scanned code whose server is unreachable opens Enter manually filled in with the A3.5 error',
      (tester) async {
        final rig = await pumpWi252App(tester);
        rig.server.failure = FakeServerFailure.refused;
        await wi252OpenScan(tester);

        await wi252Scan(tester, rig, wi252Code());

        expect(rig.infoProbes, 1);
        expect(find.byKey(const Key('mobile-manual-url')), findsOneWidget);
        expect(
          wi252Field(tester, 'mobile-manual-url').controller.text,
          mobileServerUrl,
        );
        expect(
          wi252Field(tester, 'mobile-manual-token').controller.text,
          wi252Token,
        );
        expect(find.text("Can't reach $wi252Authority"), findsOneWidget);
        expect(find.byKey(const Key('mobile-manual-retry')), findsOneWidget);
        expect(rig.mobile.settings.savedServers, isEmpty);
        expect(rig.mobile.tokens.tokens, isEmpty);
      },
      variant: wi252Ios,
    );

    testWidgets(
      'a scanned code with a rejected token opens Enter manually filled in with the A3.6 error',
      (tester) async {
        final rig = await pumpWi252App(tester);
        await wi252OpenScan(tester);

        await wi252Scan(tester, rig, wi252Code(token: wi252WrongToken));

        expect(rig.infoProbes, 1);
        expect(
          wi252Field(tester, 'mobile-manual-url').controller.text,
          mobileServerUrl,
        );
        expect(
          wi252Field(tester, 'mobile-manual-token').controller.text,
          wi252WrongToken,
        );
        expect(
          find.text("nas didn't accept this access token"),
          findsOneWidget,
        );
        expect(
          find.text(
            'Scan a new connect code, or copy the token from '
            '<vault root>/.memex/access-token on the server.',
          ),
          findsOneWidget,
        );
        expect(find.byKey(const Key('mobile-manual-scan')), findsOneWidget);
        expect(rig.mobile.settings.savedServers, isEmpty);
        expect(rig.mobile.tokens.tokens, isEmpty);
      },
      variant: wi252Ios,
    );

    testWidgets(
      'Try again after a scanned code failed saves the server under the code name',
      (tester) async {
        final rig = await pumpWi252App(tester);
        rig.server.failure = FakeServerFailure.refused;
        await wi252OpenScan(tester);
        await wi252Scan(tester, rig, wi252Code());
        expect(find.byKey(const Key('mobile-manual-retry')), findsOneWidget);
        expect(rig.mobile.settings.savedServers, isEmpty);
        rig.server.failure = null;

        await wi252Tap(tester, find.byKey(const Key('mobile-manual-retry')));

        expect(rig.infoProbes, 2);
        final servers = rig.mobile.settings.savedServers;
        expect(servers, hasLength(1));
        expect(
          servers.single.name,
          'nas',
          reason: 'the code name, not the host',
        );
        expect(servers.single.url, mobileServerUrl);
        expect(rig.mobile.tokens.tokens[servers.single.id], wi252Token);
        expect(find.byKey(const Key('mobile-vault-list')), findsOneWidget);
        expect(
          find.descendant(
            of: find.byKey(const Key('mobile-vault-list')),
            matching: find.text('nas'),
          ),
          findsWidgets,
        );
      },
      variant: wi252Ios,
    );
  });

  group('AC5 not a connect code', () {
    for (final (name, raw) in [
      (
        'scanning a web link QR shows the not a connect code notice and keeps scanning',
        'https://example.com/menu',
      ),
      (
        'scanning plain text QR shows the not a connect code notice and keeps scanning',
        'hello',
      ),
      (
        'scanning a connect code for an ftp server shows the not a connect code notice and keeps scanning',
        'openmemex://connect?server=ftp%3A%2F%2Fnas.local&name=nas&token=t',
      ),
      (
        'scanning a connect code with no token shows the not a connect code notice and keeps scanning',
        'openmemex://connect?server=http%3A%2F%2F100.101.102.103%3A7878&name=nas',
      ),
    ]) {
      testWidgets(name, (tester) async {
        final rig = await pumpWi252App(tester);
        await wi252OpenScan(tester);

        await wi252Scan(tester, rig, raw);

        expect(find.text(_notCode), findsOneWidget);
        expect(
          find.descendant(
            of: find.byKey(const Key('mobile-scan-notice')),
            matching: find.text(_notCode),
          ),
          findsOneWidget,
        );
        expect(find.byKey(const Key('mobile-scan-screen')), findsOneWidget);
        expect(rig.scanner.active, isTrue);
        expect(rig.scanner.stops, 0);
        expect(rig.mobile.router.sent, isEmpty);
        expect(rig.mobile.settings.savedServers, isEmpty);
        expect(
          rig.mobile.tokens.calls.where((c) => c.startsWith('write')),
          isEmpty,
        );
      }, variant: wi252Ios);
    }

    testWidgets(
      'after the not a connect code notice a valid code still connects',
      (tester) async {
        final rig = await pumpWi252App(tester);
        await wi252OpenScan(tester);

        await wi252Scan(tester, rig, 'https://example.com/menu');
        expect(find.text(_notCode), findsOneWidget);
        await wi252Scan(tester, rig, wi252Code());

        expect(rig.infoProbes, 1);
        expect(rig.mobile.settings.savedServers.single.name, 'nas');
        expect(find.byKey(const Key('mobile-vault-list')), findsOneWidget);
      },
      variant: wi252Ios,
    );

    testWidgets('the not a connect code notice replaces the prompt', (
      tester,
    ) async {
      final rig = await pumpWi252App(tester);
      await wi252OpenScan(tester);

      await wi252Scan(tester, rig, 'hello');

      expect(
        find.text('Point the camera at the connect code on your Mac.'),
        findsNothing,
      );
      expect(find.byKey(const Key('wi252-fake-preview')), findsOneWidget);
    }, variant: wi252Ios);
  });

  group('AC6 camera denied', () {
    testWidgets(
      'with camera access denied the scan screen says the camera is off',
      (tester) async {
        final rig = await pumpWi252App(tester);
        rig.scanner.access = QrCameraAccess.denied;

        await wi252OpenScan(tester);

        expect(
          find.text('Camera access is off for Open Memex.'),
          findsOneWidget,
        );
        expect(
          find.descendant(
            of: find.byKey(const Key('mobile-scan-open-settings')),
            matching: find.text('Open Settings'),
          ),
          findsOneWidget,
        );
        expect(
          find.descendant(
            of: find.byKey(const Key('mobile-scan-manual')),
            matching: find.text('Enter manually'),
          ),
          findsOneWidget,
        );
        expect(find.byKey(const Key('mobile-scan-cancel')), findsOneWidget);
        expect(
          find.text('Point the camera at the connect code on your Mac.'),
          findsNothing,
        );
        expect(find.byKey(const Key('wi252-fake-preview')), findsNothing);
      },
      variant: wi252Ios,
    );

    testWidgets(
      'with camera access denied Open Settings calls openSettings once',
      (tester) async {
        final rig = await pumpWi252App(tester);
        rig.scanner.access = QrCameraAccess.denied;
        await wi252OpenScan(tester);

        await wi252Tap(
          tester,
          find.byKey(const Key('mobile-scan-open-settings')),
        );

        expect(_withoutLaunchTake(rig.links.methods), ['openSettings']);
      },
      variant: wi252Ios,
    );

    testWidgets(
      'with camera access denied Enter manually opens Enter manually',
      (tester) async {
        final rig = await pumpWi252App(tester);
        rig.scanner.access = QrCameraAccess.denied;
        await wi252OpenScan(tester);

        await wi252Tap(tester, find.byKey(const Key('mobile-scan-manual')));

        expect(find.byKey(const Key('mobile-manual-url')), findsOneWidget);
        expect(find.text('Server URL'), findsOneWidget);
      },
      variant: wi252Ios,
    );

    testWidgets(
      'with camera access granted no camera off text or Open Settings shows',
      (tester) async {
        await pumpWi252App(tester);
        await wi252OpenScan(tester);

        expect(find.text('Camera access is off for Open Memex.'), findsNothing);
        expect(
          find.byKey(const Key('mobile-scan-open-settings')),
          findsNothing,
        );
      },
      variant: wi252Ios,
    );
  });

  group('AC3 busy, background and denied contracts (verify round)', () {
    testWidgets(
      'while a scanned code is probed the viewfinder shows a spinner and a second code is ignored',
      (tester) async {
        final rig = await pumpWi252App(tester);
        await wi252OpenScan(tester);
        expect(find.byType(CircularProgressIndicator), findsNothing);
        rig.server.hold();

        await wi252Scan(tester, rig, wi252Code());
        expect(find.byType(CircularProgressIndicator), findsOneWidget);
        await wi252Scan(tester, rig, wi252Code(name: 'office'));
        expect(rig.infoProbes, 1);
        rig.server.release();
        await settleMobile(tester);

        expect(find.byType(CircularProgressIndicator), findsNothing);
        expect(rig.mobile.settings.savedServers.single.name, 'nas');
      },
      variant: wi252Ios,
    );

    testWidgets('a code seen while the vault list is open starts no probe', (
      tester,
    ) async {
      final rig = await pumpWi252App(tester);
      await wi252OpenScan(tester);
      await wi252Scan(tester, rig, wi252Code());
      expect(find.byKey(const Key('mobile-vault-list')), findsOneWidget);

      await wi252Scan(tester, rig, wi252Code(name: 'office'));
      await wi252Scan(tester, rig, 'hello');

      expect(rig.infoProbes, 1);
      expect(rig.mobile.settings.savedServers, hasLength(1));
      expect(find.byKey(const Key('mobile-vault-list')), findsOneWidget);
    }, variant: wi252Ios);

    testWidgets('a valid code clears the not a connect code notice', (
      tester,
    ) async {
      final rig = await pumpWi252App(tester);
      await wi252OpenScan(tester);
      await wi252Scan(tester, rig, 'hello');
      expect(find.text(_notCode), findsOneWidget);
      rig.server.hold();

      await wi252Scan(tester, rig, wi252Code());

      expect(find.text(_notCode), findsNothing);
      rig.server.release();
      await settleMobile(tester);
    }, variant: wi252Ios);

    testWidgets(
      'the scan screen is surface2 while the camera runs and surface1 when denied',
      (tester) async {
        final rig = await pumpWi252App(tester);
        await wi252OpenScan(tester);
        Color? background() => tester
            .widget<Scaffold>(find.byKey(const Key('mobile-scan-screen')))
            .backgroundColor;
        expect(background(), OmColors.surface2);

        rig.scanner.access = QrCameraAccess.denied;
        await wi252Tap(tester, find.byKey(const Key('mobile-scan-cancel')));
        await wi252OpenScan(tester);

        expect(background(), OmColors.surface1);
      },
      variant: wi252Ios,
    );

    testWidgets('with camera access denied a detected code starts no probe', (
      tester,
    ) async {
      final rig = await pumpWi252App(tester);
      rig.scanner.access = QrCameraAccess.denied;
      await wi252OpenScan(tester);

      await wi252Scan(tester, rig, wi252Code());

      expect(rig.infoProbes, 0);
      expect(find.text(_notCode), findsNothing);
      expect(find.byKey(const Key('mobile-vault-list')), findsNothing);
    }, variant: wi252Ios);

    testWidgets(
      'a second Open Settings press while native has not answered asks nothing',
      (tester) async {
        final held = _Wi252HeldSettingsChannel();
        final rig = await pumpWi252App(
          tester,
          overrides: [iosLinksChannelProvider.overrideWithValue(held)],
        );
        rig.scanner.access = QrCameraAccess.denied;
        await wi252OpenScan(tester);
        final button = find.byKey(const Key('mobile-scan-open-settings'));

        await tester.tap(button);
        await tester.tap(button);
        await tester.pump();
        expect(held.asked, 1);
        held.pending.first.complete(true);
        await settleMobile(tester);
        await wi252Tap(tester, button);

        expect(held.asked, 2, reason: 'a press after the answer asks again');
      },
      variant: wi252Ios,
    );

    testWidgets('Open Settings can be pressed again after native answered', (
      tester,
    ) async {
      final rig = await pumpWi252App(tester);
      rig.scanner.access = QrCameraAccess.denied;
      await wi252OpenScan(tester);
      final button = find.byKey(const Key('mobile-scan-open-settings'));

      await wi252Tap(tester, button);
      await wi252Tap(tester, button);

      expect(_withoutLaunchTake(rig.links.methods), [
        'openSettings',
        'openSettings',
      ]);
    }, variant: wi252Ios);
  });

  group(
    'a scan outcome that lands after the screen was left (mutation kill)',
    () {
      Future<(Wi252Rig, _Wi248HeldStopScanner)> open(
        WidgetTester tester,
      ) async {
        final held = _Wi248HeldStopScanner();
        addTearDown(held.dispose);
        final rig = await pumpWi252App(
          tester,
          overrides: [qrScannerProvider.overrideWithValue(() => held)],
        );
        await wi252OpenScan(tester);
        held.gate = Completer<void>();
        // A saved server whose camera stop has not finished.
        held.detect(wi252Code());
        await settleMobile(tester);
        expect(rig.mobile.settings.savedServers, hasLength(1));
        // #291: the saved server's root vault list sits offstage under the
        // scanner; no list was pushed over it (a pushed one has Back).
        expect(
          find.byKey(const Key('mobile-vault-back'), skipOffstage: false),
          findsNothing,
        );
        expect(find.byKey(const Key('mobile-scan-screen')), findsOneWidget);
        return (rig, held);
      }

      testWidgets(
        'Cancel pressed while the saved server stops the camera opens no vault list when the stop finishes mid pop',
        (tester) async {
          final (_, held) = await open(tester);

          // Cancel pops the route, which stays mounted while it animates out.
          await tester.tap(find.byKey(const Key('mobile-scan-cancel')));
          await tester.pump();
          expect(find.byKey(const Key('mobile-scan-screen')), findsOneWidget);
          held.gate!.complete();
          await tester.pump();
          await settleMobile(tester);

          // #291: the app root is now the saved server's vault list (no
          // Back); the stale scan pushed none over it (a pushed one has Back).
          expect(find.byKey(const Key('mobile-vault-back')), findsNothing);
          expect(find.byKey(const Key('mobile-scan-screen')), findsNothing);
          expect(tester.takeException(), isNull);
        },
        variant: wi252Ios,
      );

      testWidgets(
        'a camera stop that finishes after the scan screen is gone opens no vault list and throws nothing',
        (tester) async {
          final (_, held) = await open(tester);

          await wi252Tap(tester, find.byKey(const Key('mobile-scan-cancel')));
          expect(find.byKey(const Key('mobile-scan-screen')), findsNothing);
          held.gate!.complete();
          await settleMobile(tester);

          // #291: the app root is now the saved server's vault list (no
          // Back); the stale scan pushed none over it (a pushed one has Back).
          expect(find.byKey(const Key('mobile-vault-back')), findsNothing);
          expect(find.byKey(const Key('mobile-scan-screen')), findsNothing);
          expect(tester.takeException(), isNull);
        },
        variant: wi252Ios,
      );
    },
  );
}
