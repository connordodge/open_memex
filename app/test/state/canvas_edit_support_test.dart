// WI #369 (B7, Spec #349 R86; rulings D6, D23): the canvas-edit gate in
// app/lib/src/state/canvas_edit_support.dart (B8 reuses it).
//
// API under test:
//   const kUpdateMemexForCanvasEdits =
//       'Update memex to rename or delete canvases';
//   canvasEditsSupportedProvider  bool: true for a local vault; hosted: true
//                                 exactly when serverFeaturesProvider
//                                 contains `canvas_edits`.
//   isCanvasEditUnsupported(Object error): a MemexException with the C1 code
//                                 `method_not_allowed`, or a null code and a
//                                 message ending `HTTP 405`.
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:open_memex_app/src/memex_cli.dart';
import 'package:open_memex_app/src/state/canvas_edit_support.dart';
import 'package:open_memex_app/src/state/mind_map_support.dart';
import 'package:open_memex_app/src/state/vault_state.dart';
import 'package:open_memex_app/src/vault_access/hosted/hosted_client.dart';

import '../support/canvas_wi369.dart';

/// The server features a test sets; serverFeaturesProvider reads it.
final _wi369Features = StateProvider<Set<String>>((_) => const <String>{});

ProviderContainer _wi369Gate(VaultRef vault, Set<String> features) {
  final c = ProviderContainer(
    overrides: [
      currentVaultProvider.overrideWith((_) => vault),
      serverFeaturesProvider.overrideWith((ref) => ref.watch(_wi369Features)),
    ],
  );
  addTearDown(c.dispose);
  c.read(_wi369Features.notifier).state = features;
  return c;
}

MemexException _wi369C1(String code) => MemexException.fromC1(
  'canvas remove',
  <String, Object?>{'code': code, 'message': 'refused'},
);

void main() {
  test('kUpdateMemexForCanvasEdits is the D23 wording', () {
    expect(kUpdateMemexForCanvasEdits, wi369UpdateText);
  });

  test('canvasEditsSupportedProvider is true on a local vault and on a hosted vault listing canvas_edits and false on one that does not', () {
    expect(
      _wi369Gate(wi369Vault, const {}).read(canvasEditsSupportedProvider),
      isTrue,
      reason: 'a local vault',
    );
    expect(
      _wi369Gate(wi369Hosted, const {
        'mind_maps',
        'canvas_edits',
      }).read(canvasEditsSupportedProvider),
      isTrue,
      reason: 'hosted, lists canvas_edits',
    );
    expect(
      _wi369Gate(wi369Hosted, const {
        'mind_maps',
      }).read(canvasEditsSupportedProvider),
      isFalse,
      reason: 'hosted, mind_maps only',
    );
    expect(
      _wi369Gate(wi369Hosted, const {}).read(canvasEditsSupportedProvider),
      isFalse,
      reason: 'hosted, no features (an older server)',
    );
  });

  test('canvasEditsSupportedProvider follows a later probe of the hosted server features', () {
    final c = _wi369Gate(wi369Hosted, const {});
    final seen = <bool>[];
    c.listen(canvasEditsSupportedProvider, (_, next) => seen.add(next));
    expect(c.read(canvasEditsSupportedProvider), isFalse);

    c.read(_wi369Features.notifier).state = const {'canvas_edits'};
    expect(c.read(canvasEditsSupportedProvider), isTrue);

    c.read(_wi369Features.notifier).state = const {'mind_maps'};
    expect(c.read(canvasEditsSupportedProvider), isFalse);
    expect(seen, [true, false]);
  });

  test('isCanvasEditUnsupported is true only for method_not_allowed or a null code message ending HTTP 405', () {
    // An older server refusing the canvas route.
    expect(isCanvasEditUnsupported(_wi369C1('method_not_allowed')), isTrue);
    expect(
      isCanvasEditUnsupported(MemexException('canvas remove failed: HTTP 405')),
      isTrue,
    );
    expect(
      isCanvasEditUnsupported(HostedStatusException('canvas remove', 405)),
      isTrue,
    );

    // Everything else is a real failure.
    expect(isCanvasEditUnsupported(_wi369C1('not_found')), isFalse);
    expect(isCanvasEditUnsupported(_wi369C1('version_conflict')), isFalse);
    expect(isCanvasEditUnsupported(_wi369C1('internal')), isFalse);
    expect(
      isCanvasEditUnsupported(MemexException('canvas remove failed: HTTP 404')),
      isFalse,
    );
    expect(
      isCanvasEditUnsupported(
        MemexException('canvas remove failed: HTTP 4050'),
      ),
      isFalse,
      reason: 'ends HTTP 4050, not HTTP 405',
    );
    expect(
      isCanvasEditUnsupported(
        MemexException('canvas remove failed: HTTP 405 Method Not Allowed'),
      ),
      isFalse,
      reason: 'does not end HTTP 405',
    );
    expect(
      isCanvasEditUnsupported(
        MemexException('canvas remove failed: HTTP 405', code: 'internal'),
      ),
      isFalse,
      reason: 'a C1 code that is not method_not_allowed',
    );
    expect(isCanvasEditUnsupported(Exception('HTTP 405')), isFalse);
    expect(isCanvasEditUnsupported('HTTP 405'), isFalse);
  });
}
