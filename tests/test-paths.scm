(require "tree/tree/model.scm")
(require "tree/tree/fs.scm")
(require "tests/test-support.scm")
(provide test-paths)

(define (test-paths)
  (define root (canonicalize-path "paths"))
  (define (path name) (string-append root "/" name))
  (define rows (flatten-tree root (hash) #t read-entries))
  (check (map row-kind rows) '(dir file link link link other) "classify links and FIFO")
  (define file (row-at rows 1))
  (check (row-path file) (path "-α :q!\nfile") "keep raw file path")
  (check (row-label file) "  -α :q!\\nfile" "escape newline in label")
  (check (length (split-many (render rows) "\n")) 6 "one row per entry")
  (check (check-path root (row-path file) 'file) #t "accept regular file")
  (check-error "Entry vanished" (lambda () (check-path root (path "missing") 'file)))
  (for-each
    (lambda (name)
      (check-error "Entry changed type" (lambda () (check-path root (path name) 'file))))
    '("link/leaf" "cycle" "pipe"))
  (check-error "Entry changed type"
    (lambda () (create-entry! root (entry (path "link/new") 'file "new"))))
  (check-error "Already exists"
    (lambda () (create-entry! root (entry (path "broken") 'dir "broken")))))
