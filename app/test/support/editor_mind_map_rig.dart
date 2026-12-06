// WI #366 (B4, Spec #349 TD6): the local-vault editor rig for mind-map view
// state on the save path. The notes domain is the recording
// `EditorNotesAccess` (B3's `updateMindMaps`) over a FakeVaultDb and a
// FakeMemexCli whose `update` stores the body, the title and the
// `--mind-map-json` object in the note's frontmatter, as `memex update`
// does. Time is a FakeClock (D14). Invented note text only.
import 'dart:convert';
import 'dart:io';

import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:open_memex_app/src/db.dart';
import 'package:open_memex_app/src/state/clock.dart';
import 'package:open_memex_app/src/state/editor_controller.dart';
import 'package:open_memex_app/src/state/vault_access_state.dart';
import 'package:open_memex_app/src/state/vault_state.dart';

import 'editor_access_doubles.dart';
import 'fake_clock.dart';
import 'fake_memex_cli.dart';
import 'fake_vault_db.dart';

/// The mind map note "Trip plan" (version 3).
const wi366MapId = '01J9MAP00000000000000000366';

/// The text note "Packing list" (version 2), no `mind_map`.
const wi366TextId = '01J9TEXT0000000000000000366';

/// [wi366MapId]'s stored body: one line per first-level node.
const wi366MapBody = 'Getting there\nWhere to stay\nWhat to pack\n';

/// The clap refusal of an older local CLI (R55).
const wi366OldCliStderr =
    "error: unexpected argument '--mind-map-json' found\n\n"
    'Usage: memex update [OPTIONS] --note-id <NOTE_ID>\n';

/// [wi366MapId]'s stored `mind_map`, built at run time.
Map<String, Object?> wi366LoadedMap() => {'layout': 'right'};

/// A view state that folds first-level node [node], built at run time.
Map<String, Object?> wi366Fold(String node) => {
  'layout': 'right',
  'collapsed': [
    [node],
  ],
};

/// A vault with the mind map [wi366MapId] (`mind_map` [mindMap], or
/// [wi366LoadedMap] by default) and the text note [wi366TextId].
FakeVaultDb wi366Vault({Map<String, Object?>? mindMap}) => FakeVaultDb.v5()
  ..seedNote(
    id: wi366MapId,
    title: 'Trip plan',
    content: wi366MapBody,
    frontmatter: jsonEncode({
      'role': 'mind-map',
      'mind_map': mindMap ?? wi366LoadedMap(),
    }),
    version: 3,
  )
  ..seedNote(
    id: wi366TextId,
    title: 'Packing list',
    content: 'socks\nmap\n',
    version: 2,
  );

/// Another writer stores [id] at [version], changing the given parts (the
/// others stay). [mindMapJson] is the stored `mind_map` JSON text verbatim
/// (so a test can store keys in another order); [dropMindMap] removes it.
void wi366ForeignWrite(
  FakeVaultDb db,
  String id, {
  required int version,
  String? body,
  String? title,
  String? mindMapJson,
  bool dropMindMap = false,
}) {
  final row = db.db.select(
    'SELECT content_md, title, frontmatter FROM notes WHERE id = ?',
    [id],
  ).first;
  var frontmatter = row['frontmatter'] as String;
  if (mindMapJson != null || dropMindMap) {
    final fm = jsonDecode(frontmatter) as Map<String, Object?>;
    fm.remove('mind_map');
    frontmatter = jsonEncode(fm);
    if (mindMapJson != null) {
      // Keep the stored text of the object as given (its key order).
      frontmatter =
          '${frontmatter.substring(0, frontmatter.length - 1)}'
          '${fm.isEmpty ? '' : ','}"mind_map":$mindMapJson}';
    }
  }
  db.db.execute(
    'UPDATE notes SET content_md = ?, title = ?, frontmatter = ?, '
    'version = ? WHERE id = ?',
    [
      body ?? row['content_md'] as String,
      title ?? row['title'] as String,
      frontmatter,
      version,
      id,
    ],
  );
}

/// [id]'s stored `mind_map`, read straight from the database.
Map<String, Object?>? wi366StoredMindMap(FakeVaultDb db, String id) =>
    db.getNote(id)!.mindMap;

