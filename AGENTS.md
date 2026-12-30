# AGENTS.md — emacs-list-mode

## Purpose

`list-mode` is a base major mode for read-only Emacs tables whose every
row is a struct object.  A derived mode supplies a list of rows, and the
mode renders the table, expands a row into child rows to any depth, sorts
each level and fits the columns to the window.  Emacs 31.1 or later.
License: AGPL-3.0-or-later.

## Layout

- `list-mode.el` — the whole library: the row structs and generics, the
  mode, the renderer, the per-level sort, the lazy expansion, the column
  fitting, the refresh pipeline, the stale marks and the mouse keys.
- `list-mode-map.el` — map-backed row adapter, `list-map-row`, whose
  cells come from the `map.el` protocol, plus `list-map-tree-row` for a
  table that expands.
- `list-mode-collection.el` — one `list-collection` declaration of the
  rows that completion offers, their labels and annotations, their visit
  action and the table opener, with entry points for reading and
  displaying one row and for opening the collection table.
- `list-mode-json.el` — one `list-json-table` declaration of a command,
  the JSON rows it answers and their columns, with the synchronous and
  asynchronous run, the failure report, the staleness policy, the visit
  action and the imenu index.
- `list-mode-demo.el` — the `M-x list-demo` table of live frames,
  windows and buffers, an optional layer over `map-extras`, and the
  `M-x list-demo-showcase` tour of the library, which needs no optional
  layer.
- `list-mode-value.el` — the typed value protocol, `list-value-text`
  and its family, the `list-path`, `list-link` and `list-time` records,
  the URL layer hook and the `thing-at-point` providers.
- `list-mode-url.el` — the layer that prints a `url` record as a link.
- `list-mode-detail.el` — the detail buffer, `list-detail-mode`, the
  map walk with its sections and counts, the folds and the command that
  opens one row's details.
- `list-mode-ts.el` — compatibility shim for the timestamp feature.
- `list-mode-prompt.el` — the optional editable trailing prompt, its
  read-only prefix, render-time state keeping, keymap and string
  history.
- `list-mode-evil.el` — optional evil layer, one local minor mode.
- `test/` — `list-mode-test.el` for the library, `list-mode-value-test.el`
  for the typed values, `list-mode-detail-test.el` for the detail
  buffer, `list-mode-map-test.el` for the map row,
  `list-mode-collection-test.el` for the collection layer,
  `list-mode-demo-test.el` for the demo, `list-mode-prompt-test.el`
  for the trailing prompt, `list-mode-evil-test.el` for the evil layer,
  and `list-mode-test-helper.el` for the fixture row, the fixture
  modes and the macros.
- `flake.nix` — the flake parts of the house `common` input: package
  build, ERT check, package-lint, checkdoc, devShell, treefmt.

## Build and test

- `nix flake check` — the gate.  Run it before a commit.
- `nix develop -c emacs` — a real Emacs with evil, for an interactive look.
- `nix shell . -c emacs -Q -L . -l list-mode-demo.el` — run the demo
  with the runtime dependencies of the package header on the load path.
  The dev shell wraps only `buildRequires`, so its Emacs lacks
  magit-section.
- `nix fmt` — the house treefmt settings; only nixfmt matches a file in
  this tree.

The flake imports `github:nagy/common` and configures `nagy.emacs`, which
supplies `melpaBuild`, the ERT run, the lint gate and the dev shell.  No
`default.nix`.

## Architecture

`mode data -> list-mode-rows -> visible walk -> tabulated-list-entries -> buffer`

A derived mode builds its rows and hands them to
`list-mode-set-rows`.  `list-mode--walk` sorts each sibling list, loads
the child rows of an expanded row, and returns one
`(ROW DEPTH PARENT PATH CELLS)` list per printed line.  The renderer turns
that snapshot into `tabulated-list-entries`, fits the columns, and prints.

### Rows

A row is any object that answers the row generics.  `list-row`, the
base struct, holds `key`, `expandable`, `expanded`, `child-rows` and
`cell-faces`, and a struct that includes it adds its own slots; that
is the shortest way into a table.  A generic function owns each
behavior: `list-row-cells`, `list-row-children`,
`list-row-expandable-p`, `list-row-visit` and `list-row-stale-p`.  The
state that the table keeps on a row is a generic too: `list-row-key`,
`list-row-expanded`, `list-row-expandable`, `list-row-child-rows` and
`list-row-cell-faces`, of which the middle three carry a
`(setf ...)` method.  The base answers every behavior for any object,
and the faces and the staleness test answer nil by default, so a mode
that already has records of its own defines the four state methods and
`list-row-cells` on them and hands them over as they are.
The struct accessors are private, `list-row--key` and its family, so
no call site reads a slot that a foreign row could not answer.
Expansion state lives on the row object, and `list-mode-set-rows`
carries it over by key.  A column declares a face through its `:face`,
a row overrides it through `list-row-cell-faces`, and `list-cell`
names the face of one run inside a cell.  The base paints them during
the render, and a run keeps the face it names.

### Collections

