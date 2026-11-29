// WI #321 (A0, D19, D21): the hosted vault's backup routes. The types and
// provider are frozen; WI #322 (A1) filled `HostedBackupApi`'s bodies and the
// provider's wiring.
import 'dart:async';

import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../memex_cli.dart';
import '../../state/backup_models.dart';
import '../../state/backup_schedule.dart';
import '../../state/vault_open_controller.dart';
import '../../state/vault_open_hosted.dart';
import '../../state/vault_state.dart';
import '../errors.dart';
import 'hosted_client.dart';
import 'hosted_vault_access.dart' show vaultNotFoundCode;

/// What the vault server answered for `GET` or `POST .../backup` (D21). An
/// unreachable server is not a result: it throws the real
/// `VaultUnreachableException`. `404 vault_not_found` is not a result either:
/// it reaches the caller as the `MemexException` the existing vault-gone
/// flow handles.
sealed class HostedBackupResult {
  const HostedBackupResult();
}

/// `GET` 200 or `POST` 202: the server's state.
final class HostedBackupOk extends HostedBackupResult {
  const HostedBackupOk(this.status);

  final BackupStatus status;

  @override
  bool operator ==(Object other) =>
      identical(this, other) ||
      other is HostedBackupOk && other.status == status;

  @override
  int get hashCode => Object.hash(HostedBackupOk, status);

  @override
  String toString() => 'HostedBackupOk($status)';
}

/// `404 not_found` (no route): the vault server predates backups.
final class HostedBackupServerTooOld extends HostedBackupResult {
  const HostedBackupServerTooOld();

  @override
  bool operator ==(Object other) => other is HostedBackupServerTooOld;

  @override
  int get hashCode => (HostedBackupServerTooOld).hashCode;

  @override
  String toString() => 'HostedBackupServerTooOld()';
}

/// `POST` 409 `backup_in_progress`: the vault is backing up already.
final class HostedBackupAlreadyRunning extends HostedBackupResult {
  const HostedBackupAlreadyRunning();

  @override
  bool operator ==(Object other) => other is HostedBackupAlreadyRunning;

  @override
  int get hashCode => (HostedBackupAlreadyRunning).hashCode;

  @override
  String toString() => 'HostedBackupAlreadyRunning()';
}

/// `POST` 409 `backups_not_configured`: the server has no `--backup-dir`.
final class HostedBackupNotConfigured extends HostedBackupResult {
  const HostedBackupNotConfigured();

  @override
  bool operator ==(Object other) => other is HostedBackupNotConfigured;

  @override
  int get hashCode => (HostedBackupNotConfigured).hashCode;

  @override
  String toString() => 'HostedBackupNotConfigured()';
}

// ---------------------------------------------------------------------------
// WI #206 (A0, Spec #197 R51-R54, D13): the destinations routes' results. A3
// (#210) fills `ClientHostedBackupApi`'s bodies. The transport results
// (too old, vault gone, unreachable, unauthorized, error) answer all three
// calls; an unreachable server is a result here, never thrown.
// ---------------------------------------------------------------------------

/// What `GET …/backup/destinations` answered.
sealed class DestinationsResult {
  const DestinationsResult();
}

/// What `PUT …/backup/destinations` answered.
sealed class SaveDestinationsResult {
  const SaveDestinationsResult();
}

/// What `POST …/backup/destinations/{id}/run` answered.
sealed class RunDestinationResult {
  const RunDestinationResult();
}

/// GET 200.
final class DestinationsOk extends DestinationsResult {
  const DestinationsOk(this.destinations);

  final HostedDestinations destinations;
}

/// PUT 200: the saved list (R53 returns the GET body).
final class DestinationsSaved extends SaveDestinationsResult {
  const DestinationsSaved(this.destinations);

  final HostedDestinations destinations;
}

/// PUT 409 `backup_settings_conflict` (P6): another computer saved first.
final class DestinationsConflict extends SaveDestinationsResult {
  const DestinationsConflict();
}

/// PUT 400 `invalid_argument` or 409 `backups_not_configured`.
final class DestinationsInvalid extends SaveDestinationsResult {
  const DestinationsInvalid(this.code, this.message);

  final String code;
  final String message;
}

/// Run 202: queued (R54 returns the GET body).
final class DestinationRunStarted extends RunDestinationResult {
  const DestinationRunStarted(this.destinations);

  final HostedDestinations destinations;
}

