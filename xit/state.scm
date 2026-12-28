(require "helix/components.scm")
(require "helix/editor.scm")
(require "helix/misc.scm")
(require "helix/static.scm")
(require "helix/ext.scm")
(require "helix/keymaps.scm")
(require (prefix-in helix. "helix/commands.scm"))
(require "notify/notify.scm")

(provide xit-state-bind!
  xit-state-bind-value!
  xit-state-ref
  xit-state-set!
  xit-state-call
  XIT-BUFFER-NAME
  XIT-COMMIT-BUFFER-NAME
  XIT-COMMIT-DIFF-SEPARATOR
  XIT-DIFF-BUFFER-NAME
  XIT-DIFF-NEW-BUFFER-NAME
  XIT-BRANCH-BUFFER-NAME
  XIT-GRAPH-BUFFER-NAME
  GIT-BUFFER-NAME
  GIT-COMMIT-BUFFER-NAME
  GIT-DIFF-BUFFER-NAME
  GIT-DIFF-NEW-BUFFER-NAME
  GIT-BRANCH-BUFFER-NAME
  GIT-GRAPH-BUFFER-NAME
  XIT-KEYMAPS
  XIT-COMMIT-KEYMAPS
  XIT-DIFF-KEYMAPS
  XIT-BRANCH-KEYMAPS
  XIT-GRAPH-KEYMAPS
  xit-install-buffer-keymap!
  xit-info
  xit-error
  xit-set-buffer-language!
  xit-read-file-text
  xit-write-file-text!
  xit-replace-doc-text!
  xit-reload-all!
  git-buffer-alive?
  diff-buffer-alive?
  xit-focus-doc!
  xit-current-doc-id
  xit-with-doc-focus
  xit-line-at
  xit-branch-picker-plain-char?
  xit-branch-picker-ctrl?
  xit-branch-picker-shift?)

