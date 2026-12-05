# Open Memex Glossary

Canonical language for the Open Memex vault, app, and MCP surface. Use these terms in code, docs, tool names, and agent prompts.

## Terminology

**Vault**:
A directory holding one knowledge base: `memex.db`, `objects/`, and `manifest.json`.

**Note**:
The single unit of content in a vault: a title, a markdown body, and frontmatter. Daily notes and topic notes are notes with a role, not separate types.

**Wikilink**:
A typed link between two notes written in a note body as `[[Title~kind|alias]]`. The only linking mechanism in the vault; the graph, backlinks, and canvas all render wikilinks.
_Avoid_: symlink, reference, edge

**Web link**:
A markdown link `[text](url)` in a note body whose target is a URL, not a note. Web links are not wikilinks: they join no notes in the graph.
_Avoid_: hyperlink, external link, URL link

**Block**:
One paragraph, list item, or heading of a daily note, carrying a stable id that survives edits to its text. Block ids live in the vault database, not in the note body.
_Avoid_: chunk, span, line

**Transclusion**:
A `![[Title#^blockid]]` reference in a note body that renders the live text of another note's block or block range in place. The text is not copied.
_Avoid_: embed, copy, excerpt copy

**Excerpt**:
The block range of a daily note that a topic note transcludes.
_Avoid_: snippet, quote

**Daily note**:
The one note per calendar day the person types into. Its title is the ISO date, such as `2026-09-05`.
_Avoid_: journal, day page, log

**Live preview**:
The note editor's way of showing a note body with its markdown formatting rendered inline while the person types, and the markup hidden except around the caret or selection: on the desktop app, the lines they touch; on the mobile app, the tokens and heading lines they touch. The saved body is still the plain markdown.
_Avoid_: WYSIWYG, rich text, preview pane, rendered mode

**Editor row**:
One row of a text segment in the live-preview editor: an item row holds one list item, task or quote line with its marker in a left column, and a prose row holds a run of consecutive lines that are not item lines. At any moment an editor row is either the active row or an idle row. Not the same thing as a block.
_Avoid_: block, block field, line field

**Indent / Outdent**:
Moving a list item one nesting level deeper (indent, Tab) or shallower (outdent, Shift-Tab) by changing its leading whitespace in the note body. An indented item becomes a child item of the item above it; its parent item and depth follow from the indentation.
_Avoid_: nest, un-nest, demote, promote

**Numbered run**:
A maximal sequence of numbered list items at the same depth, ended by a non-item line (a blank line included), a shallower item, or a non-numbered item (bullet, task or quote) at the same depth. A sub-list of numbered child items is its own numbered run.
_Avoid_: numbered list (when the depth matters), sequence

**Source mode**:
The note editor's raw view of a note body: one plain field showing the markdown exactly as saved, with no formatting rendered.
_Avoid_: raw mode, plain mode, edit mode

**Topic note**:
A note about one subject that accumulates excerpts across days, maintained by the person's agent or created by the person.
_Avoid_: subject note, concept note, chunk

**Note footer**:
The managed block at the bottom of a note, below a marker line, holding its topic links and its tags not written in the body. On a daily note, everything above the marker belongs to the person.
_Avoid_: Topics footer, links section, related

**Tag**:
A short label on a whole note, written as `#name` in the note's body or added without touching the body, by the agent or the CLI. It is separate from Topic notes and Smart Folders.
_Avoid_: label, keyword, category

**Review**:
An agent run that files a daily note's changed blocks into topic notes and Smart Folders, then marks the day reviewed.
_Avoid_: organize, process, sync

**Capture**:
An agent appending an observation the person typed to it onto today's daily note, then filing those blocks as a review would. The only agent write path into a daily note body, and append-only.
_Avoid_: dictation, quick add, inbox

**Reviewed**:
The state of a daily note once the agent has processed its current content into topic notes. A daily note edited after review is unreviewed again.
_Avoid_: organized, processed, synced

**Smart Folder**:
An agent-maintained grouping of topic notes by similarity. A topic note can belong to many Smart Folders, and Smart Folders can nest.
_Avoid_: folder, grouping, category

**Pinned**:
A flag on a Smart Folder or on a topic's membership in a Smart Folder that the agent must not remove, rename, re-parent, or delete. Set automatically when the person creates or edits the thing, and toggleable by the person.
_Avoid_: locked, user-owned, protected

**Topics**:
The navigation mode that browses the vault by Smart Folder and topic note, as opposed to browsing by date.
_Avoid_: subjects, by subject

**Agent**:
The AI the person brings and connects over MCP, such as Claude, that organizes the vault. The app never calls a model itself.
_Avoid_: the AI, the model, background AI

**Feedback**:
What the person tells the agent about how a review filed their notes: a written comment or a Correction.
_Avoid_: rating, review comment

**Correction**:
A change the person makes to the agent's filing, recorded as Feedback so the agent can learn from it.
_Avoid_: override, undo

