// WI #253 (A4, Spec #248 Testing Strategy J8, Req 13): deep links end to
// end on the real Mobile app root. Part 1: a connect code opened from
// outside cold-starts the app → the confirm shows after the first frame →
// Connect → the vault list. Part 2: a link arrives mid-edit in Today → the
// open note's save is flushed (the server has the text) before the confirm
// shows → Cancel leaves Today with its text.
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';

import '../support/font_fetch_hold.dart';
import '../support/mobile_editor_rig.dart';
import '../support/mobile_links_rig.dart';
import '../support/mobile_pump.dart';
import '../support/mobile_shell_rig.dart' show shown;

void main() {
  holdFontFetches();

  testWidgets(
    'J8 a deep link on a cold start shows the confirm and Connect leads to the vault list',
    (tester) async {
      final links = Wi253LinkRobot(tester);
      final rig = await pumpWi253App(tester, initialLink: wi253Link());

      // The confirm is up over first launch; nothing has connected.
      links.expectConfirm(wi253ConnectTitle());
      expect(find.byKey(const Key('mobile-first-launch')), findsOneWidget);
      expect(rig.infoProbes, 0);
      expect(rig.settings.savedServers, isEmpty);

      await links.tapConnect();

      expect(rig.infoProbes, 1);
      links.expectNoConfirm();
      expect(find.byKey(const Key('mobile-vault-list')), findsOneWidget);
      for (final v in ['home', 'recipes', 'work']) {
        expect(find.byKey(Key('mobile-vault-row-$v')), findsOneWidget);
      }
      final saved = rig.settings.savedServers.single;
      expect(saved.name, 'nas');
      expect(saved.url, wi253Url);
    },
    variant: wi253Ios,
  );

  testWidgets(
    'J8 a deep link mid edit flushes the Today save first and then shows the confirm',
    (tester) async {
      final links = Wi253LinkRobot(tester);
      final (rig, _, _) = await pumpWi253EditorApp(tester);
      final typed = '${wi261TodayPerson}Feed the starter\n';

      // Type in Today; the debounce has not run.
      await rig.type(tester, typed);
      expect(rig.savedBodies(wi261TodayNote), isEmpty);
      int infoProbes() =>
          rig.requests.where((r) => r.url.path == '/api/v1/info').length;
      final probesBefore = infoProbes();

      // The link arrives: the server has the text before the confirm shows.
      wi253SendNativeLink(wi253Link(token: wi253LinkToken));
      await links.pumpUntilConfirm(() {
        expect(
          rig.savedBodies(wi261TodayNote).join(),
          contains('Feed the starter'),
          reason: 'the save reached the server before the confirm showed',
        );
      });
      await settleMobile(tester);
      links.expectConfirm(wi253ReplaceTitle());

      // Cancel: back in Today with the text, nothing replaced.
      await links.tapCancel();
      links.expectNoConfirm();
      expect(shown(find.byKey(mobileTodayScreenKey)), findsOneWidget);
      expect(rig.fieldText(tester), typed);
      expect(infoProbes(), probesBefore, reason: 'Cancel probes nothing');
    },
    variant: wi253Ios,
  );
}
