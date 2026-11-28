// WI #200 (W0b, Spec #197 TD11, ruling D17): the agent token lives in the
// token store under its own entry next to the access token. The entry id is
// `agentTokenStoreId(serverId)` = '<serverId>#agent'; the `TokenStore`
// interface and its implementers are unchanged, so the agent token goes
// through the same `read`/`write`/`delete` as the access token.
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:open_memex_app/src/state/token_store.dart';

import '../support/token_store_fakes.dart';

const _channel = MethodChannel('plugins.it_nomads.com/flutter_secure_storage');

/// An in-memory native side for the secure-storage plugin; returns the items
/// map (Keychain item key → value).
Map<String, String> _wi200MockKeychain() {
  final items = <String, String>{};
  TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
      .setMockMethodCallHandler(_channel, (call) async {
        final args = (call.arguments as Map).cast<String, Object?>();
        final key = args['key'] as String?;
        switch (call.method) {
          case 'write':
            items[key!] = args['value']! as String;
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
  return items;
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  tearDown(() {
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
        .setMockMethodCallHandler(_channel, null);
  });

  test("agentTokenStoreId('srv1') is 'srv1#agent'", () {
    expect(agentTokenStoreId('srv1'), 'srv1#agent');
  });

  test('agentTokenStoreId appends #agent to any server id', () {
    final serverId = [
      'nas',
      DateTime(2026, 11, 28).millisecondsSinceEpoch,
    ].join('-');
    expect(agentTokenStoreId(serverId), '$serverId#agent');
    expect(agentTokenStoreId('a'), isNot(agentTokenStoreId('b')));
    expect(agentTokenStoreId('srv1'), isNot('srv1'));
  });

  test(
    'the agent token entry sits next to the access token in a fake store',
    () async {
      final store = FakeTokenStore();
      await store.write('srv1', 'access-secret');
      await store.write(agentTokenStoreId('srv1'), 'agent-secret');
      expect(store.tokens, {
        'srv1': 'access-secret',
        'srv1#agent': 'agent-secret',
      });
      expect(await store.read('srv1'), 'access-secret');
      await store.delete(agentTokenStoreId('srv1'));
      expect(store.tokens, {'srv1': 'access-secret'});
    },
  );

  test('the Keychain store keeps the agent token as its own item next to the '
      'access token', () async {
    final items = _wi200MockKeychain();
    const store = KeychainTokenStore();
    await store.write('srv1', 'access-secret');
    await store.write(agentTokenStoreId('srv1'), 'agent-secret');
    expect(items, {
      'memex.vault_server_token.srv1': 'access-secret',
      'memex.vault_server_token.srv1#agent': 'agent-secret',
    });
    expect(await store.read(agentTokenStoreId('srv1')), 'agent-secret');
    expect(await store.read('srv1'), 'access-secret');
  });
}
