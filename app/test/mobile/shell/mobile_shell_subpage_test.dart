// WI #259 (B2, lead ruling Q1 on A1.7): the shell's root sub-page slot
// `mobileRootSubpageProvider`. Null leaves a tab root's chrome unchanged
// (vault chip, search, the tab's large title). A sub-page replaces the vault
// chip with a back control (its label) beside search, and the tab's large
// title with the sub-page's title (in its own style when given); back runs
// `onBack` once per tap. On the iPad the list column's header follows the
// same rule: the back control sits above the sub-page's title.
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:open_memex_app/src/mobile/shell/mobile_chrome.dart'
    show MobileLargeTitle;
import 'package:open_memex_app/src/mobile/shell/mobile_slots.dart';
import 'package:open_memex_app/src/state/hosted_connection_state.dart';
import 'package:open_memex_app/src/state/mobile/mobile_selection.dart';
import 'package:open_memex_app/src/theme/colors.dart';

import '../../support/fake_vault_server.dart';
import '../../support/font_fetch_hold.dart';
import '../../support/mobile_lists_rig.dart';
import '../../support/mobile_pump.dart';
import '../../support/mobile_shell_rig.dart';

final _ios = TargetPlatformVariant.only(TargetPlatform.iOS);

/// A sub-page of the Days root whose back runs [onBack].
MobileRootSubpage _wi259Subpage(VoidCallback onBack, {TextStyle? style}) =>
    MobileRootSubpage(
      title: 'Sub title',
      backLabel: 'Back label',
      onBack: onBack,
      titleStyle: style,
    );

/// The shown large title text [title] (inside a [MobileLargeTitle]).
Finder _wi259Title(String title) => shown(
  find.descendant(
    of: find.byType(MobileLargeTitle),
    matching: find.text(title),
  ),
);

final _wi259Mono = TextStyle(
  fontSize: 30,
  fontWeight: FontWeight.w500,
  color: OmColors.accent,
  fontFamily: 'JetBrains Mono',
);

