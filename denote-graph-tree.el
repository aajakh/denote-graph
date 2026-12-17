;;; denote-graph-tree.el --- Pick Denote notes from a tree of links -*- lexical-binding: t -*-

;; Copyright (C) 2026  AAjakh

;; Author: AAjakh
;; Maintainer: AAjakh
;; URL: https://github.com/aajakh/denote-graph
;; This file is NOT part of GNU Emacs.

;; This program is free software; you can redistribute it and/or modify
;; it under the terms of the GNU General Public License as published by
;; the Free Software Foundation, either version 3 of the License, or
;; (at your option) any later version.

;; This program is distributed in the hope that it will be useful,
;; but WITHOUT ANY WARRANTY; without even the implied warranty of
;; MERCHANTABILITY or FITNESS FOR A PARTICULAR PURPOSE.  See the
;; GNU General Public License for more details.

;; You should have received a copy of the GNU General Public License
;; along with this program.  If not, see <https://www.gnu.org/licenses/>.

;;; Commentary:

;; Choose a note in the minibuffer from a tree built from links: a
;; note's parents are the notes that link to it (see
;; `denote-graph-hierarchy').  This is the idea of the hierarchical
;; org-roam commands, built on the Denote cache.
;;
;; A note with several parents appears under each of them: browsing
;; shows it under every parent, and the whole tree draws it in full
;; under its main parent, and as one line in italics, saying where it
;; is shown in full, under each other parent.
;;
;;   M-x denote-graph-tree-browse          start at the top, drill down level by level
;;   M-x denote-graph-tree-find            pick from the whole tree
;;   M-x denote-graph-tree-find-from-root  pick a root, then a note under it
;;
;; Other commands can ask for a note the same way with
;; `denote-graph-tree-read-note'.
;;
;; The tree is described to the completion UI through completion
;; metadata, so it works the same with the default UI, Vertico,
;; Icomplete or Fido, and with any completion style (orderless too):
;;
;; - the order is kept (`display-sort-function' is `identity');
;; - the tree lines are drawn beside each title, not inside it, so
;;   typing only ever matches titles;
;; - each note's keywords follow its title as in a Denote file name
;;   ("_emacs_org"), so typing "_org" finds notes with that keyword;
;; - the category is `denote-graph-note', for Marginalia and Embark.

;;; Code:

(require 'denote-graph-core)

(defgroup denote-graph-tree nil
  "Pick Denote notes from a tree of links."
  :group 'denote-graph)

(defcustom denote-graph-tree-group-by-root nil
  "If non-nil, group the notes under a heading for each root.
Completion UIs that show groups (the default UI, Vertico) then list
each root's tree under the root's title."
  :type 'boolean)

(defcustom denote-graph-tree-ignore-case t
  "If non-nil, ignore case when matching titles in the tree prompts.
This binds `completion-ignore-case' for the prompts, so \"org\" also
matches \"Org mode\" with Emacs's default completion styles.
Orderless decides by itself (smart case)."
  :type 'boolean)

(defcustom denote-graph-tree-show-keywords t
  "If non-nil, show each note's keywords after its title.
They are written as in a Denote file name (\"_emacs_org\") and are
part of what you type against, so \"_org\" finds notes with that
keyword."
  :type 'boolean)

(defcustom denote-graph-tree-open-function nil
  "Function to visit the note picked by `denote-graph-tree-find'.
It is called with the file name.  If nil, use
`denote-open-link-function' when Denote defines it, else `find-file'."
  :type '(choice (const :tag "Like Denote links" nil) function))

(defcustom denote-graph-tree-branches-first t
  "If non-nil, `denote-graph-tree-browse' lists notes with children first.
Within each part, notes are sorted by title."
  :type 'boolean)

(defcustom denote-graph-tree-reference-mark ""
  "Mark before a note shown under a parent that is not its main parent.
Empty by default: such notes are in italics and say where they are
shown in full.  If you set a mark, prefer one that is not also an
emoji: \"↪\" (U+21AA), for example, is drawn as a color emoji on some
systems, Windows in particular; \"⤷\" or \"->\" are safe."
  :type 'string)

(defcustom denote-graph-tree-show-references t
  "If non-nil, the whole tree shows notes under all their parents.
A note is drawn with its descendants under its main parent (see
`denote-graph-hierarchy-rank'), and as a single line in italics under
each other parent.  If nil, only the main parent shows it."
  :type 'boolean)

(defface denote-graph-tree-lines '((t :inherit shadow))
  "Face for the lines that draw the tree.")

(defface denote-graph-tree-keywords '((t :inherit (denote-faces-keywords shadow)))
  "Face for the keywords after each title.")

;;;; Drawing

(defun denote-graph-tree-prefix (lasts)
  "Return the tree drawing to put before a note.
LASTS is the list from `denote-graph-hierarchy': for each level from
the top, whether that note is its parent's last child."
  (if (null lasts)
      ""
    (concat (mapconcat (lambda (last) (if last "   " "│  ")) (butlast lasts) "")
            (if (car (last lasts)) "└─ " "├─ "))))

;;;; Candidates

(defvar denote-graph-tree--main-parents nil
  "While reading from the whole tree: the hierarchy's main parents.")

(defun denote-graph-tree--keywords-text (id &optional data)
  "Return the keywords of note ID as in a file name, or an empty string.
DATA is the cache table to use; if nil, look ID up in the current one."
  (let* ((entry (if data (gethash id data) (denote-data-get id)))
         (kws (and denote-graph-tree-show-keywords entry (denote-data-entry-keywords entry))))
    (if (and kws (not (string-empty-p kws)))
        (propertize (concat "  _" kws) 'face 'denote-graph-tree-keywords)
      "")))

(defun denote-graph-tree--candidates (entries)
  "Return completion candidates for hierarchy ENTRIES.
Each candidate is a note's title, made unique with its identifier
when titles repeat, followed by its keywords (see
`denote-graph-tree-show-keywords').  It carries the properties
`denote-graph-id' and `denote-graph-tree-prefix'."
  (let ((data (denote-data-get-current-table))
        (counts (make-hash-table :test #'equal))
        (refs 0))
    (dolist (e entries)
      (unless (nth 3 e)
        (cl-incf (gethash (denote-graph--title-of (car e) data) counts 0))))
    (mapcar
     (lambda (e)
       (pcase-let* ((`(,id ,_depth ,lasts ,ref) e)
                    (title (denote-graph--title-of id data))
                    (cand (concat (if (> (gethash title counts 0) 1)
                                      (format "%s  [%s]" title id)
                                    title)
                                  (denote-graph-tree--keywords-text id data)
                                  ;; A reference repeats a note; trailing
                                  ;; spaces keep each candidate distinct.
                                  (when ref (propertize (make-string (cl-incf refs) ?\s)
                                                        'invisible t)))))
         (put-text-property 0 (length cand) 'denote-graph-id id cand)
         (put-text-property 0 (length cand) 'denote-graph-tree-prefix
                            (concat (denote-graph-tree-prefix lasts)
                                    (if (and ref (not (string-empty-p denote-graph-tree-reference-mark)))
                                        (concat denote-graph-tree-reference-mark " ")
                                      ""))
                            cand)
         (when ref
           (put-text-property 0 (length cand) 'denote-graph-tree-ref t cand)
           (add-face-text-property 0 (length title) 'italic t cand))
         cand))
     entries)))

(defun denote-graph-tree--affixation (cands)
  "Return CANDS with their tree drawing, for completion.
The drawing is a prefix outside the candidate, so it is never matched."
  (mapcar
   (lambda (cand)
     (list cand
           (propertize (or (get-text-property 0 'denote-graph-tree-prefix cand) "")
                       'face 'denote-graph-tree-lines)
           (if (get-text-property 0 'denote-graph-tree-ref cand)
               (propertize (format "  (originally in: %s)"
                                   (if-let* ((p (gethash (get-text-property 0 'denote-graph-id cand)
                                                         denote-graph-tree--main-parents)))
                                       (denote-graph--title-of p)
                                     "the top level"))
                           'face 'shadow)
             "")))
   cands))

(defun denote-graph-tree--table (cands roots-of)
  "Return a completion table for CANDS with tree metadata.
ROOTS-OF maps a candidate's identifier to its root's title, for
grouping."
  (lambda (string pred action)
    (if (eq action 'metadata)
        `(metadata
          (category . denote-graph-note)
          (display-sort-function . identity)
          (cycle-sort-function . identity)
          (affixation-function . denote-graph-tree--affixation)
          ,@(when denote-graph-tree-group-by-root
              `((group-function
                 . ,(lambda (cand transform)
                      (if transform
                          cand
                        (gethash (get-text-property 0 'denote-graph-id cand) roots-of "")))))))
      (complete-with-action action cands string pred))))

;;;; Reading a note

(defun denote-graph-tree-read-note (prompt &optional root hierarchy)
  "Read a note in the minibuffer from the tree, with PROMPT.
With ROOT, an identifier, offer only that note and its descendants.
HIERARCHY is a `denote-graph-hierarchy'; it is built if nil.
Return the chosen note's identifier."
  (let* ((h (or hierarchy (denote-graph-hierarchy denote-graph-tree-show-references)))
         (denote-graph-tree--main-parents (denote-graph-hierarchy-parent h))
         (entries (if root
                      (denote-graph-hierarchy-subtree h root)
                    (append (denote-graph-hierarchy-order h) nil)))
         (cands (denote-graph-tree--candidates entries))
         (lookup (make-hash-table :test #'equal))
         (roots-of (make-hash-table :test #'equal)))
    (dolist (c cands)
      (let ((id (get-text-property 0 'denote-graph-id c)))
        (puthash (substring-no-properties c) id lookup)
        (puthash id (denote-graph--title-of (car (denote-graph-hierarchy-path h id))) roots-of)))
    (let* ((completion-ignore-case denote-graph-tree-ignore-case)
           (choice (completing-read prompt (denote-graph-tree--table cands roots-of) nil t)))
      ;; Completion UIs may drop text properties, so look the title up.
      (or (gethash (substring-no-properties choice) lookup)
          (user-error "No note named %s" choice)))))

(defun denote-graph-tree--root-annotation (h)
  "Return an annotation function: how many notes are under each root in H."
  (lambda (cand)
    (when-let* ((id (get-text-property 0 'denote-graph-id cand)))
      (let ((n (denote-graph-hierarchy-descendants h id)))
        (propertize (if (zerop n) "  no notes under it" (format "  %d note%s under it" n (if (= n 1) "" "s")))
                    'face 'shadow)))))

(defun denote-graph-tree-read-root (prompt &optional hierarchy)
  "Read one of the tree's roots with PROMPT; return its identifier.
HIERARCHY is a `denote-graph-hierarchy'; it is built if nil."
  (let* ((h (or hierarchy (denote-graph-hierarchy)))
         (cands (denote-graph-tree--candidates
                 (mapcar (lambda (id) (list id 0 nil)) (denote-graph-hierarchy-roots h))))
         (lookup (make-hash-table :test #'equal))
         (annotate (denote-graph-tree--root-annotation h)))
    (dolist (c cands) (puthash (substring-no-properties c) (get-text-property 0 'denote-graph-id c) lookup))
    (let* ((completion-ignore-case denote-graph-tree-ignore-case)
           (choice (completing-read
                   prompt
                   (lambda (string pred action)
                     (if (eq action 'metadata)
                         `(metadata (category . denote-graph-note)
                                    (display-sort-function . identity)
                                    (cycle-sort-function . identity)
                                    (annotation-function . ,annotate))
                       (complete-with-action action cands string pred)))
                   nil t)))
      (or (gethash (substring-no-properties choice) lookup)
          (user-error "No root named %s" choice)))))

;;;; Drilling down

(defvar denote-graph-tree--go-up nil
  "Set when the user asks to go up one level in `denote-graph-tree-drill'.")

(defun denote-graph-tree-up-or-delete ()
  "Go up one level when the input is empty, otherwise delete a character.
Bound to DEL in `denote-graph-tree-drill' prompts below the top."
  (interactive)
  (if (string-empty-p (minibuffer-contents))
      (progn (setq denote-graph-tree--go-up t) (exit-minibuffer))
    (call-interactively #'delete-backward-char)))

(defun denote-graph-tree--breadcrumb (path)
  "Return PATH, a list of identifiers, as \"A › B › \"."
  (mapconcat (lambda (id) (concat (denote-graph--title-of id) " › ")) path ""))

(defun denote-graph-tree--below (h id path)
  "Return the notes under ID in hierarchy H, leaving out those in PATH.
These are all the notes ID is a parent of, not only those it is the
main parent of.  Leaving out PATH stops loops."
  (seq-remove (lambda (k) (or (equal k id) (member k path)))
              (gethash id (denote-graph-hierarchy-kids h))))

(defun denote-graph-tree--level-candidates (h ids path)
  "Return candidates for the notes IDS at one level of hierarchy H.
PATH is where the user is.  Notes with notes under them come first if
`denote-graph-tree-branches-first'."
  (let* ((branch (lambda (id) (denote-graph-tree--below h id path)))
         (ordered (if denote-graph-tree-branches-first
                      (append (seq-filter branch ids) (seq-remove branch ids))
                    ids)))
    (denote-graph-tree--candidates (mapcar (lambda (id) (list id 0 nil)) ordered))))

(defun denote-graph-tree--drill-affixation (h path counts)
  "Return an affixation function for one level of hierarchy H.
PATH is where the user is.  Notes with notes under them get a ▸ and
how many (through all parents, each counted once); notes with other
parents than the current one say so.  COUNTS caches the numbers."
  (let ((linkers (denote-graph-hierarchy-linkers h))
        (current (car (last path))))
    (lambda (cands)
      (mapcar
       (lambda (cand)
         (let* ((id (get-text-property 0 'denote-graph-id cand))
                (action (get-text-property 0 'denote-graph-tree-action cand))
                (n (and id (not action) (denote-graph-tree--below h id path)
                        (or (gethash id counts)
                            (puthash id (denote-graph-hierarchy-descendants h id) counts))))
                (others (and id (not action)
                             (remove current (gethash id linkers)))))
           (list cand
                 (propertize (cond (action "  ") (n "▸ ") (t "  ")) 'face 'denote-graph-tree-lines)
                 (propertize
                  (concat
                   (if n (format "  %d note%s under it" n (if (= n 1) "" "s")) "")
                   (if others
                       (format "  · %sunder %s"
                               (if current "also " "")
                               (let ((titles (mapcar #'denote-graph--title-of others)))
                                 (if (> (length titles) 3)
                                     (format "%s and %d more"
                                             (string-join (seq-take titles 3) ", ")
                                             (- (length titles) 3))
                                   (string-join titles ", "))))
                     ""))
                  'face 'shadow))))
       cands))))

(defun denote-graph-tree--lookup (choice lookup cands)
  "Return the candidate in CANDS for CHOICE, using the hash LOOKUP.
If CHOICE is not a whole candidate, accept it when it starts exactly
one candidate (ignoring case if `completion-ignore-case')."
  (let ((choice (substring-no-properties choice)))
    (or (gethash choice lookup)
        (let ((matches (all-completions choice cands)))
          (and matches (null (cdr matches)) (gethash (car matches) lookup))))))

(defun denote-graph-tree-drill (prompt &optional hierarchy)
  "Read a note by drilling down the tree, starting at the roots.
PROMPT starts each prompt; the path so far follows it.  Below a note
are all the notes it is a parent of, so a note with several parents
can be reached from each.  Choosing a note that has notes under it
goes into it; choosing one without returns it.  Below the top, the
list starts with an entry to return the note you are in and one to
go up; DEL on empty input also goes up.  HIERARCHY is a
`denote-graph-hierarchy'; it is built if nil.
Return the chosen note's identifier."
  (let* ((h (or hierarchy (denote-graph-hierarchy)))
         (counts (make-hash-table :test #'equal))
         (path nil))
    (catch 'done
      (while t
        (let* ((current (car (last path)))
               (ids (if current
                        (denote-graph-tree--below h current path)
                      (denote-graph-hierarchy-roots h)))
               (actions
                (when current
                  (list (propertize (format "Open %s" (denote-graph--title-of current))
                                    'denote-graph-tree-action 'open 'face 'bold)
                        (propertize (if (cdr path)
                                        (format "Up to %s" (denote-graph--title-of (car (last path 2))))
                                      "Up to the top")
                                    'denote-graph-tree-action 'up 'face 'shadow))))
               (cands (append actions (denote-graph-tree--level-candidates h ids path)))
               (lookup (make-hash-table :test #'equal))
               (affix (denote-graph-tree--drill-affixation h path counts))
               (map (let ((m (make-sparse-keymap)))
                      (when current (define-key m (kbd "DEL") #'denote-graph-tree-up-or-delete))
                      m)))
          (dolist (c cands) (puthash (substring-no-properties c) c lookup))
          (setq denote-graph-tree--go-up nil)
          (let* ((completion-ignore-case denote-graph-tree-ignore-case)
                 (choice
                  (minibuffer-with-setup-hook
                      (:append (lambda () (use-local-map (make-composed-keymap map (current-local-map)))))
                    (completing-read
                     (concat prompt (denote-graph-tree--breadcrumb path))
                     (lambda (string pred action)
                       (if (eq action 'metadata)
                           `(metadata (category . denote-graph-note)
                                      (display-sort-function . identity)
                                      (cycle-sort-function . identity)
                                      (affixation-function . ,affix))
                         (complete-with-action action cands string pred)))
                     nil t)))
                 (cand (denote-graph-tree--lookup choice lookup cands))
                 (action (and cand (get-text-property 0 'denote-graph-tree-action cand)))
                 (id (and cand (get-text-property 0 'denote-graph-id cand))))
            (cond
             ((or denote-graph-tree--go-up (eq action 'up)) (setq path (butlast path)))
             ((eq action 'open) (throw 'done current))
             ((null id) (user-error "No note named %s" choice))
             ((denote-graph-tree--below h id path) (setq path (append path (list id))))
             (t (throw 'done id)))))))))

;;;; Commands

(defun denote-graph-tree--visit (id)
  "Visit the note with identifier ID."
  (let ((file (when-let* ((entry (denote-data-get id))) (denote-data-entry-path entry))))
    (unless (and file (file-exists-p file))
      (user-error "The file for this note no longer exists; try C-u M-x denote-graph-refresh"))
    (funcall (or denote-graph-tree-open-function
                 (and (boundp 'denote-open-link-function) denote-open-link-function)
                 #'find-file)
             file)))

;;;###autoload
(defun denote-graph-tree-browse ()
  "Visit a note by drilling down the tree, starting at the top.
The first list holds the roots, with the notes that have children
first.  Choose one to see what is under it, and so on; a note
without children opens.  Each level also offers to open the note you
are in, or to go up (DEL on empty input goes up too)."
  (interactive)
  (denote-graph-tree--visit (denote-graph-tree-drill "Browse: ")))

;;;###autoload
(defun denote-graph-tree-find ()
  "Visit a note chosen from the tree of all notes."
  (interactive)
  (denote-graph-tree--visit (denote-graph-tree-read-note "Note: ")))

;;;###autoload
(defun denote-graph-tree-find-from-root ()
  "Choose a root, then visit a note chosen from that root's tree."
  (interactive)
  (let* ((h (denote-graph-hierarchy denote-graph-tree-show-references))
         (root (denote-graph-tree-read-root "Root: " h)))
    (denote-graph-tree--visit
     (denote-graph-tree-read-note (format "Note under %s: " (denote-graph--title-of root)) root h))))

(provide 'denote-graph-tree)
;;; denote-graph-tree.el ends here
