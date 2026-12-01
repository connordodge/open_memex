// WI #249 (A0, D2 (1), D7 (6), Spec #248 Req 16): the iOS Keychain token
// store. `IosKeychainTokenStore` keeps each access token in the iOS Keychain
// with `first_unlock_this_device` under the desktop key
// `memex.vault_server_token.<id>`; `platformTokenStore` picks the store by
// platform, and both `tokenStoreProvider` and the `SettingsController.load`
// default use it. These run the real plugin's Dart side under the iOS target
// platform with its native channel mocked (a recording storage); nothing
// reaches a Keychain.
import 'dart:io';

import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:open_memex_app/src/state/app_platform.dart';
import 'package:open_memex_app/src/state/settings.dart';
import 'package:open_memex_app/src/state/token_store.dart';
import 'package:path/path.dart' as p;
import 'package:shared_preferences/shared_preferences.dart';

import '../support/token_store_fakes.dart';

const _channel = MethodChannel('plugins.it_nomads.com/flutter_secure_storage');

/// One native call the plugin sent: method, item key, value and options.
typedef _Wi249Call = ({
  String method,
  String? key,
  String? value,
  Map<String, String> options,
});

/// Installs an in-memory native Keychain on the plugin's channel and returns
/// the call log.
List<_Wi249Call> _wi249MockKeychain(Map<String, String> items) {
  final calls = <_Wi249Call>[];
  TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
      .setMockMethodCallHandler(_channel, (call) async {
        final args = (call.arguments as Map? ?? const {})
            .cast<String, Object?>();
        final key = args['key'] as String?;
        final value = args['value'] as String?;
        final options = (args['options'] as Map? ?? const {})
            .cast<String, String>();
        calls.add((
          method: call.method,
          key: key,
          value: value,
          options: options,
        ));
        switch (call.method) {
          case 'write':
            items[key!] = value!;
            return null;
          case 'read':
            return items[key];
          case 'delete':
            items.remove(key);
            return null;
          case 'containsKey':
            return items.containsKey(key);
        }
        return null;
      });
  addTearDown(
    () => TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
        .setMockMethodCallHandler(_channel, null),
  );
  return calls;
}

/// The token-carrying calls (write, read, delete) of [calls].
List<_Wi249Call> _wi249ItemCalls(List<_Wi249Call> calls) => [
  for (final c in calls)
    if (const {'write', 'read', 'delete'}.contains(c.method)) c,
];