**Vault Guide**:
The one document per vault, written by both the person and the agent, that records the vault's organizational framework and the decisions behind it. The agent reads it before every Review and Capture.
_Avoid_: guidelines, rules, preferences, memory, CLAUDE.md

**Graph view**:
A read-only, automatically laid out view of notes and the wikilinks between them, scoped to a Smart Folder, topic note, daily note, or the whole vault. Nothing about its layout is stored.
_Avoid_: spiderweb, canvas, map

**Canvas**:
A user-curated board where notes are placed as draggable nodes and wikilinks between placed notes render as labelled lines.

**Vault server**:
A `memex` process that owns the vaults in one vault root on its own disk and serves them over the network to apps and agents, through MCP over HTTP and the app API.
_Avoid_: sync server, cloud, backend, NAS mode

**Vault root**:
The directory on a vault server's disk whose subfolders are the vaults that server serves.

**Hosted vault**:
A vault the app opens by URL through a vault server.
_Avoid_: remote vault, shared vault, network vault, synced vault

**Local vault**:
A vault the app opens by directory path on the same machine.

**Access token**:
The person's secret for a vault server, presented by the app; it is accepted on every route.
_Avoid_: API key, password, app token

**Agent token**:
The secret an MCP client presents to a vault server; it is accepted only on a vault's MCP endpoint and its info route.
_Avoid_: MCP key, agent key

## Agents (#390)

**Agent presence**:
The expiring record that says an MCP client is connected to a vault right now, one per `memex serve` session, bridge or HTTP client.
_Avoid_: session, connection

**Agent activity log**:
The `agent_activity` table of one-line summaries of agent writes, shown in the sidebar footer and the Agents sheet. It is not the per-note Activity tab, which shows `agent_changes`.
_Avoid_: activity feed, audit log

## Vault management (#355)

**Vault picker**:
The one place that lists the person's vaults and offers opening, creating, restoring and deleting them: full screen when no vault is open, and over the workspace when opened from the sidebar's VAULTS header.
_Avoid_: vault manager, vault switcher, vaults screen

## Echoes (#391)

**Echo**:
A passage of the person's own writing in another note that is semantically close to the open note and not linked to it, shown in the echoes tab.
_Avoid_: suggestion, recommendation, related note

## Backups (#315)

**Backup**:
One finished `.memex.zip` file holding a copy of a vault (its database, manifest and attachments), made while the vault stays in use and written into a backup destination. A backup is how a vault is brought back after a loss or an upgrade that cannot be undone.
_Avoid_: snapshot, export, sync, archive

**Backup destination**:
The folder a vault's backups are written into: a folder in iCloud Drive, Google Drive or OneDrive, a NAS share, an external disk or any other folder outside the vault. The provider's own app, if any, uploads what lands there. A vault can have several, each with its own backup schedule and keep count, and each is either a server destination or a desktop destination.

**Server destination**:
A backup destination the vault server writes to, in a folder on the server's own disks.
_Avoid_: remote destination, hosted destination

**Backup location**:
A folder the vault server was started with (`--backup-dir`) that server destinations are made in, one subfolder per vault.
_Avoid_: backup root, backup dir (for the setting in the app)

**Desktop destination**:
A backup destination the app writes to, in a folder on the computer it runs on: a cloud folder or any other folder.
_Avoid_: local destination, Mac destination

**Cloud folder**:
The sync folder of iCloud Drive, Google Drive or OneDrive on this computer; a desktop destination there is shown by its provider's name, and the provider's app uploads it.
_Avoid_: cloud destination, cloud upload

**Backup schedule**:
When a backup destination's automatic backups run.

**Restore**:
Making a new vault folder from a backup. A restore never changes a vault that already exists, and the new vault keeps the backed-up vault's id.

## Attachments (#121)

**Attachment**:
A file copied into a vault's `objects/` folder, stored once per content, and referenced from a note body by a markdown image or link whose target is its vault-relative path.
_Avoid_: asset, media, embed (images are not transclusions), upload

## Spelling (#392)

**Learned word**:
A word the person taught the app with `Learn Spelling`, stored in the vault's learned words and never flagged as misspelled in that vault.
_Avoid_: dictionary word, custom word

## Markdown tables (#192)

**Table**:
A GitHub-flavoured markdown pipe table in a note body: a header line, a delimiter line (such as `|---|:-:|`) and zero or more body lines. Live preview shows it as one table row of the editor: a grid, or its raw lines while revealed.
_Avoid_: grid (for the markdown), spreadsheet

