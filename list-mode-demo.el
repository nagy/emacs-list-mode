;;; list-mode-demo.el --- Frame, window and buffer demo for list-mode -*- lexical-binding: t; -*-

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

;; Two demo tables of the library.
;;
;; `M-x list-demo' lists every frame, a frame expands into its
;; windows, and a window expands into the buffer that it displays.
;; Each cell reads its value through `map-elt', so no row type holds a
;; copy of an object.  A frame, a window and a buffer can die while the
;; table still prints the row that named them: such a row is stale.
;; The base dims a stale row and refuses to expand it, `g' reads the
;; tree again, and `auto-revert-mode' does that for you.
;;
;; The demo needs `map-extras', which teaches the `map.el' protocol to
;; frames, windows and buffers; builtin `map.el' covers none of the
;; three.  The dependency stays optional and out of the package
;; headers, the way `list-mode-evil' keeps evil out: the mode and the
;; command load the library and report it when it is missing.
;;
;; `M-x list-demo-showcase' tours the whole library without an optional
;; dependency.  The table prints four sample projects and sorts them
;; by name, by version or by size; `TAB' expands alpha at once and
;; delta after a moment, while gamma is stale and refuses every
;; command; a column declares a face, a row declares the faces of its
;; status cell, and the Tags cell is one `list-cell' run per tag.  The
;; rows carry mouse help and a mouse face, and `RET' opens the detail
;; buffer of a row, with the typed URL, path and timestamp values, the
;; sections, the counts, the folds and the value actions of the value
;; and detail layers.  `M-x list-demo-showcase-display' declares a
;; collection over the same four top-level rows, prompts for one with
;; completion and opens the detail buffer of the chosen row through
;; its `list-row-visit' method.
;;
;; Design notes for a change in this file:
;;
;; - Each level of the map demo answers its own keys.  A frame names
;;   itself under `name', a window names its buffer under `buffer', and
;;   a buffer names itself under `name' again, so one `:key' per column
;;   of `list-mode-columns' cannot serve all three.  The row therefore
;;   computes its cells from `map-elt' calls of its own level, and the
;;   column properties stay with the header, the fit and the sort.
;; - A key must stay unique in the whole table.  A window that shows a
;;   buffer does not own it, and two windows may show one buffer, so a
;;   child key carries the key of its parent; see `list-demo--child-key'.
;; - The rows wrap live objects, and it is the cell that changes when a
;;   window shows another buffer.  `list-mode-set-rows' finds no change
;;   in a list of wrappers around the same objects, so a refresh drops
;;   the cached children and reprints through `list-mode-reprint', as a
;;   map table of live objects always does.
;; - `window-list' answers the windows of a frame because `map-extras'
;;   gives a frame no key for them; the buffer of a window is a
;;   `map-elt'.
;; - A live object can die, and the row around it stays.  A stale row
;;   answers `list-row-stale-p', so the base dims it and refuses to
;;   expand it.  Its cells print the object itself when it is gone,
;;   because `map-elt' signals on a killed window and a dead row must
;;   still reach the table; a refresh reads the tree again and drops
;;   the rows whose objects went away.
;; - The Kind cell prints the type of the object and the Mode cell a
;;   symbol name, so the column vector declares the face of each one.
;;   The map demo paints nothing: the base reads the `:face' of a
;;   column and propertizes the text that it prints.
;; - The showcase rows hold a `list-demo-entry', a project or one of
;;   its releases, so every level answers the same cells and the same
;;   sorters.  The child rows of a project are releases of their own,
;;   and a release entry holds no tags, homepage, contributors, paths
;;   or releases, so one detail builder serves both with no flag.
;; - The detail map paints a value with the same helper that the table
;;   paints, so Name, Status and Tags look the same in both buffers.
;;   The detail buffer renders values and reads no column, so the
;;   `:face' of a column reaches the table alone.
;; - The slow project starts one timer from `list-row-children' and
;;   answers :pending, so the base prints the placeholder row until
;;   `list-mode-set-children' delivers the releases.  A row that
;;   already holds child rows starts no second timer.
;; - The showcase needs no `map-extras', because its rows wrap plain
;;   data.  Only the map demo loads the library.  Its collection offers
;;   the same top-level rows through completion and names the table
;;   command as its opener, so the demo exercises both operations of
;;   the collection layer with its existing rows.

;;; Code:

(require 'list-mode)
(require 'list-mode-collection)
(require 'list-mode-map)
(require 'list-mode-detail)
(require 'url-parse)

(cl-defstruct (list-demo-row (:include list-map-tree-row)
                             (:constructor list-demo-row-create))
  "Row of the demo table.
`list-map-row-object' holds the live frame, window or buffer, and
`list-map-tree-row-child-maker' answers the next level.")

(defun list-demo--ensure-map-extras ()
  "Load `map-extras', or signal a `user-error' that names it."
  (unless (require 'map-extras nil t)
    (user-error "The list-mode demo needs the `map-extras' library"))
  t)

