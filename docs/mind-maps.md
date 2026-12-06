# Mind maps

A **Mind map** is a note shown and edited as a radiating map. Its title is
the central node, and the nested bullet list in its body holds every other
node: nesting is parent and child, and list order is sibling order.

The app shows a mind map two ways. **Map view** draws the radiating map,
where nodes are selected, edited, folded and dragged. **Text view** shows
the same note in the note editor, as its nested list and any other body
text. Both show the same note; switching between them changes only how it
is shown.

A mind map is an ordinary note with `role: mind-map` in its frontmatter.
Its body is plain markdown, so every note tool reads and edits it as text.

## The format

- The note's title is the central node.
- The top-level items of every list in the body are the main branches, in
  body order. Several separate lists all add their top-level items.
- A nested item is a child of the item it is nested under. Nesting follows
  the CommonMark content column, with a tab counting as 4 columns.
- These items count as nodes: `-`, `*` and `+` bullets, and numbered items
  written `1.` or `1)`.
- Task items `- [ ]` and `- [x]` are task nodes: the map shows a checkbox,
  and a done task is struck through.
- A node's text is its item's first line, after the marker and any task
  box. Further lines of the same item (continuation lines) stay with the
  node; they are edited in Text view.

Everything else in the body is not map content, and the app keeps it as
written, in place: paragraphs, headings, tables, code blocks and a leading
YAML block. The Note footer (below the `<!-- memex:topics -->` marker) and
an `## Auto-added links` section are not map content either.

An example body for a mind map titled `Lisbon Trip`:

```markdown
- Getting there
  - Train from Porto
- Where to stay
  - Alfama
- Eat & drink
  - [ ] Pastéis de nata
  - [x] Book a table

Ideas still to sort go here; they are not on the map.
```

## View state: the `mind_map` key

How the map is drawn is stored under one frontmatter key, `mind_map`:

```json
{"layout": "balanced",
 "collapsed": [[], ["Getting there"], ["Eat & drink", "Pastéis de nata"]],
 "sides": {"Where to stay": "left"}}
```

- `layout` is `balanced` (the default) or `right`.
- `collapsed` lists the folded nodes, each as the path of node texts from
  a main branch down to the node. `[]` is the central node.
- `sides` gives a side, `left` or `right`, to each main branch the person
  moved. Its keys are main-branch texts.
- Every field is optional. A missing `mind_map`, or `{}`, means the
  defaults: Balanced, nothing folded, automatic sides.

Only the app writes `mind_map`, never an agent. It has two write paths,
both on the person's side:

- the CLI: `memex update --vault <vault> --note-id <id> --expected-version <n> --mind-map-json '{"layout":"right"}'`,
  with the note body on stdin;
- a vault server: `PATCH /notes/{note_id}` with `expected_version`,
  `content_md` and `mind_map`.

Either path stores the body and `mind_map` in one update, with one version
bump; every other frontmatter key stays as stored. A `mind_map` that is
absent (or `null` over HTTP) leaves the stored one unchanged. The value is
checked strictly: an unknown key, a wrong type, or a `layout` or side value
not listed above fails with `invalid_argument`, and a note that is not a
mind map fails with `role_rule`. Nothing is written on either error. A save
whose body is unchanged, such as a fold, a side switch or a layout change,
does not reindex the note.

A vault server that supports these writes lists `mind_maps` in the
`features` of `GET /api/v1/info`.

## For agents

- **Create one** with `create_note`, passing `role: mind-map`, a title for
  the central node and a nested list as `content_md` (it may be empty).
  From the CLI: `memex add --vault <vault> --title "Lisbon Trip" --role mind-map`,
  with the body on stdin.
- **Edit one** as text, with the note tools you already use, such as
  `edit_note`. Keep the nested list: add, rename, move or remove nodes by
  editing its items. No MCP tool can write `mind_map`, and an agent edit
  of the body keeps the stored `mind_map` and `role`.
- **A mind map is never a filing target.** Never `add_excerpt` into one,
  and never place one in a Smart Folder. `add_excerpt`, `remove_excerpt`
  and `add_footer_topic` refuse a mind map with `role_rule`. File into
  topic notes (`role: topic`) instead.
