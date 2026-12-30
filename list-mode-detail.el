;;; list-mode-detail.el --- Detail buffers for list-mode rows -*- lexical-binding: t; -*-

;; Copyright (C) 2026  Daniel Nagy

;; Author: Daniel Nagy <danielnagy@posteo.de>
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

;; A detail buffer prints the map that `list-row-details' answers for
;; one row, and the typed values in that map print through
;; `list-value-text':
;;
;;   (("Name" . "example")
;;    ("Version" . "1.0")
;;    ("Homepage" . #s(url ...))
;;    ("Maintainers" . (("Alice" . nil) ...))
;;    ("Build Inputs" . (("libfoo" . #s(list-path ...)) ...)))
;;
;; The shape follows the type of each value, so a consumer declares no
;; fields, no sections and no counts:
;;
;;   A value that is a container map is a section.  Its heading names
;;   the key and the number of entries, its lines print one entry per
;;   line, and an entry whose value is nil prints its key alone.  Every
;;   entry is a child section of the map that holds it, as an item of a
;;   magit status section is a section of its own.
;;
;;   Any other value is a field line, with the key as a padded label
;;   ending in a colon and the value rendered by its type.  The field
;;   line is a leaf section of the root.
;;
;;   A value that is a sequence joins its rendered elements with a
;;   comma, so a list of licenses stays on one line.
;;
;; Design notes for a change in this file:
;;
;; - The section test is `list-detail-map-p' and never `mapp'.  Emacs
;;   answers `mapp' for a string, a plain list and a vector, and
;;   `map-extras' widens it to a `url' and a `ts' record, so a map
;;   test would print a URL as a section of its slots.
;; - An alist and a plist keep the order in which a consumer wrote
;;   them, and `map-keys' preserves that order.  A hash table keeps no
;;   order, so its keys print sorted by their text and a buffer does
;;   not change between two runs.  `nil' is the empty alist and the
;;   empty plist, so an empty section is a hash table.
;; - The labels of the top map align in one column across the buffer,
;;   which is what a reader compares, and the keys of the entries of a
;;   section align within that section, because a section names its
;;   own items.  A nil value in a section prints the key alone, so a
;;   group of names needs no second shape.  A string key prints as
;;   written, so it keeps the text properties that the mode put on it.
;;   A key that carries a `list-value' property therefore visits and
;;   copies like a value, and an item label can be a link.
;; - One recursive walk prints the top fields and every nested item.
;;   It measures one aligned key column per map, prints a scalar as a
;;   leaf section, and recurses through a container's heading section.
;;   The top map uses field labels and flush sections; a section body
;;   aligns its items and indents child sections by `list-detail-indent`.
;; - A top-level section heading starts on a blank line, as the sections
;;   of a magit status buffer do, so a reader sees where one section
;;   ends and the next begins.  A nested section heading follows the
;;   line above it, because its indent already shows the nesting.  The
;;   buffer holds no blank line above its first line and none below its
;;   last.
;; - The mode installs an empty root section.  A derived mode may enter
;;   the mode before its first render fills the buffer, and the
;;   `magit-section' post-command hook reads `magit-root-section' after
;;   every command.  `list-detail-render' replaces the empty root.
;; - A section is a `magit-section' section.  `magit-insert-section'
;;   wraps its heading and its body, `magit-insert-heading' writes the
;;   heading with its count, paints them with `magit-section-heading'
;;   and `magit-section-child-count', and sets `content' to the line
;;   where the body starts.  A container map entry becomes such a
;;   heading section, and any other map entry becomes a leaf section
;;   without a heading or a `content' marker, so it has an identity in
;;   the section tree but cannot fold.  `magit-section-mode' supplies
;;   the toggle on TAB, the mouse, the section motions and the level
;;   commands.  The visibility cache of `magit-section' keys a fold by
;;   the key path of the section, so a reprint keeps it and the mode
;;   owns no fold table.  `list-detail-render' finds the section that
;;   held point by its identifier, so point returns to the heading or
;;   leaf that it was on.  The mode turns off
;;   `magit-section-highlight-current', because the highlight of the
;;   library paints a whole section with a background and covers the
;;   faces of the values.
;; - The buffer paints through text properties.  Every line carries both
;;   the `face' property and the `font-lock-face' property: font-lock
;;   unfontifies `face' when it runs, and `font-lock-face' reaches the
;;   screen only then, while a buffer without font-lock displays `face'
;;   alone.  `magit-insert-heading' paints with `font-lock-face', so the
;;   render copies its heading and its count to `face'.
;; - A value prints on one line.  The mode truncates a long line, as
;;   `magit-section-mode' does, and `visual-line-mode' wraps it when the
;;   reader asks; the renderer never fills, because a fill would break
;;   the alignment of the labels.
;; - The buffer keeps its row, so `g' prints the answer of
;;   `list-row-details' again.  The mode does not reprint a table and
;;   does not revert a stale row; a reader refreshes the table.
;; - The mode map remaps `evil-ret' to `list-detail-visit-value', so
;;   the evil normal state visits the value at point as plain `RET'
;;   does.  The remap names no evil function and loads no evil code.

;;; Code:

(require 'cl-lib)
(require 'map)
(require 'subr-x)

(require 'magit-section)

(require 'list-mode)
(require 'list-mode-value)

(defcustom list-detail-indent 2
  "Spaces that a section within a section adds to its lines.
A section of the top map is flush, because the items of a list read
as a list.  A section below a section indents to show the depth."
  :type 'natnum
  :group 'list)

(defface list-detail-label
  '((t :inherit (package-help-section-name bold)))
  "Face for the label of a detail field."
  :group 'list)

(defvar-local list-detail-row nil
  "The row whose details the current buffer shows.")

;;; Shape

(defun list-detail--alist-p (value)
  "Return non-nil when VALUE is an alist of string or symbol keys."
  (declare (pure t) (side-effect-free t))
  (cl-every (lambda (entry)
              (and (consp entry)
                   (let ((key (car entry)))
                     (or (stringp key) (symbolp key)))))
            value))

(defun list-detail--plist-p (value)
  "Return non-nil when VALUE is a plist of symbol keys."
  (declare (pure t) (side-effect-free t))
  (and (cl-evenp (length value))
       (cl-loop for key in value by #'cddr always (symbolp key))))

(defun list-detail-map-p (value)
  "Return non-nil when VALUE is a map that a detail buffer descends into.
A hash table is such a map however empty, a list is one when it is an
alist of string or symbol keys or a plist of symbol keys.  A string, a
vector and a builtin object are not, though `mapp' answers non-nil
for them, which is why this test exists."
  (declare (pure t) (side-effect-free t))
  (cond
   ((hash-table-p value) t)
   ((not (consp value)) nil)
   ((not (proper-list-p value)) nil)
   ((list-detail--alist-p value) t)
   ((list-detail--plist-p value) t)
   (t nil)))

(defun list-detail-keys (value)
  "Return the keys of VALUE in display order, or nil.
An alist and a plist answer in the order in which they were written,
and a hash table, which keeps no order, answers its keys sorted by
their printed text.  The answer is nil for anything but a map."
  (cond
   ((hash-table-p value)
    (sort (map-keys value)
          (lambda (first second)
            (string< (format "%s" first) (format "%s" second)))))
   ((not (list-detail-map-p value)) nil)
   ((consp (car value)) (mapcar #'car value))
   (t (cl-loop for key in value by #'cddr collect key))))

(defun list-detail--value-text (value)
  "Return VALUE as the text of a detail line.
The line holds one line, so a newline in the text becomes a space."
  (string-replace "\n" " " (list-value--text-string value)))

(defun list-detail--key-text (key)
  "Return KEY as the text of a label or of an item.
A symbol answers its name without the leading colon, with spaces for
the dashes, and with a capital first letter, so `:store-path' reads
as \"Store path\"."
  (declare (pure t) (side-effect-free t))
  (cond
   ((stringp key) key)
   ((symbolp key)
    (let ((name (symbol-name key)))
      (when (string-prefix-p ":" name)
        (setq name (substring name 1)))
      (setq name (string-replace "-" " " name))
      (if (string-empty-p name)
          name
        (concat (upcase (substring name 0 1)) (substring name 1)))))
   (t (format "%s" key))))

(defun list-detail--label (key)
  "Return KEY as the label of a field, with its colon."
  (declare (pure t) (side-effect-free t))
  (concat (list-detail--key-text key) ":"))

(defun list-detail--entry-text (key label-p)
  "Return KEY as the text of an entry.
LABEL-P non-nil names a top-level field label, which ends in a
colon.  A string key prints as written and keeps its text
properties."
  (declare (pure t) (side-effect-free t))
  (if label-p (list-detail--label key) (list-detail--key-text key)))

(defun list-detail--entry-width (map label-p)
  "Return the width of the entry keys of MAP, in columns.
LABEL-P non-nil measures field labels with their colon, otherwise
item keys.  A container map value becomes a heading and takes no
column."
  (let ((width 0))
    (dolist (key (list-detail-keys map))
      (unless (list-detail-map-p (map-elt map key))
        (setq width
              (max width
                   (string-width (list-detail--entry-text key label-p))))))
    width))

(defun list-detail--check-row ()
  "Signal a `user-error' when the buffer holds no row."
  (unless list-detail-row
    (user-error "This buffer shows no row")))

(defun list-detail--plain-text (value)
  "Return VALUE as a string without text properties."
  (substring-no-properties (list-value--text-string value)))

;;; Printing

(defun list-detail--copy-face (start end property target)
  "Copy the text between START and END under PROPERTY to TARGET."
  (save-excursion
    (goto-char start)
    (while (< (point) end)
      (let ((next (or (next-single-property-change (point) property nil end)
                      end)))
        (when-let* ((value (get-text-property (point) property)))
          (put-text-property (point) next target value))
        (goto-char next)))))

(defun list-detail--keep-faces (start end)
  "Give START..END both the `face' and the `font-lock-face' property.
Font-lock unfontifies `face' and leaves `font-lock-face', while a
buffer without font-lock displays `face' alone."
  (list-detail--copy-face start end 'face 'font-lock-face)
  (list-detail--copy-face start end 'font-lock-face 'face))

(defun list-detail--insert-line (&rest parts)
  "Insert one line of PARTS, then a newline."
  (let ((start (point)))
    (apply #'insert parts)
    (insert "\n")
    (list-detail--keep-faces start (point))))

(defun list-detail--insert-leaf (path value &rest parts)
  "Insert a leaf section at PATH for VALUE containing PARTS.
A leaf section has no heading and no `content' marker, so it cannot
fold, but it gives its line an identity in the section tree.  VALUE
may name a section through `list-value-section', in which case the
leaf takes that section type and value instead of `magit-section'
and PATH."
  (let* ((section (list-value-section value))
         (type (if section (car section) 'magit-section))
         (section-value (if section (cdr section) path)))
    (magit-insert-section ((eval type) section-value)
      (apply #'list-detail--insert-line parts))))

(defun list-detail--insert-entries (map path indent label-p section-step)
  "Insert the entries of MAP as child sections at PATH and INDENT.
LABEL-P non-nil prints each non-map key as a top-level field label,
with a colon and `list-detail-label'; otherwise each key is an item.
SECTION-STEP is added to INDENT for the heading of a container entry.
The keys of the map align in one column.  A container map becomes a
heading section and recurses at its heading indent; any other value
becomes a headingless leaf section."
  (let ((width (list-detail--entry-width map label-p)))
    (dolist (key (list-detail-keys map))
      (let ((value (map-elt map key))
            (entry-path (append path (list key))))
        (if (list-detail-map-p value)
            (list-detail--insert-section key value entry-path
                                         (+ indent section-step))
          (let ((text (list-detail--entry-text key label-p)))
            (if (and (null value) (not label-p))
                (list-detail--insert-leaf
                 entry-path
                 nil
                 (make-string indent ?\s)
                 text)
              (list-detail--insert-leaf
               entry-path
               value
               (make-string indent ?\s)
               (if label-p
                   (propertize text 'face 'list-detail-label)
                 text)
               (make-string (max 1 (1+ (- width (string-width text)))) ?\s)
               (list-detail--value-text value)))))))))

(defun list-detail--insert-section (key map path indent)
  "Insert the section of KEY in MAP, at PATH and INDENT.
PATH is the key path from the top map down to the section, and INDENT
is the column that its heading and its items start at.  A blank line
precedes a top-level heading, unless the heading is the first line of
the buffer; a nested heading follows the line above it.
`magit-insert-heading' paints the heading and its count.  The section
folds through `magit-section'."
  (when (and (= (length path) 1) (not (bobp)))
    (insert "\n"))
  (magit-insert-section (magit-section path)
    (let ((count (length (list-detail-keys map)))
          (heading (point)))
      (magit-insert-heading (and (> count 0) count)
                            (make-string indent ?\s)
                            (list-detail--key-text key))
      (list-detail--keep-faces heading (point)))
    (list-detail--insert-entries map path indent nil list-detail-indent)))

(defun list-detail--name-root ()
  "Name `magit-root-section' on every line that names no section.
`magit-insert-section' sets the property on child sections alone, so
a blank line of the top map would belong to no section, and the region
and level commands of `magit-section' would read a nil section there."
  (let ((position (point-min)))
    (while (< position (point-max))
      (let ((next (or (next-single-property-change position 'magit-section)
                      (point-max))))
        (unless (get-text-property position 'magit-section)
          (add-text-properties position next
                               (list 'magit-section magit-root-section)))
        (setq position next)))))

(defun list-detail-render (&optional map)
  "Print the details of the current row into the buffer.
MAP defaults to the answer of `list-row-details', so a command that
calls this function prints the answer of the moment.  Point returns
to the section that held it, or to its line when it held none.  The
render keeps both face properties, so font-lock that unfontifies
`face' leaves the text painted."
  (list-detail--check-row)
  (let* ((map (or map (list-row-details list-detail-row)))
         (inhibit-read-only t)
         (section (magit-current-section))
         (ident (and section
                     (oref section value)
                     (magit-section-ident section)))
         (line (line-number-at-pos)))
    (unless (list-detail-map-p map)
      (user-error "The row of this buffer holds no detail map"))
    (erase-buffer)
    (magit-insert-section (magit-section nil)
      (list-detail--insert-entries map nil 0 t 0))
    (list-detail--name-root)
    (let ((magit-section-cache-visibility nil))
      (magit-section-show magit-root-section))
    (if-let* ((target (and ident (magit-get-section ident))))
        (goto-char (oref target start))
      (goto-char (point-min))
      (forward-line (1- line)))))

;;; The mode

(defvar-keymap list-detail-mode-map
  :doc "Keymap of `list-detail-mode'."
  :parent magit-section-mode-map
  "n" #'next-line
  "p" #'previous-line
  "RET" #'list-detail-visit-value
  "w" #'list-detail-copy-value
  "<mouse-1>" #'list-detail-mouse-visit
  "<mouse-2>" #'list-detail-mouse-visit)

(define-key list-detail-mode-map [remap evil-ret]
            #'list-detail-visit-value)

(define-derived-mode list-detail-mode magit-section-mode "Detail"
  "Major mode for the details of one row of a `list-mode' table.

Do not invoke this mode directly.  `list-detail-show' installs the
row and prints the buffer, and `g' prints the details again.  A field
whose value is a typed value answers `RET' and a click through
`list-value-visit', and the evil normal state visits the value through
`evil-ret' remapped to `list-detail-visit-value'.  `TAB' folds a
heading section at point through `magit-section-mode'.  The buffer
starts with no folds, so it shows the same sections whichever row it
held before.  The section at point
keeps no background, because the whole-section highlight of
`magit-section' would cover the faces of the values.

\\{list-detail-mode-map}"
  :group 'list
  :interactive nil
  (setq-local magit-section-visibility-cache nil)
  (setq-local magit-section-highlight-current nil)
  (setq-local magit-root-section nil)
  ;; `magit-section-post-command-hook' reads `magit-root-section'
  ;; after every command, and a derived mode can enter this mode
  ;; before its first render fills the buffer.
  (let ((magit-section-inhibit-markers t))
    (magit-insert-section (magit-section nil)))
  (setq-local revert-buffer-function #'list-detail-revert)
  (list-value--install-things))

(defun list-detail-revert (&rest _ignored)
  "Print the details of the row of the buffer again."
  (declare (modes list-detail-mode))
  (interactive)
  (list-detail-render))

;;; Commands

(defun list-detail-visit-value ()
  "Open what the value at point stands for."
  (declare (modes list-detail-mode))
  (interactive)
  (list-detail--check-row)
  (let ((value (list-value-at-point)))
    (unless value
      (user-error "No typed value at point"))
    (list-value-visit value)))

(defun list-detail-copy-value ()
  "Add the value at point, or the line, to the kill ring."
  (declare (modes list-detail-mode))
  (interactive)
  (list-detail--check-row)
  (let* ((value (list-value-at-point))
         (text (if value
                   (list-detail--plain-text value)
                 (buffer-substring-no-properties
                  (line-beginning-position) (line-end-position)))))
    (kill-new text)
    (message "Copied %s" text)))

(defun list-detail-mouse-visit (event)
  "Visit the value under the mouse EVENT."
  (declare (modes list-detail-mode))
  (interactive "e")
  (mouse-set-point event)
  (list-detail-visit-value))

;;; Entry

(defun list-detail-show (row)
  "Show the details of ROW in a `list-detail-mode' buffer.
ROW answers the details through `list-row-details', and the buffer
keeps the row, so `g' prints that answer again."
  (list-mode--check-fresh row)
  (let ((map (list-row-details row)))
    (unless (list-detail-map-p map)
      (user-error "The row %s holds no details"
                  (format "%s" (list-row-key row))))
    (let* ((text (string-replace "\n" " "
                                 (list-detail--plain-text
                                  (list-row-key row))))
           (name (if (string-empty-p text) "row" text))
           (buffer (get-buffer-create (format "*list-detail %s*" name))))
      (with-current-buffer buffer
        (list-detail-mode)
        (setq-local list-detail-row row)
        (list-detail-render map))
      (pop-to-buffer buffer))))

;;;###autoload
(defun list-mode-show-detail ()
  "Show the details of the row at point in a detail buffer.
The row answers the details through `list-row-details'."
  (declare (modes list-mode))
  (interactive)
  (let ((row (list-mode--command-row)))
    (unless row
      (user-error "No row at point"))
    (list-detail-show row)))

(provide 'list-mode-detail)
;;; list-mode-detail.el ends here
