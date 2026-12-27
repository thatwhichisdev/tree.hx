(require "tree/tree/model.scm")
(require "tree/tree/git.scm")
(require "tree/tree/fs.scm")
(require "tests/test-support.scm")
(provide test-git)

(define (test-git)
  (define nul (string (integer->char 0)))
  (define git
    (parse-status "/repo" "/repo/src"
                  (string-join '("?? src/a/new file" " M src/a/edit" "R  src/z" "src/old"
                                 " D src/deleted" "D  src/gone/child" "?? src/.hidden"
                                 "A  src/a/line\nbreak" "?? src-other/ignored" "")
                               nul)))
  (define (reader path)
    (cond [(equal? path "/repo/src")
           (list (entry "/repo/src/a" 'dir "a") (entry "/repo/src/z" 'file "z"))]
          [(equal? path "/repo/src/a")
           (list (entry "/repo/src/a/edit" 'file "edit")
                 (entry "/repo/src/a/new file" 'file "new file"))]
          [else (error "Unexpected directory read")]))
  (define rows
    (flatten-tree "/repo/src" (hash "/repo/src/a" #t "/repo/src/gone" #t) #f reader git))
  (check (render rows)
         " M ▾ a/\n M     edit\n+      new file\n-  ▾ gone/\n-      child\n-    deleted\n ~   z"
         "Git markers, mixed directory and deleted subtree")
  (check (row-kind (row-at rows 5)) 'deleted "deleted paths are not files")
  (check (git-marker git "/repo/src/old") #f "rename consumes original path")
  (check (git-marker git "/repo/src-other/ignored") #f "exclude neighboring directory")
  (check (git-marker git "/repo/src/a/line\nbreak") "+" "preserve literal line breaks")
  (check (entry-path (draft-entry (start-draft rows 1 #t git)
                                  (typed (start-draft rows 1 #t git) "next")))
         "/repo/src/a/next" "draft uses original parent with Git prefix")
  (check (read-git (new-root "outside-git")) #f "plain tree outside Git"))
