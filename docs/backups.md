# Backups

A **backup** is one finished `.memex.zip` file that holds a copy of a vault. Open Memex writes it into a **backup destination**, a folder you choose. A vault can have several backup destinations, each with its own backup schedule. If the vault is lost, damaged or upgraded to a schema you cannot undo, you **restore** the backup into a new vault folder.

This page covers:

1. what a backup holds, and what it leaves out;
2. choosing backup destinations in the app: iCloud Drive, Google Drive, OneDrive or any folder, and the backup locations of a vault server;
3. backup schedules: when each destination runs, when it retries, and what waiting means;
4. desktop destinations of hosted vaults, which the app downloads from the vault server;
5. running `memex backup` yourself, on a schedule, for a local vault or (with `--remote`) a hosted one;
6. backing up every vault on a vault server, on a NAS, in Docker or on an always-on Mac, and copying those backups on to the cloud;
7. the server API the app uses;
8. restoring from a backup;
9. the error codes.

The commands on this page are the same ones the app and the vault server run for you, so what you read here matches what you see in the app.

## What a backup holds

A backup is a single file named `<label>-<YYYYMMDDTHHMMSSZ>-<vault_id>.memex.zip`, for example `Notes-20261109T140300Z-01J8Z6K3Q4W9X2V5B7N1M0C8DA.memex.zip`. The label is the vault folder's name, with every character other than letters, digits, `_` and `-` replaced by `-`. The timestamp is in UTC, and the vault id is the vault's own id, which is the same in every backup of that vault.

- It holds `memex.db`, taken as a consistent copy while the vault is in use (so your notes, block ids, review state, Smart Folders, canvases, tags and feedback are all in it), `manifest.json`, everything under `objects/` (attachments), and a small `backup.json` that says when and from what the backup was made.
- A backup leaves out the vault's `.memex/` folder, which holds the app's UI state and logs. Neither is needed to get your notes back.
- A backup also leaves out `backup-state.json`, `backup-settings.json` and `backup.lock`, the files in the vault folder that record the backup history, a vault server's saved server destinations, and stop two backups of one vault running at once. They describe the backups, so they are never part of one.

Making a backup never writes to your vault, never runs a migration and never waits for you to close the app: you can keep typing while it runs. The file is written under a hidden name (`.<name>.partial`) and renamed only when it is complete, so a folder never holds a half-written backup under a real name.

## Choose where backups go

The app shows its button labels in lower case (for example "back up now"); this page writes them with a capital letter. In the app, press the **backups** row in the sidebar (under the vault pills) to open the Backups sheet. There is no separate switch to turn on backups: a vault is backed up as soon as it has a backup destination, and a vault with none shows "backups are off".

A vault's destinations are two groups of rows, and each group has **Add destination…**:

