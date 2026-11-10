;;; denote-graph-tree-view.el --- A foldable buffer of the tree of notes -*- lexical-binding: t -*-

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

;; The tree of notes (see `denote-graph-hierarchy') in a read-only
;; buffer that folds like an outline:
;;
;;   M-x denote-graph-tree-view       the whole tree, folded to the top notes
;;   M-x denote-graph-tree-view-note  the same, opened at the current note
;;
;; The design and keys follow `denote-sequence-view-hierarchy' from
;; the denote-sequence package, which shows a tree of sequences the
;; same way; this buffer shows the tree of links instead.  Press `?'
;; in the buffer for the keys.
;;
;; A note with several parents is shown in full under its main parent
;; and as a line in italics under each other parent, as in
;; `denote-graph-tree-find'.  The buffer follows saved, new and
;; renamed notes, keeping what is unfolded and where point is.

;;; Code:

(require 'outline)
(require 'denote-graph-tree)

(defgroup denote-graph-tree-view nil
  "A foldable buffer of the tree of notes."
  :group 'denote-graph)

(defcustom denote-graph-tree-view-buffer-name "*denote-graph tree*"
  "Name of the buffer made by `denote-graph-tree-view'."
  :type 'string)

(defcustom denote-graph-tree-view-levels 1
  "How many levels `denote-graph-tree-view' shows at first.
1 shows only the top notes."
  :type 'natnum)

(defcustom denote-graph-tree-view-move-and-open nil
  "If non-nil, moving in the tree shows the note at point in another window.
This is like `denote-sequence-hierarchy-move-and-open'."
  :type 'boolean)

(defcustom denote-graph-tree-view-show-counts t
  "If non-nil, notes with notes under them show how many."
  :type 'boolean)

(defface denote-graph-tree-view-title '((t :inherit denote-faces-title))
  "Face for note titles in the tree buffer.")

(defface denote-graph-tree-view-reference '((t :inherit (italic denote-faces-title)))
  "Face for notes shown under a parent that is not their main parent.")

;;;; Drawing the buffer

(defun denote-graph-tree-view--counts (order)
  "Return a hash table: position in ORDER -> number of entries folded under it.
References are not counted."
  (let ((counts (make-hash-table)) (stack nil))
    (dotimes (i (length order))
      (let ((e (aref order i)))
        ;; Close the entries this one is not under.
        (while (and stack (>= (cdar stack) (nth 1 e))) (pop stack))
        (unless (nth 3 e)
          (dolist (open stack) (cl-incf (gethash (car open) counts 0))))
        (push (cons i (nth 1 e)) stack)))
    counts))

(defun denote-graph-tree-view--insert (h)
  "Insert the tree of hierarchy H in the current buffer."
  (let* ((order (denote-graph-hierarchy-order h))
         (parents (denote-graph-hierarchy-parent h))
         (counts (denote-graph-tree-view--counts order)))
    (dotimes (i (length order))
      (pcase-let* ((`(,id ,depth ,lasts ,ref) (aref order i))
                   (start (point))
                   (n (gethash i counts)))
        (insert (propertize (denote-graph-tree-prefix lasts) 'face 'denote-graph-tree-lines))
        (when (and ref (not (string-empty-p denote-graph-tree-reference-mark)))
          (insert (propertize (concat denote-graph-tree-reference-mark " ")
                                      'face 'denote-graph-tree-lines)))
        (insert (propertize (denote-graph--title-of id)
                            'face (if ref 'denote-graph-tree-view-reference
                                    'denote-graph-tree-view-title)
                            'denote-graph-tree-view-title t
                            'mouse-face 'highlight
                            'help-echo "mouse-1: open this note"))
        (insert (denote-graph-tree--keywords-text id))
        (cond
         (ref
          (insert (propertize
                   (format "  (originally in: %s)"
                           (if-let* ((p (gethash id parents))) (denote-graph--title-of p) "the top level"))
                   'face 'shadow)))
         ((and n denote-graph-tree-view-show-counts)
          (insert (propertize (format "  %d note%s" n (if (= n 1) "" "s")) 'face 'shadow))))
        (add-text-properties start (point)
                             (list 'denote-graph-id id
                                   'denote-graph-tree-view-level (1+ depth)
                                   'denote-graph-tree-view-ref ref))
        (insert "\n")))))

(defun denote-graph-tree-view--level ()
  "Return the outline level of the line at point."
  (or (get-text-property (line-beginning-position) 'denote-graph-tree-view-level) 1))

;;;; Where things are

(defun denote-graph-tree-view--id-at (&optional pos)
  "Return the identifier of the note on the line at POS or point."
  (save-excursion
    (when pos (goto-char pos))
    (get-text-property (line-beginning-position) 'denote-graph-id)))

(defun denote-graph-tree-view--to-title ()
  "Move point to the title on the current line."
  (let ((bol (line-beginning-position)) (eol (line-end-position)))
    (goto-char (or (text-property-any bol eol 'denote-graph-tree-view-title t) bol))))

(defun denote-graph-tree-view--find-line (id)
  "Return the start of the line where note ID is shown in full, or nil.
Search the whole buffer, even when it is narrowed."
  (save-excursion
    (save-restriction
    (widen)
    (goto-char (point-min))
    (let (found)
      (while (and (not found) (not (eobp)))
        (when (and (equal (get-text-property (point) 'denote-graph-id) id)
                   (not (get-text-property (point) 'denote-graph-tree-view-ref)))
          (setq found (point)))
        (forward-line 1))
      found))))

(defun denote-graph-tree-view--ancestors (pos)
  "Return the start positions of the lines above the line at POS, top first."
  (let (anc)
    (save-excursion
      (goto-char pos)
      (while (condition-case nil (progn (outline-up-heading 1 t) t) (error nil))
        (push (line-beginning-position) anc)))
    anc))

(defun denote-graph-tree-view--reveal (pos)
  "Unfold the lines above the line at POS, from the top down, and move there."
  (dolist (a (denote-graph-tree-view--ancestors pos))
    (goto-char a)
    (outline-show-children))
  (goto-char pos)
  (denote-graph-tree-view--to-title))

(defun denote-graph-tree-view--show-line (pos)
  "Make the line at POS visible, without showing any other line."
  (save-excursion
    (goto-char pos)
    (outline-flag-region (max (point-min) (1- (line-beginning-position)))
                         (line-end-position) nil)))

(defun denote-graph-tree-view--expanded ()
  "Return the identifiers of lines whose children are visible."
  (let (ids)
    (save-excursion
     (save-restriction
      (widen)
      (goto-char (point-min))
      (while (not (eobp))
        (let ((level (denote-graph-tree-view--level)))
          (when (and (not (outline-invisible-p (line-end-position)))
                     (save-excursion
                       (forward-line 1)
                       (and (not (eobp))
                            (> (denote-graph-tree-view--level) level)
                            (not (outline-invisible-p (point))))))
            (push (denote-graph-tree-view--id-at) ids)))
        (forward-line 1))))
    ids))

;;;; Narrowing

(defvar-local denote-graph-tree-view--narrowed nil
  "Identifier of the note the buffer is narrowed to, or nil.")

(defvar-local denote-graph-tree-view--saved-folds nil
  "When narrowed, the folds to put back when widening.
A cons (IDS . ID): the notes whose lines were unfolded before
narrowing, and the note narrowed from.")

(defvar-local denote-graph-tree-view--narrowed-path ""
  "Titles from the top down to the narrowed note, for the header line.")

(defun denote-graph-tree-view--base ()
  "Return the level above the top line shown: 0, or more when narrowed."
  (if denote-graph-tree-view--narrowed
      (save-excursion (goto-char (point-min)) (1- (denote-graph-tree-view--level)))
    0))

(defun denote-graph-tree-view--narrow-to (id)
  "Narrow the buffer to note ID and the notes under it.
Unfold its children; leave the other folds as they are."
  (widen)
  (let ((pos (or (denote-graph-tree-view--find-line id)
                 (user-error "This note is not in the tree"))))
    (setq denote-graph-tree-view--narrowed-path
          (mapconcat (lambda (a) (denote-graph--title-of (denote-graph-tree-view--id-at a)))
                     (append (denote-graph-tree-view--ancestors pos) (list pos))
                     " › "))
    (goto-char pos)
    (outline-show-children)
    (narrow-to-region pos (save-excursion
                            (outline-end-of-subtree)
                            (min (point-max) (1+ (point)))))
    (setq denote-graph-tree-view--narrowed id)
    (goto-char (point-min))
    (denote-graph-tree-view--to-title)))

(defun denote-graph-tree-view-widen ()
  "Show the whole tree again, folded as it was before narrowing.
Point goes back to the note it was on when you narrowed."
  (interactive)
  (unless denote-graph-tree-view--narrowed (user-error "Not narrowed"))
  (pcase-let ((`(,expanded . ,here) denote-graph-tree-view--saved-folds))
    (widen)
    (setq denote-graph-tree-view--narrowed nil
          denote-graph-tree-view--saved-folds nil)
    (denote-graph-tree-view--restore-folds expanded)
    (goto-char (or (and here (denote-graph-tree-view--find-line here)) (point-min)))
    (denote-graph-tree-view--to-title)
    (when-let* ((win (get-buffer-window))) (with-selected-window win (recenter)))))

(defun denote-graph-tree-view--restore-folds (expanded)
  "Fold everything, then unfold the lines of the notes in EXPANDED."
  (outline-hide-sublevels 1)
  (dolist (id (reverse expanded))
    (when-let* ((pos (denote-graph-tree-view--find-line id)))
      (denote-graph-tree-view--reveal pos)
      (outline-show-children))))

(defun denote-graph-tree-view-narrow ()
  "Show only the note at point and the notes under it, as in Org.
On the top line of a narrowed buffer, show the whole tree again.  On
a line in italics, narrow to where the note is shown in full."
  (interactive)
  (let ((id (or (denote-graph-tree-view--id-at) (user-error "No note on this line"))))
    (if (and denote-graph-tree-view--narrowed
             (= (line-beginning-position) (point-min)))
        (denote-graph-tree-view-widen)
      ;; Remember the folds of the whole tree, not of a narrowed part.
      (unless denote-graph-tree-view--narrowed
        (setq denote-graph-tree-view--saved-folds
              (cons (denote-graph-tree-view--expanded) id)))
      (denote-graph-tree-view--narrow-to id)
      (message "Narrowed to %s; %s on this line or %s to see the whole tree"
               (denote-graph--title-of id)
               (substitute-command-keys "\\<denote-graph-tree-view-mode-map>\\[denote-graph-tree-view-narrow]")
               (substitute-command-keys "\\<denote-graph-tree-view-mode-map>\\[denote-graph-tree-view-widen]")))))

(defun denote-graph-tree-view--header ()
  "Return the header line of the tree buffer."
  (if denote-graph-tree-view--narrowed
      (concat " Narrowed: " denote-graph-tree-view--narrowed-path
              (substitute-command-keys
               "   \\<denote-graph-tree-view-mode-map>\\[denote-graph-tree-view-widen] whole tree  \\[describe-mode] help"))
    (substitute-command-keys
     " Notes tree   \\<denote-graph-tree-view-mode-map>\\[denote-graph-tree-view-open] open  \\[denote-graph-tree-view-cycle] fold  S-TAB all  1-9 levels  \\[denote-graph-tree-view-narrow] narrow  \\[denote-graph-tree-view-keyword] keyword  \\[describe-mode] help")))

;;;; Commands in the buffer

(defun denote-graph-tree-view-open (&optional other-window)
  "Open the note on the current line.
With OTHER-WINDOW (interactively, a prefix argument), open it in
another window."
  (interactive "P")
  (let ((id (or (denote-graph-tree-view--id-at) (user-error "No note on this line"))))
    (if other-window
        (let ((denote-graph-tree-open-function #'find-file-other-window))
          (denote-graph-tree--visit id))
      (denote-graph-tree--visit id))))

(defun denote-graph-tree-view-open-other-window ()
  "Open the note on the current line in another window."
  (interactive)
  (denote-graph-tree-view-open t))

(defun denote-graph-tree-view-display ()
  "Show the note on the current line in another window; stay in the tree."
  (interactive)
  (let ((id (or (denote-graph-tree-view--id-at) (user-error "No note on this line"))))
    (when-let* ((entry (gethash id denote-data))
                (file (denote-data-entry-path entry)))
      (unless (file-exists-p file)
        (user-error "The file for this note no longer exists; press g"))
      (display-buffer (find-file-noselect file) t))))

(defun denote-graph-tree-view-mouse (event)
  "Open the note clicked in EVENT, or fold or unfold its line."
  (interactive "e")
  (let ((pos (posn-point (event-end event))))
    (mouse-set-point event)
    (if (get-text-property pos 'denote-graph-tree-view-title)
        (denote-graph-tree-view-open)
      (let ((inhibit-message t)) (outline-cycle)))))

(defun denote-graph-tree-view-jump-to-main ()
  "On a line in italics, go to the line where the note is shown in full."
  (interactive)
  (unless (get-text-property (line-beginning-position) 'denote-graph-tree-view-ref)
    (user-error "This note is shown in full here already"))
  (let ((pos (denote-graph-tree-view--find-line (denote-graph-tree-view--id-at))))
    (unless (<= (point-min) pos (1- (point-max)))
      (denote-graph-tree-view-widen)
      (message "Showing the whole tree: that note is outside the narrowed part"))
    (denote-graph-tree-view--reveal pos)))

(defun denote-graph-tree-view-toggle-all ()
  "Unfold everything, or, if everything is unfolded, show only the top notes."
  (interactive)
  (let ((all-open (save-excursion
                    (goto-char (point-min))
                    (while (and (not (eobp)) (not (outline-invisible-p (point))))
                      (forward-line 1))
                    (eobp))))
    (if all-open
        (outline-hide-sublevels (+ (denote-graph-tree-view--base)
                                   (if denote-graph-tree-view--narrowed 2 1)))
      (outline-show-all))
    (denote-graph-tree-view--to-title)))

(defun denote-graph-tree-view-levels (n)
  "Show N levels of the tree (interactively, the digit typed).
When the buffer is narrowed, count from its top line."
  (interactive (list (- (aref (this-command-keys) 0) ?0)))
  (outline-hide-sublevels (+ (denote-graph-tree-view--base) (max 1 n)))
  (denote-graph-tree-view--to-title)
  (message "Showing %d level%s" n (if (= n 1) "" "s")))

(defun denote-graph-tree-view-keyword (keyword)
  "Show only the notes with KEYWORD and the notes above them."
  (interactive
   (list (completing-read
          "Show notes with keyword: "
          (let (kws)
            (maphash (lambda (_ e) (setq kws (append (denote-graph--keywords e) kws))) denote-data)
            (sort (delete-dups kws) #'string<))
          nil t)))
  (outline-hide-sublevels (+ (denote-graph-tree-view--base) 1))
  (let ((n 0) first)
    (save-excursion
      (goto-char (point-min))
      (while (not (eobp))
        (let ((id (denote-graph-tree-view--id-at)))
          (when (and id (not (get-text-property (point) 'denote-graph-tree-view-ref))
                     (member keyword (denote-graph--note-keywords id)))
            (setq n (1+ n))
            (unless first (setq first (point)))
            (dolist (a (denote-graph-tree-view--ancestors (point)))
              (denote-graph-tree-view--show-line a))
            (denote-graph-tree-view--show-line (point))))
        (forward-line 1)))
    (if first (goto-char first) (goto-char (point-min)))
    (denote-graph-tree-view--to-title)
    (message "%d note%s with keyword %s; g or S-TAB to see all" n (if (= n 1) "" "s") keyword)))

(defmacro denote-graph-tree-view--define-motion (name outline-command doc)
  "Define NAME, a command to run OUTLINE-COMMAND and move to the title.
DOC is the first line of its documentation."
  `(defun ,name (n)
     ,(concat doc "\nThen show the note if `denote-graph-tree-view-move-and-open'.")
     (interactive "p")
     (condition-case nil (,outline-command n) (error nil))
     (denote-graph-tree-view--to-title)
     (when denote-graph-tree-view-move-and-open
       (denote-graph-tree-view-display))))

(denote-graph-tree-view--define-motion denote-graph-tree-view-next
  outline-next-visible-heading "Go to the next visible line.")
(denote-graph-tree-view--define-motion denote-graph-tree-view-previous
  outline-previous-visible-heading "Go to the previous visible line.")
(denote-graph-tree-view--define-motion denote-graph-tree-view-forward
  outline-forward-same-level "Go to the next note with the same parent.")
(denote-graph-tree-view--define-motion denote-graph-tree-view-backward
  outline-backward-same-level "Go to the previous note with the same parent.")

(defun denote-graph-tree-view-up (n)
  "Go up N levels, to the parent of the current note."
  (interactive "p")
  (condition-case nil (outline-up-heading n) (error (user-error "At the top")))
  (denote-graph-tree-view--to-title))

(defun denote-graph-tree-view-cycle ()
  "Fold or unfold the current line, as TAB in Org."
  (interactive)
  (let ((inhibit-message t)) (outline-cycle))
  (denote-graph-tree-view--to-title))

(defun denote-graph-tree-view-refresh (&optional _ignore-auto _noconfirm)
  "Rebuild the tree, keeping what is unfolded and where point is."
  (interactive)
  (let* ((inhibit-read-only t)
         (expanded (denote-graph-tree-view--expanded))
         (here (denote-graph-tree-view--id-at))
         (narrowed denote-graph-tree-view--narrowed)
         (h (denote-graph-hierarchy denote-graph-tree-show-references)))
    (widen)
    (setq denote-graph-tree-view--narrowed nil)
    (erase-buffer)
    (denote-graph-tree-view--insert h)
    (outline-hide-sublevels 1)
    (dolist (id (nreverse expanded))
      (when-let* ((pos (denote-graph-tree-view--find-line id)))
        (denote-graph-tree-view--reveal pos)
        (outline-show-children)))
    (when (and narrowed (denote-graph-tree-view--find-line narrowed))
      (denote-graph-tree-view--narrow-to narrowed))
    (let ((pos (and here (denote-graph-tree-view--find-line here))))
      (goto-char (if (and pos (<= (point-min) pos (1- (point-max)))) pos (point-min))))
    (denote-graph-tree-view--to-title)))

(defvar denote-graph-tree-view-mode-map
  (let ((map (make-sparse-keymap)))
    (define-key map (kbd "RET") #'denote-graph-tree-view-open)
    (define-key map (kbd "o") #'denote-graph-tree-view-open-other-window)
    (define-key map (kbd "v") #'denote-graph-tree-view-display)
    (define-key map (kbd "TAB") #'denote-graph-tree-view-cycle)
    (define-key map (kbd "S-TAB") #'denote-graph-tree-view-toggle-all)
    (define-key map (kbd "<backtab>") #'denote-graph-tree-view-toggle-all)
    (dotimes (i 9) (define-key map (kbd (number-to-string (1+ i))) #'denote-graph-tree-view-levels))
    (define-key map (kbd "n") #'denote-graph-tree-view-next)
    (define-key map (kbd "p") #'denote-graph-tree-view-previous)
    (define-key map (kbd "f") #'denote-graph-tree-view-forward)
    (define-key map (kbd "b") #'denote-graph-tree-view-backward)
    (define-key map (kbd "u") #'denote-graph-tree-view-up)
    (define-key map (kbd "j") #'denote-graph-tree-view-jump-to-main)
    (define-key map (kbd "k") #'denote-graph-tree-view-keyword)
    (define-key map (kbd "s") #'denote-graph-tree-view-narrow)
    (define-key map (kbd "w") #'denote-graph-tree-view-widen)
    (define-key map (kbd "C-x n s") #'denote-graph-tree-view-narrow)
    (define-key map (kbd "C-x n w") #'denote-graph-tree-view-widen)
    (define-key map (kbd "g") #'revert-buffer)
    (define-key map (kbd "q") #'quit-window)
    (define-key map (kbd "?") #'describe-mode)
    (define-key map [mouse-1] #'denote-graph-tree-view-mouse)
    map)
  "Keymap for `denote-graph-tree-view-mode'.")

(define-derived-mode denote-graph-tree-view-mode special-mode "Denote Tree"
  "Major mode for the tree of notes made by `denote-graph-tree-view'.

Every line is a note.  A line ending in a count has notes under it;
TAB folds and unfolds it, as in Org.  A line in italics is a note
shown in full under another parent, as \"(originally in: ...)\" says.

\\{denote-graph-tree-view-mode-map}"
  :interactive nil
  (setq-local outline-regexp ".")
  (setq-local outline-level #'denote-graph-tree-view--level)
  (setq-local outline-minor-mode-use-buttons nil)
  (setq-local revert-buffer-function #'denote-graph-tree-view-refresh)
  (setq-local truncate-lines t)
  (setq-local header-line-format '(:eval (denote-graph-tree-view--header)))
  (outline-minor-mode 1))

;;;; Following changes to notes

(defun denote-graph-tree-view--refresh-later (&rest _)
  "Refresh the tree buffer soon, if there is one."
  (when (get-buffer denote-graph-tree-view-buffer-name)
    (run-at-time 0.1 nil #'denote-graph-tree-view--refresh-now)))

(defun denote-graph-tree-view--refresh-now ()
  "Refresh the tree buffer, updating the cache for saved notes first."
  (when-let* ((buf (get-buffer denote-graph-tree-view-buffer-name)))
    (with-current-buffer buf
      (dolist (win (or (get-buffer-window-list buf nil t) (list nil)))
        (if win
            (with-selected-window win (denote-graph-tree-view-refresh))
          (denote-graph-tree-view-refresh))))))

(defun denote-graph-tree-view--after-save ()
  "Update the cache for a saved note, then refresh the tree buffer."
  (when (and buffer-file-name
             (get-buffer denote-graph-tree-view-buffer-name)
             (denote-file-is-in-denote-directory-p buffer-file-name)
             (denote-file-has-denoted-filename-p buffer-file-name))
    (denote-data-write-entry buffer-file-name)
    (denote-graph-tree-view--refresh-later)))

(defun denote-graph-tree-view--after-rename (old-id id _title _keywords _signature path)
  "Update the cache after a rename from OLD-ID to ID at PATH, then refresh."
  (when (get-buffer denote-graph-tree-view-buffer-name)
    (unless (equal old-id id) (remhash old-id denote-data))
    (when (file-exists-p path) (denote-data-write-entry path))
    (denote-graph-tree-view--refresh-later)))

(defun denote-graph-tree-view--after-new (_id _signature _title _keywords path)
  "Add the new note at PATH to the cache, then refresh."
  (when (get-buffer denote-graph-tree-view-buffer-name)
    (run-at-time 0 nil (lambda ()
                         (when (file-exists-p path) (denote-data-write-entry path))
                         (denote-graph-tree-view--refresh-later)))))

(defun denote-graph-tree-view--hooks (add)
  "Add the hooks that keep the tree buffer current if ADD, else remove them."
  (let ((fn (if add #'add-hook #'remove-hook)))
    (funcall fn 'after-save-hook #'denote-graph-tree-view--after-save)
    (funcall fn 'denote-after-rename-functions #'denote-graph-tree-view--after-rename)
    (funcall fn 'denote-new-note-functions #'denote-graph-tree-view--after-new)))

(defun denote-graph-tree-view--killed ()
  "Remove the hooks when the tree buffer is killed."
  (denote-graph-tree-view--hooks nil))

;;;; Entry points

;;;###autoload
(defun denote-graph-tree-view ()
  "Show the tree of notes in a foldable buffer, folded to the top notes.
See `denote-graph-tree-view-mode' for the keys."
  (interactive)
  (denote-graph--ensure-cache)
  (let ((buf (get-buffer-create denote-graph-tree-view-buffer-name)))
    (with-current-buffer buf
      (unless (derived-mode-p 'denote-graph-tree-view-mode)
        (denote-graph-tree-view-mode)
        (add-hook 'kill-buffer-hook #'denote-graph-tree-view--killed nil t))
      (widen)
      (setq denote-graph-tree-view--narrowed nil
            denote-graph-tree-view--saved-folds nil)
      (let ((inhibit-read-only t))
        (erase-buffer)
        (denote-graph-tree-view--insert (denote-graph-hierarchy denote-graph-tree-show-references)))
      (outline-hide-sublevels (max 1 denote-graph-tree-view-levels))
      (goto-char (point-min))
      (denote-graph-tree-view--to-title))
    (denote-graph-tree-view--hooks t)
    (pop-to-buffer-same-window buf)
    buf))

;;;###autoload
(defun denote-graph-tree-view-note ()
  "Show the tree of notes, unfolded at the note in the current buffer."
  (interactive)
  (let ((id (and buffer-file-name (denote-retrieve-filename-identifier buffer-file-name))))
    (unless id (user-error "This buffer is not a Denote note"))
    (with-current-buffer (denote-graph-tree-view)
      (if-let* ((pos (denote-graph-tree-view--find-line id)))
          (progn (denote-graph-tree-view--reveal pos) (outline-show-children)
                 (set-window-point (get-buffer-window) (point)))
        (message "This note is not in the tree yet; save it, then press g")))))

(provide 'denote-graph-tree-view)
;;; denote-graph-tree-view.el ends here
