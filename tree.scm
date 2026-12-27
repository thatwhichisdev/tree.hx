(require (prefix-in ui. "helix/components.scm"))
(require "helix/editor.scm")
(require "helix/keymaps.scm")
(require "helix/misc.scm")
(require "helix/static.scm")
(require (prefix-in hx. "helix/commands.scm"))
(require (only-in "helix/configuration.scm" define-language))
(require-builtin helix/core/text as text.)
(require "helix-file-watcher/helix-file-watcher.scm")
(require "tree/model.scm")
(require "tree/fs.scm")

(provide tree tree-enter tree-toggle tree-left tree-right tree-hidden tree-refresh tree-quit)

(define-language "tree-hx" (scope "source.tree-hx") (grammar "diff") (file-types '()))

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
(define git #f)
(define removed (hash))
(define rows '())
(define expected "")
(define pending #f)
(define prompt #f)
(define watcher #f)
(struct listing (stamp entries))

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
  (define d (start-draft rows i below? git))
  (define pos (string-length (draft-prefix d)))
  (replace-text! (string-append (draft-prefix d) (draft-suffix d)))
  (set! pending d)
  (set-current-selection-object! (range->selection (range pos pos))))

(define (pending-index)
  (if (deletion? pending) (deletion-index pending) (draft-index pending)))

(define (cancel-draft!)
  (define i (pending-index))
  (set! pending #f)
  (paint! i))

;; The native watcher only forwards Modify events. Track directory timestamps
;; before reading each listing so a concurrent create or removal is caught.
(define (stamp dir)
  (with-handler (lambda (_) #f) (fs-metadata-modified (file-metadata dir))))

(define (listing-changed?)
  (let loop ([dirs (hash-keys->list cache)])
    (and (not (null? dirs))
         (or (not (equal? (listing-stamp (hash-get cache (car dirs))) (stamp (car dirs))))
             (loop (cdr dirs))))))

(define (redraw! path i)
  ;; Keep listings only while visible. Reopening a branch reads it afresh.
  (define next (hash))
  (define (read-visible dir)
    (define current-listing
      (if (hash-contains? cache dir)
          (hash-get cache dir)
          (listing (stamp dir) (with-handler (lambda (err) (report err) #f) (read-entries dir)))))
    (set! next (hash-insert next dir current-listing))
    (listing-entries current-listing))
  (set! rows (flatten-tree root expanded hidden? read-visible git removed))
  (set! cache next)
  (set! expected (render rows))
  (paint! (restore-index rows path i)))

(define (refresh! path i)
  (set! cache (hash))
  (redraw! path i))

(define (refresh-changed!)
  (define i (if pending (pending-index) (index)))
  (define here (row-at rows i))
  (when (or pending (stale? expected (text.rope->string (rope))))
    (when pending (set-status! "tree: discarded draft after filesystem change"))
    (set! pending #f)
    (set! prompt #f)
    (normal_mode))
  (refresh! (and here (row-path here)) i))

;; Own the recursive watch independently of spawn-watcher's open-file queue.
;; A delayed callback runs on Helix's editor thread and coalesces bursts.
(define (start-watch!)
  (define pair (watch-files root))
  (define directory root)
  (define job #f)
  (define ticks 0)
  (define dirty? #f)
  ;; Git can change without a directory event. Never run a subprocess on
  ;; the editor thread or apply its result over a draft or transient edit.
  (define (poll-git!)
    (when (and job (thread-finished? job) (not pending)
               (not (stale? expected (text.rope->string (rope)))))
      (define status (thread-join! job))
      (set! job #f)
      (unless (equal? status git)
        (define i (index))
        (define here (row-at rows i))
        (set! git status)
        (redraw! (and here (row-path here)) i)))
    (when (not job)
      (if (> ticks 0)
          (set! ticks (- ticks 1))
          (begin
            (set! job (spawn-native-thread (lambda () (read-git directory))))
            (set! ticks 7)))))
  (define (poll!)
    (when (eq? watcher pair)
      (if (live?)
          (begin
            (enqueue-thread-local-callback-with-delay 250 poll!)
            (with-handler report
              (unless (empty? (drain-event-paths! (list-ref pair 1))) (set! dirty? #t))
              (when (and (focused?)
                         (or dirty? (listing-changed?)))
                (set! dirty? #f)
                (refresh-changed!))
              (when (focused?) (poll-git!))))
          (set! watcher #f))))
  (set! watcher pair)
  (poll-git!)
  (enqueue-thread-local-callback-with-delay 250 poll!))

(define (save-draft! d)
  (define item (draft-entry d (text.rope->string (rope))))
  (create-entry! root item)
  (set! pending #f)
  (when (starts-with? (entry-name item) ".") (set! hidden? #t))
  (refresh! (entry-path item) (draft-index d))
  (set-status! (string-append "Created " (entry-name item))))

(define (save-delete! d)
  (define here (deletion-row d))
  (unless (equal? (deletion-text d) (text.rope->string (rope)))
    (error "Only delete one whole line"))
  (when (listing-changed?) (error "Directory changed, refresh the tree"))
  (set! removed (delete-entry! root here removed))
  (set! pending #f)
  (refresh! (row-path here) (deletion-index d))
  (set-status! (string-append "Deleted " (display-name (row-path here)))))

(define (confirm! input)
  (with-handler report
    (cond [(and (deletion? pending) (member input '("w" "write" "w!" "write!")))
           (save-delete! pending)]
          [(member input '("w!" "write!")) (save-draft! pending)]
          [(equal? input "q") (cancel-draft!)]
          [else (set-error! (draft-help))])))

(define (leave!)
  (when (focused?)
    (set! watcher #f)
    (set! removed (hash))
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
    (set! watcher #f)
    (set! git #f)
    (set! root cwd)
    (set! expanded (hash))
    (set! rows '()))
  (unless (and (live?) watcher) (set! removed (hash)))
  (cond [(live?) (unless (focused?) (editor-switch-action! scratch (Action/Replace)))]
        [else
         (hx.new)
         (unless (= (doc-id->usize before) (doc-id->usize (current)))
           (set! scratch (current))
           (set-scratch-buffer-name! "*tree*")
           (hx.set-language "tree-hx")
           (*reverse-buffer-map-insert* (doc-id->usize scratch) label)
           (listen-for-tree-keys!))])
  (when (focused?)
    (unless watcher (start-watch!))
    (set! pending #f)
    (set! prompt #f)
    (define i (if (null? rows) 0 (index)))
    (define here (row-at rows i))
    (refresh! (and here (row-path here)) i)))

(define (act action i here)
  (define p (and here (row-path here)))
  (define dir? (and p (member (row-kind here) '(dir deleted-dir))))
  (define open? (and dir? (hash-contains? expanded p)))
  (define (toggle!)
    (when (and (not open?) (eq? (row-kind here) 'dir)) (check-path root p 'dir))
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
                   (cancel-draft!)
                   (set-status! (draft-help)))]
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

(define (draft-help)
  (if (deletion? pending)
      (let ([here (deletion-row pending)])
        (string-append "tree: :w to delete " (if (eq? (row-kind here) 'dir) "recursively " "")
                       (display-name (row-path here)) " or q to cancel"))
      "tree: use :w! to create or q to cancel"))

(define (begin-delete!)
  (define selection (current-selection-object))
  (define span (selection->primary-range selection))
  (define from (range->from span))
  (unless (and (= (length (selection->ranges selection)) 1)
               (not (stale? expected (text.rope->string (rope)))))
    (error "Select one line in an unchanged tree"))
  (define d (start-delete rows (text.rope-char->line (rope) from)
                          expected from (range->to span)))
  (delete_selection)
  (set! pending d)
  (set-status! (draft-help)))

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
;; Start deletion and read confirmations synchronously. Pushing
;; an asynchronous prompt here can let fast keystrokes reach the editor.
(define (listen-for-tree-keys!)
  (define (show! value)
    (set! prompt value)
    (set-status! (if prompt (string-append ":" prompt) "")))
  (define (read-key! event)
    (define ch (ui.key-event-char event))
    (cond [(ui.key-event-escape? event) (show! #f)]
          [(ui.key-event-enter? event)
           (define command prompt)
           (show! #f)
           (confirm! command)]
          [(ui.key-event-backspace? event)
           (show! (and (> (string-length prompt) 0)
                       (substring prompt 0 (- (string-length prompt) 1))))]
          [ch (show! (string-append prompt (string ch)))]
          [else (show! #f)]))
  (define (handle id event)
    (cond [(or (not (live?)) (not (= (doc-id->usize id) (doc-id->usize scratch))))
           ui.event-result/ignore-and-close]
          [(and (focused?) (not pending) (ui.key-event? event)
                (member (editor-mode) '(normal select))
                (equal? (ui.key-event-char event) #\d)
                (= (ui.key-event-modifier event) 0))
           (with-handler report (begin-delete!))
           ui.event-result/consume]
          [(not (and (focused?) (equal? (editor-mode) 'normal)))
           (set! prompt #f)
           ui.event-result/ignore]
          [(not (ui.key-event? event)) ui.event-result/ignore]
          [(and pending prompt) (read-key! event) ui.event-result/consume]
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
