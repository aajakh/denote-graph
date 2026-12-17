;;; denote-graph-core.el --- Data layer of denote-graph -*- lexical-binding: t -*-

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

;; The data layer of denote-graph.  It reads the in-memory cache of the
;; denote-data package (`denote-data') and turns it into a graph:
;; nodes, links, and a backlink index.  It knows nothing about how the graph is displayed,
;; so the browser front end and any later Emacs canvas renderer can
;; both build on it.
;;
;; Only the public parts of the cache are used: the `denote-data' hash
;; table and the `denote-data-entry-*' accessors.
;;
;; Try it:
;;
;;   M-x denote-graph-stats
;;   M-x denote-graph-export-json

;;; Code:

(require 'denote)
(require 'denote-data)
(require 'cl-lib)
(require 'seq)
(require 'subr-x)

(defgroup denote-graph nil
  "Graph view of Denote notes."
  :group 'denote)

(defcustom denote-graph-include-missing t
  "If non-nil, links to identifiers with no file become missing nodes.
Such nodes have `missing' set to t, so the display can draw them
differently.  If nil, those links are left out of the graph."
  :type 'boolean)

;;;; Cache access

(defun denote-graph--ensure-cache ()
  "Turn on `denote-data-mode' if needed and wait until `denote-data' is built.
The mode builds the cache and keeps it current; this package only reads
it."
  (unless denote-data-mode
    (denote-data-mode 1))
  (unless (denote-data-get-current-table)
    (message "Waiting for `denote-data-mode' to build the cache...")
    (with-timeout (300 (user-error "The Denote cache took too long to build"))
      (while (and (not (denote-data-get-current-table))
                  (process-live-p denote-data-write-all-asynchronous-process))
        (accept-process-output nil 0.1)))
    (unless (denote-data-get-current-table :build)
      (user-error "The Denote cache could not be built; see the *Messages* buffer"))
    (message "Waiting for `denote-data-mode' to build the cache...done")))

(defun denote-graph--keywords (entry)
  "Return the keywords of cache ENTRY as a list of strings."
  (when-let* ((kws (denote-data-entry-keywords entry)))
    (split-string kws "_" t)))

;;;; The graph

(cl-defstruct (denote-graph (:constructor denote-graph--create)
                            (:copier nil))
  "A graph of Denote notes."
  (nodes nil :documentation "Hash table: identifier -> node alist.")
  (links nil :documentation "List of (SOURCE . TARGET) identifier pairs.")
  (backlinks nil :documentation "Hash table: identifier -> list of source identifiers."))

(defun denote-graph--node (entry)
  "Return the node alist for cache ENTRY."
  (let ((path (denote-data-entry-path entry)))
    `((id . ,(denote-data-entry-identifier entry))
      (title . ,(or (denote-data-entry-title entry) ""))
      (keywords . ,(denote-graph--keywords entry))
      (signature . ,(denote-data-entry-signature entry))
      (path . ,path)
      (type . ,(and path (file-name-extension path)))
      (missing . nil))))

(defun denote-graph--missing-node (id)
  "Return a placeholder node for identifier ID that has no file."
  `((id . ,id) (title . ,id) (keywords . nil) (signature . nil)
    (path . nil) (type . nil) (missing . t)))

(defun denote-graph-build ()
  "Build and return a `denote-graph' from the Denote cache.
Self-links and duplicate links are dropped.  Links to identifiers
without a file follow `denote-graph-include-missing'."
  (denote-graph--ensure-cache)
  (let* ((data (denote-data-get-current-table))
         (nodes (make-hash-table :test #'equal :size (hash-table-count data)))
         (backlinks (make-hash-table :test #'equal))
         (links nil))
    (maphash (lambda (id entry) (puthash id (denote-graph--node entry) nodes))
             data)
    (maphash
     (lambda (source entry)
       (dolist (target (delete-dups (copy-sequence (denote-data-entry-links entry))))
         (unless (equal source target)
           (let ((exists (gethash target nodes)))
             (when (or exists denote-graph-include-missing)
               (unless exists
                 (puthash target (denote-graph--missing-node target) nodes))
               (push (cons source target) links)
               (push source (gethash target backlinks)))))))
     data)
    (denote-graph--create :nodes nodes :links links :backlinks backlinks)))

;;;; Queries

(defun denote-graph-node (graph id)
  "Return the node alist for ID in GRAPH, or nil."
  (gethash id (denote-graph-nodes graph)))

(defun denote-graph-backlinks-of (graph id)
  "Return identifiers of notes in GRAPH that link to ID."
  (gethash id (denote-graph-backlinks graph)))

(defun denote-graph-forward-links-of (id)
  "Return identifiers that note ID links to, from the Denote cache."
  (when-let* ((entry (denote-data-get id)))
    (denote-data-entry-links entry)))

(defun denote-graph-neighborhood (graph id depth)
  "Return identifiers within DEPTH links of ID in GRAPH, ID included.
Links are followed in both directions."
  (let ((seen (make-hash-table :test #'equal))
        (frontier (list id)))
    (puthash id t seen)
    (cl-loop
     repeat depth
     do (let ((next nil))
        (dolist (n frontier)
          (dolist (m (append (denote-graph-forward-links-of n)
                             (denote-graph-backlinks-of graph n)))
            (when (and (denote-graph-node graph m) (not (gethash m seen)))
              (puthash m t seen)
              (push m next))))
        (setq frontier next)))
    (hash-table-keys seen)))

(defun denote-graph-subgraph (graph ids)
  "Return a copy of GRAPH with only the nodes in IDS and links among them."
  (let ((keep (make-hash-table :test #'equal))
        (nodes (make-hash-table :test #'equal))
        (backlinks (make-hash-table :test #'equal))
        (links nil))
    (dolist (id ids)
      (when-let* ((node (denote-graph-node graph id)))
        (puthash id t keep)
        (puthash id node nodes)))
    (dolist (link (denote-graph-links graph))
      (when (and (gethash (car link) keep) (gethash (cdr link) keep))
        (push link links)
        (push (car link) (gethash (cdr link) backlinks))))
    (denote-graph--create :nodes nodes :links links :backlinks backlinks)))

(defun denote-graph-note-update (id)
  "Return the current data for note ID as (NODE LINKS MISSING), or nil.
NODE is the node alist, LINKS the list of (ID . TARGET) outgoing
links, and MISSING a list of placeholder nodes for targets with no
file, following `denote-graph-include-missing'.  This reads one
cache entry, so it is cheap enough to call on every save."
  (when-let* ((entry (denote-data-get id)))
    (let ((links nil) (missing nil))
      (dolist (target (delete-dups (copy-sequence (denote-data-entry-links entry))))
        (unless (equal id target)
          (let ((exists (denote-data-get target)))
            (when (or exists denote-graph-include-missing)
              (unless exists (push (denote-graph--missing-node target) missing))
              (push (cons id target) links)))))
      (list (denote-graph--node entry) (nreverse links) missing))))

;;;; Note text

(defcustom denote-graph-preview-max-bytes (* 512 1024)
  "Largest part of a note, in bytes, that `denote-graph-note-text' returns.
Longer files are cut at this size and marked as truncated."
  :type 'natnum)

(defconst denote-graph--encrypted-regexp "\\.\\(gpg\\|age\\)\\'"
  "File names of encrypted notes, which are never read.")

(defun denote-graph--text-format (file)
  "Return how the text of FILE should be shown, as a string.
\"org\" and \"markdown\" are formatted by the page; \"text\" is a
Denote plain-text note; \"plain\" is any other text file, shown as
written (Typst, LaTeX and the like)."
  (pcase (downcase (or (file-name-extension file) ""))
    ("org" "org")
    ((or "md" "markdown") "markdown")
    ("txt" "text")
    (_ "plain")))

(defun denote-graph--clean-text ()
  "Replace bytes that are not valid text in the current buffer."
  (goto-char (point-min))
  (while (re-search-forward "[\x3fff80-\x3fffff]" nil t)
    (replace-match "\uFFFD" t t)))

(defun denote-graph--trim-partial-character ()
  "Delete a UTF-8 character cut in two at the end of this unibyte buffer."
  (let ((end (point-max)) (pos (point-max)))
    ;; Step back over up to three continuation bytes (10xxxxxx).
    (while (and (> pos (max (point-min) (- end 3)))
                (<= #x80 (char-before pos) #xbf))
      (setq pos (1- pos)))
    ;; If the byte before them starts a longer character, it is incomplete.
    (when (and (> pos (point-min)) (>= (char-before pos) #xc0))
      (let ((need (cond ((>= (char-before pos) #xf0) 4)
                        ((>= (char-before pos) #xe0) 3)
                        (t 2))))
        (when (< (- end (1- pos)) need)
          (delete-region (1- pos) end))))))

(defun denote-graph-note-text (id)
  "Return the text of the note with identifier ID, for previewing it.
The value is an alist with these keys:

  format     \"org\", \"markdown\", \"text\" or \"plain\" (see
             `denote-graph--text-format'); or \"encrypted\", \"binary\"
             or \"unavailable\" when there is no text to show
  text       the contents, at most `denote-graph-preview-max-bytes'
  truncated  non-nil if the file is longer than that
  reason     for \"unavailable\": why

The file is found through the Denote cache and must be inside the
variable `denote-directory'.  It is read literally: no decryption,
decompression or other file handlers run, so reading never prompts."
  (let* ((entry (and (stringp id) (denote-data-get id)))
         (file (and entry (denote-data-entry-path entry))))
    (cond
     ((not (and file (file-regular-p file) (file-readable-p file)))
      `((format . "unavailable") (reason . "The file for this note cannot be found.")))
     ((not (denote-file-is-in-denote-directory-p file))
      `((format . "unavailable") (reason . "The file is outside the notes folder.")))
     ((string-match-p denote-graph--encrypted-regexp file)
      '((format . "encrypted")))
     (t
      (with-temp-buffer
        (set-buffer-multibyte nil)
        (insert-file-contents-literally file nil 0 (1+ denote-graph-preview-max-bytes))
        (let ((truncated (> (buffer-size) denote-graph-preview-max-bytes)))
          (when truncated
            (delete-region (1+ denote-graph-preview-max-bytes) (point-max))
            (denote-graph--trim-partial-character))
          (goto-char (point-min))
          (if (search-forward "\0" (min (point-max) 8001) t)
              '((format . "binary"))
            (set-buffer-multibyte t)
            ;; Detect UTF-8 or another encoding, and DOS line endings.
            (decode-coding-region (point-min) (point-max) 'undecided)
            (denote-graph--clean-text)
            `((format . ,(denote-graph--text-format file))
              (text . ,(buffer-string))
              (truncated . ,truncated)))))))))

;;;; Hierarchy

;; A tree of notes built from links: a note's parents are the notes
;; that link to it, and notes nothing links to are roots.  This is the
;; same idea as a hierarchy of index notes in org-roam, computed from
;; the Denote cache in one pass.
;;
;; A note can have several parents (Bread under Cooking and under
;; Carbs).  All of them are kept.  One is the main parent: the whole
;; tree is drawn with each note's descendants under its main parent,
;; and, optionally, a reference line under each other parent.

(defcustom denote-graph-hierarchy-rank 'outgoing
  "How to choose a note's main parent among the notes linking to it.
`outgoing': the one with the most links to other notes, like an
  index note.  This suits collections organized with index notes.
`backlinks': the one most linked to by other notes.  This can suit
  collections without index notes, where the established concepts
  are the most linked.
`oldest': the oldest one.
Ties go to the oldest.  Notes with a keyword in
`denote-graph-hierarchy-hub-keywords' are preferred whatever this
says.  Only used by `denote-graph-hierarchy-ranked-parent', the
default `denote-graph-hierarchy-parent-function'."
  :type '(choice (const :tag "Most outgoing links" outgoing)
                 (const :tag "Most backlinks" backlinks)
                 (const :tag "Oldest" oldest)))

(defcustom denote-graph-hierarchy-hub-keywords '("index")
  "Keywords that mark hub notes, such as index notes.
When notes linking to a note include notes with one of these
keywords, the main parent is chosen among those only."
  :type '(repeat string))

(defcustom denote-graph-hierarchy-excluded-keywords nil
  "Keywords whose notes are never parents, such as \"journal\".
A note with one of these keywords can link to other notes without
those notes going under it.  A note linked only from such notes is
a root."
  :type '(repeat string))

(defcustom denote-graph-hierarchy-parent-function #'denote-graph-hierarchy-ranked-parent
  "Function that picks a note's main parent among the notes linking to it.
It is called with two arguments: the note's identifier and the list
of identifiers of the notes that link to it (never empty; notes with
an excluded keyword are left out).  It returns one of them.  While it
runs, `denote-graph-hierarchy-counts' gives the number of outgoing
links and backlinks of any note.  The default follows
`denote-graph-hierarchy-hub-keywords' and `denote-graph-hierarchy-rank'."
  :type 'function)

(defvar denote-graph-hierarchy--counts nil
  "While building a hierarchy: (OUTGOING . BACKLINKS), two hash tables.")

(defvar denote-graph-hierarchy--hubs nil
  "While building a hierarchy: hash table of the notes with a hub keyword.
See `denote-graph-hierarchy-hub-keywords'.")

(defun denote-graph-hierarchy-counts (id)
  "Return (OUTGOING . BACKLINKS) for note ID while a hierarchy is built.
OUTGOING is the number of notes ID links to, BACKLINKS the number of
notes linking to ID (missing notes and links to itself not counted)."
  (cons (gethash id (car denote-graph-hierarchy--counts) 0)
        (gethash id (cdr denote-graph-hierarchy--counts) 0)))

(defun denote-graph--note-keywords (id)
  "Return the keywords of note ID as a list of strings."
  (when-let* ((entry (denote-data-get id)))
    (denote-graph--keywords entry)))

(defun denote-graph--entry-has-keyword-p (entry keywords)
  "Non-nil if cache ENTRY has one of KEYWORDS."
  (when-let* ((keywords)
              (string (denote-data-entry-keywords entry)))
    (cl-loop for keyword in keywords
             thereis (string-match-p (concat "\\(?:\\`\\|_\\)" (regexp-quote keyword) "\\(?:_\\|\\'\\)")
                                     string))))

(defun denote-graph-hierarchy-oldest-parent (_id linkers)
  "Return the oldest identifier in LINKERS (Denote identifiers sort by date)."
  (car (sort (copy-sequence linkers) #'string<)))

(defun denote-graph-hierarchy-ranked-parent (_id linkers)
  "Return the main parent among LINKERS.
Prefer notes with a keyword in `denote-graph-hierarchy-hub-keywords',
then rank by `denote-graph-hierarchy-rank'; ties go to the oldest."
  (let* ((pool (or (cl-remove-if-not
                    (lambda (l) (and denote-graph-hierarchy--hubs (gethash l denote-graph-hierarchy--hubs)))
                    linkers)
                   linkers))
         (scores (pcase denote-graph-hierarchy-rank
                   ('outgoing (car denote-graph-hierarchy--counts))
                   ('backlinks (cdr denote-graph-hierarchy--counts))))
         (best nil)
         (best-score 0))
    (dolist (l pool best)
      (let ((score (if scores (gethash l scores 0) 0)))
        (when (or (null best)
                  (> score best-score)
                  (and (= score best-score) (string< l best)))
          (setq best l best-score score))))))

(cl-defstruct (denote-graph-hierarchy (:constructor denote-graph-hierarchy--create)
                                      (:copier nil))
  "A tree of notes."
  (parent nil :documentation "Hash table: identifier -> main parent (absent for roots).")
  (children nil :documentation "Hash table: identifier -> notes it is the main parent of, by title.")
  (linkers nil :documentation "Hash table: identifier -> all its parents (notes linking to it).")
  (kids nil :documentation "Hash table: identifier -> all notes it is a parent of, by title.")
  (roots nil :documentation "Root identifiers, sorted by title.")
  (order nil :documentation "Vector of entries in tree order; see `denote-graph-hierarchy'.")
  (index nil :documentation "Hash table: identifier -> position in ORDER (not references).")
  (broken nil :documentation "Identifiers made roots to break a loop of parents."))

(defun denote-graph--title-of (id &optional data)
  "Return the title of note ID from the Denote cache, or ID.
DATA is the cache table to use; if nil, look ID up in the current one."
  (or (when-let* ((entry (if data (gethash id data) (denote-data-get id))))
        (denote-data-entry-title entry))
      id))

(defun denote-graph--sort-by-title (ids titles)
  "Return IDS sorted by title, then identifier.
TITLES maps each identifier to its title in lower case."
  (if (cdr ids)
      (sort ids (lambda (a b)
                  (let ((ta (gethash a titles)) (tb (gethash b titles)))
                    (if (string= ta tb) (string< a b) (string< ta tb)))))
    ids))

(defun denote-graph-hierarchy (&optional references)
  "Build and return a `denote-graph-hierarchy' of all notes.

A note's parents are the notes that link to it, except notes with a
keyword in `denote-graph-hierarchy-excluded-keywords'; links to
missing notes and links from a note to itself are ignored.  Notes
without parents are roots.  Of a note's parents, one is the main
parent, chosen by `denote-graph-hierarchy-parent-function'.

If main parents form a loop (A's is B and B's is A, which happens
when notes link to each other and nothing else links to them), the
oldest note in the loop becomes a root.  These are listed in the
BROKEN slot.

The ORDER slot is a vector of entries (ID DEPTH LASTS REF) in tree
order: each root followed by its descendants under their main
parents, children sorted by title.  Every note appears exactly once
with REF nil.  If REFERENCES is non-nil, a note also appears under
each of its other parents, as an entry with REF t and no children.
DEPTH is 0 for roots.  LASTS is a list, from the top of the tree
down, saying for each level whether that ancestor (and finally the
entry itself) is the last child of its parent; it is what tree
drawing needs."
  (denote-graph--ensure-cache)
  (let ((data (denote-data-get-current-table))
        (linkers (make-hash-table :test #'equal))
        (kids (make-hash-table :test #'equal))
        (parent (make-hash-table :test #'equal))
        (children (make-hash-table :test #'equal))
        (outgoing (make-hash-table :test #'equal))
        (backlinks (make-hash-table :test #'equal))
        (excluded (make-hash-table :test #'equal))
        (hubs (make-hash-table :test #'equal))
        (titles (make-hash-table :test #'equal))
        (ids nil) (roots nil) (broken nil))
    ;; Who links to whom.
    (maphash
     (lambda (source entry)
       (push source ids)
       (puthash source (downcase (or (denote-data-entry-title entry) source)) titles)
       (when (denote-graph--entry-has-keyword-p entry denote-graph-hierarchy-excluded-keywords)
         (puthash source t excluded))
       (when (denote-graph--entry-has-keyword-p entry denote-graph-hierarchy-hub-keywords)
         (puthash source t hubs))
       (dolist (target (delete-dups (copy-sequence (denote-data-entry-links entry))))
         (when (and (not (equal source target)) (gethash target data))
           (cl-incf (gethash source outgoing 0))
           (cl-incf (gethash target backlinks 0))
           (unless (gethash source excluded)
             (push source (gethash target linkers))
             (push target (gethash source kids))))))
     data)
    ;; One main parent each.
    (let ((denote-graph-hierarchy--counts (cons outgoing backlinks))
          (denote-graph-hierarchy--hubs hubs))
      (dolist (id ids)
        (if-let* ((from (gethash id linkers)))
            (puthash id (funcall denote-graph-hierarchy-parent-function id from) parent)
          (push id roots))))
    ;; Break loops: any note whose chain of parents never reaches a root.
    (let ((reaches (make-hash-table :test #'equal))
          (walk 0))
      (dolist (r roots) (puthash r t reaches))
      (dolist (id (sort (copy-sequence ids) #'string<))
        (let ((path nil) (cur id))
          (cl-incf walk)
          (while (and cur
                      (not (eq (gethash cur reaches) t))
                      (not (eql (gethash cur reaches) walk)))
            (puthash cur walk reaches)
            (push cur path)
            (setq cur (gethash cur parent)))
          (when (and cur (eql (gethash cur reaches) walk))
            ;; CUR is on a loop: make its oldest member a root.
            (let ((loop (list cur)) (x (gethash cur parent)))
              (while (not (equal x cur))
                (push x loop)
                (setq x (gethash x parent)))
              (let ((oldest (car (sort loop #'string<))))
                (remhash oldest parent)
                (push oldest roots)
                (push oldest broken))))
          (dolist (p path) (puthash p t reaches)))))
    ;; Children lists.
    (maphash (lambda (child par) (push child (gethash par children))) parent)
    (maphash (lambda (par l) (puthash par (denote-graph--sort-by-title l titles) children))
             children)
    (maphash (lambda (par l) (puthash par (denote-graph--sort-by-title l titles) kids)) kids)
    (maphash (lambda (id l) (puthash id (sort l #'string<) linkers)) linkers)
    (setq roots (denote-graph--sort-by-title roots titles))
    ;; Tree order.
    (let ((order nil))
      (cl-labels ((walk (id depth lasts)
                    (push (list id depth lasts nil) order)
                    (let ((entries
                           (if references
                               ;; Main children, and the others as references.
                               (mapcar (lambda (k) (cons k (not (equal (gethash k parent) id))))
                                       (gethash id kids))
                             (mapcar (lambda (k) (cons k nil)) (gethash id children)))))
                      (while entries
                        (let ((k (caar entries)) (ref (cdar entries))
                              (l (append lasts (list (null (cdr entries))))))
                          (if ref
                              (push (list k (1+ depth) l t) order)
                            (walk k (1+ depth) l)))
                        (setq entries (cdr entries))))))
        (dolist (r roots) (walk r 0 nil)))
      (let* ((vec (vconcat (nreverse order)))
             (index (make-hash-table :test #'equal :size (length vec))))
        (dotimes (i (length vec))
          (unless (nth 3 (aref vec i)) (puthash (car (aref vec i)) i index)))
        (denote-graph-hierarchy--create
         :parent parent :children children :linkers linkers :kids kids :roots roots
         :order vec :index index :broken (nreverse broken))))))

(defun denote-graph-hierarchy-descendants (hierarchy id)
  "Return the number of notes below ID in HIERARCHY, through all parents.
Each note is counted once, even if it is reached several ways."
  (let ((kids (denote-graph-hierarchy-kids hierarchy))
        (seen (make-hash-table :test #'equal))
        (todo (list id)))
    (puthash id t seen)
    (while todo
      (dolist (k (gethash (pop todo) kids))
        (unless (gethash k seen)
          (puthash k t seen)
          (push k todo))))
    (1- (hash-table-count seen))))

(defun denote-graph-hierarchy-subtree (hierarchy id)
  "Return the entries of HIERARCHY's ORDER for ID and its descendants.
Depths and LASTS stay as in the whole tree."
  (let* ((order (denote-graph-hierarchy-order hierarchy))
         (start (gethash id (denote-graph-hierarchy-index hierarchy)))
         (out nil))
    (when start
      (let ((depth (nth 1 (aref order start))) (i start))
        (push (aref order i) out)
        (setq i (1+ i))
        (while (and (< i (length order)) (> (nth 1 (aref order i)) depth))
          (push (aref order i) out)
          (setq i (1+ i)))))
    (nreverse out)))

(defun denote-graph-hierarchy-path (hierarchy id)
  "Return the list of identifiers from a root down to ID in HIERARCHY."
  (let ((parent (denote-graph-hierarchy-parent hierarchy)) (path nil) (cur id))
    (while cur
      (push cur path)
      (setq cur (gethash cur parent)))
    path))

;;;; JSON

(defun denote-graph--node-json (node)
  "Return NODE as a hash table ready for `json-serialize'."
  (let ((h (make-hash-table :test #'equal)))
    (pcase-dolist (`(,key . ,value) node)
      (puthash (symbol-name key)
               (pcase key
                 ('keywords (vconcat value))
                 ('missing (if value t :false))
                 (_ (or value :null)))
               h))
    h))

(defun denote-graph-to-object (graph)
  "Return GRAPH as an object ready for `json-serialize'.
The shape is {\"nodes\": [...], \"links\": [{\"source\", \"target\"}],
\"keywords\": [...]}.  This is the payload of the `graph' message
the browser receives; see docs/PROTOCOL.md."
  (let ((nodes nil)
        (keywords (make-hash-table :test #'equal)))
    (maphash (lambda (_id node)
               (push (denote-graph--node-json node) nodes)
               (dolist (kw (alist-get 'keywords node))
                 (puthash kw t keywords)))
             (denote-graph-nodes graph))
    `((nodes . ,(vconcat nodes))
      (links . ,(vconcat
                 (mapcar (lambda (link)
                           `((source . ,(car link)) (target . ,(cdr link))))
                         (denote-graph-links graph))))
      (keywords . ,(vconcat (sort (hash-table-keys keywords) #'string<))))))

(defun denote-graph-to-json (graph)
  "Return GRAPH as a JSON string; see `denote-graph-to-object'."
  (json-serialize (denote-graph-to-object graph)))

;;;; Commands

;;;###autoload
(defun denote-graph-export-json (file)
  "Build the graph of all Denote notes and write it as JSON to FILE."
  (interactive
   (list (read-file-name "Write graph JSON to: " nil nil nil "denote-graph.json")))
  (let ((json (denote-graph-to-json (denote-graph-build))))
    (with-temp-file file
      (set-buffer-file-coding-system 'utf-8-unix)
      (insert json))
    (message "Wrote %s (%d bytes)" file (length json))))

;;;###autoload
(defun denote-graph-stats ()
  "Show a summary of the Denote graph: size, hubs, isolated notes."
  (interactive)
  (let* ((graph (denote-graph-build))
         (nodes (denote-graph-nodes graph))
         (missing 0) (isolated 0) (hubs nil))
    (maphash
     (lambda (id node)
       (let ((in (length (denote-graph-backlinks-of graph id)))
             (out (length (denote-graph-forward-links-of id))))
         (cond ((alist-get 'missing node) (cl-incf missing))
               ((and (zerop in) (zerop out)) (cl-incf isolated)))
         (when (> in 0) (push (cons in (alist-get 'title node)) hubs))))
     nodes)
    (setq hubs (seq-take (sort hubs (lambda (a b) (> (car a) (car b)))) 5))
    (message "Notes: %d, links: %d, missing targets: %d, isolated: %d\nTop hubs: %s"
             (- (hash-table-count nodes) missing)
             (length (denote-graph-links graph))
             missing isolated
             (mapconcat (lambda (h) (format "%s (%d)" (cdr h) (car h))) hubs ", "))))

(provide 'denote-graph-core)
;;; denote-graph-core.el ends here
