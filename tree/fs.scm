(require "model.scm")
(provide read-entries check-path)

(define (kind item)
  (cond [(read-dir-entry-is-symlink? item) 'link]
        [(read-dir-entry-is-dir? item) 'dir]
        [(read-dir-entry-is-file? item) 'file]
        [else 'other]))

(define (read-entries path)
  (define it (read-dir-iter path))
  (let loop ([items '()])
    (define item (read-dir-iter-next! it))
    (if item
        (let ([name (read-dir-entry-file-name item)])
          (if name
              (loop (cons (entry (read-dir-entry-path item) (kind item) name) items))
              (loop items)))
        items)))

;; Recheck each component below the root before using a cached path.
;; file-metadata follows symlinks, whereas DirEntry.file_type does not.
(define (check-path root path expected)
  (unless (equal? root path)
    (define parent (parent-name path))
    (when (equal? parent "") (error "Path outside tree root" path))
    (check-path root parent 'dir)
    (define it (read-dir-iter parent))
    (let loop ()
      (define item (read-dir-iter-next! it))
      (cond [(not item) (error "Entry vanished" path)]
            [(not (equal? path (read-dir-entry-path item))) (loop)]
            [(not (eq? expected (kind item))) (error "Entry changed type" path)]
            [else #t]))))