A `list-collection` holds one row collection and its two operations.
Its `rows` function answers synchronously, usually from a cache, the
rows that completion offers, or its `search` function answers the rows
matching the current input when the source cannot be enumerated
locally; `open` opens the table of the same collection and may fetch
asynchronously.  A search collection resolves both selected and raw
input through `resolve`, and its completion table caches the last rows
for annotation.  Every callback
receives the optional context of the entry point, so one declaration
serves several scopes.  `list-collection-completion-table` builds
standard `completing-read` metadata for the category, annotation and
candidate sort of the collection, and `list-collection-read-row` returns a selected
row or the row that an explicit `resolve` function answers for typed
input.  `list-collection-display` refuses a stale row and visits it
through the collection `visit` function or `list-row-visit`, while
`list-collection-display-list` calls the opener.  The collection
names no command symbols; a project writes the commands that call the
entry points, so its public names and autoload cookies stay put.

### Snapshot

`list-mode--visible` is the only description of what the table prints.
`list-mode-before-render-functions` runs at the start of
`list-mode--render`, before the print replaces the table text, and
`list-mode-after-render-functions` runs at the end, after point and
window positions restore, for a derived mode that adds buffer text of
its own, such as a prompt.
`list-mode--entry-by-key` and `list-mode--objects` derive from it, and
the printer attaches the row, its parent, its depth and its key path to
the whole line.  A command at point reads those properties and never
rebuilds the tree, and a region walks the same properties from point and
mark line by line.  `list-mode-goto-key-path' walks them the other way:
it expands the rows above a key path and moves point to the line of the
deepest key, so a bookmark record or another mode opens the row that it
names.  It answers nil while a fetch above the target still loads, and
the caller retries when the answer arrives.

### Prompt

`list-mode-prompt.el` adds one editable trailing prompt line below a
table and owns only its buffer mechanics.  A derived mode sets
`list-mode-prompt-prefix-function`, `list-mode-prompt-submit-function`,
`list-mode-prompt-enabled-function` and `list-mode-prompt-disabled-text`,
then enables `list-mode-prompt-mode`.  The prompt records its draft,
point offset and non-selected window points in
`list-mode-before-render-functions`, writes itself back in
`list-mode-after-render-functions`, marks the table text read-only and
keeps a local minor mode with the prompt keymap active only while point
is on the prompt line, including a disabled prompt.  The mode supplies
the meaning of the prompt and its history contents; the prompt supplies
previous and next history navigation over strings.  The prefix
string may carry faces of its own; the stretches without a face
take `minibuffer-prompt`.  The evil layer binds normal-state `RET`
on `list-mode-prompt-local-mode` to `list-mode-prompt-submit`.
`list-mode-prompt-focus` moves point to the end of the prompt.
The evil layer remaps the insert commands to the prompt and enters
Insert state: `i`, `a`, `A` and `O` go to the prompt input end, while
`I` and `gI` go to its beginning.
The layer remaps `evil-change` to a custom operator because `cc` is
the operator plus the linewise shortcut motion, not a command of its
own; `cc` clears the prompt input and enters Insert state, while every
other change motion delegates to `evil-change`.

### Staleness

A row says through `list-row-stale-p` that the data behind it went away.
The base only reports that answer: `list-mode-mark-stale-rows` paints the
printed line in `list-row-stale`, `list-row-expandable-p` answers nil,
and `list-mode--buffer-stale` answers `buffer-stale-function` from the
printed rows, so `auto-revert-mode` may revert the table.  The mark is
an overlay that evaporates when a reprint erases its line, and the
buffer-local `pre-redisplay-functions' hook calls the pass for every
window that is about to show the table, so a data change that no window
event reports still names the rows that went out of date.  That pass
runs on every redisplay, so a stale test must stay cheap: a mode with an
expensive test leaves `list-row-stale-p` at nil and sets
`list-mode-stale-function`.  A revert records the stale keys that it
asked for, and the same set answers nil until the printed rows change,
so a refresh that cannot clear the staleness does not loop under
`auto-revert-mode`.

### Typed values

`list-mode-value.el` renders a value by its type through
`list-value-text`, a generic whose methods answer one string or one
`(TEXT . PROPERTIES)` cell.  The text carries the value under the
`list-value` property, so a command reads the value and never parses
the printed text.  `list-value-section` answers a section descriptor
`(TYPE . VALUE)` for a value that a detail leaf should carry as that
section type, or nil to keep the entry key path.  A URL shortens through `buffer-url-pretty-print`
when buffer-url is loaded, and a path through `tired-shorten-path`
when tired is loaded; each call sits behind `fboundp`, because the
headers name neither dependency.  `list-value-visit` opens it, `list-value-things`
names it for `thing-at-point`, and `list-value--install-things` adds
the `url` and `filename` providers, with their bounds and motion
providers, to a table buffer and to a detail buffer alike.
`list-path` is a small record of a file name, a line and a column,
`list-link` pairs printed text with an action that
`list-value-visit` calls, and `list-time` carries a time, format,
zone, face and help text.  `list-format-time` wraps `format-time-string`
as the one date formatter of the value layer: `list-time`, `ts` and
`list-json-format-time` all route through it, so one advice reaches
every table and detail buffer.  A stamped value that already carries a
face keeps its properties, and a plain stamp takes `list-value-time` or
the face of the value.  `list-cell` and `list-mode--paint-unfaced` also
keep an existing `face` or `font-lock-face`.
The map row renders its cells through `list-value-text`, so a URL or
a path prints as a link without a formatter of its own.  A JSON row
keeps its own cell formatter and renders its detail values through the
value layer.  `list-mode-url.el` adds the `url` method;
`list-value--layers` maps a value type to the feature that renders it,
and the default method loads that feature on the first value of the
type, so no URL layer loads at the load of the base.  `ts` is a
required dependency, and the `ts` method lives in `list-mode-value.el`.

