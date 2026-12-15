;;; list-mode-demo-test.el --- ERT tests for the frames, windows and buffers demo -*- lexical-binding: t; -*-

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

;; Tests for the demo tables.  The tests of `list-demo' need
;; `map-extras' on the load path, because builtin `map.el' covers none
;; of a frame, a window or a buffer, so they skip without it.  The
;; tests of `list-demo-showcase' and its collection command need no
;; optional library and never skip.
;;
;; The fixture is the running Emacs itself for the map demo, and the
;; sample projects of the showcase for the showcase tests.

;;; Code:

(require 'ert)
(require 'cl-lib)

(require 'list-mode-test-helper)
(require 'list-mode-demo)

(defun list-mode-demo-test--row (object &optional child-maker)
  "Return a demo row over OBJECT with CHILD-MAKER."
  (list-demo--row (list (type-of object) object) object child-maker))

(defun list-mode-demo-test--cells (object &optional child-maker)
  "Return the demo cells of OBJECT with CHILD-MAKER."
  (list-row-cells (list-mode-demo-test--row object child-maker) nil))

(defun list-mode-demo-test--dead-window ()
  "Return the printed row of a killed window, or nil."
  (cl-find-if (lambda (pair)
                (let ((object (list-map-row-object (car pair))))
                  (and (windowp object)
                       (not (window-live-p object)))))
              (list-mode-visible-rows)))

;;; Cells

(ert-deftest list-mode-demo-row-reads-a-frame ()
  "A frame row names the frame and reports its size."
  (skip-unless (require 'map-extras nil t))
  (let ((cells (list-mode-demo-test--cells (selected-frame))))
    (should (stringp (aref cells 0)))
    (should (equal "frame" (aref cells 1)))
    (should (equal "" (aref cells 2)))
    (should (string-match-p "^[0-9]+x[0-9]+" (aref cells 3)))))

(ert-deftest list-mode-demo-row-reads-a-window ()
  "A window row names the buffer that the window shows."
  (skip-unless (require 'map-extras nil t))
  (let* ((window (selected-window))
         (buffer (window-buffer window))
         (cells (list-mode-demo-test--cells window)))
    (should (equal (buffer-name buffer) (aref cells 0)))
    (should (equal "window" (aref cells 1)))
    (should (equal (symbol-name
                    (buffer-local-value 'major-mode buffer))
                   (aref cells 2)))
    (should (string-match-p "^start " (aref cells 3)))))

(ert-deftest list-mode-demo-row-reads-a-buffer ()
  "A buffer row names the buffer and reports its mode and size."
  (skip-unless (require 'map-extras nil t))
  (with-temp-buffer
    (rename-buffer " *list-mode-demo-test*" t)
    (let ((cells (list-mode-demo-test--cells (current-buffer))))
      (should (equal (buffer-name) (aref cells 0)))
      (should (equal "buffer" (aref cells 1)))
      (should (equal "fundamental-mode" (aref cells 2)))
      (should (string-match-p "bytes" (aref cells 3))))))

;;; Faces

(ert-deftest list-mode-demo-declares-the-kind-and-mode-faces ()
  "The demo declares the faces of its Kind and Mode columns."
  (skip-unless (require 'map-extras nil t))
  (with-temp-buffer
    (list-demo-mode)
    (should-not (plist-get (nthcdr 3 (aref list-mode-columns 0)) :face))
    (should (eq 'font-lock-type-face
                (plist-get (nthcdr 3 (aref list-mode-columns 1)) :face)))
    (should (eq 'font-lock-function-name-face
                (plist-get (nthcdr 3 (aref list-mode-columns 2)) :face)))))

(ert-deftest list-mode-demo-paints-the-kind-and-mode-cells ()
  "The demo table prints the kind and the mode in their faces."
  (skip-unless (require 'map-extras nil t))
  (with-temp-buffer
    (rename-buffer " *list-mode-demo-kind*" t)
    (list-demo-mode)
    (list-mode-set-rows
     (list (list-demo--row (list 'buffer (current-buffer))
                           (current-buffer) nil)))
    (goto-char (point-min))
    (should (search-forward "buffer" nil t))
    (should (eq 'font-lock-type-face
                (get-text-property (1- (point)) 'face)))
    (goto-char (point-min))
    (should (search-forward "list-demo-mode" nil t))
    (should (eq 'font-lock-function-name-face
                (get-text-property (1- (point)) 'face)))))

;;; Children

(ert-deftest list-mode-demo-frame-expands-into-its-windows ()
  "A frame row answers one row per window of the frame."
  (skip-unless (require 'map-extras nil t))
  (let* ((frame (selected-frame))
         (row (list-mode-demo-test--row frame #'list-demo--window-rows))
         (children (list-row-children row)))
    (should (= (length children)
               (length (window-list frame 'no-minibuf))))
    (should (cl-every (lambda (child)
                        (windowp (list-map-row-object child)))
                      children))
    (should (= (length children)
               (length (delete-dups (mapcar #'list-row-key children)))))))

(ert-deftest list-mode-demo-window-expands-into-its-buffer ()
  "A window row answers one row for the buffer that it shows."
  (skip-unless (require 'map-extras nil t))
  (let* ((window (selected-window))
         (row (list-mode-demo-test--row window #'list-demo--buffer-rows))
         (children (list-row-children row)))
    (should (= 1 (length children)))
    (should (eq (window-buffer window)
                (list-map-row-object (car children))))
    (should-not (list-row-expandable-p (car children)))))

(ert-deftest list-mode-demo-keys-two-windows-apart-on-one-buffer ()
  "Two windows that show one buffer keep their buffer rows apart."
  (skip-unless (require 'map-extras nil t))
  (let* ((window (selected-window))
         (new (split-window window nil 'below))
         (frame-row (list-mode-demo-test--row (selected-frame)
                                              #'list-demo--window-rows)))
    (unwind-protect
        (let* ((window-rows (list-row-children frame-row))
               (window-keys (mapcar #'list-row-key window-rows))
               (buffer-keys (mapcar (lambda (window-row)
                                      (list-row-key
                                       (car (list-row-children window-row))))
                                    window-rows)))
          (should (= 2 (length window-rows)))
          (should (= 2 (length (delete-dups (copy-sequence window-keys)))))
          (should (= 2 (length (delete-dups (copy-sequence buffer-keys))))))
      (delete-window new))))

;;; The table

(ert-deftest list-mode-demo-prints-and-expands ()
  "The demo mode prints a frame and expands it into its windows."
  (skip-unless (require 'map-extras nil t))
  (with-temp-buffer
    (list-demo-mode)
    (list-mode-set-rows (list-demo--top-rows))
    (goto-char (point-min))
    (should (equal (length (frame-list))
                   (length (list-mode-visible-rows))))
    (should (equal "frame"
                   (aref (list-row-cells
                          (caar (list-mode-visible-rows)) nil)
                         1)))
    (list-mode-toggle-row)
    (should (= (length (list-mode-visible-rows))
               (+ (length (frame-list))
                  (length (window-list (selected-frame) 'no-minibuf)))))
    (should (equal '(0 1)
                   (delete-dups (list-mode-test--visible-depths))))))

(ert-deftest list-mode-demo-refresh-shows-a-new-window ()
  "A refresh reads the live windows under an expanded frame."
  (skip-unless (require 'map-extras nil t))
  (with-temp-buffer
    (list-demo-mode)
    (list-mode-set-rows (list-demo--top-rows))
    (goto-char (point-min))
    (list-mode-toggle-row)
    (let ((before (length (list-mode-visible-rows)))
          (new (split-window (selected-window) nil 'below)))
      (unwind-protect
          (progn
            (list-demo--refresh)
            (should (= (1+ before) (length (list-mode-visible-rows))))
            (should (list-row-expanded (caar (list-mode-visible-rows)))))
        (delete-window new)))))

;;; Staleness

(ert-deftest list-mode-demo-row-goes-stale-with-its-window ()
  "A row over a killed window is stale and still prints its cells."
  (skip-unless (require 'map-extras nil t))
  (let ((window (split-window (selected-window) nil 'below)))
    (delete-window window)
    (should-not (window-live-p window))
    (let* ((row (list-mode-demo-test--row window #'list-demo--buffer-rows))
           (cells (list-row-cells row nil)))
      (should (list-row-stale-p row))
      (should-not (list-row-expandable-p row))
      (should (stringp (aref cells 0)))
      (should (equal "window" (aref cells 1)))
      (should (equal "" (aref cells 2)))
      (should (equal "" (aref cells 3))))))

(ert-deftest list-mode-demo-stale-row-names-the-refresh ()
  "A toggle on the row of a killed window names the refresh."
  (skip-unless (require 'map-extras nil t))
  (with-temp-buffer
    (list-demo-mode)
    (list-mode-set-rows (list-demo--top-rows))
    (goto-char (point-min))
    (list-mode-toggle-row)
    (let ((window (split-window (selected-window) nil 'below)))
      (unwind-protect
          (progn
            (list-demo--refresh)
            (delete-window window)
            (let ((dead (list-mode-demo-test--dead-window)))
              (should dead)
              (should (list-mode-test--goto-row (list-row-key (car dead))))
              (let ((error (should-error (list-mode-toggle-row)
                                         :type 'user-error)))
                (should (string-match-p "out of date" (cadr error))))))
        (when (window-live-p window)
          (delete-window window))))))

(ert-deftest list-mode-demo-refresh-drops-a-dead-window-row ()
  "A refresh reads the live windows and drops the row of a killed one."
  (skip-unless (require 'map-extras nil t))
  (with-temp-buffer
    (list-demo-mode)
    (list-mode-set-rows (list-demo--top-rows))
    (goto-char (point-min))
    (list-mode-toggle-row)
    (let ((window (split-window (selected-window) nil 'below)))
      (unwind-protect
          (progn
            (list-demo--refresh)
            (let ((before (length (list-mode-visible-rows))))
              (delete-window window)
              (should (list-mode-demo-test--dead-window))
              (list-demo--refresh)
              (should-not (list-mode-demo-test--dead-window))
              (should (= (1- before) (length (list-mode-visible-rows))))))
        (when (window-live-p window)
          (delete-window window))))))

(ert-deftest list-mode-demo-revert-keeps-point-above-a-dead-row ()
  "A refresh that drops the row at point keeps point on its ancestor."
  (skip-unless (require 'map-extras nil t))
  (with-temp-buffer
    (list-demo-mode)
    (list-mode-set-rows (list-demo--top-rows))
    (goto-char (point-min))
    (list-mode-toggle-row)
    (let ((window (split-window (selected-window) nil 'below)))
      (unwind-protect
          (progn
            (list-demo--refresh)
            (delete-window window)
            (let ((dead (list-mode-demo-test--dead-window)))
              (should dead)
              (should (list-mode-test--goto-row (list-row-key (car dead))))
              (revert-buffer)
              (should (equal (list 'frame (selected-frame))
                             (list-mode-key-at-point)))))
        (when (window-live-p window)
          (delete-window window))))))

;;; Visiting

(ert-deftest list-mode-demo-visits-what-a-row-stands-for ()
  "A row selects its frame or window, or shows its buffer."
  (skip-unless (require 'map-extras nil t))
  (let ((frame (selected-frame))
        (window (selected-window))
        (buffer (get-buffer-create " *list-mode-demo-visit*")))
    (unwind-protect
        (let (visited)
          (cl-letf (((symbol-function 'select-frame)
                     (lambda (object &rest _)
                       (push (cons 'frame object) visited)))
                    ((symbol-function 'select-window)
                     (lambda (object &rest _)
                       (push (cons 'window object) visited)))
                    ((symbol-function 'pop-to-buffer)
                     (lambda (object &rest _)
                       (push (cons 'buffer object) visited))))
            (list-row-visit (list-mode-demo-test--row frame))
            (list-row-visit (list-mode-demo-test--row window))
            (list-row-visit (list-mode-demo-test--row buffer)))
          (should (equal (list (cons 'buffer buffer)
                               (cons 'window (frame-selected-window frame))
                               (cons 'window window)
                               (cons 'frame frame))
                         visited)))
      (kill-buffer buffer))))

(defun list-mode-demo-test--showcase (name)
  "Return the showcase row whose entry is named NAME."
  (cl-find name (list-demo-showcase--rows)
           :key (lambda (row)
                  (list-demo-entry-name
                   (list-demo-showcase-row-entry row)))
           :test #'equal))

(defun list-mode-demo-test--showcase-column (index)
  "Return column INDEX of the columns of the showcase mode."
  (with-temp-buffer
    (list-demo-showcase-mode)
    (aref list-mode-columns index)))

(ert-deftest list-mode-demo-showcase-prints-the-alpha-cells ()
  "The alpha row prints its cells, its tag runs and its status face."
  (let* ((row (list-mode-demo-test--showcase "alpha"))
         (cells (list-row-cells row nil))
         (tags (aref cells 4)))
    (should (equal "alpha" (aref cells 0)))
    (should (equal "1.2.3" (aref cells 1)))
    (should (equal "1200" (aref cells 2)))
    (should (equal "active" (aref cells 3)))
    (should (equal "web · demo" (substring-no-properties tags)))
    (should (eq 'list-demo-tag (get-text-property 0 'face tags)))
    (should (equal '(("Status" . list-demo-active))
                   (list-row-cell-faces row)))
    (should (equal "RET: details, TAB: releases, o: details in another window"
                   (list-row-help-echo row)))
    (should (eq 'highlight (list-row-mouse-face row)))))

(ert-deftest list-mode-demo-showcase-answers-typed-details ()
  "The alpha details carry a URL, the paths, the sections and the tags."
  (let* ((row (list-mode-demo-test--showcase "alpha"))
         (details (list-row-details row))
         (name (cdr (assoc "Name" details)))
         (status (cdr (assoc "Status" details)))
         (homepage (cdr (assoc "Homepage" details)))
         (paths (cdr (assoc "Paths" details)))
         (contributors (cdr (assoc "Contributors" details)))
         (releases (cdr (assoc "Releases" details)))
         (tags (cdr (assoc "Tags" details))))
    (should (equal "alpha" (substring-no-properties name)))
    (should (eq 'list-demo-project (get-text-property 0 'face name)))
    (should (equal "active" (substring-no-properties status)))
    (should (eq 'list-demo-active (get-text-property 0 'face status)))
    (should (eq 'url (type-of homepage)))
    (should (eq 'list-value-link
                (get-text-property 0 'face (list-value-text homepage))))
    (should (list-detail-map-p paths))
    (should (= 3 (length (list-detail-keys paths))))
    (should (eq 'list-value-directory
                (get-text-property 0 'face
                                   (list-value-text
                                    (cdr (assoc "Directory" paths))))))
    (should-not (get-text-property 0 'face
                                  (list-value-text
                                   (cdr (assoc "File" paths)))))
    (should (eq 'list-value-missing
                (get-text-property 0 'face
                                   (list-value-text
                                    (cdr (assoc "Missing" paths))))))
    (should (list-detail-map-p contributors))
    (should (list-detail-map-p releases))
    (should (equal "web · demo" (substring-no-properties tags)))
    (should (eq 'list-demo-tag (get-text-property 0 'face tags)))
    (should-not (list-detail-map-p tags))))

(ert-deftest list-mode-demo-showcase-visits-the-details ()
  "RET on the alpha row opens the detail buffer of the row."
  (let ((row (list-mode-demo-test--showcase "alpha"))
        (shown nil))
    (unwind-protect
        (progn
          (cl-letf (((symbol-function 'pop-to-buffer)
                     (lambda (buffer &rest _) (setq shown buffer))))
            (list-row-visit row))
          (should (buffer-live-p shown))
          (with-current-buffer shown
            (should (derived-mode-p 'list-detail-mode))
            (goto-char (point-min))
            (should (looking-at-p "Name: +alpha"))
            (search-forward "active")
            (should (eq 'list-demo-active
                        (get-text-property (1- (point)) 'face)))
            (goto-char (point-min))
            (search-forward "web · demo")
            (should (eq 'list-demo-tag
                        (get-text-property (1- (point)) 'face)))))
      (when (buffer-live-p shown)
        (kill-buffer shown)))))

(ert-deftest list-mode-demo-showcase-expands-at-once-and-later ()
  "Alpha answers three release rows and delta starts a fetch."
  (let* ((alpha (list-mode-demo-test--showcase "alpha"))
         (delta (list-mode-demo-test--showcase "delta"))
         (children (list-row-children alpha)))
    (should (= 3 (length children)))
    (should (cl-every #'list-demo-showcase-row-p children))
    (should (= 3 (length (delete-dups (mapcar #'list-row-key children)))))
    (should (eq :pending (list-row-children delta)))))

(ert-deftest list-mode-demo-showcase-dims-a-stale-row ()
  "Gamma is stale, cannot expand and refuses its details."
  (let ((gamma (list-mode-demo-test--showcase "gamma")))
    (should (list-row-stale-p gamma))
    (should-not (list-row-expandable-p gamma))
    (should-error (list-detail-show gamma) :type 'user-error)))

(ert-deftest list-mode-demo-showcase-sorts-by-version-and-size ()
  "The version and size columns order two rows."
  (let* ((alpha (list-mode-demo-test--showcase "alpha"))
         (beta (list-mode-demo-test--showcase "beta"))
         (version (nth 2 (list-mode-demo-test--showcase-column 1)))
         (size (nth 2 (list-mode-demo-test--showcase-column 2))))
    (should (funcall version beta alpha))
    (should-not (funcall version alpha beta))
    (should (funcall size beta alpha))
    (should-not (funcall size alpha beta))))

(ert-deftest list-mode-demo-showcase-opens-a-table ()
  "The command opens the showcase buffer with four top-level rows."
  (let ((shown nil))
    (unwind-protect
        (progn
          (cl-letf (((symbol-function 'pop-to-buffer)
                     (lambda (buffer &rest _) (setq shown buffer))))
            (list-demo-showcase))
          (should (buffer-live-p shown))
          (should (equal "*list-demo-showcase*" (buffer-name shown)))
          (with-current-buffer shown
            (should (eq major-mode 'list-demo-showcase-mode))
            (should (= 4 (length list-mode-rows)))
            (should (equal '("alpha" "beta" "delta" "gamma")
                           (list-mode-test--visible-keys)))))
      (when (buffer-live-p shown)
        (kill-buffer shown)))))

(ert-deftest list-mode-demo-showcase-collection-lists-projects ()
  "The showcase collection names its four sample projects."
  (let* ((collection (list-demo-showcase--collection))
         (choices (list-collection-choices collection))
         (table (list-collection-completion-table collection))
         (entries (cdr (funcall table "" nil 'metadata))))
    (should (equal '("alpha" "beta" "delta" "gamma")
                   (mapcar #'car choices)))
    (should (equal "  1.2.3  active"
                   (funcall (alist-get 'annotation-function entries)
                            "alpha")))))

(ert-deftest list-mode-demo-showcase-display-opens-a-detail ()
  "The showcase completion command opens the chosen project detail."
  (let ((buffer nil)
        (old (get-buffer "*list-detail beta*")))
    (when old
      (kill-buffer old))
    (unwind-protect
        (progn
          (cl-letf (((symbol-function 'completing-read)
                     (lambda (&rest _arguments) "beta"))
                    ((symbol-function 'pop-to-buffer)
                     (lambda (shown &rest _arguments)
                       (setq buffer shown))))
            (list-demo-showcase-display))
          (should (buffer-live-p buffer))
          (should (equal "*list-detail beta*" (buffer-name buffer)))
          (with-current-buffer buffer
            (should (eq major-mode 'list-detail-mode))
            (should (equal "beta"
                           (list-demo-entry-name
                            (list-demo-showcase-row-entry
                             list-detail-row))))))
      (when (buffer-live-p buffer)
        (kill-buffer buffer)))))

(provide 'list-mode-demo-test)
;;; list-mode-demo-test.el ends here
