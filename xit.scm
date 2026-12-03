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

(provide Git
  git
  git-stage
  git-unstage
  git-stage-selection
  git-unstage-selection
  git-toggle-stage
  git-stage-all
  git-unstage-all
  git-discard
  git-open
  git-fold-toggle
  git-activate-target
  git-diff
  git-resolve-ours
  git-resolve-theirs
  git-merge-continue
  git-merge-abort
  git-conflict-next
  git-conflict-prev
  git-conflict-ours
  git-conflict-theirs
  git-conflict-both
  git-conflict-save
  git-conflict-stage-block
  git-conflict-undo
  git-diff-toggle-split
  git-commit
  git-commit-amend
  git-commit-finish
  git-commit-abort
  git-commit-msg
  git-push
  git-pull
  git-refresh
  git-close
  git-help
  git-diff-selection
  git-branches
  git-branches-refresh
  git-branches-checkout
  git-branches-create
  git-branches-delete
  git-branches-rename
  git-branches-merge
  git-branches-diff
  git-branches-help
  git-branches-close
  git-branch-graph
  git-graph-refresh
  git-graph-reword
  git-graph-close
  git-save
  xit-info
  xit-error
  XIT-BUFFER-NAME
  XIT-COMMIT-BUFFER-NAME
  XIT-DIFF-BUFFER-NAME
  XIT-DIFF-NEW-BUFFER-NAME
  XIT-BRANCH-BUFFER-NAME
  XIT-GRAPH-BUFFER-NAME
  GIT-BUFFER-NAME
  GIT-COMMIT-BUFFER-NAME
  GIT-DIFF-BUFFER-NAME
  XIT-KEYMAPS
  XIT-COMMIT-KEYMAPS
  XIT-DIFF-KEYMAPS
  XIT-BRANCH-KEYMAPS
  XIT-GRAPH-KEYMAPS
  xit-install-buffer-keymap!)

;; Buffer names
(define XIT-BUFFER-NAME "*git*")
(define XIT-COMMIT-BUFFER-NAME "*git-commit*")
(define XIT-DIFF-BUFFER-NAME "*git-diff*")
(define XIT-DIFF-NEW-BUFFER-NAME "*git-diff-new*")
(define XIT-BRANCH-BUFFER-NAME "*git-branches*")
(define XIT-GRAPH-BUFFER-NAME "*git-graph*")

;; Git's standard scissors line. Everything below it in the commit editor is a
;; display-only staged diff preview; Helix's git-commit grammar injects the diff
;; highlighter here, and xit truncates the message before passing it to git.
(define XIT-COMMIT-DIFF-SEPARATOR
  "# ------------------------ >8 ------------------------")

(define GIT-BUFFER-NAME XIT-BUFFER-NAME)
(define GIT-COMMIT-BUFFER-NAME XIT-COMMIT-BUFFER-NAME)
(define GIT-DIFF-BUFFER-NAME XIT-DIFF-BUFFER-NAME)
(define GIT-DIFF-NEW-BUFFER-NAME XIT-DIFF-NEW-BUFFER-NAME)
(define GIT-BRANCH-BUFFER-NAME XIT-BRANCH-BUFFER-NAME)
(define GIT-GRAPH-BUFFER-NAME XIT-GRAPH-BUFFER-NAME)

;; =============================================================================
;; Keymap Definition Hashes (Configurable)
;; =============================================================================

;; The same bindings are installed for normal and select mode: Helix uses a
;; separate keymap once `v` starts a selection, so `s`, `u` and `D` must be
;; present in both for the selection workflow to work.
(define XIT-BUFFER-KEYS
  (hash
    "s"
    ":git-stage"
    "u"
    ":git-unstage"
    "D"
    ":git-discard"
    "ret"
    ":git-fold-toggle"
    "tab"
    ":git-fold-toggle"
    "o"
    ":git-open"
    "O"
    ":git-resolve-ours"
    "T"
    ":git-resolve-theirs"
    "M"
    ":git-merge-continue"
    "X"
    ":git-merge-abort"
    "c"
    ":git-commit"
    "C"
    ":git-commit-amend"
    "R"
    ":git-graph-reword"
    "S"
    ":git-stage-all"
    "U"
    ":git-unstage-all"
    "P"
    ":git-push"
    "p"
    ":git-pull"
    "B"
    ":git-branches"
    "r"
    ":git-refresh"
    "q"
    ":git-close"
    "?"
    ":git-help"))

(define XIT-KEYMAPS
  (hash "normal" XIT-BUFFER-KEYS "select" XIT-BUFFER-KEYS))

(define XIT-BRANCH-BUFFER-KEYS
  (hash
    "ret"
    ":git-branches-checkout"
    "tab"
    ":git-branches-diff"
    "c"
    ":git-branches-create"
    "D"
    ":git-branches-delete"
    "R"
    ":git-branches-rename"
    "M"
    ":git-branches-merge"
    "p"
    ":git-pull"
    "P"
    ":git-push"
    "r"
    ":git-branches-refresh"
    "q"
    ":git-branches-close"
    "?"
    ":git-branches-help"))

(define XIT-BRANCH-KEYMAPS
  (hash "normal" XIT-BRANCH-BUFFER-KEYS "select" XIT-BRANCH-BUFFER-KEYS))

(define XIT-GRAPH-BUFFER-KEYS
  (hash
    "r"
    ":git-graph-refresh"
    "R"
    ":git-graph-reword"
    "q"
    ":git-graph-close"))

(define XIT-GRAPH-KEYMAPS
  (hash "normal" XIT-GRAPH-BUFFER-KEYS "select" XIT-GRAPH-BUFFER-KEYS))

;; Esc is deliberately left native here: repeated Esc presses collapse
;; selections and clear cursors, and must not abort the commit. Use q to abort.
(define XIT-COMMIT-KEYMAPS
  (hash
    "normal"
    (hash
      "q"
      ":git-commit-abort")))

(define XIT-DIFF-KEYMAPS
  (let ([keys
          (hash
            "q"
            ":git-close"
            "v"
            ":git-diff-toggle-split"
            "n"
            ":git-conflict-next"
            "p"
            ":git-conflict-prev"
            "O"
            ":git-conflict-ours"
            "T"
            ":git-conflict-theirs"
            "B"
            ":git-conflict-both"
            "s"
            ":git-conflict-save")])
    (hash "normal" keys "select" keys)))

;; Install a buffer-local keymap that inherits the current global keys. Called
;; when a xit buffer is created so the required keymaps work without any setup
;; in init.scm, while preserving keys like <space>g and normal navigation.
(define (xit-install-buffer-keymap! label bindings)
  (set-global-buffer-or-extension-keymap
    (hash label (merge-keybindings (deep-copy-global-keybindings) bindings)))
  void)