(define *xit-state-bindings* (box '()))

(define (xit-state-bind! key getter setter)
  (set-box! *xit-state-bindings*
    (cons (list key getter setter)
      (filter (lambda (binding) (not (eq? key (car binding))))
        (unbox *xit-state-bindings*))))
  void)

(define (xit-state-bind-value! key value)
  (xit-state-bind! key (lambda () value) #false))

(define (xit-state-binding key)
  (let loop ([bindings (unbox *xit-state-bindings*)])
    (cond
      [(null? bindings)
        (error (string-append "Unregistered xit state: " (to-string key)))]
      [(eq? key (caar bindings)) (car bindings)]
      [else (loop (cdr bindings))])))

(define (xit-state-ref key)
  ((cadr (xit-state-binding key))))

(define (xit-state-set! key value)
  (let ([setter (caddr (xit-state-binding key))])
    (if setter
      (setter value)
      (error (string-append "Read-only xit state: " (to-string key))))))

(define (xit-state-call key . args)
  (apply (xit-state-ref key) args))

(define XIT-BUFFER-NAME "*git*")
(define XIT-COMMIT-BUFFER-NAME "*git-commit*")
(define XIT-COMMIT-DIFF-SEPARATOR
  "# ------------------------ >8 ------------------------")
(define XIT-DIFF-BUFFER-NAME "*git-diff*")
(define XIT-DIFF-NEW-BUFFER-NAME "*git-diff-new*")
(define XIT-BRANCH-BUFFER-NAME "*git-branches*")
(define XIT-GRAPH-BUFFER-NAME "*git-graph*")

(define GIT-BUFFER-NAME XIT-BUFFER-NAME)
(define GIT-COMMIT-BUFFER-NAME XIT-COMMIT-BUFFER-NAME)
(define GIT-DIFF-BUFFER-NAME XIT-DIFF-BUFFER-NAME)
(define GIT-DIFF-NEW-BUFFER-NAME XIT-DIFF-NEW-BUFFER-NAME)
(define GIT-BRANCH-BUFFER-NAME XIT-BRANCH-BUFFER-NAME)
(define GIT-GRAPH-BUFFER-NAME XIT-GRAPH-BUFFER-NAME)

(define XIT-BUFFER-KEYS
  (hash
    "s"
    ":xit-ui-action stage"
    "u"
    ":xit-ui-action unstage"
    "D"
    ":xit-ui-action discard"
    "ret"
    ":xit-ui-action activate-target"
    "tab"
    ":xit-ui-action fold-toggle"
    "o"
    ":xit-ui-action open"
    "O"
    ":xit-ui-action resolve-ours"
    "T"
    ":xit-ui-action resolve-theirs-or-tag"
    "M"
    ":xit-ui-action merge-continue"
    "X"
    ":xit-ui-action merge-abort"
    "c"
    ":xit-ui-action commit"
    "C"
    ":xit-ui-action commit-amend"
    "R"
    ":xit-ui-action graph-reword"
    "S"
    ":xit-ui-action stage-all"
    "U"
    ":xit-ui-action unstage-all"
    "P"
    ":xit-ui-action push"
    "p"
    ":xit-ui-action pull"
    "B"
    ":xit-ui-action branches"
    "r"
    ":xit-ui-action refresh"
    "q"
    ":xit-ui-action close"
    "?"
    ":xit-ui-action help"))

(define XIT-KEYMAPS
  (hash "normal" XIT-BUFFER-KEYS "select" XIT-BUFFER-KEYS))

(define XIT-BRANCH-BUFFER-KEYS
  (hash
    "ret"
    ":xit-ui-action branches-checkout"
    "tab"
    ":xit-ui-action branches-diff"
    "c"
    ":xit-ui-action branches-create"
    "D"
    ":xit-ui-action branches-delete"
    "R"
    ":xit-ui-action branches-rename"
    "M"
    ":xit-ui-action branches-merge"
    "p"
    ":xit-ui-action pull"
    "P"
    ":xit-ui-action push"
    "r"
    ":xit-ui-action branches-refresh"
    "q"
    ":xit-ui-action branches-close"
    "?"
    ":xit-ui-action branches-help"))

(define XIT-BRANCH-KEYMAPS
  (hash "normal" XIT-BRANCH-BUFFER-KEYS "select" XIT-BRANCH-BUFFER-KEYS))

(define XIT-GRAPH-BUFFER-KEYS
  (hash
    "r"
    ":xit-ui-action graph-refresh"
    "R"
    ":xit-ui-action graph-reword"
    "T"
    ":xit-ui-action graph-tag"
    "D"
    ":xit-ui-action graph-drop"
    "q"
    ":xit-ui-action graph-close"))

(define XIT-GRAPH-KEYMAPS
  (hash "normal" XIT-GRAPH-BUFFER-KEYS "select" XIT-GRAPH-BUFFER-KEYS))

;; Esc is deliberately left native here: repeated Esc presses collapse
;; selections and clear cursors, and must not abort the commit. Use q to abort.
(define XIT-COMMIT-KEYMAPS
  (hash
    "normal"
    (hash "q" ":xit-ui-action commit-abort")))

(define XIT-DIFF-KEYMAPS
  (let ([keys
          (hash
            "q"
            ":xit-ui-action close"
            "v"
            ":xit-ui-action diff-toggle-split"
            "n"
            ":xit-ui-action conflict-next"
            "p"
            ":xit-ui-action conflict-prev"
            "s"
            ":xit-ui-action conflict-stage-block"
            "u"
            ":xit-ui-action conflict-undo"
            "O"
            ":xit-ui-action conflict-ours"
            "T"
            ":xit-ui-action conflict-theirs"
            "B"
            ":xit-ui-action conflict-both"
            "S"
            ":xit-ui-action conflict-save")])
    (hash "normal" keys "select" keys)))

(define (xit-install-buffer-keymap! label bindings)
  (set-global-buffer-or-extension-keymap
    (hash label (merge-keybindings (deep-copy-global-keybindings) bindings)))
  void)

(define (xit-info msg)
  (notify msg #:title "xit.hx"))

(define (xit-error msg)
  (notify msg #:severity 'error #:title "xit.hx"))

(define (xit-set-buffer-language! language [fallback #f])
  (let ([set-language!
          (lambda (candidate)
            (with-handler (lambda (_) #false)
              (helix.set-language candidate)
              #true))])
    (or (set-language! language)
      (and fallback (set-language! fallback))))
  void)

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

(define (xit-reload-all!)
  (with-handler (lambda (_) void)
    (helix.reload-all))
  void)

(define (git-buffer-alive?)
  (let ([doc-id (xit-state-ref 'doc-id)])
    (and doc-id (editor-doc-exists? doc-id))))

(define (diff-buffer-alive?)
  (let ([doc-id (xit-state-ref 'diff-doc-id)])
    (and doc-id (editor-doc-exists? doc-id))))

(define (xit-focus-doc! doc-id)
  (when (and doc-id (editor-doc-exists? doc-id))
    (editor-switch-action! doc-id (Action/Replace)))
  void)

(define (xit-current-doc-id)
  (with-handler (lambda (_) #false)
    (editor->doc-id (editor-focus))))

;; Run THUNK with DOC-ID focused, then restore the previous focus if it was a
;; different live document. Background refreshes use this so applying a result
;; never leaves the user yanked away from the file they were editing.
(define (xit-with-doc-focus doc-id thunk)
  (let ([original (with-handler (lambda (_) #false) (xit-current-doc-id))])
    (when (and doc-id (editor-doc-exists? doc-id))
      (xit-focus-doc! doc-id)
      (with-handler (lambda (_) void) (thunk))
      (when (and original
             (editor-doc-exists? original)
             (not (equal? original doc-id)))
        (xit-focus-doc! original))))
  void)

(define (xit-line-at lines n)
  (if (and (>= n 0) (< n (length lines)))
    (list-ref lines n)
    ""))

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
