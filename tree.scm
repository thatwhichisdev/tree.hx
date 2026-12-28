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

(provide tree tree-enter tree-toggle tree-left tree-right tree-hidden tree-refresh tree-rename tree-move tree-quit)

(define-language "tree-hx" (scope "source.tree-hx") (grammar "diff") (file-types '()))

;; Buffer labels share a namespace with file extensions. A slash excludes collisions.
(define label "tree.hx/scratch")
(define (install-keys!)
  ;; A local Space prefix consumes the whole sequence. Keep the user's other keys.
  (keymap (buffer label (inherit-from (deep-copy-global-keybindings)))
    (normal (ret ":tree-enter") (tab ":tree-toggle")
            (h ":tree-left") (l ":tree-right")
            (o "open_below") (O "open_above")
            (space (r ":tree-rename") (m ":tree-move"))
            (r ":tree-refresh") (q ":tree-quit"))))

(define scratch #f)
(define previous #f)
(define root #f)
(define expanded (hash))
(define hidden? #t)
(define cache (hash))
(define git #f)
(define worktree #f)
(define generation 0)
(define git-due? #t)
(define review #f)
(define busy #f)
(define edit-index 0)
(define cold (hash))
(define rows '())
(define expected "")
(define pending #f)
(define prompt #f)
(define watcher #f)
(struct cached (stamp data))
(struct renaming (index row left right move? identity))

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


(define (editable!)
  (unless worktree (set! worktree (discover-worktree root)))
  (unless worktree (error "Read-only explorer outside a Git worktree")))

(define (request-status!)
  (set! generation (+ generation 1))
  (set! git-due? #t))

;; The native watcher only forwards Modify events. Track directory timestamps
;; before reading each listing so a concurrent create or removal is caught.
(define (stamp dir)
  (with-handler (lambda (_) #f) (fs-metadata-modified (file-metadata dir))))


(define (read-visible dir)
  (unless (hash-contains? cache dir)
    (define time (stamp dir))
    (define old (and (hash-contains? cold dir) (hash-get cold dir)))
    (define data
      (if (and time old (equal? time (cached-stamp old)) (cached-data old))
          old
          (cached time (with-handler (lambda (err) (report err) #f)
                         (prepare-listing (read-entries dir))))))
    (set! cold (hash-remove cold dir))
    (set! cache (hash-insert cache dir data)))
  (cached-data (hash-get cache dir)))

(define (retire-branch! path)
  (for-each
   (lambda (dir)
     (when (under? dir path)
       (when (>= (length (hash-keys->list cold)) 32) (set! cold (hash)))
       (set! cold (hash-insert cold dir (hash-get cache dir)))
       (set! cache (hash-remove cache dir))))
   (hash-keys->list cache)))

(define (repaint! i)
  (set! expected (render rows))
  (paint! i))

(define (redraw! path i)
  ;; Discard unreachable listings without evicting other expanded branches
  ;; when the root changes by a single entry.
  (define visible (hash))
  (define (visit dir)
    (define data (read-visible dir))
    (set! visible (hash-insert visible dir (hash-get cache dir)))
    data)
  (set! rows (flatten-tree root expanded hidden? visit git))
  (set! cache visible)
  (repaint! (restore-index rows path i)))

(define (refresh! path i)
  (set! cache (hash))
  (set! cold (hash))
  (request-status!)
  (redraw! path i))

(define (visible-groups snapshot)
  (map (lambda (dir)
         (define data (cached-data (hash-get snapshot dir)))
         (cons dir (if data (map entry-path (listing-items data)) '())))
       (hash-keys->list snapshot)))

;; Hold invalidations while a sketch is open. A worker owns only immutable
;; snapshots. The watcher token and generation exclude obsolete results.
(define (start-watch!)
  (define pair (watch-files root))
  (define directory root)
  (define job #f)
  (define ticket 0)
  (define ticks 0)
  (define dirs '())
  (define dirty (hash))
  (define was-focused? #f)
  (define (mark! dir)
    (when (hash-contains? cache dir) (set! dirty (hash-insert dirty dir #t))))
  (define (poll-git!)
    (when (and job (thread-finished? job))
      (define finished job)
      (set! job #f)
      (define result (thread-join! finished))
      (when (= ticket generation)
        (define status (cadr result))
        (define repo (car result))
        (define changed? (not (equal? worktree repo)))
        (set! worktree repo)
        (when (or changed? (and status (not (equal? git status))))
          (define i (index))
          (define here (row-at rows i))
          (set! git status)
          (redraw! (and here (row-path here)) i))
        (when (and repo (not status)) (set-status! "tree: Git status unavailable"))))
    (when (and (not job) (or git-due? (<= ticks 0)))
      (define snapshot cache)
      (set! ticket generation)
      (set! git-due? #f)
      (set! ticks 20)
      (set! job (spawn-native-thread
                 (lambda ()
                   (define repo (discover-worktree directory))
                   (list repo (and repo (read-git directory repo (visible-groups snapshot))))))))
    (set! ticks (- ticks 1)))
  (define (poll!)
    (when (and (eq? watcher pair) (live?))
      (enqueue-thread-local-callback-with-delay 250 poll!)
      (with-handler report
        (define events (or (drain-event-paths! (list-ref pair 1)) '()))
        (unless (null? events)
          (set! git-due? #t)
          (for-each (lambda (path)
                      (mark! (parent-name path))
                      (mark! path)) events))
        (when (and (focused?) (not was-focused?)) (set! git-due? #t))
        (set! was-focused? (focused?))
        (when (and was-focused? (not pending) (not busy)
                   (equal? (rope) expected))
          (when (null? dirs) (set! dirs (hash-keys->list cache)))
          (let scan ([budget 32])
            (when (and (> budget 0) (pair? dirs))
              (define dir (car dirs))
              (set! dirs (cdr dirs))
              (when (and (hash-contains? cache dir)
                         (not (equal? (cached-stamp (hash-get cache dir)) (stamp dir))))
                (mark! dir))
              (scan (- budget 1))))
          (unless (null? (hash-keys->list dirty))
            (define i (index))
            (define here (row-at rows i))
            (define changed? #f)
            (for-each
             (lambda (dir)
               (when (and (hash-contains? cache dir)
                          (not (equal? (cached-stamp (hash-get cache dir)) (stamp dir))))
                 (set! cache (hash-remove cache dir))
                 (set! cold (hash-remove cold dir))
                 (set! changed? #t)))
             (hash-keys->list dirty))
            (set! dirty (hash))
            (when changed?
              (request-status!)
              (redraw! (and here (row-path here)) i)))
          (poll-git!)))))
  (set! watcher pair)
  (enqueue-thread-local-callback-with-delay 1 poll!))

(define (open-paths) (map editor-document->path (editor-all-documents)))

(define (draft-help)
  (if (sketch? pending)
      (string-append "tree: +" (number->string (sketch-count pending))
                     " -" (number->string (length (sketch-deletes pending)))
                     "  :w review, q cancel")
      "tree: finish the current operation"))

(define (cancel-draft!)
  (define here (row-at rows edit-index))
  (set! pending #f)
  (set! prompt #f)
  (set! review #f)
  (refresh! (and here (row-path here)) edit-index)
  (set-status! "Draft canceled"))

(define (current-sketch lines)
  (editable!)
  (unless pending (set! edit-index (index)))
  (sync-sketch (or pending (sketch rows '())) lines))

(define (show-sketch! s i)
  (set! pending s)
  (set! review #f)
  (replace-text! (render (sketch-rows s)))
  (select-row! (min i (- (length (sketch-rows s)) 1)))
  (set-status! (draft-help)))

(define (begin-delete!)
  (define selection (current-selection-object))
  (define span (selection->primary-range selection))
  (define from (range->from span))
  (define i (text.rope-char->line (rope) from))
  (define s (current-sketch (split-many (text.rope->string (rope)) "\n")))
  (define here (list-ref (sketch-rows s) i))
  (define end (+ from (string-length (row-label here))))
  (unless (and (= (length (selection->ranges selection)) 1)
               (= from (text.rope-line->char (rope) i))
               (= (range->to span) (min (+ end 1) (text.rope-len-chars (rope)))))
    (error "Select one whole line with x"))
  (define identity (and (row-path here) (fingerprint (row-path here))))
  (define next (delete-row s i identity))
  (if (and (= (sketch-count next) 0) (null? (sketch-deletes next)))
      (cancel-draft!)
      (show-sketch! next i)))

;; Native o/O has inserted one line. Verify the rest before assigning a
;; parent. A malformed edit never becomes an implicit deletion.
(define (after-open! below?)
  (define at (index))
  (define lines (split-many (text.rope->string (rope)) "\n"))
  (define before (append (take lines at) (drop lines (+ at 1))))
  (with-handler
   (lambda (err)
     (normal_mode)
     (replace-text! (string-join before "\n"))
     (select-row! (max 0 (min (- (length before) 1) (if below? (- at 1) at))))
     (report err))
   (begin
     (unless (equal? (trim (list-ref lines at)) "") (error "Expected an empty line"))
     (define s (current-sketch before))
     (define i (if below? (- at 1) at))
     (define here (list-ref (sketch-rows s) i))
     (unless pending (set! edit-index i))
     (define next (insert-slot s i below?))
     (define target (if (eq? (row-kind here) 'message) i at))
     (show-sketch! next target)
     (define pos (+ (text.rope-line->char (rope) target)
                    (string-length (row-label (list-ref (sketch-rows next) target)))))
     (set-current-selection-object! (range->selection (range pos pos))))))

(define (review-text plan)
  (define (describe op)
    (define path (operation-path op))
    (string-append (if (eq? (operation-action op) 'create) "+  " "-  ")
                   (display-name (substring path (+ 1 (string-length root)) (string-length path)))
                   (if (eq? (operation-kind op) 'dir) "/" "")))
  (string-join (map describe plan) "\n"))

;; Keep exactly one outstanding prepare or apply. Rejoin on the editor
;; thread and defer painting while another document has focus.
(define (run-batch! applying?)
  (define directory root)
  (define repo worktree)
  (define s pending)
  (define documents (open-paths))
  (define plan review)
  (define token scratch)
  (define job
    (spawn-native-thread
     (lambda ()
       (with-handler (lambda (err) (list #f (error-object-message err)))
         (if applying?
             (apply-batch directory repo s documents plan)
             (list (prepare-batch directory repo s documents) #f))))))
  (define (finish!)
    (when (eq? job busy)
      (cond [(or (not (thread-finished? job)) (and (live?) (not (focused?))))
             (enqueue-thread-local-callback-with-delay 25 finish!)]
            [else
             (set! busy #f)
             (with-handler report
               (define result (thread-join! job))
               (when (and (live?) (equal? scratch token) (eq? pending s))
                 (define value (car result))
                 (define failure (cadr result))
                 (cond [(not value) (error failure)]
                       [applying? (finish-write! plan value failure)]
                       [(null? value) (cancel-draft!)]
                       [else
                        (set! review value)
                        (replace-text! (review-text value))
                        (select-row! 0)
                        (set-status! (string-append "Review " (number->string (length value))
                                                    " operations: y apply, Esc edit"))])))])))
  (set! busy job)
  (set-status! (if applying? "Applying changes…" "Checking paths…"))
  (enqueue-thread-local-callback-with-delay 25 finish!))

(define (finish-write! plan done failure)
  (define n (length done))
  (set! review #f)
  (request-status!)
  (for-each (lambda (op)
              (define parent (parent-name (operation-path op)))
              (set! cache (hash-remove cache parent))
              (set! cold (hash-remove cold parent))
              (when (eq? (operation-kind op) 'dir)
                (set! cache (hash-remove cache (operation-path op)))
                (set! cold (hash-remove cold (operation-path op)))))
            plan)
  (cond [failure
         (define remaining (drop plan n))
         (define next (remaining-sketch pending done))
         (show-sketch! next edit-index)
         (set-error! (string-append (number->string n) " applied, "
                                    (number->string (length remaining)) " pending. "
                                    (display-name failure)))]
        [else
         (define path (operation-path (car plan)))
         (set! pending #f)
         (for-each (lambda (op)
                     (when (and (eq? (operation-action op) 'create)
                                (string-contains? (operation-path op) "/."))
                       (set! hidden? #t))) plan)
         (redraw! path edit-index)
         (set-status! (string-append "Applied " (number->string n) " operations"))]))

(define (confirm! input)
  (with-handler report
    (cond [(member input '("w" "write" "w!" "write!"))
           (set! pending (current-sketch (split-many (text.rope->string (rope)) "\n")))
           (run-batch! #f)]
          [(equal? input "q") (cancel-draft!)]
          [else (set-error! (draft-help))])))

(define (rename-prompt d)
  (string-append (if (renaming-move? d) "Move to directory: " "Rename: ")
                 (display-name (renaming-left d)) "▏" (display-name (renaming-right d))))

(define (show-rename! i here left right move? identity)
  (set! pending (renaming i here left right move? identity))
  (set-status! (rename-prompt pending)))

(define (rename-error err)
  (if (renaming? pending)
      (set-error! (string-append (rename-prompt pending) "  "
                                 (display-name (error-object-message err))))
      (report err)))

(define (begin-rename! i here move?)
  (editable!)
  (define name (rename-name here))
  (check-unopened (row-path here) (open-paths))
  (set! edit-index i)
  (show-rename! i here (if move? "" name) "" move? (fingerprint (row-path here))))

(define (move-target here name)
  (unless (or (equal? name ".")
              (and (not (starts-with? name "/"))
                   (empty? (filter (lambda (part) (not (valid-name? part))) (split-many name "/")))))
    (error "Enter an existing root-relative directory or ."))
  (string-append root "/" (if (equal? name ".") "" (string-append name "/")) (rename-name here)))

(define (save-rename! i here name)
  (define move? (renaming-move? pending))
  (define target (if move? (move-target here name) (rename-target here name)))
  (define old (row-path here))
  (cond [(or (not target) (equal? old target)) (set! pending #f) (set-status! "")]
        [else
         (verify-worktree root worktree)
         (check-path root old (row-kind here))
         (check-path root (parent-name target) 'dir)
         (check-scope root worktree old)
         (check-scope root worktree target)
         (unless (equal? (renaming-identity pending) (fingerprint old))
           (error "Source changed"))
         (define documents (open-paths))
         (check-unopened old documents)
         (check-unopened target documents)
         (if move? (move-entry! root here target) (rename-entry! root here target))
         (set! pending #f)
         (when (eq? (row-kind here) 'dir)
           (set! expanded (rename-expanded expanded old target)))
         (let reveal ([p (parent-name target)])
           (unless (equal? root p)
             (set! expanded (hash-insert expanded p #t))
             (reveal (parent-name p))))
         (when (string-contains? target "/.") (set! hidden? #t))
         (refresh! target i)
         (set-status! (string-append (if move? "Moved to " "Renamed to ") (display-name name)))]))

;; The active prompt handles input without editing the scratch document.
(define (rename-key! d event)
  (define i (renaming-index d))
  (define here (renaming-row d))
  (define left (renaming-left d))
  (define right (renaming-right d))
  (define n (string-length left))
  (define m (string-length right))
  (define (show! l r) (show-rename! i here l r (renaming-move? d) (renaming-identity d)))
  (define (insert! s) (show! (string-append left s) right))
  (cond [(ui.paste-event? event) (insert! (ui.paste-event-string event))]
        [(ui.key-event-escape? event) (set! pending #f) (set-status! "")]
        [(ui.key-event-enter? event) (save-rename! i here (string-append left right))]
        [(ui.key-event-home? event) (show! "" (string-append left right))]
        [(ui.key-event-end? event) (show! (string-append left right) "")]
        [(and (> n 0) (or (ui.key-event-left? event) (ui.key-event-backspace? event)))
         (show! (substring left 0 (- n 1))
                (if (ui.key-event-left? event)
                    (string-append (substring left (- n 1) n) right) right))]
        [(and (> m 0) (or (ui.key-event-right? event) (ui.key-event-delete? event)))
         (show! (if (ui.key-event-right? event)
                    (string-append left (substring right 0 1)) left)
                (substring right 1 m))]
        [(and (equal? (ui.key-event-char event) #\u)
              (= (ui.key-event-modifier event) ui.key-modifier-ctrl))
         (show! "" right)]
        [(and (ui.key-event-char event)
              (member (ui.key-event-modifier event) (list 0 ui.key-modifier-shift)))
         (insert! (string (ui.key-event-char event)))]))

(define (leave!)
  (when (focused?)
    (set! watcher #f)
    (set! pending #f)
    (set! review #f)
    (set! prompt #f)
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
  (when (and busy (not (live?))) (error "Waiting for the previous tree operation"))
  (when (and (live?) (or pending busy) (not (equal? root cwd)))
    (error "Finish the current tree operation first"))
  (when (or (not (live?)) (not (equal? root cwd)))
    (set! pending #f)
    (set! review #f)
    (set! worktree #f)
    (set! prompt #f)
    (set! watcher #f)
    (set! git #f)
    (set! root cwd)
    (set! expanded (hash))
    (set! rows '()))
  (cond [(live?) (unless (focused?) (editor-switch-action! scratch (Action/Replace)))]
        [else
         (hx.new)
         (unless (= (doc-id->usize before) (doc-id->usize (current)))
           (set! scratch (current))
           (set-scratch-buffer-name! "*tree*")
           (hx.set-language "tree-hx")
           (install-keys!)
           (*reverse-buffer-map-insert* (doc-id->usize scratch) label)
           (listen-for-tree-keys!))])
  (when (and (focused?) (not pending) (not busy))
    (unless watcher (start-watch!))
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
    (when open? (retire-branch! p))
    (set! rows (toggle-rows rows i expanded hidden? read-visible git))
    (request-status!)
    (repaint! i))
  (cond [(eq? action 'quit) (leave!)]
        [(eq? action 'refresh) (refresh! p i)]
        [(eq? action 'hidden) (set! hidden? (not hidden?)) (redraw! p i)]
        [(member action '(rename move)) (begin-rename! i here (eq? action 'move))]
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
        (cond [busy (set-status! "Please wait for the current batch")]
              [pending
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
(define (tree-rename) (dispatch 'rename))
(define (tree-quit) (dispatch 'quit))

(define (tree-move) (dispatch 'move))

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
          [(not (focused?)) ui.event-result/ignore]
          [busy ui.event-result/consume]
          [review
           (cond [(and (ui.key-event? event) (ui.key-event-escape? event))
                  (show-sketch! pending edit-index)]
                 [(and (ui.key-event? event) (= (ui.key-event-modifier event) 0)
                       (equal? (ui.key-event-char event) #\y))
                  (with-handler report
                    (unless (equal? (text.rope->string (rope)) (review-text review))
                      (error "Review changed, press Esc"))
                    (run-batch! #t))]
                 [(and (ui.key-event? event) (member (ui.key-event-char event) '(#\h #\l)))
                  (define line-start (text.rope-line->char (rope) (index)))
                  (define line-end
                    (if (= (+ (index) 1) (length review))
                        (- (text.rope-len-chars (rope)) 1)
                        (- (text.rope-line->char (rope) (+ (index) 1)) 2)))
                  (define step (if (equal? (ui.key-event-char event) #\l) 1 -1))
                  (define pos (max line-start (min line-end (+ (cursor-position) step))))
                  (set-current-selection-object! (range->selection (range pos pos)))]
                 [(and (ui.key-event? event) (equal? (ui.key-event-char event) #\j))
                  (select-row! (min (+ (index) 1) (- (length review) 1)))]
                 [(and (ui.key-event? event) (equal? (ui.key-event-char event) #\k))
                  (select-row! (max 0 (- (index) 1)))])
           ui.event-result/consume]
          [(and (not prompt) (not (renaming? pending)) (ui.key-event? event)
                (member (editor-mode) '(normal select))
                (equal? (ui.key-event-char event) #\d)
                (= (ui.key-event-modifier event) 0))
           (with-handler report (begin-delete!))
           ui.event-result/consume]
          [(not (and (focused?) (equal? (editor-mode) 'normal)))
           (when (renaming? pending) (set! pending #f))
           (set! prompt #f)
           ui.event-result/ignore]
          [(and (renaming? pending) (or (ui.key-event? event) (ui.paste-event? event)))
           (with-handler rename-error (rename-key! pending event))
           ui.event-result/consume]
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
