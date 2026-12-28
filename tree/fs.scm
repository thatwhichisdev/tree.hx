(require "model.scm")
(require "git.scm")
(require-builtin steel/process)
(provide read-entries check-path create-entry! rename-entry! read-git
         discover-worktree verify-worktree check-scope fingerprint move-entry!
         prepare-batch apply-batch operation-action operation-path operation-kind)

;; Keep subprocess diagnostics out of Helix and avoid blocking on a second pipe.
(define (capture program args)
  (define cmd (with-stdout-piped (command program args)))
  (define sink (with-handler (lambda (_) (open-output-file "/dev/null"))
                 (open-output-file "/dev/null" #:exists 'append)))
  (with-stderr cmd sink)
  (define child (Ok->value (spawn-process cmd)))
  (define output (read-port-to-string (child-stdout child)))
  (and (equal? (Ok->value (wait child)) 0) output))

(define (git-command root args)
  (capture "git" (append (list "--no-optional-locks" "--literal-pathspecs" "-C" root) args)))

(define (discover-worktree root)
  (with-handler (lambda (_) #f)
    (let ([result (git-command root '("rev-parse" "--is-inside-work-tree" "--show-toplevel"
                                      "--absolute-git-dir" "--git-common-dir"))])
      (and result
           (let ([fields (split-many result "\n")])
             (and (equal? (car fields) "true") (= (length fields) 5)
                  (list (cadr fields) (caddr fields)
                        (canonicalize-path
                         (if (starts-with? (list-ref fields 3) "/") (list-ref fields 3)
                             (string-append root "/" (list-ref fields 3)))))))))))

(define (verify-worktree root repo)
  (unless (and repo (equal? root (canonicalize-path root))
               (equal? repo (discover-worktree root)))
    (error "Editing requires a verified Git worktree")))

;; A directory summary covers its own row only. Query visible children of
;; summarized directories in bounded literal pathspec batches.
(define (read-git root [repo (discover-worktree root)] [groups '()])
  (define args '("status" "--porcelain=v1" "-z" "--untracked-files=normal" "--renames" "--"))
  (with-handler (lambda (_) #f)
    (and repo
         (let* ([output (git-command root (append args '(".")))]
                [base (and output (parse-status (car repo) root output))])
           (and base
                (let loop ([rest groups] [parts (list output)])
                  (if (null? rest)
                      (if (null? (cdr parts)) base
                          (parse-status (car repo) root (string-join (reverse parts) "")))
                      (let* ([group (car rest)] [parent (car group)])
                        (define (summarized? p)
                          (or (git-summary? base p)
                              (and (not (equal? p root)) (summarized? (parent-name p)))))
                        (when (summarized? parent)
                          (let query ([paths (cdr group)])
                            (unless (null? paths)
                              (define n (min 128 (length paths)))
                              (define part (git-command root (append args (take paths n))))
                              (unless part (error "Git status failed"))
                              (set! parts (cons part parts))
                              (query (drop paths n)))))
                        (loop (cdr rest) parts)))))))))

(define (kind item)
  (cond [(read-dir-entry-is-symlink? item) 'link]
        [(read-dir-entry-is-dir? item) 'dir]
        [(read-dir-entry-is-file? item) 'file]
        [else 'other]))

(define (read-entries path [strict? #f])
  (define it (read-dir-iter path))
  (let loop ([items '()])
    (define item (read-dir-iter-next! it))
    (if item
        (let ([name (read-dir-entry-file-name item)])
          (if name
              (loop (cons (entry (read-dir-entry-path item) (kind item) name) items))
              (if strict? (error "Unrepresentable name in" path) (loop items))))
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

(define (check-destination root path)
  (define parent (parent-name path))
  (unless (equal? root (canonicalize-path root)) (error "Working directory changed"))
  (check-path root parent 'dir)
  ;; Include hidden entries, broken symlinks and special files in the check.
  (when (member path (map entry-path (read-entries parent)))
    (error "Already exists" path)))

(define (metadata path format)
  (or (capture "stat" (list "-c" format "--" path)) (error "Cannot inspect" path)))

(define stamp-format "%d:%i:%z:%s")
(define (fingerprint path) (trim (metadata path stamp-format)))

;; stat prints only numeric metadata, so even newlines in names are safe.
;; Chunk wide directories to keep argv bounded and avoid a process per leaf
;; during review. Application rechecks each reviewed object individually.
(define (visit-children children visit)
  (let loop ([rest children] [count (length children)])
    (unless (null? rest)
      (define n (min 128 count))
      (define batch (take rest n))
      (define args (append (list "-c" stamp-format "--") (map entry-path batch)))
      (define output (capture "stat" args))
      (unless output (error "Could not inspect all children"))
      (define ids (split-many (trim output) "\n"))
      (unless (= n (length ids)) (error "Incomplete stat output"))
      (let walk ([items batch] [stamps ids])
        (unless (null? items)
          (visit (car items) (car stamps))
          (walk (cdr items) (cdr stamps))))
      (loop (drop rest n) (- count n)))))

(define (check-scope root repo path)
  (unless (and repo (under? path root) (not (equal? path root))
               (not (under? path (cadr repo))) (not (under? path (caddr repo))))
    (error "Path outside editable worktree" path))
  (let loop ([p path])
    (unless (equal? p root)
      (define parent (parent-name p))
      (when (or (equal? p (string-append parent "/.git")) (equal? parent p)
                (equal? parent "")) (error "Protected Git path" p))
      (unless (equal? parent root)
        (when (member ".git" (map entry-name (read-entries parent)))
          (error "Nested repository" parent)))
      (loop parent))))

(define (run! name args)
  (define child (Ok->value (spawn-process (with-stderr-piped (command name args)))))
  (define message (read-port-to-string (child-stderr child)))
  (unless (equal? (Ok->value (wait child)) 0) (error name (trim message))))

(define (move-entry! root here target)
  (define path (row-path here))
  (unless (and (member (row-kind here) '(file dir)) (not (equal? path root))
               (not (under? target path))) (error "Invalid move target"))
  (check-destination root target)
  (check-path root path (row-kind here))
  (when (and (eq? (row-kind here) 'dir)
             (member ".git" (map entry-name (read-entries path))))
    (error "Nested repository" path))
  (unless (equal? (metadata path "%d") (metadata (parent-name target) "%d"))
    (error "Cross-filesystem move"))
  (run! "mv" (list "-T" "--update=none-fail" "--" path target)))

(define (rename-entry! root here target)
  (unless (equal? (row-parent here) (parent-name target)) (error "Invalid rename target"))
  (move-entry! root here target))

(define (create-entry! root item)
  (define path (entry-path item))
  (check-destination root path)
  (if (eq? (entry-kind item) 'dir)
      (run! "mkdir" (list "--" path))
      (close-output-port (open-output-file path #:exists 'error))))

;; A reviewed removal names each leaf explicitly and puts directories last.
;; Never use a recursive delete primitive on a live directory.
(struct operation (action path kind identity parent-id) #:transparent)

(define (prepare-batch root repo s documents)
  (verify-worktree root repo)
  (define operations '())
  (define listings (hash))
  (define (check-target path)
    (define parent (parent-name path))
    (unless (hash-contains? listings parent)
      (check-path root parent 'dir)
      (check-scope root repo path)
      (define paths (map entry-path (read-entries parent)))
      (set! listings (hash-insert listings parent (cons (metadata parent "%d:%i") paths))))
    (when (ends-with? path "/.git") (error "Protected Git path" path))
    (check-unopened path documents)
    (hash-get listings parent))
  (define (record action path kind id parent-id)
    (set! operations (cons (operation action path kind id parent-id) operations)))
  (define (remove-tree path kind id parent-id)
    (when (eq? kind 'dir)
      (define children (read-entries path #t))
      (when (member ".git" (map entry-name children)) (error "Nested repository" path))
      (define dir-id (metadata path "%d:%i"))
      (visit-children
       (listing-items (prepare-listing children))
       (lambda (e child-id)
         (remove-tree (entry-path e) (entry-kind e) child-id dir-id))))
    (record 'delete path kind id parent-id))
  (for-each
   (lambda (item)
     (define path (entry-path item))
     (define parent (check-target path))
     (when (member path (cdr parent)) (error "Already exists" path))
     (record 'create path (entry-kind item) #f (car parent)))
   (sketch-plan s))
  (for-each
   (lambda (d)
     (define here (car d))
     (define path (row-path here))
     (define parent (check-target path))
     (check-path root path (row-kind here))
     (define id (fingerprint path))
     (unless (or (equal? id (cadr d))
                 (and (equal? (cddr d) '(partial))
                      (starts-with? (cadr d) (trim (metadata path "%d:%i:")))))
       (error "Deletion target changed" path))
     (remove-tree path (row-kind here) id (car parent)))
   (reverse (sketch-deletes s)))
  (reverse operations))

(define (perform! root op)
  (define path (operation-path op))
  (define parent (parent-name path))
  (define kind (operation-kind op))
  (check-path root parent 'dir)
  (unless (equal? (operation-parent-id op) (metadata parent "%d:%i"))
    (error "Parent replaced" parent))
  (cond [(eq? (operation-action op) 'create)
         (create-entry! root (entry path kind (substring path (+ (string-length parent) 1)
                                                       (string-length path))))]
        [else
         (check-path root path kind)
         (if (eq? kind 'dir)
             ;; Removing reviewed children changes the directory ctime.
             (begin
               (unless (starts-with? (operation-identity op)
                                     (trim (metadata path "%d:%i:")))
                 (error "Directory replaced" path))
               (run! "rmdir" (list "--" path)))
             (begin
               (unless (equal? (operation-identity op) (fingerprint path))
                 (error "File changed" path))
               (delete-file! path)))]))

;; Return the completed prefix and first failure even after a partial write.
(define (apply-batch root repo s documents plan)
  (define done '())
  (with-handler (lambda (err) (list (reverse done) (error-object-message err)))
    (begin
      (unless (equal? plan (prepare-batch root repo s documents))
        (error "Reviewed paths changed, review again"))
      (for-each (lambda (op)
                  (perform! root op)
                  (set! done (cons (operation-path op) done)))
                plan)
      (list (reverse done) #f))))
