// WI #321 (A0, D19, D21): the hosted vault's backup routes. The types and
// provider are frozen; WI #322 (A1) filled `HostedBackupApi`'s bodies and the
// provider's wiring.
import 'dart:async';

import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../memex_cli.dart';
import '../../state/backup_models.dart';
import '../../state/vault_open_controller.dart';
import '../../state/vault_open_hosted.dart';
import '../../state/vault_state.dart';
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

/// [HostedBackupApi] through `HostedClient.vaultRequest` (A1 fills it).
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

  // WI #206: neutral until A3 (#210) fills them; "too old" is the safe
  // answer (the app falls back to the legacy routes, R46, P7).
  @override
  Future<DestinationsResult> destinations() async =>
      const DestinationsServerTooOld();

  @override
  Future<SaveDestinationsResult> saveDestinations(
    int revision,
    List<HostedDestinationEntry> entries,
  ) async => const DestinationsServerTooOld();

  @override
  Future<RunDestinationResult> runDestination(String id) async =>
      const DestinationsServerTooOld();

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
