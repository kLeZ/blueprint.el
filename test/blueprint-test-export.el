;;; blueprint-test-export.el --- Tests for blueprint-export.el  -*- lexical-binding:t; -*-

;;; Commentary:

;; Tests for the duplicate-#+TITLE fix in blueprint-export.el.  Every
;; satellite file keeps its own #+TITLE for standalone editing;
;; #+INCLUDE pulls those keywords verbatim into master.org, and since
;; #+TITLE has `parse' behaviour Org concatenates all of them into one
;; composite document title unless they are stripped before export.

;;; Code:

(require 'ert)
(require 'org)
(require 'ox)
(require 'ox-html)
(require 'ox-odt)
(require 'ox-latex)
(require 'blueprint-test-helpers)
(require 'blueprint-core)
(require 'blueprint-export)

(ert-deftest blueprint-test-export/strip-duplicate-titles ()
  "Only the first #+TITLE keyword survives in the export buffer."
  (with-temp-buffer
    (org-mode)
    (insert "#+TITLE: Master Title\n\n"
            "* Section\n\n"
            "#+TITLE: Satellite One\n"
            "* Included heading\n\n"
            "#+TITLE: Satellite Two\n"
            "* Another included heading\n")
    (blueprint--strip-duplicate-titles 'html)
    (let ((content (buffer-string)))
      (should (string-match-p "#\\+TITLE: Master Title" content))
      (should-not (string-match-p "Satellite One" content))
      (should-not (string-match-p "Satellite Two" content)))))

(ert-deftest blueprint-test-export/strip-duplicate-titles-noop-single ()
  "A buffer with a single #+TITLE is left untouched."
  (with-temp-buffer
    (org-mode)
    (insert "#+TITLE: Only Title\n\n* Section\n")
    (blueprint--strip-duplicate-titles 'html)
    (should (string-match-p "#\\+TITLE: Only Title" (buffer-string)))))

(ert-deftest blueprint-test-export/spares-title-inside-example-block ()
  "A #+TITLE: shown as sample text in an example block is left alone.
Tutorial-style Org files (e.g. a literate Emacs config) often show
#+TITLE: as illustrative text inside #+BEGIN_EXAMPLE, not as a real
document keyword; only actual keyword nodes should be stripped."
  (with-temp-buffer
    (org-mode)
    (insert "#+TITLE: Real Title\n\n"
            "* Section\n\n"
            "#+BEGIN_EXAMPLE\n"
            "#+TITLE: Sample Title In Example\n"
            "#+END_EXAMPLE\n")
    (blueprint--strip-duplicate-titles 'html)
    (let ((content (buffer-string)))
      (should (string-match-p "#\\+TITLE: Real Title" content))
      (should (string-match-p "#\\+TITLE: Sample Title In Example" content)))))

(ert-deftest blueprint-test-export/strip-question-keywords ()
  "The QUESTION keyword is removed from list items, the text is kept."
  (with-temp-buffer
    (org-mode)
    (insert "* Open Questions\n\n"
            "- QUESTION Who owns the refund flow?\n"
            "- A plain item mentioning QUESTION in the middle\n\n"
            "#+BEGIN_EXAMPLE\n"
            "- QUESTION sample inside an example\n"
            "#+END_EXAMPLE\n")
    (blueprint--strip-question-keywords 'odt)
    (let ((content (buffer-string)))
      (should (string-match-p "^- Who owns the refund flow\\?$" content))
      (should (string-match-p "mentioning QUESTION in the middle" content))
      (should (string-match-p "^- QUESTION sample inside an example$" content)))))

(ert-deftest blueprint-test-export/question-hook-registered ()
  "Loading blueprint-export.el registers the QUESTION-stripping hook."
  (should (memq #'blueprint--strip-question-keywords
                org-export-before-parsing-functions)))

;;; --- Answered questions in the export (PLAN 9.42) ---

(ert-deftest blueprint-test-export/answered-hook-registered ()
  "Loading blueprint-export.el registers the answered-questions hook."
  (should (memq #'blueprint--export-answered-questions
                org-export-before-parsing-functions)))

(ert-deftest blueprint-test-export/answered-hidden-next-to-open-question ()
  "Default export drops ANSWERED rows next to QUESTION rows, and
leaves prose, lowercase variants and example blocks alone."
  (with-temp-buffer
    (org-mode)
    (insert "* Open Questions\n\n"
            "- QUESTION Who owns the refund flow?\n"
            "- ANSWERED [2026-11-18] Who owns the refund flow [SOURCE: CTO]\n"
            "- A plain item mentioning ANSWERED in the middle\n"
            "- answered lowercase is prose, not a marker\n\n"
            "#+BEGIN_EXAMPLE\n"
            "- ANSWERED [2026-11-18] sample inside an example\n"
            "#+END_EXAMPLE\n\n"
            "* Next\n\nBody text.\n")
    (let ((blueprint-export-answered-questions 'hide))
      (blueprint--export-answered-questions 'html))
    (blueprint--strip-question-keywords 'html)
    (let ((content (buffer-string)))
      (should (string-match-p "^- Who owns the refund flow\\?$" content))
      (should-not (string-match-p "SOURCE: CTO" content))
      (should-not (string-match-p "2026-11-18] Who owns" content))
      (should (string-match-p "mentioning ANSWERED in the middle" content))
      (should (string-match-p "answered lowercase is prose" content))
      (should (string-match-p "^- ANSWERED \\[2026-11-18\\] sample inside an example$"
                              content))
      (should (string-match-p "^\\* Next$" content))
      (should (string-match-p "Body text\\." content)))))

(ert-deftest blueprint-test-export/answered-nested-and-empty-list-html ()
  "Removing whole ANSWERED items never overlaps nested ranges or
breaks a list reduced to zero items."
  (let* ((org-export-use-babel nil)
         (html
          (with-temp-buffer
            (org-mode)
            (insert "#+TITLE: T\n\n* Open Questions\n\n"
                    "- ANSWERED [2026-11-18] Outer answer [SOURCE: x]\n"
                    "  - ANSWERED [2026-11-19] Nested answer\n"
                    "- Note item with sub-answer:\n"
                    "  - ANSWERED [2026-11-20] Child answer\n"
                    "  - Ordinary sibling kept\n\n"
                    "* Only Answers\n\n"
                    "- ANSWERED [2026-11-18] Sole answer one\n"
                    "- ANSWERED [2026-11-19] Sole answer two\n\n"
                    "* After\n\nText after.\n")
            (let ((blueprint-export-answered-questions 'hide))
              (org-export-as 'html nil nil t)))))
    (dolist (gone '("Outer answer" "Nested answer" "Child answer"
                    "Sole answer one" "Sole answer two" "ANSWERED"))
      (let ((case-fold-search nil))
        (should-not (string-match-p gone html))))
    (dolist (kept '("Note item with sub-answer:" "Ordinary sibling kept"
                    "Only Answers" "After" "Text after."))
      (should (string-match-p (regexp-quote kept) html)))))

(ert-deftest blueprint-test-export/answered-modes-plain-section-as-is ()
  "The plain, section and as-is values of the defcustom."
  (let ((sample (concat "* Open Questions\n\n"
                        "- QUESTION Still open?\n"
                        "- ANSWERED [2026-11-18] Closed one [SOURCE: CTO]\n"
                        "- ANSWERED [2026-11-19] Closed two\n\n"
                        "** Details\n\n"
                        "- ANSWERED [2026-11-20] Closed in sub\n\n"
                        "* Next\n\nBody of next.\n")))
    ;; as-is leaves everything untouched.
    (with-temp-buffer
      (org-mode)
      (insert sample)
      (let ((blueprint-export-answered-questions 'as-is))
        (blueprint--export-answered-questions 'html))
      (should (equal (buffer-string) sample)))
    ;; plain keeps the rows where they are, without ANSWERED.
    (with-temp-buffer
      (org-mode)
      (insert sample)
      (let ((blueprint-export-answered-questions 'plain))
        (blueprint--export-answered-questions 'html))
      (let ((content (buffer-string))
            (case-fold-search nil))
        (should-not (string-match-p "ANSWERED" content))
        (should (string-match-p "- QUESTION Still open\\?" content))
        (should (string-match-p "- \\[2026-11-18\\] Closed one \\[SOURCE: CTO\\]" content))
        ;; Before the subheading: stayed in place.
        (should (< (string-match "Closed one" content)
                   (string-match "\\*\\* Details" content)))))
    ;; section moves them to one sublist per enclosing section, localized.
    (dolist (case '(("en" . "Answered questions") ("it" . "Domande con risposta")))
      (with-temp-buffer
        (org-mode)
        (insert sample)
        (let ((blueprint-export-answered-questions 'section)
              (blueprint--language (car case)))
          (blueprint--export-answered-questions 'html))
        (let ((content (buffer-string))
              (case-fold-search nil))
          (should-not (string-match-p "ANSWERED" content))
          (should (string-match-p "- QUESTION Still open\\?" content))
          (should (string-match-p (regexp-quote (concat "* " (cdr case))) content))
          ;; Section title sits inside Open Questions, before Details;
          ;; the sub's own list sits inside Details, before Next.
          (should (< (string-match (concat "^" (regexp-quote "* Open Questions")) content)
                     (string-match (concat "^" (regexp-quote (concat "** " (cdr case)))) content)
                     (string-match (concat "^" (regexp-quote "** Details")) content)
                     (string-match (concat "^" (regexp-quote (concat "*** " (cdr case)))) content)
                     (string-match (concat "^" (regexp-quote "* Next")) content)))
          (should (string-match-p "- \\[2026-11-20\\] Closed in sub" content))
          (should (string-match-p "Body of next\\." content)))))))

(ert-deftest blueprint-test-export/answered-in-included-file-source-untouched ()
  "Answers in a file included by master.org are hidden in the export
while the .org file on disk keeps the ANSWERED history."
  (blueprint-test--with-project
    (let* ((arc42 (blueprint-test--write-component
                   "svc" "#+TITLE: svc\n\n* Open Questions\n\n- QUESTION Open from file?\n- ANSWERED [2026-11-18] Closed from file [SOURCE: code]\n"))
           (before (with-temp-buffer (insert-file-contents arc42) (buffer-string)))
           (master (expand-file-name "master.org" default-directory))
           html)
      (with-temp-file master
        (insert "#+TITLE: Assessment Master\n\n"
                (format "#+INCLUDE: %S :minlevel 2\n" arc42)))
      (let ((org-export-use-babel nil))
        (with-current-buffer (find-file-noselect master)
          (setq html (org-export-as 'html nil nil t))))
      (should (string-match-p "Open from file\\?" html))
      (should-not (string-match-p "Closed from file" html))
      (let ((case-fold-search nil))
        (should-not (string-match-p "ANSWERED" html)))
      (should (equal (with-temp-buffer (insert-file-contents arc42) (buffer-string))
                     before)))))

(ert-deftest blueprint-test-export/hook-registered ()
  "Loading blueprint-export.el registers the title-stripping hook."
  (should (memq #'blueprint--strip-duplicate-titles
                org-export-before-parsing-functions)))

(ert-deftest blueprint-test-export/master-title-after-sync ()
  "Exporting a master file with a synced #+INCLUDE keeps only its own title.
Uses a minimal master buffer (rather than the full six-part template)
so the fixture does not need every satellite file the template
includes (glossary, NFR, enterprise views, references)."
  (blueprint-test--with-project
    (let* ((arc42 (blueprint-test--write-component "svc"))
           (master (expand-file-name "master.org" default-directory)))
      (with-temp-file master
        (insert "#+TITLE: Assessment Master\n\n"
                (format "#+INCLUDE: %S :minlevel 2\n" arc42)))
      (let* ((org-export-use-babel nil)
             (html (with-current-buffer (find-file-noselect master)
                     (org-export-as 'html))))
        (string-match "<title>\\([^<]*\\)</title>" html)
        (let ((title (match-string 1 html)))
          (should (string-match-p "Assessment Master" title))
          (should-not (string-match-p "svc" title)))))))

;;; --- Export backends ---

(ert-deftest blueprint-test-export/default-backend-is-pdf ()
  "The package default export backend stays PDF.
A per-user preference for ODT (e.g. to honour a corporate
#+ODT_STYLES_FILE: template) belongs in the user's own config via
`:custom', not as a change to the package-wide default shared by
every Blueprint project."
  (should (eq blueprint-export-backend 'pdf)))

(ert-deftest blueprint-test-export/master-or-error-when-missing ()
  "Export functions signal a user-error when master.org is absent."
  (blueprint-test--with-project
    (should-error (blueprint-export-odt) :type 'user-error)
    (should-error (blueprint-export-dispatch) :type 'user-error)))

(ert-deftest blueprint-test-export/odt-produces-file ()
  "blueprint-export-odt writes a real .odt file next to master.org."
  (blueprint-test--with-project
    (let* ((arc42 (blueprint-test--write-component "svc"))
           (master (expand-file-name "master.org" default-directory))
           (odt (expand-file-name "master.odt" default-directory)))
      (with-temp-file master
        (insert "#+TITLE: Assessment Master\n\n"
                (format "#+INCLUDE: %S :minlevel 2\n" arc42)))
      (let ((org-export-use-babel nil))
        (blueprint-export-odt))
      (should (file-exists-p odt))
      (should (> (file-attribute-size (file-attributes odt)) 0)))))

(ert-deftest blueprint-test-export/dispatch-respects-default-backend ()
  "blueprint-export calls the ODT exporter when the default backend is odt."
  (blueprint-test--with-project
    (let* ((arc42 (blueprint-test--write-component "svc"))
           (master (expand-file-name "master.org" default-directory))
           (odt (expand-file-name "master.odt" default-directory))
           (blueprint-export-backend 'odt))
      (with-temp-file master
        (insert "#+TITLE: Assessment Master\n\n"
                (format "#+INCLUDE: %S :minlevel 2\n" arc42)))
      (let ((org-export-use-babel nil))
        (blueprint-export))
      (should (file-exists-p odt)))))

;;; --- Headless PlantUML export config ---

(ert-deftest blueprint-test-export/plantuml-export-config-applied ()
  "blueprint--with-plantuml-export disables Babel confirmation and
switches PlantUML from jar mode to the executable for its dynamic
extent, restoring both afterwards.
A headless `emacs -Q --batch' session starts with Babel confirmation
on and PlantUML in jar mode; without this, every plantuml source
block silently exports as a code listing instead of a diagram."
  (let ((org-confirm-babel-evaluate t)
        (org-plantuml-exec-mode 'jar))
    (blueprint--with-plantuml-export
      (should (eq org-confirm-babel-evaluate nil))
      (should (eq org-plantuml-exec-mode 'plantuml)))
    (should (eq org-confirm-babel-evaluate t))
    (should (eq org-plantuml-exec-mode 'jar))))

(ert-deftest blueprint-test-export/plantuml-export-preserves-custom-value ()
  "A value already customized away from the stock default is untouched."
  (let ((org-confirm-babel-evaluate 'custom-confirm-fn)
        (org-plantuml-exec-mode 'executable))
    (blueprint--with-plantuml-export
      (should (eq org-confirm-babel-evaluate 'custom-confirm-fn))
      (should (eq org-plantuml-exec-mode 'executable)))))

(ert-deftest blueprint-test-export/odt-caption-numbering-continuous ()
  "Captions get one counter for the whole document, not one per chapter;
a value customized away from the stock 2 is left alone."
  (let ((org-odt-display-outline-level 2))
    (blueprint--with-plantuml-export
      (should (eql org-odt-display-outline-level 0)))
    (should (eql org-odt-display-outline-level 2)))
  (let ((org-odt-display-outline-level 1))
    (blueprint--with-plantuml-export
      (should (eql org-odt-display-outline-level 1)))))

(ert-deftest blueprint-test-export/plantuml-export-registers-babel-language ()
  "blueprint--with-plantuml-export ensures PlantUML is a loaded Babel language."
  (blueprint--with-plantuml-export
    (should (assq 'plantuml org-babel-load-languages))))

;;; --- Double hyphens ---

(defconst blueprint-test-export--hyphen-text
  "Repository acme--portale [FONTE: codice acme--gestionale@0a1b2c3], Parte II -- Portale, a---b"
  "Org text with \"--\" inside identifiers, before a bracket, as a dash, and \"---\".")

(defun blueprint-test-export--hyphens (backend &optional text)
  "Export TEXT (default the hyphen sample) to BACKEND, body only."
  (blueprint--with-plantuml-export
    (org-export-string-as (or text blueprint-test-export--hyphen-text) backend t)))

(ert-deftest blueprint-test-export/double-hyphen-except-words-odt ()
  "Default: in ODT \"--\" between alphanumerics stays two hyphens, also
before a closing bracket; a spaced \"--\" becomes an en dash."
  (let ((out (blueprint-test-export--hyphens 'odt)))
    (should (string-match-p "acme--portale" out))
    (should (string-match-p "acme--gestionale@0a1b2c3\\]" out))
    (should (string-match-p "II &#x2013; Portale" out))
    (should (string-match-p "a&#x2014;b" out))))

(ert-deftest blueprint-test-export/double-hyphen-except-words-html ()
  "Same default for the HTML exporter."
  (let ((out (blueprint-test-export--hyphens 'html)))
    (should (string-match-p "acme--portale" out))
    (should (string-match-p "II &ndash; Portale" out))))

(ert-deftest blueprint-test-export/double-hyphen-except-words-latex ()
  "Default in LaTeX: \"--\" between alphanumerics is protected from the
ligature, a spaced one is not."
  (let ((out (blueprint-test-export--hyphens 'latex "a--b--c e x -- y")))
    (should (string-match-p "a-{}-b-{}-c" out))
    (should (string-match-p "x -- y" out))))

(ert-deftest blueprint-test-export/double-hyphen-always ()
  "`always': every \"--\" becomes an en dash, as in Org."
  (let ((blueprint-export-double-hyphen 'always))
    (should (string-match-p "acme&#x2013;portale"
                            (blueprint-test-export--hyphens 'odt)))
    (should (string-match-p "a--b"
                            (blueprint-test-export--hyphens 'latex "a--b")))))

(ert-deftest blueprint-test-export/double-hyphen-never ()
  "`never': \"--\" stays two hyphens everywhere; \"---\" is still an em dash."
  (let ((blueprint-export-double-hyphen 'never))
    (let ((out (blueprint-test-export--hyphens 'odt)))
      (should (string-match-p "acme--portale" out))
      (should (string-match-p "II -- Portale" out))
      (should (string-match-p "a&#x2014;b" out)))
    (let ((out (blueprint-test-export--hyphens 'latex "x -- y e a---b")))
      (should (string-match-p "x -{}- y" out))
      (should (string-match-p "a---b" out)))))

;;; --- Captioned images in ODT ---

(ert-deftest blueprint-test-export/odt-captioned-image-as-char ()
  "A captioned image frame is anchored as a character in a centered
paragraph; an uncaptioned image and the option off are left alone."
  (blueprint-test--with-project
    (let* ((svg (blueprint-test--tiny-svg default-directory))
           (org (format "#+CAPTION: Figura di prova\n[[file:%s]]\n\n[[file:%s]]\n" svg svg))
           (out (blueprint--with-plantuml-export
                  (org-export-string-as org 'odt t))))
      (should (string-match-p
               "<text:p text:style-name=\"OrgCenter\">\\s-*<draw:frame draw:style-name=\"OrgImageCaptionFrame\"[^>]*text:anchor-type=\"as-char\""
               out))
      (should-not (string-match-p
                   "draw:style-name=\"OrgImageCaptionFrame\"[^>]*text:anchor-type=\"paragraph\""
                   out))
      (should (string-match-p
               "draw:style-name=\"OrgDisplayImage\"[^>]*text:anchor-type=\"paragraph\""
               out))
      (let* ((blueprint-export-odt-images-as-char nil)
             (off (blueprint--with-plantuml-export
                    (org-export-string-as org 'odt t))))
        (should (string-match-p
                 "draw:style-name=\"OrgImageCaptionFrame\"[^>]*text:anchor-type=\"paragraph\""
                 off))))))

;;; --- blueprint-check-odt-styles ---

(defun blueprint-test--tiny-svg (dir)
  "Write a trivial valid SVG file under DIR and return its path.
Referencing this from Org content is enough to make the ODT export
emit an `OrgDisplayImage'-styled image frame, without needing a real
PlantUML render (no babel, no external `plantuml' dependency)."
  (let ((file (expand-file-name "tiny.svg" dir)))
    (with-temp-file file
      (insert "<svg xmlns=\"http://www.w3.org/2000/svg\" width=\"10\" height=\"10\">"
              "<rect width=\"10\" height=\"10\"/></svg>"))
    file))

(defun blueprint-test--odt-styles-copy (dir &optional drop-style)
  "Copy Org's own bundled OrgOdtStyles.xml into DIR and return its path.
When DROP-STYLE is non-nil, strip that style's
`<style:style style:name=\"...\">...</style:style>' block first, to
build a fixture that mimics a corporate .ott template silently
missing an Org-internal style."
  (let ((dest (expand-file-name "styles.xml" dir)))
    ;; Written from a buffer rather than `copy-file': in CI Org comes from
    ;; the read-only Nix store, and a copied file keeps its 0444 mode.
    (with-temp-buffer
      (insert-file-contents
       (expand-file-name "OrgOdtStyles.xml" org-odt-styles-dir))
      (when drop-style
        (goto-char (point-min))
        (re-search-forward
         (format "  <style:style style:name=\"%s\"[^\n]*\n\\(?:.*\n\\)*?  </style:style>\n"
                 (regexp-quote drop-style)))
        (replace-match ""))
      (write-region nil nil dest nil 'silent))
    dest))

(defun blueprint-test--write-odt-master (proj styles-file)
  "Write a minimal master.org under PROJ referencing STYLES-FILE and a
tiny SVG image, and return its path."
  (let ((master (expand-file-name "master.org" proj))
        (svg (blueprint-test--tiny-svg proj)))
    (with-temp-file master
      (insert (format "#+TITLE: Assessment Master\n#+ODT_STYLES_FILE: %S\n\n"
                      styles-file)
              "* Section\n\nSome text.\n\n"
              (format "[[file:%s]]\n\n" svg)
              "More text after the image.\n"))
    master))

(ert-deftest blueprint-test-export/odt-styles-check-errors-without-keyword ()
  "Signals a user-error when master.org has no #+ODT_STYLES_FILE:."
  (blueprint-test--with-project
    (with-temp-file (expand-file-name "master.org" default-directory)
      (insert "#+TITLE: Assessment Master\n\n* Section\n\nText.\n"))
    (should-error (blueprint-check-odt-styles) :type 'user-error)))

(ert-deftest blueprint-test-export/odt-styles-check-errors-without-unzip ()
  "Signals a user-error when `unzip' is not available."
  (blueprint-test--with-project
    (blueprint-test--write-odt-master default-directory "/nonexistent-styles.xml")
    (cl-letf (((symbol-function 'executable-find) (lambda (_) nil)))
      (should-error (blueprint-check-odt-styles) :type 'user-error))))

(ert-deftest blueprint-test-export/odt-styles-check-detects-missing-style ()
  "Flags OrgDisplayImage when the custom styles file drops it and the
document actually references it (via an embedded image)."
  (blueprint-test--with-project
    (let* ((proj default-directory)
           (styles (blueprint-test--odt-styles-copy proj "OrgDisplayImage")))
      (blueprint-test--write-odt-master proj styles)
      (let ((buffers-before (buffer-list)))
        (unwind-protect
            (progn
              (blueprint-check-odt-styles)
              (with-current-buffer "*Blueprint ODT Styles*"
                (should (string-match-p "OrgDisplayImage" (buffer-string)))))
          (let ((kill-buffer-query-functions nil))
            (dolist (buf (buffer-list))
              (unless (memq buf buffers-before)
                (kill-buffer buf)))))))))

(ert-deftest blueprint-test-export/odt-styles-check-no-false-positive ()
  "Reports nothing missing when the custom styles file is the real,
unmodified OrgOdtStyles.xml -- regression test for the \"Sect1\"-style
false positive: some references (Org's own table-of-contents
scaffolding) have no explicit definition even in a stock export, and
must not be flagged just because they lack a definition."
  (blueprint-test--with-project
    (let* ((proj default-directory)
           (styles (blueprint-test--odt-styles-copy proj)))
      (blueprint-test--write-odt-master proj styles)
      (let (captured)
        (cl-letf (((symbol-function 'message)
                   (lambda (fmt &rest args) (setq captured (apply #'format fmt args)))))
          (blueprint-check-odt-styles))
        (should (string-match-p "no missing" captured))))))

(ert-deftest blueprint-test-export/odt-missing-styles-reports-page-break ()
  "PageBreak is reported when referenced and undefined, even outside Org's baseline."
  (should (equal '("PageBreak")
                 (blueprint--odt-missing-styles
                  '("PageBreak" "Sect1" "OrgCode") '("OrgCode") '("OrgCode")))))

(ert-deftest blueprint-test-export/odt-missing-styles-page-break-defined ()
  "A defined PageBreak is not reported."
  (should-not (blueprint--odt-missing-styles
               '("PageBreak") '("OrgCode") '("PageBreak"))))

;;; --- Captions of src blocks exported as results (PLAN 9.18, 9.23) ---

(defmacro blueprint-test--in-babel-export (content &rest body)
  "Insert CONTENT in a temp Org buffer, run Babel's export pass, then BODY.
`org-babel-exp-process-buffer' is the advised function, so this runs
the caption fix exactly as an export does, in a temporary directory."
  (declare (indent 1) (debug t))
  `(let* ((dir (make-temp-file "blueprint-cap-" t))
          (default-directory (file-name-as-directory dir))
          (org-confirm-babel-evaluate nil)
          (org-export-use-babel t))
     (unwind-protect
         (with-temp-buffer
           (org-mode)
           (insert ,content)
           (org-babel-exp-process-buffer)
           ,@body)
       (delete-directory dir t))))

(defun blueprint-test--results-element ()
  "Return the element holding the #+RESULTS: line in the current buffer."
  (save-excursion
    (goto-char (point-min))
    (re-search-forward "^#\\+RESULTS:")
    (forward-line 0)
    (org-element-at-point)))

(defconst blueprint-test--captioned-block
  (concat "* S\n\n"
          "#+CAPTION: Diagramma di contesto\n"
          "#+NAME: fig-ctx\n"
          "#+HEADER: :cache no\n"
          "#+ATTR_ODT: :width 12\n"
          "#+begin_src plantuml :file x.svg %s\n"
          "A -> B\n"
          "#+end_src\n\n"
          "%s"
          "#+RESULTS: fig-ctx\n"
          "[[file:x.svg]]\n\n"
          "Testo.\n")
  "Captioned block with existing results; format with HEADER and RESULT-CAPTION.")

(ert-deftest blueprint-test-export/caption-copied-to-results ()
  "Caption, name and ATTR lines of a results-only block land on its results."
  (blueprint-test--in-babel-export
      (format blueprint-test--captioned-block
              ":exports results :eval never-export" "")
    (let ((res (blueprint-test--results-element)))
      (should (eq 'paragraph (org-element-type res)))
      (should (org-element-property :caption res))
      (should (equal "fig-ctx" (org-element-property :name res)))
      (should (org-element-property :attr_odt res)))
    ;; The block is gone; #+HEADER: is never copied; no sentinel left.
    (should-not (string-match-p "begin_src" (buffer-string)))
    (should-not (string-match-p "#\\+HEADER:" (buffer-string)))
    (should-not (string-match-p "blueprint-result-keywords" (buffer-string)))))

(ert-deftest blueprint-test-export/caption-on-results-created-during-export ()
  "A block never evaluated gets its caption on the results Babel creates.
Regression (9.23): the caption was only moved onto existing results."
  (blueprint-test--in-babel-export
      (concat "#+CAPTION: Prima valutazione\n"
              "#+NAME: fig-new\n"
              "#+begin_src emacs-lisp :results file :file out.txt :exports results\n"
              "\"contenuto\"\n#+end_src\n\n"
              "Testo dopo.\n")
    (let ((res (blueprint-test--results-element)))
      (should (string-match-p "out\\.txt" (buffer-substring-no-properties
                                           (org-element-property :begin res)
                                           (org-element-property :end res))))
      (should (org-element-property :caption res))
      (should (equal "fig-new" (org-element-property :name res))))
    (should (= 1 (how-many "^#\\+RESULTS:" (point-min) (point-max))))
    (should-not (string-match-p "blueprint-result-keywords" (buffer-string)))))

(ert-deftest blueprint-test-export/caption-anonymous-results-reevaluated ()
  "Anonymous existing results are found and replaced once, caption kept."
  (blueprint-test--in-babel-export
      (concat "#+CAPTION: Anonimo\n"
              "#+begin_src emacs-lisp :results file :file out.txt :exports results\n"
              "\"nuovo\"\n#+end_src\n\n"
              "#+RESULTS:\n[[file:out.txt]]\n")
    (should (= 1 (how-many "^#\\+RESULTS:" (point-min) (point-max))))
    (should (org-element-property :caption (blueprint-test--results-element)))))

(ert-deftest blueprint-test-export/caption-left-on-exports-both ()
  "A block exported with its code keeps the caption on the listing only."
  (blueprint-test--in-babel-export
      (format blueprint-test--captioned-block ":exports both :eval never-export" "")
    (should (= 1 (how-many "^#\\+CAPTION:" (point-min) (point-max))))
    (should (string-match-p "begin_src" (buffer-string)))))

(ert-deftest blueprint-test-export/caption-not-added-when-results-captioned ()
  "Results that already have their own caption are left alone."
  (blueprint-test--in-babel-export
      (format blueprint-test--captioned-block
              ":exports results :eval never-export"
              "#+CAPTION: Didascalia propria\n")
    (should (= 1 (how-many "^#\\+CAPTION:" (point-min) (point-max))))
    (should (string-match-p "Didascalia propria" (buffer-string)))))

(ert-deftest blueprint-test-export/caption-sentinel-removed-without-results ()
  "A block Babel does not evaluate and that has no results leaves no trace."
  (blueprint-test--in-babel-export
      (concat "#+CAPTION: Mai valutato\n"
              "#+begin_src plantuml :file never.svg :exports results :eval never-export\n"
              "A -> B\n#+end_src\n\nTesto.\n")
    (should-not (string-match-p "blueprint-result-keywords" (buffer-string)))
    (should-not (string-match-p "Mai valutato" (buffer-string)))))

(ert-deftest blueprint-test-export/caption-name-link-resolves-in-latex ()
  "A link to the block's #+NAME: points at the captioned figure in LaTeX."
  (let* ((dir (make-temp-file "blueprint-cap-" t))
         (default-directory (file-name-as-directory dir))
         (org-confirm-babel-evaluate nil))
    (unwind-protect
        (let ((tex (with-temp-buffer
                     (org-mode)
                     (insert "* S\n\nVedi [[fig-ctx]].\n\n"
                             "#+CAPTION: Contesto\n#+NAME: fig-ctx\n"
                             "#+begin_src plantuml :file ctx.png :exports results :eval never-export\n"
                             "A -> B\n#+end_src\n\n"
                             "#+RESULTS: fig-ctx\n[[file:ctx.png]]\n")
                     (org-export-as 'latex nil nil t))))
          ;; ox-latex puts the label inside the caption:
          ;; \caption{\label{fig:...}Contesto}
          (should (string-match "\\\\caption{\\\\label{\\([^}]+\\)}Contesto}" tex))
          (let ((label (match-string 1 tex)))
            (should (string-match-p (concat "\\\\ref{" (regexp-quote label) "}")
                                    tex))))
      (delete-directory dir t))))

(ert-deftest blueprint-test-export/caption-advice-installed ()
  "The caption fix runs around Babel's processing of the export buffer."
  (should (advice-member-p #'blueprint--move-result-captions
                           'org-babel-exp-process-buffer)))

(ert-deftest blueprint-test-export/odt-caption-reaches-content-xml ()
  "A caption above an included diagram block appears in the exported ODT.
Regression (pilot project, 2026-09-24): zero captions in
content.xml although every image was there."
  (skip-unless (executable-find "unzip"))
  (blueprint-test--with-project
    (let* ((proj default-directory)
           (svg (blueprint-test--tiny-svg proj))
           (arc42 (blueprint-test--write-component
                   "svc"
                   (concat "#+TITLE: svc\n\n* Diagrams\n\n"
                           "#+CAPTION: Contesto del servizio svc\n"
                           "#+begin_src plantuml :file " svg
                           " :exports results :eval never-export\nA -> B\n#+end_src\n\n"
                           "#+RESULTS:\n[[file:" svg "]]\n")))
           (master (expand-file-name "master.org" proj))
           (odt (expand-file-name "master.odt" proj)))
      (with-temp-file master
        (insert "#+TITLE: Assessment Master\n\n"
                (format "#+INCLUDE: %S :minlevel 2\n" arc42)))
      (let ((buffers-before (buffer-list)))
        (unwind-protect
            (progn
              (blueprint-export-odt)
              (should (file-exists-p odt))
              (should (string-match-p
                       "Contesto del servizio svc"
                       (with-temp-buffer
                         (call-process "unzip" nil t nil "-p" odt "content.xml")
                         (buffer-string)))))
          (let ((kill-buffer-query-functions nil))
            (dolist (buf (buffer-list))
              (unless (memq buf buffers-before)
                (kill-buffer buf)))))))))

;;; --- Footnotes reach the ODT export (PLAN 9.16) ---

(ert-deftest blueprint-test-export/footnotes-reach-content-xml ()
  "Footnotes in the master text, in a table cell and in an included
file all reach content.xml, one text:note each, numbered continuously
across the includes: Org handles footnotes of the whole expanded
document, Blueprint only has to not get in the way."
  (skip-unless (executable-find "unzip"))
  (blueprint-test--with-project
    (let* ((proj default-directory)
           (arc42 (blueprint-test--write-component
                   "svc"
                   (concat "#+TITLE: svc\n\n* Introduction\n\n"
                           "Nota nel file incluso[fn:: Seconda nota.]\n")))
           (master (expand-file-name "master.org" proj))
           (odt (expand-file-name "master.odt" proj)))
      (with-temp-file master
        (insert "#+TITLE: Assessment Master\n\n"
                "Nota nel testo del master[fn:: Prima nota.]\n\n"
                "| Colonna   |\n|-----------|\n"
                "| Nota in tabella[fn:: Terza nota.] |\n\n"
                (format "#+INCLUDE: %S :minlevel 2\n" arc42)))
      (let ((buffers-before (buffer-list)))
        (unwind-protect
            (progn
              (blueprint-export-odt)
              (should (file-exists-p odt))
              (with-temp-buffer
                (call-process "unzip" nil t nil "-p" odt "content.xml")
                (let* ((xml (buffer-string))
                       ;; Counting on the string: "text:note " with a
                       ;; trailing space skips text:note-citation/body.
                       (notes (length (split-string xml "<text:note " t))))
                  ;; One text:note element per footnote, wherever it was.
                  (should (= (1- notes) 3))
                  ;; Continuous numbering across the include: citation
                  ;; 1 = master text, 2 = table cell, 3 = included
                  ;; file (the numbering did not restart at the
                  ;; include; the citation precedes the note body).
                  (should (string-match-p
                           "text:note-citation>1</text:note-citation><text:note-body>\n<text:p text:style-name=\"Footnote\">Prima nota\\."
                           xml))
                  (should (string-match-p
                           "text:note-citation>2</text:note-citation><text:note-body>\n<text:p text:style-name=\"Footnote\">Terza nota\\."
                           xml))
                  (should (string-match-p
                           "text:note-citation>3</text:note-citation><text:note-body>\n<text:p text:style-name=\"Footnote\">Seconda nota\\."
                           xml)))))
          (let ((kill-buffer-query-functions nil))
            (dolist (buf (buffer-list))
              (unless (memq buf buffers-before)
                (kill-buffer buf)))))))))

;;; --- SVG size for the ODT exporter ---

(defun blueprint-test--write-svg (header)
  "Write an SVG whose root element is HEADER to a temp file; return it."
  (let ((file (make-temp-file "blueprint-test-" nil ".svg")))
    (with-temp-file file
      (insert "<?xml version=\"1.0\" encoding=\"UTF-8\"?>"
              header "<g/></svg>"))
    file))

(ert-deftest blueprint-test-export/svg-dimension-units ()
  "SVG lengths convert to pixels for px, unitless and pt values only."
  (should (= (blueprint--svg-dimension-to-pixels "1619px") 1619.0))
  (should (= (blueprint--svg-dimension-to-pixels "200") 200.0))
  (should (= (blueprint--svg-dimension-to-pixels "72pt") 96.0))
  (should-not (blueprint--svg-dimension-to-pixels "10cm"))
  (should-not (blueprint--svg-dimension-to-pixels "100%"))
  (should-not (blueprint--svg-dimension-to-pixels nil)))

(ert-deftest blueprint-test-export/svg-size-from-attributes ()
  "The size comes from width/height, then from the viewBox."
  (let ((plantuml (blueprint-test--write-svg
                   "<svg xmlns=\"http://www.w3.org/2000/svg\" height=\"1256px\" style=\"width:1619px;height:1256px;\" viewBox=\"0 0 1619 1256\" width=\"1619px\">"))
        (viewbox (blueprint-test--write-svg
                  "<svg xmlns=\"http://www.w3.org/2000/svg\" viewBox=\"0 0 800 600\">"))
        (none (blueprint-test--write-svg
               "<svg xmlns=\"http://www.w3.org/2000/svg\" stroke-width=\"2\">")))
    (unwind-protect
        (progn
          (should (equal (blueprint--svg-size-in-pixels plantuml) '(1619.0 . 1256.0)))
          (should (equal (blueprint--svg-size-in-pixels viewbox) '(800.0 . 600.0)))
          (should-not (blueprint--svg-size-in-pixels none)))
      (mapc #'delete-file (list plantuml viewbox none)))))

(ert-deftest blueprint-test-export/odt-svg-keeps-aspect-ratio ()
  "A wide SVG is fitted to the page width with its own aspect ratio,
instead of the 5x5 cm fallback used when Org cannot measure it."
  (let ((file (blueprint-test--write-svg
               "<svg xmlns=\"http://www.w3.org/2000/svg\" width=\"1619px\" height=\"1256px\">"))
        (info '(:odt-pixels-per-inch 96.0)))
    (unwind-protect
        (let ((size (org-odt--image-size file info)))
          (should (< (abs (- (car size) (car org-odt-max-image-size))) 0.01))
          (should (< (abs (- (/ (car size) (cdr size)) (/ 1619.0 1256.0))) 0.01)))
      (delete-file file))))

(ert-deftest blueprint-test-export/odt-svg-small-keeps-natural-size ()
  "An SVG smaller than the page keeps its natural size (px at 96 dpi)."
  (let ((file (blueprint-test--write-svg
               "<svg xmlns=\"http://www.w3.org/2000/svg\" width=\"192px\" height=\"96px\">")))
    (unwind-protect
        (let ((size (org-odt--image-size file '(:odt-pixels-per-inch 96.0))))
          (should (< (abs (- (car size) 5.08)) 0.01))
          (should (< (abs (- (cdr size) 2.54)) 0.01)))
      (delete-file file))))

(ert-deftest blueprint-test-export/odt-svg-user-width-honoured ()
  "An explicit :width keeps priority; the height follows the ratio."
  (let ((file (blueprint-test--write-svg
               "<svg xmlns=\"http://www.w3.org/2000/svg\" width=\"400px\" height=\"200px\">")))
    (unwind-protect
        (let ((size (org-odt--image-size file '(:odt-pixels-per-inch 96.0) 10.0)))
          (should (< (abs (- (car size) 10.0)) 0.01))
          (should (< (abs (- (cdr size) 5.0)) 0.01)))
      (delete-file file))))

(provide 'blueprint-test-export)
;;; blueprint-test-export.el ends here
