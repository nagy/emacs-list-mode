;;; list-mode-collection.el --- Completion and table commands over row collections -*- lexical-binding: t; -*-

;; Copyright (C) 2026  Daniel Nagy

;; Author: Daniel Nagy
;; URL: https://github.com/nagy/emacs-list-mode
;; Keywords: convenience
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

;; One declaration of a collection turns a list of rows into two
;; operations: a completion prompt that visits one row and a command
;; that opens the table of the whole collection.
;;
;;   (let ((collection
;;          (list-collection-create
;;           :name 'bug
;;           :rows (lambda (_context) bugs)
;;           :label (lambda (row _context) (list-row-key row))
;;           :annotation (lambda (row _context) (or (bug-state row) ""))
;;           :open (lambda (_context) (bug-list bugs)))))
;;     (list-collection-display collection "Bug: ")
;;     (list-collection-display-list collection))
;;
;; Design notes for a change in this file:
;;
;; - The collection owns no buffer and no mode.  Its `rows' function
;;   answers the rows that completion offers synchronously, while its
;;   `open' function opens the table of the same collection, which may
;;   fetch asynchronously.  Keeping the two separate lets a cached list
;;   serve the minibuffer without making the table fetch synchronous.
;; - A collection row is a `list-mode' row.  Selection visits it through
;;   `list-row-visit' unless the collection names its own `visit'
;;   function, so the completion prompt and the table share one visit
;;   path.  A stale row refuses the visit as it does in the table.
;; - The context argument is passed through to every callback, because
;;   one collection declaration may serve several parents, projects or
;;   scopes.  A collection that needs no context ignores it.
;; - Completion uses standard `completing-read' and a completion table
;;   with category and annotation metadata.  A completion UI such as
;;   Vertico or Marginalia reads the metadata through the completion
;;   table, so this layer depends on no UI package.
;; - Raw text that names no candidate is passed to the `resolve'
;;   function when one is declared, and otherwise signals a
;;   `user-error'.  Typed identifiers therefore stay an explicit hook
;;   of the collection rather than a hidden completion fallback.
;; - The declaration names its command symbols nowhere.  A mode writes
;;   the commands that call `list-collection-display' and
;;   `list-collection-display-list', so existing public names stay
;;   stable and autoload cookies stay next to the commands.

;;; Code:

(require 'cl-lib)
(require 'subr-x)

(require 'list-mode)

(cl-defstruct (list-collection (:constructor list-collection-create))
  "Declaration of a collection of rows for completion and a table.
NAME is a symbol naming the collection, used as the default
completion category and history.
ROWS is a function of CONTEXT that answers the rows of the
collection synchronously, as a list.
SEARCH is a function of INPUT and CONTEXT that answers the rows
matching INPUT synchronously, or nil to filter ROWS locally.
LABEL is a function of ROW and CONTEXT that answers the candidate
text of ROW.
ANNOTATION is a function of ROW and CONTEXT that answers the
annotation text of ROW, or nil.
SORT is a function of candidate labels that answers them in display
order, or nil to keep the row order.
CATEGORY is the completion category symbol, default NAME.
HISTORY is the history variable symbol, default NAME followed by
`-history'.
VISIT is a function of ROW and CONTEXT that opens ROW, or nil to
call `list-row-visit'.
RESOLVE is a function of INPUT and CONTEXT that answers the row of
a typed INPUT, or nil to reject it.
OPEN is a function of CONTEXT that displays the table of the
collection, or nil when the collection has no table command."
  name
  rows
  search
  label
  annotation
  sort
  category
  history
  visit
  resolve
  open)

(defun list-collection--label-choices (collection rows context)
  "Return the (LABEL . ROW) choices of COLLECTION for ROWS and CONTEXT.
Signal a `user-error' when COLLECTION has no `label' function."
  (let ((label (list-collection-label collection)))
    (unless (functionp label)
      (user-error "Collection %s has no label function"
                  (list-collection-name collection)))
    (mapcar (lambda (row)
              (cons (funcall label row context) row))
            rows)))

(defun list-collection-choices (collection &optional context)
  "Return the completion choices of COLLECTION for CONTEXT.
Each choice is a cons of the candidate text and its row, in the
order that the `rows' function of COLLECTION answers them.  The
`label' function of COLLECTION names each row, and every callback
receives CONTEXT."
  (let ((rows (list-collection-rows collection)))
    (unless (functionp rows)
      (user-error "Collection %s has no rows function"
                  (list-collection-name collection)))
    (list-collection--label-choices collection (funcall rows context) context)))