**Table action** (#325):
A command that changes an existing table's structure or a column's alignment (add or delete a row or column, align a column) by rewriting the table's markdown, re-padded so its pipes line up. Inserting a new table is not a table action.
_Avoid_: table operation, table command, table edit

## Long notes (#120)

**Active row**:
The one editor row of a text segment that is shown as an editable field: the row whose field has keyboard focus while the segment is focused (a selection that crosses rows keeps it in the row the selection started from), otherwise the row holding the segment's selection extent.
_Avoid_: focused row, live row, editing row

**Idle row**:
Any editor row that is not the active row, shown as static text laid out exactly as its field would be, selection highlight, revealed markup, spelling squiggles and find highlights included. It becomes the active row when the caret moves into it.
_Avoid_: static row, resting row, read-only row

## Agent note edits (#1)

**Agent read-only**:
A flag the person sets on one note that makes it read-only to agents: agents can still read, search and link to the note, but cannot change it. Only the person can set or clear it.
_Avoid_: locked, protected, pinned (Pinned is the Smart Folder flag)

## Mobile app (#246)

**Mobile app**:
The iPhone and iPad build of Open Memex. It opens hosted vaults only.
_Avoid_: phone app, iOS client, companion app

**Desktop app**:
The macOS build of Open Memex. It opens local vaults and hosted vaults. "The app" still means either build when the platform does not matter.
_Avoid_: Mac client

**Connect code**:
The QR code the desktop app shows that carries a vault server's URL and access token, for the mobile app to scan.
_Avoid_: pairing code, QR login, link code

## Agents sheet (#394)

**Semantic recall**:
Meaning-based matching over a vault's embedded passages, used by echoes and hybrid search. An agent's searches use it when the memex serving that agent runs with `--with-embeddings`. In the app, echoes use it on a local vault once the model is downloaded, and on a hosted vault when the vault server runs with `--with-embeddings`.
_Avoid_: AI search, smart search

## Navigation (#230)

**Navigate**:
To show a different note, canvas, or Graph view in the current tab. Opening something in a new tab is not navigating.
_Avoid_: open (for staying in the tab), jump, go to

**Tab history**:
The ordered record of what one tab has shown, which Back walks through. Each tab has its own.
_Avoid_: navigation stack, breadcrumbs, recents

## Outline (#54)

**Outline**:
The list of a note's headings, in document order and indented by heading level, that shows the note's structure and jumps to a section.
_Avoid_: table of contents, TOC, contents, headings panel

## Command palette (#56)

**Command bar**:
The sidebar row, labelled `search · ask · run`, that opens the Command palette.
_Avoid_: search bar, omnibar, quick open, quick switcher, spotlight

**Command palette**:
The panel the Command bar or ⌘K opens: one input, a result list and a preview of the selected result. Typing finds app commands by name, notes and canvases by title, and Passages of note text.
_Avoid_: search bar, omnibar, quick open, quick switcher, spotlight

**Passage**:
A stretch of note text the Command palette finds by keyword and by meaning (Semantic recall).
_Avoid_: snippet

## Find in note (#55)

**Find in note**:
Finding every occurrence of a query within the open note, from the Find bar.
_Avoid_: find-in-page, search (finding across the vault is the Command palette's job)

**Find bar**:
The floating box in the note editor that holds the query field, the match counter, and the previous, next and close buttons.
_Avoid_: search bar, find panel

**Match**:
One occurrence of the Find bar's query in the open note.
_Avoid_: hit, result

**Current match**:
The match the person has stepped to, drawn more strongly than the other matches and kept in view.
_Avoid_: selected match, active result

## Releases (#356)

**Release**:
A published version of Open Memex on the public repo's GitHub Releases: the DMG, the standalone `memex` zip, their SHA-256 sums and the release notes, all for one `v<version>` tag.
_Avoid_: staging build (a local build for Connor), download, distribution

**Bundled memex**:
The `memex` binary shipped inside `Open Memex.app` (`Contents/MacOS/memex`), always the same version as the app around it.
_Avoid_: embedded CLI, helper, sidecar

**Leak check**:
The check that fails when a file, diff or build artifact contains a home directory path, a personal email address or another private identifier that must not go public.
_Avoid_: secret scan (secrets are only one kind of leak), audit

**Self-update**:
The app's own flow that finds a newer Release, downloads and verifies it, and replaces the installed `Open Memex.app` with it once the person chooses to relaunch.
_Avoid_: auto-update, upgrade, patch

**Appcast**:
The signed feed of Releases, in Sparkle's appcast XML format, that Self-update reads to learn the newest version and where to download it.
_Avoid_: update feed, manifest, releases.json

## Mind maps (#348)

**Mind map**:
A note shown and edited as a radiating map: its title is the central node and the nested bullet list in its body holds every other node, with nesting as parent and child and list order as sibling order.
_Avoid_: canvas (a board of whole notes), graph view (automatic, read-only), mindmap, brainstorm

**Map view**:
A mind map shown as its radiating map, where nodes are selected, edited, folded and dragged.
_Avoid_: map mode, diagram view

**Text view**:
A mind map shown in the note editor as its nested list and any other body text. Map view and Text view show the same note; switching between them changes only how it is shown.
_Avoid_: raw view, source view, outline view (the heading Outline is a different thing)
