(require "tree/tree/model.scm")
(provide check check-error check-count sample-rows typed new-root)

(define count 0)
(define (check-count) count)

(define (check actual expected label)
  (unless (equal? actual expected)
    (error label "expected" expected "got" actual))
  (set! count (+ count 1)))

(define (check-error message action)
  (define result
    (with-handler (lambda (err) (error-object-message err))
      (begin (action) #f)))
  (check (and result (string-contains? result message)) #t
         (string-append "Expected error " message ", got " (to-string result))))

(define (sample-rows expanded)
  (flatten-tree "/r" expanded #t
    (lambda (path)
      (cond [(equal? path "/r")
             (list (entry "/r/a" 'dir "a") (entry "/r/z" 'file "z"))]
            [(equal? path "/r/a") (list (entry "/r/a/c" 'dir "c"))]
            [else '()]))))

(define (typed draft name)
  (string-append (draft-prefix draft) name (draft-suffix draft)))

(define (new-root name)
  (create-directory! name)
  (canonicalize-path name))