### Details

A row answers `list-row-details` with a map, and `list-mode-show-detail`
(`d`) prints it in a `list-detail-mode` buffer, which derives
`magit-section-mode`.  The command and `list-detail-show` refuse a stale
row as a visit does.  The walk takes its
shape from the type of each value: every map entry is a child section of
the section that holds the map, a container map is a heading section
whose heading names the key and the count, a sequence joins its
rendered elements, and any other value is a field line.  A scalar or
nil entry is a headingless leaf section, as a file line is a leaf
section of a magit status section, so it carries a section identity but
has no `content` marker and cannot fold.  A typed value may name its
leaf's section type and value through `list-value-section`.  A nil value in a section
prints its key alone, the labels of the top map share one column, and
the keys of the items of a section align within it.  A string key
prints as written and keeps its text properties, so a key carrying a
`list-value` property answers `RET` and a click like a value.  The top map sits
in one root section, and its field lines are child sections of that
root.  A top-level section heading starts on a blank line, as one
section of a magit status buffer follows the next, a nested section
heading follows the line above it, and the buffer holds none above its
first line.
`list-detail-keys`
answers the display order, and `list-detail-map-p` is the strict
container test.  A section is a `magit-section' section:
`magit-insert-section` wraps a heading section with its heading and
body, `magit-insert-heading` writes the heading and its count, paints
them with `magit-section-heading` and `magit-section-child-count`, and
sets `content` to the line where the body starts.  A leaf entry sits in
`magit-insert-section` without `magit-insert-heading`, so it has no
`content` marker.  `magit-section-mode` supplies `TAB`, the mouse,
`M-n` and `M-p`, `^` and the level commands.  The visibility cache of
`magit-section` keys a fold by the key path of the section, so a
reprint keeps it and the mode owns no fold table.
`list-detail-render` finds the section that held point by
`magit-section-ident`, so point returns to its heading or leaf line.
`n` and `p`
move to the next and the previous line, as the keys that
`tabulated-list-mode` gives a table, and evil keeps `j`, `k` and `n`
for its own motions in the normal state.  `list-detail-mode-map`
remaps `evil-ret` to `list-detail-visit-value`, so the evil normal
state visits the value at point as `RET` does.

### Optional layer

`list-mode.el` puts the autoloaded `list-mode-evil-auto-setup` on
`evil-after-load-hook` and calls it when evil already runs.  The setup
loads `list-mode-evil.el`, which adds its gated hook to `list-mode-hook`
and enables every open list table.  `list-detail-mode-map` carries its
own `evil-ret` remap, so a detail buffer takes it without
`list-mode-evil-mode`.  The package metadata names no evil dependency,
and `nagy.emacs.buildRequires` puts evil on the load path of the build
and of the check.

### Map rows

`list-mode-map.el` adds one row type, `list-map-row`, whose `object` slot
holds a map and whose `list-row-cells` method reads a `:key` from each
column's plist and prints the value through the column's `:formatter`.
It requires the builtin `map` alone; `map-extras` widens the protocol to
the builtin objects, so the window, buffer, frame and process tables need
no row type either.  The column properties ride the one
`list-mode-columns` vector because the fit, the header and the sort key
all address it by name.  A map row is a leaf; `list-map-tree-row` adds a
`child-maker` slot and a `list-row-children` method for a table that
expands.

### JSON tables

`list-mode-json.el` prints the rows that a CLI command answers as JSON.
One `list-json-table` holds the command, the row selection, the
columns and the refresh policy, so a consumer builds one value and
`list-json-open` or a mode body takes one argument.  The payload
parses to alists with symbol keys, and a column reads a value through
its `:path`, a list of object keys and array indices.  `list-json-row`
is a leaf that includes `list-map-row` and holds the parsed value.  A
synchronous run waits for the process, an asynchronous run settles in
a sentinel, and both share the parse, the failure report and the row
printing.  A generation counter on the buffer drops the answer of a
run that a later one superseded.  A failed run reports its exit status
and the first diagnostic line, and keeps the printed rows.  The
`:stale` policy answers `buffer-stale-function` for the whole table
and turns on `auto-revert-mode`, so a declared poll actually happens.

### Demo

`list-mode-demo.el` prints the live frames, their windows and the buffer
of each window, with every cell read through `map-elt`.  It loads
`map-extras` when it runs, so the package headers stay free of it.  Each
level answers different keys, so one `:key` per column cannot serve all
three and the demo row computes its own cells; the column properties
still drive the header, the fit and the sort.  The demo declares the
faces of its Kind and Mode columns in the `:face` of the column, so
every level paints those cells without a formatter and the row type
declares no face at all.  A row over a dead frame, window or buffer is
stale, and its cells print the object itself rather than reading a key
that `map-elt` refuses on a dead object.

The same file carries `M-x list-demo-showcase`, the tour of the library,
which needs no `map-extras`.  Its rows hold a `list-demo-entry`, a
sample project or one of its releases, so every level answers the same
cells and the same sorters.  A project expands into its releases, at
once for alpha and from a timer for delta, which answers `:pending` and
lets `list-mode-set-children` deliver the rows.  The table declares a
face per column, a status face per row, a `list-cell` run per tag and
the mouse help of a row.  Its `list-row-visit` opens the detail buffer,
so `RET` and `o` reach the typed values, the sections, the counts and
the folds of the detail layer.  The detail map builds Name, Status and
Tags through the same helpers as the cells, so a value looks the same
in both buffers.  `M-x list-demo-showcase-display` declares a collection
over the same four top-level rows, annotates each project with version
and status, and visits the chosen row through its `list-row-visit`.

## Rules

- The tabulated list ID is `list-row-key`, never the row object.
  `tabulated-list-print` restores point with `equal`, and a row whose
  child rows loaded no longer compares equal to a fresh row of the same
  data.  Enforced by `list-mode-set-rows-keeps-point-on-the-same-key`.
- Do not add a parent slot to `list-row`.  A parent slot beside a child
  slot makes a cycle that `equal` follows forever.  The render carries
  the parent instead.
- A row key must stay unique in one table and stable across a refresh.
  The key path keys on it.  A repeated key prints each line with its own
  row from the print queue and warns, but point keeping and the key path
  still name the first row.
- A row is a protocol, not a struct.  `list-mode-set-rows`,
  `list-mode-set-children` and `list-mode-forget-children` test no row
  type: an object that answers no row generic fails in that generic,
  which names its type.  `list-mode-set-rows` takes any sequence of
  rows, converts it through `seq-do` because `seq-into` refuses a
  sequence of its own, refuses a string, and puts the previous rows
  back when the print of the new ones fails, so a bad answer keeps the
  lines that the table already showed.
- The table state of a row is a generic too.  `list-row-key`,
  `list-row-expanded`, `list-row-expandable`, `list-row-child-rows`
  and `list-row-cell-faces` are the public names, and the struct
  accessors keep the `list-row--` prefix, so no call site reads a slot
  that a row type of a mode's own could not answer.
  `list-row-cell-faces` stays read-only, because the base reads a face
  declaration and never writes one, and it answers nil, so a row type
  that paints nothing pays no method; a test that changes the faces of
  a struct reaches the slot.
- The line properties cover the newline, not `1- (point)`.  A refresh
  restores point with `move-to-column`, which clamps to the end of a
  shortened line, and a command there must still find the row.
- A row declares its mouse help through two generics, and the printer
  attaches both: `list-row-help-echo` paints the whole line, the
  newline included, and wins over the `COLUMN: cell` help that
  `tabulated-list-print-col` puts on each cell, and
  `list-row-mouse-face` paints the cell that names the row.  A mode
  therefore never replaces `tabulated-list-printer`, which would erase
  the row properties that every command reads.  The mouse span counts
  characters and not columns, skips the padding and the indentation,
  and stops at the end of its column, because `tabulated-list-print-col`
  truncates a long cell and the span would reach into the next one.
- A region takes its far end from the larger of point and mark.  A
  linewise evil range puts that end on the line below the selection
  until a command's `:exclude-newline' pulls it back onto the last
  selected row, so a command of the layer that reads the region carries
  that property.  The line properties cover the newline, so the newline
  of the last selected row names that row alone.  Both ends join and one
  row object joins once, so a line motion grows the region one row per
  step.  `list-mode--line-row-at` resolves the placeholder row for
  `list-mode-region-rows` and for the commands alike.