;; Internal state
(define *xit-dir* #false)
(define *xit-doc-id* #false)
(define *xit-commit-doc-id* #false)
(define *xit-diff-doc-id* #false)
(define *xit-branch-doc-id* #false)
(define *xit-graph-doc-id* #false)
(define *xit-original-sections* #false)
(define *xit-show-help* #false)
(define *xit-branch-show-help* #false)
(define *xit-branch-picker-sources* '())
(define *xit-branch-picker-index* 0)
(define *xit-branch-picker-query* "")
(define *xit-branch-picker-open?* #false)
(define XIT-BRANCH-PICKER-COMPONENT-NAME "xit-branch-source-picker")
(define XIT-BRANCH-PICKER-MAX-ROWS 8)
(struct XitBranchPickerState ())
(struct XitBranchPickerLayout
  (x y width height visible selected start count filtered footer input-prefix
    query-display))
(define *xit-modal-open?* #false)
(define *xit-modal-mode* 'input)
(define *xit-modal-title* "")
(define *xit-modal-label* "")
(define *xit-modal-buffer* "")
(define *xit-modal-cursor-index* 0)
(define *xit-modal-scroll-offset* 0)
(define *xit-modal-width* 36)
(define *xit-modal-confirm-index* 1)
(define *xit-modal-callback* #false)
(define XIT-MODAL-COMPONENT-NAME "xit-modal")
(struct XitModalState ())
(struct XitModalLayout (x y width height content hint))
(define *xit-commit-amend?* #false)
(define *xit-commit-reword?* #false)
(define *xit-commit-reword-hash* #false)
(define *xit-commit-path* #false)
(define *xit-commit-finishing?* #false)
(define *xit-save-hook-registered?* #false)
(define *xit-auto-refresh-hook-registered?* #false)
(define *xit-remote-busy?* #false)
(define *xit-expanded-paths* '())
(define *xit-diff-text* "")
(define *xit-diff-new-doc-id* #false)
(define *xit-diff-split?* #false)
(define *xit-conflict-path* #false)
(define *xit-conflict-head-label* "HEAD")
(define *xit-conflict-incoming-label* "incoming")
(define *xit-conflict-text* "")
(define *xit-conflict-blocks* '())
(define *xit-conflict-choices* '())
(define *xit-conflict-index* 0)

;; Notifications via notify.hx
(define (xit-info msg)
  (notify msg #:title "xit.hx"))

(define (xit-error msg)
  (notify msg #:severity 'error #:title "xit.hx"))

;; Check whether a language id is configured in Helix.
(define (xit-language-configured? language)
  (with-handler (lambda (_) #f)
    (if (get-language-config language) #t #f)))

;; Apply a Helix language automatically to the focused buffer. If the language
;; is not configured, use the optional fallback (e.g. git-diff -> diff).
;; A missing grammar should never break the git UI.
(define (xit-set-buffer-language! language [fallback #f])
  (let ([chosen (if (xit-language-configured? language)
                 language
                 (or fallback language))])
    (with-handler (lambda (_) void)
      (helix.set-language chosen))
    ;; Return void so Helix does not print the result in the status line.
    void))

(define (xit-read-file-text path)
  (call-with-input-file path
    (lambda (port)
      (let loop ([lines '()])
        (let ([line (read-line port)])
          (if (eof-object? line)
            (string-join (reverse lines) "\n")
            (loop (cons line lines))))))))

(define (xit-write-file-text! path text)
  (when (path-exists? path)
    (delete-file! path))
  (call-with-output-file path
    (lambda (out) (display text out)))
  void)

(define (xit-replace-doc-text! doc-id text language)
  (when (and doc-id (editor-doc-exists? doc-id))
    (editor-switch-action! doc-id (Action/Replace))
    (select_all)
    (replace-selection-with text)
    (collapse_selection)
    (helix.goto-line 1)
    (xit-set-buffer-language! language "diff"))
  void)

;; Reload every open file from disk after operations that change files outside
;; Helix (commit, abort/close, pull). Scratch buffers are ignored by Helix.
(define (xit-reload-all!)
  (with-handler (lambda (_) void)
    (helix.reload-all))
  void)

;; =============================================================================
;; Helix Editor Buffer Lifecycle
;; =============================================================================

(define (git-buffer-alive?)
  (and *xit-doc-id* (editor-doc-exists? *xit-doc-id*)))

(define (commit-buffer-alive?)
  (and *xit-commit-doc-id* (editor-doc-exists? *xit-commit-doc-id*)))

(define (diff-buffer-alive?)
  (and *xit-diff-doc-id* (editor-doc-exists? *xit-diff-doc-id*)))

(define (branch-buffer-alive?)
  (and *xit-branch-doc-id* (editor-doc-exists? *xit-branch-doc-id*)))

(define (graph-buffer-alive?)
  (and *xit-graph-doc-id* (editor-doc-exists? *xit-graph-doc-id*)))

(define (xit-focus-doc! doc-id)
  (when (and doc-id (editor-doc-exists? doc-id))
    (editor-switch-action! doc-id (Action/Replace)))
  void)

(define (xit-current-doc-id)
  (with-handler (lambda (_) #false)
    (editor->doc-id (editor-focus))))

(define (xit-line-at lines n)
  (if (and (>= n 0) (< n (length lines)))
    (list-ref lines n)
    ""))

;; Refresh the status buffer content
(define (refresh-git-buffer! [target-line #false])
  (when (and *xit-dir* (git-buffer-alive?))
    (let* ([head-info (git-head-info *xit-dir*)]
           [entries (git-status-entries *xit-dir*)]
           [commits (git-recent-commits *xit-dir*)]
           [text-buf (format-status-buffer *xit-dir* head-info entries commits
                      *xit-show-help*
                      *xit-expanded-paths*)]
           [lines (split-many text-buf "\n")]
           [cur-line (or target-line (get-current-line-number))]
           [safe-line (max 0 (min cur-line (- (length lines) 1)))])
      ;; Store original state for buffer-editing diffing
      (set! *xit-original-sections*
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
      (helix.goto-line (+ safe-line 1)))))

; Refresh the branch manager buffer.
(define (refresh-branch-buffer! [target-line #false])
  (when (and *xit-dir* (branch-buffer-alive?))
    (let* ([head-info (git-head-info *xit-dir*)]
           [branches (git-branch-list *xit-dir*)]
           [text-buf (format-branch-buffer *xit-dir* head-info branches
                      *xit-branch-show-help*)]
           [lines (split-many text-buf "\n")]
           [cur-line (or target-line (get-current-line-number))]
           [safe-line (max 0 (min cur-line (- (length lines) 1)))])
      (select_all)
      (replace-selection-with text-buf)
      (collapse_selection)
      (helix.goto-line (+ safe-line 1)))))

;; Refresh the full commit graph buffer.
(define (refresh-graph-buffer! [target-line #false])
  (when (and *xit-dir* (graph-buffer-alive?))
    (let* ([head-info (git-head-info *xit-dir*)]
           [commits (git-recent-commits *xit-dir*)]
           [text-buf (format-graph-buffer head-info commits)]
           [lines (split-many text-buf "\n")]
           [cur-line (or target-line (get-current-line-number))]
           [safe-line (max 0 (min cur-line (- (length lines) 1)))])
      (select_all)
      (replace-selection-with text-buf)
      (collapse_selection)
      (helix.goto-line (+ safe-line 1)))))

;; Refresh every xit buffer that is currently open, restoring the original
;; focus afterwards so background operations do not yank the user away.
(define (xit-refresh-open-buffers!)
  (let ([original (with-handler (lambda (_) #false)
                   (editor->doc-id (editor-focus)))])
    (when (git-buffer-alive?)
      (xit-focus-doc! *xit-doc-id*)
      (refresh-git-buffer!))
    (when (branch-buffer-alive?)
      (xit-focus-doc! *xit-branch-doc-id*)
      (refresh-branch-buffer!))
    (when (graph-buffer-alive?)
      (xit-focus-doc! *xit-graph-doc-id*)
      (refresh-graph-buffer!))
    (when (and original (editor-doc-exists? original))
      (xit-focus-doc! original)))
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

;; Open or focus the git status buffer
(define (open-git-for-dir dir)
  (let* ([canonical (with-handler (lambda (_) dir) (canonicalize-path dir))]
         [repo-root (git-repo-root canonical)])
    (if (not repo-root)
      (xit-error (string-append "Not a git repository: " canonical))
      (begin
        (set! *xit-dir* repo-root)
        (if (git-buffer-alive?)
          (begin
            (editor-switch-action! *xit-doc-id* (Action/Replace))
            (refresh-git-buffer!)
            (xit-set-buffer-language! "xit" "git-commit"))
          (begin
            (helix.new)
            (enqueue-thread-local-callback
              (lambda ()
                (let* ([view-id (editor-focus)]
                       [doc-id (editor->doc-id view-id)])
                  (set! *xit-doc-id* doc-id)
                  (set-scratch-buffer-name! XIT-BUFFER-NAME)
                  (xit-install-buffer-keymap! XIT-BUFFER-NAME XIT-KEYMAPS)
                  (helix.keymaps.#%add-reverse-mapping (doc-id->usize doc-id) XIT-BUFFER-NAME)
                  (refresh-git-buffer! 4)
                  (xit-set-buffer-language! "xit" "git-commit"))))))))))

; Open or focus the branch manager buffer.
(define (open-branch-buffer-for-dir dir)
  (let* ([canonical (with-handler (lambda (_) dir) (canonicalize-path dir))]
         [repo-root (git-repo-root canonical)])
    (if (not repo-root)
      (xit-error (string-append "Not a git repository: " canonical))
      (begin
        (set! *xit-dir* repo-root)
        (if (branch-buffer-alive?)
          (begin
            (xit-focus-doc! *xit-branch-doc-id*)
            (refresh-branch-buffer!))
          (begin
            (helix.new)
            (enqueue-thread-local-callback
              (lambda ()
                (let* ([view-id (editor-focus)]
                       [doc-id (editor->doc-id view-id)])
                  (set! *xit-branch-doc-id* doc-id)
                  (set-scratch-buffer-name! XIT-BRANCH-BUFFER-NAME)
                  (xit-install-buffer-keymap! XIT-BRANCH-BUFFER-NAME XIT-BRANCH-KEYMAPS)
                  (helix.keymaps.#%add-reverse-mapping (doc-id->usize doc-id) XIT-BRANCH-BUFFER-NAME)
                  (refresh-branch-buffer! 7)
                  (xit-set-buffer-language! "xit" "git-commit"))))))))))

;; Open or focus the full branch graph buffer.
(define (open-graph-buffer-for-dir dir)
  (let* ([canonical (with-handler (lambda (_) dir) (canonicalize-path dir))]
         [repo-root (git-repo-root canonical)])
    (if (not repo-root)
      (xit-error (string-append "Not a git repository: " canonical))
      (begin
        (set! *xit-dir* repo-root)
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
                  (xit-install-buffer-keymap! XIT-GRAPH-BUFFER-NAME XIT-GRAPH-KEYMAPS)
                  (helix.keymaps.#%add-reverse-mapping (doc-id->usize doc-id) XIT-GRAPH-BUFFER-NAME)
                  (refresh-graph-buffer! 4)
                  (xit-set-buffer-language! "xit" "git-commit"))))))))))

;; Branch name on the current line of *git-branches*.
(define (current-branch-buffer-name)
  (let ([fallback (if *xit-dir*
                   (hash-ref (git-head-info *xit-dir*) 'branch)
                   "HEAD")])
    (if (branch-buffer-alive?)
      (let* ([rope (editor->text *xit-branch-doc-id*)]
             [text (text.rope->string rope)]
             [lines (split-many text "\n")]
             [line (xit-line-at lines (get-current-line-number))]
             [name (parse-branch-line line)])
        (or name fallback))
      fallback)))

;; Get the target under the current cursor in *git* buffer
(define (current-buffer-target)
  (if (git-buffer-alive?)
    (let* ([rope (editor->text *xit-doc-id*)]
           [text (text.rope->string rope)]
           [lines (split-many text "\n")]
           [line-n (get-current-line-number)])
      (parse-line-target lines line-n))
    (hash 'type 'none)))

(define (current-graph-buffer-commit)
  (if (and *xit-dir* (graph-buffer-alive?))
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
        (let loop ([commits (git-recent-commits *xit-dir*)])
          (cond
            [(null? commits) #false]
            [(string=? short-hash (hash-ref (car commits) 'hash)) (car commits)]
            [else (loop (cdr commits))]))
        #false))
    #false))

(define (commit-by-short-hash short-hash)
  (if (and *xit-dir* short-hash)
    (let loop ([commits (git-recent-commits *xit-dir*)])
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
         (equal? current *xit-doc-id*)
         (git-buffer-alive?))
        (current-status-buffer-commit)]
      [else #false])))

;; Remove duplicate line numbers, keeping their original order.
(define (xit-unique-lines lines)
  (let loop ([remaining lines] [seen '()] [result '()])
    (cond
      [(null? remaining) (reverse result)]
      [(member (car remaining) seen) (loop (cdr remaining) seen result)]
      [else (loop (cdr remaining)
             (cons (car remaining) seen)
             (cons (car remaining) result))])))

;; All 0-indexed lines covered by the current Helix selection in *git*.
;; A single cursor yields one line; a vertical selection or multiple cursors
;; yield every line they touch.
(define (current-selection-line-numbers)
  (if (git-buffer-alive?)
    (let* ([rope (editor->text *xit-doc-id*)]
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

;; Resolve the targets for an explicit list of 0-indexed lines.
(define (targets-for-lines line-numbers)
  (if (git-buffer-alive?)
    (let* ([rope (editor->text *xit-doc-id*)]
           [lines (split-many (text.rope->string rope) "\n")])
      (map (lambda (ln) (parse-line-target lines ln)) line-numbers))
    '()))

(define (current-selection-targets)
  (targets-for-lines (current-selection-line-numbers)))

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
            (let ([unmerged (hash-ref (git-status-entries *xit-dir*) 'unmerged)])
              (if (null? unmerged) #false (cdr (car unmerged)))))])
    (if path
      (begin
        (git-conflict-open! path)
        (xit-info "Choose a line or V-select a block, then press s"))
      (xit-error "Open an unmerged file to resolve its conflicts"))))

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
;; Enter opens the block conflict diff; tab still toggles the inline diff.
(define (git-activate-target)
  (unless (git-buffer-alive?)
    (xit-error "No active git buffer"))
  (when (git-buffer-alive?)
    (let ([target (current-buffer-target)])
      (if (xit-unmerged-target? target)
        (xit-open-conflict-targets (list target))
        (git-fold-toggle)))))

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
(define (git-discard)
  (unless (git-buffer-alive?)
    (xit-error "No active git buffer"))
  (when (git-buffer-alive?)
    (let* ([line-numbers (current-selection-line-numbers)]
           [multi? (> (length line-numbers) 1)]
           [targets (if multi?
                     (targets-for-lines line-numbers)
                     (list (current-buffer-target)))]
           [entries (filter (lambda (target)
                             (eq? (hash-ref target 'type) 'entry))
                     targets)]
           [label (cond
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
                  (xit-error (hash-ref (car failed) 'message))))))))))
  void)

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
               [res (git-resolve-ours! *xit-dir* path)])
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
               [res (git-resolve-theirs! *xit-dir* path)])
          (if (hash-ref res 'success)
            (begin
              (xit-info (hash-ref res 'message))
              (refresh-git-buffer!))
            (xit-error (hash-ref res 'message))))
        (xit-error "Cursor is not on an unmerged conflicted file")))))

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
            (refresh-git-buffer! line))]
        [(eq? type 'commit) (git-diff)]
        [else (xit-info "No file under cursor to fold")]))))

;; The split view keeps the main *git-diff* buffer as the left side and opens
;; one extra scratch buffer on the right, so Helix shows exactly two panes.
(define (xit-split-doc-alive?)
  (and *xit-diff-new-doc-id* (editor-doc-exists? *xit-diff-new-doc-id*)))

(define (xit-refresh-split! text)
  (when (and *xit-diff-split?* (not (xit-split-doc-alive?)))
    (set! *xit-diff-split?* #false))
  (when *xit-diff-split?*
    (let ([columns (split-diff-columns text)])
      (xit-replace-doc-text! *xit-diff-doc-id* (car columns) "diff")
      (xit-replace-doc-text! *xit-diff-new-doc-id* (cdr columns) "diff")))
  void)

(define (xit-close-split! [focus-main? #true])
  (when *xit-diff-split?*
    (when (xit-split-doc-alive?)
      (with-handler (lambda (_) void)
        (xit-focus-doc! *xit-diff-new-doc-id*)
        (helix.buffer-close!)))
    (set! *xit-diff-new-doc-id* #false)
    (set! *xit-diff-split?* #false)
    (when (diff-buffer-alive?)
      (xit-replace-doc-text! *xit-diff-doc-id* *xit-diff-text* "git-diff"))
    (when (and focus-main? (diff-buffer-alive?))
      (xit-focus-doc! *xit-diff-doc-id*)))
  void)

(define (xit-open-split!)
  (when (diff-buffer-alive?)
    (let ([columns (split-diff-columns *xit-diff-text*)])
      (xit-replace-doc-text! *xit-diff-doc-id* (car columns) "diff")
      (helix.vsplit-new)
      (enqueue-thread-local-callback
        (lambda ()
          (let ([new-doc (editor->doc-id (editor-focus))])
            (set! *xit-diff-new-doc-id* new-doc)
            (set-scratch-buffer-name! XIT-DIFF-NEW-BUFFER-NAME)
            (xit-install-buffer-keymap! XIT-DIFF-NEW-BUFFER-NAME XIT-DIFF-KEYMAPS)
            (helix.keymaps.#%add-reverse-mapping
              (doc-id->usize new-doc)
              XIT-DIFF-NEW-BUFFER-NAME)
            (xit-replace-doc-text! new-doc (cdr columns) "diff")
            (set! *xit-diff-split?* #true))))))
  void)

;;@doc
;; Toggle the diff between one buffer and a real Helix vertical split (old left, new right)
(define (git-diff-toggle-split)
  (if *xit-diff-split?*
    (begin
      (xit-close-split!)
      (xit-info "Single diff view"))
    (if (diff-buffer-alive?)
      (begin
        (xit-open-split!)
        (xit-info "Split diff view: old left, new right"))
      (xit-error "No active diff buffer")))
  void)

;; Conflict diffs use a dedicated language so marker lines get their own colors.
(define (xit-diff-language)
  (if (and *xit-conflict-path* (pair? *xit-conflict-blocks*))
    "xit-conflict"
    "git-diff"))

;; Show diff text in the *git-diff* buffer, creating it on first use.
(define (xit-show-diff! diff-text)
  (set! *xit-diff-text* diff-text)
  (when (and *xit-diff-split?* (not (diff-buffer-alive?)))
    (xit-close-split! #false))
  (if (diff-buffer-alive?)
    (xit-replace-doc-text! *xit-diff-doc-id* diff-text (xit-diff-language))
    (begin
      (helix.new)
      (enqueue-thread-local-callback
        (lambda ()
          (let ([doc-id (editor->doc-id (editor-focus))])
            (set! *xit-diff-doc-id* doc-id)
            (set-scratch-buffer-name! XIT-DIFF-BUFFER-NAME)
            (xit-install-buffer-keymap! XIT-DIFF-BUFFER-NAME XIT-DIFF-KEYMAPS)
            (helix.keymaps.#%add-reverse-mapping
              (doc-id->usize doc-id)
              XIT-DIFF-BUFFER-NAME)
            (insert_string diff-text)
            (helix.goto-line 1)
            (xit-set-buffer-language! (xit-diff-language) "diff"))))))
  (xit-refresh-split! diff-text)
  void)

;;@doc
;; Show the combined diff for every selected file in the git buffer
(define (git-diff-selection)
  (unless (git-buffer-alive?)
    (xit-error "No active git buffer"))
  (when (git-buffer-alive?)
    (let* ([targets (filter (lambda (t) (eq? (hash-ref t 'type) 'entry))
                     (current-selection-targets))]
           [chunks (filter (lambda (text) (not (string=? (trim text) "")))
                    (map (lambda (t) (git-diff-target *xit-dir* t)) targets))])
      (if (null? chunks)
        (xit-info "No file diff in selection")
        (xit-show-diff! (string-join chunks "\n"))))))

;;@doc
;; Show git diff for selected entries, the file under cursor, or the whole repo
(define (git-diff)
  (unless (git-buffer-alive?)
    (let ([cwd (get-helix-cwd)])
      (when (git-repo? cwd)
        (set! *xit-dir* (git-repo-root cwd)))))
  (unless *xit-dir*
    (xit-error "Not in a git repository"))
  (when *xit-dir*
    (if (and (git-buffer-alive?) (> (length (current-selection-line-numbers)) 1))
      (git-diff-selection)
      (let* ([target (if (git-buffer-alive?)
                      (current-buffer-target)
                      (hash 'type 'none))]
             [diff-text (git-diff-target *xit-dir* target)])
        (if (and (eq? (hash-ref target 'type) 'entry)
             (eq? (hash-ref target 'section) 'unmerged))
          (git-conflict-open! (hash-ref target 'path))
          (if (string=? (trim diff-text) "")
            (xit-info "No diff to display")
            (xit-show-diff! diff-text)))))))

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
  (let loop ([remaining (split-many *xit-diff-text* "\n")] [i 0] [index -1])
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
  (let loop ([lines (split-many *xit-diff-text* "\n")]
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
           [line (xit-line-at (split-many *xit-diff-text* "\n") n)]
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
  (let loop ([lines (split-many *xit-diff-text* "\n")]
             [line 0]
             [seen -1])
    (cond
      [(null? lines) 0]
      [(starts-with? (car lines) "@@ conflict ")
        (if (= (+ seen 1) index)
          line
          (loop (cdr lines) (+ line 1) (+ seen 1)))]
      [else (loop (cdr lines) (+ line 1) seen)])))

(define (xit-render-conflict!)
  (when (xit-conflict-active?)
    (set! *xit-diff-text*
      (format-conflict-diff *xit-conflict-path* *xit-conflict-blocks*
        *xit-conflict-choices*
        *xit-conflict-index*
        *xit-conflict-head-label*
        *xit-conflict-incoming-label*
        *xit-conflict-text*))
    (xit-show-diff! *xit-diff-text*)
    (let ([line (xit-conflict-focused-line *xit-conflict-index*)])
      (enqueue-thread-local-callback
        (lambda () (helix.goto-line (+ line 1))))))
  void)

(define (git-conflict-open! path)
  (let* ([text (xit-read-file-text (path-join *xit-dir* path))]
         [blocks (parse-conflict-blocks text)])
    (if (null? blocks)
      (xit-error "No conflict markers in this file")
      (begin
        (set! *xit-conflict-path* path)
        (set! *xit-conflict-head-label*
          (or (hash-ref (git-head-info *xit-dir*) 'branch) "HEAD"))
        (set! *xit-conflict-incoming-label*
          (or (git-merge-branch-name *xit-dir*) "incoming"))
        (set! *xit-conflict-text* text)
        (set! *xit-conflict-blocks* blocks)
        (set! *xit-conflict-choices* (map (lambda (_) #false) blocks))
        (set! *xit-conflict-index* 0)
        (xit-render-conflict!))))
  void)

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
                     (xit-write-file-text! (path-join *xit-dir* path) resolved)
                     (git-stage-target! *xit-dir*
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
                (git-diff-target *xit-dir*
                  (hash 'type 'entry 'section 'staged 'path path)))
              (xit-refresh-open-buffers!)
              (xit-reload-all!))
            (xit-error (hash-ref res 'message)))))))
  void)

;;@doc
;; Continue a merge after all conflict blocks are resolved and staged
(define (git-merge-continue)
  (unless *xit-dir*
    (set! *xit-dir* (git-repo-root (get-helix-cwd))))
  (when *xit-dir*
    (if (not (git-merge-in-progress? *xit-dir*))
      (xit-error "No merge in progress")
      (let ([unmerged (hash-ref (git-status-entries *xit-dir*) 'unmerged)])
        (if (pair? unmerged)
          (xit-error "Conflicts are still unresolved")
          (let ([res (git-merge-continue! *xit-dir*)])
            (if (hash-ref res 'ok)
              (begin
                (xit-info "Merge complete")
                (xit-refresh-open-buffers!)
                (xit-reload-all!))
              (xit-error (hash-ref res 'stderr))))))))
  void)

;;@doc
;; Abort the merge currently in progress
(define (git-merge-abort)
  (unless *xit-dir*
    (set! *xit-dir* (git-repo-root (get-helix-cwd))))
  (when *xit-dir*
    (if (not (git-merge-in-progress? *xit-dir*))
      (xit-error "No merge in progress")
      (let ([res (git-merge-abort! *xit-dir*)])
        (if (hash-ref res 'ok)
          (begin
            (xit-info "Merge aborted")
            (xit-refresh-open-buffers!)
            (xit-reload-all!))
          (xit-error (hash-ref res 'stderr))))))
  void)

;; Run a blocking remote operation off the editor thread. `git-remote-async!`
;; calls back from its worker thread, so every Helix action (notifications and
;; buffer refresh) is marshalled back with `hx.with-context`.
(define (xit-remote! op-name start-msg done-msg args [reload-after? #false]
         [fallback-on-failure? #false]
         [notify? #true])
  (unless *xit-dir*
    (set! *xit-dir* (git-repo-root (get-helix-cwd))))
  (cond
    [(not *xit-dir*)
      (when notify? (xit-error "Not in a git repository"))]
    [*xit-remote-busy?*
      (when notify? (xit-error (string-append op-name " is already running")))]
    [else
      (set! *xit-remote-busy?* #true)
      (when notify? (xit-info start-msg))
      (git-remote-async!
        *xit-dir*
        args
        (lambda (res)
          (hx.with-context
            (lambda ()
              (set! *xit-remote-busy?* #false)
              (if (hash-ref res 'ok)
                (begin
                  (when notify? (xit-info done-msg))
                  (xit-auto-refresh!)
                  (when reload-after? (xit-reload-all!)))
                (if fallback-on-failure?
                  (begin
                    (when notify?
                      (xit-info "Fetch unavailable; showing cached remote refs"))
                    (xit-auto-refresh!))
                  (let ([err (trim (hash-ref res 'stderr))]
                        [out (trim (hash-ref res 'stdout))])
                    (xit-error (if (string=? err "") out err)))))))))
      void]))

;; Fetch remote refs before rendering branch tracking information.
(define (git-branches-fetch [notify? #true])
  (xit-remote! "Fetch" "Fetching branches..." "Branches refreshed"
    '("fetch" "--all" "--prune")
    #false
    #true
    notify?))

;@doc
;; Open or focus the branch manager buffer
(define (git-branches)
  (unless *xit-dir*
    (set! *xit-dir* (git-repo-root (get-helix-cwd))))
  (if *xit-dir*
    (begin
      (open-branch-buffer-for-dir *xit-dir*)
      (git-branches-fetch #false))
    (xit-error "Not in a git repository")))

;;@doc
;; Refresh the branch manager buffer
(define (git-branches-refresh)
  (unless *xit-dir*
    (set! *xit-dir* (git-repo-root (get-helix-cwd))))
  (if (branch-buffer-alive?)
    (git-branches-fetch)
    (xit-error "No active branch buffer")))

(define (git-branches-checkout-name! name)
  (let ([res (git-branch-checkout! *xit-dir* name)])
    (if (hash-ref res 'success)
      (begin
        (xit-info (hash-ref res 'message))
        (xit-refresh-open-buffers!)
        (xit-reload-all!))
      (xit-error (hash-ref res 'message)))))

;;@doc
;; Check out the branch under the cursor
(define (git-branches-checkout)
  (unless *xit-dir*
    (set! *xit-dir* (git-repo-root (get-helix-cwd))))
  (when *xit-dir*
    (git-branches-checkout-name! (current-branch-buffer-name)))
  void)

(define (git-branches-create-named! name start track?)
  (when (and name (not (string=? (trim name) "")))
    (let ([res (git-branch-create! *xit-dir* (trim name) start track?)])
      (if (hash-ref res 'success)
        (begin
          (xit-info (hash-ref res 'message))
          (xit-refresh-open-buffers!)
          (xit-reload-all!))
        (xit-error (hash-ref res 'message))))))

;;@doc
;; Prompt for a new local branch name from the checked-out branch
(define (git-branches-create-from! start track?)
  (xit-modal-input!
    " Create branch "
    (string-append "New branch from " start ": ")
    ""
    (lambda (name)
      (git-branches-create-named! name start track?))))

;; =============================================================================
;; Branch source picker
;; =============================================================================

(define (xit-branch-source label start track?)
  (hash 'label label 'start start 'track? track?))

(define (xit-branch-source-local local-start)
  (xit-branch-source (string-append "local    " local-start) local-start #false))

(define (xit-branch-source-remote remote-start)
  (xit-branch-source (string-append "remote   " remote-start) remote-start #true))

(define (xit-branch-picker-max-label-width sources)
  (let loop ([remaining sources] [best 0])
    (if (null? remaining)
      best
      (loop (cdr remaining)
        (max best (string-length (hash-ref (car remaining) 'label)))))))

(define (xit-branch-picker-truncate text width)
  (cond
    [(<= width 0) ""]
    [(<= (string-length text) width) text]
    [else
      (string-append (substring text 0 (max 0 (- width 1))) "…")]))

(define (xit-branch-picker-truncate-left text width)
  (cond
    [(<= width 0) ""]
    [(<= (string-length text) width) text]
    [else
      (string-append "…"
        (substring text
          (- (string-length text) (max 0 (- width 1)))
          (string-length text)))]))

(define (xit-branch-picker-string-contains? text needle)
  (let ([needle-len (string-length needle)]
        [len (string-length text)])
    (and (> needle-len 0)
      (let loop ([i 0])
        (cond
          [(> (+ i needle-len) len) #false]
          [(string=? (substring text i (+ i needle-len)) needle) #true]
          [else (loop (+ i 1))])))))

(define (xit-branch-picker-filtered-sources)
  (let ([query (string-downcase *xit-branch-picker-query*)])
    (if (string=? query "")
      *xit-branch-picker-sources*
      (filter
        (lambda (source)
          (xit-branch-picker-string-contains?
            (string-downcase (hash-ref source 'label))
            query))
        *xit-branch-picker-sources*))))

(define (xit-branch-picker-plain-char? event ch)
  (and (char? ch)
    (let ([modifier (key-event-modifier event)])
      (or (not modifier)
        (equal? modifier 0)
        (equal? modifier key-modifier-shift)))))

(define (xit-branch-picker-ctrl? event)
  (equal? (key-event-modifier event) key-modifier-ctrl))

(define (xit-branch-picker-shift? event)
  (equal? (key-event-modifier event) key-modifier-shift))

(define (xit-branch-picker-type! ch)
  (set! *xit-branch-picker-query*
    (string-append *xit-branch-picker-query* (string ch)))
  (set! *xit-branch-picker-index* 0))

(define (xit-branch-picker-backspace!)
  (let ([len (string-length *xit-branch-picker-query*)])
    (when (> len 0)
      (set! *xit-branch-picker-query*
        (substring *xit-branch-picker-query* 0 (- len 1)))))
  (set! *xit-branch-picker-index* 0))

(define (xit-branch-picker-wrap index count)
  (if (= count 0)
    index
    (let ([wrapped (modulo index count)])
      (if (< wrapped 0) (+ wrapped count) wrapped))))

(define (xit-branch-picker-dismiss!)
  (set! *xit-branch-picker-open?* #false)
  (set! *xit-branch-picker-sources* '())
  (set! *xit-branch-picker-query* "")
  (set! *xit-branch-picker-index* 0))

(define (xit-branch-picker-move! delta)
  (let ([count (length (xit-branch-picker-filtered-sources))])
    (when (> count 0)
      (set! *xit-branch-picker-index*
        (xit-branch-picker-wrap (+ *xit-branch-picker-index* delta) count)))))

(define (xit-branch-picker-select!)
  (let* ([sources (xit-branch-picker-filtered-sources)]
         [count (length sources)]
         [index *xit-branch-picker-index*])
    (when (> count 0)
      (let ([source (list-ref sources (max 0 (min index (- count 1))))])
        (xit-branch-picker-dismiss!)
        (enqueue-thread-local-callback
          (lambda ()
            (let ([start (hash-ref source 'start)]
                  [track? (hash-ref source 'track?)])
              (if track?
                (git-branches-checkout-name! start)
                (git-branches-create-from! start track?)))))))))

(define (xit-branch-picker-open! sources)
  (when *xit-branch-picker-open?*
    (pop-last-component-by-name! XIT-BRANCH-PICKER-COMPONENT-NAME))
  (set! *xit-branch-picker-sources* sources)
  (set! *xit-branch-picker-index* 0)
  (set! *xit-branch-picker-query* "")
  (set! *xit-branch-picker-open?* #true)
  (push-component!
    (new-component! XIT-BRANCH-PICKER-COMPONENT-NAME
      (XitBranchPickerState)
      xit-branch-picker-render
      (hash "handle_event" xit-branch-picker-handle-event
        "cursor"
        xit-branch-picker-cursor))))

(define (xit-branch-picker-render-ready? rect)
  (and *xit-branch-picker-open?*
    (pair? *xit-branch-picker-sources*)
    (>= (area-width rect) 10)
    (>= (area-height rect) 6)))

(define (xit-branch-picker-layout rect)
  (let* ([filtered (xit-branch-picker-filtered-sources)]
         [count (length filtered)]
         [source-count (length *xit-branch-picker-sources*)]
         [max-rows (max 1 (min XIT-BRANCH-PICKER-MAX-ROWS
                           (- (area-height rect) 4)))]
         [visible (max 1 (min source-count max-rows))]
         [selected (if (= count 0)
                    -1
                    (max 0 (min *xit-branch-picker-index* (- count 1))))]
         [start (if (= count 0)
                 0
                 (max 0 (min (- selected (quotient visible 2))
                         (- count visible))))]
         [label-width
           (xit-branch-picker-max-label-width *xit-branch-picker-sources*)]
         [footer-base
           "type filter  tab move  enter select  esc"]
         [footer
           (cond
             [(> count visible)
               (string-append footer-base "  "
                 (number->string (+ selected 1))
                 "/"
                 (number->string count))]
             [else footer-base])]
         [available-width (max 6 (- (area-width rect) 4))]
         [width
           (max 6
             (min available-width
               (min 48
                 (max 34
                   (+ label-width 6)
                   (+ (string-length footer-base) 12)))))]
         [height (+ visible 4)]
         [x (+ (area-x rect)
             (max 0 (quotient (- (area-width rect) width) 2)))]
         [y (+ (area-y rect)
             (max 0 (quotient (- (area-height rect) height) 2)))]
         [input-prefix "Branch name: "]
         [query-width
           (max 0 (- width 2 (string-length input-prefix) 1))]
         [query-display
           (xit-branch-picker-truncate-left
             *xit-branch-picker-query*
             query-width)])
    (XitBranchPickerLayout x y width height visible selected start count
      filtered
      footer
      input-prefix
      query-display)))

(define (xit-branch-picker-render state rect frame)
  (when (xit-branch-picker-render-ready? rect)
    (let* ([layout (xit-branch-picker-layout rect)]
           [filtered (XitBranchPickerLayout-filtered layout)]
           [count (XitBranchPickerLayout-count layout)]
           [visible (XitBranchPickerLayout-visible layout)]
           [selected (XitBranchPickerLayout-selected layout)]
           [start (XitBranchPickerLayout-start layout)]
           [footer (XitBranchPickerLayout-footer layout)]
           [width (XitBranchPickerLayout-width layout)]
           [height (XitBranchPickerLayout-height layout)]
           [x (XitBranchPickerLayout-x layout)]
           [y (XitBranchPickerLayout-y layout)]
           [input-prefix (XitBranchPickerLayout-input-prefix layout)]
           [query-display (XitBranchPickerLayout-query-display layout)]
           [bg (theme-scope-ref "ui.menu")]
           [text (theme-scope-ref "ui.text")]
           [selected-style (theme-scope-ref "ui.menu.selected")]
           [border-style (theme-scope-ref "ui.window")])
      (buffer/clear-with frame (area x y width height) bg)
      (block/render frame (area x y width height)
        (make-block bg border-style "all" "rounded"))
      (frame-set-string! frame (+ x 2) y
        " Branches "
        (style-with-bold text))
      (buffer/clear-with frame
        (area (+ x 1) (+ y 1) (- width 2) 1)
        text)
      (frame-set-string! frame (+ x 1) (+ y 1)
        (string-append input-prefix query-display " ")
        text)
      (if (= count 0)
        (frame-set-string! frame (+ x 1) (+ y 2)
          "(no matches)"
          text)
        (let loop ([row 0])
          (when (< row visible)
            (when (< (+ start row) count)
              (let* ([source (list-ref filtered (+ start row))]
                     [label (hash-ref source 'label)]
                     [is-selected (equal? (+ start row) selected)]
                     [prefix (if is-selected "> " "  ")]
                     [line (string-append prefix
                            (xit-branch-picker-truncate label (- width 4)))]
                     [row-style (if is-selected selected-style text)])
                (buffer/clear-with frame
                  (area (+ x 1) (+ y 2 row) (- width 2) 1)
                  row-style)
                (frame-set-string! frame (+ x 1) (+ y 2 row) line row-style)))
            (loop (+ row 1)))))
      (frame-set-string! frame (+ x 1) (+ y visible 2)
        (xit-branch-picker-truncate footer (- width 2))
        text))))

(define (xit-branch-picker-cursor state rect)
  (if (xit-branch-picker-render-ready? rect)
    (let* ([layout (xit-branch-picker-layout rect)]
           [x (XitBranchPickerLayout-x layout)]
           [y (XitBranchPickerLayout-y layout)]
           [input-prefix (XitBranchPickerLayout-input-prefix layout)]
           [query-display (XitBranchPickerLayout-query-display layout)])
      (position (+ y 1)
        (+ x 1
          (string-length input-prefix)
          (string-length query-display))))
    #false))

(define (xit-branch-picker-handle-event state event)
  (let ([ch (key-event-char event)])
    (cond
      [(mouse-event? event) event-result/consume]
      [(key-event-escape? event)
        (xit-branch-picker-dismiss!)
        event-result/close]
      [(and (xit-branch-picker-ctrl? event) (equal? ch #\c))
        (xit-branch-picker-dismiss!)
        event-result/close]
      [(key-event-enter? event)
        (if (> (length (xit-branch-picker-filtered-sources)) 0)
          (begin
            (xit-branch-picker-select!)
            event-result/close)
          (let ([name (trim *xit-branch-picker-query*)])
            (if (string=? name "")
              event-result/consume
              (begin
                (xit-branch-picker-dismiss!)
                (enqueue-thread-local-callback
                  (lambda ()
                    (git-branches-create-named! name
                      (hash-ref (git-head-info *xit-dir*) 'branch)
                      #false)))
                event-result/close))))]
      [(or (key-event-down? event)
          (and (xit-branch-picker-ctrl? event) (equal? ch #\n)))
        (xit-branch-picker-move! 1)
        event-result/consume]
      [(or (key-event-up? event)
          (and (xit-branch-picker-ctrl? event) (equal? ch #\p)))
        (xit-branch-picker-move! -1)
        event-result/consume]
      [(key-event-page-down? event)
        (xit-branch-picker-move! XIT-BRANCH-PICKER-MAX-ROWS)
        event-result/consume]
      [(key-event-page-up? event)
        (xit-branch-picker-move! (- XIT-BRANCH-PICKER-MAX-ROWS))
        event-result/consume]
      [(key-event-home? event)
        (set! *xit-branch-picker-index* 0)
        event-result/consume]
      [(key-event-end? event)
        (set! *xit-branch-picker-index*
          (max 0
            (- (length (xit-branch-picker-filtered-sources)) 1)))
        event-result/consume]
      [(and (xit-branch-picker-ctrl? event) (equal? ch #\u))
        (set! *xit-branch-picker-query* "")
        (set! *xit-branch-picker-index* 0)
        event-result/consume]
      [(or (key-event-backspace? event) (key-event-delete? event))
        (xit-branch-picker-backspace!)
        event-result/consume]
      [(key-event-tab? event)
        (if (xit-branch-picker-shift? event)
          (xit-branch-picker-move! -1)
          (xit-branch-picker-move! 1))
        event-result/consume]
      [(xit-branch-picker-plain-char? event ch)
        (xit-branch-picker-type! ch)
        event-result/consume]
      [else event-result/consume])))

;; =============================================================================
;; Floating prompt / confirmation
;; =============================================================================

(define (xit-modal-truncate text width)
  (cond
    [(<= width 0) ""]
    [(<= (string-length text) width) text]
    [else
      (string-append (substring text 0 (max 0 (- width 1))) "…")]))

(define (xit-modal-input-window-start text width cursor-index)
  (if (<= width 0)
    0
    (let* ([len (string-length text)]
           [cursor (min len (max 0 cursor-index))]
           [max-start (max 0 (- len (- width 1)))]
           [start (min max-start *xit-modal-scroll-offset*)]
           [visible-width (- width (if (> start 0) 1 0))]
           [new-start
             (cond
               [(< cursor start) cursor]
               [(> cursor (+ start visible-width))
                 (min max-start
                   (max 0 (- cursor (- width 1))))]
               [else start])])
      (set! *xit-modal-scroll-offset* new-start)
      new-start)))

(define (xit-modal-input-window text width cursor-index)
  (if (<= width 0)
    ""
    (let* ([len (string-length text)]
           [start (xit-modal-input-window-start text width cursor-index)]
           [prefix? (> start 0)]
           [visible-width (- width (if prefix? 1 0))])
      (string-append
        (if prefix? "…" "")
        (substring text start (min len (+ start visible-width)))))))

(define (xit-modal-input-cursor-column text width cursor-index)
  (let* ([cursor (min (string-length text) (max 0 cursor-index))]
         [start (xit-modal-input-window-start text width cursor)])
    (+ (if (> start 0) 1 0) (- cursor start))))

(define (xit-modal-layout rect)
  (let* ([input? (eq? *xit-modal-mode* 'input)]
         [content (if input?
                   (string-append *xit-modal-label* *xit-modal-buffer*)
                   *xit-modal-label*)]
         [hint (if input?
                "enter ok  esc cancel  C-u clear"
                "")]
         [available-width (max 10 (- (area-width rect) 4))]
         [width
           (max 10
             (min available-width
               (max *xit-modal-width*
                 (+ (string-length hint) 4))))]
         [height 4]
         [x (+ (area-x rect)
             (max 0 (quotient (- (area-width rect) width) 2)))]
         [y (+ (area-y rect)
             (max 0 (quotient (- (area-height rect) height) 2)))])
    (XitModalLayout x y width height content hint)))

(define (xit-modal-render state rect frame)
  (when (and (>= (area-width rect) 12)
         (>= (area-height rect) 4))
    (let* ([layout (xit-modal-layout rect)]
           [x (XitModalLayout-x layout)]
           [y (XitModalLayout-y layout)]
           [width (XitModalLayout-width layout)]
           [height (XitModalLayout-height layout)]
           [content (XitModalLayout-content layout)]
           [visible-content (if (eq? *xit-modal-mode* 'input)
                             (xit-modal-input-window content (- width 3)
                               (+ (string-length *xit-modal-label*)
                                 *xit-modal-cursor-index*))
                             (xit-modal-truncate content (- width 2)))]
           [hint (XitModalLayout-hint layout)]
           [bg (theme-scope-ref "ui.menu")]
           [text (theme-scope-ref "ui.text")]
           [selected-style (theme-scope-ref "ui.menu.selected")]
           [border-style (theme-scope-ref "ui.window")])
      (buffer/clear-with frame (area x y width height) bg)
      (block/render frame (area x y width height)
        (make-block bg border-style "all" "rounded"))
      (frame-set-string! frame (+ x 2) y
        (string-append " " *xit-modal-title* " ")
        (style-with-bold text))
      (buffer/clear-with frame
        (area (+ x 1) (+ y 1) (- width 2) 1)
        text)
      (frame-set-string! frame (+ x 1) (+ y 1)
        visible-content
        text)
      (when (eq? *xit-modal-mode* 'confirm)
        (let* ([visible-content-width
                 (min (string-length content) (- width 2))]
               [max-button-width (max 1 (quotient (- width 7) 2))]
               [button-width
                 (min max-button-width
                   (max 8 (quotient visible-content-width 4)))]
               [buttons-width (+ (* button-width 2) 3)]
               [button-x (+ x (quotient (- width buttons-width) 2))]
               [no-x (+ button-x button-width 3)]
               [yes-label "Yes[y]"]
               [no-label "No[n]"]
               [yes-style (if (= *xit-modal-confirm-index* 0)
                           selected-style
                           bg)]
               [no-style (if (= *xit-modal-confirm-index* 1)
                          selected-style
                          bg)])
          (buffer/clear-with frame
            (area button-x (+ y 2) button-width 1)
            yes-style)
          (frame-set-string! frame
            (+ button-x
              (quotient (- button-width (string-length yes-label)) 2))
            (+ y 2)
            yes-label
            yes-style)
          (buffer/clear-with frame
            (area no-x (+ y 2) button-width 1)
            no-style)
          (frame-set-string! frame
            (+ no-x
              (quotient (- button-width (string-length no-label)) 2))
            (+ y 2)
            no-label
            no-style)))
      (when (eq? *xit-modal-mode* 'input)
        (frame-set-string! frame (+ x 1) (+ y 2)
          (xit-modal-truncate hint (- width 2))
          text)))))

(define (xit-modal-cursor state rect)
  (if (eq? *xit-modal-mode* 'input)
    (let* ([layout (xit-modal-layout rect)]
           [x (XitModalLayout-x layout)]
           [y (XitModalLayout-y layout)]
           [width (XitModalLayout-width layout)]
           [content (XitModalLayout-content layout)]
           [cursor-index (+ (string-length *xit-modal-label*)
                           *xit-modal-cursor-index*)]
           [visible (xit-modal-input-cursor-column content (- width 3)
                     cursor-index)])
      (position (+ y 1) (+ x 1 visible)))
    #false))

(define (xit-modal-finish! result)
  (let ([callback *xit-modal-callback*])
    (set! *xit-modal-open?* #false)
    (set! *xit-modal-callback* #false)
    (when callback
      (enqueue-thread-local-callback
        (lambda () (callback result))))))

(define (xit-modal-handle-event state event)
  (let ([ch (key-event-char event)])
    (cond
      [(mouse-event? event) event-result/consume]
      [(eq? *xit-modal-mode* 'confirm)
        (cond
          [(key-event-enter? event)
            (xit-modal-finish! (= *xit-modal-confirm-index* 0))
            event-result/close]
          [(and (char? ch) (or (char=? ch #\y) (char=? ch #\Y)))
            (xit-modal-finish! #true)
            event-result/close]
          [(and (char? ch) (or (char=? ch #\n) (char=? ch #\N)))
            (xit-modal-finish! #false)
            event-result/close]
          [(or (key-event-left? event)
              (key-event-right? event)
              (key-event-up? event)
              (key-event-down? event)
              (key-event-tab? event))
            (set! *xit-modal-confirm-index*
              (- 1 *xit-modal-confirm-index*))
            event-result/consume]
          [(or (key-event-escape? event)
              (and (xit-branch-picker-ctrl? event) (equal? ch #\c)))
            (xit-modal-finish! #false)
            event-result/close]
          [else event-result/consume])]
      [(or (key-event-escape? event)
          (and (xit-branch-picker-ctrl? event) (equal? ch #\c)))
        (xit-modal-finish! #false)
        event-result/close]
      [(key-event-enter? event)
        (xit-modal-finish! *xit-modal-buffer*)
        event-result/close]
      [(and (xit-branch-picker-ctrl? event) (equal? ch #\u))
        (set! *xit-modal-buffer* "")
        (set! *xit-modal-cursor-index* 0)
        (set! *xit-modal-scroll-offset* 0)
        event-result/consume]
      [(key-event-left? event)
        (set! *xit-modal-cursor-index*
          (max 0 (- *xit-modal-cursor-index* 1)))
        event-result/consume]
      [(key-event-right? event)
        (set! *xit-modal-cursor-index*
          (min (string-length *xit-modal-buffer*)
            (+ *xit-modal-cursor-index* 1)))
        event-result/consume]
      [(key-event-home? event)
        (set! *xit-modal-cursor-index* 0)
        event-result/consume]
      [(key-event-end? event)
        (set! *xit-modal-cursor-index* (string-length *xit-modal-buffer*))
        event-result/consume]
      [(key-event-backspace? event)
        (let ([cursor *xit-modal-cursor-index*])
          (when (> cursor 0)
            (set! *xit-modal-buffer*
              (string-append
                (substring *xit-modal-buffer* 0 (- cursor 1))
                (substring *xit-modal-buffer* cursor
                  (string-length *xit-modal-buffer*))))
            (set! *xit-modal-cursor-index* (- cursor 1))))
        event-result/consume]
      [(key-event-delete? event)
        (let ([cursor *xit-modal-cursor-index*]
              [len (string-length *xit-modal-buffer*)])
          (when (< cursor len)
            (set! *xit-modal-buffer*
              (string-append
                (substring *xit-modal-buffer* 0 cursor)
                (substring *xit-modal-buffer* (+ cursor 1) len)))))
        event-result/consume]
      [(xit-branch-picker-plain-char? event ch)
        (let ([cursor *xit-modal-cursor-index*]
              [len (string-length *xit-modal-buffer*)])
          (set! *xit-modal-buffer*
            (string-append
              (substring *xit-modal-buffer* 0 cursor)
              (string ch)
              (substring *xit-modal-buffer* cursor len)))
          (set! *xit-modal-cursor-index* (+ cursor 1)))
        event-result/consume]
      [else event-result/consume])))

(define (xit-modal-open! mode title label initial callback)
  (when *xit-modal-open?*
    (pop-last-component-by-name! XIT-MODAL-COMPONENT-NAME))
  (set! *xit-modal-open?* #true)
  (set! *xit-modal-mode* mode)
  (set! *xit-modal-title* title)
  (set! *xit-modal-label* label)
  (set! *xit-modal-buffer* initial)
  (set! *xit-modal-cursor-index* (string-length initial))
  (set! *xit-modal-scroll-offset* 0)
  (set! *xit-modal-width*
    (max 36
      (+ (max (string-length (string-append label initial))
           (string-length title))
        4)))
  (set! *xit-modal-confirm-index* 1)
  (set! *xit-modal-callback* callback)
  (push-component!
    (new-component! XIT-MODAL-COMPONENT-NAME
      (XitModalState)
      xit-modal-render
      (hash "handle_event" xit-modal-handle-event
        "cursor"
        xit-modal-cursor))))

(define (xit-modal-input! title label initial callback)
  (xit-modal-open! 'input title label initial callback))

(define (xit-modal-confirm! title label callback)
  (xit-modal-open! 'confirm title label "" callback))

;;@doc
;; Create from the checked-out branch or check out a cached remote branch
(define (git-branches-create)
  (unless *xit-dir*
    (set! *xit-dir* (git-repo-root (get-helix-cwd))))
  (when *xit-dir*
    (let* ([local-start (hash-ref (git-head-info *xit-dir*) 'branch)]
           [remote-starts (git-remote-branch-sources *xit-dir*)])
      (if (null? remote-starts)
        (git-branches-create-from! local-start #false)
        (let ([sources
                (cons
                  (xit-branch-source-local local-start)
                  (map xit-branch-source-remote remote-starts))])
          (xit-branch-picker-open! sources)))))
  void)

;;@doc
;; Force-delete the non-current branch under the cursor, after confirmation
(define (git-branches-delete)
  (unless *xit-dir*
    (set! *xit-dir* (git-repo-root (get-helix-cwd))))
  (when *xit-dir*
    (let ([name (current-branch-buffer-name)])
      (xit-modal-confirm! " Delete branch "
        (string-append "Delete branch " name "?")
        (lambda (confirmed?)
          (when confirmed?
            (let ([res (git-branch-delete! *xit-dir* name)])
              (if (hash-ref res 'success)
                (begin
                  (xit-info (hash-ref res 'message))
                  (xit-refresh-open-buffers!))
                (xit-error (hash-ref res 'message)))))))))
  void)

;;@doc
;; Rename the branch under the cursor
(define (git-branches-rename)
  (unless *xit-dir*
    (set! *xit-dir* (git-repo-root (get-helix-cwd))))
  (when *xit-dir*
    (let ([name (current-branch-buffer-name)])
      (cond
        [(not (git-local-branch? *xit-dir* name))
          (xit-error "Cannot rename a remote branch here")]
        [else
          (xit-modal-input!
            (string-append " Enter new branch name for " name " ")
            ""
            name
            (lambda (new-name)
              (when (and new-name (not (string=? (trim new-name) "")))
                (let ([res (git-branch-rename! *xit-dir* name (trim new-name))])
                  (if (hash-ref res 'success)
                    (begin
                      (xit-info (hash-ref res 'message))
                      (xit-refresh-open-buffers!)
                      (xit-reload-all!))
                    (xit-error (hash-ref res 'message)))))))])))
  void)

;;@doc
;; Merge the branch under the cursor into the current branch
(define (git-branches-merge)
  (unless *xit-dir*
    (set! *xit-dir* (git-repo-root (get-helix-cwd))))
  (when *xit-dir*
    (let* ([name (current-branch-buffer-name)]
           [current (hash-ref (git-head-info *xit-dir*) 'branch)])
      (if (string=? name current)
        (xit-error "Cannot merge a branch into itself")
        (xit-modal-confirm! " Merge "
          (string-append "Merge branch '" name "' into '" current "'?")
          (lambda (confirmed?)
            (when confirmed?
              (let ([res (git-branch-merge! *xit-dir* name)])
                (cond
                  [(not (hash-ref res 'success))
                    (xit-error (hash-ref res 'message))]
                  [(hash-ref res 'conflicts)
                    (xit-error (hash-ref res 'message))
                    (xit-refresh-open-buffers!)
                    (xit-reload-all!)]
                  [else
                    (xit-info (hash-ref res 'message))
                    (xit-refresh-open-buffers!)
                    (xit-reload-all!)]))))))))
  void)

;;@doc
;; Diff current branch against the branch under the cursor (current...selected)
(define (git-branches-diff)
  (unless *xit-dir*
    (set! *xit-dir* (git-repo-root (get-helix-cwd))))
  (when *xit-dir*
    (let* ([current (hash-ref (git-head-info *xit-dir*) 'branch)]
           [selected (current-branch-buffer-name)]
           [diff-text (git-branch-diff *xit-dir* current selected)])
      (if (string=? selected current)
        (xit-info "Already on the selected branch")
        (if (string=? (trim diff-text) "")
          (xit-info "No differences between these branches")
          (xit-show-diff! diff-text)))))
  void)

;;@doc
;; Toggle branch manager help
(define (git-branches-help)
  (if (branch-buffer-alive?)
    (begin
      (set! *xit-branch-show-help* (not *xit-branch-show-help*))
      (refresh-branch-buffer!))
    (xit-error "No active branch buffer"))
  void)

;;@doc
;; Close the branch manager buffer
(define (git-branches-close)
  (when (branch-buffer-alive?)
    (xit-focus-doc! *xit-branch-doc-id*)
    (helix.buffer-close!)
    (set! *xit-branch-doc-id* #false))
  (xit-reload-all!)
  void)

;;@doc
;; Open or focus the full branch graph
(define (git-branch-graph)
  (unless *xit-dir*
    (set! *xit-dir* (git-repo-root (get-helix-cwd))))
  (if *xit-dir*
    (open-graph-buffer-for-dir *xit-dir*)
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
  (unless *xit-dir*
    (set! *xit-dir* (git-repo-root (get-helix-cwd))))
  (let ([commit (current-selected-commit)])
    (if commit
      (let* ([hash (hash-ref commit 'full)]
             [res (git-exec *xit-dir*
                    (list "show" "-s" "--format=%B" hash))])
        (if (hash-ref res 'ok)
          (open-commit-buffer! #false hash (hash-ref res 'stdout))
          (xit-error (hash-ref res 'stderr))))
      (xit-error "No commit under cursor")))
  void)

;;@doc
;; Close the branch graph buffer
(define (git-graph-close)
  (when (graph-buffer-alive?)
    (xit-focus-doc! *xit-graph-doc-id*)
    (helix.buffer-close!)
    (set! *xit-graph-doc-id* #false))
  void)

;; Path used for the Git-like commit editor. --path-format keeps this absolute
;; and works for worktrees too.
(define (xit-commit-message-path)
  (let* ([res (git-exec *xit-dir*
               '("rev-parse" "--path-format=absolute" "--git-path"
                 "XIT_COMMIT_EDITMSG"))]
         [out (trim (hash-ref res 'stdout))])
    (if (and (hash-ref res 'ok) (> (string-length out) 0))
      out
      (path-join *xit-dir* (path-join ".git" "XIT_COMMIT_EDITMSG")))))

(define (xit-write-commit-file! path content)
  (when (path-exists? path)
    (delete-file! path))
  (call-with-output-file path
    (lambda (out) (display content out)))
  void)

(define (xit-reset-commit-state!)
  (set! *xit-commit-doc-id* #false)
  (set! *xit-commit-amend?* #false)
  (set! *xit-commit-reword?* #false)
  (set! *xit-commit-reword-hash* #false)
  (set! *xit-commit-path* #false)
  void)

;; Open the commit buffer as a real file so Helix :w works like git commit.
(define (open-commit-buffer! amend? [reword-hash #false] [reword-message #false])
  (set! *xit-commit-amend?* amend?)
  (set! *xit-commit-reword?* (and reword-hash #true))
  (set! *xit-commit-reword-hash* reword-hash)
  (let* ([path (xit-commit-message-path)]
         [prev-msg
           (cond
             [*xit-commit-reword?* reword-message]
             [(and amend? (git-has-commits? *xit-dir*))
               (let ([res (git-exec *xit-dir* '("log" "-1" "--pretty=%B"))])
                 (if (hash-ref res 'ok) (trim (hash-ref res 'stdout)) ""))]
             [else ""])]
         [st (git-status-entries *xit-dir*)]
         [staged (hash-ref st 'staged)]
         [staged-diff
           (trim
             (string-join
               (filter (lambda (text) (not (string=? (trim text) "")))
                 (map (lambda (item)
                       (normalize-diff-text
                         (git-diff-target *xit-dir*
                           (hash 'type 'entry 'section 'staged
                             'path
                             (extract-entry-path
                               (string-append "  " (car item) "  " (cdr item)))))))
                   staged))
               "\n"))]
         [template
           (if *xit-commit-reword?*
             prev-msg
             (string-append
               (if (string=? prev-msg "") "" (string-append prev-msg "\n\n"))
               "\n"
               "# Please enter the commit message for your changes. Lines starting\n"
               "# with '#' will be ignored, and an empty message aborts the commit.\n"
               "#\n"
               "# Changes to be committed:\n"
               (if (null? staged)
                 "#   (none)\n"
                 (string-join (map (lambda (p) (string-append "#   " (car p) "  " (cdr p))) staged) "\n"))
               "\n"
               (if (string=? staged-diff "")
                 ""
                 (string-append "\n" XIT-COMMIT-DIFF-SEPARATOR "\n" staged-diff "\n"))))])
    (set! *xit-commit-path* path)
    (xit-write-commit-file! path template)
    (if (commit-buffer-alive?)
      (begin
        (editor-switch-action! *xit-commit-doc-id* (Action/Replace))
        (editor-document-reload *xit-commit-doc-id*)
        (helix.goto-line 1)
        (xit-set-buffer-language! "git-commit"))
      (begin
        (helix.open path)
        (enqueue-thread-local-callback
          (lambda ()
            (let* ([view-id (editor-focus)]
                   [doc-id (editor->doc-id view-id)])
              (set! *xit-commit-doc-id* doc-id)
              (set-scratch-buffer-name! XIT-COMMIT-BUFFER-NAME)
              (xit-install-buffer-keymap! XIT-COMMIT-BUFFER-NAME XIT-COMMIT-KEYMAPS)
              (helix.keymaps.#%add-reverse-mapping (doc-id->usize doc-id) XIT-COMMIT-BUFFER-NAME)
              (editor-document-reload doc-id)
              (helix.goto-line 1)
              (xit-set-buffer-language! "git-commit")))))))
  void)

;;@doc
;; Open commit buffer for staged changes
(define (git-commit)
  (unless *xit-dir*
    (set! *xit-dir* (git-repo-root (get-helix-cwd))))
  (unless *xit-dir*
    (xit-error "Not in a git repository"))
  (when *xit-dir*
    (let* ([st (git-status-entries *xit-dir*)]
           [staged (hash-ref st 'staged)])
      (if (null? staged)
        (xit-error "No changes staged. Press 's' to stage files, or 'S' to stage all.")
        (open-commit-buffer! #false)))))

;;@doc
;; Amend the previous commit
(define (git-commit-amend)
  (unless *xit-dir*
    (set! *xit-dir* (git-repo-root (get-helix-cwd))))
  (unless *xit-dir*
    (xit-error "Not in a git repository"))
  (when *xit-dir*
    (if (git-has-commits? *xit-dir*)
      (open-commit-buffer! #true)
      (xit-error "No existing commits to amend"))))

;; Only the part above the diff separator is a commit message. Everything
;; below it is a display-only preview of the staged diff.
(define (commit-message-lines lines)
  (let loop ([remaining lines] [acc '()])
    (cond
      [(null? remaining) (reverse acc)]
      [(or (string=? (trim (car remaining)) XIT-COMMIT-DIFF-SEPARATOR)
          (starts-with? (car remaining) "diff --git "))
        (reverse acc)]
      [else (loop (cdr remaining) (cons (car remaining) acc))])))

(define (xit-commit-reword-finish! message)
  (let ([res (git-commit-reword! *xit-dir* *xit-commit-reword-hash* message)])
    (if (hash-ref res 'success)
      (begin
        (helix.buffer-close!)
        (xit-info (hash-ref res 'message))
        (xit-refresh-open-buffers!)
        (xit-reset-commit-state!)
        (xit-reload-all!))
      (xit-error (hash-ref res 'message)))))

;;@doc
;; Finalize and create commit from commit buffer. Also used by the
;; document-saved hook when the user presses :w in the commit editor.
(define (git-commit-finish)
  (unless (commit-buffer-alive?)
    (xit-error "No active commit buffer"))
  (when (and (commit-buffer-alive?) (not *xit-commit-finishing?*))
    (set! *xit-commit-finishing?* #true)
    (with-handler
      (lambda (_)
        (set! *xit-commit-finishing?* #false)
        (xit-error "Commit failed unexpectedly")
        void)
      (let* ([rope (editor->text *xit-commit-doc-id*)]
             [text (text.rope->string rope)]
             [lines (commit-message-lines (split-many text "\n"))]
             [content-lines (filter (lambda (l)
                                     (let ([t (trim l)])
                                       (not (or (starts-with? t "#") (string=? t "")))))
                             lines)]
             [final-msg (trim (string-join content-lines "\n"))])
        (if *xit-commit-reword?*
          (xit-commit-reword-finish! text)
          (if (string=? final-msg "")
            (begin
              (helix.buffer-close!)
              (xit-info "Commit aborted: empty commit message")
              (xit-reset-commit-state!)
              (xit-reload-all!))
            (let ([res (git-commit! *xit-dir* final-msg *xit-commit-amend?*)])
              (if (hash-ref res 'success)
                (begin
                  (helix.buffer-close!)
                  (let ([first-line (if (pair? content-lines) (car content-lines) "commit")])
                    (xit-info (string-append "Committed: " first-line)))
                  (xit-refresh-open-buffers!)
                  (xit-reset-commit-state!)
                  (xit-reload-all!))
                (xit-error (string-append "Commit failed: " (hash-ref res 'message)))))))))
    (set! *xit-commit-finishing?* #false))
  void)

;;@doc
;; Abort commit and close commit buffer
(define (git-commit-abort)
  (if (commit-buffer-alive?)
    (begin
      (helix.buffer-close!)
      (xit-reset-commit-state!)
      (xit-reload-all!)
      (xit-info "Commit cancelled"))
    (xit-error "No active commit buffer"))
  void)

;;@doc
;; Quick commit with message argument
(define (git-commit-msg msg)
  (unless *xit-dir*
    (set! *xit-dir* (git-repo-root (get-helix-cwd))))
  (if *xit-dir*
    (let ([res (git-commit! *xit-dir* msg #false)])
      (if (hash-ref res 'success)
        (begin
          (xit-info (string-append "Committed: " msg))
          (when (git-buffer-alive?) (refresh-git-buffer!))
          (xit-reload-all!))
        (xit-error (hash-ref res 'message))))
    (xit-error "Not in a git repository")))

;;@doc
;; Push the checked-out branch to remote without blocking Helix.
(define (git-push)
  (unless *xit-dir*
    (set! *xit-dir* (git-repo-root (get-helix-cwd))))
  (if *xit-dir*
    (xit-remote! "Push" "Pushing..." "Push done" (git-push-args *xit-dir*) #true)
    (xit-error "Not in a git repository")))

;;@doc
;; Pull into the checked-out branch without blocking Helix.
(define (git-pull)
  (xit-remote! "Pull" "Pulling..." "Pull done" '("pull") #true))

;;@doc
;; Refresh the git status buffer
(define (git-refresh)
  (if (git-buffer-alive?)
    (begin
      (refresh-git-buffer!)
      (xit-info "Status refreshed"))
    (xit-error "No active git buffer")))

;;@doc
;; Toggle keybinding cheat sheet in git buffer
(define (git-help)
  (if (git-buffer-alive?)
    (begin
      (set! *xit-show-help* (not *xit-show-help*))
      (refresh-git-buffer!))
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

;; Git-like commit: :w on the commit editor saves the message file and commits.
;; Other saved files in the repo only trigger a silent status refresh.
(define (xit-on-document-saved! doc-id)
  (let ([commit-doc? (and *xit-commit-doc-id*
                      (equal? doc-id *xit-commit-doc-id*))])
    (when commit-doc?
      (git-commit-finish))
    (when (and (not commit-doc?) (xit-doc-path-in-repo? doc-id))
      (xit-auto-refresh!)))
  void)

(unless *xit-save-hook-registered?*
  (set! *xit-save-hook-registered?* #true)
  (register-hook 'document-saved xit-on-document-saved!))

(unless *xit-auto-refresh-hook-registered?*
  (set! *xit-auto-refresh-hook-registered?* #true)
  (register-hook 'terminal-focus-gained
    (lambda () (xit-auto-refresh!))))
