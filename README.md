# Open Memex

Open-source, local-first, AI-native knowledge base. The user's notes live on their device. AI agents access them through a standard MCP server.

**Status: public preview.** Expect rough edges, and back up your vault.

Two ways to use it: a Flutter app for typing/editing notes, and an MCP server for AI agents (e.g. Claude Desktop) to read, search, and write the same vault. The app runs on macOS, iPhone and iPad: the desktop app on a Mac opens local and hosted vaults, and the Mobile app on iPhone and iPad opens hosted vaults only (see [`docs/hosted-vault.md`](docs/hosted-vault.md)).

## Install

1. Download the DMG from the [Releases page](https://github.com/connordodge/open_memex/releases) and drag Open Memex to Applications.
2. Requirements: Apple silicon Mac, macOS 14 or later.
3. First launch: choose "create local vault…" to make a vault, or "open local vault…" to pick one you already have.

**For agents and the terminal.** The app ships its own `memex` command, the Bundled memex, at `/Applications/Open Memex.app/Contents/MacOS/memex`. Point an MCP client's `command` at that path (see [`docs/claude-desktop-setup.md`](docs/claude-desktop-setup.md)). To run `memex` in a terminal, link it once:

```bash
sudo ln -s "/Applications/Open Memex.app/Contents/MacOS/memex" /usr/local/bin/memex
```

**Upgrading.** From the first Self-update Release on, the app offers each new Release itself. It checks once a day at launch and whenever you choose Open Memex → Check for Updates…, and an update installs when you choose relaunch. If you are on v0.4.0 or earlier, install the first Self-update Release by hand:

1. Read the Upgrade notes in the new Release, and back up your vault first (see [`docs/backups.md`](docs/backups.md)).
2. Quit the app and any MCP client, download the new DMG and replace the app in Applications.
3. Restart your MCP clients so they start the new Bundled memex.

An update installed by Self-update replaces the Bundled memex too. Connected agents keep the old memex until they restart, so restart your MCP clients after it as well.

To hear about new Releases, open the repo on GitHub and choose Watch → Custom → Releases.

**Privacy.** The app fetches the Appcast from GitHub Pages (`connordodge.github.io`) once a day at launch and when you choose Check for Updates…. It downloads a Release's DMG from GitHub only when you choose install. Neither request sends vault data. If you connect a hosted vault, the app also talks to that server. `memex --with-embeddings` downloads its embedding model once, the first time you use it.

Open Memex is released under the [MIT license](LICENSE). To contribute, see [CONTRIBUTING.md](CONTRIBUTING.md); to report a vulnerability, see [SECURITY.md](SECURITY.md).

## What works today

- `memex` CLI binary that doubles as an MCP server:
  - `memex init <path>` — create a vault
  - `memex add --vault <path> --title ... --tags ...` — append a note (body from stdin)
  - `memex update --vault <path> --note-id <id> --expected-version <v> [--no-rename-links]` — update a note (body from stdin); title changes auto-rewrite `[[OldTitle]]` in linkers transactionally
  - `memex get --vault <path> --note-id <id> [--include-links]` — print a note as JSON, optionally with links + backlinks
  - `memex ls --vault <path>` — list notes
  - `memex links --vault <path> --note-id <id> [--dir in|out|both] [--kind <k>]` — print the link tree
  - `memex add-link --vault <path> --from <id> --to <id> [--kind <k>] [--label <s>]` — insert a wikilink, idempotent
  - `memex serve --vault <path>` — run as an MCP server over stdio (for Claude Desktop, etc.)
  - `memex serve --root <dir> --listen <host:port>` — run the vault server: serve every vault in `<dir>` over HTTP to the app and agents on your trusted LAN or tailnet. `--listen` has no default. See [`docs/hosted-vault.md`](docs/hosted-vault.md) for the Docker image `ghcr.io/connordodge/memex` on a NAS or Unraid, and for Linux or an always-on Mac
  - `memex serve --remote <url>` — bridge stdio MCP to a hosted vault (`<server-url>/vaults/<name>/mcp`, token from `MEMEX_ACCESS_TOKEN`), for Claude Desktop and Raycast
  - `memex vault check --vault <path>` — exit 0 when the folder is safe for a vault (not on a network drive)
  - `memex backup --vault <path> --dest <folder> [--keep <n>] [--if-changed]` — back up a vault into a folder as one `.memex.zip` file and print the result as JSON; it never opens the vault for writing, so it is safe to run while the app is open. Backups also run from the app and the vault server; see [`docs/backups.md`](docs/backups.md)
  - `memex restore --from <file> --to <new-folder>` — make a new vault folder from a backup file (see [`docs/backups.md`](docs/backups.md))
  - `memex add --role daily|topic` — create a daily note or a topic note (`memex add --vault <path> --title 2026-09-05 --role daily`)
  - `memex append --vault <path> [--date YYYY-MM-DD] [TEXT]` — quick entry: append text to a daily note (today by default; text from the argument or stdin) and print the new block ids, the content version and the day's prior review state as JSON. The one CLI write meant for automation (Raycast, Alfred, Shortcuts, shell aliases).
  - `memex attach --vault <path> <file> [--name <name>]` — store a file (up to 100 MB) in the vault's `objects/` folder and print `{markdown, path, name, size, type}` as JSON; put the `markdown` line in a note to show it. No note changes
  - `memex prompt review` / `memex prompt capture` — print the agent prompt texts
  - `memex rm --vault <path> --note-id <id> --expected-version <v>` — delete a note (people only; there is no MCP delete tool)
  - `memex excerpt rm` — remove one excerpt from a topic note; `memex footer add --vault <path> --note-id <id> --topic-note-id <id>` — add a topic to a note's Note footer
  - `memex read-only set|clear --vault <path> --note-id <id>` — set or clear Agent read-only on one note (people only; see [Agent note edits](#agent-note-edits))
  - `memex revisions list --vault <path> --note-id <id>` — list a note's saved revisions; `memex revisions restore --vault <path> --revision-id <id>` — restore one (people only)
  - `memex tag add|rm --vault <path> --note-id <id> --tag <name>` — add or remove a tag in a note's footer; `memex tag ls --vault <path> [--note-id <id>]` — list every tag, or one note's tags and their origins; `memex ls --vault <path> --tag <name>` — list only the notes with that tag
  - `memex folder ls|new|update|rm|add|remove` — manage Smart Folders and their members; `memex settings get|set --key smart_folder_max_depth` — read or change a vault setting
  - `memex canvas …` — canvas operations (see [`docs/canvas.md`](docs/canvas.md))
- **Daily notes and agent review** (see [`docs/daily-review.md`](docs/daily-review.md), and [`docs/daily-acceptance.md`](docs/daily-acceptance.md) for the manual acceptance script):
  - The app opens on today's **daily note** with the cursor ready; nothing is written until you type. The sidebar switches between **Days** (a list by date, each row with a review dot: grey `Unreviewed`, green `Reviewed`, amber `Changed since review`) and **Topics** (the Smart Folder tree, with an Unsorted row).
  - Your agent (Claude Desktop, Claude Code, Raycast AI chat or any MCP client; the app never calls a model) **reviews** each day over MCP: it files blocks into **topic notes** as live **excerpts** (transclusions that show the day's current text), links related topics, groups them into **Smart Folders** and marks the day reviewed with a short change record, shown in each note's Activity tab. Daily notes show their **Note footer** as chips.
  - **Pinned** Smart Folders and memberships (everything you create or edit yourself) are respected by the agent, and `smart_folder_max_depth` (default 2) caps Smart Folder nesting for everyone; the app offers to raise it when you nest deeper.
  - A read-only **Graph view** of notes and wikilinks, opened from a Smart Folder, topic note or day.
  - **Capture**: type observations to a Claude Code session and each is appended verbatim to today's daily note and filed. Quick entry: `memex append` from any launcher; the next review files it.
- **Flutter macOS app** (`app/`) with vault picker, multi-vault recents, **tabbed workspace** (note + canvas tabs persist per-vault), note list, plain-markdown editor, debounced save, **wikilink autocomplete (`[[`) with create-on-the-fly**, **inline kind chip**, and a **real backlinks panel** grouped by kind
  - **Delete a vault**: on the vault picker, a local vault's delete button (the trash icon on its recent row) moves its folder to the Trash; Finder's Put Back restores it until you empty the Trash, and its backups are kept. A hosted vault can't be deleted from the app: remove its folder from the vault server's vault root (see [`docs/hosted-vault.md`](docs/hosted-vault.md)).
- **Canvas view**: user-curated boards where notes become draggable nodes and wikilinks render as labelled lines. Drag from the rail to place; drag from a node's edge handle to draw a typed link; click a line to edit kind/label; double-click a node to zoom into its editor. See [`docs/canvas.md`](docs/canvas.md).
- SQLite-backed vault (`memex.db`) with WAL, FTS5, and a `vec0` virtual table from `sqlite-vec`
- Markdown chunker + inline indexing on every note write
- Hybrid search: FTS5 (BM25) + optional vector (cosine) fused via Reciprocal Rank Fusion
- Local embeddings via `fastembed-rs` (`BGE-small-en-v1.5`, 384-dim) — opt-in with `--with-embeddings`
- **Wikilinks**: `[[Title]]`, `[[Title~kind]]`, `[[Title|alias]]`, `[[Title~kind|alias]]`. Two-tier kind vocabulary — four built-ins (`references`, `extends`, `contradicts`, `example-of`) get curated section headings + frontmatter shortcuts; user-defined kebab-case kinds are first-class for storage and `neighbors()` queries. See [`docs/wikilinks.md`](docs/wikilinks.md).
- 41 MCP tools:
  - search and links: `search`, `get_note` (with `include_backlinks`), `create_note` (with `role`), `edit_note`, `set_note_role` (makes a note without a role a topic note), `neighbors`, `add_link`, `update_link`
  - canvases (see [`docs/canvas.md`](docs/canvas.md)): `list_canvases`, `get_canvas`, `create_canvas`, `add_to_canvas`, `remove_from_canvas`, `move_node`, `delete_canvas`
  - review: `list_unreviewed_days`, `get_daily_note_changes`, `mark_day_reviewed`
  - Feedback and the Vault Guide: `get_vault_guide`, `update_vault_guide`, `list_open_feedback`, `resolve_feedback`, `record_feedback`, `get_day_filing`, `remove_excerpt_block`
  - capture and excerpts: `append_to_daily_note`, `add_excerpt`, `remove_excerpt`
  - Smart Folders and settings: `list_smart_folders`, `create_smart_folder`, `update_smart_folder`, `delete_smart_folder`, `add_to_smart_folder`, `remove_from_smart_folder`, `get_vault_settings`
  - tags and footer topics: `list_tags`, `tag_note`, `untag_note`, `add_footer_topic`
  - attachments: `add_attachment` (stores a file and returns the markdown for the agent to place with `create_note`, `edit_note` or `append_to_daily_note`; it refuses hidden files and files in the vault folder outside `objects/`), `get_attachment` (reads an image, a text file's text, or a file's details)
- `edit_note` is the only tool that edits the text you wrote in an existing note (see [Agent note edits](#agent-note-edits)); `update_vault_guide` rewrites the Vault Guide. `add_link`, `update_link`, `add_excerpt`, `remove_excerpt` and `remove_excerpt_block` write only link and transclusion text, and they also respect Agent read-only. `set_note_role` writes only the frontmatter `role`, and only on a note that has none. No tool renames or deletes a note. The only write into a daily note body is `append_to_daily_note`; `tag_note`, `untag_note` and `add_footer_topic` write Note footer text only, never the person's own text.
- 2 MCP prompts: `review_daily_notes` and `capture` (the same texts print with `memex prompt review` and `memex prompt capture`)

## Agent note edits

An agent can edit the text of an existing note with the `edit_note` tool, and you can undo any of its edits.

- `edit_note(note_id, bullets, edits | content_md, expected_version?)` has two forms.
- Form A, `edits`: a list of `old_text` and `new_text` pairs, where each `old_text` must match exactly once in the note body above the footer, and a match is case- and byte-exact.
- Form A is all-or-nothing: if any `old_text` matches zero times or more than once, nothing is changed.
- In Form A, `expected_version` is optional.
- Form B, `content_md`: it replaces the whole body above the footer.
- In Form B, `content_md` needs `expected_version`, which is required.
- `bullets` are 1 to 3 lines of at most 200 characters each, and they say what the edit did.
- The bullets are shown in the note's Activity tab.
- It changes the body only, never the title, the frontmatter or the footer.
- It keeps every transclusion (`![[…]]`) in the note; an edit that would drop or change one fails with `excerpt_rule`.
- Filing changes only through `add_excerpt`, `remove_excerpt` and `remove_excerpt_block`.
- It refuses daily notes (`marker_rule`), the Vault Guide (`guide_rule`) and notes that are Agent read-only (`read_only_rule`).
- On a note with a footer, an edit that leaves a code fence open above the footer fails with `edit_invalid`.
- Overlapping occurrences of an `old_text` count as separate matches, so `aa` in `aaa` is `edit_ambiguous`.
- Tags: an agent edit drops a body tag whose `#name` text it removed, except `inbox` and `agent-authored`. It never adds a tag; a `#name` it writes becomes a tag at your next save. See [`docs/tags.md`](docs/tags.md).

**Agent read-only** is a flag on one note that makes it read-only to agents.

- Agent read-only is a per-note flag that only you can set or clear.
- You set Agent read-only in the note's ⋯ menu (Read-only for agents) or with `memex read-only set --vault <path> --note-id <id>`, and `memex read-only clear` removes it.
- It does not apply to daily notes or the Vault Guide.
- Agents can still read, search and link to a note that has it.
- On a hosted vault, Agent read-only stops MCP agents but not a holder of the server token who also has shell access; see [`docs/hosted-vault.md`](docs/hosted-vault.md).

**Revisions and Restore**

- Each agent edit keeps the text it replaced as a revision.
- The newest 20 revisions per note are kept.
- Restore, in the note's Activity tab or with `memex revisions restore`, returns the note to that text and keeps the replaced text as a new revision.
- Your own saves make no revisions.
- `memex revisions list` shows a note's revisions with their ids.

## Upgrading to schema V5

Daily notes, topic notes, review state and Smart Folders need schema V5. The first time the new `memex` binary (the CLI, `memex serve` or the app's `memex` calls) opens a vault, it migrates that vault to V5 in place. Older `memex` binaries refuse to open a V5 vault, so there is no going back except from a backup. Before you upgrade:

1. Quit the app and any MCP client, then back up the vault with `memex backup --vault <path> --dest <folder>` (the folder must already exist). Run it before anything opens the vault with the new `memex`: it reads a consistent copy, whether or not the vault is open, and never migrates the vault, so the new binary can make this backup too. If the `memex` you have now is older and has no `memex backup`, do step 2 first, and do not start the app, an MCP client or `memex serve` until the backup is done. Keep the backup file: it is your way back (see [`docs/backups.md`](docs/backups.md) to restore it).
2. Install the new `memex` binary and the new app together. Either download the new DMG and install the new app, which includes memex (see [Install](#install)), or build from source (`cargo install --path crates/memex-mcp --locked --force`, then rebuild the app). The app drives a `memex` binary it finds by the lookup order under Build from source, and an old binary with a new app, or the reverse, will not work.
3. Restart your MCP clients afterwards: Claude Desktop keeps `memex serve` running from the old binary until you quit and reopen it. Do the same for Raycast and any other long-running MCP client.
4. Try the upgrade on a scratch vault first (`memex init` a new one, or run `docs/daily-acceptance.md`), not on your only copy.

## Upgrading to schema V6

Tags (where each tag came from, and the tags you removed) and feedback on reviews (Feedback and the Vault Guide) need schema V6. The first time the new `memex` binary opens a vault, it migrates that vault to V6 in place: it adds the new tables and columns and records the `#tags` already written in each note's body. It changes no note body. Older `memex` binaries refuse to open a V6 vault, so there is no going back except from a backup. Before you upgrade:

1. Quit the app, every MCP client (Claude Desktop, Raycast and any other) and any `memex serve` you started yourself, before the first V6 open. A `memex serve` left running from the old binary keeps writing to the vault without the V6 rules.
2. Back up the vault with `memex backup --vault <path> --dest <folder>` (the folder must already exist) before anything opens the vault with the new `memex`. It reads a consistent copy and never migrates the vault, so the new binary can make this backup too. If the `memex` you have now is older and has no `memex backup`, do step 3 first (install the new `memex`), run `memex backup`, and keep everything closed until the backup is done. Keep the file: it is your way back (see [`docs/backups.md`](docs/backups.md) to restore it).
3. Install the new `memex` binary and the new app together. Either download the new DMG and install the new app, which includes memex (see [Install](#install)), or build from source (`cargo install --path crates/memex-mcp --locked --force`, then rebuild the app). Then reopen your MCP clients so they start the new `memex serve`.
4. Try the upgrade on a scratch vault first (a copy of your vault, or `memex init` a new one), not on your only copy, and compare a few note bodies afterwards.

A vault may hold one note with `role: guide` (the Vault Guide). If it already has two or more, the V6 migration stops and leaves the vault at V5 unchanged. Keep one: copy what you need out of the others, delete them with the previous `memex`, then open the vault again.

## Upgrading to schema V7

Echoes, the agent activity list and learned spelling words need schema V7. The first time the new `memex` binary opens a vault, it migrates that vault to V7 in place: it adds the new tables and a change counter the app watches, and it queues every note to be chunked again. It changes no note body. A V6 `memex` refuses to open a V7 vault with `SchemaUnsupported`, so there is no going back except from a backup. Before you upgrade:

1. Quit the app, every MCP client (Claude Desktop, Raycast and any other) and any `memex serve` you started yourself, then back up the vault with `memex backup --vault <path> --dest <folder>` (the folder must already exist). Do it before anything opens the vault with the new `memex`: the backup reads a consistent copy and never migrates the vault. Keep the file: it is your way back (see [`docs/backups.md`](docs/backups.md) to restore it).
2. Install the new app and the new `memex` CLI together. Either download the new DMG and install the new app, which includes the bundled memex (see [Install](#install)), or build from source (`cargo install --path crates/memex-mcp --locked --force`, then rebuild the app). A V6 `memex` left anywhere on your machine fails on the vault with `SchemaUnsupported`.
3. Point Claude Desktop, and every other MCP client, at the bundled memex (`/Applications/Open Memex.app/Contents/MacOS/memex`, see [`docs/claude-desktop-setup.md`](docs/claude-desktop-setup.md)) rather than an older `memex` on your `PATH`, then reopen it so it starts the new `memex serve`.
4. Try the upgrade on a scratch vault first (a copy of your vault, or `memex init` a new one), not on your only copy.

The first open after the upgrade rechunks every note, so it takes longer than usual on a large vault. The old vectors no longer match the new chunks; the embedding backfill rebuilds them in the background, and semantic search fills back in as it runs.

## Upgrading to schema V8

Agent edits (`edit_note`, with a Restore button for each one) and Agent read-only notes need schema V8. The first time the new `memex` binary opens a vault, it migrates that vault to V8 in place: it adds the Agent read-only flag to every note and a table for the revisions agent edits keep. It changes no note body and queues nothing to be chunked again. Every existing note starts with Agent read-only off, so agents can edit it until you turn it on. A V7 `memex` refuses to open a V8 vault with `SchemaUnsupported`, so there is no going back except from a backup. Before you upgrade:

1. Quit the app, every MCP client (Claude Desktop, Raycast and any other) and any `memex serve` you started yourself, then back up the vault with `memex backup --vault <path> --dest <folder>` (the folder must already exist). Do it before anything opens the vault with the new `memex`: the backup reads a consistent copy and never migrates the vault. Keep the file: it is your way back (see [`docs/backups.md`](docs/backups.md) to restore it).
2. Install the new app and the new `memex` CLI together. Either download the new DMG and install the new app, which includes the bundled memex (see [Install](#install)), or build both from source (see [Build from source](#build-from-source)). A V7 `memex` left anywhere on your machine fails on the vault with `SchemaUnsupported`. A hosted vault's `memex serve` must be the new one too.
3. Point Claude Desktop, and every other MCP client, at the bundled memex (`/Applications/Open Memex.app/Contents/MacOS/memex`, see [`docs/claude-desktop-setup.md`](docs/claude-desktop-setup.md)) rather than an older `memex` on your `PATH`, then reopen it so it starts the new `memex serve`.
4. Try the upgrade on a scratch vault first (a copy of your vault, or `memex init` a new one), not on your only copy.

## Architecture

```
┌──────────────────────────┐    ┌──────────────────────────┐
│   Flutter macOS app      │    │   Claude Desktop         │
│   (vault picker + edit)  │    │   (or any MCP client)    │
└──────────┬───────────────┘    └──────────┬───────────────┘
           │ subprocess +                  │ MCP over stdio
           │ direct SQLite read            │
           │                               │
   ┌───────▼───────────────┐       ┌───────▼───────────────┐
   │   memex add/update/   │       │   memex serve         │
   │   get/ls/init         │       │   (MCP server)        │
   └───────┬───────────────┘       └───────┬───────────────┘
           │                               │
           │   single `memex` binary       │
           └───────────────┬───────────────┘
                           │ in-process
                ┌──────────▼───────────────┐
                │       memex-core         │
                │  • Vault (SQLite)        │
                │  • Notes CRUD + opt.con. │
                │  • Chunker + Indexer     │
                │  • Hybrid search (RRF)   │
                │  • Embedder (optional)   │
                └──────────────────────────┘
                           │
                ┌──────────▼───────────────┐
                │   <vault>/memex.db       │  ← shared
                │   <vault>/objects/       │
                │   <vault>/manifest.json  │
                └──────────────────────────┘
```

The Flutter app and the MCP server both go through the same `memex` Rust binary for writes (so indexing logic lives in one place), and SQLite WAL mode lets them share the vault concurrently.

## Build from source

```bash
# Build & install the CLI / MCP server
cargo install --path crates/memex-mcp --locked

# Create a vault
memex init ~/Documents/MyMemex

# Add a note
printf '# Hello\n\nThis is my first note.\n' | \
  memex add --vault ~/Documents/MyMemex --title "Hello"
```

### Flutter desktop app

```bash
cd app
flutter run -d macos       # development
# or
flutter build macos        # release build at build/macos/Build/Products/Release/
```

On first launch, click "open local vault…" and pick the same folder, or "create local vault…" to make a fresh one. The app looks for the `memex` binary in this order: the picked path if it exists, then the Bundled memex, then `~/.cargo/bin`, `/usr/local/bin`, `/opt/homebrew/bin`.

### Claude Desktop integration

See [`docs/claude-desktop-setup.md`](docs/claude-desktop-setup.md) for the config snippet and troubleshooting, and [`docs/daily-review.md`](docs/daily-review.md) for the review and capture prompts, Claude Code and Raycast setup, `memex append` and recurring runs. Both the Flutter app and Claude can be pointed at the same vault simultaneously — SQLite WAL handles concurrent access. To reach a vault on another machine, run a vault server there and point Claude Desktop at it with `memex serve --remote <url>`; see [`docs/hosted-vault.md`](docs/hosted-vault.md).

## Repo layout

```
open_memex/
├── Cargo.toml                 # workspace root
├── crates/
│   ├── memex-core/            # storage, indexing, search, embeddings
│   └── memex-mcp/             # CLI + MCP server binary (`memex`)
├── app/                       # Flutter macOS desktop app
├── ai_specs/                  # spec + plan
├── docs/                      # user-facing docs
└── README.md
```

## Tests

```bash
cargo test --workspace
cargo clippy --workspace --all-targets -- -D warnings
cd app && flutter analyze && flutter test
```

## What's deferred

- CRDTs (concurrent edits to one note are not merged automatically; a hosted vault is served by one vault server, see [`docs/hosted-vault.md`](docs/hosted-vault.md))
- Android (the mobile app is iPhone and iPad only)
- Windows / Linux desktop (the desktop app is macOS-only for now)
- Web / audio / video / image ingestion
- Structured tables (Notion-style)
- WYSIWYG markdown editor (current editor is plain `TextField` over markdown)
- In-editor wikilink rendering + click-to-navigate (today the right-panel Connections tab handles navigation; styled `TextSpan` + tap routing on `EditableText` is the v2 work)
- Plugin system
- Encryption at rest
- MCP tools that rename or delete existing notes (people do those through the app or `memex update` and `memex rm`; by design agents only create notes, append to daily notes, file excerpts, edit note text with `edit_note`, rewrite the Vault Guide with `update_vault_guide`, and write footer text with `tag_note`, `untag_note` and `add_footer_topic`, including on daily notes, never the person's own text)
- Transclusion of whole notes (`![[Title]]`); only blocks of daily notes can be transcluded, as excerpts

## License

MIT
