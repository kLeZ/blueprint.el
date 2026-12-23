;;; blueprint-links.el --- Links between the files of the document  -*- lexical-binding:t; -*-
;; SPDX-License-Identifier: MIT

;; Author: kLeZ <julius8774@gmail.com>
;; URL: https://github.com/kLeZ/blueprint.el

;;; Commentary:

;; master.org assembles files that also link to each other, such as
;; "[[file:glossary.org::*Order][order]]".  In Emacs those links open
;; the source file.  In the exported document that file is not a file
;; any more, it is a section, but Org exports the link as a link to
;; glossary.html or glossary.org, which the reader does not have.
;;
;; During the export of master.org this module turns every link to an
;; Org file of the document into an internal link to the right section,
;; and every link to an Org file outside it into what
;; `blueprint-export-outside-links' says.  Source files are never
;; changed: everything happens in Org's temporary export copy.
;;
;; `blueprint--link-problems' uses the same rules to tell the lint
;; which links lead nowhere.

;;; Code:

(require 'blueprint-core)
(require 'cl-lib)
(require 'ol)
(require 'org-element)
(require 'ox)

(defcustom blueprint-export-outside-links 'text
  "What an export does with a link to an Org file outside the document.
The document is master.org and what it includes.  A typical case is a
link to an ADR.

`text' (the default): the description alone, as plain text; without a
description, the path as verbatim text.
`keep': the link stays as Org exports it."
  :type '(choice (const :tag "Description as plain text" text)
                 (const :tag "Leave the link as it is" keep))
  :group 'blueprint)

;;; --- Finding the section a link points to ---

(defun blueprint--link-normalize (string)
  "Return STRING for comparing headings: no cookies, single spaces, lower case."
  (downcase
   (string-trim
    (replace-regexp-in-string
     "[ \t\n]+" " "
     (replace-regexp-in-string "\\[[0-9]*\\(?:%\\|/[0-9]*\\)\\]" "" string)))))

(defun blueprint--link-org-file-p (link)
  "Return non-nil when LINK is a file link to an Org file."
  (and (equal (org-element-property :type link) "file")
       (string-match-p "\\.org\\'" (org-element-property :path link))))

(defun blueprint--link-enclosing-headline (element)
  "Return the headline that holds ELEMENT, or nil."
  (org-element-lineage element '(headline)))

(defun blueprint--link-excluded-p (headline exclude)
  "Return non-nil when HEADLINE or a heading above it is not exported.
EXCLUDE is the list of tags the export leaves out."
  (cl-some (lambda (el)
             (and (eq (org-element-type el) 'headline)
                  (blueprint--excluded-headline-p el exclude)))
           (cons headline (org-element-lineage headline))))

(defun blueprint--link-find (tree search beg end exclude)
  "Return the headline SEARCH points to in TREE, between BEG and END.
SEARCH is the part of a link after \"::\".  \"*Title\" is a heading,
\"#id\" a CUSTOM_ID, any other text a <<target>>, a #+NAME: or, as Org
does, a heading.  A target or a name gives the headline that holds
it.  Headlines the export leaves out, given the tags in EXCLUDE, are
never returned.  nil when nothing matches."
  (cl-labels
      ((inside (el) (and (>= (org-element-property :begin el) beg)
                         (< (org-element-property :begin el) end)))
       (exported (hl) (not (blueprint--link-excluded-p hl exclude)))
       (headline (pred)
         (org-element-map tree 'headline
           (lambda (hl) (and (inside hl) (exported hl) (funcall pred hl) hl))
           nil t))
       (titled (title)
         (let ((wanted (blueprint--link-normalize title)))
           (headline (lambda (hl)
                       (equal (blueprint--link-normalize
                               (org-element-property :raw-value hl))
                              wanted)))))
       (holder (types prop value)
         (org-element-map tree types
           (lambda (el)
             (let ((hl (blueprint--link-enclosing-headline el)))
               (and (equal (org-element-property prop el) value)
                    hl (inside hl) (exported hl) hl)))
           nil t)))
    (cond
     ((string-prefix-p "*" search) (titled (substring search 1)))
     ((string-prefix-p "#" search)
      (headline (lambda (hl) (equal (org-element-property :CUSTOM_ID hl)
                                    (substring search 1)))))
     (t (or (holder '(target) :value search)
            (holder org-element-all-elements :name search)
            (titled search))))))

;;; --- Where each included file ends up in the export copy ---

(defvar blueprint--link-regions nil
  "List of (N FILE BASE) of the files included so far, during an export.
N is the number in the sentinel comments around the text of FILE, BASE
the directory its relative links are resolved against.")

(defconst blueprint--link-sentinel-regexp
  "^[ \t]*# blueprint-file-\\(begin\\|end\\) \\([0-9]+\\)\n"
  "Comment lines around the text of an included file, during export.")

(defun blueprint--link-exporting-p ()
  "Return non-nil when the current export copy is that of a master.org."
  (let ((file (buffer-file-name (buffer-base-buffer))))
    (and file
         (equal (file-name-nondirectory file) "master.org")
         (ignore-errors
           (let ((default-directory (file-name-directory file)))
             (file-equal-p file (blueprint--master-file (blueprint--root))))))))

(defvar blueprint--link-active nil
  "Non-nil while the includes of a master.org are being expanded.")

(defun blueprint--link-around-expand (orig &optional included &rest args)
  "Mark the included files while ORIG expands the includes of a master.org.
INCLUDED and ARGS are those of `org-export-expand-include-keyword',
which calls itself for nested includes: the outermost call, the one
without INCLUDED, decides whether this is a Blueprint document."
  (if included
      (apply orig included args)
    (setq blueprint--link-regions nil)
    (let ((blueprint--link-active (blueprint--link-exporting-p)))
      (apply orig included args))))

(defun blueprint--link-around-prepare
    (orig file &optional lines ind minlevel id footnotes includer)
  "Put sentinel comments around the text ORIG returns for FILE.
Only for a file included as Org text, which is when ID is non-nil: a
file included as a block is not live text.  LINES, IND, MINLEVEL,
FOOTNOTES and INCLUDER are those of
`org-export--prepare-file-contents'.  Org makes the relative links of
FILE relative to INCLUDER; in a nested include INCLUDER is nil and
they stay relative to FILE."
  (let ((text (funcall orig file lines ind minlevel id footnotes includer)))
    (if (not (and blueprint--link-active id))
        text
      (let ((n (1+ (length blueprint--link-regions)))
            (indent (make-string (or ind 0) ?\s)))
        (push (list n (file-truename file)
                    (file-name-directory (or includer file)))
              blueprint--link-regions)
        (concat (format "%s# blueprint-file-begin %d\n" indent n)
                text
                (if (string-suffix-p "\n" text) "" "\n")
                (format "%s# blueprint-file-end %d\n" indent n))))))

(defun blueprint--link-collect-regions ()
  "Remove the sentinels of the buffer; return the regions they marked.
A list of (BEG END FILE BASE), positions as markers, inner regions
before the ones that hold them."
  (let (open regions)
    (goto-char (point-min))
    (while (re-search-forward blueprint--link-sentinel-regexp nil t)
      (let ((begin (equal (match-string 1) "begin"))
            (n (string-to-number (match-string 2))))
        (replace-match "" t t)
        (if begin
            (push (cons n (copy-marker (point))) open)
          (let ((start (cdr (assq n open)))
                (data (cdr (assq n blueprint--link-regions))))
            (when (and start data)
              (push (cons start (cons (copy-marker (point)) data)) regions))))))
    (nreverse regions)))

(defun blueprint--link-file-headline (tree region exclude)
  "Return the headline of TREE that stands for the whole file of REGION.
The heading right above the include, when nothing is written between
the two; otherwise the first heading of the file; otherwise the
heading the include is under.  EXCLUDE as in `blueprint--link-find'."
  (let* ((beg (marker-position (nth 0 region)))
         (end (marker-position (nth 1 region)))
         (above nil) (first nil))
    (org-element-map tree 'headline
      (lambda (hl)
        (let ((pos (org-element-property :begin hl)))
          (cond ((blueprint--link-excluded-p hl exclude))
                ((and (< pos beg) (> (org-element-property :end hl) beg))
                 (setq above hl))
                ((and (not first) (>= pos beg) (< pos end))
                 (setq first hl))))))
    (if (and above first
             (save-excursion
               (goto-char (org-element-property :begin above))
               (forward-line 1)
               (when (looking-at-p org-property-start-re)
                 (re-search-forward org-property-end-re nil t)
                 (forward-line 1))
               (string-match-p "[^ \t\n]"
                               (buffer-substring-no-properties
                                (min (point) beg) beg))))
        first
      (or above first))))

(defun blueprint--link-text (link)
  "Return the description of LINK as written in the buffer, or nil."
  (let ((beg (org-element-property :contents-begin link)))
    (and beg (buffer-substring-no-properties
              beg (org-element-property :contents-end link)))))

(defun blueprint--link-replacement (link target ids)
  "Return the Org text that replaces LINK.
TARGET is the headline it points to, or nil for a file outside the
document.  IDS is a hash table from headlines to their CUSTOM_ID, to
which a new id is added when TARGET has none."
  (let ((text (blueprint--link-text link)))
    (if (not target)
        (or text (format "=%s=" (org-element-property :path link)))
      (let ((id (or (org-element-property :CUSTOM_ID target)
                    (gethash target ids)
                    (puthash target
                             (format "blueprint-section-%d"
                                     (1+ (hash-table-count ids)))
                             ids))))
        (format "[[#%s][%s]]" id
                (or text
                    (org-link-display-format
                     (org-element-property :raw-value target))))))))

(defun blueprint--link-odt-custom-id-href (data _backend info)
  "Point ODT custom-id links in DATA to the bookmark Org writes.
INFO is the export communication channel.  Org's ODT backend writes
a custom-id link's href from :CUSTOM_ID, but names the heading's
bookmark with `org-export-get-reference'.  Rewrite the href in DATA
to that reference so the link reaches an existing bookmark."
  (if (and data (string-match "xlink:href=\"\\(#[^\"]*\\)\"" data))
      (let* ((id (substring (match-string 1 data) 1))
             (hl (org-element-map (plist-get info :parse-tree) 'headline
                   (lambda (h)
                     (and (equal (org-element-property :CUSTOM_ID h) id) h))
                   nil t)))
        (if hl
            (replace-regexp-in-string
             "xlink:href=\"#[^\"]*\""
             (format "xlink:href=\"#%s\"" (org-export-get-reference hl info))
             data t t)
          data))
    data))

(defun blueprint--resolve-document-links (backend)
  "Turn links between files of the document into internal links.
Runs in the export copy, after the includes are expanded.  BACKEND is
the export backend: for ODT it also installs a buffer-local link
filter that aligns custom-id hrefs with heading bookmarks.  See the
commentary of this file."
  (when blueprint--link-regions
    (when (org-export-derived-backend-p backend 'odt)
      (setq-local org-export-filter-link-functions
                  (cons #'blueprint--link-odt-custom-id-href
                        (if (listp org-export-filter-link-functions)
                            org-export-filter-link-functions
                          (list org-export-filter-link-functions)))))
    (save-excursion
      (let* ((regions (blueprint--link-collect-regions))
             (tree (org-element-parse-buffer))
             (exclude (blueprint--export-exclude-tags tree))
             (master (file-truename (buffer-file-name (buffer-base-buffer))))
             (ids (make-hash-table :test 'eq))
             (edits '()))
        (setq blueprint--link-regions nil)
        (org-element-map tree 'link
          (lambda (link)
            (when (blueprint--link-org-file-p link)
              (let* ((pos (org-element-property :begin link))
                     (home (cl-find-if (lambda (r) (and (<= (nth 0 r) pos)
                                                        (< pos (nth 1 r))))
                                       regions))
                     (file (file-truename
                            (expand-file-name (org-element-property :path link)
                                              (or (nth 3 home)
                                                  (file-name-directory master)))))
                     (search (org-element-property :search-option link))
                     (places (if (equal file master)
                                 (list (list (copy-marker (point-min))
                                             (copy-marker (point-max))))
                               (cl-remove-if-not
                                (lambda (r) (equal (nth 2 r) file)) regions)))
                     (target
                      (and places
                           (or (and search
                                    (cl-some
                                     (lambda (r)
                                       (blueprint--link-find
                                        tree search (nth 0 r) (nth 1 r) exclude))
                                     places))
                               (blueprint--link-file-headline
                                tree (car places) exclude)))))
                (when (or target (eq blueprint-export-outside-links 'text))
                  (push (list pos
                              (- (org-element-property :end link)
                                 (or (org-element-property :post-blank link) 0))
                              (blueprint--link-replacement link target ids))
                        edits)))))
          nil nil nil t)
        ;; New ids go on headings: markers, because the link edits
        ;; below move them.
        (let ((headings '()))
          (maphash (lambda (hl id)
                     (push (cons (copy-marker (org-element-property :begin hl)) id)
                           headings))
                   ids)
          (dolist (edit (sort edits (lambda (a b) (> (car a) (car b)))))
            (delete-region (nth 0 edit) (nth 1 edit))
            (goto-char (nth 0 edit))
            (insert (nth 2 edit)))
          (dolist (h headings)
            (goto-char (car h))
            (org-entry-put nil "CUSTOM_ID" (cdr h))))))))

(advice-add 'org-export-expand-include-keyword :around #'blueprint--link-around-expand)
(advice-add 'org-export--prepare-file-contents :around #'blueprint--link-around-prepare)
(add-hook 'org-export-before-parsing-functions #'blueprint--resolve-document-links)

;;; --- Lint ---

(defun blueprint--link-problems ()
  "Return warnings for the links of the document that lead nowhere.
Reads every file of the document (`blueprint--document-files') and
checks its links to Org files, exported text only.  A link is a problem
when its file does not exist, or when its file is part of the document
and has no section the \"::\" part of the link matches.  A link to an
existing file outside the document is not a problem: it works in Emacs,
and `blueprint-export-outside-links' takes care of the export."
  (let* ((root (blueprint--root))
         (docs (mapcar #'file-truename (blueprint--document-files)))
         (warnings '()))
    (dolist (file docs)
      (with-temp-buffer
        (blueprint--insert-org-file file)
        (let* ((tree (org-element-parse-buffer))
               (skip (blueprint--non-exported-subtrees tree)))
          (org-element-map tree 'link
            (lambda (link)
              (when (and (blueprint--link-org-file-p link)
                         (not (blueprint--in-regions-p
                               (org-element-property :begin link) skip)))
                (let* ((path (org-element-property :path link))
                       (search (org-element-property :search-option link))
                       (target (file-truename
                                (expand-file-name path (file-name-directory file)))))
                  (cond
                   ((not (file-exists-p target))
                    (push (format "%s: link to missing file \"%s\""
                                  (file-relative-name file root) path)
                          warnings))
                   ((and search (member target docs)
                         (not (with-temp-buffer
                                (blueprint--insert-org-file target)
                                (let ((tree (org-element-parse-buffer)))
                                  (blueprint--link-find
                                   tree search (point-min) (point-max)
                                   (blueprint--export-exclude-tags tree))))))
                    (push (format "%s: link to \"%s\", section \"%s\" not found"
                                  (file-relative-name file root) path search)
                          warnings))))))))))
    (nreverse warnings)))

(provide 'blueprint-links)
;;; blueprint-links.el ends here