- Sort each sibling list, never the flat entry list.  `tabulated-list-print`
  must run with `tabulated-list-sort-key` bound to nil, or a child row
  separates from its parent.
- The first cell of a row must be a string.  The base prepends the
  indentation to it, and a cons or image cell cannot hold text in front.
- A face is declared, never painted.  A column carries a `:face` for
  every row of that column, `list-row-cell-faces` overrides it for one
  row under the name of the column, and `list-cell` names the face of
  one run of a cell.  The base paints the copy that it prints, on the
  cell text alone, so the indentation of a deep row keeps no face.
  A run face wins over the row face, which wins over the column face,
  and the last two paint only the runs that name none.  The fit and
  the `t` sorter read the text alone, so a property changes neither a
  width nor an order.
- `list-mode--check-faces` reports a declaration that names no column
  or no face, and `list-mode--face-warnings` keeps it to one warning
  per table.  A face spec that is a list passes, because no predicate
  validates an anonymous face and `facep` rejects one.
- A stale row is a report, never a refresh.  The base paints it,
  refuses to expand it and answers `buffer-stale-function`, and the
  user or `auto-revert-mode` decides whether the table prints again.
  Never reprint from the staleness path: point and the marks must stay
  put until a refresh is asked for.
- The stale mark is an overlay over the cells of the printed line, not
  a change to the cell text.  It covers the cells alone, from the
  indentation of the depth to the newline, so the indentation keeps no
  face, and it carries `evaporate`, so a reprint that erases the line
  drops it.  The mark pass reads only the rows that a window displays,
  and `list-mode--mark-line` must not stack a second mark on a line
  that already carries one.
