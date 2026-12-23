;;; list-mode-prompt-test.el --- ERT tests for the trailing prompt -*- lexical-binding: t; -*-

;; Copyright (C) 2026  Daniel Nagy

;; This program is not part of GNU Emacs.

;; This program is free software: you can redistribute it and/or modify
;; it under the terms of the GNU Affero General Public License as
;; published by the Free Software Foundation, either version 3 of the
;; License, or (at your option) any later version.
;;
;; This program is distributed in the hope that it will be useful,
;; but WITHOUT ANY WARRANTY; without even the implied warranty of
;; MERCHANTABILITY or FITNESS FOR A PARTICULAR PURPOSE.  See the
;; GNU Affero General Public License for more details.
;;
;; You should have received a copy of the GNU Affero General Public
;; License along with this program.  If not, see
;; <https://www.gnu.org/licenses/>.

;;; Commentary:

;; Tests for the editable trailing prompt: rendering, editing,
;; keymaps, reprint state, disabled state and history.

;;; Code:

(require 'ert)
(require 'cl-lib)

(require 'list-mode-prompt)
(require 'list-mode-test-helper)

(defmacro list-mode-prompt-test--with-buffer (rows &rest body)
  "Print ROWS in a fresh prompt fixture buffer and run BODY."
  (declare (indent 1) (debug t))
  `(let ((list-mode-test-prompt-prefix "$ ")
         (list-mode-test-prompt-disabled-text "[disabled]")
         (list-mode-test-prompt-enabled t)
         (list-mode-test-prompt-submissions nil)
         (list-mode-evil-auto-enable nil))
     (with-temp-buffer
       (list-mode-test-prompt-mode)
       (list-mode-set-rows ,rows)
       ,@body)))

(ert-deftest list-mode-prompt-starts-editable-at-the-end ()
  "A fresh table shows an editable prompt with its own keymap."
  (list-mode-prompt-test--with-buffer
      (list (list-mode-test-row "a" "alpha"))
    (should-not buffer-read-only)
    (should (string-suffix-p "$ " (buffer-string)))
    (should (list-mode-prompt-in-prompt-p))
    (should cursor-intangible-mode)
    (should list-mode-prompt-local-mode)
    (should (eq (key-binding (kbd "RET")) 'list-mode-prompt-submit))
    (should (eq (key-binding (kbd "M-p")) 'list-mode-prompt-previous))
    (should (eq (key-binding (kbd "M-n")) 'list-mode-prompt-next))
    (should (eq (key-binding (kbd "DEL"))
                'list-mode-prompt-delete-backward-char))
    (should (eq (key-binding (kbd "<backspace>"))
                'list-mode-prompt-delete-backward-char))
    (should (eq (key-binding (kbd "<delete>"))
                'list-mode-prompt-delete-char))
    (should (eq (key-binding (kbd "TAB"))
                'list-mode-prompt-self-insert))
    (should (eq (key-binding (kbd "d"))
                'list-mode-prompt-self-insert))
    (should (eq (key-binding "a") 'list-mode-prompt-self-insert))
    (let* ((input-start (list-mode-prompt-input-start))
           (start (- input-start (length "$ "))))
      (should (get-text-property start 'read-only))
      (should (get-text-property start 'cursor-intangible))
      (should (get-pos-property (1+ start) 'cursor-intangible))
      (should-not (get-pos-property input-start 'cursor-intangible))
      (goto-char input-start)
      (call-interactively #'backward-char)
      (should (< (point) input-start))
      (run-hooks 'post-command-hook)
      (should (= (point) input-start)))
    (should (eobp))
    (should (equal (list-mode-prompt-input) ""))
    (dolist (event '(?a ?b))
      (let ((last-command-event event))
        (call-interactively #'list-mode-prompt-self-insert)))
    (should (equal (list-mode-prompt-input) "ab"))
    (goto-char (point-min))
    (should (get-text-property (point) 'read-only))
    (run-hooks 'post-command-hook)
    (should-not list-mode-prompt-local-mode)
    (should (eq (key-binding (kbd "RET")) 'list-mode-visit-row))
    (should (eq (key-binding (kbd "d")) 'list-mode-show-detail))
    (should (equal (list-mode-prompt-input) "ab"))))

(ert-deftest list-mode-prompt-focus-moves-to-end ()
  "The focus command moves point from the table to the prompt end."
  (list-mode-prompt-test--with-buffer
      (list (list-mode-test-row "a" "alpha"))
    (list-mode-prompt-set-input "echo draft")
    (goto-char (point-min))
    (run-hooks 'post-command-hook)
    (should-not list-mode-prompt-local-mode)
    (call-interactively #'list-mode-prompt-focus)
    (should (= (point) (point-max)))
    (should list-mode-prompt-local-mode)
    (let ((list-mode-test-prompt-enabled nil))
      (list-mode-reprint)
      (goto-char (point-min))
      (run-hooks 'post-command-hook)
      (call-interactively #'list-mode-prompt-focus)
      (should (= (point) (point-max)))
      (should list-mode-prompt-local-mode))
    (list-mode-prompt-mode -1)
    (should-error (list-mode-prompt-focus) :type 'user-error)))

(ert-deftest list-mode-prompt-submit-passes-the-input ()
  "`RET' calls the submit callback with the prompt text."
  (list-mode-prompt-test--with-buffer
      (list (list-mode-test-row "a" "alpha"))
    (list-mode-prompt-set-input "echo hi")
    (call-interactively #'list-mode-prompt-submit)
    (should (equal list-mode-test-prompt-submissions '("echo hi")))
    (should (equal (list-mode-prompt-input) "echo hi"))))

(ert-deftest list-mode-prompt-prefix-keeps-its-own-face ()
  "A prefix run keeps its face while the rest takes the prompt face."
  (list-mode-prompt-test--with-buffer
      (list (list-mode-test-row "a" "alpha"))
    (setq list-mode-test-prompt-prefix
          (concat (propertize "cwd" 'face 'dired-directory) " $ "))
    (list-mode-reprint)
    (let ((start (list-mode-prompt--prompt-start)))
      (should (eq (get-text-property start 'face) 'dired-directory))
      (should (eq (get-text-property (+ start 4) 'face)
                  'minibuffer-prompt)))))

(ert-deftest list-mode-prompt-prefix-updates-on-reprint ()
  "A reprint reads the prefix function again."
  (list-mode-prompt-test--with-buffer
      (list (list-mode-test-row "a" "alpha"))
    (let ((list-mode-test-prompt-prefix "> "))
      (list-mode-reprint)
      (should (string-suffix-p "> " (buffer-string))))))

(ert-deftest list-mode-prompt-reprint-keeps-draft-and-focus ()
  "A reprint keeps the prompt text and point, and leaves table point alone."
  (list-mode-prompt-test--with-buffer
      (list (list-mode-test-row "a" "alpha"))
    (list-mode-prompt-set-input "echo draft")
    (goto-char (+ (list-mode-prompt-input-start) 5))
    (list-mode-reprint)
    (should (equal (list-mode-prompt-input) "echo draft"))
    (should (= (- (point) (list-mode-prompt-input-start)) 5))
    (should list-mode-prompt-local-mode)
    (goto-char (point-min))
    (run-hooks 'post-command-hook)
    (list-mode-reprint)
    (should (equal (list-mode-key-at-point) "a"))
    (should-not list-mode-prompt-local-mode)
    (should (equal (list-mode-prompt-input) "echo draft"))))

(ert-deftest list-mode-prompt-partial-reprint-keeps-prefix-and-draft ()
  "A partial reprint keeps the prefix lines and the prompt state."
  (list-mode-prompt-test--with-buffer
      (list (list-mode-test-row "a" "alpha")
            (list-mode-test-row "b" "beta"))
    (let ((inhibit-read-only t))
      (put-text-property (point-min) (line-end-position)
                         'list-mode-test-prefix t))
    (list-mode-prompt-set-input "echo draft")
    (let ((erased nil)
          (original (symbol-function 'erase-buffer)))
      (cl-letf (((symbol-function 'erase-buffer)
                 (lambda ()
                   (setq erased t)
                   (funcall original))))
        (list-mode-set-rows
         (list (list-mode-test-row "a" "alpha")
               (list-mode-test-row "b" "beta" :note "changed"))))
      (should-not erased))
    (should (eq t (get-text-property (point-min)
                                     'list-mode-test-prefix)))
    (should (equal (list-mode-prompt-input) "echo draft"))
    (should (list-mode-prompt-in-prompt-p))))

(ert-deftest list-mode-prompt-reprint-keeps-window-prompt-point ()
  "A reprint keeps the prompt point of a window that is not selected."
  (let ((list-mode-test-prompt-prefix "$ ")
        (list-mode-test-prompt-disabled-text "[disabled]")
        (list-mode-test-prompt-enabled t)
        (list-mode-test-prompt-submissions nil)
        (list-mode-evil-auto-enable nil))
    (save-window-excursion
      (delete-other-windows)
      (let* ((table-buffer (generate-new-buffer "*list-prompt-window-test*"))
             (other-buffer (generate-new-buffer "*list-prompt-other*"))
             table-window)
        (unwind-protect
            (progn
              (switch-to-buffer table-buffer)
              (list-mode-test-prompt-mode)
              (list-mode-set-rows
               (list (list-mode-test-row "a" "alpha")))
              (setq table-window (selected-window))
              (list-mode-prompt-set-input "echo draft")
              (goto-char (+ (list-mode-prompt-input-start) 5))
              (let ((other-window (split-window-right)))
                (set-window-buffer other-window other-buffer)
                (select-window other-window))
              (with-current-buffer table-buffer
                (should (= (window-point table-window)
                           (+ (list-mode-prompt-input-start) 5)))
                (list-mode-reprint)
                (should (= (window-point table-window)
                           (+ (list-mode-prompt-input-start) 5)))
                (let ((list-mode-test-prompt-enabled nil))
                  (list-mode-reprint)
                  (let ((disabled-point (window-point table-window)))
                    (should (> disabled-point
                               (save-excursion
                                 (goto-char (point-max))
                                 (line-beginning-position))))
                    (list-mode-reprint)
                    (should (= (window-point table-window)
                               disabled-point))))
                (list-mode-reprint)
                (should (= (window-point table-window)
                           (+ (list-mode-prompt-input-start) 5))))
              (select-window table-window)
              (should (list-mode-prompt-in-prompt-p))
              (should (equal (list-mode-prompt-input) "echo draft"))
              (should (= (- (point) (list-mode-prompt-input-start)) 5)))
          (when (buffer-live-p table-buffer)
            (kill-buffer table-buffer))
          (when (buffer-live-p other-buffer)
            (kill-buffer other-buffer)))))))

(ert-deftest list-mode-prompt-reprint-scrolls-prompt-to-bottom ()
  "A reprint with point on the prompt shows it at the window bottom."
  (let ((list-mode-test-prompt-prefix "$ ")
        (list-mode-test-prompt-disabled-text "[disabled]")
        (list-mode-test-prompt-enabled t)
        (list-mode-test-prompt-submissions nil)
        (list-mode-evil-auto-enable nil))
    (save-window-excursion
      (delete-other-windows)
      (let ((buffer (generate-new-buffer "*list-prompt-scroll-test*")))
        (unwind-protect
            (progn
              (switch-to-buffer buffer)
              (list-mode-test-prompt-mode)
              (list-mode-set-rows
               (list (list-mode-test-row "a" "alpha")))
              (list-mode-set-rows
               (cl-loop for index below 100
                        collect (list-mode-test-row
                                 (format "r%d" index)
                                 (format "row %d" index))))
              (should (list-mode-prompt-in-prompt-p))
              (should (= (1+ (- (line-number-at-pos (point))
                                (line-number-at-pos (window-start))))
                         (window-body-height))))
          (when (buffer-live-p buffer)
            (kill-buffer buffer)))))))

(ert-deftest list-mode-prompt-disabled-read-only ()
  "A disabled prompt shows its disabled text and refuses input."
  (list-mode-prompt-test--with-buffer
      (list (list-mode-test-row "a" "alpha"))
    (list-mode-prompt-set-input "draft")
    (let ((list-mode-test-prompt-enabled nil))
      (list-mode-reprint)
      (should (string-suffix-p "[disabled]" (buffer-string)))
      (should list-mode-prompt-local-mode)
      (should (eq (key-binding (kbd "RET")) 'list-mode-prompt-submit))
      (should (eq (key-binding (kbd "d"))
                  'list-mode-prompt-self-insert))
      (should (get-text-property (1- (point-max)) 'read-only))
      (should (equal (list-mode-prompt-input) "draft"))
      (should-not (list-mode-prompt-input-start))
      (should-error (list-mode-prompt-submit) :type 'user-error)
      (should-error (list-mode-prompt-previous) :type 'user-error)
      (should-error (list-mode-prompt-set-input "x")
                    :type 'user-error))
    (list-mode-reprint)
    (should (list-mode-prompt-local-mode))
    (should (list-mode-prompt-in-prompt-p))
    (should (equal (list-mode-prompt-input) "draft"))
    (should (= (- (point) (list-mode-prompt-input-start))
               (length "draft")))))

(ert-deftest list-mode-prompt-self-insert-honours-prefix ()
  "The prompt self-insert command inserts the prefix argument's count."
  (list-mode-prompt-test--with-buffer
      (list (list-mode-test-row "a" "alpha"))
    (list-mode-prompt-set-input "")
    (let ((last-command-event ?a)
          (current-prefix-arg 3))
      (call-interactively #'list-mode-prompt-self-insert))
    (should (equal (list-mode-prompt-input) "aaa"))
    (list-mode-prompt-set-input "")
    (let ((last-command-event ?é)
          (current-prefix-arg 2))
      (call-interactively #'list-mode-prompt-self-insert))
    (should (equal (list-mode-prompt-input) "éé"))))

(ert-deftest list-mode-prompt-delete-stops-at-input-boundaries ()
  "Deleting at the prompt input edges leaves the prefix untouched."
  (list-mode-prompt-test--with-buffer
      (list (list-mode-test-row "a" "alpha"))
    (list-mode-prompt-set-input "ab")
    (goto-char (list-mode-prompt-input-start))
    (call-interactively #'list-mode-prompt-delete-backward-char)
    (should (equal (list-mode-prompt-input) "ab"))
    (should (= (point) (list-mode-prompt-input-start)))
    (goto-char (point-max))
    (call-interactively #'list-mode-prompt-delete-char)
    (should (equal (list-mode-prompt-input) "ab"))
    (call-interactively #'list-mode-prompt-delete-backward-char)
    (should (equal (list-mode-prompt-input) "a"))))

(ert-deftest list-mode-prompt-empty-table-clamps-point-into-input ()
  "An empty table reprint puts point at the prompt input, not the prefix."
  (list-mode-prompt-test--with-buffer
      (list (list-mode-test-row "a" "alpha"))
    (goto-char (point-min))
    (run-hooks 'post-command-hook)
    (list-mode-set-rows nil)
    (should (equal (buffer-string) "$ "))
    (let ((input-start (list-mode-prompt-input-start)))
      (should input-start)
      (should (= (point) input-start))
      (should list-mode-prompt-local-mode)
      (let ((last-command-event ?x))
        (call-interactively #'list-mode-prompt-self-insert))
      (should (equal (buffer-string) "$ x")))))

(ert-deftest list-mode-prompt-failed-render-keeps-focus-and-draft ()
  "A failed render rollback keeps the prompt point offset and draft."
  (list-mode-prompt-test--with-buffer
      (list (list-mode-test-row "a" "alpha"))
    (list-mode-prompt-set-input "echo draft")
    (goto-char (+ (list-mode-prompt-input-start) 5))
    (should-error (list-mode-set-rows (list "x")))
    (should (equal (list-mode-prompt-input) "echo draft"))
    (should (= (- (point) (list-mode-prompt-input-start)) 5))
    (should list-mode-prompt-local-mode)))

(ert-deftest list-mode-prompt-direct-print-clears-prompt-state ()
  "A direct table print does not leave the prompt keymap over the table."
  (list-mode-prompt-test--with-buffer
      (list (list-mode-test-row "a" "alpha"))
    (list-mode-prompt-set-input "echo draft")
    (goto-char (point-min))
    (tabulated-list-print t)
    (run-hooks 'post-command-hook)
    (should-not (list-mode-prompt-in-prompt-p))
    (should-not (list-mode-prompt-input-start))
    (should-not list-mode-prompt-local-mode)
    (should (eq (key-binding (kbd "RET")) 'list-mode-visit-row))
    (should (equal (list-mode-prompt-input) "echo draft"))))

(ert-deftest list-mode-prompt-mode-toggle-cleans-up-and-restores ()
  "Disabling removes the prompt and re-enabling restores its draft."
  (list-mode-prompt-test--with-buffer
      (list (list-mode-test-row "a" "alpha"))
    (list-mode-prompt-set-input "typed")
    (list-mode-prompt-mode -1)
    (should-not list-mode-prompt-mode)
    (should buffer-read-only)
    (should-not cursor-intangible-mode)
    (should-not list-mode-prompt-local-mode)
    (should (equal (list-mode-prompt-input) "typed"))
    (list-mode-prompt-mode 1)
    (should list-mode-prompt-mode)
    (should (list-mode-prompt-in-prompt-p))
    (should (equal (list-mode-prompt-input) "typed"))
    (list-mode-prompt-set-input "more")
    (list-mode-prompt-mode 1)
    (list-mode-reprint)
    (should (equal (list-mode-prompt-input) "more"))))

(ert-deftest list-mode-prompt-history-navigation ()
  "History commands walk inputs and restore the draft."
  (list-mode-prompt-test--with-buffer
      (list (list-mode-test-row "a" "alpha"))
    (list-mode-prompt-add-history "one")
    (list-mode-prompt-add-history "two")
    (should (equal list-mode-prompt-history '("two" "one")))
    (list-mode-prompt-set-input "draft")
    (list-mode-prompt-previous)
    (should (equal (list-mode-prompt-input) "two"))
    (list-mode-prompt-previous)
    (should (equal (list-mode-prompt-input) "one"))
    (list-mode-prompt-previous)
    (should (equal (list-mode-prompt-input) "one"))
    (list-mode-prompt-next)
    (should (equal (list-mode-prompt-input) "two"))
    (list-mode-prompt-next)
    (should (equal (list-mode-prompt-input) "draft"))
    (list-mode-prompt-next)
    (should (equal (list-mode-prompt-input) "draft"))
    (list-mode-prompt-previous)
    (should (equal (list-mode-prompt-input) "two"))
    (list-mode-prompt-set-input "fresh")
    (list-mode-prompt-next)
    (should (equal (list-mode-prompt-input) "fresh"))
    (list-mode-prompt-clear-history)
    (should-not list-mode-prompt-history)
    (list-mode-prompt-previous)
    (should (equal (list-mode-prompt-input) "fresh"))))

(provide 'list-mode-prompt-test)
;;; list-mode-prompt-test.el ends here
