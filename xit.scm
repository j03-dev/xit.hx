(require-builtin helix/core/keymaps as helix.keymaps.)

(require "helix/editor.scm")
(require "helix/misc.scm")
(require "helix/static.scm")
(require "helix/ext.scm")
(require "helix/keymaps.scm")
(require "helix/configuration.scm")
(require-builtin helix/core/text as text.)
(require (prefix-in helix. "helix/commands.scm"))
(require "notify/notify.scm")
(require "helix/components.scm")

;; Git logic lives in xit-core.scm, next to this file in the same cog.
(require "xit-core.scm")
(require "xit/state.scm")
(require "xit/status.scm")
(require "xit/diff.scm")
(require "xit/branches.scm")
(require "xit/graph.scm")
(require "xit/conflict.scm")
(require "xit/commit.scm")

(provide Git git git-diff git-diff-selection xit-ui-action)

;; Internal state
(define *xit-dir* #false)
(define *xit-doc-id* #false)
(define *xit-diff-doc-id* #false)
(define *xit-original-sections* #false)
(define *xit-show-help* #false)
(define *xit-auto-refresh-hook-registered?* #false)
(define *xit-expanded-paths* '())
(define *xit-diff-text* "")
(define *xit-diff-new-doc-id* #false)
(define *xit-diff-split?* #false)

(xit-state-bind! 'dir
  (lambda () *xit-dir*)
  (lambda (value) (set! *xit-dir* value)))
(xit-state-bind! 'doc-id
  (lambda () *xit-doc-id*)
  (lambda (value) (set! *xit-doc-id* value)))
(xit-state-bind! 'original-sections
  (lambda () *xit-original-sections*)
  (lambda (value) (set! *xit-original-sections* value)))
(xit-state-bind! 'show-help
  (lambda () *xit-show-help*)
  (lambda (value) (set! *xit-show-help* value)))
(xit-state-bind! 'expanded-paths
  (lambda () *xit-expanded-paths*)
  (lambda (value) (set! *xit-expanded-paths* value)))
(xit-state-bind! 'diff-doc-id
  (lambda () *xit-diff-doc-id*)
  (lambda (value) (set! *xit-diff-doc-id* value)))
(xit-state-bind! 'diff-new-doc-id
  (lambda () *xit-diff-new-doc-id*)
  (lambda (value) (set! *xit-diff-new-doc-id* value)))
(xit-state-bind! 'diff-split?
  (lambda () *xit-diff-split?*)
  (lambda (value) (set! *xit-diff-split?* value)))
(xit-state-bind! 'diff-text
  (lambda () *xit-diff-text*)
  (lambda (value) (set! *xit-diff-text* value)))

;; =============================================================================
;; Helix Editor Buffer Lifecycle
;; =============================================================================

;; Refresh every xit buffer that is currently open, restoring the original
;; focus afterwards so background operations do not yank the user away.
(define (xit-refresh-open-buffers!)
  ;; Each refresher runs off the editor thread and applies its own result while
  ;; preserving focus, so no focus switching is needed here. When both status
  ;; and graph are open, one repository snapshot feeds both buffers instead of
  ;; loading the full commit history twice.
  (cond
    [(and (git-buffer-alive?)
       (graph-buffer-alive?)
       (equal? (xit-state-ref 'dir) (graph-buffer-dir)))
      (refresh-git-buffer! #false #false #false
        (lambda (dir snapshot) (apply-graph-snapshot! dir snapshot)))]
    [else
      (when (git-buffer-alive?) (refresh-git-buffer!))
      (when (graph-buffer-alive?) (refresh-graph-buffer!))])
  (when (branch-buffer-alive?)
    (refresh-branch-buffer!))
  void)

;; Silent refresh used by hooks and background events. Only the explicit `r`
;; command shows the "Status refreshed" notification.
(define (xit-auto-refresh!)
  (when *xit-dir*
    (xit-refresh-open-buffers!))
  void)

(define (xit-doc-path-in-repo? doc-id)
  (let ([raw (with-handler (lambda (_) #false)
              (editor-document->path doc-id))])
    (if raw
      (let ([path (with-handler (lambda (_) raw) (canonicalize-path raw))])
        (and *xit-dir*
          (or (string=? path *xit-dir*)
            (starts-with? path (path-join *xit-dir* "")))))
      #false)))

(xit-state-bind-value! 'refresh-open-buffers xit-refresh-open-buffers!)
(xit-state-bind-value! 'auto-refresh xit-auto-refresh!)
(xit-state-bind-value! 'doc-path-in-repo? xit-doc-path-in-repo?)

;; =============================================================================
;; Commands
;; =============================================================================

;;@doc
;; Open interactive Git status buffer (like vim-fugitive :Git)
;; Can also be called with subcommands: :Git commit, :Git diff, :Git push, etc.
(define (Git . args)
  (if (null? args)
    (let* ([doc-id (editor->doc-id (editor-focus))]
           [path (editor-document->path doc-id)]
           [dir (if path (parent-name path) (get-helix-cwd))])
      (open-git-for-dir dir))
    (let ([subcmd (car args)])
      (cond
        [(string=? subcmd "commit") (git-commit)]
        [(string=? subcmd "diff") (git-diff)]
        [(string=? subcmd "diff-selection") (git-diff-selection)]
        [(string=? subcmd "branches") (git-branches)]
        [(string=? subcmd "branch") (git-branches)]
        [(string=? subcmd "graph") (git-branch-graph)]
        [(string=? subcmd "push") (git-push)]
        [(string=? subcmd "pull") (git-pull)]
        [(string=? subcmd "status") (Git)]
        [(string=? subcmd "help") (git-help)]
        [(string=? subcmd "stage") (git-stage)]
        [(string=? subcmd "unstage") (git-unstage)]
        [(string=? subcmd "stage-selection") (git-stage-selection)]
        [(string=? subcmd "unstage-selection") (git-unstage-selection)]
        [else
          (unless *xit-dir*
            (set! *xit-dir* (git-repo-root (get-helix-cwd))))
          (if *xit-dir*
            (let ([res (git-exec *xit-dir* args)])
              (if (hash-ref res 'ok)
                (begin
                  (let ([out (trim (hash-ref res 'stdout))])
                    (if (string=? out "")
                      (xit-info (string-append "git " (string-join args " ") " succeeded"))
                      (xit-info out)))
                  (when (git-buffer-alive?) (refresh-git-buffer!)))
                (xit-error (hash-ref res 'stderr))))
            (xit-error "Not in a git repository"))]))))

(define (git . args) (apply Git args))

;;@doc
;; Stage every selected file in the git buffer (Helix multi-cursor / line selection)
(define (git-stage-selection)
  (unless (git-buffer-alive?)
    (xit-error "No active git buffer"))
  (when (git-buffer-alive?)
    (let ([targets (current-selection-targets)])
      (if (xit-has-unmerged-target? targets)
        (xit-open-conflict-targets targets)
        (let ([res (git-stage-targets! *xit-dir* targets)])
          (if (hash-ref res 'success)
            (begin
              (xit-info (hash-ref res 'message))
              (refresh-git-buffer!))
            (xit-error (hash-ref res 'message))))))))

;;@doc
;; Unstage every selected file in the git buffer (undo staging for a selection)
(define (git-unstage-selection)
  (unless (git-buffer-alive?)
    (xit-error "No active git buffer"))
  (when (git-buffer-alive?)
    (let ([res (git-unstage-targets! *xit-dir* (current-selection-targets))])
      (if (hash-ref res 'success)
        (begin
          (xit-info (hash-ref res 'message))
          (refresh-git-buffer!))
        (xit-error (hash-ref res 'message))))))

;;@doc
;; Stage file or section under cursor, or all selected files when a selection
;; spans more than one line (or mark conflict as resolved)
(define (git-stage)
  (unless (git-buffer-alive?)
    (xit-error "No active git buffer"))
  (when (git-buffer-alive?)
    (if (> (length (current-selection-line-numbers)) 1)
      (git-stage-selection)
      (let ([target (current-buffer-target)])
        (if (xit-unmerged-target? target)
          (xit-open-conflict-targets (list target))
          (let ([res (git-stage-target! *xit-dir* target)])
            (if (hash-ref res 'success)
              (begin
                (xit-info (hash-ref res 'message))
                (refresh-git-buffer!))
              (xit-error (hash-ref res 'message)))))))))

;;@doc
;; Enter opens the block conflict diff for an unmerged/conflicted target.
;; Tab is the only key that folds/unfolds inline diffs.
(define (git-activate-target)
  (unless (git-buffer-alive?)
    (xit-error "No active git buffer"))
  (when (git-buffer-alive?)
    (let ([target (current-buffer-target)])
      (cond
        [(xit-unmerged-target? target)
          (xit-open-conflict-targets (list target))]
        [(eq? (hash-ref target 'type) 'commit)
          (git-diff)]
        [else
          (refresh-git-buffer!)
          (xit-info "Enter opens conflicts only; press tab to fold/unfold diff")]))))

;;@doc
;; Unstage file or section under cursor, or all selected files when a selection
;; spans more than one line
(define (git-unstage)
  (unless (git-buffer-alive?)
    (xit-error "No active git buffer"))
  (when (git-buffer-alive?)
    (if (> (length (current-selection-line-numbers)) 1)
      (git-unstage-selection)
      (let ([res (git-unstage-target! *xit-dir* (current-buffer-target))])
        (if (hash-ref res 'success)
          (begin
            (xit-info (hash-ref res 'message))
            (refresh-git-buffer!))
          (xit-error (hash-ref res 'message)))))))

;;@doc
;; Toggle staging for file or section under cursor
(define (git-toggle-stage)
  (unless (git-buffer-alive?)
    (xit-error "No active git buffer"))
  (when (git-buffer-alive?)
    (let* ([target (current-buffer-target)]
           [res (git-toggle-stage-target! *xit-dir* target)])
      (if (hash-ref res 'success)
        (begin
          (xit-info (hash-ref res 'message))
          (refresh-git-buffer!))
        (xit-error (hash-ref res 'message))))))

;;@doc
;; Stage all changes in repository
(define (git-stage-all)
  (unless *xit-dir*
    (set! *xit-dir* (git-repo-root (get-helix-cwd))))
  (if *xit-dir*
    (let ([res (git-stage-all! *xit-dir*)])
      (if (hash-ref res 'success)
        (begin
          (xit-info (hash-ref res 'message))
          (when (git-buffer-alive?) (refresh-git-buffer!)))
        (xit-error (hash-ref res 'message))))
    (xit-error "Not in a git repository")))

;;@doc
;; Unstage all changes in repository
(define (git-unstage-all)
  (unless *xit-dir*
    (set! *xit-dir* (git-repo-root (get-helix-cwd))))
  (if *xit-dir*
    (let ([res (git-unstage-all! *xit-dir*)])
      (if (hash-ref res 'success)
        (begin
          (xit-info (hash-ref res 'message))
          (when (git-buffer-alive?) (refresh-git-buffer!)))
        (xit-error (hash-ref res 'message))))
    (xit-error "Not in a git repository")))

;;@doc
;; Ask for confirmation before discarding the file/section under cursor, or
;; every selected file when a Helix selection spans multiple lines.
;; On a commit line, confirms and drops (deletes) that commit from history.
(define (git-discard)
  (unless (git-buffer-alive?)
    (xit-error "No active git buffer"))
  (when (git-buffer-alive?)
    (let* ([line-numbers (current-selection-line-numbers)]
           [multi? (> (length line-numbers) 1)]
           [targets (if multi?
                     (targets-for-lines line-numbers)
                     (list (current-buffer-target)))]
           [commit-targets (filter (lambda (target)
                                    (eq? (hash-ref target 'type) 'commit))
                            targets)]
           [entries (filter (lambda (target)
                             (eq? (hash-ref target 'type) 'entry))
                     targets)])
      (if (and (not multi?) (pair? commit-targets))
        (let* ([commit (car commit-targets)]
               [hash (hash-ref commit 'hash)]
               [subject (hash-ref commit 'subject)])
          (xit-modal-confirm! " Drop commit "
            (string-append "Drop " hash " " subject "?")
            (lambda (confirmed?)
              (when confirmed?
                (let ([res (git-commit-drop! *xit-dir* hash)])
                  (if (hash-ref res 'success)
                    (begin
                      (xit-info (hash-ref res 'message))
                      (refresh-git-buffer!))
                    (xit-error (hash-ref res 'message))))))))
        (let ([label (cond
                      [multi?
                        (string-append "Discard "
                          (number->string (length entries))
                          " selected file(s)?")]
                      [(pair? entries)
                        (string-append "Discard " (hash-ref (car entries) 'path)
                          "?")]
                      [else "Discard this section?"])])
          (if (and multi? (null? entries))
            (xit-error "Nothing to discard in selection")
            (xit-modal-confirm! " Discard " label
              (lambda (confirmed?)
                (when confirmed?
                  (let* ([chosen (if multi? entries targets)]
                         [results (map (lambda (target)
                                        (git-discard-target! *xit-dir* target))
                                   chosen)]
                         [failed (filter (lambda (res)
                                          (not (hash-ref res 'success)))
                                  results)])
                    (if (null? failed)
                      (begin
                        (xit-info
                          (if multi?
                            (string-append "Discarded "
                              (number->string (length results))
                              " file(s)")
                            (hash-ref (car results) 'message)))
                        (refresh-git-buffer!))
                      (xit-error (hash-ref (car failed) 'message))))))))))))
  void)

;;@doc
;; Open file under cursor in Helix (or resolve conflict markers manually)
(define (git-open)
  (unless (git-buffer-alive?)
    (xit-error "No active git buffer"))
  (when (git-buffer-alive?)
    (let ([target (current-buffer-target)])
      (cond
        [(eq? (hash-ref target 'type) 'entry)
          (helix.open (path-join *xit-dir* (hash-ref target 'path)))]
        [(eq? (hash-ref target 'type) 'commit)
          (git-diff)]
        [else
          (xit-info "No file under cursor to open")]))))

;;@doc
;; Toggle the inline diff under the file under cursor (fold/unfold)
(define (git-fold-toggle)
  (unless (git-buffer-alive?)
    (xit-error "No active git buffer"))
  (when (git-buffer-alive?)
    (let* ([target (current-buffer-target)]
           [line (get-current-line-number)]
           [type (hash-ref target 'type)])
      (cond
        [(eq? type 'entry)
          (let ([path (hash-ref target 'path)])
            (set! *xit-expanded-paths*
              (if (member path *xit-expanded-paths*)
                (filter (lambda (p) (not (string=? p path))) *xit-expanded-paths*)
                (cons path *xit-expanded-paths*)))
            (refresh-git-buffer! line #true))]
        [(eq? type 'commit) (git-diff)]
        [else (xit-info "No file under cursor to fold")]))))

;;@doc
;; Refresh the git status buffer
(define (git-refresh)
  (if (git-buffer-alive?)
    (begin
      (refresh-git-buffer! #false #false #true)
      (xit-info "Status refreshed"))
    (xit-error "No active git buffer")))

;;@doc
;; Toggle keybinding cheat sheet in git buffer
(define (git-help)
  (if (git-buffer-alive?)
    (begin
      (set! *xit-show-help* (not *xit-show-help*))
      (refresh-git-buffer! #false #true))
    (xit-error "No active git buffer")))

;;@doc
;; Close the active git buffer (both diff panes when split) and reload files
;; changed by git operations.
(define (git-close)
  (let* ([current (xit-current-doc-id)]
         [in-diff-split? (and *xit-diff-split?*
                          (or (equal? current *xit-diff-doc-id*)
                            (equal? current *xit-diff-new-doc-id*)))])
    (when in-diff-split?
      (xit-close-split! #true))
    (let ([current (xit-current-doc-id)])
      (when (and current (editor-doc-exists? current))
        (helix.buffer-close!))))
  (xit-reload-all!))

;;@doc
;; Save and apply buffer edits to git (oil-style buffer management)
(define (git-save)
  (unless (git-buffer-alive?)
    (xit-error "No active git buffer"))
  (when (and (git-buffer-alive?) *xit-dir*)
    (let* ([rope (editor->text *xit-doc-id*)]
           [text (text.rope->string rope)]
           [lines (split-many text "\n")]
           [curr-secs (parse-buffer-sections lines)]
           [actions (calculate-save-actions (or *xit-original-sections*
                                             (hash 'staged '() 'unstaged '() 'untracked '()))
                     curr-secs)]
           [to-stage (hash-ref actions 'stage)]
           [to-unstage (hash-ref actions 'unstage)]
           [to-discard (hash-ref actions 'discard)]
           [to-clean (hash-ref actions 'clean)])
      (define summaries '())
      ;; Staging
      (for-each
        (lambda (p)
          (let ([res (git-stage-target! *xit-dir* (hash 'type 'entry 'section 'unstaged 'path p))])
            (when (hash-ref res 'success)
              (set! summaries (cons (string-append "Staged " p) summaries)))))
        to-stage)
      ;; Unstaging
      (for-each
        (lambda (p)
          (let ([res (git-unstage-target! *xit-dir* (hash 'type 'entry 'section 'staged 'path p))])
            (when (hash-ref res 'success)
              (set! summaries (cons (string-append "Unstaged " p) summaries)))))
        to-unstage)
      ;; Discarding
      (for-each
        (lambda (p)
          (let ([res (git-discard-target! *xit-dir* (hash 'type 'entry 'section 'unstaged 'path p))])
            (when (hash-ref res 'success)
              (set! summaries (cons (string-append "Discarded " p) summaries)))))
        to-discard)
      ;; Cleaning untracked
      (for-each
        (lambda (p)
          (let ([res (git-discard-target! *xit-dir* (hash 'type 'entry 'section 'untracked 'path p))])
            (when (hash-ref res 'success)
              (set! summaries (cons (string-append "Deleted " p) summaries)))))
        to-clean)
      (if (null? summaries)
        (xit-info "No changes to apply")
        (xit-info (string-join (reverse summaries) ", ")))
      (refresh-git-buffer!))))

(unless *xit-auto-refresh-hook-registered?*
  (set! *xit-auto-refresh-hook-registered?* #true)
  (register-hook 'terminal-focus-gained
    (lambda () (xit-auto-refresh!))))

;;@doc
;; Drop (delete) the selected commit in the graph/status commit view
(define (git-graph-drop)
  (unless *xit-dir*
    (set! *xit-dir* (git-repo-root (get-helix-cwd))))
  (let ([commit (current-selected-commit)]
        [dir (or (current-selected-commit-dir) *xit-dir*)])
    (if (and commit dir)
      (let ([hash (hash-ref commit 'full)]
            [short (hash-ref commit 'hash)]
            [subject (hash-ref commit 'subject)])
        (xit-modal-confirm! " Drop commit "
          (string-append "Drop " short " " subject "?")
          (lambda (confirmed?)
            (when confirmed?
              (let ([res (git-commit-drop! dir hash)])
                (if (hash-ref res 'success)
                  (begin
                    (xit-info (hash-ref res 'message))
                    (xit-refresh-open-buffers!))
                  (xit-error (hash-ref res 'message))))))))
      (xit-error "No commit under cursor")))
  void)

(define (git-resolve-theirs-or-tag)
  (if (and (git-buffer-alive?)
       (equal? (xit-current-doc-id) (xit-state-ref 'doc-id))
       (eq? (hash-ref (current-buffer-target) 'type) 'commit))
    (git-graph-tag)
    (git-resolve-theirs)))

(define XIT-UI-ACTIONS
  (list
    (cons "stage" git-stage)
    (cons "unstage" git-unstage)
    (cons "discard" git-discard)
    (cons "activate-target" git-activate-target)
    (cons "fold-toggle" git-fold-toggle)
    (cons "open" git-open)
    (cons "resolve-ours" git-resolve-ours)
    (cons "resolve-theirs-or-tag" git-resolve-theirs-or-tag)
    (cons "merge-continue" git-merge-continue)
    (cons "merge-abort" git-merge-abort)
    (cons "commit" git-commit)
    (cons "commit-amend" git-commit-amend)
    (cons "graph-reword" git-graph-reword)
    (cons "graph-tag" git-graph-tag)
    (cons "graph-drop" git-graph-drop)
    (cons "stage-all" git-stage-all)
    (cons "unstage-all" git-unstage-all)
    (cons "push" git-push)
    (cons "pull" git-pull)
    (cons "branches" git-branches)
    (cons "refresh" git-refresh)
    (cons "close" git-close)
    (cons "help" git-help)
    (cons "branches-checkout" git-branches-checkout)
    (cons "branches-diff" git-branches-diff)
    (cons "branches-create" git-branches-create)
    (cons "branches-delete" git-branches-delete)
    (cons "branches-rename" git-branches-rename)
    (cons "branches-merge" git-branches-merge)
    (cons "branches-refresh" git-branches-refresh)
    (cons "branches-close" git-branches-close)
    (cons "branches-help" git-branches-help)
    (cons "graph-refresh" git-graph-refresh)
    (cons "graph-close" git-graph-close)
    (cons "commit-abort" git-commit-abort)
    (cons "diff-toggle-split" git-diff-toggle-split)
    (cons "conflict-next" git-conflict-next)
    (cons "conflict-prev" git-conflict-prev)
    (cons "conflict-stage-block" git-conflict-stage-block)
    (cons "conflict-undo" git-conflict-undo)
    (cons "conflict-ours" git-conflict-ours)
    (cons "conflict-theirs" git-conflict-theirs)
    (cons "conflict-both" git-conflict-both)
    (cons "conflict-save" git-conflict-save)))

(define (xit-ui-action action-id)
  (let ([handler
          (let loop ([actions XIT-UI-ACTIONS])
            (cond
              [(null? actions) #false]
              [(string=? action-id (caar actions)) (cdar actions)]
              [else (loop (cdr actions))]))])
    (if handler
      (begin
        (handler)
        void)
      (xit-error (string-append "Unknown xit UI action: " action-id)))))
