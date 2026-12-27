(provide parse-status git-marker git-removed)

(struct changes (markers removed) #:transparent)

(define (git-marker git path)
  (and git (hash-contains? (changes-markers git) path)
       (hash-get (changes-markers git) path)))

(define (git-removed git parent)
  (if (and git (hash-contains? (changes-removed git) parent))
      (hash-get (changes-removed git) parent)
      '()))

;; A mixed directory is modified. A rename only marks the destination.
(define (combine old marker)
  (cond [(or (not old) (equal? old marker)) marker]
        [else "M"]))

;; Porcelain v1 -z gives repository-relative paths, destination first for
;; renames and copies. Keep literal names until the model renders the label.
(define (parse-status repo root output)
  (define markers (hash))
  (define removed (hash))
  (define prefix (if (equal? repo "/") "/" (string-append repo "/")))
  (define subtree (if (equal? root "/") "/" (string-append root "/")))
  (define (record! path marker)
    (when (starts-with? path subtree)
      (define parent (parent-name path))
      (define old (and (hash-contains? markers path) (hash-get markers path)))
      (set! markers (hash-insert markers path (combine old marker)))
      (when (and (equal? marker "-") (not old))
        (define children (if (hash-contains? removed parent) (hash-get removed parent) '()))
        (set! removed (hash-insert removed parent (cons path children))))
      (record! parent marker)))
  (let loop ([fields (split-many output (string (integer->char 0)))])
    (unless (or (null? fields) (equal? (car fields) ""))
      (define field (car fields))
      (define xy (substring field 0 2))
      (define rename? (string-contains? xy "R"))
      (define copy? (string-contains? xy "C"))
      (define path (string-append prefix (trim-end-matches (substring field 3 (string-length field)) "/")))
      (define marker
        (cond [(equal? xy "!!") #f]
              [(member xy '("DD" "AU" "UD" "UA" "DU" "AA" "UU")) "M"]
              [(string-contains? xy "D") "-"]
              [rename? "~"]
              [(or copy? (equal? xy "??") (string-contains? xy "A")) "+"]
              [else "M"]))
      (when marker (record! path marker))
      (loop (if (or rename? copy?) (cddr fields) (cdr fields)))))
  (changes markers removed))
