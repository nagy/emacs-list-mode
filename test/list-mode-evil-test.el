;;; list-mode-evil-test.el --- ERT tests for the evil layer -*- lexical-binding: t; -*-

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

;; Tests for the optional evil layer: the setup on `evil-after-load-hook',
;; the auto-enable hook, the key table and the evil motions that the layer
;; leaves alone.  The suite needs evil on the load path, and the flake
;; supplies it.

;;; Code:

(require 'ert)
(require 'cl-lib)

(require 'list-mode-evil)
(require 'list-mode-detail)
(require 'list-mode-map)

(require 'list-mode-test-helper)

(defun list-mode-evil-test--binding (key)
  "Return the command that KEY runs in the current list buffer."
  (key-binding (kbd key)))

(defun list-mode-evil-test--change-line ()
  "Run the normal-state `c' binding and give it a second `c'."
  (let ((unread-command-events (list ?c)))
    (cl-letf (((symbol-function 'evil-extract-count)
               (lambda (&rest _) (list nil nil (kbd "c") nil))))
      (call-interactively (list-mode-evil-test--binding "c")))))

(ert-deftest list-mode-evil-auto-enable-turns-the-layer-on ()
  "A fixture buffer takes the evil layer from `list-mode-hook'."
  (with-temp-buffer
    (list-mode-test-mode)
    (should list-mode-evil-mode)))

(ert-deftest list-mode-evil-auto-enable-nil-keeps-the-layer-off ()
  "The option keeps the hook from enabling the layer."
  (let ((list-mode-evil-auto-enable nil))
    (with-temp-buffer
      (list-mode-test-mode)
      (should-not list-mode-evil-mode)
      (list-mode-evil-mode 1)
      (should list-mode-evil-mode))))

