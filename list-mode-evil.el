;;; list-mode-evil.el --- Evil bindings for list-mode tables -*- lexical-binding: t; -*-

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

;; Optional evil layer for `list-mode'.  The package does not depend
;; on evil, so a user without it installs nothing.  The entry library
;; loads this file once evil loads, and enables `list-mode-evil-mode'
;; in every list table while the option `list-mode-evil-auto-enable'
;; holds, which is the default.  A user who wants the bindings without
;; that wait loads the file and turns the mode on:
;;
;;   (require 'list-mode-evil)
;;   (list-mode-evil-mode 1)
;;
;; The load that the entry library starts runs inside
;; `evil-after-load-hook', which evil calls before it provides its
;; feature, so this file requires evil only when its functions are
;; absent.
;;
;; Evil state maps take precedence over a major mode map, so a command
;; key reaches a list buffer only through a state binding.
;; `list-mode-evil-mode' is a buffer-local minor mode, and
;; `evil-define-minor-mode-key' puts its map ahead of the state maps
;; while the mode variable holds a value.  The evil motions stay
;; untouched: `j', `k', `gg', `G', `C-d', `C-u', `/', `n' and `N'
;; keep their meaning.
;;
;;   TAB      expand or collapse the row at point
;;   RET      visit the row at point
;;   o        visit the row at point in another window
;;   d        show the details of the row at point
;;   zo       expand the row at point
;;   zc       collapse the row at point
;;   za       expand or collapse the row at point
;;   zR       expand every row that the table shows
;;   zM       collapse every row that the table shows
;;   S        sort by the column at point
;;   <mouse-2> visit the row under the mouse
;;
;; On the editable trailing prompt of `list-mode-prompt.el', RET
;; submits the prompt in the normal state and the prompt keymap keeps
;; the other text-editing keys.  Insert commands jump to the prompt and
;; enter Insert state: `i', `a', `A' and `O' go to the end of the
;; prompt input, while `I' and `gI' go to its beginning.  The `cc'
;; shortcut clears the prompt input and enters Insert state, wherever
;; point is.
;;
;; A detail buffer remaps `evil-ret' to `list-detail-visit-value' in
;; `list-detail-mode-map', so its normal-state RET visits the value at
;; point without this minor mode.
;;
;; Design notes for a change in this file:
;;
;; - `evil-define-key' is a macro, so the table goes through the
;;   function `evil-define-minor-mode-key' instead.  A string key is
;;   parsed with `key-parse' first, because `define-key' reads "TAB" as
;;   four characters.  A remap entry stays a `[remap COMMAND]' vector:
;;   `key-parse' would turn the vector into literal characters.
;; - TAB is C-i, the jump of the evil jump list, in the normal state.
;;   A list table expands a row instead, which is the whole point of
;;   the mode.
;; - `o' opens a line below in the normal state, which a read-only
;;   table cannot do, so the layer visits the row in another window
;;   there.
;; - Turning the minor mode off needs no key removal: Emacs activates
;;   the map of `evil-define-minor-mode-key' only while the mode
;;   variable holds a value.
;; - The prompt insert commands live here and not in
;;   `list-mode-prompt.el', because they enter the evil Insert state,
;;   and the prompt module stays free of evil.
;; - `cc' is not a command of its own: it is the `c' operator with the
;;   linewise shortcut motion `evil-line-or-visual-line'.  Remapping
;;   `evil-change' to a custom operator keeps the single `c' waiting
;;   for a motion, redirects the linewise shortcut to the prompt and
;;   delegates every other motion to `evil-change'.

;;; Code:

(declare-function evil-change "evil-commands" (beg end &optional type register yank-handler delete-func))
(declare-function evil-command-properties "evil-common" (command))
(declare-function evil-define-minor-mode-key "evil" (state mode key def))
(declare-function evil-insert "evil-commands" (count &optional vcount skip-empty-lines))
(declare-function evil-operator-range "evil-macros" (&optional return-type))
(declare-function evil-set-command-properties "evil-common" (command &rest properties))
(declare-function evil-set-marker "evil-common" (char &optional pos advance))
(declare-function evil-visual-rotate "evil-commands" (corner &optional beg end type))
(declare-function evil-visual-state-p "evil-states" (&optional state))
(declare-function evil-yank-handler "evil-common" (&optional motion))
(declare-function list-mode-prompt-focus "list-mode-prompt" ())
(declare-function list-mode-prompt-input-start "list-mode-prompt" ())
(declare-function list-mode-prompt-set-input "list-mode-prompt" (text))
(declare-function list-mode-prompt-submit "list-mode-prompt" ())

(defvar evil-inhibit-operator-value)
(defvar evil-operator-start-col)
(defvar evil-this-motion)
(defvar evil-this-operator)
(defvar evil-this-register)

;; Evil defines `evil-define-minor-mode-key' before it provides its
;; feature, and `evil-after-load-hook' runs between the two, so a plain
;; `require' of evil recurses at that moment.  Load evil only when its
;; functions are absent.
(unless (fboundp 'evil-define-minor-mode-key)
  (require 'evil))

(eval-when-compile
  (unless (fboundp 'evil-define-operator)
    (require 'evil)))

(require 'list-mode)

(defun list-mode-evil--insert-at-prompt (beginning &optional clear)
  "Enter Insert state in the prompt.
Move to the beginning of the prompt input when BEGINNING is non-nil,
otherwise to its end.  With CLEAR non-nil, clear the prompt input
first."
  (let ((start (and (fboundp 'list-mode-prompt-input-start)
                    (list-mode-prompt-input-start))))
    (unless start
      (user-error "The prompt is not editable"))
    (if clear
        (progn
          (list-mode-prompt-set-input "")
          (when beginning
            (goto-char (list-mode-prompt-input-start))))
      (list-mode-prompt-focus)
      (when beginning
        (goto-char start)))
    (evil-insert 1)))

(defun list-mode-evil-insert-at-prompt-end ()
  "Move to the end of the prompt input and enter Insert state."
  (interactive)
  (list-mode-evil--insert-at-prompt nil))

(defun list-mode-evil-insert-at-prompt-start ()
  "Move to the beginning of the prompt input and enter Insert state."
  (interactive)
  (list-mode-evil--insert-at-prompt t))

(evil-define-operator list-mode-evil-change
    (beg end type register yank-handler delete-func)
  "Change text from BEG to END with TYPE.
On the linewise `cc' shortcut, clear the prompt input and enter
Insert state.  Otherwise delegate to `evil-change'."
  (interactive "<R><x><y>")
  (if (eq evil-this-motion 'evil-line-or-visual-line)
      (progn
        (list-mode-evil--insert-at-prompt t t)
        (setq evil-this-register nil))
    (evil-change beg end type register yank-handler delete-func)))

(defvar list-mode-evil-keys
  '(([remap evil-ret] . list-mode-visit-row)
    ([remap evil-insert] . list-mode-evil-insert-at-prompt-end)
    ([remap evil-append] . list-mode-evil-insert-at-prompt-end)
    ([remap evil-insert-line] . list-mode-evil-insert-at-prompt-start)
    ([remap evil-append-line] . list-mode-evil-insert-at-prompt-end)
    ([remap evil-insert-0-line] . list-mode-evil-insert-at-prompt-start)
    ([remap evil-open-above] . list-mode-evil-insert-at-prompt-end)
    ([remap evil-change] . list-mode-evil-change)
    ([remap evil-open-below] . list-mode-visit-row-other-window)
    ([remap evil-change-whole-line] . list-mode-sort)
    ("d" . list-mode-show-detail)
    ("TAB" . list-mode-toggle-row)
    ("zo" . list-mode-expand-row)
    ("zc" . list-mode-collapse-row)
    ("za" . list-mode-toggle-row)
    ("zR" . list-mode-expand-all)
    ("zM" . list-mode-collapse-all)
    ("<mouse-2>" . list-mode-mouse-visit))
  "Keys that `list-mode-evil-mode' binds in the normal state.
A key is a key string or a `[remap COMMAND]' vector, and the value
is the command to run.")

(defun list-mode-evil--key (key)
  "Return KEY as a key sequence for `define-key'."
  (if (stringp key) (key-parse key) key))

(evil-define-minor-mode-key 'normal 'list-mode-prompt-local-mode
                            (kbd "RET") #'list-mode-prompt-submit)

(defun list-mode-evil--install ()
  "Bind `list-mode-evil-keys' for the current buffer."
  (dolist (pair list-mode-evil-keys)
    (evil-define-minor-mode-key 'normal 'list-mode-evil-mode
                                (list-mode-evil--key (car pair))
                                (cdr pair))))

(defun list-mode-evil--auto-enable ()
  "Enable `list-mode-evil-mode' in a list table when the option allows."
  (when list-mode-evil-auto-enable
    (list-mode-evil-mode 1)))

;;;###autoload
(define-minor-mode list-mode-evil-mode
  "Evil bindings for the list table of the current buffer.
The mode binds the commands of `list-mode' in the normal evil
state, and the keys of the major mode reach every other state."
  :interactive (list-mode)
  :lighter nil
  :group 'list
  (when list-mode-evil-mode
    (list-mode-evil--install)))

(provide 'list-mode-evil)
;;; list-mode-evil.el ends here
