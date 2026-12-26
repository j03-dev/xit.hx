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
(require "xit/xit-core.scm")

(provide open-commit-buffer!
  git-commit
  git-commit-amend
  git-commit-finish
  git-commit-abort
  git-commit-msg
  xit-on-document-saved!)

(define *xit-commit-doc-id* #false)
(define *xit-commit-amend?* #false)
(define *xit-commit-reword?* #false)
(define *xit-commit-reword-hash* #false)
(define *xit-commit-path* #false)
(define *xit-commit-dir* #false)
(define *xit-commit-finishing?* #false)
(define *xit-save-hook-registered?* #false)

(define (commit-buffer-alive?)
  (and *xit-commit-doc-id* (editor-doc-exists? *xit-commit-doc-id*)))

;; Path used for the Git-like commit editor. --path-format keeps this absolute
;; and works for worktrees too.
(define (xit-commit-message-path dir)
  (let* ([res (git-exec dir
               '("rev-parse" "--path-format=absolute" "--git-path"
                 "XIT_COMMIT_EDITMSG"))]
         [out (trim (hash-ref res 'stdout))])
    (if (and (hash-ref res 'ok) (> (string-length out) 0))
      out
      (path-join dir (path-join ".git" "XIT_COMMIT_EDITMSG")))))

(define (xit-write-commit-file! path content)
  (xit-write-file-text! path content))

(define (xit-reset-commit-state!)
  (set! *xit-commit-doc-id* #false)
  (set! *xit-commit-amend?* #false)
  (set! *xit-commit-reword?* #false)
  (set! *xit-commit-reword-hash* #false)
  (set! *xit-commit-path* #false)
  (set! *xit-commit-dir* #false)
  void)

;; Open the commit buffer as a real file so Helix :w works like git commit.
(define (open-commit-buffer! amend? [reword-hash #false] [reword-message #false]
         [repo-dir #false])
  (set! *xit-commit-amend?* amend?)
  (set! *xit-commit-reword?* (and reword-hash #true))
  (set! *xit-commit-reword-hash* reword-hash)
  (set! *xit-commit-dir* (or repo-dir (xit-state-ref 'dir)))
  (let* ([dir *xit-commit-dir*]
         [path (xit-commit-message-path dir)]
         [prev-msg
           (cond
             [*xit-commit-reword?* reword-message]
             [(and amend? (git-has-commits? dir))
               (let ([res (git-exec dir '("log" "-1" "--pretty=%B"))])
                 (if (hash-ref res 'ok) (trim (hash-ref res 'stdout)) ""))]
             [else ""])]
         [st (git-status-entries dir)]
         [staged (hash-ref st 'staged)]
         [staged-diff
           (trim
             (string-join
               (filter (lambda (text) (not (string=? (trim text) "")))
                 (map (lambda (item)
                       (normalize-diff-text
                         (git-diff-target dir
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
              (helix.keymaps.#%add-reverse-mapping
                (doc-id->usize doc-id)
                XIT-COMMIT-BUFFER-NAME)
              (editor-document-reload doc-id)
              (helix.goto-line 1)
              (xit-set-buffer-language! "git-commit")))))))
  void)

;;@doc
;; Open commit buffer for staged changes
(define (git-commit)
  (unless (xit-state-ref 'dir)
    (xit-state-set! 'dir (git-repo-root (get-helix-cwd))))
  (unless (xit-state-ref 'dir)
    (xit-error "Not in a git repository"))
  (when (xit-state-ref 'dir)
    (let* ([st (git-status-entries (xit-state-ref 'dir))]
           [staged (hash-ref st 'staged)])
      (if (null? staged)
        (xit-error "No changes staged. Press 's' to stage files, or 'S' to stage all.")
        (open-commit-buffer! #false)))))

;;@doc
;; Amend the previous commit
(define (git-commit-amend)
  (unless (xit-state-ref 'dir)
    (xit-state-set! 'dir (git-repo-root (get-helix-cwd))))
  (unless (xit-state-ref 'dir)
    (xit-error "Not in a git repository"))
  (when (xit-state-ref 'dir)
    (if (git-has-commits? (xit-state-ref 'dir))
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
  (let ([res (git-commit-reword! (or *xit-commit-dir* (xit-state-ref 'dir))
              *xit-commit-reword-hash*
              message)])
    (if (hash-ref res 'success)
      (begin
        (helix.buffer-close!)
        (xit-info (hash-ref res 'message))
        (xit-state-call 'refresh-open-buffers)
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
            (let ([res (git-commit! (or *xit-commit-dir* (xit-state-ref 'dir))
                        final-msg
                        *xit-commit-amend?*)])
              (if (hash-ref res 'success)
                (begin
                  (helix.buffer-close!)
                  (let ([first-line (if (pair? content-lines) (car content-lines) "commit")])
                    (xit-info (string-append "Committed: " first-line)))
                  (xit-state-call 'refresh-open-buffers)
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
  (unless (xit-state-ref 'dir)
    (xit-state-set! 'dir (git-repo-root (get-helix-cwd))))
  (if (xit-state-ref 'dir)
    (let ([res (git-commit! (xit-state-ref 'dir) msg #false)])
      (if (hash-ref res 'success)
        (begin
          (xit-info (string-append "Committed: " msg))
          (when (git-buffer-alive?) (refresh-git-buffer!))
          (xit-reload-all!))
        (xit-error (hash-ref res 'message))))
    (xit-error "Not in a git repository")))

;; Git-like commit: :w on the commit editor saves the message file and commits.
;; Other saved files in the repo only trigger a silent status refresh.
(define (xit-on-document-saved! doc-id)
  (let ([commit-doc? (and *xit-commit-doc-id*
                      (equal? doc-id *xit-commit-doc-id*))])
    (when commit-doc?
      (git-commit-finish))
    (when (and (not commit-doc?)
           (xit-state-call 'doc-path-in-repo? doc-id))
      (xit-state-call 'auto-refresh)))
  void)

(unless *xit-save-hook-registered?*
  (set! *xit-save-hook-registered?* #true)
  (register-hook 'document-saved xit-on-document-saved!))
