# list-mode

A base major mode for read-only Emacs tables whose every row is an object.
A derived mode supplies a list of rows, and the mode renders the table from them.

## Language

**Row**:
One object of a table, any value that answers the row generics, which a `list-row` struct or a struct that includes it does out of the box.
A row owns its cells, its child rows, its visit action and its table state through a generic function.
_Avoid_: Entry, item, record

**Key**:
The identity of a row, an `equal`-comparable value that the row answers through `list-row-key`.
The tabulated list ID is the key and never the row object, so a refresh that builds new rows keeps point.
_Avoid_: ID, identity, name

**Collection**:
The `list-collection` of `list-mode-collection.el`, one declaration of the rows that completion offers, their labels and annotations, their visit action and the opener of the collection table.
Its synchronous `rows` function serves completion while its `open` function serves the table, which may fetch asynchronously.
A `search` function replaces `rows` when completion queries a source per input, and a search collection resolves every answer through `resolve`.
The optional `sort` function orders candidate labels for the completion UI.
_Avoid_: Source, spec, collection source

**Choice**:
A cons of candidate text and its row, as `list-collection-choices` answers it.
The completion table filters the labels of the choices and annotates them from their rows.
_Avoid_: Candidate, completion item

**Context**:
The optional argument of a collection entry point that every collection callback receives.
One collection declaration uses it to serve several parents, projects or scopes.
_Avoid_: Scope, environment

**Map row**:
A row whose cells come from the `map.el` protocol, the `list-map-row` of `list-mode-map.el`.
One wrapper serves an alist, a plist, a hash table and every builtin object that `map-extras` covers.
_Avoid_: Map entry, map item, adapter row

**Tree row**:
A map row that answers child rows from a maker, the `list-map-tree-row` of `list-mode-map.el`.
A plain map row stays a leaf, so a table expands only the rows whose type carries a maker.
_Avoid_: Expandable map row, parent row

**JSON table**:
The `list-json-table` of `list-mode-json.el`, one declaration of a command, the rows it answers and the columns that print them.
A mode installs it and calls `list-json-init`.
_Avoid_: Source, spec, config

**JSON row**:
A row whose object is one parsed JSON value, the `list-json-row` of `list-mode-json.el`.
A column reads it through a JSON path.
_Avoid_: JSON entry, json row

**JSON path**:
The `:path` of a column of a JSON table, a list of object keys and array indices that names one value of a row.
An integer segment indexes an array, and a string or symbol segment names an object key.
_Avoid_: Selector, accessor

**Run**:
One execution of the command of a JSON table, synchronous or asynchronous.
A run that a later run superseded drops its answer.
_Avoid_: Fetch, execution

**Cell**:
One value of a row for one column, as the `list-row-cells` method answers it.
The first cell is a string, and the base puts the indentation of the depth in front of it.
_Avoid_: Field, column value

**Cell face**:
An entry of the `cell-faces` slot of a row: a column name and the face that paints that cell of that row.
A cell face wins over the `:face` that the column declares for every row of the column.
_Avoid_: Cell style, cell property

**Mouse face**:
The face that `list-row-mouse-face` answers for the first cell of a printed row.
The printer puts it on the text of that cell alone, so the pointer marks the cell that names the row.
_Avoid_: Hover face, row highlight

**Row help**:
The text that `list-row-help-echo` answers for the printed line of a row.
The printer puts it on the whole line, and it wins over the `COLUMN: cell` help that `tabulated-list-print-col` puts on each cell.
_Avoid_: Tooltip, echo text

**Column**:
One entry of the column vector of a table: a name, a least width, a sorter and optional properties.
A width of 0 makes the column take the space that the others leave.
_Avoid_: Field, header

**Column key**:
The `:key` property of a column of a map row, the map key that supplies its value.
A column without one, and a key that the map does not hold, answer an empty cell.
_Avoid_: Field name, attribute

**Formatter**:
The `:formatter` property of a column of a map row, a function from a column value to the text of a cell.
The default one is `list-value-text`, which renders a typed value and keeps its face and its link.
_Avoid_: Renderer, printer

**Typed value**:
An object that renders through `list-value-text`, such as a `url` record, a `list-path`, a `list-link` or a `ts` timestamp.
Its method answers the text, which may be shortened for display, keeps the value under the `list-value` text property and adds the face and the action that the type deserves, so a command never parses the printed text.
_Avoid_: Value type, rich text, object

**Path value**:
The `list-path` record of a file name, an optional position and a `kind`.
The renderer abbreviates the name, shortens it through `tired-shorten-path` when tired is loaded, paints a directory in `list-value-directory` and a missing path in `list-value-missing`, and leaves a file that exists to the face of its column.
_Avoid_: File value, filename value

**Link value**:
The `list-link` record of printed text, an action and optional help text.
The renderer keeps the text properties, paints an unfaced text run in `link` and calls the action when the link is visited.
_Avoid_: Button, clickable text

**Value action**:
What `list-value-visit` opens for a typed value, and the `RET` key and the click of a detail buffer reach it.
The type owns the action, so the mode owns no per-type key.
_Avoid_: Link handler, callback

**Detail map**:
The map that `list-row-details` answers for a row.
A value that is a container map prints as a section, a sequence joins its rendered elements, and any other value prints through `list-value-text`.
_Avoid_: Details, metadata, properties