(ert-deftest list-mode-evil-setup-awaits-evil ()
  "The entry library puts the setup on `evil-after-load-hook'."
  (should (memq 'list-mode-evil-auto-setup evil-after-load-hook)))

(ert-deftest list-mode-evil-auto-setup-reaches-an-open-table ()
  "A setup enables the layer in a list table that is already open."
  (let ((list-mode-evil-auto-enable nil))
    (with-temp-buffer
      (list-mode-test-mode)
      (should-not list-mode-evil-mode)
      (let ((list-mode-evil-auto-enable t))
        (list-mode-evil-auto-setup))
      (should list-mode-evil-mode))))

(ert-deftest list-mode-evil-binds-the-table-commands ()
  "The normal state reaches the commands of the base mode."
  (with-temp-buffer
    (list-mode-test-mode)
    (evil-normal-state)
    (should (eq 'list-mode-toggle-row
                (list-mode-evil-test--binding "TAB")))
    (should (eq 'list-mode-visit-row
                (list-mode-evil-test--binding "RET")))
    (should (eq 'list-mode-visit-row-other-window
                (list-mode-evil-test--binding "o")))
    (should (eq 'list-mode-show-detail
                (list-mode-evil-test--binding "d")))
    (should (eq 'list-mode-sort
                (list-mode-evil-test--binding "S")))
    (should (eq 'list-mode-evil-change
                (list-mode-evil-test--binding "c")))
    (should (eq 'list-mode-expand-row
                (list-mode-evil-test--binding "zo")))
    (should (eq 'list-mode-collapse-row
                (list-mode-evil-test--binding "zc")))
    (should (eq 'list-mode-toggle-row
                (list-mode-evil-test--binding "za")))
    (should (eq 'list-mode-expand-all
                (list-mode-evil-test--binding "zR")))
    (should (eq 'list-mode-collapse-all
                (list-mode-evil-test--binding "zM")))))

(ert-deftest list-mode-evil-detail-ret-visits-the-value ()
  "The normal state visits the typed value at point in a detail buffer."
  (let* ((opened nil)
         (link (list-link-create
                :text "alpha"
                :action (lambda () (setq opened t)))))
    (with-temp-buffer
      (list-detail-mode)
      (setq-local list-detail-row
                  (list-map-row-create
                   :key "k"
                   :object (list (cons "Link" link))))
      (list-detail-render)
      (search-forward "alpha")
      (goto-char (match-beginning 0))
      (evil-local-mode 1)
      (evil-normal-state)
      (should (eq 'list-detail-visit-value
                  (list-mode-evil-test--binding "RET")))
      (call-interactively (list-mode-evil-test--binding "RET"))
      (should opened))))

(ert-deftest list-mode-evil-leaves-the-motions-alone ()
  "The layer binds no evil motion."
  (with-temp-buffer
    (list-mode-test-mode)
    (evil-normal-state)
    (should (eq 'evil-next-line
                (list-mode-evil-test--binding "j")))
    (should (eq 'evil-previous-line
                (list-mode-evil-test--binding "k")))
    (should (eq 'evil-goto-line
                (list-mode-evil-test--binding "G")))))

(ert-deftest list-mode-evil-visual-selection-answers-region-rows ()
  "A visual line range reaches the region reader of the base mode.
The range starts at the row at point, not at the top of the table."
  (let ((b (list-mode-test-row "b" "beta"))
        (c (list-mode-test-row "c" "gamma")))
    (with-temp-buffer
      (list-mode-test-mode)
      (evil-local-mode 1)
      (evil-normal-state)
      (list-mode-set-rows (list (list-mode-test-row "a" "alpha") b c))
      (list-mode-test--goto-row "b")
      (evil-visual-line)
      (call-interactively 'evil-next-line)
      (should (equal (list b c) (list-mode-region-rows))))))

(ert-deftest list-mode-evil-expanded-range-reaches-the-line-below ()
  "A linewise range ends on the line below, so a command excludes the newline.
The expanded range of a linewise selection ends at the beginning of the
line below the selection, which names a row of its own, so a command of
the layer carries `:exclude-newline', and the newline of the last
selected row then names that row alone."
  (let ((a (list-mode-test-row "a" "alpha"))
        (b (list-mode-test-row "b" "beta"))
        (c (list-mode-test-row "c" "gamma")))
    (with-temp-buffer
      (list-mode-test-mode)
      (evil-local-mode 1)
      (evil-normal-state)
      (list-mode-set-rows (list a b c))
      (setq-local transient-mark-mode t)
      (goto-char (point-min))
      (push-mark (point) t t)
      (goto-char (line-beginning-position 3))
      (should (equal (list a b c) (list-mode-region-rows)))
      (goto-char (1- (line-beginning-position)))
      (should (equal (list a b) (list-mode-region-rows))))))

(ert-deftest list-mode-evil-tab-expands-the-row-at-point ()
  "The bound key runs the expansion of the base mode."
  (let ((row (list-mode-test-row
              "a" "alpha"
              :kids (list (list-mode-test-row "a1" "one")))))
    (with-temp-buffer
      (list-mode-test-mode)
      (list-mode-set-rows (list row))
      (evil-normal-state)
      (goto-char (point-min))
      (call-interactively (list-mode-evil-test--binding "TAB"))
      (should (list-row-expanded row))
      (should (equal '("a" "a1") (list-mode-test--visible-keys))))))

(ert-deftest list-mode-evil-mode-off-restores-the-state-keys ()
  "Turning the layer off gives the normal state its own keys back."
  (with-temp-buffer
    (list-mode-test-mode)
    (evil-normal-state)
    (list-mode-evil-mode -1)
    (should (eq 'evil-jump-forward
                (list-mode-evil-test--binding "TAB")))))

(ert-deftest list-mode-evil-mode-declares-its-mode ()
  "The evil minor mode applies to `list-mode' tables."
  (should (equal (command-modes 'list-mode-evil-mode) '(list-mode))))

(ert-deftest list-mode-evil-insert-commands-jump-to-prompt ()
  "Insert commands move to the prompt input and enter Insert state."
  (let ((list-mode-test-prompt-prefix "$ ")
        (list-mode-test-prompt-disabled-text "[disabled]")
        (list-mode-test-prompt-enabled t)
        (list-mode-test-prompt-submissions nil))
    (with-temp-buffer
      (list-mode-test-prompt-mode)
      (list-mode-set-rows (list (list-mode-test-row "a" "alpha")))
      (list-mode-prompt-set-input "echo draft")
      (evil-normal-state)
      (goto-char (point-min))
      (run-hooks 'post-command-hook)
      (should (eq (list-mode-evil-test--binding "i")
                  'list-mode-evil-insert-at-prompt-end))
      (should (eq (list-mode-evil-test--binding "a")
                  'list-mode-evil-insert-at-prompt-end))
      (should (eq (list-mode-evil-test--binding "A")
                  'list-mode-evil-insert-at-prompt-end))
      (should (eq (list-mode-evil-test--binding "O")
                  'list-mode-evil-insert-at-prompt-end))
      (should (eq (list-mode-evil-test--binding "I")
                  'list-mode-evil-insert-at-prompt-start))
      (should (eq (list-mode-evil-test--binding "gI")
                  'list-mode-evil-insert-at-prompt-start))
      (let ((start (list-mode-prompt-input-start))
            (end (point-max)))
        (dolist (case `(("i" . ,end)
                        ("a" . ,end)
                        ("A" . ,end)
                        ("O" . ,end)
                        ("I" . ,start)
                        ("gI" . ,start)))
          (evil-normal-state)
          (goto-char (point-min))
          (run-hooks 'post-command-hook)
          (call-interactively (list-mode-evil-test--binding (car case)))
          (should (evil-insert-state-p))
          (should (= (point) (cdr case)))
          (should (list-mode-prompt-in-prompt-p))))
      (evil-normal-state)
      (goto-char (point-min))
      (let ((list-mode-test-prompt-enabled nil))
        (list-mode-reprint)
        (goto-char (point-min))
        (should-error
         (call-interactively #'list-mode-evil-insert-at-prompt-end)
         :type 'user-error)
        (should-error
         (call-interactively #'list-mode-evil-insert-at-prompt-start)
         :type 'user-error)))))

(ert-deftest list-mode-evil-change-line-clears-the-prompt ()
  "The `cc' shortcut clears the prompt and enters Insert state everywhere."
  (let ((list-mode-test-prompt-prefix "$ ")
        (list-mode-test-prompt-disabled-text "[disabled]")
        (list-mode-test-prompt-enabled t)
        (list-mode-test-prompt-submissions nil))
    (with-temp-buffer
      (list-mode-test-prompt-mode)
      (list-mode-set-rows (list (list-mode-test-row "a" "alpha")))
      (list-mode-prompt-set-input "echo draft")
      (evil-normal-state)
      (goto-char (point-min))
      (run-hooks 'post-command-hook)
      (let ((before (buffer-substring-no-properties
                     (point-min) (list-mode-prompt-input-start))))
        (list-mode-evil-test--change-line)
        (should (evil-insert-state-p))
        (should (equal (list-mode-prompt-input) ""))
        (should (= (point) (list-mode-prompt-input-start)))
        (should (list-mode-prompt-in-prompt-p))
        (should (equal (buffer-substring-no-properties
                        (point-min) (list-mode-prompt-input-start))
                       before)))
      (evil-normal-state)
      (list-mode-prompt-set-input "echo again")
      (goto-char (+ (list-mode-prompt-input-start) 2))
      (run-hooks 'post-command-hook)
      (list-mode-evil-test--change-line)
      (should (evil-insert-state-p))
      (should (equal (list-mode-prompt-input) ""))
      (should (= (point) (list-mode-prompt-input-start)))
      (evil-normal-state)
      (goto-char (point-min))
      (let ((list-mode-test-prompt-enabled nil))
        (list-mode-reprint)
        (goto-char (point-min))
        (should-error (list-mode-evil-test--change-line)
                      :type 'user-error)))))

(ert-deftest list-mode-evil-change-delegates-other-motions ()
  "A change motion other than `cc' delegates to `evil-change'."
  (let ((list-mode-test-prompt-prefix "$ ")
        (list-mode-test-prompt-disabled-text "[disabled]")
        (list-mode-test-prompt-enabled t)
        (list-mode-test-prompt-submissions nil))
    (with-temp-buffer
      (list-mode-test-prompt-mode)
      (list-mode-set-rows (list (list-mode-test-row "a" "alpha")))
      (list-mode-prompt-set-input "echo draft")
      (evil-normal-state)
      (goto-char (point-min))
      (run-hooks 'post-command-hook)
      (let ((calls nil))
        (cl-letf (((symbol-function 'evil-change)
                   (lambda (&rest args) (setq calls args)))
                  ((symbol-function 'evil-extract-count)
                   (lambda (&rest _) (list nil nil (kbd "c") nil))))
          (let ((unread-command-events (list ?w)))
            (call-interactively (list-mode-evil-test--binding "c"))))
        (should (consp calls))
        (should-not (evil-insert-state-p))
        (should (equal (list-mode-prompt-input) "echo draft"))))))

(ert-deftest list-mode-evil-prompt-submits-and-keeps-table-keys ()
  "On the prompt, RET submits, while table rows keep the table keys."
  (let ((list-mode-test-prompt-prefix "$ ")
        (list-mode-test-prompt-disabled-text "[disabled]")
        (list-mode-test-prompt-enabled t)
        (list-mode-test-prompt-submissions nil))
    (with-temp-buffer
      (list-mode-test-prompt-mode)
      (list-mode-set-rows (list (list-mode-test-row "a" "alpha")))
      (evil-normal-state)
      (should (list-mode-prompt-in-prompt-p))
      (should (eq (list-mode-evil-test--binding "RET")
                  'list-mode-prompt-submit))
      (evil-insert-state)
      (should (eq (list-mode-evil-test--binding "RET")
                  'list-mode-prompt-submit))
      (should (eq (list-mode-evil-test--binding "a")
                  'list-mode-prompt-self-insert))
      (list-mode-prompt-set-input "echo hi")
      (list-mode-prompt-submit)
      (should (equal list-mode-test-prompt-submissions '("echo hi")))
      (evil-normal-state)
      (goto-char (point-min))
      (run-hooks 'post-command-hook)
      (should (eq (list-mode-evil-test--binding "RET")
                  'list-mode-visit-row))
      (should (eq (list-mode-evil-test--binding "d")
                  'list-mode-show-detail)))))

(provide 'list-mode-evil-test)
;;; list-mode-evil-test.el ends here
