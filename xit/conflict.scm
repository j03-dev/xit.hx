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
(require "xit/xit/diff.scm")
(require "xit/xit-core.scm")

(provide xit-unmerged-target?
  xit-has-unmerged-target?
  xit-open-conflict-targets
  git-resolve-ours
  git-resolve-theirs
  xit-conflict-active?
  xit-current-selection-line-numbers
  git-conflict-open!
  git-conflict-next
  git-conflict-prev
  git-conflict-stage-block
  git-conflict-undo
  git-conflict-ours
  git-conflict-theirs
  git-conflict-both
  git-conflict-save
  git-merge-continue
  git-merge-abort)

(define *xit-conflict-path* #false)
(define *xit-conflict-head-label* "HEAD")
(define *xit-conflict-incoming-label* "incoming")
(define *xit-conflict-text* "")
(define *xit-conflict-blocks* '())
(define *xit-conflict-choices* '())
(define *xit-conflict-index* 0)

(xit-state-bind! 'conflict-path
  (lambda () *xit-conflict-path*)
  (lambda (value) (set! *xit-conflict-path* value)))
(xit-state-bind! 'conflict-blocks
  (lambda () *xit-conflict-blocks*)
  (lambda (value) (set! *xit-conflict-blocks* value)))

;; Never let `s` stage raw conflict markers from the git status screen.
;; An unmerged target opens the block-level conflict diff instead.
(define (xit-unmerged-target? target)
  (and (hash-ref target 'type)
    (or (and (eq? (hash-ref target 'type) 'entry)
         (eq? (hash-ref target 'section) 'unmerged))
      (and (eq? (hash-ref target 'type) 'section-header)
        (eq? (hash-ref target 'section) 'unmerged)))))

(define (xit-has-unmerged-target? targets)
  (cond
    [(null? targets) #false]
    [(xit-unmerged-target? (car targets)) #true]
    [else (xit-has-unmerged-target? (cdr targets))]))

(define (xit-open-conflict-targets targets)
  (let ([path
          (or
            (let loop ([targets targets])
              (cond
                [(null? targets) #false]
                [(and (eq? (hash-ref (car targets) 'type) 'entry)
                    (eq? (hash-ref (car targets) 'section) 'unmerged))
                  (hash-ref (car targets) 'path)]
                [else (loop (cdr targets))]))
            (let ([unmerged
                    (hash-ref (git-status-entries (xit-state-ref 'dir)) 'unmerged)])
              (if (null? unmerged) #false (cdr (car unmerged)))))])
    (if path
      (begin
        (git-conflict-open! path)
        (xit-info "Choose a line or V-select a block, then press s"))
      (xit-error "Open an unmerged file to resolve its conflicts"))))

;;@doc
;; Resolve conflicted file under cursor using OURS version (current branch)
(define (git-resolve-ours)
  (unless (git-buffer-alive?)
    (xit-error "No active git buffer"))
  (when (git-buffer-alive?)
    (let ([target (current-buffer-target)])
      (if (and (eq? (hash-ref target 'type) 'entry)
           (eq? (hash-ref target 'section) 'unmerged))
        (let* ([path (hash-ref target 'path)]
               [res (git-resolve-ours! (xit-state-ref 'dir) path)])
          (if (hash-ref res 'success)
            (begin
              (xit-info (hash-ref res 'message))
              (refresh-git-buffer!))
            (xit-error (hash-ref res 'message))))
        (xit-error "Cursor is not on an unmerged conflicted file")))))

;;@doc
;; Resolve conflicted file under cursor using THEIRS version (incoming branch)
(define (git-resolve-theirs)
  (unless (git-buffer-alive?)
    (xit-error "No active git buffer"))
  (when (git-buffer-alive?)
    (let ([target (current-buffer-target)])
      (if (and (eq? (hash-ref target 'type) 'entry)
           (eq? (hash-ref target 'section) 'unmerged))
        (let* ([path (hash-ref target 'path)]
               [res (git-resolve-theirs! (xit-state-ref 'dir) path)])
          (if (hash-ref res 'success)
            (begin
              (xit-info (hash-ref res 'message))
              (refresh-git-buffer!))
            (xit-error (hash-ref res 'message))))
        (xit-error "Cursor is not on an unmerged conflicted file")))))

(define (xit-conflict-active?)
  (and *xit-conflict-path* (pair? *xit-conflict-blocks*)))

(define (xit-list-replace items index value)
  (let loop ([items items] [i 0] [acc '()])
    (cond
      [(null? items) (reverse acc)]
      [(= i index) (loop (cdr items) (+ i 1) (cons value acc))]
      [else (loop (cdr items) (+ i 1) (cons (car items) acc))])))

(define (xit-conflict-choice-label choice)
  (cond
    [(eq? choice 'ours) *xit-conflict-head-label*]
    [(eq? choice 'theirs) *xit-conflict-incoming-label*]
    [(eq? choice 'both)
      (string-append *xit-conflict-head-label* " + "
        *xit-conflict-incoming-label*)]
    [else "unresolved"]))

(define (xit-conflict-block-at-line n)
  (let loop ([remaining (split-many (xit-state-ref 'diff-text) "\n")]
             [i 0]
             [index -1])
    (cond
      [(null? remaining) index]
      [(> i n) index]
      [else
        (loop (cdr remaining) (+ i 1)
          (if (starts-with? (car remaining) "@@ conflict ")
            (+ index 1)
            index))])))

(define (xit-current-selection-line-numbers)
  (let ([doc-id (xit-current-doc-id)])
    (if (and doc-id (editor-doc-exists? doc-id))
      (let* ([rope (editor->text doc-id)]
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
      '())))

;; Lines between <<<< and ==== belong to HEAD; lines between ==== and >>>> to
;; the incoming branch. The block label still chooses both.
(define (xit-conflict-side-at-line n)
  (let loop ([lines (split-many (xit-state-ref 'diff-text) "\n")]
             [i 0]
             [side #false])
    (cond
      [(> i n) side]
      [else
        (let ([line (car lines)])
          (cond
            [(starts-with? line "@@ conflict ")
              (loop (cdr lines) (+ i 1) #false)]
            [(starts-with? line "<<<< ")
              (loop (cdr lines) (+ i 1) 'ours)]
            [(starts-with? line "=======")
              (loop (cdr lines) (+ i 1) 'theirs)]
            [(starts-with? line ">>>> ")
              (loop (cdr lines) (+ i 1) #false)]
            [else
              (loop (cdr lines) (+ i 1) side)]))])))

(define (xit-conflict-cursor-selection)
  (if (not (xit-conflict-active?))
    #false
    (let* ([n (get-current-line-number)]
           [line (xit-line-at (split-many (xit-state-ref 'diff-text) "\n") n)]
           [choice
             (if (starts-with? line "@@ conflict ")
               'both
               (xit-conflict-side-at-line n))]
           [block (xit-conflict-block-at-line n)])
      (and choice
        (>= block 0)
        (< block (length *xit-conflict-blocks*))
        (cons block choice)))))

(define (xit-conflict-focused-line index)
  (let loop ([lines (split-many (xit-state-ref 'diff-text) "\n")]
             [line-n 0]
             [block-n -1])
    (cond
      [(null? lines) 0]
      [(and (starts-with? (car lines) "@@ conflict ")
         (= (+ block-n 1) index))
        line-n]
      [else
        (loop (cdr lines) (+ line-n 1)
          (if (starts-with? (car lines) "@@ conflict ")
            (+ block-n 1)
            block-n))])))

(define (xit-render-conflict!)
  (when (xit-conflict-active?)
    (let ([diff-text
            (format-conflict-diff *xit-conflict-path* *xit-conflict-blocks*
              *xit-conflict-choices*
              *xit-conflict-index*
              *xit-conflict-head-label*
              *xit-conflict-incoming-label*
              *xit-conflict-text*)])
      (xit-state-set! 'diff-text diff-text)
      (xit-show-diff! diff-text))
    (let ([line (xit-conflict-focused-line *xit-conflict-index*)])
      (enqueue-thread-local-callback
        (lambda () (helix.goto-line (+ line 1))))))
  void)

(define (git-conflict-open! path)
  (let* ([text (xit-read-file-text
                 (path-join (xit-state-ref 'dir) path))]
         [blocks (parse-conflict-blocks text)])
    (if (null? blocks)
      (xit-error "No conflict markers in this file")
      (begin
        (set! *xit-conflict-path* path)
        (set! *xit-conflict-head-label*
          (or (hash-ref (git-head-info (xit-state-ref 'dir)) 'branch) "HEAD"))
        (set! *xit-conflict-incoming-label*
          (or (git-merge-branch-name (xit-state-ref 'dir)) "incoming"))
        (set! *xit-conflict-text* text)
        (set! *xit-conflict-blocks* blocks)
        (set! *xit-conflict-choices* (map (lambda (_) #false) blocks))
        (set! *xit-conflict-index* 0)
        (xit-render-conflict!))))
  void)

(xit-state-bind-value! 'conflict-open git-conflict-open!)

;;@doc
;; Move to the next conflict block in the diff buffer
(define (git-conflict-next)
  (if (xit-conflict-active?)
    (let ([total (length *xit-conflict-blocks*)])
      (set! *xit-conflict-index*
        (if (>= (+ *xit-conflict-index* 1) total) 0 (+ *xit-conflict-index* 1)))
      (xit-render-conflict!)
      (xit-info (string-append "Conflict block "
                 (number->string (+ *xit-conflict-index* 1))
                 " of "
                 (number->string total))))
    (xit-error "No active conflict"))
  void)

;;@doc
;; Move to the previous conflict block in the diff buffer
(define (git-conflict-prev)
  (if (xit-conflict-active?)
    (let ([total (length *xit-conflict-blocks*)])
      (set! *xit-conflict-index*
        (modulo (- *xit-conflict-index* 1) total))
      (xit-render-conflict!)
      (xit-info (string-append "Conflict block "
                 (number->string (+ *xit-conflict-index* 1))
                 " of "
                 (number->string total))))
    (xit-error "No active conflict"))
  void)

(define (xit-next-unresolved-block start)
  (let* ([total (length *xit-conflict-blocks*)]
         [choices *xit-conflict-choices*])
    (let loop ([offset 0])
      (let* ([index (modulo (+ start offset) total)]
             [choice (if (< index (length choices)) (list-ref choices index) #false)])
        (if (eq? choice #false)
          index
          (if (>= offset total) start (loop (+ offset 1))))))))

;;@doc
;; Stage the conflict block under the cursor; a Helix selection means both.
(define (git-conflict-stage-block)
  (if (not (xit-conflict-active?))
    (xit-error "No active conflict")
    (let* ([n (get-current-line-number)]
           [block (xit-conflict-block-at-line n)]
           [selecting? (> (length (xit-current-selection-line-numbers)) 1)]
           [choice (if selecting? 'both
                    (let ([selection (xit-conflict-cursor-selection)])
                      (and selection (cdr selection))))]
           [current-choice
             (if (and (>= block 0) (< block (length *xit-conflict-choices*)))
               (list-ref *xit-conflict-choices* block)
               #false)])
      (cond
        [(or (< block 0)
            (>= block (length *xit-conflict-blocks*))
            (not choice))
          (xit-error "Put the cursor on a conflict block")]
        [current-choice
          (xit-error "Block already resolved - press u to reopen")]
        [else
          (set! *xit-conflict-choices*
            (xit-list-replace *xit-conflict-choices* block choice))
          (set! *xit-conflict-index* (xit-next-unresolved-block block))
          (xit-render-conflict!)
          (xit-info (string-append "Accepted " (xit-conflict-choice-label choice)
                     " for block "
                     (number->string (+ block 1))))])))
  void)

;;@doc
;; Reopen the resolved conflict block under the cursor.
(define (git-conflict-undo)
  (if (not (xit-conflict-active?))
    (xit-error "No active conflict")
    (let* ([block (xit-conflict-block-at-line (get-current-line-number))]
           [choice
             (if (and (>= block 0) (< block (length *xit-conflict-choices*)))
               (list-ref *xit-conflict-choices* block)
               #false)])
      (if (not choice)
        (xit-error "Put the cursor on a resolved conflict block")
        (begin
          (set! *xit-conflict-choices*
            (xit-list-replace *xit-conflict-choices* block #false))
          (set! *xit-conflict-index* block)
          (xit-render-conflict!)
          (xit-info (string-append "Reopened conflict block "
                     (number->string (+ block 1))))))))
  void)

(define (xit-accept-conflict-block! choice label)
  (if (xit-conflict-active?)
    (let* ([total (length *xit-conflict-blocks*)]
           [accepted (+ *xit-conflict-index* 1)])
      (set! *xit-conflict-choices*
        (xit-list-replace *xit-conflict-choices* *xit-conflict-index* choice))
      (when (< (+ *xit-conflict-index* 1) total)
        (set! *xit-conflict-index* (+ *xit-conflict-index* 1)))
      (xit-render-conflict!)
      (xit-info (string-append "Accepted " label " for block "
                 (number->string accepted))))
    (xit-error "No active conflict"))
  void)

;;@doc
;; Accept the current branch side of the active conflict block
(define (git-conflict-ours)
  (xit-accept-conflict-block! 'ours *xit-conflict-head-label*))

;;@doc
;; Accept the incoming branch side of the active conflict block
(define (git-conflict-theirs)
  (xit-accept-conflict-block! 'theirs *xit-conflict-incoming-label*))

;;@doc
;; Keep both sides of the active conflict block
(define (git-conflict-both)
  (xit-accept-conflict-block! 'both
    (string-append *xit-conflict-head-label* " + "
      *xit-conflict-incoming-label*)))

;;@doc
;; Write the resolved conflict file and stage it
(define (git-conflict-save)
  (if (not (xit-conflict-active?))
    (xit-error "No active conflict")
    (let ([remaining
            (length (filter (lambda (c) (eq? c #false)) *xit-conflict-choices*))])
      (if (> remaining 0)
        (xit-error (string-append "Resolve all blocks first ("
                    (number->string remaining)
                    " remaining)"))
        (let* ([path *xit-conflict-path*]
               [resolved (resolve-conflict-blocks
                          *xit-conflict-text*
                          *xit-conflict-choices*)]
               [res (begin
                     (xit-write-file-text! (path-join (xit-state-ref 'dir) path)
                       resolved)
                     (git-stage-target! (xit-state-ref 'dir)
                       (hash 'type 'entry 'section 'unmerged 'path path)))])
          (set! *xit-conflict-path* #false)
          (set! *xit-conflict-text* "")
          (set! *xit-conflict-blocks* '())
          (set! *xit-conflict-choices* '())
          (set! *xit-conflict-index* 0)
          (if (hash-ref res 'success)
            (begin
              (xit-info (hash-ref res 'message))
              (xit-show-diff!
                (git-diff-target (xit-state-ref 'dir)
                  (hash 'type 'entry 'section 'staged 'path path)))
              (xit-state-call 'refresh-open-buffers)
              (xit-reload-all!))
            (xit-error (hash-ref res 'message)))))))
  void)

;;@doc
;; Continue a merge after all conflict blocks are resolved and staged
(define (git-merge-continue)
  (unless (xit-state-ref 'dir)
    (xit-state-set! 'dir (git-repo-root (get-helix-cwd))))
  (when (xit-state-ref 'dir)
    (if (not (git-merge-in-progress? (xit-state-ref 'dir)))
      (xit-error "No merge in progress")
      (let ([unmerged
              (hash-ref (git-status-entries (xit-state-ref 'dir)) 'unmerged)])
        (if (pair? unmerged)
          (xit-error "Conflicts are still unresolved")
          (let ([res (git-merge-continue! (xit-state-ref 'dir))])
            (if (hash-ref res 'ok)
              (begin
                (xit-info "Merge complete")
                (xit-state-call 'refresh-open-buffers)
                (xit-reload-all!))
              (xit-error (hash-ref res 'stderr))))))))
  void)

;;@doc
;; Abort the merge currently in progress
(define (git-merge-abort)
  (unless (xit-state-ref 'dir)
    (xit-state-set! 'dir (git-repo-root (get-helix-cwd))))
  (when (xit-state-ref 'dir)
    (if (not (git-merge-in-progress? (xit-state-ref 'dir)))
      (xit-error "No merge in progress")
      (let ([res (git-merge-abort! (xit-state-ref 'dir))])
        (if (hash-ref res 'ok)
          (begin
            (xit-info "Merge aborted")
            (xit-state-call 'refresh-open-buffers)
            (xit-reload-all!))
          (xit-error (hash-ref res 'stderr))))))
  void)