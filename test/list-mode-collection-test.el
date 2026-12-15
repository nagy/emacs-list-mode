;;; list-mode-collection-test.el --- ERT tests for collection commands -*- lexical-binding: t; -*-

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

;; Tests for the collection declaration: the choices of a collection,
;; the category and annotation metadata of its completion table, the
;; selection and resolution of a row, the default and custom visit
;; paths and the table opener.  The fixture rows come from the shared
;; test helper.

;;; Code:

(require 'ert)
(require 'cl-lib)

(require 'list-mode-test-helper)
(require 'list-mode-collection)

(defun list-mode-collection-test--collection (&rest properties)
  "Return a fixture collection with PROPERTIES overriding the defaults."
  (let ((defaults
         (list :name 'fixture
               :rows (lambda (_context)
                       (list (list-mode-test-row "alpha" "Alpha" :note "first")
                             (list-mode-test-row "beta" "Beta" :note "second")))
               :label (lambda (row _context) (list-row-key row))
               :annotation (lambda (row _context)
                             (concat "  " (list-mode-test-row-note row))))))
    (while properties
      (let ((key (pop properties))
            (value (pop properties)))
        (setq defaults (plist-put defaults key value))))
    (apply #'list-collection-create defaults)))

(ert-deftest list-mode-collection-choices-use-context-and-labels ()
  "The choices pair each label with its row and pass the context."
  (let ((seen nil))
    (let ((collection
           (list-mode-collection-test--collection
            :rows (lambda (context)
                    (setq seen context)
                    (list (list-mode-test-row "a" "Alpha")
                          (list-mode-test-row "b" "Beta")))
            :label (lambda (row context)
                     (should (eq context 'ctx))
                     (list-row-key row)))))
      (let ((choices (list-collection-choices collection 'ctx)))
        (should (eq seen 'ctx))
        (should (equal '("a" "b") (mapcar #'car choices)))
        (should (equal '("a" "b")
                       (mapcar (lambda (choice)
                                 (list-row-key (cdr choice)))
                               choices)))))))

(ert-deftest list-mode-collection-completion-table-metadata ()
  "The completion table filters labels and declares category and annotation."
  (let* ((collection (list-mode-collection-test--collection
                      :category 'fixture-category))
         (table (list-collection-completion-table collection 'ctx))
         (metadata (funcall table "" nil 'metadata))
         (entries (cdr metadata)))
    (should (eq 'metadata (car metadata)))
    (should (eq 'fixture-category (alist-get 'category entries)))
    (let ((annotate (alist-get 'annotation-function entries)))
      (should (functionp annotate))
      (should (equal "  first" (funcall annotate "alpha")))
      (should-not (funcall annotate "missing")))
    (should (equal '("alpha" "beta") (funcall table "" nil t)))
    (should (equal '("alpha") (funcall table "al" nil t)))))

(ert-deftest list-mode-collection-completion-table-defaults ()
  "The completion table names the collection when it declares no category.
A collection without an annotation or sort function declares neither."
  (let* ((collection (list-mode-collection-test--collection
                      :annotation nil))
         (metadata (funcall (list-collection-completion-table collection)
                            "" nil 'metadata))
         (entries (cdr metadata)))
    (should (eq 'fixture (alist-get 'category entries)))
    (should-not (assoc 'annotation-function entries))
    (should-not (assoc 'display-sort-function entries))))

(ert-deftest list-mode-collection-completion-table-sorts-labels ()
  "A collection sort function becomes the display sorter metadata."
  (let* ((sorter (lambda (labels) (sort (copy-sequence labels) #'string>)))
         (collection (list-mode-collection-test--collection :sort sorter))
         (table (list-collection-completion-table collection))
         (entries (cdr (funcall table "" nil 'metadata))))
    (should (eq sorter (alist-get 'display-sort-function entries)))
    (should (equal '("beta" "alpha")
                   (funcall (alist-get 'display-sort-function entries)
                            '("alpha" "beta"))))))

(ert-deftest list-mode-collection-search-table-queries-input ()
  "A search collection queries its source with the current input."
  (let* ((alpha (list-mode-test-row "alpha" "Alpha" :note "first"))
         (beta (list-mode-test-row "beta" "Beta" :note "second"))
         (seen nil)
         (collection
          (list-mode-collection-test--collection
           :rows nil
           :search (lambda (input context)
                     (setq seen (list input context))
                     (cl-remove-if-not
                      (lambda (row)
                        (string-prefix-p input (list-row-key row)))
                      (list alpha beta)))
           :resolve (lambda (input context)
                      (ignore context)
                      (cl-find input (list alpha beta)
                               :key #'list-row-key :test #'equal))))
         (table (list-collection-completion-table collection 'ctx)))
    (should (equal '("alpha") (funcall table "al" nil t)))
    (should (equal '("al" ctx) seen))
    (let* ((entries (cdr (funcall table "" nil 'metadata)))
           (annotate (alist-get 'annotation-function entries)))
      (should (equal "  first" (funcall annotate "alpha"))))
    (cl-letf (((symbol-function 'completing-read)
               (lambda (&rest _arguments) "beta")))
      (should (eq beta (list-collection-read-row collection))))))

(ert-deftest list-mode-collection-read-row-selects-with-history ()
  "The prompt uses the collection history and returns the selected row."
  (let* ((row (list-mode-test-row "alpha" "Alpha"))
         (seen nil)
         (collection
          (list-mode-collection-test--collection
           :rows (lambda (_context) (list row))
           :label (lambda (_row _context) "alpha"))))
    (cl-letf (((symbol-function 'completing-read)
               (lambda (prompt choices predicate require initial history)
                 (setq seen (list prompt (functionp choices)
                                  predicate require initial history))
                 "alpha")))
      (should (eq row (list-collection-read-row collection))))
    (should (equal "fixture: " (nth 0 seen)))
    (should (nth 1 seen))
    (should (null (nth 2 seen)))
    (should (null (nth 3 seen)))
    (should (null (nth 4 seen)))
    (should (eq 'fixture-history (nth 5 seen)))))

(ert-deftest list-mode-collection-read-row-resolves-typed-input ()
  "A typed input that names no candidate goes to the resolve function."
  (let* ((row (list-mode-test-row "alpha" "Alpha"))
         (seen nil)
         (collection
          (list-mode-collection-test--collection
           :rows (lambda (_context) (list row))
           :label (lambda (_row _context) "alpha")
           :resolve (lambda (input context)
                      (setq seen (list input context))
                      (when (equal input "a-id") row)))))
    (cl-letf (((symbol-function 'completing-read)
               (lambda (&rest _arguments) "a-id")))
      (should (eq row (list-collection-read-row collection nil 'ctx))))
    (should (equal (list "a-id" 'ctx) seen))
    (cl-letf (((symbol-function 'completing-read)
               (lambda (&rest _arguments) "missing")))
      (should-error (list-collection-read-row collection) :type 'user-error))))

(ert-deftest list-mode-collection-read-row-rejects-empty-input ()
  "An empty answer signals a user error before resolution."
  (let ((collection
         (list-mode-collection-test--collection
          :resolve (lambda (_input _context)
                     (ert-fail "Resolve must not run on empty input")))))
    (cl-letf (((symbol-function 'completing-read)
               (lambda (&rest _arguments) "")))
      (should-error (list-collection-read-row collection) :type 'user-error))))

(ert-deftest list-mode-collection-display-visits-the-selected-row ()
  "The default visit calls `list-row-visit' on the selected row."
  (let* ((visited nil)
         (row (list-mode-test-row
               "alpha" "Alpha"
               :opener (lambda (selected) (setq visited selected))))
         (collection
          (list-mode-collection-test--collection
           :rows (lambda (_context) (list row))
           :label (lambda (_row _context) "alpha"))))
    (let ((list-mode-test-visited nil))
      (cl-letf (((symbol-function 'completing-read)
                 (lambda (&rest _arguments) "alpha")))
        (list-collection-display collection)))
    (should (eq row visited))))

(ert-deftest list-mode-collection-display-refuses-a-stale-row ()
  "A stale row signals a user error and is not visited."
  (let* ((visited nil)
         (row (list-mode-test-row
               "alpha" "Alpha" :stale t
               :opener (lambda (selected) (setq visited selected))))
         (collection
          (list-mode-collection-test--collection
           :rows (lambda (_context) (list row))
           :label (lambda (_row _context) "alpha"))))
    (cl-letf (((symbol-function 'completing-read)
               (lambda (&rest _arguments) "alpha")))
      (should-error (list-collection-display collection) :type 'user-error))
    (should-not visited)))

(ert-deftest list-mode-collection-display-passes-context-to-visit ()
  "A custom visit receives the selected row and the context."
  (let* ((seen nil)
         (row (list-mode-test-row "alpha" "Alpha"))
         (collection
          (list-mode-collection-test--collection
           :rows (lambda (_context) (list row))
           :label (lambda (_row _context) "alpha")
           :visit (lambda (selected context)
                    (setq seen (list selected context))))))
    (cl-letf (((symbol-function 'completing-read)
               (lambda (&rest _arguments) "alpha")))
      (list-collection-display collection "Pick: " 'ctx))
    (should (eq row (car seen)))
    (should (eq 'ctx (cadr seen)))))

(ert-deftest list-mode-collection-display-list-calls-open ()
  "The table entry passes the context to the opener and returns its answer."
  (let* ((seen nil)
         (collection
          (list-mode-collection-test--collection
           :open (lambda (context)
                   (setq seen context)
                   'opened))))
    (should (eq 'opened (list-collection-display-list collection 'ctx)))
    (should (eq seen 'ctx))))

(ert-deftest list-mode-collection-display-list-needs-an-open ()
  "A collection without a table opener signals a user error."
  (let ((collection (list-mode-collection-test--collection)))
    (should-error (list-collection-display-list collection)
                  :type 'user-error)))

(provide 'list-mode-collection-test)
;;; list-mode-collection-test.el ends here
