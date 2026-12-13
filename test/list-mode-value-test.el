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

(require 'ert)
(require 'url-parse)

(require 'list-mode-value)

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

(ert-deftest list-mode-value-text-keeps-its-string-properties ()
  "A string answers itself, with the properties of its mode."
  (let ((text (propertize "alpha" 'face 'bold)))
    (should (equal text (list-value-text text)))
    (should (eq 'bold (get-text-property 0 'face
                                         (list-value-text text))))))

;;; Type layers

(ert-deftest list-mode-value-loads-the-url-layer-on-demand ()
  "The URL layer loads on the first URL and not at the load of the base."
  (unwind-protect
      (progn
        (when (featurep 'list-mode-url)
          (unload-feature 'list-mode-url t))
        (should-not (featurep 'list-mode-url))
        (should (equal "https://example.com/"
                       (list-value-text
                        (url-generic-parse-url "https://example.com/"))))
        (should (featurep 'list-mode-url)))
    (require 'list-mode-url)))

(ert-deftest list-mode-value-loads-the-ts-layer-on-demand ()
  "The timestamp layer loads on the first timestamp."
  (skip-unless (require 'ts nil t))
  (unwind-protect
      (progn
        (when (featurep 'list-mode-ts)
          (unload-feature 'list-mode-ts t))
        (should-not (featurep 'list-mode-ts))
        (should (stringp (list-value-text (ts-now))))
        (should (featurep 'list-mode-ts)))
    (require 'list-mode-ts)))

;;; URLs

(ert-deftest list-mode-value-url-text-keeps-the-value ()
  "The text of a URL names the URL behind it and paints as a link."
  (let* ((url (url-generic-parse-url "https://example.com/a?b=1"))
         (text (list-value-text url)))
    (should (equal "https://example.com/a?b=1" text))
    (should (eq url (get-text-property 0 'list-value text)))
    (should (eq 'list-value-link (get-text-property 0 'face text)))))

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
  "The text of a path abbreviates the name and appends the position."
  (let ((text (list-value-text (list-path-create :path "/tmp/a" :line 7
                                                 :column 3))))
    (should (equal "/tmp/a:7:3" text))
    (should (list-path-p (get-text-property 0 'list-value text)))))

(ert-deftest list-mode-value-path-directory-face ()
  "A directory value uses the directory face, which is defined here."
  (let ((text (list-value-text (list-path-create :path "/tmp/"
                                                 :kind 'directory))))
    (should (eq 'list-value-directory (get-text-property 0 'face text)))
    (should (facep 'list-value-directory))))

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

;;; Timestamps

(ert-deftest list-mode-value-ts-text ()
  "The optional layer prints a timestamp as its formatted date."
  (skip-unless (require 'ts nil t))
  (let* ((stamp (ts-parse "2026-01-02 03:04:05"))
         (expected (format-time-string "%Y-%m-%d %H:%M:%S %z"
                                       (ts-unix stamp)))
         (text (list-value-text stamp)))
    (should (equal expected text))
    (should (string-prefix-p "2026-01-02 03:04:05 " text))
    (should (eq stamp (get-text-property 0 'list-value text)))
    (should (eq 'list-value-time (get-text-property 0 'face text)))))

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