- The mark pass runs from the buffer-local
  `pre-redisplay-functions` hook, once per redisplayed window, because
  a data change reports no window event and Emacs repaints nothing
  else.  It must not reprint, and `list-row-stale-p` must stay cheap:
  an expensive test belongs in `list-mode-stale-function`.  A mode
  that answers an expensive row test pays it on every redisplay of
  every table window.
- `list-mode--buffer-stale` remembers the stale keys that a revert
  already asked for and answers nil for the same set, or
  `auto-revert-mode` reprints a table that cannot clear its staleness
  on every poll.  A fresh set, an empty set or a changed row set asks
  again.
- A stale row does not expand: `list-row-expandable-p` answers nil and
  `list-mode--visible-children` loads nothing, because the child maker
  would read the data that went away.  The bulk expansion commands
  skip the row, and `list-mode--check-fresh` names `g` for a command
  that reaches it.
- A cells method that signals answers empty cells with one warning per
  table, in `list-mode--raw-cells`, and `list-mode--cell-warnings`
  keeps an automatic refresh from warning on every poll.  A refresh
  must still work on a table whose row lost its data.
- `list-mode-set-rows` prints nothing for an `equal` list.  A row that a
  mode builds anew starts with no cached children; a row object that the
  mode reuses keeps its cache, and `list-mode-forget-children` drops it.
  `list-mode--expanded-paths` remembers the state by key path, and
  `list-mode-set-rows` records the whole old tree into it, so a rebuild
  keeps a level open even below a collapsed ancestor.
- `tabulated-list-print` restores point by ID, so a row that left the
  table strands point at `point-min`.  `list-mode--render` therefore
  falls back to the nearest printed ancestor of the old key path, which
  covers a delivered child fetch and a collapse of the subtree.  The
  fallback runs only when the row key is gone: a row that moved under
  another parent keeps the point that the print gave it.
- `tabulated-list-print` erases the buffer and updates only the buffer
  point, so an unselected window that shows the table falls to
  `point-min` on every reprint, including the refit of a width change,
  and the start of the selected window falls back too.
  `list-mode--render` records the key path and column of the point and
  start of every window that shows the table, then restores them after
  the print; the selected window keeps its point through the buffer
  point.  A row that moved under another parent follows its key, and a
  row that left falls back to the nearest printed ancestor.
- A reprint keeps the unchanged prefix lines when the fitted format,
  padding and header-line mode stay the same.  `list-mode--render-lines`
  holds the signature of each printed line, a path, depth, painted cells,
  help text and mouse face, and the render keeps the longest matching
  prefix.  The kept lines are restamped with the new row objects and
  only the suffix is deleted and printed again.  Before keeping the
  prefix, the render checks that each printed line still carries the
  snapshot's key path, depth, ID and cells, so a foreign print or sort
  falls back to `tabulated-list-print`.  A right-aligned column also
  falls back, because its neighbor cells set the previous column's fit,
  and so do a fake header line, a changed format or no kept prefix.
  `tabulated-list-print` has no line-level update mode that compares
  cell content.  Clear `list-mode--rendered-p` before editing the buffer
  so a failed render lets the rollback print the whole table.
- A column sorter is a predicate of two rows, not of the entries that
  `tabulated-list-format` documents.  The table sorts its tree before it
  builds the entries, and a sorter copied from another library breaks
  here.
- `list-mode-set-children` finds the buffer that prints its row, so a
  fetch callback may run in a process buffer or any other buffer.
- The column budget excludes `tabulated-list-padding` and the pads that
  `tabulated-list-print-col` inserts between the columns.  A fit that
  spends the pads as widths overflows the window by one column per pad.
- The fitting starts from the declared columns alone.  `{` and `}` record
  a width delta in `list-mode--width-deltas`; never let a fitted or
  widened `tabulated-list-format` become the fit base, or a flexible
  column stops being flexible.  A delta on the flexible column takes its
  room from the other columns.
- The fit measures the flexible column like any other, and its widest
  cell is a floor that the other columns give way to down to their own
  header floors.  `tabulated-list-print-col` never truncates the last
  column, so a fit that skipped its cells printed past the window edge.
  A column with a wide content and a short label declares `:min-width`,
  or the fit shrinks it to the few characters of its header.
- The resize hook and the buffer-local `text-scale-mode-hook` skip a
  table whose columns the mode did not install yet.  Both refit through
  one helper that measures `window-body-width` with `'remap`, so text
  scaling narrows the budget, and it passes the window it measured to
  the reprint.  A fit that reads the selected window instead overflows
  the window that changed.
- A map row carries its `:key` and `:formatter` in the plist of the
  column, never in a second vector: the fit, the header and the sort key
  address one `list-mode-columns`.  The `:face` of a column rides the
  same plist, so a table declares its paint where it declares its
  columns.
- A map row reads a cell through `map-elt` alone, with a sentinel
  default for an absent key, and never through `map-contains-key`: a
  keymap is a list to `map-contains-key`, which answers nil for a
  binding that `map-elt` returns, so a keymap table would print empty.
