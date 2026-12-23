;;; blueprint-export.el --- Org-native export for Blueprint  -*- lexical-binding:t; -*-
;; SPDX-License-Identifier: MIT

;; Author: kLeZ <julius8774@gmail.com>
;; URL: https://github.com/kLeZ/blueprint.el

;;; Commentary:

;; PDF, ODT, HTML, and DOCX export using the Org exporter.  DOCX export
;; requires ox-pandoc.  `blueprint-export-dispatch' hands off to Org's
;; own export menu (`org-export-dispatch') for any backend and any
;; per-file template/style choice Org already supports (e.g. an
;; #+ODT_STYLES_FILE: corporate template), instead of picking a backend
;; for the user.

;;; Code:

(require 'blueprint-core)
(require 'blueprint-c4)
(require 'blueprint-links)
(require 'cl-lib)
(require 'ox)
(require 'ox-odt)
(require 'ox-html)
(require 'ob-plantuml)

(declare-function org-pandoc-export-to-docx "ox-pandoc" (&optional async subtreep visible-only body-only ext-plist))

(defmacro blueprint--with-plantuml-export (&rest body)
  "Execute BODY with Babel/PlantUML configured for headless export.
A fresh or headless (`emacs -Q --batch') session has Babel evaluation
confirmation on and PlantUML in `jar' mode.  Without disabling the
former and switching the latter to the `plantuml' executable, every
`#+begin_src plantuml :file ...' block silently exports as a
source-code listing instead of the rendered diagram -- no error, no
warning (`org-odt-export-to-odt' and friends report success either
way).  An interactive session usually works by accident because the
user's own init.el already sets these.

The same goes for `org-odt-display-outline-level': at its stock 2,
captions are numbered per chapter (\"2.1.1\"), and an ODT template
whose headings carry no outline numbering -- such as a corporate
letterhead -- drops the chapter part, so every chapter restarts at
\"Figura 1\".  Here it becomes 0: one counter for the whole document.

`blueprint-export-double-hyphen' decides whether \"--\" becomes an
en dash; by default it stays two hyphens between two alphanumeric
characters, as in a repository name such as \"acme--portale\".  With
`blueprint-export-odt-images-as-char', captioned images in ODT are
anchored as characters, so a tall one moves to the next page instead
of covering the previous figure.

Bindings here apply only for the duration of BODY, and only for a
variable still at its stock default, so a user's own customization
-- interactive or in a batch wrapper -- is never overridden."
  (declare (indent 0) (debug t))
  `(let ((org-confirm-babel-evaluate
          (if (eq org-confirm-babel-evaluate t) nil org-confirm-babel-evaluate))
         (org-plantuml-exec-mode
          (if (eq org-plantuml-exec-mode 'jar) 'plantuml org-plantuml-exec-mode))
         (org-odt-display-outline-level
          (if (eql org-odt-display-outline-level 2) 0 org-odt-display-outline-level))
         (org-odt-special-string-regexps
          (blueprint--double-hyphen-regexps org-odt-special-string-regexps "&#x2013;"))
         (org-html-special-string-regexps
          (blueprint--double-hyphen-regexps org-html-special-string-regexps "&ndash;"))
         (org-export-filter-plain-text-functions
          (cons #'blueprint--latex-double-hyphen
                org-export-filter-plain-text-functions))
         (org-export-filter-final-output-functions
          (cons #'blueprint--odt-captioned-images-as-char
                org-export-filter-final-output-functions)))
     (org-babel-do-load-languages 'org-babel-load-languages '((plantuml . t)))
     ,@body))

;;; --- Double hyphens ---

(defcustom blueprint-export-double-hyphen 'except-words
  "How the ODT, HTML and LaTeX exports run by Blueprint treat \"--\".
Org turns every \"--\" into an en dash.  That suits a dash between
words (\"Parte II -- Portale\"), but an identifier written in plain
text, such as a repository name (\"acme--portale\"), loses a hyphen in
the exported document; verbatim markup does not always help (\"[FONTE:
codice =repo--name=]\" is not recognized as verbatim, because of the
closing bracket).

`except-words' (the default): an en dash, except where \"--\" sits
between two letters or digits, which stays as two hyphens.
`always': an en dash everywhere, as Org does.
`never': \"--\" always stays as two hyphens.

\"---\" becomes an em dash in every case."
  :type '(choice (const :tag "En dash, except between letters or digits" except-words)
                 (const :tag "En dash everywhere (Org default)" always)
                 (const :tag "Never: keep two hyphens" never))
  :group 'blueprint)

(defconst blueprint--org-ndash-regexp "--\\([^-]\\)"
  "The en dash rule of Org's ODT and HTML special string tables.")

(defun blueprint--double-hyphen-regexps (regexps ndash)
  "Return REGEXPS adapted to `blueprint-export-double-hyphen'.
REGEXPS is a backend's list of (REGEXP . REPLACEMENT) special string
rules, such as `org-odt-special-string-regexps'; NDASH is the string
that backend uses for an en dash."
  (let ((others (cl-remove-if
                 (lambda (pair) (equal (car pair) blueprint--org-ndash-regexp))
                 regexps)))
    (pcase blueprint-export-double-hyphen
      ('always regexps)
      ('never others)
      (_ (append others
                 (list (cons "\\(^\\|[^[:alnum:]-]\\)--\\([^-]\\)"
                             (concat "\\1" ndash "\\2"))
                       (cons "\\([[:alnum:]]\\)--\\([^-[:alnum:]]\\)"
                             (concat "\\1" ndash "\\2"))))))))

(defun blueprint--latex-double-hyphen (text backend _info)
  "Apply `blueprint-export-double-hyphen' to LaTeX TEXT.
LaTeX itself turns \"--\" into an en dash; \"-{}-\" keeps two
hyphens.  Plain-text export filter, active only for BACKEND derived
from latex and only for the `except-words' and `never' settings."
  (let ((re (pcase blueprint-export-double-hyphen
              ('except-words "\\([[:alnum:]]\\)--\\([[:alnum:]]\\)")
              ('never "\\(^\\|[^-]\\)--\\([^-]\\|$\\)"))))
    (if (and re (org-export-derived-backend-p backend 'latex))
        (let ((prev nil))
          ;; Repeat: in \"a--b--c\" the middle character belongs to both
          ;; matches, and one pass would leave the second \"--\".
          (while (not (equal prev text))
            (setq prev text
                  text (replace-regexp-in-string re "\\1-{}-\\2" text)))
          text)
      text)))

;;; --- Captioned images in ODT ---

(defcustom blueprint-export-odt-images-as-char t
  "When non-nil, captioned images in ODT flow with the text.
Org anchors the frame of a captioned image (image plus caption) to its
paragraph.  When the frame is taller than the space left on the page,
LibreOffice does not move it to the next page: it keeps it inside the
page and shifts it up, over the content before it (typically the
previous figure).  With this option the frame is anchored as a
character instead, so it moves to the next page like a line of text,
and its paragraph gets the \"OrgCenter\" style so the figure stays
centered."
  :type 'boolean
  :group 'blueprint)

(defun blueprint--odt-captioned-images-as-char (output backend _info)
  "Anchor captioned image frames as characters in ODT OUTPUT.
Final-output export filter, active only for BACKEND derived from odt
and while `blueprint-export-odt-images-as-char' is non-nil: the outer
frame of every captioned image (style \"OrgImageCaptionFrame\") gets
anchor type \"as-char\", and the paragraph that starts with it gets
the centered \"OrgCenter\" style."
  (if (and blueprint-export-odt-images-as-char
           (org-export-derived-backend-p backend 'odt))
      (let ((case-fold-search nil))
        (setq output
              (replace-regexp-in-string
               "<draw:frame draw:style-name=\"OrgImageCaptionFrame\"[^>]*>"
               (lambda (frame)
                 (replace-regexp-in-string
                  "text:anchor-type=\"paragraph\"" "text:anchor-type=\"as-char\""
                  frame t t))
               output t t))
        (replace-regexp-in-string
         "<text:p text:style-name=\"[^\"]+\">\\(\\s-*<draw:frame draw:style-name=\"OrgImageCaptionFrame\"\\)"
         "<text:p text:style-name=\"OrgCenter\">\\1"
         output t))
    output))

;;; --- SVG size for the ODT exporter ---

(defun blueprint--svg-dimension-to-pixels (value)
  "Convert the SVG length VALUE (a string) to CSS pixels, or nil.
Handles unitless and px lengths, and pt (1pt = 96/72 px).  Any other
unit, a percentage, or a malformed VALUE returns nil."
  (when (and value
             (string-match "\\`[ \t]*\\([0-9]+\\(?:\\.[0-9]+\\)?\\)[ \t]*\\(px\\|pt\\)?[ \t]*\\'"
                           value))
    (let ((number (string-to-number (match-string 1 value))))
      (if (equal (match-string 2 value) "pt")
          (/ (* number 96.0) 72.0)
        (float number)))))

(defun blueprint--svg-size-in-pixels (file)
  "Return the intrinsic size of SVG FILE as (WIDTH . HEIGHT) in pixels.
Reads the width and height attributes of the root <svg> element, and
falls back to its viewBox.  Returns nil when FILE is unreadable or
declares no usable size."
  (when (file-readable-p file)
    (with-temp-buffer
      (insert-file-contents file nil 0 8192)
      (goto-char (point-min))
      (when (re-search-forward "<svg\\b\\([^>]*\\)>" nil t)
        (let* ((tag (match-string 1))
               (attr (lambda (name)
                       (when (string-match
                              (format "[ \t\n]%s=[\"']\\([^\"']*\\)[\"']" name)
                              tag)
                         (match-string 1 tag))))
               (width (blueprint--svg-dimension-to-pixels (funcall attr "width")))
               (height (blueprint--svg-dimension-to-pixels (funcall attr "height")))
               (viewbox (funcall attr "viewBox")))
          (cond
           ((and width height (> width 0) (> height 0))
            (cons width height))
           ((and viewbox
                 (let ((parts (split-string viewbox "[ \t,]+" t)))
                   (and (= (length parts) 4)
                        (let ((w (string-to-number (nth 2 parts)))
                              (h (string-to-number (nth 3 parts))))
                          (and (> w 0) (> h 0) (cons (float w) (float h))))))))))))))

(defun blueprint--odt-image-size-svg (orig-fun file info &optional
                                               user-width user-height
                                               scale dpi embed-as)
  "Give `org-odt--image-size' (ORIG-FUN) the real size of an SVG FILE.
Org measures images with ImageMagick's identify, then with Emacs'
own image support, and otherwise falls back to the fixed 5x5 cm of
`org-odt-default-image-sizes-alist'.  Both probes commonly fail on
SVG: many distributions ship an ImageMagick security policy that
refuses SVG, and Emacs cannot measure images in batch mode.  Every
PlantUML diagram then lands in the ODT as a distorted 5x5 cm square.
Reading the size from the SVG header avoids both probes: it is passed
on as an explicit width and height in cm, so Org still applies
`org-odt-max-image-size' and keeps the aspect ratio.  An explicit
#+ATTR_ODT: :scale, or both :width and :height, is left untouched, as
is any non-SVG FILE.  INFO, USER-WIDTH, USER-HEIGHT, SCALE, DPI and
EMBED-AS are those of `org-odt--image-size'."
  (let ((pixels (and (not scale)
                     (not (and user-width user-height))
                     (string-match-p "\\.svg\\'" (downcase (format "%s" file)))
                     (blueprint--svg-size-in-pixels (format "%s" file)))))
    (if (not pixels)
        (funcall orig-fun file info user-width user-height scale dpi embed-as)
      (let* ((ppi (or dpi (plist-get info :odt-pixels-per-inch) 96.0))
             (width (* 2.54 (/ (car pixels) ppi)))
             (height (* 2.54 (/ (cdr pixels) ppi))))
        (cond
         (user-width (setq height (* user-width (/ height width))
                           width user-width))
         (user-height (setq width (* user-height (/ width height))
                            height user-height)))
        (funcall orig-fun file info width height nil dpi embed-as)))))

(advice-add 'org-odt--image-size :around #'blueprint--odt-image-size-svg)

(defcustom blueprint-export-backend 'pdf
  "Default export backend for Blueprint.
Supported values: pdf, odt, html, docx.  Override per-user (e.g. to
`odt' for a corporate ODT template via #+ODT_STYLES_FILE:) with
`:custom' in your own `use-package' block rather than changing this
default, which is shared by every Blueprint project/user."
  :type '(choice (const :tag "PDF (LaTeX)" pdf)
                 (const :tag "ODT (native Org)" odt)
                 (const :tag "HTML" html)
                 (const :tag "DOCX (Pandoc)" docx))
  :group 'blueprint)

(defun blueprint--strip-duplicate-titles (_backend)
  "Keep only the first #+TITLE keyword in the current export buffer.
Org expands #+INCLUDE verbatim, so every satellite file's own
#+TITLE (kept for standalone editing) survives into master.org's
export buffer.  Because #+TITLE has `parse' behaviour in
`org-export-options-alist', Org concatenates all of them into one
composite document title instead of keeping only the master's.

Uses `org-element' rather than a blind regex search so a #+TITLE:
line shown as sample text inside an example or source block (a
common pattern in tutorial-style Org files) is left untouched --
only real keyword nodes are removed.  Deletes from the last match
backward so earlier positions stay valid."
  (let (titles)
    (org-element-map (org-element-parse-buffer) 'keyword
      (lambda (kw)
        (when (equal (org-element-property :key kw) "TITLE")
          (push kw titles))))
    ;; TITLES is in reverse document order (last match first); keep
    ;; the true first occurrence (the last element) and delete the
    ;; rest, which are already ordered from last position to first.
    (dolist (kw (butlast titles))
      (delete-region (org-element-property :begin kw)
                      (org-element-property :end kw)))))

(add-hook 'org-export-before-parsing-functions #'blueprint--strip-duplicate-titles)

(defconst blueprint--question-keyword-regexp "QUESTION[ \t]+"
  "Keyword that `blueprint-add-question' puts at the start of a list item.")

(defun blueprint--strip-question-keywords (_backend)
  "Drop the QUESTION keyword from list items in the export buffer.
The keyword is a tracking marker (lint, health score, question
listing), not text for the reader: left in place it is printed
literally in front of every open question of the delivered document.
Only plain list items whose text starts with the keyword are touched,
so the word inside a sentence, an example or a source block survives.
Deletes from the last match backward so earlier positions stay valid."
  (let (ranges)
    (org-element-map (org-element-parse-buffer) 'item
      (lambda (item)
        (let ((begin (org-element-property :contents-begin item)))
          (when begin
            (save-excursion
              (goto-char begin)
              (when (looking-at blueprint--question-keyword-regexp)
                (push (cons begin (match-end 0)) ranges)))))))
    ;; RANGES is in reverse document order already.
    (dolist (range ranges)
      (delete-region (car range) (cdr range)))))

(add-hook 'org-export-before-parsing-functions #'blueprint--strip-question-keywords)

;;; --- Answered questions ---

(defcustom blueprint-export-answered-questions 'hide
  "Choose how the export handles list items closed with ANSWERED.
A row closed by `blueprint-answer-question' starts with \"ANSWERED\",
as in \"- ANSWERED [2026-11-18] text [SOURCE: x]\".  Source files are
never changed.

`hide' (the default): omit these items from the exported document, so
the reader sees only open questions; the history stays in the source
files and in `blueprint-list-questions'.
`plain': keep them where they are, without the ANSWERED keyword.
`section': list them at the end of their enclosing section, under a
subheading in the document language, without the ANSWERED keyword.
`as-is': leave them as Org exports them, keyword included."
  :type '(choice (const :tag "Omit answered items from the export" hide)
                 (const :tag "Keep them in place, without ANSWERED" plain)
                 (const :tag "Separate list at the end of the section" section)
                 (const :tag "Leave them as they are" as-is))
  :group 'blueprint)

(defconst blueprint--answered-keyword-regexp "ANSWERED\\(?:[ \t]+\\|$\\)"
  "Regexp of the ANSWERED marker at the start of a list item's text.")

(defun blueprint--answered-item-p (item)
  "Return non-nil when ITEM is a list item starting with ANSWERED.
The match is case-sensitive, as for QUESTION."
  (let ((begin (org-element-property :contents-begin item)))
    (and begin
         (save-excursion
           (goto-char begin)
           (let ((case-fold-search nil))
             (looking-at-p blueprint--answered-keyword-regexp))))))

(defun blueprint--answered-items (tree)
  "Return the outermost ANSWERED items of TREE, in document order.
An item nested inside another ANSWERED item is left out: removing
the outer item removes it as well, and two nested ranges would
overlap."
  (cl-remove-if
   (lambda (it)
     (cl-some (lambda (anc)
                (and (eq (org-element-type anc) 'item)
                     (blueprint--answered-item-p anc)))
              (org-element-lineage it)))
   (org-element-map tree 'item
     (lambda (it) (and (blueprint--answered-item-p it) it)))))

(defun blueprint--answered-text (item)
  "Return the text of ITEM without ANSWERED, trimmed to one paragraph.
A nested list inside ITEM is not part of the returned text."
  (let* ((begin (org-element-property :contents-begin item))
         (sublist (cl-find-if (lambda (el) (eq (org-element-type el) 'plain-list))
                              (org-element-contents item)))
         (end (if sublist
                  (org-element-property :begin sublist)
                (org-element-property :contents-end item))))
    (save-excursion
      (goto-char begin)
      (let ((case-fold-search nil))
        (when (looking-at blueprint--answered-keyword-regexp)
          (setq begin (match-end 0)))))
    (string-trim (buffer-substring-no-properties begin end))))

(defun blueprint--answered-section-place (tree hl)
  "Return (LEVEL . POS) for the separate answered list belonging to HL.
HL is an enclosing headline of TREE, or nil.  LEVEL is one deeper
than HL's (1 when HL is nil); POS is the start of the next headline
of any level (so it lands before HL's subsections, not inside them),
or point-max when no headline follows."
  (let* ((level (if hl (1+ (org-element-property :level hl)) 1))
         (from (if hl (org-element-property :begin hl) (point-min)))
         next)
    (org-element-map tree 'headline
      (lambda (h2)
        (when (and (not next) (> (org-element-property :begin h2) from))
          (setq next (org-element-property :begin h2)))))
    (cons level (or next (point-max)))))

(defun blueprint--move-answered-items (tree items)
  "Move the texts of ANSWERED ITEMS to a separate list per section.
TREE and ITEMS come from the buffer before any edit.  Each group is
inserted at the end of its enclosing section with a heading in the
document language (`answered-questions-heading' in strings.org)."
  (let (groups ranges)
    (dolist (it items)
      (let* ((place (blueprint--answered-section-place
                     tree (org-element-lineage it '(headline))))
             (marker (copy-marker (cdr place)))
             (key (cons (cdr place) (car place)))
             (entry (cl-find key groups :key #'car :test #'equal)))
        (unless entry
          (setq entry (list key (car place) marker))
          (push entry groups))
        (setcdr (cddr entry)
                (cons (blueprint--answered-text it) (cdddr entry))))
      (push (cons (org-element-property :begin it)
                  (org-element-property :end it))
            ranges))
    (dolist (r (sort ranges (lambda (a b) (> (car a) (car b)))))
      (delete-region (car r) (cdr r)))
    (dolist (g (sort groups (lambda (a b) (> (marker-position (caddr a))
                                            (marker-position (caddr b))))))
      (let* ((marker (caddr g))
             (level (cadr g))
             (texts (reverse (cdddr g)))
             (items-str (mapconcat (lambda (s) (concat "- " s)) texts "\n")))
        (goto-char (marker-position marker))
        (let* ((prev (if (bobp) "\n"
                       (buffer-substring-no-properties
                        (max (point-min) (- (point) 2)) (point))))
               (prefix (cond ((or (string-suffix-p "\n\n" prev) (bobp)) "")
                             ((string-suffix-p "\n" prev) "\n")
                             (t "\n\n"))))
          (insert prefix
                  (format "%s %s\n\n%s\n\n"
                          (make-string level ?*)
                          (blueprint--l10n 'answered-questions-heading)
                          items-str)))))))

(defun blueprint--export-answered-questions (_backend)
  "Handle ANSWERED list items in the export buffer.
What they become is set by `blueprint-export-answered-questions'.
Runs on `org-export-before-parsing-functions', after #+INCLUDE:
files have been expanded, so answers in included files are covered
too.  Items are found with `org-element', so ANSWERED in prose, in
example or source blocks and case variants are not touched.  Only
the export copy is edited; source files never change."
  (unless (eq blueprint-export-answered-questions 'as-is)
    (let* ((tree (org-element-parse-buffer))
           (items (blueprint--answered-items tree)))
      (when items
        (pcase blueprint-export-answered-questions
          ('plain
           (let (ranges)
             (dolist (it items)
               (let ((b (org-element-property :contents-begin it)))
                 (save-excursion
                   (goto-char b)
                   (let ((case-fold-search nil))
                     (looking-at "ANSWERED[ \t]*"))
                   (push (cons b (match-end 0)) ranges))))
             (dolist (r (sort ranges (lambda (a b) (> (car a) (car b)))))
               (delete-region (car r) (cdr r)))))
          ('hide
           (dolist (r (sort (mapcar (lambda (it) (cons (org-element-property :begin it)
                                                      (org-element-property :end it)))
                                    items)
                            (lambda (a b) (> (car a) (car b)))))
             (delete-region (car r) (cdr r))))
          ('section
           (blueprint--move-answered-items tree items)))))))

(add-hook 'org-export-before-parsing-functions #'blueprint--export-answered-questions)

(defconst blueprint--result-affiliated-regexp
  "^[ \t]*#\\+\\(?:CAPTION\\|NAME\\|ATTR_[[:alnum:]_-]+\\)\\(?:\\[.*\\]\\)?:"
  "Affiliated keyword lines of a src block that belong to its results.
Captions, the name (so that a link to the block reaches the figure)
and backend attributes (#+ATTR_ODT: :width ...).  #+HEADER: lines are
Babel arguments and are never copied.")

(defconst blueprint--result-sentinel-regexp
  "^# blueprint-result-keywords \\([0-9]+\\)\n"
  "Comment line marking where a src block's results end, during export.")

(defvar blueprint--result-keywords-pending nil
  "Alist (N . LINES) of keyword lines waiting for results, during export.")

(defun blueprint--result-keyword-lines (src)
  "Return the CAPTION/NAME/ATTR_* lines of src block element SRC."
  (seq-filter
   (lambda (l) (string-match-p blueprint--result-affiliated-regexp l))
   (split-string (buffer-substring-no-properties
                  (org-element-property :begin src)
                  (org-element-property :post-affiliated src))
                 "\n" t)))

(defun blueprint--line-after (pos)
  "Return the start of the line after the last non-blank text before POS."
  (save-excursion
    (goto-char pos)
    (skip-chars-backward " \t\n")
    (forward-line 1)
    (point)))

(defun blueprint--mark-result-keywords ()
  "Put a sentinel after the results of each block exported as results.
Only blocks with CAPTION/NAME/ATTR_* lines count.  The sentinel goes
after the existing #+RESULTS: element, or right after the block when
it has none yet: Babel inserts new results there, before the sentinel.
Never between block and results, where Babel would no longer find
anonymous results.  Records the lines in
`blueprint--result-keywords-pending'."
  (let ((n 0) marks)
    (org-element-map (org-element-parse-buffer) 'src-block
      (lambda (src)
        (let ((lines (blueprint--result-keyword-lines src)))
          (when lines
            (save-excursion
              (goto-char (org-element-property :post-affiliated src))
              (let* ((info (org-babel-get-src-block-info 'no-eval))
                     (exports (format "%s" (cdr (assq :exports (nth 2 info))))))
                (when (string-match-p "\\`results\\b" exports)
                  (let* ((result (org-babel-where-is-src-block-result))
                         (end (if result
                                  (save-excursion
                                    (goto-char result)
                                    (org-element-property :end (org-element-at-point)))
                                (org-element-property :end src))))
                    (setq n (1+ n))
                    (push (cons n lines) blueprint--result-keywords-pending)
                    (push (cons (blueprint--line-after end) n) marks)))))))))
    ;; Insert back to front so earlier positions stay valid.
    (dolist (m (sort marks (lambda (a b) (> (car a) (car b)))))
      (goto-char (car m))
      (insert (format "# blueprint-result-keywords %d\n" (cdr m))))))

(defun blueprint--apply-result-keywords ()
  "Move each sentinel's keyword lines onto the results right before it.
Runs after Babel, which by then has replaced each block with its
results (or left nothing, when it did not evaluate a block without
results).  Lines are added only to an element carrying #+RESULTS:
and not already captioned; a #+NAME: line is dropped when the results
already have a name.  Every sentinel is removed."
  (goto-char (point-max))
  (while (re-search-backward blueprint--result-sentinel-regexp nil t)
    (let* ((sentinel (point))
           (lines (cdr (assq (string-to-number (match-string 1))
                             blueprint--result-keywords-pending))))
      (delete-region sentinel (match-end 0))
      (save-excursion
        (skip-chars-backward " \t\n")
        (let ((el (and (> (point) (point-min)) (org-element-at-point))))
          (when (and el lines
                     (org-element-property :results el)
                     (not (org-element-property :caption el)))
            (when (org-element-property :name el)
              (setq lines (seq-remove
                           (lambda (l) (string-match-p "^[ \t]*#\\+NAME:" l))
                           lines)))
            (goto-char (org-element-property :begin el))
            (insert (mapconcat #'identity lines "\n") "\n")))))
    (goto-char (point-max))))

(defun blueprint--move-result-captions (orig &rest args)
  "Carry captions of src blocks exported as results onto the results.
Babel replaces a block exported with \":exports results\" (the
ob-plantuml default) by its #+RESULTS: paragraph and deletes the
block's affiliated keywords with it, so a #+CAPTION: written above
a diagram block never reached the exported document, and a link to
the block's #+NAME: had no target.  Around ORIG (called with ARGS),
`blueprint--mark-result-keywords' notes where each block's results
end, and `blueprint--apply-result-keywords' then puts #+CAPTION:,
#+NAME: and #+ATTR_*: on those results.  Doing it after Babel covers
blocks evaluated for the first time during export, and lets #+NAME:
move without breaking Babel's lookup of named results.

Runs as :around advice on `org-babel-exp-process-buffer', the only
point where #+INCLUDE: files are already expanded (so component files
included by master.org are covered) and Babel has not run yet: the
before-processing hook comes before include expansion, the
before-parsing hook after Babel.  It only ever edits the export copy
of the buffer."
  (let ((blueprint--result-keywords-pending nil))
    (save-excursion (blueprint--mark-result-keywords))
    (unwind-protect
        (apply orig args)
      (save-excursion (blueprint--apply-result-keywords)))))

(advice-remove 'org-babel-exp-process-buffer #'blueprint--move-result-captions)
(advice-add 'org-babel-exp-process-buffer :around #'blueprint--move-result-captions)

(defun blueprint--master-or-error ()
  "Return the master.org path, or signal an error if it does not exist.
Run `blueprint-init' or `blueprint-sync' to create master.org first."
  (let ((file (expand-file-name "master.org" (blueprint--root))))
    (unless (file-exists-p file)
      (user-error "No master.org found; run blueprint-init or blueprint-sync first"))
    file))

;;;###autoload
(defun blueprint-export-pdf ()
  "Export master.org to PDF via the Org LaTeX exporter."
  (interactive)
  (let ((file (blueprint--master-or-error)))
    (with-current-buffer (find-file-noselect file)
      (blueprint--with-plantuml-export
        (org-latex-export-to-pdf))
      (message "Exported to PDF"))))

;;;###autoload
(defun blueprint-export-odt ()
  "Export master.org to ODT via the Org native ODT exporter.
Honours whatever #+ODT_STYLES_FILE: master.org declares (e.g. a
corporate template with letterhead), since this simply calls Org's
own `org-odt-export-to-odt' -- unlike PDF via LaTeX, no separate
template mechanism is involved."
  (interactive)
  (let ((file (blueprint--master-or-error)))
    (with-current-buffer (find-file-noselect file)
      (blueprint--with-plantuml-export
        (org-odt-export-to-odt))
      (message "Exported to ODT"))))

;;;###autoload
(defun blueprint-export-html ()
  "Export master.org to HTML via the Org HTML exporter."
  (interactive)
  (let ((file (blueprint--master-or-error)))
    (with-current-buffer (find-file-noselect file)
      (blueprint--with-plantuml-export
        (org-html-export-to-html))
      (message "Exported to HTML"))))

;;;###autoload
(defun blueprint-export-docx ()
  "Export master.org to DOCX via ox-pandoc.
Requires the ox-pandoc package to be installed."
  (interactive)
  (unless (require 'ox-pandoc nil t)
    (user-error "Package ox-pandoc is required for DOCX export; install it first"))
  (let ((file (blueprint--master-or-error)))
    (with-current-buffer (find-file-noselect file)
      (blueprint--with-plantuml-export
        (org-pandoc-export-to-docx))
      (message "Exported to DOCX"))))

;;;###autoload
(defun blueprint-export ()
  "Export using the default backend (`blueprint-export-backend')."
  (interactive)
  (pcase blueprint-export-backend
    ('pdf (blueprint-export-pdf))
    ('odt (blueprint-export-odt))
    ('html (blueprint-export-html))
    ('docx (blueprint-export-docx))
    (_ (user-error "Unknown export backend: %s" blueprint-export-backend))))

(defconst blueprint--odt-style-reference-regexp
  "\\b[a-zA-Z]+:style-name=\"\\([^\"]+\\)\""
  "Matches any ODT XML attribute that *uses* a style, e.g.
text:style-name=\"OrgCode\" or draw:style-name=\"OrgDisplayImage\".
Group 1 is the style name.")

(defconst blueprint--odt-style-definition-regexp
  "\\bstyle:name=\"\\([^\"]+\\)\""
  "Matches any ODT XML attribute that *defines* a style, whichever
element it sits on (`<style:style style:name=...>',
`<text:list-style style:name=...>', `<style:default-style
style:name=...>', ...  the attribute name is always `style:name').
Group 1 is the style name.")

(defconst blueprint--odt-extra-required-styles '("PageBreak")
  "Styles Blueprint itself references in the ODT output.
They are not part of Org's bundled OrgOdtStyles.xml, so the baseline
comparison in `blueprint--odt-missing-styles' would never report them.
\"PageBreak\" comes from the page breaks written by `blueprint-sync'
and `blueprint-insert-page-break': without a definition in
#+ODT_STYLES_FILE: LibreOffice silently ignores the break.")

(defun blueprint--odt-missing-styles (referenced baseline-defined defined)
  "Return the styles in REFERENCED that must exist but are not DEFINED.
A referenced style counts as required when it belongs to
BASELINE-DEFINED (Org's own OrgOdtStyles.xml) or to
`blueprint--odt-extra-required-styles'; other references (e.g. Org's
table-of-contents scaffolding) are not reported."
  (cl-remove-if
   (lambda (s) (or (not (or (member s baseline-defined)
                            (member s blueprint--odt-extra-required-styles)))
                   (member s defined)))
   referenced))

(defun blueprint--odt-style-names (xml-string regexp)
  "Return the deduplicated list of style names REGEXP captures in
XML-STRING (group 1)."
  (let (names)
    (with-temp-buffer
      (insert xml-string)
      (goto-char (point-min))
      (while (re-search-forward regexp nil t)
        (push (match-string 1) names)))
    (delete-dups names)))

(defun blueprint--odt-zip-entry (odt member)
  "Return the contents of MEMBER inside the ODT zip archive as a string.
ODT is a plain zip file (the OpenDocument container format); MEMBER is
a path inside it, e.g. \"content.xml\"."
  (with-temp-buffer
    (let ((status (call-process "unzip" nil t nil "-p" odt member)))
      (unless (zerop status)
        (user-error "Could not read %s from %s (unzip exit %s)"
                    member odt status)))
    (buffer-string)))

(defun blueprint--check-odt-styles-missing ()
  "Export master.org to ODT and return the list of Org-internal style
names its #+ODT_STYLES_FILE: silently fails to define.
Pure with respect to the editor: it exports (a real file-write side
effect, unavoidable since the check depends on real export output),
prints nothing, and never exits Emacs.  `blueprint-check-odt-styles'
and `blueprint-ci-check-odt-styles' both build on this and present the
result differently, the same split as `blueprint--lint-component' vs.
`blueprint-lint'/`blueprint-ci-lint'.

Returns (MISSING . (CUSTOM-STYLES-FILE . ODT)) so callers can report
which style file and which exported .odt the result is about.
Signals a user-error if `unzip' is unavailable or master.org has no
#+ODT_STYLES_FILE: set -- see `blueprint-check-odt-styles' for why
this check exists and how it avoids false positives."
  (unless (executable-find "unzip")
    (user-error "unzip not found; required to inspect the exported .odt"))
  (let* ((file (blueprint--master-or-error))
         (custom-styles-file (blueprint--org-keyword file "ODT_STYLES_FILE")))
    (unless custom-styles-file
      (user-error "No #+ODT_STYLES_FILE: set in master.org; nothing to check"))
    (with-current-buffer (find-file-noselect file)
      (blueprint--with-plantuml-export
        (org-odt-export-to-odt)))
    (let* ((odt (concat (file-name-sans-extension file) ".odt"))
           (baseline-xml
            (with-temp-buffer
              (insert-file-contents
               (expand-file-name "OrgOdtStyles.xml" org-odt-styles-dir))
              (buffer-string)))
           (baseline-defined
            (blueprint--odt-style-names
             baseline-xml blueprint--odt-style-definition-regexp))
           (content-xml (blueprint--odt-zip-entry odt "content.xml"))
           (styles-xml (blueprint--odt-zip-entry odt "styles.xml"))
           (referenced
            (blueprint--odt-style-names
             content-xml blueprint--odt-style-reference-regexp))
           (defined
            (append (blueprint--odt-style-names
                     styles-xml blueprint--odt-style-definition-regexp)
                    (blueprint--odt-style-names
                     content-xml blueprint--odt-style-definition-regexp)))
           (missing (blueprint--odt-missing-styles
                     referenced baseline-defined defined)))
      (cons missing (cons custom-styles-file odt)))))

;;;###autoload
(defun blueprint-check-odt-styles ()
  "Check that #+ODT_STYLES_FILE: does not silently drop styles Org needs.
A #+ODT_STYLES_FILE: pointing at a corporate .ott template not derived
from Org's own export replaces `styles.xml' wholesale, including the
internal styles Org's ODT backend relies on (`OrgDisplayImage',
`OrgTable*', `OrgCode', `OrgBulletedList'/`OrgNumberedList', and more
-- defined in the bundled OrgOdtStyles.xml at `org-odt-styles-dir').
A plain corporate template does not know about these: well-known
names like \"Heading\"/\"Text body\" have an implicit LibreOffice
fallback so the document looks \"almost right\", but Org-specific
ones do not -- a PlantUML diagram included via
`#+begin_src plantuml :file x.svg' overlaps the following paragraph
instead of reserving space for it, because `OrgDisplayImage' (which
sets wrap=\"none\") is not defined anywhere.  No error or warning
appears anywhere in this chain; the defect only shows up once someone
opens the final document.

This exports master.org to ODT, then compares every style the
resulting content.xml actually references against what
`#+ODT_STYLES_FILE:' (styles.xml) and content.xml's own
automatic-styles define.  Only a style also present in the bundled
OrgOdtStyles.xml is reported: some references (e.g. \"Sect1\", part of
Org's own table-of-contents scaffolding) have no explicit definition
even in a stock, unmodified export and are harmless -- flagging every
undefined reference indiscriminately would make this check noisy on a
perfectly healthy document.

Signals a user-error if `unzip' is unavailable (required to inspect
the exported .odt) or if master.org has no #+ODT_STYLES_FILE: set.
For batch/CI use, see `blueprint-ci-check-odt-styles' in
blueprint-ci.el instead."
  (interactive)
  (let* ((result (blueprint--check-odt-styles-missing))
         (missing (car result))
         (custom-styles-file (car (cdr result)))
         (odt (cdr (cdr result))))
    (if (null missing)
        (message "blueprint-check-odt-styles: %s — no missing Org-internal styles"
                 custom-styles-file)
      (with-current-buffer (get-buffer-create "*Blueprint ODT Styles*")
        (let ((inhibit-read-only t))
          (erase-buffer)
          (insert (format
                   "%s: %d style(s) this document needs are missing from styles.xml\n\n"
                   custom-styles-file (length missing)))
          (dolist (s (sort missing #'string<))
            (insert (format "  • %s\n" s)))
          (insert (format "\nSource file: %s\n" odt)))
        (goto-char (point-min))
        (special-mode)
        (switch-to-buffer (current-buffer))))))

;;;###autoload
(defun blueprint-export-dispatch ()
  "Open master.org and hand off to Org's own export menu.
Unlike `blueprint-export', which always uses
`blueprint-export-backend', this opens the standard
`org-export-dispatch' UI on master.org so any backend Org knows
about -- and any per-file choice Org already supports, such as an
alternate #+ODT_STYLES_FILE: or #+LATEX_CLASS: -- is picked
interactively instead of fixed in advance."
  (interactive)
  (let ((file (blueprint--master-or-error)))
    (with-current-buffer (find-file-noselect file)
      (blueprint--with-plantuml-export
        (call-interactively #'org-export-dispatch)))))

(provide 'blueprint-export)
;;; blueprint-export.el ends here
