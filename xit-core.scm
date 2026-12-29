;; xit-core.scm -- Git layer for xit.hx.
;; SPDX-License-Identifier: MIT OR Apache-2.0
;;
;; Pure Git logic: no Helix buffers, commands, keymaps or notifications live
;; here. xit.scm requires this module and provides the editor-facing layer.

(require-builtin steel/process)

(provide path-join
  git-exec
  git-remote-exec
  git-repo?
  git-repo-root
  git-has-commits?
  parse-branch-header
  parse-porcelain-status
  git-head-info
  git-status-entries
  git-recent-commits
  git-refs-fingerprint
  git-graph-snapshot
  git-cached-graph-snapshot
  git-store-graph-snapshot!
  git-repo-snapshot
  git-merge-info
  format-status-buffer
  parse-line-target
  git-stage-target!
  git-unstage-target!
  git-stage-targets!
  git-unstage-targets!
  git-toggle-stage-target!
  git-discard-target!
  git-stage-all!
  git-unstage-all!
  git-commit!
  git-diff-target
  git-staged-diff
  normalize-diff-line
  normalize-diff-text
  git-push-args
  git-push!
  git-pull!
  git-tag-create!
  git-tag-list
  git-tag-checkout!
  git-branch-list
  git-branch-head-info
  git-remote-branch-sources
  git-local-branch?
  git-branch-create!
  git-branch-checkout!
  git-branch-delete!
  git-branch-rename!
  git-branch-merge!
  git-commit-reword!
  git-commit-drop!
  git-merge-in-progress?
  git-merge-branch-name
  git-merge-continue!
  git-merge-abort!
  parse-conflict-blocks
  resolve-conflict-blocks
  split-diff-columns
  format-conflict-diff
  git-branch-diff
  commit-hash-from-line
  commit-subject-from-line
  commit-display-lines
  commits-display-lines
  format-branch-buffer
  format-graph-buffer
  parse-branch-line
  git-resolve-ours!
  git-resolve-theirs!
  extract-entry-path
  parse-buffer-sections
  calculate-save-actions
  git-remote-async!)

;; =============================================================================
;; Core Git Operations Engine
;; =============================================================================

(define (path-join base name)
  (string-append base (path-separator) name))

;; Git pathspecs interpret glob and magic syntax. Mark every path argument as
;; literal so spaces, brackets, leading '!' and leading ':' are just characters.
(define (git-pathspec path)
  (string-append ":(literal)" path))

;; Small helpers shared by the graph and branch renderers.
(define (all-but-last items)
  (if (null? items)
    '()
    (reverse (cdr (reverse items)))))

