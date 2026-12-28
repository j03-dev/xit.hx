(require-builtin helix/core/keymaps as helix.keymaps.)
(require-builtin helix/core/text as text.)
(require "helix/editor.scm")
(require "helix/misc.scm")
(require "helix/static.scm")
(require "helix/ext.scm")
(require "helix/keymaps.scm")
(require (prefix-in helix. "helix/commands.scm"))
(require "xit/xit/state.scm")
(require "xit/xit-core.scm")

(provide refresh-git-buffer!
  open-git-for-dir
  current-buffer-target
  xit-unique-lines
  current-selection-line-numbers
  targets-for-lines
  current-selection-targets)

(define *xit-status-snapshot* #false)
(define *xit-status-rendered-dir* #false)
(define *xit-status-diff-cache* (box (hash)))
(define *xit-status-refresh-busy?* #false)
(define *xit-status-refresh-pending?* #false)
(define *xit-status-refresh-pending-force?* #false)
(define *xit-status-refresh-pending-target* #false)
(define *xit-status-refresh-generation* 0)
(define *xit-status-refresh-completed-generation* -1)
(define *xit-status-refresh-current-callback* #false)
(define *xit-status-refresh-pending-callback* #false)

;; Render an already-built repository snapshot. This does no Git work for
;; status/commits/graph; only newly expanded file diffs are fetched and cached.
(define (render-status-snapshot! dir snapshot target-line)
  (set! *xit-status-rendered-dir* dir)
  (let* ([head-info (hash-ref snapshot 'head)]
         [entries (hash-ref snapshot 'entries)]
         [commits (hash-ref snapshot 'commits)]
         [graph-lines (hash-ref snapshot 'graph-lines)]
         [merge-info (hash-ref snapshot 'merge-info)]
         [text-buf (format-status-buffer dir head-info entries commits
                    (xit-state-ref 'show-help)
                    (xit-state-ref 'expanded-paths)
                    graph-lines
                    merge-info
                    *xit-status-diff-cache*
                    (hash-try-get snapshot 'graph-loading?))]
         [lines (split-many text-buf "\n")]
         [cur-line (or target-line (get-current-line-number))]
         [safe-line (max 0 (min cur-line (- (length lines) 1)))])
    (xit-state-set! 'original-sections
      (hash 'staged (map cdr (hash-ref entries 'staged))
        'unstaged
        (map cdr (hash-ref entries 'unstaged))
        'untracked
        (hash-ref entries 'untracked)
        'unmerged
        (map cdr (hash-ref entries 'unmerged))))
    (select_all)
    (replace-selection-with text-buf)
    (collapse_selection)
    (helix.goto-line (+ safe-line 1))))

;; Fast first paint: render status entries immediately while the full commit
;; graph is still being loaded in the worker thread.
(define (status-apply-partial! generation doc-id dir snapshot target-box)
  (when (and (= generation *xit-status-refresh-generation*)
         (not (= generation *xit-status-refresh-completed-generation*))
         (git-buffer-alive?)
         (equal? doc-id (xit-state-ref 'doc-id))
         (string=? dir (xit-state-ref 'dir)))
    (set! *xit-status-snapshot* snapshot)
    (set! *xit-status-diff-cache* (box (hash)))
    (let ([target-line (unbox target-box)])
      (set-box! target-box #false)
      (xit-with-doc-focus doc-id
        (lambda ()
          (render-status-snapshot! dir snapshot target-line))))))

(define (status-apply-snapshot! generation doc-id dir snapshot target-box)
  (when (and (= generation *xit-status-refresh-generation*)
         (git-buffer-alive?)
         (equal? doc-id (xit-state-ref 'doc-id))
         (string=? dir (xit-state-ref 'dir)))
    (set! *xit-status-refresh-completed-generation* generation)
    (set! *xit-status-snapshot* snapshot)
    ;; A full refresh may reflect changed file contents, so expanded diffs are
    ;; recomputed on the next render. Fold/unfold reuses this cache.
    (set! *xit-status-diff-cache* (box (hash)))
    (let ([target-line (unbox target-box)])
      (set-box! target-box #false)
      (xit-with-doc-focus doc-id
        (lambda ()
          (render-status-snapshot! dir snapshot target-line))))
    (when *xit-status-refresh-current-callback*
      (let ([callback *xit-status-refresh-current-callback*])
        (set! *xit-status-refresh-current-callback* #false)
        (callback dir snapshot)))))

;; Render a superseded refresh result so a focus/refresh event during the
;; first load does not throw away an already-finished full graph.
(define (status-apply-preview! doc-id dir snapshot target-box)
  (when (and (git-buffer-alive?)
         (equal? doc-id (xit-state-ref 'doc-id))
         (string=? dir (xit-state-ref 'dir)))
    (set! *xit-status-snapshot* snapshot)
    (set! *xit-status-diff-cache* (box (hash)))
    (let ([target-line (unbox target-box)])
      (set-box! target-box #false)
      (xit-with-doc-focus doc-id
        (lambda ()
          (render-status-snapshot! dir snapshot target-line))))))

(define (status-start-refresh! dir generation doc-id force? target-line callback)
  (set! *xit-status-refresh-busy?* #true)
  (set! *xit-status-refresh-current-callback* callback)
  (let ([previous (git-cached-graph-snapshot dir)]
        [target-box (box target-line)])
    (spawn-native-thread
      (lambda ()
        (let ([res
                (with-handler
                  (lambda (err)
                    (hash 'ok #false 'error (to-string err)))
                  (hash 'ok #true
                    'snapshot
                    (git-repo-snapshot dir previous force?
                      (lambda (partial)
                        (with-handler
                          (lambda (_) void)
                          (hx.with-context
                            (lambda ()
                              (status-apply-partial! generation doc-id dir
                                partial
                                target-box))))))))])
          (hx.with-context
            (lambda ()
              (status-refresh-done! generation doc-id dir target-box res))))))
    void))

(define (status-refresh-done! generation doc-id dir target-box res)
  (set! *xit-status-refresh-busy?* #false)
  (if (hash-ref res 'ok)
    (let* ([snapshot (hash-ref res 'snapshot)]
           [graph (hash-ref snapshot 'graph)]
           [superseded? (> *xit-status-refresh-completed-generation* generation)])
      (unless superseded?
        (git-store-graph-snapshot! dir graph)
        (if (= generation *xit-status-refresh-generation*)
          (status-apply-snapshot! generation doc-id dir snapshot target-box)
          (status-apply-preview! doc-id dir snapshot target-box))))
    (when (= generation *xit-status-refresh-generation*)
      (xit-error (string-append "Git refresh failed: "
                  (or (hash-try-get res 'error) "unknown error")))))
  (let ([pending-callback (or *xit-status-refresh-pending-callback*
                           *xit-status-refresh-current-callback*)])
    (set! *xit-status-refresh-current-callback* #false)
    (when *xit-status-refresh-pending?*
      (let ([force? *xit-status-refresh-pending-force?*]
            [target *xit-status-refresh-pending-target*])
        (set! *xit-status-refresh-pending?* #false)
        (set! *xit-status-refresh-pending-force?* #false)
        (set! *xit-status-refresh-pending-target* #false)
        (set! *xit-status-refresh-pending-callback* #false)
        (let ([pending-dir (xit-state-ref 'dir)])
          (when (and pending-dir (git-buffer-alive?))
            (status-start-refresh! pending-dir *xit-status-refresh-generation*
              (xit-state-ref 'doc-id)
              force?
              target
              pending-callback)))))
    (unless *xit-status-refresh-pending?*
      (set! *xit-status-refresh-pending-callback* #false)))
  void)

(define (status-request-refresh! dir target-line force? on-applied)
  (set! *xit-status-refresh-generation* (+ *xit-status-refresh-generation* 1))
  (if *xit-status-refresh-busy?*
    (begin
      (set! *xit-status-refresh-pending?* #true)
      (set! *xit-status-refresh-pending-force?*
        (or *xit-status-refresh-pending-force?* force?))
      (set! *xit-status-refresh-pending-target* target-line)
      (when on-applied
        (set! *xit-status-refresh-pending-callback* on-applied)))
    (status-start-refresh! dir *xit-status-refresh-generation*
      (xit-state-ref 'doc-id)
      force?
      target-line
      on-applied))
  void)

;; Full refresh runs off the editor thread and coalesces overlapping requests.
;; Passing REUSE-SNAPSHOT? enables the fast fold/unfold path, which renders from
;; the current snapshot and only fetches a diff for a newly expanded file.
(define (refresh-git-buffer! [target-line #false] [reuse-snapshot? #false]
         [force? #false]
         [on-applied #false])
  (let ([dir (xit-state-ref 'dir)])
    (when (and dir (git-buffer-alive?))
      (if (and reuse-snapshot?
           *xit-status-snapshot*
           (string=? dir (hash-ref *xit-status-snapshot* 'dir)))
        (begin
          (xit-with-doc-focus (xit-state-ref 'doc-id)
            (lambda ()
              (render-status-snapshot! dir *xit-status-snapshot* target-line)))
          (when on-applied
            (on-applied dir *xit-status-snapshot*)))
        (status-request-refresh! dir target-line force? on-applied))))
  void)

(define (open-git-for-dir dir)
  (let* ([canonical (with-handler (lambda (_) dir) (canonicalize-path dir))]
         [repo-root (git-repo-root canonical)])
    (if (not repo-root)
      (xit-error (string-append "Not a git repository: " canonical))
      (begin
        (xit-state-set! 'dir repo-root)
        (if (git-buffer-alive?)
          (begin
            (unless (equal? repo-root *xit-status-rendered-dir*)
              (set! *xit-status-rendered-dir* #false))
            (editor-switch-action! (xit-state-ref 'doc-id) (Action/Replace))
            (refresh-git-buffer!)
            (xit-set-buffer-language! "xit" "git-commit"))
          (begin
            (helix.new)
            (enqueue-thread-local-callback
              (lambda ()
                (let* ([view-id (editor-focus)]
                       [doc-id (editor->doc-id view-id)])
                  (xit-state-set! 'doc-id doc-id)
                  (set-scratch-buffer-name! XIT-BUFFER-NAME)
                  (xit-install-buffer-keymap! XIT-BUFFER-NAME XIT-KEYMAPS)
                  (helix.keymaps.#%add-reverse-mapping
                    (doc-id->usize doc-id)
                    XIT-BUFFER-NAME)
                  (refresh-git-buffer! 4)
                  (xit-set-buffer-language! "xit" "git-commit"))))))))))

(define (current-buffer-target)
  (if (and (git-buffer-alive?)
        (equal? (xit-state-ref 'dir) *xit-status-rendered-dir*))
    (let* ([doc-id (xit-state-ref 'doc-id)]
           [rope (editor->text doc-id)]
           [text (text.rope->string rope)]
           [lines (split-many text "\n")]
           [line-n (get-current-line-number)])
      (parse-line-target lines line-n))
    (hash 'type 'none)))

(define (xit-unique-lines lines)
  (let loop ([remaining lines] [seen '()] [result '()])
    (cond
      [(null? remaining) (reverse result)]
      [(member (car remaining) seen) (loop (cdr remaining) seen result)]
      [else (loop (cdr remaining)
             (cons (car remaining) seen)
             (cons (car remaining) result))])))

(define (current-selection-line-numbers)
  (if (and (git-buffer-alive?)
        (equal? (xit-state-ref 'dir) *xit-status-rendered-dir*))
    (let* ([doc-id (xit-state-ref 'doc-id)]
           [rope (editor->text doc-id)]
           [len (text.rope-len-chars rope)]
           [line-count (text.rope-len-lines rope)]
           [ranges (selection->ranges (current-selection-object))]
           [lines '()])
      (for-each
        (lambda (range)
          (let* ([span (range->span range)]
                 [from (min (car span) len)]
                 [to (min (cadr span) len)]
                 [start (text.rope-char->line rope from)]
                 [end (text.rope-char->line rope to)])
            (let loop ([ln start])
              (when (<= ln end)
                (set! lines (cons ln lines))
                (loop (+ ln 1))))))
        ranges)
      (filter (lambda (ln) (and (>= ln 0) (< ln line-count)))
        (xit-unique-lines (reverse lines))))
    '()))

(define (targets-for-lines line-numbers)
  (if (and (git-buffer-alive?)
        (equal? (xit-state-ref 'dir) *xit-status-rendered-dir*))
    (let* ([doc-id (xit-state-ref 'doc-id)]
           [rope (editor->text doc-id)]
           [lines (split-many (text.rope->string rope) "\n")])
      (map (lambda (ln) (parse-line-target lines ln)) line-numbers))
    '()))

(define (current-selection-targets)
  (targets-for-lines (current-selection-line-numbers)))
