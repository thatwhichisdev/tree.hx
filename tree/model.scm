(require "git.scm")
(provide entry entry-path entry-kind entry-name row-path row-kind row-depth row-label
         start-draft draft-prefix draft-suffix draft-index draft-entry
         row-parent prepare-listing listing-items toggle-rows subtree-end
         sketch sketch? sketch-rows sketch-deletes sync-sketch insert-slot delete-row
         sketch-plan remaining-sketch sketch-count slot? under? valid-name?
         rename-name rename-target check-unopened rename-expanded
         display-name flatten-tree render stale? row-at restore-index child-index toggle)

(struct entry (path kind name) #:transparent)
(struct row (path kind depth parent label) #:transparent)

(define (control? c)
  (define n (char->integer c))
  (or (< n 32) (and (>= n 127) (< n 160)) (= n 8232) (= n 8233)))

(define (display-name name)
  (string-join
   (map (lambda (c)
          (define n (char->integer c))
          (cond [(= n 10) "\\n"]
                [(= n 13) "\\r"]
                [(= n 9) "\\t"]
                [(= n 92) "\\\\"]
                [(control? c)
                 (string-append "\\u{" (number->string n 16) "}")]
                [else (string c)]))
        (string->list name)) ""))

(define (directory? kind) (or (eq? kind 'dir) (eq? kind 'deleted-dir)))

(define (rename-name here)
  (unless (and here (member (row-kind here) '(file dir)))
    (error "Select a regular file or directory"))
  (define parent (row-parent here))
  (define path (row-path here))
  (substring path (if (equal? parent "/") 1 (+ 1 (string-length parent)))
             (string-length path)))

(define (rename-target here name)
  (define original (rename-name here))
  (define parent (row-parent here))
  (and (not (equal? name original))
       (begin
         (unless (valid-name? name) (error "Enter one name without /"))
         (string-append parent (if (equal? parent "/") "" "/") name))))

(define (under? path base)
  (or (equal? path base) (starts-with? path (string-append base "/"))))

(define (check-unopened path documents)
  (for-each (lambda (doc)
              (when (and doc (under? doc path))
                (error "Close the open buffer before changing" doc)))
            documents))

;; Forget stale expansion at the destination, including collapsed descendants.
(define (rename-expanded expanded old new)
  (define result (hash))
  (for-each
   (lambda (path)
     (cond [(under? path old)
            (define suffix (substring path (string-length old) (string-length path)))
            (set! result (hash-insert result (string-append new suffix) #t))]
           [(not (under? path new)) (set! result (hash-insert result path #t))]))
   (hash-keys->list expanded))
  result)

(define (before? a b)
  (define dir-a (directory? (entry-kind a)))
  (define dir-b (directory? (entry-kind b)))
  (if (eq? dir-a dir-b) (string<? (entry-name a) (entry-name b)) dir-a))

(define (toggle expanded path)
  (if (hash-contains? expanded path)
      (hash-remove expanded path)
      (hash-insert expanded path #t)))


;; Sort and escape names once per listing revision. Keep every literal entry
;; available for filtering and validation.
(struct listing (items names) #:transparent)
(define (prepare-listing items)
  (and items
       (listing (sort items before?)
                (apply hash
                  (let loop ([rest items] [pairs '()])
                    (if (null? rest) pairs
                        (let ([item (car rest)])
                          (loop (cdr rest) (cons (entry-path item)
                                                (cons (display-name (entry-name item)) pairs))))))))))

(define (decorate git path kind)
  (define mark (git-marker git path))
  (cond [(member kind '(deleted deleted-dir)) "-  "]
        [(not git) ""]
        [(not mark) "   "]
        [(equal? mark "-") " M "]
        [(equal? mark "+") "+  "]
        [else (string-append " " mark " ")]))

(define (with-deletions git path data)
  (define missing (git-removed git path))
  (define (ghost p)
    (entry p (if (null? (git-removed git p)) 'deleted 'deleted-dir)
           (substring p (if (equal? path "/") 1 (+ 1 (string-length path))) (string-length p))))
  (if (null? missing) data
      (prepare-listing
       (append (listing-items data)
               (map ghost (filter (lambda (p) (not (hash-contains? (listing-names data) p)))
                                  missing))))))

;; Readers may supply plain entries in tests or indexed listings in the editor.
(define (flatten-tree root expanded hidden? reader [git #f] [depth 0] [deleted? #f])
  (define (children path depth gone? acc)
    (define raw (if gone? '() (reader path)))
    (define data (and raw (with-deletions git path (if (listing? raw) raw (prepare-listing raw)))))
    (define items (and data (listing-items data)))
    (define indent (make-string (* 2 depth) #\space))
    (define (visit e acc)
      (define p (entry-path e))
      (define kind (entry-kind e))
      (define dir? (directory? kind))
      (define open? (and dir? (hash-contains? expanded p)))
      (define label
        (string-append (decorate git p kind) indent (cond [open? "▾ "] [dir? "▸ "] [else "  "])
                       (hash-get (listing-names data) p)
                       (cond [dir? "/"] [(eq? kind 'link) " @"]
                             [(eq? kind 'other) " [special]"] [else ""])))
      (define next (cons (row p kind depth path label) acc))
      (if open? (children p (+ depth 1) (eq? kind 'deleted-dir) next) next))
    (let loop ([rest (or items '())] [result acc] [any? #f])
      (cond [(null? rest)
             (if any? result
                 (cons (row #f (if items 'message 'unavailable) depth path
                            (string-append (if git "   " "") indent "  "
                              (cond [(not items) "(unavailable)"]
                                    [(null? items) "(empty)"]
                                    [else "(hidden entries only)"]))) result))]
            [(and (not hidden?) (starts-with? (entry-name (car rest)) "."))
             (loop (cdr rest) result any?)]
            [else (loop (cdr rest) (visit (car rest) result) #t)])))
  (reverse (children root depth deleted? '())))

(define (subtree-end rows i)
  (define depth (row-depth (list-ref rows i)))
  (let loop ([rest (drop rows (+ i 1))] [end (+ i 1)])
    (if (and (pair? rest) (> (row-depth (car rest)) depth))
        (loop (cdr rest) (+ end 1)) end)))

(define (toggle-rows rows i expanded hidden? reader git)
  (define here (list-ref rows i))
  (define path (row-path here))
  (define open? (hash-contains? expanded path))
  (define kind (row-kind here))
  (define depth (row-depth here))
  (define name (substring path (if (equal? (row-parent here) "/") 1
                                   (+ 1 (string-length (row-parent here)))) (string-length path)))
  (define head (row path kind depth (row-parent here)
                    (string-append (decorate git path kind) (make-string (* depth 2) #\space)
                                   (if open? "▾ " "▸ ") (display-name name) "/")))
  (define children (if open? (flatten-tree path expanded hidden? reader git (+ depth 1)
                                           (eq? kind 'deleted-dir)) '()))
  (append (take rows i) (cons head children) (drop rows (subtree-end rows i))))

(define (render rows) (string-join (map row-label rows) "\n"))

(define (stale? expected actual) (not (string=? expected actual)))

(define (row-at rows index)
  (and (>= index 0) (< index (length rows)) (list-ref rows index)))

(define (child-index rows index)
  (define here (row-at rows index))
  (define next (row-at rows (+ index 1)))
  (and here next (row-path next) (> (row-depth next) (row-depth here)) (+ index 1)))

;; Prefer the same path, then its closest visible ancestor, then a nearby entry.
(define (restore-index rows path old-index)
  (define (locate p)
    (let loop ([rest rows] [i 0])
      (cond [(null? rest) #f]
            [(equal? p (row-path (car rest))) i]
            [else (loop (cdr rest) (+ i 1))])))
  (define (nearest)
    (let loop ([rest rows] [i 0] [best #f])
      (cond [(null? rest) (or best 0)]
            [(and (row-path (car rest))
                  (or (not best) (< (abs (- i old-index)) (abs (- best old-index)))))
             (loop (cdr rest) (+ i 1) i)]
            [else (loop (cdr rest) (+ i 1) best)])))
  (let loop ([p path])
    (if (or (not p) (equal? p "/") (equal? p ""))
        (nearest)
        (or (locate p) (loop (parent-name p))))))

;; Only the gap between these two immutable strings is editable. The parent
;; comes from the original row, never from indentation or the typed name.
(struct draft (parent index prefix suffix) #:transparent)

(define (slot-layout rows i below?)
  (define here (row-at rows i))
  (define placeholder? (eq? (row-kind here) 'message))
  (define at (if (and below? (not placeholder?)) (+ i 1) i))
  (define next (row-at rows at))
  ;; Directly below an expanded directory is its first child position.
  (define inside? (and below? next (> (row-depth next) (row-depth here))))
  (define anchor (if inside? next here))
  (when (or (member (row-kind here) '(unavailable deleted deleted-dir))
            (eq? (row-kind anchor) 'unavailable))
    (error "Directory unavailable"))
  (define after (if (and next (eq? (row-kind next) 'message)) (+ at 1) at))
  (list anchor at after))

(define (start-draft rows i below? [git #f])
  (define layout (slot-layout rows i below?))
  (define anchor (car layout))
  (define before (take rows (cadr layout)))
  (define after (drop rows (caddr layout)))
  (draft (row-parent anchor) i
         (string-append (if (null? before) "" (string-append (render before) "\n"))
                        (make-string (+ (if git 5 2) (* 2 (row-depth anchor))) #\space))
         (if (null? after) "" (string-append "\n" (render after)))))

(define (valid-name? name)
  (and (not (equal? (trim name) "")) (not (member name '("." "..")))
       (not (string-contains? name "/"))
       (null? (filter control? (string->list name)))))

(define (draft-entry d text)
  (define start (string-length (draft-prefix d)))
  (define end (- (string-length text) (string-length (draft-suffix d))))
  (unless (and (<= start end) (starts-with? text (draft-prefix d))
               (ends-with? text (draft-suffix d)))
    (error "Only edit the new name"))
  (define raw (substring text start end))
  (define dir? (ends-with? raw "/"))
  (define name (if dir? (substring raw 0 (- (string-length raw) 1)) raw))
  (unless (valid-name? name)
    (error "Enter one name, optionally ending in /"))
  (define parent (draft-parent d))
  (entry (string-append parent (if (equal? parent "/") "" "/") name)
         (if dir? 'dir 'file) name))

;; Original rows retain their identity. Each creation has its own slot with
;; an immutable parent and indentation. Only the name portion is editable.
(struct sketch (rows deletes) #:transparent)
(define (slot? r) (eq? (row-kind r) 'slot))
(define (sketch-count s) (length (filter slot? (sketch-rows s))))
(define (slot-prefix here)
  (make-string (+ 5 (* 2 (row-depth here))) #\space))

(define (sync-sketch s lines)
  (define (sync here line)
    (cond [(equal? (row-label here) line) here]
          [(and (slot? here) (starts-with? line (slot-prefix here)))
           (row #f 'slot (row-depth here) (row-parent here) line)]
          [else (error "Only edit new names, or use q to cancel")]))
  (unless (= (length lines) (length (sketch-rows s)))
    (error "Use o/O and xd for whole rows"))
  (sketch (map sync (sketch-rows s) lines) (sketch-deletes s)))

(define (insert-slot s i below?)
  (define rows (sketch-rows s))
  (define layout (slot-layout rows i below?))
  (define anchor (car layout))
  (define depth (row-depth anchor))
  (define slot (row #f 'slot depth (row-parent anchor) (slot-prefix anchor)))
  (sketch (append (take rows (cadr layout)) (cons slot (drop rows (caddr layout))))
          (sketch-deletes s)))

(define (empty-row here)
  (row #f 'message (row-depth here) (row-parent here)
       (string-append (slot-prefix here) "(empty)")))

(define (delete-row s i identity)
  (define rows (sketch-rows s))
  (define here (list-ref rows i))
  (unless (member (row-kind here) '(slot file dir)) (error "Select a live file or directory"))
  (define end (subtree-end rows i))
  (define span (take (drop rows i) (- end i)))
  (when (and (not (slot? here)) (not (null? (filter slot? span))))
    (error "Remove new children before deleting their parent"))
  (define before (take rows i))
  (define after (drop rows end))
  (define last-child?
    (and (or (zero? i) (< (row-depth (list-ref rows (- i 1))) (row-depth here)))
         (or (null? after) (< (row-depth (car after)) (row-depth here)))))
  (define deletes
    (if (slot? here) (sketch-deletes s)
        (cons (list here identity)
              (filter (lambda (d) (not (under? (row-path (car d)) (row-path here))))
                      (sketch-deletes s)))))
  (sketch (append before (if last-child? (cons (empty-row here) after) after)) deletes))

(define (sketch-plan s)
  (define seen (hash))
  (define (creation here)
    (define item (draft-entry (draft (row-parent here) 0 (slot-prefix here) "") (row-label here)))
    (define p (entry-path item))
    (when (hash-contains? seen p) (error "Duplicate target" p))
    (for-each (lambda (d)
                (when (under? p (row-path (car d))) (error "Conflicting deletion" p)))
              (sketch-deletes s))
    (set! seen (hash-insert seen p #t))
    item)
  (map creation (filter slot? (sketch-rows s))))

;; Retain only unapplied intent after a partial failure. Original row paths
;; stay frozen until the sketch is resolved.
(define (remaining-sketch s done)
  (define items (sketch-plan s))
  (define (keep? r)
    (if (slot? r)
        (let ([item (car items)])
          (set! items (cdr items))
          (not (member (entry-path item) done)))
        #t))
  (define remaining (filter keep? (sketch-rows s)))
  (define (pending-delete d)
    (define path (row-path (car d)))
    (cond [(member path done) #f]
          ;; A completed child removal changed its parent's ctime. Retain
          ;; the original device and inode for the next full review.
          [(and (eq? (row-kind (car d)) 'dir)
                (not (null? (filter (lambda (p) (under? p path)) done))))
           (list (car d) (cadr d) 'partial)]
          [else d]))
  (sketch (if (null? remaining) (list (empty-row (car (sketch-rows s)))) remaining)
          (filter (lambda (d) d) (map pending-delete (sketch-deletes s)))))
