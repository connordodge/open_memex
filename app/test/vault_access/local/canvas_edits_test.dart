// WI #367 (Spec #349 R84, TD12): the local CanvasAccess rename, delete and
// remove-node writes run `memex canvas rename|rm|remove` through MemexCli
// (FakeMemexCli argv), surface the CLI's C1 failures with the canvas
// operation labels, and throw StateError without a CLI
// (`VaultAccess.canWrite` false), running nothing.
import 'dart:convert';

import 'package:flutter_test/flutter_test.dart';
import 'package:open_memex_app/src/memex_cli.dart';
import 'package:open_memex_app/src/vault_access/canvas_access.dart';
import 'package:open_memex_app/src/vault_access/local/local_vault_access.dart';

import '../../support/fake_memex_cli.dart';
import '../../support/fake_vault_db.dart';
import '../../support/vault_access_shapes.dart';

const _wi367Vault = '/vaults/My Vault';
const _wi367Canvas = '01M5DQAYZJET989N2YR8341XAN';
const _wi367Note = '01M5DQAYZ47QW55S90ZF0A56AH';
const _wi367VaultId = '01M5DK9Z8CWPQGFA893JX9VRZF';

LocalCanvasAccess _wi367Local(FakeMemexCli cli) =>
    LocalCanvasAccess(vaultPath: _wi367Vault, cli: cli);

Future<Object?> _wi367Outcome(Future<Object?> f) async {
  try {
    return await f;
  } catch (e) {
    return e;
  }
}

/// The three edits, each with fixed arguments.
List<(String, Future<Object?> Function(CanvasAccess c))> _wi367Edits() => [
  (
    'canvas rename',
    (c) => c.renameCanvas(
      canvasId: _wi367Canvas,
      title: 'Weekly review 2',
      expectedVersion: 3,
    ),
  ),
  (
    'canvas rm',
    (c) => c.deleteCanvas(canvasId: _wi367Canvas, expectedVersion: 3),
  ),
  (
    'canvas remove',
    (c) => c.removeFromCanvas(canvasId: _wi367Canvas, noteId: _wi367Note),
  ),
];

