;;; blueprint-adr.el --- ADR management for Blueprint  -*- lexical-binding:t; -*-
;; SPDX-License-Identifier: MIT

;; Author: kLeZ <julius8774@gmail.com>
;; URL: https://github.com/kLeZ/blueprint.el

;;; Commentary:

;; Architecture Decision Record management for Blueprint.
;;
;; All ADRs live in a single consolidated file, adr.org in the project
;; data directory (`blueprint-directory-name', default `.blueprint/').
;; Each ADR is a level-1 heading with the form:
;;
;;   * ADR 0001: Title
;;   :PROPERTIES:
;;   :STATUS: proposed
;;   :DATE:   YYYY-MM-DD
;;   :END:
;;
;;   ** Contesto
;;   ** Decisione
;;   ** Conseguenze
;;
;; The STATUS property is stored in the standard Org PROPERTIES drawer so
;; it is both human-readable and accessible to `org-element', the column
;; view, and Org's property API -- without requiring a file-level keyword.
;;
;; Possible STATUS values: proposed, accepted, deprecated, superseded.
;;
;; Projects created before 2026-03 kept one file per ADR in the adr/
;; directory of the data directory (NNNN-slug.org with #+STATUS:).
;; They are read as they are (`blueprint--adr-entries'); moving them
;; into adr.org is an optional step of `blueprint-project-upgrade'.
;;
;; A project can also keep its ADRs one per file in a directory of its
;; choice (docs/adr/ADR-004): it declares the directory, relative to
;; the project root, in .blueprint/blueprint-version.org:
;;
;;   #+BLUEPRINT_ADR_DIRECTORY: docs/adr
;;
;; New ADRs then become files there (ADR-NNN-slug.org), and no
;; migration ever moves them.

;;; Code:

(require 'blueprint-core)
(require 'org-element)
(require 'subr-x)
(require 'ucs-normalize)

(defun blueprint--adr-file ()
  "Return the path to the consolidated ADR file (adr.org in the data directory)."
  (blueprint--data-path "adr.org"))

(defun blueprint--adr-legacy-dir ()
  "Return the directory of the ADRs written one per file.
Until 2026-03 (Blueprint 0.2.0) each ADR was a file
NNNN-slug.org in the adr/ directory of the data directory, with
#+TITLE: NNNN -- Title, #+DATE: and #+STATUS: keywords.  Those files
are still read (see `blueprint--adr-entries') and can be moved into
adr.org with `blueprint-project-upgrade'."
  (blueprint--data-path "adr"))

(defconst blueprint--adr-file-regexp
  "\\`\\(ADR-\\)?\\([0-9]\\{3,4\\}\\)-.*\\.org\\'"
  "Name of an ADR file in the directory the project declares.
Group 1 is the prefix, group 2 the number.")

(defun blueprint--adr-directory ()
  "Return the directory where the project keeps one file per ADR, or nil.
It is #+BLUEPRINT_ADR_DIRECTORY: of the version file, relative to the
project root.  It is a setting of the project, not of the user: the
other people working on it and the CI must see the same ADRs."
  (let ((dir (blueprint--org-keyword (blueprint--version-file)
                                     "BLUEPRINT_ADR_DIRECTORY")))
    (when dir
      (when (file-name-absolute-p dir)
        (user-error "BLUEPRINT_ADR_DIRECTORY must be relative to the project: %s"
                    dir))
      (file-name-as-directory (expand-file-name dir (blueprint--root))))))

(defun blueprint--adr-directory-files ()
  "Return the ADR files of `blueprint--adr-directory', sorted by number.
Number zero is skipped: it is the template by convention."
  (let ((dir (blueprint--adr-directory)))
    (and dir
         (file-directory-p dir)
         (sort (cl-remove-if
                (lambda (f) (zerop (blueprint--adr-file-number f)))
                (directory-files dir t blueprint--adr-file-regexp))
               (lambda (a b) (< (blueprint--adr-file-number a)
                                (blueprint--adr-file-number b)))))))

(defun blueprint--adr-file-number (file)
  "Return the number in the name of the ADR file FILE, as an integer."
  (let ((name (file-name-nondirectory file)))
    (if (string-match blueprint--adr-file-regexp name)
        (string-to-number (match-string 2 name))
      0)))

(defun blueprint--adr-directory-entry (file)
  "Return the ADR plist of FILE, an ADR of `blueprint--adr-directory'.
As `blueprint--adr-legacy-entry', but the number keeps the digits of
the file name and the title loses an \"ADR-NNN: \" prefix too."
  (let* ((name (file-name-nondirectory file))
         (num (and (string-match blueprint--adr-file-regexp name)
                   (match-string 2 name)))
         (title (or (blueprint--org-keyword file "TITLE")
                    (file-name-base file))))
    (list :number num
          :title (if (string-match
                      "\\`\\(?:ADR[- ]?\\)?[0-9]+[ \t]*[-\u2013\u2014:]+[ \t]*\\(.+\\)\\'"
                      title)
                     (match-string 1 title)
                   title)
          :status (downcase (or (blueprint--org-keyword file "STATUS")
                                "unknown"))
          :date (blueprint--org-keyword file "DATE")
          :file file
          :heading nil
          :legacy nil)))