- A map row must answer text.  `list-mode--cell-text` measures a cell for
  the fit and for the `t` sorter and answers an empty string for anything
  but a string or a `(TEXT . PROPERTIES)` cons, so a formatter runs
  before a cell reaches the base, and the first cell stays a string for
  the indentation.
- A value renders through `list-value-text` and tests no `mapp`.  Emacs
  answers `mapp` for a string, a plain list and a vector, and
  `map-extras` widens the protocol to a `url` and a `ts` record, so a
  map test would print a URL as a section of its slots.
- The `list-value` text property carries the raw value, and a command
  never reads the printed text.  A shortened label therefore browses the
  real URL and opens the real file, and `thing-at-point` answers the
  value at point through `list-value-things`.
- A proper list is a sequence that joins its rendered elements, and a
  list whose cdr is a property list of symbol keys is a cell that passes
  through to the printer.  Without that test a list that starts with a
  string, such as `("a" 2 t)`, would read as a cell.
- A method for a struct type must follow the `cl-defstruct` that defines
  it, because `cl-defmethod` refuses the type before then with "Unknown
  specializer".  The `url` and `ts` methods therefore sit in their own
  files, and `list-value--layer-now` loads the layer on the first value
  of the type, which is the only moment when the type exists.  Never
  load a layer at the load of the base, and never use
  `with-eval-after-load`: package-lint refuses that form in a package.
- A details map is walked in `map-keys` order.  An alist and a plist
  keep the order in which a consumer wrote them, and a hash table keeps
  no order, so `list-detail-keys` sorts its keys for a stable buffer.
- `list-detail-map-p` is the strict container test and never `mapp`, for
  the reason above.  `nil` is the empty alist, so an empty section is a
  hash table.
- The detail walk infers the shape: a container map is a heading
  section, a sequence joins, a nil value in a section prints its key
  alone, and any other value is a field.  A consumer declares no field
  list, no section list and no count.
- Every map entry is a child section, as an item of a magit status
  section is a section of its own.  A container map entry is a heading
  section with a `content` marker; a scalar or nil entry is a headingless
  leaf section with no `content` marker, so it cannot fold.  A typed
  value may name a section through `list-value-section`; the leaf then
  carries that section type and value instead of the key path.  The count in
  a heading is the number of child sections, and the key path of an entry
  includes the entry key, so a leaf has an identifier of its own and
  point returns to it.  Blank separator lines belong to the parent or
  root section, not to either neighbor.
- The labels of the top map align in one column across the whole buffer,
  and the keys of the items of a section align within that section.
  A section of the top map is flush; a section within a section indents
  by `list-detail-indent`.  The alignment counts the display width, so
  a key of wide characters lines up with an ASCII one.  A top-level
  section heading starts on a blank line, a nested heading follows the
  line above it, and a buffer holds none above its first line or below
  its last.
- A fold belongs to `magit-section', never to this package.  The render
  wraps the detail map in one root section, wraps every map entry in a
  child section through `magit-insert-section`, and calls
  `magit-insert-heading` for a heading section, which writes the heading
  with its count and sets the `content` slot to a marker, because that
  slot is where folding starts and a heading that grows would leave an
  integer behind.  A leaf entry gets no heading and no `content`
  marker.  The heading and its count paint in
  `magit-section-heading` and `magit-section-child-count`, so a theme
  styles them as it styles Magit, and the detail layer declares no
  heading face of its own.  The mode derives
  `magit-section-mode`, so its keymap, mouse, motions and level commands
  reach the buffer, and the visibility cache of the library keeps a fold
  across a reprint by the key path.  The mode turns
  `magit-section-highlight-current` off in its buffer, because that
  highlight paints a whole section with a background and covers the
  faces of the values.  The render calls
  `magit-section-show` on the root after the print, because the cache
  restores the hidden state but no overlay.
- The render gives every line both the `face` and the `font-lock-face`
  property.  Font-lock unfontifies `face` when it runs, and
  `font-lock-face` reaches the screen only then, because font-lock
  aliases it; a buffer without font-lock displays `face` alone.
  `magit-insert-heading` paints the heading and its count with
  `font-lock-face`, so the render copies that line to `face` as well.
- The mode clears the visibility cache and replaces the old root section
  with an empty one, so a buffer that shows another row inherits no fold:
  with `magit-section-preserve-visibility' nil the insert copies the
  visibility of the old tree, not of the cache, and that tree belongs to
  the old row.  The empty root also keeps
  `magit-section-post-command-hook` safe before the first render, because
  a derived mode can enter the mode while its data is still loading and
  the hook reads `magit-root-section` after every command.
- `magit-insert-section` does not name the root on any position, so the
  render names `magit-root-section` on every position that names no
  section.
  Without it a blank separator line reads a nil section, and
  `magit-section-post-command-hook` signals and Emacs drops it from
  `post-command-hook`, while the level commands signal too.
- The detail line does not wrap: `magit-section-mode` truncates.  A
  reader who wants wrapped values turns on `visual-line-mode`.
- The detail renderer coerces the answer of `list-value-text` through
  `list-value--text-string`, because `insert` takes a string and a cell
  cons is not one.  A newline in the text becomes a space, because a
  field prints on one line.
