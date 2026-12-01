// WI #252 (A3, Spec #248 Req 11, 14-17, boards A3.3, A3.5, A3.6, rulings
// D7 (5), Q3, C3): Enter manually. The token field is obscured with no
// autocorrect, suggestions, IME learning or autofill; a URL that is not
// http(s) is refused before any request; every probe outcome shows its copy
// and keeps the entered URL and token; Connect starts one probe for two
// presses in one frame; the token reaches no prefs, text, semantics or
// debugPrint; on mobile, hostedUpdateTokenProvider opens it for a saved
// server.
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:open_memex_app/src/mobile/connect/manual_entry.dart'
    show serverAuthority;
import 'package:open_memex_app/src/state/device_word.dart';
import 'package:open_memex_app/src/state/hosted_identity.dart';
import 'package:open_memex_app/src/state/vault_open_controller.dart';
import 'package:open_memex_app/src/theme/colors.dart';
import 'package:open_memex_app/src/vault_access/hosted/hosted_client.dart';

import '../../support/fake_vault_server.dart';
import '../../support/font_fetch_hold.dart';
import '../../support/mobile_connect_rig.dart';
import '../../support/mobile_pump.dart';
import '../../support/token_store_fakes.dart';

const _keychainIPhone =
    'From <vault root>/.memex/access-token on the server. '
    "Kept in this iPhone's Keychain.";
const _keychainIPad =
    'From <vault root>/.memex/access-token on the server. '
    "Kept in this iPad's Keychain.";
const _tailscale = "Away from home? Use the server's Tailscale address.";
const _unreachableIPhone =
    'Check that the vault server is running and that this iPhone is on the '
    'same network or tailnet.';
const _unreachableIPad =
    'Check that the vault server is running and that this iPad is on the '
    'same network or tailnet.';
const _localNetwork =
    'Check that Local Network is on for Open Memex in Settings.';
const _schemeRule = 'Enter a URL starting with http:// or https://';

/// Expects Enter manually to still hold [url] and [token].
void _expectKept(WidgetTester tester, String url, String token) {
  expect(wi252Field(tester, 'mobile-manual-url').controller.text, url);
  expect(wi252Field(tester, 'mobile-manual-token').controller.text, token);
}

