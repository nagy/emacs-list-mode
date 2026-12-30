;;; list-mode-json.el --- Tables from the JSON of a CLI command -*- lexical-binding: t; -*-

;; Copyright (C) 2026  Daniel Nagy

;; Author: Daniel Nagy
;; URL: https://github.com/nagy/emacs-list-mode
;; Keywords: convenience
;; This file is not part of GNU Emacs.

;; This program is free software: you can redistribute it and/or
;; modify it under the terms of the GNU Affero General Public License
;; as published by the Free Software Foundation, either version 3 of
;; the License, or (at your option) any later version.

;; This program is distributed in the hope that it will be useful,
;; but WITHOUT ANY WARRANTY; without even the implied warranty of
;; MERCHANTABILITY or FITNESS FOR A PARTICULAR PURPOSE.  See the
;; GNU Affero General Public License for more details.

;; You should have received a copy of the GNU Affero General Public
;; License along with this program.  If not, see
;; <https://www.gnu.org/licenses/>.

;;; Commentary:

;; A table whose rows one command answers as JSON.  One struct
;; declares the command, the row selection and the columns, so a
;; consumer states what it wants and this library runs it:
;;
;;   (list-json-open
;;    (list-json-table-create
;;     :name "restic"
;;     :program "restic"
;;     :args '("--repo" "/srv/backup" "--no-lock" "snapshots" "--json")
;;     :key '("id")
;;     :stale 'always
;;     :visit (list-json-visit-file '("paths" 0))
;;     :columns
;;     `[("ID" 8 t :path ("id") :face font-lock-keyword-face
;;        :formatter ,(list-json-truncate 8))
;;       ("Time" 16 ,(list-json-sort-time '("time"))
;;        :path ("time") :formatter list-json-format-time)
;;       ("Paths" 0 nil :path ("paths")
;;        :formatter list-json-format-join)]))
;;
;; A derived mode declares the same struct in its body and calls
;; `list-json-init', the way a `list-mode' mode declares its columns
;; and calls `list-mode-init':
;;
;;   (define-derived-mode restic-list-mode list-json-mode "Restic"
;;     (setq-local list-json-table
;;                 (list-json-table-create ...))
;;     (list-json-init))
;;
;; Design notes for a change in this file:
;;
;; - One struct holds the command, the row selection, the columns and
;;   the refresh policy, because they are one declaration: the columns
;;   name paths into the answer, the key names a field of a row, and
;;   the policy names when to run the command again.  A consumer
;;   builds one value, and a mode body and `list-json-open' both take
;;   one argument.
;; - A column names a `:path' and not the `:key' of `list-map-row'.
;;   JSON nests, so a column reads a chain of object keys and array
;;   indices, and a path is a list whose elements are strings and
;;   integers.  A string is one segment, so a flat answer stays terse.
;; - The payload parses to alists, the default object type of
;;   `json-parse-string'.  `map-elt' reads an alist and a hash table
;;   alike, so the path walk needs no second protocol, and
;;   `json-serialize' prints an array or an object cell back.
;; - The adapter is text-out, like the map row: `list-mode--cell-text'
;;   measures a cell for the fit and for the `t' sorter, so the default
;;   formatter renders every JSON type as text before a cell reaches
;;   the base, and the first cell stays a string for the indentation.
;; - A column vector is self-evaluating, so a computed formatter or
;;   sorter in a literal vector never runs.  An example and a consumer
;;   build the columns with a backquote and a comma, as the Commentary
;;   above does.
;; - A JSON array carries no key, yet a row key must stay unique and
;;   stable.  The declaration therefore names the key path, and a row
;;   whose key is absent falls back to its index and warns once per
;;   table: an index moves when the command answers in another order.
;; - The declaration decides between a synchronous and an asynchronous
;;   run.  A synchronous run waits for the answer before it returns and
;;   an asynchronous run keeps Emacs responsive; one process path serves
;;   both, and a generation counter on the buffer drops an answer that a
;;   later run superseded.
;; - Both run modes start a process and not `process-file', because
;;   `process-file' takes the diagnostics as a file name, and a run that
;;   wants them in a buffer would write a temporary file.  `make-process'
;;   gives both streams as buffers, and the synchronous waiter waits on
;;   the same process.
;; - A failed run reports its exit status and the first line of its
;;   diagnostics, and it keeps the printed rows.  A table that lost its
;;   command output must still show the last answer that it had.
;; - The staleness policy is the whole-table answer that
;;   `buffer-stale-function' asks for, and a table with a policy turns
;;   on `auto-revert-mode', so a declared poll actually happens.
;; - A row is flat today.  `list-json-row' includes `list-map-row' and
;;   holds the parsed object, so a tree row that includes it can add a
;;   child maker later without touching the columns, the paths or the
;;   command.

;;; Code:

(require 'cl-lib)
(require 'json)
(require 'map)
(require 'subr-x)

(require 'list-mode)
(require 'list-mode-map)
(require 'list-mode-value)

(cl-defstruct (list-json-table (:constructor list-json-table-create))
  "Declaration of a table whose rows a command answers as JSON.
NAME names the buffer, the process and the mode line.
PROGRAM is the executable, and ARGS is a list of strings, or a
function of the table that answers one.
DIRECTORY is nil for the `default-directory' of the buffer, a
string, or a function of the table that answers one.
ENVIRONMENT is an alist of extra variables, or a function of the
table that answers one.
TIMEOUT is the number of seconds that a run may take, or nil.
SYNC waits for the command before it returns when non-nil, and an
asynchronous run settles in a sentinel otherwise.
ROWS is the JSON path of the array of row objects, or nil when the
payload itself is that array.
KEY is the JSON path of the value that keys a row.
COLUMNS is a `list-mode-columns' vector whose columns carry `:path',
`:formatter' and `:face'.
SORT is a `list-mode-default-sort-key'.
STALE is `always', a number of seconds, a function of the table, or
nil.  The answer makes `auto-revert-mode' run the command again.
VISIT is a function of a row that `RET' and `o' call, or nil."
  name
  program
  args
  directory
  environment
  timeout
  sync
  rows
  key
  columns
  sort
  stale
  visit)

(cl-defstruct (list-json-row (:include list-map-row)
                             (:constructor list-json-row-create))
  "Row whose object is one parsed JSON value.
A JSON row is a leaf.  A tree row that includes it can add a child
maker, as `list-map-tree-row' adds one to `list-map-row'.")

(defvar-local list-json-table nil
  "The `list-json-table' declaration that the current buffer prints.
A mode sets it buffer-locally and calls `list-json-init'.  The
struct type and this variable share the name, because one value
declares one table.")

(defconst list-json--missing (list :missing)
  "Value that stands for a path that the payload does not hold.")

;;; Paths

(defun list-json--path (value)
  "Return VALUE as a list of path segments.
A string or an integer is one segment, a list is its segments, and
nil is no path.  A symbol segment names its string, so a consumer
may write `id' for the JSON key \"id\"."
  (let ((segments (cond ((null value) nil)
                        ((or (stringp value) (integerp value)) (list value))
                        ((listp value) value)
                        (t (user-error "Not a JSON path: %S" value)))))
    (mapcar (lambda (segment)
              (if (symbolp segment) (symbol-name segment) segment))
            segments)))

(defun list-json--at (object path)
  "Return the value of OBJECT at PATH, or `list-json--missing'.
A segment that is an integer indexes an array, and any other
segment is a key of an object.  `json-parse-string' interns the key
of an object as a symbol, so a string segment falls back to the
symbol of its name; a declaration may write either form."
  (let ((current object)
        (missing list-json--missing))
    (while (and path (not (eq current missing)))
      (let ((segment (car path)))
        (setq current
              (cond
               ((vectorp current)
                (if (and (integerp segment)
                         (<= 0 segment)
                         (< segment (length current)))
                    (aref current segment)
                  missing))
               ((or (consp current) (hash-table-p current))
                (let ((value (map-elt current segment missing)))
                  (if (and (eq value missing) (stringp segment))
                      (map-elt current (intern segment) missing)
                    value)))
               (t missing))))
      (setq path (cdr path)))
    current))

(defun list-json-row-elt (row path)
  "Return the value of ROW at PATH, or nil.
A predicate sorter and a visit action read their values through
this function."
  (let ((value (list-json--at (list-map-row-object row)
                              (list-json--path path))))
    (unless (eq value list-json--missing) value)))

;;; Cells

(defun list-json-cell-text (value)
  "Return VALUE as the text of a cell.
An absent value answers empty text, so do nil and `:null'.  A
string answers itself, a number its decimal text, a JSON true
`true', a JSON false `false', and an array or an object its
compact JSON."
  (cond
   ((or (null value) (eq value list-json--missing)) "")
   ((eq value :null) "")
   ((eq value t) "true")
   ((eq value :json-false) "false")
   ((stringp value) value)
   ((numberp value) (number-to-string value))
   ((or (vectorp value) (hash-table-p value) (consp value))
    (condition-case nil
        (json-serialize value)
      (error (format "%s" value))))
   (t (format "%s" value))))

(defun list-json-format-join (value)
  "Return the elements of the array VALUE joined by a comma."
  (if (vectorp value)
      (mapconcat #'list-json-cell-text value ", ")
    (list-json-cell-text value)))

(defun list-json-truncate (width)
  "Return a formatter that truncates a cell to WIDTH columns."
  (lambda (value)
    (truncate-string-to-width (list-json-cell-text value) width nil nil t)))

(defun list-json--time (value)
  "Return the time that VALUE names, or nil."
  (when (stringp value)
    (ignore-errors (date-to-time value))))

(defun list-json-format-time (value)
  "Return VALUE as a local date and time."
  (if-let* ((time (list-json--time value)))
      (list-value-text (list-time-create :time time))
    (list-json-cell-text value)))

(defun list-json-sort-number (path)
  "Return a sorter of two rows by the number at PATH."
  (let ((path (list-json--path path)))
    (lambda (left right)
      (let ((a (list-json--at (list-map-row-object left) path))
            (b (list-json--at (list-map-row-object right) path)))
        (< (if (numberp a) a 0)
           (if (numberp b) b 0))))))

(defun list-json-sort-time (path)
  "Return a sorter of two rows by the time at PATH.
A row without a readable time sorts before a row that has one."
  (let ((path (list-json--path path)))
    (lambda (left right)
      (let ((a (list-json--time (list-json--at (list-map-row-object left) path)))
            (b (list-json--time (list-json--at (list-map-row-object right) path))))
        (cond
         ((and a b) (time-less-p a b))
         ((not a) (and b t))
         (t nil))))))

(defun list-json--cell (row column)
  "Return the cell of ROW for COLUMN.
A column without a `:path', and a path that the object of the row
does not hold, answer an empty string.  The value of a held path
passes through the `:formatter' of the column, or through
`list-json-cell-text'."
  (let* ((properties (nthcdr 3 column))
         (path (list-json--path (plist-get properties :path)))
         (value (if path
                    (list-json--at (list-map-row-object row) path)
                  list-json--missing)))
    (if (eq value list-json--missing)
        ""
      (funcall (or (plist-get properties :formatter)
                   #'list-json-cell-text)
               value))))

(cl-defmethod list-row-cells ((row list-json-row) columns)
  "Return one cell of ROW for each of COLUMNS.
Each column reads its `:path' from the object of the row, so the
row type stays the same for every table that the adapter serves."
  (let ((cells (make-vector (length columns) "")))
    (dotimes (index (length columns))
      (aset cells index
            (list-json--cell row (aref columns index))))
    cells))

(cl-defmethod list-row-details ((row list-json-row))
  "Return the whole parsed object of ROW as its details.
A nested object becomes a section and an array joins its rendered
elements, so a JSON row needs no detail declaration of its own."
  (list-map-row-object row))

(cl-defmethod list-value-text ((_value (eql :null)))
  "Return the JSON null as empty text."
  "")

(cl-defmethod list-value-text ((_value (eql :json-false)))
  "Return the JSON false as its text."
  "false")

;;; Visit

(cl-defmethod list-row-visit ((row list-json-row))
  "Run the visit action of the table that prints ROW."
  (if-let* ((visit (and (list-json-table-p list-json-table)
                        (list-json-table-visit list-json-table))))
      (funcall visit row)
    (user-error "The JSON table declares no visit action")))

(defun list-json-visit-url (path)
  "Return a visit action that opens the URL at PATH."
  (lambda (row)
    (if-let* ((url (list-json-row-elt row path)))
        (browse-url url)
      (user-error "No URL in this row"))))

(defun list-json-visit-file (path)
  "Return a visit action that opens the file at PATH."
  (lambda (row)
    (if-let* ((file (list-json-row-elt row path)))
        (find-file file)
      (user-error "No file in this row"))))

;;; Running

(defvar-local list-json--process nil
  "The asynchronous process that the current table runs, or nil.")

(defvar-local list-json--generation 0
  "Count of the runs that the current table started.
An answer carries the generation of its run, so a run that a later
one superseded drops the answer instead of printing it.")

(defvar-local list-json--timer nil
  "The timeout timer of the run in flight, or nil.")

(defvar-local list-json--last-run nil
  "The time of the last run of the current table, successful or not.")

(defvar-local list-json--error nil
  "The message of the last failed run, or nil.")

(defvar-local list-json--state nil
  "State of the current table: `running', `ok', `failed', or nil.")

(defvar-local list-json--key-warned nil
  "Non-nil when the current table already warned about its row key.")

(defun list-json--directory (table)
  "Return the directory that a run of TABLE starts in."
  (let ((directory (list-json-table-directory table)))
    (cond ((functionp directory)
           (let ((answer (funcall directory table)))
             (if (stringp answer)
                 (file-name-as-directory answer)
               default-directory)))
          ((stringp directory) (file-name-as-directory directory))
          (t default-directory))))

(defun list-json--environment (table)
  "Return the process environment of a run of TABLE."
  (let ((environment (list-json-table-environment table)))
    (when (functionp environment)
      (setq environment (funcall environment table)))
    (append environment process-environment)))

(defun list-json--args (table)
  "Return the argument list of a run of TABLE."
  (let ((args (list-json-table-args table)))
    (if (functionp args) (funcall args table) args)))

(defun list-json--stop-timer ()
  "Cancel the timeout timer of the run in flight."
  (when (timerp list-json--timer)
    (cancel-timer list-json--timer))
  (setq list-json--timer nil))

(defun list-json--finish ()
  "Show the state of the current table on the mode line."
  (setq mode-line-process
        (pcase list-json--state
          ('running '(" running"))
          ('failed '(" failed"))
          (_ nil)))
  (force-mode-line-update))

(defun list-json--error-text (table status errors)
  "Return the message of a failed run of TABLE.
STATUS is the exit status, or nil, and ERRORS the diagnostic text."
  (let* ((program (or (list-json-table-program table) "command"))
         (lines (split-string (or errors "") "\n" t))
         (detail (or (car lines) "no diagnostic output")))
    (format "%s%s: %s"
            (or (list-json-table-name table) program)
            (if (integerp status)
                (format " exited with status %s" status)
              "")
            detail)))

(defun list-json--fail (table status errors)
  "Record a failure of TABLE and keep the printed rows.
STATUS is the exit status, or nil, and ERRORS the diagnostic text."
  (let ((text (list-json--error-text table status errors)))
    (setq list-json--last-run (current-time))
    (setq list-json--error text)
    (setq list-json--state 'failed)
    (setq list-json--process nil)
    (list-json--stop-timer)
    (list-json--finish)
    (message "%s" text)))

(defun list-json--warn-key (table)
  "Warn once that TABLE has no usable row key."
  (unless list-json--key-warned
    (setq list-json--key-warned t)
    (display-warning
     'list-json
     (format "Table %s names no usable key path; the row index stands in, and a reordered answer moves point"
             (or (list-json-table-name table) "list-json"))
     :warning)))

(defun list-json--items (table payload)
  "Return the row objects that TABLE selects from PAYLOAD."
  (let* ((path (list-json--path (list-json-table-rows table)))
         (value (if path (list-json--at payload path) payload)))
    (if (vectorp value)
        (cl-coerce value 'list)
      (error "The command answered no JSON array at %s"
             (if path (format "%S" path) "the top level")))))

(defun list-json--rows (table items)
  "Return the rows of TABLE for the JSON objects ITEMS."
  (let ((key-path (list-json--path (list-json-table-key table)))
        (index 0)
        (rows nil))
    (unless key-path
      (list-json--warn-key table))
    (dolist (item items)
      (let ((key (if key-path
                     (list-json--at item key-path)
                   list-json--missing)))
        (when (eq key list-json--missing)
          (list-json--warn-key table)
          (setq key index))
        (push (list-json-row-create :key key :object item) rows))
      (setq index (1+ index)))
    (nreverse rows)))

(defun list-json--install (table text)
  "Install the rows of TABLE from the answer TEXT."
  (condition-case error
      (let* ((payload (json-parse-string text
                                        :object-type 'alist
                                        :null-object :null
                                        :false-object :json-false))
             (rows (list-json--rows table (list-json--items table payload))))
        (setq list-json--last-run (current-time))
        (setq list-json--error nil)
        (setq list-json--state 'ok)
        (list-mode-set-rows rows)
        (list-json--finish))
    (error (list-json--fail table nil (error-message-string error)))))

(defun list-json--run-sync (table)
  "Run TABLE and wait until its answer settles.
The run uses the process path, so a synchronous declaration and an
asynchronous one share the parse, the failure report and the row
printing; only the wait differs."
  (let ((run (list-json--run-async table t)))
    (when run
      (cl-destructuring-bind (process generation buffer output errors) run
        (let* ((timeout (list-json-table-timeout table))
               (deadline (and timeout (> timeout 0)
                              (+ (float-time) timeout))))
          (while (and (process-live-p process)
                      (or (null deadline) (< (float-time) deadline)))
            (accept-process-output process 0.05))
          (if (process-live-p process)
              (progn
                (list-json--fail
                 table nil (format "Timed out after %s seconds" timeout))
                (incf list-json--generation)
                (delete-process process))
            (list-json--settle process generation buffer output errors table)
            (incf list-json--generation)))))))

(defun list-json--drain (process)
  "Read the output that PROCESS still holds.
`process-live-p' answers nil as soon as Emacs has the exit status,
and a garbage collection between the spawn and the wait is enough
for Emacs to have it before it reads the pipe; the answer then sits
in the buffer while the run settles.  See \"(elisp) Accepting
Output\" for the race."
  (while (and process (accept-process-output process 0.05))))

(defun list-json--settle (process generation buffer output errors table)
  "Print the answer of PROCESS unless a later run superseded it.
GENERATION names the run, BUFFER is the table, OUTPUT and ERRORS
are the process buffers, and TABLE is the declaration.  A second
call for the same run finds the process buffers gone and does
nothing."
  (when (and (buffer-live-p output) (buffer-live-p errors))
    (unwind-protect
        (when (buffer-live-p buffer)
          ;; The answer must arrive before the buffers are read, and
          ;; it must arrive before they are killed below: a process
          ;; that lost its buffer signals when its output lands.  The
          ;; standard error of a child is a process of its own, so it
          ;; drains on its own as well.
          (list-json--drain process)
          (list-json--drain (get-buffer-process errors))
          (when (and (buffer-live-p output) (buffer-live-p errors))
            (with-current-buffer buffer
              (when (= generation list-json--generation)
                (let ((status (process-exit-status process))
                      (text (with-current-buffer output (buffer-string)))
                      (diagnostics (with-current-buffer errors (buffer-string))))
                  (setq list-json--process nil)
                  (list-json--stop-timer)
                  (if (and (integerp status) (zerop status))
                      (list-json--install table text)
                    (list-json--fail table status diagnostics)))))))
      (when (buffer-live-p output) (kill-buffer output))
      (when (buffer-live-p errors) (kill-buffer errors)))))

(defun list-json--run-async (table &optional wait)
  "Run TABLE in a process and return its run context.
The context is PROCESS, GENERATION, BUFFER, OUTPUT and ERRORS, and
the synchronous caller waits on it.  With WAIT, leave the timeout
to the caller, which waits for the answer itself."
  (let* ((buffer (current-buffer))
         (generation (incf list-json--generation))
         (output (generate-new-buffer " *list-json output*"))
         (errors (generate-new-buffer " *list-json errors*"))
         (default-directory (list-json--directory table))
         (process-environment (list-json--environment table))
         (timeout (list-json-table-timeout table))
         (process nil))
    (condition-case error
        (setq process
              (make-process
               :name (format "list-json-%s"
                             (or (list-json-table-name table) "table"))
               :buffer output
               :stderr errors
               :command (cons (list-json-table-program table)
                              (list-json--args table))
               :coding 'utf-8-unix
               :connection-type 'pipe
               :noquery t
               ;; The synchronous caller settles the run itself and
               ;; drains both pipes first; a sentinel would settle it
               ;; at the exit status, before the answer arrived.  It
               ;; still needs a sentinel of its own, or the default
               ;; one writes the exit of the child into the buffer
               ;; and the parse sees trailing content.
               :sentinel (if wait
                             #'ignore
                           (lambda (process _event)
                             (when (memq (process-status process)
                                         '(exit signal))
                               (list-json--settle process generation buffer
                                                  output errors table))))))
      (error
       (kill-buffer output)
       (kill-buffer errors)
       (list-json--fail table nil (error-message-string error))))
    (when process
      (setq list-json--process process)
      ;; The standard error of a child is a process of its own, and
      ;; its default sentinel writes into the errors buffer: that
      ;; message would pass for a diagnostic line, and it signals
      ;; once the buffer is gone.
      (let ((stderr (get-buffer-process errors)))
        (when stderr
          (set-process-sentinel stderr #'ignore)))
      (when (and (not wait) timeout (> timeout 0))
        (setq list-json--timer
              (run-at-time
               timeout nil
               (lambda ()
                 (when (and (process-live-p process)
                            (buffer-live-p buffer)
                            (with-current-buffer buffer
                              (= generation list-json--generation)))
                   (with-current-buffer buffer
                     (list-json--fail
                      table nil (format "Timed out after %s seconds" timeout))
                     (incf list-json--generation))
                   (delete-process process))))))
      (list process generation buffer output errors))))

(defun list-json-refresh ()
  "Run the command of the current table and print the rows that it answers.
`revert-buffer', `g' and `auto-revert-mode' reach this function, so
a declared `:stale' policy re-reads the command on its own."
  (declare (modes list-json-mode))
  (interactive)
  (unless (list-json-table-p list-json-table)
    (user-error "No JSON table in this buffer"))
  (let ((table list-json-table))
    (list-json-cancel)
    (setq list-json--error nil)
    (setq list-json--state 'running)
    (list-json--finish)
    (if (list-json-table-sync table)
        (list-json--run-sync table)
      (list-json--run-async table))))

(defun list-json-cancel ()
  "Kill the command that the current table runs, if any.
The answer that the killed run would have printed is dropped."
  (declare (modes list-json-mode))
  (interactive)
  (incf list-json--generation)
  (list-json--stop-timer)
  (when (process-live-p list-json--process)
    (delete-process list-json--process))
  (setq list-json--process nil)
  (when (eq list-json--state 'running)
    (setq list-json--state nil)
    (list-json--finish)))

(defun list-json--kill ()
  "Kill the command of the table that the current buffer prints."
  (list-json-cancel))

;;; Staleness

(defun list-json--buffer-stale (&optional _noconfirm)
  "Answer `buffer-stale-function' from the policy of the table.
A run in flight answers nil, so a policy never kills the answer
that it waits for.  `always' answers t, a number answers t when
the last run is that many seconds old, and a function answers what
it answers."
  (if (eq list-json--state 'running)
      nil
    (let ((policy (and (list-json-table-p list-json-table)
                       (list-json-table-stale list-json-table))))
      (cond ((functionp policy) (funcall policy list-json-table))
            ((numberp policy)
             (or (null list-json--last-run)
                 (>= (float-time (time-since list-json--last-run)) policy)))
            (t (and policy t))))))

;;; The mode

(defvar-keymap list-json-mode-map
  :doc "Keymap of `list-json-mode'."
  :parent list-mode-map
  "C-c C-k" #'list-json-cancel
  "C-c C-r" #'list-json-refresh)

;;;###autoload
(define-derived-mode list-json-mode list-mode "JSON"
  "Show the rows that a command answers as JSON.

The buffer-local `list-json-table' declares the command, the row
selection and the columns, and `list-json-init' installs it.  A
table with a `:stale' policy turns on `auto-revert-mode', so the
command runs again on every poll.

\\{list-json-mode-map}"
  :interactive nil
  :group 'list)

(defun list-json-init ()
  "Install the declaration of `list-json-table' into the current table.
A derived mode sets `list-json-table' and calls this function, the
way a `list-mode' mode sets `list-mode-columns' and calls
`list-mode-init'."
  (unless (derived-mode-p 'list-mode)
    (user-error "The current buffer is not a list-mode buffer"))
  (let ((table list-json-table))
    (unless (list-json-table-p table)
      (user-error "Set `list-json-table' before `list-json-init'"))
    (unless (vectorp (list-json-table-columns table))
      (user-error "The JSON table needs a column vector"))
    (list-json-cancel)
    (setq-local list-json--state nil)
    (setq-local list-json--last-run nil)
    (setq-local list-json--error nil)
    (setq-local list-json--key-warned nil)
    (when (list-json-table-name table)
      (setq mode-name (list-json-table-name table)))
    (setq-local list-mode-columns
                (copy-tree (list-json-table-columns table) t))
    (setq-local list-mode-default-sort-key (list-json-table-sort table))
    (list-mode-init)
    (setq-local list-mode-refresh-function #'list-json-refresh)
    (setq-local list-mode-stale-function #'list-json--buffer-stale)
    (setq-local imenu-create-index-function #'list-json--imenu)
    (add-hook 'kill-buffer-hook #'list-json--kill nil t)
    (auto-revert-mode (if (list-json-table-stale table) 1 -1))
    (force-mode-line-update)))

(defun list-json--label (row)
  "Return the text that names ROW in the imenu index."
  (let* ((cells (list-mode--raw-cells row))
         (text (if (> (length cells) 0)
                   (list-mode--cell-text (aref cells 0))
                 "")))
    (if (string-empty-p text)
        (format "%s" (list-row-key row))
      text)))

(defun list-json--imenu ()
  "Return the printed rows of the current table as imenu entries."
  (let ((position (point-min))
        (end (point-max))
        (entries nil))
    (while (< position end)
      (when-let* ((row (get-text-property position 'list-mode-row)))
        (push (cons (list-json--label row) (copy-marker position)) entries))
      (setq position
            (next-single-property-change position 'list-mode-row nil end)))
    (nreverse entries)))

(defun list-json-open (table &optional no-select)
  "Show TABLE in its buffer and read its rows.
Return the buffer.  With NO-SELECT, do not display it."
  (unless (list-json-table-p table)
    (user-error "Not a JSON table: %S" table))
  (let* ((name (or (list-json-table-name table) "list-json"))
         (buffer (get-buffer-create (format "*%s*" name))))
    (with-current-buffer buffer
      (when (derived-mode-p 'list-json-mode)
        (list-json-cancel))
      (list-json-mode)
      (setq-local list-json-table table)
      (list-json-init)
      (list-json-refresh))
    (unless no-select
      (pop-to-buffer buffer))
    buffer))

(provide 'list-mode-json)
;;; list-mode-json.el ends here
