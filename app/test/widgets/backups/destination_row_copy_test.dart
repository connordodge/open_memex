// WI #214 (U1b): the destination row's mono path line, as a pure function of
// its place and vault. Kept apart from destination_row_test.dart so that file
// compiles against the red-mode skeleton (this one needs the copy module).
import 'package:flutter_test/flutter_test.dart';
import 'package:open_memex_app/src/state/backup_models.dart';
import 'package:open_memex_app/src/state/vault_ref.dart';
import 'package:open_memex_app/src/widgets/backups/destination_row_copy.dart';

const _hosted = HostedVaultRef('srv-1', 'work');
const _local = LocalVaultRef('/vaults/My Vault');

ServerPlace _server(String path) => ServerPlace(
  serverName: 'nas',
  locationId: 'loc_0123456789abcdef',
  locationPath: path,
);

void main() {
  test('path lines read the last folders of a place', () {
    expect(
      destinationPathLine(
        const CloudPlace(provider: BackupProvider.oneDrive, path: '/Backups'),
        _local,
      ),
      'Backups',
      reason: 'a one-part path stays whole',
    );
    expect(
      destinationPathLine(
        const CloudPlace(provider: BackupProvider.oneDrive, path: '/a/b/c'),
        _local,
      ),
      'b/c',
    );
    expect(
      destinationPathLine(
        const CloudPlace(provider: BackupProvider.icloud, path: '/x/y/Z'),
        _local,
      ),
      'iCloud Drive/Z',
    );
    expect(
      destinationPathLine(
        const FolderPlace('/Volumes/usb-disk/backups'),
        _local,
      ),
      '/Volumes/usb-disk/backups',
    );
    expect(
      destinationPathLine(_server('/mnt/archive'), _hosted),
      '/mnt/archive/work',
    );
    expect(
      destinationPathLine(_server('/mnt/archive/'), _hosted),
      '/mnt/archive/work',
    );
    expect(
      destinationPathLine(_server('/mnt/archive'), _local),
      '/mnt/archive/My Vault',
      reason: 'a local vault names its folder',
    );
  });
}