void main() {
  holdFontFetches();

  group('AC7 Enter manually', () {
    testWidgets(
      'Enter manually shows the fields, the hints, Cancel and Connect',
      (tester) async {
        await pumpWi252App(tester);
        await wi252OpenManual(tester);

        expect(find.text('Enter manually'), findsOneWidget);
        expect(find.text('Server URL'), findsOneWidget);
        expect(find.text('Access token'), findsOneWidget);
        expect(find.text(_keychainIPhone), findsOneWidget);
        expect(find.text(_tailscale), findsOneWidget);
        expect(
          find.descendant(
            of: find.byKey(const Key('mobile-manual-cancel')),
            matching: find.text('Cancel'),
          ),
          findsOneWidget,
        );
        expect(
          find.descendant(
            of: find.byKey(const Key('mobile-manual-connect')),
            matching: find.text('Connect'),
          ),
          findsOneWidget,
        );
        expect(find.byKey(const Key('mobile-manual-url')), findsOneWidget);
        expect(find.byKey(const Key('mobile-manual-token')), findsOneWidget);
        expect(
          find.byKey(const Key('mobile-manual-token-toggle')),
          findsOneWidget,
        );
        expect(find.byKey(const Key('mobile-manual-error')), findsNothing);
        expect(wi252Field(tester, 'mobile-manual-url').controller.text, '');
        expect(wi252Field(tester, 'mobile-manual-token').controller.text, '');
      },
      variant: wi252Ios,
    );

    testWidgets('the eye toggle reveals the token and hides it again', (
      tester,
    ) async {
      await pumpWi252App(tester);
      await wi252OpenManual(tester);
      await wi252Fill(tester, token: wi252Token);

      expect(wi252Field(tester, 'mobile-manual-token').obscureText, isTrue);
      await wi252Tap(
        tester,
        find.byKey(const Key('mobile-manual-token-toggle')),
      );
      expect(wi252Field(tester, 'mobile-manual-token').obscureText, isFalse);
      expect(
        wi252Field(tester, 'mobile-manual-token').controller.text,
        wi252Token,
      );
      await wi252Tap(
        tester,
        find.byKey(const Key('mobile-manual-token-toggle')),
      );
      expect(wi252Field(tester, 'mobile-manual-token').obscureText, isTrue);
    }, variant: wi252Ios);

    testWidgets('the token toggle reads Hide token while the token is shown', (
      tester,
    ) async {
      final semantics = tester.ensureSemantics();
      await pumpWi252App(tester);
      await wi252OpenManual(tester);
      final toggle = find.byKey(const Key('mobile-manual-token-toggle'));

      await wi252Tap(tester, toggle);

      expect(
        tester.getSemantics(toggle),
        isSemantics(label: 'Hide token', isButton: true, hasTapAction: true),
      );
      await wi252Tap(tester, toggle);
      expect(
        tester.getSemantics(toggle),
        isSemantics(label: 'Show token', isButton: true, hasTapAction: true),
      );
      semantics.dispose();
    }, variant: wi252Ios);

    testWidgets(
      'the URL field is never obscured and the token toggle reads Show token',
      (tester) async {
        final semantics = tester.ensureSemantics();
        await pumpWi252App(tester);
        await wi252OpenManual(tester);

        expect(wi252Field(tester, 'mobile-manual-url').obscureText, isFalse);
        expect(
          tester.getSemantics(
            find.byKey(const Key('mobile-manual-token-toggle')),
          ),
          isSemantics(label: 'Show token', isButton: true, hasTapAction: true),
        );
        semantics.dispose();
      },
      variant: wi252Ios,
    );
  });

  group('AC8 token field', () {
    testWidgets(
      'the token field is obscured with autocorrect suggestions and IME learning off and no autofill hints',
      (tester) async {
        await pumpWi252App(tester);
        await wi252OpenManual(tester);

        final field = wi252Field(tester, 'mobile-manual-token');
        expect(field.obscureText, isTrue);
        expect(field.autocorrect, isFalse);
        expect(field.enableSuggestions, isFalse);
        expect(field.enableIMEPersonalizedLearning, isFalse);
        expect(field.autofillHints ?? const <String>[], isEmpty);
        expect(
          field
                  .autofillClient
                  ?.textInputConfiguration
                  .autofillConfiguration
                  .autofillHints ??
              const <String>[],
          isEmpty,
        );
      },
      variant: wi252Ios,
    );
  });

  group('AC9 URL rule', () {
    for (final (name, url) in [
      (
        'an ftp URL shows the URL rule and sends no request',
        'ftp://100.101.102.103:7878',
      ),
      (
        'a URL with no scheme shows the URL rule and sends no request',
        '100.101.102.103:7878',
      ),
      ('a URL with no host shows the URL rule and sends no request', 'http://'),
      ('an empty URL shows the URL rule and sends no request', ''),
    ]) {
      testWidgets(name, (tester) async {
        final rig = await pumpWi252App(tester);
        await wi252OpenManual(tester);

        await wi252Connect(tester, url: url, token: wi252Token);

        expect(find.text(_schemeRule), findsOneWidget);
        expect(rig.mobile.router.sent, isEmpty);
        expect(rig.mobile.settings.savedServers, isEmpty);
        _expectKept(tester, url, wi252Token);
      }, variant: wi252Ios);
    }
  });

  group('AC10 probe outcomes keep the entered values', () {
    testWidgets(
      'unreachable shows the A3.5 copy with the Local Network line and Try again and keeps the values',
      (tester) async {
        final rig = await pumpWi252App(tester);
        rig.server.failure = FakeServerFailure.refused;
        await wi252OpenManual(tester);

        await wi252Connect(tester);

        expect(rig.infoProbes, 1);
        expect(find.text("Can't reach $wi252Authority"), findsOneWidget);
        expect(find.text(_unreachableIPhone), findsOneWidget);
        expect(find.text(_localNetwork), findsOneWidget);
        final hint = tester.getRect(find.text(_unreachableIPhone));
        final line = tester.getRect(find.text(_localNetwork));
        expect(
          line.top,
          greaterThanOrEqualTo(hint.bottom),
          reason: 'the Local Network line sits under the hint',
        );
        expect(
          find.descendant(
            of: find.byKey(const Key('mobile-manual-retry')),
            matching: find.text('Try again'),
          ),
          findsOneWidget,
        );
        _expectKept(tester, mobileServerUrl, wi252Token);
        expect(rig.mobile.settings.savedServers, isEmpty);
      },
      variant: wi252Ios,
    );

    testWidgets(
      'Try again after unreachable probes again and connects to the vault list',
      (tester) async {
        final rig = await pumpWi252App(tester);
        rig.server.failure = FakeServerFailure.refused;
        await wi252OpenManual(tester);
        await wi252Connect(tester);
        rig.server.failure = null;

        await wi252Tap(tester, find.byKey(const Key('mobile-manual-retry')));

        expect(rig.infoProbes, 2);
        expect(rig.mobile.settings.savedServers, hasLength(1));
        expect(find.byKey(const Key('mobile-vault-list')), findsOneWidget);
      },
      variant: wi252Ios,
    );

    testWidgets(
      'a rejected token shows the A3.6 copy and Scan connect code and keeps the values',
      (tester) async {
        final rig = await pumpWi252App(tester);
        await wi252OpenManual(tester);

        await wi252Connect(tester, token: wi252WrongToken);

        expect(rig.infoProbes, 1);
        // No name field on mobile: a new server is named after its host.
        expect(
          find.text("100.101.102.103 didn't accept this access token"),
          findsOneWidget,
        );
        expect(
          find.text(
            'Scan a new connect code, or copy the token from '
            '<vault root>/.memex/access-token on the server.',
          ),
          findsOneWidget,
        );
        expect(
          find.descendant(
            of: find.byKey(const Key('mobile-manual-scan')),
            matching: find.text('Scan connect code'),
          ),
          findsOneWidget,
        );
        _expectKept(tester, mobileServerUrl, wi252WrongToken);
        expect(rig.mobile.settings.savedServers, isEmpty);
        expect(rig.mobile.tokens.tokens, isEmpty);
      },
      variant: wi252Ios,
    );

    testWidgets(
      'Scan connect code after a rejected token opens the scan screen',
      (tester) async {
        await pumpWi252App(tester);
        await wi252OpenManual(tester);
        await wi252Connect(tester, token: wi252WrongToken);

        await wi252Tap(tester, find.byKey(const Key('mobile-manual-scan')));

        expect(find.byKey(const Key('mobile-scan-screen')), findsOneWidget);
      },
      variant: wi252Ios,
    );

    testWidgets(
      'the agent token shows the desktop agent token copy in sentence case and keeps the values',
      (tester) async {
        final rig = await pumpWi252App(tester);
        await wi252OpenManual(tester);

        await wi252Connect(tester, token: fakeAgentToken);

        expect(rig.infoProbes, 1);
        expect(
          find.text(
            "That's the agent token — paste the access token from "
            '<vault root>/.memex/access-token',
          ),
          findsOneWidget,
        );
        _expectKept(tester, mobileServerUrl, fakeAgentToken);
        expect(rig.mobile.settings.savedServers, isEmpty);
      },
      variant: wi252Ios,
    );

    testWidgets(
      'a server that is not Open Memex shows the desktop copy and keeps the values',
      (tester) async {
        final rig = await pumpWi252App(tester);
        rig.server.servesHtml = true;
        await wi252OpenManual(tester);

        await wi252Connect(tester);

        expect(rig.infoProbes, 1);
        expect(
          find.text("$mobileServerUrl isn't a memex vault server"),
          findsOneWidget,
        );
        _expectKept(tester, mobileServerUrl, wi252Token);
        expect(rig.mobile.settings.savedServers, isEmpty);
      },
      variant: wi252Ios,
    );

    testWidgets(
      'an incompatible API version shows the desktop mismatch copy in sentence case and keeps the values',
      (tester) async {
        final rig = await pumpWi252App(tester);
        rig.server.route(
          'GET',
          '/api/v1/info',
          json: {'api_version': kApiVersion + 1, 'server_version': '9.0.0'},
        );
        await wi252OpenManual(tester);

        await wi252Connect(tester);

        expect(rig.infoProbes, 1);
        expect(
          find.text(
            "100.101.102.103 runs memex 9.0.0, which this app can't use. "
            'Update the app or memex on the server so both are the same '
            'release.',
          ),
          findsOneWidget,
        );
        _expectKept(tester, mobileServerUrl, wi252Token);
        expect(rig.mobile.settings.savedServers, isEmpty);
      },
      variant: wi252Ios,
    );

    testWidgets(
      'editing a field after an error keeps the other value for the retry',
      (tester) async {
        final rig = await pumpWi252App(tester);
        await wi252OpenManual(tester);
        await wi252Connect(tester, token: wi252WrongToken);

        await wi252Fill(tester, token: wi252Token);
        await wi252Tap(tester, find.byKey(const Key('mobile-manual-connect')));

        expect(rig.infoProbes, 2);
        expect(rig.mobile.settings.savedServers.single.url, mobileServerUrl);
        expect(find.byKey(const Key('mobile-vault-list')), findsOneWidget);
      },
      variant: wi252Ios,
    );
  });

  group('AC11 device word', () {
    testWidgets(
      'with the device word iPad Enter manually and the unreachable error read this iPad',
      (tester) async {
        final rig = await pumpWi252App(
          tester,
          overrides: [deviceWordProvider.overrideWithValue('iPad')],
        );
        await wi252OpenManual(tester);
        expect(find.text(_keychainIPad), findsOneWidget);
        expect(find.text(_keychainIPhone), findsNothing);

        rig.server.failure = FakeServerFailure.refused;
        await wi252Connect(tester);

        expect(find.text(_unreachableIPad), findsOneWidget);
        expect(find.text(_unreachableIPhone), findsNothing);
      },
      variant: wi252Ios,
    );

    testWidgets(
      'with the device word iPhone Enter manually and the unreachable error read as on the boards',
      (tester) async {
        final rig = await pumpWi252App(
          tester,
          overrides: [deviceWordProvider.overrideWithValue('iPhone')],
        );
        await wi252OpenManual(tester);
        expect(find.text(_keychainIPhone), findsOneWidget);

        rig.server.failure = FakeServerFailure.refused;
        await wi252Connect(tester);

        expect(find.text(_unreachableIPhone), findsOneWidget);
        expect(find.text(_unreachableIPad), findsNothing);
      },
      variant: wi252Ios,
    );

    testWidgets('on an iPad display Enter manually reads this iPad', (
      tester,
    ) async {
      await pumpWi252App(tester, size: MobileSize.iPad);
      await wi252OpenManual(tester);

      expect(find.text(_keychainIPad), findsOneWidget);
    }, variant: wi252Ios);
  });

  group('AC16 token hygiene', () {
    testWidgets(
      'after a connect no prefs value text semantics node or debugPrint line holds the token',
      (tester) async {
        final semantics = tester.ensureSemantics();
        late Wi252Rig rig;
        final printed = await wi252CapturingDebugPrint(() async {
          rig = await pumpWi252App(tester);
          await wi252OpenManual(tester);
          await wi252Connect(tester);
        });

        expect(rig.mobile.settings.savedServers, hasLength(1));
        expect(find.byKey(const Key('mobile-vault-list')), findsOneWidget);
        expect(
          await tester.runAsync(() => prefsEntriesContaining(wi252Token)),
          isEmpty,
        );
        expect(
          wi252DrawnTexts(tester).where((t) => t.contains(wi252Token)),
          isEmpty,
        );
        expect(
          wi252SemanticsStrings(tester).where((s) => s.contains(wi252Token)),
          isEmpty,
        );
        expect(printed.where((l) => l.contains(wi252Token)), isEmpty);
        semantics.dispose();
      },
      variant: wi252Ios,
    );

    testWidgets(
      'after a failed connect no error text semantics node or debugPrint line holds the token',
      (tester) async {
        final semantics = tester.ensureSemantics();
        late Wi252Rig rig;
        final printed = await wi252CapturingDebugPrint(() async {
          rig = await pumpWi252App(tester);
          await wi252OpenManual(tester);
          await wi252Connect(tester, token: wi252WrongToken);
        });

        expect(rig.infoProbes, 1);
        expect(find.byKey(const Key('mobile-manual-error')), findsOneWidget);
        expect(
          wi252DrawnTexts(tester).where((t) => t.contains(wi252WrongToken)),
          isEmpty,
        );
        expect(
          wi252SemanticsStrings(tester)
              .where((s) => s.contains(wi252WrongToken)),
          isEmpty,
        );
        expect(printed.where((l) => l.contains(wi252WrongToken)), isEmpty);
        expect(
          await tester.runAsync(() => prefsEntriesContaining(wi252WrongToken)),
          isEmpty,
        );
        semantics.dispose();
      },
      variant: wi252Ios,
    );
  });

  group('AC18 hostedUpdateTokenProvider', () {
    testWidgets(
      'on mobile hostedUpdateTokenProvider opens Enter manually for the server with its URL and an empty token',
      (tester) async {
        final rig = await pumpWi252App(
          tester,
          servers: [mobileServer()],
          recents: const [mobileHomeRef],
          lastVault: mobileHomeRef,
        );
        expect(find.byKey(const Key('mobile-shell')), findsOneWidget);
        expect(find.byKey(const Key('mobile-manual-url')), findsNothing);

        rig.read(hostedUpdateTokenProvider)(fakeServerId);
        await settleMobile(tester);

        expect(find.byKey(const Key('mobile-manual-url')), findsOneWidget);
        _expectKept(tester, mobileServerUrl, '');
      },
      variant: wi252Ios,
    );

    testWidgets(
      'a new token entered from hostedUpdateTokenProvider replaces the token and keeps the server',
      (tester) async {
        final rig = await pumpWi252App(
          tester,
          servers: [mobileServer()],
          recents: const [mobileHomeRef],
          lastVault: mobileHomeRef,
        );
        rig.server.token = 'rotated-access-token-252';
        rig.read(hostedUpdateTokenProvider)(fakeServerId);
        await settleMobile(tester);

        await wi252Fill(tester, token: 'rotated-access-token-252');
        await wi252Tap(tester, find.byKey(const Key('mobile-manual-connect')));

        final servers = rig.mobile.settings.savedServers;
        expect(servers, hasLength(1));
        expect(servers.single.id, fakeServerId);
        expect(servers.single.name, 'nas');
        expect(
          rig.mobile.tokens.tokens[fakeServerId],
          'rotated-access-token-252',
        );
      },
      variant: wi252Ios,
    );

    testWidgets(
      'a new token entered from hostedUpdateTokenProvider reaches the open vault session',
      (tester) async {
        final rig = await pumpWi252App(
          tester,
          servers: [mobileServer()],
          recents: const [mobileHomeRef],
          lastVault: mobileHomeRef,
        );
        await rig.read(vaultOpenControllerProvider).openVault(mobileHomeRef);
        final client = rig.read(hostedClientForServerProvider(fakeServerId))!;
        rig.server.token = 'rotated-access-token-252';
        rig.read(hostedUpdateTokenProvider)(fakeServerId);
        await settleMobile(tester);

        await wi252Fill(tester, token: 'rotated-access-token-252');
        await wi252Tap(tester, find.byKey(const Key('mobile-manual-connect')));
        final before = rig.server.requests.length;
        await client.probeServer();

        expect(
          [
            for (final r in rig.server.requests.skip(before))
              r.headers['authorization'],
          ],
          ['Bearer rotated-access-token-252'],
        );
      },
      variant: wi252Ios,
    );
  });

  group('AC19 busy guard', () {
    testWidgets('two Connect presses in the same frame start one probe', (
      tester,
    ) async {
      final rig = await pumpWi252App(tester);
      await wi252OpenManual(tester);
      await wi252Fill(tester, url: mobileServerUrl, token: wi252Token);
      rig.server.hold();

      final connect = find.byKey(const Key('mobile-manual-connect'));
      await tester.tap(connect);
      await tester.tap(connect);
      await settleMobile(tester);
      rig.server.release();
      await settleMobile(tester);

      expect(rig.infoProbes, 1);
      expect(rig.mobile.settings.savedServers, hasLength(1));
    }, variant: wi252Ios);

    testWidgets(
      'while the probe runs Connect is replaced by a spinner and ignores taps',
      (tester) async {
        final rig = await pumpWi252App(tester);
        await wi252OpenManual(tester);
        await wi252Fill(tester, url: mobileServerUrl, token: wi252Token);
        rig.server.hold();

        final slot = tester.getCenter(
          find.byKey(const Key('mobile-manual-connect')),
        );
        await wi252Tap(tester, find.byKey(const Key('mobile-manual-connect')));
        expect(find.text('Connect'), findsNothing);
        await tester.tapAt(slot);
        await settleMobile(tester);
        rig.server.release();
        await settleMobile(tester);

        expect(rig.infoProbes, 1);
      },
      variant: wi252Ios,
    );

    testWidgets('Cancel during a manual probe cancels it and saves nothing', (
      tester,
    ) async {
      final rig = await pumpWi252App(tester);
      await wi252OpenManual(tester);
      await wi252Fill(tester, url: mobileServerUrl, token: wi252Token);
      rig.server.hold();

      await wi252Tap(tester, find.byKey(const Key('mobile-manual-connect')));
      await wi252Tap(tester, find.byKey(const Key('mobile-manual-cancel')));
      rig.server.release();
      await settleMobile(tester);

      expect(rig.infoProbes, 1);
      expect(rig.mobile.settings.savedServers, isEmpty);
      expect(rig.mobile.tokens.tokens, isEmpty);
      expect(find.byKey(const Key('mobile-vault-list')), findsNothing);
      expect(find.text('Open Memex'), findsOneWidget);
    }, variant: wi252Ios);
  });

  group('AC20 targets and text scale', () {
    testWidgets(
      'Enter manually controls are at least 44 points with VoiceOver button labels',
      (tester) async {
        final semantics = tester.ensureSemantics();
        await pumpWi252App(tester);
        await wi252OpenManual(tester);

        for (final (key, label) in [
          ('mobile-manual-cancel', 'Cancel'),
          ('mobile-manual-connect', 'Connect'),
          ('mobile-manual-token-toggle', 'Show token'),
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
        final fields = wi252TextFieldLabels(tester);
        expect(
          fields.where((l) => l.contains('Server URL')),
          hasLength(1),
          reason: 'the URL field reads its label: $fields',
        );
        expect(
          fields.where((l) => l.contains('Access token')),
          hasLength(1),
          reason: 'the token field reads its label: $fields',
        );
        for (final key in ['mobile-manual-url', 'mobile-manual-token']) {
          expect(
            tester.getSize(find.byKey(Key(key))).height,
            greaterThanOrEqualTo(44),
            reason: key,
          );
        }
        semantics.dispose();
      },
      variant: wi252Ios,
    );

    testWidgets(
      'the error buttons are at least 44 points with VoiceOver button labels',
      (tester) async {
        final semantics = tester.ensureSemantics();
        final rig = await pumpWi252App(tester);
        await wi252OpenManual(tester);
        rig.server.failure = FakeServerFailure.refused;
        await wi252Connect(tester);

        final retry = find.byKey(const Key('mobile-manual-retry'));
        expect(tester.getSize(retry).height, greaterThanOrEqualTo(44));
        expect(
          tester.getSemantics(retry),
          isSemantics(label: 'Try again', isButton: true),
        );

        rig.server.failure = null;
        await wi252Fill(tester, token: wi252WrongToken);
        await wi252Tap(tester, find.byKey(const Key('mobile-manual-connect')));
        final scan = find.byKey(const Key('mobile-manual-scan'));
        expect(tester.getSize(scan).height, greaterThanOrEqualTo(44));
        expect(
          tester.getSemantics(scan),
          isSemantics(label: 'Scan connect code', isButton: true),
        );
        semantics.dispose();
      },
      variant: wi252Ios,
    );

    testWidgets('Enter manually lays out at text scale 2 with no overflow', (
      tester,
    ) async {
      final rig = await pumpWi252App(tester, textScale: 2.0);
      await wi252OpenManual(tester);
      expect(tester.takeException(), isNull);
      expect(find.byKey(const Key('mobile-manual-url')), findsOneWidget);
      await tester.ensureVisible(find.text(_tailscale));
      await tester.pump();
      expect(tester.takeException(), isNull);

      rig.server.failure = FakeServerFailure.refused;
      await wi252Connect(tester);
      expect(find.text(_localNetwork), findsOneWidget);
      await tester.ensureVisible(find.byKey(const Key('mobile-manual-retry')));
      await tester.pump();
      expect(tester.takeException(), isNull);
    }, variant: wi252Ios);
  });

  group('AC10 field contracts (verify round)', () {
    /// The boxes around the fields that ring in danger.
    Finder dangerBox(String fieldKey) => find.ancestor(
      of: find.byKey(Key(fieldKey)),
      matching: find.byWidgetPredicate((w) {
        if (w is! Container) return false;
        final d = w.decoration;
        return d is BoxDecoration &&
            d.border is Border &&
            (d.border! as Border).top.color == OmColors.danger &&
            (d.border! as Border).top.width == 1.5;
      }),
    );

    testWidgets(
      'an unreachable server rings the URL field in danger and not the token field',
      (tester) async {
        final rig = await pumpWi252App(tester);
        await wi252OpenManual(tester);
        expect(dangerBox('mobile-manual-url'), findsNothing);
        rig.server.failure = FakeServerFailure.refused;

        await wi252Connect(tester);

        expect(dangerBox('mobile-manual-url'), findsOneWidget);
        expect(dangerBox('mobile-manual-token'), findsNothing);
      },
      variant: wi252Ios,
    );

    testWidgets(
      'a rejected token rings the token field in danger and not the URL field',
      (tester) async {
        await pumpWi252App(tester);
        await wi252OpenManual(tester);

        await wi252Connect(tester, token: wi252WrongToken);

        expect(dangerBox('mobile-manual-token'), findsOneWidget);
        expect(dangerBox('mobile-manual-url'), findsNothing);
      },
      variant: wi252Ios,
    );

    testWidgets(
      'the agent token rings the token field and a URL that is not http rings the URL field',
      (tester) async {
        await pumpWi252App(tester);
        await wi252OpenManual(tester);

        await wi252Connect(tester, token: fakeAgentToken);
        expect(dangerBox('mobile-manual-token'), findsOneWidget);
        expect(dangerBox('mobile-manual-url'), findsNothing);

        await wi252Connect(tester, url: 'ftp://100.101.102.103');
        expect(dangerBox('mobile-manual-url'), findsOneWidget);
        expect(dangerBox('mobile-manual-token'), findsNothing);
      },
      variant: wi252Ios,
    );

    testWidgets(
      'the fields use the URL and next keyboard for the URL and the go key for the token',
      (tester) async {
        await pumpWi252App(tester);
        await wi252OpenManual(tester);

        final url = wi252Field(tester, 'mobile-manual-url');
        final token = wi252Field(tester, 'mobile-manual-token');
        expect(url.keyboardType, TextInputType.url);
        expect(url.textInputAction, TextInputAction.next);
        expect(url.autocorrect, isFalse);
        expect(url.enableSuggestions, isFalse);
        expect(token.textInputAction, TextInputAction.go);
        expect(token.smartDashesType, SmartDashesType.disabled);
        expect(token.smartQuotesType, SmartQuotesType.disabled);
        expect(url.smartDashesType, SmartDashesType.disabled);
        expect(url.smartQuotesType, SmartQuotesType.disabled);
      },
      variant: wi252Ios,
    );

    testWidgets('pressing go on the token keyboard connects', (tester) async {
      final rig = await pumpWi252App(tester);
      await wi252OpenManual(tester);
      await wi252Fill(tester, url: mobileServerUrl, token: wi252Token);

      await tester.tap(find.byKey(const Key('mobile-manual-token')));
      await tester.testTextInput.receiveAction(TextInputAction.go);
      await settleMobile(tester);

      expect(rig.infoProbes, 1);
      expect(find.byKey(const Key('mobile-vault-list')), findsOneWidget);
    }, variant: wi252Ios);

    testWidgets(
      'Connect with the token padded by spaces probes with the trimmed token',
      (tester) async {
        final rig = await pumpWi252App(tester);
        await wi252OpenManual(tester);

        await wi252Connect(tester, token: '  $wi252Token  ');

        expect(rig.mobile.tokens.tokens.values.single, wi252Token);
        expect(find.byKey(const Key('mobile-vault-list')), findsOneWidget);
      },
      variant: wi252Ios,
    );
  });

  group('serverAuthority', () {
    for (final (url, shown) in [
      ('http://100.101.102.103:7878', '100.101.102.103:7878'),
      ('HTTP://100.101.102.103:7878/', '100.101.102.103:7878'),
      ('https://nas.example.ts.net', 'nas.example.ts.net'),
      ('http://nas.local', 'nas.local'),
      ('  nas.local  ', 'nas.local'),
    ]) {
      test('serverAuthority of "$url" reads $shown', () {
        expect(serverAuthority([url].single), shown);
      });
    }
  });
}
