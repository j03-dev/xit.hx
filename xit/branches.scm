(require-builtin helix/core/keymaps as helix.keymaps.)
(require-builtin helix/core/text as text.)
(require "helix/editor.scm")
(require "helix/misc.scm")
(require "helix/static.scm")
(require "helix/ext.scm")
(require "helix/keymaps.scm")
(require "helix/components.scm")
(require (prefix-in helix. "helix/commands.scm"))
(require "xit/xit/state.scm")
(require "xit/xit/status.scm")
(require "xit/xit/diff.scm")
(require "xit/xit-core.scm")

(provide branch-buffer-alive?
  refresh-branch-buffer!
  open-branch-buffer-for-dir
  current-branch-buffer-name
  xit-remote!
  xit-remote-busy?
  git-branches-fetch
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
  git-push
  git-pull
  xit-modal-input!
  xit-modal-confirm!)

(define *xit-branch-doc-id* #false)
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
(define *xit-remote-busy?* #false)

(define (xit-remote-busy?)
  *xit-remote-busy?*)

(xit-state-bind! 'branch-doc-id
  (lambda () *xit-branch-doc-id*)
  (lambda (value) (set! *xit-branch-doc-id* value)))

(define (branch-buffer-alive?)
  (and *xit-branch-doc-id* (editor-doc-exists? *xit-branch-doc-id*)))

;; Refresh the branch manager buffer.
(define *xit-branch-rendered-dir* #false)
(define *xit-branch-refresh-busy?* #false)
(define *xit-branch-refresh-pending?* #false)
(define *xit-branch-refresh-pending-target* #false)
(define *xit-branch-refresh-active-target* #false)
(define *xit-branch-refresh-generation* 0)

(define (render-branch-snapshot! doc-id dir head-info branches target-line)
  (set! *xit-branch-rendered-dir* dir)
  (set! *xit-branch-refresh-active-target* #false)
  (xit-with-doc-focus doc-id
    (lambda ()
      (let* ([text-buf (format-branch-buffer dir head-info branches
                        *xit-branch-show-help*)]
             [lines (split-many text-buf "\n")]
             [cur-line (or target-line (get-current-line-number))]
             [safe-line (max 0 (min cur-line (- (length lines) 1)))])
        (select_all)
        (replace-selection-with text-buf)
        (collapse_selection)
        (helix.goto-line (+ safe-line 1))))))

(define (branch-start-refresh! dir generation doc-id target-line)
  (set! *xit-branch-refresh-busy?* #true)
  (set! *xit-branch-refresh-active-target* target-line)
  (spawn-native-thread
    (lambda ()
      (let ([res
              (with-handler
                (lambda (err)
                  (hash 'ok #false 'error (to-string err)))
                (let* ([branches (git-branch-list dir)]
                       [head (or (git-branch-head-info branches)
                              (git-head-info dir))])
                  (hash 'ok #true 'head head 'branches branches)))])
        (hx.with-context
          (lambda ()
            (branch-refresh-done! generation dir doc-id target-line res))))))
  void)

(define (branch-refresh-done! generation dir doc-id target-line res)
  (set! *xit-branch-refresh-busy?* #false)
  (when (and (= generation *xit-branch-refresh-generation*)
         (branch-buffer-alive?)
         (equal? doc-id *xit-branch-doc-id*)
         (equal? dir (xit-state-ref 'dir)))
    (if (hash-ref res 'ok)
      (render-branch-snapshot! doc-id dir
        (hash-ref res 'head)
        (hash-ref res 'branches)
        target-line)
      (xit-error (string-append "Branch refresh failed: "
                  (or (hash-try-get res 'error) "unknown error")))))
  (when *xit-branch-refresh-pending?*
    (let ([target *xit-branch-refresh-pending-target*]
          [pending-dir (xit-state-ref 'dir)])
      (set! *xit-branch-refresh-pending?* #false)
      (set! *xit-branch-refresh-pending-target* #false)
      (when (and pending-dir (branch-buffer-alive?))
        (branch-start-refresh! pending-dir
          *xit-branch-refresh-generation*
          *xit-branch-doc-id*
          target))))
  void)

(define (refresh-branch-buffer! [target-line #false])
  (when (and (xit-state-ref 'dir) (branch-buffer-alive?))
    (set! *xit-branch-refresh-generation*
      (+ *xit-branch-refresh-generation* 1))
    (if *xit-branch-refresh-busy?*
      (begin
        (set! *xit-branch-refresh-pending?* #true)
        (set! *xit-branch-refresh-pending-target*
          (or target-line
            *xit-branch-refresh-pending-target*
            *xit-branch-refresh-active-target*)))
      (branch-start-refresh! (xit-state-ref 'dir)
        *xit-branch-refresh-generation*
        *xit-branch-doc-id*
        target-line)))
  void)

;; Open or focus the branch manager buffer.
(define (open-branch-buffer-for-dir dir)
  (let* ([canonical (with-handler (lambda (_) dir) (canonicalize-path dir))]
         [repo-root (git-repo-root canonical)])
    (if (not repo-root)
      (xit-error (string-append "Not a git repository: " canonical))
      (begin
        (xit-state-set! 'dir repo-root)
        (if (branch-buffer-alive?)
          (begin
            (unless (equal? repo-root *xit-branch-rendered-dir*)
              (set! *xit-branch-rendered-dir* #false))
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
                  (xit-install-buffer-keymap! XIT-BRANCH-BUFFER-NAME
                    XIT-BRANCH-KEYMAPS)
                  (helix.keymaps.#%add-reverse-mapping
                    (doc-id->usize doc-id)
                    XIT-BRANCH-BUFFER-NAME)
                  (refresh-branch-buffer! 7)
                  (xit-set-buffer-language! "xit" "git-commit"))))))))))

;; Branch name on the current line of *git-branches*.
(define (current-branch-buffer-name)
  (let ([fallback (if (xit-state-ref 'dir)
                   (hash-ref (git-head-info (xit-state-ref 'dir)) 'branch)
                   "HEAD")])
    (if (branch-buffer-alive?)
      (if (equal? (xit-state-ref 'dir) *xit-branch-rendered-dir*)
        (let* ([rope (editor->text *xit-branch-doc-id*)]
               [text (text.rope->string rope)]
               [lines (split-many text "\n")]
               [line (xit-line-at lines (get-current-line-number))]
               [name (parse-branch-line line)])
          (or name fallback))
        #false)
      fallback)))

;; Run a blocking remote operation off the editor thread. `git-remote-async!`
;; calls back from its worker thread, so every Helix action (notifications and
;; buffer refresh) is marshalled back with `hx.with-context`.
(define (xit-remote! op-name start-msg done-msg args [reload-after? #false]
         [fallback-on-failure? #false]
         [notify? #true]
         [repo-dir #false]
         [failure-hint #false])
  (unless (or repo-dir (xit-state-ref 'dir))
    (xit-state-set! 'dir (git-repo-root (get-helix-cwd))))
  (let ([dir (or repo-dir (xit-state-ref 'dir))])
    (cond
      [(not dir)
        (when notify? (xit-error "Not in a git repository"))]
      [*xit-remote-busy?*
        (when notify? (xit-error (string-append op-name " is already running")))]
      [else
        (set! *xit-remote-busy?* #true)
        (when notify? (xit-info start-msg))
        (git-remote-async!
          dir
          args
          (lambda (res)
            (hx.with-context
              (lambda ()
                (set! *xit-remote-busy?* #false)
                (if (hash-ref res 'ok)
                  (begin
                    (when notify? (xit-info done-msg))
                    (xit-state-call 'auto-refresh)
                    (when reload-after? (xit-reload-all!)))
                  (if fallback-on-failure?
                    (begin
                      (when notify?
                        (xit-info "Fetch unavailable; showing cached remote refs"))
                      (xit-state-call 'auto-refresh))
                    (let* ([err (trim (hash-ref res 'stderr))]
                           [out (trim (hash-ref res 'stdout))]
                           [detail (if (string=? err "") out err)])
                      (xit-error
                        (if failure-hint
                          (string-append failure-hint ": " detail)
                          detail)))))))))
        void])))

;; Fetch remote refs before rendering branch tracking information.
(define (git-branches-fetch [notify? #true])
  (xit-remote! "Fetch" "Fetching branches..." "Branches refreshed"
    '("fetch" "--all" "--prune")
    #false
    #true
    notify?))

;;@doc
;; Open or focus the branch manager buffer
(define (git-branches)
  (unless (xit-state-ref 'dir)
    (xit-state-set! 'dir (git-repo-root (get-helix-cwd))))
  (if (xit-state-ref 'dir)
    (begin
      (open-branch-buffer-for-dir (xit-state-ref 'dir))
      (git-branches-fetch #false))
    (xit-error "Not in a git repository")))

;;@doc
;; Refresh the branch manager buffer
(define (git-branches-refresh)
  (unless (xit-state-ref 'dir)
    (xit-state-set! 'dir (git-repo-root (get-helix-cwd))))
  (if (branch-buffer-alive?)
    (git-branches-fetch)
    (xit-error "No active branch buffer")))

;; Use a real Git revision for branch creation, including detached HEAD.
(define (git-branches-local-start dir)
  (let ([branch (hash-ref (git-head-info dir) 'branch)])
    (if (string=? branch "HEAD (detached)") "HEAD" branch)))

(define (git-branches-apply-checkout! res)
  (if (hash-ref res 'success)
    (begin
      (xit-info (hash-ref res 'message))
      (xit-state-call 'refresh-open-buffers)
      (xit-reload-all!))
    (xit-error (hash-ref res 'message))))

(define (git-branches-checkout-name! name)
  (git-branches-apply-checkout!
    (git-branch-checkout! (xit-state-ref 'dir) name)))

(define (git-branches-checkout-tag! tag)
  (git-branches-apply-checkout!
    (git-tag-checkout! (xit-state-ref 'dir) tag)))

;;@doc
;; Check out the branch under the cursor
(define (git-branches-checkout)
  (unless (xit-state-ref 'dir)
    (xit-state-set! 'dir (git-repo-root (get-helix-cwd))))
  (when (xit-state-ref 'dir)
    (let ([name (current-branch-buffer-name)])
      (if name
        (git-branches-checkout-name! name)
        (xit-error "Branch list is still loading"))))
  void)

(define (git-branches-create-named! name start track?)
  (when (and name (not (string=? (trim name) "")))
    (let ([res (git-branch-create! (xit-state-ref 'dir) (trim name) start track?)])
      (if (hash-ref res 'success)
        (begin
          (xit-info (hash-ref res 'message))
          (xit-state-call 'refresh-open-buffers)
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

(define (xit-branch-source kind label start)
  (hash 'kind kind 'label label 'start start))

(define (xit-branch-source-local local-start)
  (xit-branch-source 'local
    (string-append "local    " local-start)
    local-start))

(define (xit-branch-source-remote remote-start)
  (xit-branch-source 'remote
    (string-append "remote   " remote-start)
    remote-start))

(define (xit-branch-source-tag tag)
  (xit-branch-source 'tag
    (string-append "tag      " tag)
    tag))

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
            (let ([kind (hash-ref source 'kind)]
                  [start (hash-ref source 'start)])
              (cond
                [(eq? kind 'remote) (git-branches-checkout-name! start)]
                [(eq? kind 'tag) (git-branches-checkout-tag! start)]
                [else (git-branches-create-from! start #false)]))))))))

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
         [footer-base "type filter  tab move  enter select  esc"]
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
                 (max 34 (+ label-width 6)
                   (+ (string-length footer-base) 12)))))]
         [height (+ visible 4)]
         [x (+ (area-x rect)
             (max 0 (quotient (- (area-width rect) width) 2)))]
         [y (+ (area-y rect)
             (max 0 (quotient (- (area-height rect) height) 2)))]
         [input-prefix "Branch name: "]
         [query-width (max 0 (- width 2 (string-length input-prefix) 1))]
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
           [text (theme-scope-ref "ui.text")]
           [border (theme-scope-ref "ui.window")]
           [selected-style (theme-scope-ref "ui.menu.selected")])
      (buffer/clear-with frame (area x y width height) text)
      (block/render frame (area x y width height)
        (make-block text border "all" "rounded"))
      (frame-set-string! frame (+ x 2) y " Branch source "
        (style-with-bold text))
      (buffer/clear-with frame (area (+ x 1) (+ y 1) (- width 2) 1) text)
      (frame-set-string! frame (+ x 1) (+ y 1)
        (string-append input-prefix query-display " ")
        text)
      (if (= count 0)
        (frame-set-string! frame (+ x 1) (+ y 2) "(no matches)" text)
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
        (+ x 1 (string-length input-prefix) (string-length query-display))))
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
                      (git-branches-local-start (xit-state-ref 'dir))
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
          (max 0 (- (length (xit-branch-picker-filtered-sources)) 1)))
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

;;@doc
;; Create from the checked-out branch, check out a remote branch, or check out a tag
(define (git-branches-create)
  (unless (xit-state-ref 'dir)
    (xit-state-set! 'dir (git-repo-root (get-helix-cwd))))
  (when (xit-state-ref 'dir)
    (let* ([local-start (git-branches-local-start (xit-state-ref 'dir))]
           [remote-starts (git-remote-branch-sources (xit-state-ref 'dir))]
           [tags (git-tag-list (xit-state-ref 'dir))])
      (if (and (null? remote-starts) (null? tags))
        (git-branches-create-from! local-start #false)
        (let ([sources
                (append
                  (list (xit-branch-source-local local-start))
                  (map xit-branch-source-remote remote-starts)
                  (map xit-branch-source-tag tags))])
          (xit-branch-picker-open! sources)))))
  void)

;;@doc
;; Force-delete the non-current branch under the cursor, after confirmation
(define (git-branches-delete)
  (unless (xit-state-ref 'dir)
    (xit-state-set! 'dir (git-repo-root (get-helix-cwd))))
  (when (xit-state-ref 'dir)
    (let ([name (current-branch-buffer-name)])
      (if (not name)
        (xit-error "Branch list is still loading")
        (xit-modal-confirm!
          " Delete branch "
          (string-append "Delete branch " name "?")
          (lambda (confirmed?)
            (when confirmed?
              (let ([res (git-branch-delete! (xit-state-ref 'dir) name)])
                (if (hash-ref res 'success)
                  (begin
                    (xit-info (hash-ref res 'message))
                    (xit-state-call 'refresh-open-buffers))
                  (xit-error (hash-ref res 'message))))))))))
  void)

;;@doc
;; Rename the branch under the cursor
(define (git-branches-rename)
  (unless (xit-state-ref 'dir)
    (xit-state-set! 'dir (git-repo-root (get-helix-cwd))))
  (when (xit-state-ref 'dir)
    (let ([name (current-branch-buffer-name)])
      (cond
        [(not name)
          (xit-error "Branch list is still loading")]
        [(not (git-local-branch? (xit-state-ref 'dir) name))
          (xit-error "Cannot rename a remote branch here")]
        [else
          (xit-modal-input!
            (string-append " Enter new branch name for " name " ")
            ""
            name
            (lambda (new-name)
              (when (and new-name (not (string=? (trim new-name) "")))
                (let ([res (git-branch-rename! (xit-state-ref 'dir) name
                            (trim new-name))])
                  (if (hash-ref res 'success)
                    (begin
                      (xit-info (hash-ref res 'message))
                      (xit-state-call 'refresh-open-buffers)
                      (xit-reload-all!))
                    (xit-error (hash-ref res 'message)))))))])))
  void)

;;@doc
;; Merge the branch under the cursor into the current branch
(define (git-branches-merge)
  (unless (xit-state-ref 'dir)
    (xit-state-set! 'dir (git-repo-root (get-helix-cwd))))
  (when (xit-state-ref 'dir)
    (let* ([name (current-branch-buffer-name)]
           [current (hash-ref (git-head-info (xit-state-ref 'dir)) 'branch)])
      (cond
        [(not name)
          (xit-error "Branch list is still loading")]
        [(string=? name current)
          (xit-error "Cannot merge a branch into itself")]
        [else
          (xit-modal-confirm! " Merge "
            (string-append "Merge branch '" name "' into '" current "'?")
            (lambda (confirmed?)
              (when confirmed?
                (let ([res (git-branch-merge! (xit-state-ref 'dir) name)])
                  (cond
                    [(not (hash-ref res 'success))
                      (xit-error (hash-ref res 'message))]
                    [(hash-ref res 'conflicts)
                      (xit-error (hash-ref res 'message))
                      (xit-state-call 'refresh-open-buffers)
                      (xit-reload-all!)]
                    [else
                      (xit-info (hash-ref res 'message))
                      (xit-state-call 'refresh-open-buffers)
                      (xit-reload-all!)])))))])))
  void)

;;@doc
;; Diff current branch against the branch under the cursor (current...selected)
(define (git-branches-diff)
  (unless (xit-state-ref 'dir)
    (xit-state-set! 'dir (git-repo-root (get-helix-cwd))))
  (when (xit-state-ref 'dir)
    (let* ([current (hash-ref (git-head-info (xit-state-ref 'dir)) 'branch)]
           [selected (current-branch-buffer-name)])
      (if (not selected)
        (xit-error "Branch list is still loading")
        (let ([diff-text (git-branch-diff (xit-state-ref 'dir) current selected)])
          (if (string=? selected current)
            (xit-info "Already on the selected branch")
            (if (string=? (trim diff-text) "")
              (xit-info "No differences between these branches")
              (xit-show-diff! diff-text)))))))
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
;; Push the checked-out branch to remote without blocking Helix.
(define (git-push)
  (unless (xit-state-ref 'dir)
    (xit-state-set! 'dir (git-repo-root (get-helix-cwd))))
  (if (xit-state-ref 'dir)
    (xit-remote! "Push" "Pushing..." "Push done"
      (git-push-args (xit-state-ref 'dir))
      #true)
    (xit-error "Not in a git repository")))

;;@doc
;; Pull into the checked-out branch without blocking Helix.
(define (git-pull)
  (xit-remote! "Pull" "Pulling..." "Pull done" '("pull") #true))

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
                 (min max-start (max 0 (- cursor (- width 1))))]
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
         [hint (if input? "enter ok  esc cancel  C-u clear" "")]
         [available-width (max 10 (- (area-width rect) 4))]
         [width (max 10
                 (min available-width
                   (max *xit-modal-width* (+ (string-length hint) 4))))]
         [height 4]
         [x (+ (area-x rect)
             (max 0 (quotient (- (area-width rect) width) 2)))]
         [y (+ (area-y rect)
             (max 0 (quotient (- (area-height rect) height) 2)))])
    (XitModalLayout x y width height content hint)))

(define (xit-modal-render state rect frame)
  (when (and (>= (area-width rect) 12) (>= (area-height rect) 4))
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
      (buffer/clear-with frame (area (+ x 1) (+ y 1) (- width 2) 1) text)
      (frame-set-string! frame (+ x 1) (+ y 1) visible-content text)
      (when (eq? *xit-modal-mode* 'confirm)
        (let* ([visible-content-width (min (string-length content) (- width 2))]
               [max-button-width (max 1 (quotient (- width 7) 2))]
               [button-width (min max-button-width
                              (max 8 (quotient visible-content-width 4)))]
               [buttons-width (+ (* button-width 2) 3)]
               [button-x (+ x (quotient (- width buttons-width) 2))]
               [no-x (+ button-x button-width 3)]
               [yes-label "Yes[y]"]
               [no-label "No[n]"]
               [yes-style (if (= *xit-modal-confirm-index* 0)
                           selected-style
                           text)]
               [no-style (if (= *xit-modal-confirm-index* 1)
                          selected-style
                          text)])
          (buffer/clear-with frame (area button-x (+ y 2) button-width 1)
            yes-style)
          (frame-set-string! frame
            (+ button-x (quotient (- button-width (string-length yes-label)) 2))
            (+ y 2)
            yes-label
            yes-style)
          (buffer/clear-with frame (area no-x (+ y 2) button-width 1) no-style)
          (frame-set-string! frame
            (+ no-x (quotient (- button-width (string-length no-label)) 2))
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
      (enqueue-thread-local-callback (lambda () (callback result))))))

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
          [(or (key-event-left? event) (key-event-right? event)
              (key-event-up? event)
              (key-event-down? event)
              (key-event-tab? event))
            (set! *xit-modal-confirm-index* (- 1 *xit-modal-confirm-index*))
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
        (set! *xit-modal-cursor-index* (max 0 (- *xit-modal-cursor-index* 1)))
        event-result/consume]
      [(key-event-right? event)
        (set! *xit-modal-cursor-index*
          (min (string-length *xit-modal-buffer*) (+ *xit-modal-cursor-index* 1)))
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
    (max 36 (+ (max (string-length (string-append label initial))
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
