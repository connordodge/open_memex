// WI #256, ruling D20 (AC 19), the local vault switch: a first Today edit
// typed in one local vault and never sent when another local vault opens
// (the desktop picker and a vault switch call no flush) stays parked for
// its own vault. It never shows in, and never creates a daily note in, the
// vault open now; it is sent into its own vault once that vault is open
// again.
import 'dart:io';

import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:open_memex_app/src/state/clock.dart';
import 'package:open_memex_app/src/state/editor_controller.dart';
import 'package:open_memex_app/src/state/tabs_state.dart';
import 'package:open_memex_app/src/state/today_state.dart'
    show virtualTodayNote;
import 'package:open_memex_app/src/state/vault_access_state.dart';
import 'package:open_memex_app/src/state/vault_state.dart';
import 'package:open_memex_app/src/vault_access/local/local_vault_access.dart';

import '../support/fake_clock.dart';
import '../support/fake_memex_cli.dart';
import '../support/fake_vault_db.dart';
import '../support/today_cli_fakes.dart';

const _date = '2026-10-20';
const _typed = 'typed in the first vault before the switch';

/// One local vault: its directory, db and CLI.
class _Wi256Local {
  _Wi256Local(this.dir) : db = FakeVaultDb.v5(), cli = FakeMemexCli() {
    cli
      ..onAddDailyCreates(db)
      ..onUpdateWrites(db);
  }

  final Directory dir;
  final FakeVaultDb db;
  final FakeMemexCli cli;

  LocalVaultRef get ref => LocalVaultRef(dir.path);

  /// The `memex add` calls this vault's CLI got.
  int get adds => cli.callsFor('add').length;
}

Future<(ProviderContainer, _Wi256Local, _Wi256Local)> _open() async {
  final a = _Wi256Local(await Directory.systemTemp.createTemp('wi256_a'));
  final b = _Wi256Local(await Directory.systemTemp.createTemp('wi256_b'));
  final clock = FakeClock(DateTime(2026, 10, 20, 9));
  final c = ProviderContainer(
    overrides: [
      currentVaultProvider.overrideWith((_) => a.ref),
      vaultDbProvider.overrideWithValue(null),
      memexCliProvider.overrideWithValue(null),
      clockProvider.overrideWithValue(clock),
      vaultAccessProvider.overrideWith((ref) {
        final path = ref.watch(currentVaultProvider).localPath;
        if (path == null) return null;
        final v = path == a.dir.path ? a : b;
        return LocalVaultAccess(vaultPath: path, db: v.db, cli: v.cli);
      }),
    ],
  );
  addTearDown(() async {
    final store = c.read(tabsProvider.notifier).store;
    c.dispose();
    await store.flush();
    a.db.close();
    b.db.close();
    for (final d in [a.dir, b.dir]) {
      if (d.existsSync()) d.deleteSync(recursive: true);
    }
  });
  c.read(vaultAccessProvider);
  c.listen(tabsProvider, (_, _) {});
  c.listen(editorControllerProvider, (_, _) {});
  await pumpEventQueue();
  return (c, a, b);
}

void main() {
  test('a first Today edit never sent when the second local vault opens shows nothing there and is sent into the first vault once it opens again', () async {
    final (c, a, b) = await _open();
    final editor = c.read(editorControllerProvider.notifier);
    editor.loadNote(virtualTodayNote(_date));
    editor.onContentChanged(_typed);

    // Another local vault opens with no flush; the editor then leaves the
    // first vault's Today for the second vault's.
    c.read(currentVaultProvider.notifier).state = b.ref;
    await pumpEventQueue();
    editor.loadNote(virtualTodayNote(_date));
    await pumpEventQueue(times: 50);

    expect(c.read(editorControllerProvider).contentMd, isEmpty);
    expect(c.read(editorControllerProvider).status, SaveStatus.idle);
    expect(b.adds, 0, reason: 'nothing was created in the second vault');
    expect(a.adds, 0, reason: 'the first vault is not open: nothing sent yet');

    // The first vault opens again: its parked first edit is sent into it.
    c.read(currentVaultProvider.notifier).state = a.ref;
    await pumpEventQueue(times: 50);

    expect(a.adds, 1, reason: 'the daily note is created in the first vault');
    expect(b.adds, 0);
    final rows = a.db.db.select('SELECT content_md FROM notes');
    expect(rows, hasLength(1));
    expect(rows.single['content_md'] as String, contains(_typed));
    expect(b.db.db.select('SELECT id FROM notes'), isEmpty);
  });

  test('a first Today edit never sent and parked for the first vault is not sent while a different local vault stays open', () async {
    final (c, a, b) = await _open();
    final editor = c.read(editorControllerProvider.notifier);
    editor.loadNote(virtualTodayNote(_date));
    editor.onContentChanged(_typed);
    c.read(currentVaultProvider.notifier).state = b.ref;
    await pumpEventQueue();
    editor.loadNote(virtualTodayNote(_date));

    // The second vault opens again and again: nothing of the first vault
    // goes into it.
    c.read(currentVaultProvider.notifier).state = a.ref;
    await pumpEventQueue(times: 50);
    c.read(currentVaultProvider.notifier).state = b.ref;
    await pumpEventQueue(times: 50);

    expect(b.adds, 0);
    expect(b.db.db.select('SELECT id FROM notes'), isEmpty);
    expect(c.read(editorControllerProvider).contentMd, isEmpty);
  });
}
