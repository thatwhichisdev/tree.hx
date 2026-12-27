(require "model.scm")
(require "git.scm")
(require-builtin steel/process)
(provide read-entries check-path create-entry! delete-entry! read-git)

;; Run on a worker thread. A missing Git executable, a non-repository root
;; or an unreadable status falls back to the plain filesystem tree.
(define (read-git root)
  (define (git args)
    (define cmd (command "git" (append (list "--no-optional-locks" "-C" root) args)))
    (define child (Ok->value (spawn-process (with-stderr-piped (with-stdout-piped cmd)))))
    (define output (read-port-to-string (child-stdout child)))
    (and (equal? (Ok->value (wait child)) 0) output))
  (with-handler (lambda (_) #f)
    (define top (git '("rev-parse" "--show-toplevel")))
    (define status (and top (git '("status" "--porcelain=v1" "-z" "--untracked-files=all" "--renames"))))
    (and status (parse-status (substring top 0 (- (string-length top) 1)) root status))))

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

;; Snapshot even collapsed children for browsing after recursive deletion.
;; Directory entry types keep symlinks out of the traversal.
(define (delete-entry! root here removed)
  (define path (row-path here))
  (define kind (row-kind here))
  (define (remember! p k)
    (define parent (parent-name p))
    (define name (substring p (if (equal? parent "/") 1 (+ 1 (string-length parent)))
                            (string-length p)))
    (define siblings (if (hash-contains? removed parent) (hash-get removed parent) '()))
    (define item (entry p (if (eq? k 'dir) 'deleted-dir 'deleted) name))
    (set! removed (hash-insert removed parent (cons item siblings)))
    (when (eq? k 'dir)
      (for-each (lambda (child) (remember! (entry-path child) (entry-kind child)))
                (read-entries p))))
  (unless (and path (member kind '(file dir)) (not (equal? root path))
               (equal? root (canonicalize-path root)))
    (error "Invalid deletion target"))
  (check-path root path kind)
  (remember! path kind)
  (when (eq? kind 'dir) (check-path root path kind))
  (if (eq? kind 'dir) (delete-directory! path) (delete-file! path))
  removed)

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
