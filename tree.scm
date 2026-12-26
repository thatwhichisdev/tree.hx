(require (prefix-in ui. "helix/components.scm"))
(require "helix/editor.scm")
(require "helix/keymaps.scm")
(require "helix/misc.scm")
(require "helix/static.scm")
(require (prefix-in hx. "helix/commands.scm"))
(require-builtin helix/core/text as text.)
(require "tree/model.scm")
(require "tree/fs.scm")

(provide tree tree-enter tree-toggle tree-left tree-right tree-hidden tree-refresh tree-quit)

;; Buffer labels share a namespace with file extensions. A slash excludes collisions.
(define label "tree.hx/scratch")
(keymap (buffer label)
  (normal (ret ":tree-enter") (tab ":tree-toggle")
          (h ":tree-left") (l ":tree-right")
          (r ":tree-refresh") (q ":tree-quit")))

(define scratch #f)
(define previous #f)
(define root #f)
(define expanded (hash))
(define hidden? #t)
(define cache (hash))
(define rows '())
(define expected "")

(define (current) (editor->doc-id (editor-focus)))
(define (live?) (and scratch (editor-doc-exists? scratch) (not (editor-document->path scratch))))
(define (focused?) (and (live?) (= (doc-id->usize scratch) (doc-id->usize (current)))))
(define (rope) (editor->text scratch))
(define (index) (text.rope-char->line (rope) (cursor-position)))
(define (report err) (set-error! (string-append "tree: " (display-name (error-object-message err)))))

(define (select-row! i)
  (define pos (text.rope-line->char (rope) i))
  (set-current-selection-object! (range->selection (range pos pos))))

(define (paint! i)
  (when (focused?)
    (define size (text.rope-len-chars (rope)))
    (unless (equal? expected (text.rope->string (rope)))
      (if (= size 0)
          (insert_string expected)
          (begin
            (set-current-selection-object! (range->selection (range 0 size)))
            (replace-selection-with expected))))
    (select-row! i)))

(define (redraw! path i)
  ;; Keep listings only while visible. Reopening a branch reads it afresh.
  (define next (hash))
  (define (read-visible dir)
    (define items
      (if (hash-contains? cache dir)
          (hash-get cache dir)
          (with-handler (lambda (err) (report err) #f) (read-entries dir))))
    (set! next (hash-insert next dir items))
    items)
  (set! rows (flatten-tree root expanded hidden? read-visible))
  (set! cache next)
  (set! expected (render rows))
  (paint! (restore-index rows path i)))

(define (refresh! path i)
  (set! cache (hash))
  (redraw! path i))

(define (leave!)
  (when (focused?)
    (pop-last-component-by-name! label)
    (hx.buffer-close!)
    (when (and previous (editor-doc-exists? previous))
      (editor-switch-action! previous (Action/Replace)))))

(define (tree)
  (define cwd (get-helix-cwd))
  (define before (current))
  (unless cwd (error "tree: working directory is not UTF-8"))
  (unless (equal? cwd "/") (set! cwd (trim-end-matches cwd "/")))
  (unless (focused?) (set! previous before))
  (unless (equal? root cwd)
    (set! root cwd)
    (set! expanded (hash))
    (set! rows '()))
  (cond [(live?) (unless (focused?) (editor-switch-action! scratch (Action/Replace)))]
        [else
         (hx.new)
         (unless (= (doc-id->usize before) (doc-id->usize (current)))
           (set! scratch (current))
           (set-scratch-buffer-name! "*tree*")
           (*reverse-buffer-map-insert* (doc-id->usize scratch) label)
           (listen-for-dot!))])
  (when (focused?)
    (define i (if (null? rows) 2 (index)))
    (define here (row-at rows i))
    (refresh! (and here (row-path here)) i)))

(define (act action i here)
  (define p (and here (row-path here)))
  (define dir? (and p (eq? (row-kind here) 'dir)))
  (define open? (and dir? (hash-contains? expanded p)))
  (define (toggle!)
    (unless open? (check-path root p 'dir))
    (set! expanded (toggle expanded p))
    (redraw! p i))
  (cond [(eq? action 'quit) (leave!)]
        [(eq? action 'refresh) (refresh! p i)]
        [(eq? action 'hidden) (set! hidden? (not hidden?)) (refresh! p i)]
        [(not p) #f]
        [(eq? action 'left)
         (cond [open? (toggle!)]
               [(> (row-depth here) 0) (select-row! (restore-index rows (parent-name p) i))])]
        [(eq? action 'right)
         (cond [open? (let ([child (child-index rows i)]) (when child (select-row! child)))]
               [dir? (toggle!)])]
        [dir? (toggle!)]
        [(eq? action 'enter)
         (if (eq? (row-kind here) 'file)
             ;; Opening directly lets Helix record the tree and cursor in its jumplist.
             (begin (check-path root p 'file) (hx.open p))
             (set-status! "tree: only regular files can be opened"))]))

(define (dispatch action)
  (when (focused?)
    (with-handler report
      (let ([i (index)])
        (if (stale? expected (text.rope->string (rope)))
            (begin (paint! (restore-index rows #f i))
                   (set-status! "tree: discarded transient edits; action cancelled"))
            (act action i (row-at rows i)))))))

(define (tree-enter) (dispatch 'enter))
(define (tree-toggle) (dispatch 'toggle))
(define (tree-left) (dispatch 'left))
(define (tree-right) (dispatch 'right))
(define (tree-hidden) (dispatch 'hidden))
(define (tree-refresh) (dispatch 'refresh))
(define (tree-quit) (dispatch 'quit))

;; Refreshing the configuration destroys Steel's document handles and keymaps.
;; Retire our scratch first so it cannot become an orphaned modified buffer.
(register-hook 'post-command
  (lambda (name)
    (when (and (member name '("config-reload" "workspace-trust" "workspace-untrust" "workspace-exclude"))
               (live?))
      (unless (focused?)
        (set! previous (current))
        (editor-switch-action! scratch (Action/Replace)))
      (leave!))))

;; Helix handles repeat-insert before consulting normal-mode keymaps.
;; This transparent event filter leaves rendering and all other input to Helix.
(define (listen-for-dot!)
  (define (handle id event)
    (cond [(or (not (live?)) (not (= (doc-id->usize id) (doc-id->usize scratch))))
           ui.event-result/ignore-and-close]
          [(and (equal? (ui.key-event-char event) #\.)
                (= (ui.key-event-modifier event) 0)
                (focused?) (equal? (editor-mode) 'normal))
           (tree-hidden)
           ui.event-result/consume]
          [else ui.event-result/ignore]))
  (push-component!
   (ui.new-component! label scratch (lambda (id area buffer) #f)
                      (hash "handle_event" handle))))
