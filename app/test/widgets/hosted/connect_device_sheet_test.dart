// WI #251 (A2; Spec #248 Req 18-21; rulings D7 (1)-(3); design pack 251,
// boards A6.1-A6.3): the desktop "connect a phone or iPad…" sheet and its
// two entry points.
//
// - The sheet is opened through `showConnectDeviceSheet(context, server:)`
//   over a host app with a mock SharedPreferences, a FakeTokenStore (never
//   the real Keychain), a FakeClock (the 2-minute hide and the countdown)
//   and a FakeVaultServer as every hosted HTTP client (it must record no
//   request).
// - The QR payload is read off the `QrCodeView` under `connect-device-qr`
//   (its `data`) and parsed with `ConnectCode.parse`; a separate test pins
//   that `QrCodeView` draws exactly the modules of its data.
// - Entry points: the vault picker's server row (`pumpVaultPicker`) and the
//   sidebar's hosted pill menu (`wi362PumpHosted` / `wi362PumpLocal`).
//
// Keys (pack 251): connect-device-sheet, connect-device-url-field,
// connect-device-url-error, connect-device-show, connect-device-hide,
// connect-device-done, connect-device-close, connect-device-qr,
// connect-device-countdown, plus (this test author) the progress bar track
// `connect-device-progress` and its fill `connect-device-progress-fill`.
// Invented values only.
import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:ui' as ui;

import 'package:flutter/gestures.dart';
import 'package:flutter/rendering.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:lucide_icons_flutter/lucide_icons.dart';
import 'package:material_ui/material_ui.dart';
import 'package:open_memex_app/src/connect_code.dart';
import 'package:open_memex_app/src/state/clock.dart';
import 'package:open_memex_app/src/state/settings.dart';
import 'package:open_memex_app/src/state/token_store.dart';
import 'package:open_memex_app/src/theme/app_theme.dart';
import 'package:open_memex_app/src/theme/colors.dart';
import 'package:open_memex_app/src/vault_access/hosted/hosted_vault_access.dart';
import 'package:open_memex_app/src/widgets/hosted/connect_device_sheet.dart';
import 'package:open_memex_app/src/widgets/hosted/connect_server_dialog.dart';
import 'package:open_memex_app/src/widgets/hosted/qr_code_view.dart';
import 'package:qr/qr.dart';
import 'package:shared_preferences/shared_preferences.dart';

import '../../support/api_fixtures.dart';
import '../../support/fake_clock.dart';
import '../../support/fake_vault_server.dart';
import '../../support/font_fetch_hold.dart';
import '../../support/token_store_fakes.dart';
import '../../support/vault_picker_harness.dart';
import '../../support/wi362_modal.dart';
import '../../support/wi363_sidebar.dart';

const _kSheet = Key('connect-device-sheet');
const _kUrl = Key('connect-device-url-field');
const _kUrlError = Key('connect-device-url-error');
const _kShow = Key('connect-device-show');
const _kHide = Key('connect-device-hide');
const _kDone = Key('connect-device-done');
const _kClose = Key('connect-device-close');
const _kQr = Key('connect-device-qr');
const _kCountdown = Key('connect-device-countdown');
const _kProgress = Key('connect-device-progress');
const _kProgressFill = Key('connect-device-progress-fill');
const _kTokenError = Key('connect-device-token-error');
const _kMenuConnect = 'vault-menu-connect-device';
const _openKey = Key('wi251-open');

/// Board copy (A6.1-A6.3; pack 251).
const _menuLabel = 'connect a phone or iPad…';
const _body =
    'scan the connect code with the Open Memex mobile app, or with the '
    'iPhone camera. it opens every vault on nas.';
const _hint = "to reach it away from home, use the server's Tailscale address.";
const _locked =
    "the code carries this server's access token. it hides after 2 minutes "
    'or when you close this sheet.';
const _warning =
    'anyone who scans this can read and change every vault on nas.';
const _schemeError = 'enter a url starting with http:// or https://';

/// The saved server of the sheet tests.
const _savedId = 'srv-nas';
const _savedUrl = 'http://nas.local:7878';
const _editedUrl = 'http://100.101.102.103:7878';

/// A distinctive access token the leak scans grep for.
const _token = 'tok-QZX7-251-sheet-5e1a';

/// The pumped host app: a button that opens the sheet, plus the fakes.
class _Wi251Env {
  _Wi251Env(this.tester, this.settings, this.tokens, this.clock, this.server);

  final WidgetTester tester;
  final SettingsController settings;
  final FakeTokenStore tokens;
  final FakeClock clock;
  final FakeVaultServer server;

  /// How many times `showConnectDeviceSheet` completed.
  int closed = 0;

  SavedServer get saved => settings.state.savedServers.single;

  Future<void> open() async {
    await tester.tap(find.byKey(_openKey));
    await _frames(tester);
    expect(find.byKey(_kSheet), findsOneWidget, reason: 'the sheet opened');
  }

  Future<void> show() async {
    await tester.tap(find.byKey(_kShow));
    await _frames(tester);
  }

  /// Moves the fake clock on by [by] and draws.
  Future<void> advance(Duration by) async {
    clock.advance(by);
    await _frames(tester, 2);
  }
}

/// A few frames: the dialog route animates, async token reads finish.
Future<void> _frames(WidgetTester tester, [int n = 8]) async {
  for (var i = 0; i < n; i++) {
    await tester.pump(const Duration(milliseconds: 50));
  }
}

Future<_Wi251Env> _pumpSheetHost(
  WidgetTester tester, {
  String url = _savedUrl,
  String name = 'nas',
  String token = _token,
  FakeClock? clock,
  FakeTokenStore? tokenStore,
}) async {
  tester.view.physicalSize = const Size(1200, 900);
  tester.view.devicePixelRatio = 1.0;
  addTearDown(tester.view.reset);

  SharedPreferences.setMockInitialValues({
    'memex.binary_path': 'fake-memex',
    'memex.vault_servers': [
      jsonEncode({'id': _savedId, 'name': name, 'url': url}),
    ],
  });
  final tokens = tokenStore ?? FakeTokenStore({_savedId: token});
  if (tokenStore != null) tokens.tokens[_savedId] = token;
  final settings = (await tester.runAsync(
    () => loadSettingsKeepingPickedBinary(tokenStore: tokens),
  ))!;
  final server = FakeVaultServer(token: token, url: url);
  final env = _Wi251Env(tester, settings, tokens, clock ?? FakeClock(), server);
  final container = ProviderContainer(
    overrides: [
      settingsProvider.overrideWith((_) => settings),
      tokenStoreProvider.overrideWithValue(tokens),
      clockProvider.overrideWithValue(env.clock),
      hostedHttpClientProvider.overrideWithValue(server.client),
      connectServerHttpClientProvider.overrideWithValue(server.client),
    ],
  );
  addTearDown(container.dispose);

  await tester.pumpWidget(
    UncontrolledProviderScope(
      container: container,
      child: MaterialApp(
        theme: buildOmTheme(),
        home: Scaffold(
          body: Builder(
            builder: (context) => Center(
              child: TextButton(
                key: _openKey,
                onPressed: () => showConnectDeviceSheet(
                  context,
                  server: settings.state.savedServers.single,
                ).then((_) => env.closed++),
                child: const Text('open'),
              ),
            ),
          ),
        ),
      ),
    ),
  );
  return env;
}

/// [text] at or inside the widget keyed [key].
Finder _textIn(Key key, String text) => find.descendant(
  of: find.byKey(key),
  matching: find.text(text),
  matchRoot: true,
);

/// The QrCodeView at or inside `connect-device-qr`.
Finder get _qrView => find.descendant(
  of: find.byKey(_kQr),
  matching: find.byType(QrCodeView),
  matchRoot: true,
);

