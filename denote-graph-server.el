;;; denote-graph-server.el --- Live browser view of the Denote graph -*- lexical-binding: t -*-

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

;; Serves the graph from `denote-graph' to a browser page over a
;; websocket.  Data flows one way: when you save, create or rename a
;; note, the page updates.  The page never controls Emacs, and what you
;; do in Emacs (which note you visit) does not move the page.  See
;; docs/PROTOCOL.md for the messages.
;;
;; M-x denote-graph-open starts the server (if needed) and opens the
;; page in your browser.  M-x denote-graph-mode turns the server off.
;;
;; The page needs no internet connection: Emacs puts the bundled graph
;; library (vendor/force-graph, MIT license) into the page when it
;; writes it.
;;
;; The server listens on 127.0.0.1 only.  The page is written to a
;; temporary file with a random token; the browser must send that
;; token before Emacs answers anything, so other web pages cannot use
;; the local port to read notes.

;;; Code:

(require 'denote-graph-core)
(require 'denote-graph-sequence)
(require 'websocket)

(defconst denote-graph--directory
  (file-name-directory (or load-file-name buffer-file-name
                           (locate-library "denote-graph-server")))
  "Directory of the denote-graph package, where index.html and vendor/ live.")

(defcustom denote-graph-port 35921
  "Port for the websocket connection between Emacs and the browser."
  :type 'natnum
  :group 'denote-graph)

(defcustom denote-graph-update-on-save t
  "If non-nil, changes to notes appear in the graph as they happen.
`denote-data-mode' updates its cache when you save, rename or remove a
note; with this option the graph follows, through
`denote-data-after-change-functions'."
  :type 'boolean
  :group 'denote-graph)

(defvar denote-graph--server nil "The websocket server process.")
(defvar denote-graph--clients nil "Websockets that sent a valid `hello'.")
(defvar denote-graph--token nil "Token the page must send in `hello'.")
(defvar denote-graph--page nil "Temporary file holding the page.")
(defvar denote-graph--directories nil "The `denote-directories' the pages show.")

;;;; Sending

(defun denote-graph--send (ws message)
  "Send MESSAGE, an alist, to websocket WS as JSON."
  (when (websocket-openp ws)
    (websocket-send-text ws (json-serialize message))))

(defun denote-graph--broadcast (message)
  "Send MESSAGE, an alist, to every connected page."
  (when denote-graph--clients
    (let ((text (json-serialize message)))
      (dolist (ws denote-graph--clients)
        (if (websocket-openp ws)
            (websocket-send-text ws text)
          (setq denote-graph--clients (delq ws denote-graph--clients)))))))

(defvar denote-graph--sequence-links nil
  "The sequence links last sent to the pages.")

(defun denote-graph--graph-message ()
  "Return the `graph' message for the whole graph."
  (let ((data (denote-graph-to-object (denote-graph-build))))
    (setq denote-graph--sequence-links (denote-graph-sequence-links))
    `((type . "graph")
      (data . ,(append data `((sequenceLinks . ,(denote-graph-sequence-links-object
                                                  denote-graph--sequence-links))))))))