(defun blueprint--adr-legacy-files ()
  "Return the ADR files of the one-file-per-ADR model, sorted.
None when the project declares that same directory as the place of its
ADRs: there they are the current format, and no migration moves them."
  (let ((dir (blueprint--adr-legacy-dir))
        (declared (blueprint--adr-directory)))
    (and (file-directory-p dir)
         (not (and declared (file-equal-p dir declared)))
         (sort (directory-files dir t "\\`[0-9]\\{4\\}-.*\\.org\\'")
               #'string<))))

(defun blueprint--adr-legacy-entry (file)
  "Return the ADR plist of the one-file ADR FILE.
The number comes from the file name, the title from #+TITLE: without
its \"NNNN -- \" prefix (any dash), status and date from #+STATUS: and
#+DATE:."
  (let* ((num (substring (file-name-nondirectory file) 0 4))
         (title (or (blueprint--org-keyword file "TITLE") ""))
         (title (if (string-match
                     "\\`[0-9]\\{4\\}[ \t]*[-\u2013\u2014:]+[ \t]*\\(.*\\)\\'" title)
                    (match-string 1 title)
                  title)))
    (list :number num
          :title title
          :status (downcase (or (blueprint--org-keyword file "STATUS")
                                "unknown"))
          :date (blueprint--org-keyword file "DATE")
          :file file
          :heading nil
          :legacy t)))

(defun blueprint--adr-entries ()
  "Return every ADR of the project, sorted by number.
A list of plists (:number :title :status :date :file :heading
:legacy): the level-1 headings `* ADR NNNN: Title' of adr.org (status
and date from the PROPERTIES drawer; headings the export leaves out,
like the template's :noexport: example ADR 0000, are skipped), the
ADR files of the older one-file-per-ADR model (:legacy t), which are
read as they are, without asking for a migration, and the files of
`blueprint--adr-directory'.  :heading is nil for an ADR in a file of
its own."
  (let ((file (blueprint--adr-file))
        (entries '()))
    (when (file-exists-p file)
      (with-temp-buffer
        (blueprint--insert-org-file file)
        (let* ((tree (org-element-parse-buffer 'headline))
               (exclude (blueprint--export-exclude-tags tree)))
          (org-element-map tree 'headline
            (lambda (hl)
              (let ((raw (or (org-element-property :raw-value hl) "")))
                (when (and (= (org-element-property :level hl) 1)
                           (not (blueprint--excluded-headline-p hl exclude))
                           (string-match
                            "\\`ADR \\([0-9]\\{4\\}\\):[ \t]*\\(.*\\)\\'" raw))
                  (push (list :number (match-string 1 raw)
                              :title (match-string 2 raw)
                              :status (downcase
                                       (or (org-element-property :STATUS hl)
                                           "unknown"))
                              :date (org-element-property :DATE hl)
                              :file file
                              :heading raw
                              :legacy nil)
                        entries))))))))
    (dolist (f (blueprint--adr-legacy-files))
      (push (blueprint--adr-legacy-entry f) entries))
    (dolist (f (blueprint--adr-directory-files))
      (push (blueprint--adr-directory-entry f) entries))
    ;; By value: "010" and "0002" may live in the same project.
    (sort (nreverse entries)
          (lambda (a b)
            (< (string-to-number (plist-get a :number))
               (string-to-number (plist-get b :number)))))))

(defun blueprint--adr-next-number (&optional width)
  "Return the next ADR number, zero-padded to WIDTH digits (default 4).
One past the highest number among the `* ADR NNNN:' headings of
adr.org (the template's example ADR 0000 included, so numbering
starts at 0001), the ADR files of the one-file-per-ADR model and those
of `blueprint--adr-directory'.  Returns \"0001\" when there is no ADR."
  (let ((file (blueprint--adr-file))
        (max-num 0))
    (when (file-exists-p file)
      (with-temp-buffer
        (insert-file-contents file)
        (goto-char (point-min))
        (while (re-search-forward "^\\* ADR \\([0-9]\\{4\\}\\):" nil t)
          (let ((n (string-to-number (match-string 1))))
            (when (> n max-num) (setq max-num n))))))
    (dolist (f (blueprint--adr-legacy-files))
      (setq max-num (max max-num (string-to-number
                                  (substring (file-name-nondirectory f) 0 4)))))
    (dolist (f (blueprint--adr-directory-files))
      (setq max-num (max max-num (blueprint--adr-file-number f))))
    (format (format "%%0%dd" (or width 4)) (1+ max-num))))

(defun blueprint--adr-ensure-file ()
  "Create adr.org in the data directory from template if absent.
Return its path."
  (let ((file (blueprint--adr-file)))
    (make-directory (file-name-directory file) t)
    (unless (file-exists-p file)
      (let* ((content (blueprint--template "adr.org"))
             (project (file-name-nondirectory
                       (directory-file-name (blueprint--root))))
             (date (format-time-string "%Y-%m-%d")))
        (setq content (replace-regexp-in-string "{{PROJECT}}" project content t t))
        (setq content (replace-regexp-in-string "{{DATE}}" date content t t))
        (with-temp-file file (insert content))))
    file))

(defun blueprint--adr-slug (title)
  "Return TITLE as the slug of a file name: lower case, hyphens, no accents."
  (let* ((plain (replace-regexp-in-string
                 "[\u0300-\u036f]" "" (ucs-normalize-NFD-string (downcase title))))
         (slug (string-trim (replace-regexp-in-string "[^a-z0-9]+" "-" plain)
                            "-+" "-+")))
    (if (string-empty-p slug) "untitled" slug)))

(defun blueprint--adr-create-file (title)
  "Create the file of a new ADR with TITLE in `blueprint--adr-directory'.
The name follows the files already there: with or without the \"ADR-\"
prefix, same number of digits; ADR-NNN-slug.org in an empty directory.
Return (ID . FILE), where ID is the name up to the number."
  (let* ((dir (blueprint--adr-directory))
         (last (car (last (blueprint--adr-directory-files))))
         (name (and last (file-name-nondirectory last)))
         (found (and name (string-match blueprint--adr-file-regexp name)))
         (prefix (if found (or (match-string 1 name) "") "ADR-"))
         (width (if found (length (match-string 2 name)) 3))
         (id (concat prefix (blueprint--adr-next-number width)))
         (file (expand-file-name
                (format "%s-%s.org" id (blueprint--adr-slug title)) dir)))
    (make-directory dir t)
    (with-temp-file file
      (insert (string-trim-right
               (blueprint--snippet
                "adr-file" `(("ID" . ,id) ("TITLE" . ,title)
                             ("DATE" . ,(format-time-string "%Y-%m-%d")))))
              "\n"))
    (cons id file)))

(defun blueprint--adr-append (title)
  "Append a new ADR with TITLE to adr.org, created from template if absent.
Return (ID . FILE)."
  (let* ((file (blueprint--adr-ensure-file))
         (num (blueprint--adr-next-number))
         (date (format-time-string "%Y-%m-%d"))
         (entry (blueprint--snippet "adr-entry"
                                    `(("NUMBER" . ,num) ("TITLE" . ,title)
                                      ("DATE" . ,date)))))
    (with-current-buffer (find-file-noselect file)
      (goto-char (point-max))
      (unless (bolp) (insert "\n"))
      (blueprint--insert-aligned entry)
      (save-buffer))
    (cons (concat "ADR " num) file)))

;;;###autoload
(defun blueprint-adr-new (title)
  "Add a new Architecture Decision Record with TITLE, with status proposed.
It is a new file in the directory the project declares with
#+BLUEPRINT_ADR_DIRECTORY: in its version file; without one, a level-1
heading appended to adr.org, created from template if absent."
  (interactive "sADR title: ")
  (let ((new (if (blueprint--adr-directory)
                 (blueprint--adr-create-file title)
               (blueprint--adr-append title))))
    (find-file (cdr new))
    (message "Added %s: %s" (car new) title)))

;;;###autoload
(defun blueprint-adr-list ()
  "Display a list of all ADRs of the project.
The ADRs of adr.org and those with a file of their own (see
`blueprint--adr-entries').  RET on an entry opens its file, at
the heading for an ADR of adr.org."
  (interactive)
  (let ((entries
         (mapcar (lambda (e)
                   (list (cons (plist-get e :file) (plist-get e :heading))
                         (vector (format "ADR %s: %s" (plist-get e :number)
                                         (plist-get e :title))
                                 (plist-get e :status)
                                 (file-name-nondirectory (plist-get e :file)))))
                 (blueprint--adr-entries))))
    (if (null entries)
        (message "No ADRs found.")
      (with-current-buffer (get-buffer-create "*Blueprint ADRs*")
        (setq tabulated-list-format [("ADR" 50 t) ("Status" 12 t) ("File" 30 t)]
              tabulated-list-entries entries)
        (tabulated-list-mode)
        (tabulated-list-init-header)
        (tabulated-list-print)
        ;; A keymap of its own: `local-set-key' alone would bind RET
        ;; in the shared `tabulated-list-mode-map'.
        (use-local-map (make-composed-keymap nil tabulated-list-mode-map))
        (local-set-key (kbd "RET")
                       (lambda ()
                         (interactive)
                         (let ((data (tabulated-list-get-id)))
                           (when data
                             (find-file (car data))
                             (goto-char (point-min))
                             (when (and (cdr data)
                                        (search-forward (cdr data) nil t))
                               (beginning-of-line))))))
        (switch-to-buffer (current-buffer))))))

(provide 'blueprint-adr)
;;; blueprint-adr.el ends here