void main() {
  holdFontFetches();

  group('AC4 root sub-page slot', () {
    testWidgets(
      'a null sub-page leaves the list tab chrome with the vault chip search and the tab title',
      (tester) async {
        final rig = await pumpListsShell(tester);

        await rig.tapTab(tester, MobileTab.days);

        expect(shown(find.byKey(mobileVaultChipSlotKey)), findsOneWidget);
        expect(shown(find.byKey(mobileSearchButtonKey)), findsOneWidget);
        expect(find.byKey(mobileNavBackKey), findsNothing);
        final title = _wi259Title('Days');
        expect(title, findsOneWidget);
        final style = textStyleOf(tester, title);
        expect(style.fontSize, 34, reason: 'the tab large title style');
        expect(style.color, OmColors.fg0);
      },
      variant: _ios,
    );

    testWidgets(
      'a sub-page shows back with its label and search in place of the vault chip and its title in place of the tab title',
      (tester) async {
        var backs = 0;
        final rig = await pumpListsShell(
          tester,
          overrides: [
            mobileRootSubpageProvider(MobileTab.days)
                .overrideWithValue(_wi259Subpage(() => backs++)),
          ],
        );

        await rig.tapTab(tester, MobileTab.days);

        expect(find.byKey(mobileVaultChipSlotKey), findsNothing);
        expect(shown(find.byKey(mobileSearchButtonKey)), findsOneWidget);
        final back = shown(find.byKey(mobileNavBackKey));
        expect(back, findsOneWidget);
        expect(
          find.descendant(of: back, matching: find.text('Back label')),
          findsOneWidget,
          reason: 'back reads the sub-page back label',
        );
        final bar = tester.getRect(shown(find.byKey(mobileNavBarKey)));
        expect(
          tester.getRect(back).left,
          lessThan(bar.left + 24),
          reason: 'back sits at the left of the nav bar',
        );
        expect(
          tester.getRect(shown(find.byKey(mobileSearchButtonKey))).right,
          greaterThan(bar.right - 24),
          reason: 'search sits at the right',
        );
        final title = _wi259Title('Sub title');
        expect(title, findsOneWidget);
        expect(_wi259Title('Days'), findsNothing);
        expect(
          tester.getRect(title).top,
          greaterThanOrEqualTo(tester.getRect(back).bottom - 0.5),
          reason: 'the title is under the nav bar',
        );
        expect(
          textStyleOf(tester, title).fontSize,
          34,
          reason: 'no titleStyle keeps the large title style',
        );
        expect(backs, 0, reason: 'showing the sub-page is not a back');
      },
      variant: _ios,
    );

    testWidgets('the sub-page title style applies when given', (tester) async {
      final rig = await pumpListsShell(
        tester,
        overrides: [
          mobileRootSubpageProvider(MobileTab.days)
              .overrideWithValue(_wi259Subpage(() {}, style: _wi259Mono)),
        ],
      );

      await rig.tapTab(tester, MobileTab.days);

      final style = textStyleOf(tester, _wi259Title('Sub title'));
      expect(style.fontSize, 30);
      expect(style.color, OmColors.accent);
      expect(style.fontWeight, FontWeight.w500);
    }, variant: _ios);

    testWidgets('back runs onBack once per tap', (tester) async {
      var backs = 0;
      final rig = await pumpListsShell(
        tester,
        overrides: [
          mobileRootSubpageProvider(MobileTab.days)
              .overrideWithValue(_wi259Subpage(() => backs++)),
        ],
      );
      await rig.tapTab(tester, MobileTab.days);

      await tapShown(tester, find.byKey(mobileNavBackKey));
      expect(backs, 1);

      await tapShown(tester, find.byKey(mobileNavBackKey));
      expect(backs, 2);
    }, variant: _ios);

    testWidgets('search stays reachable from a sub-page', (tester) async {
      final rig = await pumpListsShell(
        tester,
        overrides: [
          mobileRootSubpageProvider(MobileTab.days)
              .overrideWithValue(_wi259Subpage(() {})),
        ],
      );
      await rig.tapTab(tester, MobileTab.days);

      await tapShown(tester, find.byKey(mobileSearchButtonKey));

      expect(shown(find.byKey(listsSearchFieldKey)), findsOneWidget);
    }, variant: _ios);

    testWidgets(
      'the unreachable banner shows under a sub-page title and the sub-page stays',
      (tester) async {
        final rig = await pumpListsShell(
          tester,
          overrides: [
            mobileRootSubpageProvider(MobileTab.days)
                .overrideWithValue(_wi259Subpage(() {})),
          ],
        );
        await rig.tapTab(tester, MobileTab.days);
        rig.goOffline();
        rig.container
                .read(hostedConnectionStatusProvider(fakeServerId).notifier)
                .state =
            HostedConnectionStatus.unreachable;
        await settleMobile(tester);

        final banner = shown(find.byKey(mobileBannerUnreachableKey));
        expect(banner, findsOneWidget);
        expect(
          tester.getRect(banner).top,
          greaterThanOrEqualTo(
            tester.getRect(_wi259Title('Sub title')).bottom - 0.5,
          ),
          reason: 'the banner is under the title',
        );
        expect(shown(find.byKey(mobileNavBackKey)), findsOneWidget);
      },
      variant: _ios,
    );

    testWidgets(
      'on the iPad a null sub-page leaves the list column header as the tab title only',
      (tester) async {
        final rig = await pumpListsShell(tester, size: MobileSize.iPad);

        await rig.tapTab(tester, MobileTab.days);

        final column = find.byKey(mobileListColumnKey);
        expect(
          find.descendant(of: column, matching: find.byKey(mobileNavBackKey)),
          findsNothing,
        );
        expect(
          shown(
            find.descendant(
              of: column,
              matching: find.descendant(
                of: find.byType(MobileLargeTitle),
                matching: find.text('Days'),
              ),
            ),
          ),
          findsOneWidget,
        );
      },
      variant: _ios,
    );

    testWidgets(
      'on the iPad a sub-page puts back above its title in the list column and back runs onBack once',
      (tester) async {
        var backs = 0;
        final rig = await pumpListsShell(
          tester,
          size: MobileSize.iPad,
          overrides: [
            mobileRootSubpageProvider(MobileTab.days)
                .overrideWithValue(_wi259Subpage(() => backs++)),
          ],
        );

        await rig.tapTab(tester, MobileTab.days);

        final column = find.byKey(mobileListColumnKey);
        final back = shown(
          find.descendant(of: column, matching: find.byKey(mobileNavBackKey)),
        );
        expect(back, findsOneWidget);
        expect(
          find.descendant(of: back, matching: find.text('Back label')),
          findsOneWidget,
        );
        final title = shown(
          find.descendant(
            of: column,
            matching: find.descendant(
              of: find.byType(MobileLargeTitle),
              matching: find.text('Sub title'),
            ),
          ),
        );
        expect(title, findsOneWidget);
        expect(
          tester.getRect(title).top,
          greaterThanOrEqualTo(tester.getRect(back).bottom - 0.5),
          reason: 'back is above the title',
        );
        expect(
          tester.getRect(back).left,
          lessThan(tester.getRect(column).left + 24),
          reason: 'back is at the left of the column',
        );
        expect(
          find.descendant(
            of: column,
            matching: find.descendant(
              of: find.byType(MobileLargeTitle),
              matching: find.text('Days'),
            ),
          ),
          findsNothing,
          reason: 'the tab title gives way to the sub-page title',
        );
        expect(backs, 0);

        await tapShown(tester, find.byKey(mobileNavBackKey));

        expect(backs, 1);
      },
      variant: _ios,
    );
  });
}
