// WI #249 (A0, D2, D3 Dart side, Spec #248 Req 4, 34, 36): the platform
// seam. On ios the URL opener sends `openUrl` over `open_memex/links`, the
// file revealer is a no-op, the hosted attachment byte cache is 64 MB, and
// `appLifecycleProvider` follows the binding. `IosLinksChannel` maps every
// channel error to false or null and never puts a link in an exception or a
// `toString`. The native side is played by `FakeLinksNative`.
import 'package:flutter/services.dart';
import 'package:flutter/widgets.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:open_memex_app/src/state/app_lifecycle.dart';
import 'package:open_memex_app/src/state/app_platform.dart';
import 'package:open_memex_app/src/state/clock.dart';
import 'package:open_memex_app/src/state/file_revealer.dart';
import 'package:open_memex_app/src/state/hosted_connection_state.dart';
import 'package:open_memex_app/src/state/ios_links_channel.dart';
import 'package:open_memex_app/src/state/url_opener.dart';
import 'package:open_memex_app/src/state/vault_access_state.dart';
import 'package:open_memex_app/src/vault_access/attachments_access.dart';
import 'package:open_memex_app/src/vault_access/hosted/attachments.dart';
import 'package:open_memex_app/src/vault_access/hosted/hosted_vault_access.dart';

import '../support/app_lifecycle_fakes.dart';
import '../support/attachments_fakes.dart';
import '../support/fake_clock.dart';
import '../support/fake_vault_server.dart';
import '../support/font_fetch_hold.dart';
import '../support/hosted_harness.dart';
import '../support/ios_links_fakes.dart';
import '../support/mobile_pump.dart';

/// An invented connect link carrying an invented access token.
const _wi249Token = 'tok-249-link-secret';
const _wi249Link =
    'openmemex://connect?server=http%3A%2F%2F100.101.102.103%3A7878'
    '&name=nas&token=$_wi249Token';

const _mb = 1024 * 1024;

/// A stored attachment path for [name].
String _wi249Path(String name) => 'objects/aa/$fakeAttachmentHash/$name';

Uint8List _wi249Bytes(int n) =>
    Uint8List.fromList(List.generate(n, (i) => (i * 7 + 3) % 256));

/// A container for [platform] (desktop when null: no override).
ProviderContainer _wi249Container([AppPlatform? platform]) {
  final c = ProviderContainer(
    overrides: [
      if (platform != null) appPlatformProvider.overrideWithValue(platform),
    ],
  );
  addTearDown(c.dispose);
  return c;
}

