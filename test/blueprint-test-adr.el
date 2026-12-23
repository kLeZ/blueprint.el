;;; blueprint-test-adr.el --- Tests for blueprint-adr.el  -*- lexical-binding:t; -*-

;;; Commentary:

;; Tests for the consolidated ADR model: a single adr.org file where each
;; ADR is a level-1 heading with STATUS in its PROPERTIES drawer.
;;
;; NOTE: `blueprint-adr-new' calls `find-file', which changes the current
;; buffer and buffer-local `default-directory'.  Always capture the project
;; directory in `proj' BEFORE calling `blueprint-adr-new'.

;;; Code:

(require 'ert)
(require 'blueprint-test-helpers)
(require 'blueprint-core)
(require 'blueprint-adr)

;;; --- Helpers ---

(defun blueprint-test--write-adr-file (content)
  "Write CONTENT to .blueprint/adr.org in the current project."
  (let ((file (expand-file-name ".blueprint/adr.org" default-directory)))
    (with-temp-file file (insert content))
    file))

;;; --- blueprint--adr-next-number ---

(ert-deftest blueprint-test-adr-number/no-adr-file ()
  "Returns 0001 when adr.org does not exist."
  (blueprint-test--with-project
    (should (equal "0001" (blueprint--adr-next-number)))))

(ert-deftest blueprint-test-adr-number/empty-adr-file ()
  "Returns 0001 when adr.org exists but has no ADR headings."
  (blueprint-test--with-project
    (blueprint-test--write-adr-file "#+TITLE: ADRs\n\nSome intro.\n")
    (should (equal "0001" (blueprint--adr-next-number)))))

(ert-deftest blueprint-test-adr-number/sequential ()
  "Increments past the highest existing ADR number."
  (blueprint-test--with-project
    (blueprint-test--write-adr-file
     (concat "* ADR 0001: First\n:PROPERTIES:\n:STATUS: proposed\n:END:\n\n"
             "* ADR 0003: Third\n:PROPERTIES:\n:STATUS: accepted\n:END:\n\n"))
    (should (equal "0004" (blueprint--adr-next-number)))))

(ert-deftest blueprint-test-adr-number/ignores-non-adr-headings ()
  "Headings that do not match the `* ADR NNNN:' format are ignored."
  (blueprint-test--with-project
    (blueprint-test--write-adr-file
     (concat "#+TITLE: ADRs\n\n"
             "* Introduction\n\nSome text.\n\n"
             "* ADR 0002: Real ADR\n:PROPERTIES:\n:STATUS: proposed\n:END:\n\n"))
    (should (equal "0003" (blueprint--adr-next-number)))))

;;; --- blueprint--adr-ensure-file ---

(ert-deftest blueprint-test-adr-ensure/creates-adr-file ()
  "blueprint--adr-ensure-file creates adr.org when absent."
  (blueprint-test--with-project
    (let ((f (blueprint--adr-ensure-file)))
      (should (file-exists-p f))
      (should (string-match-p "adr\\.org$" f)))))

(ert-deftest blueprint-test-adr-ensure/idempotent ()
  "blueprint--adr-ensure-file does not overwrite an existing adr.org."
  (blueprint-test--with-project
    (let ((f (blueprint-test--write-adr-file "#+TITLE: My ADRs\n\nManual content.\n")))
      (blueprint--adr-ensure-file)
      (should (string-match-p "Manual content" (blueprint-test--read-file f))))))

;;; --- blueprint-adr-new ---

(ert-deftest blueprint-test-adr-new/creates-adr-org ()
  "blueprint-adr-new creates adr.org when it does not exist."
  (blueprint-test--with-project
    (let ((proj default-directory))
      (blueprint-adr-new "Use PostgreSQL")
      (should (file-exists-p
               (expand-file-name ".blueprint/adr.org" proj))))))

(ert-deftest blueprint-test-adr-new/appends-heading ()
  "blueprint-adr-new appends a level-1 ADR heading to adr.org."
  (blueprint-test--with-project
    (let ((proj default-directory))
      (blueprint-adr-new "Use PostgreSQL")
      (let ((content (blueprint-test--read-file
                      (expand-file-name ".blueprint/adr.org" proj))))
        (should (string-match-p "\\* ADR 0001: Use PostgreSQL" content))))))

(ert-deftest blueprint-test-adr-new/has-status-property ()
  "New ADR has STATUS=proposed in its PROPERTIES drawer."
  (blueprint-test--with-project
    (let ((proj default-directory))
      (blueprint-adr-new "Adopt CQRS")
      (let ((content (blueprint-test--read-file
                      (expand-file-name ".blueprint/adr.org" proj))))
        ;; The snippet's drawer is aligned by the Org formatter.
        (should (string-match-p ":STATUS:[ \t]+proposed" content))))))

(ert-deftest blueprint-test-adr-new/has-date-property ()
  "New ADR has DATE property with today's year in its PROPERTIES drawer."
  (blueprint-test--with-project
    (let ((proj default-directory))
      (blueprint-adr-new "Use Event Sourcing")
      (let ((content (blueprint-test--read-file
                      (expand-file-name ".blueprint/adr.org" proj))))
        (should (string-match-p ":DATE:" content))
        (should (string-match-p (format-time-string "%Y") content))))))

(ert-deftest blueprint-test-adr-new/has-subsections ()
  "New ADR contains Contesto, Decisione, Conseguenze sub-headings."
  (blueprint-test--with-project
    (let ((proj default-directory))
      (blueprint-adr-new "Some Decision")
      (let ((content (blueprint-test--read-file
                      (expand-file-name ".blueprint/adr.org" proj))))
        (should (string-match-p "\\*\\* Contesto" content))
        (should (string-match-p "\\*\\* Decisione" content))
        (should (string-match-p "\\*\\* Conseguenze" content))))))

(ert-deftest blueprint-test-adr-new/sequential-numbering ()
  "Multiple ADRs are numbered sequentially."
  (blueprint-test--with-project
    (let ((proj default-directory))
      (blueprint-adr-new "First decision")
      (blueprint-adr-new "Second decision")
      (blueprint-adr-new "Third decision")
      (let ((content (blueprint-test--read-file
                      (expand-file-name ".blueprint/adr.org" proj))))
        (should (string-match-p "ADR 0001: First decision" content))
        (should (string-match-p "ADR 0002: Second decision" content))
        (should (string-match-p "ADR 0003: Third decision" content))))))

(ert-deftest blueprint-test-adr-new/all-in-one-file ()
  "Multiple ADRs accumulate in a single adr.org, not separate files."
  (blueprint-test--with-project
    (let ((proj default-directory))
      (blueprint-adr-new "First")
      (blueprint-adr-new "Second")
      ;; adr.org lives directly in .blueprint/, not in a subdirectory
      (let ((adr-file (expand-file-name ".blueprint/adr.org" proj)))
        (should (file-exists-p adr-file))
        (let ((content (blueprint-test--read-file adr-file)))
          (should (string-match-p "ADR 0001.*First" content))
          (should (string-match-p "ADR 0002.*Second" content)))))))

(ert-deftest blueprint-test-adr-new/no-unreplaced-placeholders ()
  "adr.org created by blueprint-adr-new contains no unreplaced placeholders."
  (blueprint-test--with-project
    (let ((proj default-directory))
      (blueprint-adr-new "Some Decision")
      (let ((content (blueprint-test--read-file
                      (expand-file-name ".blueprint/adr.org" proj))))
        (should-not (string-match-p "{{PROJECT}}" content))
        (should-not (string-match-p "{{DATE}}" content))))))

;;; --- blueprint-adr-list ---

(ert-deftest blueprint-test-adr-list/no-file-message ()
  "blueprint-adr-list shows message when adr.org is absent."
  ;; We just verify it does not error; the message is ephemeral.
  (blueprint-test--with-project
    (should (progn (blueprint-adr-list) t))))

(ert-deftest blueprint-test-adr-list/shows-adrs ()
  "blueprint-adr-list displays ADRs found in adr.org."
  (blueprint-test--with-project
    (let ((proj default-directory))
      (blueprint-adr-new "Use PostgreSQL")
      (blueprint-adr-new "Adopt Microservices")
      (blueprint-adr-list)
      (let ((buf (get-buffer "*Blueprint ADRs*")))
        (should buf)
        (with-current-buffer buf
          (let ((content (buffer-string)))
            (should (string-match-p "Use PostgreSQL" content))
            (should (string-match-p "Adopt Microservices" content))
            (should (string-match-p "proposed" content))))))))

(ert-deftest blueprint-test-adr-list/template-example-not-listed ()
  "The example ADR 0000 of the template (:noexport:) is not listed."
  (blueprint-test--with-project
    (blueprint-adr-new "Use PostgreSQL")
    (blueprint-adr-list)
    (with-current-buffer "*Blueprint ADRs*"
      (should (string-match-p "Use PostgreSQL" (buffer-string)))
      (should-not (string-match-p "ADR 0000" (buffer-string))))))

(defun blueprint-test-adr--write-legacy (num slug title status)
  "Write a one-file ADR as Blueprint wrote them until 2026-03."
  (blueprint-test--write-file
   (format ".blueprint/adr/%s-%s.org" num slug)
   (format "#+TITLE: %s \u2014 %s\n#+DATE: 2026-02-24\n#+STATUS: %s\n\n* Context\n\nC.\n\n* Decision\n\nD.\n\n* Consequences\n"
           num title status)))

(ert-deftest blueprint-test-adr/legacy-files-are-read ()
  "ADRs written one per file (before 2026-03) are listed, numbered past
and reach the changelog, without any migration."
  (blueprint-test--with-project
    (blueprint-test-adr--write-legacy "0001" "use-postgres" "Use PostgreSQL" "accepted")
    (blueprint-test-adr--write-legacy "0002" "use-kafka" "Use Kafka" "proposed")
    (should (string= (blueprint--adr-next-number) "0003"))
    (blueprint-adr-new "Adopt OpenAPI")
    (let ((entries (blueprint--adr-entries)))
      (should (equal (mapcar (lambda (e) (plist-get e :number)) entries)
                     '("0001" "0002" "0003")))
      (should (equal (plist-get (car entries) :title) "Use PostgreSQL"))
      (should (equal (plist-get (car entries) :status) "accepted")))
    (blueprint-adr-list)
    (with-current-buffer "*Blueprint ADRs*"
      (should (string-match-p "Use Kafka" (buffer-string)))
      (should (string-match-p "0002-use-kafka.org" (buffer-string))))
    (require 'blueprint-changelog)
    (should (equal (blueprint--changelog-adr-accepted)
                   '(("0001" "Use PostgreSQL" "2026-02-24"))))))

(ert-deftest blueprint-test-adr-list/ret-does-not-leak ()
  "RET of the ADR list is bound in its own keymap.
`local-set-key' alone bound it in the shared `tabulated-list-mode-map'."
  (blueprint-test--with-project
    (blueprint-adr-new "Use PostgreSQL")
    (let ((before (lookup-key tabulated-list-mode-map (kbd "RET"))))
      (blueprint-adr-list)
      (with-current-buffer "*Blueprint ADRs*"
        (should-not (eq (current-local-map) tabulated-list-mode-map))
        (should (functionp (key-binding (kbd "RET")))))
      (should (eq (lookup-key tabulated-list-mode-map (kbd "RET")) before))
      (kill-buffer "*Blueprint ADRs*"))))

;;; --- One file per ADR in the directory the project declares (ADR-004) ---

(defun blueprint-test-adr--declare-directory (dir)
  "Declare DIR as the ADR directory of the current project."
  (blueprint-test--write-file
   ".blueprint/blueprint-version.org"
   (format "#+TITLE: V\n#+BLUEPRINT_VERSION: 0.5.0\n#+BLUEPRINT_MIGRATIONS:\n#+BLUEPRINT_ADR_DIRECTORY: %s\n" dir)))

(ert-deftest blueprint-test-adr-directory/files-are-read ()
  "ADR-NNN and NNNN files are read: title without the prefix, status, date.
The template (number zero) and other files are not ADRs."
  (blueprint-test--with-project
    (blueprint-test-adr--declare-directory "docs/adr")
    (blueprint-test--write-file "docs/adr/ADR-010-code.org" "#+TITLE: ADR-010: Code\n#+STATUS: Accepted\n#+DATE: 2026-02-01\n")
    (blueprint-test--write-file "docs/adr/0002-dati.org" "#+TITLE: 0002 \u2014 Dati\n")
    (blueprint-test--write-file "docs/adr/ADR-000-template.org" "#+TITLE: ADR-000: Titolo\n")
    (blueprint-test--write-file "docs/adr/README.org" "#+TITLE: Elenco\n")
    (should (equal (mapcar (lambda (e) (list (plist-get e :number) (plist-get e :title)
                                             (plist-get e :status) (plist-get e :date)))
                           (blueprint--adr-entries))
                   '(("0002" "Dati" "unknown" nil)
                     ("010" "Code" "accepted" "2026-02-01"))))))

(ert-deftest blueprint-test-adr-directory/undeclared-is-not-read ()
  "Without the keyword such files are not looked for."
  (blueprint-test--with-project
    (blueprint-test--write-file "docs/adr/ADR-001-code.org" "#+TITLE: ADR-001: Code\n")
    (should-not (blueprint--adr-entries))
    (should (equal (blueprint--adr-next-number) "0001"))))

(ert-deftest blueprint-test-adr-directory/new-in-empty-directory ()
  "The first ADR creates the directory and ADR-001-slug.org, not adr.org."
  (blueprint-test--with-project
    (blueprint-test-adr--declare-directory "docs/adr")
    (let ((file (expand-file-name "docs/adr/ADR-001-perche-code-e-non-rest.org")))
      (blueprint-adr-new "Perch\u00e9 code, e non REST?")
      (should (equal (file-truename (buffer-file-name)) (file-truename file)))
      (let ((text (blueprint-test--read-file file)))
        (should (string-prefix-p "#+TITLE: ADR-001: Perch\u00e9 code, e non REST?\n" text))
        (should (string-match-p "^#\\+STATUS: proposed$" text))
        (should (string-match-p "^\\* Contesto$" text))
        (should-not (string-match-p "{{" text))))))

(ert-deftest blueprint-test-adr-directory/new-follows-existing-names ()
  "A new file has the prefix and the digits of the ones already there."
  (blueprint-test--with-project
    (blueprint-test-adr--declare-directory "docs/adr")
    (blueprint-test--write-file "docs/adr/0007-code.org" "#+TITLE: 0007: Code\n")
    (let ((dir default-directory))
      (blueprint-adr-new "Nuova")
      (should (file-exists-p (expand-file-name "docs/adr/0008-nuova.org" dir)))
      (should-not (file-exists-p (expand-file-name ".blueprint/adr.org" dir))))))

(ert-deftest blueprint-test-adr-directory/numbers-go-past-adr-org ()
  "ADRs already in adr.org stay readable and their numbers are not reused."
  (blueprint-test--with-project
    (blueprint-test--write-adr-file "* ADR 0003: Vecchia\n:PROPERTIES:\n:STATUS: accepted\n:END:\n")
    (blueprint-test-adr--declare-directory "docs/adr")
    (let ((default-directory default-directory))
      (blueprint-adr-new "Nuova"))
    (should (equal (mapcar (lambda (e) (plist-get e :number)) (blueprint--adr-entries))
                   '("0003" "004")))))

(ert-deftest blueprint-test-adr-directory/list-and-changelog ()
  "The list shows the file name; an accepted ADR reaches the changelog."
  (blueprint-test--with-project
    (blueprint-test-adr--declare-directory "docs/adr")
    (blueprint-test--write-file "docs/adr/ADR-001-code.org" "#+TITLE: ADR-001: Code\n#+STATUS: accepted\n#+DATE: 2026-02-01\n")
    (blueprint-adr-list)
    (with-current-buffer "*Blueprint ADRs*"
      (should (string-match-p "ADR-001-code.org" (buffer-string))))
    (kill-buffer "*Blueprint ADRs*")
    (require 'blueprint-changelog)
    (should (equal (blueprint--changelog-adr-accepted)
                   '(("001" "Code" "2026-02-01"))))))

(ert-deftest blueprint-test-adr-directory/declared-legacy-directory-is-not-legacy ()
  "Declaring .blueprint/adr makes it current: no migration would empty it."
  (blueprint-test--with-project
    (blueprint-test-adr--write-legacy "0001" "use-postgres" "Use PostgreSQL" "accepted")
    (should (blueprint--adr-legacy-files))
    (blueprint-test-adr--declare-directory ".blueprint/adr")
    (should-not (blueprint--adr-legacy-files))
    (should (equal (mapcar (lambda (e) (plist-get e :title)) (blueprint--adr-entries))
                   '("Use PostgreSQL")))))

(ert-deftest blueprint-test-adr-directory/version-write-keeps-the-keyword ()
  "Rewriting the version file, as every migration does, keeps the setting."
  (blueprint-test--with-project
    (blueprint-test-adr--declare-directory "docs/adr")
    (blueprint--version-write "0.6.0" '("agenda-ids"))
    (should (equal (blueprint--adr-directory)
                   (file-name-as-directory (expand-file-name "docs/adr" (blueprint--root)))))))

(ert-deftest blueprint-test-adr-directory/absolute-path-is-an-error ()
  "An absolute directory would work on one machine only."
  (blueprint-test--with-project
    (blueprint-test-adr--declare-directory "/srv/adr")
    (should-error (blueprint--adr-entries) :type 'user-error)))

(provide 'blueprint-test-adr)
;;; blueprint-test-adr.el ends here
