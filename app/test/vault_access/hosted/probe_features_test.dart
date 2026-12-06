// WI #365 (B3, Spec #349 TD16, R55; ruling D6): `probeServer()` keeps the
// `features` of a connected server's `GET /api/v1/info`: the string entries
// of the info object's `features` list; a missing or non-list `features`
// reads as `[]`. `server_version` and `api_version` handling are unchanged.
// Inline JSON only (D5).
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:open_memex_app/src/state/clock.dart';
import 'package:open_memex_app/src/state/hosted_connection_state.dart';
import 'package:open_memex_app/src/vault_access/hosted/hosted_client.dart';

import '../../support/fake_clock.dart';
import '../../support/fake_vault_server.dart';

/// Probes a fake server whose `/api/v1/info` answers [info].
Future<ServerProbe> _wi365Probe(Map<String, Object?> info) async {
  final server = FakeVaultServer()..route('GET', '/api/v1/info', json: info);
  final container = ProviderContainer(
    overrides: [
      clockProvider.overrideWithValue(FakeClock()),
      utcOffsetProvider.overrideWithValue(() => Duration.zero),
    ],
  );
  addTearDown(container.dispose);
  return server.connect(container).probeServer();
}

const _wi365Info = <String, Object?>{
  'server_version': '0.11.0',
  'api_version': 1,
};

void main() {
  test('probeServer keeps the string features of a connected server and reads a missing or non-list features as empty', () async {
    final full = await _wi365Probe({
      ..._wi365Info,
      'features': ['mind_maps', 'canvas_edits'],
    });
    expect(full.kind, ServerProbeKind.connected);
    expect(full.serverVersion, '0.11.0');
    expect(full.features, ['mind_maps', 'canvas_edits']);

    final missing = await _wi365Probe(_wi365Info);
    expect(missing.kind, ServerProbeKind.connected);
    expect(missing.serverVersion, '0.11.0');
    expect(missing.features, isEmpty);

    final string = await _wi365Probe({..._wi365Info, 'features': 'mind_maps'});
    expect(string.kind, ServerProbeKind.connected);
    expect(string.features, isEmpty);

    final mixed = await _wi365Probe({
      ..._wi365Info,
      'features': [1, 'mind_maps'],
    });
    expect(mixed.kind, ServerProbeKind.connected);
    expect(mixed.features, ['mind_maps']);
  });

  test('probeServer drops non-string feature entries and reads an object or null features as empty', () async {
    final mixed = await _wi365Probe({
      ..._wi365Info,
      'features': [
        null,
        'canvas_edits',
        {'name': 'x'},
        ['mind_maps'],
        true,
        'mind_maps',
      ],
    });
    expect(mixed.features, ['canvas_edits', 'mind_maps']);

    final object = await _wi365Probe({
      ..._wi365Info,
      'features': {'mind_maps': true},
    });
    expect(object.kind, ServerProbeKind.connected);
    expect(object.features, isEmpty);

    final nulled = await _wi365Probe({..._wi365Info, 'features': null});
    expect(nulled.kind, ServerProbeKind.connected);
    expect(nulled.features, isEmpty);
  });

  test(
    'a features list never makes a non-memex or mismatched info connected',
    () async {
      final noVersion = await _wi365Probe({
        'api_version': 1,
        'features': ['mind_maps'],
      });
      expect(noVersion.kind, ServerProbeKind.notMemex);

      final mismatch = await _wi365Probe({
        'server_version': '9.0.0',
        'api_version': 2,
        'features': ['mind_maps'],
      });
      expect(mismatch.kind, ServerProbeKind.apiMismatch);
      expect(mismatch.serverVersion, '9.0.0');
    },
  );
}
