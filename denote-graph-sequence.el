;;; denote-graph-sequence.el --- Sequence links for denote-graph -*- lexical-binding: t -*-

;; Copyright (C) 2026  AAjakh

;; Author: AAjakh
;; Maintainer: AAjakh
;; URL: https://github.com/aajakh/denote-graph

;; This file is NOT part of GNU Emacs.

;; This program is free software; you can redistribute it and/or modify
;; it under the terms of the GNU General Public License as published by
;; the Free Software Foundation, either version 3 of the License, or
;; (at your option) any later version.
;;
;; This program is distributed in the hope that it will be useful,
;; but WITHOUT ANY WARRANTY; without even the implied warranty of
;; MERCHANTABILITY or FITNESS FOR A PARTICULAR PURPOSE.  See the
;; GNU General Public License for more details.
;;
;; You should have received a copy of the GNU General Public License
;; along with this program.  If not, see <https://www.gnu.org/licenses/>.

;;; Commentary:

;; The links between notes in a sequence of the denote-sequence
;; package: each note with a sequence links to the note with its parent
;; sequence.  These are not Denote links: they come from the file name
;; signature.
;;
;; Nothing here works out sequences: `denote-sequence-get-all-files'
;; gives the files with a sequence, read from `denote-data' when
;; `denote-data-mode' is on, and `denote-sequence-infer-parent' gives
;; the parent of each.  Without denote-sequence there are no sequence
;; links.

;;; Code:

(require 'denote-graph-core)
(require 'denote-sequence nil :noerror)

(declare-function denote-sequence-get-all-files "denote-sequence" (&optional files as-sequence-path-pairs))
(declare-function denote-sequence-infer-parent "denote-sequence" (sequence))

(defun denote-graph-sequence-available-p ()
  "Return non-nil if denote-sequence can give the sequence links."
  (and (featurep 'denote-sequence)
       (fboundp 'denote-sequence-infer-parent)))

(defun denote-graph-sequence-links ()
  "Return the sequence links as a list of (PARENT . CHILD) identifiers.
A note whose parent sequence no file has gets no link.  If more than one
file has a sequence, the first that `denote-sequence-get-all-files'
returns stands for it."
  (when (denote-graph-sequence-available-p)
    (denote-graph--ensure-cache)
    (let ((pairs (denote-sequence-get-all-files nil :as-sequence-path-pairs))
          (paths (make-hash-table :test #'equal))
          (links nil))
      (pcase-dolist (`(,sequence . ,path) pairs)
        (unless (gethash sequence paths)
          (puthash sequence path paths)))
      (pcase-dolist (`(,sequence . ,path) pairs)
        (when-let* ((parent (denote-sequence-infer-parent sequence))
                    (parent-path (gethash parent paths)))
          (push (cons (denote-retrieve-filename-identifier parent-path)
                      (denote-retrieve-filename-identifier path))
                links)))
      (sort links (lambda (a b) (string< (cdr a) (cdr b)))))))

(defun denote-graph-sequence-links-object (links)
  "Return LINKS, from `denote-graph-sequence-links', ready for `json-serialize'."
  (vconcat (mapcar (lambda (link) `((source . ,(car link)) (target . ,(cdr link))))
                   links)))

(provide 'denote-graph-sequence)
;;; denote-graph-sequence.el ends here
