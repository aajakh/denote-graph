# denote-graph

![denote-graph in the browser: selecting a note, following a link, searching, filtering by a keyword, and a note saved in Emacs appearing live](docs/demo.gif)

*30 seconds with 100 sample notes. [Watch it as a video](docs/demo.mp4).*

Views of the links between your [Denote](https://protesilaos.com/emacs/denote)
notes, built on the in-memory cache of
[denote-data](https://github.com/protesilaos/denote-data):

- **A live graph in the browser**, in the spirit of
  [org-roam-ui](https://github.com/org-roam/org-roam-ui). When you
  save, create or rename a note in Emacs, the graph updates. Selecting,
  filtering and searching happen in the page, which never controls
  Emacs. The page works with no internet connection.
- **Sequences**: if you use
  [denote-sequence](https://github.com/protesilaos/denote-sequence),
  the graph can also show each note's place in its sequence.
- **A tree of notes** built from links, as with index notes: in the
  minibuffer, to find a note by drilling down, or in a foldable buffer.

## Requirements

- Emacs 28.1 or later.
- Denote 4.3 or later.
- [denote-data](https://elpa.gnu.org/packages/denote-data.html) 0.1.1
  or later, from GNU ELPA, which keeps Denote's data in memory.
- [websocket](https://elpa.gnu.org/packages/websocket.html), from GNU
  ELPA, for the browser graph.
- Optional: [denote-sequence](https://elpa.gnu.org/packages/denote-sequence.html)
  0.4.0 or later, from GNU ELPA, to show sequences in the graph.
  Without it, the graph shows links only.

All of these are on GNU ELPA, so Emacs installs them for you when you
install denote-graph (denote-sequence excepted, as it is optional).

denote-graph turns on `denote-data-mode` when it needs the cache, and
waits for the first build to finish. The mode keeps the cache current
as you save, create and rename notes.

## Installation

Denote, denote-data and websocket come from GNU ELPA and are installed
with denote-graph. To install them yourself first, or to add
denote-sequence:

```
M-x package-install RET denote-data RET
M-x package-install RET websocket RET
M-x package-install RET denote-sequence RET
```

Installing denote-data also installs Denote. If `package-install` does
not find a package, run `M-x package-refresh-contents` first.

### With use-package, from GitHub (Emacs 30 or later)

```elisp
(use-package denote-graph
  :vc (:url "https://github.com/aajakh/denote-graph")
  :bind (("C-c g g" . denote-graph-open)
         ("C-c g b" . denote-graph-tree-browse)
         ("C-c g f" . denote-graph-tree-find)
         ("C-c g t" . denote-graph-tree-view)
         ("C-c g n" . denote-graph-tree-view-note))
  :custom
  (denote-graph-hierarchy-hub-keywords '("index"))
  (denote-graph-hierarchy-excluded-keywords '("journal" "meeting")))
```

The key bindings and settings are examples; keep the ones you want,
or none (then add `:defer t` so the package loads when you first use
a command). Emacs clones the repository and byte-compiles it the
first time. To update: `M-x package-vc-upgrade RET denote-graph RET`.

### With Emacs 29

Install it once with `M-x package-vc-install RET
https://github.com/aajakh/denote-graph RET`, then use the same
`use-package` form without the `:vc` line.

### From a local clone (building from source)

Use this to work on the code, or to run a version you have changed.

1. Clone the repository:

   ```
   git clone https://github.com/aajakh/denote-graph.git
   ```

2. Build it, from the clone's folder. This checks that Denote,
   denote-data and websocket are installed, then byte-compiles the
   code. It works the same on Linux, macOS and Windows:

   ```
   cd denote-graph
   emacs -Q --batch -l scripts/build.el
   ```

   The build finds Denote, denote-data and websocket among your
   installed packages and stops with a clear message if one is
   missing. If you keep them elsewhere, list their folders
   in the environment variable `DENOTE_GRAPH_LOAD_PATH` (separated by
   `:` on Linux and macOS, `;` on Windows).

3. Tell Emacs where the clone is, in your init file:

   ```elisp
   (use-package denote-graph
     :load-path "/path/to/denote-graph"
     :commands (denote-graph-open denote-graph-tree-browse denote-graph-tree-find
                denote-graph-tree-view denote-graph-tree-view-note))
   ```

   `:commands` makes those commands available before the package is
   loaded; the first one you use loads it. `:bind` and `:custom` work
   as in the example above, and bound commands need not be listed in
   `:commands`. If you set `use-package-always-ensure`, add
   `:ensure nil`, since the package does not come from an archive.

4. Restart Emacs and try `M-x denote-graph-tree-view`.

After changing the code or pulling a new version (`git pull`), run
the build again and restart Emacs. The `.elc` files the build writes
are ignored by git; delete them to go back to a plain checkout. You
can also skip the build: the code then runs uncompiled, which works
but is slower.

Without use-package, the equivalent is:

```elisp
(add-to-list 'load-path "/path/to/denote-graph")
(require 'denote-graph)
```

## The graph in the browser

- `M-x denote-graph-open`: the graph of your notes (the ones in
  `denote-directory`), opened in your browser.
- `M-x denote-graph-mode`: stop the server.

### In the page

- Click a note to select it: it gets a ring, its neighbors light up,
  and the side panel shows its keywords, the notes it links to, and
  the notes that link to it. Click a note in those lists to select it.
  Click empty space, press Esc, or click the note again to clear.
- The selected note's text appears in a reading panel on the right
  (at the bottom on narrow windows). Org and Markdown notes are
  formatted: headings, lists, checkboxes, emphasis, code, quotes,
  tables and links. Front matter is hidden, since the title and
  keywords are shown already. Links to other notes are clickable and
  select that note. Web links open in a new tab; other links (files,
  attachments) are shown but cannot be followed from the page.
  Plain-text notes, Typst, LaTeX and other text files are shown as
  written. Encrypted notes and files that are not text (PDFs, images)
  are not shown. Very long notes show their first 512 KB. When you
  save the note in Emacs, the text updates. `×` closes the panel; the
  note stays selected, and selecting another note opens it again.
- Hover to highlight a note and its neighbors.
- `/` jumps to search. Matches light up; Enter selects the first; Esc
  clears. The search works like the
  [orderless](https://github.com/oantolin/orderless) completion style
  in Emacs, plus the markers of Denote's file names. Separate words
  with spaces; every word must match, in any order.

  **Where** a word looks (at its start, as in a Denote file name):

  | Type | Finds notes with |
  |---|---|
  | `bread` | "bread" anywhere: title, keywords, signature, identifier or file name |
  | `-bread` | a title word starting with "bread" |
  | `-reading-list` | the title words "reading list", in order (the last can be partial) |
  | `_cooking` | a keyword starting with "cooking" |
  | `=1a` | a signature starting with "1a" (`=1=a` works too) |
  | `@2025` | an identifier starting with "2025" |

  **How** it matches (orderless's markers, at the start or the end):

  | Type | Meaning | orderless name |
  |---|---|---|
  | `bread`, `brea?d`, `\(bread\|dough\)` | literal text or a regular expression | default (literal, regexp) |
  | `!bread` | notes **without** it | `orderless-not` |
  | `~brdpb` | these letters in order, with gaps | `orderless-flex` |
  | `,tbp` | initials of words: **t**he **b**read **p**roblem | `orderless-initialism` |
  | `^the` | starts with | `orderless-literal-prefix` |
  | `bread=` | literal only (no regexp) | `orderless-literal` |
  | `%cafe` | ignore accents (always on here) | char-fold |

  Combine them: `!_cooking` (not tagged cooking), `-~prmr` (flex on
  titles), `-,rlfj` (title initials), `_^bak`. A `!` before a chained
  term negates all of it: `!-bread_cooking` means "not (bread in the
  title and tagged cooking)". Because `=` at the start is the Denote
  signature marker, orderless's literal marker works only at the end
  (`bread=`).

  Regular expressions accept Emacs syntax (`\(…\)`, `\|`, `\<`, `\_<`,
  `[[:alpha:]]` …) and JavaScript syntax. A word with an uppercase
  letter is case-sensitive (orderless's smart case); accents are always
  ignored. `\ ` matches a real space. Notes whose links point to
  missing notes are searched; the missing placeholders are not.

  The line under the search box says how the search was read and how
  many notes match. Click into the empty box for a reminder of the
  syntax.
- **Local** shows only notes within 1–3 links of the selected note.
- Keyword chips filter to notes with any selected keyword. Filters are
  strict: a note that does not match is hidden, even if it is
  selected (the selection is then cleared). Colors follow the ten most
  common keywords.
- **Show** appears when some notes belong to a sequence. *Links*
  shows the links between notes; *Sequences* shows only the notes in
  a sequence, as trees from parent to child; *Both* shows both kinds
  of edge, sequence edges in their own color. The side panel of a
  note in a sequence lists its sequence parent and children.
- **Missing** shows links to identifiers that have no file, as dashed
  circles.
- After changing a filter, the notes move for a few seconds while the
  layout settles; wait for them to stop before clicking one.

### Other commands

- `M-x denote-graph-refresh`: send a fresh graph to the open page.
  With `C-u`, clear the Denote cache and re-read every file first.
  Use this after deleting notes outside Emacs or changing
  `denote-directory`.
- `M-x denote-graph-stats`: counts and top hubs, in the echo area.
- `M-x denote-graph-export-json`: write the graph to a JSON file.

### Live updates

The page updates without a reload when you save a note, create one
with `denote`, or rename one, including a change of signature that
moves a note in its sequence. The updates come from
`denote-data-after-change-functions`. Deleting a file outside Denote is not
detected yet; run `C-u M-x denote-graph-refresh`.

## The tree of notes (in the minibuffer)

The same notes as a hierarchy, built from links: a note's parents are
the notes that link to it, as with index notes. Notes that nothing
links to are the roots. A note can have several parents: Bread can be
under Cooking and under Carbs.

- `M-x denote-graph-tree-browse`: start with only the top notes and
  drill down. Notes with children come first, marked `▸` with the
  number of notes under them (through all parents, each counted once).
  A note with other parents says so (`· also under Cooking, Dieting`),
  and you can reach it from each of them. Choosing one shows its children;
  choosing a note without children opens it. The prompt shows where
  you are (`Browse: Computing › Emacs ›`). Below the top, the list
  starts with `Open <note>` (open the note you are in) and `Up to …`;
  `DEL` on an empty prompt also goes up.

  ```
  Browse: Computing › Emacs ›
    Open Emacs
    Up to Computing
  ▸ Org mode  _emacs_org  2 notes under it
    Denote  _emacs
    Reading list  _emacs
  ```
- `M-x denote-graph-tree-find`: choose any note from the whole tree and
  open it. A note with several parents is drawn in full under its
  main parent, and as one line in italics under each other parent,
  saying where it is shown in full:

  ```
  Nutrition  _index_nutrition
  ├─ Carbs  _nutrition
  │  ├─ Bread  _bread_cooking  (originally in: Cooking)
  │  └─ Sourdough  _bread_cooking  (originally in: Bread)
  ```
- `M-x denote-graph-tree-find-from-root`: choose a root first (each
  shows how many notes are under it), then a note in its tree.

```
Computing  _index
├─ Emacs  _emacs
│  ├─ Denote  _emacs
│  ├─ Org mode  _emacs_org
│  │  ├─ Org agenda  _emacs_org
│  │  └─ Org babel  _emacs_org
│  └─ Reading list  _emacs
└─ Python  _python
   └─ Statistics  _math
```

- Type to narrow, with whatever completion style you use; with
  orderless, `_org` finds notes with that keyword and `^org` titles
  that start with "Org". The tree lines are never matched.
- The tree order is kept in any completion UI (default, Vertico,
  Icomplete, Fido); no `vertico-sort-function` setting is needed.
- The main parent of a note linked from several notes is chosen this
  way:
  1. A parent with a hub keyword (`denote-graph-hierarchy-hub-keywords`,
     default `index`) wins.
  2. Otherwise `denote-graph-hierarchy-rank` decides: `outgoing`
     (default, the parent with the most links, like an index note),
     `backlinks` (the parent most linked to; can suit collections
     without index notes) or `oldest`.
  3. Ties go to the oldest.

  Notes with a keyword in `denote-graph-hierarchy-excluded-keywords`
  (default none; for example `journal` or `meeting`) are never
  parents, so a weekly review that links to many notes does not
  collect them. For any other rule, set
  `denote-graph-hierarchy-parent-function`.
- If main parents form a loop (A links to B, B to A, and nothing else
  to either), the oldest of them becomes a root. This can also happen
  with `backlinks`, through longer chains.
- Notes with the same title show their identifier so you can tell
  them apart.

Options: `denote-graph-tree-ignore-case` (default on),
`denote-graph-tree-show-keywords` (default on),
`denote-graph-tree-group-by-root` (default off; shows a heading per
root), `denote-graph-tree-branches-first` (default on; for browsing),
`denote-graph-tree-show-references` (default on; the lines in
italics), `denote-graph-tree-reference-mark` (default none; a mark
before those lines, such as `⤷`; avoid `↪`, which Windows may draw as
a color emoji),
`denote-graph-tree-open-function` (default: like Denote links).
Other commands can ask for a note this way with
`denote-graph-tree-read-note` or `denote-graph-tree-drill`.

## The tree of notes (in a buffer)

`M-x denote-graph-tree-view` shows the same tree in a read-only buffer
that folds like an outline. It starts folded to the top notes; a
number after a title is how many notes are folded under it.
`M-x denote-graph-tree-view-note`, from a note, opens the buffer
unfolded at that note. The design and keys follow
`denote-sequence-view-hierarchy` from the denote-sequence package.

```
Cooking  _cooking_index  18 notes
├─ Bread  _bread_cooking  4 notes...
├─ Fermentation  _cooking_fermentation  4 notes
│  ├─ Kimchi  _cooking_fermentation
│  ├─ Kombucha  _cooking_fermentation...
│  ├─ Sauerkraut  _cooking_fermentation
│  └─ Sourdough starter  _bread_cooking_fermentation
└─ Sauces  _cooking_sauces  7 notes...
Dogs  _dogs_index  29 notes...
```

| Key | |
|---|---|
| `RET` / `o` | open the note / in another window |
| `v` | show the note in another window, stay in the tree |
| `TAB` | fold or unfold this note, as in Org |
| `S-TAB` | unfold everything; again, fold to the top notes |
| `1`–`9` | show that many levels |
| `n` / `p` | next / previous line |
| `f` / `b` | next / previous note with the same parent |
| `u` | up to the parent |
| `j` | on a line in italics, go to where the note is shown in full |
| `k` | show only notes with a keyword, and the lines above them |
| `s` | narrow to this note and the notes under it, as `C-x n s` in Org; on the top line of a narrowed buffer, widen again |
| `w` | widen: the whole tree again, folded as it was before you narrowed, point back on that note (also `C-x n w`) |
| `g` | rebuild, keeping what is unfolded and where you are |
| `q` | close |
| mouse | click a title to open it; click elsewhere on a line to fold it |

While narrowed, the header line shows where you are
(`Narrowed: Programming languages › Functional programming`), you can
narrow further with `s`, and `S-TAB` and `1`–`9` count levels from the
narrowed note. `g` and live updates keep the narrowing; `j` widens if
the note it goes to is outside.

The buffer follows your notes: saving, creating or renaming a note
updates it, keeping what is unfolded. `C-s` searches folded notes
too and unfolds the match.

Options: `denote-graph-tree-view-levels` (levels shown at first,
default 1), `denote-graph-tree-view-move-and-open` (show the note at
point in another window as you move, default off),
`denote-graph-tree-view-show-counts` (default on).

## Options for the graph

| Option | Default | |
|---|---|---|
| `denote-graph-port` | 35921 | Websocket port (127.0.0.1 only) |
| `denote-graph-update-on-save` | t | Update the cache and graph when you save a note |
| `denote-graph-include-missing` | t | Keep links to missing notes as nodes |
| `denote-graph-preview-max-bytes` | 524288 | Most of a note shown in the reading panel |

## Security

The server listens on 127.0.0.1 only. Each time it starts, Emacs makes
a random token and writes it into a private temporary copy of the
page. Emacs ignores any connection that does not present that token.
The page can receive the graph and ask for the text of a note that is
in the graph, by its identifier. It cannot open, change or read any
other file, or run anything in Emacs. Note text is shown as text, never
as HTML, so a note cannot run code in the page. Encrypted notes are
never read, so the page cannot cause a passphrase prompt.

## Files

- `denote-graph.el`: the main file. Loading it loads the whole
  package; it holds the package's version and dependencies.
- `denote-graph-core.el`: data layer. Turns the Denote cache into
  nodes, links, a backlink index and the tree of notes. No display
  code.
- `denote-graph-server.el`: websocket server, live updates, and the
  browser commands.
- `denote-graph-sequence.el`: the links between parents and children
  in sequences, using denote-sequence.
- `index.html`: template for the page; Emacs writes the real page to a
  temporary file. Opening it directly does not work.
- `denote-graph-tree.el`: the tree of notes in the minibuffer.
- `denote-graph-tree-view.el`: the tree of notes in a foldable buffer.
- `vendor/force-graph/`: the graph library used by the page (see
  `vendor/README.md`).
- `docs/PROTOCOL.md`: the messages between Emacs and the page.
- `scripts/build.el`: build from source (see above).

## License

denote-graph is free software under the GNU General Public License,
version 3 or later; see `LICENSE`.

The graph library in `vendor/force-graph/` is
[force-graph](https://github.com/vasturiano/force-graph) by Vasco
Asturiano, under the MIT license (`vendor/force-graph/LICENSE`); the
libraries it includes are listed in
`vendor/force-graph/THIRD-PARTY-NOTICES.txt`.
