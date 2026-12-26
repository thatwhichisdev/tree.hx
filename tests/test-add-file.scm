(require "tree/tree/model.scm")
(require "tree/tree/fs.scm")
(require "tests/test-support.scm")
(provide test-add-file)

;; Steel 0.8.2 predates the exclusive-create mode used by Steelix.
(define (exclusive-create?)
  (with-handler
    (lambda (err)
      (unless (string-contains? (error-object-message err) "unexpected option provided")
        (error (error-object-message err)))
      #f)
    (begin
      (close-output-port (open-output-file "exclusive-probe" #:exists 'error))
      #t)))

(define (test-add-file)
  (define rows (sample-rows (hash "/r/a" #t "/r/a/c" #t)))
  (define inside (start-draft rows 2 #t))
  (check (entry-path (draft-entry inside (typed inside "x"))) "/r/a/c/x"
         "empty placeholder belongs to its directory")
  (define root (new-root "files"))
  (define draft (start-draft (flatten-tree root (hash) #t read-entries) 0 #f))
  (define item (draft-entry draft (typed draft " -α ! ")))
  (check (entry-path item) (string-append root "/ -α ! ") "preserve literal name")
  (check (read-entries root) '() "draft leaves directory empty")
  (check (entry-kind item) 'file "plain name requests a file")
  (if (exclusive-create?)
      (begin
        (create-entry! root item)
        (check (call-with-input-file (entry-path item) read-port-to-string)
               "" "create an empty file"))
      (displayln "Skipped empty file creation: Steel lacks #:exists 'error"))
  (define hidden (draft-entry draft (typed draft ".existing")))
  (call-with-output-file (entry-path hidden) (lambda (out) (display "KEEP" out)))
  (check-error "Already exists" (lambda () (create-entry! root hidden)))
  (check (call-with-input-file (entry-path hidden) read-port-to-string)
         "KEEP" "preserve concurrent file"))
