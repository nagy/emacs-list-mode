;;; list-mode-prompt.el --- Editable trailing prompt for list tables -*- lexical-binding: t; -*-

;; Copyright (C) 2026  Daniel Nagy
;;
;; Author: Daniel Nagy <danielnagy@posteo.de>
;; URL: https://github.com/nagy/emacs-list-mode
;; Keywords: convenience

;; This file is not part of GNU Emacs.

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

;; An editable trailing prompt below a list table.  A derived mode
;; sets its callbacks, enables `list-mode-prompt-mode' and gets a
;; prompt whose prefix is read-only and whose input survives a render.
;;
;;   (setq-local list-mode-prompt-prefix-function
;;               (lambda () "/tmp $ "))
;;   (setq-local list-mode-prompt-submit-function
;;               (lambda (input) (message "%s" input)))
;;   (list-mode-prompt-mode 1)
;;
;; The prompt owns the buffer mechanics that a table with an editable
;; tail needs: the table is read-only, the prefix stays out of reach of
;; point and edits, and the input keeps its text, point offset and
;; window points across a reprint.  The mode supplies only what the
;; prompt means: the prefix text, the submit action, whether it is
;; editable, the text shown when it is disabled, and its history
;; contents.
;;
;; Design notes for a change in this file:
;;
;; - The prompt records its state in `list-mode-before-render-functions'
;;   before the table render replaces the buffer text, and writes itself
;;   back in `list-mode-after-render-functions'.  The state is read
;;   from the buffer at the render boundary, not tracked after every
;;   command, so a programmatic render sees the same text that point
;;   sees.
;; - The prompt keymap lives in a separate local minor mode that turns
;;   on only while point is on the prompt line, including a disabled
;;   prompt.  The table keys of the major mode otherwise shadow text
;;   insertion and the RET, M-p and M-n prompt commands.
;; - The prefix carries `rear-nonsticky', so inserted input does not
;;   inherit the read-only, intangible or face properties of the
;;   prefix.  A `list-mode-prompt' text property marks the prompt
;;   start, so a marker that a print outside the render hooks moved
;;   into the table names no prompt.  Faces already on the prefix
;;   string stay, and the stretches without a face take
;;   `minibuffer-prompt'.
;; - History is a buffer-local list of submitted strings, newest first.
;;   The prompt owns only the navigation state; a mode decides what
;;   counts as a submitted input.

;;; Code:

