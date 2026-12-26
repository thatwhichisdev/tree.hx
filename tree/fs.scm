(require "model.scm")
(provide read-entries check-path create-entry!)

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

(define (create-entry! root item)
  (define path (entry-path item))
  (define parent (parent-name path))
  (unless (equal? root (canonicalize-path root)) (error "Working directory changed"))
  (check-path root parent 'dir)
  ;; Include hidden entries, broken symlinks and special files in the check.
  (when (member path (map entry-path (read-entries parent)))
    (error "Already exists" path))
  (if (eq? (entry-kind item) 'dir)
      (create-directory! path)
      (close-output-port (open-output-file path #:exists 'error))))
