;;; list-mode-value-test.el --- ERT tests for the typed values -*- lexical-binding: t; -*-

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

;; Tests for the typed values: the text of the primitive types, the
;; joined sequence, the cell cons that passes through, the URL and the
;; path that keep their real value under shortened text, the
;; `thing-at-point' providers and the optional timestamp layer.

;;; Code:

(require 'cl-lib)
(require 'ert)
(require 'url-parse)

(require 'list-mode-value)

(defmacro list-mode-value-test--without-shorteners (&rest body)
  "Run BODY with the optional URL and path shorteners off."
  (declare (indent 0) (debug t))
  `(cl-letf (((symbol-function 'buffer-url-pretty-print) nil)
             ((symbol-function 'tired-shorten-path) nil))
     ,@body))

(defmacro list-mode-value-test--with-text (text &rest body)
  "Insert TEXT in a fresh buffer, install the providers and run BODY."
  (declare (indent 1) (debug t))
  `(with-temp-buffer
     (insert ,text)
     (list-value--install-things)
     (goto-char (point-min))
     ,@body))

;;; Text

(ert-deftest list-mode-value-text-primitives ()
  "The primitive types answer their plain text."
  (should (equal "" (list-value-text nil)))
  (should (equal "alpha" (list-value-text "alpha")))
  (should (equal "3" (list-value-text 3)))
  (should (equal "1.5" (list-value-text 1.5)))
  (should (equal "true" (list-value-text t)))
  (should (equal "alpha" (list-value-text 'alpha))))

(ert-deftest list-mode-value-text-paints-a-keyword ()
  "A keyword takes the builtin face, as Emacs Lisp mode paints it."
  (let ((text (list-value-text :alpha)))
    (should (equal ":alpha" (substring-no-properties text)))
    (should (eq 'font-lock-builtin-face
                (get-text-property 0 'face text)))
    (should-not (get-text-property 0 'face (list-value-text 'alpha)))))

(ert-deftest list-mode-value-text-joins-a-sequence ()
  "A list and a vector render each element and join them."
  (should (equal "a, 2, true"
                 (list-value-text (list "a" 2 t))))
  (should (equal "a, 2"
                 (list-value-text (vector "a" 2)))))

(ert-deftest list-mode-value-text-passes-a-cell-cons ()
  "A cons of text and properties passes through for the printer."
  (let ((cell '("alpha" face bold)))
    (should (equal cell (list-value-text cell))))
  (should (equal '("alpha" face bold)
                 (list-value-text '("alpha" face bold)))))

(ert-deftest list-mode-value-text-renders-a-one-element-list ()
  "A one-element list is a sequence and not a propertyless cell."
  (should (equal "ui" (list-value-text (list "ui")))))

(ert-deftest list-mode-value-text-joins-a-cell-element ()
  "An element that renders as a cell joins as its propertized text."
  (let ((text (list-value-text (list '("alpha" face bold) "beta"))))
    (should (equal "alpha, beta" (substring-no-properties text)))
    (should (eq 'bold (get-text-property 0 'face text))))
  (let ((text (list-value-text (vector '("alpha" face bold)))))
    (should (equal "alpha" (substring-no-properties text)))
    (should (eq 'bold (get-text-property 0 'face text)))))

(ert-deftest list-mode-value-text-formats-an-unknown-value ()
  "A value without a method answers its `format' text."
  (should (string-prefix-p "#s(hash-table"
                           (list-value-text (make-hash-table))))
  (should (equal (buffer-name)
                 (list-value-text (current-buffer)))))

(ert-deftest list-mode-value-section-defaults-to-nil ()
  "A value that names no section leaves a leaf on the key path."
  (should-not (list-value-section nil))
  (should-not (list-value-section "alpha"))
  (should-not (list-value-section (list-link-create
                                   :text "a" :action #'ignore))))

(ert-deftest list-mode-value-text-keeps-its-string-properties ()
  "A string answers itself, with the properties of its mode."
  (let ((text (propertize "alpha" 'face 'bold)))
    (should (equal text (list-value-text text)))
    (should (eq 'bold (get-text-property 0 'face
                                         (list-value-text text))))))

;;; Type layers

(defun list-mode-value-test--unload-layer (feature)
  "Unload FEATURE and forget the method that its layer installed.
`unload-feature' removes the method from the generic but leaves the
dispatcher that cached it, so a suite that rendered a value of the
type first would reuse the method and never load the layer again."
  (when (featurep feature)
    (unload-feature feature t))
  (let ((generic (cl-generic-ensure-function 'list-value-text 'noerror)))
    (when generic
      (defalias 'list-value-text (cl--generic-make-function generic)))))

(ert-deftest list-mode-value-loads-the-url-layer-on-demand ()
  "The URL layer loads on the first URL and not at the load of the base."
  (unwind-protect
      (progn
        (list-mode-value-test--unload-layer 'list-mode-url)
        (should-not (featurep 'list-mode-url))
        (should (equal "https://example.com/"
                       (list-value-text
                        (url-generic-parse-url "https://example.com/"))))
        (should (featurep 'list-mode-url)))
    (require 'list-mode-url)))

(ert-deftest list-mode-value-ts-feature-remains-available ()
  "The compatibility timestamp feature loads the core value layer."
  (require 'list-mode-ts)
  (should (featurep 'list-mode-ts)))

;;; URLs

(ert-deftest list-mode-value-url-text-keeps-the-value ()
  "The text of a URL names the URL behind it and paints as a link."
  (list-mode-value-test--without-shorteners
   (let* ((url (url-generic-parse-url "https://example.com/a?b=1"))
          (text (list-value-text url)))
     (should (equal "https://example.com/a?b=1" text))
     (should (eq url (get-text-property 0 'list-value text)))
     (should (eq 'list-value-link (get-text-property 0 'face text))))))

(ert-deftest list-mode-value-url-shortens-with-buffer-url ()
  "The URL text uses the buffer-url label and keeps the real URL."
  (let ((url (url-generic-parse-url "https://example.com/a?b=1")))
    (cl-letf (((symbol-function 'buffer-url-pretty-print)
               (lambda (_url) "example.com")))
      (let ((text (list-value-text url)))
        (should (equal "example.com" text))
        (should (eq url (get-text-property 0 'list-value text)))
        (should (equal "https://example.com/a?b=1"
                       (cdr (assq 'url (list-value-things url)))))))))

(ert-deftest list-mode-value-url-things ()
  "A URL answers the `url' thing."
  (should (equal '((url . "https://example.com/"))
                 (list-value-things
                  (url-generic-parse-url "https://example.com/")))))

(ert-deftest list-mode-value-url-visits ()
  "The visit action of a URL browses it."
  (let ((opened nil)
        (url (url-generic-parse-url "https://example.com/a")))
    (cl-letf (((symbol-function 'browse-url)
               (lambda (target) (setq opened target))))
      (list-value-visit url))
    (should (equal "https://example.com/a" opened))))

(ert-deftest list-mode-value-url-at-point ()
  "`thing-at-point' answers the URL of the text at point."
  (let ((text (list-value-text
               (url-generic-parse-url "https://example.com/a"))))
    (list-mode-value-test--with-text text
      (goto-char (+ (point-min) 3))
      (should (equal "https://example.com/a" (thing-at-point 'url)))
      (should (equal (cons (point-min) (point-max))
                     (bounds-of-thing-at-point 'url))))))

;;; Paths

(ert-deftest list-mode-value-path-text ()
  "The text of a path keeps its name and appends the position."
  (list-mode-value-test--without-shorteners
   (let ((text (list-value-text (list-path-create :path "/nonexistent/list-mode"
                                                  :line 7 :column 3))))
     (should (equal "/nonexistent/list-mode:7:3" text))
     (should (list-path-p (get-text-property 0 'list-value text)))
     (should (eq 'list-value-missing (get-text-property 0 'face text))))))

(ert-deftest list-mode-value-path-shortens-with-tired ()
  "The path text uses the tired rule and keeps the real path."
  (list-mode-value-test--without-shorteners
   (let ((seen nil))
     (cl-letf (((symbol-function 'tired-shorten-path)
                (lambda (path)
                  (setq seen path)
                  (if (string-match-p "nix/store" path) "store:thing" path))))
       (let* ((path "/nix/store/abcdef-list-mode")
              (text (list-value-text (list-path-create :path path))))
         (should (equal "store:thing" text))
         (should (equal path seen))
         (should (equal path
                        (list-path-path
                         (get-text-property 0 'list-value text)))))))))

(ert-deftest list-mode-value-path-passes-the-absolute-name-to-tired ()
  "Tired reads the absolute path before any abbreviation."
  (list-mode-value-test--without-shorteners
   (let ((home-path (expand-file-name "~/project")))
     (cl-letf (((symbol-function 'tired-shorten-path)
                (lambda (path)
                  (if (string-prefix-p (expand-file-name "~") path)
                      "~/short"
                    path))))
       (should (equal "~/short"
                      (list-value-text
                       (list-path-create :path home-path))))))))

(ert-deftest list-mode-value-path-directory-face ()
  "A directory paints in the face that inherits the Dired one."
  (let ((text (list-value-text (list-path-create
                                :path temporary-file-directory))))
    (should (eq 'list-value-directory (get-text-property 0 'face text)))
    (should (facep 'list-value-directory))))

(ert-deftest list-mode-value-path-file-face ()
  "A file that exists keeps the face of its column."
  (let ((file (make-temp-file "list-mode-value-test")))
    (unwind-protect
        (let ((text (list-value-text (list-path-create :path file))))
          (should-not (get-text-property 0 'face text)))
      (delete-file file))))

(ert-deftest list-mode-value-path-missing-face ()
  "A path that no file holds paints in the face that inherits error."
  (let ((text (list-value-text (list-path-create
                                :path "/nonexistent/list-mode"))))
    (should (eq 'list-value-missing (get-text-property 0 'face text)))
    (should (facep 'list-value-missing))))

(ert-deftest list-mode-value-path-kind-skips-the-file-system ()
  "An explicit kind answers without a stat."
  (let ((text (list-value-text (list-path-create
                                :path "/nonexistent/list-mode"
                                :kind 'directory))))
    (should (eq 'list-value-directory (get-text-property 0 'face text))))
  (let ((text (list-value-text (list-path-create
                                :path temporary-file-directory
                                :kind 'missing))))
    (should (eq 'list-value-missing (get-text-property 0 'face text)))))

(ert-deftest list-mode-value-path-things ()
  "A path answers the `filename' thing."
  (should (equal '((filename . "/tmp/a"))
                 (list-value-things (list-path-create :path "/tmp/a")))))

(ert-deftest list-mode-value-path-visits ()
  "The visit action of a path opens its file at the position."
  (let ((opened nil)
        (line nil))
    (cl-letf (((symbol-function 'find-file)
               (lambda (file) (setq opened file))))
      (with-temp-buffer
        (insert "\n\n")
        (list-value-visit (list-path-create :path "/tmp/a" :line 3))
        (setq line (line-number-at-pos))))
    (should (equal "/tmp/a" opened))
    (should (= 3 line))))

(ert-deftest list-mode-value-filename-at-point ()
  "`thing-at-point' answers the file name of the text at point."
  (let ((text (list-value-text (list-path-create :path "/tmp/a"))))
    (list-mode-value-test--with-text text
      (goto-char (point-min))
      (should (equal "/tmp/a" (thing-at-point 'filename))))))

(ert-deftest list-mode-value-forward-thing ()
  "The motion provider walks the values of a line."
  (let ((text (concat "before "
                      (list-value-text
                       (url-generic-parse-url "https://a.example/"))
                      " and "
                      (list-value-text
                       (url-generic-parse-url "https://b.example/"))
                      " after")))
    (list-mode-value-test--with-text text
      (search-forward "https")
      (forward-thing 'url)
      (should (looking-at-p " and "))
      (forward-thing 'url)
      (should (looking-at-p "https://b"))
      (forward-thing 'url)
      (should (looking-at-p " after"))
      (goto-char (point-min))
      (forward-thing 'filename)
      (should (eobp)))))

;;; Links

(ert-deftest list-mode-value-link-text ()
  "A link prints its text with the value and the link properties."
  (let* ((called nil)
         (link (list-link-create
                :text "open"
                :action (lambda () (setq called t))))
         (text (list-value-text link)))
    (should (equal "open" text))
    (should (eq link (get-text-property 0 'list-value text)))
    (should (eq 'link (get-text-property 0 'face text)))
    (should (eq 'highlight (get-text-property 0 'mouse-face text)))
    (should (eq t (get-text-property 0 'follow-link text)))
    (list-value-visit link)
    (should called)))

(ert-deftest list-mode-value-link-keeps-face-and-help ()
  "A link keeps its own face and carries its help text."
  (let* ((link (list-link-create
                :text (propertize "open" 'face 'bold)
                :action #'ignore
                :help "Open the thing"))
         (text (list-value-text link)))
    (should (eq 'bold (get-text-property 0 'face text)))
    (should (equal "Open the thing"
                   (get-text-property 0 'help-echo text)))))

(ert-deftest list-mode-value-link-paints-unfaced-runs ()
  "A link paints only the runs whose text names no face."
  (let* ((link (list-link-create
                :text (concat "a" (propertize "b" 'face 'bold))
                :action #'ignore))
         (text (list-value-text link)))
    (should (eq 'link (get-text-property 0 'face text)))
    (should (eq 'bold (get-text-property 1 'face text)))))

(ert-deftest list-mode-value-link-keeps-a-font-lock-face-run ()
  "A link leaves a run that carries only `font-lock-face' alone."
  (let* ((link (list-link-create
                :text (propertize "open" 'font-lock-face 'bold)
                :action #'ignore))
         (text (list-value-text link)))
    (should (eq 'bold (get-text-property 0 'font-lock-face text)))
    (should-not (get-text-property 0 'face text))))

;;; Timestamps

(ert-deftest list-mode-value-ts-text ()
  "A `ts' timestamp prints as its formatted date."
  (let* ((stamp (ts-parse "2026-01-02 03:04:05"))
         (expected (format-time-string "%Y-%m-%d %H:%M:%S %z"
                                       (ts-unix stamp)))
         (text (list-value-text stamp)))
    (should (equal expected text))
    (should (string-prefix-p "2026-01-02 03:04:05 " text))
    (should (eq stamp (get-text-property 0 'list-value text)))
    (should (eq 'list-value-time (get-text-property 0 'face text)))))

(ert-deftest list-mode-value-time-text ()
  "A `list-time' value formats through `list-format-time'."
  (let ((text (list-value-text (list-time-create :time 0))))
    (should (equal (format-time-string list-time-default-format 0)
                   (substring-no-properties text)))
    (should (eq 'list-value-time (get-text-property 0 'face text))))
  (let* ((value (list-time-create :time 0 :format "%Y-%m-%d" :zone t
                                  :face 'bold :help "epoch"))
         (text (list-value-text value)))
    (should (equal "1970-01-01" (substring-no-properties text)))
    (should (eq 'bold (get-text-property 0 'face text)))
    (should (equal "epoch" (get-text-property 0 'help-echo text)))
    (should (eq value (get-text-property 0 'list-value text))))
  (let* ((stamp (ts-parse "2026-01-02 03:04:05"))
         (text (list-value-text
                (list-time-create :time stamp :format "%Y-%m-%d"))))
    (should (equal "2026-01-02" (substring-no-properties text)))))

(ert-deftest list-mode-value-time-keeps-a-propertized-stamp ()
  "A `list-time' keeps the properties that `list-format-time' returns."
  (let* ((stamp (concat (propertize "260908"
                                    'face '(:foreground "#00a3a0"))
                        (propertize "1200"
                                    'face '(italic org-agenda-date))))
         (value (list-time-create :time 0)))
    (put-text-property 0 (length stamp) 'help-echo
                       "2026-09-08 12:00" stamp)
    (cl-letf (((symbol-function 'list-format-time)
               (lambda (&rest _) stamp)))
      (let ((text (list-value-text value)))
        (should (equal (substring-no-properties stamp)
                       (substring-no-properties text)))
        (should (eq (get-text-property 0 'face text)
                    (get-text-property 0 'face stamp)))
        (should (equal "2026-09-08 12:00"
                       (get-text-property 0 'help-echo text)))
        (should (eq value (get-text-property 0 'list-value text)))))))

;;; Cells

(ert-deftest list-mode-value-cell-cons-of-a-map-row ()
  "The map row formatter keeps a cell cons and renders a typed value."
  (require 'list-mode-map)
  (should (equal '("alpha" face bold)
                 (list-map-row-cell-text '("alpha" face bold))))
  (should (equal "true" (list-map-row-cell-text t)))
  (let* ((url (url-generic-parse-url "https://example.com/"))
         (text (list-map-row-cell-text url)))
    (should (equal "https://example.com/" text))
    (should (eq url (get-text-property 0 'list-value text)))))

(provide 'list-mode-value-test)
;;; list-mode-value-test.el ends here