/// The connect code the shown QR encodes.
ConnectCode _shownCode(WidgetTester tester) {
  expect(_qrView, findsOneWidget, reason: 'one QR is shown');
  final data = tester.widget<QrCodeView>(_qrView).data;
  final parsed = ConnectCode.parse(data);
  expect(parsed, isA<ConnectCode>(), reason: 'the QR payload parses');
  return parsed as ConnectCode;
}

/// The text the countdown reads.
String _countdown(WidgetTester tester) {
  final text = find.descendant(
    of: find.byKey(_kCountdown),
    matching: find.byType(Text),
    matchRoot: true,
  );
  expect(text, findsWidgets, reason: 'the countdown shows');
  return tester.widget<Text>(text.first).data ?? '';
}

/// What the "server url" field holds.
String _fieldText(WidgetTester tester) => tester
    .widget<EditableText>(
      find.descendant(
        of: find.byKey(_kUrl),
        matching: find.byType(EditableText),
      ),
    )
    .controller
    .text;

Future<void> _editUrl(WidgetTester tester, String url) async {
  await tester.enterText(
    find.descendant(of: find.byKey(_kUrl), matching: find.byType(EditableText)),
    url,
  );
  await _frames(tester, 2);
}

/// Hidden: no QR, no countdown, "show connect code" offered, no timer.
void _expectHidden(_Wi251Env env) {
  expect(find.byKey(_kQr), findsNothing, reason: 'no code');
  expect(find.byType(QrCodeView), findsNothing, reason: 'no QR anywhere');
  expect(find.byKey(_kCountdown), findsNothing);
  expect(find.text('HIDES IN'), findsNothing);
  expect(find.byKey(_kShow), findsOneWidget, reason: 'show is offered');
  expect(find.text(_locked), findsOneWidget, reason: 'the locked panel');
  expect(env.clock.pendingTimers, 0, reason: 'no timer runs while hidden');
}

/// Every label, value, hint and tooltip in the semantics tree.
List<String> _semanticsStrings(WidgetTester tester) {
  final out = <String>[];
  void visit(SemanticsNode n) {
    final d = n.getSemanticsData();
    out.addAll([
      d.label,
      d.value,
      d.hint,
      d.tooltip,
      d.increasedValue,
      d.decreasedValue,
    ]);
    n.visitChildren((c) {
      visit(c);
      return true;
    });
  }

  visit(
    tester.binding.renderViews.first.owner!.semanticsOwner!.rootSemanticsNode!,
  );
  return out;
}

/// The semantics nodes whose label is [label].
List<SemanticsNode> _nodesLabelled(WidgetTester tester, String label) {
  final out = <SemanticsNode>[];
  void visit(SemanticsNode n) {
    if (n.getSemanticsData().label == label) out.add(n);
    n.visitChildren((c) {
      visit(c);
      return true;
    });
  }

  visit(
    tester.binding.renderViews.first.owner!.semanticsOwner!.rootSemanticsNode!,
  );
  return out;
}

/// Every string a Text, RichText or EditableText on screen holds.
List<String> _screenStrings(WidgetTester tester) => [
  for (final w in tester.allWidgets)
    if (w is Text)
      w.data ?? w.textSpan?.toPlainText() ?? ''
    else if (w is RichText)
      w.text.toPlainText()
    else if (w is EditableText)
      w.controller.text
    else if (w is Tooltip)
      w.message ?? '',
];

/// Records every File and Directory the code under test creates.
final class _Wi251FileRecorder extends IOOverrides {
  final List<String> paths = [];

  @override
  File createFile(String path) {
    paths.add(path);
    return super.createFile(path);
  }

  @override
  Directory createDirectory(String path) {
    paths.add(path);
    return super.createDirectory(path);
  }
}

/// A token store whose reads wait on [gate] once it is set.
final class _Wi251GatedTokenStore extends FakeTokenStore {
  Completer<void>? gate;

  @override
  Future<String?> read(String serverId) async {
    final g = gate;
    if (g != null) await g.future;
    return super.read(serverId);
  }
}

/// A FakeClock whose wall time (`now()`) can jump without a timer tick:
/// NTP or a manual change (back) or the Mac waking from sleep (forward).
final class _Wi251SkewClock extends FakeClock {
  Duration skew = Duration.zero;

  @override
  DateTime now() => super.now().add(skew);
}

/// Whether the primary focus sits at or inside the widget keyed [key].
bool _wi251FocusIn(Key key) {
  final context = FocusManager.instance.primaryFocus?.context;
  if (context == null) return false;
  var found = false;
  context.visitAncestorElements((e) {
    if (e.widget.key == key) found = true;
    return !found;
  });
  return found;
}

/// Presses Tab until the focus reaches the widget keyed [key].
Future<void> _wi251TabTo(WidgetTester tester, Key key) async {
  for (var i = 0; i < 14 && !_wi251FocusIn(key); i++) {
    await tester.sendKeyEvent(LogicalKeyboardKey.tab);
    await tester.pump(const Duration(milliseconds: 50));
  }
  expect(_wi251FocusIn(key), isTrue, reason: 'Tab reached $key');
}

/// The fill and border the button keyed [key] draws.
BoxDecoration _wi251Decoration(WidgetTester tester, Key key) {
  final box = find.descendant(
    of: find.byKey(key),
    matching: find.byWidgetPredicate(
      (w) => w is Container && w.decoration is BoxDecoration,
    ),
  );
  return tester.widget<Container>(box.first).decoration! as BoxDecoration;
}

/// A mouse pointer parked away from the sheet, with the desktop highlight
/// mode on.
Future<TestGesture> _wi251Mouse(WidgetTester tester) async {
  // The desktop highlight mode: a tap earlier in the test left the mode on
  // touch, which hides hover fills.
  FocusManager.instance.highlightStrategy =
      FocusHighlightStrategy.alwaysTraditional;
  addTearDown(
    () => FocusManager.instance.highlightStrategy =
        FocusHighlightStrategy.automatic,
  );
  final gesture = await tester.createGesture(kind: PointerDeviceKind.mouse);
  await gesture.addPointer(location: const Offset(5, 5));
  addTearDown(gesture.removePointer);
  await tester.pump();
  return gesture;
}

/// Moves [mouse] over the centre of the widget keyed [key].
Future<void> _wi251Hover(
  WidgetTester tester,
  TestGesture mouse,
  Key key,
) async {
  await mouse.moveTo(tester.getCenter(find.byKey(key)));
  await tester.pump(const Duration(milliseconds: 50));
}

/// The one semantics node labelled [label] that can be tapped.
SemanticsNode _wi251ButtonNode(WidgetTester tester, String label) {
  final nodes = _nodesLabelled(
    tester,
    label,
  ).where((n) => n.getSemanticsData().hasAction(SemanticsAction.tap));
  expect(nodes, hasLength(1), reason: 'one button labelled $label');
  return nodes.single;
}

/// The vault menu items now shown, top to bottom (this WI's item first).
const _wi251MenuKeys = [
  _kMenuConnect,
  'vault-menu-finder',
  'vault-menu-remove',
  'vault-menu-delete',
  'vault-menu-manage',
];

List<String> _wi251MenuShown(WidgetTester tester) {
  final shown = [
    for (final k in _wi251MenuKeys)
      if (find.byKey(Key(k)).evaluate().isNotEmpty) k,
  ];
  shown.sort(
    (a, b) => tester
        .getRect(find.byKey(Key(a)))
        .top
        .compareTo(tester.getRect(find.byKey(Key(b))).top),
  );
  return shown;
}