extension Wi366Cli on FakeMemexCli {
  /// `memex update`: checks `--expected-version` (C1 `version_conflict` on
  /// a mismatch), stores stdin as the body, `--title` as the title and
  /// `--mind-map-json` as the frontmatter's `mind_map`, bumps the version
  /// and prints the update JSON. With [oldCli] a call carrying
  /// `--mind-map-json` fails with an older CLI's clap refusal instead.
  /// [before] runs first on each call (another writer racing the update).
  void onWi366UpdateWrites(
    FakeVaultDb db, {
    bool Function()? oldCli,
    void Function()? Function()? before,
  }) {
    on('update', (call) {
      before?.call()?.call();
      if (call.hasFlag('mind-map-json') && (oldCli?.call() ?? false)) {
        return FakeMemexCli.failure(wi366OldCliStderr, exitCode: 2);
      }
      final id = call.flag('note-id')!;
      final expected = int.parse(call.flag('expected-version')!);
      final rows = db.db.select(
        'SELECT version, title, frontmatter FROM notes WHERE id = ?',
        [id],
      );
      if (rows.isEmpty) {
        return FakeMemexCli.error('not_found', 'note $id not found');
      }
      final current = (rows.first['version'] as num).toInt();
      if (current != expected) {
        return FakeMemexCli.error(
          'version_conflict',
          'version conflict: expected $expected, current $current',
          {'expected': expected, 'current': current},
        );
      }
      var frontmatter = rows.first['frontmatter'] as String;
      final mindMapJson = call.flag('mind-map-json');
      if (mindMapJson != null) {
        final fm = jsonDecode(frontmatter) as Map<String, Object?>;
        fm['mind_map'] = jsonDecode(mindMapJson);
        frontmatter = jsonEncode(fm);
      }
      final next = current + 1;
      db.db.execute(
        'UPDATE notes SET content_md = ?, title = ?, frontmatter = ?, '
        'version = ?, updated_at = ? WHERE id = ?',
        [
          call.stdinBody ?? '',
          call.flag('title') ?? rows.first['title'] as String,
          frontmatter,
          next,
          1759478400000,
          id,
        ],
      );
      return FakeMemexCli.ok(
        jsonEncode({
          'vault_id': '01HV0000000000000000000000',
          'note_id': id,
          'version': next,
          'updated_at': 1759478400000,
        }),
      );
    });
  }
}

/// The local-vault editor of [Wi366Editor.db].
class Wi366Editor {
  Wi366Editor(this.c, this.doubles, this.db, this.cli, this.clock);

  final ProviderContainer c;
  final EditorVaultDoubles doubles;
  final FakeVaultDb db;
  final FakeMemexCli cli;
  final FakeClock clock;

  /// The editor states notified since the rig was built (or [notified]
  /// was cleared).
  final List<EditorStateValue> notified = [];

  /// While true, the CLI refuses `--mind-map-json` (an older memex).
  bool oldCli = false;

  /// Run first by the next `update` calls, one each in order (null: none),
  /// as another writer storing the note just before this device's update
  /// arrives.
  final List<void Function()?> beforeUpdates = [];

  void Function()? _takeBefore() =>
      beforeUpdates.isEmpty ? null : beforeUpdates.removeAt(0);

  EditorController get ctrl => c.read(editorControllerProvider.notifier);
  EditorStateValue get state => c.read(editorControllerProvider);
  EditorNotesAccess get notes => doubles.notes;

  Note stored(String id) => db.getNote(id)!;

  /// The `update` calls the CLI received, in order.
  List<FakeCliCall> get updateCalls => cli.callsFor('update');

  /// Opens the stored note [id] (as hydration does).
  void open(String id) => ctrl.loadNote(stored(id));

  /// Fires the 500 ms save debounce and lets every write and read finish.
  Future<void> fireDebounce() async {
    clock.advance(saveDebounce);
    await pumpEventQueue();
  }
}

/// Builds a [Wi366Editor] over [db] ([wi366Vault] by default) on a local
/// vault; no note is open yet.
Future<Wi366Editor> wi366Editor([FakeVaultDb? db]) async {
  final vaultDb = db ?? wi366Vault();
  final dir = await Directory.systemTemp.createTemp('om366_editor');
  final cli = FakeMemexCli();
  final clock = FakeClock(DateTime(2026, 12, 5, 9));
  final doubles = EditorVaultDoubles(
    notesDb: vaultDb,
    dailyDb: vaultDb,
    cli: cli,
  );
  final c = ProviderContainer(
    overrides: [
      currentVaultProvider.overrideWith((_) => LocalVaultRef(dir.path)),
      vaultDbProvider.overrideWithValue(null),
      memexCliProvider.overrideWithValue(cli),
      clockProvider.overrideWithValue(clock),
      editorSingleVaultOverride(doubles),
    ],
  );
  addTearDown(() {
    c.dispose();
    vaultDb.close();
    if (dir.existsSync()) dir.deleteSync(recursive: true);
  });
  final e = Wi366Editor(c, doubles, vaultDb, cli, clock);
  cli.onWi366UpdateWrites(
    vaultDb,
    oldCli: () => e.oldCli,
    before: e._takeBefore,
  );
  c.read(vaultAccessProvider);
  c.listen<EditorStateValue>(
    editorControllerProvider,
    (_, next) => e.notified.add(next),
  );
  return e;
}
