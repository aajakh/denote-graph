# denote-graph protocol

Messages between Emacs and the graph view. Every message is one JSON
object sent as a websocket text frame, with a `type` field naming it.

Data flows from Emacs to the page: Emacs tells the page about the
notes and their changes, and sends a note's text when the page asks
for it. The page cannot make Emacs do anything else (it cannot open or
change notes), and Emacs does not tell the page which note you are
visiting. Selecting, filtering and searching happen in the page only.

The browser front end is one client of this protocol. A later Emacs
canvas renderer can consume the same data in-process, without the
websocket, since it calls the data layer in `denote-graph.el` directly.

## Connection

- Emacs listens on `127.0.0.1` only, port `denote-graph-port`
  (default 35921).
- Each time the server starts, Emacs creates a random token. It writes
  the page to a temporary HTML file with the port and token embedded,
  then opens that file in the browser.
- The browser's first message must be `hello` with the right token.
  Emacs closes any connection whose first message is anything else.
  This stops other web pages open in the browser from reading notes
  through the local port.

## Data shapes

A **node** is one note:

```json
{
  "id": "20250331T101028",
  "title": "dired in practice",
  "keywords": ["elisp", "emacs"],
  "signature": "1a2",
  "path": "/home/user/notes/20250331T101028--dired-in-practice__elisp_emacs.org",
  "type": "org",
  "missing": false
}
```

- `signature`, `path` and `type` are `null` when absent.
- `missing` is `true` for an identifier that notes link to but that has
  no file. Such a node has `title` equal to its id and empty `keywords`.

A **link** is `{"source": "<id>", "target": "<id>"}`: note `source`
contains a `denote:` link to note `target`. Self-links and duplicates
are removed.

## Emacs → browser

### `graph`

The full graph. Sent after a successful `hello`, and again whenever
Emacs rebuilds it (for example after `denote-graph-refresh`).

```json
{"type": "graph",
 "data": {"nodes": [ ... ], "links": [ ... ], "keywords": ["emacs", ...],
          "sequenceLinks": [{"source": "...", "target": "..."}]}}
```

`sequenceLinks` are the links of the denote-sequence package: `source`
is the note with the parent sequence of the note `target` (from the
file name signature, not from `denote:` links). The array is empty
when denote-sequence is not installed.

### `sequence-links`

The sequence links changed, for example after a note was reparented.
`links` replaces all sequence links.

```json
{"type": "sequence-links",
 "links": [{"source": "...", "target": "..."}]}
```

### `node-upsert`

One note was created, renamed, or saved. Its node replaces any
existing node with the same id, and `links` replaces all of that
note's **outgoing** links. Incoming links are unchanged.

```json
{"type": "node-upsert",
 "node": { ... },
 "links": [{"source": "...", "target": "..."}],
 "missing": [ ... ]}
```

`missing` lists placeholder nodes for link targets that have no file
and are not yet in the graph; it is usually empty.

### `node-delete`

A note's identifier no longer exists, for example after a rename that
changed the identifier. Remove the node and every link touching it.

```json
{"type": "node-delete", "id": "20250331T101028"}
```

### `note-text`

The answer to a `note-text` request: the text of one note.

```json
{"type": "note-text", "id": "20250331T101028",
 "format": "org", "text": "#+title: ...", "truncated": false, "reason": null}
```

`format` says how to show it:

| `format` | Meaning | `text` |
|---|---|---|
| `org` | Org note | the file |
| `markdown` | Markdown note | the file |
| `text` | Denote plain-text note (`.txt`) | the file |
| `plain` | any other text file (Typst, LaTeX, ...), shown as written | the file |
| `encrypted` | `.gpg` or `.age` file; never read | `null` |
| `binary` | not text (PDF, image, ...) | `null` |
| `unavailable` | no such note, file missing, or outside the notes folder; `reason` says which | `null` |

The file is read without decryption or other file handlers, decoded
(UTF-8 or another detected encoding; Windows line endings become
`\n`), and cut at `denote-graph-preview-max-bytes` (default 512 KB) on
a whole character, with `truncated` set. Front matter is left in; the
page hides it.

### `error`

Something the user should see.

```json
{"type": "error", "message": "No note with id 2025..."}
```

## Browser → Emacs

### `hello`

Must be the first message.

```json
{"type": "hello", "token": "<token from the page>"}
```

### `refresh`

Ask Emacs to rebuild the graph and send a new `graph` message.

```json
{"type": "refresh"}
```

### `note-text`

Ask for the text of one note. Emacs answers with a `note-text`
message. Emacs finds the file through the Denote cache, by
identifier, and refuses files outside the notes folder; the page never
sends a path.

```json
{"type": "note-text", "id": "20250331T101028"}
```

The page asks again after a `node-upsert` for the note it is showing,
so the text stays current when you save in Emacs.

## Versioning

Emacs ignores any other message type from the page.

`hello` replies are implicit (the `graph` message). If the protocol
changes incompatibly, a `version` field will be added to `hello` and
`graph`; clients should ignore message types and fields they do not
know.