/// Run 409 `backup_in_progress`: already running or queued. Not an error for
/// the vault-wide "back up now" (R37).
final class DestinationRunAlreadyRunning extends RunDestinationResult {
  const DestinationRunAlreadyRunning();
}

/// Run 404 `backup_destination_not_found`.
final class DestinationRunNotFound extends RunDestinationResult {
  const DestinationRunNotFound();
}

/// Run 409 `backup_location_missing` (R16).
final class DestinationRunLocationMissing extends RunDestinationResult {
  const DestinationRunLocationMissing(this.message);

  final String message;
}

/// 404 `not_found` on the route: the server predates the destinations API
/// (R46, R70).
final class DestinationsServerTooOld
    implements
        DestinationsResult,
        SaveDestinationsResult,
        RunDestinationResult {
  const DestinationsServerTooOld();
}

/// 404 `vault_not_found` (R25, P4).
final class DestinationsVaultGone
    implements
        DestinationsResult,
        SaveDestinationsResult,
        RunDestinationResult {
  const DestinationsVaultGone();
}

/// No connection (R23: waiting, not a failure).
final class DestinationsUnreachable
    implements
        DestinationsResult,
        SaveDestinationsResult,
        RunDestinationResult {
  const DestinationsUnreachable();
}

/// 401.
final class DestinationsUnauthorized
    implements
        DestinationsResult,
        SaveDestinationsResult,
        RunDestinationResult {
  const DestinationsUnauthorized();
}

/// Any other refusal, or a body the app cannot read.
final class DestinationsError
    implements
        DestinationsResult,
        SaveDestinationsResult,
        RunDestinationResult {
  const DestinationsError(this.code, this.message);

  final String code;
  final String message;
}

/// The backup routes of one hosted vault. Fakes implement it
/// (`FakeHostedBackupApi`).
abstract class HostedBackupApi {
  /// `GET /backup`.
  Future<HostedBackupResult> status();

  /// `POST /backup`: starts a backup now; the server answers 202 without
  /// waiting.
  Future<HostedBackupResult> start();

  /// WI #206: `GET …/backup/destinations` (R51).
  Future<DestinationsResult> destinations();

  /// WI #206: `PUT …/backup/destinations` with [revision] and [entries]
  /// (R53).
  Future<SaveDestinationsResult> saveDestinations(
    int revision,
    List<HostedDestinationEntry> entries,
  );

  /// WI #206: `POST …/backup/destinations/{id}/run` (R54).
  Future<RunDestinationResult> runDestination(String id);
}

/// [HostedBackupApi] through `HostedClient.vaultRequest` (A1 filled the
/// legacy calls, A3 #210 the destinations calls).
class ClientHostedBackupApi implements HostedBackupApi {
  ClientHostedBackupApi({
    required this.client,
    required this.vaultName,
    this.onVaultGone,
  });

  final HostedClient client;

  /// Runs when a request fails with C1 `vault_not_found` (Req 53a, D21): the
  /// existing vault-gone flow. The error still reaches the caller.
  final void Function()? onVaultGone;

  /// The vault's name on the server.
  final String vaultName;

  @override
  Future<HostedBackupResult> status() => _send('GET', 'backup status');

  @override
  Future<HostedBackupResult> start() => _send('POST', 'backup start');

  @override
  Future<DestinationsResult> destinations() => _destinationsCall(
    'GET',
    _destinationsPath,
    operation: 'backup destinations',
    ok: DestinationsOk.new,
  );

  @override
  Future<SaveDestinationsResult> saveDestinations(
    int revision,
    List<HostedDestinationEntry> entries,
  ) => _destinationsCall(
    'PUT',
    _destinationsPath,
    operation: 'backup destinations save',
    body: {
      'revision': revision,
      'destinations': [for (final e in entries) _entryJson(e)],
    },
    ok: DestinationsSaved.new,
    refusal: (code, message) => switch (code) {
      'backup_settings_conflict' => const DestinationsConflict(),
      'invalid_argument' ||
      'backups_not_configured' => DestinationsInvalid(code, message),
      _ => null,
    },
  );

  @override
  Future<RunDestinationResult> runDestination(String id) => _destinationsCall(
    'POST',
    '$_destinationsPath/${Uri.encodeComponent(id)}/run',
    operation: 'backup destination run',
    ok: DestinationRunStarted.new,
    refusal: (code, message) => switch (code) {
      'backup_in_progress' => const DestinationRunAlreadyRunning(),
      'backup_destination_not_found' => const DestinationRunNotFound(),
      'backup_location_missing' => DestinationRunLocationMissing(message),
      _ => null,
    },
  );

