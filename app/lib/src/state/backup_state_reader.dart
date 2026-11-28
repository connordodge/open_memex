// WI #321 (A0, D19): reads `<vault>/backup-state.json` (req 10a). The
// interface and provider are frozen; WI #322 (A1) filled `FileBackupStateReader`.
import 'dart:convert';
import 'dart:io';

import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:path/path.dart' as p;

import 'backup_models.dart';
import 'vault_ref.dart';

/// Reads a local vault's backup history directly from its state file (the app
/// reads vault files, and writes only through `memex`).
abstract class BackupStateReader {
  /// The entry for [destination] in `<vaultPath>/backup-state.json`, found by
  /// exact string match on the resolved destination path. Null when the file
  /// is missing, unreadable or malformed (`format` other than 1), or has no
  /// entry for [destination]. Never throws.
  Future<BackupStatus?> read({
    required String vaultPath,
    required String destination,
  });

  /// WI #206 (A0, TD3): the entry for [destination] in the state file at
  /// [stateFile] (a hosted vault's `--state-file`, see
  /// [hostedBackupStateFile]), by the same rules as [read]: null when the
  /// file is missing, unreadable or malformed, or has no entry for
  /// [destination]. Never throws.
  Future<BackupStatus?> readFile({
    required String stateFile,
    required String destination,
  });
}

/// WI #206 (A0, TD3, D13): where the app keeps a hosted vault's desktop
/// backup history:
/// `<appSupport>/backups/<serverId>/<Uri.encodeComponent(vaultName)>.backup-state.json`.
/// The vault name is percent-encoded, so a `/` or a space never makes a path
/// component of its own.
String hostedBackupStateFile(String appSupport, HostedVaultRef ref) => p.join(
  appSupport,
  'backups',
  ref.serverId,
  '${Uri.encodeComponent(ref.vaultName)}.backup-state.json',
);

/// The real reader over the file system.
class FileBackupStateReader implements BackupStateReader {
  const FileBackupStateReader();

  @override
  Future<BackupStatus?> read({
    required String vaultPath,
    required String destination,
  }) => readFile(
    stateFile: p.join(vaultPath, _stateFileName),
    destination: destination,
  );

  @override
  Future<BackupStatus?> readFile({
    required String stateFile,
    required String destination,
  }) async {
    try {
      final text = utf8.decode(await File(stateFile).readAsBytes());
      final json = jsonDecode(text);
      if (json is! Map<String, Object?>) return null;
      final format = json['format'];
      if (format is! int || format != 1) return null;
      final destinations = json['destinations'];
      if (destinations is! Map<String, Object?>) return null;
      final entry = destinations[destination];
      if (entry is! Map<String, Object?>) return null;
      return BackupStatus.fromStateJson(entry);
    } on Object {
      // Missing, unreadable, a folder, not UTF-8, malformed, a wrong-typed
      // entry: all read as no history. The reader never throws (req 10a).
      return null;
    }
  }
}

/// The state file's name inside a vault folder.
const _stateFileName = 'backup-state.json';

final backupStateReaderProvider = Provider<BackupStateReader>(
  (ref) => const FileBackupStateReader(),
);