(define (digit-value ch)
  (let ([n (- (char->integer ch) 48)])
    (if (and (>= n 0) (<= n 9)) n #false)))

(define (xit-string->number value)
  (let loop ([i 0] [acc 0])
    (if (>= i (string-length value))
      acc
      (let ([d (digit-value (string-ref value i))])
        (if d
          (loop (+ i 1) (+ (* acc 10) d))
          acc)))))

(define (number-after-token text token)
  (let loop ([parts (split-whitespace text)])
    (cond
      [(null? parts) 0]
      [(string=? (car parts) token)
        (if (pair? (cdr parts)) (xit-string->number (cadr parts)) 0)]
      [else (loop (cdr parts))])))

;; Keep long author names from pushing the graph column too far right.
(define max-author-length 19)

(define (display-author name)
  (if (<= (string-length name) max-author-length)
    name
    (string-append
      (trim-right (substring name 0 (- max-author-length 3)))
      "...")))

;; Preview-only formatting. Very long single lines can exhaust Helix's
;; tree-sitter highlight match limit and lose their colors, so cut them for
;; display only; the staged diff sent to Git stays untouched.
(define max-diff-line-length 200)

(define (normalize-diff-line line)
  (let* ([len (string-length line)]
         [clean (if (and (> len 0)
                     (string=? (substring line (- len 1) len) "\r"))
                 (substring line 0 (- len 1))
                 line)])
    (if (<= (string-length clean) max-diff-line-length)
      clean
      (string-append
        (substring clean 0 (- max-diff-line-length 3))
        "..."))))

(define (normalize-diff-text text)
  (string-join
    (filter (lambda (line) (not (string=? (trim line) "")))
      (map normalize-diff-line (split-many text "\n")))
    "\n"))

;; Fixed-width columns used by the branch and commit views.
(define (pad-right text width)
  (let ([n (string-length text)])
    (if (>= n width)
      text
      (string-append text (make-string (- width n) #\space)))))

(define (max-string-length values)
  (let loop ([remaining values] [best 0])
    (if (null? remaining)
      best
      (loop (cdr remaining)
        (max best (string-length (car remaining)))))))

(define (hex-char? ch)
  (or (digit-value ch)
    (let ([n (char->integer ch)])
      (or (and (>= n 97) (<= n 102))
        (and (>= n 65) (<= n 70))))))

(define (string-contains? text needle)
  (let ([needle-len (string-length needle)]
        [len (string-length text)])
    (and (> needle-len 0)
      (let loop ([i 0])
        (cond
          [(> (+ i needle-len) len) #false]
          [(string=? (substring text i (+ i needle-len)) needle) #true]
          [else (loop (+ i 1))])))))

;; Find the first hex hash in a rendered commit line. The hash is the first
;; column, so the first 7-40 char hex run is the hash.
(define (commit-hash-from-line line)
  (let ([len (string-length line)])
    (let loop ([i 0])
      (cond
        [(>= i len) #false]
        [(hex-char? (string-ref line i))
          (let scan ([j i])
            (if (and (< j len) (hex-char? (string-ref line j)))
              (scan (+ j 1))
              (let ([candidate (substring line i j)])
                (if (and (>= (string-length candidate) 7)
                     (<= (string-length candidate) 40))
                  candidate
                  (loop j)))))]
        [else (loop (+ i 1))]))))

(define (commit-subject-from-line line)
  (let ([hash (commit-hash-from-line line)]
        [len (string-length line)]
        [nbsp (integer->char 160)])
    (if hash
      (let ([hash-len (string-length hash)])
        (let loop ([i 0])
          (cond
            [(> (+ i hash-len) len) ""]
            [(string=? (substring line i (+ i hash-len)) hash)
              (let find-first ([j (+ i hash-len)])
                (cond
                  [(>= j len) ""]
                  [(char=? (string-ref line j) nbsp)
                    (let find-second ([k (+ j 1)])
                      (cond
                        [(>= k len) ""]
                        [(char=? (string-ref line k) nbsp)
                          (if (< (+ k 1) len)
                            (substring line (+ k 1) len)
                            "")]
                        [else (find-second (+ k 1))]))]
                  [else (find-first (+ j 1))]))]
            [else (loop (+ i 1))])))
      "")))

;; Git commands must never prompt on the terminal Helix is using. Callers may
;; still override these defaults through the optional ENV argument.
(define git-default-env
  (list (cons "GIT_TERMINAL_PROMPT" "0")))

(define git-ssh-default-command "ssh -o BatchMode=yes")

(define (env-list-set? env key)
  (if (assoc key env) #true #false))

(define (parent-env-set? key)
  (Ok? (maybe-get-env-var key)))

;; Run a git command with a fully resolved child environment.
(define (git-run dir args env)
  (let* ([cmd
           (foldl
             (lambda (pair command-value)
               (with-env-var command-value (car pair) (cdr pair)))
             (command "git" (cons "-C" (cons dir args)))
             env)]
         [proc (~> cmd
                (with-stdin (open-input-file "/dev/null"))
                with-stdout-piped
                with-stderr-piped
                spawn-process)])
    (if (Ok? proc)
      (let* ([child (Ok->value proc)]
             [out-p (child-stdout child)]
             [err-p (child-stderr child)]
             [out (if out-p (read-port-to-string out-p) "")]
             [err (if err-p (read-port-to-string err-p) "")]
             ;; Git writes progress to stderr even on success, so use the
             ;; exit status when available and fall back to stderr.
             [code (with-handler
                    (lambda (_) #false)
                    (let ([status (wait child)])
                      (if (Ok? status) (Ok->value status) #false)))]
             [ok (cond
                  [(equal? code 0) #true]
                  [(equal? code #false) (string=? (trim err) "")]
                  [else #false])])
        (hash 'ok ok
          'stdout
          out
          'stderr
          err))
      (hash 'ok #false
        'stdout
        ""
        'stderr
        "Failed to spawn git process"))))

(define (git-config-set? dir key env)
  (hash-ref (git-run dir (list "config" "--get" key)
             (append git-default-env env))
    'ok))

(define (git-ssh-command-configured? dir env)
  (or (env-list-set? env "GIT_SSH_COMMAND")
    (env-list-set? env "GIT_SSH")
    (parent-env-set? "GIT_SSH_COMMAND")
    (parent-env-set? "GIT_SSH")
    (git-config-set? dir "core.sshCommand" env)))

;; Execute a git command in the given directory. ENV is an optional list of
;; (name . value) pairs applied to the spawned process only.
(define (git-exec dir args [env '()])
  (git-run dir args (append git-default-env env)))

;; Remote commands need a non-interactive SSH default. GIT_SSH_COMMAND takes
;; precedence over core.sshCommand and GIT_SSH, so only add it when no SSH
;; command is configured by the caller, environment, or Git config.
(define (git-remote-exec dir args [env '()])
  (git-exec dir args
    (if (git-ssh-command-configured? dir env)
      env
      (append env
        (list (cons "GIT_SSH_COMMAND" git-ssh-default-command))))))

;; Check if a directory is inside a git working tree
(define (git-repo? dir)
  (let ([res (git-exec dir '("rev-parse" "--is-inside-work-tree"))])
    (and (hash-ref res 'ok)
      (string=? (trim (hash-ref res 'stdout)) "true"))))

;; Get the toplevel root directory of the git repo
(define (git-repo-root dir)
  (let ([res (git-exec dir '("rev-parse" "--show-toplevel"))])
    (if (hash-ref res 'ok)
      (let ([out (trim (hash-ref res 'stdout))])
        (if (string=? out "") #false out))
      #false)))

;; Check if the repository has at least one commit
(define (git-has-commits? dir)
  (let ([res (git-exec dir '("rev-parse" "--verify" "HEAD"))])
    (hash-ref res 'ok)))

;; Parse the "## branch..." line from git status --porcelain -b
(define (parse-branch-header line)
  (let ([raw (trim (substring line 2 (string-length line)))])
    (cond
      [(or (starts-with? raw "No commits yet on ")
          (starts-with? raw "Initial commit on "))
        (hash 'branch (substring raw 18 (string-length raw))
          'status
          "No commits yet"
          'upstream
          #false
          'ahead
          0
          'behind
          0)]
      [(starts-with? raw "HEAD (no branch)")
        (hash 'branch "HEAD (detached)"
          'status
          "detached"
          'upstream
          #false
          'ahead
          0
          'behind
          0)]
      [else
        (let* ([parts (split-many raw " [")]
               [branch-part (list-ref parts 0)]
               [info-part (if (> (length parts) 1) (list-ref parts 1) #false)]
               [dots-parts (split-many branch-part "...")]
               [branch (list-ref dots-parts 0)]
               [upstream (if (> (length dots-parts) 1) (list-ref dots-parts 1) #false)]
               [ahead (if info-part (number-after-token info-part "ahead") 0)]
               [behind (if info-part (number-after-token info-part "behind") 0)]
               [status-desc
                 (cond
                   [(not upstream) "local"]
                   [(and (= ahead 0) (= behind 0)) "up to date"]
                   [(and (> ahead 0) (> behind 0)) "diverged"]
                   [(> behind 0) "need pull"]
                   [else "need push"])])
          (hash 'branch branch
            'status
            status-desc
            'upstream
            upstream
            'ahead
            ahead
            'behind
            behind))])))

;; Parse `git status --porcelain=v1 -b -uall -z` output. NUL delimiting avoids
;; Git's C-style quoting, so paths with spaces or Unicode stay byte-exact.
(define (parse-porcelain-status output)
  (let* ([records (filter (lambda (r) (> (string-length r) 0))
                   (split-many output (string (integer->char 0))))]
         [branch-info (hash 'branch "HEAD" 'status "unknown" 'upstream #false 'ahead 0 'behind 0)]
         [staged '()]
         [unstaged '()]
         [untracked '()]
         [unmerged '()])
    (let loop ([items records])
      (when (pair? items)
        (let ([record (car items)]
              [rest (cdr items)])
          (cond
            [(starts-with? record "## ")
              (set! branch-info (parse-branch-header record))
              (loop rest)]
            [(>= (string-length record) 4)
              (let* ([x (string-ref record 0)]
                     [y (string-ref record 1)]
                     ;; record = "XY PATH"; no trim, so spaces are preserved.
                     [path (substring record 3 (string-length record))]
                     ;; Renames/copies carry the original path in the next field.
                     [next (if (or (char=? x #\R) (char=? y #\R)
                                (char=? x #\C)
                                (char=? y #\C))
                            (if (pair? rest) (cdr rest) rest)
                            rest)]
                     [status (string x y)])
                (cond
                  [(or (char=? x #\U) (char=? y #\U)
                      (and (char=? x #\A) (char=? y #\A))
                      (and (char=? x #\D) (char=? y #\D)))
                    (set! unmerged (cons (cons status path) unmerged))]
                  [(and (char=? x #\?) (char=? y #\?))
                    (set! untracked (cons path untracked))]
                  [else
                    (when (member x '(#\M #\A #\D #\R #\C))
                      (set! staged (cons (cons (string x) path) staged)))
                    (when (member y '(#\M #\D))
                      (set! unstaged (cons (cons (string y) path) unstaged)))])
                (loop next))]
            [else (loop rest)]))))
    (hash 'branch branch-info
      'staged
      (reverse staged)
      'unstaged
      (reverse unstaged)
      'untracked
      (reverse untracked)
      'unmerged
      (reverse unmerged))))

;; Get head info from git status
(define (git-head-info dir)
  (let ([res (git-exec dir '("status" "--porcelain=v1" "-b"))])
    (if (hash-ref res 'ok)
      (let* ([lines (filter (lambda (l) (> (string-length l) 0))
                     (split-many (hash-ref res 'stdout) "\n"))])
        (if (and (pair? lines) (starts-with? (car lines) "## "))
          (parse-branch-header (car lines))
          (hash 'branch "HEAD" 'status "unknown" 'upstream #false 'ahead 0 'behind 0)))
      (hash 'branch "unknown" 'status "error" 'upstream #false 'ahead 0 'behind 0))))

;; Get all git status entries for a repo
(define (git-status-entries dir)
  (let ([res (git-exec dir '("status" "--porcelain=v1" "-b" "-uall" "-z"))])
    (if (hash-ref res 'ok)
      (parse-porcelain-status (hash-ref res 'stdout))
      (hash 'branch (hash 'branch "HEAD" 'status "error" 'upstream #false 'ahead 0 'behind 0)
        'staged
        '()
        'unstaged
        '()
        'untracked
        '()
        'unmerged
        '()))))

;; Get all commits with their parents, author, subject and decorations.
;; Unit separators keep commit fields from colliding with author names.
(define (parse-commit-log output fs)
  (let loop ([lines (filter (lambda (l) (> (string-length l) 0))
                     (split-many output "\n"))]
             [acc '()])
    (if (null? lines)
      (reverse acc)
      (let ([parts (split-many (car lines) fs)])
        (loop (cdr lines)
          (if (>= (length parts) 6)
            (cons (hash 'full (list-ref parts 0)
                   'hash
                   (list-ref parts 1)
                   'author
                   (trim (list-ref parts 2))
                   'parents
                   (filter (lambda (p) (> (string-length p) 0))
                     (split-many (list-ref parts 3) " "))
                   'subject
                   (trim (list-ref parts 4))
                   'decoration
                   (trim (list-ref parts 5)))
              acc)
            acc))))))

(define (git-recent-commits-result dir [count #false])
  (let* ([fs (string (integer->char 31))]
         [fmt (string-append "%H" fs "%h" fs "%an" fs "%P" fs "%s" fs "%d")]
         [args (append
                (list "log" "HEAD" "--topo-order" "--decorate"
                  "--decorate-refs=refs/heads"
                  "--decorate-refs=refs/tags")
                (if count
                  (list (string-append "-n" (number->string count)))
                  '())
                (list (string-append "--format=" fmt)))]
         [res (git-exec dir args)])
    (if (hash-ref res 'ok)
      (hash 'ok #true 'commits (parse-commit-log (hash-ref res 'stdout) fs))
      (hash 'ok #false 'commits '()))))

(define (git-recent-commits dir [count #false])
  (hash-ref (git-recent-commits-result dir count) 'commits))

(define (git-shallow-fingerprint dir)
  (let ([shallow-path (git-internal-path dir "shallow")])
    (if (path-exists? shallow-path)
      (with-handler
        (lambda (_) "shallow:unreadable")
        (call-with-input-file shallow-path read-port-to-string))
      "")))

;; Cheap fingerprint of the refs and shallow boundaries that feed the graph
;; (`git log HEAD`, like lazygit). HEAD itself must be part of the fingerprint
;; so switching branches invalidates the cached commit list and decorations.
(define (git-refs-fingerprint dir)
  (let* ([fs (string (integer->char 31))]
         [fmt (string-append "%(refname)" fs "%(objectname)")]
         [res (git-exec dir
               (list "for-each-ref" (string-append "--format=" fmt)
                 "refs/heads"
                 "refs/tags"))]
         [refs (if (hash-ref res 'ok)
                 (hash-ref res 'stdout)
                 "")]
         [head-hash-res (git-exec dir '("rev-parse" "--verify" "HEAD"))]
         [head-hash (if (hash-ref head-hash-res 'ok)
                      (trim (hash-ref head-hash-res 'stdout))
                      "")]
         [head-ref-res (git-exec dir '("symbolic-ref" "-q" "HEAD"))]
         [head-ref (if (hash-ref head-ref-res 'ok)
                     (trim (hash-ref head-ref-res 'stdout))
                     "detached")]
         [head (string-append head-ref fs head-hash)]
         [shallow (git-shallow-fingerprint dir)])
    (if (string=? shallow "")
      (string-append head "\n" refs)
      (string-append head "\n" refs "\n--shallow--\n" shallow))))

(define (commit-index-by-short-hash commits)
  ;; Older entries are inserted first so the newest matching commit wins,
  ;; matching the previous linear scan order.
  (let loop ([remaining (reverse commits)] [index (hash)])
    (if (null? remaining)
      index
      (let ([commit (car remaining)])
        (loop (cdr remaining)
          (hash-insert index (hash-ref commit 'hash) commit))))))

(define (make-graph-snapshot fingerprint commits)
  (hash 'fingerprint fingerprint
    'commits
    commits
    'lines
    (commits-display-lines commits)
    'index
    (commit-index-by-short-hash commits)))

;; Build a graph snapshot, reusing PREVIOUS when the refs fingerprint matches.
;; Callers that already ran `git-refs-fingerprint` can pass it as FINGERPRINT.
(define (git-graph-snapshot dir [previous #false] [force? #false]
         [fingerprint #false])
  (let* ([fp (or fingerprint (git-refs-fingerprint dir))]
         [prev-fp (and previous (hash-try-get previous 'fingerprint))]
         [reuse? (and (not force?)
                  previous
                  (string? prev-fp)
                  (string=? fp prev-fp))])
    (if reuse?
      previous
      (let ([res (git-recent-commits-result dir)])
        (if (hash-ref res 'ok)
          (make-graph-snapshot fp (hash-ref res 'commits))
          (make-graph-snapshot #false '()))))))

(define (empty-graph-snapshot fingerprint)
  (hash 'fingerprint fingerprint
    'commits
    '()
    'lines
    '()
    'index
    (hash)))

;; The cache is read before spawning a worker and updated only on the Helix
;; thread after the result comes back.
(define *git-graph-snapshot-cache* (box (hash)))

(define (git-cached-graph-snapshot dir)
  (hash-try-get (unbox *git-graph-snapshot-cache*) dir))

(define (git-store-graph-snapshot! dir snapshot)
  (when (string? (hash-try-get snapshot 'fingerprint))
    (set-box! *git-graph-snapshot-cache*
      (hash-insert (unbox *git-graph-snapshot-cache*) dir snapshot)))
  snapshot)

;; Rendered commit rows start with their hash.
(define (commit-line? line)
  (and (> (string-length line) 0)
    (hex-char? (string-ref line 0))))

;; The graph renderer follows lazygit's pipe model: a pipe is a connection from
;; one commit row to the next, and a cell draws the two characters needed to
;; show how the pipes touch that row.
(define start-commit-hash "XIT_START")
(define empty-commit-hash "4b825dc642cb6eb9a060e54bf8d69288fbee4904")

(define (make-pipe from-pos to-pos from-hash to-hash kind)
  (hash 'from-pos from-pos 'to-pos to-pos
    'from-hash
    from-hash
    'to-hash
    to-hash
    'kind
    kind))

(define (pipe-from-pos p) (hash-ref p 'from-pos))
(define (pipe-to-pos p) (hash-ref p 'to-pos))
(define (pipe-from-hash p) (hash-ref p 'from-hash))
(define (pipe-to-hash p) (hash-ref p 'to-hash))
(define (pipe-kind p) (hash-ref p 'kind))

(define (kind=? p kind) (eq? (pipe-kind p) kind))

(define (kind-order p)
  (cond
    [(kind=? p 'terminates) 0]
    [(kind=? p 'starts) 1]
    [else 2]))

(define (pipe<? a b)
  (let ([ap (pipe-to-pos a)]
        [bp (pipe-to-pos b)])
    (or (< ap bp)
      (and (= ap bp) (< (kind-order a) (kind-order b))))))

(define (insert-pipe p sorted)
  (cond
    [(null? sorted) (list p)]
    [(pipe<? p (car sorted)) (cons p sorted)]
    [else (cons (car sorted) (insert-pipe p (cdr sorted)))]))

(define (sort-pipes pipes)
  (let loop ([remaining pipes] [acc '()])
    (if (null? remaining)
      acc
      (loop (cdr remaining) (insert-pipe (car remaining) acc)))))

(define (filter-pipes pred pipes)
  (cond
    [(null? pipes) '()]
    [(pred (car pipes))
      (cons (car pipes) (filter-pipes pred (cdr pipes)))]
    [else (filter-pipes pred (cdr pipes))]))

(define (find-pipe pred pipes)
  (cond
    [(null? pipes) #false]
    [(pred (car pipes)) (car pipes)]
    [else (find-pipe pred (cdr pipes))]))

(define (same-hash? a b)
  (if (and a b) (string=? a b) #false))

(define (has-pos? positions pos)
  (if (member pos positions) #true #false))

(define (add-pos positions pos)
  (if (has-pos? positions pos) positions (cons pos positions)))

(define (max-position pipes best)
  (if (null? pipes)
    best
    (let ([p (car pipes)])
      (max-position (cdr pipes)
        (max best (pipe-from-pos p) (pipe-to-pos p))))))

(define (get-next-pipes prev-pipes commit)
  (let* ([current (filter-pipes
                   (lambda (p)
                     (and (not (kind=? p 'terminates))
                       (not (same-hash? (pipe-to-hash p)
                             empty-commit-hash))))
                   prev-pipes)]
         [max-pos (max-position current -1)]
         [target (find-pipe
                  (lambda (p)
                    (same-hash? (pipe-to-hash p)
                      (hash-ref commit 'full)))
                  current)]
         [pos (if target (pipe-to-pos target) (+ max-pos 1))]
         [parents (hash-ref commit 'parents)]
         [to-hash (if (null? parents)
                   empty-commit-hash
                   (car parents))]
         ;; Position sets are small integer flags. A vector avoids repeatedly
         ;; walking lists with `member` for every lane on every commit.
         [width (+ (max 0 max-pos)
                 (* 2 (+ (length current) (length parents)))
                 16)]
         [taken (make-vector width #false)]
         [traversed (make-vector width #false)]
         [traversed-cont (make-vector width #false)]
         [new-pipes '()])

    (define (has-in? table p)
      (and (>= p 0) (< p (vector-length table)) (vector-ref table p)))

    (define (mark! table p)
      (when (and (>= p 0) (< p (vector-length table)))
        (vector-set! table p #true)))

    (define (add-new! pipe)
      (set! new-pipes (cons pipe new-pipes)))

    (define (traverse! from to)
      (let ([left (min from to)]
            [right (max from to)])
        (let loop ([i left])
          (when (<= i right)
            (mark! traversed i)
            (loop (+ i 1))))
        (mark! taken to)))

    (define (next-available-continuing)
      (let loop ([i 0])
        (if (has-in? traversed i) (loop (+ i 1)) i)))

    (define (next-available-new)
      (let loop ([i 0])
        (if (or (has-in? taken i) (has-in? traversed-cont i))
          (loop (+ i 1))
          i)))

    (for-each
      (lambda (p)
        (when (not (same-hash? (pipe-to-hash p)
                    (hash-ref commit 'full)))
          (mark! traversed-cont (pipe-to-pos p))))
      current)

    (add-new! (make-pipe pos pos (hash-ref commit 'full) to-hash 'starts))

    (for-each
      (lambda (p)
        (cond
          [(same-hash? (pipe-to-hash p) (hash-ref commit 'full))
            (add-new!
              (make-pipe (pipe-to-pos p) pos
                (pipe-from-hash p)
                (pipe-to-hash p)
                'terminates))
            (traverse! (pipe-to-pos p) pos)]
          [(< (pipe-to-pos p) pos)
            (let ([available (next-available-continuing)])
              (add-new!
                (make-pipe (pipe-to-pos p) available
                  (pipe-from-hash p)
                  (pipe-to-hash p)
                  'continues))
              (traverse! (pipe-to-pos p) available))]))
      current)

    (when (> (length parents) 1)
      (for-each
        (lambda (parent)
          (let ([available (next-available-new)])
            (add-new!
              (make-pipe pos available
                (hash-ref commit 'full)
                parent
                'starts))
            (mark! taken available)))
        (cdr parents)))

    (for-each
      (lambda (p)
        (when (and (not (same-hash? (pipe-to-hash p)
                         (hash-ref commit 'full)))
               (> (pipe-to-pos p) pos))
          (let ([last (pipe-to-pos p)])
            (let loop ([i (pipe-to-pos p)])
              (when (> i pos)
                (if (or (has-in? taken i) (has-in? traversed i))
                  #false
                  (begin
                    (set! last i)
                    (loop (- i 1))))))
            (add-new!
              (make-pipe (pipe-to-pos p) last
                (pipe-from-hash p)
                (pipe-to-hash p)
                'continues))
            (traverse! (pipe-to-pos p) last))))
      current)

    (sort-pipes (reverse new-pipes))))

(define (commit-pipe-sets commits)
  (if (null? commits)
    '()
    (let ([initial (make-pipe 0 0 start-commit-hash
                    (hash-ref (car commits) 'full)
                    'starts)])
      (let loop ([remaining commits] [pipes (list initial)] [acc '()])
        (if (null? remaining)
          (reverse acc)
          (let ([next (get-next-pipes pipes (car remaining))])
            (loop (cdr remaining) next (cons next acc))))))))

;; A cell keeps the lines touching its top and bottom edges and its left and
;; right edges. Indexes: up, down, left, right, horizontal, type.
(define (make-cell) (make-vector 6 0))

(define (cell-up c) (vector-ref c 0))
(define (cell-down c) (vector-ref c 1))
(define (cell-left c) (vector-ref c 2))
(define (cell-right c) (vector-ref c 3))
(define (cell-type c) (vector-ref c 5))

(define (set-cell-up! c v) (vector-set! c 0 v))
(define (set-cell-down! c v) (vector-set! c 1 v))
(define (set-cell-left! c v) (vector-set! c 2 v))
(define (set-cell-right! c v) (vector-set! c 3 v))
(define (set-cell-horizontal! c v) (vector-set! c 4 v))
(define (set-cell-type! c v) (vector-set! c 5 v))

;; 0 = no line, 1 = straight, 2 = bends left, 3 = bends right.
(define (line-towards pos other)
  (cond
    [(< other pos) 2]
    [(> other pos) 3]
    [else 1]))

(define (box-chars up down left right)
  (cond
    [(and up down left right) (cons "│" "─")]
    [(and up down left (not right)) (cons "│" " ")]
    [(and up down (not left) right) (cons "│" "─")]
    [(and up down (not left) (not right)) (cons "│" " ")]
    [(and up (not down) left right) (cons "┴" "─")]
    [(and up (not down) left (not right)) (cons "╯" " ")]
    [(and up (not down) (not left) right) (cons "╰" "─")]
    [(and up (not down) (not left) (not right)) (cons "╵" " ")]
    [(and (not up) down left right) (cons "┬" "─")]
    [(and (not up) down left (not right)) (cons "╮" " ")]
    [(and (not up) down (not left) right) (cons "╭" "─")]
    [(and (not up) down (not left) (not right)) (cons "╷" " ")]
    [(and (not up) (not down) left right) (cons "─" "─")]
    [(and (not up) (not down) left (not right)) (cons "─" " ")]
    [(and (not up) (not down) (not left) right) (cons "╶" "─")]
    [else (cons " " " ")]))

(define (trim-right text)
  (let ([len (string-length text)])
    (let loop ([end len])
      (if (and (> end 0)
           (char=? (string-ref text (- end 1)) #\space))
        (loop (- end 1))
        (substring text 0 end)))))

(define (make-cells count)
  (let ([cells (make-vector count 0)])
    (let loop ([i 0])
      (when (< i count)
        (vector-set! cells i (make-cell))
        (loop (+ i 1))))
    cells))

(define (render-pipe-set pipes)
  (let* ([max-pos (max-position pipes 0)]
         [cells (make-cells (+ max-pos 1))]
         [commit-pos 0]
         [start-count 0]
         [is-merge? #false])

    (define (cell-at i) (vector-ref cells i))

    (define (set-horizontal! i)
      (let ([c (cell-at i)])
        (set-cell-horizontal! c 1)
        (set-cell-left! c 1)
        (set-cell-right! c 1)))

    (define (render-pipe! p)
      (let ([left (min (pipe-from-pos p) (pipe-to-pos p))]
            [right (max (pipe-from-pos p) (pipe-to-pos p))])
        (when (not (= left right))
          (let loop ([i (+ left 1)])
            (when (< i right)
              (set-horizontal! i)
              (loop (+ i 1))))
          (set-cell-right! (cell-at left) 1)
          (set-cell-left! (cell-at right) 1))
        (when (or (kind=? p 'starts) (kind=? p 'continues))
          (set-cell-down! (cell-at (pipe-to-pos p))
            (line-towards (pipe-to-pos p) (pipe-from-pos p))))
        (when (or (kind=? p 'terminates) (kind=? p 'continues))
          (set-cell-up! (cell-at (pipe-from-pos p))
            (line-towards (pipe-from-pos p) (pipe-to-pos p))))))

    (for-each
      (lambda (p)
        (cond
          [(kind=? p 'starts)
            (set! start-count (+ start-count 1))
            (set! commit-pos (pipe-from-pos p))]
          [(kind=? p 'terminates)
            (set! commit-pos (pipe-to-pos p))]))
      pipes)
    (set! is-merge? (> start-count 1))

    (for-each
      (lambda (p) (when (kind=? p 'starts) (render-pipe! p)))
      pipes)

    (for-each
      (lambda (p)
        (cond
          [(not (kind=? p 'starts))
            (cond
              [(and (kind=? p 'terminates)
                  (= (pipe-from-pos p) commit-pos)
                  (= (pipe-to-pos p) commit-pos))
                (when (not (same-hash? (pipe-from-hash p)
                            start-commit-hash))
                  (set-cell-up! (cell-at commit-pos) 1))]
              [else (render-pipe! p)])]))
      pipes)

    (for-each
      (lambda (p)
        (when (and (kind=? p 'starts)
               (same-hash? (pipe-to-hash p) empty-commit-hash))
          (set-cell-down! (cell-at (pipe-to-pos p)) 0)))
      pipes)

    (set-cell-type! (cell-at commit-pos) (if is-merge? 2 1))

    (trim-right
      (let loop ([i 0] [parts '()])
        (if (>= i (vector-length cells))
          (string-join (reverse parts) "")
          (let* ([c (cell-at i)]
                 [chars (box-chars (not (= (cell-up c) 0))
                         (not (= (cell-down c) 0))
                         (not (= (cell-left c) 0))
                         (not (= (cell-right c) 0)))]
                 [type (cell-type c)]
                 [first (if (or (= type 1) (= type 2))
                         "o"
                         (car chars))]
                 [second (if (= (cell-right c) 1) "─" " ")])
            (loop (+ i 1) (cons (string-append first second) parts))))))))

(define (spaces count)
  (let loop ([i 0] [out ""])
    (if (>= i count)
      out
      (loop (+ i 1) (string-append out " ")))))

;; Pull the first useful branch name out of a `git log --decorate` string.
(define (ref-part-name part)
  (let ([p (trim part)])
    (cond
      [(starts-with? p "HEAD -> ")
        (trim (substring p 8 (string-length p)))]
      [(or (string=? p "") (starts-with? p "tag: ")) #false]
      [(starts-with? p "origin/")
        (substring p 7 (string-length p))]
      [else p])))

;; Pull a tag name out of a `git log --decorate` entry.
(define (tag-part-name part)
  (let ([p (trim part)])
    (if (starts-with? p "tag: ")
      (let ([name (trim (substring p 5 (string-length p)))])
        (if (string=? name "") #false name))
      #false)))

(define (decoration-parts decoration)
  (let* ([len (string-length decoration)]
         [inner (if (and (> len 1) (char=? (string-ref decoration 0) #\())
                 (substring decoration 1 (- len 1))
                 decoration)])
    (split-many inner ", ")))

(define (branch-from-decoration decoration)
  (let loop ([remaining (decoration-parts decoration)] [fallback ""])
    (if (null? remaining)
      fallback
      (let* ([part (trim (car remaining))]
             [name (ref-part-name part)])
        (if (and name (starts-with? part "HEAD -> "))
          name
          (loop (cdr remaining)
            (if (and name (string=? fallback "")) name fallback)))))))

(define (tags-from-decoration decoration)
  (let loop ([remaining (decoration-parts decoration)] [acc '()])
    (if (null? remaining)
      (reverse acc)
      (let ([name (tag-part-name (car remaining))])
        (loop (cdr remaining)
          (if name (cons name acc) acc))))))

(define (decoration-display decoration)
  (if (string=? decoration "")
    ""
    (let ([branch (branch-from-decoration decoration)])
      (if (string=? branch "")
        ""
        (string-append "  ← " branch)))))

(define tag-display-separator (string (integer->char 160)))

(define (replace-char text from to)
  (list->string
    (map (lambda (ch) (if (char=? ch from) to ch))
      (string->list text))))

;; Keep user content from colliding with the non-breaking-space tag boundary.
(define (tag-display-name tag)
  (replace-char tag (integer->char 160) (integer->char #x2007)))

(define (subject-display-text subject)
  (replace-char subject (integer->char 160) #\space))

(define (tag-display-prefix decoration)
  (let ([tags (tags-from-decoration decoration)])
    (if (null? tags)
      ""
      (string-join
        (map (lambda (tag)
              (string-append (tag-display-name tag) tag-display-separator))
          tags)
        ""))))

;; Render `hash author graph subject`. Hash and author are padded so the graph
;; starts in one column; the graph itself is not padded, so the message stays
;; one visible space after it instead of moving into an aligned column.
(define (commits-display-lines commits)
  (if (null? commits)
    '()
    (let* ([hash-width (max-string-length
                        (map (lambda (c) (hash-ref c 'hash)) commits))]
           [author-width (max-string-length
                          (map (lambda (c) (display-author (hash-ref c 'author)))
                            commits))]
           [initial-pipe (make-pipe 0 0 start-commit-hash
                          (hash-ref (car commits) 'full)
                          'starts)]
           [nbsp (string (integer->char 160))])
      ;; Stream rows instead of keeping every intermediate pipe set alive at
      ;; once. The rendered output is identical to committing all rows first.
      (let loop ([remaining commits] [pipes (list initial-pipe)] [acc '()])
        (if (null? remaining)
          (reverse acc)
          (let* ([commit (car remaining)]
                 [next-pipes (get-next-pipes pipes commit)]
                 [graph (render-pipe-set next-pipes)]
                 [decoration (hash-ref commit 'decoration)]
                 [line (string-append
                        (pad-right (hash-ref commit 'hash) hash-width)
                        " "
                        (pad-right (display-author (hash-ref commit 'author))
                          author-width)
                        nbsp
                        graph
                        nbsp
                        (tag-display-prefix decoration)
                        (subject-display-text (hash-ref commit 'subject))
                        (if (string=? decoration "")
                          ""
                          (decoration-display decoration)))])
            (loop (cdr remaining) next-pipes (cons line acc))))))))

(define (commit-display-lines commit)
  (commits-display-lines (list commit)))

;; Branches with ahead/behind counts, upstream and last commit metadata.
(define (normalize-upstream-track track)
  (replace-char
    (replace-char
      (replace-char track (integer->char 91) #\space)
      (integer->char 93)
      #\space)
    #\,
    #\space))

(define (git-branch-list dir)
  (let* ([fs (string (integer->char 31))]
         [fmt (string-append "%(refname:short)" fs "%(HEAD)" fs
               "%(upstream:short)"
               fs
               "%(upstream:track)"
               fs
               "%(objectname:short)"
               fs
               "%(subject)")]
         [res (git-exec dir
               (list "for-each-ref"
                 "--sort=refname"
                 "--sort=-committerdate"
                 (string-append "--format=" fmt)
                 "refs/heads"))])
    (if (not (hash-ref res 'ok))
      '()
      (let loop ([lines (filter (lambda (l) (> (string-length l) 0))
                         (split-many (hash-ref res 'stdout) "\n"))]
                 [acc '()])
        (if (null? lines)
          (reverse acc)
          (let ([parts (split-many (car lines) fs)])
            (if (< (length parts) 6)
              (loop (cdr lines) acc)
              (let* ([name (list-ref parts 0)]
                     [current? (string=? (trim (list-ref parts 1)) "*")]
                     [upstream-raw (trim (list-ref parts 2))]
                     [upstream (if (string=? upstream-raw "") #false upstream-raw)]
                     [track (normalize-upstream-track (trim (list-ref parts 3)))]
                     [ahead (if upstream (number-after-token track "ahead") 0)]
                     [behind (if upstream (number-after-token track "behind") 0)]
                     [status
                       (cond
                         [(not upstream) "local"]
                         [(and (= ahead 0) (= behind 0)) "up to date"]
                         [(and (> ahead 0) (> behind 0)) "diverged"]
                         [(> behind 0) "need pull"]
                         [else "need push"])]
                     [branch
                       (hash 'name name
                         'current
                         current?
                         'upstream
                         upstream
                         'ahead
                         ahead
                         'behind
                         behind
                         'status
                         status
                         'hash
                         (trim (list-ref parts 4))
                         'subject
                         (trim (list-ref parts 5)))])
                (loop (cdr lines) (cons branch acc))))))))))

;; Derive the Head line for the branch manager from the branch list that is
;; already loaded. Returns #false for detached HEAD or an unborn branch.
(define (git-branch-head-info branches)
  (let loop ([remaining branches])
    (if (null? remaining)
      #false
      (let ([branch (car remaining)])
        (if (hash-ref branch 'current)
          (hash 'branch (hash-ref branch 'name)
            'upstream
            (hash-ref branch 'upstream)
            'ahead
            (hash-ref branch 'ahead)
            'behind
            (hash-ref branch 'behind)
            'status
            (hash-ref branch 'status))
          (loop (cdr remaining)))))))

;; Local tags available as checkout targets in the branch source picker.
(define (git-tag-list dir)
  (let ([res (git-exec dir
              '("for-each-ref" "--sort=refname" "--format=%(refname:lstrip=2)"
                "refs/tags"))])
    (if (not (hash-ref res 'ok))
      '()
      (filter (lambda (name) (> (string-length name) 0))
        (split-many (hash-ref res 'stdout) "\n")))))

(define (git-remote-branch-sources dir)
  (let* ([fs (string (integer->char 31))]
         [fmt (string-append "%(refname:short)" fs "%(symref)")]
         [res (git-exec dir
               (list "for-each-ref" (string-append "--format=" fmt)
                 "refs/remotes"))])
    (if (not (hash-ref res 'ok))
      '()
      (let loop ([lines (filter (lambda (line) (> (string-length line) 0))
                         (split-many (hash-ref res 'stdout) "\n"))]
                 [acc '()])
        (if (null? lines)
          (reverse acc)
          (let ([parts (split-many (car lines) fs)])
            (if (< (length parts) 2)
              (loop (cdr lines) acc)
              (let ([name (trim (list-ref parts 0))]
                    [symref (trim (list-ref parts 1))])
                (if (string=? symref "")
                  (loop (cdr lines) (cons name acc))
                  (loop (cdr lines) acc))))))))))

(define (git-local-branch? dir name)
  (hash-ref (git-exec dir
             (list "show-ref" "--verify" "--quiet"
               (string-append "refs/heads/" name)))
    'ok))

(define (git-local-tracking-branch dir remote-name)
  (let* ([branches (git-branch-list dir)]
         [matches
           (filter
             (lambda (branch)
               (and (hash-ref branch 'upstream)
                 (string=? (hash-ref branch 'upstream) remote-name)))
             branches)])
    (if (pair? matches)
      (hash-ref (car matches) 'name)
      #false)))

(define (git-branch-create! dir name [start #false] [track? #false])
  (if (string=? (trim name) "")
    (hash 'success #false 'message "Branch name cannot be empty")
    (let ([res (cond
                [(and start track?)
                  (git-exec dir (list "switch" "--track" "-c" name start))]
                [start (git-exec dir (list "switch" "-c" name start))]
                [else (git-exec dir (list "switch" "-c" name))])])
      (if (hash-ref res 'ok)
        (hash 'success #true
          'message
          (string-append "Created and switched to branch: " name))
        (hash 'success #false 'message (hash-ref res 'stderr))))))

(define (git-branch-checkout! dir name)
  (let* ([branch (hash-ref (git-head-info dir) 'branch)]
         [local? (git-local-branch? dir name)]
         [tracking-name (if local? #false
                         (git-local-tracking-branch dir name))]
         [target-name (or tracking-name name)])
    (if (string=? branch target-name)
      (hash 'success #true 'message (string-append "Already on branch: " target-name))
      (let ([res (git-exec dir
                  (cond
                    [local? (list "switch" "--" name)]
                    [tracking-name (list "switch" "--" tracking-name)]
                    [else (list "switch" "--track" name)]))])
        (if (hash-ref res 'ok)
          (hash 'success #true
            'message
            (string-append
              (cond
                [local? "Switched to branch: "]
                [tracking-name "Switched to tracking branch: "]
                [else "Tracking remote branch: "])
              target-name))
          (hash 'success #false 'message (hash-ref res 'stderr)))))))

;; Check out a tag directly on a detached HEAD.
(define (git-tag-checkout! dir tag-name)
  (let* ([tag (trim tag-name)]
         [valid-name? (and (not (string=? tag ""))
                       (hash-ref (git-exec dir
                                  (list "check-ref-format"
                                    (string-append "refs/tags/" tag)))
                         'ok))])
    (cond
      [(string=? tag "")
        (hash 'success #false 'message "Tag name cannot be empty")]
      [(not valid-name?)
        (hash 'success #false 'message (string-append "Invalid tag name: " tag))]
      [(not (git-tag-exists? dir tag))
        (hash 'success #false 'message (string-append "Tag not found: " tag))]
      [else
        (let ([res (git-exec dir
                    (list "switch" "--detach"
                      (string-append "refs/tags/" tag)))])
          (if (hash-ref res 'ok)
            (hash 'success #true
              'message
              (string-append "Checked out tag: " tag))
            (let ([err (trim (hash-ref res 'stderr))])
              (hash 'success #false
                'message
                (if (string=? err "") "Failed to check out tag" err)))))])))

(define (git-branch-delete! dir name)
  (let ([branch (hash-ref (git-head-info dir) 'branch)])
    (cond
      [(not (git-local-branch? dir name))
        (hash 'success #false 'message "Cannot delete a remote branch here")]
      [(string=? branch name)
        (hash 'success #false 'message "Cannot delete the current branch")]
      [else
        (let ([res (git-exec dir (list "branch" "-D" "--" name))])
          (if (hash-ref res 'ok)
            (hash 'success #true 'message (string-append "Deleted branch: " name))
            (hash 'success #false 'message (hash-ref res 'stderr))))])))

(define (git-branch-rename! dir old-name new-name)
  (let ([new-name (trim new-name)])
    (cond
      [(string=? new-name "")
        (hash 'success #false 'message "Branch name cannot be empty")]
      [(not (git-local-branch? dir old-name))
        (hash 'success #false 'message "Cannot rename a remote branch here")]
      [(string=? old-name new-name)
        (hash 'success #true 'message "Branch name unchanged")]
      [else
        (let ([res (git-exec dir (list "branch" "-m" "--" old-name new-name))])
          (if (hash-ref res 'ok)
            (hash 'success #true
              'message
              (string-append "Renamed branch: " old-name " -> " new-name))
            (hash 'success #false 'message (hash-ref res 'stderr))))])))

(define (git-branch-merge! dir name)
  (let ([res (git-exec dir
              (list "merge" "--no-ff" "--no-edit"
                "-m"
                (string-append "Merge branch '" name "'")
                name))]
        [conflicts? (not (null? (hash-ref (git-status-entries dir) 'unmerged)))])
    (cond
      [conflicts?
        (hash 'success #true 'conflicts #true
          'message
          (string-append "Merge conflicts while merging " name))]
      [(hash-ref res 'ok)
        (hash 'success #true 'conflicts #false
          'message
          (string-append "Merged branch: " name))]
      [else
        (hash 'success #false 'conflicts #false
          'message
          (hash-ref res 'stderr))])))

;; Merge in progress helpers. MERGE_HEAD exists only while a merge is unresolved.
(define (git-merge-head-hash dir)
  (let ([res (git-exec dir '("rev-parse" "--verify" "MERGE_HEAD"))])
    (if (hash-ref res 'ok)
      (trim (hash-ref res 'stdout))
      #false)))

(define (git-merge-in-progress? dir)
  (if (git-merge-head-hash dir) #true #false))

(define (git-merge-branch-for-hash dir hash)
  (let* ([refs (git-exec dir
                (list "for-each-ref" "--points-at" hash
                  "--format=%(refname:short)"
                  "refs/heads"))]
         [out (trim (hash-ref refs 'stdout))])
    (if (string=? out "") hash out)))

(define (git-merge-branch-name dir)
  (let ([merge-hash (git-merge-head-hash dir)])
    (if merge-hash
      (git-merge-branch-for-hash dir merge-hash)
      #false)))

;; Resolve merge state once per repository refresh. The status renderer uses
;; this cached value for fold/unfold so rendering never spawns Git.
(define (git-merge-info dir)
  (let ([merge-hash (git-merge-head-hash dir)])
    (if merge-hash
      (hash 'active #true 'branch (git-merge-branch-for-hash dir merge-hash))
      (hash 'active #false 'branch #false))))

;; Build one consistent repository snapshot for all open xit buffers. When the
;; graph must be rebuilt, ON-GRAPH-MISS receives a fast status snapshot with the
;; previous (or empty) graph so the UI can render before full history loads.
(define (git-repo-snapshot dir [previous-graph #false] [force-graph? #false]
         [on-graph-miss #false])
  (let* ([entries (git-status-entries dir)]
         [head (hash-ref entries 'branch)]
         [merge (git-merge-info dir)]
         [fingerprint (git-refs-fingerprint dir)]
         [prev-fp (and previous-graph
                   (hash-try-get previous-graph 'fingerprint))]
         [reuse? (and (not force-graph?)
                  previous-graph
                  (string? prev-fp)
                  (string=? fingerprint prev-fp))])
    (unless reuse?
      (when on-graph-miss
        (let ([graph (or previous-graph (empty-graph-snapshot fingerprint))])
          (on-graph-miss
            (hash 'dir dir
              'entries
              entries
              'head
              head
              'graph
              graph
              'commits
              (hash-ref graph 'commits)
              'graph-lines
              (hash-ref graph 'lines)
              'merge-info
              merge
              'graph-loading?
              #true)))))
    (let ([graph (if reuse?
                  previous-graph
                  (let ([res (git-recent-commits-result dir)])
                    (if (hash-ref res 'ok)
                      (make-graph-snapshot fingerprint (hash-ref res 'commits))
                      (make-graph-snapshot #false '()))))])
      (hash 'dir dir
        'entries
        entries
        'head
        head
        'graph
        graph
        'commits
        (hash-ref graph 'commits)
        'graph-lines
        (hash-ref graph 'lines)
        'merge-info
        merge))))

(define (git-merge-continue! dir)
  (git-exec dir '("-c" "core.editor=true" "merge" "--continue")
    (list (cons "GIT_EDITOR" "true"))))

(define (git-merge-abort! dir)
  (git-exec dir '("merge" "--abort")))

;; =============================================================================
;; Commit message rewriting
;; =============================================================================

(define (git-head-hash dir)
  (let ([res (git-exec dir '("rev-parse" "--verify" "HEAD"))])
    (if (hash-ref res 'ok)
      (trim (hash-ref res 'stdout))
      #false)))

;; Resolve a path inside the repository's git directory (works in worktrees).
(define (git-internal-path dir name)
  (let* ([res (git-exec dir
               (list "rev-parse" "--path-format=absolute" "--git-path" name))]
         [out (trim (hash-ref res 'stdout))])
    (if (and (hash-ref res 'ok) (> (string-length out) 0))
      out
      (path-join dir (path-join ".git" name)))))

(define (write-text-file! path text)
  (when (path-exists? path)
    (delete-file! path))
  (call-with-output-file path
    (lambda (out) (display text out)))
  void)

(define (git-reword-message-editor-script)
  (string-append
    "#!/bin/sh\n"
    "cp \"$XIT_REWORD_MESSAGE_FILE\" \"$1\"\n"))

(define (git-commit-rewrite-head! dir message)
  (let* ([msg-path (git-internal-path dir "xit-reword-message-editor.sh")]
         [message-path (git-internal-path dir "xit-reword-message.txt")]
         [env (list
               (cons "GIT_EDITOR" (string-append "sh " msg-path))
               (cons "XIT_REWORD_MESSAGE_FILE" message-path))]
         [res
           (begin
             (write-text-file! msg-path (git-reword-message-editor-script))
             (write-text-file! message-path message)
             (git-exec dir
               '("commit" "--amend" "--only" "--no-verify" "--allow-empty"
                 "--cleanup=verbatim")
               env))])
    (with-handler (lambda (_) void)
      (when (path-exists? msg-path) (delete-file! msg-path))
      (when (path-exists? message-path) (delete-file! message-path)))
    (if (hash-ref res 'ok)
      (hash 'success #true
        'message
        (string-append "Reworded commit: " (git-commit-message-subject message)))
      (hash 'success #false 'message (trim (hash-ref res 'stderr))))))

(define (git-commit-rewrite-rebase! dir target message)
  (let* ([seq-path (git-internal-path dir "xit-reword-sequence-editor.sh")]
         [msg-path (git-internal-path dir "xit-reword-message-editor.sh")]
         [message-path (git-internal-path dir "xit-reword-message.txt")]
         [seq-script
           (string-append
             "#!/bin/sh\n"
             "awk -v target=\"$XIT_REWORD_TARGET\" '\n"
             "  BEGIN { done = 0 }\n"
             "  !done && $1 == \"pick\" && (index(target, $2) == 1 || index($2, target) == 1) { $1 = \"reword\"; done = 1 }\n"
             "  { print }\n"
             "' \"$1\" > \"$1.xit\" && mv \"$1.xit\" \"$1\"\n")]
         [msg-script (git-reword-message-editor-script)]
         [parent (git-exec dir
                  (list "rev-parse" "--verify" (string-append target "^")))]
         [args (if (hash-ref parent 'ok)
                (list "-c" "commit.cleanup=verbatim" "rebase" "-i"
                  (string-append target "^"))
                (list "-c" "commit.cleanup=verbatim" "rebase" "-i" "--root"))]
         [env (list
               (cons "GIT_SEQUENCE_EDITOR" (string-append "sh " seq-path))
               (cons "GIT_EDITOR" (string-append "sh " msg-path))
               (cons "XIT_REWORD_TARGET" target)
               (cons "XIT_REWORD_MESSAGE_FILE" message-path))]
         [res
           (begin
             (write-text-file! seq-path seq-script)
             (write-text-file! msg-path msg-script)
             (write-text-file! message-path message)
             (git-exec dir args env))])
    (with-handler (lambda (_) void)
      (when (path-exists? seq-path) (delete-file! seq-path))
      (when (path-exists? msg-path) (delete-file! msg-path))
      (when (path-exists? message-path) (delete-file! message-path)))
    (if (hash-ref res 'ok)
      (hash 'success #true
        'message
        (string-append "Reworded commit: " (git-commit-message-subject message)))
      (let* ([err (trim (hash-ref res 'stderr))]
             [rebase-active?
               (or (path-exists? (git-internal-path dir "rebase-merge"))
                 (path-exists? (git-internal-path dir "rebase-apply")))])
        (when rebase-active?
          (git-exec dir '("rebase" "--abort")))
        (hash 'success #false
          'message
          (string-append
            (if (string=? err "") "Reword failed" err)
            (if rebase-active? " (rebase aborted)" "")))))))

;; Reword the complete message of a commit. HEAD is amended directly. Older
;; commits are reworded with an interactive rebase, but only when they are
;; linear commits on the current branch: rebasing across merges or across
;; another branch's history could silently drop or duplicate work.
(define (git-commit-message-subject message)
  (let ([lines (split-many message "\n")])
    (if (pair? lines) (trim (car lines)) "")))

(define (git-commit-reword! dir commit-hash message)
  (let ([new-subject (git-commit-message-subject message)]
        [target (trim commit-hash)])
    (cond
      [(string=? new-subject "")
        (hash 'success #false 'message "Commit subject cannot be empty")]
      [(string=? target "")
        (hash 'success #false 'message "No commit selected")]
      [else
        (let ([exists (git-exec dir
                       (list "cat-file" "-e" (string-append target "^{commit}")))])
          (if (not (hash-ref exists 'ok))
            (hash 'success #false
              'message
              (string-append "Commit not found: " target))
            (let ([head (git-head-hash dir)])
              (if (and head
                   (or (string=? head target)
                     (starts-with? head target)
                     (starts-with? target head)))
                (git-commit-rewrite-head! dir message)
                (let* ([parents-res (git-exec dir
                                     (list "rev-list" "--parents" "-n" "1"
                                       target))]
                       [parents (if (hash-ref parents-res 'ok)
                                 (split-whitespace
                                   (trim (hash-ref parents-res 'stdout)))
                                 '())]
                       [ancestor? (hash-ref (git-exec dir
                                             (list "merge-base"
                                               "--is-ancestor"
                                               target
                                               "HEAD"))
                                   'ok)])
                  (cond
                    [(> (length parents) 2)
                      (hash 'success #false
                        'message
                        "Cannot reword a merge commit")]
                    [(not ancestor?)
                      (hash 'success #false
                        'message
                        "Cannot reword a commit from another branch; check out its branch first")]
                    [else
                      (git-commit-rewrite-rebase! dir target message)]))))))])))

;; Drop (delete) a commit from the current branch history. HEAD is removed with
;; `git reset --keep` so local uncommitted changes are preserved when possible.
;; Older commits are dropped via an interactive rebase. Merge commits and commits
;; not on the current branch are rejected to avoid surprising history rewrites.
(define (git-commit-drop! dir commit-hash)
  (let ([target (trim commit-hash)])
    (cond
      [(string=? target "")
        (hash 'success #false 'message "No commit selected")]
      [else
        (let ([exists (git-exec dir
                       (list "cat-file" "-e" (string-append target "^{commit}")))])
          (if (not (hash-ref exists 'ok))
            (hash 'success #false
              'message
              (string-append "Commit not found: " target))
            (let ([head (git-head-hash dir)])
              (if (and head
                   (or (string=? head target)
                     (starts-with? head target)
                     (starts-with? target head)))
                (let ([parent (git-exec dir
                               (list "rev-parse" "--verify" (string-append target "^")))])
                  (if (not (hash-ref parent 'ok))
                    (hash 'success #false
                      'message
                      "Cannot drop the initial commit")
                    (let ([res (git-exec dir
                                (list "reset" "--keep" (string-append target "^")))])
                      (if (hash-ref res 'ok)
                        (hash 'success #true
                          'message
                          (string-append "Dropped commit: "
                            (substring target 0 (min 7 (string-length target)))))
                        (hash 'success #false
                          'message
                          (let ([err (trim (hash-ref res 'stderr))])
                            (if (string=? err "")
                              "Failed to drop commit"
                              err)))))))
                (let* ([parents-res (git-exec dir
                                     (list "rev-list" "--parents" "-n" "1"
                                       target))]
                       [parents (if (hash-ref parents-res 'ok)
                                 (split-whitespace
                                   (trim (hash-ref parents-res 'stdout)))
                                 '())]
                       [ancestor? (hash-ref (git-exec dir
                                             (list "merge-base"
                                               "--is-ancestor"
                                               target
                                               "HEAD"))
                                   'ok)])
                  (cond
                    [(> (length parents) 2)
                      (hash 'success #false
                        'message
                        "Cannot drop a merge commit")]
                    [(not ancestor?)
                      (hash 'success #false
                        'message
                        "Cannot drop a commit from another branch; check out its branch first")]
                    [else
                      (let* ([seq-path (git-internal-path dir "xit-drop-sequence-editor.sh")]
                             [seq-script
                               (string-append
                                 "#!/bin/sh\n"
                                 "awk -v target=\"$XIT_DROP_TARGET\" '\n"
                                 "  BEGIN { done = 0 }\n"
                                 "  !done && $1 == \"pick\" && (index(target, $2) == 1 || index($2, target) == 1) { $1 = \"drop\"; done = 1 }\n"
                                 "  { print }\n"
                                 "' \"$1\" > \"$1.xit\" && mv \"$1.xit\" \"$1\"\n")]
                             [parent (git-exec dir
                                      (list "rev-parse" "--verify"
                                        (string-append target "^")))]
                             [args (if (hash-ref parent 'ok)
                                    (list "rebase" "-i"
                                      (string-append target "^"))
                                    (list "rebase" "-i" "--root"))]
                             [env (list
                                   (cons "GIT_SEQUENCE_EDITOR"
                                     (string-append "sh " seq-path))
                                   (cons "XIT_DROP_TARGET" target))]
                             [res
                               (begin
                                 (write-text-file! seq-path seq-script)
                                 (git-exec dir args env))])
                        (with-handler (lambda (_) void)
                          (when (path-exists? seq-path) (delete-file! seq-path)))
                        (if (hash-ref res 'ok)
                          (hash 'success #true
                            'message
                            (string-append "Dropped commit: "
                              (substring target 0 (min 7 (string-length target)))))
                          (let* ([err (trim (hash-ref res 'stderr))]
                                 [rebase-active?
                                   (or (path-exists?
                                        (git-internal-path dir "rebase-merge"))
                                     (path-exists?
                                       (git-internal-path dir "rebase-apply")))])
                            (when rebase-active?
                              (git-exec dir '("rebase" "--abort")))
                            (hash 'success #false
                              'message
                              (string-append
                                (if (string=? err "") "Drop failed" err)
                                (if rebase-active? " (rebase aborted)" ""))))))]))))))])))

;; Conflict blocks are the regions between <<<<<<< and >>>>>>> markers.
(define (chosen-conflict-lines choice ours theirs)
  (cond
    [(eq? choice 'theirs) (reverse theirs)]
    [(eq? choice 'both) (append (reverse ours) (reverse theirs))]
    [else (reverse ours)]))

(define (parse-conflict-blocks text)
  (let loop ([lines (split-many text "\n")]
             [index 0]
             [side 'none]
             [ours '()]
             [theirs '()]
             [start 0]
             [blocks '()])
    (cond
      [(null? lines) (reverse blocks)]
      [else
        (let ([line (car lines)])
          (cond
            [(and (eq? side 'none) (starts-with? line "<<<<<<< "))
              (loop (cdr lines) (+ index 1) 'ours '() '() index blocks)]
            [(and (eq? side 'ours) (starts-with? line "======="))
              (loop (cdr lines) (+ index 1) 'theirs ours '() start blocks)]
            [(and (eq? side 'theirs) (starts-with? line ">>>>>>> "))
              (let ([block (hash 'ours (string-join (reverse ours) "\n")
                            'theirs
                            (string-join (reverse theirs) "\n")
                            'start
                            start
                            'end
                            index)])
                (loop (cdr lines) (+ index 1) 'none '() '() 0
                  (cons block blocks)))]
            [(eq? side 'ours)
              (loop (cdr lines) (+ index 1) side (cons line ours) theirs start blocks)]
            [(eq? side 'theirs)
              (loop (cdr lines) (+ index 1) side ours (cons line theirs) start blocks)]
            [else
              (loop (cdr lines) (+ index 1) 'none '() '() 0 blocks)]))])))

(define (resolve-conflict-blocks text choices)
  (let loop ([lines (split-many text "\n")]
             [remaining choices]
             [acc '()])
    (cond
      [(null? lines) (string-join (reverse acc) "\n")]
      [(starts-with? (car lines) "<<<<<<< ")
        (let collect ([ls (cdr lines)] [ours '()] [theirs '()] [side 'ours])
          (cond
            [(null? ls)
              (loop '() (cdr remaining)
                (append (reverse
                         (chosen-conflict-lines
                           (if (pair? remaining) (car remaining) 'ours)
                           ours
                           theirs))
                  acc))]
            [(starts-with? (car ls) "=======")
              (collect (cdr ls) ours theirs 'theirs)]
            [(starts-with? (car ls) ">>>>>>> ")
              (loop (cdr ls) (cdr remaining)
                (append (reverse
                         (chosen-conflict-lines
                           (if (pair? remaining) (car remaining) 'ours)
                           ours
                           theirs))
                  acc))]
            [(eq? side 'ours)
              (collect (cdr ls) (cons (car ls) ours) theirs side)]
            [else
              (collect (cdr ls) ours (cons (car ls) theirs) side)]))]
      [else (loop (cdr lines) remaining (cons (car lines) acc))])))

;; Helpers for the side-by-side diff view. Everything here is plain text; the
;; editor layer decides where the columns are displayed.
(define (blank-lines n)
  (if (<= n 0)
    '()
    (cons "" (blank-lines (- n 1)))))

(define (split-diff-columns text)
  (let loop ([lines (split-many text "\n")]
             [left '()]
             [right '()]
             [side 'none])
    (cond
      [(null? lines)
        (let* ([old-lines (reverse left)]
               [new-lines (reverse right)]
               [count (max (length old-lines) (length new-lines))])
          (cons
            (string-join
              (append old-lines (blank-lines (- count (length old-lines))))
              "\n")
            (string-join
              (append new-lines (blank-lines (- count (length new-lines))))
              "\n")))]
      [else
        (let ([line (car lines)])
          (cond
            [(or (starts-with? line "diff --git ")
                (starts-with? line "index ")
                (starts-with? line "--- ")
                (starts-with? line "+++ ")
                (starts-with? line "\\ No newline"))
              (loop (cdr lines) left right side)]
            [(starts-with? line "<<<< ")
              (loop (cdr lines) (cons line left) right 'ours)]
            [(starts-with? line "=======")
              (loop (cdr lines) (cons line left) (cons line right) 'theirs)]
            [(starts-with? line ">>>> ")
              (loop (cdr lines) left (cons line right) 'none)]
            [(starts-with? line "@@")
              (loop (cdr lines) (cons line left) (cons line right) 'none)]
            ;; Keep the +/- markers so the diff grammar still colors both sides.
            [(starts-with? line "+")
              (loop (cdr lines) left (cons line right) 'theirs)]
            [(starts-with? line "-")
              (loop (cdr lines) (cons line left) right 'ours)]
            [(eq? side 'ours)
              (loop (cdr lines) (cons line left) right side)]
            [(eq? side 'theirs)
              (loop (cdr lines) left (cons line right) side)]
            [else
              (loop (cdr lines) (cons line left) (cons line right) side)]))])))

(define (conflict-choice-word choice [head-label "HEAD"] [incoming-label "incoming"])
  (cond
    [(eq? choice 'ours) head-label]
    [(eq? choice 'theirs) incoming-label]
    [(eq? choice 'both) (string-append head-label " + " incoming-label)]
    [else "unresolved"]))

(define (resolved-conflict-lines choice block)
  (chosen-conflict-lines choice
    (reverse (split-many (hash-ref block 'ours) "\n"))
    (reverse (split-many (hash-ref block 'theirs) "\n"))))

(define (list-take n xs)
  (if (or (= n 0) (null? xs))
    '()
    (cons (car xs) (list-take (- n 1) (cdr xs)))))

(define (list-drop n xs)
  (if (or (= n 0) (null? xs))
    xs
    (list-drop (- n 1) (cdr xs))))

(define (conflict-before-lines text block [radius 2])
  (let* ([lines (split-many text "\n")]
         [start (hash-ref block 'start)]
         [from (if (>= start radius) (- start radius) 0)])
    (list-take (- start from) (list-drop from lines))))

(define (conflict-after-lines text block [radius 2])
  (let* ([lines (split-many text "\n")]
         [end (hash-ref block 'end)])
    (list-take radius (list-drop (+ end 1) lines))))

(define (format-conflict-diff path blocks choices index [head-label "HEAD"] [incoming-label "incoming"] [text ""])
  (let* ([total (length blocks)]
         [resolved (length (filter (lambda (c) c) choices))]
         [all-resolved? (= resolved total)]
         [header
           (append
             (list
               (string-append "# Conflict: " path)
               (string-append "# HEAD: " head-label "   Incoming: " incoming-label)
               (string-append "# Resolved "
                 (number->string resolved)
                 "/"
                 (number->string total)
                 "  [s] accept  [u] reopen  [n/p] blocks  [S] save  [v] split"))
             (if all-resolved?
               (list "# All conflicts resolved - press S to save + stage")
               '()))])
    (let loop ([blocks blocks] [i 0] [body '()])
      (if (null? blocks)
        (string-join (append header (reverse body)) "\n")
        (let* ([block (car blocks)]
               [choice (if (< i (length choices)) (list-ref choices i) #false)]
               [marker (if (= i index) " <<" "")]
               [before (conflict-before-lines text block)]
               [after (conflict-after-lines text block)]
               [label
                 (string-append
                   "@@ conflict "
                   (number->string (+ i 1))
                   " of "
                   (number->string total)
                   " ["
                   (conflict-choice-word choice head-label incoming-label)
                   "]"
                   marker
                   " @@")]
               [chunk
                 (if choice
                   (append
                     (list label)
                     before
                     (resolved-conflict-lines choice block)
                     after
                     (if (= i index) (list "# [u] reopen this block") '()))
                   (append
                     (list label)
                     before
                     (cons "<<<< HEAD"
                       (append
                         (split-many (hash-ref block 'ours) "\n")
                         (cons "======="
                           (append
                             (split-many (hash-ref block 'theirs) "\n")
                             (cons (string-append ">>>> " incoming-label)
                               after)))))))])
          (loop (cdr blocks) (+ i 1) (append (reverse chunk) body)))))))

(define (git-branch-diff dir current selected)
  (let ([res (git-exec dir (list "diff" (string-append current "..." selected)))])
    (hash-ref res 'stdout)))

; Render the Head line consistently in every xit buffer.
(define (head-display head-info)
  (let ([branch (hash-ref head-info 'branch)]
        [upstream (hash-ref head-info 'upstream)]
        [ahead (hash-ref head-info 'ahead)]
        [behind (hash-ref head-info 'behind)]
        [status (hash-ref head-info 'status)])
    (if upstream
      (string-append branch " → " upstream
        " ↑"
        (number->string ahead)
        " ↓"
        (number->string behind)
        " "
        status)
      (string-append branch " (" status ")"))))

(define (read-text-file-safe path)
  (with-handler (lambda (_) "")
    (call-with-input-file path
      (lambda (port)
        (let loop ([lines '()])
          (let ([line (read-line port)])
            (if (eof-object? line)
              (string-join (reverse lines) "\n")
              (loop (cons line lines)))))))))

;; Cache key for one file's inline diff while the status snapshot is unchanged.
(define (status-diff-key section path)
  (string-append
    (cond
      [(eq? section 'unmerged) "unmerged"]
      [(eq? section 'unstaged) "unstaged"]
      [(eq? section 'staged) "staged"]
      [(eq? section 'untracked) "untracked"]
      [else "entry"])
    (string (integer->char 0))
    path))

(define (compute-status-entry-diff repo-dir head-info merge-info section path)
  (if (eq? section 'unmerged)
    (let* ([text (read-text-file-safe (path-join repo-dir path))]
           [blocks (parse-conflict-blocks text)])
      (if (null? blocks)
        (git-diff-target repo-dir
          (hash 'type 'entry 'section section 'path path))
        (format-conflict-diff path blocks
          (map (lambda (_) #false) blocks)
          0
          (hash-ref head-info 'branch)
          (let ([branch (if merge-info (hash-ref merge-info 'branch) #false)])
            (or branch (git-merge-branch-name repo-dir) "incoming")))))
    (git-diff-target repo-dir
      (hash 'type 'entry 'section section 'path path))))

(define (cached-status-entry-diff repo-dir head-info merge-info section path
         diff-cache)
  (if diff-cache
    (let* ([key (status-diff-key section path)]
           [cached (hash-try-get (unbox diff-cache) key)])
      (if cached
        cached
        (let ([diff (compute-status-entry-diff repo-dir head-info merge-info
                     section
                     path)])
          (set-box! diff-cache (hash-insert (unbox diff-cache) key diff))
          diff)))
    (compute-status-entry-diff repo-dir head-info merge-info section path)))

;; Format the full interactive git status buffer
(define (format-status-buffer repo-dir head-info entries recent-commits show-help?
         [expanded-paths '()]
         [graph-lines #false]
         [merge-info #false]
         [diff-cache #false]
         [graph-loading? #false])
  (let* ([unmerged (hash-ref entries 'unmerged)]
         [unstaged (hash-ref entries 'unstaged)]
         [staged (hash-ref entries 'staged)]
         [untracked (hash-ref entries 'untracked)]
         [merge (if merge-info merge-info (git-merge-info repo-dir))]
         [rendered-graph-lines
           (if graph-lines graph-lines (commits-display-lines recent-commits))]
         [out-lines '()])

    (define (emit! line)
      (set! out-lines (cons line out-lines)))

    ;; File entries are foldable: "> " is collapsed, "v " is expanded with the
    ;; file's diff printed underneath, indented so it is never mistaken for an
    ;; entry by the buffer parsers.
    (define (emit-entry! status path section)
      (let ([expanded? (member path expanded-paths)])
        (emit! (string-append (if expanded? "v " "> ") status "  " path))
        (when expanded?
          (let ([diff
                  (cached-status-entry-diff repo-dir head-info merge section path
                    diff-cache)])
            (for-each
              (lambda (line)
                (let ([clean (normalize-diff-line line)])
                  (when (not (string=? clean ""))
                    (emit! (string-append "    " clean)))))
              (split-many diff "\n"))))))

    ;; Header
    (emit! (string-append "Head:    " (head-display head-info)))
    (emit! (string-append "Repo:    " repo-dir))
    (when (hash-ref merge 'active)
      (emit! (string-append "Merging: "
              (or (hash-ref merge 'branch) "unknown")
              " ("
              (number->string (length unmerged))
              " unresolved)")))
    (emit! "")

    ;; Help or Keys banner
    (if show-help?
      (begin
        (emit! "Help (press '?' to hide):")
        (emit! "  s        Stage file/section, or every file in selection")
        (emit! "  u        Unstage file/section, or every file in selection")
        (emit! "  v/V/C-j  Select line(s), then s to stage, u to unstage, D to discard")
        (emit! "  D        Discard file/section/selection, or drop commit under cursor")
        (emit! "  tab      Fold/unfold file diff; ret opens conflict resolver")
        (emit! "  o        Open file in editor")
        (emit! "  :git-diff Show diff buffer (all selected files when a selection is active)")
        (emit! "  M        Continue merge after conflicts are staged")
        (emit! "  X        Abort current merge")
        (emit! "  In *git-diff*: v split; s accept; V+j,s both; u reopen; S save")
        (emit! "  c        Open commit editor; :w writes and commits")
        (emit! "  C        Amend last commit")
        (emit! "  R        Edit full message of commit under cursor")
        (emit! "  S        Stage all changes")
        (emit! "  U        Unstage all changes")
        (emit! "  P        Git push")
        (emit! "  p        Git pull")
        (emit! "  B        Open branch manager")
        (emit! "  r        Refresh status")
        (emit! "  :git-save Apply edited buffer to git")
        (emit! "  q        Close git buffer")
        (emit! ""))
      (begin
        (emit! "Keys:    [s] stage  [u] unstage  [D] discard/drop  [R] reword commit  [B] branches  [tab] fold  [ret] conflict  [?] help")
        (emit! "")))

    ;; Unmerged (Conflicts)
    (when (not (null? unmerged))
      (emit! (string-append "Unmerged (" (number->string (length unmerged)) ")"))
      (for-each
        (lambda (item) (emit-entry! (car item) (cdr item) 'unmerged))
        unmerged)
      (emit! ""))

    ;; Unstaged
    (when (not (null? unstaged))
      (emit! (string-append "Unstaged (" (number->string (length unstaged)) ")"))
      (for-each
        (lambda (item) (emit-entry! (car item) (cdr item) 'unstaged))
        unstaged)
      (emit! ""))

    ;; Staged
    (when (not (null? staged))
      (emit! (string-append "Staged (" (number->string (length staged)) ")"))
      (for-each
        (lambda (item) (emit-entry! (car item) (cdr item) 'staged))
        staged)
      (emit! ""))

    ;; Untracked
    (when (not (null? untracked))
      (emit! (string-append "Untracked (" (number->string (length untracked)) ")"))
      (for-each
        (lambda (item) (emit-entry! "?" item 'untracked))
        untracked)
      (emit! ""))

    ;; If working tree clean
    (when (and (null? unmerged) (null? unstaged) (null? staged) (null? untracked))
      (emit! "Working tree clean. Nothing to commit.")
      (emit! ""))

    ;; Full commit graph
    (cond
      [(not (null? recent-commits))
        (emit! (string-append "Commit Graph (" (number->string (length recent-commits)) ")"))
        (for-each emit! rendered-graph-lines)
        (emit! "")]
      [graph-loading?
        (emit! "Commit Graph (loading...)")
        (emit! "")])

    (string-join (reverse out-lines) "\n")))

;; Render the branch manager buffer with aligned columns.
(define (format-branch-buffer repo-dir head-info branches show-help?)
  (let* ([names (map (lambda (b) (hash-ref b 'name)) branches)]
         [upstreams (map (lambda (b) (or (hash-ref b 'upstream) "—")) branches)]
         [arrows (map (lambda (b)
                       (string-append "↑"
                         (number->string (hash-ref b 'ahead))
                         " ↓"
                         (number->string (hash-ref b 'behind))))
                  branches)]
         [statuses (map (lambda (b) (hash-ref b 'status)) branches)]
         [hashes (map (lambda (b) (hash-ref b 'hash)) branches)]
         [name-width (max-string-length names)]
         [upstream-width (max-string-length upstreams)]
         [arrow-width (max-string-length arrows)]
         [status-width (max-string-length statuses)]
         [hash-width (max-string-length hashes)]
         [out-lines '()])
    (define (emit! line)
      (set! out-lines (cons line out-lines)))

    (emit! (string-append "Head:    " (head-display head-info)))
    (emit! (string-append "Repo:    " repo-dir))
    (emit! "")
    (if show-help?
      (begin
        (emit! "Keys:    [ret] checkout  [tab] diff  [c] create / checkout  [R] rename  [M] merge")
        (emit! "Keys:    [D] delete  [p] pull checked-out branch  [P] push checked-out branch")
        (emit! "Counts:  ↑N commits to upload  ↓N commits to download (need push / need pull)")
        (emit! "Keys:    [r] fetch / refresh  [q] close  [?] hide help"))
      (emit! "Keys:    [ret] checkout  [tab] diff  [c] create / checkout  [D] delete  [R] rename  [M] merge  [r] fetch / refresh  [?] help"))
    (emit! "")
    (emit! (string-append "Branches (" (number->string (length branches)) ")"))
    (let loop ([remaining branches]
               [remaining-names names]
               [remaining-upstreams upstreams]
               [remaining-arrows arrows]
               [remaining-statuses statuses]
               [remaining-hashes hashes])
      (unless (null? remaining)
        (emit!
          (string-append
            (if (hash-ref (car remaining) 'current) "* " "  ")
            (pad-right (car remaining-names) name-width)
            "  "
            (pad-right (car remaining-upstreams) upstream-width)
            "  "
            (pad-right (car remaining-arrows) arrow-width)
            "  "
            (pad-right (car remaining-statuses) status-width)
            "  "
            (pad-right (car remaining-hashes) hash-width)
            " "
            (hash-ref (car remaining) 'subject)))
        (loop (cdr remaining)
          (cdr remaining-names)
          (cdr remaining-upstreams)
          (cdr remaining-arrows)
          (cdr remaining-statuses)
          (cdr remaining-hashes))))
    (string-join (reverse out-lines) "\n")))

;; Render the full branch graph buffer.
(define (format-graph-buffer head-info commits [graph-lines #false]
         [loading? #false])
  (let ([out-lines '()])
    (define (emit! line)
      (set! out-lines (cons line out-lines)))
    (emit! (string-append "Head:    " (head-display head-info)))
    (emit! "Keys:    [r] refresh  [R] reword full commit message  [D] drop commit  [q] close")
    (emit! "")
    (emit! "Branch Graph")
    (if (and loading? (null? commits))
      (emit! "Loading commit graph...")
      (for-each emit!
        (if graph-lines graph-lines (commits-display-lines commits))))
    (string-join (reverse out-lines) "\n")))

;; Branch name from a rendered branch line. Git branch names contain no spaces.
(define (parse-branch-line line)
  (if (or (starts-with? line "* ") (starts-with? line "  "))
    (let ([parts (split-whitespace
                  (substring line 2 (string-length line)))])
      (if (pair? parts) (car parts) #false))
    #false))

;; Entry lines are always "<marker><status>  <path>", where <marker> is "> ",
;; "v " or two spaces. Slice by fixed offsets instead of split-whitespace so
;; paths with spaces (including leading/trailing spaces) stay byte-exact.
(define (entry-status-text line)
  (if (< (string-length line) 2)
    ""
    (let ([parts (split-whitespace (substring line 2 (string-length line)))])
      (if (null? parts) "" (car parts)))))

(define (entry-path-from-line line)
  (let ([start (+ 2 (string-length (entry-status-text line)) 2)])
    (if (<= (string-length line) start)
      ""
      (substring line start (string-length line)))))

;; Parse line target from buffer lines and 0-indexed line number
(define (parse-line-target lines line-n)
  (if (or (< line-n 0) (>= line-n (length lines)))
    (hash 'type 'none)
    (let ([line (list-ref lines line-n)])
      (define (entry-from section)
        (let ([status (entry-status-text line)]
              [raw-path (entry-path-from-line line)])
          (hash 'type 'entry
            'section
            section
            'status
            status
            'path
            raw-path
            'raw-path
            raw-path)))
      (cond
        ;; Inline diff body lines are never stageable targets.
        [(starts-with? line "    ") (hash 'type 'diff-line)]
        [(starts-with? line "Unmerged (")
          (hash 'type 'section-header 'section 'unmerged)]
        [(starts-with? line "Unstaged (")
          (hash 'type 'section-header 'section 'unstaged)]
        [(starts-with? line "Staged (")
          (hash 'type 'section-header 'section 'staged)]
        [(starts-with? line "Untracked (")
          (hash 'type 'section-header 'section 'untracked)]
        [(or (starts-with? line "Recent Commits (")
            (starts-with? line "Commit Graph ("))
          (hash 'type 'section-header 'section 'recent-commits)]
        [(or (starts-with? line "> ") (starts-with? line "v "))
          (let loop ([idx (- line-n 1)])
            (if (< idx 0)
              (hash 'type 'none)
              (let ([prev-line (list-ref lines idx)])
                (cond
                  [(starts-with? prev-line "Unmerged (") (entry-from 'unmerged)]
                  [(starts-with? prev-line "Unstaged (") (entry-from 'unstaged)]
                  [(starts-with? prev-line "Staged (") (entry-from 'staged)]
                  [(starts-with? prev-line "Untracked (") (entry-from 'untracked)]
                  [(or (starts-with? prev-line "> ")
                      (starts-with? prev-line "v ")
                      (starts-with? prev-line "    "))
                    (loop (- idx 1))]
                  [(and (> (string-length prev-line) 0)
                      (not (starts-with? prev-line "  "))
                      (not (string-contains? prev-line "(")))
                    (hash 'type 'none)]
                  [else (loop (- idx 1))]))))]
        [(commit-hash-from-line line)
          (let ([c-hash (commit-hash-from-line line)])
            (hash 'type 'commit
              'hash
              c-hash
              'subject
              (commit-subject-from-line line)))]
        [else (hash 'type 'none)]))))

;; Stage the target at cursor
(define (git-stage-target! dir target)
  (let ([t (hash-ref target 'type)])
    (cond
      [(eq? t 'entry)
        (let ([sec (hash-ref target 'section)]
              [path (hash-ref target 'path)])
          (cond
            [(or (eq? sec 'unstaged) (eq? sec 'untracked) (eq? sec 'unmerged))
              (let ([res (git-exec dir (list "add" "--" (git-pathspec path)))])
                (if (hash-ref res 'ok)
                  (hash 'success #true 'message (string-append "Staged: " path))
                  (hash 'success #false 'message (hash-ref res 'stderr))))]
            [(eq? sec 'staged)
              (hash 'success #true 'message (string-append "Already staged: " path))]
            [else (hash 'success #false 'message "Unknown section")]))]
      [(eq? t 'section-header)
        (let ([sec (hash-ref target 'section)])
          (cond
            [(eq? sec 'unstaged)
              (let ([res (git-exec dir '("add" "-u"))])
                (if (hash-ref res 'ok)
                  (hash 'success #true 'message "Staged all unstaged changes")
                  (hash 'success #false 'message (hash-ref res 'stderr))))]
            [(eq? sec 'untracked)
              (let ([res (git-exec dir '("add" "."))])
                (if (hash-ref res 'ok)
                  (hash 'success #true 'message "Staged all untracked files")
                  (hash 'success #false 'message (hash-ref res 'stderr))))]
            [(eq? sec 'unmerged)
              (let ([res (git-exec dir '("add" "-u"))])
                (if (hash-ref res 'ok)
                  (hash 'success #true 'message "Marked conflicts as resolved")
                  (hash 'success #false 'message (hash-ref res 'stderr))))]
            [else (hash 'success #false 'message "Cannot stage this section")]))]
      [else (hash 'success #false 'message "Nothing to stage under cursor")])))

;; Unstage the target at cursor
(define (git-unstage-target! dir target)
  (let ([t (hash-ref target 'type)])
    (cond
      [(eq? t 'entry)
        (let ([sec (hash-ref target 'section)]
              [path (hash-ref target 'path)])
          (if (eq? sec 'staged)
            (let ([res (if (git-has-commits? dir)
                        (git-exec dir (list "restore" "--staged" "--" (git-pathspec path)))
                        (git-exec dir (list "rm" "--cached" "-q" "--" (git-pathspec path))))])
              (if (hash-ref res 'ok)
                (hash 'success #true 'message (string-append "Unstaged: " path))
                (hash 'success #false 'message (hash-ref res 'stderr))))
            (hash 'success #false 'message (string-append "File is not staged: " path))))]
      [(eq? t 'section-header)
        (let ([sec (hash-ref target 'section)])
          (if (eq? sec 'staged)
            (let ([res (if (git-has-commits? dir)
                        (git-exec dir '("restore" "--staged" "."))
                        (git-exec dir '("rm" "--cached" "-r" "-q" ".")))])
              (if (hash-ref res 'ok)
                (hash 'success #true 'message "Unstaged all staged changes")
                (hash 'success #false 'message (hash-ref res 'stderr))))
            (hash 'success #false 'message "Cannot unstage this section")))]
      [else (hash 'success #false 'message "Nothing to unstage under cursor")])))

;; Stage every eligible entry in a list of targets (selection support).
;; Section headers are ignored here: selecting a header with s/u still uses
;; the single-target path, but a multi-line selection should never implicitly
;; stage or unstage a whole section.
(define (git-stage-targets! dir targets)
  (let ([staged '()]
        [errors '()]
        [skipped 0])
    (for-each
      (lambda (target)
        (when (eq? (hash-ref target 'type) 'entry)
          (let ([section (hash-ref target 'section)]
                [path (hash-ref target 'path)])
            (cond
              [(not (or (eq? section 'unstaged)
                     (eq? section 'untracked)
                     (eq? section 'unmerged)))
                (set! skipped (+ skipped 1))]
              [(member path staged) (set! skipped (+ skipped 1))]
              [else
                (let ([res (git-exec dir (list "add" "--" (git-pathspec path)))])
                  (if (hash-ref res 'ok)
                    (set! staged (cons path staged))
                    (set! errors
                      (cons (string-append path ": " (trim (hash-ref res 'stderr)))
                        errors))))]))))
      targets)
    (let ([count (length staged)])
      (hash 'success (> count 0)
        'count
        count
        'message
        (string-append
          (if (> count 0)
            (string-append "Staged " (number->string count)
              " file(s): "
              (string-join (reverse staged) ", "))
            "Nothing to stage in selection")
          (if (null? errors)
            ""
            (string-append "; failed: " (string-join (reverse errors) "; ")))
          (if (> skipped 0)
            (string-append " (skipped " (number->string skipped) ")")
            ""))))))

;; Unstage every eligible entry in a list of targets (selection support).
(define (git-unstage-targets! dir targets)
  (let ([unstaged '()]
        [errors '()]
        [skipped 0])
    (for-each
      (lambda (target)
        (when (eq? (hash-ref target 'type) 'entry)
          (let ([section (hash-ref target 'section)]
                [path (hash-ref target 'path)])
            (cond
              [(not (eq? section 'staged))
                (set! skipped (+ skipped 1))]
              [(member path unstaged) (set! skipped (+ skipped 1))]
              [else
                (let ([res (if (git-has-commits? dir)
                            (git-exec dir (list "restore" "--staged" "--" (git-pathspec path)))
                            (git-exec dir (list "rm" "--cached" "-q" "--" (git-pathspec path))))])
                  (if (hash-ref res 'ok)
                    (set! unstaged (cons path unstaged))
                    (set! errors
                      (cons (string-append path ": " (trim (hash-ref res 'stderr)))
                        errors))))]))))
      targets)
    (let ([count (length unstaged)])
      (hash 'success (> count 0)
        'count
        count
        'message
        (string-append
          (if (> count 0)
            (string-append "Unstaged " (number->string count)
              " file(s): "
              (string-join (reverse unstaged) ", "))
            "Nothing to unstage in selection")
          (if (null? errors)
            ""
            (string-append "; failed: " (string-join (reverse errors) "; ")))
          (if (> skipped 0)
            (string-append " (skipped " (number->string skipped) ")")
            ""))))))

;; Toggle stage/unstage for target at cursor
(define (git-toggle-stage-target! dir target)
  (let ([t (hash-ref target 'type)])
    (cond
      [(eq? t 'entry)
        (let ([sec (hash-ref target 'section)])
          (if (eq? sec 'staged)
            (git-unstage-target! dir target)
            (git-stage-target! dir target)))]
      [(eq? t 'section-header)
        (let ([sec (hash-ref target 'section)])
          (if (eq? sec 'staged)
            (git-unstage-target! dir target)
            (git-stage-target! dir target)))]
      [else (hash 'success #false 'message "Nothing to toggle under cursor")])))

;; Discard changes for target at cursor
(define (git-discard-target! dir target)
  (let ([t (hash-ref target 'type)])
    (cond
      [(eq? t 'entry)
        (let ([sec (hash-ref target 'section)]
              [path (hash-ref target 'path)])
          (cond
            [(eq? sec 'unstaged)
              (let ([res (git-exec dir (list "restore" "--" (git-pathspec path)))])
                (if (hash-ref res 'ok)
                  (hash 'success #true 'message (string-append "Discarded changes in: " path))
                  (hash 'success #false 'message (hash-ref res 'stderr))))]
            [(eq? sec 'untracked)
              (let ([res (git-exec dir (list "clean" "-f" "-d" "--" (git-pathspec path)))])
                (if (hash-ref res 'ok)
                  (hash 'success #true 'message (string-append "Deleted untracked file: " path))
                  (hash 'success #false 'message (hash-ref res 'stderr))))]
            [(eq? sec 'staged)
              (let* ([_ (if (git-has-commits? dir)
                         (git-exec dir (list "restore" "--staged" "--" (git-pathspec path)))
                         (git-exec dir (list "rm" "--cached" "-q" "--" (git-pathspec path))))]
                     [res (git-exec dir (list "restore" "--" (git-pathspec path)))])
                (if (hash-ref res 'ok)
                  (hash 'success #true 'message (string-append "Discarded staged changes in: " path))
                  (hash 'success #false 'message (hash-ref res 'stderr))))]
            [else (hash 'success #false 'message "Cannot discard entry in this section")]))]
      [(eq? t 'section-header)
        (let ([sec (hash-ref target 'section)])
          (cond
            [(eq? sec 'unstaged)
              (let ([res (git-exec dir '("restore" "."))])
                (if (hash-ref res 'ok)
                  (hash 'success #true 'message "Discarded all unstaged changes")
                  (hash 'success #false 'message (hash-ref res 'stderr))))]
            [(eq? sec 'untracked)
              (let ([res (git-exec dir '("clean" "-f" "-d" "."))])
                (if (hash-ref res 'ok)
                  (hash 'success #true 'message "Deleted all untracked files")
                  (hash 'success #false 'message (hash-ref res 'stderr))))]
            [else (hash 'success #false 'message "Cannot discard this section")]))]
      [else (hash 'success #false 'message "Nothing to discard under cursor")])))

;; Stage all changes (tracked and untracked)
(define (git-stage-all! dir)
  (let ([res (git-exec dir '("add" "-A"))])
    (if (hash-ref res 'ok)
      (hash 'success #true 'message "Staged all changes")
      (hash 'success #false 'message (hash-ref res 'stderr)))))

;; Unstage all changes
(define (git-unstage-all! dir)
  (let ([res (if (git-has-commits? dir)
              (git-exec dir '("restore" "--staged" "."))
              (git-exec dir '("rm" "--cached" "-r" "-q" ".")))])
    (if (hash-ref res 'ok)
      (hash 'success #true 'message "Unstaged all changes")
      (hash 'success #false 'message (hash-ref res 'stderr)))))

;; Commit with message
(define (git-commit! dir message [amend? #false])
  (let* ([args (if amend?
                (list "commit" "--amend" "-m" message)
                (list "commit" "-m" message))]
         [res (git-exec dir args)])
    (if (hash-ref res 'ok)
      (hash 'success #true 'message "Commit successful" 'output (hash-ref res 'stdout))
      (hash 'success #false 'message (hash-ref res 'stderr) 'output (hash-ref res 'stderr)))))

;; Get diff text for target or whole repo
(define (git-diff-target dir target)
  (let ([t (hash-ref target 'type)])
    (cond
      [(eq? t 'entry)
        (let ([sec (hash-ref target 'section)]
              [path (hash-ref target 'path)])
          (cond
            [(eq? sec 'staged)
              (let ([res (git-exec dir (list "diff" "--staged" "--" (git-pathspec path)))])
                (hash-ref res 'stdout))]
            [(eq? sec 'unstaged)
              (let ([res (git-exec dir (list "diff" "--" (git-pathspec path)))])
                (hash-ref res 'stdout))]
            [(eq? sec 'unmerged)
              (let ([res (git-exec dir (list "diff" "--" (git-pathspec path)))])
                (hash-ref res 'stdout))]
            [(eq? sec 'untracked)
              (let ([res (git-exec dir (list "diff" "--no-index" "/dev/null" path))])
                (hash-ref res 'stdout))]
            [else ""]))]
      [(eq? t 'commit)
        (let ([res (git-exec dir (list "show" (hash-ref target 'hash)))])
          (hash-ref res 'stdout))]
      [else
        (let ([res (if (git-has-commits? dir)
                    (git-exec dir '("diff" "HEAD"))
                    (git-exec dir '("diff")))])
          (hash-ref res 'stdout))])))

;; Whole staged diff for the commit editor preview in one Git process.
(define (git-staged-diff dir)
  (let ([res (git-exec dir '("diff" "--staged"))])
    (if (hash-ref res 'ok)
      (normalize-diff-text (hash-ref res 'stdout))
      "")))

;; Build push arguments. A branch whose upstream is missing or still points at
;; the branch it was created from is published to origin with --set-upstream.
;; Pushing also publishes all local tags with --tags.
(define (git-push-args dir)
  (let* ([head (git-head-info dir)]
         [branch (hash-ref head 'branch)]
         [upstream (hash-ref head 'upstream)]
         [expected-upstream (string-append "origin/" branch)]
         [origin? (hash-ref (git-exec dir '("remote" "get-url" "origin")) 'ok)]
         [detached? (string=? branch "HEAD (detached)")]
         [has-commits? (git-has-commits? dir)]
         [needs-upstream? (or (not upstream)
                           (not (string=? upstream expected-upstream)))])
    (cond
      [(and origin? (not detached?) has-commits? needs-upstream?)
        (list "push" "--set-upstream" "--tags" "origin" branch)]
      [(and origin? (not detached?) has-commits?)
        (list "push" "--tags" "origin" branch)]
      [origin?
        (list "push" "--tags" "origin")]
      [else
        '("push")])))

;; Push current branch
(define (git-push! dir)
  (let ([res (git-remote-exec dir (git-push-args dir))])
    (if (hash-ref res 'ok)
      (hash 'success #true 'message "Push successful" 'output (hash-ref res 'stdout))
      (hash 'success #false 'message (if (string=? (trim (hash-ref res 'stderr)) "")
                                      (hash-ref res 'stdout)
                                      (hash-ref res 'stderr))))))

;; Pull current branch
(define (git-pull! dir)
  (let ([res (git-remote-exec dir '("pull"))])
    (if (hash-ref res 'ok)
      (hash 'success #true 'message "Pull successful" 'output (hash-ref res 'stdout))
      (hash 'success #false 'message (if (string=? (trim (hash-ref res 'stderr)) "")
                                      (hash-ref res 'stdout)
                                      (hash-ref res 'stderr))))))

(define (git-resolve-commit dir target)
  (let ([resolved (git-exec dir
                   (list "rev-parse" "--verify"
                     (string-append target "^{commit}")))]
        [bad-target? (or (string=? target "") (starts-with? target "-"))])
    (if (and (not bad-target?) (hash-ref resolved 'ok))
      (trim (hash-ref resolved 'stdout))
      #false)))

(define (git-tag-exists? dir tag)
  (hash-ref (git-exec dir
             (list "show-ref" "--verify" "--quiet"
               (string-append "refs/tags/" tag)))
    'ok))

;; Create a lightweight tag pointing at a specific commit.
(define (git-tag-create! dir commit-hash tag-name)
  (let* ([tag (trim tag-name)]
         [target (trim commit-hash)]
         [valid-name? (and (not (string=? tag ""))
                       (hash-ref (git-exec dir
                                  (list "check-ref-format"
                                    (string-append "refs/tags/" tag)))
                         'ok))]
         [full-hash (git-resolve-commit dir target)])
    (cond
      [(string=? tag "")
        (hash 'success #false 'message "Tag name cannot be empty")]
      [(not valid-name?)
        (hash 'success #false 'message (string-append "Invalid tag name: " tag))]
      [(or (string=? target "") (starts-with? target "-"))
        (hash 'success #false 'message "No commit selected")]
      [(not full-hash)
        (hash 'success #false 'message (string-append "Commit not found: " target))]
      [(git-tag-exists? dir tag)
        (hash 'success #false 'message (string-append "Tag already exists: " tag))]
      [else
        (let ([res (git-exec dir (list "tag" "--no-sign" "--" tag full-hash))])
          (if (hash-ref res 'ok)
            (hash 'success #true
              'message
              (string-append "Created tag: " tag)
              'hash
              full-hash)
            (let ([err (trim (hash-ref res 'stderr))])
              (hash 'success #false
                'message
                (if (string=? err "") "Failed to create tag" err)))))])))

;; Resolve conflict using OURS version and stage
(define (git-resolve-ours! dir path)
  (let ([res1 (git-exec dir (list "checkout" "--ours" "--" (git-pathspec path)))])
    (if (hash-ref res1 'ok)
      (let ([res2 (git-exec dir (list "add" "--" (git-pathspec path)))])
        (if (hash-ref res2 'ok)
          (hash 'success #true 'message (string-append "Resolved (OURS): " path))
          (hash 'success #false 'message (hash-ref res2 'stderr))))
      (hash 'success #false 'message (hash-ref res1 'stderr)))))

;; Resolve conflict using THEIRS version and stage
(define (git-resolve-theirs! dir path)
  (let ([res1 (git-exec dir (list "checkout" "--theirs" "--" (git-pathspec path)))])
    (if (hash-ref res1 'ok)
      (let ([res2 (git-exec dir (list "add" "--" (git-pathspec path)))])
        (if (hash-ref res2 'ok)
          (hash 'success #true 'message (string-append "Resolved (THEIRS): " path))
          (hash 'success #false 'message (hash-ref res2 'stderr))))
      (hash 'success #false 'message (hash-ref res1 'stderr)))))

;; Extract entry path from a line. Fold markers and diff bodies are ignored;
;; entry paths are returned exactly as displayed, including spaces.
(define (extract-entry-path line)
  (if (or (starts-with? line "    ")
       (not (or (starts-with? line "> ")
             (starts-with? line "v ")
             (starts-with? line "  "))))
    #false
    (entry-path-from-line line)))

;; Parse buffer lines into section buckets: staged, unstaged, untracked, unmerged
(define (parse-buffer-sections lines)
  (let ([cur-sec 'none]
        [staged '()]
        [unstaged '()]
        [untracked '()]
        [unmerged '()])
    (for-each
      (lambda (line)
        (cond
          [(starts-with? line "Staged (") (set! cur-sec 'staged)]
          [(starts-with? line "Unstaged (") (set! cur-sec 'unstaged)]
          [(starts-with? line "Untracked (") (set! cur-sec 'untracked)]
          [(starts-with? line "Unmerged (") (set! cur-sec 'unmerged)]
          [(or (starts-with? line "Recent Commits (")
              (starts-with? line "Commit Graph ("))
            (set! cur-sec 'recent-commits)]
          [(and (> (string-length line) 0)
              (not (commit-hash-from-line line))
              (not (starts-with? line "  "))
              (not (starts-with? line "> "))
              (not (starts-with? line "v "))
              (not (starts-with? line "Keys:"))
              (not (starts-with? line "Head:"))
              (not (starts-with? line "Repo:"))
              (not (starts-with? line "Help:")))
            (set! cur-sec 'none)]
          [(starts-with? line "    ") #f]
          [(or (starts-with? line "> ") (starts-with? line "v "))
            (let ([path (extract-entry-path line)])
              (when (and path (> (string-length path) 0))
                (cond
                  [(eq? cur-sec 'staged) (set! staged (cons path staged))]
                  [(eq? cur-sec 'unstaged) (set! unstaged (cons path unstaged))]
                  [(eq? cur-sec 'untracked) (set! untracked (cons path untracked))]
                  [(eq? cur-sec 'unmerged) (set! unmerged (cons path unmerged))]
                  [else #f])))]
          [else #f]))
      lines)
    (hash 'staged (reverse staged)
      'unstaged
      (reverse unstaged)
      'untracked
      (reverse untracked)
      'unmerged
      (reverse unmerged))))

;; Compute save actions when user edits the buffer directly like oil
(define (calculate-save-actions orig curr)
  (let* ([orig-staged (hash-ref orig 'staged)]
         [orig-unstaged (hash-ref orig 'unstaged)]
         [orig-untracked (hash-ref orig 'untracked)]
         [curr-staged (hash-ref curr 'staged)]
         [curr-unstaged (hash-ref curr 'unstaged)]
         [curr-untracked (hash-ref curr 'untracked)]
         [curr-all (append curr-staged (append curr-unstaged curr-untracked))]
         [to-stage (filter (lambda (f)
                            (and (member f curr-staged)
                              (or (member f orig-unstaged)
                                (member f orig-untracked))))
                    curr-staged)]
         [to-unstage (filter (lambda (f)
                              (and (member f curr-unstaged)
                                (member f orig-staged)))
                      curr-unstaged)]
         [staged-deleted (filter (lambda (f)
                                  (and (member f orig-staged)
                                    (not (member f curr-all))))
                          orig-staged)]
         [unstaged-deleted (filter (lambda (f)
                                    (and (member f orig-unstaged)
                                      (not (member f curr-all))))
                            orig-unstaged)]
         [untracked-deleted (filter (lambda (f)
                                     (and (member f orig-untracked)
                                       (not (member f curr-all))))
                             orig-untracked)])
    (hash 'stage to-stage
      'unstage
      (append to-unstage staged-deleted)
      'discard
      unstaged-deleted
      'clean
      untracked-deleted)))

;; -----------------------------------------------------------------------------
;; Background remote operations
;; -----------------------------------------------------------------------------

;; Run a blocking git command on a native thread. `on-done` is called with the
;; same result hash as `git-exec`, from the worker thread. Callers that touch
;; Helix must hand the work back with `hx.with-context`.
(define (git-remote-async! dir args on-done)
  (spawn-native-thread
    (lambda ()
      (let ([res (with-handler
                  (lambda (err) (hash 'ok #false 'stdout "" 'stderr (to-string err)))
                  (git-remote-exec dir args))])
        (on-done res))))
  void)
