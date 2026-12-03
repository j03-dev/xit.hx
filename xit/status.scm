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

(define (refresh-git-buffer! [target-line #false])
  (let ([dir (xit-state-ref 'dir)])
    (when (and dir (git-buffer-alive?))
      (let* ([head-info (git-head-info dir)]
             [entries (git-status-entries dir)]
             [commits (git-recent-commits dir)]
             [text-buf (format-status-buffer dir head-info entries commits
                        (xit-state-ref 'show-help)
                        (xit-state-ref 'expanded-paths))]
             [lines (split-many text-buf "\n")]
             [cur-line (or target-line (get-current-line-number))]
             [safe-line (max 0 (min cur-line (- (length lines) 1)))])
        (xit-state-set! 'original-sections
          (hash 'staged (map cdr (hash-ref entries 'staged))
            'unstaged (map cdr (hash-ref entries 'unstaged))
            'untracked (hash-ref entries 'untracked)
            'unmerged (map cdr (hash-ref entries 'unmerged))))
        (select_all)
        (replace-selection-with text-buf)
        (collapse_selection)
        (helix.goto-line (+ safe-line 1)))))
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
                    (doc-id->usize doc-id) XIT-BUFFER-NAME)
                  (refresh-git-buffer! 4)
                  (xit-set-buffer-language! "xit" "git-commit"))))))))))

(define (current-buffer-target)
  (if (git-buffer-alive?)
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
  (if (git-buffer-alive?)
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
  (if (git-buffer-alive?)
    (let* ([doc-id (xit-state-ref 'doc-id)]
           [rope (editor->text doc-id)]
           [lines (split-many (text.rope->string rope) "\n")])
      (map (lambda (ln) (parse-line-target lines ln)) line-numbers))
    '()))

(define (current-selection-targets)
  (targets-for-lines (current-selection-line-numbers)))