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
- `list-mode-json.el` — one `list-json-table` declaration of a command,
  the JSON rows it answers and their columns, with the synchronous and
  asynchronous run, the failure report, the staleness policy, the visit
  action and the imenu index.
- `list-mode-demo.el` — the `M-x list-demo` table of live frames,
  windows and buffers, an optional layer over `map-extras`.
- `list-mode-evil.el` — optional evil layer, one local minor mode.
- `test/` — `list-mode-test.el` for the library, `list-mode-map-test.el`
  for the map row, `list-mode-demo-test.el` for the demo,
  `list-mode-evil-test.el` for the evil layer, and
  `list-mode-test-helper.el` for the fixture row, the fixture mode and
  the macros.
- `flake.nix` — the flake parts of the house `common` input: package
  build, ERT check, package-lint, checkdoc, devShell, treefmt.

## Build and test

- `nix flake check` — the gate.  Run it before a commit.
- `nix develop -c emacs` — a real Emacs with evil, for an interactive look.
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

### Snapshot

`list-mode--visible` is the only description of what the table prints.
`list-mode--entry-by-key` and `list-mode--objects` derive from it, and
the printer attaches the row, its parent, its depth and its key path to
the whole line.  A command at point reads those properties and never
rebuilds the tree, and a region walks the same properties from point and
mark line by line.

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

### Optional layer

`list-mode.el` puts the autoloaded `list-mode-evil-auto-setup` on
`evil-after-load-hook` and calls it when evil already runs.  The setup
loads `list-mode-evil.el`, which adds its gated hook to `list-mode-hook`
and enables every open list table.  The package metadata names no evil
dependency, and `nagy.emacs.buildRequires` puts evil on the load path of
the build and of the check.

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
- The resize hook skips a table whose columns the mode did not install
  yet, and it passes its own window to the reprint.  A fit that reads
  the selected window instead overflows the window that changed.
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
  names no `map-extras` input, so its suites skip without it.
- Do not restate the version, the description, the licence or the
  maintainers in `flake.nix`.  `nagy.emacs` reads them from the header of
  `list-mode.el`, and it stops evaluation on a missing `Version:` or
  summary and on a maintainer address that nixpkgs does not know.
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

The evil suite needs evil on the load path; `nagy.emacs.buildRequires`
supplies it, through the wrapper that the ERT phase runs.  Run the suite
by hand inside `nix develop`.

The JSON suite runs `sh` one-liners, so it needs a POSIX shell and no
other dependency.  It covers both run modes, the failure that keeps the
printed rows, the key fallback, the staleness policy, the visit action
and the imenu index.

The map suite covers an alist, a plist and a hash table without a
dependency, and skips its window and keymap tests unless `map-extras` is
on the load path.  The demo suite skips every test the same way.  The
flake names no `map-extras` input, so verify both by hand with
`-L ../emacs-map-extras`.

## Dependencies

| Dependency | Required? | Why |
|---|---|---|
| Emacs 31.1 | required | `cl-defmethod` dispatches on a `cl-defstruct` type, and the table uses vector rows. |
| `map.el` | builtin | `list-map-row` reads its cells through `map-elt`. |
| `json.el` | builtin | `list-mode-json.el` parses the payload and renders an array or an object cell. |
| map-extras | optional | Widens `map.el` to windows, buffers, frames and the other builtin objects, for `list-mode-map.el` and `list-mode-demo.el`. |
| evil | optional | Only `list-mode-evil.el` needs it, and the package headers keep it out. |