  static const _destinationsPath = '/backup/destinations';

  /// One request to a destinations route, with no polling and no follow-up
  /// GET. Nothing is thrown: [refusal] maps the call's own C1 codes first;
  /// then `not_found` is too old, `vault_not_found` is vault gone (and runs
  /// [onVaultGone] once), `unauthorized` is unauthorized, an unreachable
  /// server (refused, no network, 10 s without an answer) is unreachable,
  /// and any other refusal or a body that is not R51's is a
  /// [DestinationsError]. A refusal's message is the server's own text,
  /// without the client's `'<operation> failed: '` label.
  ///
  /// [R] is one of the three sealed result types; the shared results
  /// implement all three, so the casts to [R] hold.
  Future<R> _destinationsCall<R extends Object>(
    String method,
    String path, {
    required String operation,
    Object? body,
    required R Function(HostedDestinations view) ok,
    R? Function(String code, String message)? refusal,
  }) async {
    final Map<String, Object?> json;
    try {
      json = await client.vaultRequest(
        method,
        vaultName,
        path,
        operation: operation,
        body: body,
      );
    } on VaultUnreachableException {
      return const DestinationsUnreachable() as R;
    } on MemexException catch (e) {
      final code = e.code;
      // The server's own text, as the fake and the desktop rows carry it:
      // without the client's `'<operation> failed: '` label.
      final prefix = '$operation failed: ';
      final message = e.message.startsWith(prefix)
          ? e.message.substring(prefix.length)
          : e.message;
      // No C1 code: an answer that is not JSON (or not an object).
      if (code == null) return DestinationsError('internal', message) as R;
      final own = refusal?.call(code, message);
      if (own != null) return own;
      if (code == vaultNotFoundCode) onVaultGone?.call();
      final Object shared = switch (code) {
        'not_found' => const DestinationsServerTooOld(),
        vaultNotFoundCode => const DestinationsVaultGone(),
        'unauthorized' => const DestinationsUnauthorized(),
        _ => DestinationsError(code, message),
      };
      return shared as R;
    }
    try {
      return ok(_destinationsFromJson(json));
    } on FormatException catch (e) {
      return DestinationsError('internal', '$operation failed: ${e.message}')
          as R;
    }
  }

  /// One request (no body, no polling). Only `404 not_found` (both methods)
  /// and, for `POST`, `409 backup_in_progress` / `backups_not_configured` are
  /// results; every other refusal, `vault_not_found` included, is the
  /// client's own [MemexException], and an unreachable server throws
  /// `VaultUnreachableException`.
  Future<HostedBackupResult> _send(String method, String operation) async {
    final Map<String, Object?> body;
    try {
      body = await client.vaultRequest(
        method,
        vaultName,
        '/backup',
        operation: operation,
      );
    } on MemexException catch (e) {
      if (e.code == vaultNotFoundCode) onVaultGone?.call();
      if (e.code == 'not_found') return const HostedBackupServerTooOld();
      if (method == 'POST') {
        if (e.code == 'backup_in_progress') {
          return const HostedBackupAlreadyRunning();
        }
        if (e.code == 'backups_not_configured') {
          return const HostedBackupNotConfigured();
        }
      }
      rethrow;
    }
    try {
      return HostedBackupOk(BackupStatus.fromHostedJson(body));
    } on FormatException catch (e) {
      throw MemexException('$operation failed: ${e.message}');
    }
  }
}

/// The open hosted vault's backup API; null unless the open vault is a hosted
/// vault whose session is for that same vault (as `vaultAccessProvider`). It
/// follows `currentVaultProvider` and `hostedSessionProvider`.
final hostedBackupApiProvider = Provider<HostedBackupApi?>((ref) {
  final vault = ref.watch(currentVaultProvider);
  if (vault is! HostedVaultRef) return null;
  final session = ref.watch(hostedSessionProvider);
  if (session == null || session.vault != vault) return null;
  var disposed = false;
  ref.onDispose(() => disposed = true);
  return ClientHostedBackupApi(
    client: session.client,
    vaultName: vault.vaultName,
    // As `vaultAccessProvider`: a `vault_not_found` on a backup request turns
    // the vault-gone flow on, unless this api's vault is no longer open.
    onVaultGone: () {
      if (disposed) return;
      unawaited(
        ref.read(vaultOpenControllerProvider).hostedVaultGoneWhileOpen(vault),
      );
    },
  );
});

