;;; list-mode-test.el --- ERT tests for the list-mode table -*- lexical-binding: t; -*-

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

;; Tests for the row structs, the generics, the rendering, the
;; sorting, the expansion, the refresh and the column fitting.

;;; Code:

(require 'ert)

(require 'autorevert)

(require 'cl-lib)

(require 'face-remap)

(require 'list-mode-test-helper)

;;; Rows

(ert-deftest list-mode-row-struct-defaults ()
  "A fresh row carries its key and no state."
  (let ((row (list-row-create :key "k")))
    (should (equal "k" (list-row-key row)))
    (should-not (list-row-expandable row))
    (should-not (list-row-expanded row))
    (should-not (list-row-child-rows row))
    (should-not (list-row-cell-faces row))
    (should-not (list-row-expandable-p row))))

(ert-deftest list-mode-record-compares-with-equal ()
  "Two rows with equal slots compare `equal', so a key table works."
  (should (equal (list-row-create :key "k")
                 (list-row-create :key "k")))
  (should-not (equal (list-row-create :key "k")
                     (list-row-create :key "j"))))

(ert-deftest list-mode-derived-row-dispatches-on-its-own-type ()
  "A derived row answers through its own generic methods."
  (let ((row (list-mode-test-row
              "k" "name" :size 7
              :kids (list (list-mode-test-row "c" "child")))))
    (should (list-row-p row))
    (should (equal ["name" "7" ""]
                   (list-row-cells row list-mode-columns)))
    (should (list-row-expandable-p row))
    (should (equal '("c")
                   (mapcar #'list-row-key (list-row-children row))))))

(ert-deftest list-mode-plain-row-answers-no-children ()
  "The base row is a leaf."
  (should-not (list-row-children (list-row-create :key "k"))))

(ert-deftest list-mode-plain-row-signals-without-cells ()
  "A row type without a cells method names itself in the error."
  (let ((error (should-error (list-row-cells (list-row-create :key "k")
                                             []))))
    (should (equal 'error (car error)))
    (should (string-match-p "list-row-cells" (cadr error)))))

(ert-deftest list-mode-placeholder-answers-its-label ()
  "The placeholder row fills its first cell with the label."
  (let ((cells (list-row-cells
                (list-row-placeholder-create :key "p")
                [("Name" 4 t) ("Size" 4 t)])))
    (should (equal "loading..." (aref cells 0)))
    (should (equal "" (aref cells 1)))))

;;; Printing

(ert-deftest list-mode-set-rows-prints-each-row ()
  "`list-mode-set-rows' prints one line per top-level row."
  (list-mode-test--with-table (list (list-mode-test-row "a" "alpha")
                                    (list-mode-test-row "b" "beta"))
    (should (equal '("a" "b") (list-mode-test--visible-keys)))
    (should (equal '(0 0) (list-mode-test--visible-depths)))
    (should (equal 2 (count-lines (point-min) (point-max))))
    (should (equal "a" (get-text-property (point) 'tabulated-list-id)))))

(ert-deftest list-mode-before-render-functions-run-before-erase ()
  "The render hook reads the buffer before the print replaces it."
  (let ((seen nil))
    (let ((list-mode-before-render-functions
           (list (lambda () (push (buffer-string) seen)))))
      (with-temp-buffer
        (list-mode-test-mode)
        (list-mode-set-rows (list (list-mode-test-row "a" "alpha")))
        (should (equal (car seen) ""))
        (list-mode-set-rows (list (list-mode-test-row "b" "beta")))
        (should (string-match-p "alpha" (car seen)))))))

(ert-deftest list-mode-after-render-functions-run-after-print ()
  "The render hook runs after each print and may extend the read-only table."
  (let ((calls 0)
        (rendered nil))
    (let ((list-mode-after-render-functions
           (list (lambda ()
                   (setq calls (1+ calls))
                   (push (buffer-string) rendered)
                   (let ((inhibit-read-only t))
                     (goto-char (point-max))
                     (insert "prompt\n"))))))
      (with-temp-buffer
        (list-mode-test-mode)
        (should buffer-read-only)
        (list-mode-set-rows (list (list-mode-test-row "a" "alpha")))
        (should (= calls 1))
        (should (string-match-p "alpha" (car rendered)))
        (should (string-match-p "prompt" (buffer-string)))
        (list-mode-reprint)
        (should (= calls 2))
        (save-excursion
          (goto-char (point-min))
          (should (= (how-many "prompt") 1)))
        (should (equal (list-mode-test--visible-keys) '("a")))))))

(ert-deftest list-mode-row-at-point-answers-the-row-object ()
  "Point on a printed line hands back the row, its key and its path."
  (let ((row (list-mode-test-row "a" "alpha")))
    (list-mode-test--with-table (list row)
      (should (eq row (list-mode-row-at-point)))
      (should (equal "a" (list-mode-key-at-point)))
      (should (equal 0 (list-mode-depth-at-point)))
      (should (equal '("a") (list-mode-key-path-at-point)))
      (should-not (list-mode-parent-row-at-point))
      (should (equal (list (cons row 0)) (list-mode-visible-rows)))
      (should (equal '("a") (list-mode-key-path row))))))

(ert-deftest list-mode-foreign-print-keeps-the-row ()
  "A print that the library did not start still names the row."
  (let ((row (list-mode-test-row "a" "alpha" :help-echo "go")))
    (list-mode-test--with-table (list row)
      (tabulated-list-print)
      (goto-char (point-min))
      (should (eq row (list-mode-row-at-point)))
      (should (equal "a" (list-mode-key-at-point)))
      (should (equal "go" (get-text-property (point) 'help-echo))))))

(ert-deftest list-mode-tabulated-list-sort-keeps-the-rows ()
  "`tabulated-list-sort' sorts the entries and keeps every row property."
  (list-mode-test--with-table (list (list-mode-test-row "b" "beta")
                                    (list-mode-test-row "a" "alpha"))
    (tabulated-list-sort 0)
    (goto-char (point-min))
    (should (equal "a" (list-mode-key-at-point)))
    (forward-line 1)
    (should (equal "b" (list-mode-key-at-point)))))

(ert-deftest list-mode-reprint-after-a-foreign-sort-keeps-rows-aligned ()
  "A reprint falls back after a print that the renderer did not make."
  (list-mode-test--with-table (list (list-mode-test-row "b" "beta")
                                    (list-mode-test-row "a" "alpha"))
    (tabulated-list-sort 0)
    (goto-char (point-min))
    (should (equal "a" (list-mode-key-at-point)))
    (list-mode-reprint)
    (goto-char (point-min))
    (should (equal "b" (list-mode-key-at-point)))
    (should (string-match-p "beta" (list-mode-test--line)))
    (forward-line 1)
    (should (equal "a" (list-mode-key-at-point)))
    (should (string-match-p "alpha" (list-mode-test--line)))))

(ert-deftest list-mode-pads-a-short-cell-answer ()
  "A row that answers one cell prints the other columns empty."
  (let ((row (make-list-mode-test-tiny-row :key "t" :label "tiny")))
    (list-mode-test--with-table (list row)
      (should (equal '("t") (list-mode-test--visible-keys)))
      (should (string-match-p "tiny" (list-mode-test--line))))))

(ert-deftest list-mode-paints-a-declared-cell-face ()
  "The base paints the cell that a row declares a face for."
  (let ((row (list-mode-test-row "a" "alpha" :note "note")))
    (list-mode-test-set-cell-faces row '(("Note" . font-lock-keyword-face)))
    (list-mode-test--with-table (list row)
      (goto-char (point-min))
      (search-forward "note")
      (should (eq 'font-lock-keyword-face
                  (get-text-property (1- (point)) 'face)))
      (goto-char (point-min))
      (search-forward "alpha")
      (should-not (get-text-property (1- (point)) 'face)))))

(ert-deftest list-mode-paints-a-declared-column-face ()
  "A `:face' on a column paints every row of that column."
  (with-temp-buffer
    (list-mode-test-mode)
    (setq-local list-mode-columns
                [("Name" 12 t :face font-lock-variable-name-face)
                 ("Size" 6 t)
                 ("Note" 0 nil)])
    (list-mode-init)
    (list-mode-set-rows (list (list-mode-test-row "a" "alpha" :size 3)))
    (goto-char (point-min))
    (search-forward "alpha")
    (should (eq 'font-lock-variable-name-face
                (get-text-property (1- (point)) 'face)))
    (goto-char (point-min))
    (search-forward "3")
    (should-not (get-text-property (1- (point)) 'face))))

(ert-deftest list-mode-row-face-wins-over-the-column-face ()
  "An entry of `list-row-cell-faces' overrides the column `:face'."
  (let ((row (list-mode-test-row "a" "alpha" :note "note")))
    (list-mode-test-set-cell-faces row '(("Note" . font-lock-warning-face)))
    (with-temp-buffer
      (list-mode-test-mode)
      (setq-local list-mode-columns
                  [("Name" 12 t) ("Size" 6 t)
                   ("Note" 0 nil :face font-lock-doc-face)])
      (list-mode-init)
      (list-mode-set-rows (list row))
      (goto-char (point-min))
      (search-forward "note")
      (should (eq 'font-lock-warning-face
                  (get-text-property (1- (point)) 'face))))))

(ert-deftest list-cell-keeps-the-face-of-a-run ()
  "A cell run names its own face, and a nil face stays plain."
  (let ((cell (list-cell "al" 'bold "pha" nil " (3)" 'shadow)))
    (should (equal "alpha (3)" (substring-no-properties cell)))
    (should (eq 'bold (get-text-property 0 'face cell)))
    (should-not (get-text-property 2 'face cell))
    (should (eq 'shadow (get-text-property 6 'face cell))))
  (should-error (list-cell "a") :type 'error))

(ert-deftest list-cell-keeps-the-face-of-its-text ()
  "A cell run keeps the face and properties that its text carries."
  (let* ((stamp (propertize "stamp" 'face 'bold 'help-echo "full"))
         (cell (list-cell stamp 'shadow)))
    (should (eq 'bold (get-text-property 0 'face cell)))
    (should (equal "full" (get-text-property 0 'help-echo cell))))
  (let ((cell (list-cell (propertize "stamp" 'font-lock-face 'bold)
                         'shadow)))
    (should-not (get-text-property 0 'face cell))
    (should (eq 'bold (get-text-property 0 'font-lock-face cell)))))

(ert-deftest list-mode-a-run-face-beats-the-column-face ()
  "A run keeps its face, and the column face paints the runs without one."
  (let ((row (list-mode-test-row
              "a" (list-cell "al" 'bold "pha" nil) :size 3)))
    (with-temp-buffer
      (list-mode-test-mode)
      (setq-local list-mode-columns
                  [("Name" 12 t :face font-lock-variable-name-face)
                   ("Size" 6 t)])
      (list-mode-init)
      (list-mode-set-rows (list row))
      (goto-char (point-min))
      (search-forward "al")
      (should (eq 'bold (get-text-property (1- (point)) 'face)))
      (search-forward "pha")
      (should (eq 'font-lock-variable-name-face
                  (get-text-property (1- (point)) 'face))))))

(ert-deftest list-mode-a-run-face-beats-the-row-face ()
  "A run keeps its face, and the row face paints the runs without one."
  (let ((row (list-mode-test-row
              "a" (list-cell "al" 'bold "pha" nil) :size 3)))
    (list-mode-test-set-cell-faces row '(("Name" . font-lock-warning-face)))
    (list-mode-test--with-table (list row)
      (goto-char (point-min))
      (search-forward "al")
      (should (eq 'bold (get-text-property (1- (point)) 'face)))
      (search-forward "pha")
      (should (eq 'font-lock-warning-face
                  (get-text-property (1- (point)) 'face))))))

(ert-deftest list-mode-keeps-a-run-face-below-the-indentation ()
  "The indentation of a deep row stays plain while the run keeps its face."
  (let* ((child (list-mode-test-row "b" (list-cell "ki" 'bold "d" nil)))
         (parent (list-mode-test-row "a" "root" :kids (list child))))
    (setf (list-row-expanded parent) t)
    (list-mode-test--with-table (list parent)
      (list-mode-test--goto-row "b")
      (search-forward "ki")
      (should (eq 'bold (get-text-property (1- (point)) 'face)))
      (let ((indent-end (+ (line-beginning-position) list-mode-indent)))
        (goto-char (line-beginning-position))
        (should-not (get-text-property (point) 'face))
        (goto-char (1- indent-end))
        (should-not (get-text-property (point) 'face))))))

(ert-deftest list-mode-paints-a-declared-face-on-a-button-cell ()
  "A declared face reaches a cons cell without dropping its button."
  (let ((row (list-mode-test-row "a" "alpha"
                                 :note '("run" help-echo "go"))))
    (list-mode-test-set-cell-faces row '(("Note" . font-lock-keyword-face)))
    (list-mode-test--with-table (list row)
      (goto-char (point-min))
      (search-forward "run")
      (should (eq 'font-lock-keyword-face
                  (get-text-property (1- (point)) 'face)))
      (should (equal "go" (get-text-property (1- (point)) 'help-echo)))
      (should (button-at (1- (point)))))))

(ert-deftest list-mode-answers-no-mouse-help-by-default ()
  "A row type without a mouse declaration answers nothing."
  (let ((row (make-list-mode-test-tiny-row :key "t" :label "tiny")))
    (should-not (list-row-help-echo row))
    (should-not (list-row-mouse-face row))))

(ert-deftest list-mode-prints-row-help-echo-on-the-whole-line ()
  "The help of a row covers its line and wins over the cell help."
  (let ((row (list-mode-test-row "a" "alpha" :help-echo "open it")))
    (list-mode-test--with-table (list row)
      (should (equal "open it" (get-text-property (point-min) 'help-echo)))
      (should (equal "open it" (get-text-property (1- (point-max))
                                                  'help-echo))))))

(ert-deftest list-mode-prints-row-mouse-face-on-the-name-cell ()
  "The mouse face covers the name and stops before the next column."
  (let ((row (list-mode-test-row "a" "alpha" :mouse-face 'highlight)))
    (list-mode-test--with-table (list row)
      (let ((beg (point-min))
            (end (+ (point-min) (length "alpha"))))
        (should (eq 'highlight (get-text-property beg 'mouse-face)))
        (should (eq 'highlight (get-text-property (1- end) 'mouse-face)))
        (should-not (get-text-property end 'mouse-face))))))

(ert-deftest list-mode-mouse-face-covers-a-wide-name ()
  "The span of the mouse face counts characters, not display columns."
  (let ((row (list-mode-test-row "a" "日本" :mouse-face 'highlight)))
    (list-mode-test--with-table (list row)
      (let ((beg (point-min))
            (end (+ (point-min) (length "日本"))))
        (should (eq 'highlight (get-text-property beg 'mouse-face)))
        (should (eq 'highlight (get-text-property (1- end) 'mouse-face)))
        (should-not (get-text-property end 'mouse-face))))))

(ert-deftest list-mode-mouse-face-skips-the-indentation ()
  "A child row marks its name and never its indentation."
  (let* ((child (list-mode-test-row "b" "kid" :mouse-face 'highlight))
         (parent (list-mode-test-row "a" "root" :kids (list child))))
    (setf (list-row-expanded parent) t)
    (list-mode-test--with-table (list parent)
      (list-mode-test--goto-row "b")
      (let ((indent-end (+ (line-beginning-position) list-mode-indent)))
        (should-not (get-text-property (line-beginning-position) 'mouse-face))
        (should-not (get-text-property (1- indent-end) 'mouse-face))
        (should (eq 'highlight (get-text-property indent-end 'mouse-face)))))))

(ert-deftest list-mode-mouse-face-stops-at-a-truncated-column ()
  "A name that the fit truncated marks no cell of the next column."
  (with-temp-buffer
    (list-mode-test-mode)
    (setq-local list-mode-columns [("Name" 4 t) ("Size" 6 t) ("Note" 0 nil)])
    (list-mode-init)
    (list-mode-set-rows
     (list (list-mode-test-row "a" "alphabetical" :size 7
                               :mouse-face 'highlight)))
    (goto-char (point-min))
    (search-forward "7")
    (should-not (get-text-property (point) 'mouse-face))
    (should-not (get-text-property (1- (point)) 'mouse-face))))

(ert-deftest list-mode-warns-about-a-cell-face-that-names-no-column ()
  "A face declaration that paints nothing is reported once per table."
  (let ((row (list-mode-test-row "a" "alpha"))
        (warnings nil))
    (list-mode-test-set-cell-faces row '(("Nope" . bold)))
    (cl-letf (((symbol-function 'display-warning)
               (lambda (_type message &rest _)
                 (push message warnings))))
      (list-mode-test--with-table (list row)
        (should (equal 1 (length warnings)))
        (should (string-match-p "Nope" (car warnings)))
        (list-mode-reprint)
        (should (equal 1 (length warnings)))))))

(ert-deftest list-mode-warns-about-a-column-face-that-names-no-face ()
  "A `:face' that names no face is reported."
  (let ((warnings nil))
    (cl-letf (((symbol-function 'display-warning)
               (lambda (_type message &rest _)
                 (push message warnings))))
      (with-temp-buffer
        (list-mode-test-mode)
        (setq-local list-mode-columns
                    [("Name" 12 t :face no-such-face) ("Size" 6 t)])
        (list-mode-init)
        (list-mode-set-rows (list (list-mode-test-row "a" "alpha")))
        (should (equal 1 (length warnings)))
        (should (string-match-p "no-such-face" (car warnings)))))))

(ert-deftest list-mode-accepts-an-anonymous-face ()
  "An anonymous face spec is no unknown face, and it paints."
  (let ((warnings nil))
    (cl-letf (((symbol-function 'display-warning)
               (lambda (_type message &rest _)
                 (push message warnings))))
      (with-temp-buffer
        (list-mode-test-mode)
        (setq-local list-mode-columns
                    [("Name" 12 t :face (:foreground "red"))
                     ("Size" 6 t)])
        (list-mode-init)
        (list-mode-set-rows (list (list-mode-test-row "a" "alpha")))
        (should-not warnings)
        (goto-char (point-min))
        (search-forward "alpha")
        (should (equal '(:foreground "red")
                       (get-text-property (1- (point)) 'face)))))))

(ert-deftest list-mode-cell-face-leaves-the-indentation-plain ()
  "A face on the first cell paints no indentation."
  (let* ((child (list-mode-test-row "a1" "one"))
         (row (list-mode-test-row "a" "a" :kids (list child))))
    (list-mode-test-set-cell-faces child '(("Name" . font-lock-keyword-face)))
    (list-mode-test--with-table (list row)
      (list-mode-test--goto-row "a")
      (list-mode-toggle-row)
      (list-mode-test--goto-row "a1")
      (should-not (get-text-property (line-beginning-position) 'face))
      (should (eq 'font-lock-keyword-face
                  (get-text-property (+ (line-beginning-position)
                                        list-mode-indent)
                                     'face))))))

(ert-deftest list-mode-set-rows-outside-the-mode-signals ()
  "The setter refuses a buffer that is not a list table."
  (with-temp-buffer
    (should-error (list-mode-set-rows nil) :type 'user-error))
  (with-temp-buffer
    (list-mode-test-mode)
    (should-error (list-mode-set-rows 'not-a-row-list) :type 'user-error)))

;;; Expansion

(ert-deftest list-mode-toggle-row-expands-and-collapses ()
  "A toggle prints the child rows indented and folds them again."
  (let* ((child (list-mode-test-row "a1" "alpha one"))
         (row (list-mode-test-row "a" "alpha" :kids (list child))))
    (list-mode-test--with-table (list row (list-mode-test-row "b" "beta"))
      (list-mode-test--goto-row "a")
      (list-mode-toggle-row)
      (should (equal '("a" "a1" "b") (list-mode-test--visible-keys)))
      (should (equal '(0 1 0) (list-mode-test--visible-depths)))
      (should (list-row-expanded row))
      (list-mode-test--goto-row "a1")
      (should (eq child (list-mode-row-at-point)))
      (should (eq row (list-mode-parent-row-at-point)))
      (should (equal '("a" "a1") (list-mode-key-path-at-point)))
      (list-mode-test--goto-row "a")
      (list-mode-toggle-row)
      (should (equal '("a" "b") (list-mode-test--visible-keys)))
      (should-not (list-row-expanded row)))))

(ert-deftest list-mode-expands-more-than-one-level ()
  "A child row expands further, as in Tired."
  (let* ((grandchild (list-mode-test-row "a1x" "deep"))
         (child (list-mode-test-row "a1" "mid" :kids (list grandchild)))
         (row (list-mode-test-row "a" "top" :kids (list child))))
    (list-mode-test--with-table (list row)
      (list-mode-test--goto-row "a")
      (list-mode-toggle-row)
      (list-mode-test--goto-row "a1")
      (list-mode-toggle-row)
      (should (equal '("a" "a1" "a1x") (list-mode-test--visible-keys)))
      (should (equal '(0 1 2) (list-mode-test--visible-depths)))
      (should (equal '("a" "a1" "a1x")
                     (list-mode-key-path
                      (list-mode-find-row "a1x")))))))

(ert-deftest list-mode-collapse-hides-the-whole-subtree ()
  "Collapsing a parent hides every row below it."
  (let* ((grandchild (list-mode-test-row "a1x" "deep"))
         (child (list-mode-test-row "a1" "mid" :kids (list grandchild)))
         (row (list-mode-test-row "a" "top" :kids (list child))))
    (list-mode-test--with-table (list row)
      (list-mode-test--goto-row "a")
      (list-mode-toggle-row)
      (list-mode-test--goto-row "a1")
      (list-mode-toggle-row)
      (should (equal '("a" "a1" "a1x") (list-mode-test--visible-keys)))
      (list-mode-test--goto-row "a")
      (list-mode-collapse-row)
      (should (equal '("a") (list-mode-test--visible-keys))))))

(ert-deftest list-mode-pending-shows-a-placeholder ()
  "A :pending answer prints a placeholder row."
  (let ((row (list-mode-test-row "s" "slow" :slow t)))
    (list-mode-test--with-table (list row)
      (list-mode-test--goto-row "s")
      (list-mode-toggle-row)
      (should (eq :pending (list-row-child-rows row)))
      (should (equal '("s" (:pending "s"))
                     (list-mode-test--visible-keys)))
      (forward-line 1)
      (should (equal "loading..." (string-trim (list-mode-test--line)))))))

(ert-deftest list-mode-set-children-replaces-the-placeholder ()
  "The callback of a fetch swaps the placeholder for its rows."
  (let ((row (list-mode-test-row "s" "slow" :slow t)))
    (list-mode-test--with-table (list row)
      (list-mode-test--goto-row "s")
      (list-mode-toggle-row)
      (list-mode-set-children row (list (list-mode-test-row "s1" "one")))
      (should (equal '("s" "s1") (list-mode-test--visible-keys)))
      (should (equal '(0 1) (list-mode-test--visible-depths)))
      (should (list-row-expanded row)))))

(ert-deftest list-mode-set-children-outside-the-table-stays-quiet ()
  "A row that left the table takes its answer without a reprint."
  (let ((row (list-mode-test-row "s" "slow" :slow t)))
    (with-temp-buffer
      (list-mode-test-mode)
      (list-mode-set-rows nil)
      (setf (list-row-expanded row) t)
      (list-mode-set-children row (list (list-mode-test-row "s1" "one")))
      (should (list-row-expanded row)))))

(ert-deftest list-mode-empty-answer-demotes-the-row ()
  "A fetch that answered nothing turns its row into a leaf."
  (let ((row (list-mode-test-row "e" "empty")))
    (setf (list-row-expandable row) t)
    (list-mode-test--with-table (list row)
      (list-mode-test--goto-row "e")
      (list-mode-toggle-row)
      (should-not (list-row-expanded row))
      (should-not (list-row-expandable row))
      (should-not (list-row-expandable-p row)))))

(ert-deftest list-mode-failing-child-fetch-keeps-the-table ()
  "A child fetch that signals warns and leaves the row a leaf."
  (let ((row (list-mode-test-row "a" "alpha"))
        (warned nil))
    (setf (list-row-expandable row) t)
    (cl-letf (((symbol-function 'list-row-children)
               (lambda (_row) (error "Boom")))
              ((symbol-function 'display-warning)
               (lambda (&rest _arguments) (setq warned t))))
      (list-mode-test--with-table (list row)
        (list-mode-test--goto-row "a")
        (list-mode-toggle-row)))
    (should warned)
    (should-not (list-row-expanded row))
    (should-not (list-row-expandable row))))

(ert-deftest list-mode-toggle-row-on-a-leaf-signals ()
  "A row without child rows refuses a toggle."
  (let ((row (list-mode-test-row "a" "alpha")))
    (list-mode-test--with-table (list row)
      (list-mode-test--goto-row "a")
      (should-error (list-mode-toggle-row) :type 'user-error))))

(ert-deftest list-mode-expand-all-and-collapse-all ()
  "The two bulk commands reach the rows that the table prints."
  (let ((first (list-mode-test-row "a" "a" :kids (list (list-mode-test-row "a1" "a1"))))
        (second (list-mode-test-row "b" "b" :kids (list (list-mode-test-row "b1" "b1")))))
    (list-mode-test--with-table (list first second)
      (list-mode-expand-all)
      (should (equal '("a" "a1" "b" "b1") (list-mode-test--visible-keys)))
      (list-mode-collapse-all)
      (should (equal '("a" "b") (list-mode-test--visible-keys))))))

(ert-deftest list-mode-toggle-all-flips-the-whole-table ()
  "The toggle expands a collapsed table and collapses an open one."
  (let ((row (list-mode-test-row "a" "a" :kids (list (list-mode-test-row "a1" "a1")))))
    (list-mode-test--with-table (list row)
      (list-mode-toggle-all)
      (should (equal '("a" "a1") (list-mode-test--visible-keys)))
      (list-mode-toggle-all)
      (should (equal '("a") (list-mode-test--visible-keys))))))

(ert-deftest list-mode-indent-sets-the-child-indentation ()
  "A binding of `list-mode-indent' reaches the child cells."
  (let* ((list-mode-indent 4)
         (child (list-mode-test-row "a1" "one"))
         (row (list-mode-test-row "a" "a" :kids (list child))))
    (list-mode-test--with-table (list row)
      (list-mode-test--goto-row "a")
      (list-mode-toggle-row)
      (list-mode-test--goto-row "a1")
      (should (string-prefix-p
               (concat (make-string tabulated-list-padding ?\s)
                       "    one")
               (list-mode-test--line))))))

;;; Sorting

(ert-deftest list-mode-sorts-every-level-on-its-own ()
  "A sort keeps a child row behind its parent and sorts siblings."
  (let ((row (list-mode-test-row
              "b" "beta"
              :kids (list (list-mode-test-row "b2" "two")
                          (list-mode-test-row "b1" "one")))))
    (list-mode-test--with-table (list row (list-mode-test-row "a" "alpha"))
      (list-mode-test--goto-row "b")
      (list-mode-toggle-row)
      (list-mode-set-sort "Name")
      (should (equal '("a" "b" "b1" "b2") (list-mode-test--visible-keys)))
      (list-mode-set-sort "Name" t)
      (should (equal '("b" "b2" "b1" "a") (list-mode-test--visible-keys))))))

(ert-deftest list-mode-sort-flips-direction-on-the-same-column ()
  "The sort command toggles the column at point and honours a prefix."
  (list-mode-test--with-table (list (list-mode-test-row "a" "alpha")
                                    (list-mode-test-row "b" "beta"))
    (list-mode-sort)
    (should (equal '("Name" . nil) (list-mode-sort-key)))
    (should (equal '("a" "b") (list-mode-test--visible-keys)))
    (list-mode-sort)
    (should (equal '("b" "a") (list-mode-test--visible-keys)))
    (list-mode-sort -1)
    (should-not (list-mode-sort-key))
    (should (equal '("a" "b") (list-mode-test--visible-keys)))))

(ert-deftest list-mode-set-sort-rejects-an-unknown-column ()
  "A column that the table does not declare signals."
  (list-mode-test--with-table (list (list-mode-test-row "a" "alpha"))
    (should-error (list-mode-set-sort "Missing") :type 'user-error)))

(ert-deftest list-mode-sort-ignores-an-unsortable-column ()
  "A column without a sorter refuses a sort."
  (list-mode-test--with-table (list (list-mode-test-row "a" "alpha"))
    (should-error (list-mode-set-sort "Note") :type 'user-error)))

(ert-deftest list-mode-sort-key-survives-a-reprint ()
  "The sort state belongs to the table, not to one print."
  (list-mode-test--with-table (list (list-mode-test-row "a" "alpha")
                                    (list-mode-test-row "b" "beta"))
    (list-mode-set-sort "Name" t)
    (list-mode-reprint)
    (should (equal '("b" "a") (list-mode-test--visible-keys)))
    (should (equal '("Name" . t) (list-mode-sort-key)))))

;;; Refresh

(ert-deftest list-mode-reprint-keeps-an-unchanged-prefix ()
  "A reprint keeps the prefix lines and updates only the suffix."
  (let ((row-a (list-mode-test-row "a" "alpha"))
        (row-b (list-mode-test-row "b" "beta"))
        (row-c (list-mode-test-row "c" "gamma")))
    (list-mode-test--with-table (list row-a row-b row-c)
      (let ((inhibit-read-only t))
        (put-text-property (point-min) (line-end-position)
                           'list-mode-test-prefix t))
      (let ((erased nil)
            (original (symbol-function 'erase-buffer)))
        (cl-letf (((symbol-function 'erase-buffer)
                   (lambda ()
                     (setq erased t)
                     (funcall original))))
          (let ((fresh-a (list-mode-test-row "a" "alpha"))
                (fresh-b (list-mode-test-row "b" "beta"))
                (fresh-c (list-mode-test-row "c" "gamma" :note "two")))
            (list-mode-set-rows (list fresh-a fresh-b fresh-c))
            (should-not erased)
            (should (eq t (get-text-property (point-min)
                                             'list-mode-test-prefix)))
            (should (eq fresh-a (list-mode-row-at-point)))
            (list-mode-test--goto-row "c")
            (should (eq fresh-c (list-mode-row-at-point)))
            (should (equal "two"
                           (aref (list-row-cells fresh-c list-mode-columns)
                                 2)))))))))

(ert-deftest list-mode-partial-reprint-keeps-point-and-column ()
  "A partial reprint keeps point on a prefix or suffix row."
  (list-mode-test--with-table
      (list (list-mode-test-row "a" "alpha")
            (list-mode-test-row "b" "beta")
            (list-mode-test-row "c" "gamma"))
    (list-mode-test--goto-row "a")
    (forward-char 4)
    (list-mode-set-rows
     (list (list-mode-test-row "a" "alpha")
           (list-mode-test-row "b" "beta")
           (list-mode-test-row "c" "gamma" :note "two")))
    (should (equal "a" (list-mode-key-at-point)))
    (should (= 4 (current-column)))
    (list-mode-test--goto-row "c")
    (forward-char 3)
    (list-mode-set-rows
     (list (list-mode-test-row "a" "alpha")
           (list-mode-test-row "b" "beta")
           (list-mode-test-row "c" "gamma" :note "three")))
    (should (equal "c" (list-mode-key-at-point)))
    (should (= 3 (current-column)))))

(ert-deftest list-mode-partial-reprint-point-on-deleted-top-row-goes-to-min ()
  "Removing the top row at point leaves point at the start of the table."
  (list-mode-test--with-table
      (list (list-mode-test-row "a" "alpha")
            (list-mode-test-row "b" "beta")
            (list-mode-test-row "c" "gamma"))
    (list-mode-test--goto-row "c")
    (list-mode-set-rows
     (list (list-mode-test-row "a" "alpha")
           (list-mode-test-row "b" "beta")))
    (should (= (point) (point-min)))
    (should (equal "a" (list-mode-key-at-point)))))

(ert-deftest list-mode-right-aligned-table-reprints-whole-table ()
  "A right-aligned column falls back to a full print."
  (with-temp-buffer
    (list-mode-test-mode)
    (setq-local list-mode-columns
                [("Name" 8 nil)
                 ("Size" 6 t :right-align t)
                 ("Note" 0 nil)])
    (list-mode-init)
    (list-mode-set-rows
     (list (list-mode-test-row "a" "abcdefgh" :size 1)
           (list-mode-test-row "b" "beta" :size 2)))
    (let ((erased nil)
          (original (symbol-function 'erase-buffer)))
      (cl-letf (((symbol-function 'erase-buffer)
                 (lambda ()
                   (setq erased t)
                   (funcall original))))
        (list-mode-set-rows
         (list (list-mode-test-row "a" "abcdefgh" :size 1)
               (list-mode-test-row "b" "beta" :size 123456))))
      (should erased))))

(ert-deftest list-mode-set-rows-keeps-point-on-the-same-key ()
  "A rebuild keeps point on the row of the same key."
  (list-mode-test--with-table (list (list-mode-test-row "a" "alpha")
                                    (list-mode-test-row "b" "beta"))
    (list-mode-test--goto-row "b")
    (list-mode-set-rows (list (list-mode-test-row "c" "gamma")
                              (list-mode-test-row "b" "beta again")
                              (list-mode-test-row "a" "alpha")))
    (should (equal "b" (list-mode-key-at-point)))))

(ert-deftest list-mode-set-rows-keeps-open-rows-open ()
  "A rebuild copies the expanded flag and re-reads the child rows."
  (let ((row (list-mode-test-row
              "b" "beta"
              :kids (list (list-mode-test-row "b1" "one")))))
    (list-mode-test--with-table (list row)
      (list-mode-test--goto-row "b")
      (list-mode-toggle-row)
      (should (equal '("b" "b1") (list-mode-test--visible-keys)))
      (let ((fresh (list-mode-test-row
                    "b" "beta"
                    :kids (list (list-mode-test-row "b9" "nine")))))
        (list-mode-set-rows (list fresh))
        (should (list-row-expanded fresh))
        (should (equal '("b" "b9") (list-mode-test--visible-keys)))))))

(ert-deftest list-mode-set-rows-keeps-an-equal-list ()
  "An equal list prints nothing, so the printed rows keep their objects."
  (let ((row (list-mode-test-row "a" "alpha")))
    (list-mode-test--with-table (list row)
      (let ((same (list (list-mode-test-row "a" "alpha"))))
        (should (equal same list-mode-rows))
        (list-mode-set-rows same)
        (should (eq row (list-mode-row-at-point)))))))

(ert-deftest list-mode-revert-calls-the-refresh-function ()
  "`revert-buffer' reads new rows through the mode function."
  (let (called)
    (list-mode-test--with-table nil
      (setq-local list-mode-refresh-function
                  (lambda () (setq called t)))
      (list-mode-revert)
      (should called))))

(ert-deftest list-mode-revert-without-a-function-reprints ()
  "A static table reprints the rows that it holds."
  (list-mode-test--with-table (list (list-mode-test-row "a" "alpha"))
    (setq-local list-mode-refresh-function nil)
    (list-mode-revert)
    (should (equal '("a") (list-mode-test--visible-keys)))))

(ert-deftest list-mode-buffer-stale-reads-the-mode-function ()
  "The stale hook answers through the mode function."
  (list-mode-test--with-table nil
    (should-not (list-mode--buffer-stale))
    (setq-local list-mode-stale-function (lambda () t))
    (should (list-mode--buffer-stale))))

;;; Staleness

(cl-defstruct (list-mode-test-broken-row (:include list-row)
                                         (:constructor list-mode-test-broken-row-create))
  "Row of the fixture table whose cell method signals.")

(cl-defmethod list-row-cells ((_row list-mode-test-broken-row) _columns)
  "Signal that the data behind the broken row went away."
  (error "The data went away"))

(ert-deftest list-mode-plain-row-is-not-stale ()
  "The base row holds no data that can go stale."
  (should-not (list-row-stale-p (list-row-create :key "k"))))

(ert-deftest list-mode-stale-row-does-not-expand ()
  "A stale row loads no children, and the toggle names the refresh."
  (let* ((child (list-mode-test-row "a1" "one"))
         (row (list-mode-test-row "a" "alpha" :kids (list child) :stale t)))
    (list-mode-test--with-table (list row)
      (should-not (list-row-expandable-p row))
      (let ((error (should-error (list-mode-toggle-row) :type 'user-error)))
        (should (string-match-p "out of date" (cadr error))))
      (should-not (list-row-expanded row))
      (list-mode-expand-all)
      (should-not (list-row-expanded row))
      (should (equal '("a") (list-mode-test--visible-keys))))))

(ert-deftest list-mode-stale-expanded-row-shows-no-children ()
  "A stale row that was expanded prints no child rows."
  (let* ((child (list-mode-test-row "a1" "one"))
         (row (list-mode-test-row "a" "alpha" :kids (list child))))
    (setf (list-row-expanded row) t)
    (setf (list-mode-test-row-stale row) t)
    (list-mode-test--with-table (list row)
      (should (equal '("a") (list-mode-test--visible-keys))))))

(ert-deftest list-mode-stale-visit-signals ()
  "A visit of a stale row names the refresh and reaches no method."
  (let ((row (list-mode-test-row "a" "alpha" :stale t)))
    (list-mode-test--with-table (list row)
      (setq list-mode-test-visited nil)
      (let ((error (should-error (list-mode-visit-row) :type 'user-error)))
        (should (string-match-p "out of date" (cadr error))))
      (should-not list-mode-test-visited))))

(ert-deftest list-mode-stale-p-reads-the-printed-rows ()
  "The table is stale when one of its printed rows is stale."
  (list-mode-test--with-table
      (list (list-mode-test-row "a" "alpha")
            (list-mode-test-row "b" "beta" :stale t))
    (should (list-mode-stale-p))
    (should (list-mode--buffer-stale))))

(ert-deftest list-mode-buffer-stale-prefers-the-mode-function ()
  "A mode function answers for the table, stale rows or not."
  (let ((row (list-mode-test-row "a" "alpha" :stale t)))
    (list-mode-test--with-table (list row)
      (should (list-mode--buffer-stale))
      (setq-local list-mode-stale-function (lambda () nil))
      (should-not (list-mode--buffer-stale)))))

(ert-deftest list-mode-marks-a-stale-line ()
  "The mark pass dims a stale row and keeps its indentation plain."
  (let* ((child (list-mode-test-row "a1" "one" :stale t))
         (row (list-mode-test-row "a" "alpha" :kids (list child)))
         (other (list-mode-test-row "b" "beta")))
    (list-mode-test--with-shown-table (list row other)
      (list-mode-toggle-row)
      (should (equal '(0 1 0) (list-mode-test--visible-depths)))
      (list-mode-mark-stale-rows)
      (list-mode-mark-stale-rows)
      (let* ((marks (list-mode-test--stale-marks))
             (mark (car marks))
             (start (and mark (overlay-start mark)))
             (line (and start
                        (save-excursion
                          (goto-char start)
                          (line-beginning-position))))
             (end (and start
                       (save-excursion
                         (goto-char start)
                         (line-end-position))))
             (text (and start (buffer-substring-no-properties
                               start end))))
        (should (= 1 (length marks)))
        (should (eq 'list-row-stale (overlay-get mark 'face)))
        (should (equal 2 (- start line)))
        (should (string-prefix-p "one" text))))))

(ert-deftest list-mode-mark-clears-a-fresh-line ()
  "A row that answers fresh again loses its mark."
  (let* ((child (list-mode-test-row "a1" "one" :stale t))
         (row (list-mode-test-row "a" "alpha" :kids (list child))))
    (list-mode-test--with-shown-table (list row)
      (list-mode-toggle-row)
      (list-mode-mark-stale-rows)
      (should (= 1 (length (list-mode-test--stale-marks))))
      (setf (list-mode-test-row-stale child) nil)
      (list-mode-mark-stale-rows)
      (should-not (list-mode-test--stale-marks)))))

(ert-deftest list-mode-mark-starts-at-the-first-cell ()
  "The mark starts at the first cell, not at the first non-blank."
  (let ((row (list-mode-test-row "a" "" :stale t)))
    (list-mode-test--with-shown-table (list row)
      (list-mode-mark-stale-rows)
      (let* ((mark (car (list-mode-test--stale-marks)))
             (start (and mark (overlay-start mark))))
        (should mark)
        (should (equal start (line-beginning-position)))))))

(ert-deftest list-mode-pre-redisplay-marks-a-stale-row ()
  "The buffer-local redisplay hook paints the stale rows of a window."
  (let ((row (list-mode-test-row "a" "alpha" :stale t)))
    (list-mode-test--with-shown-table (list row)
      (should (memq #'list-mode--pre-redisplay pre-redisplay-functions))
      (mapc #'delete-overlay (list-mode-test--stale-marks))
      (run-hook-with-args 'pre-redisplay-functions (selected-window))
      (should (= 1 (length (list-mode-test--stale-marks)))))))

(ert-deftest list-mode-mark-rejects-a-window-of-another-buffer ()
  "A window that shows another buffer signals instead of marking."
  (let ((row (list-mode-test-row "a" "alpha" :stale t)))
    (list-mode-test--with-table (list row)
      (let ((error (should-error (list-mode-mark-stale-rows
                                  (selected-window))
                                 :type 'user-error)))
        (should (string-match-p "another buffer" (cadr error)))))))

(ert-deftest list-mode-auto-revert-asks-once-for-the-same-stale-rows ()
  "A reprint that cannot clear the staleness stops the auto-revert loop."
  (let ((row (list-mode-test-row "a" "alpha" :stale t)))
    (list-mode-test--with-table (list row)
      (setq-local list-mode-refresh-function nil)
      (should (list-mode--buffer-stale))
      (list-mode-revert)
      (should (equal '("a") list-mode--reverted-stale))
      (should-not (list-mode--buffer-stale))
      (setf (list-mode-test-row-stale row) nil)
      (should-not (list-mode--buffer-stale))
      (setf (list-mode-test-row-stale row) t)
      (should (list-mode--buffer-stale)))))

(ert-deftest list-mode-cell-failure-warns-once-and-prints ()
  "A broken cell method leaves empty cells and warns once per table."
  (with-temp-buffer
    (list-mode-test-mode)
    (let ((warnings 0))
      (cl-letf (((symbol-function 'display-warning)
                 (lambda (_type message &rest _)
                   (when (string-match-p "Cells of" message)
                     (incf warnings)))))
        (list-mode-set-rows
         (list (list-mode-test-row "a" "alpha")
               (list-mode-test-broken-row-create :key "bad")))
        (list-mode-reprint))
      (should (= 1 warnings))
      (should (equal '("a" "bad") (list-mode-test--visible-keys)))
      (should (equal ["" "" ""]
                     (list-mode--raw-cells (nth 0 (cadr list-mode--visible))))))))

(ert-deftest list-mode-auto-revert-refreshes-a-stale-table ()
  "`auto-revert-mode' reverts a table whose printed row went stale."
  (let* ((row (list-mode-test-row "a" "alpha"))
         (fresh (list-mode-test-row "a" "alpha")))
    (list-mode-test--with-table (list row (list-mode-test-row "b" "beta"))
      (setq-local list-mode-refresh-function
                  (lambda ()
                    (list-mode-set-rows
                     (list fresh (list-mode-test-row "b" "beta")))))
      (setf (list-mode-test-row-stale row) t)
      (should (list-mode--buffer-stale))
      (goto-char (point-min))
      (let ((auto-revert-mode t)
            (auto-revert-verbose nil))
        ;; `auto-revert-handler' reads the bindings through `symbol-value'.
        (ignore auto-revert-mode auto-revert-verbose)
        (auto-revert-handler))
      (should-not (list-mode-stale-p))
      (should (equal "a" (list-mode-key-at-point))))))

;;; Reading the table

(ert-deftest list-mode-find-row-reads-loaded-children-only ()
  "The lookup reaches a loaded child row and no unloaded one."
  (let* ((child (list-mode-test-row "a1" "one"))
         (row (list-mode-test-row "a" "alpha" :kids (list child))))
    (list-mode-test--with-table (list row (list-mode-test-row "b" "beta"))
      (should (eq row (list-mode-find-row "a")))
      (should-not (list-mode-find-row "a1"))
      (goto-char (point-min))
      (list-mode-toggle-row)
      (should (eq child (list-mode-find-row "a1")))
      (should-not (list-mode-find-row "missing")))))

(ert-deftest list-mode-visible-rows-describes-the-printed-tree ()
  "The helper answers one pair per printed line."
  (let* ((child (list-mode-test-row "a1" "one"))
         (row (list-mode-test-row "a" "alpha" :kids (list child))))
    (list-mode-test--with-table (list row)
      (list-mode-test--goto-row "a")
      (list-mode-toggle-row)
      (should (equal (list (cons "a" 0) (cons "a1" 1))
                     (mapcar (lambda (pair)
                               (cons (list-row-key (car pair)) (cdr pair)))
                             (list-mode-visible-rows)))))))

(ert-deftest list-mode-visit-row-reaches-the-row-method ()
  "The visit command runs the method of the row type."
  (let ((list-mode-test-visited nil)
        (row (list-mode-test-row "a" "alpha")))
    (list-mode-test--with-table (list row)
      (goto-char (point-min))
      (list-mode-visit-row)
      (should (equal '("a") list-mode-test-visited)))))

(ert-deftest list-mode-visit-defaults-to-a-user-error ()
  "A row type without a visit method refuses the command."
  (let ((row (list-row-placeholder-create :key "p")))
    (list-mode-test--with-table (list row)
      (goto-char (point-min))
      (should-error (list-mode-visit-row) :type 'user-error))))

(ert-deftest list-mode-binds-the-other-window-visit-to-o ()
  "The `o' key visits the row in another window."
  (should (eq #'list-mode-visit-row-other-window
              (lookup-key list-mode-map "o"))))

(ert-deftest list-mode-visit-row-other-window-holds-a-display-action ()
  "The visit in another window passes a display action to the row.
The value of `display-buffer-overriding-action' is one action, so
the function list and the alist stay in one cons."
  (let* ((seen :untouched)
         (list-mode-test-visited nil)
         (row (list-mode-test-row "a" "alpha")))
    (list-mode-test--with-table (list row)
      (cl-letf (((symbol-function 'list-mode-visit-row)
                 (lambda () (setq seen display-buffer-overriding-action))))
        (list-mode-visit-row-other-window))
      (should (equal '((display-buffer-reuse-window
                        display-buffer-pop-up-window)
                       (inhibit-same-window . t))
                     seen)))))

(ert-deftest list-mode-visit-row-other-window-avoids-the-table-window ()
  "A visit that cannot split still lands its buffer in another window.
The display action then falls back to a window that the visit may
take, instead of reaching the selected window or signalling."
  (let* ((start (selected-window))
         (list-mode-test-visited nil)
         (target (get-buffer-create " *list-mode-other-window*"))
         (row (list-mode-test-row
               "a" "alpha"
               :opener (lambda (_row) (pop-to-buffer target)))))
    (unwind-protect
        (progn
          (split-window)
          (with-temp-buffer
            (list-mode-test-mode)
            (list-mode-set-rows (list row))
            (goto-char (point-min))
            (let ((split-window-preferred-function (lambda (_window) nil)))
              (list-mode-visit-row-other-window))
            (should-not (eq start (selected-window)))
            (should (eq target (window-buffer (selected-window))))))
      (select-window start)
      (delete-other-windows)
      (kill-buffer target))))

(ert-deftest list-mode-goto-key-path-expands-the-rows-above ()
  "A path reaches a child row and leaves its parent expanded."
  (let* ((child (list-mode-test-row "a1" "one"))
         (row (list-mode-test-row "a" "alpha" :kids (list child))))
    (list-mode-test--with-table (list row (list-mode-test-row "b" "beta"))
      (should (list-mode-goto-key-path '("a" "a1")))
      (should (equal "a1" (list-mode-key-at-point)))
      (should (list-row-expanded row))
      (should (equal '("a" "a1" "b") (list-mode-test--visible-keys))))))

(ert-deftest list-mode-goto-key-path-of-one-key-moves-point ()
  "A path of one key expands nothing and answers its top-level row."
  (let* ((child (list-mode-test-row "a1" "one"))
         (row (list-mode-test-row "a" "alpha" :kids (list child))))
    (list-mode-test--with-table (list row (list-mode-test-row "b" "beta"))
      (should (list-mode-goto-key-path '("b")))
      (should (equal "b" (list-mode-key-at-point)))
      (should-not (list-row-expanded row)))))

(ert-deftest list-mode-goto-key-path-waits-for-a-loading-row ()
  "A row below a running fetch answers nil until its answer arrives."
  (let ((row (list-mode-test-row "s" "slow" :slow t)))
    (list-mode-test--with-table (list row)
      (should-not (list-mode-goto-key-path '("s" "s1")))
      (should (list-row-expanded row))
      (should (equal '("s" (:pending "s"))
                     (list-mode-test--visible-keys)))
      (list-mode-set-children row (list (list-mode-test-row "s1" "one")))
      (should (list-mode-goto-key-path '("s" "s1")))
      (should (equal "s1" (list-mode-key-at-point))))))

(ert-deftest list-mode-goto-key-path-keeps-the-line-across-a-reprint ()
  "A reprint keeps point on the row that the path names."
  (let* ((child (list-mode-test-row "a1" "one"))
         (row (list-mode-test-row "a" "alpha" :kids (list child))))
    (list-mode-test--with-table (list row)
      (list-mode-goto-key-path '("a" "a1"))
      (list-mode-reprint)
      (should (equal "a1" (list-mode-key-at-point))))))

(ert-deftest list-mode-reprint-keeps-an-unselected-window ()
  "A reprint keeps the point and start of a window it does not select."
  (let* ((rows (cl-loop for index from 1 to 60
                        collect (list-mode-test-row
                                 (format "r%02d" index)
                                 (format "row-%02d" index))))
         (table (generate-new-buffer " *list-mode-unselected*"))
         (start (selected-window))
         (window nil))
    (unwind-protect
        (progn
          (with-current-buffer table
            (list-mode-test-mode)
            (list-mode-set-rows rows))
          (setq window (split-window start))
          (set-window-buffer window table)
          (with-current-buffer table
            (list-mode-test--goto-row "r10")
            (set-window-start window (point))
            (list-mode-test--goto-row "r20")
            (forward-char 3)
            (set-window-point window (point)))
          (select-window start)
          (with-current-buffer table
            (list-mode-reprint)
            (should (equal '("r20")
                           (get-text-property (window-point window)
                                              'list-mode-key-path)))
            (should (equal 3
                           (save-excursion
                             (goto-char (window-point window))
                             (current-column))))
            (should (equal '("r10")
                           (get-text-property (window-start window)
                                              'list-mode-key-path)))))
      (when (window-live-p window)
        (delete-window window))
      (select-window start)
      (kill-buffer table))))

(ert-deftest list-mode-reprint-keeps-the-selected-window-start ()
  "A reprint keeps the start of the selected window that shows the table."
  (let* ((rows (cl-loop for index from 1 to 60
                        collect (list-mode-test-row
                                 (format "r%02d" index)
                                 (format "row-%02d" index))))
         (table (generate-new-buffer " *list-mode-selected*"))
         (window (selected-window))
         (previous (window-buffer window)))
    (unwind-protect
        (progn
          (with-current-buffer table
            (list-mode-test-mode)
            (list-mode-set-rows rows))
          (set-window-buffer window table)
          (with-current-buffer table
            (list-mode-test--goto-row "r10")
            (set-window-start window (point))
            (list-mode-test--goto-row "r20")
            (list-mode-reprint)
            (should (equal '("r20") (list-mode-key-path-at-point)))
            (should (equal '("r10")
                           (get-text-property (window-start window)
                                              'list-mode-key-path)))))
      (set-window-buffer window previous)
      (kill-buffer table))))

;;; Region

(ert-deftest list-mode-region-rows-reads-every-covered-row ()
  "A region answers the rows of its first line through its last."
  (let ((a (list-mode-test-row "a" "alpha"))
        (b (list-mode-test-row "b" "beta"))
        (c (list-mode-test-row "c" "gamma")))
    (list-mode-test--with-table (list a b c)
      (list-mode-test--mark-rows "a" "b")
      (should (list-mode-region-p))
      (should (equal (list a b) (list-mode-region-rows))))))

(ert-deftest list-mode-region-rows-ends-at-the-line-end ()
  "A region that ends inside a line reaches the row of that line alone."
  (let ((a (list-mode-test-row "a" "alpha"))
        (b (list-mode-test-row "b" "beta")))
    (list-mode-test--with-table (list a b)
      (setq-local transient-mark-mode t)
      (list-mode-test--goto-row "a")
      (push-mark (point) t t)
      (list-mode-test--goto-row "b")
      (goto-char (line-end-position))
      (should (equal (list a b) (list-mode-region-rows))))))

(ert-deftest list-mode-region-rows-needs-an-active-region ()
  "A table without a region answers no row and no predicate."
  (list-mode-test--with-table (list (list-mode-test-row "a" "alpha"))
    (goto-char (point-min))
    (should-not (use-region-p))
    (should-not (list-mode-region-p))
    (should-not (list-mode-region-rows))))

(ert-deftest list-mode-region-rows-keeps-the-display-order ()
  "A region that runs upward answers its rows from the top down."
  (let ((a (list-mode-test-row "a" "alpha"))
        (b (list-mode-test-row "b" "beta"))
        (c (list-mode-test-row "c" "gamma")))
    (list-mode-test--with-table (list a b c)
      (setq-local transient-mark-mode t)
      (list-mode-test--goto-row "c")
      (beginning-of-line)
      (push-mark (point) t t)
      (list-mode-test--goto-row "a")
      (beginning-of-line)
      (should (equal (list a b c) (list-mode-region-rows))))))

(ert-deftest list-mode-region-rows-reaches-a-child-row ()
  "A region over a parent and its child answers both rows."
  (let* ((child (list-mode-test-row "a1" "one"))
         (row (list-mode-test-row "a" "alpha" :kids (list child))))
    (list-mode-test--with-table (list row)
      (list-mode-test--goto-row "a")
      (list-mode-toggle-row)
      (list-mode-test--mark-rows "a" "a1")
      (should (equal (list row child) (list-mode-region-rows))))))

(ert-deftest list-mode-region-rows-names-the-parent-of-a-placeholder ()
  "A region over a parent and its placeholder answers the parent once."
  (let ((row (list-mode-test-row "s" "slow" :slow t)))
    (list-mode-test--with-table (list row)
      (list-mode-test--goto-row "s")
      (list-mode-toggle-row)
      (should (equal 2 (length (list-mode-visible-rows))))
      (setq-local transient-mark-mode t)
      (goto-char (point-min))
      (push-mark (point) t t)
      (forward-line 1)
      (should (equal (list row) (list-mode-region-rows))))))

;;; Columns

(ert-deftest list-mode-init-installs-the-declared-columns ()
  "The initialization copies the columns and builds the header."
  (list-mode-test--with-table nil
    (should (equal 3 (length list-mode-columns)))
    (should (equal 3 (length tabulated-list-format)))
    (should (equal "Name" (car (aref tabulated-list-format 0))))
    (should (equal "Name" (car (aref list-mode-columns 0))))))

(defun list-mode-test--fitted-widths (fitted)
  "Return the widths of the columns of FITTED."
  (mapcar (lambda (column) (nth 1 column)) (append fitted nil)))

(ert-deftest list-mode-fit-gives-the-remainder-to-a-flexible-column ()
  "A column declared with width 0 takes the space that is left."
  (let* ((format [("Name" 10 t) ("Note" 0 nil)])
         (entries (list (list "a" ["alpha" "note"])))
         (fitted (list-mode--fit-columns format entries 40 nil nil)))
    (should (equal '(10 29) (list-mode-test--fitted-widths fitted)))))

(ert-deftest list-mode-min-width-keeps-a-column-open ()
  "A narrow window shrinks a column to its declared minimum, not its header."
  (let* ((format [("Name" 20 t :min-width 12) ("Note" 0 nil)])
         (entries (list (list "a"
                              ["alpha"
                               "a long note that fills the flexible column"])))
         (fitted (list-mode--fit-columns format entries 30 nil nil)))
    (should (equal 12 (nth 1 (aref fitted 0))))))

(ert-deftest list-mode-min-width-yields-to-the-budget ()
  "The fit keeps every minimum, even when they leave no room."
  (let* ((format [("Name" 20 t :min-width 20) ("Note" 0 nil :min-width 30)])
         (entries (list (list "a" ["alpha" "note"])))
         (fitted (list-mode--fit-columns format entries 20 nil nil))
         (widths (list-mode-test--fitted-widths fitted)))
    (should (equal '(20 30) widths))))

(ert-deftest list-mode-fit-gives-the-remainder-to-the-last-column ()
  "The last column takes the space that is left when no column asks for it."
  (let* ((format [("Name" 10 t) ("Note" 10 t)])
         (entries (list (list "a" ["alpha" "note"])))
         (fitted (list-mode--fit-columns format entries 40 nil nil)))
    (should (equal '(10 29) (list-mode-test--fitted-widths fitted)))))

(ert-deftest list-mode-fit-shrinks-the-widest-columns-together ()
  "Cap the other columns of a table that is wider than the window.
The flexible column keeps its widest cell whole, because its cells
are never truncated."
  (let* ((format [("A" 10 t) ("B" 10 t) ("C" 0 nil)])
         (entries (list (list "a" ["aaaa" "bbbb" "cccc"])))
         (fitted (list-mode--fit-columns format entries 12 nil nil))
         (widths (list-mode-test--fitted-widths fitted)))
    (should (equal '(3 3 4) widths))
    (should (<= (+ (list-mode--column-pads fitted)
                   (apply #'+ widths))
                12))))

(ert-deftest list-mode-fit-measures-the-flexible-column ()
  "The flexible column keeps room for its widest cell.
`tabulated-list-print-col' never truncates the last column, so a fit
that ignored its cells printed past the edge of the window."
  (let* ((format [("Name" 40 t) ("Size" 30 t) ("Note" 0 nil)])
         (entries (list (list "a" (vector "alpha" "1" (make-string 20 ?n)))))
         (fitted (list-mode--fit-columns format entries 80 nil nil))
         (widths (list-mode-test--fitted-widths fitted)))
    (should (equal 20 (nth 2 widths)))
    (should (<= (+ (list-mode--column-pads fitted)
                   (apply #'+ widths))
                80))))

(ert-deftest list-mode-fit-measures-a-flexible-middle-column ()
  "A flexible column outside the last place keeps its widest cell too."
  (let* ((format [("Name" 8 t) ("Note" 0 nil) ("Size" 6 t)])
         (entries (list (list "a" (vector "alpha" (make-string 30 ?n) "1"))))
         (fitted (list-mode--fit-columns format entries 60 nil nil))
         (widths (list-mode-test--fitted-widths fitted)))
    (should (>= (nth 1 widths) 30))
    (should (<= (+ (list-mode--column-pads fitted)
                   (apply #'+ widths))
                60))))

(ert-deftest list-mode-fit-keeps-a-column-above-its-header ()
  "A narrow window never cuts a header label."
  (let* ((format [("Name" 10 t) ("Note" 0 nil)])
         (entries (list (list "a" ["alpha" "note"])))
         (fitted (list-mode--fit-columns format entries 12 nil nil)))
    (should (>= (nth 1 (aref fitted 0)) 4))
    (should (>= (nth 1 (aref fitted 1)) 4))))

(ert-deftest list-mode-fit-counts-the-sort-indicator ()
  "The sorted column keeps room for the arrow of the header."
  (let* ((format [("Name" 10 t) ("Note" 0 nil)])
         (entries (list (list "a" ["alpha" "note"])))
         (fitted (list-mode--fit-columns format entries 6 '("Name") nil)))
    (should (>= (nth 1 (aref fitted 0)) 6))))

(ert-deftest list-mode-fit-counts-the-column-padding ()
  "The widths plus the pads never pass the window budget."
  (let* ((format [("A" 4 t) ("B" 4 t) ("C" 0 nil)])
         (entries (list (list "a" ["alpha" "beta" "gamma"])))
         (fitted (list-mode--fit-columns format entries 20 nil nil))
         (widths (list-mode-test--fitted-widths fitted)))
    (should (<= (+ (list-mode--column-pads fitted)
                   (apply #'+ widths))
                20))
    (should (equal 2 (list-mode--column-pads fitted)))))

(ert-deftest list-mode-fit-honours-a-width-delta ()
  "A manual width delta shifts its column and the rest follow."
  (let* ((format [("Name" 10 t) ("Note" 0 nil)])
         (entries (list (list "a" ["alpha" "note"])))
         (fitted (list-mode--fit-columns format entries 40 nil
                                         '(("Name" . 5)))))
    (should (equal '(15 24) (list-mode-test--fitted-widths fitted)))))

;;; Line properties

(ert-deftest list-mode-row-at-point-covers-the-line-end ()
  "Point at the end of a line still names the row and its last cell."
  (let ((row (list-mode-test-row "a" "alpha" :note "note")))
    (list-mode-test--with-table (list row)
      (goto-char (line-end-position))
      (should (eq row (list-mode-row-at-point)))
      (should (equal "a" (list-mode-key-at-point)))
      (should (equal "Note" (list-mode--column-name-at-point))))))

(ert-deftest list-mode-refresh-keeps-point-at-a-shortened-line-end ()
  "A refresh that shortens the row leaves point on the row."
  (list-mode-test--with-table (list (list-mode-test-row "a" "a very long name"))
    (goto-char (line-end-position))
    (list-mode-set-rows (list (list-mode-test-row "a" "a")))
    (should (equal "a" (list-mode-key-at-point)))))

;;; Rebuilds

(ert-deftest list-mode-set-rows-keeps-nested-open-rows-open ()
  "A rebuild keeps the expansion of a child row."
  (let* ((grandchild (list-mode-test-row "a1x" "deep"))
         (child (list-mode-test-row "a1" "mid" :kids (list grandchild)))
         (row (list-mode-test-row "a" "top" :kids (list child))))
    (list-mode-test--with-table (list row)
      (list-mode-test--goto-row "a")
      (list-mode-toggle-row)
      (list-mode-test--goto-row "a1")
      (list-mode-toggle-row)
      (should (equal '("a" "a1" "a1x") (list-mode-test--visible-keys)))
      (let ((fresh (list-mode-test-row
                    "a" "top again"
                    :kids (list (list-mode-test-row
                                 "a1" "mid again"
                                 :kids (list (list-mode-test-row
                                              "a1x" "deep again")))))))
        (list-mode-set-rows (list fresh))
        (should (equal '("a" "a1" "a1x")
                       (list-mode-test--visible-keys)))))))

(ert-deftest list-mode-repeated-key-keeps-each-line-own-row ()
  "A repeated key still puts its own row on its own line."
  (let ((first (list-mode-test-row "dup" "first"))
        (second (list-mode-test-row "dup" "second"))
        (warned nil))
    (cl-letf (((symbol-function 'display-warning)
               (lambda (&rest _arguments) (setq warned t))))
      (list-mode-test--with-table (list first second)
        (should warned)
        (goto-char (point-min))
        (should (eq first (list-mode-row-at-point)))
        (forward-line 1)
        (should (eq second (list-mode-row-at-point)))))))

(ert-deftest list-mode-set-children-keeps-a-collapse ()
  "An answer that arrives after a collapse leaves the row closed."
  (let ((row (list-mode-test-row "s" "slow" :slow t)))
    (list-mode-test--with-table (list row)
      (list-mode-test--goto-row "s")
      (list-mode-toggle-row)
      (list-mode-test--goto-row "s")
      (list-mode-collapse-row)
      (list-mode-set-children row (list (list-mode-test-row "s1" "one")))
      (should-not (list-row-expanded row))
      (should (equal '("s") (list-mode-test--visible-keys)))
      (list-mode-test--goto-row "s")
      (list-mode-toggle-row)
      (should (equal '("s" "s1") (list-mode-test--visible-keys))))))

;;; Parameters

(ert-deftest list-mode-set-rows-names-a-non-row ()
  "The setter refuses an object that answers no row method, by type."
  (list-mode-test--with-table nil
    (let ((error (should-error (list-mode-set-rows (list "x")))))
      (should (equal 'error (car error)))
      (should (string-match-p "string" (cadr error)))
      (should (string-match-p "list-row-key" (cadr error))))))

;;; Foreign rows

(cl-defstruct list-mode-test-probe
  "Row of the fixture table that does not include `list-row'.
KEY is the identity of the row, LABEL its first cell and KIDS the
child rows.  EXPANDED and EXPANDABLE hold the table state that the
state generics read and write, and the type answers them through
its own slots because it is no `list-row' at all."
  key label kids expanded expandable)

(cl-defmethod list-row-cells ((row list-mode-test-probe) _columns)
  "Return the cells of the probe ROW."
  (vector (or (list-mode-test-probe-label row) "")))

(cl-defmethod list-row-key ((row list-mode-test-probe))
  "Return the key of the probe ROW."
  (list-mode-test-probe-key row))

(cl-defmethod list-row-expanded ((row list-mode-test-probe))
  "Return whether the table shows the child rows of the probe ROW."
  (list-mode-test-probe-expanded row))

(cl-defmethod (setf list-row-expanded) (value (row list-mode-test-probe))
  "Set to VALUE whether the table shows the child rows of the probe ROW."
  (setf (list-mode-test-probe-expanded row) value))

(cl-defmethod list-row-expandable ((row list-mode-test-probe))
  "Return whether the probe ROW can show child rows."
  (list-mode-test-probe-expandable row))

(cl-defmethod (setf list-row-expandable) (value (row list-mode-test-probe))
  "Set to VALUE whether the probe ROW can show child rows."
  (setf (list-mode-test-probe-expandable row) value))

(cl-defmethod list-row-child-rows ((row list-mode-test-probe))
  "Return the cached child rows of the probe ROW."
  (list-mode-test-probe-kids row))

(cl-defmethod (setf list-row-child-rows) (value (row list-mode-test-probe))
  "Set the cached child rows of the probe ROW to VALUE."
  (setf (list-mode-test-probe-kids row) value))

(cl-defstruct list-mode-test-bare-row
  "Row of the fixture table that answers only its key and its cells.
Such a row is what a mode gets when it forgets the state generics."
  key label)

(cl-defmethod list-row-key ((row list-mode-test-bare-row))
  "Return the key of the bare ROW."
  (list-mode-test-bare-row-key row))

(cl-defmethod list-row-cells ((row list-mode-test-bare-row) _columns)
  "Return the cells of the bare ROW."
  (vector (or (list-mode-test-bare-row-label row) "")))

(defun list-mode-test-probe-row (key label &rest kids)
  "Return a probe row of KEY and LABEL over KIDS."
  (make-list-mode-test-probe :key key :label label :kids kids
                             :expandable (and kids t)))

(ert-deftest list-mode-foreign-row-prints ()
  "A row type that does not include `list-row' prints in a table."
  (list-mode-test--with-table (list (list-mode-test-probe-row "p" "probe"))
    (should (equal '("p") (list-mode-test--visible-keys)))
    (should (string-match-p "probe" (list-mode-test--line)))
    (should (eq 'list-mode-test-probe (type-of (list-mode-row-at-point))))
    (should (equal '("p") (list-mode-key-path-at-point)))
    (should-not (list-row-cell-faces (list-mode-row-at-point)))))

(ert-deftest list-mode-foreign-row-answers-no-cell-definition ()
  "An object without a cells method names its type."
  (let ((error (should-error (list-row-cells (vector 1) []))))
    (should (equal 'error (car error)))
    (should (string-match-p "vector" (cadr error)))))

(ert-deftest list-mode-set-rows-takes-a-vector ()
  "`list-mode-set-rows' takes any sequence of rows, not only a list."
  (list-mode-test--with-table (vector (list-mode-test-probe-row "a" "alpha")
                                      (list-mode-test-probe-row "b" "beta"))
    (should (equal '("a" "b") (list-mode-test--visible-keys)))
    (should (equal 2 (count-lines (point-min) (point-max))))))

(ert-deftest list-mode-set-rows-rejects-a-non-sequence ()
  "The setter still refuses a value that no rows can live in."
  (list-mode-test--with-table nil
    (should-error (list-mode-set-rows 42) :type 'user-error)
    (should-error (list-mode-set-rows "abc") :type 'user-error)))

;;; Foreign sequences

(cl-defstruct (list-mode-test-sequence
               (:constructor list-mode-test-sequence-create))
  "Sequence of rows of a mode's own.
ROWS holds the row objects, and the type answers the seq generics
that a table needs, so the setter converts it without help."
  rows)

(cl-defmethod seqp ((sequence list-mode-test-sequence))
  "Return non-nil, because SEQUENCE answers the other seq generics."
  t)

(cl-defmethod seq-elt ((sequence list-mode-test-sequence) n)
  "Return the row of SEQUENCE at N."
  (nth n (list-mode-test-sequence-rows sequence)))

(cl-defmethod seq-length ((sequence list-mode-test-sequence))
  "Return the number of rows of SEQUENCE."
  (length (list-mode-test-sequence-rows sequence)))

(cl-defmethod seq-do (function (sequence list-mode-test-sequence))
  "Apply FUNCTION to each row of SEQUENCE and return SEQUENCE."
  (mapc function (list-mode-test-sequence-rows sequence))
  sequence)

(ert-deftest list-mode-set-rows-takes-a-foreign-sequence ()
  "A sequence type of a mode's own prints as a table."
  (let ((sequence (list-mode-test-sequence-create
                   :rows (list (list-mode-test-probe-row "a" "alpha")
                               (list-mode-test-probe-row "b" "beta")))))
    (list-mode-test--with-table sequence
      (should (equal '("a" "b") (list-mode-test--visible-keys)))
      (should (equal 2 (count-lines (point-min) (point-max))))
      (should (equal '("a" "b") (mapcar #'list-row-key list-mode-rows))))))

(ert-deftest list-mode-set-rows-keeps-an-equal-sequence ()
  "An equal sequence reprints nothing, so point and the rows survive."
  (let ((row (list-mode-test-probe-row "a" "alpha")))
    (list-mode-test--with-table
        (list-mode-test-sequence-create :rows (list row))
      (goto-char (point-min))
      (let ((same (list-mode-test-sequence-create
                   :rows (list (list-mode-test-probe-row "a" "alpha")))))
        (should (equal (list-mode-test-sequence-rows same) list-mode-rows))
        (list-mode-set-rows same)
        (should (eq row (list-mode-row-at-point)))))))

(ert-deftest list-mode-incomplete-row-keeps-the-printed-table ()
  "A row that answers no state method fails by type, and the table stays."
  (list-mode-test--with-table (list (list-mode-test-probe-row "a" "alpha"))
    (let ((error (should-error
                  (list-mode-set-rows
                   (list (make-list-mode-test-bare-row
                          :key "b" :label "beta"))))))
      (should (string-match-p "list-mode-test-bare-row" (cadr error)))
      (should (string-match-p "list-row-expanded" (cadr error))))
    (should (equal '("a") (mapcar #'list-row-key list-mode-rows)))
    (should (equal '("a") (list-mode-test--visible-keys)))
    (list-mode-reprint)
    (should (equal '("a") (list-mode-test--visible-keys)))))

(ert-deftest list-mode-foreign-row-settles-a-fetch ()
  "A child fetch settles through the state generics of a foreign row."
  (let ((row (list-mode-test-probe-row "s" "slow")))
    (setf (list-row-expandable row) t)
    (setf (list-row-child-rows row) :pending)
    (list-mode-test--with-table (list row)
      (list-mode-toggle-row)
      (should (equal 2 (count-lines (point-min) (point-max))))
      (list-mode-set-children row
                              (list (list-mode-test-probe-row "s1" "one")))
      (should (equal '("s" "s1") (list-mode-test--visible-keys)))
      (should (list-row-expanded row))
      (list-mode-forget-children row)
      (should-not (list-row-child-rows row))
      (list-mode-reprint)
      (should (equal '("s") (list-mode-test--visible-keys))))))

(ert-deftest list-mode-foreign-row-sorts ()
  "The text sorter reads the cells of a foreign row."
  (list-mode-test--with-table (list (list-mode-test-probe-row "b" "beta")
                                    (list-mode-test-probe-row "a" "alpha"))
    (list-mode-set-sort "Name")
    (should (equal '("a" "b") (list-mode-test--visible-keys)))))

(ert-deftest list-mode-foreign-row-keeps-point-and-expansion ()
  "A refresh of fresh foreign rows keeps point and the open level."
  (list-mode-test--with-table
      (list (list-mode-test-probe-row
             "a" "alpha" (list-mode-test-probe-row "a1" "child")))
    (list-mode-test--goto-row "a")
    (list-mode-toggle-row)
    (should (equal '("a" "a1") (list-mode-test--visible-keys)))
    (list-mode-test--goto-row "a1")
    (let ((fresh (list-mode-test-probe-row
                  "a" "alpha" (list-mode-test-probe-row "a1" "child"))))
      (list-mode-set-rows (list fresh))
      (should (list-row-expanded fresh))
      (should (equal '("a" "a1") (list-mode-test--visible-keys)))
      (should (equal "a1" (list-mode-key-at-point))))))

(ert-deftest list-mode-foreign-row-collapses ()
  "The expansion commands reach the state generics of a foreign row."
  (let ((row (list-mode-test-probe-row
              "a" "alpha" (list-mode-test-probe-row "a1" "child"))))
    (list-mode-test--with-table (list row)
      (list-mode-toggle-row)
      (should (list-row-expanded row))
      (list-mode-toggle-row)
      (should-not (list-row-expanded row))
      (should (equal '("a") (list-mode-test--visible-keys))))))

;;; Columns

(ert-deftest list-mode-fit-without-columns-answers-nothing ()
  "A table without a column fits without a crash."
  (should (equal [] (list-mode--fit-columns [] nil 40 nil nil))))

(ert-deftest list-mode-init-needs-a-column ()
  "The initialization refuses an empty column vector."
  (with-temp-buffer
    (list-mode)
    (setq-local list-mode-columns [])
    (should-error (list-mode-init) :type 'user-error)))

(ert-deftest list-mode-render-names-the-missing-columns ()
  "A table without a column and without init names the problem."
  (with-temp-buffer
    (list-mode)
    (should-error (list-mode-set-rows (list (list-mode-test-row "a" "a")))
                  :type 'user-error)))

(ert-deftest list-mode-widen-column-keeps-the-flexible-column-free ()
  "A manual widening leaves the flexible column flexible."
  (list-mode-test--with-table (list (list-mode-test-row "a" "alpha"))
    (let* ((before (list-mode-test--fitted-widths tabulated-list-format))
           (name (nth 0 before))
           (note (nth 2 before)))
      (list-mode-test--goto-row "a")
      (list-mode-widen-column 5)
      (let ((after (list-mode-test--fitted-widths tabulated-list-format)))
        (should (equal (+ name 5) (nth 0 after)))
        (should (equal (- note 5) (nth 2 after)))
        (list-mode-reprint)
        (should (equal after
                       (list-mode-test--fitted-widths
                        tabulated-list-format)))))))

;;; More commands

(ert-deftest list-mode-sort-by-numeric-prefix ()
  "A numeric prefix names the column from 0."
  (list-mode-test--with-table (list (list-mode-test-row "a" "b" :size 2)
                                    (list-mode-test-row "b" "a" :size 1))
    (list-mode-sort 1)
    (should (equal '("Size" . nil) (list-mode-sort-key)))
    (should (equal '("b" "a") (list-mode-test--visible-keys)))))

(ert-deftest list-mode-toggle-on-the-placeholder-reaches-its-parent ()
  "A command on the placeholder line acts on the row that owns it."
  (let ((row (list-mode-test-row "s" "slow" :slow t)))
    (list-mode-test--with-table (list row)
      (list-mode-test--goto-row "s")
      (list-mode-toggle-row)
      (forward-line 1)
      (list-mode-toggle-row)
      (should-not (list-row-expanded row))
      (should (equal '("s") (list-mode-test--visible-keys))))))

(ert-deftest list-mode-mouse-commands-reach-the-row ()
  "The mouse toggle and visit run on the line under the event."
  (let ((list-mode-test-visited nil)
        (row (list-mode-test-row
              "a" "alpha"
              :kids (list (list-mode-test-row "a1" "one")))))
    (list-mode-test--with-table (list row)
      (set-window-buffer (selected-window) (current-buffer))
      (list-mode-mouse-toggle
       (list 'mouse-1 (list (selected-window) (point-min))))
      (should (list-row-expanded row))
      (list-mode-mouse-visit
       (list 'mouse-1 (list (selected-window) (point-min))))
      (should (equal '("a") list-mode-test-visited)))))

(ert-deftest list-mode-context-menu-orders-its-entries ()
  "The menu reads Toggle, Visit, Visit in Another Window, Details, Refresh."
  (let ((leaf (list-mode-test-row "a" "alpha")))
    (list-mode-test--with-table (list leaf)
      (set-window-buffer (selected-window) (current-buffer))
      (let* ((event (list 'mouse-1 (list (selected-window) (point-min))))
             (menu (list-mode-context-menu (make-sparse-keymap) event)))
        (should (equal '(list-mode-toggle list-mode-visit
                                          list-mode-visit-other-window
                                          list-mode-show-detail
                                          list-mode-refresh)
                       (mapcar #'car (cdr menu))))
        (should-not (nth 4 (cdr (assq 'list-mode-toggle (cdr menu)))))
        (should-not (nth 4 (cdr (assq 'list-mode-show-detail
                                      (cdr menu)))))))))

(ert-deftest list-mode-resize-refits-only-on-a-width-change ()
  "The resize hook reprints a table whose column budget changed."
  (let ((row (list-mode-test-row "a" "alpha")))
    (list-mode-test--with-table (list row)
      (set-window-buffer (selected-window) (current-buffer))
      (setf (list-mode-test-row-name row) "beta")
      (setq-local list-mode--fit-width (list-mode--available-width))
      (list-mode--window-size-changed (selected-frame))
      (should (string-match-p "alpha" (buffer-string)))
      (setq-local list-mode--fit-width 1)
      (list-mode--window-size-changed (selected-frame))
      (should (string-match-p "beta" (buffer-string))))))

;;; Point keeping

(ert-deftest list-mode-set-children-keeps-point-on-the-parent ()
  "A delivered answer keeps point on the row that owned the fetch."
  (let ((row (list-mode-test-row "a" "slow" :slow t)))
    (list-mode-test--with-table (list row (list-mode-test-row "z" "z"))
      (list-mode-test--goto-row "a")
      (list-mode-toggle-row)
      (forward-line 1)
      (should (equal '(:pending "a") (list-mode-key-at-point)))
      (list-mode-set-children row (list (list-mode-test-row "a1" "one")))
      (should (equal "a" (list-mode-key-at-point))))))

(ert-deftest list-mode-collapse-all-keeps-point-in-the-tree ()
  "A collapse keeps point on the nearest printed row."
  (let* ((child (list-mode-test-row "a1" "one"))
         (row (list-mode-test-row "a" "a" :kids (list child))))
    (list-mode-test--with-table (list row)
      (list-mode-test--goto-row "a")
      (list-mode-toggle-row)
      (list-mode-test--goto-row "a1")
      (list-mode-collapse-all)
      (should (equal "a" (list-mode-key-at-point))))))

(ert-deftest list-mode-set-children-works-from-another-buffer ()
  "A callback prints the table from any buffer."
  (let ((row (list-mode-test-row "s" "slow" :slow t)))
    (with-temp-buffer
      (list-mode-test-mode)
      (list-mode-set-rows (list row))
      (list-mode-test--goto-row "s")
      (list-mode-toggle-row)
      (let ((table (current-buffer)))
        (with-temp-buffer
          (list-mode-set-children row (list (list-mode-test-row "s1" "one")))
          (with-current-buffer table
            (should (equal '("s" "s1")
                           (list-mode-test--visible-keys)))))))))

(ert-deftest list-mode-mouse-sort-sorts-the-clicked-buffer ()
  "A click sorts the buffer of its window, not the current buffer."
  (let ((table (generate-new-buffer " *list-mode-table*")))
    (unwind-protect
        (progn
          (with-current-buffer table
            (list-mode-test-mode)
            (list-mode-set-rows (list (list-mode-test-row "a" "b")
                                      (list-mode-test-row "b" "a"))))
          (set-window-buffer (selected-window) table)
          (with-temp-buffer
            (list-mode-test-mode)
            (list-mode-mouse-sort
             (list 'mouse-1 (list (selected-window) 2)))
            (should-not list-mode--sort-key))
          (should (equal '("Name" . nil)
                         (buffer-local-value 'list-mode--sort-key table))))
      (kill-buffer table))))

;;; Resize

(ert-deftest list-mode-resize-hook-tolerates-an-uninitialized-table ()
  "The resize hook keeps quiet before the columns exist."
  (with-temp-buffer
    (list-mode)
    (set-window-buffer (selected-window) (current-buffer))
    (should-not (list-mode--window-size-changed (selected-frame)))))

(ert-deftest list-mode-available-width-uses-the-remapped-face ()
  "The column budget measures the window with the remapped default face."
  (list-mode-test--with-shown-table (list (list-mode-test-row "a" "alpha"))
    (let (seen)
      (cl-letf (((symbol-function 'window-body-width)
                 (lambda (_window &optional pixelwise)
                   (setq seen pixelwise)
                   80)))
        (should (equal 80 (list-mode--available-width)))
        (should (eq 'remap seen))))))

(ert-deftest list-mode-text-scale-hook-is-buffer-local ()
  "A list table watches text scaling in its own buffer only."
  (list-mode-test--with-table (list (list-mode-test-row "a" "alpha"))
    (should (memq #'list-mode--text-scale-changed
                  (buffer-local-value 'text-scale-mode-hook
                                      (current-buffer))))
    (with-temp-buffer
      (should-not (memq #'list-mode--text-scale-changed
                        text-scale-mode-hook)))))

(ert-deftest list-mode-text-scale-refits-only-on-a-width-change ()
  "The scale hook reprints a table whose column budget changed."
  (let ((row (list-mode-test-row "a" "alpha")))
    (list-mode-test--with-shown-table (list row)
      (setf (list-mode-test-row-name row) "beta")
      (setq-local list-mode--fit-width (list-mode--available-width))
      (list-mode--text-scale-changed)
      (should (string-match-p "alpha" (buffer-string)))
      (setq-local list-mode--fit-width 1)
      (list-mode--text-scale-changed)
      (should (string-match-p "beta" (buffer-string))))))

(ert-deftest list-mode-text-scale-refits-through-the-mode-hook ()
  "Scaling and resetting the font refit the table."
  (let ((row (list-mode-test-row "a" "alpha")))
    (list-mode-test--with-shown-table (list row)
      (setq-local list-mode--fit-width (list-mode--available-width))
      (cl-letf (((symbol-function 'window-body-width)
                 (lambda (_window &optional _pixelwise)
                   (- 80 (* 10 text-scale-mode-amount)))))
        (text-scale-increase 1)
        (should (equal 70 list-mode--fit-width))
        (text-scale-increase 0)
        (should (equal 80 list-mode--fit-width))))))

(ert-deftest list-mode-text-scale-skips-a-hidden-table ()
  "A table that no window shows does not refit."
  (let ((row (list-mode-test-row "a" "alpha")))
    (list-mode-test--with-table (list row)
      (setf (list-mode-test-row-name row) "beta")
      (setq-local list-mode--fit-width 1)
      (list-mode--text-scale-changed)
      (should (string-match-p "alpha" (buffer-string))))))

(ert-deftest list-mode-text-scale-hook-tolerates-an-uninitialized-table ()
  "The scale hook keeps quiet before the columns exist."
  (with-temp-buffer
    (list-mode)
    (set-window-buffer (selected-window) (current-buffer))
    (should-not (list-mode--text-scale-changed))))

;;; Sizing

(ert-deftest list-mode-fit-honours-a-delta-on-the-flexible-column ()
  "A delta on the flexible column takes its room from the others."
  (let* ((format [("Name" 10 t) ("Note" 0 nil)])
         (entries (list (list "a" ["alpha" "note"])))
         (fitted (list-mode--fit-columns format entries 40 nil
                                         '(("Note" . 5)))))
    (should (equal '(5 34) (list-mode-test--fitted-widths fitted)))))

(ert-deftest list-mode-floor-reserves-the-indicator-only-when-printed ()
  "A short sorted label takes no indicator unless it is last."
  (should (equal 1 (list-mode--column-floor '("A" 5 t) "A" nil)))
  (should (equal 3 (list-mode--column-floor '("A" 5 t) "A" t)))
  (should (equal 6 (list-mode--column-floor '("Name" 5 t) "Name" nil))))

(ert-deftest list-mode-display-cells-keep-the-depth ()
  "One row object printed at two depths takes the indentation of each."
  (let ((row (list-mode-test-row "a" "alpha")))
    (list-mode-test--with-table (list row)
      (should (equal "alpha" (aref (list-mode--display-cells row 0) 0)))
      (should (equal "  alpha" (aref (list-mode--display-cells row 1) 0)))
      (should (equal "alpha" (aref (list-mode--display-cells row 0) 0))))))

(ert-deftest list-mode-changed-columns-keep-the-printed-format ()
  "A changed column vector without init keeps the printed format."
  (list-mode-test--with-table (list (list-mode-test-row "a" "alpha"))
    (setq-local list-mode-columns [("Only" 5 t)])
    (list-mode-reprint)
    (should (equal 3 (length tabulated-list-format)))
    (should (string-match-p "alpha" (buffer-string)))))

;;; More commands

(ert-deftest list-mode-sort-rejects-a-bare-prefix ()
  "A bare prefix names a column number that the table lacks."
  (list-mode-test--with-table (list (list-mode-test-row "a" "alpha"))
    (should-error (list-mode-sort '(4)) :type 'user-error)))

(ert-deftest list-mode-column-at-eol-of-an-empty-cell ()
  "A row whose last cell is empty still names the last column at the end."
  (let ((row (list-mode-test-row "a" "alpha")))
    (list-mode-test--with-table (list row)
      (goto-char (line-end-position))
      (should (equal "Note" (list-mode--column-name-at-point))))))

;;; Point keeping and expansion memory

(ert-deftest list-mode-set-rows-keeps-point-when-a-row-moves ()
  "A row that keeps its key under another parent keeps point."
  (let* ((child (list-mode-test-row "x" "x"))
         (row (list-mode-test-row "a" "a" :kids (list child))))
    (list-mode-test--with-table (list row)
      (list-mode-test--goto-row "a")
      (list-mode-toggle-row)
      (list-mode-test--goto-row "x")
      (list-mode-set-rows (list (list-mode-test-row "a" "a")
                                (list-mode-test-row "x" "x")))
      (should (equal "x" (list-mode-key-at-point))))))

(ert-deftest list-mode-set-rows-keeps-hidden-expansion ()
  "A rebuild keeps the state of a row that a collapse hides."
  (let* ((grandchild (list-mode-test-row "a1x" "deep"))
         (child (list-mode-test-row "a1" "mid" :kids (list grandchild)))
         (row (list-mode-test-row "a" "top" :kids (list child))))
    (list-mode-test--with-table (list row)
      (list-mode-test--goto-row "a")
      (list-mode-toggle-row)
      (list-mode-test--goto-row "a1")
      (list-mode-toggle-row)
      (list-mode-test--goto-row "a")
      (list-mode-collapse-row)
      (should (equal '("a") (list-mode-test--visible-keys)))
      (let ((fresh (list-mode-test-row
                    "a" "top"
                    :kids (list (list-mode-test-row
                                 "a1" "mid"
                                 :kids (list (list-mode-test-row
                                              "a1x" "deep")))))))
        (list-mode-set-rows (list fresh))
        (list-mode-test--goto-row "a")
        (list-mode-toggle-row)
        (should (equal '("a" "a1" "a1x")
                       (list-mode-test--visible-keys)))))))

;;; Sizing

(ert-deftest list-mode-column-at-eol-uses-the-printed-widths ()
  "The positional column lookup reads the fitted format."
  (list-mode-test--with-table (list (list-mode-test-row "a" "x"))
    (let ((fitted (list-mode--fit-columns
                   [("A" 10 t) ("B" 10 t) ("C" 0 nil)]
                   tabulated-list-entries 12 nil nil)))
      (setq-local tabulated-list-format fitted)
      (tabulated-list-init-header)
      (tabulated-list-print t)
      (goto-char (line-end-position))
      (should (equal "C" (list-mode--column-name-at-point))))))

(ert-deftest list-mode-flexible-delta-scales-once ()
  "A delta on the flexible column grows it by exactly that much."
  (let* ((format [("A" 10 t) ("B" 10 t) ("Note" 0 nil)])
         (entries (list (list "a" ["alpha" "beta" "note"])))
         (delta '(("Note" . 5)))
         (before (list-mode-test--fitted-widths
                  (list-mode--fit-columns format entries 60 nil nil)))
         (after (list-mode-test--fitted-widths
                 (list-mode--fit-columns format entries 60 nil delta))))
    (should (equal (+ (nth 2 before) 5) (nth 2 after)))
    (should (< (nth 0 after) (nth 0 before)))
    (should (< (nth 1 after) (nth 1 before)))))

(ert-deftest list-mode-narrowing-the-flexible-column-shrinks-it ()
  "A negative delta on the flexible column leaves the window with a gap."
  (let* ((format [("Name" 10 t) ("Note" 0 nil)])
         (entries (list (list "a" ["alpha" "note"])))
         (fitted (list-mode--fit-columns format entries 40 nil
                                         '(("Note" . -5)))))
    (should (equal '(10 24) (list-mode-test--fitted-widths fitted)))))

(ert-deftest list-mode-commands-declare-their-modes ()
  "Table commands are annotated for `list-mode'."
  (dolist (command '(list-mode-toggle-row
                     list-mode-expand-row
                     list-mode-collapse-row
                     list-mode-toggle-all
                     list-mode-expand-all
                     list-mode-collapse-all
                     list-mode-visit-row
                     list-mode-visit-row-other-window
                     list-mode-mouse-sort
                     list-mode-widen-column
                     list-mode-narrow-column
                     list-mode-sort
                     list-mode-mark-stale-rows))
    (should (equal (command-modes command) '(list-mode)))))

(provide 'list-mode-test)
;;; list-mode-test.el ends here
