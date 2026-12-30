;;; list-mode-value.el --- Typed values of list-mode tables -*- lexical-binding: t; -*-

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

;; A typed value is any object that a cell or a detail line prints
;; through `list-value-text'.  The renderer dispatches on the type of
;; the value, so a consumer hands over the value itself and declares
;; nothing:
;;
;;   (list-value-text (url-generic-parse-url "https://example.com"))
;;
;; The answer is propertized text, and its `list-value' property holds
;; the value that the text stands for.  A command reads that property
;; instead of parsing the printed text, so a shortened label still
;; browses the real URL and opens the real file.  The same property
;; feeds `thing-at-point': `list-value--install-things' adds a `url'
;; provider, a `filename' provider and their bounds and motion
;; providers, and every type that answers `list-value-things' joins
;; without touching `thing-at-point-provider-alist' again.
;;
;; A method for one type lives after the definition of that type, in
;; the file that owns it, because `cl-defmethod' refuses a struct type
;; whose `cl-defstruct` did not run yet: "Unknown specializer ts".  The
;; URL method therefore sits in `list-mode-url.el', which the default
;; methods of the protocol load on the first URL value.  The value
;; cannot exist before the library that defines its type loaded, so the
;; layer is always there to load, and a plain `(require ...)` needs no
;; `with-eval-after-load`, which package-lint refuses in a package.
;; Timestamps need no layer: `ts' is a required dependency, and
;; `list-time' is a core value type.
;;
;; Design notes for a change in this file:
;;
;; - The renderer tests no `mapp'.  A string, a plain list and a
;;   vector answer `map.el' in Emacs 31, and `map-extras' widens the
;;   protocol to a `url' and a `ts' record, so a map test would print
;;   a URL as a table of its slots.
;; - A cons is two different things.  A `(TEXT . PROPERTIES)' cons is
;;   a cell that a formatter built for `tabulated-list-print-entry'
;;   and passes through untouched; any other proper list is a sequence
;;   and joins its rendered elements with a comma.  The properties of
;;   a cell cons must be a list, or an alist entry like `(a . 1)'
;;   would read as a cell.
;; - A string answers itself and gains no `list-value' property.  The
;;   string may already carry properties of the mode that built the
;;   value, and the base paints and measures the text alone.
;; - A path asks the file system for its kind when the record holds
;;   none, so a store path that no build reached paints as missing and
;;   a directory paints as a directory.  A caller that stats once sets
;;   `kind' and pays no stat at print.
;; - A link carries its printed text and an action.  Its text keeps
;;   the properties that it already has, and a run without a face takes
;;   `link', so a mode paints a button with its own face when it wants
;;   one and pays no face declaration otherwise.
;; - The display text of a URL and of a path is shortened the way the
;;   rest of the reader's Emacs shortens one: `buffer-url-pretty-print'
;;   for a URL and `tired-shorten-path' for a path, each guarded with
;;   `fboundp' because the package headers name no dependency.  The
;;   `list-value' property keeps the real value either way.
;; - A type layer loads on the first value of its type, not at the load
;;   of this file, so a table that prints no URL pays no `url-parse'
;;   load.  The default method re-dispatches once, after the layer
;;   loaded, and the specific method answers the second call.
;; - Every timestamp formats through `list-format-time', so one advice
;;   reaches a `list-time' value, a `ts' value and a JSON time cell.
;;   A stamp that already carries a face keeps its properties, and a
;;   plain stamp takes `list-value-time' or the face of its value.

;;; Code:

(require 'cl-lib)
(require 'thingatpt)
(require 'ts)

(declare-function tired-shorten-path "tired-core")

(defgroup list nil
  "Tables of row objects in the `list-mode' major mode."
  :group 'tabulated-list
  :prefix "list-")

