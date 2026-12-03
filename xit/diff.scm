(require-builtin helix/core/keymaps as helix.keymaps.)
(require "helix/editor.scm")
(require "helix/misc.scm")
(require "helix/static.scm")
(require "helix/ext.scm")
(require "helix/keymaps.scm")
(require (prefix-in helix. "helix/commands.scm"))
(require "xit/xit/state.scm")
(require "xit/xit-core.scm")
(require "xit/xit/status.scm")

(provide xit-split-doc-alive?
  xit-refresh-split!
  xit-close-split!
  xit-open-split!
  git-diff-toggle-split
  xit-diff-language
  xit-show-diff!
  git-diff-selection
  git-diff)

(define (xit-split-doc-alive?)
  (let ([doc-id (xit-state-ref 'diff-new-doc-id)])
    (and doc-id (editor-doc-exists? doc-id))))

(define (xit-refresh-split! text)
  (when (and (xit-state-ref 'diff-split?) (not (xit-split-doc-alive?)))
    (xit-state-set! 'diff-split? #false))
  (when (xit-state-ref 'diff-split?)
    (let ([columns (split-diff-columns text)])
      (xit-replace-doc-text! (xit-state-ref 'diff-doc-id) (car columns) "diff")
      (xit-replace-doc-text! (xit-state-ref 'diff-new-doc-id) (cdr columns)
        "diff")))
  void)

(define (xit-close-split! [focus-main? #true])
  (when (xit-state-ref 'diff-split?)
    (when (xit-split-doc-alive?)
      (with-handler (lambda (_) void)
        (xit-focus-doc! (xit-state-ref 'diff-new-doc-id))
        (helix.buffer-close!)))
    (xit-state-set! 'diff-new-doc-id #false)
    (xit-state-set! 'diff-split? #false)
    (when (diff-buffer-alive?)
      (xit-replace-doc-text! (xit-state-ref 'diff-doc-id)
        (xit-state-ref 'diff-text) "git-diff"))
    (when (and focus-main? (diff-buffer-alive?))
      (xit-focus-doc! (xit-state-ref 'diff-doc-id))))
  void)

(define (xit-open-split!)
  (when (diff-buffer-alive?)
    (let ([columns (split-diff-columns (xit-state-ref 'diff-text))])
      (xit-replace-doc-text! (xit-state-ref 'diff-doc-id) (car columns) "diff")
      (helix.vsplit-new)
      (enqueue-thread-local-callback
        (lambda ()
          (let ([new-doc (editor->doc-id (editor-focus))])
            (xit-state-set! 'diff-new-doc-id new-doc)
            (set-scratch-buffer-name! XIT-DIFF-NEW-BUFFER-NAME)
            (xit-install-buffer-keymap! XIT-DIFF-NEW-BUFFER-NAME
              XIT-DIFF-KEYMAPS)
            (helix.keymaps.#%add-reverse-mapping
              (doc-id->usize new-doc) XIT-DIFF-NEW-BUFFER-NAME)
            (xit-replace-doc-text! new-doc (cdr columns) "diff")
            (xit-state-set! 'diff-split? #true))))))
  void)

(define (git-diff-toggle-split)
  (if (xit-state-ref 'diff-split?)
    (begin
      (xit-close-split!)
      (xit-info "Single diff view"))
    (if (diff-buffer-alive?)
      (begin
        (xit-open-split!)
        (xit-info "Split diff view: old left, new right"))
      (xit-error "No active diff buffer")))
  void)

(define (xit-diff-language)
  (if (and (xit-state-ref 'conflict-path)
        (pair? (xit-state-ref 'conflict-blocks)))
    "xit-conflict"
    "git-diff"))

(define (xit-show-diff! diff-text)
  (xit-state-set! 'diff-text diff-text)
  (when (and (xit-state-ref 'diff-split?) (not (diff-buffer-alive?)))
    (xit-close-split! #false))
  (if (diff-buffer-alive?)
    (xit-replace-doc-text! (xit-state-ref 'diff-doc-id) diff-text
      (xit-diff-language))
    (begin
      (helix.new)
      (enqueue-thread-local-callback
        (lambda ()
          (let ([doc-id (editor->doc-id (editor-focus))])
            (xit-state-set! 'diff-doc-id doc-id)
            (set-scratch-buffer-name! XIT-DIFF-BUFFER-NAME)
            (xit-install-buffer-keymap! XIT-DIFF-BUFFER-NAME XIT-DIFF-KEYMAPS)
            (helix.keymaps.#%add-reverse-mapping
              (doc-id->usize doc-id) XIT-DIFF-BUFFER-NAME)
            (insert_string diff-text)
            (helix.goto-line 1)
            (xit-set-buffer-language! (xit-diff-language) "diff"))))))
  (xit-refresh-split! diff-text)
  void)

(define (git-diff-selection)
  (unless (git-buffer-alive?)
    (xit-error "No active git buffer"))
  (when (git-buffer-alive?)
    (let* ([targets (filter (lambda (target)
                             (eq? (hash-ref target 'type) 'entry))
                     (current-selection-targets))]
           [chunks (filter (lambda (text) (not (string=? (trim text) "")))
                    (map (lambda (target)
                          (git-diff-target (xit-state-ref 'dir) target))
                      targets))])
      (if (null? chunks)
        (xit-info "No file diff in selection")
        (xit-show-diff! (string-join chunks "\n"))))))

(define (git-diff)
  (unless (git-buffer-alive?)
    (let ([cwd (get-helix-cwd)])
      (when (git-repo? cwd)
        (xit-state-set! 'dir (git-repo-root cwd)))))
  (unless (xit-state-ref 'dir)
    (xit-error "Not in a git repository"))
  (when (xit-state-ref 'dir)
    (if (and (git-buffer-alive?) (> (length (current-selection-line-numbers)) 1))
      (git-diff-selection)
      (let* ([target (if (git-buffer-alive?)
                      (current-buffer-target)
                      (hash 'type 'none))]
             [diff-text (git-diff-target (xit-state-ref 'dir) target)])
        (if (and (eq? (hash-ref target 'type) 'entry)
             (eq? (hash-ref target 'section) 'unmerged))
          (xit-state-call 'conflict-open (hash-ref target 'path))
          (if (string=? (trim diff-text) "")
            (xit-info "No diff to display")
            (xit-show-diff! diff-text)))))))