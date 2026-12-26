(provide entry entry-path entry-kind entry-name row-path row-kind row-depth row-label
         display-name flatten-tree render stale? row-at restore-index child-index toggle)

(struct entry (path kind name) #:transparent)
(struct row (path kind depth label) #:transparent)

(define (display-name name)
  (string-join
   (map (lambda (c)
          (define n (char->integer c))
          (cond [(= n 10) "\\n"]
                [(= n 13) "\\r"]
                [(= n 9) "\\t"]
                [(= n 92) "\\\\"]
                [(or (< n 32) (and (>= n 127) (< n 160)) (= n 8232) (= n 8233))
                 (string-append "\\u{" (number->string n 16) "}")]
                [else (string c)]))
        (string->list name)) ""))

(define (before? a b)
  (define dir-a (eq? 'dir (entry-kind a)))
  (define dir-b (eq? 'dir (entry-kind b)))
  (if (eq? dir-a dir-b) (string<? (entry-name a) (entry-name b)) dir-a))

(define (toggle expanded path)
  (if (hash-contains? expanded path)
      (hash-remove expanded path)
      (hash-insert expanded path #t)))

;; A failed read returns #f. Neither headers nor messages have actionable paths.
(define (flatten-tree root expanded hidden? reader)
  (define (visible? e) (or hidden? (not (starts-with? (entry-name e) "."))))
  (define (children path depth)
    (define items (reader path))
    (define visible (if items (sort (filter visible? items) before?) '()))
    (define indent (make-string (* 2 depth) #\space))
    (define (visit e)
      (define p (entry-path e))
      (define kind (entry-kind e))
      (define dir? (eq? kind 'dir))
      (define open? (and dir? (hash-contains? expanded p)))
      (define label
        (string-append indent (cond [open? "▾ "] [dir? "▸ "] [else "  "])
                       (display-name (entry-name e))
                       (cond [dir? "/"] [(eq? kind 'link) " @"]
                             [(eq? kind 'other) " [special]"] [else ""])))
      (cons (row p kind depth label) (if open? (children p (+ depth 1)) '())))
    (if (null? visible)
        (list (row #f 'message depth
                   (string-append indent "  " (cond [(not items) "(unavailable)"]
                                                    [(null? items) "(empty)"]
                                                    [else "(hidden entries only)"]))))
        (apply append (map visit visible))))
  (cons (row #f 'header -1 (string-append "Repo:    " (display-name root)))
        (cons (row #f 'spacer -1 "") (children root 0))))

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
      (cond [(null? rest) (or best 2)]
            [(and (row-path (car rest))
                  (or (not best) (< (abs (- i old-index)) (abs (- best old-index)))))
             (loop (cdr rest) (+ i 1) i)]
            [else (loop (cdr rest) (+ i 1) best)])))
  (let loop ([p path])
    (if (or (not p) (equal? p "/") (equal? p ""))
        (nearest)
        (or (locate p) (loop (parent-name p))))))