**Container map**:
A value that a detail buffer descends into: a hash table, an alist of string or symbol keys, or a plist of symbol keys.
The test is `list-detail-map-p` and never `mapp`, which answers non-nil for a string, a plain list and a `url` or `ts` record.
_Avoid_: Nested map, submap

**Detail field**:
A line of a detail buffer that prints a label and a value.
The labels of the top map share one column, an empty value still prints its label, and `TAB` folds a section rather than a field.
_Avoid_: Entry, row, property

**Detail section**:
The block that a container map value prints as in a detail buffer.
Its heading names the key and the number of its entries, the keys of its items align within the section, and an entry whose value is nil prints its key alone.
_Avoid_: Group, subsection, table

**Detail buffer**:
The buffer of `list-detail-mode` that prints the detail map of one row.
`list-mode-show-detail` opens it, the buffer keeps its row, and `g` prints the answer again.
_Avoid_: Details view, inspector, info buffer

**Child rows**:
The rows that an expanded row prints below itself.
A row answers them through `list-row-children`, either at once or through `list-mode-set-children`.
_Avoid_: Children, kids, subrows

**Expansion**:
The state of a row that prints its child rows.
The flag lives on the row, and `list-mode-set-rows` copies it to the row of the same key.
_Avoid_: Unfold, open, drill

**Collapse**:
The state of a row that hides its child rows.
A collapse is local to the row, and its own child rows keep their state.
_Avoid_: Fold, close

**Placeholder row**:
The `list-row-placeholder` that stands in while a child fetch runs.
Its key is derived from the key of its parent, and `list-mode-set-children` replaces it.
_Avoid_: Loading row, spinner row

**Pending**:
The value of the `child-rows` slot while a fetch runs.
A mode answers `:pending` from `list-row-children` and calls `list-mode-set-children` when the answer arrives.
_Avoid_: Loading, in flight

**Stale row**:
A row that `list-row-stale-p` answers non-nil for, because the data behind it went away.
The base paints it, refuses to expand it and reports the table as stale, but it never refreshes the table.
_Avoid_: Dead row, invalid row, dirty row

**Stale mark**:
The overlay that paints the printed line of a stale row in `list-row-stale`.
`list-mode-mark-stale-rows` sets it from the rows that a window displays, the `pre-redisplay-functions` hook of the table runs that pass for every window, and a reprint erases it.
_Avoid_: Highlight, decoration, badge

**Table staleness**:
The answer of `list-mode-stale-p`, non-nil when a printed row is stale.
`list-mode--buffer-stale` reports it to `buffer-stale-function`, so `auto-revert-mode` may refresh the table, and it answers nil for the stale keys that a revert already asked for, so a refresh that cannot clear the staleness does not loop.
_Avoid_: Dirty buffer, outdated table

**Leaf**:
A row that shows no child rows, whether it never had any or a fetch answered nothing.
_Avoid_: Terminal row, empty row

**Depth**:
The number of rows that hold a row, counted from 0 at a top-level row.
The base multiplies it by `list-mode-indent` to indent the first cell.
_Avoid_: Level, nesting

**Key path**:
The list of keys from a top-level row down to one row.
A bookmark record or an export names one row of the tree with it.
_Avoid_: Path, address

**Visible rows**:
The rows that the current table prints, in display order, as `(ROW . DEPTH)` conses.
The snapshot behind them is `list-mode--visible`, and it is what a command at point reads.
_Avoid_: Listing, printed rows

**Region rows**:
The rows that the active region covers, in display order, as `list-mode-region-rows` answers them.
Both ends join, a line motion grows the region one row per step, a row object joins once, and the placeholder line names the row that owns the fetch.
_Avoid_: Selection, target rows

**Render**:
The one pass that walks the rows, fits the columns, builds the header and prints the buffer.
A render drops the cell caches and gives each row the expansion state that its key path remembers, so a mode changes a slot and reprints.
_Avoid_: Redraw, refresh, print

**Expansion memory**:
The buffer-local `list-mode--expanded-paths` hash that maps a key path to the fact that the user opened it.
It outlives the row objects, so a refresh keeps a level open even when a collapsed ancestor hides it.
_Avoid_: Expansion state, open rows, fold table

**Refresh**:
The read of new rows through `list-mode-refresh-function`, which ends in `list-mode-set-rows`.
A refresh that finds the same rows prints nothing, and any other refresh drops the cached child rows while it keeps every expanded row open by its key path, including the rows that a collapsed ancestor hides.
A refresh is never automatic: the user or `auto-revert-mode` asks for it.
_Avoid_: Reload, update, revert, refresh loop

**Fit**:
The choice of column widths for the window.
The fit measures the header and the printed cells, shares the budget with the padding between the columns, gives a flexible column the space that is left, and shrinks the widest columns together.
The flexible column keeps room for its widest cell, because the printing never truncates the last column.
_Avoid_: Layout, sizing

**Width delta**:
One column's manual widening or narrowing, as `list-mode--width-deltas` records it.
The fitting applies a delta on top of the width that it chose, so a resize keeps the change and a flexible column stays flexible.
_Avoid_: Override, manual width

**Snapshot**:
The `list-mode--visible` list and the tables that derive from it, for one render.
A command, a mouse click and an asynchronous child callback read the same snapshot.
_Avoid_: State, cache, model