(defun list-collection--choices-table (choices collection context)
  "Return a completion table over CHOICES of COLLECTION for CONTEXT.
CHOICES is the alist of `list-collection-choices', and its labels
are the candidates.  The metadata names the category of COLLECTION,
annotates each candidate when COLLECTION declares an `annotation'
function and orders candidates when it declares a `sort' function."
  (let ((annotation (list-collection-annotation collection))
        (sort (list-collection-sort collection))
        (category (or (list-collection-category collection)
                      (list-collection-name collection)))
        (labels (mapcar #'car choices)))
    (lambda (string predicate action)
      (if (eq action 'metadata)
          `(metadata (category . ,category)
                     ,@(when annotation
                         `((annotation-function
                            . ,(lambda (candidate)
                                 (when-let* ((pair (assoc candidate choices)))
                                   (funcall annotation (cdr pair) context))))))
                     ,@(when sort
                         `((display-sort-function . ,sort))))
        (complete-with-action action labels string predicate)))))

(defun list-collection--search-table (search collection context)
  "Return a completion table over SEARCH for COLLECTION and CONTEXT.
SEARCH answers the rows matching its input, and the rows map to their
labels through the `label' function of COLLECTION.  The table caches
the last answer for its annotation function and falls back to the
`resolve' function for a candidate that no search named."
  (let ((annotation (list-collection-annotation collection))
        (sort (list-collection-sort collection))
        (category (or (list-collection-category collection)
                      (list-collection-name collection)))
        (resolve (list-collection-resolve collection))
        (rows-by-label (make-hash-table :test #'equal)))
    (lambda (string predicate action)
      (if (eq action 'metadata)
          `(metadata (category . ,category)
                     ,@(when annotation
                         `((annotation-function
                            . ,(lambda (candidate)
                                 (let ((row (gethash candidate rows-by-label)))
                                   (unless row
                                     (setq row (and resolve
                                                    (funcall resolve candidate
                                                             context))))
                                   (when row
                                     (funcall annotation row context)))))))
                     ,@(when sort
                         `((display-sort-function . ,sort))))
        (let* ((rows (funcall search string context))
               (choices (list-collection--label-choices
                         collection rows context)))
          (clrhash rows-by-label)
          (dolist (choice choices)
            (puthash (car choice) (cdr choice) rows-by-label))
          (complete-with-action action (mapcar #'car choices)
                                string predicate))))))

(defun list-collection-completion-table (collection &optional context)
  "Return the completion table of COLLECTION for CONTEXT.
Calling the table performs standard completion over the labels of
the collection.  A `search' function replaces the static `rows'
function and receives the current input with CONTEXT; otherwise
`list-collection-choices' supplies the labels locally.  Its metadata
answers the category of COLLECTION, an annotation function when
COLLECTION declares an `annotation' function, and a display sorter
when it declares a `sort' function."
  (let ((search (list-collection-search collection)))
    (if search
        (list-collection--search-table search collection context)
      (list-collection--choices-table (list-collection-choices
                                       collection context)
                                      collection context))))

(defun list-collection--history (collection)
  "Return the history variable symbol of COLLECTION."
  (or (list-collection-history collection)
      (intern (format "%s-history" (list-collection-name collection)))))

(defun list-collection-read-row (collection &optional prompt context)
  "Read one row of COLLECTION with completion.
PROMPT defaults to a message naming COLLECTION, and CONTEXT passes
to every callback.  The answer is the row behind a matching
candidate, or the row that the `resolve' function of COLLECTION
answers for raw input; a collection with a `search' function answers
every result through `resolve'.  Signal a `user-error' when the
answer is empty or resolves to no row."
  (let* ((name (list-collection-name collection))
         (search (list-collection-search collection))
         (choices (unless search
                    (list-collection-choices collection context)))
         (table (if search
                    (list-collection-completion-table collection context)
                  (list-collection--choices-table choices collection context)))
         (answer (completing-read (or prompt (format "%s: " name))
                                  table nil nil nil
                                  (list-collection--history collection)))
         (pair (and choices (assoc answer choices))))
    (cond
     (pair (cdr pair))
     ((string-empty-p answer)
      (user-error "No %s given" name))
     ((when-let* ((resolve (list-collection-resolve collection)))
        (funcall resolve answer context)))
     (t
      (user-error "No %s named %s" name answer)))))

(defun list-collection-display (collection &optional prompt context)
  "Read a row of COLLECTION and visit it.
PROMPT defaults to a message naming COLLECTION, and CONTEXT passes
to every callback.  The visit calls the `visit' function of
COLLECTION with the row and CONTEXT, or `list-row-visit' when
COLLECTION declares none.  Signal a `user-error' for a stale row."
  (let* ((row (list-collection-read-row collection prompt context))
         (visit (list-collection-visit collection)))
    (list-mode--check-fresh row)
    (if visit
        (funcall visit row context)
      (list-row-visit row))))

(defun list-collection-display-list (collection &optional context)
  "Display the table of COLLECTION for CONTEXT.
Call the `open' function of COLLECTION with CONTEXT, and signal a
`user-error' when COLLECTION declares none."
  (let ((open (list-collection-open collection)))
    (unless (functionp open)
      (user-error "Collection %s has no table opener"
                  (list-collection-name collection)))
    (funcall open context)))

(provide 'list-mode-collection)
;;; list-mode-collection.el ends here
