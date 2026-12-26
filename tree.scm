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
          (o "open_below") (O "open_above")
          (r ":tree-refresh") (q ":tree-quit")))

(define scratch #f)
(define previous #f)
(define root #f)
(define expanded (hash))
(define hidden? #t)
(define cache (hash))
(define rows '())
(define expected "")
(define pending #f)

(define (current) (editor->doc-id (editor-focus)))
(define (live?) (and scratch (editor-doc-exists? scratch) (not (editor-document->path scratch))))
(define (focused?) (and (live?) (= (doc-id->usize scratch) (doc-id->usize (current)))))
(define (rope) (editor->text scratch))
(define (index) (text.rope-char->line (rope) (cursor-position)))
(define (report err) (set-error! (string-append "tree: " (display-name (error-object-message err)))))

(define (select-row! i)
  (define pos (text.rope-line->char (rope) i))
  (set-current-selection-object! (range->selection (range pos pos))))

(define (replace-text! content)
  (when (focused?)
    (define size (text.rope-len-chars (rope)))
    (unless (equal? content (text.rope->string (rope)))
      (if (= size 0)
          (insert_string content)
          (begin
            (set-current-selection-object! (range->selection (range 0 size)))
            (replace-selection-with content))))))

(define (paint! i)
  (replace-text! expected)
  (select-row! i))

(define (begin-create! i below?)
  (define d (start-draft rows i below?))
  (define pos (string-length (draft-prefix d)))
  (replace-text! (string-append (draft-prefix d) (draft-suffix d)))
  (set! pending d)
  (set-current-selection-object! (range->selection (range pos pos))))

(define (cancel-create!)
  (define i (draft-index pending))
  (set! pending #f)
  (paint! i))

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

(define (save-draft! d)
  (define item (draft-entry d (text.rope->string (rope))))
  (create-entry! root item)
  (set! pending #f)
  (when (starts-with? (entry-name item) ".") (set! hidden? #t))
  (refresh! (entry-path item) (draft-index d))
  (set-status! (string-append "Created " (entry-name item))))

(define (confirm! input)
  (with-handler report
    (cond [(member input '("w!" "write!")) (save-draft! pending)]
          [(equal? input "q") (cancel-create!)]
          [else (set-error! "tree: use :w! to create or q to cancel")])))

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
           (listen-for-tree-keys!))])
  (when (focused?)
    (set! pending #f)
    (define i (if (null? rows) 0 (index)))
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
        (cond [pending
               (if (eq? action 'quit)
                   (cancel-create!)
                   (set-status! "tree: use :w! to create or q to cancel"))]
              [(stale? expected (text.rope->string (rope)))
               (paint! (restore-index rows #f i))
               (set-status! "tree: discarded transient edits; action cancelled")]
              [else (act action i (row-at rows i))])))))

(define (tree-enter) (dispatch 'enter))
(define (tree-toggle) (dispatch 'toggle))
(define (tree-left) (dispatch 'left))
(define (tree-right) (dispatch 'right))
(define (tree-hidden) (dispatch 'hidden))
(define (tree-refresh) (dispatch 'refresh))
(define (tree-quit) (dispatch 'quit))

;; Let native o/O enter insert mode. Accept exactly one inserted blank line
;; and verify every original row before assigning a destination.
(define (after-open! below?)
  (define at (index))
  (define lines (split-many (text.rope->string (rope)) "\n"))
  (with-handler
   (lambda (err)
     (normal_mode)
     (set! pending #f)
     (paint! (restore-index rows #f at))
     (report err))
   (begin
     (unless (and (not pending)
                  (= (length lines) (+ 1 (length rows)))
                  (equal? (trim (list-ref lines at)) "")
                  (equal? (append (take lines at) (drop lines (+ at 1))) (map row-label rows)))
       (error "Create one entry at a time"))
     (begin-create! (if below? (- at 1) at) below?))))

;; Refreshing the configuration destroys Steel's document handles and keymaps.
;; Retire our scratch first so it cannot become an orphaned modified buffer.
(register-hook 'post-command
  (lambda (name)
    (when (and (member name '("open_below" "open_above")) (focused?))
      (after-open! (equal? name "open_below")))
    (when (and (member name '("config-reload" "workspace-trust" "workspace-untrust" "workspace-exclude"))
               (live?))
      (unless (focused?)
        (set! previous (current))
        (editor-switch-action! scratch (Action/Replace)))
      (leave!))))

;; Helix handles repeat-insert before consulting normal-mode keymaps.
;; While editing a new entry, read the confirmation synchronously. Pushing
;; an asynchronous prompt here can let fast keystrokes reach the editor.
(define (listen-for-tree-keys!)
  (define input #f)
  (define (show! value)
    (set! input value)
    (set-status! (if input (string-append ":" input) "")))
  (define (read-key! event)
    (define ch (ui.key-event-char event))
    (cond [(ui.key-event-escape? event) (show! #f)]
          [(ui.key-event-enter? event)
           (define command input)
           (show! #f)
           (confirm! command)]
          [(ui.key-event-backspace? event)
           (show! (and (> (string-length input) 0)
                       (substring input 0 (- (string-length input) 1))))]
          [ch (show! (string-append input (string ch)))]
          [else (show! #f)]))
  (define (handle id event)
    (cond [(or (not (live?)) (not (= (doc-id->usize id) (doc-id->usize scratch))))
           ui.event-result/ignore-and-close]
          [(not (and (focused?) (equal? (editor-mode) 'normal)))
           (set! input #f)
           ui.event-result/ignore]
          [(not (ui.key-event? event)) ui.event-result/ignore]
          [(and pending input) (read-key! event) ui.event-result/consume]
          [(and pending (equal? (ui.key-event-char event) #\:))
           (show! "")
           ui.event-result/consume]
          [(and (equal? (ui.key-event-char event) #\.)
                (= (ui.key-event-modifier event) 0))
           (tree-hidden)
           ui.event-result/consume]
          [else ui.event-result/ignore]))
  (push-component!
   (ui.new-component! label scratch (lambda (id area buffer) #f)
                      (hash "handle_event" handle))))