(require 'cl-lib)
(require 'cursor-sensor)
(require 'list-mode)

(defgroup list-prompt nil
  "Editable trailing prompt for `list-mode' tables."
  :group 'list
  :prefix "list-mode-prompt-")

(defvar-local list-mode-prompt-prefix-function nil
  "Function that returns the read-only prefix of the prompt.
It is called without arguments when the prompt renders.")

(defvar-local list-mode-prompt-submit-function nil
  "Function that handles a submitted prompt input.
It is called with the input string when `list-mode-prompt-submit'
runs.")

(defvar-local list-mode-prompt-enabled-function nil
  "Function that says whether the prompt is editable.
It is called without arguments, and a nil value means that the
prompt is always editable.")

(defvar-local list-mode-prompt-disabled-text "[disabled]"
  "Read-only text shown in place of the prompt when it is disabled.")

(defvar-local list-mode-prompt-history nil
  "Submitted prompt inputs of the current buffer, newest first.")

(defvar-local list-mode-prompt--history-index nil
  "Index into `list-mode-prompt-history', or nil outside history.")

(defvar-local list-mode-prompt--history-draft ""
  "Prompt input saved before the user started browsing history.")

(defvar-local list-mode-prompt--marker nil
  "Marker at the start of the rendered prompt, or nil.")

(defvar-local list-mode-prompt--prefix-length 0
  "Length of the read-only prompt prefix.")

(defvar-local list-mode-prompt--editable nil
  "Non-nil when the rendered prompt is editable.")

(defvar-local list-mode-prompt--draft ""
  "The prompt input text captured for the next render.")

(defvar-local list-mode-prompt--active nil
  "Non-nil when point was on the prompt before the last render.")

(defvar-local list-mode-prompt--offset 0
  "Point offset inside the prompt input before the last render.")

(defvar-local list-mode-prompt--window-points nil
  "Point records of non-selected windows on the prompt at the last capture.")

(defvar-local list-mode-prompt--mode-on nil
  "Non-nil while `list-mode-prompt-mode' is active.")

(defvar-local list-mode-prompt--saved-buffer-read-only nil
  "Value of `buffer-read-only' before the prompt mode enabled.")

(defvar-local list-mode-prompt--saved-cursor-intangible nil
  "Value of `cursor-intangible-mode' before the prompt mode enabled.")

(defvar-local list-mode-prompt--needs-render nil
  "Non-nil when enabling the prompt should reprint the table.")

(defun list-mode-prompt--prompt-start ()
  "Return the start of the rendered prompt, or nil."
  (when (and list-mode-prompt--marker
             (marker-position list-mode-prompt--marker))
    (let ((position (marker-position list-mode-prompt--marker)))
      (when (and (<= (point-min) position)
                 (<= position (point-max))
                 (or (eq (get-text-property
                          position 'list-mode-prompt)
                         t)
                     (and list-mode-prompt--editable
                          (zerop list-mode-prompt--prefix-length))))
        position))))

(defun list-mode-prompt-in-prompt-p ()
  "Return non-nil when point is on the prompt line."
  (when-let* ((start (list-mode-prompt--prompt-start)))
    (>= (point) start)))

(defun list-mode-prompt-input-start ()
  "Return the start of the editable prompt input, or nil."
  (when (and list-mode-prompt--editable
             (list-mode-prompt--prompt-start))
    (+ (list-mode-prompt--prompt-start)
       list-mode-prompt--prefix-length)))

(defun list-mode-prompt-input ()
  "Return the current prompt input string."
  (if-let* ((start (list-mode-prompt-input-start)))
      (buffer-substring-no-properties start (point-max))
    list-mode-prompt--draft))

(defun list-mode-prompt--enabled-p ()
  "Return non-nil when the prompt should render as editable."
  (or (null list-mode-prompt-enabled-function)
      (funcall list-mode-prompt-enabled-function)))

(defun list-mode-prompt--update-keymap ()
  "Enable the prompt keymap only while point is on the prompt line."
  (let ((position (if list-mode-prompt--editable
                      (list-mode-prompt-input-start)
                    (list-mode-prompt--prompt-start))))
    (list-mode-prompt-local-mode
     (if (and position (>= (point) position)) 1 -1))))

(defun list-mode-prompt--window-points-capture ()
  "Return point records of non-selected windows on the prompt.
Each record is a list of the window, its offset from the prompt start
and, when the prompt is editable, its offset from the input start."
  (when-let* ((start (list-mode-prompt--prompt-start)))
    (let ((input-start (list-mode-prompt-input-start))
          (selected (selected-window))
          records)
      (dolist (window (get-buffer-window-list (current-buffer) nil t))
        (unless (eq window selected)
          (let ((point (window-point window)))
            (when (>= point start)
              (push (list window
                          (max 0 (- point start))
                          (and input-start
                               (max 0 (- point input-start))))
                    records)))))
      (nreverse records))))

(defun list-mode-prompt--before-render ()
  "Record the prompt state before the table render replaces its text."
  (when-let* ((start (list-mode-prompt--prompt-start)))
    (let ((point (point)))
      (setq-local list-mode-prompt--active (>= point start))
      (when list-mode-prompt--editable
        (let ((input-start (+ start list-mode-prompt--prefix-length)))
          (setq-local list-mode-prompt--draft
                      (buffer-substring-no-properties
                       input-start (point-max)))
          (when list-mode-prompt--active
            (setq-local list-mode-prompt--offset
                        (max 0 (- point input-start))))))
      (setq-local list-mode-prompt--window-points
                  (list-mode-prompt--window-points-capture))))
  (when list-mode-prompt--marker
    (set-marker list-mode-prompt--marker nil)))

(defun list-mode-prompt--restore-window-points (start input-start)
  "Restore window points from `list-mode-prompt--window-points'.
START is the new start of the prompt line.  INPUT-START is the new
start of the prompt input, or nil when the prompt is disabled."
  (dolist (record list-mode-prompt--window-points)
    (let ((window (car record))
          (start-offset (nth 1 record))
          (input-offset (nth 2 record)))
      (when (and (window-live-p window)
                 (eq (window-buffer window) (current-buffer))
                 (not (eq window (selected-window))))
        (set-window-point
         window
         (if input-start
             (let ((offset (or input-offset
                               (max 0 (- start-offset
                                         (- input-start start))))))
               (min (point-max) (+ input-start offset)))
           (min (point-max) (+ start start-offset))))))))

(defun list-mode-prompt--recenter-prompt-windows (start)
  "Put the prompt at the bottom of windows whose point is on it.
START is the beginning of the prompt line."
  (dolist (window (get-buffer-window-list (current-buffer) nil t))
    (let ((position (if (eq window (selected-window))
                        (point)
                      (window-point window))))
      (when (>= position start)
        (with-selected-window window
          (recenter -1))))))

(defun list-mode-prompt--render ()
  "Append the prompt at the end of the rendered table."
  (let* ((inhibit-read-only t)
         (start (point-max))
         (saved-point (point))
         (live (list-mode-prompt--enabled-p))
         (was-active list-mode-prompt--active)
         (offset (max 0 list-mode-prompt--offset))
         (draft (or list-mode-prompt--draft ""))
         (marker list-mode-prompt--marker))
    (goto-char start)
    (if live
        (let ((prefix (or (and list-mode-prompt-prefix-function
                               (funcall list-mode-prompt-prefix-function))
                          "")))
          (insert (propertize (list-mode--paint-unfaced prefix 'minibuffer-prompt)
                              'read-only t
                              'list-mode-prompt t
                              'cursor-intangible t))
          (when (> (point) start)
            (put-text-property (1- (point)) (point) 'rear-nonsticky t))
          (set-marker marker start)
          (setq-local list-mode-prompt--prefix-length (length prefix)
                      list-mode-prompt--editable t)
          (let ((input-start (point)))
            (insert draft)
            (when (> start (point-min))
              (add-text-properties (point-min) start '(read-only t))
              (put-text-property (1- start) start 'rear-nonsticky t))
            (if was-active
                (goto-char (min (point-max) (+ input-start offset)))
              (goto-char saved-point)
              (when (and (>= (point) start) (< (point) input-start))
                (goto-char input-start)))
            (list-mode-prompt--restore-window-points start input-start)
            (when was-active
              (list-mode-prompt--recenter-prompt-windows start))))
      (insert (propertize (or list-mode-prompt-disabled-text "[disabled]")
                          'read-only t
                          'list-mode-prompt t
                          'rear-nonsticky t
                          'face 'shadow))
      (set-marker marker start)
      (setq-local list-mode-prompt--prefix-length 0
                  list-mode-prompt--editable nil)
      (when (> start (point-min))
        (add-text-properties (point-min) start '(read-only t))
        (put-text-property (1- start) start 'rear-nonsticky t))
      (if was-active
          (goto-char (point-max))
        (goto-char saved-point))
      (list-mode-prompt--restore-window-points start nil)
      (when was-active
        (list-mode-prompt--recenter-prompt-windows start)))
    (list-mode-prompt--update-keymap)))

(defun list-mode-prompt--post-command ()
  "Keep point out of the prompt prefix and update the prompt keymap."
  (when list-mode-prompt--editable
    (when-let* ((start (list-mode-prompt--prompt-start)))
      (let ((input-start (+ start list-mode-prompt--prefix-length)))
        (when (and (>= (point) start)
                   (< (point) input-start))
          (goto-char input-start)))))
  (list-mode-prompt--update-keymap))

(defun list-mode-prompt--replace-input (text)
  "Replace the prompt input with TEXT and focus the prompt."
  (let ((start (list-mode-prompt-input-start)))
    (unless start
      (user-error "The prompt is not editable"))
    (let ((inhibit-read-only t))
      (goto-char start)
      (delete-region start (point-max))
      (insert text)
      (goto-char (point-max)))
    (setq-local list-mode-prompt--draft text
                list-mode-prompt--active t
                list-mode-prompt--offset (length text))
    (list-mode-prompt--update-keymap)))

(defun list-mode-prompt-set-input (text)
  "Replace the prompt input with TEXT and focus the prompt.
History browsing starts over."
  (list-mode-prompt--replace-input text)
  (setq-local list-mode-prompt--history-index nil
              list-mode-prompt--history-draft ""))

(defun list-mode-prompt-add-history (input)
  "Add INPUT to the prompt history of the current buffer."
  (setq-local list-mode-prompt-history
              (cons input list-mode-prompt-history)
              list-mode-prompt--history-index nil
              list-mode-prompt--history-draft ""))

(defun list-mode-prompt-clear-history ()
  "Clear the prompt history of the current buffer."
  (setq-local list-mode-prompt-history nil
              list-mode-prompt--history-index nil
              list-mode-prompt--history-draft ""))

(defun list-mode-prompt--check-editable ()
  "Signal a `user-error' when the prompt is not editable."
  (unless (list-mode-prompt-input-start)
    (user-error "The prompt is not editable")))

(defun list-mode-prompt-submit ()
  "Pass the prompt input to `list-mode-prompt-submit-function'."
  (declare (modes list-mode))
  (interactive)
  (list-mode-prompt--check-editable)
  (unless list-mode-prompt-submit-function
    (user-error "No prompt submit function is set"))
  (funcall list-mode-prompt-submit-function
           (list-mode-prompt-input)))

(defun list-mode-prompt-focus ()
  "Move point to the end of the prompt.
Signal a `user-error' when the prompt is not shown."
  (declare (modes list-mode))
  (interactive)
  (unless (list-mode-prompt--prompt-start)
    (user-error "The prompt is not shown"))
  (goto-char (point-max))
  (list-mode-prompt--update-keymap))

(defun list-mode-prompt-previous ()
  "Replace the prompt input with the previous submitted input."
  (declare (modes list-mode))
  (interactive)
  (list-mode-prompt--check-editable)
  (when list-mode-prompt-history
    (if (null list-mode-prompt--history-index)
        (progn
          (setq-local list-mode-prompt--history-draft
                      (list-mode-prompt-input))
          (setq-local list-mode-prompt--history-index 0))
      (setq-local list-mode-prompt--history-index
                  (min (1- (length list-mode-prompt-history))
                       (1+ list-mode-prompt--history-index))))
    (list-mode-prompt--replace-input
     (nth list-mode-prompt--history-index list-mode-prompt-history))))

(defun list-mode-prompt-next ()
  "Replace the prompt input with the next newer history input."
  (declare (modes list-mode))
  (interactive)
  (list-mode-prompt--check-editable)
  (when list-mode-prompt--history-index
    (if (<= list-mode-prompt--history-index 0)
        (progn
          (setq-local list-mode-prompt--history-index nil)
          (list-mode-prompt--replace-input list-mode-prompt--history-draft))
      (setq-local list-mode-prompt--history-index
                  (1- list-mode-prompt--history-index))
      (list-mode-prompt--replace-input
       (nth list-mode-prompt--history-index list-mode-prompt-history)))))

(defun list-mode-prompt-self-insert (arg)
  "Insert ARG copies of the typed character on the prompt line."
  (declare (modes list-mode))
  (interactive "p")
  (self-insert-command arg))

(defun list-mode-prompt-delete-backward-char ()
  "Delete the character before point, stopping at the input start."
  (declare (modes list-mode))
  (interactive)
  (let ((start (list-mode-prompt-input-start)))
    (when (and start (> (point) start))
      (delete-char -1))))

(defun list-mode-prompt-delete-char ()
  "Delete the character after point inside the prompt input."
  (declare (modes list-mode))
  (interactive)
  (let ((start (list-mode-prompt-input-start)))
    (when (and start (< (point) (point-max)))
      (delete-char 1))))

(defvar-keymap list-mode-prompt-map
  :doc "Keymap active while point is on a list prompt."
  "RET" #'list-mode-prompt-submit
  "M-p" #'list-mode-prompt-previous
  "M-n" #'list-mode-prompt-next
  "DEL" #'list-mode-prompt-delete-backward-char
  "<backspace>" #'list-mode-prompt-delete-backward-char
  "<delete>" #'list-mode-prompt-delete-char
  "TAB" #'self-insert-command)

(define-key list-mode-prompt-map [remap self-insert-command]
            #'list-mode-prompt-self-insert)

(dolist (event (number-sequence #x20 #x7e))
  (define-key list-mode-prompt-map (vector event) #'self-insert-command))

(define-minor-mode list-mode-prompt-local-mode
  "Minor mode active while point is on the prompt line."
  :init-value nil
  :lighter nil
  :interactive nil
  :group 'list-prompt
  :keymap list-mode-prompt-map)

;;;###autoload
(define-minor-mode list-mode-prompt-mode
  "Show an editable trailing prompt below the table.
The derived mode sets `list-mode-prompt-prefix-function',
`list-mode-prompt-submit-function' and the optional prompt
variables before it enables this mode.  The prompt is appended
after each render and keeps its draft, point and window points."
  :init-value nil
  :lighter nil
  :interactive (list-mode)
  :group 'list-prompt
  (cond
   ((not list-mode-prompt-mode)
    (when list-mode-prompt--mode-on
      (when (list-mode-prompt-input-start)
        (setq-local list-mode-prompt--draft
                    (list-mode-prompt-input)))
      (let ((had-prompt (list-mode-prompt--prompt-start)))
        (setq-local list-mode-prompt--needs-render (and had-prompt t))
        (when had-prompt
          (let ((inhibit-read-only t))
            (delete-region had-prompt (point-max)))
          (set-marker list-mode-prompt--marker nil)))
      (setq-local list-mode-prompt--editable nil
                  list-mode-prompt--prefix-length 0)
      (remove-hook 'list-mode-before-render-functions
                   #'list-mode-prompt--before-render t)
      (remove-hook 'list-mode-after-render-functions
                   #'list-mode-prompt--render t)
      (remove-hook 'post-command-hook
                   #'list-mode-prompt--post-command t)
      (list-mode-prompt-local-mode -1)
      (cursor-intangible-mode
       (if list-mode-prompt--saved-cursor-intangible 1 -1))
      (setq-local buffer-read-only
                  list-mode-prompt--saved-buffer-read-only)
      (setq-local list-mode-prompt--mode-on nil)))
   ((not list-mode-prompt--mode-on)
    (setq-local list-mode-prompt--mode-on t
                list-mode-prompt--saved-buffer-read-only
                buffer-read-only
                list-mode-prompt--saved-cursor-intangible
                (and (bound-and-true-p cursor-intangible-mode) t))
    (setq-local buffer-read-only nil)
    (setq-local list-mode-prompt--marker (make-marker))
    (setq-local list-mode-prompt--prefix-length 0)
    (setq-local list-mode-prompt--editable nil)
    (setq-local list-mode-prompt--draft (or list-mode-prompt--draft ""))
    (setq-local list-mode-prompt--active t)
    (setq-local list-mode-prompt--offset (length list-mode-prompt--draft))
    (setq-local list-mode-prompt--window-points nil)
    (cursor-intangible-mode 1)
    (add-hook 'list-mode-before-render-functions
              #'list-mode-prompt--before-render nil t)
    (add-hook 'list-mode-after-render-functions
              #'list-mode-prompt--render nil t)
    (add-hook 'post-command-hook
              #'list-mode-prompt--post-command nil t)
    (when list-mode-prompt--needs-render
      (setq-local list-mode-prompt--needs-render nil)
      (list-mode-reprint)))))

(provide 'list-mode-prompt)
;;; list-mode-prompt.el ends here
