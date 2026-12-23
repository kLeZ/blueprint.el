;;; blueprint-test-links.el --- Tests for blueprint-links.el  -*- lexical-binding:t; -*-

;;; Commentary:

;; Links between the files of the document: what they become in the
;; export and what the lint says about them.  Most exports are HTML
;; because its links are the easiest to read back; LaTeX and ODT
;; cover the other pipelines.

;;; Code:

(require 'ert)
(require 'blueprint-test-helpers)
(require 'blueprint-links)
(require 'blueprint-export)
(require 'blueprint-lint)
(require 'ox-html)
(require 'ox-latex)

(defun blueprint-test-links--export (&optional backend)
  "Export master.org of the current project; return the body as a string."
  (with-current-buffer (find-file-noselect (expand-file-name "master.org"))
    (org-export-as (or backend 'html) nil nil t)))

(defun blueprint-test-links--href (html text)
  "Return the href of the link with TEXT in HTML, or nil."
  (when (string-match (format "<a href=\"\\([^\"]*\\)\"[^>]*>%s</a>"
                              (regexp-quote text))
                      html)
    (match-string 1 html)))

(defun blueprint-test-links--heading (html id)
  "Return the text of the heading with ID (an href such as \"#x\") in HTML."
  (when (string-match (format "<h[2-6] id=\"%s\">\\(?:<span[^>]*>[^<]*</span> *\\)?\\([^<]*\\)<"
                              (regexp-quote (substring id 1)))
                      html)
    (match-string 1 html)))

(defun blueprint-test-links--target (text)
  "Export the project and return the heading the link with TEXT leads to."
  (let* ((html (blueprint-test-links--export))
         (href (blueprint-test-links--href html text)))
    (and href (string-prefix-p "#" href)
         (blueprint-test-links--heading html href))))

(ert-deftest blueprint-test-links/heading-in-another-file ()
  "A link to a heading of an included file leads to that section."
  (blueprint-test--with-project
    (blueprint-test--write-file "a/uno.org" "* Ordini\n\nVedi [[file:../b/due.org::*Fatture][le fatture]].\n")
    (blueprint-test--write-file "b/due.org" "* Introduzione\n\nTesto.\n\n* Fatture\n\nTesto.\n")
    (blueprint-test--write-master "a/uno.org" "b/due.org")
    (should (equal (blueprint-test-links--target "le fatture") "Fatture"))))

(ert-deftest blueprint-test-links/same-heading-in-two-files ()
  "With the same heading in two files, the file of the link decides."
  (blueprint-test--with-project
    (blueprint-test--write-file "uno.org" "* Dati\n\nPrimo.\n\nVedi [[file:due.org::*Dati][gli altri dati]].\n")
    (blueprint-test--write-file "due.org" "* Dati\n:PROPERTIES:\n:CUSTOM_ID: dati-due\n:END:\n\nSecondo.\n")
    (blueprint-test--write-master "uno.org" "due.org")
    (should (equal (blueprint-test-links--href (blueprint-test-links--export)
                                               "gli altri dati")
                   "#dati-due"))))

(ert-deftest blueprint-test-links/target-name-and-custom-id ()
  "<<targets>>, #+NAME: and CUSTOM_ID lead to the section that holds them."
  (blueprint-test--with-project
    (blueprint-test--write-file
     "uno.org" (concat "* Link\n\n[[file:due.org::ancora][per ancora]] "
                       "[[file:due.org::tabella][per nome]] "
                       "[[file:due.org::#mio-id][per id]]\n"))
    (blueprint-test--write-file
     "due.org" (concat "* Ancore\n<<ancora>> Testo.\n\n* Tabelle\n#+NAME: tabella\n| a | b |\n\n"
                       "* Id\n:PROPERTIES:\n:CUSTOM_ID: mio-id\n:END:\nTesto.\n"))
    (blueprint-test--write-master "uno.org" "due.org")
    (should (equal (blueprint-test-links--target "per ancora") "Ancore"))
    (should (equal (blueprint-test-links--target "per nome") "Tabelle"))
    (should (equal (blueprint-test-links--target "per id") "Id"))))

(ert-deftest blueprint-test-links/whole-file ()
  "A link to a whole file leads to the heading above its include, or to
the first heading of the file when the include has none of its own."
  (blueprint-test--with-project
    (blueprint-test--write-file "uno.org" "* Primo\n\n[[file:due.org][il due]] e [[file:tre.org][il tre]].\n")
    (blueprint-test--write-file "due.org" "* Capitolo due\n\nTesto.\n")
    (blueprint-test--write-file "tre.org" "* Capitolo tre\n\nTesto.\n")
    (blueprint-test--write-file
     "master.org" (concat "* Parte I\n#+INCLUDE: \"uno.org\" :minlevel 2\n\n"
                          "** Sezione del due\n#+INCLUDE: \"due.org\" :minlevel 3\n\n"
                          "* Parte II\n\nTesto della parte.\n\n#+INCLUDE: \"tre.org\" :minlevel 2\n"))
    (should (equal (blueprint-test-links--target "il due") "Sezione del due"))
    (should (equal (blueprint-test-links--target "il tre") "Capitolo tre"))))

(ert-deftest blueprint-test-links/no-description ()
  "A link without a description gets the title of the section."
  (blueprint-test--with-project
    (blueprint-test--write-file "uno.org" "* Primo\n\n[[file:due.org::*Fatture]]\n")
    (blueprint-test--write-file "due.org" "* Fatture\n\nTesto.\n")
    (blueprint-test--write-master "uno.org" "due.org")
    (should (equal (blueprint-test-links--target "Fatture") "Fatture"))))

(ert-deftest blueprint-test-links/nested-include ()
  "Links of a file included by an included file are resolved too."
  (blueprint-test--with-project
    (blueprint-test--write-file "parti/uno.org" "* Primo\n\nTesto.\n\n#+INCLUDE: \"sub/interno.org\" :minlevel 2\n")
    (blueprint-test--write-file "parti/sub/interno.org" "* Interno\n\n[[file:../../due.org::*Fatture][vai]]\n")
    (blueprint-test--write-file "due.org" "* Fatture\n\n[[file:parti/sub/interno.org::*Interno][torna]]\n")
    (blueprint-test--write-master "parti/uno.org" "due.org")
    (should (equal (blueprint-test-links--target "vai") "Fatture"))
    (should (equal (blueprint-test-links--target "torna") "Interno"))))

(ert-deftest blueprint-test-links/links-of-master-and-to-master ()
  "Links written in master.org, and links to it, are resolved."
  (blueprint-test--with-project
    (blueprint-test--write-file "uno.org" "* Primo\n\n[[file:master.org::*Premesse][alle premesse]]\n")
    (blueprint-test--write-file
     "master.org" "* Premesse\n\n[[file:uno.org::*Primo][al primo]]\n\n#+INCLUDE: \"uno.org\" :minlevel 1\n")
    (should (equal (blueprint-test-links--target "al primo") "Primo"))
    (should (equal (blueprint-test-links--target "alle premesse") "Premesse"))))

(ert-deftest blueprint-test-links/excluded-heading-is-not-a-target ()
  "A heading the export leaves out is never the target: the export would fail."
  (blueprint-test--with-project
    (blueprint-test--write-file "uno.org" "* Primo\n\n[[file:due.org::*Guida][la guida]]\n")
    (blueprint-test--write-file "due.org" "* Aiuto :noexport:\n** Guida\n\nInterna.\n\n* Capitolo\n\nTesto.\n")
    (blueprint-test--write-master "uno.org" "due.org")
    (should (equal (blueprint-test-links--target "la guida") "Capitolo"))))

(ert-deftest blueprint-test-links/outside-the-document ()
  "A link to an Org file outside the document becomes its description."
  (blueprint-test--with-project
    (blueprint-test--write-file "adr/ADR-001-java.org" "#+TITLE: ADR-001\n")
    (blueprint-test--write-file "uno.org" "* Primo\n\nVedi [[file:adr/ADR-001-java.org][ADR-001]] e [[file:adr/ADR-001-java.org]].\n")
    (blueprint-test--write-master "uno.org")
    (let ((html (blueprint-test-links--export)))
      (should-not (string-match-p "href=\"adr/" html))
      (should (string-match-p "Vedi ADR-001 e <code>adr/ADR-001-java.org</code>\\." html)))
    (let* ((blueprint-export-outside-links 'keep)
           (html (blueprint-test-links--export)))
      (should (string-match-p "href=\"adr/ADR-001-java.html\"" html)))))

(ert-deftest blueprint-test-links/other-links-untouched ()
  "Web links, images and links to files that are not Org stay as they are."
  (blueprint-test--with-project
    (blueprint-test--write-file "uno.org" "* Primo\n\n[[https://example.org][web]] [[file:img/x.svg]] [[file:dati.csv][dati]]\n")
    (blueprint-test--write-master "uno.org")
    (let ((html (blueprint-test-links--export)))
      (should (string-match-p "href=\"https://example.org\"" html))
      (should (string-match-p "src=\"img/x.svg\"" html))
      (should (string-match-p "href=\"dati.csv\"" html)))))

(ert-deftest blueprint-test-links/link-in-table-heading-and-block ()
  "Links in tables and headings are resolved, examples are left alone."
  (blueprint-test--with-project
    (blueprint-test--write-file
     "uno.org" (concat "* Primo e [[file:due.org::*Fatture][titolo]]\n\n"
                       "| x | [[file:due.org::*Fatture][cella]] |\n\n"
                       "#+begin_example\n[[file:due.org::*Fatture][esempio]]\n#+end_example\n"))
    (blueprint-test--write-file "due.org" "* Fatture\n\nTesto.\n")
    (blueprint-test--write-master "uno.org" "due.org")
    (should (equal (blueprint-test-links--target "cella") "Fatture"))
    (should (equal (blueprint-test-links--target "titolo") "Fatture"))
    (should (string-match-p (regexp-quote "[[file:due.org::*Fatture][esempio]]")
                            (blueprint-test-links--export)))))

(ert-deftest blueprint-test-links/link-in-caption-and-list ()
  "Links in captions and in lists are resolved, include in a list too."
  (blueprint-test--with-project
    (blueprint-test--write-file
     "uno.org" (concat "* Primo\n\n#+CAPTION: Come in [[file:due.org::*Fatture][didascalia]]\n"
                       "| x | y |\n\n- voce [[file:due.org::*Fatture][elenco]]\n"))
    (blueprint-test--write-file "nota.org" "Nota con [[file:due.org::*Fatture][rientro]].\n")
    (blueprint-test--write-file "due.org" "* Fatture\n\nTesto.\n")
    (blueprint-test--write-file
     "master.org" (concat "* Doc\n\n- voce\n\n  #+INCLUDE: \"nota.org\"\n\n"
                          "#+INCLUDE: \"uno.org\" :minlevel 2\n#+INCLUDE: \"due.org\" :minlevel 2\n"))
    (dolist (text '("didascalia" "elenco" "rientro"))
      (should (equal (blueprint-test-links--target text) "Fatture")))))

(ert-deftest blueprint-test-links/include-as-block-is-not-a-place ()
  "A file included as a block is not a section and keeps its text."
  (blueprint-test--with-project
    (blueprint-test--write-file "due.org" "* Fatture\n")
    (blueprint-test--write-file "uno.org" "* Primo\n\n[[file:due.org::*Fatture][vai]]\n")
    (blueprint-test--write-file
     "master.org" "* Doc\n#+INCLUDE: \"uno.org\" :minlevel 2\n#+INCLUDE: \"due.org\" src org\n")
    (let ((html (blueprint-test-links--export)))
      (should-not (string-match-p "blueprint-file" html))
      (should-not (blueprint-test-links--href html "vai")))))

(ert-deftest blueprint-test-links/no-traces ()
  "No sentinel reaches the output and the source files do not change."
  (blueprint-test--with-project
    (let ((uno (blueprint-test--write-file "uno.org" "* Primo\n\n- voce\n\n[[file:due.org::*Fatture][vai]]\n"))
          (due (blueprint-test--write-file "due.org" "* Fatture\n\nTesto.\n")))
      (blueprint-test--write-master "uno.org" "due.org")
      (let ((before (list (blueprint-test--read-file uno) (blueprint-test--read-file due)))
            (html (blueprint-test-links--export)))
        (should-not (string-match-p "blueprint-file" html))
        (should (equal before (list (blueprint-test--read-file uno)
                                    (blueprint-test--read-file due))))))))

(ert-deftest blueprint-test-links/latex ()
  "The PDF gets an internal reference, not a link to a file."
  (blueprint-test--with-project
    (blueprint-test--write-file "uno.org" "* Primo\n\n[[file:due.org::*Fatture][vai]]\n")
    (blueprint-test--write-file "due.org" "* Fatture\n\nTesto.\n")
    (blueprint-test--write-master "uno.org" "due.org")
    (let ((tex (blueprint-test-links--export 'latex)))
      (should (string-match-p "\\\\hyperref\\[[^]]+\\]{vai}" tex))
      (should-not (string-match-p "due.org" tex)))))

(ert-deftest blueprint-test-links/other-org-files-untouched ()
  "The export of an Org file that is not a master.org does not change."
  (blueprint-test--with-project
    (blueprint-test--write-file "uno.org" "* Primo\n\n[[file:due.org::*Fatture][vai]]\n")
    (blueprint-test--write-file "due.org" "* Fatture\n")
    (let ((nota (blueprint-test--write-file "nota.org" "#+INCLUDE: \"uno.org\"\n#+INCLUDE: \"due.org\"\n")))
      (with-current-buffer (find-file-noselect nota)
        (should (string-match-p "href=\"due.html#" (org-export-as 'html nil nil t)))))))

(ert-deftest blueprint-test-links/lint ()
  "The lint reports missing files and sections, not links outside the document."
  (blueprint-test--with-project
    (blueprint-test--write-file "adr/ADR-001-java.org" "#+TITLE: ADR-001\n")
    (blueprint-test--write-file
     "uno.org" (concat "* Primo\n\nTesto [[file:due.org::*Fatture][ok]] [[file:adr/ADR-001-java.org][ok]]\n"
                       "[[file:due.org::*Resi][sezione]] [[file:perso.org][file]]\n\n"
                       "* Guida :noexport:\n\n[[file:esempio.org][esempio]]\n"))
    (blueprint-test--write-file "due.org" "* Fatture\n\nTesto.\n")
    (blueprint-test--write-master "uno.org" "due.org")
    (should (equal (blueprint--link-problems)
                   '("uno.org: link to \"due.org\", section \"*Resi\" not found"
                     "uno.org: link to missing file \"perso.org\"")))
    (should (cl-subsetp (blueprint--link-problems) (blueprint--lint-project)
                        :test #'equal))))

(ert-deftest blueprint-test-links/fresh-project-has-no-problems ()
  "The templates of every language have no broken links."
  (dolist (lang (blueprint--languages))
    (let ((dir (make-temp-file "blueprint-test-" t)))
      (unwind-protect
          (let ((default-directory (file-name-as-directory dir))
                (blueprint-default-language lang))
            (blueprint-init)
            (should-not (blueprint--link-problems)))
        (delete-directory dir t)))))

(ert-deftest blueprint-test-links/odt-links-reach-bookmarks ()
  "In ODT, cross-file links point to existing bookmarks, even for
duplicate heading titles in different files."
  (skip-unless (executable-find "unzip"))
  (blueprint-test--with-project
    (blueprint-test--write-file
     "uno.org" "* Primo\n\n[[file:due.org::*Fatture][nella prima]] e [[file:tre.org::*Fatture][nella seconda]].\n")
    (blueprint-test--write-file "due.org" "* Fatture\n\nPrimo testo.\n")
    (blueprint-test--write-file "tre.org" "* Fatture\n\nSecondo testo.\n")
    (blueprint-test--write-master "uno.org" "due.org" "tre.org")
    (let* ((proj default-directory)
           (odt (expand-file-name "master.odt" proj))
           (buffers-before (buffer-list)))
      (unwind-protect
          (progn
            (blueprint-export-odt)
            (should (file-exists-p odt))
            (with-temp-buffer
              (call-process "unzip" nil t nil "-p" odt "content.xml")
              (let* ((xml (buffer-string))
                     (href-of (lambda (text)
                                (when (string-match
                                       (format "<text:a [^>]*href=\"\\([^\"]*\\)\"[^>]*>%s</text:a>"
                                               (regexp-quote text))
                                       xml)
                                  (match-string 1 xml))))
                     (h1 (funcall href-of "nella prima"))
                     (h2 (funcall href-of "nella seconda")))
                (should (and h1 (string-prefix-p "#" h1)))
                (should (and h2 (string-prefix-p "#" h2)))
                (should-not (equal h1 h2))
                (dolist (href (list h1 h2))
                  (should (string-match-p
                           (format "<text:bookmark text:name=\"%s\"/>"
                                   (regexp-quote (substring href 1)))
                           xml))))))
        (let ((kill-buffer-query-functions nil))
          (dolist (buf (buffer-list))
            (unless (memq buf buffers-before)
              (kill-buffer buf))))))))

(provide 'blueprint-test-links)
;;; blueprint-test-links.el ends here
