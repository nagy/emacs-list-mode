;;; list-mode-ts.el --- Timestamp values of list-mode tables -*- lexical-binding: t; -*-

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

;; The optional layer that prints a `ts' timestamp as a typed value.
;; The base library never requires `ts', and this file loads on the
;; first timestamp value: the default method of `list-value-text' loads
;; the layer of the type of a value, and a `ts' record cannot exist
;; before `ts' itself loaded.  The package headers name no `ts'
;; dependency, and the flake carries it in `buildRequires' so the file
;; compiles and its test runs.

;;; Code:

(require 'cl-lib)
(require 'ts)

(require 'list-mode-value)

(cl-defmethod list-value-text ((value ts))
  "Return VALUE as a formatted timestamp.
The text carries the value itself, so a command reads the timestamp
and not the printed date, and the help text names the absolute time
and how long ago it was."
  (let* ((time (ts-unix value))
         (absolute (format-time-string "%A %d %B %Y, %H:%M:%S %Z" time))
         (delta (- (float-time) time))
         (ago (ts-human-format-duration (abs delta))))
    (propertize (ts-format value)
                'list-value value
                'face 'list-value-time
                'mouse-face 'highlight
                'help-echo (if (>= delta 0)
                               (format "%s ago: %s" ago absolute)
                             (format "%s from now: %s" ago absolute)))))

(provide 'list-mode-ts)
;;; list-mode-ts.el ends here
