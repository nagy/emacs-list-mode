;;; list-mode-json-test.el --- ERT tests for the JSON row -*- lexical-binding: t; -*-

;; Copyright (C) 2026  Daniel Nagy

;; This file is not part of GNU Emacs.

;; This program is free software: you can redistribute it and/or modify
;; it under the terms of the GNU Affero General Public License as
;; published by the Free Software Foundation, either version 3 of the
;; License, or (at your option) any later version.

;; This program is distributed in the hope that it will be useful,
;; but WITHOUT ANY WARRANTY; without even the implied warranty of
;; MERCHANTABILITY or FITNESS FOR A PARTICULAR PURPOSE.  See the
;; GNU Affero General Public License for more details.

;; You should have received a copy of the GNU Affero General Public
;; License along with this program.  If not, see
;; <https://www.gnu.org/licenses/>.

;;; Commentary:

;; Tests for `list-json-row' and the one declaration that runs a
;; command: the path walk, the cell text, the row keys, the two run
;; modes, the failure that keeps the printed rows, the staleness
;; policy, the visit action and the imenu index.  Every table runs a
;; `sh' one-liner, so the suite needs a POSIX shell and nothing else.

;;; Code:

(require 'cl-lib)
(require 'ert)

(require 'list-mode-test-helper)
(require 'list-mode-json)

(defconst list-json-test--columns
  `[("ID" 12 t :path ("id"))
    ("Name" 10 t :path "name")
    ("Size" 6 ,(list-json-sort-number '("size")) :path ("size"))
    ("Flag" 6 t :path ("label"))
    ("Paths" 0 nil :path ("paths") :formatter list-json-format-join)]
  "Columns of the fixture JSON table.")

(defconst list-json-test--payload
  (concat "[{\"id\":\"aaaaaaaa-bbbb\",\"name\":\"alpha\",\"size\":10,"
          "\"label\":true,\"paths\":[\"/a\",\"/b\"]},"
          "{\"id\":\"cccccccc-dddd\",\"name\":\"beta\",\"size\":9,"
          "\"label\":false,\"paths\":[]}]")
  "JSON answer that the fixture command prints.")

(defun list-json-test--shell (text)
  "Return a `sh' command that prints TEXT."
  (format "printf '%%s' '%s'" text))

(defun list-json-test--table (&rest properties)
  "Return a JSON table over the fixture payload.
PROPERTIES overrides the defaults, which run synchronously."
  (let ((declaration
         (list :name "json-test"
               :program "sh"
               :args (list "-c" (list-json-test--shell
                                 list-json-test--payload))
               :sync t
               :key '("id")
               :columns list-json-test--columns)))
    (while properties
      (setq declaration (plist-put declaration
                                   (pop properties) (pop properties))))
    (apply #'list-json-table-create declaration)))

(defmacro list-json-test--with-table (table &rest body)
  "Install TABLE in a fresh buffer and run BODY."
  (declare (indent 1) (debug t))
  `(with-temp-buffer
     (list-json-mode)
     (setq-local list-json-table ,table)
     (list-json-init)
     ,@body))

(defmacro list-json-test--with-collection-on-spawn (&rest body)
  "Run BODY with a garbage collection after every spawn.
Emacs learns the exit status of a child before it reads the pipe, so
a collection between the spawn and the wait is enough to settle a run
while the answer still sits in the pipe."
  (declare (indent 0) (debug t))
  `(cl-letf* ((real (symbol-function 'make-process))
              ((symbol-function 'make-process)
               (lambda (&rest arguments)
                 (let ((process (apply real arguments)))
                   (dotimes (_ 20)
                     (when (process-live-p process)
                       (garbage-collect)))
                   process))))
     ,@body))

(defun list-json-test--wait ()
  "Wait for the asynchronous run of the current table to settle."
  (let ((limit (+ (float-time) 10)))
    (while (and (eq list-json--state 'running) (< (float-time) limit))
      (accept-process-output nil 0.05))
    (should-not (eq list-json--state 'running))))

;;; Paths and cells

(ert-deftest list-json-path-normalizes-strings-lists-and-symbols ()
  "A string is one segment and a symbol names its string."
  (should (equal '("id") (list-json--path "id")))
  (should (equal '("id") (list-json--path '(id))))
  (should (equal '("peers" 0 "address")
                 (list-json--path '("peers" 0 address))))
  (should (null (list-json--path nil))))

(ert-deftest list-json-path-walks-objects-and-arrays ()
  "A path reads nested keys and array indices."
  (let ((object '(("name" . "alpha")
                  ("peers" . [(("address" . "::1"))
                              (("address" . "::2"))]))))
    (should (equal "alpha" (list-json--at object '("name"))))
    (should (equal "::2" (list-json--at object '("peers" 1 "address"))))
    (should (eq (list-json--at object '("missing"))
                list-json--missing))
    (should (eq (list-json--at object '("peers" 5))
                list-json--missing))
    (should (eq (list-json--at object '("name" 0))
                list-json--missing))))

(ert-deftest list-json-path-reads-the-symbol-keys-of-a-parsed-payload ()
  "A parsed payload keys its objects on symbols, and a string path finds them."
  (let ((payload (json-parse-string "[{\"id\":\"a\"}]"
                                    :object-type 'alist)))
    (should (equal "a" (list-json--at (aref payload 0) '("id"))))
    (should (equal "a" (list-json--at (aref payload 0) '(id))))))

(ert-deftest list-json-cell-text-renders-json-values ()
  "The default formatter renders every type that JSON answers."
  (should (equal "" (list-json-cell-text :null)))
  (should (equal "" (list-json-cell-text list-json--missing)))
  (should (equal "true" (list-json-cell-text t)))
  (should (equal "false" (list-json-cell-text :json-false)))
  (should (equal "12" (list-json-cell-text 12)))
  (should (equal "alpha" (list-json-cell-text "alpha")))
  (should (equal "[\"/a\"]" (list-json-cell-text ["/a"])))
  (should (equal "{\"size\":2}" (list-json-cell-text '((size . 2))))))

(ert-deftest list-json-row-reads-the-path-of-each-column ()
  "A row answers one cell per column, read through `:path'."
  (let ((row (list-json-row-create
              :key "aaaaaaaa-bbbb"
              :object '(("id" . "aaaaaaaa-bbbb")
                        ("name" . "alpha")
                        ("size" . 10)
                        ("label" . t)
                        ("paths" . ["/a" "/b"])))))
    (should (equal ["aaaaaaaa-bbbb" "alpha" "10" "true" "/a, /b"]
                   (list-row-cells row list-json-test--columns)))))

(ert-deftest list-json-row-answers-its-object-as-details ()
  "A JSON row hands its whole object to a detail buffer."
  (let ((row (list-json-row-create
              :key "a"
              :object '((name . "alpha")
                        (label . t)
                        (flag . :json-false)
                        (none . :null)))))
    (should (eq (list-map-row-object row) (list-row-details row)))
    (should (equal "alpha"
                   (list-value-text (map-elt (list-row-details row) 'name))))
    (should (equal "true" (list-value-text t)))
    (should (equal "false" (list-value-text :json-false)))
    (should (equal "" (list-value-text :null)))))

(ert-deftest list-json-row-answers-empty-cells-for-an-absent-path ()
  "A column without a path, and a path that the row does not hold, print empty."
  (let ((row (list-json-row-create :key "a"
                                   :object '(("name" . "alpha")))))
    (should (equal ["" "alpha" "" "" ""]
                   (list-row-cells row list-json-test--columns)))))

(ert-deftest list-json-truncate-shortens-a-cell ()
  "The truncation formatter makes a cell no wider than its width."
  (let ((cell (funcall (list-json-truncate 4) "abcdef")))
    (should (<= (length cell) 4))
    (should (string-suffix-p "." cell))))

(ert-deftest list-json-sort-number-orders-by-value ()
  "The number sorter compares values and not printed text."
  (let* ((ten (list-json-row-create :key 1 :object '(("size" . 10))))
         (nine (list-json-row-create :key 2 :object '(("size" . 9))))
         (sorter (list-json-sort-number '("size"))))
    (should (funcall sorter nine ten))
    (should-not (funcall sorter ten nine))))

(ert-deftest list-json-format-time-renders-an-iso-8601-value ()
  "The time formatter prints a date and passes text through."
  (let ((text (list-json-format-time "2023-01-02T03:04:05Z")))
    (should (string-match-p
             "\\`[0-9]\\{4\\}-[0-9]\\{2\\}-[0-9]\\{2\\} [0-9]\\{2\\}:[0-9]\\{2\\}\\'"
             text))
    (should (eq 'list-value-time (get-text-property 0 'face text)))
    (should (list-time-p (get-text-property 0 'list-value text))))
  (should (equal "nope" (list-json-format-time "nope"))))

;;; Running

(ert-deftest list-json-refresh-runs-the-command-synchronously ()
  "A synchronous declaration prints the rows before it returns."
  (list-json-test--with-table (list-json-test--table)
    (list-json-refresh)
    (should (equal '("aaaaaaaa-bbbb" "cccccccc-dddd")
                   (list-mode-test--visible-keys)))
    (should (eq list-json--state 'ok))
    (should (null list-json--error))
    (should list-json--last-run)))

(ert-deftest list-json-refresh-prints-an-answer-buffered-before-the-exit-status ()
  "A synchronous run reads the pipe even after the process has exited.
Emacs learns the exit status before it has drained the pipe -- a
single garbage collection is enough -- and then `process-live-p'
answers nil while the answer is still buffered."
  (list-json-test--with-table (list-json-test--table)
    (list-json-test--with-collection-on-spawn
      (list-json-refresh))
    (should (equal '("aaaaaaaa-bbbb" "cccccccc-dddd")
                   (list-mode-test--visible-keys)))))

(ert-deftest list-json-refresh-prints-a-diagnostic-buffered-before-the-exit-status ()
  "A failed synchronous run reads the diagnostic pipe after the exit.
The standard error of a child is a process of its own, so the answer
of the command and its diagnostic arrive on two pipes."
  (list-json-test--with-table
      (list-json-test--table :args (list "-c" "printf 'boom' >&2; exit 7"))
    (list-json-test--with-collection-on-spawn
      (list-json-refresh))
    (should (eq list-json--state 'failed))
    (should (string-match-p "boom" list-json--error))))

(ert-deftest list-json-refresh-runs-the-command-asynchronously ()
  "An asynchronous declaration prints the rows when the process exits."
  (list-json-test--with-table (list-json-test--table :sync nil)
    (list-json-refresh)
    (list-json-test--wait)
    (should (equal '("aaaaaaaa-bbbb" "cccccccc-dddd")
                   (list-mode-test--visible-keys)))
    (should (eq list-json--state 'ok))))

(ert-deftest list-json-rows-path-selects-a-member ()
  "The `:rows' path selects the array inside a larger payload."
  (let ((table (list-json-test--table
                :rows '("peers")
                :args (list "-c"
                            (list-json-test--shell
                             "{\"peers\":[{\"id\":\"a\"},{\"id\":\"b\"}]}"))
                :columns [("ID" 6 t :path ("id"))])))
    (list-json-test--with-table table
      (list-json-refresh)
      (should (equal '("a" "b") (list-mode-test--visible-keys))))))

(ert-deftest list-json-refresh-keeps-the-rows-of-a-failed-run ()
  "A failed command reports and leaves the printed rows alone."
  (let ((table (list-json-test--table)))
    (list-json-test--with-table table
      (list-json-refresh)
      (should (= 2 (length (list-mode-visible-rows))))
      (setf (list-json-table-args table)
            (list "-c" "printf 'boom' >&2; exit 7"))
      (list-json-refresh)
      (should (= 2 (length (list-mode-visible-rows))))
      (should (eq list-json--state 'failed))
      (should (string-match-p "json-test" list-json--error))
      (should (string-match-p "7" list-json--error))
      (should (string-match-p "boom" list-json--error)))))

(ert-deftest list-json-refresh-reports-a-payload-that-is-no-array ()
  "A selected path that holds no array fails without printing rows."
  (let ((table (list-json-test--table
                :rows '("peers")
                :args (list "-c"
                            (list-json-test--shell "{\"peers\":{}}")))))
    (list-json-test--with-table table
      (list-json-refresh)
      (should (eq list-json--state 'failed))
      (should (null (list-mode-visible-rows))))))

(ert-deftest list-json-row-key-falls-back-to-the-index ()
  "A table without a key path keys a row on its index and warns."
  (list-json-test--with-table (list-json-test--table :key nil)
    (let ((warning-minimum-level :emergency))
      (list-json-refresh))
    (should (equal '(0 1) (list-mode-test--visible-keys)))))

(ert-deftest list-json-cancel-kills-the-running-command ()
  "A cancelled run leaves no live process and no running state."
  (let ((table (list-json-test--table
                :sync nil
                :args (list "-c" "sleep 10"))))
    (list-json-test--with-table table
      (list-json-refresh)
      (should (process-live-p list-json--process))
      (list-json-cancel)
      (should-not (process-live-p list-json--process))
      (should (null list-json--state)))))

(ert-deftest list-json-open-shows-the-table ()
  "The open function makes a buffer, installs the declaration and reads."
  (let ((buffer (list-json-open (list-json-test--table) t)))
    (unwind-protect
        (with-current-buffer buffer
          (should (derived-mode-p 'list-json-mode))
          (should (equal "json-test" mode-name))
          (should (= 2 (length (list-mode-visible-rows)))))
      (kill-buffer buffer))))

;;; Integration

(ert-deftest list-json-init-installs-the-declaration ()
  "The init function installs the columns and the table hooks."
  (list-json-test--with-table (list-json-test--table :sort '("Name"))
    (should (equal (list-json-table-columns list-json-table)
                   list-mode-columns))
    (should (equal '("Name") list-mode-default-sort-key))
    (should (eq #'list-json-refresh list-mode-refresh-function))
    (should (eq #'list-json--buffer-stale list-mode-stale-function))
    (should (eq #'list-json--imenu imenu-create-index-function))
    (should (equal "json-test" mode-name))))

(ert-deftest list-json-stale-policy-answers-buffer-stale ()
  "The policy answers the whole-table staleness question."
  (with-temp-buffer
    (setq list-json-table (list-json-test--table :stale 'always))
    (should (list-json--buffer-stale))
    (setq list-json-table (list-json-test--table :stale nil))
    (should-not (list-json--buffer-stale))
    (setq list-json-table (list-json-test--table :stale 60))
    (setq list-json--last-run (current-time))
    (should-not (list-json--buffer-stale))
    (setq list-json--last-run (time-subtract (current-time) 120))
    (should (list-json--buffer-stale))
    (setq list-json-table
          (list-json-test--table :stale (lambda (_table) t)))
    (should (list-json--buffer-stale))))

(ert-deftest list-json-buffer-stale-is-nil-while-a-run-is-in-flight ()
  "A policy never kills the answer that it waits for."
  (with-temp-buffer
    (setq list-json-table (list-json-test--table :stale 'always))
    (setq list-json--state 'running)
    (should-not (list-json--buffer-stale))))

(ert-deftest list-json-stale-policy-counts-a-failed-run ()
  "A failed run is an attempt, so a numeric policy does not retry every poll."
  (with-temp-buffer
    (setq list-json-table (list-json-test--table :stale 60))
    (list-json--fail list-json-table 3 "boom")
    (should list-json--last-run)
    (should-not (list-json--buffer-stale))))

(ert-deftest list-json-visit-runs-the-declared-action ()
  "RET runs the visit action of the declaration on the row at point."
  (let* (visited
         (table (list-json-test--table
                 :visit (lambda (row) (push (list-row-key row) visited)))))
    (list-json-test--with-table table
      (list-json-refresh)
      (should (list-mode-test--goto-row "aaaaaaaa-bbbb"))
      (list-mode-visit-row)
      (should (equal '("aaaaaaaa-bbbb") visited)))))

(ert-deftest list-json-imenu-lists-the-printed-rows ()
  "The imenu index names every printed row at its line."
  (list-json-test--with-table (list-json-test--table)
    (list-json-refresh)
    (let ((index (list-json--imenu)))
      (should (equal '("aaaaaaaa-bbbb" "cccccccc-dddd")
                     (mapcar #'car index)))
      (should (cl-every #'markerp (mapcar #'cdr index))))))

(ert-deftest list-json-init-reads-the-public-table-variable ()
  "The documented variable installs the table that a mode declares."
  (with-temp-buffer
    (list-json-mode)
    (setq-local list-json-table (list-json-test--table))
    (list-json-init)
    (list-json-refresh)
    (should (equal '("aaaaaaaa-bbbb" "cccccccc-dddd")
                   (list-mode-test--visible-keys)))))

(ert-deftest list-json-init-resets-the-run-state ()
  "A reused buffer starts with no state or warning from an old table."
  (list-json-test--with-table (list-json-test--table)
    (setq list-json--state 'failed)
    (setq list-json--error "old")
    (setq list-json--key-warned t)
    (list-json-init)
    (should-not list-json--state)
    (should-not list-json--error)
    (should-not list-json--key-warned)))

(ert-deftest list-json-run-sync-honours-the-timeout ()
  "A synchronous run that outlives its timeout reports and gives up."
  (let ((table (list-json-test--table
                :timeout 0.2
                :args (list "-c" "sleep 5"))))
    (list-json-test--with-table table
      (let ((start (float-time)))
        (list-json-refresh)
        (should (< (- (float-time) start) 3))
        (should (eq list-json--state 'failed))
        (should (string-match-p "Timed out" list-json--error))))))

(ert-deftest list-json-refresh-keeps-the-last-answer-of-superseded-runs ()
  "A run that a later refresh superseded does not print."
  (let ((table (list-json-test--table
                :sync nil
                :args (list "-c" (concat "sleep 1; "
                                         (list-json-test--shell
                                          "[{\"id\":\"late\"}]"))))))
    (list-json-test--with-table table
      (list-json-refresh)
      (setf (list-json-table-args table)
            (list "-c" (list-json-test--shell "[{\"id\":\"quick\"}]")))
      (list-json-refresh)
      (list-json-test--wait)
      (should (equal '("quick") (list-mode-test--visible-keys))))))

(ert-deftest list-json-directory-falls-back-to-default-directory ()
  "A directory function that answers nil keeps the buffer directory."
  (let ((table (list-json-test--table
                :directory (lambda (_table) nil))))
    (with-temp-buffer
      (should (equal default-directory (list-json--directory table))))))

(ert-deftest list-json-commands-declare-their-modes ()
  "JSON table commands are annotated for `list-json-mode'."
  (dolist (command '(list-json-refresh list-json-cancel))
    (should (equal (command-modes command) '(list-json-mode)))))

(provide 'list-mode-json-test)
;;; list-mode-json-test.el ends here