;;; Cells

(defun list-demo--live-p (object)
  "Return non-nil when OBJECT is a live frame, window or buffer."
  (pcase (type-of object)
    ('frame (frame-live-p object))
    ('window (window-live-p object))
    ('buffer (buffer-live-p object))
    (_ t)))

(defun list-demo--shown-buffer (object)
  "Return the buffer that the window OBJECT shows, or nil."
  (and (windowp object) (window-live-p object)
       (map-elt object 'buffer)))

(defun list-demo--name (object)
  "Return the text that names OBJECT.
A window names the live buffer that it shows, because the `map.el'
protocol gives a window no name of its own.  An object that went
away prints its representation, because its row still reaches the
table."
  (cond
   ((windowp object)
    (let ((buffer (list-demo--shown-buffer object)))
      (if (buffer-live-p buffer)
          (buffer-name buffer)
        (format "%s" object))))
   ((not (list-demo--live-p object))
    (format "%s" object))
   (t (or (map-elt object 'name)
          (format "%s" object)))))

(defun list-demo--kind (object)
  "Return the text of the kind of OBJECT."
  (symbol-name (type-of object)))

(defun list-demo--mode (object)
  "Return the major mode of OBJECT, or of the buffer that it shows."
  (let ((buffer (if (windowp object)
                    (list-demo--shown-buffer object)
                  object)))
    (if (and (buffer-live-p buffer) (map-elt buffer 'major-mode))
        (symbol-name (map-elt buffer 'major-mode))
      "")))

(defun list-demo--detail (object)
  "Return the detail text of OBJECT.
A frame reports its size and whether it is selected, a window its
start and point, and a buffer its size and point.  An object that
went away reports nothing."
  (if (not (list-demo--live-p object))
      ""
    (pcase (type-of object)
      ('frame (format "%sx%s%s"
                      (map-elt object 'width)
                      (map-elt object 'height)
                      (if (map-elt object 'selected) ", selected" "")))
      ('window (format "start %s, point %s"
                       (map-elt object 'start)
                       (map-elt object 'point)))
      ('buffer (format "%s bytes, point %s"
                       (map-elt object 'size)
                       (map-elt object 'point)))
      (_ ""))))

(cl-defmethod list-row-cells ((row list-demo-row) _columns)
  "Return the cells of the demo row ROW.
The row reads the keys of its own level, because a frame, a window
and a buffer share no key that would name them all."
  (let ((object (list-map-row-object row)))
    (vector (list-demo--name object)
            (list-demo--kind object)
            (list-demo--mode object)
            (list-demo--detail object))))

(cl-defmethod list-row-stale-p ((row list-demo-row))
  "Return non-nil when the object behind ROW is gone.
A frame, a window and the buffer of a window can all die while the
table still prints the row that named them."
  (not (list-demo--live-p (list-map-row-object row))))

;;; Children

(defun list-demo--child-key (row object)
  "Return the key of ROW for the child OBJECT.
The key of the parent stays in front, so two windows that show one
buffer still key their buffer rows apart."
  (append (list-row-key row)
          (list (type-of object) object)))

(defun list-demo--row (key object child-maker)
  "Return a demo row of KEY over OBJECT with CHILD-MAKER.
CHILD-MAKER answers the child rows of the row, or nil for a leaf."
  (list-demo-row-create :key key
                        :object object
                        :expandable (and child-maker t)
                        :child-maker child-maker))

(defun list-demo--window-rows (row)
  "Return one demo row per window of the frame of ROW."
  (mapcar (lambda (window)
            (list-demo--row (list-demo--child-key row window)
                            window
                            #'list-demo--buffer-rows))
          (window-list (list-map-row-object row) 'no-minibuf)))

(defun list-demo--buffer-rows (row)
  "Return one demo row for the buffer that the window of ROW shows."
  (let ((buffer (map-elt (list-map-row-object row) 'buffer)))
    (if (buffer-live-p buffer)
        (list (list-demo--row (list-demo--child-key row buffer)
                              buffer
                              nil))
      nil)))

(defun list-demo--top-rows ()
  "Return one demo row per live frame."
  (mapcar (lambda (frame)
            (list-demo--row (list 'frame frame)
                            frame
                            #'list-demo--window-rows))
          (frame-list)))

;;; Visiting

(cl-defmethod list-row-visit ((row list-demo-row))
  "Select the frame or window of ROW, or show its buffer."
  (let ((object (list-map-row-object row)))
    (pcase (type-of object)
      ('frame (select-frame object)
              (select-window (frame-selected-window object)))
      ('window (select-window object))
      ('buffer (pop-to-buffer object)))))

;;; The mode and the command

(defun list-demo--refresh ()
  "Rebuild the demo table from the live frames, windows and buffers."
  (let ((rows (list-demo--top-rows)))
    (if (equal rows list-mode-rows)
        ;; The wrappers compare `equal' while the objects under them
        ;; changed, so `list-mode-set-rows' would print nothing.  Drop
        ;; the cached children and print the rows again.
        (progn
          (mapc #'list-mode-forget-children list-mode-rows)
          (list-mode-reprint))
      (list-mode-set-rows rows))))

;;;###autoload
(define-derived-mode list-demo-mode list-mode "List-Demo"
  "Demo table of the live frames, their windows and their buffers.

The cells come from the `map.el' protocol, which `map-extras'
teaches to frames, windows and buffers.  A frame expands into its
windows, a window expands into the buffer that it displays, and
`g' reads the tree again.  A row whose frame, window or buffer went
away is stale: the table dims it and refuses to expand it, and it
never refreshes itself.  Turn on `auto-revert-mode' to let the table
follow the live windows."
  :interactive nil
  (list-demo--ensure-map-extras)
  (setq-local list-mode-columns
              [("Object" 24 t)
               ("Kind" 8 t :face font-lock-type-face)
               ("Mode" 16 t :face font-lock-function-name-face)
               ("Detail" 0 nil)])
  (setq-local list-mode-refresh-function #'list-demo--refresh)
  (list-mode-init))

;;;###autoload
(defun list-demo ()
  "Show a map-backed table of the frames, windows and buffers.
A frame expands into its windows, a window into the buffer that it
displays.  The table needs `map-extras' on the load path, because
builtin `map.el' covers no frame, window or buffer."
  (interactive)
  (list-demo--ensure-map-extras)
  (let ((buffer (get-buffer-create "*list-demo*")))
    (with-current-buffer buffer
      (list-demo-mode)
      (list-demo--refresh))
    (pop-to-buffer buffer)))

;;; The showcase

(declare-function ts-parse "ts" (string))

(defface list-demo-project
  '((t :inherit bold))
  "Face for the name cell of a showcase project."
  :group 'list)

(defface list-demo-tag
  '((t :inherit font-lock-string-face))
  "Face for one tag run of a showcase row."
  :group 'list)

(defface list-demo-active
  '((t :inherit success))
  "Face for the status of an active showcase project."
  :group 'list)

(defface list-demo-retired
  '((t :inherit shadow))
  "Face for the status of a retired showcase project."
  :group 'list)

(defface list-demo-release
  '((t :inherit font-lock-constant-face))
  "Face for the status of a showcase release."
  :group 'list)

(cl-defstruct (list-demo-entry (:constructor list-demo-entry-create))
  "One sample project of the showcase table.
NAME, VERSION, SIZE, STATUS, TAGS, HOMEPAGE, UPDATED, DESCRIPTION,
CONTRIBUTORS, PATHS and RELEASES describe the project, and STALE
marks the data behind it as gone.  A release is an entry of its own
that holds none of the tags, the homepage and the sections."
  name
  version
  size
  status
  tags
  homepage
  updated
  description
  contributors
  paths
  releases
  stale)

(cl-defstruct (list-demo-showcase-row
               (:include list-row)
               (:constructor list-demo-showcase-row-create))
  "Row of the showcase table.
ENTRY is the `list-demo-entry' that the row prints, and SLOW marks
the project whose child rows arrive from a timer."
  entry
  slow)

;;; Showcase cells

(defun list-demo-showcase--status-face (status)
  "Return the face that paints STATUS, or nil."
  (pcase status
    ("active" 'list-demo-active)
    ("retired" 'list-demo-retired)
    ("release" 'list-demo-release)))

(defun list-demo-showcase--tags-cell (tags)
  "Return the Tags cell of TAGS as one run per tag."
  (let ((parts nil))
    (dolist (tag tags)
      (when parts
        (setq parts (append parts (list " · " nil))))
      (setq parts (append parts (list tag 'list-demo-tag))))
    (apply #'list-cell parts)))

(defun list-demo-showcase--name-cell (name)
  "Return NAME as a cell that carries the face of its column."
  (when name
    (list-cell name 'list-demo-project)))

(defun list-demo-showcase--status-cell (status)
  "Return STATUS as a cell that carries the face of its row."
  (when status
    (list-cell status (list-demo-showcase--status-face status))))

(cl-defmethod list-row-cells ((row list-demo-showcase-row) _columns)
  "Return the cells of the showcase row ROW."
  (let ((entry (list-demo-showcase-row-entry row)))
    (vector (list-demo-entry-name entry)
            (list-demo-entry-version entry)
            (if (numberp (list-demo-entry-size entry))
                (number-to-string (list-demo-entry-size entry))
              "")
            (list-demo-entry-status entry)
            (list-demo-showcase--tags-cell
             (list-demo-entry-tags entry)))))

(cl-defmethod list-row-cell-faces ((row list-demo-showcase-row))
  "Return the face of the status cell of ROW."
  (when-let* ((face (list-demo-showcase--status-face
                     (list-demo-entry-status
                      (list-demo-showcase-row-entry row)))))
    (list (cons "Status" face))))

(cl-defmethod list-row-help-echo ((_row list-demo-showcase-row))
  "Return the help text of a showcase line."
  "RET: details, TAB: releases, o: details in another window")

(cl-defmethod list-row-mouse-face ((_row list-demo-showcase-row))
  "Return the face that marks the name cell of a showcase row."
  'highlight)

(cl-defmethod list-row-stale-p ((row list-demo-showcase-row))
  "Return non-nil when the data behind ROW went away."
  (list-demo-entry-stale (list-demo-showcase-row-entry row)))

(cl-defmethod list-row-visit ((row list-demo-showcase-row))
  "Show the detail buffer of ROW."
  (list-detail-show row))

;;; Showcase details

(defun list-demo-showcase--details (entry)
  "Return the detail map of the sample ENTRY.
A field whose value is nil stays out, so one builder serves a
project and one of its releases."
  (let ((details nil))
    (cl-flet ((add (label value)
                (when value
                  (push (cons label value) details))))
      (add "Name" (list-demo-showcase--name-cell
                   (list-demo-entry-name entry)))
      (add "Version" (list-demo-entry-version entry))
      (add "Size" (when-let* ((size (list-demo-entry-size entry)))
                    (number-to-string size)))
      (add "Status" (list-demo-showcase--status-cell
                     (list-demo-entry-status entry)))
      (add "Homepage" (list-demo-entry-homepage entry))
      (add "Updated" (list-demo-entry-updated entry))
      (add "Tags" (when (list-demo-entry-tags entry)
                    (list-demo-showcase--tags-cell
                     (list-demo-entry-tags entry))))
      (add "Description" (list-demo-entry-description entry))
      (add "Contributors"
           (mapcar (lambda (name) (cons name nil))
                   (list-demo-entry-contributors entry)))
      (add "Paths" (list-demo-entry-paths entry))
      (add "Releases"
           (mapcar (lambda (release)
                     (cons (list-demo-entry-version release)
                           (list-demo-entry-updated release)))
                   (list-demo-entry-releases entry))))
    (nreverse details)))

(cl-defmethod list-row-details ((row list-demo-showcase-row))
  "Return the detail map of ROW."
  (list-demo-showcase--details (list-demo-showcase-row-entry row)))

;;; Showcase children

(defun list-demo-showcase--release-rows (row)
  "Return one showcase row per release of the project of ROW."
  (mapcar (lambda (release)
            (list-demo-showcase-row-create
             :key (format "%s/%s" (list-row-key row)
                          (list-demo-entry-version release))
             :entry release))
          (list-demo-entry-releases
           (list-demo-showcase-row-entry row))))

(cl-defmethod list-row-children ((row list-demo-showcase-row))
  "Return the release rows of ROW, or :pending after a timer.
A project answers its releases at once, the slow project answers
:pending after it starts one timer, and a row that already holds
child rows starts no second timer."
  (let ((stored (list-row-child-rows row)))
    (cond
     ((consp stored) stored)
     ((eq stored :pending) :pending)
     ((list-demo-showcase-row-slow row)
      (run-at-time 0.7 nil #'list-mode-set-children row
                   (list-demo-showcase--release-rows row))
      :pending)
     (t (list-demo-showcase--release-rows row)))))

;;; Showcase data

(defun list-demo-showcase--updated (string)
  "Return STRING as a timestamp when `ts' is available, else itself."
  (if (require 'ts nil t)
      (ts-parse string)
    string))

(defun list-demo-showcase--alpha ()
  "Return the sample entry of the alpha project."
  (list-demo-entry-create
   :name "alpha"
   :version "1.2.3"
   :size 1200
   :status "active"
   :tags '("web" "demo")
   :homepage (url-generic-parse-url "https://example.com/alpha")
   :updated (list-demo-showcase--updated "2026-01-02 03:04:05")
   :description "A web demo of the list-mode library."
   :contributors '("Ada" "Grace")
   :paths (list (cons "Directory"
                      (list-path-create
                       :path temporary-file-directory
                       :kind 'directory))
                (cons "File"
                      (list-path-create
                       :path (locate-library "list-mode")
                       :kind 'file))
                (cons "Missing"
                      (list-path-create
                       :path (expand-file-name
                              "list-demo-showcase-missing"
                              temporary-file-directory)
                       :kind 'missing)))
   :releases (list (list-demo-entry-create
                    :name "alpha"
                    :version "1.2.3"
                    :size 1200
                    :status "release"
                    :updated (list-demo-showcase--updated
                              "2026-01-02 03:04:05")
                    :description "Release 1.2.3 of alpha.")
                   (list-demo-entry-create
                    :name "alpha"
                    :version "1.1.0"
                    :size 900
                    :status "release"
                    :updated (list-demo-showcase--updated
                              "2025-11-20 10:00:00")
                    :description "Release 1.1.0 of alpha.")
                   (list-demo-entry-create
                    :name "alpha"
                    :version "1.0.0"
                    :size 500
                    :status "release"
                    :updated (list-demo-showcase--updated
                              "2025-10-01 09:00:00")
                    :description "Release 1.0.0 of alpha."))))

(defun list-demo-showcase--beta ()
  "Return the sample entry of the beta project."
  (list-demo-entry-create
   :name "beta"
   :version "0.9.1"
   :size 42
   :status "active"
   :tags '("cli")
   :homepage (url-generic-parse-url "https://example.com/beta")
   :updated (list-demo-showcase--updated "2025-12-10 09:00:00")
   :description "A small command line tool."))

(defun list-demo-showcase--delta ()
  "Return the sample entry of the delta project."
  (list-demo-entry-create
   :name "delta"
   :version "2.0.0"
   :size 2500
   :status "active"
   :tags '("async" "demo")
   :homepage (url-generic-parse-url "https://example.com/delta")
   :updated (list-demo-showcase--updated "2026-02-14 12:30:00")
   :description "A slow project whose releases arrive from a timer."
   :releases (list (list-demo-entry-create
                    :name "delta"
                    :version "2.0.0"
                    :size 2500
                    :status "release"
                    :updated (list-demo-showcase--updated
                              "2026-02-14 12:30:00")
                    :description "Release 2.0.0 of delta.")
                   (list-demo-entry-create
                    :name "delta"
                    :version "1.9.0"
                    :size 2000
                    :status "release"
                    :updated (list-demo-showcase--updated
                              "2025-12-24 18:00:00")
                    :description "Release 1.9.0 of delta."))))

(defun list-demo-showcase--gamma ()
  "Return the sample entry of the gamma project."
  (list-demo-entry-create
   :name "gamma"
   :version "0.1"
   :size 8
   :status "retired"
   :tags '("legacy")
   :updated (list-demo-showcase--updated "2024-06-01 08:00:00")
   :description "A retired project that stays as a stale row."
   :stale t))

(defun list-demo-showcase--project-row (entry &optional slow)
  "Return the table row of the project ENTRY, slow when SLOW."
  (list-demo-showcase-row-create
   :key (list-demo-entry-name entry)
   :entry entry
   :slow slow
   :expandable (and (or slow (list-demo-entry-releases entry)) t)))

(defun list-demo-showcase--rows ()
  "Return the top-level rows of the showcase table."
  (list (list-demo-showcase--project-row (list-demo-showcase--alpha))
        (list-demo-showcase--project-row (list-demo-showcase--beta))
        (list-demo-showcase--project-row (list-demo-showcase--delta) t)
        (list-demo-showcase--project-row (list-demo-showcase--gamma))))

(defun list-demo-showcase--collection ()
  "Return the collection of the showcase projects.
The collection offers the top-level rows of `list-demo-showcase'
through completion, labeled by project name and annotated with
version and status.  The default visit opens the detail buffer of a
project, and `list-demo-showcase' opens its table."
  (list-collection-create
   :name 'list-demo-showcase
   :rows (lambda (_context) (list-demo-showcase--rows))
   :label (lambda (row _context)
            (list-demo-entry-name
             (list-demo-showcase-row-entry row)))
   :annotation (lambda (row _context)
                 (let ((entry (list-demo-showcase-row-entry row)))
                   (format "  %s  %s"
                           (list-demo-entry-version entry)
                           (list-demo-entry-status entry))))
   :open (lambda (_context) (list-demo-showcase))))

;;; Showcase sorters

(defun list-demo-showcase--version-less (first second)
  "Return non-nil when the version of FIRST precedes that of SECOND."
  (version< (list-demo-entry-version
             (list-demo-showcase-row-entry first))
            (list-demo-entry-version
             (list-demo-showcase-row-entry second))))

(defun list-demo-showcase--size-less (first second)
  "Return non-nil when the size of FIRST is smaller than that of SECOND."
  (< (list-demo-entry-size (list-demo-showcase-row-entry first))
     (list-demo-entry-size (list-demo-showcase-row-entry second))))

;;; The showcase mode and command

(define-derived-mode list-demo-showcase-mode list-mode "List-Showcase"
  "Tour the features of `list-mode' in one table.

The table sorts by name, by version and by size, paints a column, a
status cell and a cell run, and carries mouse help.  TAB expands
alpha at once and delta after a moment, and gamma is stale, so the
base dims it and refuses every command.  RET opens the detail
buffer of the row, with the typed URL, path and timestamp values,
the sections, the counts, the folds and the value actions of the
detail layer.  The command `list-demo-showcase' opens the table."
  :interactive nil
  (setq-local list-mode-columns
              [("Name" 18 t :face list-demo-project)
               ("Version" 8 list-demo-showcase--version-less)
               ("Size" 6 list-demo-showcase--size-less :right-align t)
               ("Status" 9 t)
               ("Tags" 0 nil)])
  (setq-local list-mode-default-sort-key '("Name"))
  (list-mode-init))

;;;###autoload
(defun list-demo-showcase ()
  "Show a table that tours the features of `list-mode'.

The table sorts, expands a row at once and another after a moment,
dims a stale row, paints a column, a status cell and a run inside a
cell, and carries mouse help.  RET opens the detail buffer of the
row, with the typed values, sections, counts, folds and value
actions of the detail layer.  The table needs no optional library."
  (interactive)
  (let ((buffer (get-buffer-create "*list-demo-showcase*")))
    (with-current-buffer buffer
      (list-demo-showcase-mode)
      (list-mode-set-rows (list-demo-showcase--rows)))
    (pop-to-buffer buffer)))

;;;###autoload
(defun list-demo-showcase-display ()
  "Display one showcase project chosen with completion.
The candidates are the sample projects of `list-demo-showcase', and
the chosen project opens in the same detail buffer as its table row."
  (interactive)
  (list-collection-display (list-demo-showcase--collection)
                           "Showcase project: "))

(provide 'list-mode-demo)
;;; list-mode-demo.el ends here
