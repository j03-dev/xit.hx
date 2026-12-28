(require-builtin helix/core/keymaps as helix.keymaps.)
(require-builtin helix/core/text as text.)
(require "helix/editor.scm")
(require "helix/misc.scm")
(require "helix/static.scm")
(require "helix/ext.scm")
(require "helix/keymaps.scm")
(require (prefix-in helix. "helix/commands.scm"))
(require "xit/xit/state.scm")
(require "xit/xit/status.scm")
(require "xit/xit/commit.scm")
(require "xit/xit/branches.scm")
(require "xit/xit-core.scm")

(provide graph-buffer-alive?
  graph-buffer-dir
  refresh-graph-buffer!
  apply-graph-snapshot!
  open-graph-buffer-for-dir
  current-selected-commit
  current-selected-commit-dir
  git-branch-graph
  git-graph-refresh
  git-graph-reword
  git-graph-tag
  git-graph-close)

(define *xit-graph-doc-id* #false)
(define *xit-graph-dir* #false)
(define *xit-graph-rendered-dir* #false)

(define (graph-buffer-dir)
  *xit-graph-dir*)

(xit-state-bind! 'graph-doc-id
  (lambda () *xit-graph-doc-id*)
  (lambda (value) (set! *xit-graph-doc-id* value)))

(define (graph-buffer-alive?)
  (and *xit-graph-doc-id* (editor-doc-exists? *xit-graph-doc-id*)))

(define *xit-graph-refresh-busy?* #false)
(define *xit-graph-refresh-pending?* #false)
(define *xit-graph-refresh-pending-force?* #false)
(define *xit-graph-refresh-pending-target* #false)
(define *xit-graph-refresh-generation* 0)
(define *xit-graph-refresh-completed-generation* -1)

(define (render-graph-snapshot! dir doc-id head graph target-line [loading? #false])
  (set! *xit-graph-rendered-dir* dir)
  (xit-with-doc-focus doc-id
    (lambda ()
      (let* ([text-buf (format-graph-buffer head (hash-ref graph 'commits)
                        (hash-ref graph 'lines)
                        loading?)]
             [lines (split-many text-buf "\n")]
             [cur-line (or target-line (get-current-line-number))]
             [safe-line (max 0 (min cur-line (- (length lines) 1)))])
        (select_all)
        (replace-selection-with text-buf)
        (collapse_selection)
        (helix.goto-line (+ safe-line 1))))))

;; Paint the graph chrome (and the previous graph when available) before the
;; full history query finishes.
(define (graph-apply-partial! generation dir doc-id head graph target-box)
  (when (and (= generation *xit-graph-refresh-generation*)
         (not (= generation *xit-graph-refresh-completed-generation*))
         (graph-buffer-alive?)
         (equal? doc-id *xit-graph-doc-id*)
         (equal? dir *xit-graph-dir*))
    (let ([target-line (unbox target-box)])
      (set-box! target-box #false)
      (render-graph-snapshot! dir doc-id head graph target-line #true))))

(define (graph-start-refresh! dir generation doc-id force? target-line)
  (set! *xit-graph-refresh-busy?* #true)
  (let ([previous (git-cached-graph-snapshot dir)]
        [target-box (box target-line)])
    (spawn-native-thread
      (lambda ()
        (let ([res
                (with-handler
                  (lambda (err)
                    (hash 'ok #false 'error (to-string err)))
                  (let* ([head (git-head-info dir)]
                         [fingerprint (git-refs-fingerprint dir)]
                         [reuse? (and (not force?)
                                  previous
                                  (string? (hash-try-get previous 'fingerprint))
                                  (string=? fingerprint
                                    (hash-ref previous 'fingerprint)))]
                         [partial-graph
                           (if reuse?
                             #false
                             (or previous
                               (hash 'fingerprint fingerprint
                                 'commits
                                 '()
                                 'lines
                                 '()
                                 'index
                                 (hash))))])
                    (unless reuse?
                      (with-handler
                        (lambda (_) void)
                        (hx.with-context
                          (lambda ()
                            (graph-apply-partial! generation dir doc-id head
                              partial-graph
                              target-box)))))
                    (hash 'ok #true
                      'head
                      head
                      'graph
                      (git-graph-snapshot dir previous force?
                        fingerprint))))])
          (hx.with-context
            (lambda ()
              (graph-refresh-done! generation dir doc-id target-box res))))))
    void))

(define (graph-refresh-done! generation dir doc-id target-box res)
  (set! *xit-graph-refresh-busy?* #false)
  (if (hash-ref res 'ok)
    (let* ([graph (hash-ref res 'graph)]
           [current? (= generation *xit-graph-refresh-generation*)]
           [superseded? (> *xit-graph-refresh-completed-generation* generation)])
      (unless superseded?
        (git-store-graph-snapshot! dir graph)
        (when (and (graph-buffer-alive?)
               (equal? doc-id *xit-graph-doc-id*)
               (equal? dir *xit-graph-dir*))
          ;; A superseded result still paints as a preview so the full history
          ;; work is not discarded when another refresh was queued meanwhile.
          (when current?
            (set! *xit-graph-refresh-completed-generation* generation))
          (let ([target-line (unbox target-box)])
            (set-box! target-box #false)
            (render-graph-snapshot! dir doc-id (hash-ref res 'head) graph
              target-line)))))
    (when (= generation *xit-graph-refresh-generation*)
      (xit-error (string-append "Graph refresh failed: "
                  (or (hash-try-get res 'error) "unknown error")))))
  (when *xit-graph-refresh-pending?*
    (let ([force? *xit-graph-refresh-pending-force?*]
          [target *xit-graph-refresh-pending-target*])
      (set! *xit-graph-refresh-pending?* #false)
      (set! *xit-graph-refresh-pending-force?* #false)
      (set! *xit-graph-refresh-pending-target* #false)
      (when (and (graph-buffer-alive?) *xit-graph-dir*)
        (graph-start-refresh! *xit-graph-dir* *xit-graph-refresh-generation*
          *xit-graph-doc-id*
          force?
          target))))
  void)

;; Refresh the graph off the editor thread, coalescing overlapping requests.
(define (refresh-graph-buffer! [target-line #false] [force? #false])
  (when (and *xit-graph-dir* (graph-buffer-alive?))
    (set! *xit-graph-refresh-generation*
      (+ *xit-graph-refresh-generation* 1))
    (if *xit-graph-refresh-busy?*
      (begin
        (set! *xit-graph-refresh-pending?* #true)
        (set! *xit-graph-refresh-pending-force?*
          (or *xit-graph-refresh-pending-force?* force?))
        (set! *xit-graph-refresh-pending-target* target-line))
      (graph-start-refresh! *xit-graph-dir*
        *xit-graph-refresh-generation*
        *xit-graph-doc-id*
        force?
        target-line)))
  void)

;; Apply a graph snapshot that the status refresher already built. This avoids
;; two concurrent full-history queries when both buffers refresh together.
(define (apply-graph-snapshot! dir snapshot)
  (when (and *xit-graph-dir*
         (graph-buffer-alive?)
         (equal? dir *xit-graph-dir*)
         (equal? dir (hash-ref snapshot 'dir)))
    (set! *xit-graph-refresh-generation*
      (+ *xit-graph-refresh-generation* 1))
    (set! *xit-graph-refresh-completed-generation*
      *xit-graph-refresh-generation*)
    (set! *xit-graph-refresh-pending?* #false)
    (set! *xit-graph-refresh-pending-force?* #false)
    (set! *xit-graph-refresh-pending-target* #false)
    (git-store-graph-snapshot! dir (hash-ref snapshot 'graph))
    (render-graph-snapshot! dir *xit-graph-doc-id*
      (hash-ref snapshot 'head)
      (hash-ref snapshot 'graph)
      #false))
  void)

(define (open-graph-buffer-for-dir dir)
  (let* ([canonical (with-handler (lambda (_) dir) (canonicalize-path dir))]
         [repo-root (git-repo-root canonical)])
    (if (not repo-root)
      (xit-error (string-append "Not a git repository: " canonical))
      (begin
        (set! *xit-graph-dir* repo-root)
        (xit-state-set! 'dir repo-root)
        (if (graph-buffer-alive?)
          (begin
            (unless (equal? repo-root *xit-graph-rendered-dir*)
              (set! *xit-graph-rendered-dir* #false))
            (xit-focus-doc! *xit-graph-doc-id*)
            (refresh-graph-buffer!))
          (begin
            (helix.new)
            (enqueue-thread-local-callback
              (lambda ()
                (let* ([view-id (editor-focus)]
                       [doc-id (editor->doc-id view-id)])
                  (set! *xit-graph-doc-id* doc-id)
                  (set-scratch-buffer-name! XIT-GRAPH-BUFFER-NAME)
                  (xit-install-buffer-keymap! XIT-GRAPH-BUFFER-NAME
                    XIT-GRAPH-KEYMAPS)
                  (helix.keymaps.#%add-reverse-mapping
                    (doc-id->usize doc-id)
                    XIT-GRAPH-BUFFER-NAME)
                  (refresh-graph-buffer! 4)
                  (xit-set-buffer-language! "xit" "git-commit"))))))))))

(define (cached-commit-by-short-hash dir short-hash)
  (let ([graph (git-cached-graph-snapshot dir)])
    (if graph
      (hash-try-get (hash-ref graph 'index) short-hash)
      (let loop ([commits (git-recent-commits dir)])
        (cond
          [(null? commits) #false]
          [(string=? short-hash (hash-ref (car commits) 'hash)) (car commits)]
          [else (loop (cdr commits))])))))

;; Find the commit under the cursor in *git-graph*.
(define (current-graph-buffer-commit)
  (if (and *xit-graph-dir*
        (equal? *xit-graph-dir* *xit-graph-rendered-dir*)
        (graph-buffer-alive?))
    (let* ([rope (editor->text *xit-graph-doc-id*)]
           [lines (split-many (text.rope->string rope) "\n")]
           [line (xit-line-at lines (get-current-line-number))]
           [short-hash
             (let loop ([i 0])
               (cond
                 [(>= i (string-length line)) line]
                 [(char=? (string-ref line i) #\space)
                   (substring line 0 i)]
                 [else (loop (+ i 1))]))])
      (if short-hash
        (cached-commit-by-short-hash *xit-graph-dir* short-hash)
        #false))
    #false))

(define (commit-by-short-hash short-hash)
  (if (and (xit-state-ref 'dir) short-hash)
    (cached-commit-by-short-hash (xit-state-ref 'dir) short-hash)
    #false))

(define (current-status-buffer-commit)
  (let ([target (current-buffer-target)])
    (if (eq? (hash-ref target 'type) 'commit)
      (commit-by-short-hash (hash-ref target 'hash))
      #false)))

(define (current-selected-commit)
  (let ([current (xit-current-doc-id)])
    (cond
      [(and current
          (equal? current *xit-graph-doc-id*)
          (graph-buffer-alive?))
        (current-graph-buffer-commit)]
      [(and current
          (equal? current (xit-state-ref 'doc-id))
          (git-buffer-alive?))
        (current-status-buffer-commit)]
      [else #false])))

(define (current-selected-commit-dir)
  (let ([current (xit-current-doc-id)])
    (cond
      [(and current
          (equal? current *xit-graph-doc-id*)
          (graph-buffer-alive?))
        *xit-graph-dir*]
      [(and current
          (equal? current (xit-state-ref 'doc-id))
          (git-buffer-alive?))
        (xit-state-ref 'dir)]
      [else #false])))

;;@doc
;; Open or focus the full branch graph
(define (git-branch-graph)
  (unless (xit-state-ref 'dir)
    (xit-state-set! 'dir (git-repo-root (get-helix-cwd))))
  (if (xit-state-ref 'dir)
    (open-graph-buffer-for-dir (xit-state-ref 'dir))
    (xit-error "Not in a git repository")))

;;@doc
;; Refresh the branch graph buffer
(define (git-graph-refresh)
  (if (graph-buffer-alive?)
    (begin
      (refresh-graph-buffer! #false #true)
      (xit-info "Graph refreshed"))
    (xit-error "No active graph buffer"))
  void)

;;@doc
;; Reword the commit under the cursor in either commit graph view
(define (git-graph-reword)
  (unless (xit-state-ref 'dir)
    (xit-state-set! 'dir (git-repo-root (get-helix-cwd))))
  (let ([commit (current-selected-commit)]
        [dir (or (current-selected-commit-dir) (xit-state-ref 'dir))])
    (if (and commit dir)
      (let* ([hash (hash-ref commit 'full)]
             [res (git-exec dir
                   (list "show" "-s" "--format=%B" hash))])
        (if (hash-ref res 'ok)
          (open-commit-buffer! #false hash (hash-ref res 'stdout) dir)
          (xit-error (hash-ref res 'stderr))))
      (xit-error "No commit under cursor")))
  void)

;;@doc
;; Create a local lightweight tag on the commit under the cursor. Tags are
;; published later with the Push action (P).
(define (git-graph-tag)
  (unless (xit-state-ref 'dir)
    (xit-state-set! 'dir (git-repo-root (get-helix-cwd))))
  (let ([commit (current-selected-commit)]
        [dir (or (current-selected-commit-dir) (xit-state-ref 'dir))])
    (if (and commit dir)
      (let ([hash (hash-ref commit 'full)])
        (xit-modal-input!
          " Tag name "
          ""
          ""
          (lambda (name)
            (let ([tag (trim (or name ""))])
              (when (not (string=? tag ""))
                (let ([res (git-tag-create! dir hash tag)])
                  (if (hash-ref res 'success)
                    (begin
                      (xit-info (hash-ref res 'message))
                      (xit-state-call 'refresh-open-buffers))
                    (xit-error (hash-ref res 'message)))))))))
      (xit-error "No commit under cursor")))
  void)

;;@doc
;; Close the branch graph buffer
(define (git-graph-close)
  (when (graph-buffer-alive?)
    (xit-focus-doc! *xit-graph-doc-id*)
    (helix.buffer-close!)
    (set! *xit-graph-doc-id* #false)
    (set! *xit-graph-dir* #false)
    (set! *xit-graph-rendered-dir* #false))
  void)
