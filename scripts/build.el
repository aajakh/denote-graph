;;; build.el --- Build denote-graph from a source checkout -*- lexical-binding: t -*-

;; Copyright (C) 2026  AAjakh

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

;; Check that the dependencies are installed and byte-compile
;; denote-graph.  Run it from the top of the checkout, on any system:
;;
;;   emacs -Q --batch -l scripts/build.el
;;
;; The dependencies, Denote and websocket, are found among your
;; installed packages.  If you keep them elsewhere, list their folders
;; in the environment variable DENOTE_GRAPH_LOAD_PATH, separated like
;; PATH (":" on Linux and macOS, ";" on Windows).

;;; Code:

(require 'package)
(require 'bytecomp)

(defconst denote-graph-build--root
  (file-name-directory (directory-file-name
                        (file-name-directory (or load-file-name buffer-file-name))))
  "Top folder of the checkout.")

(defconst denote-graph-build--files
  '("denote-graph-core.el" "denote-graph-server.el"
    "denote-graph-tree.el" "denote-graph-tree-view.el" "denote-graph.el")
  "The package's Lisp files, in dependency order.")

(defun denote-graph-build--fail (format-string &rest args)
  "Print FORMAT-STRING with ARGS as an error and exit with status 1."
  (message "Build failed: %s" (apply #'format format-string args))
  (kill-emacs 1))

;; Find the dependencies.
(package-initialize)
(dolist (dir (split-string (or (getenv "DENOTE_GRAPH_LOAD_PATH") "")
                           path-separator t))
  (add-to-list 'load-path (expand-file-name dir)))
(add-to-list 'load-path denote-graph-build--root)

(unless (require 'denote nil t)
  (denote-graph-build--fail
   "Denote is not installed.  Install it from its main branch:
  M-x package-vc-install RET https://github.com/protesilaos/denote RET"))
(unless (boundp 'denote-data)
  (denote-graph-build--fail
   "the Denote found in %s has no `denote-data' cache.
The cache is on Denote's main branch; install Denote from there:
  M-x package-vc-install RET https://github.com/protesilaos/denote RET"
   (file-name-directory (locate-library "denote"))))
(unless (require 'websocket nil t)
  (denote-graph-build--fail
   "the websocket package is not installed.  Install it from GNU ELPA:
  M-x package-install RET websocket RET"))

;; Compile.
(let ((default-directory denote-graph-build--root)
      (byte-compile-error-on-warn nil)
      (failed nil))
  (dolist (file denote-graph-build--files)
    (unless (byte-compile-file (expand-file-name file))
      (push file failed)))
  (when failed
    (denote-graph-build--fail "could not compile %s"
                              (mapconcat #'identity (nreverse failed) ", "))))

;; How to use it.
(message "
denote-graph is built.  Add this to your init file:

  (use-package denote-graph
    :load-path %S
    :commands (denote-graph-open denote-graph-tree-browse denote-graph-tree-find
               denote-graph-tree-view denote-graph-tree-view-note))

After updating the source (git pull), run this build again."
         (directory-file-name denote-graph-build--root))

;;; build.el ends here