- A sequence renders each element through `list-value--text-string` and
  not `mapconcat` of `list-value-text`: an element may answer a cell
  cons, which `mapconcat` cannot join.  A one-element list is a
  sequence; only a non-empty property list makes a cell, because a
  propertyless cell prints as its own text.
- The motion provider of `thing-at-point` walks past a value, and past
  the runs that answer another thing, so a repeated `forward-thing`
  reaches the second value of a line and never signals.
- A path asks the file system for its kind when the record holds none,
  so a store path that no build reached paints `list-value-missing` and
  a directory paints `list-value-directory`, which inherits
  `dired-directory` and the `font-lock-function-name-face` under it, so
  a directory paints as Dired paints it before Dired loads.  A file that
  exists keeps the face of its column, as the reader's tooling paints
  it.  A caller that stats once sets `kind` and pays no stat at print.
- A `list-link` keeps the text properties of its text, paints only the
  runs without a face in `link`, and its `list-value-visit` calls its
  action.  A string key of a detail map keeps the properties that a
  mode puts on it, so a key carrying a `list-value` property, such as a
  link, visits and copies like a value.
- A display text may shorten: `buffer-url-pretty-print` for a URL and
  `tired-shorten-path` for a path, each guarded with `fboundp`.  The
  `list-value` property keeps the real value, so a shortened label
  still browses the real URL and opens the real file.
- The showcase paints Name, Status and Tags in the table and in the
detail buffer alike, because both read the same helper: the column
carries the face of Name, `list-row-cell-faces` the face of Status,
and `list-cell` the runs of Tags, and the detail map prints those
same cells.  A column `:face` reaches the table alone, because the
detail buffer renders values and reads no column.
- A table of live objects refreshes through `list-mode-reprint`.  Two map
  rows that wrap the same object compare `equal`, so
  `list-mode-set-rows` finds no change in a list of them.  A live tree
  also drops its cached children first, or a new window or buffer under
  an expanded row never prints.
- A plain map row is a leaf.  `list-map-tree-row` is the one row type
  that expands, and its maker answers rows, never objects.
- A child key carries the key of its parent.  Two windows may show one
  buffer, and a key must stay unique in the whole table, so the buffer
  row objects must not key on the buffer alone.
- The one `list-json-table` holds the command, the columns and the run
  policy.  The buffer-local variable and the struct type share the name,
  so a mode sets `list-json-table` and calls `list-json-init`, the way a
  list mode sets `list-mode-columns` and calls `list-mode-init`; it never
  wires the refresh or the staleness function by hand.
- A collection declaration keeps synchronously available rows separate
  from the table opener, which may fetch asynchronously, and takes an
  explicit `resolve` hook for raw input.  It names no command symbols;
  the project writes its commands, names and autoload cookies.
- `list-json-init` resets the run state of the buffer, the last-run time
  and the key warning, so a reused buffer starts with a clean table.
- A JSON column names a `:path` and never the `:key` of a map row.  An
  integer segment indexes an array, a string or symbol segment names an
  object key, and the walk falls back from a string to the symbol of
  its name because `json-parse-string` interns an object key.
- A column vector is self-evaluating, so a computed formatter or sorter
  in a literal vector never runs.  Write the columns with a backquote
  and a comma, and never store a `(list-json-truncate 8)` form as data.
- A JSON row key comes from a declared `:key` path.  A row whose key is
  absent falls back to its index with one warning per table, because a
  reordered answer moves point; never fall back silently.
- A synchronous run and an asynchronous run share one process path.  The
  synchronous waiter settles the run itself, with a sentinel that does
  nothing, and then bumps the generation, so a sentinel that arrives late
  drops its answer.  The settle drains both pipes before it reads or
  kills a buffer, because Emacs reports the exit of a child before it has
  read the pipe, a garbage collection between the spawn and the wait is
  enough to lose the answer, and the standard error of a child is a
  process of its own; see "(elisp) Accepting Output" for the race.  A
  child writes nothing into a buffer that outlived it either: a sentinel
  and a filter both signal on a killed buffer, which ends a batch run, so
  give the standard error of a child a sentinel of its own and never let
  a live pipe outlive the buffer it fills.
- A failed run reports the exit status and the first diagnostic line and
  keeps the printed rows.  A table that lost its command output must
  still show the last answer that it had.
- A failed run records the attempt in `list-json--last-run` as well as a
  successful one, so a numeric `:stale` policy retries at its own pace and
  not on every poll of `auto-revert-mode`.
- A JSON table's `:stale` policy is the whole-table answer and turns on
  `auto-revert-mode`, so `:stale nil` is the way to leave a table alone.
  The pass answers nil while a run is in flight, so a poll never kills the
  answer that it waits for, and the row staleness of the base does not
  apply while a policy is set.
- The JSON row is flat.  A tree row that includes `list-json-row` may add
  a child maker later, but a plain JSON row stays a leaf.
- The demo keeps `map-extras` out of the package headers.  The mode and
  the command load it and report it through a `user-error`; the flake
  names no `map-extras` input, so its suites skip without it.  The
  showcase needs no `map-extras`, because its rows wrap plain data.
