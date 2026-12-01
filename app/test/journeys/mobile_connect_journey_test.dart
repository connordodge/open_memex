// WI #253 (A4, Spec #248 Testing Strategy J1, User Story 1): connect by
// code end to end on the real Mobile app root. First launch → Scan (the
// camera faked) sees the desktop's connect code → the probe connects and the
// server is saved → pick "home" on the vault list → Today opens in the
// editor → type "Feed the starter" → the FakeVaultServer's daily note for
// the FakeClock date holds the text.
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:open_memex_app/src/state/vault_state.dart';

import '../support/fake_clock.dart';
import '../support/font_fetch_hold.dart';
import '../support/mobile_connect_rig.dart' show wi252Code;
import '../support/mobile_editor_rig.dart'
    show mobileEditorFieldKey, mobileTodayScreenKey;
import '../support/mobile_links_rig.dart';
import '../support/mobile_pump.dart';

/// Drives J1 by stable Keys.
class _Wi253ConnectRobot {
  _Wi253ConnectRobot(this.tester, this.rig);

  final WidgetTester tester;
  final Wi253Rig rig;

  Future<void> tapKey(String key) async {
    final finder = find.byKey(Key(key)).hitTestable();
    expect(finder, findsOneWidget, reason: key);
    await tester.tap(finder);
    await settleMobile(tester);
  }

  Future<void> scan(String raw) async {
    rig.scanner.detect(raw);
    await settleMobile(tester);
  }

  Finder get editorField => find.descendant(
    of: find.byKey(mobileEditorFieldKey).hitTestable(),
    matching: find.byType(TextField),
    matchRoot: true,
  );

  Future<void> type(String text) async {
    expect(editorField, findsOneWidget, reason: 'the Today editor is shown');
    await tester.enterText(editorField, text);
    await tester.pump();
  }

  /// Lets the save debounce (500 ms on the FakeClock) run.
  Future<void> waitForSave() async {
    rig.mobile.clock.advance(const Duration(milliseconds: 500));
    await settleMobile(tester);
  }
}

void main() {
  holdFontFetches();

  testWidgets(
    'J1 connect by code then pick home then type in Today and the daily note holds the text',
    (tester) async {
      final clock = FakeClock(DateTime(2026, 11, 30, 9));
      final rig = await pumpWi253App(tester, clock: clock);
      wi253ServeHomeToday(rig.server, clock);
      final r = _Wi253ConnectRobot(tester, rig);

      // First launch → Scan connect code.
      expect(find.byKey(const Key('mobile-first-launch')), findsOneWidget);
      await r.tapKey('mobile-first-scan');
      expect(find.byKey(const Key('mobile-scan-screen')), findsOneWidget);

      // The camera sees the desktop's connect code: probe, save, vault list.
      await r.scan(wi252Code());
      expect(rig.infoProbes, 1);
      final saved = rig.settings.savedServers.single;
      expect(saved.name, 'nas');
      expect(rig.mobile.tokens.tokens[saved.id], wi253GoodToken);
      expect(find.byKey(const Key('mobile-vault-list')), findsOneWidget);

      // Pick "home": the shell opens on Today, in the editor.
      await r.tapKey('mobile-vault-row-$wi253Vault');
      expect(
        rig.read(currentVaultProvider),
        HostedVaultRef(saved.id, wi253Vault),
      );
      expect(find.byKey(const Key('mobile-shell')), findsOneWidget);
      expect(find.byKey(mobileTodayScreenKey).hitTestable(), findsOneWidget);

      // Type, let the debounce run: the server's Today note holds the text.
      await r.type('Feed the starter');
      await r.waitForSave();

      final bodies = wi253SavedBodies(
        rig.server,
        wi253Vault,
        wi253HomeTodayNote,
      );
      expect(bodies, isNotEmpty);
      expect(bodies.last, contains('Feed the starter'));
    },
    variant: wi253Ios,
  );
}
