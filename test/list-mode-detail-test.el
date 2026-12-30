;;; list-mode-detail-test.el --- ERT tests for the detail buffers -*- lexical-binding: t; -*-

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

;; Tests for the detail buffer: the map test, the key order, the
;; alignment of the labels and of the items, the sections and their
;; counts, the nil entry, the fold, the visit action and the two entry
;; points that open the buffer.

;;; Code:

(require 'cl-lib)
(require 'ert)
(require 'url-parse)

(require 'list-mode-test-helper)
(require 'list-mode-detail)
(require 'list-mode-map)

(defmacro list-mode-detail-test--with-detail (map &rest body)
  "Render MAP in a fresh detail buffer and run BODY.
Point starts at the beginning of the buffer."
  (declare (indent 1) (debug t))
  `(with-temp-buffer
     (list-detail-mode)
     (setq-local list-detail-row (list-map-row-create :key "k"
                                                      :object ,map))
     (list-detail-render)
     (goto-char (point-min))
     ,@body))

(defun list-mode-detail-test--text ()
  "Return the text of the buffer without its properties."
  (buffer-substring-no-properties (point-min) (point-max)))

(defconst list-mode-detail-test--sample
  '(("Name" . "example")
    ("Version" . "1.0")
    ("Maintainers" . (("Alice" . nil) ("Bob" . nil)))
    ("Build Inputs" . (("libfoo" . "a") ("libbar" . "b"))))
  "Detail map of the fixture, in the order of a reader.")

(cl-defstruct (list-mode-detail-test-commit
               (:constructor list-mode-detail-test-commit-create))
  "A commit value of the detail fixture."
  revision)

(cl-defmethod list-value-text ((value list-mode-detail-test-commit))
  "Return the revision text of the commit VALUE."
  (propertize (list-mode-detail-test-commit-revision value)
              'list-value value))

(cl-defmethod list-value-section ((value list-mode-detail-test-commit))
  "Return VALUE as a commit section descriptor."
  (cons 'test-commit (list-mode-detail-test-commit-revision value)))

;;; Shape

(ert-deftest list-mode-detail-map-p-accepts-a-container-map ()
  "A hash table, an alist and a plist are detail maps."
  (should (list-detail-map-p (make-hash-table)))
  (should (list-detail-map-p '(("a" . 1))))
  (should (list-detail-map-p '((a . 1) (b . 2))))
  (should (list-detail-map-p '(:a 1 :b 2))))

(ert-deftest list-mode-detail-map-p-refuses-what-mapp-accepts ()
  "A string, a plain list and a vector are not detail maps."
  (should-not (list-detail-map-p "alpha"))
  (should-not (list-detail-map-p '("a" "b")))
  (should-not (list-detail-map-p [1 2 3]))
  (should-not (list-detail-map-p '(1 2 3)))
  (should-not (list-detail-map-p nil)))

(ert-deftest list-mode-detail-keys-keep-the-written-order ()
  "An alist and a plist answer their keys in the order written."
  (should (equal '("b" "a") (list-detail-keys '(("b" . 1) ("a" . 2)))))
  (should (equal '(:b :a) (list-detail-keys '(:b 1 :a 2)))))

(ert-deftest list-mode-detail-keys-sort-a-hash-table ()
  "A hash table, which keeps no order, answers its keys sorted."
  (let ((table (make-hash-table :test #'equal)))
    (puthash "b" 1 table)
    (puthash "a" 2 table)
    (puthash "c" 3 table)
    (should (equal '("a" "b" "c") (list-detail-keys table)))))

(ert-deftest list-mode-detail-keys-refuse-a-non-map ()
  "Anything but a container map answers no keys."
  (should-not (list-detail-keys "alpha"))
  (should-not (list-detail-keys nil))
  (should-not (list-detail-keys '(1 2 3))))

(ert-deftest list-mode-detail-key-text-humanizes-a-symbol ()
  "A symbol key drops the colon, separates the words and capitalizes."
  (should (equal "Store path" (list-detail--key-text :store-path)))
  (should (equal "Name" (list-detail--key-text 'name)))
  (should (equal "Name" (list-detail--key-text "Name"))))

;;; Printing

(ert-deftest list-mode-detail-prints-fields-and-sections ()
  "A map prints aligned fields, a counted section and nil items."
  (list-mode-detail-test--with-detail list-mode-detail-test--sample
    (should (equal (concat "Name:    example\n"
                           "Version: 1.0\n"
                           "\n"
                           "Maintainers (2)\n"
                           "Alice\n"
                           "Bob\n"
                           "\n"
                           "Build Inputs (2)\n"
                           "libfoo a\n"
                           "libbar b\n")
                   (list-mode-detail-test--text)))))

(ert-deftest list-mode-detail-pads-one-global-label-column ()
  "The labels of the top map share one column across the buffer."
  (list-mode-detail-test--with-detail
      '(("A" . "1") ("Longer" . "2") ("B" . "3"))
    (should (equal "A:      1\nLonger: 2\nB:      3\n"
                   (list-mode-detail-test--text)))))

(ert-deftest list-mode-detail-aligns-the-items-of-a-section ()
  "The item keys of a section align within that section alone."
  (list-mode-detail-test--with-detail
      '(("Group" . (("x" . "1") ("yyy" . "2")))
        ("Next" . (("a" . "3"))))
    (should (equal (concat "Group (2)\n"
                           "x   1\n"
                           "yyy 2\n"
                           "\n"
                           "Next (1)\n"
                           "a 3\n")
                   (list-mode-detail-test--text)))))

(ert-deftest list-mode-detail-indents-a-nested-section ()
  "A section within a section indents without a blank line."
  (list-mode-detail-test--with-detail
      '(("Outer" . (("Inner" . (("x" . "1"))))))
    (should (equal "Outer (1)\n  Inner (1)\n  x 1\n"
                   (list-mode-detail-test--text)))))

(ert-deftest list-mode-detail-prints-an-empty-section ()
  "An empty hash table is a section without a body and a count."
  (list-mode-detail-test--with-detail
      (list (cons "Empty" (make-hash-table)))
    (should (equal "Empty\n" (list-mode-detail-test--text)))))

(ert-deftest list-mode-detail-humanizes-a-plist ()
  "A plist prints its symbol keys as labels."
  (list-mode-detail-test--with-detail
      '(:store-path "/tmp/a" :size 3)
    (should (equal "Store path: /tmp/a\nSize:       3\n"
                   (list-mode-detail-test--text)))))

(ert-deftest list-mode-detail-prints-a-typed-value ()
  "A URL and a path print the text of their type."
  (let ((map (list (cons "Home" (url-generic-parse-url "https://a.example/"))
                   (cons "File" (list-path-create :path "/tmp/a")))))
    (list-mode-detail-test--with-detail map
      (should (equal "Home: https://a.example/\nFile: /tmp/a\n"
                     (list-mode-detail-test--text))))))

(ert-deftest list-mode-detail-joins-a-sequence-value ()
  "A sequence value joins its elements on one line."
  (list-mode-detail-test--with-detail
      '(("Tags" . ("a" "b" "c")))
    (should (equal "Tags: a, b, c\n" (list-mode-detail-test--text))))
  (list-mode-detail-test--with-detail
      '(("Tags" . ("ui")))
    (should (equal "Tags: ui\n" (list-mode-detail-test--text)))))

(ert-deftest list-mode-detail-prints-a-cell-with-its-properties ()
  "A cell value prints its text and keeps the properties of the cell."
  (list-mode-detail-test--with-detail
      (list (cons "Name" '("alpha" face bold)))
    (should (equal "Name: alpha\n" (list-mode-detail-test--text)))
    (goto-char (point-min))
    (search-forward "alpha")
    (should (eq 'bold (get-text-property (1- (point)) 'face)))))

(ert-deftest list-mode-detail-puts-a-multiline-value-on-one-line ()
  "A newline in a value becomes a space, so the layout stays one line."
  (list-mode-detail-test--with-detail
      '(("Desc" . "one\ntwo"))
    (should (equal "Desc: one two\n" (list-mode-detail-test--text)))))

(ert-deftest list-mode-detail-aligns-a-wide-key ()
  "The alignment counts the display width, not the characters."
  (list-mode-detail-test--with-detail
      '(("a" . "1") ("日本" . "2"))
    (should (equal "a:    1\n日本: 2\n" (list-mode-detail-test--text)))))

(ert-deftest list-mode-detail-names-every-line-with-its-section ()
  "Every line names its own section through `magit-section'."
  (list-mode-detail-test--with-detail list-mode-detail-test--sample
    (goto-char (point-min))
    (let ((section (magit-current-section)))
      (should (equal '("Name") (oref section value)))
      (should-not (oref section content)))
    (search-forward "Maintainers")
    (beginning-of-line)
    (let ((section (magit-current-section)))
      (should (equal '("Maintainers") (oref section value)))
      (should (oref section content)))
    (search-forward "Bob")
    (let ((section (magit-current-section)))
      (should (equal '("Maintainers" "Bob") (oref section value)))
      (should-not (oref section content)))))

(ert-deftest list-mode-detail-makes-every-entry-a-section ()
  "Every entry is a child section, and only a container map has a heading.
The release lines become leaf sections of the Releases section, as the
file lines of a magit status buffer are leaf sections of their
section."
  (list-mode-detail-test--with-detail
      '(("Releases" . (("2.0.0" . "2026-02-14")
                        ("1.9.0" . "2025-12-24"))))
    (goto-char (point-min))
    (let ((releases (magit-current-section)))
      (should (equal '("Releases") (oref releases value)))
      (should (oref releases content))
      (should (equal '(("Releases" "2.0.0")
                       ("Releases" "1.9.0"))
                     (mapcar (lambda (section) (oref section value))
                             (oref releases children))))
      (should-not (cl-some (lambda (section) (oref section content))
                           (oref releases children))))
    (search-forward "1.9.0")
    (beginning-of-line)
    (should (equal '("Releases" "1.9.0")
                   (oref (magit-current-section) value)))
    (magit-section-up)
    (should (looking-at-p "Releases"))))

(ert-deftest list-mode-detail-uses-the-section-of-a-typed-value ()
  "A value that names a section becomes a leaf of that type and value."
  (list-mode-detail-test--with-detail
      (list (cons "Revision"
                  (list-mode-detail-test-commit-create
                   :revision "f00d")))
    (should (equal "Revision: f00d\n"
                   (list-mode-detail-test--text)))
    (goto-char (point-min))
    (let ((section (magit-current-section)))
      (should (eq 'test-commit (oref section type)))
      (should (equal "f00d" (oref section value)))
      (should-not (oref section content)))))

(ert-deftest list-mode-detail-keeps-point-on-a-typed-value-section ()
  "A reprint returns point to a typed value leaf that moved down."
  (let* ((commit (list-mode-detail-test-commit-create :revision "f00d"))
         (map (list (cons "Revision" commit)))
         (row (list-map-row-create :key "k" :object map)))
    (with-temp-buffer
      (list-detail-mode)
      (setq-local list-detail-row row)
      (list-detail-render)
      (search-forward "f00d")
      (setf (list-map-row-object row)
            (cons (cons "Extra" "x") map))
      (list-detail-revert)
      (should (looking-at-p "Revision:")))))

(ert-deftest list-mode-detail-moves-between-entries-as-siblings ()
  "`M-n' and `M-p' step between sibling entry sections."
  (list-mode-detail-test--with-detail
      '(("Releases" . (("2.0.0" . "a") ("1.9.0" . "b"))))
    (search-forward "2.0.0")
    (beginning-of-line)
    (should (eq #'magit-section-forward-sibling
                (key-binding (kbd "M-n"))))
    (call-interactively (key-binding (kbd "M-n")))
    (should (looking-at-p "1.9.0"))
    (call-interactively (key-binding (kbd "M-p")))
    (should (looking-at-p "2.0.0"))))

;;; Folding

(ert-deftest list-mode-detail-binds-line-motion ()
  "`n' and `p' move to the next and the previous line."
  (list-mode-detail-test--with-detail list-mode-detail-test--sample
    (call-interactively (key-binding "n"))
    (should (= 2 (line-number-at-pos)))
    (call-interactively (key-binding "p"))
    (should (= 1 (line-number-at-pos)))))

(ert-deftest list-mode-detail-toggles-a-section ()
  "TAB folds the body of the section at point and unfolds it."
  (list-mode-detail-test--with-detail list-mode-detail-test--sample
    (search-forward "Maintainers")
    (beginning-of-line)
    (should (eq #'magit-section-toggle (key-binding (kbd "TAB"))))
    (call-interactively (key-binding (kbd "TAB")))
    (should (oref (magit-current-section) hidden))
    (should (= 1 (length (cl-remove-if-not
                          (lambda (overlay)
                            (overlay-get overlay 'invisible))
                          (overlays-in (point-min) (point-max))))))
    (call-interactively (key-binding (kbd "TAB")))
    (should-not (oref (magit-current-section) hidden))
    (should-not (cl-remove-if-not (lambda (overlay)
                                    (overlay-get overlay 'invisible))
                                  (overlays-in (point-min) (point-max))))))

(ert-deftest list-mode-detail-fold-keeps-point-on-the-heading ()
  "A toggle leaves point on the heading of the folded section."
  (list-mode-detail-test--with-detail list-mode-detail-test--sample
    (search-forward "Maintainers")
    (beginning-of-line)
    (call-interactively (key-binding (kbd "TAB")))
    (should (looking-at-p "Maintainers"))))

(ert-deftest list-mode-detail-fold-survives-a-reprint ()
  "A fold stays folded when the buffer prints the details again."
  (list-mode-detail-test--with-detail list-mode-detail-test--sample
    (search-forward "Maintainers")
    (beginning-of-line)
    (call-interactively (key-binding (kbd "TAB")))
    (list-detail-revert)
    (search-forward "Maintainers")
    (should (oref (magit-current-section) hidden))
    (should (= 1 (length (cl-remove-if-not
                          (lambda (overlay)
                            (overlay-get overlay 'invisible))
                          (overlays-in (point-min) (point-max))))))))

(ert-deftest list-mode-detail-names-a-section-on-every-position ()
  "A blank line still names the root section.
`magit-section' names a child section alone, so the mode names the
root on the gaps, or a region that starts on a blank line reads no
section and signals."
  (list-mode-detail-test--with-detail list-mode-detail-test--sample
    (let ((position (point-min)))
      (while (< position (point-max))
        (should (magit-section-at position))
        (setq position (1+ position))))
    (goto-char (point-min))
    (forward-line 2)
    (should (eq magit-root-section (magit-section-at)))))

(ert-deftest list-mode-detail-reads-a-region-from-a-field-line ()
  "A region from a field leaf below a section signals nothing.
The far end lies below another section, so the region is not a valid
sibling selection, but every position names a section and the hook of
`magit-section' therefore reads none of them as nil."
  (list-mode-detail-test--with-detail list-mode-detail-test--sample
    (goto-char (point-min))
    (set-mark (point))
    (search-forward "Bob")
    (activate-mark)
    (should (magit-section-at (region-beginning)))
    (should (magit-section-at (region-end)))
    (should-not (magit-region-sections))
    (let ((magit-section-pre-command-section nil))
      (run-hooks 'post-command-hook))))

(ert-deftest list-mode-detail-selects-sibling-fields-as-sections ()
  "A region over two field lines selects them as sibling sections."
  (list-mode-detail-test--with-detail list-mode-detail-test--sample
    (goto-char (point-min))
    (set-mark (point))
    (search-forward "Version: 1.0")
    (activate-mark)
    (should (equal '(("Name") ("Version"))
                   (mapcar (lambda (section) (oref section value))
                           (magit-region-sections))))))

(ert-deftest list-mode-detail-reprint-restores-the-section-heading ()
  "A reprint returns point to a heading that moved down.
A line restore would land on the blank line that the new field line
adds, so this test pins the identifier restore."
  (let* ((map (list (cons "Name" "example")
                    (cons "Maintainers" (list (cons "Alice" nil)))))
         (row (list-map-row-create :key "k" :object map)))
    (with-temp-buffer
      (list-detail-mode)
      (setq-local list-detail-row row)
      (list-detail-render)
      (search-forward "Maintainers")
      (beginning-of-line)
      (setf (list-map-row-object row)
            (cons (cons "Extra" "x") map))
      (list-detail-revert)
      (should (looking-at-p "Maintainers")))))

(ert-deftest list-mode-detail-reprint-keeps-point-on-a-leaf-entry ()
  "A reprint returns point to a leaf entry that moved down.
The leaf has an identifier of its own, so the restore does not fall
back to the old line."
  (let* ((map (list (cons "Maintainers"
                          (list (cons "Alice" nil)
                                (cons "Bob" nil)))))
         (row (list-map-row-create :key "k" :object map)))
    (with-temp-buffer
      (list-detail-mode)
      (setq-local list-detail-row row)
      (list-detail-render)
      (search-forward "Bob")
      (beginning-of-line)
      (setf (list-map-row-object row)
            (cons (cons "Extra" "x") map))
      (list-detail-revert)
      (should (looking-at-p "Bob")))))

(ert-deftest list-mode-detail-shows-another-row-without-its-folds ()
  "A reused buffer starts unfolded for the next row.
The mode clears the visibility cache and the old section tree, so
neither mechanism of `magit-section' carries a fold over."
  (dolist (preserve '(t nil))
    (let ((magit-section-preserve-visibility preserve)
          (first (list-map-row-create
                  :key "same"
                  :object (list (cons "Maintainers"
                                      (list (cons "Alice" nil)
                                            (cons "Bob" nil))))))
          (second (list-map-row-create
                   :key "same"
                   :object (list (cons "Maintainers"
                                       (list (cons "Carol" nil))))))
          (shown nil))
      (unwind-protect
          (progn
            (cl-letf (((symbol-function 'pop-to-buffer)
                       (lambda (buffer &rest _) (setq shown buffer))))
              (list-detail-show first))
            (with-current-buffer shown
              (search-forward "Maintainers")
              (beginning-of-line)
              (call-interactively (key-binding (kbd "TAB")))
              (should (oref (magit-current-section) hidden)))
            (cl-letf (((symbol-function 'pop-to-buffer)
                       (lambda (buffer &rest _) (setq shown buffer))))
              (list-detail-show second))
            (with-current-buffer shown
              (search-forward "Maintainers")
              (should-not (oref (magit-current-section) hidden))))
        (when (buffer-live-p shown)
          (kill-buffer shown))))))

(ert-deftest list-mode-detail-mode-forgets-the-old-tree ()
  "The mode resets the root section and the visibility cache."
  (with-temp-buffer
    (setq-local magit-root-section 'stale)
    (setq-local magit-section-visibility-cache '(stale))
    (list-detail-mode)
    (should-not (eq 'stale magit-root-section))
    (should (= 1 (oref magit-root-section start)))
    (should-not magit-section-visibility-cache)))

(ert-deftest list-mode-detail-empty-buffer-has-a-root-section ()
  "A detail buffer with no render yet still has a root section.
A derived mode that fills the buffer asynchronously enters the mode
before its first render, and the `magit-section' post-command hook
reads `magit-root-section' after every command."
  (with-temp-buffer
    (list-detail-mode)
    (should magit-root-section)
    (should (magit-current-section))
    (goto-char (point-min))
    (magit-section-post-command-hook)))

;;; Actions

(ert-deftest list-mode-detail-visits-a-link-key ()
  "A string key keeps its text properties, so a link key visits."
  (let* ((calls 0)
         (link (list-link-create
                :text "alpha"
                :action (lambda () (setq calls (1+ calls)))))
         (key (propertize "alpha" 'list-value link))
         (map (list (cons "Items" (list (cons key nil))))))
    (list-mode-detail-test--with-detail map
      (search-forward "alpha")
      (goto-char (match-beginning 0))
      (should (eq link (list-value-at-point)))
      (list-detail-visit-value)
      (should (= calls 1)))))

(ert-deftest list-mode-detail-visits-the-value-at-point ()
  "The visit command opens the value of the text at point."
  (let ((opened nil)
        (map (list (cons "Home"
                         (url-generic-parse-url "https://a.example/")))))
    (list-mode-detail-test--with-detail map
      (search-forward "https")
      (cl-letf (((symbol-function 'browse-url)
                 (lambda (target) (setq opened target))))
        (list-detail-visit-value))
      (should (equal "https://a.example/" opened)))))

(ert-deftest list-mode-detail-visits-no-value ()
  "The visit command signals on a line without a typed value."
  (list-mode-detail-test--with-detail '(("Name" . "alpha"))
    (goto-char (point-min))
    (should-error (list-detail-visit-value) :type 'user-error)))

(ert-deftest list-mode-detail-copies-the-value-at-point ()
  "The copy command adds the value, not the shortened text, to the ring."
  (let ((map (list (cons "File" (list-path-create :path "/tmp/a")))))
    (list-mode-detail-test--with-detail map
      (search-forward "/tmp")
      (list-detail-copy-value)
      (should (equal "/tmp/a" (car kill-ring))))))

(ert-deftest list-mode-detail-render-reads-the-row-again ()
  "A reprint prints the details that the row answers now."
  (list-mode-detail-test--with-detail '(("Name" . "alpha"))
    (setf (list-map-row-object list-detail-row) '(("Name" . "beta")))
    (list-detail-render)
    (should (equal "Name: beta\n" (list-mode-detail-test--text)))))

(ert-deftest list-mode-detail-reprint-keeps-the-line ()
  "A reprint on a field line keeps the line of point."
  (list-mode-detail-test--with-detail
      '(("A" . "1") ("B" . "2") ("C" . "3"))
    (forward-line 2)
    (list-detail-revert)
    (should (= 3 (line-number-at-pos)))))

(ert-deftest list-mode-detail-mode-builds-sections ()
  "The mode derives `magit-section-mode' and builds a section tree."
  (with-temp-buffer
    (list-detail-mode)
    (should (derived-mode-p 'magit-section-mode))
    (setq-local list-detail-row
                (list-map-row-create :key "k"
                                     :object '(("S" . (("x" . "1"))))))
    (list-detail-render)
    (should (equal "S (1)\nx 1\n"
                   (buffer-substring-no-properties
                    (point-min) (point-max))))
    (should (equal 1 (length (oref magit-root-section children))))
    (should (equal '("S")
                   (oref (car (oref magit-root-section children))
                         value)))))

(ert-deftest list-mode-detail-keeps-the-section-unhighlighted ()
  "The section at point keeps no background over the faces of its values."
  (list-mode-detail-test--with-detail list-mode-detail-test--sample
    (search-forward "Maintainers")
    (beginning-of-line)
    (magit-section-update-highlight t)
    (should-not (cl-some (lambda (overlay)
                           (eq (overlay-get overlay 'font-lock-face)
                               'magit-section-highlight))
                         (overlays-in (point-min) (point-max))))))

(ert-deftest list-mode-detail-keeps-the-faces-through-font-lock ()
  "Every line carries both face properties, so font-lock keeps it painted."
  (list-mode-detail-test--with-detail list-mode-detail-test--sample
    (search-forward "Maintainers")
    (beginning-of-line)
    (should (eq 'magit-section-heading (get-text-property (point) 'face)))
    (should (eq 'magit-section-heading
                (get-text-property (point) 'font-lock-face)))
    (goto-char (point-min))
    (search-forward "Name")
    (should (eq 'list-detail-label (get-text-property (1- (point)) 'face)))
    (should (eq 'list-detail-label
                (get-text-property (1- (point)) 'font-lock-face)))
    (font-lock-ensure)
    (goto-char (point-min))
    (search-forward "Name")
    (should (eq 'list-detail-label
                (get-text-property (1- (point)) 'font-lock-face)))))

(ert-deftest list-mode-detail-paints-heading-and-child-count ()
  "`magit-insert-heading' paints the heading and its count."
  (list-mode-detail-test--with-detail list-mode-detail-test--sample
    (search-forward "Maintainers")
    (beginning-of-line)
    (should (eq 'magit-section-heading
                (get-text-property (point) 'font-lock-face)))
    (search-forward "(2)")
    (should (eq 'magit-section-child-count
                (get-text-property (1- (point)) 'font-lock-face)))))

;;; Entry points

(ert-deftest list-mode-detail-show-opens-a-buffer ()
  "The entry function opens a detail buffer that keeps the row."
  (let ((row (list-map-row-create :key "k" :object '(("Name" . "alpha")))))
    (let ((buffer (list-detail-show row)))
      (unwind-protect
          (with-current-buffer buffer
            (should (derived-mode-p 'list-detail-mode))
            (should (eq row list-detail-row))
            (should (equal "Name: alpha\n"
                           (buffer-substring-no-properties
                            (point-min) (point-max))))
            (should (equal "*list-detail k*" (buffer-name))))
        (kill-buffer buffer)))))

(ert-deftest list-mode-detail-show-refuses-a-row-without-details ()
  "A row whose details are not a container map signals a `user-error'."
  (let ((row (list-mode-test-row "k" "alpha")))
    (should-error (list-detail-show row) :type 'user-error)))

(ert-deftest list-mode-detail-show-refuses-a-stale-row ()
  "A stale row is not read, as a visit refuses it too."
  (let ((row (list-mode-test-row "k" "alpha" :stale t)))
    (should-error (list-detail-show row) :type 'user-error)))

(ert-deftest list-mode-detail-show-defaults-to-no-details ()
  "The base row type answers no details."
  (should-not (list-row-details (list-mode-test-row "k" "alpha"))))

(ert-deftest list-mode-detail-map-row-answers-its-map ()
  "A map row hands its whole map to the detail buffer."
  (let* ((map '(("Name" . "alpha")))
         (row (list-map-row-create :key "k" :object map)))
    (should (eq map (list-row-details row)))))

(ert-deftest list-mode-detail-command-shows-the-row-at-point ()
  "`list-mode-show-detail' opens the row of the table line at point."
  (with-temp-buffer
    (list-mode)
    (setq-local list-mode-columns [("Name" 10 t :key name)])
    (list-mode-init)
    (list-mode-set-rows
     (list (list-map-row-create
            :key "a" :object '((name . "alpha") (size . 3)))))
    (goto-char (point-min))
    (let ((buffer nil))
      (cl-letf (((symbol-function 'pop-to-buffer)
                 (lambda (target &rest _) (setq buffer target))))
        (list-mode-show-detail))
      (unwind-protect
          (with-current-buffer buffer
            (should (derived-mode-p 'list-detail-mode))
            (should (equal "Name: alpha\nSize: 3\n"
                           (buffer-substring-no-properties
                            (point-min) (point-max)))))
        (kill-buffer buffer)))))

(ert-deftest list-mode-detail-command-is-bound ()
  "The table keymap binds the detail command to `d'."
  (should (eq 'list-mode-show-detail (lookup-key list-mode-map "d"))))

(ert-deftest list-mode-detail-commands-declare-their-modes ()
  "Detail commands are annotated for their buffers."
  (dolist (command '(list-detail-revert
                     list-detail-visit-value
                     list-detail-copy-value
                     list-detail-mouse-visit))
    (should (equal (command-modes command) '(list-detail-mode))))
  (should (equal (command-modes 'list-mode-show-detail) '(list-mode))))

(provide 'list-mode-detail-test)
;;; list-mode-detail-test.el ends here
