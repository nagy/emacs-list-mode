;;; list-mode-url.el --- URL values of list-mode tables -*- lexical-binding: t; -*-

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

;; The layer that prints a `url' record as a typed value.  It loads on
;; demand: the default methods of `list-value-text' and its family load
;; the layer of a type on the first value of that type, and a `url'
;; value cannot exist before `url-parse' loaded, so the layer is there
;; to load.
;;
;; The layer sits in its own file because `cl-defmethod' refuses a
;; struct type whose `cl-defstruct' did not run yet: the method would
;; fail at byte-compile time with "Unknown specializer url".  A
;; `with-eval-after-load' would also work, but package-lint refuses
;; that form in a package.
;;
;; `url-recreate-url' answers the text that the record stands for, and
;; the text carries the record under the `list-value' property.  The
;; browser, `thing-at-point' and a command that copies the value
;; therefore read the value itself and never a shortened label.
;;
;; The display text is shortened the way the rest of the reader's
;; Emacs shortens one: when `buffer-url' is loaded,
;; `buffer-url-pretty-print' applies `buffer-url-shorten-alist', so a
;; reader sees the short label of a host.  The package headers name no
;; buffer-url dependency, and `fboundp' guards the call.

;;; Code:

(require 'cl-lib)
(require 'url-parse)

(require 'list-mode-value)

(declare-function buffer-url-pretty-print "buffer-url")

(cl-defmethod list-value-text ((value url))
  "Return VALUE as the shortened URL that it stands for.
When buffer-url is loaded, `buffer-url-pretty-print' applies
`buffer-url-shorten-alist', so a reader sees the short label of a
host.  The text keeps the URL under the `list-value' property, so the
browser, `thing-at-point' and a copy of the value read the full URL."
  (let* ((url (url-recreate-url value))
         (text (if (fboundp 'buffer-url-pretty-print)
                   (buffer-url-pretty-print url)
                 url)))
    (propertize text
                'list-value value
                'face 'list-value-link
                'mouse-face 'highlight
                'follow-link t
                'help-echo (format "Browse %s" url))))

(cl-defmethod list-value-visit ((value url))
  "Browse the URL that VALUE stands for."
  (browse-url (url-recreate-url value)))

(cl-defmethod list-value-things ((value url))
  "Return VALUE as the URL that `thing-at-point' names."
  (list (cons 'url (url-recreate-url value))))

(provide 'list-mode-url)
;;; list-mode-url.el ends here