(defface list-value-link
  '((t :inherit link))
  "Face for the text of a URL value."
  :group 'list)


(defface list-value-time
  '((t :inherit marginalia-date))
  "Face for the text of a timestamp value.
It inherits `marginalia-date', so a timestamp takes the face of a
Marginalia date when that package is loaded."
  :group 'list)

(defface list-value-directory
  '((t :inherit (dired-directory font-lock-function-name-face)))
  "Face for the text of a directory value.
The layer defines the face here, and it falls back to the parent of
`dired-directory' for an Emacs that has not loaded Dired yet, so a
directory paints as Dired paints it either way.  A file that exists
keeps the face of its column, and a missing path paints
`list-value-missing'."
  :group 'list)

(defface list-value-missing
  '((t :inherit error))
  "Face for the text of a path that no file system holds.
A store path of a package that no build reached names no file on
disk yet, and the reader reads it as a path that is not there."
  :group 'list)

;;; Type layers

(defconst list-value--layers
  '((url . list-mode-url))
  "Alist of a value type to the feature that renders it.
The default methods load the layer on the first value of the type,
because a value cannot exist before the library that defines the type
loaded.")

(defun list-value--layer-now (type)
  "Load the layer of TYPE and answer non-nil when it just loaded."
  (when-let* ((feature (alist-get type list-value--layers)))
    (when (and (not (featurep feature))
               (require feature nil t))
      t)))

;;; The protocol

(cl-defgeneric list-value-text (value)
  "Return VALUE as propertized text for a cell or a detail line.
The answer is one of the two cell shapes that `list-mode' measures, a
string or a `(TEXT . PROPERTIES)' cons.  A method adds the `face',
`mouse-face' and `help-echo' properties that the type deserves, and
the `list-value' property with VALUE itself, so a command reads the
value behind shortened text and never parses the text.  The fitting
and the text sorter of a table read the text alone, so a property
changes neither a width nor an order."
  (if (list-value--layer-now (type-of value))
      (list-value-text value)
    (format "%s" value)))

(cl-defmethod list-value-text ((_value null))
  "Return the empty value as empty text."
  "")

(cl-defmethod list-value-text ((value string))
  "Return VALUE, which is its own text, unchanged.
The string may carry properties of the mode that built it."
  value)

(cl-defmethod list-value-text ((value number))
  "Return VALUE as its decimal text."
  (number-to-string value))

(cl-defmethod list-value-text ((_value (eql t)))
  "Return the true value as its text."
  "true")

(cl-defmethod list-value-text ((value symbol))
  "Return VALUE as the name of the symbol.
A keyword takes `font-lock-builtin-face', as Emacs Lisp mode paints
it."
  (let ((text (symbol-name value)))
    (if (keywordp value)
        (propertize text 'face 'font-lock-builtin-face)
      text)))

(cl-defmethod list-value-text ((value vector))
  "Return VALUE as its rendered elements joined by a comma."
  (mapconcat #'list-value--text-string value ", "))

(cl-defmethod list-value-text ((value cons))
  "Return VALUE as a cell, a joined sequence or its `format' text.
A `(TEXT . PROPERTIES)' cons is a cell that a formatter built and
passes through, because `tabulated-list-print-entry' prints it as
it is.  Any other proper list is a sequence, and its elements render
through this generic."
  (cond
   ((list-value--cell-p value) value)
   ((proper-list-p value) (mapconcat #'list-value--text-string value ", "))
   (t (format "%s" value))))

(defun list-value--cell-p (value)
  "Return non-nil when VALUE is a cell of text and properties.
The cdr must be a non-empty property list of symbol keys, so a
sequence that starts with a string, such as (\"a\" 2 t) or (\"a\"),
still joins its elements."
  (declare (pure t) (side-effect-free t))
  (and (stringp (car value))
       (consp (cdr value))
       (listp (cdr value))
       (cl-evenp (length (cdr value)))
       (cl-loop for key in (cdr value) by #'cddr always (symbolp key))))

(defun list-value--text-string (value)
  "Return VALUE as a string, with the properties that its cell carries.
`list-value-text' may answer a `(TEXT . PROPERTIES)' cell, which
`mapconcat' cannot join and `insert' cannot print, so the text of a
cell takes the properties of the cell."
  (let ((text (list-value-text value)))
    (if (stringp text)
        text
      (apply #'propertize (car text) (cdr text)))))

(cl-defgeneric list-value-visit (value)
  "Open what VALUE stands for.
The command of a detail buffer calls this for the value at point, so
a type decides its own action and the mode owns no per-type key."
  (if (list-value--layer-now (type-of value))
      (list-value-visit value)
    (user-error "No action for a value of type %S" (type-of value))))

(cl-defgeneric list-value-things (value)
  "Return VALUE as an alist of thing type to string.
The `url' and `filename' providers of `thing-at-point' read the
answer, so a type that names a URL or a file reaches
`thing-at-point' and every command built on it without a setup of
its own.  A nil answer names no thing."
  (when (list-value--layer-now (type-of value))
    (list-value-things value)))

(cl-defgeneric list-value-section (value)
  "Return VALUE as a section descriptor, or nil.
A descriptor is a cons (TYPE . SECTION-VALUE).  TYPE is a
`magit-section' class or a section type in
`magit--section-type-alist', and SECTION-VALUE becomes the value
of the leaf section that prints VALUE in a detail buffer.  A nil
answer keeps the key path of the entry as the value of a plain
`magit-section' leaf."
  (ignore value)
  nil)

(defun list-value-at-point ()
  "Return the typed value at point, or nil."
  (get-text-property (point) 'list-value))

;;; Paths

(cl-defstruct (list-path (:constructor list-path-create))
  "Value that stands for a file or a directory.
PATH is the file name, and LINE and COLUMN name a position in the
file, or nil.  KIND is nil, `file', `directory' or `missing': a nil
kind asks the file system at print time, so a directory paints in
`list-value-directory', a file that exists keeps the face of its
column, and a missing path paints in `list-value-missing'.  A caller
that stats once sets the slot and pays no stat at print."
  path
  line
  column
  kind)

(defun list-value--path-text (path)
  "Return PATH shortened for display.
When tired is loaded, `tired-shorten-path' applies
`tired-shorthand-rules' to the path as given, so a rule matches the
absolute name and not its abbreviated form."
  (if (fboundp 'tired-shorten-path)
      (tired-shorten-path path)
    path))

(defun list-value--path-kind (value)
  "Return the file system kind of the path VALUE.
A kind in the record answers without a file system call.  A nil kind
asks the file system, so a path that no build reached answers
`missing' and a directory answers `directory'."
  (or (list-path-kind value)
      (let ((path (list-path-path value)))
        (cond ((file-directory-p path) 'directory)
              ((file-exists-p path) 'file)
              (t 'missing)))))

(defun list-value--path-face (value)
  "Return the face that paints the path VALUE, or nil.
A directory takes the Dired face, a file that exists keeps the face
of its column, and a missing path takes the error face."
  (pcase (list-value--path-kind value)
    ('directory 'list-value-directory)
    ('missing 'list-value-missing)
    (_ nil)))

(cl-defmethod list-value-text ((value list-path))
  "Return VALUE as its shortened file name and position.
When tired is loaded, the text is shortened by `tired-shorten-path'.
The face follows the file system: a directory, a file that exists
and a missing path each paint as the reader's tooling paints them."
  (let* ((path (list-path-path value))
         (text (list-value--path-text path))
         (line (list-path-line value))
         (column (list-path-column value))
         (text (if line
                   (format "%s:%s%s" text line
                           (if column (format ":%s" column) ""))
                 text)))
    (propertize text
                'list-value value
                'face (list-value--path-face value)
                'mouse-face 'highlight
                'follow-link t
                'help-echo path)))

(cl-defmethod list-value-visit ((value list-path))
  "Open the file of VALUE at the position that it names."
  (find-file (list-path-path value))
  (when-let* ((line (list-path-line value)))
    (goto-char (point-min))
    (forward-line (1- line))
    (when-let* ((column (list-path-column value)))
      (move-to-column (1- column)))))

(cl-defmethod list-value-things ((value list-path))
  "Return VALUE as the file that `thing-at-point' names."
  (list (cons 'filename (list-path-path value))))

;;; Links

(cl-defstruct (list-link (:constructor list-link-create))
  "Value that prints TEXT and calls ACTION when visited.
TEXT is the printed text, which may carry text properties such as
a face.  ACTION is a function of no arguments called by
`list-value-visit'.  HELP is the help text of the link, or nil."
  text action help)

(defun list-value--paint-unfaced (text face)
  "Return TEXT with FACE on every run that names no face.
A run that carries `face' or `font-lock-face' already has a face, so
the function leaves it alone."
  (let ((position 0)
        (end (length text)))
    (while (< position end)
      (let* ((next-face (or (next-single-property-change
                             position 'face text end)
                            end))
             (next-lock (or (next-single-property-change
                             position 'font-lock-face text end)
                            end))
             (next (min next-face next-lock)))
        (unless (or (get-text-property position 'face text)
                    (get-text-property position 'font-lock-face text))
          (put-text-property position next 'face face text))
        (setq position next))))
  text)

(cl-defmethod list-value-text ((value list-link))
  "Return the text of the link VALUE with its link properties.
The text keeps the properties of its source, and gains `list-value'
naming VALUE, `mouse-face', `follow-link', `help-echo' when HELP
names one, and `face' `link' on any run that has none."
  (let* ((text (copy-sequence (list-link-text value)))
         (end (length text)))
    (list-value--paint-unfaced text 'link)
    (put-text-property 0 end 'list-value value text)
    (put-text-property 0 end 'mouse-face 'highlight text)
    (put-text-property 0 end 'follow-link t text)
    (when-let* ((help (list-link-help value)))
      (put-text-property 0 end 'help-echo help text))
    text))

(cl-defmethod list-value-visit ((value list-link))
  "Call the action of the link VALUE."
  (funcall (list-link-action value)))

;;; Time

(defcustom list-time-default-format "%Y-%m-%d %H:%M"
  "Default format string for `list-time' values.
A `list-time' whose FORMAT slot is nil formats with this string."
  :type 'string
  :group 'list)

(cl-defstruct (list-time (:constructor list-time-create))
  "Value that stands for a timestamp.
TIME is an Emacs time value accepted by `format-time-string' or a
`ts' timestamp.  FORMAT is the format string passed to
`list-format-time', or nil for `list-time-default-format'.  ZONE
passes to `format-time-string'.  FACE is the face that paints the
stamp, or nil for `list-value-time'.  HELP is the text shown on
hover, or nil."
  time format zone face help)

(defun list-format-time (format time &optional zone)
  "Return FORMAT applied to TIME, passing ZONE to `format-time-string'.
TIME is an Emacs time value accepted by `format-time-string'.  All
timestamps of the value layer format through this function, so one
advice reaches every table and detail buffer."
  (format-time-string format time zone))

(defun list-time--time (time)
  "Return TIME as an Emacs time value for `list-format-time'."
  (if (ts-p time) (ts-unix time) time))

(cl-defmethod list-value-text ((value list-time))
  "Return VALUE as its formatted timestamp.
The stamp formats through `list-format-time'.  A stamp that already
carries a face keeps its properties, and a plain stamp takes the
face of VALUE or `list-value-time'."
  (let* ((time (list-time--time (list-time-time value)))
         (format (or (list-time-format value) list-time-default-format))
         (text (copy-sequence
                (list-format-time format time (list-time-zone value)))))
    (list-value--paint-unfaced
     text (or (list-time-face value) 'list-value-time))
    (put-text-property 0 (length text) 'list-value value text)
    (when-let* ((help (list-time-help value)))
      (unless (get-text-property 0 'help-echo text)
        (put-text-property 0 (length text) 'help-echo help text)))
    text))

(cl-defmethod list-value-text ((value ts))
  "Return VALUE as a formatted timestamp.
The text carries the value itself, so a command reads the timestamp
and not the printed date, and the help text names the absolute time
and how long ago it was."
  (let* ((time (ts-unix value))
         (text (copy-sequence (list-format-time ts-default-format time)))
         (absolute (list-format-time "%A %d %B %Y, %H:%M:%S %Z" time))
         (delta (- (float-time) time))
         (ago (ts-human-format-duration (abs delta))))
    (list-value--paint-unfaced text 'list-value-time)
    (put-text-property 0 (length text) 'list-value value text)
    (put-text-property 0 (length text) 'mouse-face 'highlight text)
    (unless (get-text-property 0 'help-echo text)
      (put-text-property
       0 (length text) 'help-echo
       (if (>= delta 0)
           (format "%s ago: %s" ago absolute)
         (format "%s from now: %s" ago absolute))
       text))
    text))

;;; thing-at-point

(defun list-value--thing (thing)
  "Return the string of THING for the value at point, or nil."
  (when-let* ((value (list-value-at-point)))
    (cdr (assq thing (list-value-things value)))))

(defun list-value--url-at-point ()
  "Return the URL of the value at point, or nil."
  (list-value--thing 'url))

(defun list-value--filename-at-point ()
  "Return the file name of the value at point, or nil."
  (list-value--thing 'filename))

(defun list-value--bounds-at-point ()
  "Return the bounds of the typed value at point as a cons, or nil.
The bounds span the runs that carry the value, so a provider never
guesses from the printed text."
  (when-let* ((value (list-value-at-point)))
    (let ((start (point))
          (end (point)))
      (while (and (> start (point-min))
                  (equal (get-text-property (1- start) 'list-value)
                         value))
        (setq start (1- start)))
      (while (and (< end (point-max))
                  (equal (get-text-property end 'list-value) value))
        (setq end (1+ end)))
      (cons start end))))

(defun list-value--bounds-of-url ()
  "Return the bounds of the URL at point, or nil."
  (when (list-value--thing 'url)
    (list-value--bounds-at-point)))

(defun list-value--bounds-of-filename ()
  "Return the bounds of the file name at point, or nil."
  (when (list-value--thing 'filename)
    (list-value--bounds-at-point)))

(defun list-value--forward (thing backward)
  "Move point past the THING value at point, or back with BACKWARD.
A point outside a typed value moves to the next run that answers
THING, so a repeated `forward-thing' walks the values of a line
instead of signaling at the end of the first one."
  (if (list-value--thing thing)
      (goto-char (if backward
                     (car (list-value--bounds-at-point))
                   (cdr (list-value--bounds-at-point))))
    (let ((step (if backward
                    #'previous-single-property-change
                  #'next-single-property-change))
          (limit (if backward (point-min) (point-max)))
          (position (point))
          (found nil))
      (while (and (not found) (/= position limit))
        (setq position (or (funcall step position 'list-value nil limit)
                           limit))
        (goto-char position)
        (when (list-value--thing thing)
          (setq found t)))
      (unless found
        (goto-char limit)))))

(defun list-value--forward-url (backward)
  "Move point past the URL at point, or back with BACKWARD."
  (list-value--forward 'url backward))

(defun list-value--forward-filename (backward)
  "Move point past the file name at point, or back with BACKWARD."
  (list-value--forward 'filename backward))

(defun list-value--install-things ()
  "Install the typed value providers of `thing-at-point'.
The function runs in the mode body of a table and of a detail
buffer, and it prepends its entries, so a mode of its own that adds a
provider does not lose it."
  (setq-local thing-at-point-provider-alist
              (append '((url . list-value--url-at-point)
                        (filename . list-value--filename-at-point))
                      thing-at-point-provider-alist))
  (setq-local bounds-of-thing-at-point-provider-alist
              (append '((url . list-value--bounds-of-url)
                        (filename . list-value--bounds-of-filename))
                      bounds-of-thing-at-point-provider-alist))
  (setq-local forward-thing-provider-alist
              (append '((url . list-value--forward-url)
                        (filename . list-value--forward-filename))
                      forward-thing-provider-alist)))

(provide 'list-mode-value)
;;; list-mode-value.el ends here