/// The dividers drawn between the top of the first and the bottom of the
/// last menu item, as their top edges.
List<double> _wi251DividerTops(WidgetTester tester, List<String> items) {
  final first = tester.getRect(find.byKey(Key(items.first)));
  final last = tester.getRect(find.byKey(Key(items.last)));
  return [
    for (final e in find.byType(Divider).evaluate())
      if (e.renderObject case final RenderBox box)
        if ((box.localToGlobal(Offset.zero) & box.size) case final r
            when r.top >= first.top && r.bottom <= last.bottom)
          r.top,
  ]..sort();
}

void main() {
  holdFontFetches();

  group('hidden state (AC7)', () {
    testWidgets(
      'the hidden sheet shows the eyebrow body server url hint locked panel show connect code and done',
      (tester) async {
        final env = await _pumpSheetHost(tester);
        await env.open();

        expect(find.text('CONNECT A PHONE OR IPAD… · NAS'), findsOneWidget);
        expect(find.text(_body), findsOneWidget);
        expect(find.text('server url'), findsOneWidget);
        expect(_fieldText(tester), _savedUrl);
        expect(find.text(_hint), findsOneWidget);
        expect(find.text(_locked), findsOneWidget);
        expect(_textIn(_kShow, 'show connect code'), findsOneWidget);
        expect(_textIn(_kDone, 'done'), findsOneWidget);
        expect(find.byKey(_kClose), findsOneWidget);
        expect(find.byKey(_kUrlError), findsNothing);
        _expectHidden(env);
        expect(
          tester.getSize(find.byKey(_kSheet)).width,
          closeTo(560, 0.5),
          reason: 'pack 251: the sheet is 560 wide',
        );
      },
    );

    testWidgets(
      'the server url field is prefilled with the saved url in normalized form',
      (tester) async {
        final env = await _pumpSheetHost(tester, url: 'HTTP://NAS.local:7878/');
        await env.open();
        expect(_fieldText(tester), 'http://nas.local:7878');
      },
    );
  });

  group('server url field (AC8, AC9)', () {
    testWidgets(
      'editing server url changes only the code and never the saved server',
      (tester) async {
        final env = await _pumpSheetHost(tester);
        await env.open();

        await _editUrl(tester, _editedUrl);
        await env.show();

        final code = _shownCode(tester);
        expect(code.server, _editedUrl);
        expect(code.name, 'nas');
        expect(env.saved.url, _savedUrl, reason: 'the saved server is kept');
        final prefs = (await tester.runAsync(
          () => prefsEntriesContaining('100.101.102.103'),
        ))!;
        expect(prefs, isEmpty, reason: 'nothing saved the edited url');
        expect(
          env.tokens.calls.where((c) => !c.startsWith('read ')),
          isEmpty,
          reason: 'the token store is only read',
        );

        // Closing and reopening shows the saved url again.
        await tester.tap(find.byKey(_kDone));
        await _frames(tester);
        await env.open();
        expect(_fieldText(tester), _savedUrl);
      },
    );

    testWidgets(
      'a server url that is not an http or https url with a host shows the url error and no code',
      (tester) async {
        final env = await _pumpSheetHost(tester);
        await env.open();

        for (final bad in [
          'ftp://nas.local',
          'nas.local:7878',
          'http://',
          'https://:7878',
          '   ',
          '',
        ]) {
          await _editUrl(tester, bad);
          await tester.tap(find.byKey(_kShow));
          await _frames(tester, 3);

          expect(
            _textIn(_kUrlError, _schemeError),
            findsOneWidget,
            reason: 'error for "$bad"',
          );
          expect(
            find.text(_hint),
            findsNothing,
            reason: 'the error replaces the hint',
          );
          expect(
            find.byType(QrCodeView),
            findsNothing,
            reason: 'no code for "$bad"',
          );
          expect(env.clock.pendingTimers, 0);
        }

        // A valid url then shows the code, and the error is gone.
        await _editUrl(tester, _editedUrl);
        await env.show();
        expect(_shownCode(tester).server, _editedUrl);
        expect(find.byKey(_kUrlError), findsNothing);
      },
    );

    testWidgets('a server url with userinfo shows no code', (tester) async {
      final env = await _pumpSheetHost(tester);
      await env.open();

      await _editUrl(tester, 'http://nas@evil.example:7878');
      await tester.tap(find.byKey(_kShow));
      await _frames(tester, 3);

      expect(find.byType(QrCodeView), findsNothing);
      expect(find.byKey(_kUrlError), findsOneWidget);
      expect(env.clock.pendingTimers, 0);
    });

    testWidgets(
      'a saved server with an IPv6 url prefills the field with its brackets and shows a code',
      (tester) async {
        const saved = 'http://[fd7a:115c:a1e0::1]:7878';
        final env = await _pumpSheetHost(tester, url: saved);
        await env.open();

        expect(_fieldText(tester), saved, reason: 'the brackets are kept');

        await env.show();
        expect(find.byKey(_kUrlError), findsNothing);
        expect(_shownCode(tester).server, saved);
        expect(env.saved.url, saved, reason: 'the saved server is kept');
        expect(env.clock.pendingTimers, 1);
      },
    );

    testWidgets(
      'an IPv6 server url typed into the field shows a code that carries the brackets',
      (tester) async {
        final env = await _pumpSheetHost(tester);
        await env.open();

        for (final (typed, carried) in [
          ('http://[::1]:7878', 'http://[::1]:7878'),
          (
            'http://[fd7a:115c:a1e0::1]:7878/',
            'http://[fd7a:115c:a1e0::1]:7878',
          ),
          (
            'HTTPS://[FD7A:115C:A1E0::1]:8443',
            'https://[fd7a:115c:a1e0::1]:8443',
          ),
          ('http://[::1]:80', 'http://[::1]'),
        ]) {
          await _editUrl(tester, typed);
          await env.show();

          expect(find.byKey(_kUrlError), findsNothing, reason: typed);
          expect(_shownCode(tester).server, carried, reason: typed);
          await tester.tap(find.byKey(_kHide));
          await _frames(tester, 3);
        }
        expect(env.clock.pendingTimers, 0);
      },
    );

    testWidgets(
      'a server url too long for a connect code shows the too long error and no code',
      (tester) async {
        final env = await _pumpSheetHost(tester);
        await env.open();

        await _editUrl(tester, 'http://nas.local:7878/${'a' * 1100}');
        await tester.tap(find.byKey(_kShow));
        await _frames(tester, 3);

        const copy = 'this url is too long for a connect code.';
        expect(_textIn(_kUrlError, copy), findsOneWidget);
        expect(
          find.text(_schemeError),
          findsNothing,
          reason: 'the copy names the real problem, not the scheme',
        );
        expect(
          tester.widget<Text>(find.byKey(_kUrlError)).style?.color,
          OmColors.danger,
          reason: 'danger, as the other url errors',
        );
        expect(find.text(_hint), findsNothing);
        expect(find.byType(QrCodeView), findsNothing);
        expect(env.clock.pendingTimers, 0);

        // A short url then shows the code, and the error is gone.
        await _editUrl(tester, _editedUrl);
        expect(find.byKey(_kUrlError), findsNothing, reason: 'edit clears it');
        await env.show();
        expect(_shownCode(tester).server, _editedUrl);
      },
    );
  });

  group('shown state (AC10)', () {
    testWidgets(
      'the shown code encodes the field url the saved name and the stored token and counts down from 2:00',
      (tester) async {
        final env = await _pumpSheetHost(tester);
        await env.open();
        await env.show();

        expect(
          _shownCode(tester),
          const ConnectCode(server: _savedUrl, name: 'nas', token: _token),
        );
        expect(find.text('HIDES IN'), findsOneWidget);
        expect(_countdown(tester), '2:00');
        expect(_textIn(_kHide, 'hide'), findsOneWidget);
        expect(find.text(_warning), findsOneWidget);
        expect(find.byKey(_kShow), findsNothing, reason: 'shown, not offered');
        expect(find.text(_locked), findsNothing);

        expect(tester.getSize(_qrView).width, closeTo(200, 0.5));
        expect(tester.getSize(_qrView).height, closeTo(200, 0.5));
        expect(tester.getSize(find.byKey(_kProgress)).width, closeTo(256, 0.5));
        expect(
          tester.getSize(find.byKey(_kProgressFill)).width,
          closeTo(256, 0.5),
          reason: 'full at 2:00',
        );

        await env.advance(const Duration(seconds: 13));
        expect(_countdown(tester), '1:47');
        expect(
          tester.getSize(find.byKey(_kProgressFill)).width,
          closeTo(256 * 107 / 120, 0.5),
        );
        expect(_qrView, findsOneWidget, reason: 'still shown');

        await env.advance(const Duration(seconds: 42));
        expect(_countdown(tester), '1:05');
        expect(
          tester.getSize(find.byKey(_kProgressFill)).width,
          closeTo(256 * 65 / 120, 0.5),
        );
      },
    );

    testWidgets(
      'a backward clock jump never shows more than 2:00 on the countdown',
      (tester) async {
        final env = await _pumpSheetHost(tester);
        await env.open();
        await env.show();
        await env.advance(const Duration(seconds: 13));

        // NTP or a manual clock change moves wall time back an hour.
        await env.advance(const Duration(hours: -1));
        await env.advance(const Duration(seconds: 1));

        final parts = _countdown(tester).split(':');
        expect(parts, hasLength(2));
        final secs = int.parse(parts[0]) * 60 + int.parse(parts[1]);
        expect(secs, inInclusiveRange(0, 120));
        expect(
          tester.getSize(find.byKey(_kProgressFill)).width,
          lessThanOrEqualTo(256.5),
        );
      },
    );

    testWidgets('the QR view draws the modules of its data', (tester) async {
      tester.view.physicalSize = const Size(600, 600);
      tester.view.devicePixelRatio = 1.0;
      addTearDown(tester.view.reset);
      const data =
          'openmemex://connect?server=http%3A%2F%2F100.101.102.103%3A7878'
          '&name=nas&token=$_token';
      const viewSize = 380.0;
      const boundaryKey = Key('wi251-qr-boundary');
      await tester.pumpWidget(
        Center(
          child: RepaintBoundary(
            key: boundaryKey,
            child: ColoredBox(
              color: const Color(0xFFFFFFFF),
              child: Padding(
                padding: const EdgeInsets.all(10),
                child: QrCodeView(data: data, size: viewSize),
              ),
            ),
          ),
        ),
      );
      expect(
        tester.getSize(find.byType(QrCodeView)).width,
        closeTo(viewSize, 0.5),
      );

      final boundary = tester.renderObject<RenderRepaintBoundary>(
        find.byKey(boundaryKey),
      );
      final image = (await tester.runAsync(() => boundary.toImage()))!;
      final bytes = (await tester.runAsync(
        () => image.toByteData(format: ui.ImageByteFormat.rawRgba),
      ))!;
      final w = image.width;
      final h = image.height;
      bool dark(int x, int y) {
        final i = (y * w + x) * 4;
        final r = bytes.getUint8(i);
        final g = bytes.getUint8(i + 1);
        final b = bytes.getUint8(i + 2);
        final a = bytes.getUint8(i + 3);
        return a >= 128 && (r * 299 + g * 587 + b * 114) / 1000 < 128;
      }

      // The dark modules' bounding box is the code's extent (the finder
      // patterns sit in three corners).
      var left = w, top = h, right = -1, bottom = -1;
      for (var y = 0; y < h; y++) {
        for (var x = 0; x < w; x++) {
          if (!dark(x, y)) continue;
          if (x < left) left = x;
          if (x > right) right = x;
          if (y < top) top = y;
          if (y > bottom) bottom = y;
        }
      }
      expect(right, greaterThan(left), reason: 'the view draws dark modules');

      final mismatches = <String>[];
      for (final level in [
        QrErrorCorrectLevel.L,
        QrErrorCorrectLevel.M,
        QrErrorCorrectLevel.Q,
        QrErrorCorrectLevel.H,
      ]) {
        final qr = QrImage(
          QrCode.fromData(data: data, errorCorrectLevel: level),
        );
        final n = qr.moduleCount;
        final module = (right - left + 1) / n;
        var bad = 0;
        for (var r = 0; r < n; r++) {
          for (var c = 0; c < n; c++) {
            final x = (left + (c + 0.5) * module).floor();
            final y = (top + (r + 0.5) * module).floor();
            if (dark(x, y) != qr.isDark(r, c)) bad++;
          }
        }
        if (bad == 0) return;
        mismatches.add('level $level: $bad of ${n * n} modules differ');
      }
      fail('the drawn QR matches no error-correction level: $mismatches');
    });

    testWidgets(
      'the QR sits on a light tile with a four module quiet zone on the dark panel',
      (tester) async {
        tester.view.physicalSize = const Size(600, 600);
        tester.view.devicePixelRatio = 1.0;
        addTearDown(tester.view.reset);
        const data =
            'openmemex://connect?server=http%3A%2F%2F100.101.102.103%3A7878'
            '&name=nas&token=$_token';
        const viewSize = 380.0;
        const pad = 10;
        const boundaryKey = Key('wi251-qr-tile-boundary');
        // The code panel behind the QR is surface1: the modules are the
        // same colour, so only the tile and its quiet zone make it scan.
        await tester.pumpWidget(
          Center(
            child: RepaintBoundary(
              key: boundaryKey,
              child: ColoredBox(
                color: OmColors.surface1,
                child: const Padding(
                  padding: EdgeInsets.all(10),
                  child: QrCodeView(data: data, size: viewSize),
                ),
              ),
            ),
          ),
        );
        final boundary = tester.renderObject<RenderRepaintBoundary>(
          find.byKey(boundaryKey),
        );
        final image = (await tester.runAsync(() => boundary.toImage()))!;
        final bytes = (await tester.runAsync(
          () => image.toByteData(format: ui.ImageByteFormat.rawRgba),
        ))!;
        final w = image.width;
        int channel(int x, int y, int c) => bytes.getUint8((y * w + x) * 4 + c);
        int want(double v) => (v * 255).round();
        // The pixel at tile offset (x, y) is [color].
        bool isColor(int x, int y, Color color) =>
            (channel(pad + x, pad + y, 0) - want(color.r)).abs() <= 2 &&
            (channel(pad + x, pad + y, 1) - want(color.g)).abs() <= 2 &&
            (channel(pad + x, pad + y, 2) - want(color.b)).abs() <= 2;

        final n = QrImage(
          QrCode.fromData(data: data, errorCorrectLevel: QrErrorCorrectLevel.M),
        ).moduleCount;
        final module = viewSize / (n + 8);
        final quiet = (4 * module).round();
        expect(quiet, greaterThan(16), reason: 'the zone clears the corners');

        // The tile: bone just inside each edge and through the quiet zone.
        final mid = (viewSize / 2).floor();
        final last = viewSize.floor() - 1;
        for (final (x, y) in [
          (mid, 1),
          (mid, last - 1),
          (1, mid),
          (last - 1, mid),
          (quiet ~/ 2, quiet ~/ 2),
          (last - quiet ~/ 2, last - quiet ~/ 2),
        ]) {
          expect(isColor(x, y, OmColors.fg0), isTrue, reason: 'bone at $x,$y');
        }
        // Radius 8: the very corner shows the panel, 8 px in is bone.
        expect(isColor(1, 1, OmColors.surface1), isTrue, reason: 'rounded');
        expect(isColor(8, 8, OmColors.fg0), isTrue, reason: 'bone at 8,8');

        // The modules (surface1 on bone) start 4 modules in from every
        // edge. The scan leaves the 8 px corner radius out.
        var left = last, top = last, right = -1, bottom = -1;
        for (var y = 8; y < last - 8; y++) {
          for (var x = 8; x < last - 8; x++) {
            if (!isColor(x, y, OmColors.surface1)) continue;
            if (x < left) left = x;
            if (x > right) right = x;
            if (y < top) top = y;
            if (y > bottom) bottom = y;
          }
        }
        expect(right, greaterThan(left), reason: 'the view draws modules');
        expect(left.toDouble(), closeTo(4 * module, 1.5), reason: 'left');
        expect(top.toDouble(), closeTo(4 * module, 1.5), reason: 'top');
        expect(
          viewSize - (right + 1),
          closeTo(4 * module, 1.5),
          reason: 'right',
        );
        expect(
          viewSize - (bottom + 1),
          closeTo(4 * module, 1.5),
          reason: 'bottom',
        );
      },
    );
  });

  group('hiding (AC11)', () {
    testWidgets(
      'the code hides after 2 minutes on FakeClock and leaves no timer',
      (tester) async {
        final env = await _pumpSheetHost(tester);
        await env.open();
        await env.show();
        expect(env.clock.pendingTimers, greaterThan(0));

        await env.advance(const Duration(seconds: 119));
        expect(_countdown(tester), '0:01');
        expect(_qrView, findsOneWidget, reason: 'shown until 2:00 is up');

        await env.advance(const Duration(seconds: 1));
        _expectHidden(env);
        expect(find.byKey(_kSheet), findsOneWidget, reason: 'the sheet stays');

        // Showing again starts a fresh 2:00.
        await env.show();
        expect(_countdown(tester), '2:00');
      },
    );

    testWidgets('hide hides the code and stops its timer', (tester) async {
      final env = await _pumpSheetHost(tester);
      await env.open();
      await env.show();
      await env.advance(const Duration(seconds: 30));

      await tester.tap(find.byKey(_kHide));
      await _frames(tester, 3);

      _expectHidden(env);
      await env.show();
      expect(_countdown(tester), '2:00', reason: 'a fresh countdown');
    });

    for (final (name, close) in <(String, Future<void> Function(WidgetTester))>[
      (
        'done closes the sheet with the code hidden and no timer left and reopening starts hidden',
        (t) => t.tap(find.byKey(_kDone)),
      ),
      (
        'the close button closes the sheet with the code hidden and no timer left and reopening starts hidden',
        (t) => t.tap(find.byKey(_kClose)),
      ),
      (
        'Escape closes the sheet with the code hidden and no timer left and reopening starts hidden',
        (t) => t.sendKeyEvent(LogicalKeyboardKey.escape),
      ),
    ]) {
      testWidgets(name, (tester) async {
        final env = await _pumpSheetHost(tester);
        await env.open();
        await env.show();
        await env.advance(const Duration(seconds: 5));
        expect(_qrView, findsOneWidget);

        await close(tester);
        await _frames(tester);

        expect(find.byKey(_kSheet), findsNothing, reason: 'closed');
        expect(find.byType(QrCodeView), findsNothing);
        expect(env.closed, 1, reason: 'showConnectDeviceSheet completed');
        expect(env.clock.pendingTimers, 0, reason: 'no timer survives close');

        // Time passing after close touches nothing.
        await env.advance(const Duration(minutes: 3));
        expect(tester.takeException(), isNull);

        await env.open();
        _expectHidden(env);
        expect(_fieldText(tester), _savedUrl);
      });
    }

    testWidgets(
      'editing the url while the code is shown hides it until show connect code restarts the countdown at 2:00',
      (tester) async {
        final env = await _pumpSheetHost(tester);
        await env.open();
        await env.show();
        await env.advance(const Duration(seconds: 20));
        expect(_countdown(tester), '1:40');

        await _editUrl(tester, _editedUrl);
        _expectHidden(env);

        await env.advance(const Duration(seconds: 5));
        expect(find.byType(QrCodeView), findsNothing, reason: 'stays hidden');

        await env.show();
        expect(_countdown(tester), '2:00');
        expect(_shownCode(tester).server, _editedUrl);
      },
    );

    testWidgets(
      'pressing show connect code twice in one frame shows one code and starts one countdown',
      (tester) async {
        final env = await _pumpSheetHost(tester);
        await env.open();

        // One press: the timers one shown code needs.
        await env.show();
        final one = env.clock.pendingTimers;
        expect(one, greaterThan(0));
        await tester.tap(find.byKey(_kHide));
        await _frames(tester, 3);
        expect(env.clock.pendingTimers, 0);

        // Two presses before a rebuild.
        await tester.tap(find.byKey(_kShow));
        await tester.tap(find.byKey(_kShow), warnIfMissed: false);
        await _frames(tester);

        expect(find.byType(QrCodeView), findsOneWidget);
        expect(env.clock.pendingTimers, one, reason: 'one countdown');
        await env.advance(const Duration(seconds: 13));
        expect(_countdown(tester), '1:47');
        await env.advance(const Duration(seconds: 107));
        _expectHidden(env);
      },
    );

    testWidgets(
      'pressing show connect code again while the token is being read starts one read and one countdown',
      (tester) async {
        final store = _Wi251GatedTokenStore();
        final env = await _pumpSheetHost(tester, tokenStore: store);
        await env.open();
        final before = store.calls.length;

        // The Keychain read takes time: the second press lands while the
        // first read is still in flight, so no code is shown yet.
        final gate = store.gate = Completer<void>();
        await tester.tap(find.byKey(_kShow));
        await tester.pump();
        expect(find.byType(QrCodeView), findsNothing, reason: 'read pending');
        await tester.tap(find.byKey(_kShow), warnIfMissed: false);
        await tester.pump();
        gate.complete();
        store.gate = null;
        await _frames(tester);

        expect(
          store.calls.skip(before).where((c) => c.startsWith('read ')),
          hasLength(1),
          reason: 'one token read',
        );
        expect(find.byType(QrCodeView), findsOneWidget);
        expect(env.clock.pendingTimers, 1, reason: 'one countdown timer');
        await env.advance(const Duration(seconds: 13));
        expect(_countdown(tester), '1:47');

        // A second timer would leak here: nothing is left after hide.
        await tester.tap(find.byKey(_kHide));
        await _frames(tester, 3);
        expect(env.clock.pendingTimers, 0);
        _expectHidden(env);
      },
    );
  });

  group('no token leaves the sheet (AC12, AC13)', () {
    testWidgets(
      'the sheet never copies or writes the token and shows no token text or copy button',
      (tester) async {
        final semantics = tester.ensureSemantics();
        final env = await _pumpSheetHost(tester);

        final platformCalls = <String>[];
        tester.binding.defaultBinaryMessenger.setMockMethodCallHandler(
          SystemChannels.platform,
          (call) async {
            platformCalls.add(call.method);
            return null;
          },
        );
        addTearDown(
          () => tester.binding.defaultBinaryMessenger.setMockMethodCallHandler(
            SystemChannels.platform,
            null,
          ),
        );
        final files = _Wi251FileRecorder();
        final previous = IOOverrides.current;
        IOOverrides.global = files;
        addTearDown(() => IOOverrides.global = previous);

        await env.open();
        await env.show();
        expect(_qrView, findsOneWidget);
        expect(_shownCode(tester).token, _token, reason: 'the QR has it');

        // Copy and select-all shortcuts over the sheet copy nothing.
        await tester.tap(find.byKey(_kQr), warnIfMissed: false);
        for (final key in [LogicalKeyboardKey.keyA, LogicalKeyboardKey.keyC]) {
          await tester.sendKeyDownEvent(LogicalKeyboardKey.metaLeft);
          await tester.sendKeyEvent(key);
          await tester.sendKeyUpEvent(LogicalKeyboardKey.metaLeft);
        }
        await env.advance(const Duration(seconds: 13));

        expect(
          platformCalls.where((m) => m == 'Clipboard.setData'),
          isEmpty,
          reason: 'no Clipboard.setData',
        );
        expect(files.paths, isEmpty, reason: 'no file written');
        final prefs = (await tester.runAsync(
          () => prefsEntriesContaining(_token),
        ))!;
        expect(prefs, isEmpty, reason: 'no token in prefs');

        expect(
          _screenStrings(tester).where((s) => s.contains(_token)),
          isEmpty,
          reason: 'no token text on screen',
        );
        expect(
          _semanticsStrings(tester).where((s) => s.contains(_token)),
          isEmpty,
          reason: 'no token in semantics',
        );
        final sheet = find.byKey(_kSheet);
        expect(
          find.descendant(of: sheet, matching: find.byIcon(LucideIcons.copy)),
          findsNothing,
        );
        expect(
          find.descendant(
            of: sheet,
            matching: find.textContaining(RegExp('copy', caseSensitive: false)),
          ),
          findsNothing,
          reason: 'no copy button',
        );
        semantics.dispose();
      },
    );

    testWidgets(
      'the QR is one semantics leaf with a fixed label and excludeSemantics',
      (tester) async {
        final semantics = tester.ensureSemantics();
        final env = await _pumpSheetHost(tester);
        await env.open();
        await env.show();

        final excluding = find.descendant(
          of: find.byKey(_kQr),
          matching: find.byWidgetPredicate(
            (w) => w is Semantics && w.excludeSemantics,
          ),
          matchRoot: true,
        );
        expect(excluding, findsOneWidget, reason: 'excludeSemantics on the QR');
        final label = tester.widget<Semantics>(excluding).properties.label;
        expect(label, isNotNull);
        expect(label!.trim(), isNotEmpty);
        expect(label, isNot(contains(_token)));
        expect(label, isNot(contains('nas.local')), reason: 'fixed, no url');

        final nodes = _nodesLabelled(tester, label);
        expect(nodes, hasLength(1), reason: 'one QR node');
        expect(nodes.single.childrenCount, 0, reason: 'a leaf');

        // Another url and token: the same label.
        await tester.tap(find.byKey(_kHide));
        await _frames(tester, 3);
        env.tokens.tokens[_savedId] = 'tok-other-251';
        await _editUrl(tester, _editedUrl);
        await env.show();
        expect(_shownCode(tester).server, _editedUrl);
        final again = tester.widget<Semantics>(excluding).properties.label;
        expect(again, label);
        semantics.dispose();
      },
    );

    testWidgets(
      'showing the code sends no HTTP request and carries the token from the token store',
      (tester) async {
        final env = await _pumpSheetHost(tester);
        await env.open();
        await env.show();

        expect(_shownCode(tester).token, _token);
        expect(env.server.requests, isEmpty, reason: 'no HTTP request');
        expect(env.tokens.calls, contains('read $_savedId'));
        expect(env.tokens.calls.where((c) => !c.startsWith('read ')), isEmpty);

        // A rotated token is what the next code carries (Req 21).
        await tester.tap(find.byKey(_kDone));
        await _frames(tester);
        env.tokens.tokens[_savedId] = 'tok-rotated-251';
        await env.open();
        await env.show();
        expect(_shownCode(tester).token, 'tok-rotated-251');
        expect(env.server.requests, isEmpty);
      },
    );
  });

  group('entry points (AC5, AC6)', () {
    testWidgets(
      'every saved server row shows a phone button before edit and remove that opens the sheet for that server',
      (tester) async {
        final env = await pumpVaultPicker(
          tester,
          savedServers: const [wi97Nas, wi97Mini],
        );

        for (final s in [wi97Nas, wi97Mini]) {
          final connect = find.byKey(Key('server-row-connect-device-${s.id}'));
          expect(connect, findsOneWidget, reason: s.id);
          expect(
            find.descendant(
              of: find.byKey(Key('server-row-${s.id}')),
              matching: connect,
            ),
            findsOneWidget,
            reason: 'inside its row',
          );
          expect(
            find.descendant(
              of: connect,
              matching: find.byIcon(LucideIcons.smartphone),
            ),
            findsOneWidget,
          );
          final tooltip = tester.widget<Tooltip>(
            find.descendant(of: connect, matching: find.byType(Tooltip)),
          );
          expect(tooltip.message, _menuLabel);
          final x = tester.getCenter(connect).dx;
          final edit = tester.getCenter(
            find.byKey(Key('server-row-edit-${s.id}')),
          );
          final remove = tester.getCenter(
            find.byKey(Key('server-row-remove-${s.id}')),
          );
          expect(x, lessThan(edit.dx), reason: 'before edit');
          expect(edit.dx, lessThan(remove.dx), reason: 'then remove');
          expect(tester.getCenter(connect).dy, closeTo(edit.dy, 0.5));
        }

        await tester.tap(
          find.byKey(const Key('server-row-connect-device-srv-mini')),
        );
        await wi97Settle(tester);

        expect(find.byKey(_kSheet), findsOneWidget);
        expect(
          find.text('CONNECT A PHONE OR IPAD… · STUDIO-MINI'),
          findsOneWidget,
        );
        expect(_fieldText(tester), wi97Mini.url);
        expect(env.actions.calls, isEmpty, reason: 'no other picker action');

        await tester.tap(find.byKey(_kShow));
        await wi97Settle(tester);
        expect(
          _shownCode(tester),
          ConnectCode(
            server: wi97Mini.url,
            name: wi97Mini.name,
            token: wi97TokenFor(wi97Mini.id),
          ),
        );
      },
    );

    testWidgets(
      'a hosted pill menu lists connect a phone or iPad first above the divider and manage and opens the sheet for its server',
      (tester) async {
        await wi362PumpHosted(tester);
        final studio = wi362Studio();

        for (final (serverId, vault) in [
          (studio.saved.id, 'work'),
          (fakeServerId, seedVaultName),
        ]) {
          await wi363SecondaryClick(tester, wi363HostedPill(serverId, vault));
          final connect = find.byKey(const Key(_kMenuConnect));
          expect(connect, findsOneWidget, reason: '$serverId $vault');
          expect(
            find.descendant(of: connect, matching: find.text(_menuLabel)),
            findsOneWidget,
          );
          expect(
            find.descendant(
              of: connect,
              matching: find.byIcon(LucideIcons.smartphone),
            ),
            findsOneWidget,
          );
          final top = tester.getRect(connect);
          for (final k in wi363MenuShown(tester)) {
            expect(
              top.top,
              lessThan(tester.getRect(find.byKey(Key(k))).top),
              reason: 'connect is above $k',
            );
          }
          final manage = tester.getRect(
            find.byKey(const Key('vault-menu-manage')),
          );
          final dividers = find.byType(Divider).evaluate().where((e) {
            final box = e.renderObject! as RenderBox;
            final r = box.localToGlobal(Offset.zero) & box.size;
            return r.top >= top.bottom - 0.5 && r.bottom <= manage.top + 0.5;
          });
          expect(dividers, isNotEmpty, reason: 'a divider above manage');
          await tester.sendKeyEvent(LogicalKeyboardKey.escape);
          await wi362Settle(tester);
        }

        await wi363SecondaryClick(
          tester,
          wi363HostedPill(studio.saved.id, 'work'),
        );
        await wi363PressMenu(tester, _kMenuConnect);

        expect(find.byKey(_kSheet), findsOneWidget);
        expect(find.text('CONNECT A PHONE OR IPAD… · STUDIO'), findsOneWidget);
        expect(_fieldText(tester), studio.saved.url);
        await tester.tap(find.byKey(_kShow));
        await wi362Settle(tester);
        expect(
          _shownCode(tester),
          ConnectCode(
            server: studio.saved.url,
            name: studio.saved.name,
            token: studio.storedToken!,
          ),
        );
      },
    );

    testWidgets('a local pill menu has no connect a phone or iPad item', (
      tester,
    ) async {
      await wi362PumpLocal(tester, openNote: false);

      for (final label in ['memex', 'work-notes']) {
        await wi363SecondaryClick(tester, wi363PillLabel(label));
        expect(wi363MenuShown(tester), isNotEmpty, reason: 'menu for $label');
        expect(find.byKey(const Key(_kMenuConnect)), findsNothing);
        expect(find.text(_menuLabel), findsNothing);
        await tester.sendKeyEvent(LogicalKeyboardKey.escape);
        await wi362Settle(tester);
      }
    });

    testWidgets(
      'a hosted pill menu keeps the ruled order with one divider under connect and one above manage',
      (tester) async {
        await wi362PumpHosted(tester);
        final studio = wi362Studio();

        // A hosted pill that is not open: connect, divider, remove from
        // recents, divider, manage.
        await wi363SecondaryClick(
          tester,
          wi363HostedPill(studio.saved.id, 'work'),
        );
        var shown = _wi251MenuShown(tester);
        expect(shown, [
          _kMenuConnect,
          'vault-menu-remove',
          'vault-menu-manage',
        ]);
        var dividers = _wi251DividerTops(tester, shown);
        expect(dividers, hasLength(2));
        double top(String key) => tester.getRect(find.byKey(Key(key))).top;
        double bottom(String key) =>
            tester.getRect(find.byKey(Key(key))).bottom;
        expect(dividers[0], greaterThanOrEqualTo(bottom(_kMenuConnect) - 0.5));
        expect(dividers[0], lessThanOrEqualTo(top('vault-menu-remove') + 0.5));
        expect(
          dividers[1],
          greaterThanOrEqualTo(bottom('vault-menu-remove') - 0.5),
        );
        expect(dividers[1], lessThanOrEqualTo(top('vault-menu-manage') + 0.5));
        // Every item is as wide as the connect label needs (pack 251).
        for (final k in shown) {
          expect(
            tester.getSize(find.byKey(Key(k))).width,
            closeTo(266, 0.5),
            reason: k,
          );
        }
        // The keyboard focus starts on connect, and only there.
        final connect = tester.widget<MenuItemButton>(
          find.byKey(const Key(_kMenuConnect)),
        );
        expect(connect.focusNode?.hasPrimaryFocus, isTrue);
        for (final k in ['vault-menu-remove', 'vault-menu-manage']) {
          final item = tester.widget<MenuItemButton>(find.byKey(Key(k)));
          expect(item.focusNode, isNull, reason: k);
        }
        await tester.sendKeyEvent(LogicalKeyboardKey.escape);
        await wi362Settle(tester);

        // The open hosted pill: connect, one divider, manage.
        await wi363SecondaryClick(
          tester,
          wi363HostedPill(fakeServerId, seedVaultName),
        );
        shown = _wi251MenuShown(tester);
        expect(shown, [_kMenuConnect, 'vault-menu-manage']);
        dividers = _wi251DividerTops(tester, shown);
        expect(dividers, hasLength(1));
        expect(dividers[0], greaterThanOrEqualTo(bottom(_kMenuConnect) - 0.5));
        expect(dividers[0], lessThanOrEqualTo(top('vault-menu-manage') + 0.5));
        await tester.sendKeyEvent(LogicalKeyboardKey.escape);
        await wi362Settle(tester);
      },
    );

    testWidgets('enter on the focused connect menu item opens the sheet', (
      tester,
    ) async {
      await wi362PumpHosted(tester);
      final studio = wi362Studio();
      await wi363SecondaryClick(
        tester,
        wi363HostedPill(studio.saved.id, 'work'),
      );

      await tester.sendKeyEvent(LogicalKeyboardKey.enter);
      await wi362Settle(tester);

      expect(find.byKey(_kSheet), findsOneWidget);
      expect(find.text('CONNECT A PHONE OR IPAD… · STUDIO'), findsOneWidget);
    });
  });

  group('missing token and wall clock (verify round)', () {
    for (final (name, stored) in <(String, String?)>[
      (
        'showing the code with no saved token shows the token error and no code',
        null,
      ),
      (
        'showing the code with an empty saved token shows the token error and no code',
        '',
      ),
    ]) {
      testWidgets(name, (tester) async {
        final env = await _pumpSheetHost(tester);
        if (stored == null) {
          env.tokens.tokens.remove(_savedId);
        } else {
          env.tokens.tokens[_savedId] = stored;
        }
        await env.open();
        final reads = env.tokens.calls.length;

        await env.show();

        const copy =
            'no access token is saved for nas. edit the server to add it.';
        expect(_textIn(_kTokenError, copy), findsOneWidget);
        expect(
          tester.widget<Text>(find.byKey(_kTokenError)).style?.color,
          OmColors.danger,
          reason: 'danger, as the url error',
        );
        expect(find.byKey(_kUrlError), findsNothing);
        expect(find.text(_hint), findsNothing, reason: 'the error is the hint');
        expect(find.byType(QrCodeView), findsNothing);
        expect(find.byKey(_kCountdown), findsNothing);
        expect(find.byKey(_kShow), findsOneWidget);
        expect(env.clock.pendingTimers, 0);
        expect(env.server.requests, isEmpty, reason: 'no HTTP request');
        expect(env.tokens.calls.length - reads, 1, reason: 'one token read');

        // The token is saved elsewhere: the next press works.
        env.tokens.tokens[_savedId] = _token;
        await env.show();
        expect(_shownCode(tester).token, _token);
        expect(find.byKey(_kTokenError), findsNothing);
        expect(find.text(_hint), findsOneWidget);

        // Missing again after hide: the error returns; editing the url
        // clears it.
        env.tokens.tokens.remove(_savedId);
        await tester.tap(find.byKey(_kHide));
        await _frames(tester, 3);
        await env.show();
        expect(find.byKey(_kTokenError), findsOneWidget);
        await _editUrl(tester, _editedUrl);
        expect(find.byKey(_kTokenError), findsNothing);
        expect(find.text(_hint), findsOneWidget);
      });
    }

    testWidgets(
      'an invalid url shows the url error in danger and never reads the token',
      (tester) async {
        final env = await _pumpSheetHost(tester);
        await env.open();
        final reads = env.tokens.calls.length;

        await _editUrl(tester, 'ftp://nas.local');
        await tester.tap(find.byKey(_kShow));
        await _frames(tester, 3);

        expect(_textIn(_kUrlError, _schemeError), findsOneWidget);
        expect(
          tester.widget<Text>(find.byKey(_kUrlError)).style?.color,
          OmColors.danger,
        );
        expect(find.byKey(_kTokenError), findsNothing);
        expect(env.tokens.calls.length, reads, reason: 'token not read');
      },
    );

    testWidgets(
      'a wall clock that jumps ahead hides the code sooner and one that goes back adds no time',
      (tester) async {
        final clock = _Wi251SkewClock();
        final env = await _pumpSheetHost(tester, clock: clock);
        await env.open();
        await env.show();
        await env.advance(const Duration(seconds: 13));
        expect(_countdown(tester), '1:47');

        // Back an hour: the next tick still takes one second off.
        clock.skew = const Duration(hours: -1);
        await env.advance(const Duration(seconds: 1));
        expect(_countdown(tester), '1:46');
        expect(
          tester.getSize(find.byKey(_kProgressFill)).width,
          closeTo(256 * 106 / 120, 0.5),
        );

        // Ahead 30 s on the wall: the wall says 44 s are gone.
        clock.skew = const Duration(seconds: 30);
        await env.advance(const Duration(seconds: 1));
        expect(_countdown(tester), '1:15');

        // Ahead past 2:00 on the wall: the code hides at the next tick.
        clock.skew = const Duration(minutes: 10);
        await env.advance(const Duration(seconds: 1));
        _expectHidden(env);
        expect(find.byKey(_kSheet), findsOneWidget);
      },
    );

    testWidgets(
      'editing the url while the token is being read drops that read and shows no code',
      (tester) async {
        final store = _Wi251GatedTokenStore();
        final env = await _pumpSheetHost(tester, tokenStore: store);
        await env.open();

        final gate = store.gate = Completer<void>();
        await tester.tap(find.byKey(_kShow));
        await tester.pump();
        await _editUrl(tester, _editedUrl);
        gate.complete();
        store.gate = null;
        await _frames(tester);

        _expectHidden(env);
        expect(find.byKey(_kTokenError), findsNothing);
        expect(_fieldText(tester), _editedUrl);

        // The next press is not blocked by the dropped read.
        await env.show();
        expect(_shownCode(tester).server, _editedUrl);
        expect(env.clock.pendingTimers, 1, reason: 'one countdown');
      },
    );

    testWidgets(
      'closing the sheet while the token is being read leaves no code and no timer',
      (tester) async {
        final store = _Wi251GatedTokenStore();
        final env = await _pumpSheetHost(tester, tokenStore: store);
        await env.open();

        final gate = store.gate = Completer<void>();
        await tester.tap(find.byKey(_kShow));
        await tester.pump();
        await tester.tap(find.byKey(_kDone));
        await _frames(tester);
        expect(find.byKey(_kSheet), findsNothing);
        gate.complete();
        store.gate = null;
        await _frames(tester);
        await env.advance(const Duration(minutes: 3));

        expect(env.clock.pendingTimers, 0);
        expect(find.byType(QrCodeView), findsNothing);
        expect(tester.takeException(), isNull);
        await env.open();
        _expectHidden(env);
      },
    );

    testWidgets('pressing done twice from the keyboard closes the sheet once', (
      tester,
    ) async {
      final env = await _pumpSheetHost(tester);
      await env.open();
      await _wi251TabTo(tester, _kDone);

      await tester.sendKeyDownEvent(LogicalKeyboardKey.enter);
      await tester.sendKeyUpEvent(LogicalKeyboardKey.enter);
      await tester.sendKeyDownEvent(LogicalKeyboardKey.enter);
      await tester.sendKeyUpEvent(LogicalKeyboardKey.enter);
      await _frames(tester);

      expect(find.byKey(_kSheet), findsNothing);
      expect(env.closed, 1);
      expect(find.byKey(_openKey), findsOneWidget, reason: 'the host stays');
      expect(tester.takeException(), isNull);
    });

    testWidgets('closing twice in one frame closes the sheet once', (
      tester,
    ) async {
      final env = await _pumpSheetHost(tester);
      await env.open();
      await env.show();

      await tester.tap(find.byKey(_kDone));
      await tester.tap(find.byKey(_kDone), warnIfMissed: false);
      await _frames(tester);

      expect(find.byKey(_kSheet), findsNothing);
      expect(env.closed, 1);
      expect(find.byKey(_openKey), findsOneWidget, reason: 'the host stays');
      expect(tester.takeException(), isNull);
      expect(env.clock.pendingTimers, 0);
    });
  });

  group('sheet buttons (verify round)', () {
    testWidgets(
      'enter space and numpad enter press the sheet buttons once per key press',
      (tester) async {
        final env = await _pumpSheetHost(tester);
        await env.open();

        await _wi251TabTo(tester, _kShow);
        expect(
          _wi251Decoration(tester, _kShow).border,
          isNotNull,
          reason: 'the focused button shows its ring',
        );
        await tester.sendKeyEvent(LogicalKeyboardKey.enter);
        await _frames(tester, 3);
        expect(find.byType(QrCodeView), findsOneWidget, reason: 'enter shows');

        await _wi251TabTo(tester, _kHide);
        await tester.sendKeyEvent(LogicalKeyboardKey.space);
        await _frames(tester, 3);
        _expectHidden(env);

        await _wi251TabTo(tester, _kShow);
        await tester.sendKeyEvent(LogicalKeyboardKey.numpadEnter);
        await _frames(tester, 3);
        expect(find.byType(QrCodeView), findsOneWidget, reason: 'numpad enter');

        await _wi251TabTo(tester, _kClose);
        await tester.sendKeyEvent(LogicalKeyboardKey.enter);
        await _frames(tester);
        expect(find.byKey(_kSheet), findsNothing);
        expect(env.closed, 1);

        await env.open();
        await _wi251TabTo(tester, _kDone);
        await tester.sendKeyEvent(LogicalKeyboardKey.space);
        await _frames(tester);
        expect(find.byKey(_kSheet), findsNothing);
        expect(env.closed, 2);
      },
    );

    testWidgets(
      'the sheet buttons read as labelled buttons and hovering them changes their fill',
      (tester) async {
        final handle = tester.ensureSemantics();
        final env = await _pumpSheetHost(tester);
        await env.open();

        for (final label in ['show connect code', 'done', 'close']) {
          expect(
            _wi251ButtonNode(tester, label),
            isSemantics(label: label, isButton: true, hasTapAction: true),
            reason: label,
          );
        }

        // Not hovered, not focused: the resting fills.
        expect(_wi251Decoration(tester, _kShow).color, OmColors.accent);
        expect(_wi251Decoration(tester, _kDone).color, isNull);
        expect(_wi251Decoration(tester, _kClose).color, isNull);
        expect(_wi251Decoration(tester, _kShow).border, isNull);
        expect(_wi251Decoration(tester, _kDone).border, isNull);
        expect(_wi251Decoration(tester, _kClose).border, isNull);

        final mouse = await _wi251Mouse(tester);
        await _wi251Hover(tester, mouse, _kShow);
        expect(
          _wi251Decoration(tester, _kShow).color,
          const Color(0xFF94FFC1),
          reason: 'show hovered',
        );
        await mouse.moveTo(const Offset(5, 5));
        await tester.pump(const Duration(milliseconds: 50));
        expect(_wi251Decoration(tester, _kShow).color, OmColors.accent);

        await _wi251Hover(tester, mouse, _kDone);
        expect(_wi251Decoration(tester, _kDone).color, OmColors.surface3);
        await mouse.moveTo(const Offset(5, 5));
        await tester.pump(const Duration(milliseconds: 50));
        expect(_wi251Decoration(tester, _kDone).color, isNull);

        await _wi251Hover(tester, mouse, _kClose);
        expect(_wi251Decoration(tester, _kClose).color, OmColors.surface4);
        await mouse.moveTo(const Offset(5, 5));
        await tester.pump(const Duration(milliseconds: 50));
        expect(_wi251Decoration(tester, _kClose).color, isNull);

        await env.show();
        expect(
          _wi251ButtonNode(tester, 'hide'),
          isSemantics(label: 'hide', isButton: true, hasTapAction: true),
        );
        handle.dispose();
      },
    );
  });
}