- **On this computer** holds the **desktop destinations**: folders the app writes to on this computer. Every vault has them, local or hosted, and they belong to this computer: another computer connected to the same hosted vault has its own list.
- **On `<server>`** (hosted vaults only) holds the **server destinations**: folders the vault server writes to on its own disks, in one of its backup locations (see [Back up a vault server](#back-up-a-vault-server)). They run even while this computer is off.

**Add destination…** opens a page in the sheet. First pick where the backups go: a backup location of the vault server, a cloud folder (iCloud Drive, Google Drive or OneDrive), or **Choose folder…** for any folder:

| Choice | Notes |
|---|---|
| A backup location of the vault server | Hosted vaults only. The sheet lists the server's backup locations by path, for example `/backups`. The server writes into `<location>/<vault folder name>/`, and creates that folder but never the location itself. |
| iCloud Drive | A cloud folder. Open Memex creates an `Open Memex Backups` folder in iCloud Drive and writes each backup there. |
| Google Drive | A cloud folder, the same, inside the Google Drive folder (My Drive) of the account you pick. |
| OneDrive | A cloud folder, the same, inside the OneDrive folder of the account you pick. |
| **Choose folder…** | Any folder: a NAS share, an external disk or a plain folder on this Mac. |

Then choose the backup schedule (see [Backup schedules](#backup-schedules)), whether to back up only when changed, and how many backups to keep (1 to 365), and press **Add**. A place the vault already uses is shown greyed out with "already a backup destination of this vault". A vault has at most 8 server destinations and 8 desktop destinations.

- **Edit** changes only the schedule, only when changed and keep. The folder is fixed: to move a destination, remove it and add a new one.
- **Remove** deletes no backup file. The files stay where they are.
- **Back up now** in a row backs up that destination only. **Back up now** in the card at the top backs up every destination of the vault, and it always writes a file.

**The provider's app uploads it.** Open Memex only writes the file into the folder. It does not talk to iCloud, Google or Microsoft, and it cannot see when an upload finishes. The provider's own app does the upload, so that app must be installed and signed in on this Mac. If the sheet finds no provider folder, install the provider's app, sign in, and reopen the sheet.

With **Optimize Mac Storage** turned on in iCloud settings, macOS may keep only a placeholder for an older backup on this Mac. The backup is still in iCloud. Open it in Finder to download it before you restore from it.

Each row shows its schedule in words, its keep, its last success, the last error when its last attempt failed, and its next run. The sidebar row and the vault picker warn when a destination's last attempt failed ("google drive backup failed", or "2 of 3 backups failed"), open vault or not; a destination that is only waiting never warns (see [Backup schedules](#backup-schedules)).

Two computers that back up one hosted vault into the same cloud folder, and a vault and its restored copy, share that folder's keep, and each writer cleans up only its own old `.partial` files (see [Shared folders](#shared-folders)).

### The macOS Files and Folders prompt

The first time Open Memex writes into a folder in iCloud Drive, Documents, Desktop or on an external disk, macOS may ask whether Open Memex can use files and folders there. Choose Allow.

If you refused, or the prompt never showed, the backup fails and the sheet says it cannot write to the folder. To allow it afterwards, open System Settings, go to Privacy & Security, then Files and Folders, find Open Memex in the list and turn on the folder it was refused. Then press **Back up now** in the sheet. Choosing another folder also works.

### Never put a live vault in a provider folder

A backup destination in iCloud Drive, Google Drive or OneDrive is safe because it only receives finished files. Never put a live vault, the vault folder you open and edit, in any of those folders, and never point a provider's app at it. These apps copy files one at a time, at different moments, so they can upload `memex.db` and its side files from different instants, or overwrite the vault from another machine while it is open. The result is a damaged vault. Keep every live vault on a disk that belongs to your Mac (or on a vault server), and let the provider's app see only the backups.

## Backup schedules

Every backup destination has its own **backup schedule**, a keep count, and an **only when changed** switch. A backup schedule is off, every N hours, daily at a time, or weekly on a day at a time:

- **off**: the destination backs up only when you press **Back up now**, and it never retries.
- **every N hours**, where N is one of 1, 2, 3, 4, 6, 8, 12 or 24.
- **daily at HH:MM**.
- **weekly on a day at HH:MM**, with the day from Monday to Sunday.

A new destination in the app starts as daily at 03:00, only when changed. A new destination has no backup yet, so its first automatic backup runs at the next check.

- **Only when changed** is on unless you turn it off. When the vault has not changed since that destination's last backup, an automatic run writes nothing and records "unchanged", which counts as a success for the schedule. Retries included.
- **Back up now** always writes a file, changed or not.
- A vault whose server destinations were never saved from the app has one default server destination: the first `--backup-dir` of the vault server, every 24 hours (once a day), only when the vault has changed, keeping `--backup-keep` backups. This is what a vault server did before schedules, and it applies to vaults copied into the vault root later too.

### Times and time zones

A daily or weekly time is a wall-clock time in the time zone of whatever makes the backup.

- A server destination's times are in the vault server's time zone, which is its `TZ`. In the sheet, a server destination reads in the server's time zone when it differs from yours, for example "daily at 03:00 nas time (UTC)". Set `TZ` on the vault server (see [`hosted-vault.md`](hosted-vault.md#time-zone)).
- A desktop destination's times are in this computer's time zone.
- A time that does not exist on a day (clocks go forward) runs at the first valid minute after it. A time that happens twice (clocks go back) runs once, at its first occurrence.
- The sheet shows last and next run times in this computer's time zone.

### When a backup is due

Each destination is checked every minute, by the vault server for a server destination and by the app for a desktop destination.

- With every N hours, a backup is due when there is no success yet, or the last success is N hours old.
- With daily and weekly, the slot is the most recent scheduled time that has passed. A backup is due when there is no success at or after that slot.
- A backup missed while the app was closed, the Mac asleep or the server down runs once when it next can, not once for every missed slot.

### When a backup fails

A failed attempt is retried an hour after the attempt, and again every hour until one succeeds. A failure is pending while the last result is a failure that no later success has cleared. The retry is due:

- with every N hours, an hour after the last attempt;
- with daily and weekly, at the earlier of an hour after the last attempt and the first slot after it;
- with off, never: a schedule of off never retries.

This covers a failed Back up now too. If the clock was set back, so that a failed attempt now lies in the future, the retry runs at the next check. The sheet shows the error with "tries again at <time>".

### Waiting is not a failure

Waiting is not a failure. Nothing is recorded, the sidebar does not warn, and the destination runs once as soon as it can:

- A hosted vault's server does not answer (no connection within 10 seconds): its desktop destinations are waiting, and their rows say "waiting for <server> to answer · due since <time>". A server destination shows the server's last known status "as of" a time.
- A local vault's folder is missing (a disk is unplugged): the row says "vault folder not found".
- Another `memex backup` of the same vault holds the backup lock (a launchd job, say): that run is `backup_in_progress`, not a failure, and the destination runs at the next check.

### A server destination whose backup location is gone

A server destination remembers its backup location by path. If the vault server is restarted without that `--backup-dir`, the destination's backup location is no longer among the server's locations. The destination never runs, and its row shows `backup_location_missing` with the stored path. It is never shown as "failed at <time>", so the card does not call it a failed backup. Start the server again with that `--backup-dir` and the destination runs as before, or remove it.

## Desktop destinations of hosted vaults

A hosted vault can have desktop destinations: the app on this computer downloads a fresh backup from the vault server and writes it into the folder, a cloud folder or any folder. The vault server needs no backup location for this, and no server destination.

- Desktop destinations run only while the app runs. While it runs, the app backs up every vault that has desktop destinations on this computer, whether or not the vault is open. A hosted vault is backed up when its server answers.
- The app checks at launch, when a server starts answering again, and every minute (which also covers waking from sleep). It makes one desktop backup at a time across all vaults, and stops a run that has not ended after 45 minutes.
- Each backup is downloaded with [`memex backup --remote`](#back-up-a-hosted-vault-with-memex-backup---remote), written as `.partial`, checked to be a readable zip of the same vault, and then renamed. The destination's keep applies. With only when changed on, the app sends the fingerprint of the last backup and the vault server answers "unchanged" without a download.
- The vault server must answer. If it does not, the destination is waiting (see [Waiting is not a failure](#waiting-is-not-a-failure)). A server whose memex is too old to send backups is a recorded failure: "update memex on <server> to back up to this computer". A vault the server no longer has is a recorded failure, "<server> has no vault named <name> any more", retried hourly.
- Removing a vault server from the app drops its desktop destinations from this computer. It deletes no backup file. Deleting a vault through the app drops its desktop destinations in the same way.
- If a hosted vault is renamed on the server, its server destinations move to `<location>/<new name>/` with fresh history there, and the old folder stays where it is. Its desktop destinations must be added again, because the app knows the vault by its name.

### The download spool

The vault server builds a download into a spool file in `<root>/.memex/tmp/`, so the folder needs free disk of about one backup while a download is being built or sent. The folder is created with mode 0700 and each file in it is 0600. It must be a real folder on the vault root's volume, not a link to somewhere else: the server will not spool through a link. The file is deleted when the response ends or the client goes away, and anything left by a crash is deleted at the next start.

### Shared folders

Backups are counted per vault id inside a folder. Two computers that back up one hosted vault into the same cloud folder share that folder's keep: with a keep of 30, the 30 newest files of that vault id are kept across both. A writer's cleanup of leftovers deletes only that vault id's `.partial` files that are older than 24 hours, so it never deletes another writer's backup in progress.

## Back up from the command line

`memex backup` makes one backup of a local vault:

```bash
memex backup --vault ~/memex --dest "$HOME/Library/Mobile Documents/com~apple~CloudDocs/Open Memex Backups"

# keep the newest 60, and write nothing when the vault has not changed
memex backup --vault ~/memex --dest /Volumes/Disk/memex-backups --keep 60 --if-changed
```

- `--vault <path>` is the vault folder.
- `--dest <folder>` is the backup destination. It must already exist, and it cannot be the vault folder or inside it.
- `--keep <n>` is how many backups of this vault the destination keeps: 30 unless you say otherwise, from 1 to 365. After a new backup is written, the oldest backups of this vault beyond the newest `<n>` are deleted. Files of other vaults and any other file in the folder are never touched.
- `--if-changed` skips writing a backup when the vault is unchanged since the last backup to this destination.

It prints one line of JSON when it is done. A new backup:

```json
{"result":"created","vault_id":"01J8Z6K3Q4W9X2V5B7N1M0C8DA","file":"/Users/me/Backups/Notes-20261109T140300Z-01J8Z6K3Q4W9X2V5B7N1M0C8DA.memex.zip","bytes":4218870,"fingerprint":"9f2c0a41d7b6e8530c1a2b3d4e5f60718293a4b5c6d7e8f9011223344556677a","removed":[]}
```

- `"result"` is `"created"` when a file was written.
- `"vault_id"` is the vault's id.
- `"file"` is the full path of the backup file.
- `"bytes"` is its size.
- `"fingerprint"` identifies the vault's content at that moment. `--if-changed` compares it with the last backup's.
- `"removed"` lists the older backups that retention deleted (often an empty list).

With `--if-changed`, a vault that has not changed prints `"result":"unchanged"` and writes nothing:

```json
{"result":"unchanged","vault_id":"01J8Z6K3Q4W9X2V5B7N1M0C8DA","fingerprint":"9f2c0a41d7b6e8530c1a2b3d4e5f60718293a4b5c6d7e8f9011223344556677a","last_file":"/Users/me/Backups/Notes-20261109T140300Z-01J8Z6K3Q4W9X2V5B7N1M0C8DA.memex.zip"}
```

`"last_file"` is the file the last backup to this destination wrote, or `null` when there is none. A failure prints one line of JSON on stderr, with the error code (see [Error codes](#error-codes)), and exits with a non-zero status.

### Schedule it with launchd

While it runs, the app backs up every vault that has desktop destinations on this computer. For a Mac where the app is not always running, or for a vault you open with an agent only, schedule `memex backup` with launchd. Save this as `~/Library/LaunchAgents/com.openmemex.backup.plist`. launchd does not expand `~`, so write out your user name and use your own paths:

```xml
<?xml version="1.0" encoding="UTF-8"?>
<!DOCTYPE plist PUBLIC "-//Apple//DTD PLIST 1.0//EN" "http://www.apple.com/DTDs/PropertyList-1.0.dtd">
<plist version="1.0">
<dict>
  <key>Label</key>
  <string>com.openmemex.backup</string>
  <key>ProgramArguments</key>
  <array>
    <string>/Users/YOUR_USERNAME/.cargo/bin/memex</string>
    <string>backup</string>
    <string>--vault</string>
    <string>/Users/YOUR_USERNAME/memex</string>
    <string>--dest</string>
    <string>/Users/YOUR_USERNAME/Library/Mobile Documents/com~apple~CloudDocs/Open Memex Backups</string>
    <string>--if-changed</string>
  </array>
  <key>StartCalendarInterval</key>
  <dict>
    <key>Hour</key><integer>3</integer>
    <key>Minute</key><integer>0</integer>
  </dict>
</dict>
</plist>
```

Load it with:

```bash
launchctl bootstrap gui/$(id -u) ~/Library/LaunchAgents/com.openmemex.backup.plist
```

Stop it with `launchctl bootout gui/$(id -u)/com.openmemex.backup`. If the Mac is asleep at 03:00, launchd runs the job when it wakes. With `--if-changed`, a day with no edits writes nothing. If a scheduled run fails with an unavailable destination for a folder you can write to by hand, macOS may be refusing the program launchd starts: allow it under Privacy & Security, or use a destination folder outside iCloud Drive, Documents and Desktop.

### Back up a hosted vault with `memex backup --remote`

`memex backup --remote` makes one backup of a hosted vault, downloaded from its vault server, into a folder on this computer. It is what the app runs for a desktop destination of a hosted vault:

```bash
export MEMEX_ACCESS_TOKEN=paste-the-access-token-here
memex backup --remote http://192.168.1.20:7878/vaults/home --dest "$HOME/Backups/home" --keep 30 --if-changed --state-file "$HOME/Backups/home-state.json"
```

- `--remote <server-url>/vaults/<name>` takes the place of `--vault`. The URL must be exactly that shape: `http` or `https`, no credentials, no query.
- `--state-file <path>` is required with `--remote`, and the other way round. It is the file that records the backup history of this download, in the same format as a vault's `backup-state.json`, under an exclusive lock on `<state-file>.lock`. Use one state file for each hosted vault.
- `--dest`, `--keep` and `--if-changed` mean what they do for a local backup. With `--if-changed`, the command sends the fingerprint the state file records for `--dest`, and the vault server answers "unchanged" without a download when it still matches.
- The access token comes from the `MEMEX_ACCESS_TOKEN` environment variable, never from the command line or a URL. It is the access token, not the agent token: the download route refuses the agent token.
- The file is written as `.partial`, checked to be a readable zip of the same vault, renamed, and older backups beyond `--keep` are deleted, as for a local backup. The command prints the same JSON line as a local backup, `created` or `unchanged`.
- The timeouts are 10 seconds to connect, 30 minutes for the response headers (the server queues the build behind other backups), and 60 seconds with no body bytes.
- The exit status is 0 on success and 1 on a failure, which prints one line of JSON with the error code on stderr. An unknown flag exits 2 (a usage error): the app reads 2 as a memex that is too old to know `--remote`.

A failure carries one of these codes, besides the backup codes in [Error codes](#error-codes):

| Code | When |
|---|---|
| `server_unreachable` | The server did not answer: no connection within 10 seconds. Not recorded in the state file, so the app treats it as waiting. |
| `unauthorized` | The server answered 401: it refused the access token. Recorded. |
| `server_too_old` | The server answered 404 `not_found` on the download route: its memex is too old to send backups. Update memex on the server. Recorded. |
| `vault_not_found` | The server answered 404 `vault_not_found`: it has no vault with that name. Recorded. |
| `access_token_missing` | `MEMEX_ACCESS_TOKEN` is not set, or is empty. Not recorded. |
| `invalid_argument` | The `--remote` URL is not `<server-url>/vaults/<name>`, or the token is not a valid header value. Not recorded. |
| `backup_failed` | The server did not start sending within 30 minutes, the download stalled or dropped, or the zip failed its check. The message says which, and the `.partial` is deleted. Recorded. |

A failure that is recorded in the `--state-file` is what the retry schedule reads (see [When a backup fails](#when-a-backup-fails)). A held lock on `<state-file>.lock` is `backup_in_progress` and is not recorded: another run of the same state file is still going.

## Back up a vault server

A vault server (`memex serve --root`, see [`hosted-vault.md`](hosted-vault.md)) can back up every hosted vault it serves with two more options:

```bash
memex serve --root /srv/memex --listen 192.168.1.20:7878 --backup-dir /srv/memex/.backups --backup-keep 30
```

- `--backup-dir <dir>` gives the vault server a **backup location** and turns on backups. It needs `--root`, and it does not work with `--vault` or `--remote`. Every vault in the vault root gets its own folder in it, `<dir>/<vault folder name>/`, and the server creates that folder, but never `<dir>` itself: create `<dir>` first, or each backup fails with an unavailable destination.
- `--backup-dir` can be repeated, once for each backup location, for example one on each disk. Each value is a backup location, and the locations keep the order you give them. A vault whose server destinations were never saved from the app backs up to the first `--backup-dir`, so reordering the flags moves those vaults. A vault whose server destinations were saved names its backup locations by path, and is not moved.
- `--backup-keep <n>` is the default keep: how many backups of each vault a server destination keeps unless the app says otherwise. It is 30 unless you say otherwise, from 1 to 365, and it needs `--backup-dir`.
- A backup location can be outside the vault root, or inside it only as a top-level dot folder such as `<root>/.backups`. The vault server never serves a folder that starts with a dot, so the backups are not served as a vault. It refuses `<root>/.memex` and `<root>/.incoming`, and any other place inside the root, and exits before it starts listening.

With two disks, give each its own `--backup-dir`:

```bash
memex serve --root /volume1/memex --listen 0.0.0.0:7878 --backup-dir /volume1/memex/.backups --backup-dir /volume2/memex-backups
```

Without any `--backup-dir` a vault has no server destinations, and none can be added; desktop destinations still work. Add the flag, restart the vault server, and the Backups sheet lists the backup locations by path when you add a server destination.

A vault whose server destinations were never saved from the app has one default server destination: the first backup location, every 24 hours, only when the vault has changed. A vault with no edits is skipped. Once you save the vault's server destinations in the app, the vault server stores them in the vault folder (`backup-settings.json`) and follows only that list, even when it is empty. A copy of the vault from a backup starts on the default again. If the file cannot be read, the vault server does not fall back to the default: the Backups sheet shows the error, and the vault's server destinations do not run until you fix the file or remove it.

The vault server backs up every vault it serves, one at a time. It checks every served vault's server destinations when it starts and then every minute, and it runs those that are due (see [Backup schedules](#backup-schedules)). The check only reads each vault's settings and state files; a vault is fingerprinted only when one of its destinations is due. It does not need the app open, and it does not block reads or writes while it works. Scheduled runs, **Back up now** and downloads for desktop destinations all queue first in, first out, and a destination that is running or queued is not queued again. A vault copied into the root later is picked up at the next check, within a minute. Each vault's backups are in `<location>/<vault folder name>/`, named as in [What a backup holds](#what-a-backup-holds).

The app shows a hosted vault's backup status in the Backups sheet, and **Back up now** asks the vault server to make one at once. The routes it uses are in [Server API](#server-api).

### On a NAS, in Docker

With the Docker route from [`hosted-vault.md`](hosted-vault.md), `<root>` is the folder you mounted at `/vaults`, so `<root>/.backups` is `/vaults/.backups` inside the container and `/volume1/memex/.backups` on the NAS. The container runs as user `1000:1000`, which must own `.backups` (it already owns the folder it creates inside `<root>`). Create it, then add the two options to the `docker run` that starts the vault server:

```bash
sudo mkdir -p /volume1/memex/.backups
sudo chown 1000:1000 /volume1/memex/.backups

docker run -d --name memex-vault-server --restart unless-stopped \
  -e TZ=Europe/London \
  -p 7878:7878 \
  -v /volume1/memex:/vaults \
  ghcr.io/connordodge/memex:latest \
  memex serve --root /vaults --listen 0.0.0.0:7878 --backup-dir /vaults/.backups --backup-keep 30
```

To keep the backups on a different disk from the vaults, create a folder on that disk and give it to `1000:1000` the same way, mount it as a second volume (for example `-v /volume2/memex-backups:/backups`) and pass `--backup-dir /backups`. If that folder is not owned by `1000:1000`, the vault server still starts, but every backup fails and the Backups sheet shows the error. A backup destination on a different disk survives the loss of the first one.

```bash
sudo mkdir -p /volume2/memex-backups
sudo chown 1000:1000 /volume2/memex-backups
```

To back up into both disks, keep `.backups` on the first and mount the second folder too: pass `--backup-dir` twice and add a `-v` mount for each folder. The container needs both mounts, because a `--backup-dir` that is not on a mounted volume lives inside the container and is lost when the container is removed. The first `--backup-dir` is the default for vaults whose backups you never set up in the app:

```bash
docker run -d --name memex-vault-server --restart unless-stopped \
  -e TZ=Europe/London \
  -p 7878:7878 \
  -v /volume1/memex:/vaults \
  -v /volume2/memex-backups:/backups \
  ghcr.io/connordodge/memex:latest \
  memex serve --root /vaults --listen 0.0.0.0:7878 --backup-dir /vaults/.backups --backup-dir /backups --backup-keep 30
```

With Docker Compose, the same two volumes and two `--backup-dir` values are in the commented lines of [`deploy/compose.yaml`](https://github.com/connordodge/open_memex/blob/main/deploy/compose.yaml). Then add the second backup location to a vault as a server destination in its Backups sheet, or leave the vault on the default.

On an always-on Mac, add `--backup-dir` and its folder to the vault server's `ProgramArguments`.

### Copy the backups on to the cloud

A vault server writes to its own disk. To get a copy off that disk, point a NAS tool at the backup directory (and only at it, never at a live vault):

- Synology: Synology Hyper Backup can copy the backup directory to another disk, another NAS or a cloud provider. Synology Cloud Sync, the package that mirrors a folder to a cloud provider, also works for this folder.
- QNAP: QNAP HBS 3 can do the same: copy the backup directory to another disk, another NAS or a cloud provider.
- Other tools (rclone, a provider's own app on a Mac that mounts the folder) work the same way: they only need to copy finished `.memex.zip` files. Skip names that start with a dot and end in `.partial`; those are backups still being written.

The cloud copy is made by that tool, not by Open Memex. Check its schedule and its own errors in its own screens.

## Server API

These are the routes the app uses on a hosted vault, in `/vaults/<name>/api/v1/`. Every route takes the access token in `Authorization: Bearer`. The agent token is refused on every one of them with 403 `agent_token_not_allowed` (see [`hosted-vault.md`](hosted-vault.md#the-agent-token)). Times are unix milliseconds or null.

### Server destinations

- `GET /vaults/<name>/api/v1/backup/destinations` answers 200 with the vault's backup locations and server destinations.
- `PUT /vaults/<name>/api/v1/backup/destinations` replaces the vault's list of server destinations and answers 200 with the same body as the GET. It never takes a server path: a destination names its backup location by `id`.
- `POST /vaults/<name>/api/v1/backup/destinations/<id>/run` queues that destination's backup, which always writes a file, and answers 202 with the same body as the GET. `<id>` is `default` for the default destination.

The GET body (shortened to one destination):

```json
{
  "locations": [{"id": "loc_5d0c8e3f1a7b2946", "path": "/vaults/.backups"}],
  "default_keep": 30,
  "time_zone": {"name": "America/Denver", "utc_offset_minutes": -420},
  "saved": true,
  "revision": 3,
  "destinations": [
    {
      "id": "default",
      "location": "loc_5d0c8e3f1a7b2946",
      "path": "/vaults/.backups/seed",
      "schedule": {"kind": "daily", "at": "03:00"},
      "only_when_changed": true,
      "keep": 30,
      "in_progress": false,
      "last_attempt_at": 1794218400000,
      "last_success_at": 1794218400000,
      "last_result": "created",
      "last_error": null,
      "last_file": "seed-20261109T100000Z-01M5DK9Z8CWPQGFA893JX9VRZF.memex.zip",
      "last_file_created_at": 1794218400000,
      "last_bytes": 52480,
      "next_run_at": 1794304800000,
      "retry_at": null
    }
  ]
}
```

- `locations` lists the vault server's backup locations, in the order of its `--backup-dir` flags, each with an `id` and a `path`. `default_keep` is its `--backup-keep`. `time_zone` has the server's time zone `name` (its `TZ`, or null) and its `utc_offset_minutes`.
- `saved` is false while the default destination applies. `revision` is 0 while nothing is saved, and goes up by 1 on each successful PUT.
- Each destination has `id`, `location` (a location `id`), `path` (the folder it writes to), `schedule`, `only_when_changed` and `keep`, and its status: `in_progress`, `last_attempt_at`, `last_success_at`, `last_result`, `last_error`, `last_file`, `last_file_created_at` and `last_bytes`. `last_result` is `created`, `unchanged` or an error code. `next_run_at` and `retry_at` are null for `off`, while a run is in progress, and when the backup location is missing.
- `schedule` is one of `{"kind": "off"}`, `{"kind": "every_hours", "hours": N}`, `{"kind": "daily", "at": "HH:MM"}` and `{"kind": "weekly", "day": "mon", "at": "HH:MM"}`, with `day` from `mon` to `sun`. The `kind` values are `off`, `every_hours`, `daily` and `weekly`.

The PUT body is `{"revision": N, "destinations": [...]}`, each entry with `id` (only for a destination that already exists, or `default`), `location`, `schedule`, `only_when_changed` and `keep`. An entry without an `id` is new, and the server gives it one. The revision check and the write happen together, under one lock for the vault. A vault has at most 8 server destinations.

- 409 `backup_settings_conflict`: the `revision` is stale, because another computer saved first. Read the destinations again and save once more.
- 400 `invalid_argument`: an unknown `id` or `location`, a bad `schedule` or `keep`, the same location twice, or more than 8 destinations.
- 409 `backups_not_configured`: the vault server was started without `--backup-dir` and the list is not empty.

The run route fails with:

- 404 `backup_destination_not_found`: the vault has no destination with that `id`.
- 409 `backup_in_progress`: that destination is already running or queued.
- 409 `backups_not_configured`: the vault server was started without `--backup-dir`.
- 409 `backup_location_missing`: the destination's backup location is no longer one of the server's `--backup-dir` values. The message names the stored path.
- 500 `internal`: the vault's `backup-settings.json` cannot be read or is invalid. The message names the file, and the vault's server destinations do not run until you fix it or remove it.

### Download

`GET /vaults/<name>/api/v1/backup/download` builds a backup and sends it, for a desktop destination of a hosted vault (see [Desktop destinations of hosted vaults](#desktop-destinations-of-hosted-vaults)). The optional query `if_changed_from=<fingerprint>` is the fingerprint of the last backup.

- 204: the vault is unchanged, because its fingerprint matches `if_changed_from`. There is no body, and the fingerprint comes back in `X-Memex-Backup-Fingerprint`.
- 200 `application/zip`: the backup, with `Content-Length`, `Content-Disposition: attachment; filename="<backup file name>"`, `X-Memex-Vault-Id`, `X-Memex-Backup-Fingerprint` and `X-Memex-Backup-Created-At` (unix milliseconds).
- The build queues behind other backups on the one runner, and the server snapshots the vault once. It writes the zip to a spool file in `<root>/.memex/tmp/` (see [The download spool](#the-download-spool)) and starts sending from it.
- It never writes the vault's `backup-state.json`. While it builds, the vault counts as `in_progress`.

### Legacy routes

The legacy routes stay for v0.7.x apps. `GET /vaults/<name>/api/v1/backup` describes the vault's first server destination, and its answer has `enabled`, `keep`, `in_progress`, `last_attempt_at`, `last_success_at`, `last_result`, `last_error`, `last_file`, `last_file_created_at` and `last_bytes`; `enabled` is false when the vault has none. A failed automatic backup shows in `last_result` and `last_error`. A `POST` to the same path queues every server destination of the vault whose backup location is present, and answers 202. It answers 409 `backups_not_configured` when the vault server has no `--backup-dir` or the vault has no server destination, 409 `backup_in_progress` while any backup of the vault is running or queued, 409 `backup_location_missing` (naming the stored path, and queueing nothing) when every destination's backup location is missing, and 500 `internal` (naming the file) when the vault's `backup-settings.json` cannot be read or is invalid.

## Restore a backup

A restore makes a new vault folder from a backup file. It never changes a vault that already exists.

### With the command line

```bash
memex restore --from "$HOME/Backups/Notes-20261109T140300Z-01J8Z6K3Q4W9X2V5B7N1M0C8DA.memex.zip" --to ~/memex-restored
```

- `--from <file>` is the `.memex.zip` backup.
- `--to <folder>` is the new vault folder. It must not exist, or must be an empty folder; anything else is refused and nothing is changed. A restore into a folder on a network drive is refused too.

It prints one line of JSON: `"vault_id"` (the restored vault's id), `"path"` (the new vault folder) and `"created_at"` (when the backup was made, in milliseconds since 1970).

```json
{"vault_id":"01J8Z6K3Q4W9X2V5B7N1M0C8DA","path":"/Users/me/memex-restored","created_at":1794232980000}
```

A restore does not migrate the vault. A backup of an older vault restores as an older vault, and the first normal open upgrades it, as in the README's upgrade steps. A backup that holds a newer schema than your `memex` supports is refused, so update `memex` first.

### In the app

On the vault picker, choose **Restore from backup…**, pick the `.memex.zip` file, choose a name and a parent folder for the new vault, and press restore. The dialog shows the backup's size and when it was made. If a folder with that name already exists and is not empty, it asks for another name.

### Onto a vault server

A vault server serves a vault only once its folder is in the vault root. So restore anywhere you like (on the NAS over SSH, or on your Mac), then move the new folder onto the vault server the way [`hosted-vault.md`](hosted-vault.md#move-a-local-vault-onto-the-server) describes: copy it into `<root>/.incoming/`, then rename it into `<root>/<name>` on the machine that runs the vault server, with a name the vault server does not already use. The restored vault appears at once, with no restart.

### A restored copy and its original

A restored copy keeps the original's vault id, because a backup carries the vault id and a restore does not change it. Backups are counted per vault id, so if the restored copy and the original back up into the same folder, they share one keep-last-N: with a keep of 30, the 30 newest files of that vault id are kept across both, and older files from either are deleted. If you want the two counted apart, give the restored copy its own backup destination folder.

## Error codes

The failures specific to backups and restores carry one of these eleven codes. Other failures come out as the codes `memex` uses everywhere: `network_filesystem` (the vault, or a restore's `--to` folder, is on a network drive, which is refused) and `internal` (for example the vault folder or its `manifest.json` is missing, or the `--from` file does not exist). A script that switches on the codes should treat any code not listed here as a failure too. The command line prints them in one line of JSON on stderr and exits non-zero. A vault server's automatic backup records its code and message in the status the app reads, and answers a request with an HTTP status only in the cases marked here. The codes of `memex backup --remote` are in [its own table](#back-up-a-hosted-vault-with-memex-backup---remote).

| Code | HTTP status | What it means |
|---|---|---|
| `backup_destination_unavailable` | none | The backup destination is missing, is not a folder, cannot be written to, or macOS refused access to it. Create the folder or allow access, then try again. |
| `backup_destination_inside_vault` | none | The backup destination is the vault folder or a folder inside it, so a backup would contain the next one. Choose a folder outside the vault. |
| `backup_in_progress` | 409 | Another backup of this vault is already running. A vault server answers a second Back up now with this; wait for the first to end. |
| `backup_failed` | none | Reading the vault or writing the file failed part way, or the copy of the database did not pass its integrity check. No backup file is left and older backups are not touched. |
| `backup_invalid` | none | A restore was given a file that is not a backup memex can restore: it is not a zip, or it is missing or has damaged parts. |
| `backup_too_new` | none | A restore was given a backup of a newer schema than this memex supports. The error carries `schema_version` (the backup's schema) and `supported_schema_version` (the newest this memex supports). Update memex and try again. |
| `restore_target_not_empty` | none | The folder given to `--to` exists and is not empty. Choose a new folder or an empty one. |
| `backups_not_configured` | 409 | Only a vault server sends this: it was started without `--backup-dir`, so it was asked for a backup it cannot make. Restart it with `--backup-dir`. |
| `backup_settings_conflict` | 409 | Only a vault server sends this: the vault's server destinations changed on another computer after you read them, so the revision you saved against is out of date. Read them again, check them and save again. |
| `backup_destination_not_found` | 404 | Only a vault server sends this: the vault has no server destination with that id, so there is nothing to run. |
| `backup_location_missing` | 409 | Only a vault server sends this: the destination's backup location is not among the server's `--backup-dir` values any more, because the server was restarted without it. The destination never runs; its row shows the stored path. Start the server with that `--backup-dir` again, or remove the destination. |