void main() {
  test('local renameCanvas runs canvas rename with the title and expected version and parses the CanvasInfo', () async {
    final cli = FakeMemexCli()
      ..on(
        'canvas rename',
        (_) => FakeMemexCli.ok(
          '${jsonEncode({'canvas_id': _wi367Canvas, 'title': 'Weekly review 2', 'updated_at': 1760001000009, 'vault_id': _wi367VaultId, 'version': 4})}\n',
        ),
      );
    final c = await _wi367Local(cli).renameCanvas(
      canvasId: _wi367Canvas,
      title: 'Weekly review 2',
      expectedVersion: 3,
    );
    expect(cli.calls, hasLength(1));
    expect(cli.calls.single.args, [
      'canvas',
      'rename',
      '--vault',
      _wi367Vault,
      '--canvas-id',
      _wi367Canvas,
      '--title',
      'Weekly review 2',
      '--expected-version',
      '3',
    ]);
    expect(vaultAccessShape(c), {
      'CanvasInfo': [_wi367Canvas, 'Weekly review 2', 4, 0, 1760001000009],
    });
  });

  test('local deleteCanvas runs canvas rm with the expected version', () async {
    final cli = FakeMemexCli()
      ..on(
        'canvas rm',
        (_) => FakeMemexCli.ok(
          '${jsonEncode({'canvas_id': _wi367Canvas, 'vault_id': _wi367VaultId})}\n',
        ),
      );
    await _wi367Local(cli)
        .deleteCanvas(canvasId: _wi367Canvas, expectedVersion: 7);
    expect(cli.calls, hasLength(1));
    expect(cli.calls.single.args, [
      'canvas',
      'rm',
      '--vault',
      _wi367Vault,
      '--canvas-id',
      _wi367Canvas,
      '--expected-version',
      '7',
    ]);
  });

  test('local removeFromCanvas runs canvas remove with the note id', () async {
    final cli = FakeMemexCli()
      ..on(
        'canvas remove',
        (_) => FakeMemexCli.ok(
          '${jsonEncode({'canvas_id': _wi367Canvas, 'note_id': _wi367Note, 'vault_id': _wi367VaultId})}\n',
        ),
      );
    await _wi367Local(cli)
        .removeFromCanvas(canvasId: _wi367Canvas, noteId: _wi367Note);
    expect(cli.calls, hasLength(1));
    expect(cli.calls.single.args, [
      'canvas',
      'remove',
      '--vault',
      _wi367Vault,
      '--canvas-id',
      _wi367Canvas,
      '--note-id',
      _wi367Note,
    ]);
  });

  test('local canvas edits through LocalVaultAccess run the same argv as the MemexCli wrappers', () async {
    FakeMemexCli sample() => FakeMemexCli()
      ..on(
        'canvas rename',
        (_) => FakeMemexCli.ok(
          '{"canvas_id":"$_wi367Canvas","title":"Weekly review 2",'
          '"updated_at":1760001000009,"vault_id":"$_wi367VaultId","version":4}',
        ),
      )
      ..on('canvas rm', (_) => FakeMemexCli.ok('{}'))
      ..on('canvas remove', (_) => FakeMemexCli.ok('{}'));
    final today = sample();
    await today.renameCanvas(
      vaultPath: _wi367Vault,
      canvasId: _wi367Canvas,
      title: 'Weekly review 2',
      expectedVersion: 3,
    );
    await today.deleteCanvas(
      vaultPath: _wi367Vault,
      canvasId: _wi367Canvas,
      expectedVersion: 3,
    );
    await today.removeFromCanvas(
      vaultPath: _wi367Vault,
      canvasId: _wi367Canvas,
      noteId: _wi367Note,
    );

    final local = sample();
    final db = FakeVaultDb.v5();
    addTearDown(db.close);
    final access = LocalVaultAccess(vaultPath: _wi367Vault, db: db, cli: local);
    expect(access.canWrite, isTrue);
    for (final (_, edit) in _wi367Edits()) {
      await edit(access.canvas);
    }
    expect(
      [for (final c in local.calls) c.args],
      [for (final c in today.calls) c.args],
    );
    expect([for (final c in local.calls) c.stdinBody], [null, null, null]);
  });

  test('local canvas edits surface the CLI failures with the canvas operation labels', () async {
    final conflict = FakeMemexCli.error(
      'version_conflict',
      'version conflict: expected 3, current 4',
      {'expected': 3, 'current': 4},
    );
    final cli = FakeMemexCli()
      ..on('canvas rename', (_) => conflict)
      ..on('canvas rm', (_) => conflict)
      ..on(
        'canvas remove',
        (_) => FakeMemexCli.error('invalid_id', 'invalid id: nope'),
      );
    for (final (operation, edit) in _wi367Edits()) {
      final e = await _wi367Outcome(edit(_wi367Local(cli)));
      expect(e, isA<MemexException>(), reason: operation);
      e as MemexException;
      expect(e.message, startsWith('$operation failed: '), reason: operation);
      if (operation == 'canvas remove') {
        expect(e.code, 'invalid_id');
        expect(e.kind, MemexErrorKind.other);
      } else {
        expect(e.code, 'version_conflict', reason: operation);
        expect(e.kind, MemexErrorKind.versionConflict, reason: operation);
        expect(e.fields, {'expected': 3, 'current': 4}, reason: operation);
      }
    }
    expect(
      [for (final c in cli.calls) c.subcommand],
      ['canvas rename', 'canvas rm', 'canvas remove'],
    );
  });

  test('with canWrite false the local canvas edits throw StateError and run nothing', () async {
    final db = FakeVaultDb.v5();
    addTearDown(db.close);
    final access = LocalVaultAccess(vaultPath: _wi367Vault, db: db);
    expect(access.canWrite, isFalse);
    for (final (operation, edit) in _wi367Edits()) {
      // Called directly: the error must arrive through the returned Future.
      await expectLater(
        edit(access.canvas),
        throwsA(
          isA<StateError>().having(
            (e) => e.message,
            'message',
            'The memex CLI is not available.',
          ),
        ),
        reason: operation,
      );
    }
    // The bare domain too.
    for (final (operation, edit) in _wi367Edits()) {
      await expectLater(
        edit(LocalCanvasAccess(vaultPath: _wi367Vault)),
        throwsStateError,
        reason: operation,
      );
    }
  });
}
