(provide parse-status git-marker git-removed git-summary? git-direct)

;; Keep the XY columns and rename source alongside the display projection.
(struct changes (direct markers removed summaries) #:transparent)

(define (lookup table path fallback)
  (if (hash-contains? table path) (hash-get table path) fallback))

(define (git-direct git path)
  (and git (lookup (changes-direct git) path #f)))

(define (git-marker git path)
  (and git (lookup (changes-markers git) path #f)))

(define (git-summary? git path)
  (and git (hash-contains? (changes-summaries git) path)))

(define (git-removed git parent)
  (if git (lookup (changes-removed git) parent '()) '()))

(define (marker xy)
  (cond [(member xy '("DD" "AU" "UD" "UA" "DU" "AA" "UU")) "M"]
        [(string-contains? xy "D") "-"]
        [(string-contains? xy "R") "~"]
        [(or (equal? xy "??") (string-contains? xy "A") (string-contains? xy "C")) "+"]
        [else "M"]))

;; Build wide leaf maps once. Only propagate a directory change when its
;; aggregate changes. A second record can describe a recreated staged deletion.
(define (parse-status repo root output)
  (define prefix (if (equal? repo "/") "/" (string-append repo "/")))
  (define subtree (if (equal? root "/") "/" (string-append root "/")))
  (define parents (hash))
  (define removed (hash))
  (define summaries (hash))
  (define direct '())
  (define leaves '())
  (define (record! path mark)
    (when (starts-with? path subtree)
      (define old (lookup parents path #f))
      (define combined (if (and old (not (equal? old mark))) "M" mark))
      (unless (equal? old combined)
        (set! parents (hash-insert parents path combined))
        (record! (parent-name path) combined))))
  (define (missing! path)
    (when (starts-with? path subtree)
      (define parent (parent-name path))
      (define first? (not (hash-contains? removed parent)))
      (set! removed (hash-insert removed parent (cons path (lookup removed parent '()))))
      (when first?
        (missing! parent))))
  (let loop ([fields (split-many output (string (integer->char 0)))])
    (unless (or (null? fields) (equal? (car fields) ""))
      (define field (car fields))
      (define xy (substring field 0 2))
      (define paired? (or (string-contains? xy "R") (string-contains? xy "C")))
      (define path (string-append prefix (trim-end-matches (substring field 3 (string-length field)) "/")))
      (when (and (equal? xy "??") (ends-with? field "/")
                 (or (equal? path root) (starts-with? path subtree)))
        (set! summaries (hash-insert summaries path #t)))
      (when (and (starts-with? path subtree) (not (equal? xy "!!")))
        (define mark (marker xy))
        (define source (and paired? (string-append prefix (cadr fields))))
        (set! direct (cons (list xy source) (cons path direct)))
        (set! leaves (cons mark (cons path leaves)))
        (when (equal? mark "-") (missing! path))
        (record! (parent-name path) mark))
      (loop (if paired? (cddr fields) (cdr fields)))))
  (changes (apply hash (reverse direct))
           (hash-union parents (apply hash (reverse leaves)))
           removed summaries))
