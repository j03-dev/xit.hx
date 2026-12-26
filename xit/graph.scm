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
  refresh-graph-buffer!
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

(xit-state-bind! 'graph-doc-id
  (lambda () *xit-graph-doc-id*)
  (lambda (value) (set! *xit-graph-doc-id* value)))

(define (graph-buffer-alive?)
  (and *xit-graph-doc-id* (editor-doc-exists? *xit-graph-doc-id*)))

(define (refresh-graph-buffer! [target-line #false])
  (when (and *xit-graph-dir* (graph-buffer-alive?))
    (let* ([head-info (git-head-info *xit-graph-dir*)]
           [commits (git-recent-commits *xit-graph-dir*)]
           [text-buf (format-graph-buffer head-info commits)]
           [lines (split-many text-buf "\n")]
           [cur-line (or target-line (get-current-line-number))]
           [safe-line (max 0 (min cur-line (- (length lines) 1)))])
      (select_all)
      (replace-selection-with text-buf)
      (collapse_selection)
      (helix.goto-line (+ safe-line 1))))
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

;; Find the commit under the cursor in *git-graph*.
(define (current-graph-buffer-commit)
  (if (and *xit-graph-dir* (graph-buffer-alive?))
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
        (let loop ([commits (git-recent-commits *xit-graph-dir*)])
          (cond
            [(null? commits) #false]
            [(string=? short-hash (hash-ref (car commits) 'hash)) (car commits)]
            [else (loop (cdr commits))]))
        #false))
    #false))

(define (commit-by-short-hash short-hash)
  (if (and (xit-state-ref 'dir) short-hash)
    (let loop ([commits (git-recent-commits (xit-state-ref 'dir))])
      (cond
        [(null? commits) #false]
        [(string=? short-hash (hash-ref (car commits) 'hash)) (car commits)]
        [else (loop (cdr commits))]))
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
      (refresh-graph-buffer!)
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
;; Create a lightweight tag on the commit under the cursor and push it when
;; an origin remote exists.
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
                (let* ([args (git-tag-push-args dir tag)]
                       [retry?
                         (and args (git-tag-at-commit? dir tag hash))])
                  (cond
                    [(and args (xit-remote-busy?))
                      (xit-error
                        "Cannot push tag: another remote operation is already running")]
                    [retry?
                      (xit-info (string-append "Retrying push of local tag: " tag))
                      (xit-remote! "Push tag"
                        (string-append "Pushing tag " tag "...")
                        (string-append "Pushed tag " tag)
                        args
                        #false
                        #false
                        #true
                        dir
                        (string-append "Tag " tag
                          " exists locally but could not be pushed; press T on the same commit to retry"))]
                    [else
                      (let ([res (git-tag-create! dir hash tag)])
                        (if (hash-ref res 'success)
                          (if args
                            (begin
                              (xit-info (hash-ref res 'message))
                              (xit-state-call 'refresh-open-buffers)
                              (xit-remote! "Push tag"
                                (string-append "Pushing tag " tag "...")
                                (string-append "Pushed tag " tag)
                                args
                                #false
                                #false
                                #true
                                dir
                                (string-append "Tag " tag
                                  " was created locally but could not be pushed; press T on the same commit to retry")))
                            (begin
                              (xit-info (string-append (hash-ref res 'message)
                                         " (no origin remote)"))
                              (xit-state-call 'refresh-open-buffers)))
                          (xit-error (hash-ref res 'message))))])))))))
      (xit-error "No commit under cursor")))
  void)

;;@doc
;; Close the branch graph buffer
(define (git-graph-close)
  (when (graph-buffer-alive?)
    (xit-focus-doc! *xit-graph-doc-id*)
    (helix.buffer-close!)
    (set! *xit-graph-doc-id* #false)
    (set! *xit-graph-dir* #false))
  void)
