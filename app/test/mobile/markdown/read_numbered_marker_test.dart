// WI #301 (Spec #299 Req 13; AC5): a numbered item the read view draws keeps
// its number as written. `MobileMarkdownStyles.numberedMarker` takes the
// parsed digits as an Object so `007.` is never turned into `7.`; this pumps
// the real read view, so a read view that parses the number to an int fails.
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';

import '../../support/font_fetch_hold.dart';
import '../../support/mobile_pump.dart';
import '../../support/mobile_read_rig.dart';
import '../../support/mobile_shell_rig.dart';

final _ios = TargetPlatformVariant.only(TargetPlatform.iOS);

String _api(String rest) => '/vaults/$mobileVaultName/api/v1$rest';

void main() {
  holdFontFetches();

  testWidgets(
    'the read view shows a numbered item written with leading zeros as written',
    (tester) async {
      final rig = await pumpMobileRead(tester);
      const id = '01M5RDZER0N0TE00000000000A';
      rig.server.route(
        'GET',
        _api('/notes/$id'),
        json: readNoteJson(
          id,
          'Feeding steps',
          '007. Mix the flour\n008. Rest the dough\n9. Bake it\n',
        ),
      );
      rig.server.route('GET', _api('/notes/$id/links/in'), json: {'links': []});

      await rig.openNote(tester, id);

      expect(shown(find.text('007.')), findsOneWidget);
      expect(shown(find.text('008.')), findsOneWidget);
      expect(shown(find.text('9.')), findsOneWidget);
      expect(find.text('7.'), findsNothing);
      expect(shownRichTextContaining('Mix the flour'), findsOneWidget);
    },
    variant: _ios,
  );
}