- Do not restate the version, the description, the licence or the
  maintainers in `flake.nix`.  `nagy.emacs` reads them from the header of
  `list-mode.el`, and it stops evaluation on a missing `Version:` or
  summary and on a maintainer address that nixpkgs does not know.
- The prompt module owns buffer mechanics and no shell or application
  semantics.  `list-mode` keeps its table focus and gains only the paired
  render hooks; the prompt reads its state at the render boundary rather
  than tracking every buffer change through a post-command and
  after-change pair.  The prompt input is not read-only text and the
  table is not a globally read-only buffer, so the prompt marks the table
  text read-only after each render.
- The prompt history is a buffer-local list of strings, newest first,
  with its browsing index and draft kept separately.  `list-mode-prompt-set-input`
  resets the browsing state so a programmatic recall or submit cannot
  leave a stale history index behind.
- The evil layer stays optional: keep the dependency out of the package
  headers, and name evil in `nagy.emacs.buildRequires` so the build and
  the check still load it.
- `list-mode.el` carries the evil setup, and the block sits after
  `(provide 'list-mode)`: the setup loads the layer back, so a require
  before the provide would load this file again.
- The layer guards its `(require 'evil)` with `fboundp`, because the
  setup runs from `evil-after-load-hook`, which evil runs before it
  provides its feature, so a plain require recurses at that moment.
- A remap key in `list-mode-evil-keys` stays a `[remap COMMAND]` vector.
  `key-parse` turns the string form into literal characters.

## Conventions

- Prefix public names with `list-` and private names with `list--`.
  Files share the `list-mode` package name.
- Write every docstring in the imperative for a function and as a noun
  phrase for a variable.
- Declare `(pure t)` only for a function whose answer comes from its
  arguments alone, and never for a function that fills a cache, prints or
  moves point.
- Name a row type `<feature>-row` and include `list-row` in its
  definition.
- Put a design decision in the `;;; Commentary:` of the file that owns
  it, and a term whose meaning the code and `README.org` could disagree
  about in `GLOSSARY.md`.

## Testing

`test/<unit>-test.el` holds one library, and the `test/*-test.el` glob in
the flake loads every suite.  `list-mode-test-helper.el` carries the
fixture row type, the fixture mode, the `list-mode-test--with-table` and
`list-mode-test--with-shown-table` macros and the helpers that every
suite reads.  A suite with columns of its own, like the map suite,
defines its own fixture mode and print macro over those helpers.  A test
of a stale mark needs a window, because the mark pass reads the rows
that a window displays; the helper displays the table in the selected
window and puts the previous buffer back.  Batch redisplay runs no
`pre-redisplay-functions', so a test of the hook calls
`run-hook-with-args' itself, and the real tty behavior needs a manual
check.

The evil suite needs evil on the load path, which `nagy.emacs.buildRequires`
supplies through the wrapper that the ERT phase runs.  `magit-section`
and `ts` come from the package header, so the build installs them for
every suite.  Run the evil suite by hand inside `nix develop`.

The prompt suite covers rendering, editing, keymaps, reprint state,
non-selected window points, recentering, disabled prompts and history,
and needs no optional library.

The JSON suite runs `sh` one-liners, so it needs a POSIX shell and no
other dependency.  It covers both run modes, the failure that keeps the
printed rows, the key fallback, the staleness policy, the visit action
and the imenu index.  The collection suite covers choices, completion
metadata, history, typed-input resolution, stale-row refusal, visit and
table-open hooks, and needs no optional library.

The map suite covers an alist, a plist and a hash table without a
dependency, and skips its window and keymap tests unless `map-extras` is
on the load path.  The demo suite skips its map tests the same way, and
its showcase tests need no `map-extras` and never skip.  The flake names
no `map-extras` input, so verify both by hand with
`-L ../emacs-map-extras`.

## Dependencies

| Dependency | Required? | Why |
|---|---|---|
| Emacs 31.1 | required | `cl-defmethod` dispatches on a `cl-defstruct` type, and the table uses vector rows. |
| magit-section | required | `list-detail-mode` derives `magit-section-mode` and folds the sections of the detail buffer through it. |
| `map.el` | builtin | `list-map-row` reads its cells through `map-elt`. |
| `json.el` | builtin | `list-mode-json.el` parses the payload and renders an array or an object cell. |
| `url-parse.el` | builtin | `list-value-text` renders a `url` record as a link. |
| `thingatpt.el` | builtin | The value layer adds the `url` and `filename` providers. |
| map-extras | optional | Widens `map.el` to windows, buffers, frames and the other builtin objects, for `list-mode-map.el` and `list-mode-demo.el`. |
| evil | optional | Only `list-mode-evil.el` needs it, and the package headers keep it out. |
| `ts` | required | `list-time` and `ts` timestamp values, and the `list-mode-demo.el` showcase, need it; the package header names it. |
| buffer-url | optional | `buffer-url-pretty-print` shortens the text of a URL value. |
| tired | optional | `tired-shorten-path` shortens the text of a path value. |
| marginalia | optional | `list-value-time` inherits the `marginalia-date` face, so a timestamp takes the face of a Marginalia date; a session without it paints the time in the default face. |
