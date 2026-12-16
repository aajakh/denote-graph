;;; denote-graph.el --- Graph view of Denote notes -*- lexical-binding: t -*-

;; Copyright (C) 2026  AAjakh

;; Author: AAjakh
;; Maintainer: AAjakh
;; URL: https://github.com/aajakh/denote-graph
;; Version: 0.1.0
;; Package-Requires: ((emacs "28.1") (denote "4.3") (denote-data "0.1.1") (websocket "1.15"))
;; Keywords: hypermedia, outlines, files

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

;; Views of the links between Denote notes, built on the in-memory
;; cache of the denote-data package (`denote-data'):
;;
;; - A live graph in the browser, in the spirit of org-roam-ui:
;;   M-x denote-graph-open.
;; - A tree of notes built from links, in the minibuffer:
;;   M-x denote-graph-tree-browse, M-x denote-graph-tree-find.
;; - The same tree in a foldable buffer: M-x denote-graph-tree-view.
;;
;; With the denote-sequence package, the graph also shows the links
;; between notes in a sequence.
;;
;; Loading this file loads the whole package:
;;
;;   denote-graph-core.el       the data layer: graph and tree of notes
;;   denote-graph-sequence.el   the links of denote-sequence, if installed
;;   denote-graph-server.el     the live graph in the browser
;;   denote-graph-tree.el       the tree in the minibuffer
;;   denote-graph-tree-view.el  the tree in a foldable buffer
;;
;; With use-package:
;;
;;   (use-package denote-graph
;;     :vc (:url "https://github.com/aajakh/denote-graph"))
;;
;; See README.md for installation, the commands and their options.

;;; Code:

(require 'denote-graph-core)
(require 'denote-graph-sequence)
(require 'denote-graph-server)
(require 'denote-graph-tree)
(require 'denote-graph-tree-view)

(provide 'denote-graph)
;;; denote-graph.el ends here