// ---------------------------------------------------------------------------
// WI #210 (A3): the R51 body and the R53 entry. A missing or wrong-typed
// field throws [FormatException]; only `time_zone.name`, `next_run_at`,
// `retry_at` and the D17 status keys may be null.
// ---------------------------------------------------------------------------

/// A destination's D17 status keys, read by `BackupStatus.fromHostedJson`.
/// Not `keep`: there it is the server's `--backup-keep`, not the
/// destination's.
const _statusKeys = [
  'last_attempt_at',
  'last_success_at',
  'last_result',
  'last_error',
  'last_file',
  'last_file_created_at',
  'last_bytes',
  'in_progress',
];

/// One R53 entry: no `id` key for a new destination, never a `path` (R13).
Map<String, Object?> _entryJson(HostedDestinationEntry e) => {
  'id': ?e.id,
  'location': e.locationId,
  'schedule': e.schedule.toJson(),
  'only_when_changed': e.onlyWhenChanged,
  'keep': e.keep,
};

/// The R51 body (also the PUT 200 and run 202 bodies).
HostedDestinations _destinationsFromJson(Map<String, Object?> json) {
  final timeZone = _object(json, 'time_zone');
  return HostedDestinations(
    locations: [
      for (final l in _objects(json, 'locations'))
        HostedBackupLocation(id: _string(l, 'id'), path: _string(l, 'path')),
    ],
    defaultKeep: _int(json, 'default_keep'),
    timeZone: HostedTimeZone(
      name: _optional<String>(timeZone, 'name', 'a string'),
      utcOffsetMinutes: _int(timeZone, 'utc_offset_minutes'),
    ),
    saved: _bool(json, 'saved'),
    revision: _int(json, 'revision'),
    destinations: [
      for (final d in _objects(json, 'destinations')) _destinationFromJson(d),
    ],
  );
}

HostedServerDestination _destinationFromJson(Map<String, Object?> json) =>
    HostedServerDestination(
      id: _string(json, 'id'),
      locationId: _string(json, 'location'),
      path: _string(json, 'path'),
      schedule: BackupSchedule.fromJson(_object(json, 'schedule')),
      onlyWhenChanged: _bool(json, 'only_when_changed'),
      keep: _int(json, 'keep'),
      inProgress: _bool(json, 'in_progress'),
      status: BackupStatus.fromHostedJson({
        for (final key in _statusKeys) key: json[key],
      }),
      nextRunAt: _instant(json, 'next_run_at'),
      retryAt: _instant(json, 'retry_at'),
    );

/// [json]'s [key] as a [T], or null when it is null or missing; any other
/// type throws [FormatException] naming [what] it must be.
T? _optional<T extends Object>(
  Map<String, Object?> json,
  String key,
  String what,
) {
  final v = json[key];
  if (v == null) return null;
  if (v is T) return v;
  throw FormatException('"$key" must be $what, got ${v.runtimeType}');
}

T _required<T extends Object>(
  Map<String, Object?> json,
  String key,
  String what,
) =>
    _optional<T>(json, key, what) ??
    (throw FormatException('"$key" is missing'));

String _string(Map<String, Object?> json, String key) =>
    _required<String>(json, key, 'a string');

int _int(Map<String, Object?> json, String key) =>
    _required<int>(json, key, 'an integer');

bool _bool(Map<String, Object?> json, String key) =>
    _required<bool>(json, key, 'a boolean');

Map<String, Object?> _object(Map<String, Object?> json, String key) =>
    _required<Map<String, Object?>>(json, key, 'an object');

List<Map<String, Object?>> _objects(Map<String, Object?> json, String key) => [
  for (final item in _required<List<Object?>>(json, key, 'a list'))
    if (item is Map<String, Object?>)
      item
    else
      throw FormatException(
        '"$key" must hold objects, got ${item.runtimeType}',
      ),
];

/// DateTime holds +-8.64e15 ms; a wider value is malformed input.
const _maxInstantMs = 8640000000000000;

/// Unix ms as a UTC [DateTime], or null.
DateTime? _instant(Map<String, Object?> json, String key) {
  final ms = _optional<int>(json, key, 'an integer');
  if (ms == null) return null;
  // Not `ms.abs()`: it overflows for the int64 minimum.
  if (ms < -_maxInstantMs || ms > _maxInstantMs) {
    throw FormatException('"$key" is not a valid time: $ms');
  }
  return DateTime.fromMillisecondsSinceEpoch(ms, isUtc: true);
}