/// Loads settings with no token store given, so the default is used, and no
/// `memex` binary.
Future<SettingsController> _wi249LoadDefault(AppPlatform platform) =>
    SettingsController.load(
      platform: platform,
      executablePath: '/nonexistent-bundle/Contents/MacOS/app',
      home: '/nonexistent-home',
      exists: (_) => false,
    );

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  // The plugin picks its options by target platform: iOS here.
  setUp(() {
    debugDefaultTargetPlatformOverride = TargetPlatform.iOS;
    SharedPreferences.setMockInitialValues({});
  });
  tearDown(() => debugDefaultTargetPlatformOverride = null);

  group('AC6 platformTokenStore', () {
    test('platformTokenStore is the iOS Keychain store on ios and the macOS Keychain store on desktop', () {
      final stores = [
        for (final platform in AppPlatform.values) platformTokenStore(platform),
      ];
      expect(stores[AppPlatform.ios.index], isA<IosKeychainTokenStore>());
      expect(stores[AppPlatform.desktop.index], isA<KeychainTokenStore>());
      expect(
        stores[AppPlatform.desktop.index],
        isNot(isA<IosKeychainTokenStore>()),
      );
    });

    test('tokenStoreProvider follows appPlatformProvider to the iOS Keychain store', () {
      final ios = ProviderContainer(
        overrides: [appPlatformProvider.overrideWithValue(AppPlatform.ios)],
      );
      addTearDown(ios.dispose);
      expect(ios.read(tokenStoreProvider), isA<IosKeychainTokenStore>());

      final desktop = ProviderContainer();
      addTearDown(desktop.dispose);
      expect(desktop.read(tokenStoreProvider), isA<KeychainTokenStore>());
    });

    test('the SettingsController load default saves an ios server token in the iOS Keychain', () async {
      final items = <String, String>{};
      final calls = _wi249MockKeychain(items);

      final settings = await _wi249LoadDefault(AppPlatform.ios);
      final saved = await settings.saveServer(
        name: 'nas',
        url: 'http://100.101.102.103:7878',
        token: 'tok-249-load-0001',
      );

      final writes = [
        for (final c in calls)
          if (c.method == 'write') c,
      ];
      expect(writes, hasLength(1));
      expect(writes.single.key, 'memex.vault_server_token.${saved.id}');
      expect(
        writes.single.options['accessibility'],
        'first_unlock_this_device',
      );
      expect(items, {
        'memex.vault_server_token.${saved.id}': 'tok-249-load-0001',
      });
    });

    test(
      'the SettingsController load default stays the macOS Keychain on desktop',
      () async {
        // Desktop builds run on macOS, where the plugin sends MacOsOptions.
        debugDefaultTargetPlatformOverride = TargetPlatform.macOS;
        final calls = _wi249MockKeychain({});

        final settings = await _wi249LoadDefault(AppPlatform.desktop);
        await settings.saveServer(
          name: 'nas',
          url: 'http://100.101.102.103:7878',
          token: 'tok-249-load-0002',
        );

        final write = calls.singleWhere((c) => c.method == 'write');
        expect(write.options['usesDataProtectionKeychain'], 'false');
      },
    );

    test(
      'main loads settings with the token store of the platform it read',
      () {
        final code = File(p.join('lib', 'main.dart'))
            .readAsStringSync()
            .replaceAll(RegExp(r'//[^\n]*'), '');
        final load = RegExp(r'SettingsController\s*\.\s*load\s*\(([^;]*)\)\s*;')
            .firstMatch(code);
        expect(load, isNotNull, reason: 'main() loads settings');
        final id = RegExp(
          r'\b(?:final|var)\s+(\w+)\s*=\s*appPlatformOf\s*\(\s*isIOS\s*:\s*'
          r'Platform\s*\.\s*isIOS\s*\)',
        ).firstMatch(code)?.group(1);
        expect(id, isNotNull, reason: 'main() assigns the one platform read');
        final args = load!.group(1)!;
        expect(
          RegExp(r'\bplatform\s*:\s*' + RegExp.escape(id!) + r'\s*(?:,|$)')
                  .hasMatch(args) ||
              RegExp(
                r'\btokenStore\s*:\s*platformTokenStore\s*\(\s*' +
                    RegExp.escape(id) +
                    r'\s*\)',
              ).hasMatch(args),
          isTrue,
          reason:
              'the load gets the platform main read (not a constant), or '
              'its token store',
        );
      },
    );
  });

  group('AC7 IosKeychainTokenStore', () {
    test('IosKeychainTokenStore writes reads and deletes the desktop key with first_unlock_this_device on every call', () async {
      final items = <String, String>{};
      final calls = _wi249MockKeychain(items);
      const store = IosKeychainTokenStore();
      // Ids built at run time.
      final id = ['srv', 'nas'].join('-');

      await store.write(id, 'tok-249-ios-0001');
      expect(items, {'memex.vault_server_token.srv-nas': 'tok-249-ios-0001'});
      expect(await store.read(id), 'tok-249-ios-0001');
      await store.delete(id);
      expect(items, isEmpty);
      expect(await store.read(id), isNull);

      final itemCalls = _wi249ItemCalls(calls);
      expect(itemCalls.map((c) => c.method), [
        'write',
        'read',
        'delete',
        'read',
      ]);
      for (final c in itemCalls) {
        expect(c.key, 'memex.vault_server_token.srv-nas', reason: c.method);
        expect(
          c.options['accessibility'],
          'first_unlock_this_device',
          reason: '${c.method} keeps the item on this device only',
        );
        expect(c.key, isNot(contains('tok-249-ios-0001')));
      }
    });

    test('IosKeychainTokenStore keeps one item per server and replaces a token on write', () async {
      final items = <String, String>{};
      _wi249MockKeychain(items);
      const store = IosKeychainTokenStore();

      await store.write('srv-one', 'tok-249-ios-0002');
      await store.write('srv-two', 'tok-249-ios-0003');
      await const IosKeychainTokenStore().write('srv-one', 'tok-249-ios-0004');

      expect(items, {
        'memex.vault_server_token.srv-one': 'tok-249-ios-0004',
        'memex.vault_server_token.srv-two': 'tok-249-ios-0003',
      });
      expect(await store.read('srv-one'), 'tok-249-ios-0004');
      expect(await store.read('srv-missing'), isNull);
      // Deleting a missing token is a no-op, not an error.
      await store.delete('srv-missing');
      expect(items, hasLength(2));
    });

    test(
      'KeychainTokenStore keeps the macOS legacy file keychain options',
      () async {
        debugDefaultTargetPlatformOverride = TargetPlatform.macOS;
        final calls = _wi249MockKeychain({});
        const store = KeychainTokenStore();

        await store.write('srv-mac', 'tok-249-mac-0001');
        await store.read('srv-mac');
        await store.delete('srv-mac');

        final itemCalls = _wi249ItemCalls(calls);
        expect(itemCalls, hasLength(3));
        for (final c in itemCalls) {
          expect(c.options['usesDataProtectionKeychain'], 'false');
          expect(c.key, 'memex.vault_server_token.srv-mac');
        }
      },
    );
  });

  group('AC8 no token in prefs', () {
    test('after an iOS Keychain token write SharedPreferences holds no value containing the token', () async {
      final items = <String, String>{};
      final calls = _wi249MockKeychain(items);

      final settings = await _wi249LoadDefault(AppPlatform.ios);
      final saved = await settings.saveServer(
        name: 'nas',
        url: 'http://100.101.102.103:7878',
        token: 'tok-249-prefs-0001',
      );
      await settings.updateServer(saved.id, token: 'tok-249-prefs-0002');

      final writes = [
        for (final c in calls)
          if (c.method == 'write') c,
      ];
      expect(writes, hasLength(2));
      expect(
        writes.map((c) => c.options['accessibility']),
        everyElement('first_unlock_this_device'),
        reason: 'both writes went to the iOS Keychain',
      );

      expect(items, {
        'memex.vault_server_token.${saved.id}': 'tok-249-prefs-0002',
      }, reason: 'the token is in the Keychain');
      expect(await prefsEntriesContaining('tok-249-prefs'), isEmpty);
      expect(await prefsEntriesContaining(saved.id), isNotEmpty);
    });
  });
}
