(require "git.scm")
(provide entry entry-path entry-kind entry-name row-path row-kind row-depth row-label
         start-draft draft-prefix draft-suffix draft-index draft-entry
         start-delete deletion? deletion-text deletion-index deletion-row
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

(define (before? a b)
  (define dir-a (directory? (entry-kind a)))
  (define dir-b (directory? (entry-kind b)))
  (if (eq? dir-a dir-b) (string<? (entry-name a) (entry-name b)) dir-a))

(define (toggle expanded path)
  (if (hash-contains? expanded path)
      (hash-remove expanded path)
      (hash-insert expanded path #t)))

;; A failed read returns #f. Placeholder rows retain their containing directory.
(define (flatten-tree root expanded hidden? reader [git #f] [removed (hash)])
  (define (visible? e) (or hidden? (not (starts-with? (entry-name e) "."))))
  (define (prefix path kind)
    (define marker (git-marker git path))
    (cond [(member kind '(deleted deleted-dir)) "-  "]
          [(not git) ""]
          [(not marker) "   "]
          [(member marker '("+" "-")) (string-append marker "  ")]
          [else (string-append " " marker " ")]))
  (define (with-deletions path items)
    (define local (if (hash-contains? removed path) (hash-get removed path) '()))
    (define missing (git-removed git path))
    (if (or (not items) (and (null? local) (null? missing)))
        items
        (let ([seen (hash)] [result '()])
          (define (add! item)
            (define p (entry-path item))
            (unless (hash-contains? seen p)
              (set! seen (hash-insert seen p #t))
              (set! result (cons item result))))
          (for-each add! items)
          (for-each add! local)
          (for-each
           (lambda (p)
             (add! (entry p (if (null? (git-removed git p)) 'deleted 'deleted-dir)
                          (substring p (if (equal? path "/") 1 (+ 1 (string-length path)))
                                     (string-length p)))))
           missing)
          result)))
  (define (children path depth [deleted? #f])
    (define items (with-deletions path (if deleted? '() (reader path))))
    (define visible (if items (sort (filter visible? items) before?) '()))
    (define indent (make-string (* 2 depth) #\space))
    (define (visit e)
      (define p (entry-path e))
      (define kind (entry-kind e))
      (define dir? (directory? kind))
      (define open? (and dir? (hash-contains? expanded p)))
      (define label
        (string-append (prefix p kind) indent (cond [open? "▾ "] [dir? "▸ "] [else "  "])
                       (display-name (entry-name e))
                       (cond [dir? "/"] [(eq? kind 'link) " @"]
                             [(eq? kind 'other) " [special]"] [else ""])))
      (cons (row p kind depth path label)
            (if open? (children p (+ depth 1) (eq? kind 'deleted-dir)) '())))
    (if (null? visible)
        (list (row #f (if items 'message 'unavailable) depth path
                   (string-append (if git "   " "") indent "  " (cond [(not items) "(unavailable)"]
                                                    [(null? items) "(empty)"]
                                                    [else "(hidden entries only)"]))))
        (apply append (map visit visible))))
  (children root 0))

(define (render rows) (string-join (map row-label rows) "\n"))

;; Bind a single full-line selection to its original row, even when labels repeat.
(struct deletion (index row text) #:transparent)
(define (start-delete rows i text from to)
  (define here (row-at rows i))
  (unless (and here (member (row-kind here) '(file dir)))
    (error "Select a live file or directory"))
  (define start (if (= i 0) 0 (+ 1 (string-length (render (take rows i))))))
  (define end (+ start (string-length (row-label here))))
  (unless (and (= from start) (= to (if (= end (string-length text)) end (+ end 1))))
    (error "Select one whole line with x"))
  (deletion i here (string-append (substring text 0 from) (substring text to (string-length text)))))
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

(define (start-draft rows i below? [git #f])
  (define here (row-at rows i))
  (define placeholder? (not (row-path here)))
  (define at (if (and below? (not placeholder?)) (+ i 1) i))
  (define next (row-at rows at))
  ;; Directly below an expanded directory is its first child position.
  (define inside? (and below? next (> (row-depth next) (row-depth here))))
  (define anchor (if inside? next here))
  (when (eq? (row-kind anchor) 'unavailable) (error "Directory unavailable"))
  (define before (take rows at))
  (define after (drop rows (if (and next (not (row-path next))) (+ at 1) at)))
  (draft (row-parent anchor) i
         (string-append (if (null? before) "" (string-append (render before) "\n"))
                        (make-string (+ (if git 5 2) (* 2 (row-depth anchor))) #\space))
         (if (null? after) "" (string-append "\n" (render after)))))

(define (draft-entry d text)
  (define start (string-length (draft-prefix d)))
  (define end (- (string-length text) (string-length (draft-suffix d))))
  (unless (and (<= start end) (starts-with? text (draft-prefix d))
               (ends-with? text (draft-suffix d)))
    (error "Only edit the new name"))
  (define raw (substring text start end))
  (define dir? (ends-with? raw "/"))
  (define name (if dir? (substring raw 0 (- (string-length raw) 1)) raw))
  (when (or (equal? (trim name) "") (member name '("." ".."))
            (string-contains? name "/")
            (not (null? (filter control? (string->list name)))))
    (error "Enter one name, optionally ending in /"))
  (define parent (draft-parent d))
  (entry (string-append parent (if (equal? parent "/") "" "/") name)
         (if dir? 'dir 'file) name))