(defun denote-graph--send-sequence-links ()
  "Send the sequence links to every page if they changed."
  (let ((links (denote-graph-sequence-links)))
    (unless (equal links denote-graph--sequence-links)
      (setq denote-graph--sequence-links links)
      (denote-graph--broadcast
       `((type . "sequence-links")
         (links . ,(denote-graph-sequence-links-object links)))))))

(defun denote-graph--link-json (link)
  "Return LINK, a (SOURCE . TARGET) pair, as an alist for JSON."
  `((source . ,(car link)) (target . ,(cdr link))))

(defun denote-graph--send-update (id)
  "Send a `node-upsert' for note ID to every page."
  (pcase (denote-graph-note-update id)
    (`(,node ,links ,missing)
     (denote-graph--broadcast
      `((type . "node-upsert")
        (node . ,(denote-graph--node-json node))
        (links . ,(vconcat (mapcar #'denote-graph--link-json links)))
        (missing . ,(vconcat (mapcar #'denote-graph--node-json missing))))))))

;;;; Receiving

(defun denote-graph--on-message (ws frame)
  "Handle FRAME received on websocket WS."
  (let* ((denote-directory denote-graph--directories)
         (message (condition-case nil
                      (json-parse-string (websocket-frame-text frame)
                                         :object-type 'alist :null-object nil)
                    (error nil)))
         (type (alist-get 'type message)))
    (cond
     ((not (memq ws denote-graph--clients))
      (if (and (equal type "hello")
               (equal (alist-get 'token message) denote-graph--token))
          (progn
            (push ws denote-graph--clients)
            (denote-graph--send ws (denote-graph--graph-message)))
        (websocket-close ws)))
     ((equal type "refresh")
      (denote-graph--send ws (denote-graph--graph-message)))
     ((equal type "note-text")
      (denote-graph--send ws (denote-graph--note-text-message (alist-get 'id message)))))))

(defun denote-graph--note-text-message (id)
  "Return the `note-text' message for note ID; see docs/PROTOCOL.md."
  (let ((reply (denote-graph-note-text id)))
    `((type . "note-text")
      (id . ,(if (stringp id) id :null))
      (format . ,(alist-get 'format reply))
      (text . ,(or (alist-get 'text reply) :null))
      (truncated . ,(if (alist-get 'truncated reply) t :false))
      (reason . ,(or (alist-get 'reason reply) :null)))))

(defun denote-graph--on-close (ws)
  "Forget websocket WS."
  (setq denote-graph--clients (delq ws denote-graph--clients)))

;;;; Live updates

(defun denote-graph--after-change (id)
  "Send the change of note ID in `denote-data' to every page.
If ID is nil, all of `denote-data' changed, so send the whole graph.
Ignore changes for other `denote-directories', such as a silo.
This is for `denote-data-after-change-functions'."
  (when (and denote-graph-update-on-save denote-graph--clients
             (equal (denote-directories) denote-graph--directories))
    (cond
     ((null id)
      (when (denote-data-get-current-table)
        (denote-graph--broadcast (denote-graph--graph-message))))
     ((denote-data-get id)
      (denote-graph--send-update id)
      (denote-graph--send-sequence-links))
     (t
      (denote-graph--broadcast `((type . "node-delete") (id . ,id)))
      (denote-graph--send-sequence-links)))))

(defun denote-graph--hooks (add)
  "Add our hooks if ADD is non-nil, else remove them."
  (if add
      (add-hook 'denote-data-after-change-functions #'denote-graph--after-change)
    (remove-hook 'denote-data-after-change-functions #'denote-graph--after-change)))

;;;; The page

(defconst denote-graph--library "vendor/force-graph/force-graph.min.js"
  "The graph library, relative to `denote-graph--directory'.")

(defun denote-graph--read-file (relative)
  "Return the contents of RELATIVE, a file in the package directory."
  (let ((file (expand-file-name relative denote-graph--directory)))
    (unless (file-readable-p file)
      (user-error "Denote-graph: missing %s; the package seems incomplete" file))
    (with-temp-buffer
      (let ((coding-system-for-read 'utf-8))
        (insert-file-contents file))
      (buffer-string))))

(defun denote-graph--library-script ()
  "Return a <script> element holding the bundled graph library."
  (let ((js (denote-graph--read-file denote-graph--library)))
    ;; Text inside <script> must not contain "</script" or "<!--".
    (when (or (string-search "</script" js) (string-search "<!--" js))
      (error "denote-graph: %s cannot be embedded in the page" denote-graph--library))
    (concat "<script>\n" js "\n</script>")))

(defun denote-graph--fill-marker (marker text)
  "Replace MARKER in the current buffer with TEXT, literally."
  (goto-char (point-min))
  (unless (search-forward marker nil t)
    (error "Denote-graph: index.html has no %s marker" marker))
  (replace-match text t t))

(defun denote-graph--write-page ()
  "Write the page with this session's port and token; return its path.
The page is self-contained: it holds the graph library too, so it
loads nothing from the network."
  (let ((template (denote-graph--read-file "index.html"))
        (library (denote-graph--library-script))
        (config (json-serialize `((port . ,denote-graph-port)
                                  (token . ,denote-graph--token)))))
    (unless (and denote-graph--page (file-exists-p denote-graph--page))
      (setq denote-graph--page (make-temp-file "denote-graph-" nil ".html")))
    (with-temp-file denote-graph--page
      (set-buffer-file-coding-system 'utf-8-unix)
      (insert template)
      (denote-graph--fill-marker "<!--DENOTE_GRAPH_LIBRARY-->" library)
      (denote-graph--fill-marker "/*DENOTE_GRAPH_CONFIG*/"
                                 (format "window.DENOTE_GRAPH_CONFIG = %s;" config)))
    (set-file-modes denote-graph--page #o600)
    denote-graph--page))

;;;; Mode and commands

(defun denote-graph--random-token ()
  "Return a random hexadecimal token."
  (secure-hash 'sha256 (format "%s%s%s%s" (random t) (current-time)
                               (emacs-pid) (random most-positive-fixnum))))

(defun denote-graph--start ()
  "Start the server for the current `denote-directories'."
  (denote-graph--ensure-cache)
  (setq denote-graph--directories (denote-directories))
  (setq denote-graph--token (denote-graph--random-token)
        denote-graph--clients nil)
  (setq denote-graph--server
        (websocket-server denote-graph-port
                          :host 'local
                          :on-message #'denote-graph--on-message
                          :on-close #'denote-graph--on-close))
  (denote-graph--hooks t))

(defun denote-graph--stop ()
  "Stop the server and forget the clients."
  (denote-graph--hooks nil)
  (when denote-graph--server
    (websocket-server-close denote-graph--server))
  (when (and denote-graph--page (file-exists-p denote-graph--page))
    (delete-file denote-graph--page))
  (setq denote-graph--server nil
        denote-graph--clients nil
        denote-graph--token nil
        denote-graph--page nil
        denote-graph--directories nil
        denote-graph--sequence-links nil))

;;;###autoload
(define-minor-mode denote-graph-mode
  "Serve the Denote graph to a browser page and keep it up to date.
Use `denote-graph-open' to open the page."
  :global t
  :group 'denote-graph
  (if denote-graph-mode
      (condition-case err
          (denote-graph--start)
        (error (denote-graph--stop)
               (setq denote-graph-mode nil)
               (signal (car err) (cdr err))))
    (denote-graph--stop)))

;;;###autoload
(defun denote-graph--use-current-directories ()
  "Make the pages show the current `denote-directories', such as a silo."
  (unless (equal (denote-directories) denote-graph--directories)
    (denote-graph--ensure-cache)
    (setq denote-graph--directories (denote-directories))
    (when denote-graph--clients
      (denote-graph--broadcast (denote-graph--graph-message)))))

(defun denote-graph-open ()
  "Open the Denote graph of the current `denote-directories' in the browser.
Start the server if needed.  Pages that are already open switch to
these directories."
  (interactive)
  (if denote-graph-mode
      (denote-graph--use-current-directories)
    (denote-graph-mode 1))
  (browse-url-of-file (denote-graph--write-page)))

;;;###autoload
(defun denote-graph-refresh (&optional full)
  "Rebuild the graph and send it to every open page.
With prefix argument FULL, have `denote-data-write-all' read all files
again first.  This drops entries for files that were deleted or that
belong to a previous `denote-directory'."
  (interactive "P")
  (let ((denote-directory (or denote-graph--directories denote-directory)))
    (cond
     (full
      (denote-data-write-all :force))
     (denote-graph--clients
      (denote-graph--broadcast (denote-graph--graph-message)))))
  (unless denote-graph--clients
    (message "No graph page is connected")))

(provide 'denote-graph-server)
;;; denote-graph-server.el ends here