/// Records FlutterError reports (and their text) while [body] runs.
Future<List<String>> _wi249FlutterErrors(Future<void> Function() body) async {
  final previous = FlutterError.onError;
  final reports = <String>[];
  FlutterError.onError = (d) => reports.add(d.toString());
  try {
    await body();
  } finally {
    FlutterError.onError = previous;
  }
  return reports;
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  holdFontFetches();

  group('AC9 ChannelUrlOpener', () {
    test(
      'ChannelUrlOpener sends openUrl on open_memex links with exactly the URL',
      () async {
        final native = FakeLinksNative()..install();
        // Built at run time, so the exact string is the one handed in.
        final url = ['https://example.com/a', 'b=1'].join('?');

        await ChannelUrlOpener().open(url);

        expect(native.calls, hasLength(1));
        expect(native.calls.single.method, 'openUrl');
        expect(native.calls.single.argument, 'https://example.com/a?b=1');
      },
    );

    test('ChannelUrlOpener does not throw on a false reply a PlatformException or a MissingPluginException', () async {
      final native = FakeLinksNative()..install();
      final opener = ChannelUrlOpener(channel: IosLinksChannel());

      native.opened = false;
      await opener.open('https://example.com/false');
      native.reply = FakeLinksReply.platformError;
      await opener.open('https://example.com/error');
      native.reply = FakeLinksReply.missing;
      await opener.open('https://example.com/missing');

      expect(native.methods, ['openUrl', 'openUrl', 'openUrl']);
      expect(native.calls.map((c) => c.argument), [
        'https://example.com/false',
        'https://example.com/error',
        'https://example.com/missing',
      ]);
    });

    test('urlOpenerProvider is ChannelUrlOpener on ios and stays SystemUrlOpener on desktop', () {
      final ios = _wi249Container(AppPlatform.ios).read(urlOpenerProvider);
      expect(ios, isA<ChannelUrlOpener>());
      expect(ios, isNot(isA<SystemUrlOpener>()));

      expect(_wi249Container().read(urlOpenerProvider), isA<SystemUrlOpener>());
      expect(
        _wi249Container(AppPlatform.desktop).read(urlOpenerProvider),
        isA<SystemUrlOpener>(),
      );
    });

    test('the ios urlOpenerProvider opens through the links channel', () async {
      final native = FakeLinksNative()..install();
      final opener = _wi249Container(AppPlatform.ios).read(urlOpenerProvider);
      // Never call open on a SystemUrlOpener here: it would launch a browser.
      expect(opener, isNot(isA<SystemUrlOpener>()));

      await opener.open('https://example.com/docs');

      expect(native.methods, ['openUrl']);
      expect(native.calls.single.argument, 'https://example.com/docs');
    });
  });

  group('AC10 file revealer', () {
    test(
      'on ios fileRevealerProvider is a no op that starts no Process',
      () async {
        final revealer = _wi249Container(AppPlatform.ios)
            .read(fileRevealerProvider);
        // A SystemFileRevealer runs /usr/bin/open; never call it here.
        expect(revealer, isNot(isA<SystemFileRevealer>()));
        expect(revealer, isA<NoopFileRevealer>());

        await revealer.reveal('/private/var/mobile/Containers/a.png');

        expect(
          _wi249Container().read(fileRevealerProvider),
          isA<SystemFileRevealer>(),
          reason: 'desktop keeps revealing in Finder',
        );
      },
    );
  });

  group('AC11 IosLinksChannel', () {
    test('openUrl returns the native bool and false on null a PlatformException or a MissingPluginException', () async {
      final native = FakeLinksNative()..install();
      final channel = IosLinksChannel();

      expect(await channel.openUrl('https://example.com/yes'), isTrue);
      native.opened = false;
      expect(await channel.openUrl('https://example.com/no'), isFalse);
      native.reply = FakeLinksReply.platformError;
      expect(await channel.openUrl(_wi249Link), isFalse);
      native.reply = FakeLinksReply.missing;
      expect(await channel.openUrl(_wi249Link), isFalse);

      expect(native.methods, everyElement('openUrl'));
      expect(native.calls.first.argument, 'https://example.com/yes');
    });

    test('openSettings returns the native bool and false on a PlatformException or a MissingPluginException', () async {
      final native = FakeLinksNative()..install();
      final channel = IosLinksChannel();

      expect(await channel.openSettings(), isTrue);
      native.opened = false;
      expect(await channel.openSettings(), isFalse);
      native.opened = true;
      native.reply = FakeLinksReply.platformError;
      expect(await channel.openSettings(), isFalse);
      native.reply = FakeLinksReply.missing;
      expect(await channel.openSettings(), isFalse);

      expect(native.methods, [
        'openSettings',
        'openSettings',
        'openSettings',
        'openSettings',
      ]);
    });

    test('openSettings and takeInitialLink are false and null with no native side at all', () async {
      // No FakeLinksNative: the channel has no handler, as on a build
      // without the Swift side.
      final channel = IosLinksChannel();
      final errors = await _wi249FlutterErrors(() async {
        expect(await channel.openSettings(), isFalse);
        expect(await channel.takeInitialLink(), isNull);
        expect(await channel.openUrl('https://example.com/x'), isFalse);
      });
      expect(errors, isEmpty);

      // And with one: the values come through.
      final native = FakeLinksNative()..install();
      native.initialLink = _wi249Link;
      expect(await channel.openSettings(), isTrue);
      expect(await channel.takeInitialLink(), _wi249Link);
    });

    test('takeInitialLink returns the native link once and null on a PlatformException or a MissingPluginException', () async {
      final native = FakeLinksNative()..install();
      final channel = IosLinksChannel();

      native.initialLink = _wi249Link;
      expect(await channel.takeInitialLink(), _wi249Link);
      expect(await channel.takeInitialLink(), isNull);

      native.initialLink = _wi249Link;
      native.reply = FakeLinksReply.platformError;
      expect(await channel.takeInitialLink(), isNull);
      native.reply = FakeLinksReply.missing;
      expect(await channel.takeInitialLink(), isNull);
      expect(native.methods, everyElement('takeInitialLink'));
      expect(native.methods, hasLength(4));
    });

    test(
      'a native link call reaches every listener of the broadcast links stream',
      () async {
        final channel = IosLinksChannel();
        addTearDown(channel.dispose);
        expect(channel.links.isBroadcast, isTrue);
        final first = <String>[];
        final second = <String>[];
        final a = channel.links.listen(first.add);
        final b = channel.links.listen(second.add);
        addTearDown(a.cancel);
        addTearDown(b.cancel);

        final reply = sendNativeLink(_wi249Link);
        sendNativeLink('openmemex://connect?server=x&token=t2');
        await pumpEventQueue();

        expect(first, [_wi249Link, 'openmemex://connect?server=x&token=t2']);
        expect(second, first);
        expect(reply.replied, isTrue);
        expect(
          reply.decoded,
          isNot(isA<PlatformException>()),
          reason: 'a link call is answered, not refused',
        );
      },
    );

    test('no exception reply or toString of the links channel includes a link argument', () async {
      final channel = IosLinksChannel();
      addTearDown(channel.dispose);
      final got = <String>[];
      final sub = channel.links.listen(got.add);
      addTearDown(sub.cancel);

      final errors = await _wi249FlutterErrors(() async {
        final replies = [
          sendNativeLink(_wi249Link),
          // A malformed link call and an unknown method, both carrying the
          // token.
          sendNativeLinksCall('link', {'url': _wi249Link}),
          sendNativeLinksCall('link', 7),
          sendNativeLinksCall('somethingElse', _wi249Link),
        ];
        await pumpEventQueue();
        for (final r in replies) {
          final raw = r.raw;
          if (raw == null) continue;
          final text = String.fromCharCodes(raw.buffer.asUint8List());
          expect(text, isNot(contains(_wi249Token)), reason: 'reply bytes');
          expect('${r.decoded}', isNot(contains(_wi249Token)));
        }
      });

      expect(got, [_wi249Link], reason: 'only the well-formed link arrives');
      expect(errors.join('\n'), isNot(contains(_wi249Token)));
      expect('$channel', isNot(contains(_wi249Token)));

      // Errors from native never carry the link out either.
      final native = FakeLinksNative()..install();
      native.reply = FakeLinksReply.platformError;
      Object? thrown;
      try {
        await channel.openUrl(_wi249Link);
        await ChannelUrlOpener(channel: channel).open(_wi249Link);
      } catch (e) {
        thrown = e;
      }
      expect(thrown, isNull);
      expect(native.calls, hasLength(2));
    });
  });

  group('AC12 attachment cache bound', () {
    test(
      'attachmentCacheBytesProvider is 256 MB on desktop and 64 MB on ios',
      () {
        expect(_wi249Container().read(attachmentCacheBytesProvider), 256 * _mb);
        expect(
          _wi249Container(AppPlatform.desktop)
              .read(attachmentCacheBytesProvider),
          hostedAttachmentCacheMaxBytes,
        );
        expect(
          _wi249Container(AppPlatform.ios).read(attachmentCacheBytesProvider),
          64 * _mb,
        );
      },
    );

    test('HostedVaultAccess hands maxCachedBytes to its attachments and keeps 256 MB when omitted', () async {
      final container = ProviderContainer(
        overrides: [
          clockProvider.overrideWithValue(FakeClock()),
          utcOffsetProvider.overrideWithValue(() => Duration.zero),
        ],
      );
      addTearDown(container.dispose);
      final server = FakeVaultServer(url: mobileServerUrl)
        ..putAttachment(
          mobileVaultName,
          _wi249Path('big.png'),
          _wi249Bytes(101),
        )
        ..putAttachment(
          mobileVaultName,
          _wi249Path('small.png'),
          _wi249Bytes(60),
        );
      final client = server.connect(container);
      int gets() => server.requests.where((r) => r.method == 'GET').length;
      Future<void> readTwice(HostedVaultAccess a, String name) async {
        for (var i = 0; i < 2; i++) {
          final r = await a.attachments.read(_wi249Path(name));
          expect(r, isA<AttachmentBytes>());
        }
      }

      // A bound of 100 bytes: 101 bytes are never held, 60 are.
      final bounded = HostedVaultAccess(
        client: client,
        vaultName: mobileVaultName,
        maxCachedBytes: 100,
      );
      addTearDown(bounded.dispose);
      await readTwice(bounded, 'big.png');
      expect(gets(), 2, reason: 'over the bound: fetched each time');
      await readTwice(bounded, 'small.png');
      expect(gets(), 3, reason: 'under the bound: cached');

      // Omitted: 256 MB, so 101 bytes are held.
      final unbounded = HostedVaultAccess(
        client: client,
        vaultName: mobileVaultName,
      );
      addTearDown(unbounded.dispose);
      await readTwice(unbounded, 'big.png');
      expect(gets(), 4, reason: 'the default bound holds it');
    });

    test('vaultAccessProvider bounds the open hosted vault cache by attachmentCacheBytesProvider', () async {
      final h = await hostedContainer(
        servers: [mobileServer()],
        overrides: [attachmentCacheBytesProvider.overrideWithValue(100)],
      );
      h.first.server.putAttachment(
        mobileVaultName,
        _wi249Path('big.png'),
        _wi249Bytes(101),
      );
      await h.controller.openVault(mobileHomeRef);
      final access = h.read(vaultAccessProvider);
      expect(access, isA<HostedVaultAccess>());

      final before = h.first.server.requests.length;
      await access!.attachments.read(_wi249Path('big.png'));
      await access.attachments.read(_wi249Path('big.png'));
      final gets = h.first.server.requests
          .skip(before)
          .where((r) => r.method == 'GET')
          .length;
      expect(gets, 2, reason: 'a 100-byte bound never holds 101 bytes');
    });
  });

  group('AC13 app lifecycle', () {
    testWidgets(
      'appLifecycleProvider reports the binding AppLifecycleState as it changes',
      (tester) async {
        addTearDown(
          () => tester.binding.handleAppLifecycleStateChanged(
            AppLifecycleState.resumed,
          ),
        );
        tester.binding.handleAppLifecycleStateChanged(
          AppLifecycleState.inactive,
        );
        final container = ProviderContainer();
        addTearDown(container.dispose);

        expect(
          container.read(appLifecycleProvider),
          AppLifecycleState.inactive,
          reason: 'built from the state the binding holds',
        );
        final seen = <AppLifecycleState>[];
        container.listen(appLifecycleProvider, (_, s) => seen.add(s));

        for (final s in const [
          AppLifecycleState.hidden,
          AppLifecycleState.paused,
          AppLifecycleState.hidden,
          AppLifecycleState.inactive,
          AppLifecycleState.resumed,
        ]) {
          tester.binding.handleAppLifecycleStateChanged(s);
          await tester.pump();
          expect(container.read(appLifecycleProvider), s);
        }
        expect(seen, [
          AppLifecycleState.hidden,
          AppLifecycleState.paused,
          AppLifecycleState.hidden,
          AppLifecycleState.inactive,
          AppLifecycleState.resumed,
        ]);

        // Once the container is gone, no listener is left on the binding.
        container.dispose();
        tester.binding.handleAppLifecycleStateChanged(
          AppLifecycleState.inactive,
        );
        await tester.pump();
        expect(seen, hasLength(5), reason: 'nothing is reported after dispose');
      },
    );

    test('FakeAppLifecycle drives inactive paused and resumed', () {
      final container = ProviderContainer(
        overrides: [appLifecycleProvider.overrideWith(FakeAppLifecycle.new)],
      );
      addTearDown(container.dispose);
      final seen = <AppLifecycleState>[];
      container.listen(appLifecycleProvider, (_, s) => seen.add(s));
      final fake =
          container.read(appLifecycleProvider.notifier) as FakeAppLifecycle;

      expect(container.read(appLifecycleProvider), AppLifecycleState.resumed);
      fake.inactive();
      fake.resume();
      fake.pause();
      expect(container.read(appLifecycleProvider), AppLifecycleState.paused);
      fake.resume();
      fake.set(AppLifecycleState.paused);

      expect(seen, [
        AppLifecycleState.inactive,
        AppLifecycleState.resumed,
        AppLifecycleState.inactive,
        AppLifecycleState.hidden,
        AppLifecycleState.paused,
        AppLifecycleState.hidden,
        AppLifecycleState.inactive,
        AppLifecycleState.resumed,
        AppLifecycleState.paused,
      ]);
      expect(fake.driven, seen);
      expect(
        FakeAppLifecycle(AppLifecycleState.paused).initial,
        AppLifecycleState.paused,
      );
    });
  });
}
